-- ============================================================================
-- WORK & FAITH — Migration 0001: Struktur database + RLS
-- Versi dokumen: v1.0 (sesuai workfaith_dev_instructions.pdf §10)
-- RLS: diaktifkan di SEMUA tabel. Client (anon key) hanya dapat membaca
--      data yang memang ditujukan untuk publik/pemain.
-- ============================================================================

create extension if not exists pgcrypto;

-- ============================================================================
-- 1. MODERATORS — identitas & autentikasi moderator
-- ============================================================================
create table public.moderators (
  id            uuid primary key default gen_random_uuid(),
  name          text not null unique,
  -- Catatan MVP: password moderator diverifikasi Edge Function `mod-login`
  -- dari secret Supabase (MODERATOR_PASSWORD). Kolom ini disiapkan untuk
  -- migrasi ke hash-based auth di masa depan.
  password_hash text,
  created_at    timestamptz not null default now()
);

-- ============================================================================
-- 2. CASES + CASE_DECISIONS — sumber data konten (seed via migration terpisah)
-- ============================================================================
create table public.cases (
  id               text primary key,             -- 'WF-001' .. 'WF-020'
  category         text not null,                -- Business Foundation | Leadership & People | Market & Customer | Growth & Crisis | Faith in Action
  title            text not null,
  scenario         text not null,
  difficulty       text not null default 'standard',
  -- Array of { reference, principle, context } — teks rujukan bukan kutipan penuh
  biblical_wisdom  jsonb not null default '[]'::jsonb,
  lesson           text not null,
  reflection       text not null,
  is_active        boolean not null default true,
  content_version  integer not null default 1,   -- balancing baseline v1.0 (§15)
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

create table public.case_decisions (
  id              uuid primary key default gen_random_uuid(),
  case_id         text not null references public.cases(id) on delete cascade,
  option_code     char(1) not null check (option_code in ('A','B','C','D')),
  decision_text   text not null,
  -- Consequence matrix disimpan TERPISAH (bukan string ringkas) — catatan Case Library
  capital_percent numeric not null,              -- % perubahan Capital
  trust_delta     integer not null,
  integrity_delta integer not null,
  wisdom_delta    integer not null,
  impact_delta    integer not null,
  constraint case_decisions_case_code_key unique (case_id, option_code),
  constraint case_decisions_code_range check (option_code between 'A' and 'D')
);

-- ============================================================================
-- 3. GAME_SESSIONS
-- ============================================================================
create table public.game_sessions (
  id             uuid primary key default gen_random_uuid(),
  code           text not null unique,           -- kode join 6 karakter
  moderator_id   uuid references public.moderators(id),
  status         text not null default 'draft' check (status in ('draft','lobby','running','paused','completed','ended')),
  active_phase   text check (active_phase in ('reveal','information','decision','lock','consequence','wisdom','next_round')),
  active_round_no integer not null default 0,
  -- Konfigurasi configurable (§19): initial_capital, initial_indicator,
  -- max_players, default_timer_seconds, round_count, dll.
  config         jsonb not null default '{}'::jsonb,
  timer_ends_at  timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);

-- ============================================================================
-- 4. PLAYERS + PLAYER_TOKENS
-- ============================================================================
create table public.players (
  id                 uuid primary key default gen_random_uuid(),
  session_id         uuid not null references public.game_sessions(id) on delete cascade,
  nickname           text not null check (char_length(nickname) between 2 and 24),
  connection_status  text not null default 'offline' check (connection_status in ('online','offline')),
  is_eliminated      boolean not null default false,
  joined_at          timestamptz not null default now(),
  last_seen_at       timestamptz
);

-- Token player disimpan TERPISAH dan TIDAK punya policy RLS untuk anon
-- (hanya service role) — §11: token tidak boleh terekspos.
create table public.player_tokens (
  player_id  uuid primary key references public.players(id) on delete cascade,
  token_hash text not null,
  created_at timestamptz not null default now()
);

-- ============================================================================
-- 5. SESSION_ROUNDS
-- ============================================================================
create table public.session_rounds (
  id          uuid primary key default gen_random_uuid(),
  session_id  uuid not null references public.game_sessions(id) on delete cascade,
  case_id     text not null references public.cases(id),
  round_no    integer not null,
  status      text not null default 'pending' check (status in ('pending','active','locked','scored','closed')),
  started_at  timestamptz,
  locked_at   timestamptz,
  finished_at timestamptz,
  constraint session_rounds_session_no_key unique (session_id, round_no),
  constraint session_rounds_case_deck_key unique (session_id, case_id)
);

-- ============================================================================
-- 6. PLAYER_DECISIONS — satu keputusan per pemain per ronde (idempotency)
-- ============================================================================
create table public.player_decisions (
  id               uuid primary key default gen_random_uuid(),
  player_id        uuid not null references public.players(id) on delete cascade,
  session_round_id uuid not null references public.session_rounds(id) on delete cascade,
  option_code      char(1) not null check (option_code in ('A','B','C','D')),
  submitted_at     timestamptz not null default now(),
  status           text not null default 'submitted' check (status in ('submitted','locked')),
  constraint player_decisions_unique_per_round unique (player_id, session_round_id)
);

-- ============================================================================
-- 7. PLAYER_STATS
-- ============================================================================
create table public.player_stats (
  player_id     uuid primary key references public.players(id) on delete cascade,
  capital       numeric not null default 100,
  trust         numeric not null default 50,
  integrity     numeric not null default 50,
  wisdom        numeric not null default 50,
  impact        numeric not null default 50,
  eliminated_at timestamptz,
  updated_at    timestamptz not null default now()
);

-- ============================================================================
-- 8. SCORE_TRANSACTIONS — audit + idempotency perhitungan consequence
-- ============================================================================
create table public.score_transactions (
  id                bigserial primary key,
  transaction_key   text not null unique,        -- `session:round:player` — menjamin sekali apply
  player_id         uuid not null references public.players(id) on delete cascade,
  session_round_id  uuid not null references public.session_rounds(id) on delete cascade,
  case_decision_id  uuid references public.case_decisions(id),
  option_code       char(1),
  capital_before    numeric,
  capital_percent   numeric,
  capital_after     numeric,
  trust_before      numeric,
  trust_delta       integer,
  trust_after       numeric,
  integrity_before  numeric,
  integrity_delta   integer,
  integrity_after   numeric,
  wisdom_before     numeric,
  wisdom_delta      integer,
  wisdom_after      numeric,
  impact_before     numeric,
  impact_delta      integer,
  impact_after      numeric,
  applied_at        timestamptz not null default now(),
  trigger_source    text not null default 'edge_function'
);

-- ============================================================================
-- 9. GAME_EVENTS — audit trail (§10 §12)
-- ============================================================================
create table public.game_events (
  id          bigserial primary key,
  session_id  uuid not null references public.game_sessions(id) on delete cascade,
  player_id   uuid references public.players(id) on delete set null,
  round_no    integer,
  event_type  text not null,   -- session.started | phase.changed | timer.updated | player.joined | ...
  payload     jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

create index game_events_session_created_idx
  on public.game_events (session_id, created_at desc);

create index game_sessions_status_idx on public.game_sessions (status);
create index players_session_idx on public.players (session_id);

-- ============================================================================
-- RLS — aktifkan di SEMUA tabel (§11)
-- ============================================================================
alter table public.moderators         enable row level security;
alter table public.cases              enable row level security;
alter table public.case_decisions     enable row level security;
alter table public.game_sessions      enable row level security;
alter table public.players            enable row level security;
alter table public.player_tokens      enable row level security;
alter table public.session_rounds     enable row level security;
alter table public.player_decisions   enable row level security;
alter table public.player_stats       enable row level security;
alter table public.score_transactions enable row level security;
alter table public.game_events        enable row level security;

-- --- Polisi baca untuk anon (frontend pemain & moderator) ---------------------
-- Konten kasus aktif (bahan ronde aktif) dapat dibaca anon.
-- Konten ronde masa depan dibatasi oleh kebijakan session_rounds di bawah.
create policy "cases_read_active" on public.cases
  for select to anon using (is_active);

create policy "case_decisions_read" on public.case_decisions
  for select to anon using (true);

-- Sesi dapat dibaca (join, live-count, status fase).
create policy "sessions_read" on public.game_sessions
  for select to anon using (true);

-- Daftar pemain terlihat untuk lobby/live count (nickname, status, eliminasi).
create policy "players_read" on public.players
  for select to anon using (true);

-- Ronde: anon hanya boleh melihat ronde yang SEDANG aktif —
-- ronde berikutnya tidak terekspos (§6: tidak boleh melihat ronde berikutnya).
create policy "rounds_read_active" on public.session_rounds
  for select to anon using (status = 'active');

-- Pilihan individu pemain TIDAK dibaca anon (privasi §5).
-- Pemain membaca keputusannya sendiri via Edge Function dengan token.
create policy "player_decisions_no_anon" on public.player_decisions
  for select to anon using (false);

-- Statistik pemain: anon hanya membaca saat sesi sudah selesai (layar hasil).
create policy "player_stats_read_when_done" on public.player_stats
  for select to anon using (
    exists (
      select 1 from public.players p
      join public.game_sessions s on s.id = p.session_id
      where p.id = player_stats.player_id
        and s.status in ('completed','ended')
    )
  );

-- Tabel berikut: TANPA policy anon — hanya service role / Edge Function.
-- moderators, player_tokens, score_transactions, game_events.

-- ============================================================================
-- Trigger updated_at sederhana
-- ============================================================================
create or replace function public.set_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger trg_cases_updated
  before update on public.cases
  for each row execute function public.set_updated_at();

create trigger trg_sessions_updated
  before update on public.game_sessions
  for each row execute function public.set_updated_at();

create trigger trg_stats_updated
  before update on public.player_stats
  for each row execute function public.set_updated_at();

-- ============================================================================
-- Catatan milestone selanjutnya (diimplementasikan pada M2–M5):
--  - RPC security definer: `join_session(code, nickname)` mengembalikan token player.
--  - RPC security definer: `submit_decision(token, option_code)` dengan transaksi.
--  - Database function: `apply_consequences(round_id)` idempoten via score_transactions.
--  - RPC agregat: `get_live_counts(round_id)` — hanya count agregat A/B/C/D.
-- ============================================================================
