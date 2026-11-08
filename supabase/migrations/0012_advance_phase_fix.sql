-- ============================================================================
-- WORK & FAITH — Migration 0012: mod_advance_phase v4 (perbaikan kasus ronde N)
-- BUG: v_plan -> (int) mengembalikan jsonb SEBAGAI TEKS JSON (arpa kutip:
--      "WF-007"), sehingga INSERT session_rounds.case_id gagal FK
--      session_rounds_case_id_fkey saat membuka ronde 2+.
-- FIX: ->> (int) — teks polos tanpa kutip.
-- Catatan: mod_start_game (0005) sudah benar memakai ->> 0.
-- Jalankan: (1) drop mod_advance_phase lama; (2) file ini; (3) notify reload.
-- ============================================================================

create or replace function public.mod_advance_phase(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session   public.game_sessions;
  v_next      text;
  v_next_case text;
  v_plan      jsonb;
  v_rounds    int;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;
  if v_session.status in ('completed', 'ended') then
    return json_build_object('error', 'Sesi sudah selesai.', 'code', 'done');
  end if;
  if v_session.status = 'paused' then
    return json_build_object('error', 'Sesi masih dijeda. Resume dahulu.', 'code', 'paused');
  end if;
  if coalesce(v_session.active_phase, '') = '' then
    return json_build_object('error', 'Sesi belum dimulai.', 'code', 'not_started');
  end if;

  if not exists (select 1 from public.session_rounds r
                 where r.session_id = v_session.id and r.round_no = v_session.active_round_no) then
    return json_build_object('error', 'Ronde aktif belum memiliki kasus.', 'code', 'round_missing');
  end if;

  v_next := case v_session.active_phase
    when 'reveal'      then 'information'
    when 'information' then 'decision'
    when 'decision'    then 'lock'
    when 'lock'        then 'consequence'
    when 'consequence' then 'wisdom'
    when 'wisdom'      then 'next_round'
    when 'next_round'  then 'next_round!'
    else null
  end;

  if v_next = 'next_round!' then
    v_plan   := coalesce(v_session.config -> 'case_ids', '[]'::jsonb);
    v_rounds := jsonb_array_length(v_plan);

    if v_session.active_round_no >= v_rounds then
      update public.game_sessions
      set status = 'completed', active_phase = null, timer_ends_at = null, updated_at = now()
      where id = v_session.id;
      insert into public.game_events (session_id, event_type, payload)
      values (v_session.id, 'game.completed', jsonb_build_object('round_count', v_rounds));
      perform public.__sync_game_state(v_session.id);
      return json_build_object('ok', true, 'status', 'completed');
    end if;

    -- FIX 0012: ->> mengembalikan teks polos (tanpa kutip JSON)
    v_next_case := v_plan ->> (v_session.active_round_no);
    if v_next_case is null or not exists (
      select 1 from public.cases where id = v_next_case and is_active
    ) then
      return json_build_object(
        'error',
        format('Kasus ronde %s (%s) tidak tersedia. Periksa urutan kasus.', v_session.active_round_no + 1, coalesce(v_next_case, '-')),
        'code', 'bad_next_case'
      );
    end if;

    insert into public.session_rounds (session_id, case_id, round_no, status, started_at)
    values (v_session.id, v_next_case, v_session.active_round_no + 1, 'active', now())
    on conflict (session_id, round_no) do update
      set case_id = excluded.case_id, status = 'active', started_at = now();

    update public.game_sessions
    set active_phase = 'reveal', active_round_no = v_session.active_round_no + 1,
        timer_ends_at = null, updated_at = now()
    where id = v_session.id;

    insert into public.game_events (session_id, event_type, payload)
    values (v_session.id, 'round.started',
            jsonb_build_object('round_no', v_session.active_round_no + 1, 'case_id', v_next_case));

    perform public.__sync_game_state(v_session.id);
    return json_build_object('ok', true, 'status', 'running', 'phase', 'reveal', 'round_no', v_session.active_round_no + 1);
  end if;

  if v_next is null then
    return json_build_object('error', 'Fase tidak dikenal.', 'code', 'bad_phase');
  end if;

  if v_next = 'decision' then
    update public.game_sessions
    set active_phase = 'decision',
        timer_ends_at = case
          when coalesce((config ->> 'decision_timer_seconds')::int, 0) > 0
          then now() + make_interval(secs => (config ->> 'decision_timer_seconds')::int)
          else null
        end,
        updated_at = now()
    where id = v_session.id;
  else
    update public.game_sessions
    set active_phase = v_next,
        timer_ends_at = null,
        updated_at = now()
    where id = v_session.id;
  end if;

  -- fase lock: tandai semua keputusan ronde ini sebagai locked
  if v_next = 'lock' then
    update public.player_decisions pd
    set status = 'locked'
    from public.session_rounds r
    where pd.session_round_id = r.id
      and r.session_id = v_session.id
      and r.round_no = v_session.active_round_no;

    insert into public.game_events (session_id, event_type, payload)
    values (v_session.id, 'decision.locked', jsonb_build_object('round_no', v_session.active_round_no));
  end if;

  -- fase consequence: terapkan skor sekali (idempoten via transaction_key)
  if v_next = 'consequence' then
    perform public.__apply_round_consequences(v_session.id, v_session.active_round_no);
  end if;

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'phase.changed',
          jsonb_build_object('from', v_session.active_phase, 'to', v_next, 'round_no', v_session.active_round_no));

  perform public.__sync_game_state(v_session.id);
  return json_build_object('ok', true, 'status', 'running', 'phase', v_next, 'round_no', v_session.active_round_no);
end;
$$;

grant execute on function public.mod_advance_phase to anon;
