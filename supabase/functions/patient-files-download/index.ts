import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;

// --- portal visibility (keep identical in every patient-portal function; checked by test/portal-visibility.cjs) ---
// A record reaches the patient portal 24h after it was created, unless a doctor/staff member
// approved it earlier ("approved") or hid it ("hidden"). Fails closed if the lookup fails.
const PORTAL_VISIBILITY_DELAY_MS = 24 * 60 * 60 * 1000;
// deno-lint-ignore no-explicit-any
async function loadPortalVisibility(admin: any, patientIds: string[]): Promise<Map<string, string>> {
  const map = new Map<string, string>();
  if (!patientIds.length) return map;
  const { data, error } = await admin.from("patient_portal_visibility")
    .select("entity_type, entity_id, portal_status").in("patient_id", patientIds);
  if (error) throw new Error("PORTAL_VISIBILITY_UNAVAILABLE");
  for (const r of data || []) map.set(r.entity_type + ":" + r.entity_id, r.portal_status);
  return map;
}
function isPortalVisible(map: Map<string, string>, entityType: string, entityId: string, createdAt: unknown, now = Date.now()): boolean {
  const status = map.get(entityType + ":" + entityId);
  if (status === "approved") return true;
  if (status === "hidden" || status === "internal") return false;
  const t = new Date(String(createdAt || "")).getTime();
  return Number.isFinite(t) && t > 0 && now - t >= PORTAL_VISIBILITY_DELAY_MS;
}
// --- end portal visibility ---

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
  "Access-Control-Expose-Headers": "Content-Disposition, Content-Type",
};

const PATIENT_PORTAL_CATEGORIES = new Set([
  "insurance",
  "radiology",
  "lab_result",
  "prescription",
  "physical_therapy",
  "medical_report",
  "eeg",
  "invoice",
  "other",
]);

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
  });
}

async function getAuthenticatedUser(req: Request) {
  const authHeader = req.headers.get("Authorization");
  if (!authHeader || !authHeader.toLowerCase().startsWith("bearer ")) return null;
  const userClient = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user }, error } = await userClient.auth.getUser();
  if (error || !user) return null;
  return user;
}

async function getCallerAdmin(userId: string, admin: ReturnType<typeof createClient>) {
  const { data: row } = await admin
    .from("admins")
    .select("id, role, has_archive_access, has_archive_review_access, has_archive_view_only, has_archive_reception_access, active, admin_extra_roles!admin_id(role)")
    .eq("user_id", userId)
    .eq("active", true)
    .maybeSingle();
  if (!row) return null;
  const extra = (row as unknown as { admin_extra_roles?: { role: string }[] }).admin_extra_roles;
  return { ...row, extra_roles: (extra ?? []).map((r: { role: string }) => r.role) };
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

function base64url(input: Uint8Array | string): string {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  let str = "";
  bytes.forEach((b) => (str += String.fromCharCode(b)));
  return btoa(str).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function importPrivateKey(pem: string): Promise<CryptoKey> {
  const pemContents = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, "")
    .replace(/-----END PRIVATE KEY-----/, "")
    .replace(/\s/g, "");
  const binaryDer = Uint8Array.from(atob(pemContents), (c) => c.charCodeAt(0));
  return crypto.subtle.importKey(
    "pkcs8",
    binaryDer.buffer,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
}

async function getDriveAccessToken(): Promise<string> {
  const rawKey = Deno.env.get("GOOGLE_SERVICE_ACCOUNT_KEY");
  if (!rawKey) throw new Error("GOOGLE_SERVICE_ACCOUNT_KEY غير مضبوط");
  const key = JSON.parse(rawKey);
  const now = Math.floor(Date.now() / 1000);
  const header = { alg: "RS256", typ: "JWT" };
  const claim = {
    iss: key.client_email,
    scope: "https://www.googleapis.com/auth/drive",
    aud: "https://oauth2.googleapis.com/token",
    exp: now + 3600,
    iat: now,
  };
  const signingInput = `${base64url(JSON.stringify(header))}.${base64url(JSON.stringify(claim))}`;
  const cryptoKey = await importPrivateKey(key.private_key);
  const signature = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    new TextEncoder().encode(signingInput),
  );
  const jwt = `${signingInput}.${base64url(new Uint8Array(signature))}`;

  const tokenRes = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });
  const tokenJson = await tokenRes.json();
  if (!tokenRes.ok) throw new Error("فشل توليد Google access token: " + JSON.stringify(tokenJson));
  return tokenJson.access_token as string;
}

async function hasEffectivePortalAccess(
  admin: ReturnType<typeof createClient>,
  accountId: string,
  patientId: string,
) {
  const { data: rows, error } = await admin
    .from("patient_account_access")
    .select("id, verification_status, revoked_at, expires_at")
    .eq("account_id", accountId)
    .eq("patient_id", patientId)
    .eq("verification_status", "approved");
  if (error) throw error;
  const now = Date.now();
  return (rows || []).some((r: any) =>
    !r.revoked_at && (!r.expires_at || new Date(r.expires_at).getTime() > now)
  );
}

// A file is downloadable from the portal when it is visible itself, or when it is an image
// attached to a report that is visible (so approving a report early also releases its images).
// deno-lint-ignore no-explicit-any
async function fileVisibleInPortal(admin: any, fileRow: any): Promise<boolean> {
  if (fileRow.review_status === "rejected") return false; // refused by the reviewer: never, also not as an image of a visible report
  const visibility = await loadPortalVisibility(admin, [fileRow.patient_id]);
  if (visibility.get("patient_file:" + fileRow.id) === "hidden" || visibility.get("patient_file:" + fileRow.id) === "internal") return false;
  if (isPortalVisible(visibility, "patient_file", fileRow.id, fileRow.uploaded_at)) return true;
  for (const [entityType, linkTable, reportTable, key] of [
    ["echo_report", "patient_echo_report_images", "patient_echo_reports", "echo_report_id"],
    ["dental_report", "patient_dental_report_images", "patient_dental_reports", "dental_report_id"],
    ["physio_report", "patient_physio_report_images", "patient_physio_reports", "physio_report_id"],
  ]) {
    const { data: links, error } = await admin.from(linkTable).select(key).eq("patient_file_id", fileRow.id);
    if (error) throw new Error("PORTAL_VISIBILITY_UNAVAILABLE");
    const ids = (links || []).map((l: any) => l[key]).filter(Boolean);
    if (!ids.length) continue;
    const { data: reports, error: rErr } = await admin.from(reportTable).select("id, patient_id, created_at").in("id", ids);
    if (rErr) throw new Error("PORTAL_VISIBILITY_UNAVAILABLE");
    if ((reports || []).some((r: any) => r.patient_id === fileRow.patient_id && isPortalVisible(visibility, entityType, r.id, r.created_at))) return true;
  }
  return false;
}

async function authorizePortalAccess(
  admin: ReturnType<typeof createClient>,
  userId: string,
  fileRow: any,
) {
  const { data: account, error: accountError } = await admin
    .from("patient_accounts")
    .select("id, status, activation_completed_at")
    .eq("auth_user_id", userId)
    .maybeSingle();
  if (accountError) return { error: accountError.message, status: 500 };
  if (!account || account.status !== "active" || !account.activation_completed_at) {
    return { error: "PATIENT_ACCOUNT_NOT_ACTIVATED", status: 403 };
  }
  if (!PATIENT_PORTAL_CATEGORIES.has(fileRow.category)) {
    return { error: "FILE_NOT_AVAILABLE_IN_PORTAL", status: 403 };
  }

  let allowed = false;
  try {
    allowed = await hasEffectivePortalAccess(admin, account.id, fileRow.patient_id);
  } catch (e) {
    return { error: String((e as Error).message || e), status: 500 };
  }
  if (!allowed) return { error: "NO_APPROVED_MEDICAL_ACCESS", status: 403 };
  try {
    if (!(await fileVisibleInPortal(admin, fileRow))) return { error: "FILE_NOT_YET_AVAILABLE_IN_PORTAL", status: 403 };
  } catch (e) {
    return { error: String((e as Error).message || e), status: 500 };
  }
  return { account };
}


// «أرشيف المرضى لكل فرع» (owner 2026-12-10, migrations 20261210400000/20261210410000): this function works with the service role (RLS off),
// so it asks the database AS THE CALLER whether the patient is in their branch scope (public.patient_in_scope). Fails closed.
async function patientInScope(req: Request, patientId: string): Promise<boolean> {
  const c = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { data, error } = await c.rpc("patient_in_scope", { p_patient: patientId });
  if (error) throw new Error("تعذر التأكد من فرع المريض: " + error.message);
  return data === true;
}

// «الدكتور المعالج يقراه» (owner 2026-12-27, migration 20261227160000): asked as the caller; any error or an older database = no.
// Identity and insurance documents are not part of what he reads.
async function treatsPatient(req: Request, file: { patient_id: string; category: string }): Promise<boolean> {
  if (["id_document", "insurance"].includes(file.category)) return false;
  const c = createClient(SUPABASE_URL, ANON_KEY, { global: { headers: { Authorization: req.headers.get("Authorization") ?? "" } } });
  const { data, error } = await c.rpc("patient_file_access", { p_patient: file.patient_id });
  return !error && !!data && (data as { treating?: boolean }).treating === true;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS });
  if (req.method !== "GET") return json({ error: "Method not allowed" }, 405);

  const user = await getAuthenticatedUser(req);
  if (!user) return json({ error: "غير مصرح — سجّل دخولك تاني" }, 401);

  const url = new URL(req.url);
  const fileId = url.searchParams.get("file_id");
  const mode = url.searchParams.get("mode") === "preview" ? "preview" : "download";
  const requestedContext = url.searchParams.get("context") === "portal" ? "portal" : "auto";
  if (!fileId) return json({ error: "file_id مطلوب" }, 400);

  const admin = createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
  const { data: fileRow, error } = await admin
    .from("patient_files")
    .select("id, patient_id, category, drive_file_id, file_name, mime_type, uploaded_at, review_status")
    .eq("id", fileId)
    .maybeSingle();
  if (error || !fileRow) return json({ error: "الملف غير موجود" }, 404);

  let caller: any = null;
  let portalAccount: any = null;

  // Explicit portal context always uses patient-portal authorization, even when
  // the same Supabase Auth user also exists in admins. This prevents employee
  // archive permissions from leaking into the patient portal (and vice versa).
  if (requestedContext === "portal") {
    const portalAuth: any = await authorizePortalAccess(admin, user.id, fileRow);
    if (!portalAuth.account) return json({ error: portalAuth.error }, portalAuth.status || 403);
    portalAccount = portalAuth.account;
  } else {
    // Backward-compatible auto mode: staff callers keep the existing archive
    // authorization path; non-staff callers fall back to portal authorization.
    caller = await getCallerAdmin(user.id, admin);
    if (caller) {

      const canReviewOrFull = caller.has_archive_access || caller.has_archive_review_access || isSuperAdmin(caller) || isHeadNursing(caller);
      const reception = !!caller.has_archive_reception_access; // Owner 2026-11-19: reception / CS archive scope can open files
      const doctorOnly = caller.has_archive_view_only && !canReviewOrFull && !reception;
      const allowed = canReviewOrFull || caller.has_archive_view_only || isNursing(caller) || reception;
      const doctorAccount = [caller.role, ...(caller.extra_roles ?? [])].includes("sono_doctor");
      if (!allowed && !(doctorAccount && await treatsPatient(req, fileRow))) return json({ error: "مفيش صلاحية أرشيف المرضى" }, 403);
      try { if (!(await patientInScope(req, fileRow.patient_id))) return json({ error: "الملف غير موجود" }, 404); } catch (e) { return json({ error: (e as Error).message }, 500); }

      if (doctorOnly) {
        const { data: assignment } = await admin
          .from("patient_doctor_assignments")
          .select("id")
          .eq("patient_id", fileRow.patient_id)
          .eq("doctor_id", caller.id)
          .eq("status", "pending")
          .maybeSingle();
        if (!assignment && !(await treatsPatient(req, fileRow))) return json({ error: "السجل ده مش محال لك" }, 403);
      }
    } else {
      const portalAuth: any = await authorizePortalAccess(admin, user.id, fileRow);
      if (!portalAuth.account) return json({ error: portalAuth.error }, portalAuth.status || 403);
      portalAccount = portalAuth.account;
    }
  }

  let token: string;
  try {
    token = await getDriveAccessToken();
  } catch (e) {
    return json({ error: "فشل الاتصال بـ Google Drive: " + (e as Error).message }, 502);
  }

  const driveRes = await fetch(
    `https://www.googleapis.com/drive/v3/files/${encodeURIComponent(fileRow.drive_file_id)}?alt=media`,
    { headers: { Authorization: `Bearer ${token}` } },
  );
  if (!driveRes.ok) {
    return json({ error: "فشل تحميل الملف من Drive: " + (await driveRes.text()) }, 502);
  }

  if (portalAccount) {
    await admin.from("patient_portal_audit_log").insert({
      account_id: portalAccount.id,
      action: mode === "preview" ? "portal_file_preview" : "portal_file_download",
      entity_type: "patient_files",
      entity_id: fileRow.id,
      metadata: { patient_id: fileRow.patient_id, authorization_context: "portal" },
    });
  } else if (caller) {
    await admin.from("archive_access_log").insert({
      file_id: fileRow.id,
      patient_id: fileRow.patient_id,
      employee_id: caller.id,
      action: "download",
    });
  }

  const encodedName = encodeURIComponent(fileRow.file_name || "file");
  const disposition = mode === "preview" ? "inline" : "attachment";
  return new Response(driveRes.body, {
    status: 200,
    headers: {
      ...CORS,
      "Content-Type": fileRow.mime_type || "application/octet-stream",
      "Content-Disposition": `${disposition}; filename*=UTF-8''${encodedName}`,
      "Cache-Control": "private, no-store, max-age=0",
      "Pragma": "no-cache",
      "X-Content-Type-Options": "nosniff",
    },
  });
});
