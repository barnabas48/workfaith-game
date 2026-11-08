-- ============================================================================
-- WORK & FAITH — Migration 0006: Decision (Milestone 4)
-- - submit_decision : kirim keputusan (1x per pemain per ronde, server-side)
-- - get_live_counts : live count agregat A/B/C/D untuk PEMAIN (tanpa identitas — §5)
-- - mod_live_counts : live count untuk MODERATOR (agregat + yang belum memilih)
-- - mod_advance_phase v2: saat maju ke fase 'lock', semua keputusan ronde ditandai locked
-- Idempoten: dapat dijalankan ulang.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- submit_decision(p_token, p_option_code)
-- ---------------------------------------------------------------------------
create or replace function public.submit_decision(
  p_token       text,
  p_option_code text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_player  public.players;
  v_session public.game_sessions;
  v_round   public.session_rounds;
  v_dec     public.player_decisions;
  v_code    text := upper(coalesce(p_option_code, ''));
begin
  if v_code not in ('A', 'B', 'C', 'D') then
    return json_build_object('error', 'Pilihan harus salah satu dari A, B, C, atau D.', 'code', 'bad_option');
  end if;

  if p_token is null or length(trim(p_token)) <> 64 then
    return json_build_object('error', 'Token pemain tidak valid.', 'code', 'invalid_token');
  end if;

  select p.* into v_player
  from public.player_tokens pt
  join public.players p on p.id = pt.player_id
  where pt.token_hash = encode(sha256(convert_to(trim(p_token), 'UTF8')), 'hex');

  if v_player is null then
    return json_build_object('error', 'Sesi pemain tidak ditemukan. Silakan bergabung ulang.', 'code', 'player_not_found');
  end if;
  if v_player.is_eliminated then
    return json_build_object('error', 'Kamu sudah tereliminasi.', 'code', 'eliminated');
  end if;

  select * into v_session from public.game_sessions where id = v_player.session_id;

  -- keputusan hanya mungkin saat session running & fase decision (§6)
  if v_session.status <> 'running' or v_session.active_phase <> 'decision' then
    return json_build_object('error', 'Fase pengiriman keputusan tidak aktif.', 'code', 'phase_closed');
  end if;

  -- waktu server jadi acuan: setelah timer lewat, keputusan tertutup (§12)
  if v_session.timer_ends_at is not null and now() > v_session.timer_ends_at then
    return json_build_object('error', 'Waktu keputusan sudah habis.', 'code', 'timer_expired');
  end if;

  select * into v_round
  from public.session_rounds
  where session_id = v_session.id and round_no = v_session.active_round_no;

  if v_round is null or v_round.status <> 'active' then
    return json_build_object('error', 'Ronde aktif tidak ditemukan.', 'code', 'round_missing');
  end if;

  -- idempotency §11: unique(player_id, session_round_id) di level database
  select * into v_dec from public.player_decisions
  where player_id = v_player.id and session_round_id = v_round.id;

  if v_dec is not null then
    return json_build_object(
      'ok', true,
      'option_code', v_dec.option_code,
      'submitted_at', v_dec.submitted_at,
      'duplicate', true
    );
  end if;

  insert into public.player_decisions (player_id, session_round_id, option_code, submitted_at, status)
  values (v_player.id, v_round.id, v_code, now(), 'submitted')
  returning * into v_dec;

  insert into public.game_events (session_id, player_id, round_no, event_type, payload)
  values (v_session.id, v_player.id, v_round.round_no, 'decision.submitted',
          json_build_object('option_code', v_code));

  return json_build_object(
    'ok', true,
    'option_code', v_dec.option_code,
    'submitted_at', v_dec.submitted_at,
    'duplicate', false
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- helper internal: hitung agregat untuk satu ronde (tanpa identitas)
-- ---------------------------------------------------------------------------
create or replace function public.__round_counts(p_session_id uuid, p_round_no int)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_counts jsonb := jsonb_build_object('A', 0, 'B', 0, 'C', 0, 'D', 0);
begin
  select jsonb_object_agg(x.option_code, x.n) into v_counts
  from (
    select pd.option_code, count(*) as n
    from public.player_decisions pd
    join public.session_rounds r on r.id = pd.session_round_id
    where r.session_id = p_session_id and r.round_no = p_round_no
    group by pd.option_code
  ) x;

  return coalesce(
    jsonb_build_object('A', 0, 'B', 0, 'C', 0, 'D', 0) || v_counts,
    jsonb_build_object('A', 0, 'B', 0, 'C', 0, 'D', 0)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- get_live_counts(p_token) — untuk PEMAIN: agregat + status pribadi
-- ---------------------------------------------------------------------------
create or replace function public.get_live_counts(
  p_token text
)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_player  public.players;
  v_session public.game_sessions;
  v_round   public.session_rounds;
  v_counts  jsonb;
  v_participants int;
  v_decided int;
  v_mine text;
begin
  if p_token is null or length(trim(p_token)) <> 64 then
    return json_build_object('error', 'Token pemain tidak valid.', 'code', 'invalid_token');
  end if;

  select p.* into v_player
  from public.player_tokens pt
  join public.players p on p.id = pt.player_id
  where pt.token_hash = encode(sha256(convert_to(trim(p_token), 'UTF8')), 'hex');

  if v_player is null or v_player.is_eliminated then
    return json_build_object('error', 'Sesi pemain tidak ditemukan.', 'code', 'player_not_found');
  end if;

  select * into v_session from public.game_sessions where id = v_player.session_id;
  select * into v_round
  from public.session_rounds
  where session_id = v_session.id and round_no = v_session.active_round_no;

  v_counts  := public.__round_counts(v_session.id, v_session.active_round_no);
  v_decided := (select coalesce((v_counts ->> 'A')::int, 0) + (v_counts ->> 'B')::int
                + (v_counts ->> 'C')::int + (v_counts ->> 'D')::int);

  select count(*) into v_participants
  from public.players
  where session_id = v_session.id and not is_eliminated;

  select pd.option_code into v_mine
  from public.player_decisions pd
  where pd.player_id = v_player.id and pd.session_round_id = v_round.id;

  return json_build_object(
    'round_no', v_session.active_round_no,
    'phase', v_session.active_phase,
    'counts', v_counts,
    'decided', v_decided,
    'participants', v_participants,
    'my_option', v_mine
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_live_counts(p_token) — untuk MODERATOR: agregat + jumlah peserta/status
-- ---------------------------------------------------------------------------
create or replace function public.mod_live_counts(p_token text)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
  v_counts  jsonb;
  v_pending int;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;

  v_counts  := public.__round_counts(v_session.id, v_session.active_round_no);
  select count(*) into v_pending
  from public.players p
  where p.session_id = v_session.id
    and not p.is_eliminated
    and not exists (
      select 1 from public.player_decisions pd
      join public.session_rounds r on r.id = pd.session_round_id
      where pd.player_id = p.id and r.round_no = v_session.active_round_no
    );

  return json_build_object(
    'round_no', v_session.active_round_no,
    'phase', v_session.active_phase,
    'counts', v_counts,
    'pending', v_pending,
    'participants', (
      select count(*) from public.players where session_id = v_session.id and not is_eliminated
    ),
    'timer_ends_at', v_session.timer_ends_at
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_advance_phase v2 — sama seperti 0005, plus:
--   * saat masuk fase 'lock' → tandai semua keputusan ronde sebagai locked
-- ---------------------------------------------------------------------------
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

    v_next_case := v_plan -> (v_session.active_round_no);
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

  -- memasuki fase lock: tandai semua keputusan ronde ini sebagai locked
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

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'phase.changed',
          jsonb_build_object('from', v_session.active_phase, 'to', v_next, 'round_no', v_session.active_round_no));

  perform public.__sync_game_state(v_session.id);
  return json_build_object('ok', true, 'status', 'running', 'phase', v_next, 'round_no', v_session.active_round_no);
end;
$$;

revoke execute on function public.__round_counts from anon, authenticated;
grant execute on function public.submit_decision to anon;
grant execute on function public.get_live_counts to anon;
grant execute on function public.mod_live_counts to anon;
grant execute on function public.mod_advance_phase to anon;
