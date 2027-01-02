import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY");
const SERVICES = [
  "checkup",
  "consultation",
  "radiology",
  "lab",
  "nursing",
  "physiotherapy",
  "treatment",
  "dental",
  "speech_therapy",
  "psychiatry",
  "cosmetic_laser",
  "emergency",
  "other"
];
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS"
};
function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...CORS,
      "Content-Type": "application/json"
    }
  });
}
function normalizePhone(raw) {
  if (!raw) return "";
  let s = raw.replace(/[‎‏‪-‮\s\-()]/g, "");
  s = s.replace(/^00/, "+");
  if (/^01[0125]\d{8}$/.test(s)) s = "+2" + s;
  else if (/^1[0125]\d{8}$/.test(s)) s = "+20" + s;
  else if (!s.startsWith("+")) s = "+" + s.replace(/^0+/, "");
  return s;
}
function isTripleName(name) {
  return name.trim().replace(/\s+/g, " ").split(" ").filter(Boolean).length >= 3;
}
// «الليدز لكل فرع» B1b-2 (owner 2026-12-10 «كل فرع لوحده ف الليدز»): this function works with the service role (RLS off), so it asks the
// database AS THE CALLER which branches they read now (public.branch_read_ids(): null = no limit) and never reads or changes a lead of
// another branch; a new lead goes to the caller's write branch (public.write_branch_id()). Every lead is Sono today → nothing changes for Sono.
const DEFAULT_BRANCH = "00000000-0000-4000-8000-000000000002"; // public.default_branch_id() (Sono)
async function callerRpc(req, fn) {
  const uc = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { data, error } = await uc.rpc(fn);
  if (error) throw new Error("تعذر تحديد فرع الليدز: " + error.message);
  return data ?? null;
}
const inScope = (scope, branch) => scope === null || (Array.isArray(scope) && scope.includes(branch));
async function getCallerAdmin(req) {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return null;
  const userClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: {
      headers: {
        Authorization: authHeader
      }
    }
  });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return null;
  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const { data: row } = await admin.from("admins").select("id, role, active, has_leads_archive_access, admin_extra_roles!admin_id(role)").eq("user_id", user.id).eq("active", true).maybeSingle();
  if (!row) return null;
  const extra = row.admin_extra_roles;
  return {
    ...row,
    extra_roles: (extra ?? []).map((r)=>r.role)
  };
}
// owner 2026-11-25 «الليدز تشوف كلها»: an active «أرشيف الليدز» grant holder works all leads (reception scope)
function hasLeadsGrant(caller) {
  return caller.has_leads_archive_access === true;
}
function roleIn(caller, roles) {
  return roles.includes(caller.role) || (caller.extra_roles ?? []).some((r)=>roles.includes(r));
}
// One phone may be on several patient files (a family). Same name rule as clinic_reception_prepare_lead: the whole name, or its first words.
function nameKey(v: unknown): string { return (v ?? "").toString().trim().toLowerCase().replace(/[أإآ]/g, "ا").replace(/ى/g, "ي").replace(/\s+/g, " "); }
function sameName(a: unknown, b: unknown): boolean { const x = nameKey(a) + " ", y = nameKey(b) + " "; return x !== " " && y !== " " && (x.startsWith(y) || y.startsWith(x)); }
// the file of a lead: the only one on its phone, or the only one with its name; several with no clear one → «existing» with no link, and the booking asks «الحجز لمين؟»
async function fileOfLead(admin: any, phone: string, branch: string, name: string): Promise<{ id: string | null; type: string }> {
  const { data, error } = await admin.from("patients").select("id, full_name, status").eq("phone_normalized", phone).eq("branch_id", branch).limit(50);
  if (error) throw new Error("تعذر البحث عن ملف المريض: " + error.message);
  const all = data ?? [], active = all.filter((r: any) => r.status === "active"), rows = active.length ? active : all;
  const fits = rows.filter((r: any) => sameName(r.full_name, name)), one = rows.length === 1 ? rows[0] : fits.length === 1 ? fits[0] : null;
  return { id: one?.id ?? null, type: rows.length ? "existing" : "new" };
}
Deno.serve(async (req)=>{
  if (req.method === "OPTIONS") return new Response(null, {
    headers: CORS
  });
  if (req.method !== "POST") return json({
    error: "Method not allowed"
  }, 405);
  const caller = await getCallerAdmin(req);
  if (!caller) return json({
    error: "غير مصرح — سجّل دخولك تاني"
  }, 401);
  if (!roleIn(caller, [
    "reception",
    "customer_service",
    "general_manager",
    "super_admin"
  ]) && !hasLeadsGrant(caller)) return json({
    error: "مفيش صلاحية موديول الليدز"
  }, 403);
  let body;
  try {
    body = await req.json();
  } catch  {
    return json({
      error: "بيانات غير صالحة"
    }, 400);
  }
  const leadId = (body.lead_id ?? "").toString().trim();
  const customerName = (body.customer_name ?? "").toString().trim();
  const phoneRaw = (body.phone ?? "").toString().trim();
  const requestedService = body.interested_service == null ? null : body.interested_service.toString().trim() || null;
  if (!leadId) return json({
    error: "lead_id مطلوب"
  }, 400);
  if (!customerName || !phoneRaw) return json({
    error: "الاسم والتليفون لازم يتملوا الاتنين"
  }, 400);
  if (!isTripleName(customerName)) return json({
    error: "اسم العميل لازم يكون ثلاثي على الأقل"
  }, 400);
  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const { data: lead, error: findErr } = await admin.from("leads").select("id, assigned_to, current_status, interested_service, branch_id").eq("id", leadId).maybeSingle();
  if (findErr || !lead) return json({
    error: "الليد غير موجود"
  }, 404);
  let scope;
  try { scope = await callerRpc(req, "branch_read_ids"); } catch (e) { return json({ error: (e as Error).message }, 500); }
  if (!inScope(scope, lead.branch_id)) return json({ error: "الليد ده مش متاح لحسابك" }, 403);
  if (lead.current_status !== "missing_data") return json({
    error: "الليد ده مش في قائمة عملاء ناقصين بيانات"
  }, 400);
  const finalService = requestedService || lead.interested_service || null;
  if (!finalService) return json({
    error: "اختار الخدمة اللي العميل مهتم بيها"
  }, 400);
  if (!SERVICES.includes(finalService)) return json({
    error: "الخدمة المختارة غير صالحة"
  }, 400);
  const isManager = roleIn(caller, [
    "general_manager",
    "super_admin"
  ]);
  const isOwnerCs = roleIn(caller, [
    "customer_service"
  ]) && lead.assigned_to === caller.id;
  if (!isManager && !isOwnerCs && !roleIn(caller, [
    "reception"
  ]) && !hasLeadsGrant(caller)) return json({
    error: "مش مسموح تعدّل الليد ده"
  }, 403);
  const phoneNormalized = normalizePhone(phoneRaw);
  if (!phoneNormalized) return json({
    error: "رقم الهاتف غير صالح"
  }, 400);
  const { data: dup } = await admin.from("leads").select("id").eq("phone_normalized", phoneNormalized).eq("branch_id", lead.branch_id).neq("id", leadId).not("current_status", "in", "(service_done,rejected,no_response,invalid_number)").limit(1).maybeSingle();
  if (dup) return json({
    error: "فيه ليد مفتوح بالفعل بنفس الرقم"
  }, 409);
  let file;
  try { file = await fileOfLead(admin, phoneNormalized, lead.branch_id, customerName); } catch (e) { return json({ error: (e as Error).message }, 500); }
  const { error: updateErr } = await admin.from("leads").update({
    customer_name: customerName,
    phone_raw: phoneRaw,
    phone_normalized: phoneNormalized,
    interested_service: finalService,
    patient_id: file.id,
    patient_type: file.type,
    current_status: "new",
    missing_data_completed_at: new Date().toISOString()
  }).eq("id", leadId);
  if (updateErr) return json({
    error: updateErr.message
  }, 500);
  // owner 2026-11-25 «اي حركة بيعملها عندنا تقرير منها»: who completed the missing data (public.lead_activity_log, 20261125150000)
  await admin.from("lead_activity_log").insert({
    admin_id: caller.id,
    action: "complete_missing_data",
    lead_id: leadId,
    detail: {
      customer_name: customerName,
      patient_type: file.type
    }
  });
  return json({
    ok: true
  });
});
