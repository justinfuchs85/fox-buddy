// Fox Buddy: carries the iPhone den's daily status to the desktop fox.
//
//   POST   (the iPhone)  body: the status JSON   -> stores it (the first POST for a pair registers its secret)
//   GET    (the Mac)                             -> { status, updated_at }
//   DELETE (either)                              -> forgets the pair
//
// Every request names its pair and proves it with the secret, in the headers x-den-pair and x-den-secret
// (both come from the pairing code the iPhone shows). Only a SHA-256 of pair:secret is kept. The table is
// public.foxbuddy_den, reachable only with the service role. 240 requests an hour per pair, statuses up to 8 KB.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const PAIR = /^[A-Z2-7]{8}$/, SECRET = /^[A-Z2-7]{16}$/;
const LIMIT = 240, WINDOW_MS = 3600_000, MAX_BODY = 8192;

const json = (code: number, body: unknown) =>
  new Response(JSON.stringify(body), { status: code, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

async function sha256(s: string) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}
function same(a: string, b: string) {
  if (a.length !== b.length) return false;
  let x = 0;
  for (let i = 0; i < a.length; i++) x |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return x === 0;
}

Deno.serve(async (req) => {
  const pair = (req.headers.get("x-den-pair") ?? "").toUpperCase(), secret = (req.headers.get("x-den-secret") ?? "").toUpperCase();
  if (!PAIR.test(pair) || !SECRET.test(secret)) return json(400, { error: "pair and secret headers required" });
  const hash = await sha256(`${pair}:${secret}`);

  const { data: row, error } = await db.from("foxbuddy_den").select("secret_hash, status, updated_at, window_start, window_count").eq("pair", pair).maybeSingle();
  if (error) return json(500, { error: "storage" });
  if (row && !same(row.secret_hash, hash)) return json(403, { error: "wrong secret" });

  // a simple hourly budget per pair
  const now = Date.now();
  let windowStart = row ? Date.parse(row.window_start) : now, count = row ? row.window_count : 0;
  if (now - windowStart > WINDOW_MS) { windowStart = now; count = 0; }
  if (count >= LIMIT) return json(429, { error: "slow down" });
  const budget = { window_start: new Date(windowStart).toISOString(), window_count: count + 1 };

  if (req.method === "GET") {
    if (!row) return json(404, { error: "not paired yet" });
    await db.from("foxbuddy_den").update(budget).eq("pair", pair);
    return json(200, { status: row.status, updated_at: row.updated_at });
  }
  if (req.method === "DELETE") {
    if (row) await db.from("foxbuddy_den").delete().eq("pair", pair);
    return json(200, { ok: true });
  }
  if (req.method === "POST") {
    const text = await req.text();
    if (text.length > MAX_BODY) return json(413, { error: "too big" });
    let status: unknown;
    try { status = JSON.parse(text); } catch { return json(400, { error: "not JSON" }); }
    if (typeof status !== "object" || status === null || Array.isArray(status)) return json(400, { error: "status must be an object" });
    const { error: e } = await db.from("foxbuddy_den").upsert({ pair, secret_hash: hash, status, updated_at: new Date().toISOString(), ...budget });
    return e ? json(500, { error: "storage" }) : json(200, { ok: true });
  }
  return json(405, { error: "GET, POST or DELETE" });
});
