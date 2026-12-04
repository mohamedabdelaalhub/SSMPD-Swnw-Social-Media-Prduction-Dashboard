// «مصروفات ومطالبات» PR4 — the owner's daily report from the two linked mailboxes (help 424).
// Called every hour by ec-sync (it only works when public.ec_report_due says so: the owner's Cairo hour, once a day) and by ec-gmail
// «اعمل تقرير النهارده دلوقتي» (super admin). READ ONLY: messages.list + messages.get(format=full) of the last 24 hours, never Spam /
// Promotions / Social / Trash. Per mail only sender, subject, date, snippet + ≤ 1500 characters of text go to Claude; NOTHING of the mails
// is stored — only the report lines (written by Claude) with a Gmail link each. Nothing here logs mail content or tokens.
import { llmJson } from "./llm.ts";
import { googleEnv, mailText } from "./ec-gmail.ts";

type Acc = { id: string; kind: "personal" | "center"; email: string | null; token: string };
const s = { type: "string" };
const ITEM = { type: "object", additionalProperties: false, required: ["mail", "title", "detail", "due_date", "recorded"],
  properties: { mail: { type: "integer" }, title: s, detail: s, due_date: s, recorded: { type: "boolean" } } };
export const REPORT_SCHEMA = { type: "object", additionalProperties: false, required: ["summary", "money", "reply", "alerts", "urgent"],
  properties: { summary: s, money: { type: "array", items: ITEM }, reply: { type: "array", items: ITEM }, alerts: { type: "array", items: ITEM }, urgent: { type: "array", items: ITEM } } };
export const REPORT_SYSTEM = `You write the clinic owner's DAILY report, in Egyptian Arabic (عامية مصرية, short and clear), from the mails of the last 24 hours in
his personal mailbox and the clinic's mailbox. Each mail has an index "mail". Put each mail that matters in ONE list:
- money: invoices, card charges, receipts, platform claims (CliniDo / Vezeeta / Akshef …), with the amount and the due date (due_date YYYY-MM-DD or "").
- reply: mails that need a reply or a decision from the owner (who, what they want).
- alerts: account alerts (Meta / Facebook / Google: verification, rejected ad, failed payment, policy, login).
- urgent: anything urgent or odd that does not fit above.
Mails marked recorded=true are already recorded in the dashboard's «مصروفات ومطالبات»: list them under money with recorded=true and the
detail "اتسجلت" only — do not repeat their content. Skip newsletters, ads and routine notifications. Never invent; digits 0-9 always.
title = one short line (≤ 80 chars), detail = one or two short lines. summary = 1-2 lines for the top of the report.`;

async function accessToken(refresh: string, env: (n: string) => string | undefined) {
  const res = await fetch("https://oauth2.googleapis.com/token", { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: env("GOOGLE_OAUTH_CLIENT_ID") || "", client_secret: env("GOOGLE_OAUTH_CLIENT_SECRET") || "", refresh_token: refresh, grant_type: "refresh_token" }) });
  const d = await res.json().catch(() => ({}));
  if (!res.ok || !d.access_token) throw new Error("الربط انتهى أو جوجل رفض");
  return String(d.access_token);
}
const header = (m: any, n: string) => String((m.payload?.headers || []).find((h: any) => String(h.name).toLowerCase() === n.toLowerCase())?.value || "");
export const REPORT_QUERY = "newer_than:1d -in:spam -in:trash -category:promotions -category:social";

// lines of the model → stored sections (a Gmail link per line, from the mail index; nothing else of the mail)
export function toSections(x: any, mails: { account: string; email: string | null; thread: string; id: string }[]) {
  const T: Record<string, string> = { money: "فواتير وسحوبات ومطالبات", reply: "محتاجة رد أو قرار منك", alerts: "تنبيهات حسابات (Meta / جوجل)", urgent: "حاجة عاجلة أو غريبة" };
  return Object.keys(T).map((k) => ({ key: k, title: T[k], items: (Array.isArray(x?.[k]) ? x[k] : []).slice(0, 40).map((it: any) => {
    const m = mails[Number(it.mail)];
    return { title: String(it.title || "").slice(0, 200), detail: String(it.detail || "").slice(0, 600), due_date: /^\d{4}-\d{2}-\d{2}$/.test(String(it.due_date || "")) ? it.due_date : "",
      recorded: it.recorded === true, mailbox: m ? m.account : "",
      link: m ? `https://mail.google.com/mail/u/${encodeURIComponent(m.email || "0")}/#all/${m.thread || m.id}` : "" };
  }) }));
}

export async function dailyReport(client: any, force = false, env: (n: string) => string | undefined = (n) => (globalThis as any).Deno?.env?.get(n)) {
  const { data: due, error } = await client.rpc("ec_report_due", { p_force: force });
  if (error || !due || !due.due) return { ran: false };            // PR4 not applied, switched off, not the hour yet, or already done today
  const recorded = new Set<string>((due.recorded || []) as string[]);
  const { data: accs } = await client.rpc("ec_gmail_due");
  env = await googleEnv(client, env);
  const mails: { account: string; email: string | null; thread: string; id: string }[] = [];
  const lines: string[] = [];
  const errors: string[] = [];
  for (const a of (Array.isArray(accs) ? accs : []) as Acc[]) {
    try {
      const token = await accessToken(a.token, env);
      const g = (path: string) => fetch("https://gmail.googleapis.com/gmail/v1/users/me/" + path, { headers: { Authorization: "Bearer " + token } })
        .then(async (r) => { if (!r.ok) throw new Error(`Gmail ${r.status}`); return r.json(); });
      const list = await g("messages?maxResults=40&q=" + encodeURIComponent(REPORT_QUERY));
      for (const it of (list.messages || []).slice(0, 40)) {
        const m = await g(`messages/${it.id}?format=full`);
        const labels: string[] = m.labelIds || [];
        if (labels.some((l) => ["SPAM", "TRASH", "CATEGORY_PROMOTIONS", "CATEGORY_SOCIAL"].includes(l))) continue;
        const idx = mails.length;
        mails.push({ account: a.kind, email: a.email, thread: String(m.threadId || it.id), id: String(it.id) });
        const text = mailText(m.payload).text.slice(0, 1500);
        lines.push(JSON.stringify({ mail: idx, mailbox: a.kind === "personal" ? "الشخصي" : "المركز", from: header(m, "From"), subject: header(m, "Subject"),
          date: header(m, "Date"), snippet: String(m.snippet || ""), text, recorded: recorded.has(String(it.id)) }));
      }
    } catch (e) { errors.push(`${a.kind === "personal" ? "الإيميل الشخصي" : "إيميل المركز"}: ${String((e as Error).message ?? e).slice(0, 120)}`); }
  }
  let sections: unknown[] = [], summary = "", model = "", err = errors.join(" · ");
  if (mails.length) {
    const r = await llmJson<any>({ fn: "ec-daily-report", system: REPORT_SYSTEM, schemaName: "daily_report", schema: REPORT_SCHEMA, input: lines.join("\n"),
      claudeModel: "claude-haiku-5-5", openaiModel: "gpt-5-mini", effort: "medium", maxTokens: 6000, timeoutMs: 90000 });
    if (r.ok) { sections = toSections(r.data, mails); summary = String(r.data.summary || ""); model = r.model; }
    else err = [err, "تعذر كتابة التقرير: " + r.error].filter(Boolean).join(" · ");
  } else summary = (Array.isArray(accs) && accs.length) ? "مفيش إيميلات مهمة في آخر 24 ساعة." : "مفيش إيميل مربوط لسه.";
  // the mail lines above live only in this run's memory — only the report is stored
  await client.rpc("ec_report_store", { p: { day: due.day, mail_count: mails.length, summary, sections, model, error: err || null } });
  return { ran: true, mails: mails.length };
}
