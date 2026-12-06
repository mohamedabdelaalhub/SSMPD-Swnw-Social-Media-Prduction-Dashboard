// ci:fast
// Static checks for supabase/migrations/20261205470000_instapay_shift_deposit.sql (+ rollback + live dry-run).
const fs = require('fs'), path = require('path'), assert = require('node:assert/strict');
const R = f => fs.readFileSync(path.join(__dirname, '..', f), 'utf8');
const m = R('supabase/migrations/20261205470000_instapay_shift_deposit.sql'), rb = R('supabase/rollbacks/20261205470000_instapay_shift_deposit.rollback.sql');
const live = R('tests/instapay-shift-deposit-live-rollback.sql');
// guarded, saved, narrow
assert.match(m, /raise exception 'تم تطبيق هذا الملف من قبل'/); assert.match(m, /نقطة الربط في clinic_finance\.post اتغيّرت/); assert.match(m, /نقطة الربط في cash_line_guard اتغيّرت/);
assert.match(m, /insert into clinic_finance\.instapay_saved_defs values/, 'old post / cash_line_guard / notification kinds saved for the rollback');
assert.equal((m.match(/instapay_deposit_ok\(p_source_id,p_shift,p_amount\)/g) || []).length, 1, 'post exemption once');
assert.equal((m.match(/instapay_deposit_ok\(e\.source_id,e\.shift_id,new\.credit\)/g) || []).length, 1, 'cash_line_guard exemption once');
assert.match(m, /d\.status = 'pending' and d\.entry_id is null/, 'exemption only for the pending deposit not yet posted, same shift / amount');
// money path
assert.match(m, /'shift_instapay_deposit', d\.id, .*s\.id, '1116', '1111', d\.amount\)/, 'record: Dr 1116 / Cr shift cash');
assert.match(m, /'instapay_deposit_confirm', d\.id, .*null, t\.ledger_code, '1116', d\.amount\)/, 'confirm: Dr ledger / Cr 1116, no shift');
assert.match(m, /kind = 'owner' and partner_id is not null/); assert.match(m, /select pp\.account into v_ledger from clinic_finance\.partners/, 'owner ledger = the partner account (not bank)');
assert.match(m, /ledger_code in \('1112', '1115'\)/);
// rules
assert.match(m, /if d\.created_by = me then raise exception 'مينفعش تأكد تحويل إنت اللي عامله/, 'maker ≠ checker');
assert.match(m, /t\.kind = 'owner' and not \(me = t\.notify_admin or public\.has_role\('financial_manager'\)/, 'owner transfer: that owner or the FM');
assert.match(m, /if t\.kind = 'owner' and length\(v_reason\) < 3/, 'reason mandatory for an owner account');
assert.match(m, /split_part\(v_path, '\/', 2\) <> me::text or not exists \(select 1 from storage\.objects o where o\.bucket_id = 'payment-proofs'/, 'proof mandatory, my own folder');
assert.match(m, /clinic_finance\.instapay_ref_used\(v_key\)/); assert.match(m, /p\.method in \('bank', 'instapay', 'wallet'\)/); assert.match(m, /q\.method <> 'cash'/, 'one reference namespace');
assert.match(m, /s\.cashier_id <> me or s\.status <> 'open' or s\.ended_at is not null or s\.is_main/, 'own open, not-ended collection shift only');
assert.match(m, /v_amount > clinic_finance\.cash_limit\(s\.id\)/);
assert.match(m, /if not sa then raise exception 'حسابات التحويل للسوبر أدمن بس'/); assert.match(m, /if not \(sa or public\.has_role\('financial_manager'\)\) then raise exception 'التقرير/);
assert.match(m, /'transfer_account_add' else 'transfer_account_edit'/, 'account changes audited');
assert.match(m, /'instapay_owner'/); assert.match(m, /pay_link ~ '\^https:\/\//, 'https payment links only');
assert.match(m, /alter function clinic_finance\.clinic_review_inbox\(\) rename to review_inbox_before_instapay/, 'review inbox wrapped (rename-and-wrap)');
// nothing removed
assert.doesNotMatch(m, /\bdrop (table|function|policy|trigger)\b/i, 'the migration drops nothing');
// rollback
assert.match(rb, /if exists \(select 1 from clinic_finance\.instapay_deposits\) then raise exception/, 'rollback refuses while deposits exist');
for (const n of ['post', 'cash_line_guard', 'staff_notifications_kind_check']) assert(rb.includes("name = '" + n + "'"), 'rollback restores ' + n);
assert.match(rb, /rename to clinic_review_inbox/);
// live test carries the migration body verbatim, real roles, ends in rollback
const body = m.slice(m.indexOf("set local lock_timeout = '5s';"), m.lastIndexOf('commit;'));
assert(live.includes(body), 'live test in sync with the migration body'); assert.match(live, /\nrollback;\s*$/); assert.match(live, /set local role authenticated/);
assert.match(live, /count\(\*\) = 16 then 'VERDICT: PASS'/);
// privacy
assert.doesNotMatch(m + live, /P-20\d\d-\d{6}|01[0125]\d{8}/, 'no patient file numbers or phones');
console.log('PASS instapay shift deposit (static): guarded anchors + saved defs, narrow exemption, 1116 → ledger / partner, maker≠checker, owner rule, proof + reference namespace, own open shift, super-admin accounts, report roles, audit, rollback, live test in sync');
