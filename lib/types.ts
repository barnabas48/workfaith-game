/**
 * Tipe domain WORK & FAITH v1.0 — memetakan skema database (migrations/0001_init.sql).
 * Disinkronkan dengan workfaith_dev_instructions.pdf §10 dan Case Library §18.
 */

/* ------------------------- Indikator & Gameplay ------------------------- */

export type Indicator = "capital" | "trust" | "integrity" | "wisdom" | "impact";

/** Fase per ronde, dikendalikan server (§6). */
export type GamePhase =
  | "reveal"
  | "information"
  | "decision"
  | "lock"
  | "consequence"
  | "event_revelation"
  | "wisdom"
  | "next_round";

export type SessionStatus =
  | "draft"
  | "lobby"
  | "running"
  | "paused"
  | "completed"
  | "ended";

export type CaseCategory =
  | "Business Foundation"
  | "Leadership & People"
  | "Market & Customer"
  | "Growth & Crisis"
  | "Faith in Action";

/* ------------------------------- Data ---------------------------------- */

export interface BiblicalWisdomItem {
  /** Contoh: "Amsal 16:8" */
  reference: string;
  /** Ringkasan prinsip ayat (bukan kutipan terjemahan penuh) */
  principle: string;
  /** Konteks & penerapan ayat pada dilema */
  context: string;
}

export interface CaseRecord {
  id: string; // "WF-001"
  category: CaseCategory;
  title: string;
  scenario: string;
  difficulty: "standard" | "hard";
  biblical_wisdom: BiblicalWisdomItem[];
  lesson: string;
  reflection: string;
  is_active: boolean;
  content_version: number;
}

/** Opsi keputusan beserta consequence matrix terpisah (§9). */
export interface CaseDecision {
  id: string;
  case_id: string;
  option_code: "A" | "B" | "C" | "D";
  decision_text: string;
  capital_percent: number;
  trust_delta: number;
  integrity_delta: number;
  wisdom_delta: number;
  impact_delta: number;
}

export interface GameSession {
  id: string;
  code: string;
  moderator_id: string | null;
  status: SessionStatus;
  active_phase: GamePhase | null;
  active_round_no: number;
  config: SessionConfig;
  timer_ends_at: string | null;
  created_at: string;
  updated_at: string;
}

/** Konfigurasi §19 — semuanya configurable, bukan keputusan final. */
export interface SessionConfig {
  event_revelation_enabled?: boolean;
  /** Nilai awal Capital, default 100 */
  initial_capital?: number;
  /** Nilai awal Trust/Integrity/Wisdom/Impact, default 50 */
  initial_indicator?: number;
  /** Maksimum pemain per sesi, default 50 */
  max_players?: number;
  /** Timer default per fase keputusan (detik), default 120 */
  decision_timer_seconds?: number;
  /** Jumlah ronde yang dimainkan */
  round_count?: number;
  /** Apakah moderator boleh melihat pilihan individual setelah lock */
  moderator_sees_individual?: boolean;
}

export interface PlayerRow {
  id: string;
  session_id: string;
  nickname: string;
  connection_status: "online" | "offline";
  is_eliminated: boolean;
  joined_at: string;
  last_seen_at: string | null;
}

export interface PlayerStats {
  player_id: string;
  capital: number;
  trust: number;
  integrity: number;
  wisdom: number;
  impact: number;
  eliminated_at: string | null;
  updated_at: string;
}

/** Event realtime minimum (§12). */
export type GameEventType =
  | "session.started"
  | "phase.changed"
  | "timer.updated"
  | "player.joined"
  | "player.left"
  | "decision.submitted"
  | "decision.locked"
  | "consequence.applied"
  | "player.eliminated"
  | "game.completed";

export interface GameEventRow {
  id: number;
  session_id: string;
  player_id: string | null;
  round_no: number | null;
  event_type: GameEventType;
  payload: Record<string, unknown>;
  created_at: string;
}

/** Detail akibat yang diterima satu pemain pada satu ronde. */
export interface ScoreTransactionRow {
  transaction_key: string;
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
}

/* --------------------------- Konstanta default ------------------------- */

export const DEFAULT_CONFIG: Required<
  Pick<
    SessionConfig,
    | "initial_capital"
    | "initial_indicator"
    | "max_players"
    | "decision_timer_seconds"
  >
> = {
  initial_capital: 100,
  initial_indicator: 50,
  max_players: 50,
  decision_timer_seconds: 120,
};

/** Uratan fase untuk tombol "advance" moderator (§6). */
export const PHASE_ORDER: GamePhase[] = [
  "reveal",
  "information",
  "decision",
  "lock",
  "consequence",
  "event_revelation",
  "wisdom",
  "next_round",
];

export const PHASE_LABEL: Record<GamePhase, string> = {
  reveal: "Reveal",
  information: "Information",
  decision: "Decision",
  lock: "Lock Decision",
  consequence: "Consequence",
  event_revelation: "Event Revelation",
  wisdom: "Biblical Wisdom",
  next_round: "Next Round",
};

export const INDICATOR_LABEL: Record<Indicator, string> = {
  capital: "Capital",
  trust: "Trust",
  integrity: "Integrity",
  wisdom: "Wisdom",
  impact: "Impact",
};
