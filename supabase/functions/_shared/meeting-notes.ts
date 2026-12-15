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

// «الاجتماعات» الجزء التاني (migration 20261215700000): «احفظ وابعت الدعوات» makes the Google Meet link and puts the meeting in each
// invited person's Google Calendar, from the same linked Google account. Optional: without this scope the manager pastes a Meet link.
export const CAL_SCOPE = "https://www.googleapis.com/auth/calendar.events";
const CAL = "https://www.googleapis.com/calendar/v3/calendars/primary/events";
export type MeetInput = { title: string; starts_at: string; duration_min: number; emails: string[]; agenda?: string[]; repeat?: string; key: string };

export function eventBody(m: MeetInput, withMeet: boolean): Record<string, unknown> {
  const start = new Date(m.starts_at);
  if (isNaN(start.getTime())) throw new Error("ميعاد الاجتماع مش مفهوم");
  const mins = Math.min(480, Math.max(10, Math.round(Number(m.duration_min) || 60)));
  const end = new Date(start.getTime() + mins * 60000);
  const agenda = (m.agenda || []).map((a) => String(a).trim()).filter(Boolean).slice(0, 30);
  const emails = [...new Set((m.emails || []).map((e) => String(e).trim().toLowerCase()).filter((e) => /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e)))].slice(0, 80);
  const b: Record<string, unknown> = {
    summary: String(m.title || "").slice(0, 200),
    description: agenda.length ? "الأجندة:\n" + agenda.map((a, i) => `${i + 1}. ${a}`).join("\n") : "",
    start: { dateTime: start.toISOString(), timeZone: "Africa/Cairo" },
    end: { dateTime: end.toISOString(), timeZone: "Africa/Cairo" },
    attendees: emails.map((email) => ({ email })),
    reminders: { useDefault: false, overrides: [{ method: "popup", minutes: 15 }] },
  };
  if (m.repeat === "weekly") b.recurrence = ["RRULE:FREQ=WEEKLY"];
  if (m.repeat === "biweekly") b.recurrence = ["RRULE:FREQ=WEEKLY;INTERVAL=2"];
  if (withMeet) b.conferenceData = { createRequest: { requestId: String(m.key).replace(/[^A-Za-z0-9-]/g, "").slice(0, 60) || "ssmpd", conferenceSolutionKey: { type: "hangoutsMeet" } } };
  return b;
}

async function calError(res: Response): Promise<Error> {
  if (res.status === 401 || res.status === 403) return new Error("حساب جوجل المربوط مش مسموح له بالتقويم — المالك يربطه تاني ويوافق على «التقويم»، أو الصق لينك ميت بنفسك");
  if (res.status === 404 || res.status === 410) return new Error("الاجتماع مش موجود في تقويم جوجل");
  return new Error("جوجل ما ردّش — جرّب تاني بعد شوية، أو الصق لينك ميت بنفسك");
}

// new event (with a Meet link) or an update of the same event (same link); invitations go from Google to each invited email
export async function saveMeet(m: MeetInput, token: string, eventId: string | null, fetchImpl: Fetch): Promise<{ meet_url: string; event_id: string }> {
  const h = { Authorization: "Bearer " + token, "Content-Type": "application/json" };
  const id = eventId && /^[A-Za-z0-9_-]{5,1024}$/.test(eventId) ? eventId : null;
  const res = await fetchImpl(id ? `${CAL}/${encodeURIComponent(id)}?conferenceDataVersion=1&sendUpdates=all` : `${CAL}?conferenceDataVersion=1&sendUpdates=all`,
    { method: id ? "PATCH" : "POST", headers: h, body: JSON.stringify(eventBody(m, !id)) });
  if (!res.ok) throw await calError(res);
  const e = await res.json().catch(() => ({})) as { id?: string; hangoutLink?: string; conferenceData?: { entryPoints?: { entryPointType?: string; uri?: string }[] } };
  const url = String(e.hangoutLink || (e.conferenceData?.entryPoints || []).find((p) => p.entryPointType === "video")?.uri || "");
  if (!/^https:\/\/meet\.google\.com\/[a-z0-9-]{3,}$/i.test(url) || !e.id) throw new Error("جوجل ما عملش لينك ميت — الصق لينك ميت بنفسك");
  return { meet_url: url, event_id: String(e.id) };
}

export async function cancelMeet(eventId: string, token: string, fetchImpl: Fetch): Promise<boolean> {
  if (!/^[A-Za-z0-9_-]{5,1024}$/.test(String(eventId || ""))) return false;
  const res = await fetchImpl(`${CAL}/${encodeURIComponent(eventId)}?sendUpdates=all`, { method: "DELETE", headers: { Authorization: "Bearer " + token } });
  if (res.ok || res.status === 404 || res.status === 410) return true;
  throw await calError(res);
}
