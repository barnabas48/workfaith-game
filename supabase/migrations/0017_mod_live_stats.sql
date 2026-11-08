-- ============================================================================
-- WORK & FAITH — Migration 0017: mod_live_stats (panel stats live per pemain)
-- Masalah: policy RLS "player_stats_read_when_done" hanya mengizinkan anon
--          membaca stats saat sesi completed/ended, sehingga UI moderator
--          (anon) mendapat 0 baris -> tampil 0 semua saat sesi berjalan.
-- Fix    : RPC security definer + mod_verify (moderator login = berhak);
--          join players + player_stats untuk SESI TERAKHIR, tanpa identitas
--          keputusan (hanya nickname + indikator, sesuai spec mod).
-- ============================================================================

drop function if exists public.mod_live_stats(text);

create or replace function public.mod_live_stats(p_token text)
returns json
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_session public.game_sessions;
begin
  if not public.mod_verify(p_token) then
    return json_build_object('error', 'Token moderator tidak valid. Silakan login ulang.', 'code', 'bad_token');
  end if;

  select gs.* into v_session from public.game_sessions gs order by gs.created_at desc limit 1;
  if v_session is null then
    return json_build_object('error', 'Belum ada sesi.', 'code', 'no_session');
  end if;

  return json_build_object(
    'session_id', v_session.id,
    'code', v_session.code,
    'phase', v_session.active_phase,
    'round_no', v_session.active_round_no,
    'stats', (
      select coalesce(
        json_agg(
          json_build_object(
            'id', p.id,
            'nickname', p.nickname,
            'is_eliminated', p.is_eliminated,
            'capital', s.capital,
            'trust', s.trust,
            'integrity', s.integrity,
            'wisdom', s.wisdom,
            'impact', s.impact
          ) order by p.joined_at
        ),
        '[]'::json
      )
      from public.players p
      left join public.player_stats s on s.player_id = p.id
      where p.session_id = v_session.id
    )
  );
end;
$$;

grant execute on function public.mod_live_stats(text) to anon;
revoke execute on function public.mod_live_stats(text) from authenticated;
