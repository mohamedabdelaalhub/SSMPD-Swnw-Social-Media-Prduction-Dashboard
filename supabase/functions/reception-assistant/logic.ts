// «✦ مساعد الاستقبال» — pure logic (no I/O), tested by tests/reception-assistant-edge.cjs.
// The model ONLY reads the staff member's sentence into fields (EXTRACT_SCHEMA). Everything that matters is decided here, from the
// staff member's own reception snapshot: which patient (by phone / file number / name — two of the same name are shown, never guessed),
// which doctor, service and price (the workspace service list), whether the time is free, which invoice and how much is due.
// The answer is a proposal: bullets (assumed values marked), warnings, and the exact payload for public.clinic_reception_assistant
// ('hold_book' / 'hold_collect'), which the screen sends with the staff member's token after «سجّل».

export type Row = Record<string, any>;
export type Snapshot = { patients?: Row[]; providers?: Row[]; services?: Row[]; availability?: Row[]; appointments?: Row[]; invoices?: Row[]; shifts?: Row[]; visits?: Row[]; orders?: Row[] };
export type Extract = {
  intent: "book" | "collect" | "cancel" | "reschedule" | "report_error" | "void_service" | "unknown";
  patient_name: string | null; patient_phone: string | null; patient_file: string | null;
  doctor: string | null; department: string | null; service: string | null;
  day: string | null; time: string | null;
  source: string | null; payment_method: string | null; amount_said: number | null;
  // cancel / reschedule (owner 2026-12-08): the booking meant (old_day / old_time for a reschedule; day / time for a cancel), the reason,
  // and the booking the member picked from a list (never from the model)
  old_day?: string | null; old_time?: string | null; reason?: string | null; appointment_id?: string | null;
  // report_error / void_service (owner 2026-12-08): what is wrong in the staff's words; the service picked from a list (never the model)
  error_kind?: string | null; order_id?: string | null;
};
export type Bullet = { label: string; value: string; assumed?: boolean };
export type Proposal = {
  ok: true; kind: "book" | "collect" | "cancel" | "reschedule" | "report_error" | "void_service" | "unknown"; ready: boolean; reply: string;
  bullets: Bullet[]; warnings: string[]; missing: string[];
  candidates: { id: string; name: string; file_no: string; phone: string; last_visit?: string | null }[];
  alternatives: { starts_at: string; label: string }[];
  bookings?: { id: string; label: string; pick?: "appointment" | "order" }[];
  action: "hold_book" | "hold_collect" | "hold_cancel" | "hold_reschedule" | "hold_report" | "hold_void" | null; payload: Row | null;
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
  required: ["intent", "patient_name", "patient_phone", "patient_file", "doctor", "department", "service", "day", "time", "source", "payment_method", "amount_said", "old_day", "old_time", "reason", "error_kind"],
  properties: {
    intent: { type: "string", enum: ["book", "collect", "cancel", "reschedule", "report_error", "void_service", "unknown"] },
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
  },
};

export const SYSTEM = [
  "أنت بتقرأ جملة موظف استقبال في مركز عيادات وبتطلّع منها الحقول بس — مش بتقرر ولا بتحجز ولا بتحصّل.",
  "intent: book لو عايز يحجز ميعاد، collect لو عايز يحصّل فلوس من مريض، cancel لو عايز يلغي حجز، reschedule لو عايز يغيّر ميعاد حجز (أو الدكتور / الخدمة قبل الحضور)، report_error لو بيبلّغ عن غلطة في زيارة (سعر غلط، خصم ناقص، نقابة/تعاقد، مصدر غلط، دافع غلط، خدمة أو دوا غلط)، void_service لو عايز يلغي خدمة من زيارة المريض، unknown لأي حاجة تانية.",
  "report_error: error_kind = نوع الغلطة زي ما اتقال، reason = اللي حصل بالتفصيل. void_service: service = الخدمة اللي هتتلغي، reason = السبب.",
  "cancel: day / time = ميعاد الحجز اللي هيتلغي لو اتقال، reason = السبب زي ما اتقال. reschedule: old_day / old_time = الميعاد القديم لو اتقال، day / time = الميعاد الجديد، doctor / service = الجديد لو اتغيّر بس.",
  "اكتب كل حقل زي ما الموظف قاله بالظبط. أي حاجة ماتقالتش = null. ممنوع تخمّن اسم أو دكتور أو سعر أو ميعاد.",
  "الأرقام اللي على شكل [PHONE_1] أو [FILE_1] حطها زي ما هي في patient_phone / patient_file.",
  "الوقت بصيغة 24 ساعة: «5 العصر/المغرب/بالليل» = 17:00، «10 الصبح» = 10:00، «5» لوحدها في مركز عيادات = 17:00.",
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
export function matchPatients(snap: Snapshot, ex: Extract): Row[] {
  const ps = (snap.patients || []);
  const ph = digits(ex.patient_phone), fl = String(ex.patient_file || "").trim().toLowerCase();
  if (fl) { const hit = ps.filter((p) => String(p.file_no || "").toLowerCase() === fl); if (hit.length) return hit; }
  if (ph.length >= 10) { const hit = ps.filter((p) => digits(p.phone) === ph); if (hit.length) { const n = fold(ex.patient_name); const byName = n ? hit.filter((p) => fold(p.name).includes(n)) : []; return byName.length ? byName : hit; } }
  const n = fold(ex.patient_name); if (n.length < 2) return [];
  const words = n.split(" ");
  const exact = ps.filter((p) => fold(p.name) === n); if (exact.length) return exact;
  return ps.filter((p) => { const pn = fold(p.name); return words.every((w) => pn.includes(w)); }).slice(0, 8);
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
export function propose(raw: Extract, snap: Snapshot, map: Record<string, string>, me: string, now = new Date(), can: { book: boolean; collect: boolean; cancel?: boolean; reschedule?: boolean; report?: boolean; void?: boolean } = { book: true, collect: true }): Proposal {
  const ex: Extract = { ...raw, patient_phone: restore(raw.patient_phone, map), patient_file: restore(raw.patient_file, map) };
  const base: Proposal = { ok: true, kind: ex.intent, ready: false, reply: "", bullets: [], warnings: [], missing: [], candidates: [], alternatives: [], action: null, payload: null };
  // what the server allows THIS member (clinic_reception_assistant 'can'): nothing the RPC would refuse is proposed
  if (ex.intent === "collect" && !can.collect) return { ...base, reply: "الحساب ده مالوش صلاحية التحصيل — التحصيل من الخزنة أو الحسابات." };
  if (ex.intent === "book" && !can.book) return { ...base, reply: "الحساب ده مالوش صلاحية الحجز." };
  if ((ex.intent === "cancel" || ex.intent === "reschedule") && !(can[ex.intent] ?? can.book)) return { ...base, reply: "الحساب ده مالوش صلاحية تعديل الحجوزات." };
  if (ex.intent === "report_error" && can.report === false) return { ...base, reply: "الحساب ده مالوش صلاحية البلاغات." };
  if (ex.intent === "void_service" && can.void === false) return { ...base, reply: "الحساب ده مالوش صلاحية إلغاء الخدمات." };
  if (ex.intent === "unknown") return { ...base, reply: "أقدر أساعدك في حجز ميعاد، تحصيل فلوس، إلغاء حجز، تغيير ميعاد، بلاغ غلطة، أو إلغاء خدمة. اكتب مثلاً: «احجز لمنى تجربة كشف جلدية بكرة 5 مع د. أحمد، جاية من فيسبوك» أو «ألغي حجز منى تجربة بكرة عشان اعتذرت» أو «في غلطة في سعر منى تجربة النهارده — الخصم ناقص»." };

  // patient
  const pats = matchPatients(snap, ex);
  if (pats.length > 1) return { ...base, reply: `لقيت ${pats.length} بنفس الاسم — اختار الصح:`, candidates: pats.map((p) => ({ id: p.id, name: p.name, file_no: p.file_no, phone: maskPhone(p.phone), last_visit: lastVisit(snap, p.id) })) };
  const pat = pats[0] || null;
  if (!pat) return { ...base, reply: ex.patient_name || ex.patient_phone || ex.patient_file ? "مالقيتش ملف للمريض ده. ابحث عنه في «بحث في أرشيف المرضى» أو اعمله ملف الأول." : "مين المريض؟ (الاسم أو التليفون أو رقم الملف)", missing: ["patient"] };
  const who = `${pat.name} — ${pat.file_no}${pat.phone ? " — " + maskPhone(pat.phone) : ""}`;
  const olds = openInvoices(snap, pat.id);

  if (ex.intent === "cancel" || ex.intent === "reschedule") return changeBooking(ex, snap, pat, who, base, now);
  if (ex.intent === "report_error" || ex.intent === "void_service") return fixVisit(ex, snap, pat, who, base, now);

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
    if (m !== "cash") warnings.push("التحصيل ده محتاج رقم مرجع (والصورة لو محفظة/إنستاباي) قبل «أكّد».");
    return { ...base, ready: true, reply: "دي تفاصيل التحصيل اللي هسجّله:", bullets: b, warnings,
      action: "hold_collect", payload: { invoice_id: inv.id, amount: String(amount), method: m, shift_id: shift ? shift.id : null } };
  }

  // booking
  const b: Bullet[] = [{ label: "المريض", value: who }];
  const missing: string[] = [], warnings: string[] = [];
  const provs = matchProvider(snap, ex);
  let prov: Row | null = provs.length === 1 ? provs[0] : null;
  if (provs.length > 1) { missing.push("doctor"); b.push({ label: "الدكتور", value: "مين فيهم؟ " + provs.slice(0, 5).map((p) => p.name).join("، ") }); }
  else if (!prov) { missing.push("doctor"); b.push({ label: "الدكتور", value: ex.doctor ? `مالقيتش «${ex.doctor}»` : "مين الدكتور؟" }); }
  const sv = matchService(snap, ex, prov);
  if (sv.service) b.push({ label: "الخدمة", value: `${sv.service.name} — ${money(+sv.service.price)}`, assumed: sv.assumed });
  else { missing.push("service"); b.push({ label: "الخدمة", value: sv.options.length ? "أنهي فيهم؟ " + sv.options.map((s) => s.name).join("، ") : (ex.service ? `مالقيتش «${ex.service}» عند الدكتور ده` : "إيه الخدمة؟") }); }
  if (sv.service && sv.service.supplies_included) warnings.push(`«${sv.service.name}» خدمة شاملة المستلزمات — مفيش مستلزمات هتتحسب عليها.`);
  const day = resolveDay(ex.day, now); const hhmm = ex.time && /^\d{1,2}:\d{2}$/.test(ex.time) ? ex.time.padStart(5, "0") : null;
  let starts: string | null = null;
  if (!day || !hhmm) { missing.push("time"); b.push({ label: "الميعاد", value: !day ? "أنهي يوم؟" : "الساعة كام؟" }); }
  else {
    starts = cairoISO(day, hhmm);
    const mins = sv.service ? Number(sv.service.minutes) || 15 : 15;
    const st = prov ? slotFree(snap, prov.id, starts, mins, pat.id) : "free";
    b.push({ label: "الميعاد", value: `${dayLabel(day)} — ${timeLabel(starts)}${st === "free" && prov ? " (فاضي ✓)" : ""}` });
    if (prov && st !== "free") {
      const alt = nearestFree(snap, prov.id, starts, mins);
      warnings.push((st === "no_hours" ? `${prov.name} مش موجود في الميعاد ده` : st === "past" ? "الميعاد ده عدّى" : "الميعاد ده محجوز") + (alt.length ? " — أقرب ميعاد فاضي " + alt.map((a) => `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}`).join(" أو ") + "." : "."));
      base.alternatives = alt.map((a) => ({ starts_at: a, label: `${dayLabel(cairoDay(new Date(a)))} ${timeLabel(a)}` }));
      missing.push("time"); starts = null;
    }
  }
  if (prov) b.splice(1, 0, { label: "الدكتور", value: prov.name });
  const source = wordMap(ex.source, SOURCES);
  if (!source) { missing.push("source"); b.push({ label: "المصدر", value: "المريض جه منين؟ (فيسبوك، تليفون، فيزيتا…)" }); }
  else if (source === "doctor_referral") { missing.push("source"); b.push({ label: "المصدر", value: "تحويل من دكتور — اختار الدكتور المحوِّل من «حجز موعد»" }); }
  else b.push({ label: "المصدر", value: SOURCE_AR[source] || source });
  const method = wordMap(ex.payment_method, METHODS);
  b.push({ label: "الدفع", value: METHOD_AR[method || "cash"], assumed: !method });
  if (olds.length) { const sum = olds.reduce((s, i) => s + Number(i.due), 0); warnings.unshift(`عند ${pat.name} ${olds.length > 1 ? olds.length + " فواتير مفتوحة" : "فاتورة قديمة مفتوحة"} بـ${money(sum)}.`); }
  const ready = !missing.length && !!prov && !!sv.service && !!starts && !!source;
  return { ...base, ready, reply: ready ? "دي تفاصيل الحجز اللي هسجّلها:" : "محتاج أعرف كمان:", bullets: b, warnings, missing,
    action: ready ? "hold_book" : null,
    payload: ready ? { booking: { patient_id: pat.id, provider_id: prov!.id, service_id: sv.service!.id, starts_at: starts, source, source_evidence: "patient" } } : null };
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
  if (!list.length) return { ...base, reply: "مالقيتش حجز في الميعاد ده — اختار الحجز:", bookings: pick(upcoming) };
  if (list.length > 1) return { ...base, reply: `${pat.name} عنده أكتر من حجز — اختار الحجز:`, bookings: pick(list) };
  const ap = list[0], b: Bullet[] = [{ label: "المريض", value: who }], missing: string[] = [], warnings: string[] = [];
  if (kind === "cancel") {
    b.push({ label: "الحجز", value: bookingLabel(snap, ap) });
    const why = (ex.reason || "").trim();
    if (why.length >= 3) b.push({ label: "السبب", value: why }); else { missing.push("reason"); b.push({ label: "السبب", value: "ليه هيتلغي؟" }); }
    b.push({ label: "الاعتماد", value: "مش محتاج — بيتلغي لما تدوس «أكّد الإلغاء»" });
    const ready = !missing.length;
    return { ...base, ready, reply: ready ? "ده الحجز اللي هلغيه:" : "محتاج أعرف كمان:", bullets: b, missing, warnings,
      action: ready ? "hold_cancel" : null, payload: ready ? { appointment_id: ap.id, reason: why } : null };
  }
  // reschedule: new doctor / service only if said; new day = said, else the same day; new time = said
  const provs = ex.doctor ? matchProvider(snap, ex) : [];
  const prov = provs.length === 1 ? provs[0] : (snap.providers || []).find((x) => x.id === ap.provider_id) || null;
  if (ex.doctor && provs.length !== 1) { missing.push("doctor"); warnings.push(provs.length > 1 ? "مين فيهم؟ " + provs.slice(0, 5).map((p) => p.name).join("، ") : `مالقيتش «${ex.doctor}»`); }
  let svc = (snap.services || []).find((x) => x.id === ap.service_id) || null;
  if (ex.service) { const sv = matchService(snap, ex, prov); if (sv.service) svc = sv.service; else { missing.push("service"); warnings.push(`مالقيتش «${ex.service}» عند الدكتور ده`); } }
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
  b.push({ label: "الاعتماد", value: "مش محتاج — الميعاد بيتغيّر لما تدوس «أكّد التعديل»" });
  const ready = !missing.length && !!starts;
  return { ...base, ready, reply: ready ? "ده التعديل اللي هعمله:" : "محتاج أعرف كمان:", bullets: b, missing, warnings,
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
    if (list.length > 1 || !list.length) return { ...base, reply: `${pat.name} عنده أكتر من زيارة النهارده — اختار الزيارة:`, bookings: withAppt.map((v) => ({ id: v.appointment_id, label: bookingLabel(snap, apOf(v)!), pick: "appointment" as const })) };
    const ap = apOf(list[0])!;
    const kind = wordMap(ex.error_kind || null, ERROR_KINDS) || (ex.error_kind ? "other" : null);
    b.push({ label: "الزيارة", value: bookingLabel(snap, ap) });
    if (kind) b.push({ label: "نوع الغلطة", value: KIND_AR[kind] + (ex.error_kind && kind === "other" ? ` (${ex.error_kind})` : "") }); else { missing.push("kind"); b.push({ label: "نوع الغلطة", value: "إيه اللي غلط؟ (سعر، خصم، مصدر، خدمة، دوا، دافع)" }); }
    const desc = why || (ex.error_kind || "");
    if (desc.length >= 5) b.push({ label: "اللي حصل", value: desc }); else { missing.push("reason"); b.push({ label: "اللي حصل", value: "احكي اللي حصل في جملة" }); }
    b.push({ label: "الاعتماد", value: "الحسابات بتراجع وتصلّح، والمدير المالي بيعتمد — مفيش حاجة بتتغيّر من الاستقبال" });
    const ready = !missing.length;
    return { ...base, ready, reply: ready ? "ده البلاغ اللي هبعته للحسابات:" : "محتاج أعرف كمان:", bullets: b, missing,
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
  if (orders.length > 1) return { ...base, reply: "أنهي خدمة؟", bookings: orders.map((o) => ({ id: o.id, label: lab(o), pick: "order" as const })) };
  const o = orders[0], done = o.status === "completed";
  b.push({ label: "الخدمة", value: lab(o) });
  if (why.length >= 3) b.push({ label: "السبب", value: why }); else { missing.push("reason"); b.push({ label: "السبب", value: "ليه هتتلغي؟" }); }
  b.push({ label: "اللي هيحصل", value: done ? "بلاغ للحسابات إن الخدمة دي تتلغي — هما اللي بيلغوها ويظبطوا الفاتورة" : "الخدمة بتتلغي من الزيارة على طول (زي «إلغاء الطلب»)" });
  b.push({ label: "الاعتماد", value: done ? "الحسابات بتصلّح والمدير المالي بيعتمد" : "مش محتاج — لسه ما اتنفذتش" });
  const ready = !missing.length;
  return { ...base, ready, reply: ready ? (done ? "ده طلب إلغاء الخدمة اللي هبعته:" : "دي الخدمة اللي هلغيها:") : "محتاج أعرف كمان:", bullets: b, missing,
    action: ready ? "hold_void" : null, payload: ready ? { order_id: o.id, reason: why } : null };
}
