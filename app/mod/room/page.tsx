"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import EventRevelation from "@/components/EventRevelation";
import Link from "next/link";
import { getSupabase } from "@/lib/supabase";
import { remainingMs, subscribeGameState, formatRemaining, type GameStateSignal } from "@/lib/realtime";
import { PHASE_LABEL, PHASE_ORDER, type PlayerRow } from "@/lib/types";

/**
 * Live Control Room (Milestone 4).
 * - Buat sesi + kode join (M2).
 * - Pilih & atur urutan kasus (plan) → mod_set_round_plan.
 * - Kontrol fase: mulai / maju / mundur / jeda / lanjut / akhiri — server-driven.
 * - Live count agregat A-D + jumlah yang belum memilih (mod_live_counts).
 * - Realtime game_state + polling jaring pengaman.
 */

interface SessionInfo {
  session_id: string;
  code: string;
  status: string;
  config: {
    case_ids?: string[];
    max_players?: number;
    decision_timer_seconds?: number;
  };
}

interface CaseBrief {
  id: string;
  title: string;
  category: string;
  difficulty: string;
}

interface SessionRow {
  id: string;
  code: string;
  status: string;
  active_phase: string | null;
  active_round_no: number;
  config: SessionInfo["config"];
  timer_ends_at: string | null;
}

interface ModLiveCounts {
  round_no: number;
  phase: string | null;
  counts: { A: number; B: number; C: number; D: number };
  pending: number;
  participants: number;
}

interface ModRoundCount {
  round_no: number;
  case_id: string;
  title: string;
  counts: Record<string, number>;
}

/** Baris statistik live per pemain (dibaca langsung tabel, tanpa identitas pemilih). */
interface ModLiveStat {
  id: string;
  nickname: string;
  is_eliminated: boolean;
  capital: number;
  trust: number;
  integrity: number;
  wisdom: number;
  impact: number;
}

/** Respons RPC mod_live_stats. */
interface ModLiveStatsPayload {
  session_id: string;
  code: string;
  phase: string | null;
  round_no: number | null;
  stats: Array<{ id: string; nickname: string; is_eliminated: boolean } & Record<ModLiveStatKey, number | null>>;
}

type ModLiveStatKey = "capital" | "trust" | "integrity" | "wisdom" | "impact";

interface ModResults {
  session: { code: string; status: string; completed_rounds: number };
  leaderboard: Array<{
    nickname: string;
    capital: number;
    trust: number;
    integrity: number;
    wisdom: number;
    impact: number;
    is_eliminated: boolean;
    rank: number;
  }> | null;
  round_counts: ModRoundCount[];
}

/** Konten kasus ronde aktif — cerminan yang diputar ke layar pemain (tanpa bobot konsekuensi — §5). */
interface StageCaseDetail {
  round_no: number;
  case_id: string;
  title: string;
  category: string;
  scenario: string;
  lesson: string;
  reflection: string;
  biblical_wisdom: { reference: string; principle: string; context: string }[];
}

const SESSION_KEY = "wf_moderator_session";

/** Panel cerminan: menampilkan konten kasus sesuai fase aktif seperti di layar pemain. */
function StageViewCard({
  c,
  options,
  phase,
}: {
  c: StageCaseDetail;
  options: { option_code: string; decision_text: string }[];
  phase: string | null;
}) {
  return (
    <div className="mt-6 rounded-2xl border border-indigo-200 bg-white p-5 shadow-sm">
      <div className="flex items-center justify-between">
        <p className="text-xs font-semibold uppercase tracking-wider text-indigo-600">
          Tampilan pemain — {PHASE_LABEL[phase as keyof typeof PHASE_LABEL] ?? phase} · Ronde {c.round_no}
        </p>
        <span className="text-xs text-slate-400">cerminan layar peserta</span>
      </div>
      <p className="mt-2 text-xs font-medium uppercase tracking-wider text-slate-400">
        {c.category} · {c.case_id}
      </p>
      <h2 className="mt-1 text-lg font-bold text-slate-900">{c.title}</h2>

      {phase !== "reveal" && (
        <p className="mt-3 whitespace-pre-line text-sm leading-relaxed text-slate-700">{c.scenario}</p>
      )}

      {(phase === "decision" || phase === "lock") && (
        <ul className="mt-4 space-y-1.5">
          {options.map((o) => (
            <li key={o.option_code} className="rounded-lg bg-slate-50 px-3 py-2 text-sm text-slate-700">
              <span className="mr-2 font-black text-slate-900">{o.option_code}</span>
              {o.decision_text}
            </li>
          ))}
        </ul>
      )}

      {phase === "wisdom" && (
        <>
          <div className="mt-3 rounded-xl bg-emerald-50 p-4">
            <p className="text-xs font-semibold uppercase tracking-wider text-emerald-700">Pelajaran</p>
            <p className="mt-1 text-sm text-emerald-900">{c.lesson}</p>
          </div>
          <ul className="mt-3 space-y-2">
            {(c.biblical_wisdom ?? []).map((w, i) => (
              <li key={i} className="rounded-lg bg-slate-50 p-3">
                <p className="text-sm font-bold text-slate-900">{w.reference}</p>
                <p className="mt-0.5 text-sm text-slate-700">{w.principle}</p>
                <p className="mt-1 text-xs text-slate-500">{w.context}</p>
              </li>
            ))}
          </ul>
          <div className="mt-3 rounded-xl border border-amber-200 bg-amber-50 p-4">
            <p className="text-xs font-semibold uppercase tracking-wider text-amber-700">Refleksi</p>
            <p className="mt-1 whitespace-pre-line text-sm text-amber-900">{c.reflection}</p>
          </div>
        </>
      )}
    </div>
  );
}

export default function ModRoomPage() {
  const router = useRouter();
  const [token, setToken] = useState<string | null>(null);
  const [session, setSession] = useState<SessionInfo | null>(null);
  const [modSession, setModSession] = useState<SessionRow | null>(null);
  const [participants, setParticipants] = useState<PlayerRow[]>([]);
  const [cases, setCases] = useState<CaseBrief[]>([]);
  const [plan, setPlan] = useState<string[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [creating, setCreating] = useState(false);
  const [enableEvents, setEnableEvents] = useState(true);
  const [appliedEventKey, setAppliedEventKey] = useState("");
  const [copied, setCopied] = useState(false);
  const [remaining, setRemaining] = useState<string | null>(null);
  const [liveCounts, setLiveCounts] = useState<ModLiveCounts | null>(null);
  const [results, setResults] = useState<ModResults | null>(null);
  const [stageCase, setStageCase] = useState<StageCaseDetail | null>(null);
  const [stageOptions, setStageOptions] = useState<{ option_code: string; decision_text: string }[]>([]);
  const [liveStats, setLiveStats] = useState<ModLiveStat[]>([]);
  const pollRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const tickRef = useRef<ReturnType<typeof setInterval> | null>(null);

  /* ------------------------------ bootstrap ------------------------------ */

  useEffect(() => {
    const timer = setTimeout(() => {
      const savedToken = localStorage.getItem("wf_moderator_token");
      if (!savedToken) {
        router.replace("/mod");
        return;
      }
      setToken(savedToken);
      const savedSession = localStorage.getItem(SESSION_KEY);
      if (savedSession) {
        try {
          const parsed = JSON.parse(savedSession) as SessionInfo;
          setSession(parsed);
          setPlan(parsed.config?.case_ids ?? []);
        } catch {
          localStorage.removeItem(SESSION_KEY);
        }
      }
    }, 0);
    return () => clearTimeout(timer);
  }, [router]);

  useEffect(() => {
    if (!session) return;
    let cancelled = false;
    const supabase = getSupabase();
    void (async () => {
      const { data } = await supabase
        .from("cases")
        .select("id,title,category,difficulty")
        .eq("is_active", true)
        .order("id");
      if (!cancelled && data) setCases(data as CaseBrief[]);
    })();
    return () => {
      cancelled = true;
    };
  }, [session]);

  /* --------------------------- realtime + modal --------------------------- */

  const refreshModSession = useCallback(async (sessionId: string) => {
    const supabase = getSupabase();
    const { data } = await supabase
      .from("game_sessions")
      .select("*")
      .eq("id", sessionId)
      .single();
    if (data) setModSession(data as SessionRow);
  }, []);

  const fetchParticipants = useCallback(async (sessionId: string) => {
    const supabase = getSupabase();
    const { data, error: err } = await supabase
      .from("players")
      .select("*")
      .eq("session_id", sessionId)
      .order("joined_at", { ascending: true });
    if (!err && data) setParticipants(data as PlayerRow[]);
  }, []);

  /** Live count moderator: agregat A-D + yang belum memilih (tanpa identitas). */
  const fetchModLive = useCallback(
    async (modToken: string | null) => {
      if (!modToken) return;
      const supabase = getSupabase();
      const { data } = await supabase.rpc("mod_live_counts", { p_token: modToken });
      const res = data as (ModLiveCounts & { error?: string; code?: string }) | null;
      if (!res) return;
      if (res.error) {
        if (res.code === "bad_token") {
          localStorage.removeItem("wf_moderator_token");
          router.replace("/mod");
        }
        return;
      }
      setLiveCounts(res);
    },
    [router],
  );

  /** Ringkasan sesi (papan peringkat + agregat per ronde) saat sesi selesai. */
  const fetchModResults = useCallback(
    async (modToken: string | null) => {
      if (!modToken) return;
      const supabase = getSupabase();
      const { data } = await supabase.rpc("mod_session_results", { p_token: modToken });
      const res = data as (ModResults & { error?: string; code?: string }) | null;
      if (!res) return;
      if (res.error) {
        if (res.code === "bad_token") {
          localStorage.removeItem("wf_moderator_token");
          router.replace("/mod");
        }
        return;
      }
      setResults(res);
    },
    [router],
  );

  /** Statistik live per pemain via RPC (tabel player_stats tak terbaca anon saat sesi running). */
  const fetchModStats = useCallback(async (modToken: string | null) => {
    if (!modToken) return;
    const supabase = getSupabase();
    const { data } = await supabase.rpc("mod_live_stats", { p_token: modToken });
    const res = data as
      | (ModLiveStatsPayload & { error?: string; code?: string })
      | null;
    if (!res || res.error) {
      if (res?.code === "bad_token") {
        localStorage.removeItem("wf_moderator_token");
        router.replace("/mod");
      }
      setLiveStats([]);
      return;
    }
    const rows: ModLiveStat[] = (res.stats ?? []).map((s) => ({
      id: s.id,
      nickname: s.nickname,
      is_eliminated: s.is_eliminated,
      capital: Number(s.capital ?? 0),
      trust: Number(s.trust ?? 0),
      integrity: Number(s.integrity ?? 0),
      wisdom: Number(s.wisdom ?? 0),
      impact: Number(s.impact ?? 0),
    }));
    // pemain bertahan di atas (capital tertinggi), yang tereliminasi di bawah
    rows.sort((a, b) => {
      if (a.is_eliminated !== b.is_eliminated) return a.is_eliminated ? 1 : -1;
      return b.capital - a.capital;
    });
    setLiveStats(rows);
  }, [router]);

  useEffect(() => {
    if (pollRef.current) clearInterval(pollRef.current);
    if (tickRef.current) clearInterval(tickRef.current);
    if (!session) return;

    let unsub: (() => void) | null = null;
    const timer = setTimeout(() => {
      unsub = subscribeGameState(session.session_id, (s: GameStateSignal) => {
        void refreshModSession(s.session_id);
      });
    }, 0);
    pollRef.current = setInterval(() => {
      void refreshModSession(session.session_id);
      void fetchParticipants(session.session_id);
      void fetchModLive(token);
      void fetchModStats(token);
    }, 3000);

    return () => {
      clearTimeout(timer);
      if (pollRef.current) clearInterval(pollRef.current);
      if (tickRef.current) clearInterval(tickRef.current);
      unsub?.();
    };
  }, [session, fetchParticipants, refreshModSession, fetchModLive, fetchModStats, token]);

  useEffect(() => {
    const endsAt = modSession?.timer_ends_at ?? null;
    if (tickRef.current) clearInterval(tickRef.current);
    const timer = setTimeout(() => {
      if (!endsAt) {
        setRemaining(null);
        return;
      }
      const update = () => setRemaining(formatRemaining(remainingMs(endsAt) ?? 0));
      update();
      tickRef.current = setInterval(update, 1000);
    }, 0);
    return () => {
      clearTimeout(timer);
      if (tickRef.current) clearInterval(tickRef.current);
    };
  }, [modSession?.timer_ends_at]);

  // Muat ringkasan sesi saat sesi selesai; kosongkan saat belum.
  useEffect(() => {
    const st = modSession?.status ?? session?.status;
    const timer = setTimeout(() => {
      if (st !== "completed" && st !== "ended") {
        setResults(null);
        return;
      }
      void fetchModResults(token);
    }, 0);
    return () => clearTimeout(timer);
  }, [modSession?.status, session?.status, token, fetchModResults]);

  // Cerminan layar pemain — muat konten kasus ronde aktif saat sesi berjalan.
  useEffect(() => {
    let cancelled = false;
    const timer = setTimeout(() => {
      const st = modSession?.status ?? session?.status;
      const roundNoNow = modSession?.active_round_no ?? 0;
      if (!session || st !== "running" || roundNoNow <= 0) {
        setStageCase(null);
        setStageOptions([]);
        return;
      }
      void (async () => {
        const supabase = getSupabase();
        const { data: roundRow } = await supabase
          .from("session_rounds")
          .select("case_id,round_no")
          .eq("session_id", session.session_id)
          .eq("round_no", roundNoNow)
          .maybeSingle();
        if (cancelled) return;
        if (!roundRow?.case_id) {
          setStageCase(null);
          setStageOptions([]);
          return;
        }
        const [{ data: caseRow }, { data: optRows }] = await Promise.all([
          supabase
            .from("cases")
            .select("id,title,category,scenario,lesson,reflection,biblical_wisdom")
            .eq("id", roundRow.case_id)
            .maybeSingle(),
          supabase
            .from("case_decisions")
            .select("option_code,decision_text")
            .eq("case_id", roundRow.case_id)
            .order("option_code"),
        ]);
        if (cancelled) return;
        setStageCase(
          caseRow && roundRow
            ? {
                round_no: roundRow.round_no ?? roundNoNow,
                case_id: roundRow.case_id,
                title: caseRow.title,
                category: caseRow.category,
                scenario: caseRow.scenario,
                lesson: caseRow.lesson,
                reflection: caseRow.reflection,
                biblical_wisdom: (caseRow.biblical_wisdom ?? []) as StageCaseDetail["biblical_wisdom"],
              }
            : null,
        );
        setStageOptions((optRows as { option_code: string; decision_text: string }[]) ?? []);
      })();
    }, 0);
    return () => {
      clearTimeout(timer);
      cancelled = true;
    };
  }, [session, modSession?.status, modSession?.active_phase, modSession?.active_round_no]);

  /* ------------------------------ aksi mod ------------------------------- */

  async function createSession() {
    if (!token) return;
    setError(null);
    setCreating(true);
    try {
      const supabase = getSupabase();
      const { data, error: err } = await supabase.rpc("mod_create_session", { p_token: token, p_config: { event_revelation_enabled: enableEvents } });
      if (err || !data || (data as { error?: string }).error) {
        if ((data as { code?: string }).code === "bad_token") {
          localStorage.removeItem("wf_moderator_token");
          router.replace("/mod");
          return;
        }
        setError((data as { error?: string }).error ?? err?.message ?? "Gagal membuat sesi.");
        return;
      }
      const info = data as SessionInfo;
      setSession(info);
      setPlan([]);
      localStorage.setItem(SESSION_KEY, JSON.stringify(info));
      setParticipants([]);
      setModSession(null);
    } catch {
      setError("Tidak dapat menghubungi server.");
    } finally {
      setCreating(false);
    }
  }

  async function callRpc(name: string, args: Record<string, unknown>) {
    if (!token || !session) return null;
    setBusy(name);
    setError(null);
    setNotice(null);
    try {
      const supabase = getSupabase();
      const { data, error: err } = await supabase.rpc(name, args);
      const res = data as { error?: string; code?: string; ok?: boolean } | null;
      if (err || !res || res.error) {
        if (res?.code === "bad_token") {
          localStorage.removeItem("wf_moderator_token");
          router.replace("/mod");
          return null;
        }
        setError(res?.error ?? err?.message ?? "Perintah gagal.");
        return null;
      }
      void refreshModSession(session.session_id);
      return res;
    } catch {
      setError("Tidak dapat menghubungi server.");
      return null;
    } finally {
      setBusy(null);
    }
  }

  async function savePlan(next: string[]) {
    setPlan(next);
    await callRpc("mod_set_round_plan", { p_token: token, p_case_ids: next });
  }

  function togglePlan(id: string) {
    if (plan.includes(id)) {
      void savePlan(plan.filter((x) => x !== id));
    } else {
      void savePlan([...plan, id]);
    }
  }

  function copyCode(code: string) {
    navigator.clipboard?.writeText(code).then(() => {
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    });
  }

  function leaveRoom() {
    localStorage.removeItem(SESSION_KEY);
    localStorage.removeItem("wf_moderator_token");
    router.replace("/mod");
  }

  /* ------------------------------- render -------------------------------- */

  if (!session) {
    return (
      <main className="flex-1 bg-slate-100">
        <div className="mx-auto flex min-h-full w-full max-w-md flex-col justify-center px-6 py-12">
          <h1 className="text-2xl font-bold text-slate-900">Live Control Room</h1>
          <p className="mt-1 text-sm text-slate-600">
            Belum ada sesi aktif. Buat sesi untuk mendapatkan kode join.
          </p>
          {error && (
            <p className="mt-3 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-700">{error}</p>
          )}
          <label className="mt-6 flex items-center gap-2 text-sm text-slate-700"><input type="checkbox" checked={enableEvents} onChange={e=>setEnableEvents(e.target.checked)} /> Aktifkan Blessing &amp; Crisis (Event Revelation)</label>
          <button
            onClick={createSession}
            disabled={creating}
            className="mt-8 rounded-lg bg-slate-900 px-4 py-3 text-sm font-semibold text-white transition hover:bg-slate-700 disabled:opacity-50"
          >
            {creating ? "Membuat sesi…" : "Buat Sesi Baru"}
          </button>
          <p className="mt-6 text-center text-xs text-slate-400">
            Status: {STATUS_LABEL[modSession?.status ?? ""] ?? "-"} · karena sesi belum membuat, panel kontrol akan tampil setelah dibuat
          </p>
          <button onClick={leaveRoom} className="mt-4 mx-auto text-xs text-slate-400 underline">
            keluar &amp; ke halaman login
          </button>
        </div>
      </main>
    );
  }

  const status = modSession?.status ?? session.status;
  const phase = modSession?.active_phase ?? null;
  const roundNo = modSession?.active_round_no ?? 0;
  const roundCount = modSession?.config?.case_ids?.length ?? 0;
  const canPlan = status === "lobby";
  const phaseIndex = phase ? PHASE_ORDER.indexOf(phase as (typeof PHASE_ORDER)[number]) : -1;

  return (
    <main className="flex-1 bg-slate-100 pb-10">
      <div className="mx-auto w-full max-w-2xl px-6 py-10">
        <div className="flex items-center justify-between">
          <h1 className="text-2xl font-bold text-slate-900">Live Control Room</h1>
          <button onClick={leaveRoom} className="text-xs text-slate-500 underline hover:text-slate-700">
            keluar
          </button>
        </div>

        {/* Kode sesi */}
        <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-6 text-center shadow-sm">
          <p className="text-xs font-semibold uppercase tracking-[0.25em] text-slate-500">
            Kode sesi — bagikan ke peserta
          </p>
          <p className="mt-3 text-5xl font-black tracking-[0.35em] text-slate-900 select-all">
            {session.code}
          </p>
          <div className="mt-4 flex justify-center gap-2">
            <button
              onClick={() => copyCode(session.code)}
              className="rounded-lg border border-slate-300 px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
            >
              {copied ? "Tersalin ✓" : "Salin kode"}
            </button>
            <Link
              href="/player/"
              className="rounded-lg border border-slate-300 px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-50"
            >
              Buka halaman join
            </Link>
          </div>
          <p className="mt-4 text-xs text-slate-400">
            Status: <span className="font-semibold">{status}</span> · peserta {participants.length}
            {status === "running" && roundNo > 0 ? (
              <> · ronde {roundNo}/{roundCount}</>
            ) : null}
          </p>
        </div>

        {error && (
          <p className="mt-3 rounded-lg bg-red-50 px-3 py-2 text-sm text-red-700">{error}</p>
        )}
        {notice && (
          <p className="mt-3 rounded-lg bg-emerald-50 px-3 py-2 text-sm text-emerald-700">{notice}</p>
        )}

        {/* Sesi sudah selesai — join ditolak server; minta buat sesi baru */}
        {(status === "completed" || status === "ended") && (
          <div className="mt-6 rounded-2xl border border-amber-300 bg-amber-50 p-5">
            <p className="text-sm font-semibold text-amber-900">
              Sesi sudah selesai{status === "completed" ? " (semua ronde habis)" : " (diakhiri manual)"}
            </p>
            <p className="mt-1 text-xs text-amber-800">
              Kode <span className="font-mono font-bold">{session.code}</span> tidak dapat di-join
              oleh pemain lagi. Untuk memainkan sesi selanjutnya, buat sesi baru — kode join baru
              akan diterbitkan.
            </p>
            <button
              onClick={createSession}
              disabled={creating}
              className="mt-3 rounded-lg bg-amber-600 px-4 py-2.5 text-sm font-semibold text-white transition hover:bg-amber-500 disabled:opacity-50"
            >
              {creating ? "Membuat sesi baru…" : "+ Buat Sesi Baru"}
            </button>
          </div>
        )}

        {/* Ringkasan sesi — papan peringkat + agregat pilihan per ronde */}
        {(status === "completed" || status === "ended") && results && (
          <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
            <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
              Ringkasan sesi {results.session.code}
            </p>
            <p className="mt-1 text-xs text-slate-500">
              {results.session.completed_rounds} ronde termainkan ·{" "}
              {results.leaderboard?.length ?? 0} pemain
            </p>
            <table className="mt-3 w-full text-xs">
              <thead>
                <tr className="text-left uppercase tracking-wider text-slate-400">
                  <th className="pb-2">#</th>
                  <th className="pb-2">Pemain</th>
                  <th className="pb-2 text-right">Cap</th>
                  <th className="pb-2 text-right">Tru</th>
                  <th className="pb-2 text-right">Int</th>
                  <th className="pb-2 text-right">Wis</th>
                  <th className="pb-2 text-right">Imp</th>
                  <th className="pb-2 text-right">Status</th>
                </tr>
              </thead>
              <tbody>
                {(results.leaderboard ?? []).map((row) => (
                  <tr key={row.nickname + row.rank} className="border-t border-slate-100">
                    <td className="py-1.5 text-slate-400">{row.rank}</td>
                    <td className="py-1.5 font-semibold text-slate-800">{row.nickname}</td>
                    <td className="py-1.5 text-right font-semibold text-slate-900">{Math.round(row.capital)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.trust)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.integrity)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.wisdom)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.impact)}</td>
                    <td className="py-1.5 text-right">
                      {row.is_eliminated ? (
                        <span className="text-red-500">eliminasi</span>
                      ) : (
                        <span className="text-emerald-600">bertahan</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            {results.round_counts.length > 0 && (
              <div className="mt-4 border-t border-slate-100 pt-3">
                <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
                  Agregat pilihan per ronde
                </p>
                <ul className="mt-2 space-y-1.5">
                  {results.round_counts.map((rc) => (
                    <li key={rc.round_no} className="flex items-center justify-between gap-2">
                      <span className="text-xs text-slate-700">
                        <span className="font-bold">R{rc.round_no}</span> · {rc.case_id} {rc.title}
                      </span>
                      <span className="text-xs text-slate-500">
                        A {rc.counts.A ?? 0} · B {rc.counts.B ?? 0} · C {rc.counts.C ?? 0} · D{" "}
                        {rc.counts.D ?? 0}
                      </span>
                    </li>
                  ))}
                </ul>
              </div>
            )}
          </div>
        )}

        {/* Panel kontrol fase */}
        <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
          <div className="flex items-center justify-between">
            <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
              Kontrol fase — {STATUS_LABEL[status] ?? status}
            </p>
            {remaining && (
              <span className="rounded-md bg-slate-900 px-2 py-1 text-xs font-bold text-white">
                ⏱ {remaining}
              </span>
            )}
          </div>

          {phase && (
            <p className="mt-3 text-sm text-slate-700">
              Fase aktif: <span className="font-semibold text-slate-900">{PHASE_LABEL[phase as keyof typeof PHASE_LABEL]}</span>
              {status === "paused" && <span className="text-red-600"> (dijeda)</span>}
            </p>
          )}

          {phase === "next_round" && status === "running" && (
            <p className="mt-2 rounded-lg bg-emerald-50 px-3 py-2 text-xs text-emerald-800">
              Ronde {roundNo}/{roundCount || "?"} selesai — tekan{" "}
              <span className="font-bold">Maju →</span> untuk membuka kasus berikutnya
              {roundNo >= roundCount ? " (ini ronde terakhir; Maju = selesaikan sesi)" : " dengan kode sesi yang sama"}.
            </p>
          )}

          <div className="mt-4 grid grid-cols-2 gap-2 sm:grid-cols-3">
            {status === "lobby" && (
              <button
                onClick={() => void callRpc("mod_start_game", { p_token: token })}
                disabled={busy !== null || plan.length === 0}
                className="col-span-2 sm:col-span-3 rounded-lg bg-emerald-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-emerald-500 disabled:opacity-40"
              >
                {busy === "mod_start_game" ? "Memulai…" : plan.length === 0 ? "Pilih kasus dulu untuk mulai" : "▶ Mulai Sesi"}
              </button>
            )}
            {status === "paused" && (
              <button
                onClick={() => void callRpc("mod_resume_game", { p_token: token })}
                disabled={busy !== null}
                className="col-span-2 sm:col-span-3 rounded-lg bg-emerald-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-emerald-500 disabled:opacity-40"
              >
                Resume
              </button>
            )}
            {status === "running" && (
              <>
                <button
                  onClick={() => void callRpc("mod_back_phase", { p_token: token })}
                  disabled={busy !== null || phaseIndex <= 0 || phase === "event_revelation"}
                  className="rounded-lg border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-50 disabled:opacity-40"
                >
                  ← Mundur
                </button>
                <button
                  onClick={() => void callRpc("mod_advance_phase", { p_token: token })}
                  disabled={busy !== null || (phase === "event_revelation" && appliedEventKey !== `${session.session_id}:${roundNo}`)}
                  className="rounded-lg bg-slate-900 px-4 py-2 text-sm font-semibold text-white hover:bg-slate-700 disabled:opacity-40"
                >
                  Maju →
                </button>
                <button
                  onClick={() => void callRpc("mod_pause_game", { p_token: token })}
                  disabled={busy !== null}
                  className="rounded-lg border border-amber-300 bg-amber-50 px-4 py-2 text-sm font-medium text-amber-800 hover:bg-amber-100 disabled:opacity-40"
                >
                  Jeda
                </button>
              </>
            )}
            {(status === "running" || status === "paused") && (
              <button
                onClick={() => {
                  if (confirm("Akhiri sesi? Progres yang ada akan dikonfirmasi sebagai hasil akhir.")) {
                    void callRpc("mod_end_game", { p_token: token }).then((r) => {
                      if (r?.ok) setNotice("Sesi diakhiri.");
                    });
                  }
                }}
                disabled={busy !== null}
                className="col-span-2 rounded-lg border border-red-200 bg-red-50 px-4 py-2 text-sm font-medium text-red-700 hover:bg-red-100 sm:col-span-1 disabled:opacity-40"
              >
                Akhiri Sesi
              </button>
            )}
          </div>
        </div>

        {status === "running" && phase === "event_revelation" && <EventRevelation key={`${session.session_id}:${roundNo}`} role="moderator" token={token} sessionId={session.session_id} roundNo={roundNo} roundCount={roundCount} onApplied={()=>setAppliedEventKey(`${session.session_id}:${roundNo}`)} />}

        {/* Cerminan layar pemain — konten kasus sesuai fase aktif */}
        {status === "running" &&
          stageCase &&
          (phase === "reveal" ||
            phase === "information" ||
            phase === "decision" ||
            phase === "lock" ||
            phase === "wisdom") && <StageViewCard c={stageCase} options={stageOptions} phase={phase} />}

        {/* Live count moderator */}
        {status === "running" && liveCounts && liveCounts.round_no === roundNo && (
          <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
            <div className="flex items-center justify-between">
              <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
                Live count — ronde {liveCounts.round_no}
              </p>
              <span className="text-xs text-slate-400">agregat, tanpa identitas pemilih</span>
            </div>
            <div className="mt-3 space-y-2">
              {(["A", "B", "C", "D"] as const).map((code) => {
                const n = liveCounts.counts[code] ?? 0;
                const totalVotes =
                  (liveCounts.counts.A ?? 0) + (liveCounts.counts.B ?? 0) +
                  (liveCounts.counts.C ?? 0) + (liveCounts.counts.D ?? 0);
                const pct = totalVotes > 0 ? Math.round((n / totalVotes) * 100) : 0;
                return (
                  <div key={code} className="flex items-center gap-2">
                    <span className="w-5 text-xs font-black text-slate-900">{code}</span>
                    <div className="h-3 flex-1 overflow-hidden rounded-full bg-slate-100">
                      <div
                        className="h-full rounded-full bg-slate-800"
                        style={{ width: `${Math.max(pct, 2)}%` }}
                      />
                    </div>
                    <span className="w-16 text-right text-xs text-slate-600">
                      {n} · {pct}%
                    </span>
                  </div>
                );
              })}
            </div>
            <p className="mt-3 text-center text-xs text-slate-500">
              Belum memilih: <span className="font-semibold text-slate-900">{liveCounts.pending}</span> dari{" "}
              {liveCounts.participants} peserta aktif
            </p>
          </div>
        )}

        {/* Statistik pemain — live per pemain (Capital dulu, tereliminasi di bawah) */}
        {(status === "running" || status === "paused") && liveStats.length > 0 && (
          <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
            <div className="flex items-center justify-between">
              <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
                Statistik pemain — live
              </p>
              <span className="text-xs text-slate-400">{liveStats.length} peserta</span>
            </div>
            <table className="mt-3 w-full text-xs">
              <thead>
                <tr className="text-left uppercase tracking-wider text-slate-400">
                  <th className="pb-2">Pemain</th>
                  <th className="pb-2 text-right">Capital</th>
                  <th className="pb-2 text-right">Trust</th>
                  <th className="pb-2 text-right">Int</th>
                  <th className="pb-2 text-right">Wis</th>
                  <th className="pb-2 text-right">Imp</th>
                  <th className="pb-2 text-right">Status</th>
                </tr>
              </thead>
              <tbody>
                {liveStats.map((row) => (
                  <tr
                    key={row.id}
                    className={`border-t border-slate-100 ${
                      row.is_eliminated ? "opacity-60" : ""
                    }`}
                  >
                    <td className="py-1.5 font-semibold text-slate-800">{row.nickname}</td>
                    <td className={`py-1.5 text-right font-bold ${
                      row.capital <= 0 ? "text-red-600" : "text-slate-900"
                    }`}>
                      {Math.round(row.capital)}
                    </td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.trust)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.integrity)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.wisdom)}</td>
                    <td className="py-1.5 text-right text-slate-600">{Math.round(row.impact)}</td>
                    <td className="py-1.5 text-right">
                      {row.is_eliminated ? (
                        <span className="text-red-500">eliminasi</span>
                      ) : (
                        <span className="text-emerald-600">aktif</span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
            <p className="mt-3 text-center text-xs text-slate-400">
              urutan: Capital tertinggi dulu · tereliminasi di bawah
            </p>
          </div>
        )}

        {/* Pemilihan urutan kasus */}
        <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
          <div className="flex items-center justify-between">
            <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
              Urutan kasus ({plan.length} dipilih)
            </p>
            {!canPlan && (
              <span className="text-xs text-slate-400">terkunci saat sesi berjalan</span>
            )}
          </div>
          <p className="mt-2 rounded-lg bg-blue-50 px-3 py-2 text-xs leading-relaxed text-blue-800">
            <span className="font-semibold">Satu sesi = satu kode join.</span> Semua kasus yang
            dipilih dimainkan <span className="font-semibold">berurutan</span> (ronde 1…{plan.length || "N"}){" "}
            dengan kode yang sama — pemain tidak perlu join ulang. Rekomendasi: pilih{" "}
            <span className="font-semibold">10-20 kasus</span> untuk sesi penuh yang menantang.
          </p>
          {canPlan && plan.length > 0 && (
            <p className="mt-2 text-xs text-slate-600">
              Urutan main: {plan.map((id, i) => `${i + 1}.${id}`).join("  →  ")}
            </p>
          )}
          <ul className="mt-3 max-h-72 overflow-y-auto divide-y divide-slate-100">
            {cases.map((c) => {
              const idx = plan.indexOf(c.id);
              return (
                <li key={c.id}>
                  <button
                    onClick={() => canPlan && togglePlan(c.id)}
                    disabled={!canPlan}
                    className={`flex w-full items-center justify-between px-2 py-2.5 text-left text-sm transition ${
                      !canPlan
                        ? "cursor-default opacity-60"
                        : idx >= 0
                          ? "bg-emerald-50 hover:bg-emerald-100"
                          : "hover:bg-slate-50"
                    }`}
                  >
                    <span className="flex flex-col">
                      <span className="text-xs font-mono text-slate-500">{c.id} · {c.category}</span>
                      <span className="text-slate-800">{c.title}</span>
                    </span>
                    {idx >= 0 && (
                      <span className="rounded-full bg-emerald-600 px-2 py-0.5 text-xs font-bold text-white">
                        {idx + 1}
                      </span>
                    )}
                  </button>
                </li>
              );
            })}
          </ul>
        </div>

        {/* Peserta */}
        <div className="mt-6 rounded-2xl border border-slate-200 bg-white p-4 shadow-sm">
          <p className="mb-2 px-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
            Peserta ({participants.length})
          </p>
          {participants.length === 0 ? (
            <p className="px-2 py-4 text-center text-sm text-slate-400">
              Belum ada peserta.
            </p>
          ) : (
            <ul className="divide-y divide-slate-100">
              {participants.map((p, i) => (
                <li key={p.id} className="flex items-center justify-between px-2 py-2.5">
                  <span className="flex items-center gap-2 text-sm text-slate-800">
                    <span className="text-xs text-slate-400">{i + 1}</span>
                    {p.nickname}
                  </span>
                  <span className="text-xs text-slate-400">{p.is_eliminated ? "eliminasi" : "aktif"}</span>
                </li>
              ))}
            </ul>
          )}
        </div>
      </div>
    </main>
  );
}

const STATUS_LABEL: Record<string, string> = {
  draft: "Menyiapkan",
  lobby: "Lobby — menunggu mulai",
  running: "Berjalan",
  paused: "Dijeda",
  completed: "Selesai (otomatis)",
  ended: "Diakhiri",
};
