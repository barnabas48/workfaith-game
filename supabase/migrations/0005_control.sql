-- ============================================================================
-- WORK & FAITH — Migration 0005: Kontrol fase server-driven (Milestone 3)
-- - game_state   : state denormalisasi per sesi untuk Realtime (anon sel-sel RLS)
-- - start / advance / back / pause / resume / end
-- - round plan   : moderator memilih urutan kasus (§7 subset dari 20 kasus)
-- - get_player_state upgrade: menyertakan konten kasus sesuai fase + timer
-- Semua waktu pakai waktu server (§12 — tidak percaya jam perangkat).
-- Idempoten: dapat dijalankan ulang.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Tabel game_state — sinyal realtime; berisi status singkat sesi aktif
-- ---------------------------------------------------------------------------
create table if not exists public.game_state (
  session_id    uuid primary key references public.game_sessions(id) on delete cascade,
  status        text not null,
  phase         text,
  round_no      integer not null default 0,
  round_case_id text,
  timer_ends_at timestamptz,
  updated_at    timestamptz not null default now()
);

alter table public.game_state enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'game_state' and policyname = 'game_state_read'
  ) then
    create policy game_state_read on public.game_state
      for select to anon using (true);
  end if;
end $$;

-- registrasi Realtime (abaikan bila sudah terdaftar)
do $$
begin
  begin
    alter publication supabase_realtime add table public.game_state;
  exception when duplicate_object then
    null;
  end;
end $$;

-- ---------------------------------------------------------------------------
-- util internal: sinkronisasi game_state dari source-of-truth game_sessions
-- ---------------------------------------------------------------------------
create or replace function public.__sync_game_state(p_session_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_s public.game_sessions;
  v_case text;
begin
  select * into v_s from public.game_sessions where id = p_session_id;

  select case_id into v_case
  from public.session_rounds
  where session_id = p_session_id and round_no = v_s.active_round_no;

  insert into public.game_state (session_id, status, phase, round_no, round_case_id, timer_ends_at)
  values (p_session_id, v_s.status, v_s.active_phase, v_s.active_round_no, v_case, v_s.timer_ends_at)
  on conflict (session_id) do update
    set status        = excluded.status,
        phase         = excluded.phase,
        round_no      = excluded.round_no,
        round_case_id = excluded.round_case_id,
        timer_ends_at = excluded.timer_ends_at,
        updated_at    = now();
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_set_round_plan(p_token, p_case_ids) — pilih urutan kasus (status lobby)
-- ---------------------------------------------------------------------------
create or replace function public.mod_set_round_plan(
  p_token    text,
  p_case_ids jsonb
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
  v_ids     text[];
  v_bad     text;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid. Silakan login ulang.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;
  if v_session.status <> 'lobby' then
    return json_build_object('error', 'Urutan kasus hanya dapat diatur saat sesi masih lobby.', 'code', 'not_lobby');
  end if;

  v_ids := (select array_agg(value::text) from jsonb_array_elements_text(p_case_ids) as ids(value));

  if coalesce(array_length(v_ids, 1), 0) = 0 then
    return json_build_object('error', 'Pilih minimal satu kasus.', 'code', 'empty_plan');
  end if;
  if (select count(distinct x) from unnest(v_ids) x) <> array_length(v_ids, 1) then
    return json_build_object('error', 'Kasus tidak boleh duplikat.', 'code', 'dup_plan');
  end if;

  -- validasi semua id kasus aktif
  for v_bad in select x from unnest(v_ids) x
    where not exists (select 1 from public.cases c where c.id = x and c.is_active)
  loop
    return json_build_object('error', format('Kasus %s tidak ditemukan atau tidak aktif.', v_bad), 'code', 'bad_case');
  end loop;

  update public.game_sessions
  set config = config || jsonb_build_object('case_ids', p_case_ids),
      updated_at = now()
  where id = v_session.id;

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'roundplan.updated',
          jsonb_build_object('case_ids', v_ids, 'round_count', array_length(v_ids, 1)));

  return json_build_object('ok', true, 'case_ids', v_ids, 'round_count', array_length(v_ids, 1));
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_start_game — lobby → running; buat ronde 1; fase reveal
-- ---------------------------------------------------------------------------
create or replace function public.mod_start_game(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
  v_first   text;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid. Silakan login ulang.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;
  if v_session.status in ('completed', 'ended') then
    return json_build_object('error', 'Sesi sudah selesai.', 'code', 'done');
  end if;

  if coalesce(v_session.config -> 'case_ids', '[]'::jsonb) = '[]'::jsonb then
    return json_build_object('error', 'Pilih kasus terlebih dahulu sebelum memulai.', 'code', 'no_plan');
  end if;

  v_first := (v_session.config -> 'case_ids' ->> 0);
  if not exists (select 1 from public.cases where id = v_first and is_active) then
    return json_build_object('error', format('Kasus pertama (%s) tidak tersedia.', coalesce(v_first, '')), 'code', 'bad_first_case');
  end if;

  -- (re)aktifkan ronde 1
  insert into public.session_rounds (session_id, case_id, round_no, status, started_at)
  values (v_session.id, v_first, 1, 'active', now())
  on conflict (session_id, round_no) do update
    set case_id = excluded.case_id, status = 'active', started_at = now();

  update public.game_sessions
  set status = 'running', active_phase = 'reveal', active_round_no = 1, timer_ends_at = null, updated_at = now()
  where id = v_session.id;

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'session.started', jsonb_build_object('round_count', jsonb_array_length(v_session.config -> 'case_ids')));

  perform public.__sync_game_state(v_session.id);
  return json_build_object('ok', true, 'status', 'running', 'phase', 'reveal', 'round_no', 1);
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_advance_phase — maju satu fase; fase next_round membuka ronde berikutnya
-- ---------------------------------------------------------------------------
create or replace function public.mod_advance_phase(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session  public.game_sessions;
  v_next     text;
  v_next_case text;
  v_plan     jsonb;
  v_rounds   int;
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

  -- saat ronde aktif masih pending (kasus belum dipilih) ditolak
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
    when 'next_round'  then 'next_round!'  -- sinyal khusus: buka ronde berikut
    else null
  end;

  if v_next = 'next_round!' then
    v_plan  := coalesce(v_session.config -> 'case_ids', '[]'::jsonb);
    v_rounds := jsonb_array_length(v_plan);

    if v_session.active_round_no >= v_rounds then
      -- semua ronde selesai
      update public.game_sessions
      set status = 'completed', active_phase = null, timer_ends_at = null, updated_at = now()
      where id = v_session.id;
      insert into public.game_events (session_id, event_type, payload)
      values (v_session.id, 'game.completed', jsonb_build_object('round_count', v_rounds));
      perform public.__sync_game_state(v_session.id);
      return json_build_object('ok', true, 'status', 'completed');
    end if;

    v_next_case := v_plan -> (v_session.active_round_no);  -- index 0-based next round
    insert into public.session_rounds (session_id, case_id, round_no, status, started_at)
    values (v_session.id, v_next_case, v_session.active_round_no + 1, 'active', now())
    on conflict (session_id, round_no) do update
      set case_id = excluded.case_id, status = 'active', started_at = now();

    update public.game_sessions
    set active_phase = 'reveal', active_round_no = v_session.active_round_no + 1,
        timer_ends_at = null, updated_at = now()
    where id = v_session.id;

    insert into public.game_events (session_id, event_type, payload)
    values (v_session.id, 'round.started', jsonb_build_object('round_no', v_session.active_round_no + 1, 'case_id', v_next_case));

    perform public.__sync_game_state(v_session.id);
    return json_build_object('ok', true, 'status', 'running', 'phase', 'reveal', 'round_no', v_session.active_round_no + 1);
  end if;

  if v_next is null then
    return json_build_object('error', 'Fase tidak dikenal.', 'code', 'bad_phase');
  end if;

  -- fase decision memasang timer (jika dikonfigurasi > 0)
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

  insert into public.game_events (session_id, event_type, payload)
  values (v_session.id, 'phase.changed', jsonb_build_object('from', v_session.active_phase, 'to', v_next, 'round_no', v_session.active_round_no));

  perform public.__sync_game_state(v_session.id);
  return json_build_object('ok', true, 'status', 'running', 'phase', v_next, 'round_no', v_session.active_round_no);
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_back_phase — kembali satu fase; dilarang setelah fase consequence dan seterusnya
-- ---------------------------------------------------------------------------
create or replace function public.mod_back_phase(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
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
  if v_session.active_phase in ('consequence', 'wisdom', 'next_round') then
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
$$;

-- ---------------------------------------------------------------------------
-- mod_pause_game / mod_resume_game / mod_end_game
-- ---------------------------------------------------------------------------
create or replace function public.mod_pause_game(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  update public.game_sessions
  set status = 'paused', updated_at = now()
  where id = (select id from public.game_sessions order by created_at desc limit 1)
    and status = 'running';

  if not found then
    return json_build_object('error', 'Sesi tidak sedang berjalan.', 'code', 'not_running');
  end if;

  insert into public.game_events (session_id, event_type, payload)
  select id, 'session.paused', '{}'::jsonb from public.game_sessions order by created_at desc limit 1;

  perform public.__sync_game_state((select id from public.game_sessions order by created_at desc limit 1));
  return json_build_object('ok', true, 'status', 'paused');
end;
$$;

create or replace function public.mod_resume_game(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  update public.game_sessions
  set status = 'running', updated_at = now()
  where id = (select id from public.game_sessions order by created_at desc limit 1)
    and status = 'paused';

  if not found then
    return json_build_object('error', 'Sesi tidak dijeda.', 'code', 'not_paused');
  end if;

  insert into public.game_events (session_id, event_type, payload)
  select id, 'session.resumed', '{}'::jsonb from public.game_sessions order by created_at desc limit 1;

  perform public.__sync_game_state((select id from public.game_sessions order by created_at desc limit 1));
  return json_build_object('ok', true, 'status', 'running');
end;
$$;

create or replace function public.mod_end_game(p_token text)
returns json
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid.', 'code', 'bad_token');
  end if;

  update public.game_sessions
  set status = 'ended', active_phase = null, timer_ends_at = null, updated_at = now()
  where id = (select id from public.game_sessions order by created_at desc limit 1)
    and status in ('running', 'paused', 'lobby');

  if not found then
    return json_build_object('error', 'Sesi sudah berakhir.', 'code', 'done');
  end if;

  insert into public.game_events (session_id, event_type, payload)
  select id, 'game.ended', '{}'::jsonb from public.game_sessions order by created_at desc limit 1;

  perform public.__sync_game_state((select id from public.game_sessions order by created_at desc limit 1));
  return json_build_object('ok', true, 'status', 'ended');
end;
$$;

-- ---------------------------------------------------------------------------
-- get_player_state v2 — menambahkan konten sesuai fase + timer + ronde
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

  v_include_content := v_session.active_phase in ('reveal', 'information', 'decision', 'lock');
  v_include_options := v_session.active_phase = 'decision';

  if v_include_content then
    select r.* into v_round from public.session_rounds r
    where r.session_id = v_session.id and r.round_no = v_session.active_round_no;
    select * into v_case from public.cases where id = v_round.case_id;

    -- opsi KEPUTUSAN ditampilkan saat fase decision (§6: hanya konten ronde aktif)
    if v_include_options then
      select json_agg(json_build_object(
        'option_code', cd.option_code,
        'decision_text', cd.decision_text
      ) order by cd.option_code)
      into v_options
      from public.case_decisions cd
      where cd.case_id = v_case.id;
      -- hapus consequence dari opsi — pemain tidak boleh melihat bobot (§5)
    end if;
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
    case when v_include_content then json_build_object(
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
revoke execute on function public.__sync_game_state from anon, authenticated;
revoke execute on function public.mod_set_round_plan from anon, authenticated;
revoke execute on function public.mod_start_game from anon, authenticated;
revoke execute on function public.mod_advance_phase from anon, authenticated;
revoke execute on function public.mod_back_phase from anon, authenticated;
revoke execute on function public.mod_pause_game from anon, authenticated;
revoke execute on function public.mod_resume_game from anon, authenticated;
revoke execute on function public.mod_end_game from anon, authenticated;
grant execute on function public.mod_set_round_plan to anon;
grant execute on function public.mod_start_game to anon;
grant execute on function public.mod_advance_phase to anon;
grant execute on function public.mod_back_phase to anon;
grant execute on function public.mod_pause_game to anon;
grant execute on function public.mod_resume_game to anon;
grant execute on function public.mod_end_game to anon;
grant execute on function public.get_player_state to anon;
