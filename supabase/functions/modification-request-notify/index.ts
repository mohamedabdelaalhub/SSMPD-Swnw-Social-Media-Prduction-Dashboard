import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { sendEmail } from "../service-report-notify/core.mjs";
import { mailEnv, notify, parseBody } from "./core.mjs";

// «طلب تعديل» e-mail (migration 20261215400000, help 'modification-request'). POST {id} with the dashboard user's JWT, right after
// modification_request_submit (the employee) or after «أعد الإرسال» (a manager).
//   1. caller JWT → modification_request_notify_allowed(id): the one who sent it (not sent yet) or a manager.
//   2. service role → modification_request_mail_claim(id): token + number + name / screen / branch / time + the FULL request text with long
//      digit runs masked (owner 2026-12-15). No screenshot.
//   3. e-mail to MODIFICATION_MAIL_TO (default swnw-reviewer@muse.ai) through the provider the server already has (same helper and secret
//      NAMES as service-report-notify: GMAIL_CLIENT_ID / GMAIL_CLIENT_SECRET / GMAIL_REFRESH_TOKEN / GMAIL_FROM, or CONTRACTING_EMAIL_FROM
//      (or MODIFICATION_MAIL_FROM) + RESEND_API_KEY / BREVO_API_KEY / SENDGRID_API_KEY).
//   4. service role → modification_request_mail_result(id, token, ok, code). No provider configured → 'failed' (EMAIL_NOT_CONFIGURED); the
//      request stays saved and a manager re-sends it later. No key is ever returned or logged.
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...cors, "Content-Type": "application/json" } });
function serviceKey(): string | null {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) { try { const p = JSON.parse(raw); if (typeof p?.default === "string" && p.default) return p.default; } catch { /* legacy */ } }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || null;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "METHOD_NOT_ALLOWED" }, 405);
  const auth = req.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return json({ error: "UNAUTHORIZED" }, 401);
  let body;
  try { body = parseBody(await req.json()); } catch { return json({ error: "INVALID_REQUEST" }, 400); }
  const url = Deno.env.get("SUPABASE_URL")!, key = serviceKey();
  if (!key) return json({ error: "SERVER_NOT_CONFIGURED" }, 500);
  const user = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  const svc = createClient(url, key, { auth: { persistSession: false } });
  const get = (n: string) => Deno.env.get(n) || "";
  const out = await notify(body.id, {
    allowed: async (id: string) => { const r = await user.rpc("modification_request_notify_allowed", { p_id: id }); return !r.error && r.data === true; },
    claim: async (id: string) => { const r = await svc.rpc("modification_request_mail_claim", { p_id: id }); if (r.error) throw new Error("CLAIM_FAILED"); return r.data; },
    send: (to: string, msg: unknown) => sendEmail(mailEnv(get), to, msg),
    result: async (id: string, token: string, ok: boolean, code: string | null) => { await svc.rpc("modification_request_mail_result", { p_id: id, p_token: token, p_ok: ok, p_error: code }); },
    to: get("MODIFICATION_MAIL_TO"),
    dashboardUrl: get("DASHBOARD_URL") || undefined,
  }).catch(() => ({ http: 500, body: { error: "SERVER_ERROR" } }));
  return json(out.body, out.http);
});
