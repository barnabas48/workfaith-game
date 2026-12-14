"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import EventRevelation from "@/components/EventRevelation";
import { getSupabase } from "@/lib/supabase";
import { formatRemaining, remainingMs, subscribeGameState } from "@/lib/realtime";
import { PHASE_LABEL, type SessionStatus } from "@/lib/types";

/**
 * Layar Pemain (Milestone 4).
 * Semua fase dikendalikan server (§6). Konten yang tampil tergantung fase aktif:
 * Reveal → Information → Decision (tombol + live count) → Lock → Consequence →
 * Wisdom → Results (papan peringkat sesi).
 * Timer adalah countdown visual; ketepatan waktu keputusan tetap menunggu server.
 */

interface PlayerState {
  player: { id: string; session_id: string; nickname: string; is_eliminated: boolean };
  session: {
    id: string;
    code: string;
    status: SessionStatus;
    active_phase: string | null;
    active_round_no: number;
    round_count: number;
    timer_ends_at: string | null;
  };
  round: {
    round_no: number;
    case: {
      id: string;
      title: string;
      category: string;
      scenario?: string;
      lesson?: string;
      reflection?: string;
    } | null;
    options: { option_code: string; decision_text: string }[] | null;
  } | null;
  consequence: {
    round_no: number;
    option_code: string;
    decision_text: string;
    capital_before: number;
    capital_percent: number;
    capital_after: number;
    trust_before: number;
    trust_delta: number;
    trust_after: number;
    integrity_before: number;
    integrity_delta: number;
    integrity_after: number;
    wisdom_before: number;
    wisdom_delta: number;
    wisdom_after: number;
    impact_before: number;
    impact_delta: number;
    impact_after: number;
  } | null;
  wisdom: {
    round_no: number;
    case_id: string;
    title: string;
    lesson: string;
    reflection: string;
    biblical_wisdom: { reference: string; principle: string; context: string }[];
  } | null;
  stats: {
    capital: number;
    trust: number;
    integrity: number;
    wisdom: number;
    impact: number;
  };
}

/** Live count agregat (tanpa identitas pemilih — §5). */
interface LiveCounts {
  round_no: number;
  phase: string | null;
  counts: { A: number; B: number; C: number; D: number };
  decided: number;
  participants: number;
  my_option: string | null;
}

/** Baris papan peringkat hasil sesi (tanpa pilihan individual — §5). */
interface LeaderRow {
  nickname: string;
  capital: number;
  trust: number;
  integrity: number;
  wisdom: number;
  impact: number;
  is_eliminated: boolean;
  rank: number;
}

interface SessionResults {
  session: { code: string; status: string; round_count: number; completed_rounds: number };
  me: { nickname: string; is_eliminated: boolean };
  alive: number;
  total: number;
  leaderboard: LeaderRow[] | null;
}

/** Layar hasil sesi — papan peringkat agregat. */
function ResultsBoard({ r }: { r: SessionResults }) {
  const fmt = (n: number) => {
    const v = Number(n ?? 0);
    return Number.isInteger(v) ? String(v) : v.toFixed(1);
  };
  return (
    <div className="rounded-2xl border border-slate-200 bg-white p-5 shadow-sm">
      <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
        Hasil sesi {r.session.code}
      </p>
      <p className="mt-1 text-sm text-slate-700">
        {r.session.status === "completed" ? "Semua ronde selesai" : "Sesi diakhiri"} ·{" "}
        {r.session.completed_rounds}/{r.session.round_count} ronde · {r.alive}/{r.total} pemain
        bertahan
      </p>
      <table className="mt-4 w-full text-sm">
        <thead>
          <tr className="text-left text-[10px] uppercase tracking-wider text-slate-400">
            <th className="pb-2 font-medium">#</th>
            <th className="pb-2 font-medium">Pemain</th>
            <th className="pb-2 text-right font-medium">Capital</th>
            <th className="pb-2 text-right font-medium">Status</th>
          </tr>
        </thead>
        <tbody>
          {(r.leaderboard ?? []).map((row) => (
            <tr
              key={row.nickname + row.rank}
              className={`border-t border-slate-100 ${
                row.nickname === r.me.nickname ? "bg-emerald-50" : ""
              }`}
            >
              <td className="py-2 text-slate-400">{row.rank}</td>
              <td className="py-2">
                <span className="font-semibold text-slate-900">{row.nickname}</span>
                {row.nickname === r.me.nickname && (
                  <span className="ml-2 text-[10px] font-bold uppercase text-emerald-600">kamu</span>
                )}
              </td>
              <td className="py-2 text-right font-semibold text-slate-900">{fmt(row.capital)}</td>
              <td className="py-2 text-right">
                {row.is_eliminated ? (
                  <span className="text-xs text-red-500">tereliminasi</span>
                ) : (
                  <span className="text-xs text-emerald-600">bertahan</span>
                )}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="mt-3 text-center text-xs text-slate-400">
        Ranking: pemain bertahan di atas yang tereliminasi, lalu Capital tertinggi (§10 —
        syarat menang penuh mengikuti konfigurasi moderator).
      </p>
    </div>
  );
}

/** Kartu Biblical Wisdom — pelajaran, ayat, refleksi (data seed kasus). */
function WisdomCard({ w }: { w: NonNullable<PlayerState["wisdom"]> }) {
  return (
    <div className="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
      <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
        Biblical Wisdom · Ronde {w.round_no}
      </p>
      <h2 className="mt-2 text-base font-bold text-slate-900">{w.title}</h2>
      <p className="mt-3 text-sm leading-relaxed text-slate-700">{w.lesson}</p>
      <ul className="mt-4 space-y-3">
        {(w.biblical_wisdom ?? []).map((item, i) => (
          <li key={i} className="rounded-xl bg-slate-50 p-4">
            <p className="text-sm font-bold text-slate-900">{item.reference}</p>
            <p className="mt-1 text-sm text-slate-700">{item.principle}</p>
            <p className="mt-2 text-xs leading-relaxed text-slate-600">{item.context}</p>
          </li>
        ))}
      </ul>
      <div className="mt-4 rounded-xl border border-amber-200 bg-amber-50 p-4">
        <p className="text-xs font-semibold uppercase tracking-wider text-amber-700">Refleksi</p>
        <p className="mt-1 whitespace-pre-line text-sm text-amber-900">{w.reflection}</p>
      </div>
      <p className="mt-4 text-center text-xs text-slate-400">
        Menunggu moderator melanjutkan…
      </p>
    </div>
  );
}

const STATUS_LABEL: Record<string, string> = {
  draft: "Menyiapkan…",
  lobby: "Menunggu moderator",
  running: "Sesi sedang berjalan",
  paused: "Sesi dijeda",
  completed: "Sesi selesai",
  ended: "Sesi diakhiri",
};

/** Rincian konsekuensi pribadi sebelum → perubahan → sesudah (Milestone 5). */
function ConsequenceCard({ c, eliminated }: { c: NonNullable<PlayerState["consequence"]>; eliminated: boolean }) {
  const rows: { label: string; before: number; after: number; delta: number }[] = [
    {
      label: "Capital",
      before: Number(c.capital_before),
      after: Number(c.capital_after),
      delta: Number(c.capital_after) - Number(c.capital_before),
    },
    { label: "Trust", before: c.trust_before, after: c.trust_after, delta: c.trust_delta },
    { label: "Integrity", before: c.integrity_before, after: c.integrity_after, delta: c.integrity_delta },
    { label: "Wisdom", before: c.wisdom_before, after: c.wisdom_after, delta: c.wisdom_delta },
    { label: "Impact", before: c.impact_before, after: c.impact_after, delta: c.impact_delta },
  ];
  const fmt = (n: number) => {
    const r = Math.round(n * 10) / 10;
    return Number.isInteger(r) ? String(r) : r.toFixed(1);
  };
  return (
    <div className="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
      <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
        Konsekuensi ronde {c.round_no}
      </p>
      <h2 className="mt-2 text-base font-bold text-slate-900">
        Keputusanmu: <span className="font-black">{c.option_code}</span>
      </h2>
      <p className="mt-1 text-sm leading-relaxed text-slate-600">{c.decision_text}</p>
      <table className="mt-4 w-full text-sm">
        <thead>
          <tr className="text-left text-[10px] uppercase tracking-wider text-slate-400">
            <th className="pb-2 font-medium">Indikator</th>
            <th className="pb-2 text-right font-medium">Sebelum</th>
            <th className="pb-2 text-right font-medium">Perubahan</th>
            <th className="pb-2 text-right font-medium">Sesudah</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.label} className="border-t border-slate-100">
              <td className="py-2 text-slate-700">{r.label}</td>
              <td className="py-2 text-right text-slate-500">{fmt(r.before)}</td>
              <td
                className={`py-2 text-right font-semibold ${
                  r.delta > 0 ? "text-emerald-600" : r.delta < 0 ? "text-red-600" : "text-slate-400"
                }`}
              >
                {r.delta > 0 ? "+" : ""}
                {fmt(r.delta)}
              </td>
              <td className="py-2 text-right font-semibold text-slate-900">{fmt(r.after)}</td>
            </tr>
          ))}
        </tbody>
      </table>
      {eliminated && (
        <p className="mt-4 rounded-lg bg-red-50 px-3 py-2 text-center text-xs font-semibold text-red-700">
          Titik nol tercapai — kamu tereliminasi dari sesi.
        </p>
      )}
      <p className="mt-4 text-center text-xs text-slate-400">
        Menunggu moderator melanjutkan ke fase berikutnya…
      </p>
    </div>
  );
}

export default function PlayerRoomPage() {
  const router = useRouter();
  const [state, setState] = useState<PlayerState | null>(null);
  const [eventToken, setEventToken] = useState<string|null>(null);
  useEffect(()=>{setEventToken(localStorage.getItem("wf_player_token"));},[]);
  const [participants, setParticipants] = useState(0);
  const [remaining, setRemaining] = useState<string | null>(null);
  const [live, setLive] = useState<LiveCounts | null>(null);
  const [results, setResults] = useState<SessionResults | null>(null);
  const [myVote, setMyVote] = useState<string | null>(null);
  const [submitting, setSubmitting] = useState<string | null>(null);
  const [submitError, setSubmitError] = useState<string | null>(null);
  const pollRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const tickRef = useRef<ReturnType<typeof setInterval> | null>(null);
  const roundRef = useRef(0);

  const refresh = useCallback(async (playerToken: string) => {
    const supabase = getSupabase();
    const { data, error: rpcError } = await supabase.rpc("get_player_state", {
      p_token: playerToken,
    });
    const result = data as PlayerState | { error: string } | null;
    if (!result || rpcError || "error" in result) {
      localStorage.removeItem("wf_player_token");
      router.replace("/player");
      return;
    }
    setState(result);
    if (roundRef.current !== result.session.active_round_no) {
      roundRef.current = result.session.active_round_no;
      setMyVote(null);
      setSubmitError(null);
    }
    const { count } = await supabase
      .from("players")
      .select("id", { count: "exact", head: true })
      .eq("session_id", result.player.session_id);
    if (count !== null) setParticipants(count);
  }, [router]);

  /** Live count agregat — dipakai saat fase decision (setelah memilih) dan lock. */
  const fetchLive = useCallback(async (playerToken: string) => {
    const supabase = getSupabase();
    const { data } = await supabase.rpc("get_live_counts", { p_token: playerToken });
    const res = data as (LiveCounts & { error?: string }) | null;
    if (res && !res.error) {
      setLive(res);
      // pulihkan pilihan terakhir dari server (mis. setelah refresh/kembali)
      if (res.my_option) setMyVote(res.my_option);
    }
  }, []);

  /** Hasil sesi (papan peringkat) — dimuat saat sesi completed/ended. */
  const fetchResults = useCallback(async (playerToken: string) => {
    const supabase = getSupabase();
    const { data } = await supabase.rpc("get_session_results", { p_token: playerToken });
    const res = data as (SessionResults & { error?: string }) | null;
    if (res && !res.error) setResults(res);
  }, []);

  useEffect(() => {
    let unsub: (() => void) | null = null;
    const timer = setTimeout(() => {
      const playerToken = localStorage.getItem("wf_player_token");
      if (!playerToken) {
        router.replace("/player");
        return;
      }
      void refresh(playerToken);
      if (state?.session.id) {
        unsub = subscribeGameState(state.session.id, () => {
          void refresh(playerToken);
        });
      }
    }, 0);
    pollRef.current = setInterval(() => {
      const playerToken = localStorage.getItem("wf_player_token");
      if (playerToken) {
        void refresh(playerToken);
        void fetchLive(playerToken);
      }
    }, 3000);
    return () => {
      clearTimeout(timer);
      if (pollRef.current) clearInterval(pollRef.current);
      if (tickRef.current) clearInterval(tickRef.current);
      unsub?.();
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state?.session.id, fetchLive]);

  useEffect(() => {
    const endsAt = state?.session.timer_ends_at ?? null;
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
  }, [state?.session.timer_ends_at]);

  useEffect(() => {
    const status = state?.session.status;
    const timer = setTimeout(() => {
      if (status !== "completed" && status !== "ended") {
        setResults(null);
        return;
      }
      const playerToken = localStorage.getItem("wf_player_token");
      if (playerToken) void fetchResults(playerToken);
    }, 0);
    return () => clearTimeout(timer);
  }, [state?.session.status, fetchResults]);

  /* ------------------------------- render -------------------------------- */

  if (!state) {
    return (
      <main className="flex-1 grid place-items-center bg-slate-100">
        <p className="text-sm text-slate-500">Memuat status…</p>
      </main>
    );
  }

  const { player, session, round, stats } = state;
  const phase = session.active_phase;

  async function submitDecision(code: string) {
    const playerToken = localStorage.getItem("wf_player_token");
    // myVote boleh non-null: pemain boleh mengganti pilihan selama fase decision
    if (!playerToken || submitting !== null) return;
    setSubmitting(code);
    setSubmitError(null);
    try {
      const supabase = getSupabase();
      const { data } = await supabase.rpc("submit_decision", {
        p_token: playerToken,
        p_option_code: code,
      });
      const res = data as { ok?: boolean; error?: string } | null;
      if (res?.ok) {
        setMyVote(code);
        await fetchLive(playerToken);
      } else {
        setSubmitError(res?.error ?? "Gagal mengirim keputusan.");
      }
    } catch {
      setSubmitError("Tidak dapat menghubungi server.");
    } finally {
      setSubmitting(null);
    }
  }

  const ringkas = (
    [
      ["capital", "Capital"],
      ["trust", "Trust"],
      ["integrity", "Integrity"],
      ["wisdom", "Wisdom"],
      ["impact", "Impact"],
    ] as const
  ).map(([key, label]) => (
    <div
      key={key}
      className="flex items-center justify-between rounded-lg bg-slate-50 px-3 py-2"
    >
      <dt className="text-slate-600">{label}</dt>
      <dd className="font-semibold text-slate-900">{Math.round(Number(stats?.[key] ?? 0))}</dd>
    </div>
  ));

  return (
    <main className="flex-1 bg-slate-100 pb-10">
      <div className="mx-auto w-full max-w-md px-6 pt-8">
        {/* Kartu identitas */}
        <div className="rounded-2xl border border-slate-200 bg-white p-5 text-center shadow-sm">
          <p className="text-xs uppercase tracking-[0.25em] text-slate-500">{player.nickname}</p>
          <p className="mt-0.5 text-[10px] text-slate-400">
            Sesi {session.code} · {participants} peserta
            {session.active_round_no > 0 ? ` · ronde ${session.active_round_no}/${session.round_count || "?"}` : ""}
          </p>
          {remaining && (
            <p className="mt-2 inline-block rounded-md bg-slate-900 px-3 py-1 text-sm font-bold text-white">
              ⏱ {remaining}
            </p>
          )}
        </div>

        {/* Banner eliminasi */}
        {player.is_eliminated && (
          <div className="mt-4 rounded-2xl border border-red-200 bg-red-50 p-4 text-center">
            <p className="text-sm font-semibold text-red-700">Tereliminasi</p>
            <p className="mt-1 text-xs text-red-600">
              Indikatormu mencapai titik nol. Kamu masih dapat menyaksikan sisa sesi.
            </p>
          </div>
        )}

        {/* Konten sesuai fase */}
        <div className="mt-4">
          {session.status === "lobby" && (
            <div className="rounded-2xl border border-amber-200 bg-amber-50 p-4 text-center">
              <p className="text-sm font-medium text-amber-900">Menunggu moderator memulai sesi…</p>
              <p className="mt-1 text-xs text-amber-700">
                Kamu boleh menutup layar ini — saat membuka kembali via browser yang
                sama, kamu akan dipulihkan ke posisi terakhir.
              </p>
            </div>
          )}

          {session.status === "paused" && (
            <div className="rounded-2xl border border-slate-300 bg-slate-200 p-4 text-center">
              <p className="text-sm font-medium text-slate-700">Sesi dijeda oleh moderator…</p>
            </div>
          )}

          {(session.status === "completed" || session.status === "ended") &&
            (results ? (
              <ResultsBoard r={results} />
            ) : (
              <div className="rounded-2xl border border-slate-300 bg-white p-4 text-center">
                <p className="text-sm font-medium text-slate-800">
                  {STATUS_LABEL[session.status]}. Memuat hasil sesi…
                </p>
              </div>
            ))}

          {session.status === "running" && phase === "event_revelation" && <EventRevelation key={`${session.id}:${session.active_round_no}`} role="player" token={eventToken} sessionId={session.id} roundNo={session.active_round_no} roundCount={session.round_count} playerId={player.id} />}
          {session.status === "running" && round?.case && phase && phase !== "event_revelation" && (
            <div className="space-y-4">
              <p className="text-center text-xs font-semibold uppercase tracking-widest text-slate-500">
                {PHASE_LABEL[phase as keyof typeof PHASE_LABEL]} · Ronde {round.round_no}
              </p>

              {/* Reveal */}
              {phase === "reveal" && (
                <div className="rounded-2xl border border-slate-200 bg-white p-6 text-center shadow-sm">
                  <p className="text-xs font-medium uppercase tracking-wider text-slate-500">
                    {round.case.category}
                  </p>
                  <h1 className="mt-2 text-xl font-bold text-slate-900">{round.case.title}</h1>
                  <p className="mt-3 text-xs text-slate-500">Menunggu moderator menampilkan skenario…</p>
                </div>
              )}

              {/* Information / Decision / Lock */}
              {phase !== "reveal" && (
                <div className="rounded-2xl border border-slate-200 bg-white p-6 shadow-sm">
                  <p className="text-xs font-medium uppercase tracking-wider text-slate-500">
                    {round.case.category} · {round.case.id}
                  </p>
                  <h1 className="mt-1 text-lg font-bold text-slate-900">{round.case.title}</h1>
                  <p className="mt-3 whitespace-pre-line text-sm leading-relaxed text-slate-700">
                    {round.case.scenario}
                  </p>

                  {(phase === "decision" || phase === "lock") && (
                    <div className="mt-5 space-y-2">
                      <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
                        Pilihan keputusan
                      </p>
                      {(round.options ?? []).map((opt) => {
                        const mine = myVote === opt.option_code;
                        const canClick =
                          phase === "decision" &&
                          submitting === null &&
                          !player.is_eliminated;
                        return (
                          <button
                            key={opt.option_code}
                            onClick={() => canClick && void submitDecision(opt.option_code)}
                            disabled={!canClick}
                            title={
                              mine
                                ? canClick
                                  ? "Pilihanmu saat ini — klik untuk mengganti"
                                  : "Pilihanmu (terkunci)"
                                : canClick
                                  ? "Pilih / ganti ke opsi ini"
                                  : "Terkunci"
                            }
                            className={`w-full rounded-lg border px-4 py-3 text-left transition ${
                              mine
                                ? "border-emerald-500 bg-emerald-50 ring-1 ring-emerald-500"
                                : canClick
                                  ? "border-slate-200 bg-slate-50 hover:border-emerald-400 hover:bg-emerald-50"
                                  : "border-slate-200 bg-slate-50 opacity-70"
                            } ${submitting === opt.option_code ? "animate-pulse" : ""}`}
                          >
                            <p className="text-sm text-slate-700">
                              <span className="mr-2 font-black text-slate-900">{opt.option_code}</span>
                              {opt.decision_text}
                            </p>
                            {mine && (
                              <p className="mt-1 text-xs font-semibold text-emerald-700">
                                Terkirim ✓ — pilihanmu
                              </p>
                            )}
                          </button>
                        );
                      })}
                      {submitError && (
                        <p className="rounded-lg bg-red-50 px-3 py-2 text-center text-xs text-red-700">
                          {submitError}
                        </p>
                      )}
                      <p className="rounded-lg bg-amber-50 px-3 py-2 text-center text-xs text-amber-800">
                        {phase === "decision"
                          ? myVote
                            ? remaining
                              ? `Terpilih ${myVote} — kamu masih boleh mengganti selama sisa ${remaining}…`
                              : "Keputusan tersimpan. Menunggu moderator mengunci…"
                            : remaining
                              ? `Sisa waktu ${remaining} — pilih salah satu opsi; kamu boleh mengubah pilihan selama waktu belum habis.`
                              : "Pilih salah satu opsi di atas."
                          : "Pengiriman sudah ditutup (locked)."}
                      </p>
                    </div>
                  )}
                </div>
              )}

              {/* Live count agregat — tampil saat decision (setelah memilih) atau lock */}
              {session.status === "running" &&
                (phase === "decision" || phase === "lock") &&
                live &&
                live.round_no === session.active_round_no &&
                (phase === "lock" || live.my_option || myVote) && (
                  <div className="rounded-2xl border border-slate-200 bg-white p-4 shadow-sm">
                    <p className="text-xs font-semibold uppercase tracking-wider text-slate-500">
                      Pemilihan peserta — agregat anonim
                    </p>
                    <div className="mt-3 space-y-2">
                      {(["A", "B", "C", "D"] as const).map((code) => {
                        const n = live.counts[code] ?? 0;
                        const pct = live.decided > 0 ? Math.round((n / live.decided) * 100) : 0;
                        return (
                          <div key={code} className="flex items-center gap-2">
                            <span className="w-5 text-xs font-black text-slate-900">{code}</span>
                            <div className="h-2.5 flex-1 overflow-hidden rounded-full bg-slate-100">
                              <div
                                className={`h-full rounded-full ${myVote === code ? "bg-emerald-500" : "bg-slate-400"}`}
                                style={{ width: `${Math.max(pct, 2)}%` }}
                              />
                            </div>
                            <span className="w-14 text-right text-xs text-slate-600">
                              {n} · {pct}%
                            </span>
                          </div>
                        );
                      })}
                    </div>
                    <p className="mt-3 text-center text-xs text-slate-500">
                      {live.decided} dari {live.participants} peserta sudah memilih
                      {phase === "decision" ? " · menunggu moderator mengunci ronde…" : ""}
                    </p>
                  </div>
                )}

              {/* Consequence — rincian pribadi: sebelum → perubahan → sesudah */}
              {phase === "consequence" && state?.consequence && (
                <ConsequenceCard c={state.consequence} eliminated={player.is_eliminated} />
              )}

              {/* Biblical Wisdom — pelajaran + ayat + refleksi */}
              {phase === "wisdom" && state?.wisdom && <WisdomCard w={state.wisdom} />}

              {/* Menunggu ronde berikutnya */}
              {phase === "next_round" && (
                <div className="rounded-2xl border border-slate-200 bg-white p-6 text-center shadow-sm">
                  <p className="text-sm font-medium text-slate-800">Ronde selesai</p>
                  <p className="mt-1 text-xs text-slate-500">
                    Menunggu moderator membuka ronde berikutnya…
                  </p>
                </div>
              )}
            </div>
          )}
        </div>

        {/* Indikator pribadi */}
        <div className="mt-4 rounded-2xl border border-slate-200 bg-white p-4 shadow-sm">
          <p className="mb-2 text-xs font-semibold uppercase tracking-wider text-slate-500">
            Indikatormu saat ini
          </p>
          <dl className="grid grid-cols-2 gap-2 text-sm">{ringkas}</dl>
        </div>

        <button
          onClick={() => {
            localStorage.removeItem("wf_player_token");
            router.replace("/player");
          }}
          className="mt-6 w-full text-center text-xs text-slate-400 underline"
        >
          keluar dari sesi
        </button>
      </div>
    </main>
  );
}
