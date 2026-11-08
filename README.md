# WORK & FAITH — Game Simulation Web App

Permainan simulasi keputusan bisnis dan kepemimpinan — 1 moderator mengendalikan
sesi, peserta bergabung dari ponsel. Faith in Action. Wisdom in Work.

Dokumen acuan:
- `workfaith_dev_instructions.pdf` — spesifikasi teknis implementasi
- `workfaith_caselibrary.pdf` — 20 kasus seed (WF-001..WF-020)

## Arsitektur

```
GitHub Pages (Next.js static export)      Supabase (free tier)
├─ /player — PWA mobile-first             ├─ PostgreSQL + RLS (source of truth)
└─ /mod    — desktop moderator panel      ├─ Edge Functions: mod-login, dll.
                                          ├─ Realtime (event sinyal §12)
                                          └─ Semua scoring & fase di server
```

Frontend 100% statis; seluruh logika kritis (join, lock, scoring, transisi fase)
berada di Edge Functions + database functions terproteksi — konsisten dengan
§6, §9, §11 dokumen instruksi.

## Struktur Proyek

```
app/                     Halaman Next.js (App Router)
  ├─ page.tsx            Landing: pilih Moderator / Player
  ├─ mod/page.tsx        Login moderator (Edge `mod-login`)
  └─ player/page.tsx     Join sesi (kode + nickname) — server wiring di M2
lib/
  ├─ supabase.ts         Client supabase-js (anon) + helper env
  └─ types.ts            Tipe domain + konfigurasi default (§19)
supabase/
  ├─ migrations/0001_init.sql   11 tabel + RLS + index + trigger
  ├─ functions/mod-login        Edge Function autentikasi moderator
  ├─ functions/_shared/mod_auth.ts  Util token moderator (dipakai M3+)
  └─ config.toml
.github/workflows/pages-deploy.yml  Deploy otomatis ke GitHub Pages
```

## Menjalankan Lokal

```bash
# 1) Saat pertama kali
cp .env.example .env.local   # Windows PowerShell: Copy-Item .env.example .env.local
# lalu isi NEXT_PUBLIC_SUPABASE_URL dan NEXT_PUBLIC_SUPABASE_ANON_KEY

# 2) Install & dev
npm install
npm run dev      # buka http://localhost:3000
```

Build verifikasi lokal:

```bash
npm run build    # menghasilkan folder out/ (static export)
```

## Menyiapkan Supabase

1. Buat project di https://supabase.com (free tier).
2. Terapkan skema: buka SQL Editor → paste isi
   `supabase/migrations/0001_init.sql` → Run.
3. Catat **Project URL** dan **anon key** ke `.env.local`.
4. Set secret Edge Function (password moderator + kunci tanda tangan token):

```bash
supabase secrets set MODERATOR_PASSWORD='password-kamu' \
                     MODERATOR_SIGNING_KEY='<random-min-32-chars>'
```

5. Deploy fungsi: `supabase functions deploy mod-login`

## Deployment GitHub Pages

1. Push seluruh repo ini ke GitHub (branch `main`).
2. Tambah repository **secrets**:
   - `NEXT_PUBLIC_SUPABASE_URL`
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY`
3. Tambah repository **variable**: `NEXT_PUBLIC_BASE_PATH=/workfaith-game`
   (nama repo menyesuaikan).
4. Settings → Pages → Source = **GitHub Actions**.
5. Setiap push ke `main` akan build & deploy otomatis.

## Kondisi Menang & Abbey (§19 — belum final, semua configurable)

| Nilai default | isi |
|---|---|
| Capital awal | 100 |
| Trust/Integrity/Wisdom/Impact awal | 50 |
| Maks pemain | 50 |
| Timer keputusan default | 120 detik |

Kondisi kalah: Capital = 0 atau salah satu Integrity/Wisdom/Impact = 0.
Kondisi menang akhir **belum ditetapkan** — menunggu persetujuan pemilik produk.

## Milestone

- [x] **M1 — Foundation**: struktur, skema DB, RLS, mod-login, layout dasar
- [ ] **M2 — Session**: create session, join kode/QR, player token, lobby
- [ ] **M3 — Real-time control**: fase server-driven, timer, sync & reconnect
- [ ] **M4 — Decision**: 20 kasus seed, submit, live count agregat, lock
- [ ] **M5 — Scoring**: consequence transaction idempoten, eliminasi
- [ ] **M6 — Wisdom & Results**: refleksi, leaderboard, ringkasan sesi
- [ ] **M7 — QA & Deploy**: uji multi-perangkat & keamanan

## Checklist Verifikasi M1

- `npm run build` sukses menghasilkan `out/`
- Landing `/`, `/mod/`, `/player/` tampil (respansif, bahasa Indonesia)
- `mod-login` mengembalikan token ketika secret terkonfigurasi
- Skema DB terpasang; RLS aktif di semua tabel; ronde berikutnya tidak terbacaanon
- Moderator dapat login pada saat `MODERATOR_PASSWORD` + `MODERATOR_SIGNING_KEY` terisi
