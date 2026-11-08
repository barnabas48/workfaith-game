import { getSupabase } from "./supabase";
import type { RealtimePostgresChangesPayload } from "@supabase/realtime-js";

/**
 * Berlangganan sinyal realtime tabel `game_state` (§12).
 * Event push realtime + polling 3 detik sebagai jaring pengaman resync —
 * database tetap sumber kebenaran, realtime hanya pemberi notifikasi.
 */
export interface GameStateSignal {
  session_id: string;
  status: string;
  phase: string | null;
  round_no: number;
  round_case_id: string | null;
  timer_ends_at: string | null;
}

export function subscribeGameState(
  sessionId: string,
  cb: (signal: GameStateSignal) => void,
): () => void {
  const supabase = getSupabase();
  const channel = supabase
    .channel(`wf-game-state-${sessionId}`)
    .on(
      "postgres_changes",
      {
        event: "*",
        schema: "public",
        table: "game_state",
        filter: `session_id=eq.${sessionId}`,
      },
      (payload: RealtimePostgresChangesPayload<GameStateSignal>) => {
        const row = payload?.new;
        if (row && "session_id" in row && row.session_id) cb(row as GameStateSignal);
      },
    )
    .subscribe();

  return () => {
    void supabase.removeChannel(channel);
  };
}

/** Sisa waktu timer, dikembalikan dalam milidetik (mengacu waktu lokal perangkat, countdown hanya visual). */
export function remainingMs(timerEndsAt: string | null): number | null {
  if (!timerEndsAt) return null;
  // Punya zona waktu (Z / ±HH:MM / ±HHMM) → parse apa adanya; tanpa zona → asumsikan UTC.
  const hasZone = /(?:z|[+-]\d{2}:?\d{2})$/i.test(timerEndsAt);
  const end = new Date(hasZone ? timerEndsAt : `${timerEndsAt}Z`).getTime();
  if (Number.isNaN(end)) return null;
  return Math.max(0, end - Date.now());
}

/** Format sisa timer menjadi "M:SS". */
export function formatRemaining(ms: number | null): string | null {
  if (ms === null) return null;
  const total = Math.ceil(ms / 1000);
  const m = Math.floor(total / 60);
  const s = total % 60;
  return `${m}:${s.toString().padStart(2, "0")}`;
}
