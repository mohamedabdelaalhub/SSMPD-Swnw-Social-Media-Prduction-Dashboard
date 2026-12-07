import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// «رسايل فيزيتا» (owner 2026-12-06). The center's Android phone runs «SMS to URL Forwarder» (docs/VEZEETA-SMS.md): every SMS from
// Vezeeta is posted here with the header X-Vezeeta-Sms-Secret (Edge secret VEZEETA_SMS_SECRET). Machine-to-machine, no user JWT.
// Body (the app's JSON template): {"from":"%from%","text":"%text%","sentStamp":%sentStamp%,"receivedStamp":%receivedStamp%,"sim":"%sim%"}.
// Optional Edge secret VEZEETA_SMS_SENDERS = comma list of allowed sender names (case-insensitive). Any other sender is answered
// ok and stored nowhere (the phone filter is the first gate; this is the second).
// Stores the SMS as it came (public.vezeeta_sms_ingest, idempotent on a sha-256 of sender | text | sent time). Never logs the text.
// «فيزيتا + اكشف + كلينيدو» (mig 20261206450000): one app rule per platform sender, same URL + ?src=vezeeta | akshef | clinidu
// (also "source" in the body); none = vezeeta. Same key for all three.

const SECRET = Deno.env.get("VEZEETA_SMS_SECRET");
const SENDERS = (Deno.env.get("VEZEETA_SMS_SENDERS") || "").split(",").map((s) => s.trim().toLowerCase()).filter(Boolean);
const MAX_BODY = 8000;
const SOURCES: Record<string, string> = { vezeeta: "vezeeta", akshef: "akshef", ekshef: "akshef", clinidu: "clinidu", clinido: "clinidu" };

function serviceKey(): string | null {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) { try { const p = JSON.parse(raw); if (typeof p?.default === "string" && p.default) return p.default; } catch { /* legacy */ } }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || null;
}
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { "Content-Type": "application/json" } });
function safeEqual(a: string, b: string) {
  if (a.length !== b.length) return false;
  let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}
async function sha256(text: string) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("swnw-vezeeta-sms:" + text));
  return Array.from(new Uint8Array(buf)).map((x) => x.toString(16).padStart(2, "0")).join("");
}
function stamp(v: unknown): string | null {
  const n = typeof v === "number" ? v : typeof v === "string" && /^\d{10,13}$/.test(v) ? Number(v) : NaN;
  if (!Number.isFinite(n)) return null;
  const d = new Date(n < 1e12 ? n * 1000 : n);
  return isNaN(d.getTime()) ? null : d.toISOString();
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false, error: "POST only" }, 405);
  if (!SECRET) return json({ ok: false, error: "MISCONFIGURED" }, 500);
  if (!safeEqual(req.headers.get("X-Vezeeta-Sms-Secret") || "", SECRET)) return json({ ok: false, error: "UNAUTHORIZED" }, 401);
  const raw = await req.text();
  if (raw.length > MAX_BODY) return json({ ok: false, error: "too_large" }, 413);
  let b: Record<string, unknown> | null = null;
  try { b = JSON.parse(raw); } catch { b = null; }
  if (!b || typeof b !== "object" || Array.isArray(b)) return json({ ok: false, error: "invalid_json" }, 400);
  const from = String(b.from ?? "").trim().slice(0, 60), text = String(b.text ?? "").trim();
  if (!from || !text) return json({ ok: false, error: "invalid" }, 400);
  if (SENDERS.length && !SENDERS.includes(from.toLowerCase())) return json({ ok: true, skipped: true });
  const rawSrc = String(new URL(req.url).searchParams.get("src") || b.source || "vezeeta").trim().toLowerCase();
  const source = Object.prototype.hasOwnProperty.call(SOURCES, rawSrc) ? SOURCES[rawSrc] : null;
  if (!source) return json({ ok: false, error: "invalid_source" }, 400);
  const sent = stamp(b.sentStamp) || stamp(b.receivedStamp);
  const args = { p_key: await sha256(from + "|" + text + "|" + (sent || "")), p_sender: from, p_body: text.slice(0, 2000), p_sent_at: sent, p_source: source };
  const key = serviceKey(); if (!key) return json({ ok: false, error: "MISCONFIGURED" }, 500);
  const db = createClient(Deno.env.get("SUPABASE_URL")!, key, { auth: { persistSession: false } });
  const { data, error } = await db.rpc("vezeeta_sms_ingest", args);
  if (error) return json({ ok: false, error: "ingest_failed" }, 500);
  if (!data?.ok) return json({ ok: false, error: data?.error || "invalid" }, data?.error === "rate_limited" ? 429 : 400);
  return json({ ok: true, created: !!data.created });
});
