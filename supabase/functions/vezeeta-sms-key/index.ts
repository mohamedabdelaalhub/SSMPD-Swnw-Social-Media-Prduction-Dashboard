import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// «كارت مفتاح فيزيتا» (owner 2026-12-06 «اعمل كارت مفتاح فيزيتا»). Returns the phone key of «رسايل فيزيتا» (Edge env
// VEZEETA_SMS_SECRET — the same value vezeeta-sms-ingest checks) to an ACTIVE SUPER ADMIN (base role) only, at most 3 times a day,
// every reveal logged (public.secret_reveal_log → secret_reveals + a 🔔 notice to every super admin). The key is never stored in the
// database and never logged. The dashboard shows it for 60 seconds (assets/js/reception/reception-vezeeta-key.js).

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SECRET = Deno.env.get("VEZEETA_SMS_SECRET");
const PUBLIC_URL = (Deno.env.get("PUBLIC_API_URL") || "https://api.swnwclinics.com").replace(/\/$/, "");
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
function serviceKey(): string | null {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) { try { const p = JSON.parse(raw); if (typeof p?.default === "string" && p.default) return p.default; } catch { /* legacy */ } }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || null;
}
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "Content-Type": "application/json", "Cache-Control": "no-store" } });
async function sha256(text: string) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("swnw-secret-reveal:" + text));
  return Array.from(new Uint8Array(buf)).map((x) => x.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, error: "POST only" }, 405);
  const auth = req.headers.get("Authorization") || "";
  if (!auth) return json({ ok: false, error: "سجّل الدخول الأول" }, 401);
  const key = serviceKey();
  if (!key || !SECRET) return json({ ok: false, error: "المفتاح مش متظبط على السيرفر" }, 500);
  const user = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  const { data: u, error: ue } = await user.auth.getUser();
  if (ue || !u?.user) return json({ ok: false, error: "سجّل الدخول الأول" }, 401);
  const db = createClient(SUPABASE_URL, key, { auth: { persistSession: false } });
  const { data: me } = await db.from("admins").select("id, role, active").eq("user_id", u.user.id).maybeSingle();
  if (!me || !me.active || me.role !== "super_admin") return json({ ok: false, error: "المفتاح ده للسوبر أدمن بس" }, 403);
  const ip = (req.headers.get("x-forwarded-for") || "").split(",")[0].trim();
  const { data: log, error: le } = await db.rpc("secret_reveal_log", {
    p_admin: me.id, p_key: "VEZEETA_SMS_SECRET", p_user_agent: (req.headers.get("user-agent") || "").slice(0, 300), p_ip_hash: ip ? await sha256(ip) : null,
  });
  if (le) return json({ ok: false, error: "ما قدرتش أسجّل العرض — جرّب تاني" }, 500);
  if (!log?.ok) return json({ ok: false, error: log?.error === "limit" ? "اتعرض 3 مرات النهارده — جرّب بكرة" : "المفتاح ده للسوبر أدمن بس" }, log?.error === "limit" ? 429 : 403);
  return json({
    ok: true,
    headers_line: JSON.stringify({ "X-Vezeeta-Sms-Secret": SECRET }),
    webhook_url: PUBLIC_URL + "/functions/v1/vezeeta-sms-ingest",
    left_today: log.left,
    seconds: 60,
  });
});
