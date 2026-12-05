// ci:fast
// Static guard for 20261205380000_dept_net_month.sql (owner 2026-12-04 «الرقم دا من الصافي مش من الريفنيو» / «بعد كل المصروفات»).
// The numbers are proven on live by tests/dept-net-month-live-rollback.sql (revenue = the target metrics exactly, net identity, shares).
const assert = require('assert'), fs = require('fs'), path = require('path');
const read = (f) => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = read('supabase/migrations/20261205380000_dept_net_month.sql'), live = read('tests/dept-net-month-live-rollback.sql');
const strip = m.replace(/--[^\n]*/g, '');
assert.match(strip, /public\.staff_target_dept\(p\.created_by\) = 'reception'/, 'reception = payments by reception staff');
assert.match(strip, /staff_target_dept\(coalesce\(o\.performed_by, o\.executed_by\)\) = 'nursing'/, 'nursing = performer, else executor');
assert.match(strip, /lead_booking_agent\(r\.appointment_id\), l\.assigned_to\)\) = 'customer_service'/, 'customer service = booking agent');
assert.match(strip, /e\.source not like 'reception\\_%' and l\.account <> '5233'/, 'overhead excludes what is counted per order');
assert.match(strip, /a\.kind = 'expense'/); assert.match(strip, /closed_through/, 'provisional from the period close');
assert.ok(!/'4190'|discount\b/.test(strip.replace(/o\.discount/g, '')), 'discounts are not deducted twice');
assert.match(strip, /revoke all on function clinic_finance\.dept_net_month\(date\) from public, anon, authenticated/);
assert.match(strip, /s\.rev - s\.fe - s\.cu - s\.su - s\.oh_share/, 'net = revenue − fees − cuts − supplies − overhead share');
assert.match(live, /\nrollback;\s*$/); assert.match(live, /count\(\*\) = 12/); assert.match(strip, /oh := greatest\(oh, round/, 'open month: at least the fixed amount'); assert.match(strip, /'fixed_overhead_set'/, 'audited'); assert.match(live, /staff_metric_actual\(met, f, t, a\.id\)/, 'live test compares with the target metrics');
console.log('PASS dept net month (static): revenue per dept like the targets, overhead without per-order costs and 5233, no double discount, provisional, closed to clients, net identity, live test compares with staff_metric_actual');
