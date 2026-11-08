-- ============================================================================
-- WORK & FAITH — Migration 0020: durasi decision timer default 120 detik
-- Mengganti default decision_timer_seconds 90 (0016) menjadi 120.
-- Catatan: durasi tetap configurable per sesi via p_config (mod_create_session);
-- sesi yang sudah dibuat tidak tersentuh (config-nya tersimpan saat dibuat).
-- Jalankan: 3 Run terpisah (drop, paste, notify).
-- ============================================================================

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

  -- pengaturan default, digabung dengan input moderator (semua configurable)
  insert into public.game_sessions (code, moderator_id, status, config)
  values (
    public.generate_session_code(),
    (select id from public.moderators order by created_at limit 1),
    'lobby',
    jsonb_build_object(
      'initial_capital', 50,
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

grant execute on function public.mod_create_session(text, jsonb) to anon;
revoke execute on function public.mod_create_session(text, jsonb) from authenticated;
