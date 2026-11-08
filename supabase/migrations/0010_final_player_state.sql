-- ============================================================================
-- WORK & FAITH — Migration 0010: get_player_state v5 (hotfix definitif)
-- Strategi anti-cache:
--  1. Logika inti dipindah ke NAMA BARU  get_player_state_v5  → OID prima,
--     sehingga tak ada sesi pooler yang memegang compiled cache versi lama.
--  2. get_player_state  menjadi pembungkus language-sql tipis yang delegasi
--     ke v5 — pembungkus sql-language tidak punya compiled-state plpgsql.
--  3. Response v5 membawa kunci  debug_ver:"v5"  sebagai bukti versi dieksekusi.
-- Menimpa seluruh versi sebelumnya (0005 v2 / 0007 v3 / 0008-0009 v4).
-- Jalankan: (1) drop get_player_state lama; (2) file ini; (3) notify reload.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- inti: get_player_state_v5
-- ---------------------------------------------------------------------------
create or replace function public.get_player_state_v5(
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
  v_has_tx  boolean := false;
  v_include_content boolean := false;
  v_include_options boolean := false;
  v_include_wisdom  boolean := false;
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
  v_include_wisdom  := v_session.active_phase = 'wisdom';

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
    -- record PL/pgSQL tak ber-assign bila SELECT INTO tidak menemukan baris:
    -- gunakan FOUND agar null-check selalu aman (hindari error 55000)
    v_has_tx := found;
  end if;

  return json_build_object(
    'debug_ver', 'v5',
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
    case when v_has_tx then json_build_object(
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
    'wisdom',
    case when v_include_wisdom and v_case is not null then json_build_object(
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
-- get_player_state = pembungkus tipis language-sql → delegasi ke v5
-- ---------------------------------------------------------------------------
create or replace function public.get_player_state(p_token text)
returns json
language sql
stable
security definer
set search_path = public
as $$
  select public.get_player_state_v5(p_token);
$$;

grant execute on function public.get_player_state_v5 to anon;
grant execute on function public.get_player_state to anon;
