import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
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
    .select("id, role, has_archive_access, has_archive_review_access, has_archive_view_only, has_archive_reception_access, active, admin_extra_roles!admin_id(role)")
    .eq("user_id", user.id)
    .eq("active", true)
    .maybeSingle();
  if (!row) return null;
  const extra = (row as unknown as { admin_extra_roles?: { role: string }[] }).admin_extra_roles;
  return { ...row, extra_roles: (extra ?? []).map((r: { role: string }) => r.role) };
}

// «أرشيف المرضى لكل فرع» (owner 2026-12-10, migration 20261210410000): this function reads with the service role (RLS off), so it asks
// the database — as the caller — which patient branches they may read now: null = no branch limit (an owner with «كل الفروع»),
// [] = none (the financial manager), else their branch(es) narrowed by the branch picked in the top bar. Fails closed.
async function patientBranchScope(req: Request): Promise<string[] | null> {
  const userClient = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { data, error } = await userClient.rpc("patient_branch_ids");
  if (error) throw new Error("تعذر تحديد فرع الأرشيف: " + error.message);
  return data === null ? null : (data as string[]);
}

function isSuperAdmin(caller: { role: string; extra_roles?: string[] }): boolean {
  return caller.role === "super_admin" || (caller.extra_roles ?? []).includes("super_admin");
}

function isHeadNursing(caller: { role: string; extra_roles?: string[] }): boolean {
  return caller.role === "head_nursing" || (caller.extra_roles ?? []).includes("head_nursing");
}

function isNursing(caller: { role: string; extra_roles?: string[] }): boolean {
  return caller.role === "nursing" || (caller.extra_roles ?? []).includes("nursing");
}

// «الدكتور المعالج يقراه» (owner 2026-12-27, migration 20261227160000): asked as the caller; any error or an older database = no
async function treatsPatient(req: Request, patientId: string): Promise<boolean> {
  const c = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { data, error } = await c.rpc("patient_file_access", { p_patient: patientId });
  return !error && !!data && (data as { treating?: boolean }).treating === true;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "GET") return json({ error: "Method not allowed" }, 405);

  const caller = await getCallerAdmin(req);
  if (!caller) return json({ error: "غير مصرح — سجّل دخولك تاني" }, 401);

  // ملاحظة: has_archive_review_access مكانتش متجابة من قبل هنا (select ماكانش شامله)
  // فكانت بترجع undefined دايماً — تم تصحيحها هنا كجزء من نفس التعديل (select فوق).
  const canReview = caller.has_archive_review_access || isSuperAdmin(caller) || isHeadNursing(caller);
  const nursing = isNursing(caller);
  // Owner 2026-11-19: reception / customer service archive scope (view the whole file; edits limited elsewhere)
  const reception = !!caller.has_archive_reception_access;
  const allowed = caller.has_archive_access || canReview || caller.has_archive_view_only || nursing || reception;
  const patientParam = new URL(req.url).searchParams.get("patient_id");
  // a doctor's account without any archive flag opens one thing here: the file of a patient he treats
  const treatingOnly = !allowed && !!patientParam && [caller.role, ...(caller.extra_roles ?? [])].includes("sono_doctor") && await treatsPatient(req, patientParam);
  if (!allowed && !treatingOnly) return json({ error: "مفيش صلاحية أرشيف المرضى" }, 403);
  let scope: string[] | null;
  try { scope = await patientBranchScope(req); } catch (e) { return json({ error: (e as Error).message }, 500); }
  if (scope && scope.length === 0) return json({ error: "مفيش صلاحية أرشيف المرضى" }, 403);
  const inScope = (b: string | null | undefined) => !scope || (!!b && scope.includes(b));
  // patient_files has no branch: filter through the embedded patient (inner join) when a branch limit applies
  const filesOf = (sel: string) => scope ? sel.replace("patients(full_name, patient_code)", "patients!inner(full_name, patient_code, branch_id)") : sel;
  // "طبيب سونو" بمعاينة فقط (من غير أرشيف كامل/مراجعة) — يشوف بس المرضى
  // المحالين له (patient_doctor_assignments)، مش الأرشيف كله
  const doctorOnly = caller.has_archive_view_only && !caller.has_archive_access && !canReview && !reception;

  const url = new URL(req.url);
  const patientId = url.searchParams.get("patient_id");
  const search = url.searchParams.get("search")?.trim();
  const reviewStatus = url.searchParams.get("review_status"); // pending/approved/rejected — للمراجع بس
  const statsMode = url.searchParams.get("stats") === "1";
  const page = Math.max(1, Number(url.searchParams.get("page") ?? "1") || 1);
  // سقف أعلى (2000) لازم لدعم "تصدير الكل" (Excel/PDF) لقائمة مرضى مفلترة —
  // الافتراضي العادي (20) زي ما هو، الرفع بس لو الواجهة طلبته صراحة وقت التصدير
  const pageSize = Math.min(20000, Math.max(1, Number(url.searchParams.get("page_size") ?? "20") || 20));
  // فلتر تاريخ اختياري لقائمة/بحث المرضى — created_at (تاريخ إضافة المريض)
  // أو last_visit_date (تاريخ آخر زيارة) حسب اختيار المستخدم، مش الاتنين مع بعض
  const dateField = url.searchParams.get("date_field") === "last_visit_date" ? "last_visit_date" : "created_at";
  const dateFrom = url.searchParams.get("date_from")?.trim();
  const dateTo = url.searchParams.get("date_to")?.trim();

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);

  // الداشبورد العام مش موجه لدكتور "معاينة محالة فقط" — مفيش له داعي
  if (statsMode && doctorOnly) return json({ error: "مفيش صلاحية" }, 403);

  // داشبورد عام: إجماليات + آخر الإضافات
  if (statsMode) {
    const [{ count: totalPatients }, { count: totalFiles }, { count: pendingReview }, recentPatients, recentFiles] =
      await Promise.all([
        (scope ? admin.from("patients").select("id", { count: "exact", head: true }).in("branch_id", scope) : admin.from("patients").select("id", { count: "exact", head: true })),
        (scope ? admin.from("patient_files").select("id, patients!inner(branch_id)", { count: "exact", head: true }).in("patients.branch_id", scope) : admin.from("patient_files").select("id", { count: "exact", head: true })),
        (scope ? admin.from("patient_files").select("id, patients!inner(branch_id)", { count: "exact", head: true }).eq("review_status", "pending").in("patients.branch_id", scope) : admin.from("patient_files").select("id", { count: "exact", head: true }).eq("review_status", "pending")),
        (scope ? admin.from("patients").select("id, patient_code, full_name, phone, email, created_at, branch_id, creator:admins!created_by(name)").in("branch_id", scope).order("created_at", { ascending: false }).limit(8) : admin.from("patients").select("id, patient_code, full_name, phone, email, created_at, branch_id, creator:admins!created_by(name)").order("created_at", { ascending: false }).limit(8)),
        (scope ? admin.from("patient_files").select(filesOf("id, file_name, category, review_status, uploaded_at, patient_id, patients(full_name, patient_code), uploader:admins!uploaded_by(name)")).in("patients.branch_id", scope).order("uploaded_at", { ascending: false }).limit(8) : admin.from("patient_files").select("id, file_name, category, review_status, uploaded_at, patient_id, patients(full_name, patient_code), uploader:admins!uploaded_by(name)").order("uploaded_at", { ascending: false }).limit(8)),
      ]);
    return json({
      total_patients: totalPatients ?? 0,
      total_files: totalFiles ?? 0,
      pending_review: pendingReview ?? 0,
      recent_patients: (recentPatients.data ?? []).map((p: any) => ({ ...p, created_by_name: p.creator?.name ?? null, creator: undefined })),
      recent_files: (recentFiles.data ?? []).map((f: any) => ({ ...f, uploaded_by_name: f.uploader?.name ?? null, uploader: undefined })),
    });
  }

  // لو patient_id متبعت، رجّع بيانات المريض + كل ملفاته مصنّفة
  if (patientId) {
    let treating = treatingOnly; // reads because he treats the patient: no phone, no identity / insurance documents
    if (doctorOnly) {
      const { data: assignment } = await admin
        .from("patient_doctor_assignments")
        .select("id")
        .eq("patient_id", patientId)
        .eq("doctor_id", caller.id)
        .eq("status", "pending")
        .maybeSingle();
      if (!assignment) {
        treating = await treatsPatient(req, patientId);
        if (!treating) return json({ error: "يُفتح هذا الملف للطبيب المعالج فقط: المريض غير محال إليك، وليست له زيارة معك." }, 403);
      }
    }
    const { data: patient, error: pErr } = await admin
      .from("patients")
      .select("id, patient_code, full_name, phone, email, status, gender, age, medical_record_no, last_visit_date, sent_to_nursing_at, created_at, phone_owner, phone_owner_note, branch_id")
      .eq("id", patientId)
      .maybeSingle();
    if (pErr || !patient || !inScope((patient as { branch_id?: string }).branch_id)) return json({ error: "المريض غير موجود" }, 404);

    let filesQuery = admin
      .from("patient_files")
      .select("id, category, file_name, file_size, mime_type, uploaded_at, uploaded_by, review_status, reviewed_by, reviewed_at, review_notes, other_description, uploader:admins!uploaded_by(name), reviewer:admins!reviewed_by(name)")
      .eq("patient_id", patientId)
      .order("uploaded_at", { ascending: false });
    if (reviewStatus) filesQuery = filesQuery.eq("review_status", reviewStatus);
    if (treating) filesQuery = filesQuery.not("category", "in", "(id_document,insurance)");
    const { data: rawFiles, error: fErr } = await filesQuery;
    if (fErr) return json({ error: fErr.message }, 500);
    const files = (rawFiles ?? []).map((f: any) => ({
      ...f,
      uploaded_by_name: f.uploader?.name ?? null,
      reviewed_by_name: f.reviewer?.name ?? null,
      uploader: undefined,
      reviewer: undefined,
    }));

    if (caller.has_archive_access || caller.has_archive_view_only || treating || reception) {
      await admin.from("archive_access_log").insert({
        patient_id: patientId,
        employee_id: caller.id,
        action: "view",
      });
    }

    if (treating) for (const k of ["phone", "email", "phone_owner", "phone_owner_note"]) delete (patient as Record<string, unknown>)[k];
    return json(treating ? { patient, files, treating: true } : { patient, files: files });
  }

  // وضع المراجعة: كل الملفات المعلّقة عبر كل المرضى (مش مربوطة بمريض واحد)
  if (reviewStatus && !canReview) return json({ error: "مفيش صلاحية مراجعة" }, 403);
  if (reviewStatus) {
    const from = (page - 1) * pageSize;
    const to = from + pageSize - 1;
    let reviewQuery = admin
      .from("patient_files")
      .select(filesOf("id, category, file_name, file_size, mime_type, uploaded_at, uploaded_by, review_status, other_description, patient_id, patients(full_name, patient_code), uploader:admins!uploaded_by(name)"), { count: "exact" })
      .eq("review_status", reviewStatus);
    if (scope) reviewQuery = reviewQuery.in("patients.branch_id", scope);
    const { data: rawFiles, error, count } = await reviewQuery
      .order("uploaded_at", { ascending: true })
      .range(from, to);
    if (error) return json({ error: error.message }, 500);
    const files = (rawFiles ?? []).map((f: any) => ({
      ...f,
      uploaded_by_name: f.uploader?.name ?? null,
      uploader: undefined,
    }));
    return json({ files: files, total: count ?? 0, page, page_size: pageSize });
  }

  // "طبيب سونو" (معاينة محالة فقط): بس المرضى المحالين له وقيد الكشف —
  // مش أرشيف كل المرضى، ومفيش بحث/صفحات هنا (طابور يومي صغير عادةً)
  if (doctorOnly) {
    const { data: rows, error } = await admin
      .from("patient_doctor_assignments")
      .select("id, assigned_at, patients(id, patient_code, full_name, phone, email, status, created_at, branch_id)")
      .eq("doctor_id", caller.id)
      .eq("status", "pending")
      .order("assigned_at", { ascending: true });
    if (error) return json({ error: error.message }, 500);
    const patients = (rows ?? [])
      .filter((r: any) => r.patients && inScope(r.patients.branch_id))
      .map((r: any) => ({ ...r.patients, assignment_id: r.id, assigned_at: r.assigned_at }));
    return json({ patients, total: patients.length, page: 1, page_size: patients.length });
  }

  // من غير patient_id: قائمة/بحث المرضى (اسم أو رقم أو patient_code)
  let query = admin
    .from("patients")
    .select("id, patient_code, full_name, phone, email, status, gender, age, medical_record_no, last_visit_date, sent_to_nursing_at, created_at, phone_owner, phone_owner_note, branch_id, creator:admins!created_by(name)", { count: "exact" })
    .order("created_at", { ascending: false });
  if (scope) query = query.in("branch_id", scope);

  if (search) {
    // ملحوظة: template literal هنا كان بيفشل نشر Edge Function بخطأ "Expected unicode
    // escape" من bundler دينو (على الأغلب بسبب الـ backtick المتداخل) — استُبدل
    // بـ concatenation عادي كإصلاح مطابق للنسخة المنشورة فعلياً (٢٠٢٦-٠٨-٢٣).
    query = query.or(
      "full_name.ilike.%" + search + "%,phone.ilike.%" + search + "%,phone_normalized.ilike.%" + search + "%,email.ilike.%" + search + "%,patient_code.ilike.%" + search + "%",
    );
  }
  if (dateFrom) query = query.gte(dateField, dateFrom);
  if (dateTo) query = query.lte(dateField, dateTo);

  const from = (page - 1) * pageSize;
  const to = from + pageSize - 1;
  const { data: patients, error, count } = await query.range(from, to);
  if (error) return json({ error: error.message }, 500);

  return json({ patients: (patients ?? []).map((p: any) => ({ ...p, created_by_name: p.creator?.name ?? null, creator: undefined })), total: count ?? 0, page, page_size: pageSize });
});
