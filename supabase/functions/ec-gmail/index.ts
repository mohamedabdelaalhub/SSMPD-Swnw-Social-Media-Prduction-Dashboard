import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { syncGmail } from "../_shared/ec-gmail.ts";
import { dailyReport } from "../_shared/ec-daily-report.ts";

// «مصروفات ومطالبات» PR3 — «الإيميلات المربوطة» (help 424). READ ONLY (scope gmail.readonly).
//   POST {action:'auth_url', kind:'personal'|'center'}  super admin only → the Google consent URL (the owner signs in himself)
//   GET  ?code=…&state=…                                 Google's redirect → exchange → refresh token into the vault → back to the dashboard
//   POST {action:'sync_now'}                             financial manager / super admin → reads the linked mailboxes now (also hourly in ec-sync)
//   POST {action:'report_now'}                           super admin → today's daily report now (PR4; otherwise daily at his hour via ec-sync)
// Secrets (owner approval at apply time): GOOGLE_OAUTH_CLIENT_ID, GOOGLE_OAUTH_CLIENT_SECRET. The refresh token never leaves the vault.
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const CLIENT_ID = Deno.env.get("GOOGLE_OAUTH_CLIENT_ID") || "";
const CLIENT_SECRET = Deno.env.get("GOOGLE_OAUTH_CLIENT_SECRET") || "";
const DASHBOARD = Deno.env.get("DASHBOARD_URL") || "https://mohamedabdelaalhub.github.io/SSMPD-Swnw-Social-Media-Prduction-Dashboard/";
const REDIRECT_URI = SUPABASE_URL.replace(/\/+$/, "") + "/functions/v1/ec-gmail";
export const SCOPE = "https://www.googleapis.com/auth/gmail.readonly";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const db = () => createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });
const back = (msg: string, ok: boolean) =>
  Response.redirect(`${DASHBOARD}#ec-gmail=${ok ? "ok" : "error"}&msg=${encodeURIComponent(msg)}`, 302);

async function caller(req: Request): Promise<{ id: string; roles: string[] } | null> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return null;
  const userClient = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: authHeader } } });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return null;
  const { data: row } = await db().from("admins")
    .select("id, role, admin_extra_roles!admin_id(role)").eq("user_id", user.id).eq("active", true).maybeSingle();
  if (!row) return null;
  const extra = (row as unknown as { admin_extra_roles?: { role: string }[] }).admin_extra_roles ?? [];
  return { id: String(row.id), roles: [row.role as string, ...extra.map((r) => r.role)] };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  const url = new URL(req.url);

  // Google's redirect after the owner signed in
  if (req.method === "GET" && url.searchParams.has("state")) {
    if (url.searchParams.get("error")) return back("الربط اتلغى من صفحة جوجل", false);
    const code = url.searchParams.get("code") || "", state = url.searchParams.get("state") || "";
    if (!CLIENT_ID || !CLIENT_SECRET) return back("مفاتيح جوجل مش متظبطة على السيرفر", false);
    const tok = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ code, client_id: CLIENT_ID, client_secret: CLIENT_SECRET, redirect_uri: REDIRECT_URI, grant_type: "authorization_code" }) });
    const t = await tok.json().catch(() => ({}));
    if (!tok.ok || !t.access_token) return back("جوجل رفض الربط — جرّب تاني", false);
    if (!String(t.scope || "").split(" ").includes(SCOPE)) return back("لازم توافق على صلاحية قراية الإيميل", false);
    const prof = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/profile", { headers: { Authorization: "Bearer " + t.access_token } });
    const p = await prof.json().catch(() => ({}));
    const { data, error } = await db().rpc("ec_gmail_finish", { p_nonce: state, p_email: String(p.emailAddress || ""), p_refresh_token: String(t.refresh_token || "") });
    if (error) return back(error.message, false);
    return back(`اتربط ${(data as { email: string }).email}`, true);
  }

  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const me = await caller(req);
  if (!me || !me.roles.some((r) => r === "financial_manager" || r === "super_admin")) return json({ error: "مفيش صلاحية — المالك والمدير المالي والسوبر أدمن بس" }, 403);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "طلب غير مفهوم" }, 400); }

  if (body.action === "auth_url") {
    if (!me.roles.includes("super_admin")) return json({ error: "ربط الإيميل للمالك (السوبر أدمن) بس" }, 403);
    if (!CLIENT_ID || !CLIENT_SECRET) return json({ error: "مفاتيح جوجل (OAuth) لسه مش متظبطة على السيرفر" }, 503);
    const { data: nonce, error } = await db().rpc("ec_gmail_begin", { p_admin: me.id, p_kind: String(body.kind || "") });
    if (error) return json({ error: error.message }, 400);
    const q = new URLSearchParams({ client_id: CLIENT_ID, redirect_uri: REDIRECT_URI, response_type: "code", scope: SCOPE, access_type: "offline",
      prompt: "consent", include_granted_scopes: "false", state: String(nonce) });
    return json({ url: "https://accounts.google.com/o/oauth2/v2/auth?" + q.toString() });
  }
  if (body.action === "sync_now") return json({ gmail: await syncGmail(db()) });
  // PR4: «اعمل تقرير النهارده دلوقتي» — the owner (super admin) only; replaces today's report
  if (body.action === "report_now") {
    if (!me.roles.includes("super_admin")) return json({ error: "التقرير اليومي للمالك (السوبر أدمن) بس" }, 403);
    return json({ report: await dailyReport(db(), true) });
  }
  return json({ error: "إجراء غير معروف" }, 400);
});
