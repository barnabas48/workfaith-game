-- ============================================================================
-- WORK & FAITH — Migration 0015: get_player_state FINAL (FOUND fix)
-- Tujuan murni diagnostik: fungsi yang dijalankan via REST mengembalikan
-- round_found:false, sedangkan predikat identik via REST tabel = DETAK.
-- debug2 mengukur dari DALAM fungsi (konteks eksekusi identik):
--   by_session : count(session_rounds WHERE session_id = v_session.id)
--   by_round   : count(WHERE round_no = v_session.active_round_no)
--   combined   : count(dengan KEDUA syarat — query asli fungsi)
--   round_nos  : daftar nilai round_no yang tersimpan (per sesi)
--   types      : pg_typeof kolom round_no & active_round_no
--   sess_id    : nilai v_session.id sebagai teks
-- Jalankan: (1) drop v7; (2) file ini; (3) notify pgrst reload.
-- ============================================================================

create or replace function public.get_player_state_v7(
  p_token text
)
returns json
language plpgsql
stable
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

-- ---------------------------------------------------------------------------
-- get_player_state = pembungkus language-sql -> v7 (re-pin, OID baru)
-- ---------------------------------------------------------------------------
create or replace function public.get_player_state(p_token text)
returns json
language sql
stable
security definer
set search_path = public
as $$
  select public.get_player_state_v7(p_token);
$$;

grant execute on function public.get_player_state_v7 to anon;
grant execute on function public.get_player_state to anon;
