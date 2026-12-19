import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { decideReply, clinicInfo, withContact } from "./ai.ts";
import { syncMessages, syncStoredInstagramReplies, syncOneConversation, sendManualMessage, suggestMessage, agentOwnsOf } from "./messages.ts";
import { instantAllowed } from "../_shared/instant-messenger.ts";
import { agentOn, messagesAutopilot, agentCommentDecision } from "./agent.mjs";
import { cleanText, saveCommentRows, releaseStuckSending, sendApprovedComments } from "./comment-store.ts";
import { readFbThreads } from "./fb-comments.ts";
import { gget, gpost, type GraphResult } from "./graph.ts";
import { createRunLog } from "./run-log.ts";
import { mapPool, isPermanentGraphError } from "./pool.ts";
import { cooldownUntil, setCooldown, isMetaRateLimit, SOFT_USAGE_PCT } from "../_shared/meta-rate-limit.ts";
import { isWhatsApp, queueText, queueTemplate, queueReturn, listTemplates, outboxStatus, submitTemplate, listTemplateRequests } from "./whatsapp.ts";

// Meta Comments & Messages — inbox + autopilot replies.
//
// Cron (X-Cron-Secret, every 2 minutes): pulls Facebook/Instagram comments (social_comments) and private
// messages (social_messages, messages.ts). With autopilot on (social_settings.autopilot, the owner's
// choice) waiting comments/messages are answered directly: AI reply for general questions, the owner's
// fixed templates for sensitive medical / emergency / complaint (which also raise a red dashboard alert).
// Every reply ends with the booking contact block. Staff may call it to sync, suggest or send — including a manual
// Messenger / Instagram Direct reply inside Meta's 24h window (action send_message, logged with sent_by).
// WhatsApp (send_message / send_template / return_to_bot / list_templates / outbox_status) is queued for the swnw-agent (whatsapp.ts).
// Page tokens stay in Edge Function secrets; nothing token-related is logged or returned.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const CRON_SECRET = Deno.env.get("META_PUBLISH_CRON_SECRET");
const MAX_POST_AGE_DAYS = 30;
// Wall-clock ceiling of one run. 2026-12-16: a run was killed at ~29 s (WORKER_LIMIT 546) with the old 90 s ceiling — the worker's real limit is
// lower than the old budget, so the budget is now 25 s and a run is split in two halves (see runMode below).
const RUN_BUDGET_MS = Number(Deno.env.get("META_COMMENTS_BUDGET_MS")) || 25000;
// One run re-reads at most this many posts per brand (oldest-read first): after a Meta pause every post is «stale» at once, and reading
// them all in one run (2026-12-12: 85 posts) is what made the worker run out (546 WORKER_LIMIT). The rest follow on the next runs.
const MAX_READS_PER_RUN = Number(Deno.env.get("META_COMMENTS_MAX_READS")) || 6;
// Graph requests one brand may make in one run. 2026-12-16: runs died at ~3.6 s with the budget nowhere near used — each HTTPS request (TLS + JSON)
// costs CPU and the edge worker has a small CPU allowance; a post with 20 comments needs 1 + 20 requests (one per comment with replies).
// A post is started only while the brand is under this number, so a post is always read completely (never half-read and stamped as read).
const MAX_GRAPH_CALLS_PER_BRAND = Number(Deno.env.get("META_COMMENTS_MAX_CALLS")) || 40;
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS"
};

function serviceKey(): string | null {
  const raw = Deno.env.get("SUPABASE_SECRET_KEYS");
  if (raw) { try { const p = JSON.parse(raw); if (typeof p?.default === "string" && p.default) return p.default; } catch { /* legacy */ } }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || null;
}
function pageToken(brand: string): string | null {
  if (brand === "sono") return Deno.env.get("META_PAGE_TOKEN_SONO") || null;
  if (brand === "dr_dina") return Deno.env.get("META_PAGE_TOKEN_DR_DINA") || null;
  return null;
}
function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
}
type Row = Record<string, unknown>;

// Graph reads for one brand in one run: after Meta's first rate-limit answer no further call goes to that page in this run, and the
// pause is recorded for every sync (and the publisher) to see. Usage at/above SOFT_USAGE_PCT records a short soft pause for the
// background syncs (publishing is not held by it).
function pageGet(db: any, brand: string) {
  let stopped = false, softNoted = false, calls = 0;
  const fn = async (path: string, params: Record<string, string>): Promise<GraphResult> => {
    if (stopped) return { ok: false, data: {}, error: "skipped: Meta asked to slow down on this page" };
    calls++;
    const r = await gget(path, params);
    if (!r.ok && isMetaRateLimit(r.error)) {
      stopped = true;
      await setCooldown(db, brand, { hard: true, minutes: r.usage?.regainMin, reason: String(r.error), source: "meta-comments" });
    } else if (!softNoted && (r.usage?.pct || 0) >= SOFT_USAGE_PCT) {
      softNoted = true;
      await setCooldown(db, brand, { hard: false, reason: `page usage ${r.usage?.pct}%`, source: "meta-comments" });
    }
    return r;
  };
  return Object.assign(fn, { calls: () => calls });
}

async function syncBrand(db: any, brand: string, cfg: any, jobs: any[], report: any, deadline = Infinity) {
  const token = pageToken(brand);
  if (!token) { report.errors.push(`${brand}: no page token`); return; }
  // 2026-12-12: Meta locked Dr. Dina's page («too many calls») and this sync kept re-reading ~85 posts every 5 minutes, which all
  // failed and stayed «unread», so the lock kept going. Now: a page Meta asked us to leave alone is skipped until the pause ends,
  // and the first rate-limit answer in a run stops all further calls to that page in this run (pageGet) and records the pause.
  const pausedUntil = await cooldownUntil(db, brand);
  if (pausedUntil) { report.errors.push(`${brand}: paused until ${new Date(pausedUntil).toISOString()} (Meta asked to slow down)`); return; }
  const gget = pageGet(db, brand);
  let igUsername: string | null = null;
  if (cfg?.instagram_business_account_id) {
    const me = await gget(cfg.instagram_business_account_id, { fields: "username", access_token: token });
    igUsername = me.ok ? me.data.username : null;
  }
  await RUN_LOG?.step(`ig-username`);
  // Watch every post of the last 60 days on the page/Instagram (not only dashboard posts), but only
  // re-read comments of a post when its comment count changed — keeps Graph calls low every 2 minutes.
  const since = Math.floor((Date.now() - 60 * 864e5) / 1000).toString();
  const counts = new Map<string, number>();
  const byFb = new Map(jobs.filter((j) => j.facebook_post_id).map((j) => [j.facebook_post_id, j]));
  const byIg = new Map(jobs.filter((j) => j.instagram_media_id).map((j) => [j.instagram_media_id, j]));
  let fbListOk = !cfg?.facebook_page_id, igListOk = !cfg?.instagram_business_account_id;
  if (cfg?.facebook_page_id) {
    const r = await gget(`${cfg.facebook_page_id}/published_posts`, { fields: "id,comments.summary(true).limit(0)", since, limit: "60", access_token: token });
    if (!r.ok) report.errors.push(`${brand} page posts: ${r.error}`);
    else fbListOk = true;
    if (r.ok) for (const p of r.data.data || []) {
      counts.set(p.id, p.comments?.summary?.total_count ?? -1);
      if (!byFb.has(p.id)) byFb.set(p.id, { id: null, content_id: null, facebook_post_id: p.id });
    }
  }
  await RUN_LOG?.step(`fb-posts ${counts.size}`);
  if (cfg?.instagram_business_account_id) {
    const r = await gget(`${cfg.instagram_business_account_id}/media`, { fields: "id,permalink,timestamp,comments_count", limit: "40", access_token: token });
    if (!r.ok) report.errors.push(`${brand} instagram media: ${r.error}`);
    else igListOk = true;
    if (r.ok) for (const m of r.data.data || []) {
      if (m.timestamp && Date.parse(m.timestamp) < Number(since) * 1000) continue;
      counts.set(m.id, m.comments_count ?? -1);
      const known = byIg.get(m.id);
      if (known) known.instagram_permalink = known.instagram_permalink || m.permalink || null;
      else byIg.set(m.id, { id: null, content_id: null, instagram_media_id: m.id, instagram_permalink: m.permalink || null });
    }
  }
  await RUN_LOG?.step(`ig-media ${counts.size}`);
  const { data: watched } = await db.from("social_comment_watch").select("post_ref,last_count,checked_at").eq("brand", brand);
  const watch = new Map((watched || []).map((w: any) => [w.post_ref, w]));
  await RUN_LOG?.step(`watch ${watch.size}`);
  const PERMANENT = -2; // watch marker: the post cannot be read (deleted / no access); skipped for 6 hours, then tried again
  const stale = (ref: string) => {
    const w: any = watch.get(ref), c = counts.get(ref);
    if (!w) return true;
    const age = Date.now() - Date.parse(w.checked_at);
    if (w.last_count === PERMANENT) return age > 6 * 3600e3;
    // Count unknown (post older than the page list, or no count from Meta): re-read every 2 hours, not every run (2026-12-12:
    // these alone were dozens of calls every 5 minutes).
    if (c === undefined || c < 0) return age > 2 * 3600e3;
    if (w.last_count !== c) return true;
    return age > 6 * 3600e3; // safety re-read every 6 hours
  };
  const watchRows: Row[] = [];
  // The page/account list failed (Meta error, timeout): re-read nothing of that platform this run; next run tries again.
  jobs = [
    ...[...byFb.values()].filter((j) => fbListOk && stale(j.facebook_post_id)).map((j) => ({ ...j, instagram_media_id: null })),
    ...[...byIg.values()].filter((j) => igListOk && stale(j.instagram_media_id)).map((j) => ({ ...j, facebook_post_id: null }))
  ];
  // Oldest-read first (never-read posts first), then only MAX_READS_PER_RUN of them; the others are not stamped and come next run.
  const readAt = (j: any) => { const w: any = watch.get(j.facebook_post_id || j.instagram_media_id); return w ? Date.parse(w.checked_at) || 0 : 0; };
  jobs = jobs.slice().sort((a, b) => readAt(a) - readAt(b));
  if (jobs.length > MAX_READS_PER_RUN) { report.deferred = (report.deferred || 0) + jobs.length - MAX_READS_PER_RUN; jobs = jobs.slice(0, MAX_READS_PER_RUN); }
  for (const j of jobs) {
    const ref = j.facebook_post_id || j.instagram_media_id;
    watchRows.push({ post_ref: ref, platform: j.facebook_post_id ? "facebook" : "instagram", brand, last_count: counts.get(ref) ?? null, checked_at: new Date().toISOString() });
  }
  report.checked = (report.checked || 0) + jobs.length;
  await RUN_LOG?.step(`jobs ${jobs.length}`);
  const rows: Row[] = [];
  const failed = new Set<string>();
  const pageReplied = new Set<string>();
  // Posts are read with up to 5 requests in flight (one after another a brand took ~50 s and the run was cut off).
  // A post that fails for a permanent reason (deleted, no access) is still marked as read so it is not retried every run.
  const permanent = new Set<string>();
  const results = await mapPool(jobs, 5, async (job) => {
    const out = { rows: [] as Row[], replied: [] as string[], failedRef: null as string | null, permanentRef: null as string | null };
    // Out of time: do not start another post (it is not stamped as read, so the next run takes it first).
    if (Date.now() > deadline) { out.failedRef = job.facebook_post_id || job.instagram_media_id; report.deadline = true; return out; }
    // Request budget of this brand for this run reached: leave the whole post (not stamped, first in line next run).
    if (gget.calls() >= MAX_GRAPH_CALLS_PER_BRAND) { out.failedRef = job.facebook_post_id || job.instagram_media_id; report.call_budget = true; return out; }
    if (job.facebook_post_id) {
      const t = await readFbThreads(gget, job.facebook_post_id, token, report.errors, brand);
      if (!t.ok) { if (t.permanent) out.permanentRef = job.facebook_post_id; else out.failedRef = job.facebook_post_id; }
      else for (const { comment: c, replies } of t.threads) {
        const isPage = c.from?.id === cfg?.facebook_page_id;
        out.rows.push(fbRow(brand, job, c, null, isPage));
        for (const s of replies) {
          const sIsPage = s.from?.id === cfg?.facebook_page_id;
          if (sIsPage) out.replied.push(`facebook:${c.id}`);
          out.rows.push(fbRow(brand, job, s, c.id, sIsPage));
        }
      }
    }
    if (job.instagram_media_id) {
      const r = await gget(`${job.instagram_media_id}/comments`, {
        fields: "id,text,username,timestamp,replies{id,text,username,timestamp}", limit: "50", access_token: token
      });
      if (!r.ok) { report.errors.push(`${brand} instagram: ${r.error}`); if (isPermanentGraphError(r.error)) out.permanentRef = job.instagram_media_id; else out.failedRef = job.instagram_media_id; }
      else for (const c of r.data.data || []) {
        const isPage = !!igUsername && c.username === igUsername;
        out.rows.push(igRow(brand, job, c, null, isPage));
        for (const s of c.replies?.data || []) {
          const sIsPage = !!igUsername && s.username === igUsername;
          if (sIsPage) out.replied.push(`instagram:${c.id}`);
          out.rows.push(igRow(brand, job, s, c.id, sIsPage));
        }
      }
    }
    return out;
  });
  for (const r of results) {
    rows.push(...r.rows);
    for (const id of r.replied) pageReplied.add(id);
    if (r.failedRef) failed.add(r.failedRef);
    if (r.permanentRef) permanent.add(r.permanentRef);
  }
  await RUN_LOG?.step(`threads-read rows ${rows.length}`);
  if (rows.length) {
    // New comments only; existing rows keep their drafts/status.
    const sv = await saveCommentRows(db, rows, report, brand);
    report.seen += sv.saved;
    for (const ref of sv.failedRefs) failed.add(ref); // posts with an unsaved row are not marked as read: retried next run
    await RUN_LOG?.step(`saved ${sv.saved}/${rows.length}`);
    // Rows saved before links were collected: fill comment/author links once.
    const ids = rows.map((r) => r.id as string);
    const missing: any[] = [];
    for (let i = 0; i < ids.length; i += 80) {
      const { data } = await db.from("social_comments").select("id").in("id", ids.slice(i, i + 80)).is("comment_url", null);
      missing.push(...(data || []));
    }
    const byId = new Map(rows.map((r) => [r.id as string, r]));
    for (const m of missing) {
      const r = byId.get(m.id);
      if (r?.comment_url) await db.from("social_comments").update({ comment_url: r.comment_url, author_url: r.author_url }).eq("id", m.id);
    }
  }
  await RUN_LOG?.step(`links-filled`);
  const okWatch = watchRows.filter((w) => !failed.has(w.post_ref as string));
  for (const w of okWatch) if (permanent.has(w.post_ref as string)) w.last_count = PERMANENT;
  if (okWatch.length) await db.from("social_comment_watch").upsert(okWatch, { onConflict: "post_ref" });
  // Answered directly on Facebook/Instagram → no longer waiting in the dashboard.
  // In chunks: a single request with hundreds of ids is too long and fails silently.
  const answered = [...pageReplied];
  for (let i = 0; i < answered.length; i += 80) {
    await db.from("social_comments").update({ status: "replied", updated_at: new Date().toISOString() })
      .in("id", answered.slice(i, i + 80)).in("status", ["new", "drafted"]);
  }
  report.graph_calls = (report.graph_calls || 0) + gget.calls();
}
function fbRow(brand: string, job: any, c: any, parent: string | null, isPage: boolean): Row {
  return {
    id: `facebook:${c.id}`, platform: "facebook", platform_comment_id: c.id, brand, content_id: job.content_id, job_id: job.id,
    post_ref: job.facebook_post_id, parent_comment_id: parent, author_name: c.from?.name ? cleanText(c.from.name) : null, author_is_page: isPage,
    message: cleanText(c.message), commented_at: c.created_time || null, status: isPage ? "replied" : "new",
    comment_url: c.permalink_url || null, author_url: null
  };
}
function igRow(brand: string, job: any, c: any, parent: string | null, isPage: boolean): Row {
  return {
    id: `instagram:${c.id}`, platform: "instagram", platform_comment_id: c.id, brand, content_id: job.content_id, job_id: job.id,
    post_ref: job.instagram_media_id, parent_comment_id: parent, author_name: c.username ? cleanText(c.username) : null, author_is_page: isPage,
    message: cleanText(c.text), commented_at: c.timestamp || null, status: isPage ? "replied" : "new",
    comment_url: job.instagram_permalink || null, author_url: c.username ? `https://www.instagram.com/${c.username}/` : null
  };
}

// ---- Approved replies library: auto-answer comments that closely match an approved example ----
const SENSITIVE = /(شكو|زعلان|سيء|سيئ|وحش|نصب|حرام عليكم|إهمال|اهمال|غلط طبي|خطأ طبي|بلاغ|محامي|نزيف|إغماء|اغماء|تشنج|جلط|طوارئ|ضيق نفس|ألم شديد|الم شديد|انتحار|بموت)/;
export function normalizeAr(text: string): string {
  return String(text || "").toLowerCase()
    .replace(/[\u064B-\u0652\u0640]/g, "")           // tashkeel + tatweel
    .replace(/[إأآٱ]/g, "ا").replace(/ى/g, "ي").replace(/ة/g, "ه").replace(/ؤ/g, "و").replace(/ئ/g, "ي")
    .replace(/[^\p{L}\p{N}\s]/gu, " ")                 // punctuation + emoji
    .replace(/(.)\1{2,}/g, "$1")                        // stretched letters (كتيييير → كتير)
    .replace(/\s+/g, " ").trim();
}
// Filler words that never decide meaning.
const STOP = new Set(["يا","جماعه","لو","سمحت","سمحتي","فضلك","حضرتك","ممكن","اعرف","من","هو","هي","انا","بس","طيب","لوسمحت","استفسار","مساء","صباح","الخير","النور","السلام","عليكم","ورحمه","الله","وبركاته"]);
export function similarity(a: string, b: string): number {
  const na = normalizeAr(a), nb = normalizeAr(b);
  if (!na || !nb) return 0;
  if (na === nb) return 1;
  const keep = (t: string) => !STOP.has(t);
  const ta = new Set(na.split(" ").filter(keep)), tb = new Set(nb.split(" ").filter(keep));
  if (!ta.size || !tb.size) return 0;
  if ([...ta].join(" ") === [...tb].join(" ")) return 1;
  let common = 0; for (const t of ta) if (tb.has(t)) common++;
  if (common < 2) return 0;                             // one shared word is never enough
  return common / (ta.size + tb.size - common);         // Jaccard
}
const AUTO_THRESHOLD = 0.6;
async function autoReply(db: any, report: any) {
  const { data: templates } = await db.from("social_reply_templates").select("*").eq("active", true);
  const since = new Date(Date.now() - 7 * 864e5).toISOString();
  const { data: rows } = await db.from("social_comments").select("id,brand,message,commented_at")
    .eq("status", "new").eq("auto_checked", false).eq("author_is_page", false).gte("commented_at", since).limit(200);
  let n = 0;
  for (const c of rows || []) {
    if (++n % 10 === 0) await tick();
    const now = new Date().toISOString();
    if (SENSITIVE.test(c.message)) {
      await db.from("social_comments").update({ sensitive: true, auto_checked: true, updated_at: now }).eq("id", c.id);
      continue;
    }
    let best: any = null, bestScore = 0;
    for (const t of templates || []) {
      if (t.brand !== c.brand) continue;
      for (const ex of t.examples || []) {
        const s = similarity(c.message, ex);
        if (s > bestScore) { bestScore = s; best = t; }
      }
    }
    if (best && bestScore >= AUTO_THRESHOLD) {
      const upd = await db.from("social_comments").update({ final_reply: best.reply_text, status: "approved", auto_template_id: best.id, auto_checked: true, updated_at: now })
        .eq("id", c.id).eq("status", "new").select("id");
      if (upd.data?.length) {
        await db.from("social_reply_templates").update({ uses_count: (best.uses_count || 0) + 1, last_used_at: now }).eq("id", best.id);
        best.uses_count = (best.uses_count || 0) + 1;
        report.auto = (report.auto || 0) + 1;
      }
    } else {
      await db.from("social_comments").update({ auto_checked: true }).eq("id", c.id);
    }
  }
}

// ---- Replies: AI writer + fixed templates (ai.ts); autopilot answers without waiting for approval ----
async function postContext(db: any, c: any): Promise<string> {
  if (!c.content_id) return "";
  const { data: item } = await db.from("content_items").select("title,caption_text").eq("id", c.content_id).maybeSingle();
  return item ? `${item.title || ""}\n${String(item.caption_text || "").slice(0, 600)}` : "";
}
async function suggestReply(db: any, id: string): Promise<{ ok: boolean; text?: string; error?: string }> {
  const { data: c } = await db.from("social_comments").select("*").eq("id", id).maybeSingle();
  if (!c || c.author_is_page || ["replied", "sending", "approved"].includes(c.status)) return { ok: false, error: "التعليق غير متاح" };
  const d = await safeDecide({ brand: c.brand, channel: "comment", text: c.message, post: await postContext(db, c), clinicInfo: await clinicInfo() });
  if (!d.ok) return { ok: false, error: d.error };
  if (!d.reply) return { ok: false, error: "التعليق ده شكله سبام — مفيش رد مناسب" };
  await db.from("social_comments").update({
    suggested_reply: d.reply, category: d.category, status: c.status === "new" || c.status === "failed" ? "drafted" : c.status, updated_at: new Date().toISOString()
  }).eq("id", id).in("status", ["new", "drafted", "failed"]);
  return { ok: true, text: d.reply };
}
// Hub alert (dashboard notification to super admins) at most once every 2 hours, so a failing AI call can't stay silent.
async function raiseAiAlert(db: any, text: string) {
  try {
    const { data } = await db.from("social_settings").select("value").eq("key", "ai_alert").maybeSingle();
    const last = Date.parse(data?.value?.at || "") || 0;
    if (Date.now() - last < 2 * 3600e3) return;
    await db.rpc("messenger_flow_notify", { p_message: text, p_role: "super_admin" });
    await db.from("social_settings").upsert({ key: "ai_alert", value: { at: new Date().toISOString(), text }, updated_at: new Date().toISOString() }, { onConflict: "key" });
  } catch { /* alerting must never break the run */ }
}
// Autopilot: answer waiting comments directly (owner's decision). Complaints/emergencies get the fixed
// templates and a red alert in the dashboard; spam is ignored.
async function autopilotComments(db: any, report: any, agent: any = {}, pausedBrands: Set<string> = new Set(), deadline = Infinity) {
  const since = new Date(Date.now() - 60 * 864e5).toISOString();
  let q = db.from("social_comments").select("*").in("status", ["new", "drafted"]).eq("author_is_page", false)
    .is("parent_comment_id", null).gte("commented_at", since)
    .or(`auto_checked.eq.true,commented_at.lt.${new Date(Date.now() - 7 * 864e5).toISOString()}`);
  if (pausedBrands.size) q = q.not("brand", "in", `(${[...pausedBrands].join(",")})`); // a paused page gets no new replies queued
  const { data } = await q.order("commented_at", { ascending: false }).limit(8);
  const info = await clinicInfo();
  let consecutive = 0, lastError = "";
  for (const c of data || []) {
    if (Date.now() > deadline) { report.deadline = true; break; } // never start another AI reply past the run deadline; it waits for the next «reply» run
    await tick();
    const d0 = await safeDecide({ brand: c.brand, channel: "comment", text: c.message, post: await postContext(db, c), clinicInfo: info });
    const d: any = agentOn(agent, c.brand) ? agentCommentDecision(d0) : d0; // page handed to the WhatsApp agent → «كلّمنا في الرسايل»
    const now = new Date().toISOString();
    if (!d.ok) {
      // One bad comment must not block the queue: record why, skip it, try the next. 3 failures in a row = real outage.
      report.errors.push(`autopilot ${c.id}: ${d.error}`);
      lastError = String(d.error || "decideReply failed");
      await db.from("social_comments").update({ last_error: lastError.slice(0, 300), updated_at: now }).eq("id", c.id).in("status", ["new", "drafted"]);
      if (++consecutive >= 3) { await raiseAiAlert(db, `الرد الآلي على التعليقات واقف: ${lastError}`.slice(0, 280)); break; }
      continue;
    }
    consecutive = 0;
    if (d.category === "spam" || !d.reply) {
      await db.from("social_comments").update({ status: "ignored", category: d.category, updated_at: now }).eq("id", c.id).in("status", ["new", "drafted"]);
      continue;
    }
    const alert = d.category === "complaint" || d.category === "emergency";
    await db.from("social_comments").update({ final_reply: d.reply, category: d.category, alert, sensitive: c.sensitive || alert, status: "approved", updated_at: now })
      .eq("id", c.id).in("status", ["new", "drafted"]);
    report.autopilot = (report.autopilot || 0) + 1;
  }
}
// INSTANT Messenger reply (2026-12-18): called by meta-messenger-webhook (X-Cron-Secret) when a customer writes. Same rules as the poll — scope guard, booking flow,
// 24h window, cooldown, agent hand-over — for ONE conversation (1 Graph call). Rollout switch: META_INSTANT_REPLIES / META_INSTANT_PSIDS (_shared/instant-messenger.ts).
// The poll stays the safety net; the claim (public.social_claim_message) stops the two paths from answering the same message twice. Nothing of the message is returned.
async function instantMessage(db: any, body: any) {
  const psid = String(body?.psid || "").replace(/\D/g, "").slice(0, 40), pageId = String(body?.page_id || "").replace(/\D/g, "").slice(0, 40);
  if (!instantAllowed(Deno.env.get("META_INSTANT_REPLIES"), Deno.env.get("META_INSTANT_PSIDS"), psid)) return { ok: true, skipped: "off_or_not_allowed" };
  if (!psid || !pageId) return { ok: false, error: "page_id and psid required" };
  const platform: "messenger" | "instagram" = body?.platform === "instagram" ? "instagram" : "messenger";   // Instagram events carry the Instagram account id in page_id
  const { data: cfgs } = await db.from("meta_brand_config").select("*").eq(platform === "instagram" ? "instagram_business_account_id" : "facebook_page_id", pageId).limit(1);
  const cfg = (cfgs || [])[0];
  if (!cfg) return { ok: true, skipped: "unknown_page" };
  const brand: string = cfg.brand, token = pageToken(brand);
  if (!token) return { ok: false, error: "no page token" };
  if (await cooldownUntil(db, brand)) return { ok: true, skipped: "cooldown" }; // Meta asked us to leave the page alone: the poll (also paused) takes it later
  const auto = await autopilotSettings(db), agent = await agentSettings(db).catch(() => agentOwnsOf(null));
  if (!messagesAutopilot(auto.messages, agent, brand)) return { ok: true, skipped: agentOn(agent, brand) ? "agent_owns" : "autopilot_off" };
  const report: any = { seen: 0, sent: 0, errors: [] as string[] };
  await syncOneConversation(db, brand, cfg, token, report, true, psid, platform);
  if (report.instantGraphError && isMetaRateLimit(report.instantGraphError)) await setCooldown(db, brand, { hard: true, reason: String(report.instantGraphError), source: "meta-comments-instant" });
  return { ok: true, brand, instant: report.instant || 0, replied: report.messagesReplied || 0, claimSkipped: report.claimSkipped || 0, errors: (report.errors || []).slice(0, 5).map((e: unknown) => String(e).slice(0, 120)) };
}
async function autopilotSettings(db: any): Promise<{ comments: boolean; messages: boolean }> {
  const { data } = await db.from("social_settings").select("value").eq("key", "autopilot").maybeSingle();
  return { comments: data?.value?.comments !== false, messages: data?.value?.messages !== false };
}
// Pages handed to the WhatsApp agent: social_settings 'agent_owns' = {"sono":bool,"dr_dina":bool} (20261209100000, «مين بيرد على
// الرسايل؟», GM / super admin only, logged). It replaces 'agent_messages' (#1252): the agent reads agent_owns through
// clinic_reception_agent_messages_flags() v2, so both sides follow ONE switch. Read defensively: missing / non-boolean = false
// (the dashboard keeps replying); the agent itself replies only when it is true.
async function agentSettings(db: any): Promise<Record<string, boolean>> {
  const { data } = await db.from("social_settings").select("value").eq("key", "agent_owns").maybeSingle();
  return agentOwnsOf(data?.value);
}
// New comments get a suggestion ready before anyone opens the tab (a few per run to keep cost low).
async function autoSuggest(db: any, report: any) {
  // Recent comments wait for the approved-replies check first; older unanswered ones are drafted too.
  const since = new Date(Date.now() - 60 * 864e5).toISOString();
  const { data } = await db.from("social_comments").select("id").eq("status", "new").eq("author_is_page", false)
    .is("parent_comment_id", null).is("suggested_reply", null).gte("commented_at", since)
    .or(`auto_checked.eq.true,commented_at.lt.${new Date(Date.now() - 7 * 864e5).toISOString()}`)
    .order("commented_at", { ascending: false }).limit(5);
  for (const c of data || []) {
    const r = await suggestReply(db, c.id);
    if (r.ok) report.suggested = (report.suggested || 0) + 1; else { report.errors.push(`suggest ${c.id}: ${r.error}`); break; }
  }
}

// One stage throwing must not skip the stages after it (a thrown error used to abort the whole run silently).
let RUN_LOG: ReturnType<typeof createRunLog> | null = null; // set per run in runSync (trace of the last run in social_settings)
async function stage(report: any, name: string, fn: () => Promise<unknown>) {
  if (RUN_LOG) return RUN_LOG.run(name, report, fn);
  try { await fn(); } catch (e) { report.errors.push(`${name} threw: ${String((e as any)?.message || e).slice(0, 200)}`); }
}
// decideReply wrapped so a thrown error (network, bad JSON) is a normal failure we can record.
async function safeDecide(input: Parameters<typeof decideReply>[0]) {
  try { return await decideReply(input); } catch (e) { return { ok: false as const, error: `decideReply threw: ${String((e as any)?.message || e).slice(0, 200)}` }; }
}
// A run does HALF of the work (2026-12-16, main chat: «autopilot in its own call», without touching cron): the cron body is {} every few minutes,
// so the function alternates by itself — «read» = approved replies + read comments of every page + auto-reply from templates;
// «reply» = approved replies + AI autopilot replies + send them + private messages. «all» = both (staff «sync» button, or body.mode = "all").
// A cron job that sends {"mode":"read"} / {"mode":"reply"} on its own schedule overrides the alternation (no code change needed later).
export type RunMode = "all" | "read" | "reply";
async function nextRunMode(db: any): Promise<RunMode> {
  try {
    const { data } = await db.from("social_settings").select("value").eq("key", "comments_run_mode").maybeSingle();
    const cur: RunMode = data?.value?.next === "reply" ? "reply" : "read";
    // flipped BEFORE the work, so a run that is killed does not make the next run repeat the same half forever
    await db.from("social_settings").upsert({ key: "comments_run_mode", value: { next: cur === "read" ? "reply" : "read", last: cur, at: new Date().toISOString() }, updated_at: new Date().toISOString() }, { onConflict: "key" });
    return cur;
  } catch { return "read"; }
}
const tick = () => new Promise<void>((r) => setTimeout(r, 0)); // lets the worker breathe between rows of a CPU loop

async function runSync(db: any, report: any, mode: RunMode = "all") {
  report.mode = mode;
  const cutoff = new Date(Date.now() - MAX_POST_AGE_DAYS * 864e5).toISOString();
  const { data: jobs, error } = await db.from("meta_publish_jobs")
    .select("id,brand,content_id,facebook_post_id,instagram_media_id,instagram_permalink")
    .in("status", ["published", "partial"]).gte("published_at", cutoff).order("published_at", { ascending: false }).limit(60);
  if (error) { report.errors.push(error.message); return; }
  const { data: cfgs } = await db.from("meta_brand_config").select("*");
  const byBrand: Record<string, any[]> = {};
  for (const c of cfgs || []) byBrand[c.brand] ||= [];
  for (const j of jobs || []) (byBrand[j.brand] ||= []).push(j);
  const auto = await autopilotSettings(db);
  const agent = await agentSettings(db).catch(() => agentOwnsOf(null));
  RUN_LOG = createRunLog(db);
  const t0 = Date.now(), over = () => Date.now() - t0 > RUN_BUDGET_MS, deadline = t0 + RUN_BUDGET_MS;
  // A page Meta asked us to leave alone (hard or soft pause) is looked at ONCE here: nothing is read from it, no reply is generated for it and
  // none is sent to it in this run (approved replies stay approved, waiting comments stay waiting) until the pause ends.
  const pausedBrands = new Set<string>();
  for (const [b] of Object.entries(byBrand)) if (await cooldownUntil(db, b)) pausedBrands.add(b);
  // The edge runtime cuts a run off after about a minute, so: (1) replies staff already approved go out first (cheap, also releases stuck
  // «sending»), (2) the brands rotate every run so none is always last, (3) before each later stage the run checks its time budget and
  // skips the rest (they run on the next call) instead of being killed half-way.
  const all = Object.entries(byBrand), rot = all.length ? Math.floor(Date.now() / 300000) % all.length : 0;
  const brands = all.slice(rot).concat(all.slice(0, rot));
  const budgeted = async (name: string, fn: () => Promise<unknown>) => {
    if (over()) { report.errors.push(`skipped ${name}: run time budget used`); return; }
    await stage(report, name, fn);
  };
  await stage(report, "sendApproved", () => sendApproved(db, report, undefined, pausedBrands));
  if (mode !== "reply") for (const [brand, list] of brands) {
    const cfg = (cfgs || []).find((c: any) => c.brand === brand);
    if (pausedBrands.has(brand)) { report.errors.push(`${brand}: paused (Meta asked to slow down)`); continue; }
    await budgeted(`${brand} syncBrand`, () => syncBrand(db, brand, cfg, list, report, deadline));
  }
  // Replies to comments come BEFORE the heavy private-message sync: with the message sync first (~40 s) autoReply/autopilot were skipped every run.
  if (mode !== "reply") await budgeted("autoReply", () => autoReply(db, report));
  if (mode !== "read" && auto.comments) {
    await budgeted("autopilotComments", () => autopilotComments(db, report, agent, pausedBrands, deadline));
    await budgeted("sendApproved (autopilot)", () => sendApproved(db, report, undefined, pausedBrands)); // replies the autopilot just approved go out in this run
  }
  if (mode === "read") for (const [brand] of brands) {   // Instagram DMs stored by the webhook are answered in the read half too (halves alternate, so this halves the wait)
    const cfg = (cfgs || []).find((c: any) => c.brand === brand), token = pageToken(brand);
    if (token && cfg && !pausedBrands.has(brand)) await budgeted(`${brand} instagram stored`, () => syncStoredInstagramReplies(db, brand, cfg, token, report, messagesAutopilot(auto.messages, agent, brand), agentOn(agent, brand), deadline));
  }
  if (mode !== "read") for (const [brand] of brands) {
    const cfg = (cfgs || []).find((c: any) => c.brand === brand);
    const token = pageToken(brand);
    if (token && pausedBrands.has(brand)) { report.errors.push(`${brand} syncMessages: paused (Meta asked to slow down)`); continue; }
    if (token) await budgeted(`${brand} syncMessages`, () => syncMessages(db, brand, cfg, token, report, messagesAutopilot(auto.messages, agent, brand), agentOn(agent, brand), deadline));
  }
}

async function sendApproved(db: any, report: any, onlyId?: string, pausedBrands?: Set<string>) {
  await releaseStuckSending(db).catch(() => {});
  await sendApprovedComments(db, report, { pageToken, gpost, withContact }, { onlyId, pausedBrands });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ ok: false, error: "POST only" }, 405);
  const key = serviceKey();
  if (!key) return reply({ ok: false, error: "MISCONFIGURED" }, 500);
  const db = createClient(SUPABASE_URL, key, { auth: { persistSession: false } });
  const body = await req.json().catch(() => ({}));

  const isCron = !!CRON_SECRET && req.headers.get("X-Cron-Secret") === CRON_SECRET;
  if (!isCron) {
    // Staff session: may only trigger sending (and only of rows they already approved through RLS-checked RPCs).
    const jwt = (req.headers.get("Authorization") || "").replace(/^Bearer /i, "");
    const user = await db.auth.getUser(jwt);
    if (user.error || !user.data.user) return reply({ ok: false, error: "AUTH_REQUIRED" }, 401);
    // admin_extra_roles has two FKs to admins (admin_id, added_by), so it is read separately.
    // An account can have more than one active admins row (maybeSingle() then fails and the person was refused with 403): take all
    // active rows, the first is the acting admin, and union their roles and extra roles.
    const { data: adminRows } = await db.from("admins").select("id,role").eq("user_id", user.data.user.id).eq("active", true).order("created_at", { ascending: true }).limit(5);
    const admin = (adminRows || [])[0] || null;
    const { data: extra } = admin ? await db.from("admin_extra_roles").select("role").in("admin_id", (adminRows || []).map((a: any) => a.id)) : { data: [] };
    const roles = admin ? [...(adminRows || []).map((a: any) => a.role), ...(extra || []).map((r: any) => r.role)] : [];
    // comments_replier («الرد على التعليقات والرسائل فقط», 2026-12-18) = the staff REPLY actions below only; wa_template_submit / wa_template_requests stay super_admin only (checked further down)
    if (!roles.some((r: string) => ["page_manager", "approver", "general_manager", "super_admin", "comments_replier"].includes(r))) return reply({ ok: false, error: "FORBIDDEN" }, 403);
    if (body.action === "suggest") {
      if (typeof body.id !== "string") return reply({ ok: false, error: "id required" }, 400);
      const r = await suggestReply(db, body.id);
      return reply(r);
    }
    // Manual Messenger / Instagram Direct reply (same roles as approving comment replies; 24h window enforced in messages.ts).
    if (body.action === "send_message") {
      if (typeof body.conversation_id !== "string" || typeof body.text !== "string") return reply({ ok: false, error: "conversation_id + text required" }, 400);
      // WhatsApp: queued for the swnw-agent (whatsapp.ts); Messenger/Instagram: sent here.
      if (isWhatsApp(body.conversation_id)) return reply(await queueText(db, { conversationId: body.conversation_id, text: body.text, adminId: admin!.id }));
      const r = await sendManualMessage(db, { conversationId: body.conversation_id, text: body.text, adminId: admin!.id, token: pageToken });
      return reply(r);
    }
    // WhatsApp only (see whatsapp.ts): approved templates outside the 24h window, «رجّع للبوت», and the queued command's result.
    if (body.action === "list_templates") return reply(await listTemplates(db));
    if (body.action === "send_template") {
      if (!isWhatsApp(body.conversation_id) || typeof body.name !== "string" || typeof body.language !== "string") return reply({ ok: false, error: "conversation_id + name + language required" }, 400);
      return reply(await queueTemplate(db, { conversationId: body.conversation_id, name: body.name, language: body.language, adminId: admin!.id }));
    }
    // Template requests: owner (super_admin) only — each use is the owner's own submission to Meta; the agent does the POST.
    if (body.action === "wa_template_submit" || body.action === "wa_template_requests") {
      if (!roles.includes("super_admin")) return reply({ ok: false, error: "FORBIDDEN" }, 403);
      if (body.action === "wa_template_requests") return reply(await listTemplateRequests(db));
      return reply(await submitTemplate(db, { adminId: admin!.id, category: String(body.category || ""), text: String(body.text || "") }));
    }
    if (body.action === "return_to_bot") {
      if (!isWhatsApp(body.conversation_id)) return reply({ ok: false, error: "conversation_id required" }, 400);
      return reply(await queueReturn(db, { conversationId: body.conversation_id, adminId: admin!.id }));
    }
    if (body.action === "outbox_status") {
      if (typeof body.id !== "string" || !/^[0-9a-f-]{36}$/i.test(body.id)) return reply({ ok: false, error: "id required" }, 400);
      return reply(await outboxStatus(db, body.id));
    }
    if (body.action === "suggest_message") {
      if (typeof body.conversation_id !== "string") return reply({ ok: false, error: "conversation_id required" }, 400);
      return reply(await suggestMessage(db, body.conversation_id));
    }
    if (body.action === "sync") {
      const report = { seen: 0, sent: 0, errors: [] as string[] };
      await runSync(db, report);
      return reply({ ok: true, ...report });
    }
    const report = { sent: 0, errors: [] as string[] };
    await sendApproved(db, report, typeof body.id === "string" ? body.id : undefined);
    return reply({ ok: true, ...report });
  }

  if (body.action === "instant_message") return reply(await instantMessage(db, body)); // cron secret only (we are past the staff branch)
  const report = { seen: 0, sent: 0, errors: [] as string[] };
  const mode: RunMode = ["all", "read", "reply"].includes(body.mode) ? body.mode : await nextRunMode(db);
  await runSync(db, report, mode);
  if (mode !== "read" && !(await autopilotSettings(db)).comments) await stage(report, "autoSuggest", () => autoSuggest(db, report));
  if (report.errors.length) console.log("meta-comments run errors:", JSON.stringify(report.errors.slice(0, 20))); // visible in function logs
  return reply({ ok: true, ...report });
});
