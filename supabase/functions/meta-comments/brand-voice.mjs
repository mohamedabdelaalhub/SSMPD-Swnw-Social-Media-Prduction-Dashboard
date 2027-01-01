// Brand voice for the two Meta pages (owner 2026-12-18: on Dr. Dina's page a customer was greeted as «مركز سونو» — the model wrote the reply in the centre's voice).
// Pure functions (testable in Node), imported by ai.ts (model prompt + post-generation check) and messages.ts (last check before anything is sent).
//   dr_dina → the page speaks as «فريق د. دينا حسني، استشاري المخ والأعصاب». «سونو» may appear on her page ONLY as the PLACE of her clinic («عيادة د. دينا حسني في مركز عيادات سونو التخصصية», owner 2026-12-18)
//             or as a referral to the centre's customer service — never as the speaker / the greeting («أهلاً بحضرتك في مركز سونو», «إحنا مركز سونو», «عندنا في المركز»).
//   sono    → the page speaks as the centre; it never introduces itself as Dr. Dina's page / team (the centre MAY mention Dr. Dina as one of its doctors).
// A wrong-voice text is replaced (never sent): the model's text is dropped and a short brand-correct line goes out instead.

export const DINA_VOICE = "فريق د. دينا حسني، استشاري المخ والأعصاب";
export const DINA_FALLBACK = "أهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. للحجز والاستفسار ابعتلنا والاستقبال هيأكد معاك.";
export const SONO_FALLBACK = "أهلاً بحضرتك في مركز عيادات سونو التخصصية 🌿 للحجز والاستفسار ابعتلنا والاستقبال هيأكد معاك.";

const SONO_WORD = /سونو|\bsono\b|swnw/i;
// the owner-approved LOCATION wording (identity = Dr. Dina's team, location = the centre) and the owner-approved REFERRAL wording (a referral, not the speaker)
export const DINA_LOCATION = "عيادة د. دينا حسني في مركز عيادات سونو التخصصية";
export const OTHER_SPECIALTY_LINE = "الصفحة دي لكشف المخ والأعصاب مع د. دينا حسني، لو محتاج تخصص تاني ممكن أوصلك خدمة عملاء مركز عيادات سونو التخصصية.";
const LOCATION_OK = /(?:عيادة|عيادتها|عيادتنا)\s*(?:ال)?(?:دكتورة\s*|د\.?\s*)دينا(?:\s*حسني)?\s*(?:موجودة\s*)?(?:في|ب)\s*(?:ال)?مركز\s*(?:عيادات\s*)?سونو(?:\s*التخصصية)?/g;
const REFERRAL_OK = /خدمة\s*عملاء\s*(?:ال)?مركز\s*(?:عيادات\s*)?سونو(?:\s*التخصصية)?|(?:رسالة|رابط|شات|الشات)\s*(?:من|مع|لـ?)\s*(?:وكيل\s*)?(?:ال)?(?:مركز\s*)?سونو|(?:ال)?واتساب\s*(?:بتاع|الخاص\s*ب)\s*سونو/g;
// the centre talking about ITSELF (a self-reference), whatever the name is
const SELF_CENTRE = /(?:إحنا|احنا|عندنا|بنقدم|بيتم\s*عندنا)\s*(?:هنا\s*)?(?:في\s*)?(?:ال)?مركز(?!\s*عيادات\s*سونو\s*التخصصية\s*(?:فيه|هو))/;
const DINA_IDENTITY = /(معاك\s*فريق\s*د\.?\s*دينا|فريق\s*د\.?\s*دينا|صفحة\s*د\.?\s*دينا|في\s*عيادة\s*د\.?\s*دينا|أنا\s*د\.?\s*دينا|انا\s*د\.?\s*دينا)/;

// true when `text` speaks with the WRONG page identity for `brand`
export function wrongBrandVoice(brand, text) {
  const t = String(text ?? "");
  if (brand === "dr_dina") {
    const rest = t.replace(LOCATION_OK, " ").replace(REFERRAL_OK, " ");   // the allowed LOCATION / REFERRAL wordings are removed; anything still naming Sono (or the centre as «we») is a wrong voice
    return SONO_WORD.test(rest) || SELF_CENTRE.test(rest);
  }
  if (brand === "sono") return DINA_IDENTITY.test(t);
  return false;
}

// the text to send: unchanged when its voice is right, the brand's short fallback otherwise
export function guardBrandVoice(brand, text) {
  if (!wrongBrandVoice(brand, text)) return { text, rewritten: false };
  return { text: brand === "dr_dina" ? DINA_FALLBACK : SONO_FALLBACK, rewritten: true };
}

// extra instructions for the model (appended to the system prompt) per page
export function brandRules(brand) {
  if (brand !== "dr_dina") return "";
  return `
صوت الصفحة (قاعدة ثابتة لصفحة د. دينا حسني): انت بتتكلم باسم «${DINA_VOICE}». ممنوع تمامًا تتكلم باسم مركز سونو: ممنوع «أهلاً بحضرتك في مركز سونو» أو «إحنا مركز سونو» أو «عندنا في المركز». لو محتاج تقول مين بيتكلم قول «معاك فريق د. دينا حسني، استشاري المخ والأعصاب».
اسم المركز بيتذكر بس كمكان العيادة، وبالصيغة دي بالظبط: «${DINA_LOCATION}». ولو سأل عن عنوان أو إزاي يوصل، ابدأ بالجملة دي وبعدين العنوان.
بدل «اتكلم بصيغة المركز» اتكلم بصيغة فريق د. دينا («إحنا» = فريق د. دينا). لو التحية بس (مساء الخير / أهلاً / السلام عليكم) ردّ بتحية قصيرة وسؤال «نقدر نساعد حضرتك إزاي؟» من غير فقرة ولا معلومات.
لو سأل عن تخصص تاني غير المخ والأعصاب (جلدية، عظام، أطفال، أسنان، علاج طبيعي، ليزر، نساء …) ردّ بالجملة دي بالظبط: «${OTHER_SPECIALTY_LINE}»`;
}
