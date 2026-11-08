/**
 * _shared/mod_auth.ts — util Edge Function bersama (Deno)
 *
 * Autentikasi moderator MVP: password celup secret Supabase.
 * Token = `issuedAt.expHmac` — HMAC-SHA256(MODERATOR_SIGNING_KEY, `${ts}.${exp}`)
 * Fungsi admin lain (M3+) memanggil `verifyModerator(req)` sebagai gate pertama.
 */

export type Json = Record<string, unknown>;

export const TOKEN_TTL_MS = 1000 * 60 * 60 * 12; // token moderator berlaku 12 jam

export function jsonResponse(body: Json, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

export function errorResponse(message: string, status: number): Response {
  return jsonResponse({ error: message }, status);
}

/** HMAC-SHA256 hex dari pesan, memakai Web Crypto (tersedia di Deno). */
export async function hmacHex(
  keyMaterial: string,
  message: string,
): Promise<string> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(keyMaterial),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign("HMAC", key, encoder.encode(message));
  return Array.from(new Uint8Array(sig))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/** SHA-256 hex (untuk verifikasi hash password jika kolom moderators dipakai). */
export async function sha256Hex(input: string): Promise<string> {
  const digest = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(input),
  );
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

/** Guard: verifikasi header `X-Moderator-Token` sebelum menjalankan logika admin. */
export async function verifyModerator(req: Request): Promise<
  { ok: true } | { ok: false; status: number; msg: string }
> {
  const signKey = Deno.env.get("MODERATOR_SIGNING_KEY");
  if (!signKey) {
    return { ok: false, status: 500, msg: "Server belum dikonfigurasi (MODERATOR_SIGNING_KEY hilang)." };
  }
  const token = req.headers.get("x-moderator-token") ?? "";
  const parts = token.split(".");
  if (parts.length !== 3) {
    return { ok: false, status: 401, msg: "Token moderator tidak valid." };
  }
  const [tsStr, expStr, sig] = parts;
  const ts = Number(tsStr);
  const exp = Number(expStr);
  if (!Number.isFinite(ts) || !Number.isFinite(exp)) {
    return { ok: false, status: 401, msg: "Token moderator tidak valid." };
  }
  if (Date.now() > exp) {
    return { ok: false, status: 401, msg: "Sesi moderator kedaluwarsa, silakan login ulang." };
  }
  const expected = await hmacHex(signKey, `${ts}.${exp}`);
  if (sig !== expected) {
    return { ok: false, status: 401, msg: "Token moderator tidak valid." };
  }
  return { ok: true };
}
