import Link from "next/link";

export default function Home() {
  return (
    <main className="flex-1 bg-slate-100">
      <div className="mx-auto flex min-h-full w-full max-w-3xl flex-col items-center justify-center px-6 py-16">
        <p className="mb-2 text-xs font-semibold uppercase tracking-[0.3em] text-slate-500">
          Faith in Action · Wisdom in Work
        </p>
        <h1 className="text-center text-4xl font-bold tracking-tight text-slate-900 sm:text-5xl">
          WORK &amp; FAITH
        </h1>
        <p className="mt-4 max-w-xl text-center text-base leading-relaxed text-slate-600">
          Simulasi keputusan bisnis dan kepemimpinan. Satu moderator mengendalikan
          sesi, para peserta bergabung dari ponsel masing-masing untuk membahas
          dilema nyata dan merenungi konsekuensinya.
        </p>

        <div className="mt-10 grid w-full gap-4 sm:grid-cols-2">
          <Link
            href="/mod/"
            className="group rounded-2xl border border-slate-200 bg-white p-6 shadow-sm transition hover:border-slate-400 hover:shadow-md"
          >
            <span className="text-sm font-semibold uppercase tracking-wider text-slate-500">
              Untuk memimpin sesi
            </span>
            <h2 className="mt-2 text-xl font-semibold text-slate-900 group-hover:underline">
              Panel Moderator
            </h2>
            <p className="mt-2 text-sm text-slate-600">
              Buat sesi, atur ronde &amp; fase, kontrol timer, dan pantau
              live-count dari laptop/desktop.
            </p>
          </Link>

          <Link
            href="/player/"
            className="group rounded-2xl border border-slate-200 bg-white p-6 shadow-sm transition hover:border-slate-400 hover:shadow-md"
          >
            <span className="text-sm font-semibold uppercase tracking-wider text-slate-500">
              Bermain dari ponsel
            </span>
            <h2 className="mt-2 text-xl font-semibold text-slate-900 group-hover:underline">
              Gabung Sebagai Pemain
            </h2>
            <p className="mt-2 text-sm text-slate-600">
              Masuk dengan kode sesi atau QR, pilih keputusan, dan lihat
              konsekuensinya — tanpa perlu kuis hafalan.
            </p>
          </Link>
        </div>

        <p className="mt-12 text-center text-xs text-slate-400">
          MVP v0.1 · Milestone 1 (Foundation) · Seluruh hitungan dilakukan di
          server, bukan di sisi perangkat pemain.
        </p>
      </div>
    </main>
  );
}
