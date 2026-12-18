// Brand voice for the two Meta pages (owner 2026-12-18: on Dr. Dina's page a customer was greeted as «مركز سونو» — the model wrote the reply in the centre's voice).
// Pure functions (testable in Node), imported by ai.ts (model prompt + post-generation check) and messages.ts (last check before anything is sent).
//   dr_dina → the page speaks as «فريق د. دينا حسني، استشاري المخ والأعصاب»; the word «سونو» (the centre's name) never appears in an automatic reply on her page.
//   sono    → the page speaks as the centre; it never introduces itself as Dr. Dina's page / team (the centre MAY mention Dr. Dina as one of its doctors).
// A wrong-voice text is replaced (never sent): the model's text is dropped and a short brand-correct line goes out instead.

export const DINA_VOICE = "فريق د. دينا حسني، استشاري المخ والأعصاب";
export const DINA_FALLBACK = "أهلاً بحضرتك 🌿 معاك فريق د. دينا حسني، استشاري المخ والأعصاب. للحجز والاستفسار ابعتلنا والاستقبال هيأكد معاك.";
export const SONO_FALLBACK = "أهلاً بحضرتك في مركز عيادات سونو التخصصية 🌿 للحجز والاستفسار ابعتلنا والاستقبال هيأكد معاك.";

const SONO_WORD = /سونو|\bsono\b|swnw/i;
const DINA_IDENTITY = /(معاك\s*فريق\s*د\.?\s*دينا|فريق\s*د\.?\s*دينا|صفحة\s*د\.?\s*دينا|في\s*عيادة\s*د\.?\s*دينا|أنا\s*د\.?\s*دينا|انا\s*د\.?\s*دينا)/;

// true when `text` speaks with the WRONG page identity for `brand`
export function wrongBrandVoice(brand, text) {
  const t = String(text ?? "");
  if (brand === "dr_dina") return SONO_WORD.test(t);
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
صوت الصفحة (قاعدة ثابتة لصفحة د. دينا حسني): انت بتتكلم باسم «${DINA_VOICE}». ممنوع تمامًا تكتب كلمة «سونو» أو «مركز سونو» أو «مركز عيادات سونو» أو أي اسم مركز كأنه اسم الصفحة أو اسم المتكلم، وممنوع تقول «في مركز سونو». لو محتاج تقول مين بيتكلم قول «معاك فريق د. دينا حسني، استشاري المخ والأعصاب».
بدل «اتكلم بصيغة المركز» اتكلم بصيغة فريق د. دينا («إحنا» = فريق د. دينا). لو التحية بس (مساء الخير / أهلاً / السلام عليكم) ردّ بتحية قصيرة وسؤال «نقدر نساعد حضرتك إزاي؟» من غير فقرة ولا معلومات.
الصفحة دي لكشف المخ والأعصاب مع د. دينا حسني: لو سأل عن تخصص تاني قول إن الصفحة دي للمخ والأعصاب، وللحجز في باقي التخصصات يتواصل مع الاستقبال.`;
}
