// Messenger / Instagram booking flow — rule based, no free-form AI talk about medicine.
// The bot (a) collects service, name, phone and preferred time one question at a time, (b) hands the lead to
// reception when complete, and (c) hands the conversation to a human on: a medical question, an emergency,
// a complaint, an explicit request for a person, or two unclear answers in a row.
// Pure functions only (testable in Node, imported by messages.ts).
import { OFF_TOPIC_LINE } from "./scope-guard.mjs";

const AR = "٠١٢٣٤٥٦٧٨٩", FA = "۰۱۲۳۴۵۶۷۸۹";
export const digits = (s) => String(s ?? "").replace(/[٠-٩]/g, (c) => AR.indexOf(c)).replace(/[۰-۹]/g, (c) => FA.indexOf(c));

export function extractPhone(text) {
  const t = digits(text).replace(/[\s\-().]/g, "");
  const m = t.match(/(?:\+?20|0)?(1[0125]\d{8})(?!\d)/);
  return m ? "+20" + m[1] : null;
}

export const SERVICES = [
  { key: "physiotherapy", label: "علاج طبيعي", re: /علاج\s*طبيع|فيزيو|تأهيل|تاهيل/ },
  { key: "cosmetic_laser", label: "ليزر", re: /ليزر|ازالة\s*الشعر|إزالة\s*الشعر|كانديلا|دايود/ },
  { key: "dental", label: "أسنان", re: /اسنان|أسنان|سنان|تقويم|زراعة|حشو|تنظيف\s*(ال)?جير/ },
  { key: "checkup", label: "كشف", re: /كشف|فحص/ },
];
export function extractService(text) {
  const t = String(text ?? "");
  const hit = SERVICES.find((s) => s.re.test(t));
  return hit ? hit.key : null;
}
export const serviceLabel = (key) => (SERVICES.find((s) => s.key === key) || OTHER_SPECIALTIES.find((s) => s.key === key) || { label: "خدمة" }).label;
// ---------- Dr. Dina page → Sono customer service referral (owner 2026-12-18) ----------
// Dr. Dina's page is for neurology only. A question about ANOTHER specialty gets the owner-approved sentence; if the customer agrees (any form of «أيوة») we hand him to Sono's customer service with
// links (a Page cannot open a Messenger thread with someone who never wrote to it, so: the Sono chat link with a ref code + the Sono WhatsApp link) and carry what we already know in the ref code.
export const OTHER_SPECIALTIES = [
  { key: "derm", label: "الجلدية", re: /جلدي|بشر[ةه]|حبوب|حب\s*الشباب|تساقط\s*الشعر|الشعر|قشر[ةه]/ },
  { key: "ortho", label: "العظام", re: /عظام|مفاصل|ركب[ةه]|غضروف|كسر/ },
  { key: "peds", label: "الأطفال", re: /اطفال|أطفال|طفل|رضيع|بيبي/ },
  { key: "gyn", label: "النساء والتوليد", re: /نساء|توليد|ولاد[ةه]|الحمل|حامل|سونار/ },
  { key: "internal", label: "الباطنة", re: /باطن[ةه]|سكر|ضغط|كبد|معد[ةه]|قولون/ },
  { key: "cardio", label: "القلب", re: /قلب|شرايين/ },
  { key: "eye", label: "العيون", re: /عيون|النظر|نظري|رمد|(?:^|\s)عين(?:\s|$)/ },
  { key: "ent", label: "الأنف والأذن والحنجرة", re: /انف|أنف|اذن|أذن|حنجر[ةه]|لوز|جيوب/ },
  { key: "dental", label: "الأسنان", re: /اسنان|أسنان|سنان|تقويم|زراع[ةه]|حشو/ },
  { key: "physio", label: "العلاج الطبيعي", re: /علاج\s*طبيع|فيزيو|تأهيل|تاهيل/ },
  { key: "laser", label: "الليزر", re: /ليزر|ازال[ةه]\s*الشعر|إزال[ةه]\s*الشعر/ },
  { key: "nutrition", label: "التغذية", re: /تغذي[ةه]|رجيم|دايت|تخسيس/ },
  { key: "psych", label: "النفسية والتخاطب", re: /نفسي|نفسية|تخاطب|سمع/ },
];
const NEURO_RE = /مخ|اعصاب|أعصاب|عصب|صداع|دوخ|صرع|تشنج|رعش[ةه]|تنميل|جلط[ةه]|شلل|ذاكر|نسيان|اغماء|إغماء/;
const ASK_RE = /عندكم|عايز|عاوز|محتاج|دكتور|عياد|كشف|حجز|احجز|اكشف|تخصص|بتعملوا|فيه|ممكن|سؤال|بكام|ازاي|اروح/;
export function detectOtherSpecialty(text) {
  const t = String(text ?? "");
  if (NEURO_RE.test(t) || !ASK_RE.test(t)) return null;
  return OTHER_SPECIALTIES.find((x) => x.re.test(t)) || null;
}
const YES_RE = /^(?:ايوه|أيوه|ايوة|أيوة|ايوا|أيوا|اه|آه|أه|ياريت|يا\s*ريت|تمام|موافق[ةه]?|اوك|أوك|اوكي|اوكيه|ok|okay|yes|y|ماشي|حاضر|طبعا|طبعاً|اكيد|أكيد|يلا|نعم|اتفضل|ابعت|ابعتلي|وصلني|اوصلني|وصّلني|عايز|عايزه|عاوز|عاوزه)(?:\s+(?:ياريت|يا\s*فندم|فندم|من\s*فضلك|لو\s*سمحت|ابعت|ابعتلي|ابعتلى|وصلني|وصّلني|اوصلني|ممكن|شكرا|شكراً|اللينك|الرابط|كده|اه|ايوه|أيوه|تمام))*$/i;
const NO_RE = /^(?:لا|لأ|لاء|لأء|لا\s*شكرا|لا\s*متشكر|مش\s*(?:عايز|عاوز|محتاج)|مفيش|خلاص|بعدين|مش\s*دلوقتي)/;
const SKIP_RE = /^(?:تخطي|تخطّي|مش\s*(?:عايز|عاوز)|لا|لأ|بعدين|skip)/i;
const cleanReply = (t) => String(t ?? "").replace(/[!.،,؟?🌿🙏👍]+/g, " ").replace(/\s+/g, " ").trim();
export const isConsent = (t) => YES_RE.test(cleanReply(t));
export const isRefusal = (t) => NO_RE.test(cleanReply(t));
const isSkip = (t) => SKIP_RE.test(cleanReply(t));
// ref code carried by the links: dd_<specialty key>_<phone digits | 0>  (a-z 0-9 _ only: Messenger ref and a WhatsApp text accept it)
export const makeRef = (key, phone) => `dd_${key}_${String(phone || "").replace(/\D/g, "") || "0"}`;
export function parseRef(ref) {
  const m = /^dd_([a-z]+)_(\d{0,15})$/.exec(String(ref ?? ""));
  if (!m) return null;
  const sp = OTHER_SPECIALTIES.find((x) => x.key === m[1]);
  if (!sp) return null;
  return { key: sp.key, label: sp.label, phone: m[2] && m[2] !== "0" ? "+" + m[2] : null };
}
export const SONO_WA = "https://wa.me/201010686264";
export function referralLinks(sonoPageId, sp, phone) {
  const ref = makeRef(sp.key, phone);
  return { ref, mme: sonoPageId ? `https://m.me/${sonoPageId}?ref=${ref}` : null,
    wa: `${SONO_WA}?text=${encodeURIComponent("أنا من صفحة د. دينا حسني وعايز أحجز في " + sp.label + (phone ? " — رقمي " + phone : ""))}` };
}


const HUMAN_RE = /(موظف|بشري|بني\s*ادم|بنى\s*ادم|حد\s*(يرد|يكلمني|يكلمنى)|كلموني|كلمونى|عايز\s*(اكلم|أكلم)|عايزة\s*(اكلم|أكلم)|خدمة\s*العملاء|مسؤول|مدير)/;
export const humanRequested = (t) => HUMAN_RE.test(String(t ?? ""));
export const isQuestion = (t) => /[؟?]|بكام|سعر|اسعار|أسعار|ايه|إيه|ازاي|إزاي|فين|عنوان|مواعيد|ميعاد|بتعملوا|عندكم/.test(String(t ?? ""));

export function extractName(text) {
  let t = String(text ?? "").trim().replace(/^(اسمي|اسمى|أنا|انا|الاسم)\s+/, "").trim();
  if (!t || t.length > 40 || /\d/.test(digits(t)) || isQuestion(t)) return null;
  if (t.split(/\s+/).length > 4) return null;
  if (extractService(t) && t.split(/\s+/).length > 2) return null;
  return t;
}


// A Facebook/Instagram profile name is used as the lead name only when it looks like a real person's name: 2–4 words, letters only
// (Arabic or Latin), no emoji/digits/symbols, not a generic placeholder. Single words and nicknames are still asked for.
const GENERIC_NAMES = /^(facebook|instagram|meta)\s+user$|^مستخدم\s+(فيسبوك|انستجرام|إنستجرام)$/i;
export function looksLikeRealName(raw) {
  const t = String(raw ?? "").replace(/\s+/g, " ").trim();
  if (t.length < 5 || t.length > 40 || GENERIC_NAMES.test(t)) return null;
  if (!/^[\u0621-\u064A\u0671A-Za-z][\u0621-\u064A\u0671A-Za-z'.\-\s]*$/.test(t)) return null;
  const words = t.split(" ");
  if (words.length < 2 || words.length > 4 || words.some((w) => w.replace(/[^\u0621-\u064A\u0671A-Za-z]/g, "").length < 2)) return null;
  return t;
}

const MSG = {
  greet: "أهلاً بحضرتك في مركز عيادات سونو التخصصية 🌿 أنا المساعد الآلي، هساعدك تحجز وزميلنا في الاستقبال هيأكد الميعاد معاك.",
  service: "حضرتك محتاج/ة أنهي خدمة؟ (علاج طبيعي، ليزر، أسنان، أو خدمة تانية)",
  name: "اسم حضرتك إيه؟",
  phone: "ممكن رقم موبايل حضرتك علشان زميلنا في الاستقبال يكلمك ويحجزلك الميعاد؟",
  reminder: "لو حابب زميلنا في الاستقبال يكلمك ويحجزلك الميعاد، ابعتلنا رقم موبايلك هنا 🌿",
  time: "إيه اليوم أو الوقت المناسب لحضرتك؟",
  unclear: "محتاج توضيح أكتر علشان أفهم حضرتك 🙏",
  unclear2: "هنحوّل حضرتك لزميل من فريقنا يكمل معاك 🙏",
  human: "تمام، زميل من فريقنا هيكمل معاك في أقرب وقت 🙏",
  medical: "وصلتنا رسالتك 🌿 فريقنا هيتواصل معاك في أقرب وقت يا فندم.",
  // a greeting (or a message after a long silence) starts fresh — never counted as a «didn't understand» and never a hand-off (owner 2026-12-18)
  welcome: "أهلاً وسهلاً بحضرتك في مركز عيادات سونو التخصصية 🌿 نقدر نساعد حضرتك إزاي؟",
  welcomeDrDina: "أهلاً وسهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. نقدر نساعد حضرتك إزاي؟",   // the Dr. Dina page greets as Dr. Dina's page, Sono as the Sono center
  greetDrDina: "أهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. أنا المساعد الآلي، هساعدك تحجز وزميلنا في الاستقبال هيأكد الميعاد معاك.",   // first contact on Dr. Dina's page (owner 2026-12-18)
  welcomeAgain: "أهلاً بحضرتك 🌿",
  // Dr. Dina page → Sono customer service referral (owner 2026-12-18)
  referral: "الصفحة دي لكشف المخ والأعصاب مع د. دينا حسني، لو محتاج تخصص تاني ممكن أوصلك خدمة عملاء مركز عيادات سونو التخصصية.",
  referral_phone: "ممكن رقم موبايل حضرتك علشان خدمة العملاء تكمل معاك؟ (لو مش عايز تكتبه قول «تخطّي»)",
  referralDone: "تمام 🌿 ده رابط الشات مع خدمة عملاء مركز عيادات سونو التخصصية، وبياناتك وصلتهم علشان ما يسألوش تاني:",
  referralWelcome: (label) => `أهلاً بحضرتك 🌿 تحويلة من د. دينا حسني، وهنكمل معاك بخصوص ${label}.`,
  referralDecline: "تمام يا فندم 🌿 لو احتجت أي حاجة تانية احنا في الخدمة.",
};
// the conversation counts as «stale» when the page's last message is older than this: a pending question («رقم موبايل حضرتك؟») is not continued
export const STALE_MS = 6 * 3600e3;
// a bot-created hand-off that nobody answered is reopened by a real request after this much quiet (a greeting or a request for a person reopens it at once)
export const REOPEN_MS = 30 * 60e3;
const GREETING_RE = /^(?:ال)?(?:سلام\s*عليكم(?:\s*ورحمة\s*الله(?:\s*وبركاته)?)?|السلام\s*عليكم|سلام|مساء\s*(?:ال)?(?:خير|نور|الفل)|صباح\s*(?:ال)?(?:خير|نور|الفل)|اهلا|أهلا|اهلاً|أهلاً|اهلين|أهلين|مرحبا|مرحباً|هاي|هلو|هالو|هلا|ازيك|إزيك|ازيكم|إزيكم|عامل\s*ايه|عاملين\s*ايه|(?:ايه|إيه)\s*(?:ال)?(?:اخبار|أخبار)(?:ك|كم)?|(?:ال)?(?:اخبار|أخبار)(?:ك|كم)(?:\s*(?:ايه|إيه))?|hello|hi|hey|good\s*(?:morning|evening))(?:\s+(?:يا\s+)?(?:دكتور(?:ة)?|فندم|حضرتك|بشمهندس|استاذ|أستاذ|جماعة|كلكم|بيكم|عليكم))?$/i;
// a short greeting and nothing else (no question / number / service / request)
export function isGreeting(text) {
  const t = String(text ?? "").replace(/[\u064B-\u065F\u0640]/g, "").replace(/[!.،,؟?🌿🙏❤️💙\s]+$/g, "").replace(/^[\s🌿🙏❤️💙]+/g, "").replace(/\s+/g, " ").trim();
  return !!t && t.length <= 40 && GREETING_RE.test(t);
}

// Hand-off wording (owner 2026-11-22: «ممكن نخليهم بدايل بدل رسالة واحدة»). The old single sentence was
// «شكراً لسؤال حضرتك 🌿 وكيل بشري من فريقنا هيكمل معاك في أقرب وقت.». These four were chosen by the owner; the variant is picked
// per conversation (stable for the same seed) so one person never sees two different wordings. Outside opening hours
// (10:00-24:00 Cairo since the owner's 2026-11-22 change) the owner's «بيرد من الساعة 10» wording is used instead.
export const HANDOFF_VARIANTS = [
  "وصلتنا رسالتك 🌿 فريقنا هيتواصل معاك في أقرب وقت يا فندم.",
  "حضرتك في أمان معانا 🌿 فريق الاستقبال هيراجع رسالتك ويرد عليك بنفسه.",
  "شكراً لتواصلك معانا 🌿 حد من فريق الاستقبال هيكمّل معاك في أقرب وقت.",
];
export const HANDOFF_AFTER_HOURS = "شكراً لتواصلك 🌿 فريق الاستقبال بيرد من الساعة 10 الصبح، وهيكلّمك أول ما نبدأ إن شاء الله.";

export function clinicOpen(now = new Date()) {
  const hour = Number(new Intl.DateTimeFormat("en-GB", { hour: "2-digit", hourCycle: "h23", timeZone: "Africa/Cairo" }).format(now));
  return hour >= 10;  // open 10:00 until midnight
}

export function handoffReply(ctx = {}) {
  if (!clinicOpen(ctx.now || new Date())) return HANDOFF_AFTER_HOURS;
  const seed = String(ctx.seed ?? Math.random());
  let h = 0;
  for (const ch of seed) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  return HANDOFF_VARIANTS[h % HANDOFF_VARIANTS.length];
}
export const MESSAGES = MSG;

const DEFAULT = { stage: "collecting", name: null, name_source: null, phone: null, service: null, preferred_time: null, expect: null, unclear: 0, handoff_reason: null };
const askOf = (expect) => MSG[expect] || null;

// Order (owner 2026-11-24): phone first (the reception needs it), then the name, then the time. The service is never asked:
// it comes from the text, or from ctx.defaultService (the Messenger ad is physiotherapy), so people don't stop at a pointless question.
function missing(s) {
  if (!s.phone) return "phone";
  if (!s.name) return "name";
  if (!s.preferred_time) return "time";
  return null;
}

// advance(state, text, { category, firstContact }) → { state, reply, handoff, alert, ready, infoReply, silent, passthrough }
// Sono page: a customer who arrives from Dr. Dina's page (ref code in the m.me link) starts with what Dr. Dina's flow already collected (specialty, phone) and is greeted by context.
export function advance(prev, text, ctx = {}) {
  if (ctx.referral && !prev) {
    const r = advanceCore({ service: ctx.referral.key, phone: ctx.referral.phone || null }, text, { ...ctx, firstContact: false });
    if (r.reply && !r.silent && !r.handoff && !r.passthrough) r.reply = MSG.referralWelcome(ctx.referral.label) + "\n" + r.reply;
    return r;
  }
  return advanceCore(prev, text, ctx);
}
function advanceCore(prev, text, ctx = {}) {
  const s = { ...DEFAULT, ...(prev || {}) };
  let reopened = false, restarted = false;
  const out = (extra) => ({ state: s, reply: null, handoff: null, alert: false, ready: false, leadNow: false, infoReply: false, silent: false, passthrough: false, reopened, restarted, referral: null, ...extra });
  const cat = ctx.category || "general";
  const t = String(text ?? "");
  if (s.stage === "handoff" || s.stage === "ready") {
    // REOPEN (owner 2026-12-18): an OFF-TOPIC hand-off must not silence a real customer for ever. A later message that is a real request (general / medical / emergency /
    // complaint, or «عايز موظف») continues the normal flow; another off-topic / thanks / spam line stays silent. An EMERGENCY breaks through any hand-off. Staff-owned hand-offs
    // (human / medical / complaint / unclear) stay silent as before.
    // FINISHED BOOKING («ready», check 2026-12-31): it used to swallow everything for ever, an emergency included. Now an emergency always breaks through, a complaint too unless a person is
    // already writing in the thread, and a real request after a long silence (STALE_MS) starts a new request, keeping the name and the number. Anything else stays silent (staff call him).
    const realReq = ["general", "medical_sensitive", "emergency", "complaint"].includes(cat) || humanRequested(t);
    const staff = !!ctx.staffReplied;   // a person already wrote in this thread after the hand-off: the bot stays out
    const offTopicHold = !staff && s.stage === "handoff" && s.handoff_reason === "off_topic" && realReq;
    // UNATTENDED BOT HAND-OFF (owner 2026-12-18, his own thread stayed silent for hours after a mistaken «unclear» hand-off): a hand-off the BOT created (unclear / off_topic) that nobody
    // picked up must not silence the customer for ever — a greeting, or a real request after >= 30 min of quiet, or a request for a person, starts the flow fresh. The customer's own «عايز موظف»
    // hand-off, medical / complaint / emergency hand-offs and anything staff already answered stay silent.
    const botHandoff = s.stage === "handoff" && (s.handoff_reason === "off_topic" || s.handoff_reason === "unclear");
    const unattended = !staff && botHandoff && ((Array.isArray(ctx.parts) && ctx.parts.length ? ctx.parts : [t]).every(isGreeting) || humanRequested(t) || (Number(ctx.gapMs) >= REOPEN_MS && realReq));
    const emergencyBreak = cat === "emergency";
    const complaintBreak = !staff && s.stage === "ready" && cat === "complaint";
    const again = !staff && s.stage === "ready" && !emergencyBreak && !complaintBreak && realReq && Number(ctx.gapMs) > STALE_MS;
    if (!offTopicHold && !unattended && !emergencyBreak && !complaintBreak && !again) return out({ silent: true });
    if (again) { s.expect = null; s.service = null; s.preferred_time = null; s.lead_id = null; restarted = true; }
    if (unattended && !offTopicHold) s.expect = null;
    s.stage = "collecting"; s.handoff_reason = null; s.unclear = 0; reopened = true;
  }
  const toHandoff = (reason, reply, alert = false) => { s.stage = "handoff"; s.handoff_reason = reason; return out({ handoff: reason, reply, alert }); };

  if (humanRequested(t)) return toHandoff("human", MSG.human);
  // Personal / romantic / off-topic (scope guard, 2026-12-17): ONE fixed neutral line, then the thread is a hand-off (silent bot) and staff are notified.
  if (cat === "off_topic") return toHandoff("off_topic", OFF_TOPIC_LINE);
  // DR. DINA PAGE → SONO CUSTOMER SERVICE (owner 2026-12-18): consent to the offer (any form of «أيوة») hands him over with the Sono chat / WhatsApp links and what we already know.
  if (ctx.brand === "dr_dina" && (s.expect === "referral" || s.expect === "referral_phone")) {
    const sp = OTHER_SPECIALTIES.find((x) => x.key === s.service);
    const lapse = () => { s.expect = null; if (sp) s.service = null; };
    if (!sp) lapse();
    else if (s.expect === "referral") {
      if (isConsent(t)) {
        if (!s.phone) { s.expect = "referral_phone"; return out({ reply: MSG.referral_phone }); }
      } else if (isRefusal(t)) { lapse(); return out({ reply: MSG.referralDecline }); }
      else lapse();
    } else {   // referral_phone: a number, or «تخطّي» (any other answer lets the offer lapse)
      const ph0 = extractPhone(t); if (ph0) s.phone = ph0;
      if (!ph0 && !isSkip(t)) lapse();
    }
    if (s.expect === "referral" || s.expect === "referral_phone") {   // → hand over
      const L = referralLinks(ctx.sonoPageId, sp, s.phone);
      s.expect = null; s.service = null; s.handoff_reason = "referral_sent";
      return out({ referral: { key: sp.key, label: sp.label, phone: s.phone, ref: L.ref }, reply: MSG.referralDone + "\n" + (L.mme ? L.mme + "\n" : "") + "أو على الواتساب:\n" + L.wa });
    }
  }
  // Another specialty asked on Dr. Dina's page: the owner-approved sentence, then wait for «أيوة»
  if (ctx.brand === "dr_dina" && cat !== "emergency" && cat !== "complaint" && cat !== "thanks" && cat !== "spam" && !s.expect) {
    const sp = detectOtherSpecialty(t);
    if (sp) { s.service = sp.key; s.expect = "referral"; return out({ reply: MSG.referral }); }
  }
  if (cat === "medical_sensitive") return toHandoff("medical", handoffReply(ctx));
  if (cat === "emergency") return toHandoff("emergency", null, true);   // caller sends the approved emergency template + red alert
  if (cat === "complaint") return toHandoff("complaint", null, true);   // caller sends the approved complaint template + red alert
  // FRESH START (owner 2026-12-18): a greeting, or any message after a long silence, must not continue a stale «waiting for your phone» state and must never count as
  // «didn't understand» / hand off. Greeting → welcome (keeping what we already know); inside a live booking exchange the pending question is repeated after the welcome.
  const stale = Number(ctx.gapMs) > STALE_MS;
  if (stale) s.unclear = 0;
  // every waiting message is a greeting / small talk (the customer may have written several while nobody answered)
  const parts = Array.isArray(ctx.parts) && ctx.parts.length ? ctx.parts : [t];
  if (!ctx.firstContact && parts.every(isGreeting)) {
    if (stale || !s.expect) { if (stale) s.expect = null; return out({ reply: ctx.brand === "dr_dina" ? MSG.welcomeDrDina : MSG.welcome }); }
    return out({ reply: MSG.welcomeAgain + "\n" + askOf(s.expect) });
  }

  if (cat === "thanks" || cat === "spam") return out({ passthrough: true });

  if (!s.name && ctx.profileName) { const pn = looksLikeRealName(ctx.profileName); if (pn) { s.name = pn; s.name_source = "facebook"; } }
  if (!s.service && ctx.defaultService) s.service = ctx.defaultService;
  let progress = false, phoneJustCaptured = false;
  const ph = extractPhone(t);
  if (ph && !s.phone) { s.phone = ph; progress = true; phoneJustCaptured = true; }
  const sv = extractService(t);
  // A service named in the text wins over the default (e.g. someone on the physio ad asking about laser).
  if (sv && (!s.service || (ctx.defaultService && s.service === ctx.defaultService && sv !== s.service))) { s.service = sv; progress = true; }
  // "منى 01012345678" in one message: take the name from what is left once the number is removed.
  if (phoneJustCaptured && !s.name) {
    const rest = digits(t).replace(/[+\d][\d\s\-().]{8,}/g, " ").replace(/\s+/g, " ").trim();
    const n = rest ? extractName(rest) : null;
    if (n) s.name = n;
  }
  // A name the customer types wins over the profile name ("اسمي …" at any point, or the answer to the name question).
  const said = t.match(/(?:اسمي|اسمى)\s+([^\n،,.؟?]+)/);
  if (said) { const n = extractName(said[1]); if (n) { s.name = n; s.name_source = null; progress = true; } }
  if (s.expect === "name" && (!s.name || s.name_source === "facebook")) { const n = extractName(t); if (n) { s.name = n; s.name_source = null; progress = true; } }
  if (s.expect === "time" && !s.preferred_time) {
    const clean = t.trim();
    if (clean && clean.length <= 140 && !ph && !isQuestion(clean)) { s.preferred_time = clean; progress = true; }
  }

  const q = isQuestion(t);
  if (progress) s.unclear = 0;
  else if (s.expect && !q) {
    s.unclear += 1;
    if (s.unclear >= 2) return toHandoff("unclear", MSG.unclear2);
    return out({ reply: MSG.unclear + "\n" + askOf(s.expect) });
  }

  const need = missing(s);
  if (!need) { s.stage = "ready"; s.expect = null; return out({ ready: true, leadNow: phoneJustCaptured && !s.lead_id, reply: `تمام يا ${s.name} 🌿 سجّلنا طلبك لـ${serviceLabel(s.service)}. زميلنا من الاستقبال هيتواصل مع حضرتك على رقمك لتأكيد الميعاد.` }); }
  s.expect = need;
  const question = askOf(need);
  const leadNow = phoneJustCaptured && !s.lead_id;   // the lead is created the moment the phone arrives, not at the end
  if (q && !progress) return out({ infoReply: true, reply: question });
  return out({ leadNow, reply: ctx.firstContact ? (ctx.brand === "dr_dina" ? MSG.greetDrDina : MSG.greet) + "\n" + question : question });
}
