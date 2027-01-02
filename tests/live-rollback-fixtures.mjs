// ci:fast
// Live tests (tests/*-live-rollback.sql) pick their own accounts on the real server; two fixture mistakes made dry runs
// fail on 2026-12-05 (main chat 7, owner «موافق، ابدأ فيهم»). docs/LIVE-TESTS.md has the snippet to copy.
//   1. A "plain" account picked by role (role = 'reception' …) must exclude privileged extra roles (admin_extra_roles):
//      a reception account that is also super_admin makes the test run with super_admin rights.
//   2. A query alias must not have the name of a record / %rowtype variable of the same block (r record + alias r →
//      "r.id" is ambiguous and the test stops).
// Rule 1 was not followed by some older files (LEGACY below, 2026-12-05): they only warn, with their count; a new file,
// or one more such pick in an old file, fails. A fixed file needs no edit here (its count just goes down).
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';

const root = new URL('..', import.meta.url).pathname;
export const PRIVILEGED = new Set(['super_admin', 'general_manager', 'financial_manager', 'head_nursing', 'accountant', 'owner']);
const LEGACY = {
  "business-day-live-rollback.sql": 1,
  "cbc-service-live-rollback.sql": 1,
  "control-accounts-breakdown-live-rollback.sql": 1,
  "count-repeat-live-rollback.sql": 1,
  "definer-functions-lockdown-live-rollback.sql": 1,
  "doctor-requests-own-patients-live-rollback.sql": 1,
  "drawer-requests-live-rollback.sql": 1,
  "employee-debt-reschedule-live-rollback.sql": 1,
  "handover-zero-end-live-rollback.sql": 2,
  "hr-early-leave-live-rollback.sql": 1,
  "icd11-diagnosis-live-rollback.sql": 1,
  "indicator-live-rollback.sql": 1,
  "instinct-assistant-live-rollback.sql": 1,
  "inventory-fixed-price-live-rollback.sql": 1,
  "lead-auto-booking-live-rollback.sql": 1,
  "lead-card-facts-live-rollback.sql": 1,
  "lead-from-lead-only-live-rollback.sql": 1,
  "lead-service-done-credit-live-rollback.sql": 1,
  "money-scope-arrival-live-rollback.sql": 1,
  "month-end-accounts-live-rollback.sql": 1,
  "nursing-contracts-live-rollback.sql": 2,
  "partner-accounts-live-rollback.sql": 1,
  "payer-card-memory-live-rollback.sql": 1,
  "payment-reference-free-live-rollback.sql": 1,
  "pharmacy-purchase-live-rollback.sql": 2,
  "service-profit-live-rollback.sql": 1,
  "shift-count-check-live-rollback.sql": 1,
  "shift-expense-items-live-rollback.sql": 1,
  "shift-movements-receipt-no-live-rollback.sql": 1,
  "task-work-live-rollback.sql": 1,
  "website-requests-live-rollback.sql": 1,
  "whatsapp-template-requests-live-rollback.sql": 1,
};

// This file's ROLLBACK puts back, letter for letter (md5 checked), an old function that has exactly this mistake: the migration under test is its fix.
// Only that section is left out of rule 2; the migration and the test's own blocks are still checked.
const OLD_TEXT_PUT_BACK = new Set(['screen-qr-checkin-live-rollback.sql']);

// statements that pick ONE account of a non-privileged role from admins without excluding privileged extra roles
export function unsafePicks(sql) {
  const t = sql.replace(/--[^\n]*/g, '');
  const out = [];
  for (const st of t.split(';')) {
    if (!/\bfrom\s+(public\.)?admins\b/i.test(st) || !/\binto\b|\blimit\s+1\b/i.test(st)) continue;
    const roles = [...st.matchAll(/\brole\s*=\s*'([a-z_]+)'/gi)].map(m => m[1].toLowerCase()).filter(r => !PRIVILEGED.has(r));
    if (roles.length && !/\badmin_extra_roles\b/i.test(st)) out.push(st.trim().replace(/\s+/g, ' ').slice(0, 140));
  }
  return out;
}

const KW = new Set('where on join left right inner outer full cross order group limit having union using lateral natural with as select set values returning and or not into for offset window except intersect'.split(' '));
// aliases (from/join <table> [as] <alias>) named like a record / %rowtype variable declared in the same block
export function aliasClashes(sql) {
  const t = sql.replace(/--[^\n]*/g, '').replace(/'(?:[^']|'')*'/g, "''");
  const out = new Set(), re = /\bdeclare\b([\s\S]*?)\bbegin\b/gi;
  let m;
  while ((m = re.exec(t))) {
    const vars = new Set();
    for (const item of m[1].split(';')) {
      const v = /^\s*([a-z_][a-z0-9_]*)\s+(record\b|[a-z_][a-z0-9_.]*%rowtype\b)/i.exec(item);
      if (v) vars.add(v[1].toLowerCase());
    }
    if (!vars.size) continue;
    const start = re.lastIndex, next = t.slice(start).search(/\bdeclare\b|\$[a-z_]*\$/i);
    const body = t.slice(start, next < 0 ? undefined : start + next);
    for (const a of body.matchAll(/\b(?:from|join)\s+(?:only\s+)?[a-z_][a-z0-9_.]*\s+(?:as\s+)?([a-z_][a-z0-9_]*)\b/gi)) {
      const al = a[1].toLowerCase();
      if (!KW.has(al) && vars.has(al)) out.add(al);
    }
  }
  return [...out];
}

// the checks themselves
assert.equal(unsafePicks("select id into x from public.admins where active and role = 'reception' limit 1;").length, 1);
assert.equal(unsafePicks("select id into x from public.admins where active and role = 'super_admin' limit 1;").length, 0, 'a privileged role needs no exclusion');
assert.equal(aliasClashes('declare r record; n int; begin select r.id into n from (select a.id from public.admins r) q; end').join(), 'r');
assert.equal(aliasClashes('declare r jsonb; begin select r2.id from public.admins r2; end').length, 0);
assert.equal(aliasClashes('declare cb public.customer_bookings%rowtype; begin perform 1 from public.customer_bookings cb; end').join(), 'cb');
// the docs snippet passes both
const doc = readFileSync(root + 'docs/LIVE-TESTS.md', 'utf8'), snippet = /```sql\n([\s\S]*?)```/.exec(doc)[1];
assert.deepEqual(unsafePicks(snippet), [], 'the docs snippet excludes extra roles');
assert.deepEqual(aliasClashes('declare r record; rec_admin uuid; rec_uid uuid; begin ' + snippet + ' end'), []);
for (const r of PRIVILEGED) assert.ok(snippet.includes("'" + r + "'"), 'the snippet excludes ' + r);

const files = readdirSync(root + 'tests').filter(f => f.endsWith('-live-rollback.sql')).sort();
const fail = [], warn = [];
for (const f of files) {
  const sql = readFileSync(root + 'tests/' + f, 'utf8');
  const picks = unsafePicks(sql), allowed = LEGACY[f] || 0;
  if (picks.length > allowed) fail.push(f + ': picks a plain-role account without excluding privileged extra roles (copy the snippet in docs/LIVE-TESTS.md):\n    ' + picks.join('\n    '));
  else if (picks.length) warn.push(f + ' (' + picks.length + ')');
  const clash = aliasClashes(OLD_TEXT_PUT_BACK.has(f) ? sql.replace(/-- >>> rollback >>>[\s\S]*?-- <<< rollback <<</, '') : sql);
  if (clash.length) fail.push(f + ': query alias named like a record variable of the same block: ' + clash.join(', ') + ' (use another alias, e.g. xr_' + clash[0] + ')');
}
if (warn.length) console.log('live-rollback-fixtures: WARNING, older files still pick a plain-role account without excluding extra roles (fix with docs/LIVE-TESTS.md): ' + warn.join(', '));
assert.deepEqual(fail, [], fail.join('\n'));
console.log('live-rollback-fixtures: OK (' + files.length + ' live tests; ' + warn.length + ' older files warned)');
