import { createClient, type SupabaseClient } from "@supabase/supabase-js";

/**
 * Client Supabase untuk browser (anon key).
 * Semua operasi sensitif (scoring, lock, fase, join, token) TIDAK dilakukan
 * lewat client ini — hanya melalui Edge Functions terproteksi.
 */

let cached: SupabaseClient | null = null;

export function getSupabase(): SupabaseClient {
  if (cached) return cached;

  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;

  if (!url || !anonKey) {
    throw new Error(
      "Konfigurasi Supabase belum diisi. Salin .env.example → .env.local lalu isi " +
        "NEXT_PUBLIC_SUPABASE_URL dan NEXT_PUBLIC_SUPABASE_ANON_KEY.",
    );
  }

  cached = createClient(url, anonKey, {
    realtime: { params: { eventsPerSecond: 4 } },
  });
  return cached;
}

export function hasSupabaseEnv(): boolean {
  return Boolean(
    process.env.NEXT_PUBLIC_SUPABASE_URL && process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY,
  );
}

/** URL lengkap memanggil Supabase Edge Function, contoh functionUrl("mod-login"). */
export function functionUrl(name: string): string {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!url) {
    throw new Error(
      "NEXT_PUBLIC_SUPABASE_URL belum diisi di .env.local saat memanggil Edge Function.",
    );
  }
  const base = url.replace(/\/+$/, "");
  return `${base}/functions/v1/${name}`;
}

/** Base path saat deploy GitHub Pages (untuk fetch ke Edge Functions, dsb). */
export function basePath(): string {
  return process.env.NEXT_PUBLIC_BASE_PATH || "";
}
