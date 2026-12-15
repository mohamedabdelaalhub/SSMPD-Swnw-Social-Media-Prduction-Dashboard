// «الاجتماعات» (help 'meetings-gemini-checklist'): read one Gemini meeting-notes Google Doc as plain text, READ ONLY.
// Pure helpers so tests/meetings-notes-edge.cjs can run them with a fake fetch. The refresh token comes from the vault and is never
// returned, logged or shown; only the doc's name, creation time and text go back to the manager who pasted the link.
export const SCOPE = "https://www.googleapis.com/auth/drive.readonly";
type Fetch = (url: string, init?: RequestInit) => Promise<Response>;
type Env = (name: string) => string | undefined;

// https://docs.google.com/document/d/<id>/edit… , …/open?id=<id>, drive file links, or the bare id
export function docIdFrom(input: string): string | null {
  const s = String(input || "").trim();
  if (!s) return null;
  const m = s.match(/\/(?:document|file)(?:\/u\/\d+)?\/d\/([A-Za-z0-9_-]{10,100})/) || s.match(/[?&]id=([A-Za-z0-9_-]{10,100})/);
  if (m) return m[1];
  return /^[A-Za-z0-9_-]{20,100}$/.test(s) ? s : null;
}
export function isGoogleLink(input: string): boolean {
  try { const u = new URL(String(input || "").trim()); return u.protocol === "https:" && /(^|\.)google\.com$/.test(u.hostname); } catch { return false; }
}

export async function accessToken(refresh: string, env: Env, fetchImpl: Fetch): Promise<string> {
  const res = await fetchImpl("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: env("GOOGLE_OAUTH_CLIENT_ID") || "", client_secret: env("GOOGLE_OAUTH_CLIENT_SECRET") || "",
      refresh_token: refresh, grant_type: "refresh_token" }) });
  const t = await res.json().catch(() => ({})) as { access_token?: string };
  if (!res.ok || !t.access_token) throw new Error("ربط جوجل وقف — المالك يدوس «اربط حساب جوجل» تاني، أو الصق نص الملخص");
  return t.access_token;
}

export async function readNotes(docId: string, token: string, fetchImpl: Fetch): Promise<{ title: string; created: string; text: string }> {
  const h = { Authorization: "Bearer " + token };
  const meta = await fetchImpl(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(docId)}?fields=name,mimeType,createdTime&supportsAllDrives=true`, { headers: h });
  if (meta.status === 404 || meta.status === 403) throw new Error("الحساب المربوط مش شايف الملف ده — اعمله مشاركة مع الحساب المربوط، أو الصق نص الملخص");
  if (!meta.ok) throw new Error("جوجل ما ردّش — جرّب تاني بعد شوية، أو الصق نص الملخص");
  const m = await meta.json().catch(() => ({})) as { name?: string; mimeType?: string; createdTime?: string };
  if (m.mimeType !== "application/vnd.google-apps.document") throw new Error("اللينك ده مش ملف جوجل دوكس — افتح ملخص جيميناي وانسخ لينكه");
  const ex = await fetchImpl(`https://www.googleapis.com/drive/v3/files/${encodeURIComponent(docId)}/export?mimeType=text%2Fplain`, { headers: h });
  if (!ex.ok) throw new Error("مقدرتش أقرا الملف — جرّب تاني، أو الصق نص الملخص");
  const text = (await ex.text()).replace(/^﻿/, "").replace(/\r\n?/g, "\n");
  if (text.length > 200000) throw new Error("الملف كبير قوي — الصق جزء «الخطوات التالية» بس");
  return { title: String(m.name || ""), created: String(m.createdTime || ""), text };
}
