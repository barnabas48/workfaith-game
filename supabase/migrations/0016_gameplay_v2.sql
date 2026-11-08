-- ============================================================================
-- WORK & FAITH — Migration 0016: Gameplay v2 (timer 90s + ubah jawaban + live stats)
-- 1) __auto_lock_expired()  : saat phase 'decision' & timer habis → AUTO maju
--                             ke 'lock' (dipicu polling mod/pemain, idempoten)
-- 2) mod_create_session v2  : default initial_capital 50, decision_timer 90
-- 3) submit_decision v2     : pemain BOLEH mengganti pilihan selama belum lock
-- 4) mod_live_counts v2     : volatile + auto-lock saat timer habis
-- 5) get_player_state v7+   : volatile + auto-lock (lihat bagian akhir file)
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1) helper internal auto-lock (VOLATILE — menulis)
-- ---------------------------------------------------------------------------
drop function if exists public.__auto_lock_expired();
create function public.__auto_lock_expired()
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_s        public.game_sessions;
  v_round_id uuid;
begin
  select gs.* into v_s from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_s is null then
    return;
  end if;

  -- hanya aksi bila fase decision, timer actif, dan waktu telah habis
  if v_s.status = 'running'
     and v_s.active_phase = 'decision'
     and v_s.timer_ends_at is not null
     and now() > v_s.timer_ends_at
  then
    select r.id into v_round_id
    from public.session_rounds r
    where r.session_id = v_s.id and r.round_no = v_s.active_round_no;

    update public.game_sessions
    set active_phase = 'lock', timer_ends_at = null, updated_at = now()
    where id = v_s.id;

    -- pengaman idempoten: scalar select into (zero-row => NULL) + FOUND cek
    if found then
      update public.player_decisions
      set status = 'locked'
      where session_round_id = v_round_id and status = 'submitted';
    end if;

    insert into public.game_events (session_id, event_type, payload)
    values (v_s.id, 'decision.auto_locked',
            jsonb_build_object('round_no', v_s.active_round_no));

    perform public.__sync_game_state(v_s.id);
  end if;
end;
$$;

revoke execute on function public.__auto_lock_expired() from public;

-- ---------------------------------------------------------------------------
-- 2) mod_create_session v2 — default capital 50, timer decision 90 detik
-- ---------------------------------------------------------------------------
drop function if exists public.mod_create_session(text, jsonb);
create or replace function public.mod_create_session(
  p_token  text,
  p_config jsonb default null
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid. Silakan login ulang.', 'code', 'bad_token');
  end if;

  insert into public.game_sessions (code, moderator_id, status, config)
  values (
    public.generate_session_code(),
    (select id from public.moderators order by created_at limit 1),
    'lobby',
    jsonb_build_object(
      'initial_capital', 50,
      'initial_indicator', 50,
      'max_players', 50,
      'decision_timer_seconds', 90
    ) || coalesce(p_config, '{}'::jsonb)
  )
  returning * into v_session;

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'session.created',
          jsonb_build_object('code', v_session.code, 'config', v_session.config));

  return json_build_object(
    'session_id', v_session.id,
    'code', v_session.code,
    'status', v_session.status,
    'config', v_session.config
  );
end;
$$;

grant execute on function public.mod_create_session(text, jsonb) to anon;
revoke execute on function public.mod_create_session(text, jsonb) from authenticated;

-- ---------------------------------------------------------------------------
-- 3) submit_decision v2 — boleh MENGUBAH pilihan selama fase decision & belum
--    terkunci (§ timer masih berjalan); setelah lock tertutup permanen
-- ---------------------------------------------------------------------------
drop function if exists public.submit_decision(text, text);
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
  v_old     text;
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

  if not found then
    return json_build_object('error', 'Sesi pemain tidak ditemukan. Silakan bergabung ulang.', 'code', 'player_not_found');
  end if;
  if v_player.is_eliminated then
    return json_build_object('error', 'Kamu sudah tereliminasi.', 'code', 'eliminated');
  end if;

  select * into v_session from public.game_sessions where id = v_player.session_id;

  if v_session.status <> 'running' or v_session.active_phase <> 'decision' then
    return json_build_object('error', 'Fase pengiriman keputusan tidak aktif.', 'code', 'phase_closed');
  end if;

  -- waktu server sebagai acuan; setelah lewat, tertutup (§12)
  if v_session.timer_ends_at is not null and now() > v_session.timer_ends_at then
    return json_build_object('error', 'Waktu keputusan sudah habis.', 'code', 'timer_expired');
  end if;

  select * into v_round
  from public.session_rounds
  where session_id = v_session.id and round_no = v_session.active_round_no;

  if not found or v_round.status <> 'active' then
    return json_build_object('error', 'Ronde aktif tidak ditemukan.', 'code', 'round_missing');
  end if;

  select * into v_dec from public.player_decisions
  where player_id = v_player.id and session_round_id = v_round.id;

  if found then
    -- sudah pernah memilih: boleh MENGUBAH selama belum terkunci
    if v_dec.status = 'locked' then
      return json_build_object('error', 'Keputusan sudah terkunci oleh moderator.', 'code', 'locked');
    end if;

    if v_dec.option_code = v_code then
      return json_build_object('ok', true, 'option_code', v_dec.option_code, 'duplicate', true);
    end if;

    v_old := v_dec.option_code;
    update public.player_decisions
    set option_code = v_code, submitted_at = now(), status = 'submitted'
    where id = v_dec.id
    returning * into v_dec;

    insert into public.game_events (session_id, player_id, round_no, event_type, payload)
    values (v_session.id, v_player.id, v_round.round_no, 'decision.changed',
            jsonb_build_object('from', v_old, 'to', v_code));

    return json_build_object('ok', true, 'option_code', v_dec.option_code, 'submitted_at', v_dec.submitted_at, 'changed', true);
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

grant execute on function public.submit_decision(text, text) to anon;
revoke execute on function public.submit_decision(text, text) from authenticated;

-- ---------------------------------------------------------------------------
-- 4) mod_live_counts v2 — VOLATILE + auto-lock otomatis via polling mod
-- ---------------------------------------------------------------------------
drop function if exists public.mod_live_counts(text);
create or replace function public.mod_live_counts(p_token text)
returns json
language plpgsql
volatile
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

  -- auto-lock: bila decision timer habis, kunci sekarang (idempoten)
  perform public.__auto_lock_expired();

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

grant execute on function public.mod_live_counts(text) to anon;
revoke execute on function public.mod_live_counts(text) from authenticated;

-- ---------------------------------------------------------------------------
-- 5) get_player_state v7+ — kini VOLATILE (memanggil helper auto-lock);
--    badan identik dengan 0015 (pola FOUND), hanya dua penyesuaian ini
-- ---------------------------------------------------------------------------
-- (badan get_player_state v7 dari 0015, dua perubahan: volatile + auto-lock)
create or replace function public.get_player_state_v7(
  p_token text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_player   public.players;
  v_session  public.game_sessions;
  v_stats    public.player_stats;
  v_round    public.session_rounds;
  v_found_round boolean := false;
  v_found_case  boolean := false;
  v_case     public.cases;
  v_options  jsonb;
  v_round_json jsonb := null;

  v_has_tx            boolean := false;
  v_tx_option_code    text;
  v_tx_decision_text  text;
  v_tx_cap_before     numeric;
  v_tx_cap_pct        numeric;
  v_tx_cap_after      numeric;
  v_tx_trust_before   numeric;
  v_tx_trust_delta    integer;
  v_tx_trust_after    numeric;
  v_tx_int_before     numeric;
  v_tx_int_delta      integer;
  v_tx_int_after      numeric;
  v_tx_wis_before     numeric;
  v_tx_wis_delta      integer;
  v_tx_wis_after      numeric;
  v_tx_imp_before     numeric;
  v_tx_imp_delta      integer;
  v_tx_imp_after      numeric;

  v_include_content boolean := false;
  v_include_options boolean := false;
  v_include_wisdom  boolean := false;

  v_dbg_round_found  boolean := false;
  v_dbg_case_found   boolean := false;
  v_dbg_case_id      text;
  v_dbg_options_cnt  integer := 0;

  -- probe debug2
  v_cnt_by_session   integer := -1;
  v_cnt_by_round     integer := -2;
  v_cnt_combined     integer := -3;
  v_round_nos        jsonb;
  v_types            jsonb;
begin
  if p_token is null or length(trim(p_token)) <> 64 then
    return json_build_object('error', 'Token pemain tidak valid.', 'code', 'invalid_token');
  end if;

  -- auto-lock: kunci keputusan bila timer decision telah habis
  perform public.__auto_lock_expired();

  select p.* into v_player
  from public.player_tokens pt
  join public.players p on p.id = pt.player_id
  where pt.token_hash = encode(sha256(convert_to(trim(p_token), 'UTF8')), 'hex');
  -- FOUND: cara mengecek baris ter-assign; (composite IS NOT NULL bisa FALSE
  -- walau baris ada, bila sebagian field bernilai null)
  if not found then
    return json_build_object('error', 'Sesi pemain tidak ditemukan. Silakan bergabung ulang.', 'code', 'player_not_found');
  end if;

  select * into v_session from public.game_sessions where id = v_player.session_id;
  select * into v_stats from public.player_stats where player_id = v_player.id;

  -- probe
  select count(*) into v_cnt_by_session from public.session_rounds r where r.session_id = v_session.id;
  select count(*) into v_cnt_by_round   from public.session_rounds r where r.round_no = v_session.active_round_no;
  select count(*) into v_cnt_combined   from public.session_rounds r
    where r.session_id = v_session.id and r.round_no = v_session.active_round_no;
  select coalesce(jsonb_agg(r.round_no), '[]'::jsonb) into v_round_nos
    from public.session_rounds r where r.session_id = v_session.id;
  select jsonb_build_object(
    'round_no_col',        (select pg_typeof(sr.round_no)::text from public.session_rounds sr limit 1),
    'active_round_no_col', (select pg_typeof(gs.active_round_no)::text from public.game_sessions gs limit 1)
  ) into v_types;

  v_include_content := v_session.active_phase in ('reveal', 'information', 'decision', 'lock', 'consequence', 'wisdom');
  v_include_options := v_session.active_phase = 'decision';
  v_include_wisdom  := v_session.active_phase = 'wisdom';

  -- konten ronde aktif sesuai fase — dibangun bertahap
  if v_include_content and v_session.active_round_no > 0 then
    select r.* into v_round from public.session_rounds r
    where r.session_id = v_session.id and r.round_no = v_session.active_round_no;
    v_found_round := found;
    v_dbg_round_found := v_found_round;

    if v_found_round then
      select * into v_case from public.cases where id = v_round.case_id;
      v_found_case := found;
      v_dbg_case_found := v_found_case;
      v_dbg_case_id := v_case.id;

      if v_dbg_case_found then
        if v_session.active_phase = 'reveal' then
          v_round_json := json_build_object(
            'round_no', v_round.round_no,
            'case', json_build_object(
              'id', v_case.id, 'title', v_case.title, 'category', v_case.category
            ),
            'options', null::jsonb
          );
        else
          if v_include_options then
            select json_agg(json_build_object(
              'option_code', cd.option_code,
              'decision_text', cd.decision_text
            ) order by cd.option_code)
            into v_options
            from public.case_decisions cd
            where cd.case_id = v_round.case_id;
            v_dbg_options_cnt := coalesce(jsonb_array_length(v_options), 0);
          end if;

          v_round_json := json_build_object(
            'round_no', v_round.round_no,
            'case', json_build_object(
              'id', v_case.id, 'title', v_case.title, 'category', v_case.category,
              'scenario', v_case.scenario, 'lesson', v_case.lesson, 'reflection', v_case.reflection
            ),
            'options', v_options
          );
        end if;
      end if;
    end if;
  end if;

  -- rincian konsekuensi pribadi
  if v_session.active_phase in ('consequence', 'wisdom', 'next_round') and v_found_round then
    select st.capital_before,  st.capital_percent, st.capital_after,
           st.trust_before,    st.trust_delta,    st.trust_after,
           st.integrity_before, st.integrity_delta, st.integrity_after,
           st.wisdom_before,   st.wisdom_delta,   st.wisdom_after,
           st.impact_before,   st.impact_delta,   st.impact_after,
           st.option_code,
           coalesce(cd.decision_text, '')
    into v_tx_cap_before,  v_tx_cap_pct,     v_tx_cap_after,
         v_tx_trust_before, v_tx_trust_delta, v_tx_trust_after,
         v_tx_int_before,   v_tx_int_delta,   v_tx_int_after,
         v_tx_wis_before,   v_tx_wis_delta,   v_tx_wis_after,
         v_tx_imp_before,   v_tx_imp_delta,   v_tx_imp_after,
         v_tx_option_code,
         v_tx_decision_text
    from public.score_transactions st
    left join public.case_decisions cd on cd.id = st.case_decision_id
    where st.player_id = v_player.id and st.session_round_id = v_round.id;
    v_has_tx := found;
  end if;

  return json_build_object(
    'debug_ver', 'v7',
    'debug', json_build_object(
      'phase',           v_session.active_phase,
      'include_content', v_include_content,
      'include_options', v_include_options,
      'include_wisdom',  v_include_wisdom,
      'round_no',        v_session.active_round_no,
      'round_found',     v_dbg_round_found,
      'case_found',      v_dbg_case_found,
      'case_id',         v_dbg_case_id,
      'options_count',   v_dbg_options_cnt
    ),
    'debug2', json_build_object(
      'by_session', v_cnt_by_session,
      'by_round',   v_cnt_by_round,
      'combined',   v_cnt_combined,
      'round_nos',  v_round_nos,
      'types',      v_types,
      'sess_id',    v_session.id::text
    ),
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
    'round', v_round_json,
    'consequence',
    case when v_has_tx then json_build_object(
      'round_no',         v_session.active_round_no,
      'option_code',      v_tx_option_code,
      'decision_text',    v_tx_decision_text,
      'capital_before',   v_tx_cap_before,
      'capital_percent',  v_tx_cap_pct,
      'capital_after',    v_tx_cap_after,
      'trust_before',     v_tx_trust_before,
      'trust_delta',      v_tx_trust_delta,
      'trust_after',      v_tx_trust_after,
      'integrity_before', v_tx_int_before,
      'integrity_delta',  v_tx_int_delta,
      'integrity_after',  v_tx_int_after,
      'wisdom_before',    v_tx_wis_before,
      'wisdom_delta',     v_tx_wis_delta,
      'wisdom_after',     v_tx_wis_after,
      'impact_before',    v_tx_imp_before,
      'impact_delta',     v_tx_imp_delta,
      'impact_after',     v_tx_imp_after
    ) else null end,
    'wisdom',
    case when v_include_wisdom and v_found_case then json_build_object(
      'round_no',   v_session.active_round_no,
      'case_id',    v_case.id,
      'title',      v_case.title,
      'lesson',     v_case.lesson,
      'reflection', v_case.reflection,
      'biblical_wisdom', coalesce(v_case.biblical_wisdom, '[]'::jsonb)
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



drop function if exists public.get_player_state(text);
create or replace function public.get_player_state(p_token text)
returns json
language sql
security definer
set search_path = public
as $$
  select public.get_player_state_v7(p_token);
$$;

grant execute on function public.get_player_state to anon;
