// «مصروفات ومطالبات» PR3 — read-only Gmail sync for the two linked mailboxes (help 424). Used by ec-sync (hourly) and ec-gmail («اقرا دلوقتي»).
// Only gmail.readonly: messages.list + messages.get. Never modify / send / delete. Only the account's own senders are queried.
// Each new mail: the plain text (no attachments, except a platform invoice PDF ≤ 3 MB that is sent to Claude to read the cases — the PDF
// itself is never stored), then Claude (Haiku 5.5, internal) returns the receipt fields → raw rows (source 'gmail').
// Nothing here logs mail content or tokens.
import { llmJson } from "./llm.ts";

export type Account = { id: string; kind: "personal" | "center"; email: string | null; senders: string[]; read_after: string | null; last_sync_at: string | null; token: string };
type Row = { tab: "tx" | "oe" | "claims" | "claim_lines"; row_key: string; match_key: string | null; payload: Record<string, unknown> };

const s = { type: "string" };
const CHARGE = { type: "object", additionalProperties: false, required: ["date", "time", "amount", "currency", "original_amount", "original_currency", "vendor", "card_last4", "op_code", "account_ref", "description"],
  properties: { date: s, time: s, amount: s, currency: s, original_amount: s, original_currency: s, vendor: s, card_last4: s, op_code: s, account_ref: s, description: s } };
const LINE = { type: "object", additionalProperties: false, required: ["doctor", "patient", "visit_date", "service", "price", "visit_status", "percent", "commission", "line_no"],
  properties: { doctor: s, patient: s, visit_date: s, service: s, price: s, visit_status: s, percent: s, commission: s, line_no: s } };
export const MAIL_SCHEMA = { type: "object", additionalProperties: false, required: ["kind", "charges", "claim", "claim_lines", "summary"],
  properties: {
    kind: { type: "string", enum: ["card_charge", "claim", "other"] },
    charges: { type: "array", items: CHARGE },
    claim: { type: "object", additionalProperties: false, required: ["platform", "claim_no", "month", "claim_date", "due_date", "amount"],
      properties: { platform: s, claim_no: s, month: s, claim_date: s, due_date: s, amount: s } },
    claim_lines: { type: "array", items: LINE },
    summary: s,
  } };
export const MAIL_SYSTEM = `You read ONE e-mail for an Egyptian clinic's accounts and return the receipt data in it. Copy values exactly; never invent; unknown = "".
- kind "card_charge": a payment receipt / charge to a card (Meta / Facebook ads receipt, Google Ads / Google Payments receipt, subscriptions).
  charges: one item per charge: date YYYY-MM-DD, time HH:MM, amount = amount charged in EGP (digits with a dot); if the receipt is in another
  currency put it in original_amount + original_currency and leave amount "" unless the EGP amount is shown; vendor exactly as written (e.g.
  "Meta Platforms" / "Google Ads"); card_last4 (4 digits) if shown; op_code = the transaction / reference / receipt number; account_ref = the
  ad account id if shown; description = one short Arabic line.
- kind "claim": a booking platform (CliniDo / Vezeeta / Akshef …) invoice or claim to the clinic. claim: platform (as written), claim_no
  (invoice number), month YYYY-MM of the visits, claim_date, due_date (YYYY-MM-DD), amount (total due, EGP). claim_lines: one per patient case
  in the invoice (successful AND not completed visits): doctor, patient (as written), visit_date YYYY-MM-DD, service, price, visit_status
  "ناجحة" or "لم تتم", percent (e.g. 25), commission (0 for not completed), line_no (1, 2, … in invoice order).
- kind "other": anything else (no charges, empty claim).
Digits always 0-9. summary: one short Arabic line of what the mail is.`;

const latin = (v: string) => v.replace(/[٠-٩]/g, (c) => String(c.charCodeAt(0) - 1632));
const num = (v: unknown) => { const t = latin(String(v ?? "")).replace(/[,\s]/g, ""); return /^\d+(\.\d+)?$/.test(t) ? Math.round(Number(t) * 100) / 100 : null; };
const day = (v: unknown) => { const t = latin(String(v ?? "")); return /^\d{4}-\d{2}-\d{2}$/.test(t) ? t : ""; };

export function senderQuery(a: Pick<Account, "senders" | "read_after" | "last_sync_at">): string {
  const after = a.last_sync_at ? new Date(new Date(a.last_sync_at).getTime() - 2 * 86400000) : a.read_after ? new Date(a.read_after) : new Date(Date.now() - 30 * 86400000);
  const from = a.senders.map((x) => x.replace(/[^\w@.\-]/g, "")).filter(Boolean).join(" OR ");
  return `from:(${from}) after:${Math.floor(after.getTime() / 1000)} -in:spam -in:trash`;
}

// receipt data → raw rows; the row key holds the Gmail message-id (stable), never the card digits
export function toRows(messageId: string, x: any): Row[] {
  const rows: Row[] = [];
  if (x?.kind === "card_charge") {
    (x.charges || []).forEach((c: any, i: number) => {
      const amount = num(c.amount), d = day(c.date);
      if (amount === null || amount <= 0 || !d) return;
      const vendor = String(c.vendor || "").trim() || "—", code = String(c.op_code || "").trim();
      const tab = /facebook|meta|facebk/i.test(vendor) ? "tx" : "oe";
      rows.push({ tab, row_key: `gmail|${messageId}|${i + 1}`, match_key: code ? `${d}|${amount.toFixed(2)}|${code.toUpperCase()}` : null,
        payload: { date: d, month: d.slice(0, 7), time: String(c.time || ""), kind: "charge", amount, vendor, description: String(c.description || "إيصال على الإيميل"),
          op_code: code, card_last4: /^\d{4}$/.test(String(c.card_last4 || "")) ? String(c.card_last4) : "", verification: "مؤكد", source_label: "إيصال على الإيميل",
          source_file: messageId, currency: String(c.currency || "EGP"), original_amount: num(c.original_amount), notes: c.account_ref ? `حساب ${c.account_ref}` : "" } });
    });
  } else if (x?.kind === "claim" && x.claim?.claim_no && x.claim?.platform) {
    const platform = String(x.claim.platform).trim(), no = String(x.claim.claim_no).trim(), month = latin(String(x.claim.month || "")).slice(0, 7);
    rows.push({ tab: "claims", row_key: `${platform.toLowerCase()}|${no}`, match_key: null, payload: { platform, month, claim_no: no, claim_date: day(x.claim.claim_date),
      due_date: day(x.claim.due_date), amount: num(x.claim.amount), status: "غير مسدد", details: "من الإيميل", source: "إيميل المركز", message_id: messageId } });
    (x.claim_lines || []).forEach((l: any, i: number) => {
      if (!String(l.patient || "").trim()) return;
      const ln = latin(String(l.line_no || "")).replace(/\D/g, "") || String(i + 1);
      rows.push({ tab: "claim_lines", row_key: `${platform.toLowerCase()}|${no}|${ln}`, match_key: null, payload: { platform, claim_no: no, month, doctor: String(l.doctor || ""),
        patient: String(l.patient), visit_date: day(l.visit_date), service: String(l.service || ""), price: num(l.price),
        visit_status: /لم/.test(String(l.visit_status || "")) ? "failed" : "success", visit_status_text: String(l.visit_status || ""), percent: num(l.percent),
        commission: num(l.commission) ?? 0, line_no: ln, source_file: messageId } });
    });
  }
  return rows;
}

function b64url(s: string) { return atob(s.replace(/-/g, "+").replace(/_/g, "/")); }
function utf8(bin: string) { const b = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) b[i] = bin.charCodeAt(i); return new TextDecoder().decode(b); }
export function mailText(payload: any): { text: string; pdfs: { id: string; size: number; name: string }[] } {
  let plain = "", html = ""; const pdfs: { id: string; size: number; name: string }[] = [];
  const walk = (p: any) => {
    if (!p) return;
    const mt = String(p.mimeType || "");
    if (mt === "text/plain" && p.body?.data) plain += utf8(b64url(p.body.data)) + "\n";
    else if (mt === "text/html" && p.body?.data) html += utf8(b64url(p.body.data)) + "\n";
    else if (mt === "application/pdf" && p.body?.attachmentId) pdfs.push({ id: p.body.attachmentId, size: Number(p.body.size) || 0, name: String(p.filename || "") });
    (p.parts || []).forEach(walk);
  };
  walk(payload);
  const text = plain.trim() || html.replace(/<style[\s\S]*?<\/style>/gi, " ").replace(/<br\s*\/?>/gi, "\n").replace(/<\/(p|div|tr|li|h\d)>/gi, "\n").replace(/<[^>]+>/g, " ")
    .replace(/&nbsp;/g, " ").replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/[ \t]+/g, " ").replace(/ *\n */g, "\n").replace(/\n+/g, "\n").trim();
  return { text: text.slice(0, 60000), pdfs };
}
const header = (m: any, n: string) => String((m.payload?.headers || []).find((h: any) => String(h.name).toLowerCase() === n.toLowerCase())?.value || "");

// «إعداد ربط جوجل» (20261205260000): the Client ID / secret the owner pasted in the dashboard live in the vault, read through the
// service-role-only RPC ec_google_client_get; the env vars GOOGLE_OAUTH_CLIENT_ID / _SECRET stay as the fallback.
export async function googleClient(client: any, env: (n: string) => string | undefined = (n) => (globalThis as any).Deno?.env?.get(n)) {
  let id = "", secret = "";
  try { const { data } = await client.rpc("ec_google_client_get"); id = String(data?.client_id || ""); secret = String(data?.client_secret || ""); } catch { /* not applied */ }
  return { id: id || env("GOOGLE_OAUTH_CLIENT_ID") || "", secret: secret || env("GOOGLE_OAUTH_CLIENT_SECRET") || "" };
}
// an env reader that answers the Google client from the vault first
export async function googleEnv(client: any, env: (n: string) => string | undefined = (n) => (globalThis as any).Deno?.env?.get(n)) {
  const g = await googleClient(client, env);
  return (n: string) => n === "GOOGLE_OAUTH_CLIENT_ID" ? g.id : n === "GOOGLE_OAUTH_CLIENT_SECRET" ? g.secret : env(n);
}

async function accessToken(refresh: string, env: (n: string) => string | undefined) {
  const res = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: env("GOOGLE_OAUTH_CLIENT_ID") || "", client_secret: env("GOOGLE_OAUTH_CLIENT_SECRET") || "", refresh_token: refresh, grant_type: "refresh_token" }) });
  const d = await res.json().catch(() => ({}));
  if (!res.ok || !d.access_token) throw new Error(d.error === "invalid_grant" ? "الربط انتهى — دوس «اربط» تاني" : "تعذر الدخول لجوجل");
  return String(d.access_token);
}

// client: a service-role supabase client. Returns per account {kind, read, rows} — counts only.
export async function syncGmail(client: any, env: (n: string) => string | undefined = (n) => (globalThis as any).Deno?.env?.get(n)) {
  const out: { kind: string; read: number; rows: number; error?: string }[] = [];
  const { data: due, error } = await client.rpc("ec_gmail_due");
  if (!error && Array.isArray(due) && due.length) env = await googleEnv(client, env);
  if (error || !Array.isArray(due)) return out;            // PR3 not applied yet → nothing
  for (const a of due as Account[]) {
    let read = 0, rows = 0;
    try {
      const token = await accessToken(a.token, env);
      const g = (path: string) => fetch("https://gmail.googleapis.com/gmail/v1/users/me/" + path, { headers: { Authorization: "Bearer " + token } })
        .then(async (r) => { if (!r.ok) throw new Error(`Gmail ${r.status}`); return r.json(); });
      const list = await g("messages?maxResults=40&q=" + encodeURIComponent(senderQuery(a)));
      const ids: string[] = (list.messages || []).map((m: any) => String(m.id));
      const { data: known } = await client.rpc("ec_gmail_known", { p_account: a.id, p_ids: ids });
      for (const id of ids.filter((x) => !(known || []).includes(x)).slice(0, 10)) {   // ≤ 10 new mails per account per run (edge time limit)
        const m = await g(`messages/${id}?format=full`);
        const from = header(m, "From"), subject = header(m, "Subject");
        // the sender filter is checked again here (Gmail's from: is a search, not a guarantee)
        if (!a.senders.some((x) => from.toLowerCase().includes(x.toLowerCase()))) continue;
        const { text, pdfs } = mailText(m.payload);
        const docs: { mediaType: string; data: string }[] = [];
        if (a.kind === "center") {
          const pdf = pdfs.find((p) => p.size > 0 && p.size <= 3 * 1024 * 1024);
          if (pdf) {
            const att = await g(`messages/${id}/attachments/${pdf.id}`);
            if (att?.data) docs.push({ mediaType: "application/pdf", data: String(att.data).replace(/-/g, "+").replace(/_/g, "/") });
          }
        }
        const r = await llmJson<any>({ fn: "ec-gmail", system: MAIL_SYSTEM, schemaName: "mail_receipt", schema: MAIL_SCHEMA,
          input: `From: ${from}\nSubject: ${subject}\nDate: ${header(m, "Date")}\n\n${text.slice(0, 20000)}`, documents: docs.length ? docs : undefined,
          claudeModel: "claude-haiku-5-5", openaiModel: "gpt-5-mini", effort: "low", maxTokens: 6000, timeoutMs: 90000 });
        const x = r.ok ? r.data : null;
        const rr = x ? toRows(id, x) : [];
        const { data: st } = await client.rpc("ec_gmail_store", { p_account: a.id, p: { message_id: id, thread_id: m.threadId, from, subject,
          sent_at: m.internalDate ? new Date(Number(m.internalDate)).toISOString() : null, raw_text: text, kind: x ? x.kind : "error",
          extracted: x || {}, rows: rr, error: r.ok ? null : r.error } });
        read++; rows += Number(st?.rows || 0);
      }
      await client.rpc("ec_gmail_synced", { p_account: a.id, p_ok: true, p_count: read });
      out.push({ kind: a.kind, read, rows });
    } catch (e) {
      const msg = String((e as Error).message ?? e).slice(0, 200);
      await client.rpc("ec_gmail_synced", { p_account: a.id, p_ok: false, p_count: read, p_error: msg });
      out.push({ kind: a.kind, read, rows, error: msg });
    }
  }
  return out;
}
