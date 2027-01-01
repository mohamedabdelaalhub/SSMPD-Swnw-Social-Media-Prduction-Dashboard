import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { normalize } from "./normalize.ts";
import { syncGmail } from "../_shared/ec-gmail.ts";
import { dailyReport } from "../_shared/ec-daily-report.ts";

// «مصروفات ومطالبات» (help 424) — reads the ads/claims Google Sheet through the EXISTING ads-expenses Apps Script bridge, stores the
// rows in clinic_finance.ec_source_rows (public.ec_ingest), after writing the queued lines to the sheet (public.ec_outbox_lease/ack).
// Called (a) every hour by pg_cron with X-SW-EC-Token (vault secret, migration 20261201150100) or (b) by «↻ تحديث الآن» from the
// screen — a signed-in financial manager / super admin. No new secret: the bridge URL + token are the ones ads-expenses-proxy uses.
// The sheet write needs the bridge's new doPost (apps-script/ads-expenses-bridge.gs) — until it is deployed the queue simply waits.
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const BRIDGE_URL = Deno.env.get("ADS_EXPENSES_BRIDGE_URL") || "";
const BRIDGE_TOKEN = Deno.env.get("ADS_EXPENSES_BRIDGE_TOKEN") || "";
const ALLOWED_ROLES = ["financial_manager", "super_admin"];

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-sw-ec-token",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const db = () => createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });

async function allowed(req: Request): Promise<boolean> {
  const cron = req.headers.get("X-SW-EC-Token");
  if (cron) {
    const { data, error } = await db().rpc("ec_sync_token_valid", { p_token: cron });
    return !error && data === true;
  }
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return false;
  const userClient = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: authHeader } } });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return false;
  const { data: row } = await db().from("admins")
    .select("id, role, admin_extra_roles!admin_id(role)").eq("user_id", user.id).eq("active", true).maybeSingle();
  if (!row) return false;
  const extra = (row as unknown as { admin_extra_roles?: { role: string }[] }).admin_extra_roles ?? [];
  return [row.role as string, ...extra.map((r) => r.role)].some((r) => ALLOWED_ROLES.includes(r));
}

const withToken = (url: string) => BRIDGE_TOKEN ? `${url}${url.includes("?") ? "&" : "?"}token=${encodeURIComponent(BRIDGE_TOKEN)}` : url;

async function readSheet() {
  const client = db();
  let bridge: Record<string, unknown>;
  try {
    const res = await fetch(withToken(BRIDGE_URL), { redirect: "follow" });
    if (!res.ok) throw new Error(`الجسر رد ${res.status}`);
    bridge = await res.json();
    if (bridge.error) throw new Error(String(bridge.error));
  } catch (e) {
    await client.rpc("ec_ingest", { p: { source: "sheet", ok: false, error: String((e as Error).message ?? e) } });
    return { ok: false, error: String((e as Error).message ?? e) };
  }
  const { tabs, rows } = normalize(bridge);
  // the file's own closing (الإقفال الشهري, last month up to now) — the screen shows «مطابق للإقفال» when our sum equals it
  const monthly = Array.isArray(bridge.monthly) ? (bridge.monthly as { month: string; closingBalance: number }[]) : [];
  const last = monthly.length ? monthly[monthly.length - 1] : null;
  const { data, error } = await client.rpc("ec_ingest", { p: { source: "sheet", ok: true, tabs, rows,
    closing: last ? -last.closingBalance : null, closing_month: last ? last.month : null } });
  if (error) return { ok: false, error: error.message };
  return { ok: true, ...(data as Record<string, unknown>), quality: bridge.dataQualityIssues ?? [] };
}

async function writeBack() {
  const client = db();
  const { data, error } = await client.rpc("ec_outbox_lease", { p_limit: 20 });
  if (error) return { written: 0, failed: 0, error: error.message };
  let written = 0, failed = 0;
  for (const job of (data as { id: string; op: string; payload: unknown }[]) || []) {
    let ok = false, err = "";
    try {
      const res = await fetch(BRIDGE_URL, {
        method: "POST", redirect: "follow", headers: { "Content-Type": "text/plain;charset=utf-8" },
        body: JSON.stringify({ token: BRIDGE_TOKEN, op: job.op, payload: job.payload }),
      });
      const out = await res.json().catch(() => ({ ok: false, error: `الجسر رد ${res.status}` }));
      ok = res.ok && out && out.ok === true;
      err = ok ? "" : String(out?.error ?? `الجسر رد ${res.status}`);
    } catch (e) {
      err = String((e as Error).message ?? e);
    }
    await client.rpc("ec_outbox_ack", { p_id: job.id, p_ok: ok, p_error: err || null });
    if (ok) written++; else failed++;
  }
  return { written, failed };
}

// «إضافة سحبة من رسالة» (PR2): originals past the owner's retention (default 6 months) are deleted from the private bucket — only after
// the server confirmed the full record is saved — then marked. Before PR2 is applied the RPC is missing and this simply does nothing.
async function cleanupOriginals() {
  const client = db();
  const { data, error } = await client.rpc("ec_message_due_cleanup", { p_limit: 50 });
  if (error || !Array.isArray(data)) return { deleted: 0 };
  let deleted = 0;
  for (const o of data as { id: string; path: string }[]) {
    const rm = await client.storage.from("ec-message-originals").remove([o.path]);
    if (rm.error) continue;
    await client.rpc("ec_message_mark_deleted", { p_id: o.id });
    deleted++;
  }
  return { deleted };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!(await allowed(req))) return json({ error: "مفيش صلاحية — المالك والمدير المالي والسوبر أدمن بس" }, 403);
  if (!BRIDGE_URL) return json({ error: "جسر الفايل مش متظبط على السيرفر" }, 503);
  // write first, then read: a payment line written now is read back in the same run, so the screen's balance never lags behind the file
  const write = await writeBack();
  const read = await readSheet();
  const originals = await cleanupOriginals();
  // PR3: the linked mailboxes (read only); before PR3 is applied there is no linked account and this does nothing
  const gmail = await syncGmail(db());
  // PR4: the owner's daily report — runs once a day at his Cairo hour (ec_report_due decides; before PR4 it does nothing)
  const report = await dailyReport(db());
  return json({ read, write, originals, gmail, report });
});
