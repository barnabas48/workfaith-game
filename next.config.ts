import type { NextConfig } from "next";

/**
 * WORK & FAITH — MVP static export
 *
 * Target deploy: GitHub Pages (hosting statis gratis).
 * - `output: "export"` menghasilkan folder `out/` berisi HTML statis.
 * - Semua logika server (scoring, lock, fase) berada di Supabase Edge Functions,
 *   bukan di Next.js, karena GitHub Pages tidak menjalankan server.
 * - `basePath` wajib diisi saat deploy ke GitHub Pages
 *   (contoh: "/workfaith-game" jika repo bernama workfaith-game).
 *   Biarkan kosong (undefined) untuk dev lokal.
 */
const basePath = process.env.NEXT_PUBLIC_BASE_PATH || "";

const nextConfig: NextConfig = {
  output: "export",
  trailingSlash: true,
  images: { unoptimized: true },
  basePath: basePath || undefined,
  env: {
    NEXT_PUBLIC_BASE_PATH: basePath,
  },
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
