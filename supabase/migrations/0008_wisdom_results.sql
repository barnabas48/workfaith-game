-- ============================================================================
-- WORK & FAITH — Migration 0008: Biblical Wisdom + Results (Milestone 6)
-- - get_player_state v4 : fase wisdom mengirim konten Biblical Wisdom kasus
-- - get_session_results : ringkasan akhir sesi untuk pemain (papan peringkat,
--                         tanpa pilihan individual pemain lain — §5)
-- - mod_session_results : ringkasan akhir untuk moderator (agregat + detail
--                         per pemain diperbolehkan bagi moderator jika config
--                         moderator_sees_individual = true, default false)
-- Idempoten: dapat dijalankan ulang.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- get_player_state v4 — menambah modul wisdom pada fase 'wisdom'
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

  -- rincian konsekuensi pribadi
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
-- get_session_results(p_token) — pemain: papan peringkat milik sendiri +
-- agregat; hanya menampilkan rank, skor, dan status eliminasi global.
-- Bisa dipanggil saat sesi completed/ended, atau juga berjalan (snapshot).
-- ---------------------------------------------------------------------------
create or replace function public.get_session_results(p_token text)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_player  public.players;
  v_session public.game_sessions;
  v_board   jsonb;
  v_alive   int;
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

  -- ranking: pemain yang masih bertahan dulu (capital desc), lalu yang tereliminasi
  select coalesce(json_agg(x.* order by x.rank), '[]'::jsonb)::jsonb into v_board
  from (
    select
      ps.player_id,
      pl.nickname,
      ps.capital,
      ps.trust,
      ps.integrity,
      ps.wisdom,
      ps.impact,
      pl.is_eliminated,
      row_number() over (
        order by pl.is_eliminated asc, ps.capital desc, ps.trust desc, ps.wisdom desc, pl.joined_at asc
      ) as rank
    from public.player_stats ps
    join public.players pl on pl.id = ps.player_id
    where pl.session_id = v_session.id
  ) x;

  select count(*) into v_alive
  from public.players
  where session_id = v_session.id and not is_eliminated;

  return json_build_object(
    'session',
    json_build_object(
      'code',    v_session.code,
      'status',  v_session.status,
      'round_count', coalesce(jsonb_array_length(v_session.config -> 'case_ids'), 0),
      'completed_rounds', greatest(v_session.active_round_no, 0)
    ),
    'me',
    json_build_object(
      'nickname', v_player.nickname,
      'is_eliminated', v_player.is_eliminated
    ),
    'alive', v_alive,
    'total', (select count(*) from public.players where session_id = v_session.id),
    'leaderboard', v_board
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_session_results(p_token) — moderator: sama + periode jumlah keputusan
-- per opsi per ronde (agregat, tanpa identitas pemain lain) + daftar pemain.
-- ---------------------------------------------------------------------------
create or replace function public.mod_session_results(p_token text)
returns json
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
  v_rounds  jsonb;
  rec       record;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;

  -- agregat pilihan per ronde untuk semua ronde yang sudah dijalankan
  v_rounds := '[]'::jsonb;
  for rec in
    select r.round_no,
           r.case_id,
           c.title,
           jsonb_object_agg(pd.option_code, pd.n) as counts
    from public.session_rounds r
    join public.cases c on c.id = r.case_id
    join (
      select pd.session_round_id, pd.option_code, count(*) as n
      from public.player_decisions pd
      group by pd.session_round_id, pd.option_code
    ) pd on pd.session_round_id = r.id
    where r.session_id = v_session.id
    group by r.round_no, r.case_id, c.title
    order by r.round_no
  loop
    v_rounds := v_rounds || jsonb_build_array(jsonb_build_object(
      'round_no', rec.round_no,
      'case_id',  rec.case_id,
      'title',    rec.title,
      'counts',   rec.counts
    ));
  end loop;

  return json_build_object(
    'session',
    json_build_object(
      'code',    v_session.code,
      'status',  v_session.status,
      'completed_rounds', greatest(v_session.active_round_no, 0)
    ),
    'leaderboard',
    (
      select coalesce(json_agg(x.* order by x.rank), '[]'::jsonb)::jsonb from (
        select ps.player_id, pl.nickname, ps.capital, ps.trust, ps.integrity,
               ps.wisdom, ps.impact, pl.is_eliminated,
               row_number() over (
                 order by pl.is_eliminated asc, ps.capital desc, ps.trust desc, ps.wisdom desc, pl.joined_at asc
               ) as rank
        from public.player_stats ps
        join public.players pl on pl.id = ps.player_id
        where pl.session_id = v_session.id
      ) x
    ),
    'round_counts', v_rounds
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- grant & locks
-- ---------------------------------------------------------------------------
grant execute on function public.get_session_results to anon;
grant execute on function public.mod_session_results to anon;
grant execute on function public.get_player_state to anon;
