"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { getSupabase } from "@/lib/supabase";

/**
 * Halaman Join Player (Milestone 2).
 * Bergabung via database function `join_session`:
 * validasi kode, status sesi, kapasitas, dan nickname dilakukan di server.
 * Sukses → token pemain disimpan di localStorage → /player/room (lobby).
 */

interface JoinResult {
  player_id: string;
  token: string;
  session_id: string;
  code: string;
  status: string;
  nickname: string;
  error?: string;
}

export default function PlayerJoinPage() {
  const router = useRouter();
  const [code, setCode] = useState("");
  const [nickname, setNickname] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [joining, setJoining] = useState(false);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setJoining(true);
    try {
      const supabase = getSupabase();
      const { data, error: rpcError } = await supabase.rpc("join_session", {
        p_code: code.trim(),
        p_nickname: nickname.trim(),
      });
      const result = data as JoinResult | null;
      if (rpcError || !result) {
        setError(rpcError?.message ?? "Gagal bergabung. Periksa kode sesi dan coba lagi.");
        return;
      }
      if (result.error) {
        // Pesan ramah untuk error server yang paling sering membingungkan
        if ((result as { code?: string }).code === "session_not_open") {
          setError(
            "Kode sesi tidak ditemukan, atau sesi sudah ditutup/selesai. Minta moderator bagi KODE TERBARU — moderator harus menekan \"Buat Sesi Baru\" di Control Room untuk melanjutkan.",
          );
        } else {
          setError(result.error);
        }
        return;
      }
      localStorage.setItem("wf_player_token", result.token);
      localStorage.setItem(
        "wf_player_info",
        JSON.stringify({
          player_id: result.player_id,
          session_id: result.session_id,
          code: result.code,
          nickname: result.nickname,
        }),
      );
      router.push("/player/room");
    } catch {
      setError("Tidak dapat menghubungi server. Periksa koneksi internet.");
    } finally {
      setJoining(false);
    }
  }

  return (
    <main className="flex-1 bg-slate-100">
      <div className="mx-auto flex min-h-full w-full max-w-md flex-col justify-center px-6 py-12">
        <h1 className="text-2xl font-bold text-slate-900">Gabung Sesi</h1>
        <p className="mt-1 text-sm text-slate-600">
          Masukkan kode sesi yang ditampilkan moderator, lalu buat nickname.
        </p>

        <form
          onSubmit={handleSubmit}
          className="mt-8 rounded-2xl border border-slate-200 bg-white p-6 shadow-sm"
        >
          <label
            htmlFor="code"
            className="block text-sm font-medium text-slate-700"
          >
            Kode sesi
          </label>
          <input
            id="code"
            inputMode="text"
            autoCapitalize="characters"
            maxLength={6}
            value={code}
            onChange={(e) => setCode(e.target.value.toUpperCase())}
            required
            className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2 text-center text-2xl font-bold tracking-[0.4em] text-slate-900 outline-none focus:border-slate-500 focus:ring-2 focus:ring-slate-200"
            placeholder="ABC123"
          />

          <label
            htmlFor="nickname"
            className="mt-5 block text-sm font-medium text-slate-700"
          >
            Nickname
          </label>
          <input
            id="nickname"
            maxLength={24}
            minLength={2}
            value={nickname}
            onChange={(e) => setNickname(e.target.value)}
            required
            className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2 text-slate-900 outline-none focus:border-slate-500 focus:ring-2 focus:ring-slate-200"
            placeholder="Nama panggilan"
          />

          {error && (
            <p
              role="alert"
              className="mt-3 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-700"
            >
              {error}
            </p>
          )}

          <button
            type="submit"
            disabled={joining}
            className="mt-6 w-full rounded-lg bg-slate-900 px-4 py-2.5 text-sm font-semibold text-white transition hover:bg-slate-700 disabled:opacity-50"
          >
            {joining ? "Menggabungkan…" : "Bergabung"}
          </button>
        </form>

        <p className="mt-6 text-center text-xs text-slate-400">
          Setelah bergabung, kamu akan mengikuti fase yang dikendalikan moderator —
          bukan dari perangkatmu.
        </p>
      </div>
    </main>
  );
}
