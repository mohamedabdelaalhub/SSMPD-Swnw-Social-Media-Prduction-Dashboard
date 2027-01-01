import "../../../assets/js/publication-text.js";
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { Image } from "https://deno.land/x/imagescript@1.3.0/mod.ts";
import { composeStoryBitmap } from "./story-compose.ts";
import { makePublishAssetStore } from "./files-store.ts";

// Meta Auto Publisher — Phase 43
//
// بتتنادى كل دقيقة عن طريق pg_cron (net.http_post، هيدر X-Cron-Secret بس —
// مش JWT دashboard ولا مفتاح service_role نفسه، راجع setup.sql قسم ٤٣ بند ٦).
// بتاخد الـjobs المستحقة (pending + scheduled_at <= now())، تكلّم Meta Graph
// API (Facebook Page + Instagram Business — صورة واحدة أو كاروسيل من ٢ لـ ١٠ صور)،
// وتحدّث meta_publish_jobs + content_items بمفتاح service_role.
//
// أمان: مفيش أي Meta access token ولا مفتاح Supabase بيوصل للفرونت إند
// أبدًا — كله Edge Function Secrets. مفيش أي log بيطبع قيمة توكن.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const CRON_SECRET = Deno.env.get("META_PUBLISH_CRON_SECRET");
const GRAPH_VERSION = "v26.0";
// 2026-11-10 (owner decision: content files live on our server, not Supabase Storage — cuts Supabase egress):
// when SWNW_FILES_BASE is set (https://files.swnwclinics.com), publish copies are PUT to <base>/v1/p/meta/<name> and Meta
// fetches them from our server. Unset = old behaviour. Any server failure falls back to the old Supabase bucket, so
// publishing never breaks because of the server.
const storePublishAsset = makePublishAssetStore((Deno.env.get("SWNW_FILES_BASE") || "").replace(/\/+$/, ""));

type GoogleServiceAccount = {
  client_email: string;
  private_key: string;
  token_uri?: string;
};

let googleTokenCache: { token: string; expiresAt: number } | null = null;

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function base64UrlJson(value: unknown): string {
  return base64Url(new TextEncoder().encode(JSON.stringify(value)));
}

function pemToPkcs8(pem: string): ArrayBuffer {
  const clean = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s+/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

async function getGoogleDriveAccessToken(): Promise<string> {
  if (googleTokenCache && googleTokenCache.expiresAt > Date.now() + 60_000) {
    return googleTokenCache.token;
  }

  const raw = Deno.env.get("META_PUBLISH_GOOGLE_SERVICE_ACCOUNT_KEY");
  if (!raw) throw new Error("META_PUBLISH_GOOGLE_SERVICE_ACCOUNT_KEY secret is missing");

  let sa: GoogleServiceAccount;
  try {
    sa = JSON.parse(raw);
  } catch {
    throw new Error("META_PUBLISH_GOOGLE_SERVICE_ACCOUNT_KEY is not valid JSON");
  }
  if (!sa.client_email || !sa.private_key) {
    throw new Error("META_PUBLISH_GOOGLE_SERVICE_ACCOUNT_KEY is missing client_email/private_key");
  }

  const tokenUri = sa.token_uri || "https://oauth2.googleapis.com/token";
  const now = Math.floor(Date.now() / 1000);
  const signingInput =
    base64UrlJson({ alg: "RS256", typ: "JWT" }) +
    "." +
    base64UrlJson({
      iss: sa.client_email,
      scope: "https://www.googleapis.com/auth/drive.readonly",
      aud: tokenUri,
      iat: now,
      exp: now + 3600
    });

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToPkcs8(sa.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(signingInput)
  );
  const assertion = signingInput + "." + base64Url(new Uint8Array(signature));

  const res = await fetch(tokenUri, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion
    })
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok || !data.access_token) {
    throw new Error("Google OAuth failed: " + (data.error_description || data.error || res.status));
  }

  const expiresIn = Number(data.expires_in || 3600);
  googleTokenCache = {
    token: data.access_token,
    expiresAt: Date.now() + Math.max(60, expiresIn - 60) * 1000
  };
  return data.access_token;
}

function googleDriveFileId(url: string): string | null {
  const pathMatch = /\/file\/d\/([^/?#]+)/.exec(url);
  if (pathMatch) return pathMatch[1];
  try {
    const u = new URL(url);
    if (u.hostname.endsWith("drive.google.com")) return u.searchParams.get("id");
  } catch {
    // not a URL we understand
  }
  return null;
}

function getServiceRoleKey(): string | null {
  const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (secretKeysRaw) {
    try {
      const parsed = JSON.parse(secretKeysRaw);
      if (parsed && typeof parsed === "object" && typeof parsed["default"] === "string" && parsed["default"]) {
        return parsed["default"];
      }
    } catch {
      // نتجاهل ونكمل على المفتاح القديم
    }
  }
  const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (legacy) return legacy;
  return null;
}
const SERVICE_ROLE_KEY = getServiceRoleKey();

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

// توكن الصفحة لكل برند — Edge Function Secret منفصلة لكل واحدة، صفر تخزين
// في أي جدول. لو حبينا نضيف برند تالت لاحقًا، بس نضيف secret جديدة + سطر هنا.
function pageTokenForBrand(brand: string): string | null {
  if (brand === "sono") return Deno.env.get("META_PAGE_TOKEN_SONO") || null;
  if (brand === "dr_dina") return Deno.env.get("META_PAGE_TOKEN_DR_DINA") || null;
  return null;
}

type BrandConfig = { facebook_page_id: string | null; instagram_business_account_id: string | null };

// Every call to the outside has a time limit (2027-01-01: Meta left one Instagram call of the server publisher without an answer at
// 11:00 Cairo; nothing ended the wait, so every later post of both pages stayed behind it until the evening).
const GRAPH_GET_LIMIT_MS = 20_000;
const GRAPH_POST_LIMIT_MS = 120_000;   // Meta fetches our picture/video while this call is open
const ASSET_COPY_LIMIT_MS = 90_000;    // one try of copying a design or a reel
const NO_ANSWER_CHECKS = 4;            // a status check without an answer = still processing, and uses up 4 checks of the wait
class TimeLimitError extends Error { name = "TimeoutError"; }
// The answer (headers and body) must be complete within ms; then the connection is dropped and TimeLimitError is thrown.
async function withTimeLimit<T>(ms: number, what: string, run: (signal: AbortSignal) => Promise<T>): Promise<T> {
  const ctl = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;
  const limit = new Promise<never>((_, reject) => {
    timer = setTimeout(() => { reject(new TimeLimitError(`${what} ماردش خلال ${Math.round(ms / 1000)} ثانية (timeout)`)); ctl.abort(); }, ms);
  });
  try { return await Promise.race([run(ctl.signal), limit]); } finally { clearTimeout(timer); }
}
// A call cut by the limit is an ordinary refused answer, marked timedOut: a POST may still have reached Meta, so whoever sends
// something public must not take it for «not published» (posts are looked up before the retry, stories stay «unconfirmed»).
// deno-lint-ignore no-explicit-any
async function graphCall(ms: number, url: string, init: RequestInit): Promise<{ ok: boolean; data: any; timedOut?: boolean }> {
  try {
    return await withTimeLimit(ms, "فيسبوك/انستجرام", async (signal) => {
      const res = await fetch(url, { ...init, signal });
      noteUsage(res.headers);
      const data = await res.json().catch((e) => { if (signal.aborted) throw e; return {}; });
      return { ok: res.ok && !data.error, data };
    });
  } catch (e) {
    if (!(e instanceof TimeLimitError)) throw e;
    console.warn(JSON.stringify({ event: "graph_timeout", method: init.method || "GET", path: new URL(url).pathname, limit_s: ms / 1000 }));
    return { ok: false, timedOut: true, data: { error: { message: e.message } } };
  }
}
async function graphGet(path: string, params: Record<string, string>) {
  const url = new URL(`https://graph.facebook.com/${GRAPH_VERSION}/${path}`);
  Object.entries(params).forEach(([k, v]) => url.searchParams.set(k, v));
  return await graphCall(GRAPH_GET_LIMIT_MS, url.toString(), {});
}
async function graphPost(path: string, params: Record<string, string>) {
  const url = new URL(`https://graph.facebook.com/${GRAPH_VERSION}/${path}`);
  return await graphCall(GRAPH_POST_LIMIT_MS, url.toString(), { method: "POST", body: new URLSearchParams(params) });
}

// ---------- «طلبات كتير على الصفحة» (owner 2026-12-12: «عايز حل دايم للمشكلة دي») ----------
// 2026-12-12 Dr. Dina's carousel went out on Instagram only: Facebook answered «(#80001) There have been too many calls to this
// Page account» and the job ended «partial» for good (the 15-minute retry then refused because it could not read the page either).
// Now a rate-limit answer from Meta never ends a job: the job goes back to the queue for the time Meta says the page is open
// again (x-business-use-case-usage → estimated_time_to_regain_access, else 30 min), keeping what already went out, up to
// RATE_LIMIT_MAX_ATTEMPTS runs. The pause is shared with the comment/engagement/insights/lead syncs through
// social_settings `meta_cooldown:<brand>` (same key and fields as supabase/functions/_shared/meta-rate-limit.ts — this file is also
// built into the server publisher and cannot import it), so they stop calling the page while it is locked.
// Two posts of one page are also kept PAGE_GAP_MIN apart (21:00 had two Dr. Dina videos at the same minute).
const RATE_LIMIT_CODE = "META_RATE_LIMIT";
const PAGE_SPACING_CODE = "PAGE_SPACING";
const RATE_LIMIT_MAX_ATTEMPTS = 8;
const RATE_LIMIT_DEFAULT_MIN = 30;
const PAGE_GAP_MIN = 5;
const RATE_LIMIT_RE = /\(#(4|17|32|613|800\d\d)\)|too many calls|request limit reached|exceeded the rate limit|rate limit(ed)? (reached|exceeded)|calls to this api have exceeded/i;
function isMetaRateLimit(err: unknown): boolean { return RATE_LIMIT_RE.test(String(err ?? "")); }
let lastRegainMin = 0;   // Meta's own estimate from the last answer, minutes
function noteUsage(h: Headers | undefined) {
  try {
    const raw = h?.get("x-business-use-case-usage");
    if (!raw) return;
    const o = JSON.parse(raw);
    let m = 0;
    for (const k of Object.keys(o || {})) for (const u of o[k] || []) m = Math.max(m, Number(u.estimated_time_to_regain_access) || 0);
    if (m > 0) lastRegainMin = m;
  } catch { /* malformed header */ }
}
// deno-lint-ignore no-explicit-any
async function readPageCooldown(admin: any, brand: string): Promise<Record<string, unknown>> {
  try { const r = await admin.from("social_settings").select("value").eq("key", "meta_cooldown:" + brand).maybeSingle(); return (r?.data?.value || {}) as Record<string, unknown>; }
  catch { return {}; }
}
function futureMs(iso: unknown): number { const t = Date.parse(String(iso || "")); return Number.isFinite(t) && t > Date.now() ? t : 0; }
// Only a hard pause (Meta refused) holds publishing; a soft one (usage close to the limit) only pauses the background syncs.
// deno-lint-ignore no-explicit-any
async function pageLockedUntil(admin: any, brand: string): Promise<number> { return futureMs((await readPageCooldown(admin, brand)).hard_until); }
// deno-lint-ignore no-explicit-any
async function lockPage(admin: any, brand: string, minutes: number, reason: string): Promise<number> {
  const v = await readPageCooldown(admin, brand);
  const until = Math.max(Date.now() + Math.min(Math.max(Math.ceil(minutes), 5), 360) * 60_000, futureMs(v.hard_until));
  try {
    await admin.from("social_settings").upsert({ key: "meta_cooldown:" + brand,
      value: { ...v, hard_until: new Date(until).toISOString(), reason: reason.slice(0, 200), source: "meta-publish-process", at: new Date().toISOString() },
      updated_at: new Date().toISOString() }, { onConflict: "key" });
  } catch { /* best effort */ }
  return until;
}
function cairoClock(ms: number): string {
  try { return new Date(ms).toLocaleTimeString("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", hour: "numeric", minute: "2-digit" }); }
  catch { return new Date(ms).toISOString().slice(11, 16) + " UTC"; }
}
// When was another post of this page published or started a moment ago? (0 = none). A job already waiting for its turn
// (PAGE_SPACING / META_RATE_LIMIT) does not count, so two waiting jobs never keep pushing each other.
// deno-lint-ignore no-explicit-any
async function pageBusyUntil(admin: any, job: any): Promise<number> {
  try {
    const since = new Date(Date.now() - PAGE_GAP_MIN * 60_000).toISOString();
    const r = await admin.from("meta_publish_jobs").select("id,status,error_code,instagram_container_id,last_attempt_at")
      .eq("brand", job.brand).in("status", ["processing", "published", "partial", "pending"]).gte("last_attempt_at", since).limit(20);
    let latest = 0;
    for (const o of r?.data || []) {
      if (o.id === job.id) continue;
      const counts = o.status !== "pending" || (!o.error_code && o.instagram_container_id); // pending = a reel still processing
      if (counts) latest = Math.max(latest, Date.parse(o.last_attempt_at) || 0);
    }
    return latest ? latest + PAGE_GAP_MIN * 60_000 : 0;
  } catch { return 0; }
}
// Back to the queue without publishing anything. keepAttempt=false gives back the attempt the claim just counted.
// deno-lint-ignore no-explicit-any
async function deferJob(admin: any, job: any, atMs: number, code: string, message: string, keepAttempt: boolean) {
  const patch: Record<string, unknown> = { status: "pending", scheduled_at: new Date(atMs).toISOString(), error_code: code, error_message: message };
  if (!keepAttempt) patch.attempt_count = Math.max(0, (job.attempt_count || 1) - 1);
  await admin.from("meta_publish_jobs").update(patch).eq("id", job.id);
  console.log(JSON.stringify({ event: "publish_deferred", job: job.id, brand: job.brand, code, at: patch.scheduled_at }));
}
function rateLimitMessage(atMs: number, attempt: number): string {
  return `فيسبوك/انستجرام قالوا «طلبات كتير على الصفحة» وطلبوا نستنى — هنكمّل النشر لوحدنا الساعة ${cairoClock(atMs)} بتوقيت القاهرة (محاولة ${attempt} من ${RATE_LIMIT_MAX_ATTEMPTS})، واللي اتنشر خلاص مش هيتكرر.`;
}

// ---------- منع التكرار (2026-11-11) ----------
// يوم ١١/١١ ريل اتنشر مرتين: التشغيلة الأولى نشرت فعلاً لكنها اتقطعت قبل ما تحفظ رقم المنشور، فاتعادت ونشرت تاني.
// دلوقتي قبل أي نشر بندوّر في منشورات الصفحة اللي اتعملت من وقت إنشاء الـjob على نفس النص بالظبط؛ لو لقيناه
// بنسجّله ومبننشرش تاني. ولو الفحص نفسه فشل في إعادة محاولة، مبننشرش (التكرار أسوأ من التأخير).
const STORY_UNCONFIRMED = "unconfirmed";   // ستوري اتبعتت ومحدش أكّد نتيجتها: مبنعيدهاش
function captionKey(s: unknown): string {
  return String(s ?? "").normalize("NFC").replace(/\s+/g, " ").trim().slice(0, 200);
}
function jobSinceMs(job: any): number {
  const t = Date.parse(job.created_at || job.scheduled_at || "");
  return (Number.isFinite(t) ? t : Date.now() - 3 * 86400_000) - 5 * 60_000;
}
type Existing = { found: true; id: string; permalink: string | null } | { found: false; unknown?: boolean; rateLimited?: boolean };
async function findExistingFacebook(pageId: string, token: string, message: string, isVideo: boolean, sinceMs: number): Promise<Existing> {
  const key = captionKey(message);
  if (!key) return { found: false };
  const r = isVideo
    ? await graphGet(`${pageId}/videos`, { fields: "id,description,created_time,permalink_url", limit: "25", access_token: token })
    : await graphGet(`${pageId}/published_posts`, { fields: "id,message,created_time,permalink_url", limit: "25", since: String(Math.floor(sinceMs / 1000)), access_token: token });
  if (!r.ok || !Array.isArray(r.data?.data)) return { found: false, unknown: true, rateLimited: isMetaRateLimit(r.data?.error?.message) };
  const hit = r.data.data.find((x: any) => Date.parse(x.created_time) >= sinceMs && captionKey(isVideo ? x.description : x.message) === key);
  if (!hit) return { found: false };
  const link = String(hit.permalink_url || "");
  return { found: true, id: hit.id, permalink: link ? (link.startsWith("http") ? link : "https://www.facebook.com" + link) : `https://www.facebook.com/${hit.id}` };
}
async function findExistingInstagram(igUserId: string, token: string, caption: string, sinceMs: number): Promise<Existing> {
  const key = captionKey(caption);
  if (!key) return { found: false };
  const r = await graphGet(`${igUserId}/media`, { fields: "id,caption,timestamp,permalink", limit: "25", access_token: token });
  if (!r.ok || !Array.isArray(r.data?.data)) return { found: false, unknown: true, rateLimited: isMetaRateLimit(r.data?.error?.message) };
  const hit = r.data.data.find((x: any) => Date.parse(x.timestamp) >= sinceMs && captionKey(x.caption) === key);
  return hit ? { found: true, id: hit.id, permalink: hit.permalink || null } : { found: false };
}
// نحفظ رقم المنشور أول ما يطلع، من غير ما نستنى باقي المنصات (لو التشغيلة اتقطعت بعدها، المنشور ميتعادش).
async function saveNow(admin: any, jobId: string, fields: Record<string, unknown>) {
  const r = await admin.from("meta_publish_jobs").update(fields).eq("id", jobId);
  if (r?.error) console.error(JSON.stringify({ event: "checkpoint_failed", job: jobId, error: r.error.message || String(r.error) }));
}

// بند ٤: لو design_file_url مش رابط تحميل مباشر (زي رابط Google Drive
// viewer العادي)، بنجيب البايتات ونرفعها لـSupabase Storage (bucket عام
// "meta-publish-assets") عشان يبقى عندنا رابط ثابت Meta تقدر تجيبه مباشرة
// (Google Drive share links مش مضمونة تترجع bytes الصورة الخام لـfetch
// خارجي). لو الفشل حصل، الـjob بيفشل برسالة واضحة — مفيش تخمين.
// Network blips while copying the design (source fetch or the upload to our storage) must not fail a post for good
// (main chat 2026-12-07: Dr. Dina reel job 6d2e6aeb failed on «فشل رفع الملف لـSupabase Storage: … connection reset» for a 3MB file).
// A network-class error is retried here twice with a short backoff; if it still fails, the job goes back to the queue
// (status pending, a few minutes later) up to UPLOAD_MAX_ATTEMPTS runs. A missing/broken source (HTTP 4xx, wrong type, empty
// file) is never retried and keeps its final *_FETCH_ERROR.
const UPLOAD_RETRY_DELAYS_MS = [500, 1500];
const UPLOAD_MAX_ATTEMPTS = 4;
const UPLOAD_REQUEUE_MINUTES = [2, 5, 10];
let uploadSleep = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));
class TransientUploadError extends Error { transient = true; }
// A source that answered 4xx is missing/forbidden: final, even if its body happens to mention «timeout».
class SourceFetchError extends Error { transient = false; }
function isTransientUploadError(e: unknown): boolean {
  if (!e) return false;
  if ((e as any).transient === true) return true;
  if ((e as any).transient === false) return false;
  const name = String((e as any).name || "");
  const msg = String((e as any).message || e);
  if (name === "AbortError" || name === "TimeoutError") return true;
  if (e instanceof TypeError && /fetch|network|connect|request/i.test(msg)) return true;
  return /connection (reset|closed|refused)|ECONNRESET|ECONNREFUSED|ETIMEDOUT|EPIPE|EAI_AGAIN|socket hang up|SendRequest|error sending request|timed? ?out|network|fetch failed|HTTP (5\d\d|429)|status(Code)?:? ?(5\d\d|429)|Bad Gateway|Service Unavailable|Gateway Time-?out/i.test(msg);
}
async function withUploadRetry<T>(fn: () => Promise<T>): Promise<T> {
  for (let i = 0; ; i++) {
    try { return await fn(); }
    catch (e) {
      if (i >= UPLOAD_RETRY_DELAYS_MS.length || !isTransientUploadError(e)) throw e;
      console.warn(JSON.stringify({ event: "asset_upload_retry", try: i + 1, error: String(e instanceof Error ? e.message : e).slice(0, 160) }));
      await uploadSleep(UPLOAD_RETRY_DELAYS_MS[i]);
    }
  }
}
// The catch of a design copy: network-class → back to the queue (until UPLOAD_MAX_ATTEMPTS), anything else → failed as before.
async function failOrRequeueAsset(admin: any, job: any, finalCode: string, e: unknown, what = "") {
  const message = e instanceof Error ? e.message : String(e);
  const attempt = job.attempt_count || 0;
  if (isTransientUploadError(e) && attempt < UPLOAD_MAX_ATTEMPTS) {
    const minutes = UPLOAD_REQUEUE_MINUTES[Math.min(Math.max(attempt - 1, 0), UPLOAD_REQUEUE_MINUTES.length - 1)];
    await admin.from("meta_publish_jobs").update({
      status: "pending", scheduled_at: new Date(Date.now() + minutes * 60_000).toISOString(),
      error_code: "ASSET_UPLOAD_RETRY",
      error_message: `النت قطع وإحنا بنجهّز الملف — هنحاول تاني بعد ${minutes} دقايق (محاولة ${attempt} من ${UPLOAD_MAX_ATTEMPTS}): ${message}`.slice(0, 500)
    }).eq("id", job.id);
    return;
  }
  await admin.from("meta_publish_jobs").update({ status: "failed", error_code: finalCode, error_message: what + message }).eq("id", job.id);
}

async function rehostImageToStorage(admin: ReturnType<typeof createClient>, jobId: string, sourceUrl: string, suffix = "", allowVideo = false): Promise<string> {
  return await withUploadRetry(() => withTimeLimit(ASSET_COPY_LIMIT_MS, "نسخ ملف التصميم", () => rehostOnce(admin, jobId, sourceUrl, suffix, allowVideo)));
}
async function rehostOnce(admin: ReturnType<typeof createClient>, jobId: string, sourceUrl: string, suffix = "", allowVideo = false): Promise<string> {
  const driveId = googleDriveFileId(sourceUrl);

  let res: Response;
  if (driveId) {
    const googleAccessToken = await getGoogleDriveAccessToken();
    res = await fetch(
      `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(driveId)}?alt=media&supportsAllDrives=true`,
      { headers: { Authorization: `Bearer ${googleAccessToken}` } }
    );
  } else {
    const source = new URL(sourceUrl);
    const privateMatch = /^\/storage\/v1\/object\/authenticated\/(content-designs|video-inputs)\/(.+)$/.exec(source.pathname);
    if (source.origin === new URL(Deno.env.get("SUPABASE_URL")!).origin && privateMatch) {
      const file = await admin.storage.from(privateMatch[1]).download(decodeURIComponent(privateMatch[2]));
      if (file.error || !file.data) throw new Error("تعذّر تحميل التصميم من التخزين");
      res = new Response(file.data, { headers: { "content-type": file.data.type } });
    } else {
      res = await fetch(sourceUrl);
    }
  }

  if (!res.ok) {
    const body = await res.text().catch(() => "");
    const Err = res.status >= 500 || res.status === 429 ? TransientUploadError : SourceFetchError;
    throw new Err(
      `تعذّر تحميل ملف التصميم${driveId ? " من Google Drive بحساب الخدمة" : ""} (HTTP ${res.status})` +
      (body ? `: ${body.slice(0, 180)}` : "")
    );
  }

  const contentType = (res.headers.get("content-type") || "").split(";")[0].trim().toLowerCase();
  if (!/^image\//.test(contentType) && !(allowVideo && /^video\//.test(contentType))) {
    throw new Error("ملف التصميم مش " + (allowVideo ? "صورة أو فيديو" : "صورة") + " (content-type: " + (contentType || "unknown") + ")");
  }

  const bytes = new Uint8Array(await res.arrayBuffer());
  const extByType: Record<string, string> = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
    "image/gif": "gif",
    "video/mp4": "mp4",
    "video/quicktime": "mov"
  };
  const ext = extByType[contentType] || contentType.split("/")[1] || "jpg";
  const path = `${jobId}${suffix}.${ext}`;

  return await storePublishAsset(admin, path, bytes, contentType);
}

async function publishFacebookPhoto(pageId: string, token: string, imageUrl: string, message: string) {
  const r = await graphPost(`${pageId}/photos`, { url: imageUrl, caption: message, access_token: token });
  if (!r.ok) return { ok: false, error: r.data.error?.message || "فشل نشر الصورة على فيسبوك" };
  const postId: string = r.data.post_id || r.data.id;
  const perma = await graphGet(postId, { fields: "permalink_url", access_token: token });
  return { ok: true, postId, permalink: perma.ok ? perma.data.permalink_url : `https://www.facebook.com/${postId}` };
}
async function publishFacebookTextOnly(pageId: string, token: string, message: string) {
  const r = await graphPost(`${pageId}/feed`, { message, access_token: token });
  if (!r.ok) return { ok: false, error: r.data.error?.message || "فشل نشر المنشور النصي على فيسبوك" };
  const postId: string = r.data.id;
  const perma = await graphGet(postId, { fields: "permalink_url", access_token: token });
  return { ok: true, postId, permalink: perma.ok ? perma.data.permalink_url : `https://www.facebook.com/${postId}` };
}

async function publishInstagramSingleImage(igUserId: string, token: string, imageUrl: string, caption: string) {
  const create = await graphPost(`${igUserId}/media`, { image_url: imageUrl, caption, access_token: token });
  if (!create.ok) return { ok: false, error: create.data.error?.message || "فشل إنشاء container انستجرام" };
  const containerId: string = create.data.id;

  // بند ٦: استنى الـcontainer يخلص معالجة (FINISHED) — لحد ٢٠ ثانية بس عشان
  // ميضربش timeout بتاع الـEdge Function، بفحص كل ٢ ثانية.
  var status = "IN_PROGRESS";
  for (var i = 0; i < 10 && status === "IN_PROGRESS"; i++) {
    await new Promise((r) => setTimeout(r, 2000));
    const chk = await graphGet(containerId, { fields: "status_code", access_token: token });
    status = chk.ok ? chk.data.status_code : chk.timedOut ? "IN_PROGRESS" : "ERROR";
    if (chk.timedOut) i += NO_ANSWER_CHECKS;
  }
  if (status !== "FINISHED") return { ok: false, containerId, error: "container انستجرام ماخلصش معالجة (status: " + status + ")" };

  const pub = await graphPost(`${igUserId}/media_publish`, { creation_id: containerId, access_token: token });
  if (!pub.ok) return { ok: false, containerId, error: pub.data.error?.message || "فشل نشر container انستجرام" };
  const mediaId: string = pub.data.id;
  const perma = await graphGet(mediaId, { fields: "permalink", access_token: token });
  return { ok: true, containerId, mediaId, permalink: perma.ok ? perma.data.permalink : null };
}

// كاروسيل فيسبوك: كل صورة بتترفع "مش منشورة" وبعدين بوست واحد بيجمعهم.
async function publishFacebookCarousel(pageId: string, token: string, imageUrls: string[], message: string) {
  const ids: string[] = [];
  for (const url of imageUrls) {
    const r = await graphPost(`${pageId}/photos`, { url, published: "false", access_token: token });
    if (!r.ok) return { ok: false, error: r.data.error?.message || "فشل رفع صورة من صور الكاروسيل على فيسبوك" };
    ids.push(r.data.id);
  }
  const params: Record<string, string> = { message, access_token: token };
  ids.forEach((id, i) => { params[`attached_media[${i}]`] = JSON.stringify({ media_fbid: id }); });
  const r = await graphPost(`${pageId}/feed`, params);
  if (!r.ok) return { ok: false, error: r.data.error?.message || "فشل نشر كاروسيل فيسبوك" };
  const postId: string = r.data.id;
  const perma = await graphGet(postId, { fields: "permalink_url", access_token: token });
  return { ok: true, postId, permalink: perma.ok ? perma.data.permalink_url : `https://www.facebook.com/${postId}` };
}

async function waitInstagramContainers(ids: string[], token: string, maxSeconds: number): Promise<string | null> {
  const pending = new Set(ids);
  for (let waited = 0; waited < maxSeconds && pending.size; waited += 2) {
    await new Promise((r) => setTimeout(r, 2000));
    for (const id of [...pending]) {
      const chk = await graphGet(id, { fields: "status_code", access_token: token });
      const code = chk.ok ? chk.data.status_code : chk.timedOut ? "IN_PROGRESS" : "ERROR";
      if (chk.timedOut) waited += 2 * NO_ANSWER_CHECKS;
      if (code === "FINISHED") pending.delete(id);
      else if (code === "ERROR" || code === "EXPIRED") return code;
    }
  }
  return pending.size ? "IN_PROGRESS" : null;
}

// كاروسيل انستجرام: container لكل صورة (is_carousel_item) ثم container أب CAROUSEL.
async function publishInstagramCarousel(igUserId: string, token: string, imageUrls: string[], caption: string) {
  const children: string[] = [];
  for (const url of imageUrls) {
    const c = await graphPost(`${igUserId}/media`, { image_url: url, is_carousel_item: "true", access_token: token });
    if (!c.ok) return { ok: false, error: c.data.error?.message || "فشل إنشاء صورة من صور كاروسيل انستجرام" };
    children.push(c.data.id);
  }
  const childStatus = await waitInstagramContainers(children, token, 30);
  if (childStatus) return { ok: false, error: "صور الكاروسيل ماخلصتش معالجة على انستجرام (status: " + childStatus + ")" };
  const parent = await graphPost(`${igUserId}/media`, { media_type: "CAROUSEL", children: children.join(","), caption, access_token: token });
  if (!parent.ok) return { ok: false, error: parent.data.error?.message || "فشل إنشاء container كاروسيل انستجرام" };
  const containerId: string = parent.data.id;
  const parentStatus = await waitInstagramContainers([containerId], token, 20);
  if (parentStatus) return { ok: false, containerId, error: "container الكاروسيل ماخلصش معالجة (status: " + parentStatus + ")" };
  const pub = await graphPost(`${igUserId}/media_publish`, { creation_id: containerId, access_token: token });
  if (!pub.ok) return { ok: false, containerId, error: pub.data.error?.message || "فشل نشر كاروسيل انستجرام" };
  const mediaId: string = pub.data.id;
  const perma = await graphGet(mediaId, { fields: "permalink", access_token: token });
  return { ok: true, containerId, mediaId, permalink: perma.ok ? perma.data.permalink : null };
}

// فيديو فيسبوك: Meta بتحمّل الفيديو من الرابط وتعالجه في الخلفية.
async function publishFacebookVideo(pageId: string, token: string, videoUrl: string, message: string) {
  const r = await graphPost(`${pageId}/videos`, { file_url: videoUrl, description: message, access_token: token });
  if (!r.ok) return { ok: false, error: r.data.error?.message || "فشل نشر الفيديو على فيسبوك" };
  const videoId: string = r.data.id;
  const perma = await graphGet(videoId, { fields: "permalink_url", access_token: token });
  const link = perma.ok && perma.data.permalink_url ? perma.data.permalink_url : `/${videoId}`;
  return { ok: true, postId: videoId, permalink: link.startsWith("http") ? link : `https://www.facebook.com${link}` };
}

// The designed cover on the Facebook video too (2026-12-31): Meta takes only the file on /videos and shows a frame of its own, so
// the cover goes up right after as the video's preferred thumbnail. The video is already out, so a refusal is reported on the job
// (FB_COVER) and never repeats or fails the post. Multipart, so it does not pass by graphPost: the server rehearsal skips it here.
const FB_COVER_CODE = "FB_COVER";
async function setFacebookVideoCover(videoId: string, token: string, coverUrl: string): Promise<string | null> {
  if ((globalThis as any).__REHEARSE) return null;
  let last = "";
  for (let i = 0; i < 3; i++) {
    if (i) await uploadSleep(5000 * i); // Meta may still be receiving the video
    try {
      const picture = await withTimeLimit(ASSET_COPY_LIMIT_MS, "ملف الغلاف", async (signal) => {
        const img = await fetch(coverUrl, { signal });
        return img.ok ? await img.blob() : "HTTP " + img.status;
      });
      if (typeof picture === "string") { last = picture; continue; }
      const form = new FormData();
      form.append("source", picture, "cover.png");
      form.append("is_preferred", "true");
      form.append("access_token", token);
      const r = await graphCall(GRAPH_POST_LIMIT_MS, `https://graph.facebook.com/${GRAPH_VERSION}/${videoId}/thumbnails`, { method: "POST", body: form });
      if (r.ok) return null;
      last = r.data.error?.message || "unknown";
    } catch (e) { last = e instanceof Error ? e.message : String(e); }
  }
  console.warn(JSON.stringify({ event: "facebook_cover_not_set", video: videoId, error: last.slice(0, 200) }));
  return last || "unknown";
}

// ريلز انستجرام: معالجة الفيديو ممكن تاخد دقايق، فبنستنى لحد ~٩٠ ثانية بس.
// لو لسه بيتعالج، بنرجّع pending ونحتفظ بالـcontainer، والتشغيلة الجاية تكمّل
// النشر من غير ما تعيد رفع الفيديو.
async function publishInstagramReel(igUserId: string, token: string, videoUrl: string, caption: string, existingContainer: string | null, coverUrl: string | null = null, trial = false) {
  let containerId = existingContainer;
  if (!containerId) {
    // cover_url = the designed reel cover (content_items.cover_settings.cover_image_url), when there is one.
    // «تجارب الريلز» (owner 2026-12-12): a trial reel is shown to non-followers first; SS_PERFORMANCE = Instagram shares it to the
    // followers by itself if it does well. A trial is not pushed to the followers' feed, so share_to_feed is left out for it.
    const shape: Record<string, string> = trial ? { trial_params: JSON.stringify({ graduation_strategy: "SS_PERFORMANCE" }) } : { share_to_feed: "true" };
    const c = await graphPost(`${igUserId}/media`, { media_type: "REELS", video_url: videoUrl, caption, ...shape, ...(coverUrl ? { cover_url: coverUrl } : {}), access_token: token });
    if (!c.ok) return { ok: false, createFailed: true, error: c.data.error?.message || "فشل إنشاء ريل انستجرام" };
    containerId = c.data.id;
  }
  const status = await waitInstagramContainers([containerId as string], token, 90);
  if (status === "IN_PROGRESS") return { ok: false, pending: true, containerId, error: "الريل لسه بيتعالج على انستجرام" };
  if (status) return { ok: false, containerId, error: "ريل انستجرام فشل في المعالجة (status: " + status + ")" };
  const pub = await graphPost(`${igUserId}/media_publish`, { creation_id: containerId as string, access_token: token });
  if (!pub.ok) return { ok: false, containerId, error: pub.data.error?.message || "فشل نشر ريل انستجرام" };
  const mediaId: string = pub.data.id;
  const perma = await graphGet(mediaId, { fields: "permalink", access_token: token });
  return { ok: true, containerId, mediaId, permalink: perma.ok ? perma.data.permalink : null };
}

// ---------- «تجارب الريلز» (owner 2026-12-12, migration 20261212975000_reel_trials.sql) ----------
// Every call is safe before the migration is applied: an error simply means «no trial» and the reel goes out as always.
async function claimReelTrial(admin: any, jobId: string): Promise<boolean> {
  try { const r = await admin.rpc("claim_reel_trial", { p_job: jobId }); return !r.error && r.data === true; } catch { return false; }
}
async function reelTrialStatus(admin: any, jobId: string): Promise<string | null> {
  try { const r = await admin.from("reel_trials").select("status").eq("job_id", jobId).maybeSingle(); return r?.data?.status || null; } catch { return null; }
}
async function markReelTrial(admin: any, jobId: string, fields: Record<string, unknown>, onlyFrom = "claimed") {
  try { await admin.from("reel_trials").update(fields).eq("job_id", jobId).eq("status", onlyFrom); } catch { /* no trial table yet */ }
}
// After the job's final status: Instagram took it → the trial is live (its 72 hours start now); Instagram did not → the day is free again.
async function settleReelTrial(admin: any, job: any, patch: Record<string, any>) {
  const igDone = !!(patch.instagram_media_id || job.instagram_media_id);
  if (igDone) await markReelTrial(admin, job.id, { status: "live", published_at: patch.published_at || job.published_at || new Date().toISOString() });
  else await markReelTrial(admin, job.id, { status: "failed" });
}

function carouselSlideUrls(contentId: string, slides: unknown): string[] {
  if (!Array.isArray(slides)) return [];
  const prefix = new URL(SUPABASE_URL).origin + "/storage/v1/object/authenticated/content-designs/" + contentId + "/";
  return slides.filter((u): u is string => typeof u === "string" && u.startsWith(prefix) && u.endsWith("/output.png")).slice(0, 10);
}

// Formats that are published as media (image / carousel / reel). link_post and items without a format may go out as text.
const MEDIA_FORMATS = ["image_post", "carousel", "video"];
const DESIGN_MISSING_CODE = "DESIGN_MISSING";
const DESIGN_MISSING_MESSAGE = "مفيش تصميم — ماتنشرش: المادة دي مالهاش تصميم مرفوع، فمانشرناش أي حاجة على أي منصة (ولا ستوري). ارفع التصميم الأول وبعدين اعمل إعادة محاولة.";
// «مفيش غلاف — مفيش نشر» (owner 2026-12-31): a video with no designed cover publishes NOTHING on any platform.
const COVER_MISSING_CODE = "COVER_MISSING";
const COVER_MISSING_MESSAGE = "مفيش غلاف — ماتنشرش: الفيديو ده مالوش غلاف مرفوع، فمانشرناش أي حاجة على أي منصة. ارفع الغلاف الأول وبعدين اعمل إعادة محاولة.";
function videoCover(content: any): string {
  const url = content?.cover_settings?.cover_image_url;
  return typeof url === "string" ? url.trim() : "";
}
function designMissing(format: string | null, imageUrl: string | null, carouselUrls: string[], videoUrl: string | null): boolean {
  if (!format || MEDIA_FORMATS.indexOf(format) === -1) return false;
  return !imageUrl && !videoUrl && !(carouselUrls && carouselUrls.length);
}

// «⏸ ماتجدولهاش يا Claude» (claude_hold) at publish time (main chat 7, after the 2026-12-06 incident: the run set the hold on
// an item it had already scheduled, but the job already existed and went out). A job Claude made — or for an item Claude
// scheduled — publishes NOTHING while the item is held. A person who schedules a held item from the dashboard (scheduled_by /
// created_by = that person) still publishes as before: the hold only ever stopped Claude.
const CLAUDE_ADMIN_ID = "a0fbdfee-d147-4282-b988-186a9ae3e88c";
const CLAUDE_HOLD_CODE = "CLAUDE_HOLD";
const CLAUDE_HOLD_MESSAGE = "المادة موقوفة عن Claude (⏸ ماتجدولهاش يا Claude) — مانشرناش أي حاجة على أي منصة. لو عايز تنشرها: دوس «سيب Claude يجدولها» أو جدولها بنفسك من تاب النشر، وبعدين إعادة محاولة.";
function claudeHoldBlocks(job: { created_by?: string | null }, content: { claude_hold?: boolean | null; scheduled_by?: string | null }): boolean {
  if (content.claude_hold !== true) return false;
  return job.created_by === CLAUDE_ADMIN_ID || content.scheduled_by === CLAUDE_ADMIN_ID;
}

async function processJob(admin: ReturnType<typeof createClient>, job: any) {
  const patch: Record<string, unknown> = {};
  const errors: string[] = [];
  var igPending = false;
  let igPrior: Existing = { found: false };
  var successCount = 0, requestedCount = 0;
  let rateLimited = false;
  lastRegainMin = 0;

  const token = pageTokenForBrand(job.brand);
  if (!token) {
    await admin.from("meta_publish_jobs").update({
      status: "failed", error_code: "MISSING_TOKEN",
      error_message: "مفيش Meta Page Access Token متظبط للبراند ده (Edge Function secret)."
    }).eq("id", job.id);
    return;
  }

  const cfgRes = await admin.from("meta_brand_config").select("*").eq("brand", job.brand).maybeSingle();
  const brandCfg: BrandConfig | null = cfgRes.data as BrandConfig | null;
  if (!brandCfg || (!brandCfg.facebook_page_id && !brandCfg.instagram_business_account_id)) {
    await admin.from("meta_publish_jobs").update({
      status: "failed", error_code: "MISSING_BRAND_CONFIG",
      error_message: "مفيش meta_brand_config متظبط للبراند ده (facebook_page_id/instagram_business_account_id)."
    }).eq("id", job.id);
    return;
  }

  // Page locked by Meta a moment ago (by this publisher or a sync): wait for it instead of calling it again.
  // After RATE_LIMIT_MAX_ATTEMPTS runs the job is tried anyway, and ends partial/failed as before if Meta still refuses.
  const lockedUntil = await pageLockedUntil(admin, job.brand);
  if (lockedUntil && (job.attempt_count || 0) < RATE_LIMIT_MAX_ATTEMPTS) {
    const at = lockedUntil + 2 * 60_000;
    await deferJob(admin, job, at, RATE_LIMIT_CODE, rateLimitMessage(at, job.attempt_count || 1), true);
    return;
  }
  // Two posts of the same page are kept a few minutes apart (does not use up an attempt).
  const busyUntil = await pageBusyUntil(admin, job);
  if (busyUntil > Date.now()) {
    await deferJob(admin, job, busyUntil, PAGE_SPACING_CODE,
      `فيه منشور تاني على نفس الصفحة اتنشر من دقايق — هننشر ده الساعة ${cairoClock(busyUntil)} بتوقيت القاهرة عشان نبعد بينهم.`, false);
    return;
  }

  const contentRes = await admin.from("content_items").select("title, brand, body, caption_text, cta_text, hook_text, design_file_url, published_url, published_urls, content_format, carousel_slides, cover_settings, agent_raw_output, claude_hold, scheduled_by").eq("id", job.content_id).maybeSingle();
  const content = contentRes.data as { title: string; brand: string | null; hook_text: string | null; body: string | null; caption_text: string | null; cta_text: string | null; design_file_url: string | null; published_url: string | null; published_urls: Record<string, string> | null; content_format: string | null; carousel_slides: unknown } | null;
  if (!content) {
    await admin.from("meta_publish_jobs").update({ status: "failed", error_code: "CONTENT_NOT_FOUND", error_message: "مادة المحتوى غير موجودة." }).eq("id", job.id);
    return;
  }
  if (claudeHoldBlocks(job, content as { claude_hold?: boolean | null; scheduled_by?: string | null })) {
    await admin.from("meta_publish_jobs").update({ status: "failed", error_code: CLAUDE_HOLD_CODE, error_message: CLAUDE_HOLD_MESSAGE }).eq("id", job.id);
    return;
  }
  // Read the approved immutable design version, including edits after idea creation.
  // Never infer story-only from dimensions or from an AI-generated response alone.
  let nativeStoryOnly = false;
  let raw = (content as any).agent_raw_output;
  try { if (typeof raw === "string") raw = JSON.parse(raw); } catch { raw = null; }
  if (raw?.content_kind === "daily_clinics") {
    const latest = await admin.from("design_versions").select("settings,output_file_url")
      .eq("content_id", job.content_id).order("created_at", { ascending: false }).order("id", { ascending: false }).limit(1).maybeSingle();
    if (latest.error || !latest.data || latest.data.output_file_url !== content.design_file_url) {
      await admin.from("meta_publish_jobs").update({ status: "failed", error_code: "DAILY_DESIGN_VERSION", error_message: "تعذر مطابقة تصميم المواعيد المعتمد. افتح آخر نسخة تصميم وراجعها قبل إعادة الجدولة." }).eq("id", job.id);
      return;
    }
    const settings = latest.data.settings;
    nativeStoryOnly = settings?.template === "sono-daily-clinics-story-v1";
    if (nativeStoryOnly && (settings.width !== 1080 || settings.height !== 1920 || content.content_format !== "image_post")) {
      await admin.from("meta_publish_jobs").update({ status: "failed", error_code: "STORY_DESIGN_INVALID", error_message: "قالب الستوري يحتاج صورة 1080×1920 محفوظة من محرر مواعيد العيادات." }).eq("id", job.id);
      return;
    }
  }
  const message: string = (globalThis as any).SSMPDPublicationText.compose(content);

  var imageUrl: string | null = null;
  var videoUrl: string | null = null;
  var coverUrl: string | null = null;
  var facebookCoverError: string | null = null;
  var carouselUrls: string[] = [];
  if (content.content_format === "video") {
    if (!content.design_file_url) {
      await admin.from("meta_publish_jobs").update({ status: "failed", error_code: "VIDEO_MISSING", error_message: "مفيش ملف فيديو مرفوع للمادة دي." }).eq("id", job.id);
      return;
    }
    // Checked before anything is copied or sent. A job that already went out on one platform stays «partial».
    const cover = videoCover(content);
    if (!cover) {
      await admin.from("meta_publish_jobs").update({ status: job.facebook_post_id || job.instagram_media_id ? "partial" : "failed", error_code: COVER_MISSING_CODE, error_message: COVER_MISSING_MESSAGE }).eq("id", job.id);
      return;
    }
    try {
      videoUrl = await rehostImageToStorage(admin, job.id, content.design_file_url, "", true);
    } catch (e) {
      await failOrRequeueAsset(admin, job, "VIDEO_FETCH_ERROR", e);
      return;
    }
    try {
      coverUrl = await rehostImageToStorage(admin, job.id, cover, "-cover");
    } catch (e) {
      await failOrRequeueAsset(admin, job, "COVER_FETCH_ERROR", e, "ملف الغلاف مش راضي يفتح، فمانشرناش الفيديو. ارفع الغلاف تاني وبعدين اعمل إعادة محاولة: ");
      return;
    }
  } else if (content.content_format === "carousel") {
    const slides = carouselSlideUrls(job.content_id, content.carousel_slides);
    if (slides.length < 2) {
      await admin.from("meta_publish_jobs").update({ status: "failed", error_code: "CAROUSEL_SLIDES_MISSING", error_message: "الكاروسيل محتاج من ٢ لـ ١٠ صور مرفوعة من شاشة التصميم." }).eq("id", job.id);
      return;
    }
    try {
      for (let i = 0; i < slides.length; i++) carouselUrls.push(await rehostImageToStorage(admin, job.id, slides[i], `_${i + 1}`));
    } catch (e) {
      await failOrRequeueAsset(admin, job, "IMAGE_FETCH_ERROR", e);
      return;
    }
  } else if (content.design_file_url) {
    try {
      imageUrl = await rehostImageToStorage(admin, job.id, content.design_file_url);
    } catch (e) {
      await failOrRequeueAsset(admin, job, "IMAGE_FETCH_ERROR", e);
      return;
    }
  }

  // «مفيش تصميم — مفيش نشر» (owner 2026-12-07): a post / carousel / reel with no design resolved publishes NOTHING on any
  // platform (no text-only Facebook post), the job fails with one clear message and no story is tried. Never "partial".
  if (designMissing(content.content_format, imageUrl, carouselUrls, videoUrl)) {
    await admin.from("meta_publish_jobs").update({ status: "failed", error_code: DESIGN_MISSING_CODE, error_message: DESIGN_MISSING_MESSAGE }).eq("id", job.id);
    return;
  }

  if (nativeStoryOnly) {
    // This branch never reaches any feed publishing API. Reuse the native PNG.
    if (!imageUrl) throw new Error("مفيش صورة ستوري محفوظة للمادة.");
    const result = await publishStories(admin, job, brandCfg, token, { imageUrl, carouselUrls: [], videoUrl: null }, true);
    const fbId = result.story_facebook_id || job.story_facebook_id;
    const igId = result.story_instagram_id || job.story_instagram_id;
    const requested = Number(!!job.publish_facebook) + Number(!!job.publish_instagram);
    const succeeded = Number(!!(job.publish_facebook && fbId)) + Number(!!(job.publish_instagram && igId));
    const status = succeeded === 0 ? "failed" : succeeded < requested ? "partial" : "published";
    const publishedAt = job.published_at || new Date().toISOString();
    const saved = await admin.from("meta_publish_jobs").update({ status,
      error_code: result.story_error ? "STORY_PUBLISH_ERROR" : null,
      error_message: result.story_error || null,
      ...(succeeded ? { published_at: publishedAt } : {})
    }).eq("id", job.id);
    if (saved.error) throw saved.error;
    if (succeeded) {
      const updated = await admin.from("content_items").update({ stage: "published", published_at: publishedAt }).eq("id", job.content_id);
      if (updated.error) throw updated.error;
    }
    return;
  }

  if (job.publish_facebook) {
    requestedCount++;
    if (!brandCfg.facebook_page_id) {
      errors.push("فيسبوك: facebook_page_id مش متظبط للبراند ده");
    } else if (job.facebook_post_id) {
      successCount++; // اتنشر في تشغيلة سابقة (الريل كان لسه بيتعالج على انستجرام)
    } else {
      const prior = await findExistingFacebook(brandCfg.facebook_page_id, token, message, !!videoUrl, jobSinceMs(job));
      if (prior.found) {
        patch.facebook_post_id = prior.id; patch.facebook_permalink = prior.permalink; successCount++;
        await saveNow(admin, job.id, { facebook_post_id: prior.id, facebook_permalink: prior.permalink });
        console.log(JSON.stringify({ event: "duplicate_prevented", platform: "facebook", job: job.id }));
      } else if (prior.unknown && prior.rateLimited) {
        rateLimited = true;
        errors.push("فيسبوك: الصفحة عليها طلبات كتير ومقدرناش نتأكد إن المنشور مش موجود — مانشرناش ولسه هنحاول تاني.");
      } else if (prior.unknown && (job.attempt_count || 0) > 1) {
        errors.push("فيسبوك: مقدرناش نتأكد إن المنشور ما اتنشرش في المحاولة اللي فاتت — مانشرناش تاني عشان ميتكررش. راجع الصفحة.");
      } else {
      const r = videoUrl
        ? await publishFacebookVideo(brandCfg.facebook_page_id, token, videoUrl, message)
        : carouselUrls.length
        ? await publishFacebookCarousel(brandCfg.facebook_page_id, token, carouselUrls, message)
        : imageUrl
        ? await publishFacebookPhoto(brandCfg.facebook_page_id, token, imageUrl, message)
        : await publishFacebookTextOnly(brandCfg.facebook_page_id, token, message);
      if (r.ok) {
        patch.facebook_post_id = r.postId; patch.facebook_permalink = r.permalink; successCount++;
        await saveNow(admin, job.id, { facebook_post_id: r.postId, facebook_permalink: r.permalink });
        if (videoUrl && coverUrl) facebookCoverError = await setFacebookVideoCover(r.postId as string, token, coverUrl);
      } else {
        if (isMetaRateLimit(r.error)) rateLimited = true;
        errors.push("فيسبوك: " + r.error);
      }
      }
    }
  }

  if (job.publish_instagram) {
    requestedCount++;
    if (!brandCfg.instagram_business_account_id) {
      errors.push("انستجرام: instagram_business_account_id مش متظبط للبراند ده");
    } else if (job.instagram_media_id) {
      successCount++; // اتنشر في تشغيلة سابقة (إعادة محاولة بسبب فيسبوك أو ستوري)
    } else if (!imageUrl && !carouselUrls.length && !videoUrl) {
      errors.push("انستجرام: لازم صورة أو فيديو — مفيش ملف تصميم متاح.");
    } else if ((igPrior = await findExistingInstagram(brandCfg.instagram_business_account_id, token, message, jobSinceMs(job))).found) {
      patch.instagram_media_id = igPrior.id; patch.instagram_permalink = igPrior.permalink; successCount++;
      await saveNow(admin, job.id, { instagram_media_id: igPrior.id, instagram_permalink: igPrior.permalink });
      console.log(JSON.stringify({ event: "duplicate_prevented", platform: "instagram", job: job.id }));
    } else if (igPrior.unknown && igPrior.rateLimited) {
      rateLimited = true;
      errors.push("انستجرام: الحساب عليه طلبات كتير ومقدرناش نتأكد إن المنشور مش موجود — مانشرناش ولسه هنحاول تاني.");
    } else if (igPrior.unknown && (job.attempt_count || 0) > 1) {
      errors.push("انستجرام: مقدرناش نتأكد إن المنشور ما اتنشرش في المحاولة اللي فاتت — مانشرناش تاني عشان ميتكررش. راجع الحساب.");
    } else if (videoUrl) {
      // «تجارب الريلز»: the first Instagram reel of a trial day per page goes out as a trial (claim_reel_trial decides, once per job).
      const igUser = brandCfg.instagram_business_account_id;
      const trial = job.instagram_container_id ? (await reelTrialStatus(admin, job.id)) === "claimed" : await claimReelTrial(admin, job.id);
      let r = await publishInstagramReel(igUser, token, videoUrl, message, job.instagram_container_id || null, coverUrl, trial) as any;
      if (trial && r.createFailed && !isMetaRateLimit(r.error)) {
        // Instagram refused the trial (account not eligible, feature not open…): the reel still goes out, normally, right now.
        const why = String(r.error || "").slice(0, 400);
        await markReelTrial(admin, job.id, { status: "unsupported", trial_error: why });
        r = await publishInstagramReel(igUser, token, videoUrl, message, null, coverUrl, false) as any;
        // refused the normal way too → it was not the trial: keep the claim so the retry tries the trial again
        if (r.createFailed) await markReelTrial(admin, job.id, { status: "claimed", trial_error: null }, "unsupported");
        else console.log(JSON.stringify({ event: "reel_trial_unsupported", job: job.id, brand: job.brand, error: why }));
      }
      if (r.ok) {
        patch.instagram_container_id = r.containerId; patch.instagram_media_id = r.mediaId; patch.instagram_permalink = r.permalink; successCount++;
        await saveNow(admin, job.id, { instagram_container_id: r.containerId, instagram_media_id: r.mediaId, instagram_permalink: r.permalink });
      } else if (r.pending) {
        patch.instagram_container_id = r.containerId; igPending = true;
      } else {
        if (r.containerId) patch.instagram_container_id = r.containerId;
        if (isMetaRateLimit(r.error)) rateLimited = true;
        errors.push("انستجرام: " + r.error);
      }
    } else {
      const r = carouselUrls.length
        ? await publishInstagramCarousel(brandCfg.instagram_business_account_id, token, carouselUrls, message)
        : await publishInstagramSingleImage(brandCfg.instagram_business_account_id, token, imageUrl as string, message);
      if (r.ok) {
        patch.instagram_container_id = r.containerId; patch.instagram_media_id = r.mediaId; patch.instagram_permalink = r.permalink; successCount++;
        await saveNow(admin, job.id, { instagram_container_id: r.containerId, instagram_media_id: r.mediaId, instagram_permalink: r.permalink });
      } else {
        if (r.containerId) patch.instagram_container_id = r.containerId;
        if (isMetaRateLimit(r.error)) rateLimited = true;
        errors.push("انستجرام: " + r.error);
      }
    }
  }

  if (igPending && errors.length === 0 && job.attempt_count < 10) {
    // الريل لسه بيتعالج: نرجّع الـjob pending بعد دقيقة، ونحتفظ باللي اتنشر.
    patch.status = "pending";
    patch.scheduled_at = new Date(Date.now() + 60_000).toISOString();
    await admin.from("meta_publish_jobs").update(patch).eq("id", job.id);
    return;
  }
  if (rateLimited && (job.attempt_count || 0) < RATE_LIMIT_MAX_ATTEMPTS) {
    // Meta said «too many calls»: back to the queue for when the page is open again; what went out stays saved (saveNow above).
    const until = await lockPage(admin, job.brand, lastRegainMin || RATE_LIMIT_DEFAULT_MIN, errors.join(" | "));
    const at = until + 2 * 60_000;
    patch.status = "pending";
    patch.scheduled_at = new Date(at).toISOString();
    patch.error_code = RATE_LIMIT_CODE;
    patch.error_message = rateLimitMessage(at, job.attempt_count || 1);
    await admin.from("meta_publish_jobs").update(patch).eq("id", job.id);
    console.log(JSON.stringify({ event: "rate_limited_requeue", job: job.id, brand: job.brand, at: patch.scheduled_at, regain_min: lastRegainMin }));
    return;
  }
  if (igPending) errors.push("انستجرام: الريل ماخلصش معالجة بعد أكتر من محاولة");
  patch.status = successCount === 0 ? "failed" : (successCount < requestedCount ? "partial" : "published");
  if (errors.length) { patch.error_code = "PUBLISH_ERROR"; patch.error_message = errors.join(" | "); }
  else if (facebookCoverError) { patch.error_code = FB_COVER_CODE; patch.error_message = ("الفيديو اتنشر، بس فيسبوك مارضيش ياخد الغلاف. حطه بإيدك من تعديل الفيديو على الصفحة: " + facebookCoverError).slice(0, 500); }
  else { patch.error_code = null; patch.error_message = null; }
  if ((patch.status === "published" || patch.status === "partial") && !job.published_at) patch.published_at = new Date().toISOString();

  await admin.from("meta_publish_jobs").update(patch).eq("id", job.id);
  await settleReelTrial(admin, job, patch);

  if (patch.status === "published" || patch.status === "partial") {
    // بند ١ من المراجعة المعمارية (٢٠٢٦-٠٩-٠٨): مبنكتبش فوق رابط منشور
    // يدوي كان متسجّل قبل كده لمنصة تانية (زي تيكتوك/يوتيوب) — كل رابط
    // منصة بيتسجّل في published_urls[platform] من غير ما يمسح أي رابط
    // تاني، و published_url (القديم، للتوافق الخلفي) بيتحدّث بس لو فاضي.
    const mergedUrls: Record<string, string> = { ...(content.published_urls || {}) };
    if (patch.facebook_permalink) mergedUrls.facebook = patch.facebook_permalink as string;
    if (patch.instagram_permalink) mergedUrls.instagram = patch.instagram_permalink as string;
    const fallbackUrl = (patch.facebook_permalink as string) || (patch.instagram_permalink as string) || null;
    await admin.from("content_items").update({
      stage: "published",
      published_at: job.published_at || new Date().toISOString(),
      published_url: content.published_url || fallbackUrl,
      published_urls: mergedUrls
    }).eq("id", job.content_id);

    // ستوري تلقائي من نفس المنشور — فشلها ما بيأثرش على حالة النشر (بتتعاد من cron).
    if (job.publish_story !== false) {
      try {
        await publishStories(admin, job, brandCfg, token, { imageUrl, carouselUrls, videoUrl });
      } catch (e) {
        await admin.from("meta_publish_jobs").update({ story_error: String(e instanceof Error ? e.message : e).slice(0, 400), story_attempts: (job.story_attempts || 0) + 1 }).eq("id", job.id);
      }
    }
  }
}

// ---------- ستوري (٩:١٦) على فيسبوك وانستجرام ----------
// الصورة (2026-11-09، معتمد من محمد): خلفية بلور ناعم من نفس التصميم متلوّنة بألوان هوية الصفحة
// + التصميم في النص بحواف مدوّرة وظل + خط لون مميز تحته. الريل: نفس الفيديو (٩:١٦ أصلاً).
async function composeStoryImage(admin: ReturnType<typeof createClient>, jobId: string, srcUrl: string, brand: string | null): Promise<string> {
  const bytes = await withTimeLimit(ASSET_COPY_LIMIT_MS, "تصميم الستوري", async (signal) => {
    const res = await fetch(srcUrl, { signal });
    if (!res.ok) throw new Error("تعذّر قراءة التصميم لعمل الستوري (HTTP " + res.status + ")");
    return new Uint8Array(await res.arrayBuffer());
  });
  const src = await Image.decode(bytes);
  const out = composeStoryBitmap(Image, src, brand);
  const jpg = await out.encodeJPEG(88);
  const path = `${jobId}-story.jpg`;
  return await storePublishAsset(admin, path, jpg, "image/jpeg");
}

async function publishInstagramStory(igUserId: string, token: string, media: { imageUrl?: string; videoUrl?: string }) {
  const c = await graphPost(`${igUserId}/media`, { media_type: "STORIES", ...(media.videoUrl ? { video_url: media.videoUrl } : { image_url: media.imageUrl as string }), access_token: token });
  if (!c.ok) return { ok: false, error: c.data.error?.message || "فشل إنشاء ستوري انستجرام" };
  const status = await waitInstagramContainers([c.data.id], token, media.videoUrl ? 60 : 24);
  if (status) return { ok: false, error: "ستوري انستجرام ماخلصتش معالجة (status: " + status + ")" };
  const pub = await graphPost(`${igUserId}/media_publish`, { creation_id: c.data.id, access_token: token });
  if (!pub.ok) return { ok: false, unconfirmed: pub.timedOut, error: pub.data.error?.message || "فشل نشر ستوري انستجرام" };
  return { ok: true, id: pub.data.id as string };
}

async function publishFacebookPhotoStory(pageId: string, token: string, imageUrl: string) {
  const up = await graphPost(`${pageId}/photos`, { url: imageUrl, published: "false", access_token: token });
  if (!up.ok) return { ok: false, error: up.data.error?.message || "فشل رفع صورة ستوري فيسبوك" };
  const st = await graphPost(`${pageId}/photo_stories`, { photo_id: up.data.id, access_token: token });
  if (!st.ok) return { ok: false, unconfirmed: st.timedOut, error: st.data.error?.message || "فشل نشر ستوري فيسبوك" };
  return { ok: true, id: String(st.data.post_id || st.data.id || up.data.id) };
}

async function publishFacebookVideoStory(pageId: string, token: string, videoUrl: string) {
  const start = await graphPost(`${pageId}/video_stories`, { upload_phase: "start", access_token: token });
  if (!start.ok) return { ok: false, error: start.data.error?.message || "فشل بدء ستوري فيديو فيسبوك" };
  const up = await fetch(start.data.upload_url, { method: "POST", headers: { Authorization: "OAuth " + token, file_url: videoUrl } });
  const upJson = await up.json().catch(() => ({}));
  if (!up.ok || upJson.error) return { ok: false, error: upJson.error?.message || "فشل رفع فيديو الستوري لفيسبوك" };
  const fin = await graphPost(`${pageId}/video_stories`, { upload_phase: "finish", video_id: start.data.video_id, access_token: token });
  if (!fin.ok) return { ok: false, unconfirmed: fin.timedOut, error: fin.data.error?.message || "فشل إنهاء ستوري فيديو فيسبوك" };
  return { ok: true, id: String(fin.data.post_id || start.data.video_id) };
}

async function publishStories(admin: ReturnType<typeof createClient>, job: any, cfg: BrandConfig, token: string, m: { imageUrl: string | null; carouselUrls: string[]; videoUrl: string | null }, nativeImage = false): Promise<Record<string, any>> {
  const needFb = job.publish_facebook && !job.story_facebook_id && !!cfg.facebook_page_id;
  const needIg = job.publish_instagram && !job.story_instagram_id && !!cfg.instagram_business_account_id;
  if (!needFb && !needIg && (!job.publish_facebook || cfg.facebook_page_id) && (!job.publish_instagram || cfg.instagram_business_account_id)) return {};
  const patch: Record<string, unknown> = { story_attempts: (job.story_attempts || 0) + 1 };
  const errs: string[] = [];
  if(job.publish_facebook && !cfg.facebook_page_id) errs.push("فيسبوك: حساب الصفحة غير متصل");
  if(job.publish_instagram && !cfg.instagram_business_account_id) errs.push("انستجرام: حساب الصفحة غير متصل");
  const video = m.videoUrl || null;
  const still = m.imageUrl || m.carouselUrls[0] || null;
  let storyImage: string | null = null;
  if (!video) {
    if (!still) throw new Error("مفيش تصميم نعمل منه ستوري");
    storyImage = nativeImage ? still : await composeStoryImage(admin, job.id, still, job.brand || null);
  }
  if (needIg) {
    await saveNow(admin, job.id, { story_instagram_id: STORY_UNCONFIRMED });
    const r = await publishInstagramStory(cfg.instagram_business_account_id as string, token, video ? { videoUrl: video } : { imageUrl: storyImage as string });
    if (r.ok) { patch.story_instagram_id = r.id; const saved = await admin.from("meta_publish_jobs").update({ story_instagram_id: r.id }).eq("id", job.id); if(saved.error) throw saved.error; } else { errs.push("انستجرام: " + r.error); patch.story_instagram_id = r.unconfirmed ? STORY_UNCONFIRMED : null; }
  }
  if (needFb) {
    await saveNow(admin, job.id, { story_facebook_id: STORY_UNCONFIRMED });
    const r = video ? await publishFacebookVideoStory(cfg.facebook_page_id as string, token, video) : await publishFacebookPhotoStory(cfg.facebook_page_id as string, token, storyImage as string);
    if (r.ok) { patch.story_facebook_id = r.id; const saved = await admin.from("meta_publish_jobs").update({ story_facebook_id: r.id }).eq("id", job.id); if(saved.error) throw saved.error; } else { errs.push("فيسبوك: " + r.error); patch.story_facebook_id = r.unconfirmed ? STORY_UNCONFIRMED : null; }
  }
  patch.story_error = errs.length ? errs.join(" | ").slice(0, 500) : null;
  if (!errs.length) patch.story_published_at = new Date().toISOString();
  const saved = await admin.from("meta_publish_jobs").update(patch).eq("id", job.id);
  if(saved.error) throw saved.error;
  return patch;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ ok: false, error: "POST only" }, 405);
  if (!CRON_SECRET || req.headers.get("X-Cron-Secret") !== CRON_SECRET) {
    return json({ ok: false, error: "unauthorized" }, 401);
  }
  if (!SERVICE_ROLE_KEY) return json({ ok: false, error: "MISCONFIGURED: no service role key" }, 500);

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  // One job is claimed at a time: a run that is cut in the middle (CPU/memory limit) leaves the jobs behind it waiting, instead of
  // using up their tries too (2027-01-01: a post failed for good while the reel claimed together with it was being copied).
  let processed = 0;
  for (; processed < 5; processed++) {
    const claimed = await admin.rpc("claim_due_meta_publish_jobs", { p_limit: 1 });
    if (claimed.error) return json({ ok: false, error: claimed.error.message, processed }, 500);
    const job = (claimed.data || [])[0];
    if (!job) break;
    try { await processJob(admin, job); }
    catch (e) {
      await admin.from("meta_publish_jobs").update({
        status: "failed", error_code: "UNEXPECTED_ERROR",
        error_message: e instanceof Error ? e.message : String(e)
      }).eq("id", job.id);
    }
  }
  return json({ ok: true, processed });
});
