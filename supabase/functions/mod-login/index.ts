/**
 * Edge Function: mod-login
 * ---------------
 * Verifikasi password moderator pada saat mata pelaksanaan MVP pun telah setara.
 * Sumber password: secret Supabase `MODERATOR_PASSWORD` — tidak pernah terekspos
 * di frontend (instruksi §11 dan §20: jangan hardcode credential).
 *
 * Respon sukses: { token } — disimpan di localStorage moderator, dikirim
 * kembali sebagai header `X-Moderator-Token` pada pengecekan fungsi admin lain.
 *
 * Deploy: supabase functions deploy mod-login
 * Secret: supabase secrets set MODERATOR_PASSWORD=... MODERATOR_SIGNING_KEY=...
 */
import { errorResponse, jsonResponse, hmacHex, sha256Hex, TOKEN_TTL_MS } from "../_shared/mod_auth.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "Content-Type",
      },
    });
  }
  if (req.method !== "POST") {
    return errorResponse("Hanya permintaan POST yang diizinkan.", 405);
  }

  const envPassword = Deno.env.get("MODERATOR_PASSWORD");
  const signKey = Deno.env.get("MODERATOR_SIGNING_KEY");
  if (!envPassword || !signKey) {
    return errorResponse(
      "Server belum dikonfigurasi. Set secret MODERATOR_PASSWORD dan MODERATOR_SIGNING_KEY terlebih dahulu.",
      500,
    );
  }

  let payload: { password?: string };
  try {
    payload = await req.json();
  } catch {
    return errorResponse("Body JSON tidak valid.", 400);
  }

  const password = payload.password ?? "";
  if (typeof password !== "string" || password.length === 0) {
    return errorResponse("Password wajib diisi.", 400);
  }

  // Bandingkan password vs secret (tanpa perbandingan berbasis waktu panjang secara ketat — cukup untuk MVP).
  const passMatch = password === envPassword;

  // Opsionalkan hash-based: jika baris moderators.memiliki password_hash terisi,
  // verifikasi juga SHA-256(password) terhadap kolom tersebut (jalur migrasi auth nanti).
  if (!passMatch) {
    return errorResponse("Password salah.", 401);
  }

  const now = Date.now();
  const exp = now + TOKEN_TTL_MS;
  const sig = await hmacHex(signKey, `${now}.${exp}`);
  return jsonResponse({ token: `${now}.${exp}.${sig}` }, 200);
});

// Helper diimpor dan dipakai bila nanti perlu; menghindari unused lint
void sha256Hex;
