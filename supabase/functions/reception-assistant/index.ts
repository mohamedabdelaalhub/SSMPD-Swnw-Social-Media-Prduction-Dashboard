// «✦ مساعد الاستقبال» (owner 2026-12-07, mockup #1250, pending step #1251) — understands the staff member's sentence and PROPOSES.
// POST {workspace_id, message} with the staff member's JWT →
//   {ok:true, kind, ready, reply, bullets[{label,value,assumed}], warnings[], missing[], candidates[], alternatives[], action, payload}
//   or {ok:false, reason:'cap'|'off'|'error', message}
// - Writes NOTHING. «سجّل» on the screen sends `payload` to public.clinic_reception_assistant(action) with the same token, and that RPC
//   runs every check (permissions of THIS member, source, doctor hours, overlaps, invoice due) — the model never writes.
// - The model (Claude Sonnet through _shared/llm.ts, structured output) only reads the sentence into fields. Phones and file
//   numbers are replaced by placeholders before it sees the text (logic.ts redactMessage). Patient / doctor / service / price / time /
//   invoice are matched HERE against the member's own snapshot (public.clinic_reception_snapshot, as the user).
// - Usage: its OWN daily limit (owner «الحد 5 دولار»): clinic_reception_assistant_usage_take as the user before the model,
//   clinic_reception_assistant_usage_record with the service key after it (real Sonnet prices; 80% notice to the super admins).
// Deploy (edge functions are not part of a release): copy index.ts + logic.ts to
//   ~/selfhost/supabase/volumes/functions/reception-assistant/  and  ../_shared/llm.ts (already there), then restart the functions container.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
import { llmJson, type UsageRow } from "../_shared/llm.ts";
import { cairoDay, EXTRACT_SCHEMA, propose, redactMessage, SYSTEM, withDraft, type Extract, type RefundCtx, type Snapshot } from "./logic.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const MESSAGES = { cap: "المساعد وصل للحد اليومي — كمّل من الشاشة العادية (السوبر أدمن يقدر يزوّد الحد).", off: "المساعد مقفول دلوقتي.", error: "حصلت مشكلة — جرّب تاني أو كمّل من الشاشة العادية." };

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, reason: "error", message: MESSAGES.error }, 405);
  const auth = req.headers.get("Authorization");
  if (!auth) return json({ ok: false, reason: "error", message: "سجّل دخول الأول" }, 401);
  let body: { workspace_id?: string; message?: string; draft_intent?: string; pick?: { appointment_id?: string; order_id?: string; invoice_id?: string } };
  try { body = await req.json(); } catch { return json({ ok: false, reason: "error", message: "طلب غير مفهوم" }, 400); }
  const ws = String(body.workspace_id || "");
  const message = String(body.message || "").trim();
  if (!/^[0-9a-f-]{36}$/i.test(ws) || message.length < 3 || message.length > 600) return json({ ok: false, reason: "error", message: "اكتب طلبك (حجز، تحصيل، إلغاء، تغيير ميعاد، بلاغ غلطة، إلغاء خدمة، أو فلوس رجعت لمريض)" }, 400);

  const user = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  // who am I (the open shift belongs to me) + today's cap, both as the user
  const meRes = await user.rpc("my_admin_id");
  if (meRes.error || !meRes.data) return json({ ok: false, reason: "error", message: "سجّل دخول الأول" }, 401);
  const take = await user.rpc("clinic_reception_assistant_usage_take");
  if (take.error) return json({ ok: false, reason: "error", message: "سجّل دخول الأول" }, 401);
  const t = take.data as { ok: boolean; reason?: "cap" | "off" };
  if (!t.ok) return json({ ok: false, reason: t.reason || "cap", message: MESSAGES[t.reason || "cap"] });

  // the member's own view of the workspace: today → 3 weeks (refused = no access to this workspace)
  const now = new Date();
  const to = cairoDay(new Date(now.getTime() + 21 * 86400000));
  const snapRes = await user.rpc("clinic_reception_snapshot", { p_workspace: ws, p_from: cairoDay(now), p_to: to });
  if (snapRes.error) return json({ ok: false, reason: "error", message: snapRes.error.message || "مالكش صلاحية المساحة دي" }, 403);

  const canRes = await user.rpc("clinic_reception_assistant", { p_workspace: ws, p_action: "can", p_payload: {} });
  const can = (canRes.data as { book: boolean; collect: boolean; cancel?: boolean; reschedule?: boolean; report?: boolean; void?: boolean; refund?: boolean }) || { book: false, collect: false };
  // a booking the member picked from the list («ده») — never from the model
  const pickId = body.pick && /^[0-9a-f-]{36}$/i.test(String(body.pick.appointment_id || "")) ? String(body.pick.appointment_id) : null;
  const pickOrder = body.pick && /^[0-9a-f-]{36}$/i.test(String(body.pick.order_id || "")) ? String(body.pick.order_id) : null;
  const pickInvoice = body.pick && /^[0-9a-f-]{36}$/i.test(String(body.pick.invoice_id || "")) ? String(body.pick.invoice_id) : null;
  const { text, map } = redactMessage(message);
  const service = createClient(SUPABASE_URL, SERVICE_ROLE_KEY, { auth: { persistSession: false } });
  const record = async (row: UsageRow) => {
    try { await service.rpc("clinic_reception_assistant_usage_record", { p_input: row.input_tokens, p_output: row.output_tokens, p_cache_read: row.cache_read_tokens, p_cache_write: row.cache_write_tokens }); } catch { /* best effort */ }
  };
  const r = await llmJson<Extract>({
    fn: "reception-assistant", system: SYSTEM, input: text, schemaName: "reception_request", schema: EXTRACT_SCHEMA,
    claudeModel: "claude-sonnet-5-5", openaiModel: "gpt-5.6-sol", effort: "low", maxTokens: 800, timeoutMs: 30000, retries: 1, record,
  });
  if (!r.ok) return json({ ok: false, reason: "error", message: MESSAGES.error });
  // a request still open in the chat (owner report 2026-12-08: «مازن جي من فيزيتا شامل» after the time buttons → the general help text):
  // the page sends the draft's kind with the follow-up; a follow-up the model could not place stays THAT request, never «أقدر أساعدك…»
  r.data = withDraft(r.data, body.draft_intent);
  // the patient: the workspace list + the ARCHIVE files for this sentence (owner report 2026-12-08: «محمد عبدالعال» was in the archive
  // but not in the workspace list) — the same search gate as the booking screen, as the user; select-search folding on the server
  const snap = snapRes.data as Snapshot;
  if (r.data.intent !== "unknown" && !(body.pick && (body.pick.appointment_id || body.pick.order_id || body.pick.invoice_id))) {
    const said = (v: string | null) => (v ? String(v).replace(/\[(PHONE|FILE)_\d+\]/g, (k) => map[k] || "") : "");
    const terms = [said(r.data.patient_file), said(r.data.patient_phone), String(r.data.patient_name || "").replace(/^\s*باسم\s+/, "").trim(), String(r.data.patient_name || "").trim()]
      .filter((t, i, all) => t.length >= 2 && all.indexOf(t) === i).slice(0, 3);
    const known = new Set((snap.patients || []).map((p) => p.id));
    for (const term of terms) {
      const lk = await user.rpc("clinic_reception_patient_lookup", { p_workspace: ws, p_term: term });
      if (lk.error || !Array.isArray(lk.data)) continue;   // no archive rights → the workspace list only (as the booking screen)
      for (const f of lk.data as Record<string, unknown>[]) {
        if (f.id && known.has(f.id as string)) continue;
        known.add((f.id || f.archive_patient_id) as string);
        (snap.patients = snap.patients || []).push({ id: f.id || null, archive_patient_id: f.archive_patient_id, name: f.name, file_no: f.file_no, phone: f.phone });
      }
      if ((lk.data as unknown[]).length) break;
    }
  }
  // a refund: the cases / staff / open drawers exactly as the screen «فلوس رجعت لمريض خلاص» serves them to THIS member
  let refund: RefundCtx | undefined;
  if (r.data.intent === "refund" && can.refund) {
    const said = (v: string | null) => (v ? String(v).replace(/\[(PHONE|FILE)_\d+\]/g, (k) => map[k] || "") : "");
    const q = said(r.data.patient_file) || said(r.data.patient_phone) || String(r.data.patient_name || "");
    const [cs, op] = await Promise.all([
      user.rpc("clinic_reception_refund_settlement", { p_workspace: ws, p_action: "cases", p_payload: { q }, p_token: null }),
      user.rpc("clinic_reception_refund_settlement", { p_workspace: ws, p_action: "options", p_payload: {}, p_token: null }),
    ]);
    if (cs.error || op.error) return json({ ok: false, reason: "error", message: (cs.error || op.error)!.message || MESSAGES.error });
    refund = { cases: (cs.data as { cases?: [] }).cases || [], staff: (op.data as { staff?: [] }).staff || [], shifts: (op.data as { shifts?: [] }).shifts || [] };
  }
  try {
    return json(propose({ ...r.data, appointment_id: pickId, order_id: pickOrder, invoice_id: pickInvoice }, snap, map, String(meRes.data), now, can, refund));
  } catch {
    return json({ ok: false, reason: "error", message: MESSAGES.error });
  }
});
