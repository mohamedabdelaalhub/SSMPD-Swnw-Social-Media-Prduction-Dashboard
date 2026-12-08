// «✦ مساعد الاستقبال» — pure logic (no I/O), tested by tests/reception-assistant-edge.cjs.
// The model ONLY reads the staff member's sentence into fields (EXTRACT_SCHEMA). Everything that matters is decided here, from the
// staff member's own reception snapshot: which patient (by phone / file number / name — two of the same name are shown, never guessed),
// which doctor, service and price (the workspace service list), whether the time is free, which invoice and how much is due.
// The answer is a proposal: bullets (assumed values marked), warnings, and the exact payload for public.clinic_reception_assistant
// ('hold_book' / 'hold_collect'), which the screen sends with the staff member's token after «سجّل».

export type Row = Record<string, any>;
export type Snapshot = { patients?: Row[]; providers?: Row[]; services?: Row[]; availability?: Row[]; appointments?: Row[]; invoices?: Row[]; shifts?: Row[]; visits?: Row[]; orders?: Row[] };
export type Extract = {
  intent: "book" | "collect" | "cancel" | "reschedule" | "report_error" | "void_service" | "refund" | "unknown";
  patient_name: string | null; patient_phone: string | null; patient_file: string | null;
  doctor: string | null; department: string | null; service: string | null;
  day: string | null; time: string | null;
  source: string | null; payment_method: string | null; amount_said: number | null;
  // «فيزيتا شامل» (owner report 2026-12-08): the staff said «شامل» about Vezeeta — the 40% «فيزيتا شامل» discount of the booking screen
  vezeeta_inclusive?: boolean | null;
  // cancel / reschedule (owner 2026-12-08): the booking meant (old_day / old_time for a reschedule; day / time for a cancel), the reason,
  // and the booking the member picked from a list (never from the model)
  old_day?: string | null; old_time?: string | null; reason?: string | null; appointment_id?: string | null;
  // report_error / void_service (owner 2026-12-08): what is wrong in the staff's words; the service picked from a list (never the model)
  error_kind?: string | null; order_id?: string | null;
  // refund (owner 2026-12-08): money that already went back to the patient — from where, who paid, the doctor's fee on whom, the
  // transfer number; the case picked from a list (never the model)
  refund_from?: string | null; paid_by_name?: string | null; fee_on?: string | null; reference?: string | null; invoice_id?: string | null;
};
// what the screen «فلوس رجعت لمريض خلاص» itself serves THIS member (clinic_reception_refund_settlement 'cases' / 'options', as the user)
export type RefundCtx = { cases: Row[]; staff: Row[]; shifts: Row[] };
export type Bullet = { label: string; value: string; assumed?: boolean };
export type Proposal = {
  ok: true; kind: "book" | "collect" | "cancel" | "reschedule" | "report_error" | "void_service" | "refund" | "unknown"; ready: boolean; reply: string;
  bullets: Bullet[]; warnings: string[]; missing: string[];
  candidates: { id: string; name: string; file_no: string; phone: string; last_visit?: string | null }[];
  alternatives: { starts_at: string; label: string }[];
  bookings?: { id: string; label: string; pick?: "appointment" | "order" | "invoice" }[];
  action: "hold_book" | "hold_collect" | "hold_cancel" | "hold_reschedule" | "hold_report" | "hold_void" | "hold_refund" | null; payload: Row | null;
  // «فيزيتا شامل»: the booking carries the 40% discount; the page asks the Vezeeta SMS (never sent to the model) before «نفّذ»
  need_sms?: boolean;
};

export const SOURCES: Record<string, string> = {
  "فيسبوك": "facebook", "فيس": "facebook", "انستجرام": "instagram", "انستا": "instagram",
  "تليفون": "phone", "تلفون": "phone", "مكالمه": "phone", "واتساب": "whatsapp", "واتس": "whatsapp",
  "فيزيتا": "vezeeta", "اكشف": "akshef", "كلينيدو": "clinidu", "الموقع": "website", "موقع": "website",
  "حضور": "walk_in", "مباشر": "walk_in", "ترشيح": "referral", "نادي": "club", "نقابه": "syndicate", "تحويل من دكتور": "doctor_referral", "محول من دكتور": "doctor_referral",
};
export const METHODS: Record<string, string> = { "كاش": "cash", "نقدي": "cash", "فيزا": "pos", "كارت": "pos", "بوس": "pos", "تحويل": "bank", "بنك": "bank", "انستاباي": "instapay", "محفظه": "wallet", "فودافون": "wallet" };
const METHOD_AR: Record<string, string> = { cash: "كاش", pos: "فيزا", bank: "تحويل بنكي", instapay: "إنستاباي", wallet: "محفظة" };
const SOURCE_AR: Record<string, string> = { facebook: "فيسبوك", instagram: "إنستجرام", referral: "ترشيح", club: "نادي", syndicate: "نقابة", phone: "حجز تليفون", whatsapp: "واتساب", vezeeta: "فيزيتا", akshef: "اكشف", clinidu: "كلينيدو", website: "حجز من الموقع", walk_in: "حضور مباشر", doctor_referral: "تحويل من دكتور" };

export const EXTRACT_SCHEMA = {
  type: "object", additionalProperties: false,
  required: ["intent", "patient_name", "patient_phone", "patient_file", "doctor", "department", "service", "day", "time", "source", "payment_method", "amount_said", "old_day", "old_time", "reason", "error_kind", "refund_from", "paid_by_name", "fee_on", "reference", "vezeeta_inclusive"],
  properties: {
    intent: { type: "string", enum: ["book", "collect", "cancel", "reschedule", "report_error", "void_service", "refund", "unknown"] },
    patient_name: { type: ["string", "null"] }, patient_phone: { type: ["string", "null"] }, patient_file: { type: ["string", "null"] },
    doctor: { type: ["string", "null"] }, department: { type: ["string", "null"] }, service: { type: ["string", "null"] },
    day: { type: ["string", "null"], description: "today | tomorrow | after_tomorrow | YYYY-MM-DD | an Arabic weekday name, exactly as said" },
    time: { type: ["string", "null"], description: "HH:MM 24h; «5» in the evening = 17:00, «الصبح» = morning" },
    source: { type: ["string", "null"], description: "the word the staff used for where the patient came from (فيسبوك، تليفون…)" },
    payment_method: { type: ["string", "null"] }, amount_said: { type: ["number", "null"] },
    old_day: { type: ["string", "null"], description: "reschedule only: the day of the booking being moved, as said" },
    old_time: { type: ["string", "null"], description: "reschedule only: the time of the booking being moved, HH:MM 24h" },
    reason: { type: ["string", "null"], description: "cancel / void_service: why; report_error: what happened — in the staff's words" },
    error_kind: { type: ["string", "null"], description: "report_error: what is wrong, as said (سعر، خصم، نقابة، مصدر، خدمة، دوا، دافع…)" },
    refund_from: { type: ["string", "null"], description: "refund only: where the money came from, as said (درج ورديتي، من جيبي، إنستا باي، تحويل بنكي…)" },
    paid_by_name: { type: ["string", "null"], description: "refund only: who handed the money, as said; «أنا» / not said = null" },
    fee_on: { type: ["string", "null"], description: "refund only: the doctor's fee on whom, as said (على المركز / على الدكتور)" },
    reference: { type: ["string", "null"], description: "refund only: the InstaPay / bank transfer number, as said" },
    vezeeta_inclusive: { type: ["boolean", "null"], description: "true only when the staff said «شامل» about Vezeeta («فيزيتا شامل»); otherwise null" },
  },
};

// a follow-up typed while a request is open in the chat keeps that request (owner report 2026-12-08: «مازن جي من فيزيتا شامل» after the
// time buttons got the general help text): the page sends the draft's kind; a follow-up the model could not place stays that request
const DRAFT_KINDS = ["book", "collect", "cancel", "reschedule", "report_error", "void_service", "refund"];
export function withDraft(ex: Extract, draftIntent?: unknown): Extract {
  const k = String(draftIntent || "");
  return ex.intent === "unknown" && DRAFT_KINDS.includes(k) ? { ...ex, intent: k as Extract["intent"] } : ex;
}

export const SYSTEM = [
  "أنت بتقرأ جملة موظف استقبال في مركز عيادات وبتطلّع منها الحقول بس — مش بتقرر ولا بتحجز ولا بتحصّل.",
  "intent: book لو عايز يحجز ميعاد، collect لو عايز يحصّل فلوس من مريض، cancel لو عايز يلغي حجز، reschedule لو عايز يغيّر ميعاد حجز (أو الدكتور / الخدمة قبل الحضور)، report_error لو بيبلّغ عن غلطة في زيارة (سعر غلط، خصم ناقص، نقابة/تعاقد، مصدر غلط، دافع غلط، خدمة أو دوا غلط)، void_service لو عايز يلغي خدمة من زيارة المريض، refund لو بيسجّل فلوس رجعت لمريض خلاص، unknown لأي حاجة تانية.",
  "report_error: error_kind = نوع الغلطة زي ما اتقال، reason = اللي حصل بالتفصيل. void_service: service = الخدمة اللي هتتلغي، reason = السبب.",
  "refund لو فلوس رجعت لمريض خلاص (المريض أخد فلوسه): amount_said = المبلغ اللي رجع، day / time = امتى اتدفع، refund_from = اتدفع منين، paid_by_name = مين اللي دفع لو حد غير المتكلم، reason = السبب، fee_on = الأتعاب على مين، reference = رقم التحويل، service = الخدمة لو اتقالت.",
  "cancel: day / time = ميعاد الحجز اللي هيتلغي لو اتقال، reason = السبب زي ما اتقال. reschedule: old_day / old_time = الميعاد القديم لو اتقال، day / time = الميعاد الجديد، doctor / service = الجديد لو اتغيّر بس.",
  "«حجز باسم X» أو «باسم X»: اسم المريض هو X — كلمة «باسم» هنا معناها «بالاسم» ومش جزء من الاسم.",
  "اكتب كل حقل زي ما الموظف قاله بالظبط. أي حاجة ماتقالتش = null. ممنوع تخمّن اسم أو دكتور أو سعر أو ميعاد.",
  "الأرقام اللي على شكل [PHONE_1] أو [FILE_1] حطها زي ما هي في patient_phone / patient_file.",
  "الوقت بصيغة 24 ساعة: «5 العصر/المغرب/بالليل» = 17:00، «10 الصبح» = 10:00، «5» لوحدها في مركز عيادات = 17:00.",
  "لو الجملة فيها « — »: اللي قبلها طلب لسه ما خلصش، واللي بعدها تكملة لنفس الطلب من الموظف (مش طلب جديد): خلّي الـintent وكل الحقول اللي قبلها زي ما هي، وحدّث بس اللي التكملة قالته (المصدر، الميعاد، الخدمة، الدفع…). لو التكملة قالت ميعاد جديد هو اللي يتحسب.",
  "اسم في أول التكملة من غير أي فعل حجز (زي «مازن جي من فيزيتا» أو «يا مازن …») ده اسم الموظف أو حد بيتكلم معاه — تجاهله، ماتحطهوش اسم المريض. «جي من X» / «جاي من X» = المصدر X.",
  "«فيزيتا شامل» أو «شامل» مع فيزيتا: source = «فيزيتا» و vezeeta_inclusive = true.",
].join("\n");

export function fold(v: unknown): string {
  return String(v ?? "").toLowerCase()
    .replace(/[ً-ْـ]/g, "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي")
    .replace(/[٠-٩]/g, (d) => String("٠١٢٣٤٥٦٧٨٩".indexOf(d))).replace(/^(د|دكتور|دكتوره)[\.\s]+/, "").replace(/\s+/g, " ").trim();
}
export function digits(v: unknown): string {
  return String(v ?? "").replace(/[٠-٩]/g, (d) => String("٠١٢٣٤٥٦٧٨٩".indexOf(d))).replace(/\D/g, "").replace(/^0020/, "0").replace(/^20(?=1\d{9}$)/, "0");
}
export function maskPhone(p: unknown): string { const d = digits(p); return d.length >= 7 ? d.slice(0, 4) + "****" + d.slice(-3) : "—"; }
// inside an Arabic sentence the masked number keeps its left-to-right order (a Unicode isolate, invisible)
const ltr = (v: string) => "\u2066" + v + "\u2069";

// phones, file numbers and national ids leave the sentence as placeholders before the model sees it; the server keeps the map
export function redactMessage(text: string): { text: string; map: Record<string, string> } {
  const map: Record<string, string> = {}; let p = 0, f = 0;
  let t = String(text || "").replace(/[٠-٩]/g, (d) => String("٠١٢٣٤٥٦٧٨٩".indexOf(d)));
  t = t.replace(/\bP-\d{4}-\d{3,}\b|\bF-\d+\b/gi, (m) => { const k = `[FILE_${++f}]`; map[k] = m; return k; });
  t = t.replace(/(?:\+?20|0020)?\s?0?1[0125](?:[\s-]?\d){8}\b|\b\d{14}\b/g, (m) => { const k = `[PHONE_${++p}]`; map[k] = m; return k; });
  return { text: t.slice(0, 600), map };
}
const restore = (v: string | null, map: Record<string, string>) => (v ? String(v).replace(/\[(PHONE|FILE)_\d+\]/g, (k) => map[k] || "") : v);

// ---- time (Africa/Cairo) ----
export function cairoDay(d: Date): string { return new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit" }).format(d); }
function cairoOffsetMinutes(day: string): number {
  const probe = new Date(day + "T12:00:00Z");
  const h = +new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Cairo", hour: "2-digit", hour12: false }).format(probe);
  return (h - 12) * 60;
}
export function cairoISO(day: string, hhmm: string): string {
  const [h, m] = hhmm.split(":").map(Number);
  return new Date(Date.parse(day + "T00:00:00Z") + (h * 60 + m - cairoOffsetMinutes(day)) * 60000).toISOString();
}
const WEEK = ["الاحد", "الاتنين", "الثلاثاء", "الاربعاء", "الخميس", "الجمعه", "السبت"];
export function resolveDay(said: string | null, now: Date): string | null {
  if (!said) return null; const s = fold(said), today = cairoDay(now);
  const add = (n: number) => cairoDay(new Date(Date.parse(today + "T12:00:00Z") + n * 86400000));
  if (/^\d{4}-\d{2}-\d{2}$/.test(said)) return said;
  if (s === "today" || s.includes("النهارده") || s.includes("اليوم")) return today;
  if (s === "after_tomorrow" || s.includes("بعد بكره") || s.includes("بعد بكرا")) return add(2);
  if (s === "tomorrow" || s.includes("بكره") || s.includes("بكرا") || s.includes("غدا")) return add(1);
  const wd = WEEK.findIndex((w) => s.includes(w) || s.includes(w.replace("الاتنين", "الاثنين")));
  if (wd >= 0) { const cur = new Date(Date.parse(today + "T12:00:00Z")).getUTCDay(); return add(((wd - cur + 7) % 7) || 7); }
  return null;
}
export function dayLabel(day: string): string {
  return new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "UTC", weekday: "long", day: "numeric", month: "numeric" }).format(new Date(day + "T12:00:00Z"));
}
export function timeLabel(iso: string): string {
  return new Intl.DateTimeFormat("ar-EG-u-nu-latn", { timeZone: "Africa/Cairo", hour: "numeric", minute: "2-digit" }).format(new Date(iso));
}

// ---- matching ----
// select-search rules (owner report 2026-12-08: «محمد عبدالعال» not found): أ/إ/آ = ا, ة = ه, ى = ي, no diacritics, AND spaces
// ignored («عبد العال» = «عبدالعال»). The list = the workspace's patients + the archive files found for this sentence
// (clinic_reception_patient_lookup, index.ts) — a file appears once.
export const nameKey = (v: unknown) => fold(v).replace(/ /g, "");
export function matchPatients(snap: Snapshot, ex: Extract): Row[] {
  const ps = (snap.patients || []);
  const ph = digits(ex.patient_phone), fl = String(ex.patient_file || "").trim().toLowerCase();
  if (fl) { const hit = ps.filter((p) => String(p.file_no || "").toLowerCase() === fl); if (hit.length) return hit; }
  if (ph.length >= 10) { const hit = ps.filter((p) => digits(p.phone) === ph); if (hit.length) { const n = nameKey(ex.patient_name); const byName = n ? hit.filter((p) => nameKey(p.name).includes(n)) : []; return byName.length ? byName : hit; } }
  const byWords = (name: string) => {
    const n = fold(name); if (n.length < 2) return [];
    const k = n.replace(/ /g, ""), words = n.split(" ").map((w) => w.replace(/ /g, "")).filter(Boolean);
    // every file with all the words, the exact spelling first (a longer name like «محمد عبدالعال حسن» is still offered)
    const all = ps.filter((p) => { const pn = nameKey(p.name); return words.every((w) => pn.includes(w)); });
    return all.filter((p) => nameKey(p.name) === k).concat(all.filter((p) => nameKey(p.name) !== k)).slice(0, 8);
  };
  const said = String(ex.patient_name || "");
  const hit = byWords(said);
  // «حجز باسم محمد …»: «باسم» is the word «by the name», not part of the name (unless a file really is called «باسم …»)
  if (!hit.length && /^\s*باسم\s+/.test(said)) return byWords(said.replace(/^\s*باسم\s+/, ""));
  return hit;
}
export function matchProvider(snap: Snapshot, ex: Extract): Row[] {
  const ps = (snap.providers || []).filter((p) => p.active !== false);
  const d = fold(ex.doctor);
  if (d.length >= 2) { const words = d.split(" "); return ps.filter((p) => { const n = fold(p.name); return words.every((w) => n.includes(w)); }); }
  const dep = fold(ex.department); if (dep.length >= 2) return ps.filter((p) => fold(p.department).includes(dep));
  return [];
}
export function matchService(snap: Snapshot, ex: Extract, provider: Row | null): { service: Row | null; assumed: boolean; options: Row[] } {
  const ss = (snap.services || []).filter((s) => s.active !== false && (!provider || s.department === provider.department));
  const q = fold(ex.service);
  if (q.length >= 2) {
    const words = q.split(" ");
    const hits = ss.filter((s) => { const n = fold(s.name); return words.every((w) => n.includes(w)); });
    return { service: hits.length === 1 ? hits[0] : null, assumed: false, options: hits.slice(0, 6) };
  }
  const consult = ss.filter((s) => fold(s.name).startsWith("كشف"));
  return { service: consult.length === 1 ? consult[0] : null, assumed: consult.length === 1, options: consult.slice(0, 6) };
}
function overlaps(snap: Snapshot, provider: string, s: number, e: number, patient?: string): string | null {
  for (const a of snap.appointments || []) {
    if (["cancelled", "no_show"].includes(a.status)) continue;
    const as = Date.parse(a.starts_at), ae = Date.parse(a.ends_at);
    if (a.provider_id === provider && as < e && ae > s) return "doctor";
    if (patient && a.patient_id === patient && as < e && ae > s) return "patient";
  }
  return null;
}
export function slotFree(snap: Snapshot, provider: string, startISO: string, minutes: number, patient?: string): "free" | "no_hours" | "busy" | "past" {
  const s = Date.parse(startISO), e = s + minutes * 60000;
  if (s < Date.now() - 5 * 60000) return "past";
  const inHours = (snap.availability || []).some((v) => v.provider_id === provider && Date.parse(v.starts_at) <= s && Date.parse(v.ends_at) >= e);
  if (!inHours) return "no_hours";
  return overlaps(snap, provider, s, e, patient) ? "busy" : "free";
}
export function nearestFree(snap: Snapshot, provider: string, fromISO: string, minutes: number, limit = 2): string[] {
  const out: string[] = []; const start = Date.parse(fromISO);
  const wins = (snap.availability || []).filter((v) => v.provider_id === provider && Date.parse(v.ends_at) > start).sort((a, b) => Date.parse(a.starts_at) - Date.parse(b.starts_at));
  for (const v of wins) {
    for (let t = Math.max(Date.parse(v.starts_at), start); t + minutes * 60000 <= Date.parse(v.ends_at); t += 15 * 60000) {
      if (t < Date.now()) continue;
      if (!overlaps(snap, provider, t, t + minutes * 60000)) { out.push(new Date(t).toISOString()); t += minutes * 60000 - 15 * 60000; }
      if (out.length >= limit) return out;
    }
  }
  return out;
}
export function wordMap(said: string | null, table: Record<string, string>): string | null {
  if (!said) return null; const s = fold(said);
  if (Object.values(table).includes(s)) return s;
  for (const [w, v] of Object.entries(table)) if (s.includes(fold(w))) return v;
  return null;
}
const money = (n: number) => (Math.round(n * 100) / 100).toFixed(2).replace(/\.00$/, "") + " ج.م";
const openInvoices = (snap: Snapshot, patient: string) => (snap.invoices || []).filter((i) => i.patient_id === patient && Number(i.due) > 0);
function lastVisit(snap: Snapshot, patient: string): string | null {
  const a = (snap.appointments || []).filter((x) => x.patient_id === patient && x.status === "completed").map((x) => x.starts_at).sort().pop();
  return a ? cairoDay(new Date(a)) : null;
}

// ---- the proposal ----
export function propose(raw: Extract, snap: Snapshot, map: Record<string, string>, me: string, now = new Date(), can: { book: boolean; collect: boolean; cancel?: boolean; reschedule?: boolean; report?: boolean; void?: boolean; refund?: boolean } = { book: true, collect: true }, refund?: RefundCtx): Proposal {
  const ex: Extract = { ...raw, patient_phone: restore(raw.patient_phone, map), patient_file: restore(raw.patient_file, map) };
  const base: Proposal = { ok: true, kind: ex.intent, ready: false, reply: "", bullets: [], warnings: [], missing: [], candidates: [], alternatives: [], action: null, payload: null };
  // what the server allows THIS member (clinic_reception_assistant 'can'): nothing the RPC would refuse is proposed
  if (ex.intent === "collect" && !can.collect) return { ...base, reply: "حسابك مالوش صلاحية التحصيل — التحصيل من الخزنة أو الحسابات." };
  if (ex.intent === "book" && !can.book) return { ...base, reply: "حسابك مالوش صلاحية الحجز." };
  if ((ex.intent === "cancel" || ex.intent === "reschedule") && !(can[ex.intent] ?? can.book)) return { ...base, reply: "حسابك مالوش صلاحية تعديل الحجوزات." };
  if (ex.intent === "report_error" && can.report === false) return { ...base, reply: "حسابك مالوش صلاحية البلاغات." };
  if (ex.intent === "void_service" && can.void === false) return { ...base, reply: "حسابك مالوش صلاحية إلغاء الخدمات." };
  if (ex.intent === "refund" && !can.refund) return { ...base, reply: "حسابك مالوش صلاحية تسجيل الاسترداد." };
  if (ex.intent === "unknown") return { ...base, reply: "أقدر أساعدك في حجز ميعاد، تحصيل فلوس، إلغاء حجز، تغيير ميعاد، بلاغ غلطة، إلغاء خدمة، أو تسجيل فلوس رجعت لمريض. اكتب مثلاً: «احجز لمنى تجربة كشف جلدية بكرة 5 مع د. أحمد، جاية من فيسبوك» أو «ألغي حجز منى تجربة بكرة عشان اعتذرت» أو «في غلطة في سعر منى تجربة النهارده — الخصم ناقص»." };

  // patient
  const pats = matchPatients(snap, ex);
  if (pats.length > 1) return { ...base, reply: `فيه ${pats.length} مرضى بنفس الاسم — اختر المريض:`, candidates: pats.map((p) => ({ id: p.id || p.archive_patient_id, name: p.name, file_no: p.file_no, phone: maskPhone(p.phone), last_visit: lastVisit(snap, p.id) })) };
  let pat = pats[0] || null;
  // owner 2026-12-08 «اشتغل على اللي ما بيعملوش ده وخليه يعمله»: no file at all for a booking → a NEW file (the booking screen's
  // own patients-create, from the page) — the one question is the mobile number; then «نفّذ» makes the file and books
  const newName = String(ex.patient_name || "").replace(/^\s*باسم\s+/, "").trim();
  if (!pat && ex.intent === "book" && newName.length >= 3 && !ex.patient_file) {
    const ph = digits(ex.patient_phone);
    pat = { id: null, new: true, name: newName, file_no: "ملف جديد", phone: ph.length >= 10 ? ph : "" };
  }
  if (!pat) return { ...base, reply: ex.patient_name || ex.patient_phone || ex.patient_file ? "مالقيتش ملف للمريض ده — اكتب رقم الملف أو تليفون المريض." : "اكتب اسم المريض أو تليفونه أو رقم الملف.", missing: ["patient"] };
  const who = pat.new ? `ملف جديد — ${pat.name}${pat.phone ? " — " + ltr(maskPhone(pat.phone)) : ""}` : `${pat.name} — ${pat.file_no}${pat.phone ? " — " + ltr(maskPhone(pat.phone)) : ""}`;
  const olds = pat.id ? openInvoices(snap, pat.id) : [];

  if (ex.intent === "cancel" || ex.intent === "reschedule") return changeBooking(ex, snap, pat, who, base, now);
  if (ex.intent === "report_error" || ex.intent === "void_service") return fixVisit(ex, snap, pat, who, base, now);
  if (ex.intent === "refund") return refundCase(ex, pat, who, base, now, me, refund || { cases: [], staff: [], shifts: [] });

  if (ex.intent === "collect") {
    const b: Bullet[] = [{ label: "المريض", value: who }];
    if (!olds.length) return { ...base, reply: "مفيش فاتورة مفتوحة على المريض ده.", bullets: b };
    if (olds.length > 1) b.push({ label: "الفواتير المفتوحة", value: olds.map((i) => `${i.description || "فاتورة"} (${money(+i.due)})`).join("، ") });
    const inv = olds.sort((a, b2) => String(b2.created_at || "").localeCompare(String(a.created_at || "")))[0];
    const due = Number(inv.due), said = ex.amount_said != null ? Number(ex.amount_said) : null;
    const method = wordMap(ex.payment_method, METHODS); const amount = said != null && said > 0 && said < due ? said : due;
    const warnings: string[] = [];
    if (said != null && said > due) warnings.push(`الفاتورة بـ${money(due)} مش ${money(said)}.`);
    else if (said != null && said < due) warnings.push(`الفاتورة بـ${money(due)} — هتحصّل ${money(said)} بس (جزء).`);
    if (olds.length > 1) warnings.push(`عند المريض ${olds.length} فواتير مفتوحة — ده تحصيل الأحدث بس.`);
    b.push({ label: "الفاتورة", value: `${inv.description || "فاتورة"} — ${money(due)}` });
    b.push({ label: "المبلغ", value: money(amount), assumed: said == null });
    b.push({ label: "الطريقة", value: METHOD_AR[method || "cash"], assumed: !method });
    const shift = (snap.shifts || []).find((s) => s.cashier_id === me && s.status === "open");
    const m = method || "cash";
    if ((m === "cash" || m === "pos") && !shift) warnings.push("مفيش وردية مفتوحة باسمك — افتح ورديتك قبل التأكيد.");
    if (m !== "cash") warnings.push("التحصيل ده محتاج رقم مرجع (والصورة لو محفظة/إنستاباي) — اكتبه في الخانة قبل «نفّذ».");
    return { ...base, ready: true, reply: "تفاصيل التحصيل قبل التسجيل:", bullets: b, warnings,
      action: "hold_collect", payload: { invoice_id: inv.id, amount: String(amount), method: m, shift_id: shift ? shift.id : null } };
  }

  // booking
  const b: Bullet[] = [{ label: "المريض", value: pat.new && !pat.phone ? `مالقيتش ملف باسم «${pat.name}» — اكتب رقم موبايل المريض وأنا أعمله ملف جديد وأحجز` : who }];
  const missing: string[] = [], warnings: string[] = [];
  if (pat.new && !pat.phone) missing.push("phone");
  // a file with NO phone — an archive file not attached yet, or a reception copy whose phone is '' — can't be booked without one
  // (live dry-runs 2026-12-08): ask it once; it goes on the reception's copy only (the archive file is not edited)
  const saidPhone = digits(ex.patient_phone), noPhone = !pat.new && !!(pat.id || pat.archive_patient_id) && !digits(pat.phone);
  if (noPhone) {
    if (/^01[0125]\d{8}$/.test(saidPhone)) b[0] = { label: "المريض", value: `${pat.name} — ${pat.file_no} — الموبايل ${ltr(maskPhone(saidPhone))} (هيتسجّل في الاستقبال بس — ملف الأرشيف مش هيتعدّل)` };
    else { missing.push("phone"); b[0] = { label: "المريض", value: `${pat.name} — ${pat.file_no} — الملف مالوش تليفون: اكتب رقم موبايل المريض` }; }
  }
  const provs = matchProvider(snap, ex);
  let prov: Row | null = provs.length === 1 ? provs[0] : null;
  if (provs.length > 1) { missing.push("doctor"); b.push({ label: "الدكتور", value: "اختر الطبيب: " + provs.slice(0, 5).map((p) => p.name).join("، ") }); }
  else if (!prov) { missing.push("doctor"); b.push({ label: "الدكتور", value: ex.doctor ? `مالقيتش «${ex.doctor}»` : "اكتب اسم الطبيب" }); }
  const sv = matchService(snap, ex, prov);
  if (sv.service) b.push({ label: "الخدمة", value: `${sv.service.name} — ${money(+sv.service.price)}`, assumed: sv.assumed });
  else { missing.push("service"); b.push({ label: "الخدمة", value: sv.options.length ? "اختر الخدمة: " + sv.options.map((s) => s.name).join("، ") : (ex.service ? `مالقيتش «${ex.service}» عند الطبيب ده` : "اكتب الخدمة المطلوبة") }); }
  if (sv.service && sv.service.supplies_included) warnings.push(`«${sv.service.name}» خدمة شاملة المستلزمات — مفيش مستلزمات هتتحسب عليها.`);
  const day = resolveDay(ex.day, now); const hhmm = ex.time && /^\d{1,2}:\d{2}$/.test(ex.time) ? ex.time.padStart(5, "0") : null;
  let starts: string | null = null;
  if (!day || !hhmm) { missing.push("time"); b.push({ label: "الميعاد", value: !day ? "اكتب اليوم" : "اكتب الساعة" }); }
  else {
    starts = cairoISO(day, hhmm);
    const mins = sv.service ? Number(sv.service.minutes) || 15 : 15;
    let st = prov ? slotFree(snap, prov.id, starts, mins, pat.id || undefined) : "free", evening = "", handled = false;
    // owner 2026-12-08: «اليوم الساعة 11» said at 5 pm — 11 in the morning is gone: it means 11 at night if the doctor works then
    const h = +hhmm.slice(0, 2);
    if (st === "past" && day === cairoDay(now) && h >= 1 && h < 12) {
      const pm = cairoISO(day, String(h + 12).padStart(2, "0") + hhmm.slice(2)), st2 = prov ? slotFree(snap, prov.id, pm, mins, pat.id || undefined) : "free";
      if (st2 === "free") { starts = pm; st = st2; evening = ` (${h} الصبح عدّت — فهمتها ${h} بالليل)`; }
      else if (prov) {
        const soon = new Date(Math.ceil((now.getTime() + 10 * 60000) / 900000) * 900000).toISOString();   // the next quarter hour, ≥ 10 min ahead
        const alt = nearestFree(snap, prov.id, soon, mins);
        warnings.push(`الساعة ${h} الصبح عدّت، و${prov.name} ${st2 === "no_hours" ? "مش موجود" : "مش فاضي"} الساعة ${h} بالليل` + (alt.length ? " — أقرب ميعاد فاضي " + alt.map((a) => `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}`).join(" أو ") + "." : "."));
        base.alternatives = alt.map((a) => ({ starts_at: a, label: `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}` }));
        handled = true;
      }
    }
    b.push({ label: "الميعاد", value: `${dayLabel(cairoDay(new Date(starts)))} — ${timeLabel(starts)}${st === "free" && prov && !handled ? " (فاضي ✓)" : ""}${evening}` });
    if (handled) { missing.push("time"); starts = null; }
    else if (prov && st !== "free") {
      const alt = nearestFree(snap, prov.id, starts, mins);
      warnings.push((st === "no_hours" ? `${prov.name} مش موجود في الميعاد ده` : st === "past" ? "الميعاد ده عدّى" : "الميعاد ده محجوز") + (alt.length ? " — أقرب ميعاد فاضي " + alt.map((a) => `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}`).join(" أو ") + "." : "."));
      base.alternatives = alt.map((a) => ({ starts_at: a, label: `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}` }));
      missing.push("time"); starts = null;
    }
  }
  if (prov) b.splice(1, 0, { label: "الدكتور", value: prov.name });
  const vzIncl = ex.vezeeta_inclusive === true;
  const source = wordMap(ex.source, SOURCES) || (vzIncl ? "vezeeta" : null);
  if (!source) { missing.push("source"); b.push({ label: "المصدر", value: "اكتب مصدر الحجز (فيسبوك، تليفون، فيزيتا…)" }); }
  else if (source === "doctor_referral") { missing.push("source"); b.push({ label: "المصدر", value: "تحويل من دكتور — اختار الدكتور المحوِّل من «حجز موعد»" }); }
  else b.push({ label: "المصدر", value: SOURCE_AR[source] || source });
  // «فيزيتا شامل» (owner 2026-12-08: «اشتغل على اللي ما بيعملوش ده وخليه يعمله»): the booking screen's «خصم ← فيزيتا شامل» — 40%, proved
  // by the Vezeeta SMS. The booking carries discount_kind / discount_percent exactly as the screen sends them; the page asks the SMS in
  // the input line (it stays in the page — never sent to the model) and adds it as discount_proof_text; the server checks it with the
  // screen's own rule (clinic_reception.vezeeta_sms_ok: Shamel + Hadayek El-Ahram + the patient's phone) in the same «نفّذ».
  const needSms = vzIncl && source === "vezeeta";
  if (needSms) b.push({ label: "الخصم", value: `فيزيتا شامل ${ltr("40%")} — برسالة فيزيتا (SMS)` });
  const method = wordMap(ex.payment_method, METHODS);
  b.push({ label: "الدفع", value: METHOD_AR[method || "cash"], assumed: !method });
  if (olds.length) { const sum = olds.reduce((s, i) => s + Number(i.due), 0); warnings.unshift(`عند ${pat.name} ${olds.length > 1 ? olds.length + " فواتير مفتوحة" : "فاتورة قديمة مفتوحة"} بـ${money(sum)}.`); }
  const ready = !missing.length && !!prov && !!sv.service && !!starts && !!source;
  return { ...base, ready, reply: ready ? "تفاصيل الحجز قبل التسجيل:" : "محتاج البيانات دي كمان:", bullets: b, warnings, missing,
    action: ready ? "hold_book" : null,
    need_sms: ready && needSms ? true : undefined,
    payload: ready ? { booking: { patient_id: pat.id || null, archive_patient_id: !pat.id && pat.archive_patient_id ? pat.archive_patient_id : undefined,
      patient_phone: noPhone ? saidPhone : undefined, provider_id: prov!.id, service_id: sv.service!.id, starts_at: starts, source, source_evidence: "patient",
      ...(needSms ? { discount_kind: "vezeeta", discount_percent: 40 } : {}) },
      new_patient: pat.new ? { full_name: pat.name, phone: pat.phone } : undefined } : null };
}

// ---- cancel / reschedule a booking (owner 2026-12-08) ----
const hhmmOf = (iso: string) => new Intl.DateTimeFormat("en-GB", { timeZone: "Africa/Cairo", hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(iso));
function bookingLabel(snap: Snapshot, a: Row, prov?: Row | null, svc?: Row | null): string {
  const p = prov || (snap.providers || []).find((x) => x.id === a.provider_id), s = svc || (snap.services || []).find((x) => x.id === a.service_id);
  return [s ? s.name : (a.service_name || "حجز"), p ? p.name : null, `${dayLabel(cairoDay(new Date(a.starts_at)))} ${timeLabel(a.starts_at)}`].filter(Boolean).join(" — ");
}
function changeBooking(ex: Extract, snap: Snapshot, pat: Row, who: string, base: Proposal, now: Date): Proposal {
  const kind = ex.intent as "cancel" | "reschedule";
  const upcoming = (snap.appointments || []).filter((a) => a.patient_id === pat.id && a.status === "booked" && Date.parse(a.starts_at) > now.getTime() - 3600000)
    .sort((a, b) => Date.parse(a.starts_at) - Date.parse(b.starts_at));
  let list = upcoming;
  if (ex.appointment_id) list = upcoming.filter((a) => a.id === ex.appointment_id);
  else {
    const d = resolveDay(kind === "cancel" ? ex.day : (ex.old_day ?? null), now), t = kind === "cancel" ? ex.time : (ex.old_time ?? null);
    if (d) list = list.filter((a) => cairoDay(new Date(a.starts_at)) === d);
    if (t && /^\d{1,2}:\d{2}$/.test(t) && list.length > 1) list = list.filter((a) => hhmmOf(a.starts_at) === t.padStart(5, "0"));
  }
  const pick = (xs: Row[]) => xs.map((a) => ({ id: a.id, label: bookingLabel(snap, a) }));
  if (!upcoming.length) return { ...base, reply: `مفيش حجز جاي لـ${pat.name}.`, bullets: [{ label: "المريض", value: who }] };
  if (!list.length) return { ...base, reply: kind === "cancel" ? "مالقيتش حجز في الميعاد ده — اختر الحجز المراد إلغاؤه:" : "مالقيتش حجز في الميعاد ده — اختر الحجز المراد تعديله:", bookings: pick(upcoming) };
  if (list.length > 1) return { ...base, reply: kind === "cancel" ? "اختر الحجز المراد إلغاؤه:" : "اختر الحجز المراد تعديله:", bookings: pick(list) };
  const ap = list[0], b: Bullet[] = [{ label: "المريض", value: who }], missing: string[] = [], warnings: string[] = [];
  if (kind === "cancel") {
    b.push({ label: "الحجز", value: bookingLabel(snap, ap) });
    const why = (ex.reason || "").trim();
    if (why.length >= 3) b.push({ label: "السبب", value: why }); else { missing.push("reason"); b.push({ label: "السبب", value: "اكتب سبب الإلغاء" }); }
    b.push({ label: "الاعتماد", value: "مش محتاج — بيتلغي على طول" });
    const ready = !missing.length;
    return { ...base, ready, reply: ready ? "تفاصيل الإلغاء قبل التسجيل:" : "محتاج البيانات دي كمان:", bullets: b, missing, warnings,
      action: ready ? "hold_cancel" : null, payload: ready ? { appointment_id: ap.id, reason: why } : null };
  }
  // reschedule: new doctor / service only if said; new day = said, else the same day; new time = said
  const provs = ex.doctor ? matchProvider(snap, ex) : [];
  const prov = provs.length === 1 ? provs[0] : (snap.providers || []).find((x) => x.id === ap.provider_id) || null;
  if (ex.doctor && provs.length !== 1) { missing.push("doctor"); warnings.push(provs.length > 1 ? "اختر الطبيب: " + provs.slice(0, 5).map((p) => p.name).join("، ") : `مالقيتش «${ex.doctor}»`); }
  let svc = (snap.services || []).find((x) => x.id === ap.service_id) || null;
  if (ex.service) { const sv = matchService(snap, ex, prov); if (sv.service) svc = sv.service; else { missing.push("service"); warnings.push(`مالقيتش «${ex.service}» عند الطبيب ده`); } }
  const day = resolveDay(ex.day, now) || (ex.time ? cairoDay(new Date(ap.starts_at)) : null);
  const hhmm = ex.time && /^\d{1,2}:\d{2}$/.test(ex.time) ? ex.time.padStart(5, "0") : null;
  b.push({ label: "قبل", value: bookingLabel(snap, ap) });
  let starts: string | null = null;
  if (!day || !hhmm) { missing.push("time"); b.push({ label: "بعد", value: "الميعاد الجديد إمتى؟ (اليوم والساعة)" }); }
  else {
    starts = cairoISO(day, hhmm);
    const others: Snapshot = { ...snap, appointments: (snap.appointments || []).filter((a) => a.id !== ap.id) };
    const mins = svc ? Number(svc.minutes) || 15 : 15;
    const st = prov ? slotFree(others, prov.id, starts, mins, pat.id) : "free";
    b.push({ label: "بعد", value: bookingLabel(snap, { ...ap, starts_at: starts }, prov, svc) + (st === "free" ? " (فاضي ✓)" : "") });
    if (prov && st !== "free") {
      const alt = nearestFree(others, prov.id, starts, mins);
      warnings.push((st === "no_hours" ? `${prov.name} مش موجود في الميعاد ده` : st === "past" ? "الميعاد ده عدّى" : "الميعاد ده محجوز") + (alt.length ? " — أقرب ميعاد فاضي " + alt.map((a) => `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}`).join(" أو ") + "." : "."));
      base.alternatives = alt.map((a) => ({ starts_at: a, label: `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}` }));
      missing.push("time"); starts = null;
    }
  }
  b.push({ label: "الاعتماد", value: "مش محتاج — الميعاد بيتغيّر على طول" });
  const ready = !missing.length && !!starts;
  return { ...base, ready, reply: ready ? "تفاصيل التعديل قبل التسجيل:" : "محتاج البيانات دي كمان:", bullets: b, missing, warnings,
    action: ready ? "hold_reschedule" : null,
    payload: ready ? { appointment_id: ap.id, booking: { starts_at: starts, provider_id: prov && prov.id !== ap.provider_id ? prov.id : null, service_id: svc && svc.id !== ap.service_id ? svc.id : null } } : null };
}

// ---- mistake report / service cancel on a visit (owner 2026-12-08) ----
export const ERROR_KINDS: Record<string, string> = { "سعر": "price", "خصم": "price", "نقابه": "price", "تعاقد": "price", "كوبون": "price", "مبلغ": "price",
  "مصدر": "source", "خدمه": "service", "كشف": "service", "دوا": "medicine", "دواء": "medicine", "علاج": "medicine", "دافع": "other", "جهه": "other", "تامين": "other" };
const KIND_AR: Record<string, string> = { price: "سعر / خصم غلط", source: "مصدر الحجز غلط", service: "خدمة غلط", medicine: "دوا غلط", other: "غلطة تانية" };
function fixVisit(ex: Extract, snap: Snapshot, pat: Row, who: string, base: Proposal, now: Date): Proposal {
  const today = cairoDay(now);
  const visits = (snap.visits || []).filter((v) => v.patient_id === pat.id && cairoDay(new Date(v.opened_at || now)) === today);
  const apOf = (v: Row) => (snap.appointments || []).find((a) => a.id === v.appointment_id);
  const withAppt = visits.filter((v) => apOf(v));
  if (!withAppt.length) return { ...base, reply: `مالقيتش زيارة النهارده لـ${pat.name} — البلاغ وإلغاء الخدمة على زيارة المريض وصل فيها.`, bullets: [{ label: "المريض", value: who }] };
  const why = (ex.reason || "").trim(), b: Bullet[] = [{ label: "المريض", value: who }], missing: string[] = [];
  if (ex.intent === "report_error") {
    let list = withAppt; if (ex.appointment_id) list = list.filter((v) => v.appointment_id === ex.appointment_id);
    if (list.length > 1 || !list.length) return { ...base, reply: "اختر الحالة المراد الإبلاغ عنها:", bookings: withAppt.map((v) => ({ id: v.appointment_id, label: bookingLabel(snap, apOf(v)!), pick: "appointment" as const })) };
    const ap = apOf(list[0])!;
    const kind = wordMap(ex.error_kind || null, ERROR_KINDS) || (ex.error_kind ? "other" : null);
    b.push({ label: "الزيارة", value: bookingLabel(snap, ap) });
    if (kind) b.push({ label: "نوع الغلطة", value: KIND_AR[kind] + (ex.error_kind && kind === "other" ? ` (${ex.error_kind})` : "") }); else { missing.push("kind"); b.push({ label: "نوع الغلطة", value: "حدّد نوع الغلطة (سعر، خصم، مصدر، خدمة، دوا، دافع)" }); }
    const desc = why || (ex.error_kind || "");
    if (desc.length >= 5) b.push({ label: "اللي حصل", value: desc }); else { missing.push("reason"); b.push({ label: "اللي حصل", value: "اكتب اللي حصل في جملة" }); }
    b.push({ label: "الاعتماد", value: "الحسابات بتراجع وتصلّح، والمدير المالي بيعتمد — مفيش حاجة بتتغيّر من الاستقبال" });
    const ready = !missing.length;
    return { ...base, ready, reply: ready ? "تفاصيل البلاغ قبل إرساله للحسابات:" : "محتاج البيانات دي كمان:", bullets: b, missing,
      action: ready ? "hold_report" : null, payload: ready ? { appointment_id: ap.id, kind, description: desc } : null };
  }
  // void_service: the visit's services (not cancelled)
  const ids = new Set(withAppt.map((v) => v.id));
  const svcName = (o: Row) => (o.snapshot && o.snapshot.name) || ((snap.services || []).find((s) => s.id === o.service_id) || {}).name || "خدمة";
  let orders = (snap.orders || []).filter((o) => ids.has(o.visit_id) && o.status !== "cancelled");
  if (ex.order_id) orders = orders.filter((o) => o.id === ex.order_id);
  else if (ex.service) { const f = fold(ex.service), m = orders.filter((o) => fold(svcName(o)).includes(f) || f.includes(fold(svcName(o)))); if (m.length) orders = m; }
  if (!orders.length) return { ...base, reply: "مالقيتش خدمة في زيارة النهارده.", bullets: [{ label: "المريض", value: who }] };
  const lab = (o: Row) => `${svcName(o)} — ${o.status === "completed" ? "اتنفذت" : "لسه ما اتنفذتش"}`;
  if (orders.length > 1) return { ...base, reply: "اختر الخدمة المراد إلغاؤها:", bookings: orders.map((o) => ({ id: o.id, label: lab(o), pick: "order" as const })) };
  const o = orders[0], done = o.status === "completed";
  b.push({ label: "الخدمة", value: lab(o) });
  if (why.length >= 3) b.push({ label: "السبب", value: why }); else { missing.push("reason"); b.push({ label: "السبب", value: "اكتب سبب الإلغاء" }); }
  b.push({ label: "اللي هيحصل", value: done ? "بلاغ للحسابات إن الخدمة دي تتلغي — هما اللي بيلغوها ويظبطوا الفاتورة" : "الخدمة بتتلغي من الزيارة على طول (زي «إلغاء الطلب»)" });
  b.push({ label: "الاعتماد", value: done ? "الحسابات بتصلّح والمدير المالي بيعتمد" : "مش محتاج — لسه ما اتنفذتش" });
  const ready = !missing.length;
  return { ...base, ready, reply: ready ? (done ? "تفاصيل طلب إلغاء الخدمة قبل إرساله:" : "تفاصيل إلغاء الخدمة قبل التسجيل:") : "محتاج البيانات دي كمان:", bullets: b, missing,
    action: ready ? "hold_void" : null, payload: ready ? { order_id: o.id, reason: why } : null };
}

// ---- a refund that already left (owner 2026-12-08) — the same «فلوس رجعت لمريض خلاص — سجّلها» (20261207850000) ----
export const CHANNELS: Record<string, string> = { "درج": "shift", "ورديه": "shift", "الخزنه": "shift", "كاش": "shift", "جيب": "pocket", "انستا": "instapay",
  "انستاباي": "instapay", "تحويل": "bank", "بنك": "bank" };
const CHANNEL_AR: Record<string, string> = { shift: "درج وردية", pocket: "من جيب", instapay: "إنستا باي", bank: "تحويل بنكي" };
export const REFUND_REASONS: Record<string, string> = { "شكوي": "service", "خدمه": "service", "مش عاجب": "service", "مكانش كويس": "service", "سعر": "price", "غالي": "price",
  "انتظار": "wait", "استني": "wait", "اتاخر": "wait", "اتأخر": "wait", "طول": "wait" };
const REASON_AR: Record<string, string> = { service: "شكوى من الخدمة", price: "السعر", wait: "الانتظار", other: "غيره" };
export function pastDay(said: string | null, now: Date): string | null {
  if (!said) return null; const s = fold(said), today = cairoDay(now);
  const add = (n: number) => cairoDay(new Date(Date.parse(today + "T12:00:00Z") + n * 86400000));
  if (/^\d{4}-\d{2}-\d{2}$/.test(said)) return said;
  if (s === "today" || s.includes("النهارده") || s.includes("اليوم") || s.includes("دلوقتي")) return today;
  if (s.includes("اول امبارح")) return add(-2);
  if (s === "yesterday" || s.includes("امبارح") || s.includes("امس")) return add(-1);
  const wd = WEEK.findIndex((w) => s.includes(w) || s.includes(w.replace("الاتنين", "الاثنين")));
  if (wd >= 0) { const cur = new Date(Date.parse(today + "T12:00:00Z")).getUTCDay(); return add(-((cur - wd + 7) % 7)); }
  return null;
}
function refundCase(ex: Extract, pat: Row, who: string, base: Proposal, now: Date, me: string, ctx: RefundCtx): Proposal {
  const b: Bullet[] = [{ label: "المريض", value: who }], missing: string[] = [], warnings: string[] = [];
  let cases = (ctx.cases || []).filter((c) => String(c.file_no || "") === String(pat.file_no || "") && Number(c.paid) > 0);
  if (ex.invoice_id) cases = cases.filter((c) => c.invoice_id === ex.invoice_id);
  else if (ex.service) { const f = fold(ex.service), m = cases.filter((c) => fold(c.service).includes(f) || f.includes(fold(c.service))); if (m.length) cases = m; }
  if (!cases.length) return { ...base, reply: `مالقيتش حالة مدفوعة لـ${pat.name} في آخر 60 يوم — الاسترداد على فاتورة خدمة اتدفعت.`, bullets: b };
  const lab = (c: Row) => `${c.reference} — ${c.service || "خدمة"}${c.doctor ? " — " + c.doctor : ""} — مدفوع ${money(+c.paid)} — ${dayLabel(cairoDay(new Date(c.created_at)))}`;
  if (cases.length > 1) return { ...base, reply: "اختر الحالة المراد الاسترداد لها:", bullets: b, bookings: cases.slice(0, 8).map((c) => ({ id: c.invoice_id, label: lab(c), pick: "invoice" as const })) };
  const c = cases[0];
  b.push({ label: "الحالة", value: lab(c) });
  const amt = ex.amount_said != null ? Number(ex.amount_said) : null;
  if (amt != null && amt > 0) {
    b.push({ label: "المبلغ اللي رجع", value: money(amt) });
    if (amt > Number(c.paid)) warnings.push(`المريض دافع ${money(+c.paid)} بس على الحالة دي — مينفعش يرجع أكتر من كده.`);
  } else { missing.push("amount"); b.push({ label: "المبلغ اللي رجع", value: "اكتب المبلغ اللي رجع" }); }
  // when (never in the future), who, from where
  const day = pastDay(ex.day, now) || (ex.time ? cairoDay(now) : null);
  const hhmm = ex.time && /^\d{1,2}:\d{2}$/.test(ex.time) ? ex.time.padStart(5, "0") : null;
  let paidAt: string | null = null;
  if (!day || !hhmm) { missing.push("paid_at"); b.push({ label: "امتى اتدفع", value: !day ? "اكتب اليوم والساعة اللي اتدفع فيهم (النهارده، امبارح…)" : "اكتب الساعة" }); }
  else {
    paidAt = cairoISO(day, hhmm);
    if (Date.parse(paidAt) > now.getTime() + 5 * 60000) { missing.push("paid_at"); b.push({ label: "امتى اتدفع", value: `${dayLabel(day)} ${timeLabel(paidAt)} لسه ماجاش — اكتب الوقت اللي اتدفع فيه فعلاً` }); paidAt = null; }
    else b.push({ label: "امتى اتدفع", value: `${dayLabel(day)} — ${timeLabel(paidAt)}` });
  }
  const staff = (ctx.staff || []);
  let payer: Row | null = null;
  const pn = fold(ex.paid_by_name);
  if (!pn || pn === "انا") payer = staff.find((x) => x.id === me) || { id: me, name: "إنت" };
  else {
    const hits = staff.filter((x) => pn.split(" ").every((w) => fold(x.name).includes(w)));
    if (hits.length === 1) payer = hits[0];
    else { missing.push("paid_by"); b.push({ label: "مين اللي دفع", value: hits.length ? "اختر الموظف: " + hits.slice(0, 5).map((x) => x.name).join("، ") : `مالقيتش «${ex.paid_by_name}» في الموظفين` }); }
  }
  if (payer) b.push({ label: "مين اللي دفع", value: payer.name + (payer.id === me ? " (إنت)" : ""), assumed: !pn });
  const ch = wordMap(ex.refund_from || null, CHANNELS);
  let shiftId: string | null = null;
  const ref = (ex.reference || "").trim();
  if (!ch) { missing.push("channel"); b.push({ label: "اتدفع منين", value: "حدّد: درج الوردية، من جيب موظف، إنستا باي، أو تحويل بنكي" }); }
  else if (ch === "shift") {
    const sh = payer ? (ctx.shifts || []).find((x) => x.cashier_id === payer!.id) : null;
    if (!sh) { missing.push("channel"); b.push({ label: "اتدفع منين", value: `مفيش درج مفتوح باسم ${payer ? payer.name : "اللي دفع"} — الوردية المقفولة ما بتتعدلش. لو اتدفع من جيبه قول «من جيبه» وتبقى عهدة تترجعله` }); }
    else { shiftId = sh.id; b.push({ label: "اتدفع منين", value: `درج وردية ${sh.owner || payer!.name}${sh.register ? " — " + sh.register : ""} — المتوقّع في الدرج بيقل بالمبلغ بعد الاعتماد` }); }
  } else if (ch === "pocket") b.push({ label: "اتدفع منين", value: `من جيب ${payer ? payer.name : "اللي دفع"} — بتتسجل عهدة على المركز والحسابات بترجّعها له بإيصال` });
  else if (ref.length < 2) { missing.push("reference"); b.push({ label: "اتدفع منين", value: `${CHANNEL_AR[ch]} — اكتب رقم العملية` }); }
  else b.push({ label: "اتدفع منين", value: `${CHANNEL_AR[ch]} — رقم العملية ${ref}` });
  const why = (ex.reason || "").trim();
  const rk = wordMap(why || null, REFUND_REASONS) || "other";
  if (why.length >= 5) b.push({ label: "السبب", value: fold(why).includes(fold(REASON_AR[rk])) ? why : `${why} (${REASON_AR[rk]})` }); else { missing.push("reason"); b.push({ label: "السبب", value: "اكتب سبب الاسترداد (شكوى من الخدمة، السعر، الانتظار…)" }); }
  const f = fold(ex.fee_on);
  const fee = f.includes("مركز") ? "center" : (f.includes("دكتور") || f.includes("طبيب")) ? "doctor" : null;
  if (fee === "center") b.push({ label: "الأتعاب على مين", value: "المركز يتحمّل بالكامل — أتعاب الطبيب على الحالة دي ما بتتلغيش" });
  else if (fee === "doctor") b.push({ label: "الأتعاب على مين", value: "تتحصّل من الطبيب — نصيبه بيتلغي بنسبة الاسترداد، واللي كان اتصرف له منها بيتسجل مديونية عليه بالحالة والسبب" });
  else { missing.push("fee_policy"); b.push({ label: "الأتعاب على مين", value: "حدّد: المركز يتحمّل، أو تتحصّل من الطبيب" }); }
  b.push({ label: "اللي هيحصل", value: "بيروح للاعتماد كإشعار دائن — مفيش أي رقم بيتغيّر قبل الاعتماد، وبعده كل حاجة بتتسجل بتاريخ يوم الاعتماد" });
  b.push({ label: "الاعتماد", value: "المدير المالي بيعتمد أو يرفض — اللي سجّل الطلب ما يعتمدوش" });
  const ready = !missing.length && !!payer && !!paidAt && !!fee && !!ch && amt != null && amt > 0;
  return { ...base, ready, reply: ready ? "تفاصيل الاسترداد قبل إرساله للاعتماد:" : "محتاج البيانات دي كمان:", bullets: b, warnings, missing,
    action: ready ? "hold_refund" : null,
    payload: ready ? { invoice_id: c.invoice_id, amount: String(amt), paid_at: paidAt, paid_by: payer!.id, channel: ch, shift_id: shiftId,
      reference: ch === "instapay" || ch === "bank" ? ref : null, reason_kind: rk, reason: why, fee_policy: fee } : null };
}
