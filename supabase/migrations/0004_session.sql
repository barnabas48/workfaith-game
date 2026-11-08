-- ============================================================================
-- WORK & FAITH — Migration 0004: Sesi & Join (Milestone 2)
-- mod_create_session : moderator membuat sesi (butuh token moderator)
-- join_session       : pemain bergabung via kode + nickname → token pemain
-- get_player_state   : pemulihan koneksi — pemain kembali ke state terakhir
-- Semua idempoten dan re-runnable (create or replace).
-- ============================================================================

-- ---------------------------------------------------------------------------
-- generate_session_code() — kode 6 karakter, karakter mudah dibaca
-- (tanpa O/I/L dan 0/1 agar tidak tertukar saat dibaca lisan)
-- ---------------------------------------------------------------------------
create or replace function public.generate_session_code()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_chars   text := 'ABCDEFGHJKMNPQRSTUVWXYZ2345678';
  v_code    text;
  v_attempt int := 0;
begin
  loop
    v_attempt := v_attempt + 1;
    v_code := '';
    for i in 1..6 loop
      v_code := v_code || substr(v_chars, 1 + floor(random() * length(v_chars))::int, 1);
    end loop;
    exit when not exists (select 1 from public.game_sessions where code = v_code) or v_attempt > 100;
  end loop;
  return v_code;
end;
$$;

-- ---------------------------------------------------------------------------
-- mod_create_session(p_token, p_config) → { session_id, code, status, config }
-- ---------------------------------------------------------------------------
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

  -- konfigurasi default §19, digabung dengan input moderator (semua configurable)
  insert into public.game_sessions (code, moderator_id, status, config)
  values (
    public.generate_session_code(),
    (select id from public.moderators order by created_at limit 1),
    'lobby',
    jsonb_build_object(
      'initial_capital', 100,
      'initial_indicator', 50,
      'max_players', 50,
      'decision_timer_seconds', 120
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

-- ---------------------------------------------------------------------------
-- join_session(p_code, p_nickname) → { player_id, token, session_id, ... }
-- Validasi: kode ada & sesi terbuka (lobby/running), kapasitas, nickname.
-- ---------------------------------------------------------------------------
create or replace function public.join_session(
  p_code     text,
  p_nickname text
)
returns json
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session  public.game_sessions;
  v_count    int;
  v_max      int;
  v_player   public.players;
  v_token    text;
  v_nick     text;
begin
  if p_code is null or length(trim(p_code)) < 4 then
    return json_build_object('error', 'Kode sesi tidak valid.', 'code', 'bad_code');
  end if;
  if p_nickname is null or length(trim(p_nickname)) < 2 or char_length(trim(p_nickname)) > 24 then
    return json_build_object('error', 'Nickname harus 2 sampai 24 karakter.', 'code', 'bad_nickname');
  end if;

  v_nick := trim(p_nickname);

  select * into v_session
  from public.game_sessions
  where upper(code) = upper(trim(p_code))
    and status in ('lobby', 'running')
  order by created_at desc
  limit 1;

  if v_session is null then
    return json_build_object('error', 'Kode sesi tidak ditemukan atau sesi sudah ditutup.', 'code', 'session_not_open');
  end if;

  select count(*) into v_count from public.players where session_id = v_session.id;
  v_max := coalesce((v_session.config ->> 'max_players')::int, 50);
  if v_count >= v_max then
    return json_build_object('error', 'Kuota pemain untuk sesi ini sudah penuh.', 'code', 'capacity_full');
  end if;

  v_token := replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', '');

  insert into public.players (session_id, nickname, connection_status, last_seen_at)
  values (v_session.id, v_nick, 'offline', now())
  returning * into v_player;

  insert into public.player_tokens (player_id, token_hash)
  values (v_player.id, encode(sha256(convert_to(v_token, 'UTF8')), 'hex'));

  insert into public.player_stats (
    player_id, capital, trust, integrity, wisdom, impact
  )
  values (
    v_player.id,
    coalesce((v_session.config ->> 'initial_capital')::numeric, 100),
    coalesce((v_session.config ->> 'initial_indicator')::numeric, 50),
    coalesce((v_session.config ->> 'initial_indicator')::numeric, 50),
    coalesce((v_session.config ->> 'initial_indicator')::numeric, 50),
    coalesce((v_session.config ->> 'initial_indicator')::numeric, 50)
  );

  insert into public.game_events (session_id, player_id, event_type, payload)
  values (v_player.session_id, v_player.id, 'player.joined', jsonb_build_object('nickname', v_nick));

  return json_build_object(
    'player_id',  v_player.id,
    'token',      v_token,
    'session_id', v_session.id,
    'code',       v_session.code,
    'status',     v_session.status,
    'nickname',   v_nick
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- get_player_state(p_token) — pemulihan koneksi (§8): player + sesi + stats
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
  v_hash    text;
begin
  if p_token is null or length(trim(p_token)) <> 64 then
    return json_build_object('error', 'Token pemain tidak valid.', 'code', 'invalid_token');
  end if;

  v_hash := encode(sha256(convert_to(trim(p_token), 'UTF8')), 'hex');

  select p.* into v_player
  from public.player_tokens pt
  join public.players p on p.id = pt.player_id
  where pt.token_hash = v_hash;

  if v_player is null then
    return json_build_object('error', 'Sesi pemain tidak ditemukan. Silakan bergabung ulang.', 'code', 'player_not_found');
  end if;

  select * into v_session from public.game_sessions where id = v_player.session_id;
  select * into v_stats from public.player_stats where player_id = v_player.id;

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
      'active_round_no', v_session.active_round_no
    ),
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

revoke execute on function public.generate_session_code from anon, authenticated;
grant execute on function public.mod_create_session to anon;
grant execute on function public.join_session to anon;
grant execute on function public.get_player_state to anon;
