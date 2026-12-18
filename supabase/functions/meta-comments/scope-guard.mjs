// Scope guard for the page's automatic replies (owner 2026-12-17: a Messenger thread on Dr. Dina's page got a flirty / «بحبك» style answer).
// The page answers ONLY booking, prices / services / address / hours questions and medical complaints. Anything personal, romantic, insulting or
// off-topic gets ONE fixed neutral line, then the thread goes to a human and the bot stays silent in it. Replies never contain affectionate words,
// hearts or role-play, whatever the model wrote. Pure functions (testable in Node), imported by ai.ts and flow.mjs.

// The only answer to off-topic / personal messages. No emoji, no affection; points to the booking channels (same contact data as withContact).
export const OFF_TOPIC_LINE = "أهلاً بحضرتك، الصفحة دي مخصصة للحجز والاستفسارات الطبية فقط. للحجز أو الاستفسار تواصل معنا على واتساب: https://wa.me/201010686264 أو على التليفون 0236230005، وفريقنا هيتابع معاك.";

// «thanks» is answered ONLY from this fixed list (no model-written text). Plain, no hearts / affection.
export const THANKS_LINES = [
  "شكرًا لحضرتك، يسعدنا تواصلك معانا.",
  "أهلاً بحضرتك، شكرًا لتواصلك مع الصفحة.",
  "شكرًا لكلام حضرتك، ولو احتجت حجز أو استفسار احنا في الخدمة.",
  "تسلم لحضرتك، نتمنى لك دوام الصحة."
];
export function thanksLine(seed) {
  let h = 0;
  for (const ch of String(seed ?? "")) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  return THANKS_LINES[h % THANKS_LINES.length];
}

// Strong personal / romantic signals in what the CUSTOMER wrote (a plain «يا حبيبي» in a thank-you is not enough on its own).
export const ROMANTIC_RE = /(بحبك|بحبّك|احبك|أحبك|أحبّك|بعشقك|عشقك|وحشتيني|وحشتنى|بموت\s*فيك|بموت\s*فيكي|تتجوزيني|اتجوزك|أتجوزك|بوسة|بوسه|قوليلي\s*(انك|إنك|انّك)\s*بتحب|قولي\s*(انك|إنك)\s*بتحب|قول\s*(لي|لى)\s*(انك|إنك)\s*بتحب|❤|♥|💋|😘|😍|🥰|💕|💖|💗|💓|💞)/;

// Affectionate / romantic wording in what WE are about to send. Hearts and kisses are never allowed in an automatic reply.
export const AFFECTION_RE = /(بحبك|بحبّك|احبك|أحبك|بحبكم|حبيبي|حبيبتي|حبيبى|يا\s*قلبي|ياقلبي|يا\s*روحي|يا\s*عمري|روحي\s|وحشتيني|وحشتني|بعشقك|عشقك|بموت\s*فيك|بوسة|بوسه|❤|♥|💕|💖|💗|💓|💞|💘|💝|😍|🥰|😘|💋|😻)/;

export const looksRomantic = (text) => ROMANTIC_RE.test(String(text ?? ""));
export const hasAffection = (text) => AFFECTION_RE.test(String(text ?? ""));
