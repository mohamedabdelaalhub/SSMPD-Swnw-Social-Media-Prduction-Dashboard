// «مصروفات ومطالبات» (help 424): turns the ads-expenses bridge answer into the raw rows of clinic_finance.ec_source_rows.
// Pure functions (no Deno / network) so tests/ec-sync-normalize.cjs can run them under node.
//
// Contract (shared later by the gmail / message sources):
//   movement payload: {date, month, time, kind: 'charge'|'payment', amount (> 0), vendor, description, op_code, card_last4, verification,
//                      notes, source_label, source_file, sheet_row, currency, original_amount, exchange_rate}
//   claim payload:     {platform, month, claim_no, claim_date, due_date, amount, paid_date, paid_amount, pay_method, pay_account, remaining,
//                      status, details, source, sheet_row}
//   claim line payload:{platform, claim_no, month, doctor, patient, visit_date, service, price, visit_status, percent, commission,
//                      source_file, line_no, sheet_row}
// row_key NEVER contains the card's last 4 digits (they are filled in later by the e-mail chat; the row must keep its key).

export type RawRow = { tab: "tx" | "oe" | "claims" | "claim_lines"; row_key: string; match_key: string | null; payload: Record<string, unknown> };

type BridgeItem = {
  date?: string; time?: string; amount?: number; opCode?: string; description?: string; month?: string; notes?: string; source?: string;
  verificationStatus?: string; cardLast4?: string; sourceFile?: string; sourceRow?: number; type?: string; vendor?: string;
  originalCurrency?: string; originalAmount?: unknown; exchangeRate?: unknown;
};

const s = (v: unknown) => (v == null ? "" : String(v).trim());
const latin = (v: string) => v.replace(/[٠-٩]/g, (c) => String(c.charCodeAt(0) - 1632));
export function num(v: unknown): number | null {
  if (typeof v === "number") return Number.isFinite(v) ? Math.round(v * 100) / 100 : null;
  let t = latin(s(v)).replace(/[,٬\s]/g, "").replace(/٫/g, ".").replace(/−/g, "-");
  let neg = false;
  if (/^\(.*\)$/.test(t)) { neg = true; t = t.slice(1, -1); }
  if (!/^[-+]?\d+(\.\d+)?$/.test(t)) return null;
  const n = Number(t) * (neg ? -1 : 1);
  return Math.round(n * 100) / 100;
}
export function day(v: unknown): string {
  const t = latin(s(v));
  let m = t.match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (m) return `${m[1]}-${m[2]}-${m[3]}`;
  m = t.match(/^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$/);
  if (m) return `${m[3]}-${m[2].padStart(2, "0")}-${m[1].padStart(2, "0")}`;
  return "";
}
const code = (v: unknown) => { const t = s(v); return t === "-" ? "" : t; };
const card = (v: unknown) => { const t = latin(s(v)).replace(/\D/g, ""); return t.length >= 4 ? t.slice(-4) : ""; };

function movements(items: BridgeItem[], tab: "tx" | "oe"): RawRow[] {
  const seen = new Map<string, number>();
  const out: RawRow[] = [];
  for (const it of items || []) {
    const amount = num(it.amount);
    if (amount === null || amount === 0) continue;
    const date = day(it.date);
    const month = s(it.month) || date.slice(0, 7);
    const kind = tab === "tx" ? (s(it.type) === "سداد" ? "payment" : "charge") : (amount > 0 ? "payment" : "charge");
    const vendor = tab === "tx" ? "Facebook" : s(it.vendor);
    const op = code(it.opCode);
    const abs = Math.abs(amount);
    const base = [tab, date || month, abs.toFixed(2), (op || vendor).toUpperCase(), kind].join("|");
    const n = (seen.get(base) || 0) + 1;
    seen.set(base, n);
    out.push({
      tab, row_key: `${base}#${n}`,
      match_key: op && kind === "charge" ? [date || month, abs.toFixed(2), op.toUpperCase()].join("|") : null,
      payload: {
        date: date || null, month, time: s(it.time), kind, amount: abs, vendor, description: s(it.description), op_code: op,
        card_last4: card(it.cardLast4), verification: s(it.verificationStatus), notes: s(it.notes), source_label: s(it.source),
        source_file: s(it.sourceFile), sheet_row: it.sourceRow ?? null,
        currency: s(it.originalCurrency) || "EGP", original_amount: it.originalAmount ?? null, exchange_rate: it.exchangeRate ?? null,
      },
    });
  }
  return out;
}

type Plain = Record<string, unknown> & { _row?: number };
const pick = (r: Plain, ...names: string[]) => { for (const n of names) if (r[n] != null && s(r[n]) !== "") return s(r[n]); return ""; };

function claims(rows: Plain[]): RawRow[] {
  const out: RawRow[] = [];
  const seen = new Set<string>();
  for (const r of rows || []) {
    const platform = pick(r, "المنصة"), no = pick(r, "رقم المطالبة");
    if (!platform || !no) continue;
    const key = `${platform.toLowerCase()}|${no}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({ tab: "claims", row_key: key, match_key: null, payload: {
      platform, month: pick(r, "شهر المطالبة").slice(0, 7), claim_no: no, claim_date: day(pick(r, "تاريخ المطالبة")), due_date: day(pick(r, "تاريخ الاستحقاق")),
      amount: num(pick(r, "قيمة المطالبة (جم)")), paid_date: day(pick(r, "تاريخ السداد")), paid_amount: num(pick(r, "المبلغ المسدد (جم)")),
      pay_method: pick(r, "طريقة السداد"), pay_account: pick(r, "آخر 4 أرقام / الحساب"), remaining: num(pick(r, "المتبقي (جم)")),
      status: pick(r, "الحالة"), details: pick(r, "التفاصيل"), source: pick(r, "المصدر"), sheet_row: r._row ?? null } });
  }
  return out;
}

function claimLines(rows: Plain[]): RawRow[] {
  const out: RawRow[] = [];
  const seen = new Map<string, number>();
  for (const r of rows || []) {
    const platform = pick(r, "المنصة"), no = pick(r, "رقم المطالبة"), patient = pick(r, "اسم المريض (زي الفاتورة)", "اسم المريض");
    if (!platform || !no || !patient) continue;
    const lineNo = latin(pick(r, "رقم السطر في الفاتورة", "رقم السطر")).replace(/\D/g, "");
    const base = `${platform.toLowerCase()}|${no}|${lineNo || "x"}`;
    const n = (seen.get(base) || 0) + 1;
    seen.set(base, n);
    const st = pick(r, "حالة الزيارة");
    out.push({ tab: "claim_lines", row_key: lineNo && n === 1 ? base : `${base}#${n}`, match_key: null, payload: {
      platform, claim_no: no, month: pick(r, "شهر المطالبة").slice(0, 7), doctor: pick(r, "الدكتور"), patient,
      visit_date: day(pick(r, "تاريخ الزيارة")), service: pick(r, "الخدمة"), price: num(pick(r, "سعر الخدمة (جم)")),
      visit_status: /لم/.test(st) ? "failed" : "success", visit_status_text: st, percent: num(pick(r, "النسبة %", "النسبة")),
      commission: num(pick(r, "العمولة (جم)")) ?? 0, source_file: pick(r, "ملف المصدر"), line_no: lineNo || null, sheet_row: r._row ?? null } });
  }
  return out;
}

export function normalize(bridge: Record<string, unknown>): { tabs: string[]; rows: RawRow[] } {
  const tabs: string[] = [];
  const rows: RawRow[] = [];
  if (Array.isArray(bridge.transactions)) { tabs.push("tx"); rows.push(...movements(bridge.transactions as BridgeItem[], "tx")); }
  if (Array.isArray(bridge.otherExpensesItems)) { tabs.push("oe"); rows.push(...movements(bridge.otherExpensesItems as BridgeItem[], "oe")); }
  const ok = Array.isArray(bridge.claimTabsOk) ? (bridge.claimTabsOk as string[]) : [];
  if (ok.includes("claims")) { tabs.push("claims"); rows.push(...claims((bridge.claims as Plain[]) || [])); }
  if (ok.includes("claim_lines")) { tabs.push("claim_lines"); rows.push(...claimLines((bridge.claimLines as Plain[]) || [])); }
  return { tabs, rows };
}
