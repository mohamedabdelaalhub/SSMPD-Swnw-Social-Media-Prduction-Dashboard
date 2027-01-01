import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json" },
  });
}

async function getCallerAdmin(req: Request) {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return null;
  const userClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return null;
  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const { data: row } = await admin
    .from("admins")
    .select("id, role, has_archive_access, active, admin_extra_roles!admin_id(role)")
    .eq("user_id", user.id)
    .eq("active", true)
    .maybeSingle();
  if (!row) return null;
  // تعدد الأدوار: مضمومة في نفس استعلام admins فوق (join) بدل نداء منفصل —
  // أسرع (رحلة شبكة واحدة بدل اتنين) لكل استدعاء للدالة دي
  const extra = (row as unknown as { admin_extra_roles?: { role: string }[] }).admin_extra_roles;
  return { ...row, extra_roles: (extra ?? []).map((r: { role: string }) => r.role) };
}

function isSuperAdmin(caller: { role: string; extra_roles?: string[] }): boolean {
  return caller.role === "super_admin" || (caller.extra_roles ?? []).includes("super_admin");
}



// «أرشيف المرضى لكل فرع» (owner 2026-12-10, migrations 20261210400000/20261210410000): this function works with the service role (RLS off),
// so it asks the database AS THE CALLER whether the patient is in their branch scope (public.patient_in_scope). Fails closed.
async function patientInScope(req: Request, patientId: string): Promise<boolean> {
  const c = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { data, error } = await c.rpc("patient_in_scope", { p_patient: patientId });
  if (error) throw new Error("تعذر التأكد من فرع المريض: " + error.message);
  return data === true;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const caller = await getCallerAdmin(req);
  if (!caller) return json({ error: "غير مصرح — سجّل دخولك تاني" }, 401);

  // الحذف مقصور على السوبر أدمن أو صاحب صلاحية الأرشيف الكاملة — نفس شرط باقي عمليات الموديول
  const allowed = caller.has_archive_access || isSuperAdmin(caller);
  if (!allowed) return json({ error: "مفيش صلاحية أرشيف المرضى" }, 403);

  let body: any;
  try {
    body = await req.json();
  } catch {
    return json({ error: "بيانات غير صالحة" }, 400);
  }
  const fileId = body.file_id?.toString();
  if (!fileId) return json({ error: "file_id مطلوب" }, 400);

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const { data: fileRow, error } = await admin
    .from("patient_files")
    .select("id, patient_id, drive_file_id")
    .eq("id", fileId)
    .maybeSingle();
  if (error || !fileRow) return json({ error: "الملف غير موجود" }, 404);
  try { if (!(await patientInScope(req, fileRow.patient_id))) return json({ error: "الملف غير موجود" }, 404); } catch (e) { return json({ error: (e as Error).message }, 500); }

  // «سجل التعديلات» (owner 2026-12-27, migration 20261227170000): the document leaves the patient's file with a reason, as the caller (whose own delete rights decide),
  // and stays in the history. The file itself stays on Drive, closed: nothing here destroys it any more. An older screen sends no reason; the history says so.
  const reason = String(body.reason ?? "").trim() || "من غير سبب (نسخة قديمة من الشاشة)";
  const asCaller = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { error: voidErr } = await asCaller.rpc("medical_record_void", { p_table: "patient_files", p_id: fileId, p_reason: reason });
  if (voidErr) return json({ error: voidErr.code === "PGRST202" ? "حذف المستندات متوقف لحظات للتحديث. جرّب تاني بعد شوية." : voidErr.code === "23503" ? "المستند ده مربوط بفاتورة، علشان كده ما ينفعش يتشال من الملف." : voidErr.message }, voidErr.code === "42501" ? 403 : voidErr.code === "PGRST202" ? 503 : 400);

  await admin.from("archive_access_log").insert({
    file_id: null, // the row is gone from patient_files; its id and details are in the history
    patient_id: fileRow.patient_id,
    employee_id: caller.id,
    action: "delete",
  });

  return json({ success: true });
});
