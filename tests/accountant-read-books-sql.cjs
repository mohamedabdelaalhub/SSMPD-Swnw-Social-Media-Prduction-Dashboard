// ci:fast
// Static checks for supabase/migrations/20261206320000_accountant_read_books.sql (+ rollback + self-contained live dry-run).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = R('supabase/migrations/20261206320000_accountant_read_books.sql');
const rb = R('supabase/rollbacks/20261206320000_accountant_read_books.rollback.sql');
const live = R('tests/accountant-read-books-live-rollback.sql');
// the books helper: reviewer, or an accountant with finance view
assert.match(m, /clinic_finance\.allowed\('review'\) or \(public\.has_role\('accountant'\) and clinic_finance\.allowed\('view'\)\)/);
for (const f of ['can_view_books()', 'require_books()']) assert.ok(m.includes(`revoke all on function clinic_finance.${f} from public, anon, authenticated`), f);
// reads opened: trial / entries / accounts / reports / entry origin; audit + manual batches stay reviewer
for (const k of ['accounts', 'trial', 'entries']) assert.ok(m.includes(`$a$'${k}',case when clinic_finance.can_view_books() then$a$`), k);
assert.doesNotMatch(m, /'audit',case when clinic_finance\.can_view_books/, 'audit stays reviewer');
assert.match(m, /if clinic_finance\.allowed\('review'\) then\s+v := v \|\| jsonb_build_object\('manual_batches'/);
assert.match(m, /if clinic_finance\.can_view_books\(\) then\s+v := v \|\| jsonb_build_object\('finance_accounts'/);
assert.ok(m.includes("['public.clinic_finance_reports(date,date)', $a$clinic_finance.require_access('review')$a$, $a$clinic_finance.require_books()$a$]"));
assert.ok(m.includes("['clinic_finance.statement_origin_base(uuid)', $a$perform clinic_finance.require_access('review');$a$, $a$perform clinic_finance.require_books();$a$]"), 'entry origin inner check');
assert.ok(m.includes("['public.clinic_finance_entry_origin(uuid)', $a$perform clinic_finance.require_access('review');$a$, $a$perform clinic_finance.require_books();$a$]"));
// Masa writes narrowed to review (accountant reads only)
assert.ok(m.includes("['public.clinic_finance_masa_net(text,jsonb)', $a$clinic_finance.allowed('update')$a$, $a$clinic_finance.allowed('review')$a$]"));
assert.match(m, /execute replace\(def, \$a\$clinic_finance\.allowed\('update'\)\$a\$, \$a\$clinic_finance\.allowed\('review'\)\$a\$\)/);
// anchors counted, old bodies saved
assert.match(m, /<> 1 then\s+raise exception 'نقطة الربط/);
assert.match(m, /insert into clinic_finance\.books_saved_defs/);
assert.match(m, /^begin;/m); assert.match(m, /^commit;/m);
// nothing dropped by the migration (rule 11)
assert.doesNotMatch(m, /\bdrop\s+(function|table|trigger|column)/i);
// rollback restores every saved body, then drops the helpers
assert.match(rb, /for r in select name, def from clinic_finance\.books_saved_defs loop execute r\.def; end loop;/);
assert.match(rb, /drop function clinic_finance\.can_view_books\(\);/);
// live dry-run: migration body verbatim, accountant checks, ends in rollback
const body = m.split('\nbegin;\n')[1].split('\ncommit;')[0].replace("set local lock_timeout = '5s';\n", '').replace(/^\n+|\n+$/g, '');
assert.ok(live.includes(body), 'live test must contain the migration body verbatim');
assert.match(live, /xr_a\.role = 'accountant'/); assert.match(live, /admin_extra_roles/);
assert.ok((live.match(/when insufficient_privilege then insert into ab_result/g) || []).length >= 4, 'write refusals checked');
assert.match(live.trim(), /rollback;$/); assert.doesNotMatch(live, /^commit;/m);
console.log('accountant-read-books-sql: OK');
