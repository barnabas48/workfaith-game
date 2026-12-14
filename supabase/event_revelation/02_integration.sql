
-- Event Revelation integration: opt-in only for new sessions.
ALTER TABLE public.game_sessions DROP CONSTRAINT game_sessions_active_phase_check;
ALTER TABLE public.game_sessions ADD CONSTRAINT game_sessions_active_phase_check CHECK(active_phase IN ('reveal','information','decision','lock','consequence','event_revelation','wisdom','next_round'));

CREATE OR REPLACE FUNCTION public.__wf_event_evaluate(p_session_id uuid,p_round_no integer) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE rid uuid; enabled boolean;
BEGIN
 SELECT (config->>'event_revelation_enabled'='true') INTO enabled FROM public.game_sessions WHERE id=p_session_id FOR UPDATE;
 IF enabled IS DISTINCT FROM true THEN RETURN false; END IF;
 SELECT id INTO rid FROM public.session_rounds WHERE session_id=p_session_id AND round_no=p_round_no;
 IF rid IS NULL THEN RAISE EXCEPTION 'Round missing'; END IF;
 IF EXISTS(SELECT 1 FROM public.round_event_batches WHERE session_round_id=rid) THEN
  RETURN EXISTS(SELECT 1 FROM public.round_event_batches WHERE session_round_id=rid AND status='pending');
 END IF;
 INSERT INTO public.round_event_batches(session_round_id) VALUES(rid);
 WITH snapshots AS (
 SELECT pl.id player_id, jsonb_build_object('capital',ps.capital,'trust',ps.trust,'integrity',ps.integrity,'wisdom',ps.wisdom,'impact',ps.impact) stats
 FROM public.players pl JOIN public.player_stats ps ON ps.player_id=pl.id
 WHERE pl.session_id=p_session_id AND NOT pl.is_eliminated
 AND least(ps.capital,ps.trust,ps.integrity,ps.wisdom,ps.impact)>0
 AND EXISTS(SELECT 1 FROM public.score_transactions st WHERE st.player_id=pl.id AND st.session_round_id=rid)
 ), candidates AS (
 SELECT s.*,d.code,d.kind,d.tier,d.indicator,to_jsonb(d) snapshot,
 CASE WHEN d.kind='crisis' THEN 100-(s.stats->>d.indicator)::numeric ELSE (s.stats->>d.indicator)::numeric END severity
 FROM snapshots s CROSS JOIN public.stat_event_definitions d
 WHERE NOT EXISTS(SELECT 1 FROM public.player_stat_events e WHERE e.player_id=s.player_id AND e.event_code=d.code)
 AND NOT (d.tier='minor' AND EXISTS(SELECT 1 FROM public.player_stat_events e WHERE e.player_id=s.player_id AND e.event_code=d.indicator||'_'||d.kind||'_major'))
 AND (
 (d.kind='achievement' AND p_round_no>=3 AND NOT EXISTS(SELECT 1 FROM jsonb_each_text(s.stats) j WHERE j.value::numeric<d.threshold))
 OR (d.kind='blessing' AND p_round_no>=3 AND (s.stats->>d.indicator)::numeric>=d.threshold AND
 (d.indicator<>'capital' OR EXISTS(SELECT 1 FROM public.score_transactions st JOIN public.case_decisions cd ON cd.id=st.case_decision_id WHERE st.player_id=s.player_id AND coalesce(cd.capital_delta,cd.capital_percent)>0)))
 OR (d.kind='crisis' AND (s.stats->>d.indicator)::numeric<=d.threshold)
 )
 ), ranked AS (
 SELECT *,row_number() OVER(PARTITION BY player_id,kind ORDER BY (tier='major') DESC,severity DESC NULLS LAST,array_position(ARRAY['capital','trust','integrity','wisdom','impact'],indicator),code) rn FROM candidates
 )
 INSERT INTO public.player_stat_events(session_round_id,player_id,event_code,event_snapshot,qualification_stats)
 SELECT rid,player_id,code,snapshot,stats FROM ranked WHERE rn=1;
 IF NOT FOUND THEN UPDATE public.round_event_batches SET status='applied',applied_at=now() WHERE session_round_id=rid; RETURN false; END IF;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.__wf_event_evaluate(uuid,integer) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.__wf_event_payload(p_round_id uuid,p_player_id uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT jsonb_build_object('ok',true,'batch_status',b.status,'round_no',sr.round_no,
 'groups',coalesce((SELECT jsonb_agg(to_jsonb(g) ORDER BY g.kind,g.event_code) FROM (
 SELECT e.event_code,e.event_snapshot->>'kind' kind,e.event_snapshot->>'tier' tier,e.event_snapshot->>'title' title,e.event_snapshot->>'narrative' narrative,
 e.event_snapshot->>'reference' reference,
 jsonb_build_object('capital',e.event_snapshot->'capital_delta','trust',e.event_snapshot->'trust_delta','integrity',e.event_snapshot->'integrity_delta','wisdom',e.event_snapshot->'wisdom_delta','impact',e.event_snapshot->'impact_delta') nominal_delta,
 (e.event_snapshot->>'loss_reduction_pct')::int loss_reduction_pct,(e.event_snapshot->>'loss_cap')::int loss_cap,
 jsonb_agg(jsonb_build_object('player_id',pl.id,'nickname',pl.nickname) ORDER BY pl.nickname,pl.id) players
 FROM public.player_stat_events e JOIN public.players pl ON pl.id=e.player_id AND pl.session_id=sr.session_id
 WHERE e.session_round_id=b.session_round_id GROUP BY e.event_code,e.event_snapshot
 ) g),'[]'::jsonb),
 'personal', (SELECT jsonb_build_object('stats_before',t.stats_before,'stats_after',t.stats_after) FROM public.player_event_transactions t WHERE t.session_round_id=b.session_round_id AND t.player_id=p_player_id))
 FROM public.round_event_batches b JOIN public.session_rounds sr ON sr.id=b.session_round_id WHERE b.session_round_id=p_round_id
$$;
REVOKE ALL ON FUNCTION public.__wf_event_payload(uuid,uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.mod_get_round_events(p_token text,p_session_id uuid,p_round_no integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE rid uuid;
BEGIN
 IF public.mod_verify(p_token) IS DISTINCT FROM true THEN RETURN jsonb_build_object('error','Token moderator tidak valid','code','bad_token'); END IF;
 SELECT sr.id INTO rid FROM public.session_rounds sr JOIN public.game_sessions gs ON gs.id=sr.session_id
 WHERE gs.id=p_session_id AND gs.id=(SELECT id FROM public.game_sessions ORDER BY created_at DESC LIMIT 1) AND gs.active_round_no=p_round_no AND sr.round_no=p_round_no AND gs.active_phase='event_revelation';
 IF rid IS NULL THEN RETURN jsonb_build_object('error','Fase atau ronde tidak cocok','code','stale_round'); END IF;
 RETURN coalesce(public.__wf_event_payload(rid),jsonb_build_object('error','Event belum tersedia'));
END $$;
REVOKE ALL ON FUNCTION public.mod_get_round_events(text,uuid,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_get_round_events(text,uuid,integer) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.mod_apply_round_events(p_token text,p_session_id uuid,p_round_no integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE gs public.game_sessions; rid uuid; batch public.round_event_batches; rec record; before_stats jsonb; after_stats jsonb; eliminated boolean; n integer:=0;
BEGIN
 IF public.mod_verify(p_token) IS DISTINCT FROM true THEN RETURN jsonb_build_object('error','Token moderator tidak valid','code','bad_token'); END IF;
 SELECT * INTO gs FROM public.game_sessions WHERE id=p_session_id AND id=(SELECT id FROM public.game_sessions ORDER BY created_at DESC LIMIT 1) FOR UPDATE;
 IF NOT FOUND OR gs.active_round_no<>p_round_no OR gs.active_phase IS DISTINCT FROM 'event_revelation' OR gs.status<>'running' THEN RETURN jsonb_build_object('error','Sesi atau ronde tidak cocok','code','stale_round'); END IF;
 SELECT id INTO rid FROM public.session_rounds WHERE session_id=gs.id AND round_no=p_round_no;
 SELECT * INTO batch FROM public.round_event_batches WHERE session_round_id=rid FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('error','Batch belum tersedia'); END IF;
 IF batch.status='applied' THEN RETURN jsonb_build_object('ok',true,'already_applied',true); END IF;
 FOR rec IN SELECT e.player_id,
 sum((e.event_snapshot->>'capital_delta')::numeric) c,sum((e.event_snapshot->>'trust_delta')::numeric) t,
 sum((e.event_snapshot->>'integrity_delta')::numeric) i,sum((e.event_snapshot->>'wisdom_delta')::numeric) w,sum((e.event_snapshot->>'impact_delta')::numeric) m
 FROM public.player_stat_events e JOIN public.players pl ON pl.id=e.player_id AND pl.session_id=gs.id
 WHERE e.session_round_id=rid GROUP BY e.player_id ORDER BY e.player_id
 LOOP
 SELECT jsonb_build_object('capital',ps.capital,'trust',ps.trust,'integrity',ps.integrity,'wisdom',ps.wisdom,'impact',ps.impact) INTO before_stats FROM public.player_stats ps JOIN public.players pl ON pl.id=ps.player_id WHERE ps.player_id=rec.player_id AND NOT pl.is_eliminated FOR UPDATE OF ps;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recipient unavailable'; END IF;
 after_stats:=jsonb_build_object('capital',least(100,greatest(0,(before_stats->>'capital')::numeric+rec.c)),'trust',least(100,greatest(0,(before_stats->>'trust')::numeric+rec.t)),'integrity',least(100,greatest(0,(before_stats->>'integrity')::numeric+rec.i)),'wisdom',least(100,greatest(0,(before_stats->>'wisdom')::numeric+rec.w)),'impact',least(100,greatest(0,(before_stats->>'impact')::numeric+rec.m)));
 SELECT EXISTS(SELECT 1 FROM jsonb_each_text(after_stats) j WHERE j.value::numeric<=0) INTO eliminated;
 INSERT INTO public.player_event_transactions(session_round_id,player_id,stats_before,stats_after) VALUES(rid,rec.player_id,before_stats,after_stats);
 UPDATE public.player_stats SET capital=(after_stats->>'capital')::numeric,trust=(after_stats->>'trust')::numeric,integrity=(after_stats->>'integrity')::numeric,wisdom=(after_stats->>'wisdom')::numeric,impact=(after_stats->>'impact')::numeric,eliminated_at=CASE WHEN eliminated THEN coalesce(eliminated_at,now()) ELSE eliminated_at END,updated_at=now() WHERE player_id=rec.player_id;
 UPDATE public.players SET is_eliminated=is_eliminated OR eliminated WHERE id=rec.player_id;
 IF eliminated THEN INSERT INTO public.game_events(session_id,player_id,round_no,event_type,payload) VALUES(gs.id,rec.player_id,p_round_no,'player.eliminated',jsonb_build_object('source','stat_event')); END IF;
 UPDATE public.player_stat_events e SET applied_at=now(),applied_delta=jsonb_build_object('capital',e.event_snapshot->'capital_delta','trust',e.event_snapshot->'trust_delta','integrity',e.event_snapshot->'integrity_delta','wisdom',e.event_snapshot->'wisdom_delta','impact',e.event_snapshot->'impact_delta') WHERE e.session_round_id=rid AND e.player_id=rec.player_id;
 IF NOT eliminated AND p_round_no<coalesce(jsonb_array_length(gs.config->'case_ids'),0) THEN
 INSERT INTO public.player_event_effects(event_id,target_round_no,loss_reduction_pct,loss_cap)
 SELECT id,p_round_no+1,(event_snapshot->>'loss_reduction_pct')::int,(event_snapshot->>'loss_cap')::int FROM public.player_stat_events WHERE session_round_id=rid AND player_id=rec.player_id AND ((event_snapshot->>'loss_reduction_pct')::int>0 OR event_snapshot->>'loss_cap' IS NOT NULL);
 END IF;
 n:=n+1;
 END LOOP;
 UPDATE public.round_event_batches SET status='applied',applied_at=now() WHERE session_round_id=rid;
 INSERT INTO public.game_events(session_id,round_no,event_type,payload) VALUES(gs.id,p_round_no,'stat_events.applied',jsonb_build_object('players',n));
 PERFORM public.__sync_game_state(gs.id);
 RETURN jsonb_build_object('ok',true,'applied',n);
END $$;
REVOKE ALL ON FUNCTION public.mod_apply_round_events(text,uuid,integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.mod_apply_round_events(text,uuid,integer) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.get_player_round_events(p_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE pid uuid; rid uuid; sid uuid; rno int; ph text;
BEGIN
 IF p_token IS NULL OR length(trim(p_token))<>64 THEN RETURN jsonb_build_object('error','Token pemain tidak valid'); END IF;
 SELECT pl.id,gs.id,gs.active_round_no,gs.active_phase INTO pid,sid,rno,ph FROM public.player_tokens pt JOIN public.players pl ON pl.id=pt.player_id JOIN public.game_sessions gs ON gs.id=pl.session_id WHERE pt.token_hash=encode(sha256(convert_to(trim(p_token),'UTF8')),'hex');
 IF NOT FOUND THEN RETURN jsonb_build_object('error','Pemain tidak ditemukan'); END IF;
 IF ph IS DISTINCT FROM 'event_revelation' THEN RETURN jsonb_build_object('ok',true,'groups','[]'::jsonb); END IF;
 SELECT id INTO rid FROM public.session_rounds WHERE session_id=sid AND round_no=rno;
 RETURN coalesce(public.__wf_event_payload(rid,pid),jsonb_build_object('ok',true,'groups','[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.get_player_round_events(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_player_round_events(text) TO anon,authenticated;

CREATE OR REPLACE FUNCTION public.mod_advance_phase(p_token text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1 FOR UPDATE;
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
    when 'consequence' then case when public.__wf_event_evaluate(v_session.id,v_session.active_round_no) then 'event_revelation' else 'wisdom' end
    when 'event_revelation' then 'wisdom'
    when 'wisdom'      then 'next_round'
    when 'next_round'  then 'next_round!'
    else null
  end;

  if v_session.active_phase='event_revelation' AND EXISTS(SELECT 1 FROM public.round_event_batches b JOIN public.session_rounds sr ON sr.id=b.session_round_id WHERE sr.session_id=v_session.id AND sr.round_no=v_session.active_round_no AND b.status='pending') THEN
    return json_build_object('error','Terapkan semua event terlebih dahulu.','code','events_pending');
  end if;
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

    -- ->> mengembalikan teks polos (tanpa kutip JSON) — fix 0012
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

  -- undakot: SEBELUM fase berganti (helper menuntut phase = decision);
  -- hanya relevan untuk decision -> lock
  if v_next = 'lock' then
    perform public.__assign_random_decisions();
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
$function$;
CREATE OR REPLACE FUNCTION public.mod_back_phase(p_token text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_session public.game_sessions;
  v_prev    text;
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
  if v_session.active_phase in ('consequence', 'event_revelation', 'wisdom', 'next_round') then
    return json_build_object('error', 'Tidak bisa mundur setelah fase Consequence.', 'code', 'back_blocked');
  end if;

  v_prev := case v_session.active_phase
    when 'information' then 'reveal'
    when 'decision'    then 'information'
    when 'lock'        then 'decision'
    else null
  end;

  if v_prev is null then
    return json_build_object('error', 'Sudah di fase paling awal.', 'code', 'no_prev');
  end if;

  update public.game_sessions
  set active_phase = v_prev, timer_ends_at = null, updated_at = now()
  where id = v_session.id;

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'phase.changed', jsonb_build_object('from', v_session.active_phase, 'to', v_prev, 'round_no', v_session.active_round_no));

  perform public.__sync_game_state(v_session.id);
  return json_build_object('ok', true, 'status', 'running', 'phase', v_prev, 'round_no', v_session.active_round_no);
end;
$function$;
CREATE OR REPLACE FUNCTION public.get_player_state_v7(p_token text)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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

  v_include_content := v_session.active_phase in ('reveal', 'information', 'decision', 'lock', 'consequence', 'event_revelation', 'wisdom');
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
$function$;
CREATE OR REPLACE FUNCTION public.__apply_round_consequences(p_session_id uuid, p_round_no integer)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  v_pct integer; v_cap integer; v_cap_delta numeric; v_imp_delta numeric;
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
           cd.capital_delta,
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

    -- v2: capital FLAT bila capital_delta tersedia; fallback ke model persen
    -- untuk baris legacy (kasus WF-% era 0001-0018) agar tetap konsisten.
    if rec.capital_delta is not null then
      v_cap_after := least(100, greatest(0, rec.cap_before + rec.capital_delta));
    else
      v_cap_after := greatest(0, round(rec.cap_before * (1 + rec.capital_percent / 100.0), 2));
    end if;

    SELECT coalesce(max(ef.loss_reduction_pct),0),min(ef.loss_cap) INTO v_pct,v_cap
    FROM public.player_event_effects ef JOIN public.player_stat_events ev ON ev.id=ef.event_id WHERE ev.player_id=rec.player_id AND ef.target_round_no=p_round_no AND ef.status='scheduled';
    IF rec.capital_delta IS NOT NULL THEN v_cap_delta:=rec.capital_delta; ELSE v_cap_delta:=round(rec.cap_before*rec.capital_percent/100.0,2); END IF;
    IF v_pct>0 OR v_cap IS NOT NULL THEN
      IF v_cap_delta<0 THEN v_cap_delta:=-least(coalesce(v_cap,1000000),abs(v_cap_delta)*(1-v_pct/100.0)); END IF;
      v_cap_after:=CASE WHEN rec.capital_delta IS NOT NULL THEN least(100,greatest(0,round(rec.cap_before+v_cap_delta,2))) ELSE greatest(0,round(rec.cap_before+v_cap_delta,2)) END;
    END IF;
    v_imp_delta:=rec.impact_delta;
    IF v_imp_delta<0 THEN v_imp_delta:=-least(coalesce(v_cap,1000000),floor(abs(v_imp_delta)*(1-v_pct/100.0))); END IF;
    IF v_cap IS NOT NULL THEN
      rec.trust_delta:=greatest(rec.trust_delta,-v_cap);
      rec.integrity_delta:=greatest(rec.integrity_delta,-v_cap);
      rec.wisdom_delta:=greatest(rec.wisdom_delta,-v_cap);
    END IF;
    rec.impact_delta:=v_imp_delta::int;
    UPDATE public.player_event_effects ef SET status='consumed',consumed_at=now() FROM public.player_stat_events ev WHERE ev.id=ef.event_id AND ev.player_id=rec.player_id AND ef.target_round_no=p_round_no AND ef.status='scheduled';
    -- trust/integritas/wisdom/impact: clamp 0-100 (rule: nilai_baru = clamp)
    v_trust_after := least(100, greatest(0, rec.trust_before + rec.trust_delta));
    v_int_after   := least(100, greatest(0, rec.int_before + rec.integrity_delta));
    v_wis_after   := least(100, greatest(0, rec.wis_before + rec.wisdom_delta));
    v_imp_after   := least(100, greatest(0, rec.imp_before + rec.impact_delta));

    -- v2: Trust ikut FATAL — eliminasi bila salah satu dari 5 indikator = 0
    v_elim_now :=
      v_cap_after <= 0 or v_trust_after <= 0 or v_int_after <= 0
      or v_wis_after <= 0 or v_imp_after <= 0;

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
$function$;
REVOKE ALL ON FUNCTION public.__apply_round_consequences(uuid,integer) FROM PUBLIC,anon,authenticated;
