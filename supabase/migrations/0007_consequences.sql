-- ============================================================================
-- WORK & FAITH — Migration 0007: Consequence & Scoring (Milestone 5)
-- - __apply_round_consequences : skor idempoten untuk satu ronde (audit via
--   score_transactions, unique transaction_key `session:round:player`)
--   * Capital:     new = max(0, old * (1 + capital_percent/100))
--   * Indikator:   new = clamp(old + delta, 0, 100)
--   * Kalah:       Capital=0 ATAU Integrity/Wisdom/Impact=0 (Trust=0 TIDAK fatal)
-- - mod_apply_consequences     : trigger manual oleh moderator (idempoten)
-- - mod_advance_phase v3       : saat masuk fase 'consequence' → skor dijalankan
-- - get_player_state v3        : menambah rincian konsekuensi (sebelum/delta/sesudah)
-- Idempoten: dapat dijalankan ulang tanpa efek ganda.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- helper internal: terapkan konsekuensi semua keputusan pada satu ronde
-- ---------------------------------------------------------------------------
create or replace function public.__apply_round_consequences(
  p_session_id uuid,
  p_round_no   integer
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_round     public.session_rounds;
  rec         record;
  v_key       text;
  v_cap_after   numeric;
  v_trust_after numeric;
  v_int_after   numeric;
  v_wis_after   numeric;
  v_imp_after   numeric;
  v_elim_now    boolean;
  v_scored      integer := 0;
  v_new_elim    text[]  := '{}'::text[];
begin
  select * into v_round
  from public.session_rounds
  where session_id = p_session_id and round_no = p_round_no;

  if v_round is null then
    return json_build_object('ok', false, 'error', 'Ronde tidak ditemukan.', 'code', 'round_missing');
  end if;

  for rec in
    select pd.player_id,
           pd.option_code,
           cd.id              as case_decision_id,
           cd.capital_percent,
           cd.trust_delta,
           cd.integrity_delta,
           cd.wisdom_delta,
           cd.impact_delta,
           ps.capital         as cap_before,
           ps.trust           as trust_before,
           ps.integrity       as int_before,
           ps.wisdom          as wis_before,
           ps.impact          as imp_before,
           pl.is_eliminated   as was_eliminated,
           pl.nickname
    from public.player_decisions pd
    join public.case_decisions cd
      on cd.case_id = v_round.case_id and cd.option_code = pd.option_code
    join public.player_stats ps on ps.player_id = pd.player_id
    join public.players pl on pl.id = pd.player_id
    where pd.session_round_id = v_round.id
  loop
    v_key := p_session_id::text || ':' || p_round_no::text || ':' || rec.player_id::text;

    -- idempotensi: pemain ini sudah dihitung untuk ronde ini
    if exists (select 1 from public.score_transactions st where st.transaction_key = v_key) then
      continue;
    end if;

    -- rumus skor server-side (spec §10)
    v_cap_after   := greatest(0, round(rec.cap_before * (1 + rec.capital_percent / 100.0), 2));
    v_trust_after := least(100, greatest(0, rec.trust_before + rec.trust_delta));
    v_int_after   := least(100, greatest(0, rec.int_before + rec.integrity_delta));
    v_wis_after   := least(100, greatest(0, rec.wis_before + rec.wisdom_delta));
    v_imp_after   := least(100, greatest(0, rec.imp_before + rec.impact_delta));

    -- Trust=0 TIDAK fatal; Capital=0 atau Integrity/Wisdom/Impact=0 = eliminasi
    v_elim_now :=
      v_cap_after <= 0 or v_int_after <= 0 or v_wis_after <= 0 or v_imp_after <= 0;

    insert into public.score_transactions (
      transaction_key, player_id, session_round_id, case_decision_id, option_code,
      capital_before, capital_percent, capital_after,
      trust_before, trust_delta, trust_after,
      integrity_before, integrity_delta, integrity_after,
      wisdom_before, wisdom_delta, wisdom_after,
      impact_before, impact_delta, impact_after,
      trigger_source
    ) values (
      v_key, rec.player_id, v_round.id, rec.case_decision_id, rec.option_code,
      rec.cap_before, rec.capital_percent, v_cap_after,
      rec.trust_before, rec.trust_delta, v_trust_after,
      rec.int_before, rec.integrity_delta, v_int_after,
      rec.wis_before, rec.wisdom_delta, v_wis_after,
      rec.imp_before, rec.impact_delta, v_imp_after,
      'db_function'
    );

    update public.player_stats
    set capital       = v_cap_after,
        trust         = v_trust_after,
        integrity     = v_int_after,
        wisdom        = v_wis_after,
        impact        = v_imp_after,
        eliminated_at = case when v_elim_now then coalesce(eliminated_at, now()) else eliminated_at end,
        updated_at    = now()
    where player_id = rec.player_id;

    update public.players
    set is_eliminated = is_eliminated or v_elim_now
    where id = rec.player_id;

    if v_elim_now and not rec.was_eliminated then
      v_new_elim := array_append(v_new_elim, rec.nickname);
      insert into public.game_events (session_id, player_id, round_no, event_type, payload)
      values (p_session_id, rec.player_id, p_round_no, 'player.eliminated',
              jsonb_build_object('nickname', rec.nickname));
    end if;

    v_scored := v_scored + 1;
  end loop;

  if v_scored > 0 then
    insert into public.game_events (session_id, round_no, event_type, payload)
    values (p_session_id, p_round_no, 'consequence.applied',
            jsonb_build_object(
              'scored', v_scored,
              'newly_eliminated', to_jsonb(v_new_elim),
              'eliminated_count', coalesce(array_length(v_new_elim, 1), 0)));
  end if;

  return json_build_object(
    'ok', true,
    'scored', v_scored,
    'newly_eliminated_count', coalesce(array_length(v_new_elim, 1), 0)
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_apply_consequences(p_token) — trigger manual (idempoten)
-- ---------------------------------------------------------------------------
create or replace function public.mod_apply_consequences(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;
  if v_session.status not in ('running', 'paused') then
    return json_build_object('error', 'Sesi tidak sedang berjalan.', 'code', 'not_running');
  end if;
  if v_session.active_phase is distinct from 'consequence' then
    return json_build_object('error', 'Skor hanya diterapkan saat fase Consequence.', 'code', 'not_consequence');
  end if;

  return public.__apply_round_consequences(v_session.id, v_session.active_round_no);
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_advance_phase v3 — tambah scoring otomatis saat masuk fase 'consequence'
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

-- ---------------------------------------------------------------------------
-- get_player_state v3 — konsekuensi (sebelum/delta/sesudah) saat fase
-- consequence/wisdom/next_round + konten kasus tetap tampil
-- ---------------------------------------------------------------------------
create or replace function public.get_player_state(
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
  v_stats   public.player_stats;
  v_round   public.session_rounds;
  v_case    public.cases;
  v_options jsonb;
  v_tx      record;
  v_include_content boolean := false;
  v_include_options boolean := false;
begin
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

  select * into v_session from public.game_sessions where id = v_player.session_id;
  select * into v_stats from public.player_stats where player_id = v_player.id;

  v_include_content := v_session.active_phase in ('reveal', 'information', 'decision', 'lock', 'consequence', 'wisdom');
  v_include_options := v_session.active_phase = 'decision';

  if v_include_content and v_session.active_round_no > 0 then
    select r.* into v_round from public.session_rounds r
    where r.session_id = v_session.id and r.round_no = v_session.active_round_no;
    if v_round is not null then
      select * into v_case from public.cases where id = v_round.case_id;
    end if;

    if v_include_options then
      select json_agg(json_build_object(
        'option_code', cd.option_code,
        'decision_text', cd.decision_text
      ) order by cd.option_code)
      into v_options
      from public.case_decisions cd
      where cd.case_id = v_round.case_id;
      -- konsekuensi TIDAK disertakan — pemain tidak boleh melihat bobot (§5)
    end if;
  end if;

  -- rincian konsekuensi pribadi (hanya milik pemain ini)
  if v_session.active_phase in ('consequence', 'wisdom', 'next_round') and v_round is not null then
    select st.capital_before, st.capital_percent, st.capital_after,
           st.trust_before, st.trust_delta, st.trust_after,
           st.integrity_before, st.integrity_delta, st.integrity_after,
           st.wisdom_before, st.wisdom_delta, st.wisdom_after,
           st.impact_before, st.impact_delta, st.impact_after,
           st.option_code, coalesce(cd.decision_text, '') as decision_text
    into v_tx
    from public.score_transactions st
    left join public.case_decisions cd on cd.id = st.case_decision_id
    where st.player_id = v_player.id and st.session_round_id = v_round.id;
  end if;

  return json_build_object(
    'player',
    json_build_object(
      'id', v_player.id,
      'session_id', v_player.session_id,
      'nickname', v_player.nickname,
      'is_eliminated', v_player.is_eliminated
    ),
    'session',
    json_build_object(
      'id',      v_session.id,
      'code',    v_session.code,
      'status',  v_session.status,
      'active_phase', v_session.active_phase,
      'active_round_no', v_session.active_round_no,
      'round_count', coalesce(jsonb_array_length(v_session.config -> 'case_ids'), 0),
      'timer_ends_at', v_session.timer_ends_at
    ),
    'round',
    case when v_include_content and v_case is not null then json_build_object(
      'round_no', v_round.round_no,
      'case', case
        when v_session.active_phase = 'reveal' then
          json_build_object('id', v_case.id, 'title', v_case.title, 'category', v_case.category)
        else
          json_build_object('id', v_case.id, 'title', v_case.title, 'category', v_case.category,
                            'scenario', v_case.scenario, 'lesson', v_case.lesson, 'reflection', v_case.reflection)
      end,
      'options', v_options
    ) else null end,
    'consequence',
    case when v_tx is not null then json_build_object(
      'round_no',       v_session.active_round_no,
      'option_code',    v_tx.option_code,
      'decision_text',  v_tx.decision_text,
      'capital_before', v_tx.capital_before,
      'capital_percent', v_tx.capital_percent,
      'capital_after',  v_tx.capital_after,
      'trust_before',   v_tx.trust_before,
      'trust_delta',    v_tx.trust_delta,
      'trust_after',    v_tx.trust_after,
      'integrity_before', v_tx.integrity_before,
      'integrity_delta',  v_tx.integrity_delta,
      'integrity_after',  v_tx.integrity_after,
      'wisdom_before',  v_tx.wisdom_before,
      'wisdom_delta',   v_tx.wisdom_delta,
      'wisdom_after',   v_tx.wisdom_after,
      'impact_before',  v_tx.impact_before,
      'impact_delta',   v_tx.impact_delta,
      'impact_after',   v_tx.impact_after
    ) else null end,
    'stats',
    json_build_object(
      'capital',   coalesce(v_stats.capital, 0),
      'trust',     coalesce(v_stats.trust, 0),
      'integrity', coalesce(v_stats.integrity, 0),
      'wisdom',    coalesce(v_stats.wisdom, 0),
      'impact',    coalesce(v_stats.impact, 0)
    )
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- grant & locks
-- ---------------------------------------------------------------------------
revoke execute on function public.__apply_round_consequences from anon, authenticated;
revoke execute on function public.mod_apply_consequences from anon, authenticated;
grant execute on function public.mod_apply_consequences to anon;
grant execute on function public.mod_advance_phase to anon;
grant execute on function public.get_player_state to anon;
