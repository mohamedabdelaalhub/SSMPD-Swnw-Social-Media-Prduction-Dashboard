// ci:fast
// Static checks for supabase/migrations/20261206350000_reception_drawer_float.sql (+ rollback + self-contained live dry-run).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = R('supabase/migrations/20261206350000_reception_drawer_float.sql');
const rb = R('supabase/rollbacks/20261206350000_reception_drawer_float.rollback.sql');
const live = R('tests/drawer-float-live-rollback.sql');
// its own account under the group 010208 (beside «عهد»), NOT a cash account (never in shift cash / cash cases)
assert.match(m, /values \('01020812', '010208', true, true\)/);
assert.doesNotMatch(m, /insert into clinic_finance\.cash_accounts/, 'the float must not be a cash account');
// owner decisions: 1,000 fixed, 300 per spend, float only when the shift's cash cannot pay, approvers FM + accountant
assert.match(m, /values \('عهدة درج الاستقبال', '01020812', 1000, 300\)/);
assert.match(m, /if clinic_finance\.shift_cash\(sh\) >= amt then raise exception 'كاش ورديتك يكفي/);
assert.match(m, /clinic_finance\.allowed\('review'\) or \(public\.has_role\('accountant'\) and clinic_finance\.allowed\('view'\)\)/);
// maker ≠ checker everywhere
assert.match(m, /if m\.created_by = me then raise exception 'مينفعش تراجع مصروف/);
assert.match(m, /if m\.created_by = me then raise exception 'مينفعش تعتمد طلب/);
// spend review stays with finance reviewers (not the accountant)
assert.match(m, /elsif p_action = 'review' then\s+if not reviewer then/);
// refill = target − balance, the narrow cash-out exception patched at one anchor each, saved for rollback
assert.match(m, /amt := f\.target - clinic_finance\.float_balance\(f\.id\);/);
assert.match(m, /\$b\$and not \(p_source='float_refill' and clinic_finance\.float_refill_ok\(p_source_id,p_shift,p_amount\)\) and p_source<>'shift_expense'\$b\$/);
assert.match(m, /\$b\$and not \(e\.source='float_refill' and clinic_finance\.float_refill_ok\(e\.source_id,e\.shift_id,new\.credit\)\) and e\.source<>'shift_expense'\$b\$/);
assert.match(m, /m\.decided_by = public\.my_admin_id\(\)/, 'the exception is only for the refill being approved now by me');
// receipts in the existing private bucket, tips without a receipt
assert.match(m, /o\.bucket_id = 'shift-expense-receipts'/);
// tables / helpers locked down, RPC for authenticated only
for (const t of ['drawer_floats', 'float_moves', 'float_saved_defs']) assert.ok(m.includes(`revoke all on clinic_finance.${t} from public, anon, authenticated`), t);
assert.match(m, /grant execute on function public\.clinic_finance_drawer_float\(text, jsonb, uuid\) to authenticated/);
assert.match(m, /revoke all on function public\.clinic_finance_drawer_float\(text, jsonb, uuid\) from public, anon/);
// nothing existing dropped (rule 11)
assert.doesNotMatch(m, /\bdrop\s+(function|table|trigger|column)/i);
// rollback: refuses with ledger lines, restores the guards, removes only what it added
assert.match(rb, /from clinic_finance\.lines where account = '01020812'/);
assert.match(rb, /execute \(select def from clinic_finance\.float_saved_defs where name = 'post'\)/);
assert.match(rb, /execute \(select def from clinic_finance\.float_saved_defs where name = 'cash_line_guard'\)/);
// live dry-run: migration body verbatim, real roles, ends in rollback
const body = m.split('\nbegin;\n')[1].split('\ncommit;')[0].replace("set local lock_timeout = '5s';\n", '').replace(/^\n+|\n+$/g, '');
assert.ok(live.includes(body), 'live test must contain the migration body verbatim');
assert.match(live, /xr_a\.role = 'reception'/); assert.match(live, /admin_extra_roles/);
assert.ok((live.match(/insert into fl_result values \('\d\d/g) || []).length >= 17);
assert.match(live.trim(), /rollback;$/); assert.doesNotMatch(live, /^commit;/m);
console.log('drawer-float-sql: OK');
