import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { accessToken, CAL_SCOPE, cancelMeet, docIdFrom, isGoogleLink, readNotes, saveMeet, SCOPE } from "../_shared/meeting-notes.ts";

// «الاجتماعات» (help 'meetings-gemini-checklist', migration 20261215300000). READ ONLY (scope drive.readonly).
//   POST {action:'auth_url'}       super admin only → the Google consent URL (the account that keeps the Gemini notes, e.g. the reception's)
//   GET  ?code=…&state=…           Google's redirect → refresh token into the vault → back to the dashboard
//   POST {action:'read', url}      super admin / general manager → {title, created, text} of that Gemini notes doc (the page parses it)
//   POST {action:'meet', …}        super admin / general manager → a Google Calendar event with a Meet link for the invited people
//                                  (part 2, migration 20261215700000; scope calendar.events) → {meet_url, event_id}
//   POST {action:'meet_cancel', event_id}  → the event is deleted (Google tells the invited people)
// Secrets (already set for the Gmail link): GOOGLE_OAUTH_CLIENT_ID, GOOGLE_OAUTH_CLIENT_SECRET; the OAuth client needs this redirect
// URI (SUPABASE_URL/functions/v1/meeting-notes) and the Drive API on. The refresh token never leaves the vault.
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const CLIENT_ID = Deno.env.get("GOOGLE_OAUTH_CLIENT_ID") || "";
const CLIENT_SECRET = Deno.env.get("GOOGLE_OAUTH_CLIENT_SECRET") || "";
const DASHBOARD = Deno.env.get("DASHBOARD_URL") || "https://mohamedabdelaalhub.github.io/SSMPD-Swnw-Social-Media-Prduction-Dashboard/";
const REDIRECT_URI = SUPABASE_URL.replace(/\/+$/, "") + "/functions/v1/meeting-notes";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const db = () => createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });
const back = (msg: string, ok: boolean) =>
  Response.redirect(`${DASHBOARD}#meetings-google=${ok ? "ok" : "error"}&msg=${encodeURIComponent(msg)}`, 302);
const env = (n: string) => Deno.env.get(n);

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

  // Google's redirect after the owner signed in with the account that keeps the notes
  if (req.method === "GET" && url.searchParams.has("state")) {
    if (url.searchParams.get("error")) return back("الربط اتلغى من صفحة جوجل", false);
    const code = url.searchParams.get("code") || "", state = url.searchParams.get("state") || "";
    if (!CLIENT_ID || !CLIENT_SECRET) return back("مفاتيح جوجل مش متظبطة على السيرفر", false);
    const tok = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ code, client_id: CLIENT_ID, client_secret: CLIENT_SECRET, redirect_uri: REDIRECT_URI, grant_type: "authorization_code" }) });
    const t = await tok.json().catch(() => ({}));
    if (!tok.ok || !t.access_token) return back("جوجل رفض الربط — جرّب تاني", false);
    if (!String(t.scope || "").split(" ").includes(SCOPE)) return back("لازم توافق على صلاحية قراية ملفات Drive", false);
    const about = await fetch("https://www.googleapis.com/drive/v3/about?fields=user(emailAddress)", { headers: { Authorization: "Bearer " + t.access_token } });
    const a = await about.json().catch(() => ({}));
    const { data, error } = await db().rpc("meeting_google_finish", { p_nonce: state, p_email: String(a?.user?.emailAddress || ""), p_refresh_token: String(t.refresh_token || "") });
    if (error) return back(error.message, false);
    return back(`اتربط ${(data as { email: string }).email}`, true);
  }

  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const me = await caller(req);
  if (!me || !me.roles.some((r) => r === "general_manager" || r === "super_admin")) return json({ error: "الاجتماعات للمديرين بس" }, 403);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "طلب غير مفهوم" }, 400); }

  if (body.action === "auth_url") {
    if (!me.roles.includes("super_admin")) return json({ error: "ربط حساب جوجل للمالك (السوبر أدمن) بس" }, 403);
    if (!CLIENT_ID || !CLIENT_SECRET) return json({ error: "مفاتيح جوجل (OAuth) لسه مش متظبطة على السيرفر" }, 503);
    const { data: nonce, error } = await db().rpc("meeting_google_begin", { p_admin: me.id });
    if (error) return json({ error: error.message }, 400);
    const q = new URLSearchParams({ client_id: CLIENT_ID, redirect_uri: REDIRECT_URI, response_type: "code", scope: SCOPE + " " + CAL_SCOPE, access_type: "offline",
      prompt: "consent", include_granted_scopes: "false", state: String(nonce) });
    return json({ url: "https://accounts.google.com/o/oauth2/v2/auth?" + q.toString() });
  }

  if (body.action === "read") {
    const link = String(body.url || "");
    const id = docIdFrom(link);
    if (!id || (link.includes("://") && !isGoogleLink(link))) return json({ error: "ده مش لينك ملف جوجل — انسخ لينك ملخص جيميناي" }, 400);
    const { data: refresh, error } = await db().rpc("meeting_google_token");
    if (error) return json({ error: "مقدرتش أوصل لربط جوجل" }, 500);
    if (!refresh) return json({ error: "حساب جوجل لسه مش مربوط — المالك يدوس «اربط حساب جوجل» مرة واحدة، أو الصق نص الملخص", need_link: true }, 409);
    try {
      const token = await accessToken(String(refresh), env, fetch);
      const notes = await readNotes(id, token, fetch);
      return json({ doc_id: id, ...notes });
    } catch (e) {
      return json({ error: (e as Error).message }, 400);
    }
  }
  if (body.action === "meet" || body.action === "meet_cancel") {
    const { data: refresh, error } = await db().rpc("meeting_google_token");
    if (error) return json({ error: "مقدرتش أوصل لربط جوجل" }, 500);
    if (!refresh) return json({ error: "حساب جوجل لسه مش مربوط — الصق لينك ميت بنفسك", need_link: true }, 409);
    try {
      const token = await accessToken(String(refresh), env, fetch);
      if (body.action === "meet_cancel") return json({ cancelled: await cancelMeet(String(body.event_id || ""), token, fetch) });
      const ids = (Array.isArray(body.invitees) ? body.invitees : []).map(String).filter((x) => /^[0-9a-f-]{36}$/i.test(x)).slice(0, 80);
      const { data: rows } = ids.length ? await db().from("admins").select("email").in("id", ids).eq("active", true) : { data: [] };
      const r = await saveMeet({ title: String(body.title || ""), starts_at: String(body.starts_at || ""), duration_min: Number(body.duration_min || 60),
        emails: (rows || []).map((x: { email: string }) => x.email), agenda: Array.isArray(body.agenda) ? body.agenda.map(String) : [],
        repeat: String(body.repeat || "none"), key: crypto.randomUUID() }, token, body.event_id ? String(body.event_id) : null, fetch);
      return json(r);
    } catch (e) {
      return json({ error: (e as Error).message }, 400);
    }
  }
  return json({ error: "طلب غير معروف" }, 400);
});
