import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { llmJson } from "../_shared/llm.ts";

// «مصروفات ومطالبات» → «إضافة سحبة من رسالة» (PR2, help 424). Financial manager / super admin only.
//   extract  {kind:'text', text} | {kind:'image', image_base64, mime}
//            → the original goes to the PRIVATE bucket 'ec-message-originals' (service role only, no policy), Claude reads EVERY field
//              (vision for a picture, full OCR text kept), a draft row is stored (public.ec_message_draft) and the fields come back for
//              review. Nothing is saved as a charge until the person presses «سجّل» (public.clinic_finance_expenses_messages('save')).
//   original {id} → a 2-minute signed link to the original (if it was not deleted by the retention yet).
// Model: internal use → Claude Haiku 5.5 (owner decision «الداخلي Haiku 5.5»); CLAUDE_MODEL_EC_MESSAGE can override. Nothing here
// logs the message text, the picture or a key.
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const BUCKET = "ec-message-originals";
const ALLOWED_ROLES = ["financial_manager", "super_admin"];
const MIME: Record<string, string> = { "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp" };

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const db = () => createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });

async function caller(req: Request): Promise<string | null> {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return null;
  const userClient = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: authHeader } } });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return null;
  const { data: row } = await db().from("admins")
    .select("id, role, admin_extra_roles!admin_id(role)").eq("user_id", user.id).eq("active", true).maybeSingle();
  if (!row) return null;
  const extra = (row as unknown as { admin_extra_roles?: { role: string }[] }).admin_extra_roles ?? [];
  return [row.role as string, ...extra.map((r) => r.role)].some((r) => ALLOWED_ROLES.includes(r)) ? String(row.id) : null;
}

const s = { type: "string" };
export const SCHEMA = {
  type: "object", additionalProperties: false,
  required: ["is_transaction", "date", "time", "amount", "currency", "original_amount", "original_currency", "exchange_rate", "vendor", "card_last4",
    "card_type", "op_code", "available_balance", "bank_sender", "direction", "description", "full_text"],
  properties: {
    is_transaction: { type: "boolean" }, date: s, time: s, amount: s, currency: s, original_amount: s, original_currency: s, exchange_rate: s, vendor: s,
    card_last4: s, card_type: s, op_code: s, available_balance: s, bank_sender: s, direction: s, description: s, full_text: s,
  },
};
export const SYSTEM = `You read ONE Egyptian bank / card notification (SMS text or a screenshot) for a clinic's accounts and return every field in it.
Rules: copy values exactly as written; never invent. Unknown = "".
- date: YYYY-MM-DD (Egypt; convert dd/mm/yyyy). time: HH:MM 24h.
- amount: the amount charged in EGP as digits with a dot (e.g. 1200.50). If the message is in another currency and shows the EGP amount, put
  the EGP amount here and the foreign one in original_amount + original_currency (+ exchange_rate if shown). If no EGP amount is shown, amount = "".
- currency: the currency of "amount" (usually EGP).
- vendor: the merchant / beneficiary EXACTLY as written (e.g. "FACEBK *8CUFKSDBW2 DUBLIN IRL").
- card_last4: the last 4 digits of the card if shown. card_type: "ائتمان" (credit) / "خصم" (debit) / "".
- op_code: the reference / authorisation / operation code if shown.
- available_balance: the available balance or remaining limit if shown. bank_sender: the bank or sender name.
- direction: "charge" for a purchase / withdrawal, "refund" for a refund / reversal / credit to the card.
- description: one short Arabic line of what it is. full_text: the COMPLETE text of the message / screenshot, line by line (OCR for a picture).
- is_transaction: false if this is not a card / bank transaction (OTP, advert, …).
Digits are always 0-9.`;

async function sha256(bytes: Uint8Array) {
  const h = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(h).map((b) => b.toString(16).padStart(2, "0")).join("");
}
function b64ToBytes(b64: string) {
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const me = await caller(req);
  if (!me) return json({ error: "مفيش صلاحية — المالك والمدير المالي والسوبر أدمن بس" }, 403);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "طلب غير مفهوم" }, 400); }
  const client = db();

  if (body.action === "original") {
    const { data, error } = await client.rpc("ec_message_original", { p_id: String(body.id || "") });
    if (error || !data) return json({ error: "الرسالة مش موجودة" }, 404);
    const o = data as { path: string | null; deleted_at: string | null };
    if (!o.path || o.deleted_at) return json({ error: "الأصل اتمسح بعد مدة الأرشيف — البيانات والنص الكامل محفوظين" }, 410);
    const { data: signed, error: e2 } = await client.storage.from(BUCKET).createSignedUrl(o.path, 120);
    if (e2 || !signed) return json({ error: "تعذر فتح الأصل" }, 500);
    return json({ url: signed.signedUrl });
  }

  if (body.action !== "extract") return json({ error: "إجراء غير معروف" }, 400);
  const kind = body.kind === "image" ? "image" : "text";
  let bytes: Uint8Array, mime: string, text = "";
  if (kind === "image") {
    mime = String(body.mime || "");
    if (!MIME[mime]) return json({ error: "الصورة لازم JPG أو PNG أو WEBP" }, 400);
    try { bytes = b64ToBytes(String(body.image_base64 || "")); } catch { return json({ error: "الصورة مش سليمة" }, 400); }
    if (bytes.length < 100 || bytes.length > 8 * 1024 * 1024) return json({ error: "الصورة لازم أقل من 8 ميجا" }, 400);
  } else {
    text = String(body.text || "").trim();
    if (text.length < 8 || text.length > 20000) return json({ error: "الزق نص الرسالة كامل" }, 400);
    mime = "text/plain";
    bytes = new TextEncoder().encode(text);
  }
  const hash = await sha256(bytes);
  const now = new Date();
  const path = `${now.getUTCFullYear()}/${String(now.getUTCMonth() + 1).padStart(2, "0")}/${crypto.randomUUID()}.${kind === "image" ? MIME[mime] : "txt"}`;
  const up = await client.storage.from(BUCKET).upload(path, bytes, { contentType: mime, upsert: false });
  if (up.error) return json({ error: "تعذر حفظ الأصل في الأرشيف" }, 500);

  const r = await llmJson<Record<string, unknown>>({
    fn: "ec-message", system: SYSTEM, schemaName: "bank_message", schema: SCHEMA,
    input: kind === "image" ? "Read this screenshot and return every field." : `The message:\n${text}`,
    images: kind === "image" ? [{ mediaType: mime, data: String(body.image_base64) }] : undefined,
    claudeModel: "claude-haiku-5-5", openaiModel: "gpt-5-mini", effort: "low", maxTokens: 3000, timeoutMs: 60000,
  });
  if (!r.ok) {
    await client.storage.from(BUCKET).remove([path]);
    return json({ error: "تعذر قراية الرسالة: " + r.error }, 502);
  }
  const x = r.data;
  const raw = kind === "image" ? String(x.full_text || "") : text;
  const { data: draft, error } = await client.rpc("ec_message_draft", { p: {
    admin_id: me, kind, raw_text: raw, extracted: x, model: r.model, file_path: path, sha256: hash, mime, size: String(bytes.length) } });
  if (error) { await client.storage.from(BUCKET).remove([path]); return json({ error: error.message }, 500); }
  return json({ id: (draft as { id: string }).id, same_file_saved_before: (draft as { same_file_saved_before: string | null }).same_file_saved_before,
    raw_text: raw, fields: x, model: r.model });
});
