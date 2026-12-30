// Fox Buddy: anonymous usage numbers from the iPhone app, passed on to Google Analytics 4.
//
//   POST  body: { id, app_version, events: [{ name, params, at }] }   -> 204
//
// The app sends a random per-install ID (never a device or advertising ID) and plain events: which feature was
// used, never what's in it. This function checks every field against a short list, then sends each event to GA4's
// Measurement Protocol from here, so Google never sees the phone's IP address. Nothing is stored. The GA secrets
// live only in this project's function secrets: GA_MEASUREMENT_ID (G-...) and GA_API_SECRET. Until both are set,
// events are accepted and dropped.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";

const NAMES = new Set([
  "app_open", "app_close", "screen", "habit_logged", "habit_untapped", "good_day", "piece_drawn", "ask_reached",
  "letter_opened", "object_opened", "fox_tapped", "fox_scratched", "game_played", "tour", "setting", "daily_state",
]);
const ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/, KEY = /^[a-z_]{1,24}$/;
const MAX_BODY = 32_768, MAX_EVENTS = 50, MAX_AGE_S = 71 * 3600;   // GA4 takes events up to 72 hours old

const reply = (code: number, body?: unknown) =>
  new Response(body === undefined ? null : JSON.stringify(body), { status: code, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return reply(405, { error: "POST only" });
  const raw = await req.text();
  if (raw.length > MAX_BODY) return reply(400, { error: "too big" });
  let body: any;
  try { body = JSON.parse(raw); } catch { return reply(400, { error: "not JSON" }); }
  const id = String(body?.id ?? ""), version = String(body?.app_version ?? "").slice(0, 16);
  if (!ID.test(id) || !Array.isArray(body?.events)) return reply(400, { error: "id and events required" });

  const now = Date.now() / 1000;
  const events = body.events.slice(0, MAX_EVENTS).flatMap((e: any) => {
    const name = String(e?.name ?? ""), at = Number(e?.at);
    if (!NAMES.has(name) || !Number.isFinite(at) || at > now + 300 || at < now - MAX_AGE_S) return [];
    const params: Record<string, string | number> = {};
    for (const [k, v] of Object.entries(e?.params ?? {}).slice(0, 12)) {
      if (KEY.test(k)) params[k] = String(v).slice(0, 40);
    }
    // GA4 reads these two as numbers: a visit's ID and how long the app was in front
    if (params.session_id !== undefined) params.session_id = Number(params.session_id) || 0;
    params.engagement_time_msec = Number(params.engagement_time_msec ?? 1) || 1;
    if (params.debug_mode !== undefined) params.debug_mode = 1;    // a developer's own build: shows in GA's DebugView
    params.app_version = version;
    // each screen also goes as a page view, so it shows in GA4's Pages and screens report
    const out = [{ name, params, at }];
    if (name === "screen" && typeof params.screen_name === "string") {
      out.push({ name: "page_view", params: { ...params, page_title: params.screen_name, page_location: `https://app.foxbuddy.app/${params.screen_name}` }, at });
    }
    return out;
  });

  const mid = Deno.env.get("GA_MEASUREMENT_ID"), secret = Deno.env.get("GA_API_SECRET");
  if (!mid || !secret || events.length === 0) return reply(204);

  // One request per event, each with its own time; client_id is the install's random ID.
  const url = `https://www.google-analytics.com/mp/collect?measurement_id=${encodeURIComponent(mid)}&api_secret=${encodeURIComponent(secret)}`;
  await Promise.allSettled(events.map((e: any) => fetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      client_id: id,
      non_personalized_ads: true,
      timestamp_micros: Math.round(e.at * 1_000_000),
      events: [{ name: e.name, params: e.params }],
    }),
  })));
  return reply(204);
});
