// نسخ المعاينة الخفيفة للصور المؤرشفة (bucket content-previews، مسار <content_id>/<drive_id>.jpg).
// الداشبورد بيعرضها بدل Drive (Drive بطيء جداً في العرض)، ولو مش موجودة بيرجع لـ Drive. أي فشل هنا ما يوقفش الأرشفة.
import { Image } from "https://deno.land/x/imagescript@1.3.0/mod.ts";

export const PREVIEW_BUCKET = "content-previews";
export const PREVIEW_WIDTH = 1080;
const MAX_PREVIEW_BYTES = 3 * 1024 * 1024;

export function driveIdOf(url: unknown, fallback?: string | null): string | null {
  let id: string | null = null;
  if (typeof url === "string") {
    try {
      const u = new URL(url);
      if (u.hostname === "drive.google.com") id = (/\/d\/([A-Za-z0-9_-]+)/.exec(u.pathname) || [])[1] || u.searchParams.get("id");
    } catch { /* رابط غير صالح */ }
  }
  id = id || fallback || null;
  return id && /^[A-Za-z0-9_-]+$/.test(id) ? id : null;
}

export function previewPath(contentId: string, driveId: string): string {
  return `${contentId}/${driveId}.jpg`;
}

// JPEG بعرض 1080 كحد أقصى، والشفافية على خلفية بيضا (JPEG مالوش شفافية).
export async function makePreviewJpeg(bytes: Uint8Array): Promise<Uint8Array> {
  const img = await Image.decode(bytes);
  if (img.width > PREVIEW_WIDTH) img.resize(PREVIEW_WIDTH, Image.RESIZE_AUTO);
  const out = new Image(img.width, img.height).fill(0xffffffff);
  out.composite(img, 0, 0);
  let quality = 80, jpg = await out.encodeJPEG(quality);
  while (jpg.length > MAX_PREVIEW_BYTES && quality > 50) { quality -= 10; jpg = await out.encodeJPEG(quality); }
  return jpg;
}

// deno-lint-ignore no-explicit-any
export async function storePreview(admin: any, contentId: string, driveId: string, source: Uint8Array): Promise<string> {
  const jpg = await makePreviewJpeg(source);
  const path = previewPath(contentId, driveId);
  const up = await admin.storage.from(PREVIEW_BUCKET).upload(path, new Blob([jpg], { type: "image/jpeg" }), { contentType: "image/jpeg", upsert: true });
  if (up.error) throw new Error(up.error.message);
  return path;
}

// قراءة ملف من Google Drive بحساب الخدمة (نفس حساب نشر الموقع) — للصور اللي اتمسحت من التخزين بعد الأرشفة.
let googleTokenCache: { token: string; expiresAt: number } | null = null;
function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i]);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}
const base64UrlJson = (value: unknown) => base64Url(new TextEncoder().encode(JSON.stringify(value)));
function pemToPkcs8(pem: string): ArrayBuffer {
  const clean = pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\s+/g, "");
  const binary = atob(clean);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}
async function driveToken(): Promise<string> {
  if (googleTokenCache && googleTokenCache.expiresAt > Date.now() + 60_000) return googleTokenCache.token;
  const raw = Deno.env.get("META_PUBLISH_GOOGLE_SERVICE_ACCOUNT_KEY");
  if (!raw) throw new Error("DRIVE_SERVICE_ACCOUNT_MISSING");
  let sa: { client_email?: string; private_key?: string };
  try { sa = JSON.parse(raw); } catch { throw new Error("DRIVE_SERVICE_ACCOUNT_INVALID"); }
  if (!sa.client_email || !sa.private_key) throw new Error("DRIVE_SERVICE_ACCOUNT_INVALID");
  const tokenUri = "https://oauth2.googleapis.com/token", now = Math.floor(Date.now() / 1000);
  const signingInput = base64UrlJson({ alg: "RS256", typ: "JWT" }) + "." +
    base64UrlJson({ iss: sa.client_email, scope: "https://www.googleapis.com/auth/drive.readonly", aud: tokenUri, iat: now, exp: now + 3600 });
  const key = await crypto.subtle.importKey("pkcs8", pemToPkcs8(sa.private_key), { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(signingInput));
  const res = await fetch(tokenUri, {
    method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion: signingInput + "." + base64Url(new Uint8Array(signature)) }),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok || !data.access_token) throw new Error("DRIVE_AUTH_FAILED");
  googleTokenCache = { token: data.access_token, expiresAt: Date.now() + Math.max(60, Number(data.expires_in || 3600) - 60) * 1000 };
  return data.access_token;
}
export async function readDriveImage(driveId: string, maxBytes: number): Promise<Uint8Array> {
  const token = await driveToken();
  const response = await fetch("https://www.googleapis.com/drive/v3/files/" + encodeURIComponent(driveId) + "?alt=media&supportsAllDrives=true", {
    headers: { Authorization: "Bearer " + token }, redirect: "error", signal: AbortSignal.timeout(60_000),
  });
  if (!response.ok) { await response.body?.cancel(); throw new Error(response.status === 403 || response.status === 404 ? "DRIVE_ACCESS_DENIED" : "DRIVE_DOWNLOAD_FAILED_" + response.status); }
  const bytes = new Uint8Array(await response.arrayBuffer());
  if (!bytes.length || bytes.length > maxBytes) throw new Error("DRIVE_FILE_SIZE");
  return bytes;
}
