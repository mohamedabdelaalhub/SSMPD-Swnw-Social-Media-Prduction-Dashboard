// Private messages (Messenger + Instagram Direct): pull recent conversations into public.social_messages
// and answer the latest customer message within Meta's 24-hour window (autopilot), using the same
// reply rules as comments. Complaints raise a red alert in the dashboard.
import { decideReply, clinicInfo } from "./ai.ts";
import { advance, serviceLabel, MESSAGES, parseRef } from "./flow.mjs";
import { guardBrandVoice } from "./brand-voice.mjs";
import { reviewHandoffs } from "./review.ts";
import { gget, gpostJson } from "./graph.ts";
import { isCoolingDown, startCooldown } from "./cooldown.ts";

const LEAD_NAME_PLACEHOLDER = "عميل ماسنجر";
const WINDOW_MS = 23.5 * 3600e3; // stay inside Meta's 24h standard messaging window

// agent (social_settings 'agent_owns', 20261209100000; agent.mjs): the WhatsApp agent is the one replying on this page — the dashboard keeps
// syncing the inbox (and staff can still reply by hand) but sends NO automatic reply, runs NO booking flow, NO reminder and NO handoff review here, so a customer never gets two.
// Only a real boolean true hands a page to the agent; a missing row or any other value keeps the dashboard replying (fail open here,
// the agent itself fails closed).
export function agentOwnsOf(value: any): Record<string, boolean> {
  return { sono: value?.sono === true, dr_dina: value?.dr_dina === true };
}
// Messenger Send API sender_action (mark_seen / typing_on): shows the customer that the page received the message. Best effort: 5 s timeout, never throws, never blocks the reply.
async function senderAction(pageId: string, token: string, psid: string, action: "mark_seen" | "typing_on") {
  try { await gpostJson(`${pageId}/messages`, token, { recipient: { id: psid }, sender_action: action }, 5000); } catch { /* best effort */ }
}
type ConvCtx = { brand: string; cfg: any; token: string; report: any; autopilot: boolean; pageId: string; igId: string | null; platform: "messenger" | "instagram"; plat: string; selfIds: Set<string>; strictClaim?: boolean };
// One Messenger / Instagram conversation: save its messages, find the customer messages that are waiting, and (autopilot) answer the latest one.
// Shared by the poll (syncMessages) and the instant path (syncOneConversation). A claim (public.social_claim_message) makes sure two paths never answer the same message.
async function processConversation(db: any, c: ConvCtx, conv: any) {
  const { brand, cfg, token, report, autopilot, pageId, igId, platform, plat, selfIds, strictClaim } = c;
    const msgs = (conv.messages?.data || []).slice().reverse(); // oldest → newest
    if (!msgs.length) return;
    const rows = msgs.map((m: any) => ({
      id: `${plat}:${m.id}`, platform: plat, brand, conversation_id: conv.id,
      conversation_url: conv.link ? (String(conv.link).startsWith("http") ? conv.link : `https://www.facebook.com${conv.link}`) : null,
      sender_id: m.from?.id || null, sender_name: m.from?.name || m.from?.username || null,
      is_page: selfIds.has(m.from?.id), message: m.message || "", sent_at: m.created_time || null,
      status: selfIds.has(m.from?.id) ? "replied" : "new"
    }));
    const ins = await db.from("social_messages").upsert(rows, { onConflict: "id", ignoreDuplicates: true });
    if (ins.error) { report.errors.push(`${brand} save messages: ${ins.error.message}`); return; }
    report.messages = (report.messages || 0) + rows.length;

    // Customer messages after the page's last message are the ones waiting.
    let lastPage = -1;
    msgs.forEach((m: any, i: number) => { if (selfIds.has(m.from?.id)) lastPage = i; });
    const waiting = msgs.slice(lastPage + 1).filter((m: any) => !selfIds.has(m.from?.id));
    const earlierIds = msgs.slice(0, lastPage + 1).filter((m: any) => !selfIds.has(m.from?.id)).map((m: any) => `${plat}:${m.id}`);
    if (earlierIds.length) await db.from("social_messages").update({ status: "replied", updated_at: new Date().toISOString() }).in("id", earlierIds).eq("status", "new");
    if (!waiting.length) return;
    const latest = waiting[waiting.length - 1];
    const ids = waiting.map((m: any) => `${plat}:${m.id}`);
    if (Date.now() - Date.parse(latest.created_time) > WINDOW_MS) {
      await db.from("social_messages").update({ status: "expired", updated_at: new Date().toISOString() }).in("id", ids).eq("status", "new");
      return;
    }
    if (!autopilot) return;
    // Already tried this exact message (e.g. failed send)? Don't loop on it.
    const { data: cur } = await db.from("social_messages").select("status").eq("id", `${plat}:${latest.id}`).maybeSingle();
    if (cur && cur.status !== "new") return;
  // CLAIM (instant Messenger replies, 2026-12-18): the webhook path and the cron poll can see the same message at the same moment — only the first one answers.
  // The poll fails OPEN when the claim function is missing (behaviour as before the instant path existed); the instant path (strictClaim) fails CLOSED.
  const claim = await db.rpc("social_claim_message", { p_id: `${plat}:${latest.id}`, p_ttl_seconds: 120 });
  if (claim.error) { if (strictClaim) { report.errors.push(`${brand} instant: claim unavailable (${String(claim.error.message || "").slice(0, 80)})`); return; } }
  else if (claim.data !== true) { report.claimSkipped = (report.claimSkipped || 0) + 1; return; }
  // «وصلتنا رسالتك» (owner 2026-12-18, like the typing dots on WhatsApp): instant path = mark_seen + typing_on right after the claim, before the model call; best effort, never blocks the answer
  if (strictClaim && platform === "messenger" && latest.from?.id) await Promise.all([senderAction(pageId, token, latest.from.id, "mark_seen"), senderAction(pageId, token, latest.from.id, "typing_on")]);

    const waitingText = waiting.map((m: any) => m.message || "").join("\n");
    const now = new Date().toISOString();
    const recipient = latest.from?.id;
    // Booking flow first (state per conversation); general info questions fall back to decideReply.
    const { data: st } = await db.from("messenger_flow_state").select("*").eq("conversation_id", conv.id).maybeSingle();
    const hist = msgs.slice(Math.max(0, lastPage - 3), lastPage + 1).map((m: any) => `${selfIds.has(m.from?.id) ? "الصفحة" : "العميل"}: ${m.message || ""}`);
    let decision: any;
    try { decision = await decideReply({ brand, channel: "message", text: waitingText, history: hist, clinicInfo: await clinicInfo() }); }
    catch (e) { decision = { ok: false, error: `decideReply threw: ${String((e as any)?.message || e).slice(0, 200)}` }; }
    if (!decision.ok) {
      // Don't stop the whole inbox for one failing conversation: record why and move on.
      report.errors.push(`${brand} message reply: ${decision.error}`);
      await db.from("social_messages").update({ last_error: String(decision.error || "decideReply failed").slice(0, 300), updated_at: now }).in("id", ids).eq("status", "new");
      return;
    }
    if (decision.category === "spam" && !st) {
      await db.from("social_messages").update({ status: "skipped", category: decision.category, updated_at: now }).in("id", ids);
      return;
    }
    const gapMs = lastPage >= 0 && msgs[lastPage]?.created_time && latest.created_time ? Date.parse(latest.created_time) - Date.parse(msgs[lastPage].created_time) : undefined;   // silence since the page's last message
    // Did a PERSON answer after the hand-off? A page message after handoff_at that is not one of the bot's own replies (their ids are stored as reply_platform_id) and not the hand-off line itself (first 2 minutes).
    let staffReplied = false;
    if ((st?.stage === "handoff" || st?.stage === "ready") && st.handoff_at) {
      const since = Date.parse(st.handoff_at);
      const { data: botRows } = await db.from("social_messages").select("reply_platform_id").eq("conversation_id", conv.id).limit(300);
      const botIds = new Set((botRows || []).map((r: any) => r.reply_platform_id).filter(Boolean));
      staffReplied = Number.isFinite(since) && msgs.some((m: any) => selfIds.has(m.from?.id) && Date.parse(m.created_time) > since + 120e3 && !botIds.has(m.id));
    }
    // Dr. Dina page → Sono customer service (owner 2026-12-18): the Sono page's id for the chat link; on the Sono page a customer who arrives with our ref code starts with what we already know.
    let sonoPageId: string | null = null, referral: any = null;
    if (brand === "dr_dina" && (st?.expect === "referral" || st?.expect === "referral_phone")) {
      const { data: sc } = await db.from("meta_brand_config").select("facebook_page_id").eq("brand", "sono").maybeSingle(); sonoPageId = sc?.facebook_page_id || null;
    }
    if (brand === "sono" && !st && recipient) {
      const { data: rr } = await db.from("messenger_referrals").select("ref").eq("sender_id", recipient).eq("page_id", pageId).maybeSingle(); referral = parseRef(rr?.ref);
    }
    const flow = advance(st, waitingText, { sonoPageId, referral, staffReplied, parts: waiting.map((m: any) => String(m.message || "")), category: decision.category, firstContact: !st && lastPage < 0, gapMs, brand, seed: conv.id, defaultService: brand === "sono" ? "physiotherapy" : undefined, profileName: latest.from?.name });
    // silent: the bot stays out and a PERSON answers — «handoff» keeps the thread under «محتاج رد» in the inbox; a thank-you or spam line needs nobody
    if (flow.silent) { await db.from("social_messages").update({ status: "skipped", category: decision.category === "thanks" || decision.category === "spam" ? decision.category : "handoff", updated_at: now }).in("id", ids); return; }
    if (flow.passthrough) { /* thanks: keep decideReply's text, no state change */ }
    else {
      let reply = flow.reply;
      if (flow.infoReply && decision.reply) reply = decision.reply + "\n\n" + flow.reply;
      else if (flow.alert && !reply) reply = decision.reply; // approved emergency/complaint template from ai.ts
      decision = { ...decision, category: flow.handoff === "emergency" ? "emergency" : flow.handoff === "complaint" ? "complaint" : decision.category, reply };
      const s = flow.state;
      const row = { conversation_id: conv.id, platform: plat, brand, sender_id: recipient, stage: s.stage, name: s.name, name_source: s.name_source || null, phone: s.phone, service: s.service,
        preferred_time: s.preferred_time, expect: s.expect, unclear: s.unclear, handoff_reason: s.handoff_reason, updated_at: now,
        ...((flow.handoff || flow.ready) && (!st?.handoff_at || flow.reopened) ? { handoff_at: now } : flow.reopened ? { handoff_at: null } : {}) };
      let leadId = flow.restarted ? null : st?.lead_id || null;   // a new request after a finished booking is a new lead
      const where = platform === "messenger" ? "ماسنجر" : "انستجرام";
      let leadMsg = `حجز ${serviceLabel(s.service)}${s.preferred_time ? " — الوقت المفضل: " + s.preferred_time : ""}`;
      // The lead is created the moment the phone arrives (flow.leadNow), not at the end of the questions.
      if (flow.leadNow || (flow.ready && !leadId)) {
        // Ad attribution from the webhook referral (if the webhook is live); campaign/adset come from the synced ad rows.
        const { data: ref } = await db.from("messenger_referrals").select("ad_id").eq("sender_id", recipient).eq("page_id", pageId).maybeSingle();
        const { data: adRow } = ref?.ad_id ? await db.from("meta_ads_daily").select("adset_id,campaign_id").eq("ad_id", ref.ad_id).limit(1).maybeSingle() : { data: null };
        // one lead per request: the first one of a conversation keeps the plain key; a second request (after a finished booking) gets its own, or it would come back as the old, maybe closed, lead
        let event = `${plat}:flow:${conv.id}`;
        if (st) { const { data: used } = await db.from("lead_ingest_events").select("event_id").eq("event_id", event).maybeSingle(); if (used) event += `:${latest.id}`; }
        const { data: lead, error: le } = await db.rpc("ingest_lead", { p_event_id: event, p_source: platform, p_name: s.name || LEAD_NAME_PLACEHOLDER, p_phone: s.phone,
          p_message: leadMsg, p_ad_id: ref?.ad_id || null, p_adset_id: adRow?.adset_id || null, p_campaign_id: adRow?.campaign_id || null });
        if (le) { report.errors.push(`${brand} ingest_lead: ${le.message}`); return; }
        const leadRow = Array.isArray(lead) ? lead[0] : lead;
        leadId = leadRow?.lead_id;
        // the same person's open lead comes back for the second request: its text keeps the first one too
        if (leadId && flow.ready && !leadRow?.was_new) { const { data: old } = await db.from("leads").select("message_text").eq("id", leadId).maybeSingle(); if (old?.message_text && !String(old.message_text).includes(leadMsg)) leadMsg = `${old.message_text}\n${leadMsg}`.slice(0, 1000); }
        // Name from the Facebook/Instagram profile: mark it unconfirmed so reception checks it on the call (only for a lead this flow just created).
        if (leadId && leadRow?.was_new && s.name_source === "facebook") await db.from("leads").update({ customer_name_source: "facebook", updated_at: now }).eq("id", leadId);
        await db.rpc("messenger_flow_notify", { p_message: `ليد جديد من ${where}: ${s.name ? s.name + (s.name_source === "facebook" ? " (الاسم من فيسبوك)" : "") : "بدون اسم لسه"} — ${serviceLabel(s.service)} — ${s.phone}` });
      }
      if (flow.ready && leadId) {
        // Name/time arrived after the lead existed: complete it (only the placeholder name and this flow's own leads are touched).
        if (s.name_source !== "facebook" && s.name) {
          // The customer typed the name: it replaces the placeholder or the unconfirmed Facebook name.
          await db.from("leads").update({ customer_name: s.name, customer_name_source: null, updated_at: now }).eq("id", leadId).eq("customer_name", LEAD_NAME_PLACEHOLDER);
          await db.from("leads").update({ customer_name: s.name, customer_name_source: null, updated_at: now }).eq("id", leadId).eq("customer_name_source", "facebook");
        }
        await db.from("leads").update({ message_text: leadMsg, updated_at: now }).eq("id", leadId).eq("source", platform);
        await db.rpc("messenger_flow_notify", { p_message: `اكتملت بيانات حجز ${where}: ${s.name} — ${serviceLabel(s.service)} — ${s.phone} — ${s.preferred_time}` });
      } else if (flow.handoff) {
        await db.rpc("messenger_flow_notify", { p_message: `محادثة محتاجة موظف (${flow.handoff}) على ${where} — ${brand}` });
        await db.rpc("messenger_flow_notify", { p_message: `محادثة محتاجة موظف (${flow.handoff}) على ${where} — ${brand}`, p_role: "customer_service" });   // customer service sees it too (owner 2026-12-18)
      }
      if (flow.referral) {   // handed over to Sono's customer service: a lead (when we have a phone) + a notification to reception and customer service, so a person can call even if he never opens the link
        const rf = flow.referral;
        if (rf.phone) {
          const { error: le } = await db.rpc("ingest_lead", { p_event_id: `${plat}:referral:${conv.id}:${rf.ref}`, p_source: platform, p_name: s.name || LEAD_NAME_PLACEHOLDER, p_phone: rf.phone,
            p_message: `تحويل من صفحة د. دينا حسني — تخصص: ${rf.label}`, p_ad_id: null, p_adset_id: null, p_campaign_id: null });
          if (le) report.errors.push(`${brand} referral lead: ${le.message}`);
        }
        const note = `تحويل من صفحة د. دينا لخدمة عملاء سونو — ${rf.label}${rf.phone ? " — " + rf.phone : " (من غير رقم)"}`;
        await db.rpc("messenger_flow_notify", { p_message: note });
        await db.rpc("messenger_flow_notify", { p_message: note, p_role: "customer_service" });
        report.referrals = (report.referrals || 0) + 1;
      }
      await db.from("messenger_flow_state").upsert({ ...row, lead_id: leadId }, { onConflict: "conversation_id" });
    }
    if (!decision.reply) {
      await db.from("social_messages").update({ status: "skipped", category: decision.category, alert: flow.alert, updated_at: now }).in("id", ids);
      return;
    }
    { const g = guardBrandVoice(brand, decision.reply || ""); if (g.rewritten) { decision = { ...decision, reply: g.text }; report.brandRewritten = (report.brandRewritten || 0) + 1; } }   // last check: never send the other page's voice
    if (!strictClaim && platform === "messenger" && recipient) await senderAction(pageId, token, recipient, "typing_on");   // poll path: just before the answer
    const sent = await gpostJson(`${pageId}/messages`, token, { recipient: { id: recipient }, messaging_type: "RESPONSE", message: { text: decision.reply } });
    const alert = flow.alert || decision.category === "complaint" || decision.category === "emergency";
    if (sent.ok) {
      await db.from("social_messages").update({ status: "replied", category: decision.category, alert, reply_text: decision.reply, replied_at: now, reply_platform_id: sent.data.message_id || null, updated_at: now }).in("id", ids);
      report.messagesReplied = (report.messagesReplied || 0) + 1;
    } else {
      await db.from("social_messages").update({ status: "failed", category: decision.category, alert, reply_text: decision.reply, last_error: String(sent.error).slice(0, 300), updated_at: now }).in("id", ids);
      report.errors.push(`${brand} send message: ${sent.error}`);
    }
  
}

// ONE Messenger conversation, now (the Meta webhook told us the customer just wrote): 1 Graph call (conversations?user_id=<psid>) and the same
// processing as the poll, with a strict claim. 24h window, scope guard, booking flow and hand-off are all inside processConversation.
export async function syncOneConversation(db: any, brand: string, cfg: any, token: string, report: any, autopilot: boolean, psid: string, platform: "messenger" | "instagram" = "messenger") {
  if (!cfg?.facebook_page_id || !psid) return;
  const pageId = cfg.facebook_page_id, igId = cfg.instagram_business_account_id || null, ig = platform === "instagram";
  if (ig && !igId) return;
  // Instagram: no Graph read at all (Meta's list times out) — the webhook stored the DM, the thread is rebuilt from our own rows.
  if (ig) {
    const selfIds = new Set([pageId, igId].filter(Boolean)) as Set<string>;
    const conv = await storedInstagramConv(db, `instagram:${igId}:${String(psid)}`);
    if (!conv) { report.errors.push(`${brand} instant instagram: no stored thread`); return; }
    await processConversation(db, { brand, cfg, token, report, autopilot, pageId, igId, platform, plat: "instagram", selfIds, strictClaim: true }, conv);
    report.instant = (report.instant || 0) + 1;
    return;
  }
  const r = await gget(`${pageId}/conversations`, { platform: "messenger", user_id: String(psid), fields: "id,link,updated_time,messages.limit(6){id,message,from,created_time}", limit: "5", access_token: token }, 15000);
  if (!r.ok) { report.errors.push(`${brand} instant ${platform} conversation: ${r.error}`); report.instantGraphError = String(r.error || ""); return; }
  const selfIds = new Set([pageId, igId].filter(Boolean)) as Set<string>;
  for (const conv of r.data.data || []) await processConversation(db, { brand, cfg, token, report, autopilot, pageId, igId, platform, plat: "facebook", selfIds, strictClaim: true }, conv);
  report.instant = (report.instant || 0) + 1;
}

// FRESH THREADS (owner 2026-12-18): Meta's default conversation list showed only ONE folder and, once a thread moved (e.g. after our own reply), it never came back — a live customer's
// messages were neither stored nor answered. So, besides the old list, every run asks each folder for a CHEAP list (id + updated_time only), keeps the threads touched in the last 25 h
// whose updated_time is newer than the newest message we stored for them, and reads those (cap per run, deadline-aware) with the same processConversation. In steady state this costs
// 3 small Graph calls and no extra heavy ones.
const FRESH_MS = 25 * 3600e3, FRESH_FOLDERS = ["inbox", "other", "page_done"], FRESH_CAP = 12, FRESH_PAGES = 2;
async function syncFreshThreads(db: any, c: ConvCtx, seen: Set<string>, deadline: number) {
  const { brand, report, pageId, token } = c;
  const found = new Map<string, string>(); // thread id → updated_time
  for (const folder of FRESH_FOLDERS) {
    let after = "";
    for (let page = 0; page < FRESH_PAGES; page++) {
      if (Date.now() > deadline) { report.deadline = true; return; }
      const params: Record<string, string> = { platform: "messenger", folder, fields: "id,updated_time", limit: "25", access_token: token }; if (after) params.after = after;
      const r = await gget(`${pageId}/conversations`, params, 10000);
      if (!r.ok) { report.errors.push(`${brand} fresh threads (${folder}): ${r.error}`); break; }
      const list = r.data.data || []; let oldest = Infinity;
      for (const t of list) { const at = Date.parse(t.updated_time); if (Number.isFinite(at)) oldest = Math.min(oldest, at); if (t.id && Number.isFinite(at) && Date.now() - at < FRESH_MS && !seen.has(t.id)) found.set(t.id, t.updated_time); }
      after = r.data.paging?.next ? r.data.paging?.cursors?.after || "" : "";
      if (!after || oldest < Date.now() - FRESH_MS) break;
    }
  }
  if (!found.size) return;
  const ids = [...found.keys()], stored = new Map<string, number>();
  const { data: rows } = await db.from("social_messages").select("conversation_id,sent_at").in("conversation_id", ids).order("sent_at", { ascending: false }).limit(600);
  for (const x of rows || []) { const t = Date.parse(x.sent_at); if (Number.isFinite(t) && t > (stored.get(x.conversation_id) ?? 0)) stored.set(x.conversation_id, t); }
  const todo = ids.filter((id) => Date.parse(found.get(id)!) > (stored.get(id) ?? 0) + 2000).sort((a, b) => Date.parse(found.get(b)!) - Date.parse(found.get(a)!)).slice(0, FRESH_CAP);
  report.freshThreads = (report.freshThreads || 0) + todo.length;
  for (const id of todo) {
    if (Date.now() > deadline) { report.deadline = true; return; }
    const r = await gget(id, { fields: "id,link,updated_time,messages.limit(6){id,message,from,created_time}", access_token: token }, 15000);
    if (!r.ok) { report.errors.push(`${brand} fresh thread: ${r.error}`); continue; }
    await processConversation(db, c, r.data);
  }
}

// Instagram threads come from the WEBHOOK (meta-messenger-webhook stores each DM, conversation id instagram:<ig>:<customer>) because Meta's Instagram conversations edge times out.
// Build the same shape the Graph list returns (last 6 messages) from what is stored, so processConversation answers it like any other thread.
async function storedInstagramConv(db: any, conversationId: string) {
  const { data } = await db.from("social_messages").select("id,message,sender_id,sent_at").eq("conversation_id", conversationId).order("sent_at", { ascending: false }).limit(6);
  const rows = ((data || []) as any[]).slice().sort((a, b) => Date.parse(b.sent_at) - Date.parse(a.sent_at));
  if (!rows.length) return null;
  return { id: conversationId, updated_time: rows[0].sent_at, messages: { data: rows.map((r) => ({ id: String(r.id).replace(/^instagram:/, ""), message: r.message || "", from: { id: r.sender_id }, created_time: r.sent_at })) } };
}
async function syncStoredInstagram(db: any, ctx: ConvCtx, deadline: number) {
  const since = new Date(Date.now() - 26 * 3600e3).toISOString();
  const { data } = await db.from("social_messages").select("conversation_id").eq("platform", "instagram").eq("brand", ctx.brand).eq("status", "new").eq("is_page", false).gt("sent_at", since).limit(200);
  const ids = [...new Set(((data || []) as any[]).map((r) => r.conversation_id).filter(Boolean))].slice(0, 20) as string[];
  for (const cid of ids) {
    if (Date.now() > deadline) { ctx.report.deadline = true; return; }
    const conv = await storedInstagramConv(db, cid);
    if (conv) await processConversation(db, ctx, conv);
  }
}

// Answers the Instagram threads the webhook stored (status 'new', last 26 h) — runs in BOTH cron halves and first in the run, before any slow Graph call.
export async function syncStoredInstagramReplies(db: any, brand: string, cfg: any, token: string, report: any, autopilot: boolean, agent: boolean, deadline = Infinity) {
  if (agent || !cfg?.facebook_page_id || !cfg?.instagram_business_account_id) return;
  const pageId = cfg.facebook_page_id, igId = cfg.instagram_business_account_id;
  await syncStoredInstagram(db, { brand, cfg, token, report, autopilot, pageId, igId, platform: "instagram", plat: "instagram", selfIds: new Set([pageId, igId]) as Set<string> }, deadline)
    .catch((e) => report.errors.push(`${brand} stored instagram threw: ${String(e?.message || e).slice(0, 160)}`));
}

export async function syncMessages(db: any, brand: string, cfg: any, token: string, report: any, autopilot: boolean, agent = false, deadline = Infinity) {
  if (!cfg?.facebook_page_id) return;
  if (agent) { autopilot = false; (report.agentOwnsPages ||= []).push(brand); }
  const pageId = cfg.facebook_page_id, igId = cfg.instagram_business_account_id;
  await syncStoredInstagramReplies(db, brand, cfg, token, report, autopilot, agent, deadline);
  for (const platform of ["messenger", "instagram"] as const) {
    if (platform === "instagram" && !igId) continue;
    if (Date.now() > deadline) { report.deadline = true; return; } // out of time: the rest of the inbox is read next run
    // Instagram rejects nested messages on the conversations list ("reduce the amount of data"/timeout),
    // so there the messages of each conversation are read one by one.
    const ig = platform === "instagram";
    // Instagram conversations kept timing out (20 s lost every run): 10 s limit, and after a timeout it is skipped for 30 minutes.
    // Instagram DMs come from the webhook (stored rows, answered by syncStoredInstagramReplies at the start of the run). Meta's Instagram conversations list only ever times out, so the Graph read is OFF
    // unless META_IG_GRAPH_POLL=on (kept for the day Meta fixes it; it costs 10-25 s per run).
    if (ig && (globalThis as any).Deno?.env?.get?.("META_IG_GRAPH_POLL") !== "on") continue;
    if (ig && await isCoolingDown(db, `${brand}:instagram-messages`)) continue;
    // Instagram: the page-id list kept failing after 20-27 s at Meta (error 1 / -2:2534084) while the Instagram-account-id list answers at once, so ask that one first.
    let r: any = ig ? await gget(`${igId}/conversations`, { platform, fields: "id,updated_time", limit: "10", access_token: token }, 15000) : null;
    if (!r || !r.ok) r = await gget(`${pageId}/conversations`, {
      platform, fields: ig ? "id,updated_time" : "id,link,updated_time,messages.limit(6){id,message,from,created_time}",
      limit: ig ? "10" : "20", access_token: token
    }, ig ? 10000 : 20000);
    if (!r.ok) {
      report.errors.push(`${brand} ${platform} messages: ${r.error}`);   // the Meta error code stays visible (a blind 30-min cooldown hid it before)
      if (ig && /timeout/i.test(String(r.error))) await startCooldown(db, `${brand}:instagram-messages`, 30, String(r.error));
      continue;
    }
    if (ig) for (const conv of r.data.data || []) {
      if (Date.now() > deadline) { conv.messages = { data: [] }; report.deadline = true; continue; }
      if (conv.updated_time && Date.now() - Date.parse(conv.updated_time) > 3 * 864e5) { conv.messages = { data: [] }; continue; }
      const mr = await gget(`${conv.id}/messages`, { fields: "id,message,from,created_time", limit: "6", access_token: token });
      conv.messages = { data: mr.ok ? mr.data.data || [] : [] };
      if (!mr.ok) report.errors.push(`${brand} instagram conversation: ${mr.error}`);
    }
    const plat = platform === "messenger" ? "facebook" : "instagram";
    const selfIds = new Set([pageId, igId].filter(Boolean));
    const ctx: ConvCtx = { brand, cfg, token, report, autopilot, pageId, igId, platform, plat, selfIds };
    const seen = new Set<string>();
    for (const conv of r.data.data || []) {
      if (conv.id) seen.add(conv.id);
      if (Date.now() > deadline) { report.deadline = true; break; } // the replies below call the AI: never start another conversation past the deadline
      await processConversation(db, ctx, conv);
    }
    if (!ig) await syncFreshThreads(db, ctx, seen, deadline).catch((e) => report.errors.push(`${brand} fresh threads threw: ${String(e?.message || e).slice(0, 160)}`));
  }
  if (agent) return; // the WhatsApp agent answers this page's DMs
  await sendFlowReminders(db, brand, pageId, token, report).catch((e) => report.errors.push(`${brand} flow reminders: ${e?.message}`));
  await reviewHandoffs(db, brand, token, new Set([pageId, igId].filter(Boolean)), report).catch((e) => report.errors.push(`${brand} flow review: ${e?.message}`));
}

// ---------- Manual replies from the dashboard (owner 2026-11-22: «ايوة عايز الموظف يقدر يرد من الداشبورد») ----------
// Only Messenger / Instagram Direct, only inside Meta's 24h standard messaging window (messaging_type RESPONSE),
// sent with the same page token the autopilot uses. message.metadata "swnw-dashboard:<admin>" comes back on the echo, so the
// swnw-agent treats the thread as taken over by a human (no bot double reply). The caller's role is checked in index.ts before this runs.
export const MANUAL_WINDOW_MS = 24 * 3600e3;
export const WINDOW_CLOSED_AR = "عدّى 24 ساعة من آخر رسالة للعميل — ميتا مش بتسمح بالرد";

async function conversationRows(db: any, conversationId: string) {
  const { data, error } = await db.from("social_messages").select("*").eq("conversation_id", conversationId)
    .order("sent_at", { ascending: false }).limit(60);
  if (error) throw new Error(error.message);
  return (data || []) as any[];
}

export async function suggestMessage(db: any, conversationId: string) {
  const rows = await conversationRows(db, conversationId);
  if (!rows.length) return { ok: false, error: "المحادثة مش موجودة" };
  const chrono = rows.slice().reverse();
  let lastPage = -1;
  chrono.forEach((m, i) => { if (m.is_page) lastPage = i; });
  const waiting = chrono.slice(lastPage + 1).filter((m) => !m.is_page);
  if (!waiting.length) return { ok: false, error: "مفيش رسالة من العميل مستنية رد" };
  const hist = chrono.slice(Math.max(0, lastPage - 3), lastPage + 1).map((m) => `${m.is_page ? "الصفحة" : "العميل"}: ${m.message || ""}`);
  const d = await decideReply({ brand: rows[0].brand, channel: "message", text: waiting.map((m) => m.message || "").join("\n"), history: hist, clinicInfo: await clinicInfo() });
  if (!d.ok) return { ok: false, error: d.error || "تعذر اقتراح رد" };
  return { ok: true, text: d.reply || "" };
}

export async function sendManualMessage(db: any, opts: { conversationId: string; text: string; adminId: string; token: (brand: string) => string | null; now?: number }) {
  const text = String(opts.text || "").trim();
  if (!text) return { ok: false, error: "اكتب الرسالة الأول" };
  if (text.length > 2000) return { ok: false, error: "الرسالة طويلة — الحد 2000 حرف" };
  const rows = await conversationRows(db, opts.conversationId);
  if (!rows.length) return { ok: false, error: "المحادثة مش موجودة" };
  const { brand, platform } = rows[0];
  if (platform !== "facebook" && platform !== "instagram") return { ok: false, error: "الرد من الداشبورد على ماسنجر وانستجرام بس" };
  const lastCustomer = rows.find((m) => !m.is_page);
  if (!lastCustomer || !lastCustomer.sender_id) return { ok: false, error: "مفيش رسالة من العميل نرد عليها" };
  const now = opts.now ?? Date.now();
  if (!lastCustomer.sent_at || now - Date.parse(lastCustomer.sent_at) > MANUAL_WINDOW_MS) return { ok: false, error: "WINDOW_CLOSED", message: WINDOW_CLOSED_AR };
  const token = opts.token(brand);
  const { data: cfg } = await db.from("meta_brand_config").select("facebook_page_id").eq("brand", brand).maybeSingle();
  if (!token || !cfg?.facebook_page_id) return { ok: false, error: "الصفحة مش متوصلة بميتا (التوكن أو رقم الصفحة ناقص)" };
  const sent = await gpostJson(`${cfg.facebook_page_id}/messages`, token, { recipient: { id: lastCustomer.sender_id }, messaging_type: "RESPONSE", message: { text, metadata: `swnw-dashboard:${opts.adminId}` } });
  if (!sent.ok) return { ok: false, error: "ميتا رفضت الإرسال: " + String(sent.error || "خطأ غير معروف").slice(0, 200) };
  const at = new Date(now).toISOString(), mid = sent.data?.message_id || `manual-${now}`;
  const ins = await db.from("social_messages").upsert({
    id: `${platform}:${mid}`, platform, brand, conversation_id: opts.conversationId, conversation_url: lastCustomer.conversation_url || null,
    sender_id: cfg.facebook_page_id, sender_name: null, is_page: true, message: text, sent_at: at, status: "replied", sent_by: opts.adminId, updated_at: at
  }, { onConflict: "id" });
  // Customer messages after the page's previous reply are now answered (by this person).
  const chrono = rows.slice().reverse();
  let lastPage = -1;
  chrono.forEach((m, i) => { if (m.is_page) lastPage = i; });
  const ids = chrono.slice(lastPage + 1).filter((m) => !m.is_page && ["new", "failed", "expired"].includes(m.status)).map((m) => m.id);
  if (ids.length) await db.from("social_messages").update({ status: "replied", reply_text: text, replied_at: at, reply_platform_id: mid, sent_by: opts.adminId, last_error: null, updated_at: at }).in("id", ids);
  return { ok: true, id: `${platform}:${mid}`, saved: !ins.error };
}

// One gentle reminder (owner 2026-11-24): a conversation that stopped before giving a phone gets a single nudge ~2 hours after the
// bot's last question, still inside Meta's 24h window. Never twice (reminded_at), never once the phone is known.
export async function sendFlowReminders(db: any, brand: string, pageId: string, token: string, report: any) {
  const from = new Date(Date.now() - 20 * 3600e3).toISOString(), to = new Date(Date.now() - 2 * 3600e3).toISOString();
  const { data: rows } = await db.from("messenger_flow_state").select("conversation_id,sender_id,platform,expect")
    .eq("brand", brand).eq("stage", "collecting").is("phone", null).is("reminded_at", null).gte("updated_at", from).lte("updated_at", to).limit(10);
  for (const r of rows || []) {
    if (!r.sender_id || String(r.expect || "").startsWith("referral")) continue;   // a pending referral offer is not a «send your number» case
    const sent = await gpostJson(`${pageId}/messages`, token, { recipient: { id: r.sender_id }, messaging_type: "RESPONSE", message: { text: MESSAGES.reminder } });
    const now = new Date().toISOString();
    await db.from("messenger_flow_state").update({ reminded_at: now }).eq("conversation_id", r.conversation_id);
    if (sent.ok) report.flowReminders = (report.flowReminders || 0) + 1; else report.errors.push(`${brand} flow reminder: ${sent.error}`);
  }
}
