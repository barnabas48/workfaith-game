-- Rollback-only smoke test: fixtures never persist.
DO $test$
DECLARE sid uuid; rid uuid; rid4 uuid; a uuid; b uuid; w uuid; eid uuid; cid text; testcid text; payload jsonb;
BEGIN
 BEGIN
  SELECT id INTO cid FROM public.cases ORDER BY id LIMIT 1;
  INSERT INTO public.game_sessions(code,status,active_phase,active_round_no,config) VALUES(public.generate_session_code(),'running','consequence',3,jsonb_build_object('event_revelation_enabled',true,'case_ids',jsonb_build_array(cid,cid,cid,cid))) RETURNING id INTO sid;
  INSERT INTO public.session_rounds(session_id,case_id,round_no,status) VALUES(sid,cid,3,'scored') RETURNING id INTO rid;
  INSERT INTO public.players(session_id,nickname) VALUES(sid,'QA Andre') RETURNING id INTO a;
  INSERT INTO public.players(session_id,nickname) VALUES(sid,'QA Daniel') RETURNING id INTO b;
  INSERT INTO public.players(session_id,nickname) VALUES(sid,'QA Wisdom') RETURNING id INTO w;
  INSERT INTO public.player_stats(player_id,capital,trust,integrity,wisdom,impact) VALUES(a,40,14,93,50,50),(b,40,50,95,50,50),(w,50,50,50,95,50);
  INSERT INTO public.score_transactions(transaction_key,player_id,session_round_id) SELECT sid::text||':3:'||x::text,x,rid FROM unnest(ARRAY[a,b,w]) x;
  IF NOT public.__wf_event_evaluate(sid,3) THEN RAISE EXCEPTION 'Expected pending batch'; END IF;
  IF (SELECT count(*) FROM public.player_stat_events WHERE session_round_id=rid)<>4 THEN RAISE EXCEPTION 'Expected 4 qualified events'; END IF;
  IF (SELECT count(*) FROM public.player_stat_events WHERE session_round_id=rid AND event_code='integrity_blessing_major')<>2 THEN RAISE EXCEPTION 'Expected two grouped integrity players'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.player_stat_events WHERE session_round_id=rid AND player_id=a AND event_code='trust_crisis_major') THEN RAISE EXCEPTION 'Expected crisis with blessing'; END IF;
  IF NOT public.__wf_event_evaluate(sid,3) OR (SELECT count(*) FROM public.player_stat_events WHERE session_round_id=rid)<>4 THEN RAISE EXCEPTION 'Duplicate qualification'; END IF;
  payload:=public.__wf_event_payload(rid);
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(payload->'groups') g WHERE g->>'event_code'='integrity_blessing_major' AND jsonb_array_length(g->'players')=2) THEN RAISE EXCEPTION 'Group payload mismatch'; END IF;
  SELECT id INTO eid FROM public.player_stat_events WHERE session_round_id=rid AND player_id=w AND event_code='wisdom_blessing_major';
  INSERT INTO public.player_event_effects(event_id,target_round_no,loss_reduction_pct) VALUES(eid,4,50);
  testcid:='QA-'||gen_random_uuid()::text;
  INSERT INTO public.cases(id,category,title,scenario,difficulty,biblical_wisdom,lesson,reflection,is_active,content_version)
  VALUES(testcid,'Business Foundation','QA Fixture','QA only','standard','[]','QA','QA',false,1);
  INSERT INTO public.case_decisions(case_id,option_code,decision_text,capital_percent,capital_delta,trust_delta,integrity_delta,wisdom_delta,impact_delta) VALUES(testcid,'A','QA only',0,-10,0,-10,0,-8);
  INSERT INTO public.session_rounds(session_id,case_id,round_no,status) VALUES(sid,testcid,4,'locked') RETURNING id INTO rid4;
  INSERT INTO public.player_decisions(player_id,session_round_id,option_code,status) VALUES(w,rid4,'A','locked');
  PERFORM public.__apply_round_consequences(sid,4);
  IF (SELECT capital FROM public.player_stats WHERE player_id=w) IS DISTINCT FROM 45::numeric THEN RAISE EXCEPTION 'Capital protection incorrect'; END IF;
  IF (SELECT impact FROM public.player_stats WHERE player_id=w) IS DISTINCT FROM 46::numeric THEN RAISE EXCEPTION 'Impact protection incorrect'; END IF;
  IF (SELECT integrity FROM public.player_stats WHERE player_id=w) IS DISTINCT FROM 40::numeric THEN RAISE EXCEPTION 'Integrity should not be protected'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.player_event_effects WHERE event_id=eid AND status='consumed') THEN RAISE EXCEPTION 'Effect not consumed'; END IF;
  PERFORM public.__apply_round_consequences(sid,4);
  IF (SELECT capital FROM public.player_stats WHERE player_id=w) IS DISTINCT FROM 45::numeric THEN RAISE EXCEPTION 'Duplicate scoring'; END IF;
  RAISE SQLSTATE 'WF001' USING MESSAGE='QA rollback';
 EXCEPTION WHEN SQLSTATE 'WF001' THEN
  RAISE NOTICE 'Event Revelation smoke assertions passed; fixtures rolled back';
 END;
END $test$;
