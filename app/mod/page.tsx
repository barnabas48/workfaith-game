"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { getSupabase } from "@/lib/supabase";

/**
 * Halaman login Moderator (M1/M2).
 * Verifikasi oleh database function `mod_login(password)` — security definer.
 * Sukses → token disimpan di localStorage → langsung ke /mod/room.
 */
export default function ModLoginPage() {
  const router = useRouter();
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    setError(null);
    setLoading(true);
    try {
      const supabase = getSupabase();
      const { data, error: rpcError } = await supabase.rpc("mod_login", {
        p_password: password,
      });
      if (rpcError || !data || !data.token) {
        setError(
          data?.error ?? rpcError?.message ?? "Login gagal. Periksa koneksi dan konfigurasi moderator.",
        );
        return;
      }
      localStorage.setItem("wf_moderator_token", data.token);
      if (data.expires_at) {
        localStorage.setItem(
          "wf_moderator_token_expires_at",
          String(new Date(data.expires_at).getTime()),
        );
      }
      router.push("/mod/room");
    } catch {
      setError("Tidak dapat menghubungi server. Periksa konfigurasi Supabase.");
    } finally {
      setLoading(false);
    }
  }

  return (
    <main className="flex-1 bg-slate-100">
      <div className="mx-auto flex min-h-full w-full max-w-md flex-col justify-center px-6 py-12">
        <h1 className="text-2xl font-bold text-slate-900">Panel Moderator</h1>
        <p className="mt-1 text-sm text-slate-600">
          Masuk untuk membuat dan mengendalikan sesi permainan.
        </p>

        <form
          onSubmit={handleSubmit}
          className="mt-8 rounded-2xl border border-slate-200 bg-white p-6 shadow-sm"
        >
          <label
            htmlFor="password"
            className="block text-sm font-medium text-slate-700"
          >
            Password moderator
          </label>
          <input
            id="password"
            type="password"
            autoComplete="current-password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            required
            className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-2 text-slate-900 outline-none focus:border-slate-500 focus:ring-2 focus:ring-slate-200"
            placeholder="Masukkan password"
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
            disabled={loading}
            className="mt-6 w-full rounded-lg bg-slate-900 px-4 py-2.5 text-sm font-semibold text-white transition hover:bg-slate-700 disabled:opacity-50"
          >
            {loading ? "Memverifikasi…" : "Masuk"}
          </button>
        </form>

        <p className="mt-6 text-center text-xs text-slate-400">
          Password dikelola sebagai secret server, bukan di aplikasi ini.
        </p>
      </div>
    </main>
  );
}
