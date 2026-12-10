// ci:fast
// 20261210430000 «فصل الفروع في الحسابات — PR C» (PGlite) on the LIVE bodies of the 7 functions it patches (read 2026-12-10 through the
// mailbox; the snapshot = its live body + PR A's exact anchor, i.e. what it is once PR A is applied), tests/fixtures/finance-branch-scope-c-functions-live.sql,
// with the PR A helpers taken verbatim from its migration. Owner 2026-12-10 «عايز فصل تام بين الفروع …» / «عايز الفصل يبقي آمن تماما».
//   1) a person who sees Sono (Sono accountant, FM, SA «all», SA on Sono) and cron: tax month, insurance month, month-end platforms,
//      expenses claim audit, entity claims, insurance claims, snapshot are BYTE-IDENTICAL before / after;
//   2) a non-Sono viewer (SA with «زمزم» picked, a Zamzam-only person): tax / insurance month 0 and no names, month-end and expenses
//      an EMPTY view (lists [], numbers 0, ids null — not a refusal), snapshot claim lists / insurer aging only Zamzam's, snapshot payroll / suppliers / bank / claims lists empty and no financial_reports, audit only
//      rows pointing to a visible branch; claims of a Zamzam invoice visible to them and NOT to Sono people (patient name);
//   3) refused without PR A / B, second run refused, exact rollback, live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210430000_finance_branch_scope_c.sql'), RB = R('supabase/rollbacks/20261210430000_finance_branch_scope_c.rollback.sql');
const MIG_A = R('supabase/migrations/20261210150000_finance_branch_scope_a.sql');
const HELPERS = MIG_A.slice(MIG_A.indexOf('create function clinic_finance.visible_branches()'), MIG_A.indexOf('revoke all on function clinic_finance.visible_branches()'));
const LIVE = R('tests/finance-branch-scope-c-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const FX = R('tests/fixtures/finance-branch-scope-c-functions-live.sql').split('\n-- ---\n');
assert.equal(FX.length, 7);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3), ZACC = U(4);
const D = "(now() at time zone 'Africa/Cairo')::date";
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance; create schema clinic_people;
    set check_function_bodies = off;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true);
    insert into public.admins values ('${SA}','super_admin','مالك تجربة'),('${FM}','financial_manager','مدير مالي تجربة'),('${ACC}','accountant','محاسب سونو تجربة'),('${ZACC}','accountant','محاسب زمزم تجربة');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = $1) $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZACC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}'::uuid, '${ZM}'::uuid]
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    create function public.active_branch_id() returns uuid language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable as $$ select coalesce(public.active_branch_id(), public.default_branch_id()) $$;
    create function public.can_manage_contracting_entities() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
    create table clinic_finance.branch_scope_a_saved_defs(name text); create table clinic_finance.branch_scope_b_saved_defs(name text);
    create table clinic_finance.registers(id uuid primary key, name text, branch_id uuid not null, treasury_kind text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, branch_id uuid not null, status text default 'open', ended_at timestamptz, opened_at timestamptz default now());
    create table clinic_finance.requests(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.invoices(id uuid primary key, reference text, voided boolean default false, branch_id uuid not null);
    create table clinic_finance.payments(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.entries(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.treasury_transfers(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.recurring_expenses(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.doctor_payouts(id uuid primary key, branch_id uuid);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_finance.blind_count_settings(id boolean primary key, enabled boolean); insert into clinic_finance.blind_count_settings values (true, true);
    create table clinic_finance.tax_types(code text primary key, name text, liability_account text, active boolean default true); insert into clinic_finance.tax_types values ('salary_income','كسب العمل','2142',true);
    create table clinic_people.people(id uuid primary key, code text, full_name text);
    create table clinic_people.tax_entries(person_id uuid, month date, tax_type text, amount numeric, taxable_base numeric, reference text);
    create table clinic_people.insurance_enrollments(person_id uuid, insurance_type text, insurance_number text, employee_deduction numeric, center_share numeric, started_on date, stopped_on date);
    create table clinic_finance.business_requests(id uuid primary key, kind text, status text, payload jsonb, review_note text);
    create table clinic_finance.tax_payments(id uuid primary key, request_id uuid, month date, tax_type text, amount numeric, reference text, note text, created_at timestamptz default now());
    create table clinic_finance.insurance_payments(id uuid primary key, request_id uuid, month date, amount numeric, reference text, note text, created_at timestamptz default now());
    create table clinic_finance.month_end_parties(key text primary key, name text, sort int, percent numeric, direction text);
    create table clinic_finance.platform_audits(id uuid primary key, party text, created_by uuid, token uuid, status text, from_month date, to_month date, created_at timestamptz default now());
    create table clinic_finance.month_end_settlements(id uuid primary key);
    create function clinic_finance.platform_balances() returns table(party text, balance numeric, pending numeric) language sql stable as $$ select 'vezeeta'::text, 120::numeric, 0::numeric $$;
    insert into clinic_finance.month_end_parties values ('vezeeta','فيزيتا',1,10,'out');
    create table clinic_finance.ec_settings(id boolean primary key); insert into clinic_finance.ec_settings values (true);
    create table clinic_finance.ec_post_batches(id uuid primary key); create table clinic_finance.partner_moves(id uuid primary key); create table clinic_finance.ec_claim_payments(id uuid primary key);
    create function clinic_finance.ec_can() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function clinic_finance.ec_claim_audit(uuid) returns jsonb language sql stable as $$ select jsonb_build_object('claim', $1, 'lines', jsonb_build_array(jsonb_build_object('patient', 'مريض سونو شيت'))) $$;
    create function clinic_finance.allowed(text) returns boolean language sql stable as $$ select public.my_admin_id() is not null $$;
    create function clinic_finance.require_access(text) returns uuid language sql stable as $$ select public.my_admin_id() $$;
    create function clinic_finance.claim_due(uuid) returns numeric language sql stable as $$ select coalesce((select amount - collected_amount from clinic_finance.insurance_claims where id = $1), 50::numeric) $$;
    create table public.contracting_entities(id uuid primary key, name text, category text);
    create table public.contracting_entity_contracts(id uuid primary key, entity_id uuid, contract_number text, status text, booking_billing_kind text, created_at timestamptz default now());
    create table clinic_finance.entity_billing_terms(contract_id uuid);
    create table clinic_finance.entity_service_invoices(invoice_id uuid, entity_id uuid, service_date date, snapshot jsonb, created_by uuid);
    create table clinic_finance.insurance_claims(id uuid primary key, invoice_id uuid, reference text, insurer text, amount numeric, collected_amount numeric default 0, status text default 'submitted',
      contract_id uuid, insurance_plan_id uuid, service_id uuid, center_price numeric, contracted_price numeric, contractual_discount numeric, patient_copay numeric, receivable_account_code text, created_at timestamptz default now());
    create table clinic_finance.entity_claim_batches(id uuid primary key, entity_id uuid, created_by uuid, period_from date, period_to date, created_at timestamptz default now());
    create table clinic_finance.entity_claim_batch_lines(batch_id uuid, claim_id uuid, invoice_id uuid, snapshot jsonb, released boolean default false);
    create table clinic_finance.claim_followups(id uuid primary key default gen_random_uuid(), claim_id uuid, due_date date, created_at timestamptz default now());
    create table clinic_finance.insurance_actions(id uuid primary key default gen_random_uuid(), claim_id uuid, kind text, created_at timestamptz default now());
    create table public.insurance_plans(id uuid primary key, name text); create table public.pricing_services(id uuid primary key, name text);
    -- the snapshot layers under the patched public snapshot, reduced: the lists that carry no branch of their own + an audit list
    create function clinic_finance.snapshot_pre_blind_switch(p_from date, p_to date, p_offset integer default 0) returns jsonb language sql stable as $$
      select jsonb_build_object('me', public.my_admin_id(), 'accounts', '[{"code":"0101","name":"x"}]'::jsonb,
        'business_requests', (select coalesce(jsonb_agg(to_jsonb(b)), '[]') from clinic_finance.business_requests b),
        'employee_balances', '[{"subject":"EMP-1","name":"موظف سونو","due":5000}]'::jsonb, 'suppliers', '[{"id":"${U(70)}","name":"مورد سونو","balance":900}]'::jsonb,
        'bank_unmatched', '[{"id":"${U(71)}","amount":300,"description":"تحويل سونو"}]'::jsonb, 'financial_reports', '{"profit_loss":{"net":1000}}'::jsonb,
        -- the live claim lists (20261017004849 / 20261017012432): claim id only, claim_id only, and the per-insurer aging sum
        'claim_tracking', (select coalesce(jsonb_agg(x), '[]') from (select c.id, c.reference, c.insurer, clinic_finance.claim_due(c.id) due from clinic_finance.insurance_claims c order by c.id) x),
        'insurance_actions', (select coalesce(jsonb_agg(x), '[]') from (select to_jsonb(a) || jsonb_build_object('claim_reference', c.reference) x from clinic_finance.insurance_actions a join clinic_finance.insurance_claims c on c.id = a.claim_id order by a.created_at desc, a.id desc) t),
        'insurance_aging', (select coalesce(jsonb_agg(x), '[]') from (select insurer, case when days_late=0 then 'غير متأخر' when days_late<=30 then '1–30' when days_late<=60 then '31–60' when days_late<=90 then '61–90' else 'أكثر من 90' end bucket, sum(due) amount, count(*) claims
          from (select c.insurer, clinic_finance.claim_due(c.id) due, greatest(0, current_date - coalesce((select due_date from clinic_finance.claim_followups where claim_id = c.id order by created_at desc, id desc limit 1), (c.created_at at time zone 'Africa/Cairo')::date)) days_late from clinic_finance.insurance_claims c) z where due > 0 group by insurer, bucket) x),
        'audit', (select jsonb_agg(x) from (values (jsonb_build_object('id', 1, 'entity_id', '${U(31)}', 'action', 'sono_shift')), (jsonb_build_object('id', 2, 'entity_id', '${U(41)}', 'action', 'zamzam_shift')),
                                                   (jsonb_build_object('id', 3, 'entity_id', null, 'action', 'setting'))) t(x)),
        'disbursements', (select jsonb_agg(x) from (values (jsonb_build_object('id', '${U(32)}', 'kind', 'expense')), (jsonb_build_object('id', '${U(42)}', 'kind', 'expense')),
                                                          (jsonb_build_object('id', '${U(72)}', 'kind', 'salary_payment'))) t(x))) $$;
    create function clinic_finance.blind_reveal(jsonb, uuid) returns jsonb language sql stable as $$ select $1 $$;
    -- the live public wrappers (unchanged by the migration)
    create function public.clinic_finance_tax_month(p_month date, p_type text default 'salary_income') returns jsonb language sql stable security definer as $$ select clinic_finance.tax_month(p_month, p_type) $$;
    create function public.clinic_finance_insurance_month(p_month date) returns jsonb language sql stable security definer as $$ select clinic_finance.insurance_month(p_month) $$;
    ${HELPERS}`);
  for (const f of FX) await db.exec(f);
  const m = "date_trunc('month', now())::date";
  await db.exec(`insert into clinic_finance.shifts(id, register_id, branch_id) values ('${U(31)}', null, '${SONO}'), ('${U(41)}', null, '${ZM}');
    insert into clinic_finance.requests values ('${U(32)}','${SONO}'),('${U(42)}','${ZM}');
    insert into clinic_people.people values ('${U(61)}','EMP-1','موظف سونو');
    insert into clinic_people.tax_entries values ('${U(61)}', ${m}, 'salary_income', 700, 7000, 'T-1');
    insert into clinic_people.insurance_enrollments values ('${U(61)}', 'اجتماعي', 'INS-1', 300, 600, ${m} - 60, null);
    insert into clinic_finance.business_requests values ('${U(72)}','payroll','approved', jsonb_build_object('month', ${m}::text, 'tax', 700, 'insurance', 300), null);
    insert into clinic_finance.invoices values ('${U(51)}','INV-S',false,'${SONO}');
    insert into clinic_finance.entity_service_invoices values ('${U(51)}','${U(80)}', ${D}, '{"patient_name":"مريض سونو جهة","patient_total":100}', '${ACC}');
    insert into clinic_finance.insurance_claims(id, invoice_id, reference, insurer, amount) values ('${U(53)}','${U(51)}','CL-S','شركة تأمين',100.50);
    insert into clinic_finance.insurance_claims(id, invoice_id, reference, insurer, amount) values ('${U(55)}','${U(51)}','CL-S2','تأمين تاني',70);
    insert into clinic_finance.insurance_actions(claim_id, kind) values ('${U(53)}','resubmit');
    insert into public.contracting_entities values ('${U(80)}','جهة تجربة','insurance');`);
  const as = async (who, sql) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const call = async (who, sql) => { try { const [r] = await as(who, sql); return JSON.stringify(r.v); } catch (e) { return 'ERR ' + e.message; } };
  const pick = async (who, b) => { await db.query('delete from public.admin_active_branch where admin_id = $1', [who]); if (b) await db.query('insert into public.admin_active_branch values ($1,$2)', [who, b]); };
  const outputs = async who => ({
    tax: await call(who, `select public.clinic_finance_tax_month(${m}) v`), ins: await call(who, `select public.clinic_finance_insurance_month(${m}) v`),
    platforms: await call(who, `select public.clinic_finance_month_end('platforms', '{}'::jsonb) v`),
    claim_audit: await call(who, `select public.clinic_finance_expenses_claims('claim_audit', '{"id":"${U(99)}"}'::jsonb) v`),
    entity: await call(who, `select public.entity_claims_workspace(null, ${D} - 30, ${D}, null) v`), claims: await call(who, `select public.insurance_claims_workspace(null) v`),
    snapshot: await call(who, `select public.clinic_finance_snapshot(${D} - 30, ${D}, 0) v`),
  });
  const PEOPLE = [['accountant', ACC], ['fm', FM], ['sa_all', SA], ['sa_sono', SA], ['cron', null]];
  const all = async () => { const o = {}; for (const [k, who] of PEOPLE) { await pick(SA, k === 'sa_sono' ? SONO : null); o[k] = await outputs(who); } await pick(SA, null); return o; };
  const before = await all();
  assert.match(before.fm.tax, /موظف سونو/); assert.match(before.fm.entity, /مريض سونو جهة/); assert.match(before.fm.platforms, /vezeeta/); assert.match(before.sa_all.claim_audit, /مريض سونو شيت/);
  await pick(SA, ZM); const zBefore = await outputs(SA); await pick(SA, null);
  assert.match(zBefore.tax, /موظف سونو/, 'before: SA on Zamzam still saw Sono payroll tax names');
  await db.exec('alter table clinic_finance.branch_scope_b_saved_defs rename to b_hidden');
  await assert.rejects(() => db.exec(MIG), /طبّق 20261210150000_finance_branch_scope_a و 20261210160000_finance_branch_scope_b الأول/); await db.exec('rollback');
  await db.exec('alter table clinic_finance.b_hidden rename to branch_scope_b_saved_defs');
  await assert.rejects(() => db.exec(RB), /الملف ده مش متطبق/); await db.exec('rollback');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = await all();
  for (const [k] of PEOPLE) for (const part of Object.keys(before[k])) assert.equal(after[k][part], before[k][part], `Sono byte-identical: ${k} / ${part}`);
  // a Zamzam invoice + claim: only Zamzam viewers see it
  await db.exec(`insert into clinic_finance.invoices values ('${U(52)}','INV-Z',false,'${ZM}');
    insert into clinic_finance.entity_service_invoices values ('${U(52)}','${U(80)}', ${D}, '{"patient_name":"مريض زمزم جهة","patient_total":200}', '${SA}');
    insert into clinic_finance.insurance_claims(id, invoice_id, reference, insurer, amount) values ('${U(54)}','${U(52)}','CL-Z','شركة تأمين',200);
    insert into clinic_finance.insurance_claims(id, invoice_id, reference, insurer, amount) values ('${U(56)}','${U(57)}','CL-Z2','تأمين زمزم بس',30);
    insert into clinic_finance.invoices values ('${U(57)}','INV-Z2',false,'${ZM}');
    insert into clinic_finance.insurance_actions(claim_id, kind) values ('${U(54)}','correction');`);
  for (const k of ['accountant', 'sa_sono']) {
    await pick(SA, k === 'sa_sono' ? SONO : null); const o = await outputs(PEOPLE.find(p => p[0] === k)[1]); await pick(SA, null);
    for (const part of Object.keys(o)) { assert.doesNotMatch(o[part], /مريض زمزم جهة|CL-Z|INV-Z/, `${k} / ${part}: Zamzam claim leaked`); assert.equal(o[part], before[k][part], `${k} / ${part} unchanged with Zamzam rows`); }
  }
  // non-Sono viewers: SA with Zamzam picked, a Zamzam-only accountant
  for (const [label, who] of [['sa_zamzam', SA], ['zamzam_accountant', ZACC]]) {
    if (label === 'sa_zamzam') await pick(SA, ZM);
    const z = await outputs(who); await pick(SA, null);
    const tax = JSON.parse(z.tax), ins = JSON.parse(z.ins), snap = JSON.parse(z.snapshot), claims = JSON.parse(z.claims), ent = JSON.parse(z.entity);
    assert.deepEqual([tax.total_due, tax.lines, tax.payments, tax.payroll_withheld], [0, [], [], 0], label + ': tax month empty'); assert.doesNotMatch(z.tax + z.ins, /موظف سونو/);
    assert.deepEqual([ins.total_due, ins.lines], [0, []], label + ': insurance month empty');
    const blank = (txt, what) => { assert.doesNotMatch(txt, /^ERR/, what + ': an empty view, not a refusal'); const j = JSON.parse(txt);
      const walk = x => Array.isArray(x) ? assert.deepEqual(x, [], what + ': lists empty') : x && typeof x === 'object' ? Object.values(x).forEach(walk)
        : typeof x === 'number' ? assert.equal(x, 0, what + ': numbers 0') : typeof x === 'string' ? assert.doesNotMatch(x, /^[0-9a-f]{8}-[0-9a-f]{4}-/, what + ': no ids') : null; walk(j); return j; };
    assert.equal(blank(z.platforms, label + ' month-end platforms').can_audit, label === 'zamzam_accountant', label + ': flags kept'); assert.doesNotMatch(z.platforms, /vezeeta|120/);
    if (label === 'sa_zamzam') { blank(z.claim_audit, label + ' expenses claim audit'); assert.doesNotMatch(z.claim_audit, /مريض سونو شيت/); }
    else assert.match(z.claim_audit, /^ERR مصروفات ومطالبات للمالك/, label + ': expenses still refused to a non-owner');
    for (const k of ['business_requests', 'employee_balances', 'suppliers', 'bank_unmatched']) assert.deepEqual(snap[k], [], label + ': ' + k + ' empty');
    assert.equal(snap.financial_reports, undefined, label + ': no company reports'); assert.deepEqual(snap.accounts, [{ code: '0101', name: 'x' }], 'chart of accounts kept');
    assert.deepEqual(snap.audit.map(a => a.action), ['zamzam_shift'], label + ': audit only Zamzam rows'); assert.deepEqual(snap.disbursements.map(a => a.id), [U(42)], label + ': disbursements only Zamzam');
    assert.deepEqual(claims.claims.map(c => c.reference).sort(), ['CL-Z', 'CL-Z2'], label + ': only the Zamzam claims');
    assert.deepEqual(snap.claim_tracking.map(c => c.reference), ['CL-Z', 'CL-Z2'], label + ': claim tracking only Zamzam');
    assert.deepEqual(snap.insurance_actions.map(a => a.claim_reference), ['CL-Z'], label + ': claim actions only Zamzam');
    assert.deepEqual(snap.insurance_aging.map(a => [a.insurer, a.amount, a.claims]).sort(), [['تأمين زمزم بس', 30, 1], ['شركة تأمين', 200, 1]], label + ': aging only Zamzam sums'); assert.match(z.entity, /مريض زمزم جهة/); assert.doesNotMatch(z.entity, /مريض سونو جهة/);
    assert.equal(ent.totals.count, 1);
    if (label === 'sa_zamzam') { // the transaction-local flag: an error inside rolls it back, the next read is blank again
      await db.query("select set_config('test.me',$1,false)", [SA]); await pick(SA, ZM);
      await db.exec('begin'); await db.exec('savepoint s');
      await assert.rejects(() => db.query(`select public.clinic_finance_month_end('audit_preview', '{"party":"nobody"}'::jsonb)`), /اختار منصة الحجز/);
      await db.exec('rollback to savepoint s');
      assert.equal((await db.query("select coalesce(current_setting('clinic_finance.branch_blank', true), '') f")).rows[0].f, '', 'flag rolled back');
      assert.doesNotMatch(JSON.stringify((await db.query(`select public.clinic_finance_month_end('platforms', '{}'::jsonb) v`)).rows[0].v), /vezeeta/);
      await db.exec('commit'); await pick(SA, null); await db.query("select set_config('test.me','',false)");
    }
  }
  // rollback: exact bodies
  const def = async f => (await db.query(`select pg_get_functiondef('${f}'::regprocedure) d`)).rows[0].d;
  await db.exec(RB);
  for (const f of FX) {
    const name = f.match(/CREATE OR REPLACE FUNCTION ([\w.]+)\(/)[1], sig = (await db.query(`select p.oid::regprocedure::text s from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = $1`, [name])).rows[0].s;
    assert.equal((await def(sig)).trim(), f.trim(), 'rollback exact: ' + name);
  }
  assert.equal((await db.query("select to_regclass('clinic_finance.branch_scope_c_saved_defs') t")).rows[0].t, null);
  console.log('PASS finance branch scope C: tax / insurance month, month-end, expenses, entity + insurance claims, snapshot byte-identical for accountant / FM / SA all / SA Sono / cron (also with a Zamzam claim present, never leaked); SA on Zamzam and a Zamzam accountant: months 0, month-end / expenses an empty view, payroll / suppliers / bank lists empty, claim lists + insurer aging only Zamzam, no company reports, audit + disbursements only Zamzam, only the Zamzam claim; needs A + B; exact rollback; live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
