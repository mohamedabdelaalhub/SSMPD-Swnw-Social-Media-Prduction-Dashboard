import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY");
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
const VALID_STATUSES = [
  "new",
  "in_progress",
  "booked",
  "booked_on_system",
  "service_done",
  "interested_undecided",
  "rejected",
  "no_response",
  "invalid_number"
];
const CLOSED_STATUSES = [
  "service_done",
  "rejected",
  "no_response",
  "invalid_number"
];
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
function roleIn(caller, roles) {
  return roles.includes(caller.role) || (caller.extra_roles ?? []).some((r)=>roles.includes(r));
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
  const archiveAccess = caller.has_leads_archive_access === true;
  if (!archiveAccess && !roleIn(caller, [
    "reception",
    "customer_service",
    "general_manager",
    "super_admin"
  ])) return json({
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
  const leadId = body.lead_id?.toString();
  const newStatus = (body.current_status ?? "").toString().trim();
  const bookingReference = body.booking_reference?.toString().trim() || null;
  const bookingDate = body.booking_date?.toString().trim() || null;
  const priority = body.priority?.toString().trim() || null;
  const doNotContact = typeof body.do_not_contact === "boolean" ? body.do_not_contact : null;
  if (!leadId) return json({
    error: "lead_id مطلوب"
  }, 400);
  if (newStatus && !VALID_STATUSES.includes(newStatus)) return json({
    error: `current_status لازم يكون واحد من: ${VALID_STATUSES.join(", ")}`
  }, 400);
  // «تم الحجز» no longer needs a typed booking number (owner 2026-11-30: «من غير ما الموظف يدور على رقم حجز»): the booking made from
  // the lead («احجز للمريض») is linked to it and «آخر حجز» fills its number; a reference typed here is still saved.
  if (priority && ![
    "high",
    "medium",
    "normal"
  ].includes(priority)) return json({
    error: "priority لازم يكون high أو medium أو normal"
  }, 400);
  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const { data: lead, error: leadErr } = await admin.from("leads").select("id, assigned_to, current_status, branch_id").eq("id", leadId).maybeSingle();
  if (leadErr || !lead) return json({
    error: "الليد غير موجود"
  }, 404);
  let scope;
  try { scope = await callerRpc(req, "branch_read_ids"); } catch (e) { return json({ error: (e as Error).message }, 500); }
  if (!inScope(scope, lead.branch_id)) return json({ error: "الليد ده مش متاح لحسابك" }, 403);
  const hasWiderAccess = archiveAccess || roleIn(caller, [
    "reception",
    "general_manager",
    "super_admin"
  ]);
  if (!hasWiderAccess && roleIn(caller, [
    "customer_service"
  ]) && lead.assigned_to !== caller.id) return json({
    error: "الليد ده مش مُسند لك"
  }, 403);
  const hasUpdate = !!(newStatus || bookingReference !== null || bookingDate !== null || priority || doNotContact !== null);
  if (!hasUpdate) return json({
    error: "مفيش أي تحديث اتبعت"
  }, 400);
  let closedAt = null, clearClosedAt = false;
  if (newStatus) {
    if (CLOSED_STATUSES.includes(newStatus)) closedAt = new Date().toISOString();
    else clearClosedAt = true;
  }
  const { data: updated, error: updErr } = await admin.rpc("rpc_update_lead", {
    p_lead_id: leadId,
    p_caller_id: caller.id,
    p_current_status: newStatus || null,
    p_booking_reference: bookingReference,
    p_clear_booking_reference: false,
    p_booking_date: bookingDate,
    p_priority: priority,
    p_do_not_contact: doNotContact,
    p_closed_at: closedAt,
    p_clear_closed_at: clearClosedAt
  }).single();
  if (updErr) return json({
    error: updErr.message
  }, 500);
  return json({
    lead: updated
  });
});
