// ci:fast
// 20261210800000 «فصل الفروع — H3: طلبات المرتبات والسلف والضرايب والتأمينات ومدفوعاتها بفرعها» (PGlite), on PR C's live-body
// fixture + PR A helpers + the PR C and H2 migrations (as live) + H3's live-body fixture (the business command wrapper, the command before
// employee debt, clinic_people.finance_business_v1, clinic_finance.post, clinic_finance.stamp_branch — verbatim from the server).
// Owner 2026-12-10: «موافق على خطة H3»; Zamzam has no bank account of its own → the same bank GL, every movement tagged with its branch.
//   a) the md5 guards: a changed live body is refused (stamp_branch, branch_scope_people); the fixture bodies hash to the LIVE prefixes
//      here (pg_get_functiondef gives the same text), so the happy path runs the migration UNCHANGED;
//   b) needs H2; second run refused; rollback before apply refused;
//   c) accountant / FM / SA all / SA Sono / cron: tax month, insurance month byte-identical; snapshot byte-identical except the new
//      additive «branch_id» key on every business_requests row (a `select *` list), which is Sono on every row;
//   d) a Zamzam employee: employment + payroll requests made through public.clinic_finance_business_command by the Zamzam accountant
//      get Zamzam; approved by the FM whose top-bar picker is on Sono → every posted entry and line is Zamzam (before H3: Sono);
//   e) cash advance / salary payment of the Zamzam employee from a Sono shift → refused; from a Zamzam shift → Zamzam;
//   f) the Sono-only accountant: request for / review of a Zamzam request → refused;
//   g) statutory payment capped by the branch's own liability (Zamzam 2143 = 150, Sono 900): 200 refused, 150 approved;
//   h) tax / insurance month: Zamzam viewers see Zamzam's statutory payments, Sono viewers don't; snapshot business_requests /
//      disbursements by the request's branch (a Zamzam asset request with no person);
//   i) a plain UPDATE of business_requests.branch_id refused;
//   j) exact rollback: the 7 saved bodies byte-identical, column / trigger / helper / table gone; then H2's rollback still works.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210430000_finance_branch_scope_c.sql');
const MIG_A = R('supabase/migrations/20261210150000_finance_branch_scope_a.sql');
const HELPERS = MIG_A.slice(MIG_A.indexOf('create function clinic_finance.visible_branches()'), MIG_A.indexOf('revoke all on function clinic_finance.visible_branches()'));
const MIG2 = R('supabase/migrations/20261210700000_finance_branch_scope_h2.sql'), RB2 = R('supabase/rollbacks/20261210700000_finance_branch_scope_h2.rollback.sql');
const MIG3 = R('supabase/migrations/20261210800000_finance_branch_scope_h3.sql'), RB3 = R('supabase/rollbacks/20261210800000_finance_branch_scope_h3.rollback.sql');
const LIVE3 = R('tests/finance-branch-scope-h3-live-rollback.sql');
assert.equal(LIVE3.slice(LIVE3.indexOf('-- >>> body >>>\n') + 16, LIVE3.indexOf('\n-- <<< body <<<')).trim(), MIG3.slice(MIG3.indexOf('begin;\n') + 7, MIG3.lastIndexOf('\ncommit;')).trim(), 'H3 live dry-run carries the exact migration body');
assert.match(LIVE3.trim(), /rollback;$/);
const FX = R('tests/fixtures/finance-branch-scope-c-functions-live.sql').split('\n-- ---\n');
assert.equal(FX.length, 7);
const FX3 = R('tests/fixtures/finance-branch-scope-h3-functions-live.sql').replace(/\n$/, '').split('\n-- ---\n');
assert.equal(FX3.length, 5);
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3), ZACC = U(4);
const D = "(now() at time zone 'Africa/Cairo')::date";
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance; create schema clinic_people;
    set check_function_bodies = off;
    create table public.inventory_branches(id uuid primary key, name text); insert into public.inventory_branches values ('${SONO}','سونو حدائق الأهرام'),('${ZM}','زمزم');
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
    -- the live active_branch_id / write_branch_id / can_see_branch
    create function public.active_branch_id() returns uuid language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select coalesce(public.active_branch_id(),
                  case when public.default_branch_id() = any(public.my_branch_ids()) then public.default_branch_id() end,
                  (public.my_branch_ids())[1], public.default_branch_id()) $$;
    create function public.can_see_branch(p_branch uuid) returns boolean language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select p_branch = any(public.my_branch_ids()) $$;
    create function public.can_manage_contracting_entities() returns boolean language sql stable as $$ select public.has_role('super_admin') $$;
    create table clinic_finance.branch_scope_a_saved_defs(name text); create table clinic_finance.branch_scope_b_saved_defs(name text);
    create table clinic_finance.registers(id uuid primary key, name text, branch_id uuid not null, treasury_kind text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, branch_id uuid not null, status text default 'open', ended_at timestamptz, opened_at timestamptz default now());
    create table clinic_finance.requests(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.invoices(id uuid primary key, reference text, voided boolean default false, branch_id uuid not null);
    create table clinic_finance.payments(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.entries(id uuid primary key default gen_random_uuid(), source text, source_id uuid, description text, shift_id uuid, created_by uuid,
      business_date date default current_date, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.treasury_transfers(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.recurring_expenses(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.doctor_payouts(id uuid primary key, branch_id uuid);
    create table clinic_finance.lines(id uuid primary key default gen_random_uuid(), entry_id uuid not null, account text, debit numeric default 0, credit numeric default 0, branch_id uuid not null);
    create table clinic_finance.audit(id bigserial primary key, actor uuid, action text, entity_id uuid, detail jsonb, created_at timestamptz default now());
    create table clinic_finance.blind_count_settings(id boolean primary key, enabled boolean); insert into clinic_finance.blind_count_settings values (true, true);
    create table clinic_finance.tax_types(code text primary key, name text, liability_account text, active boolean default true); insert into clinic_finance.tax_types values ('salary_income','كسب العمل','2142',true);
    create table clinic_people.people(id uuid primary key, code text, full_name text, finance_subject text, branch_id uuid not null default '${SONO}');
    create table clinic_people.tax_entries(person_id uuid not null, month date not null check (month = date_trunc('month', month)::date), tax_type text, amount numeric not null check (amount >= 0 and amount < 1e8), taxable_base numeric, reference text check (length(reference) <= 200));
    create table clinic_people.insurance_enrollments(person_id uuid not null, insurance_type text not null check (insurance_type in ('social','medical')), insurance_number text check (length(insurance_number) <= 100), employee_deduction numeric check (employee_deduction >= 0 and employee_deduction < 1e8), center_share numeric check (center_share >= 0 and center_share < 1e8), started_on date not null, stopped_on date, status text not null default 'active' check (status in ('active','stopped')), check ((status = 'active' and stopped_on is null) or (status = 'stopped' and stopped_on is not null and stopped_on >= started_on)));
    -- the live business_requests (columns, NOT NULLs, defaults and checks as reported from the server)
    create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),
      kind text not null check (kind in ('employment','payroll','salary_payment','advance','asset','depreciation','tax','tax_payment','statutory_payment')),
      subject text not null, reference text not null, amount numeric not null check (amount >= 0), payload jsonb not null, created_by uuid not null, token uuid not null,
      created_at timestamptz not null default now(), status text not null default 'pending' check (status in ('pending','approved','rejected')), reviewed_by uuid, review_note text,
      unique (created_by, token));
    create table clinic_finance.employee_debts(id uuid primary key default gen_random_uuid(), person_id uuid, status text, amount numeric);
    create table clinic_finance.employee_debt_installments(id uuid primary key default gen_random_uuid(), debt_id uuid, amount numeric, month date, payroll_id uuid);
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
    create function clinic_finance.ec_claim_audit(uuid) returns jsonb language sql stable as $$ select jsonb_build_object('claim', $1) $$;
    create function clinic_finance.allowed(text) returns boolean language sql stable as $$ select public.my_admin_id() is not null $$;
    create function clinic_finance.require_access(text) returns uuid language plpgsql stable as $$ begin if public.my_admin_id() is null then raise exception 'ليس لديك صلاحية'; end if; return public.my_admin_id(); end $$;
    -- what the live command / post call, reduced to their effect here (the day is open, the shifts are open, the cash is enough)
    create function clinic_finance.lock_day() returns void language sql as $$ select $$;
    create function clinic_finance.check_shift(p uuid, p_strict boolean default true) returns void language plpgsql as $$
      begin if not exists (select 1 from clinic_finance.shifts where id = p and status = 'open') then raise exception 'الوردية مقفولة'; end if; end $$;
    create function clinic_finance.register_direction(uuid, text) returns void language sql as $$ select $$;
    create function clinic_finance.cash_limit(uuid) returns numeric language sql stable as $$ select 1e9::numeric $$;
    create function clinic_finance.employee_advance(text) returns numeric language sql stable as $$ select 1e9::numeric $$;
    create function clinic_finance.employee_due(text) returns numeric language sql stable as $$ select 1e9::numeric $$;
    create function clinic_finance.employee_debt_materialize(uuid) returns int language sql as $$ select 0 $$;
    create function clinic_finance.pharmacy_drawer_ok(uuid, uuid, numeric) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.drawer_payout_ok(uuid, uuid, numeric) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.instapay_deposit_ok(uuid, uuid, numeric) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.float_refill_ok(uuid, uuid, numeric) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.intermediate_pay_ok(text, uuid, uuid, numeric) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.platform_custody_pay_ok(text, uuid, uuid, numeric) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.desk_payout_from_collection(uuid, uuid) returns boolean language sql stable as $$ select false $$;
    create function clinic_finance.claim_due(uuid) returns numeric language sql stable as $$ select 50::numeric $$;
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
    -- the snapshot layers under the patched public snapshot, reduced: business_requests as the live «select *», the people lists, audit, disbursements
    create function clinic_finance.snapshot_pre_blind_switch(p_from date, p_to date, p_offset integer default 0) returns jsonb language sql stable as $$
      select jsonb_build_object('me', public.my_admin_id(), 'accounts', '[{"code":"0101","name":"x"}]'::jsonb,
        'business_requests', (select coalesce(jsonb_agg(x order by x.created_at desc, x.id), '[]') from (select * from clinic_finance.business_requests) x),
        'employee_balances', (select coalesce(jsonb_agg(x order by x.subject), '[]') from (select distinct subject, 5000 due from clinic_finance.business_requests where kind in ('employment','payroll','advance')) x),
        'employment_contracts', (select coalesce(jsonb_agg(x order by x.id), '[]') from (select id, subject, amount, payload from clinic_finance.business_requests where kind = 'employment' and status = 'approved') x),
        'audit', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'action', a.action, 'entity_id', a.entity_id) order by a.id), '[]') from clinic_finance.audit a),
        'disbursements', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'kind', b.kind, 'amount', b.amount) order by b.created_at, b.id), '[]') from clinic_finance.business_requests b
          where b.kind in ('salary_payment','advance','asset','statutory_payment','tax_payment'))) $$;
    create function clinic_finance.blind_reveal(jsonb, uuid) returns jsonb language sql stable as $$ select $1 $$;
    create function public.clinic_finance_tax_month(p_month date, p_type text default 'salary_income') returns jsonb language sql stable security definer as $$ select clinic_finance.tax_month(p_month, p_type) $$;
    create function public.clinic_finance_insurance_month(p_month date) returns jsonb language sql stable security definer as $$ select clinic_finance.insurance_month(p_month) $$;
    ${HELPERS}`);
  for (const f of FX) await db.exec(f);
  for (const f of FX3) await db.exec(f);
  // the branch stamp on entries / lines, as 20261204230000_branches_foundation
  await db.exec(`create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.entries for each row execute function clinic_finance.stamp_branch();
    create trigger aa_stamp_branch before insert or update of branch_id on clinic_finance.lines for each row execute function clinic_finance.stamp_branch();`);
  const m = "date_trunc('month', now())::date";
  await db.exec(`insert into clinic_finance.registers values ('${U(30)}','خزنة سونو','${SONO}','main'),('${U(40)}','خزنة زمزم','${ZM}','main');
    insert into clinic_finance.shifts(id, register_id, branch_id) values ('${U(31)}', '${U(30)}', '${SONO}'), ('${U(41)}', '${U(40)}', '${ZM}');
    insert into clinic_finance.requests values ('${U(32)}','${SONO}'),('${U(42)}','${ZM}');
    insert into clinic_people.people values ('${U(61)}','EMP-1','موظف سونو','EMP-1');
    insert into clinic_people.tax_entries values ('${U(61)}', ${m}, 'salary_income', 700, 7000, 'T-1');
    insert into clinic_people.insurance_enrollments values ('${U(61)}', 'social', 'INS-1', 300, 600, ${m} - 60, null);
    insert into clinic_finance.business_requests(id, kind, status, payload, subject, amount, reference, created_by, token) values
      ('${U(72)}','payroll','approved', jsonb_build_object('month', ${m}::text, 'tax', 700, 'insurance', 300), 'EMP-1', 9000, 'PAY-1', '${SA}', gen_random_uuid()),
      ('${U(73)}','employment','approved','{}', 'EMP-1', 9000, 'CNT-1', '${SA}', gen_random_uuid()), ('${U(74)}','asset','approved','{}', 'جهاز', 1000, 'AST-1', '${SA}', gen_random_uuid());
    insert into clinic_finance.entries(id, branch_id) values ('${U(91)}','${SONO}'); insert into clinic_finance.lines(entry_id, account, credit) values ('${U(91)}','2142',700),('${U(91)}','2143',900);
    insert into clinic_finance.audit(actor, action, entity_id) values ('${SA}','business_review','${U(72)}');`);
  const q = async (who, sql, params) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql, params)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const call = async (who, sql) => { try { const [r] = await q(who, sql); return JSON.stringify(r.v); } catch (e) { return 'ERR ' + e.message; } };
  const cmd = async (who, action, payload, token) => (await q(who, 'select public.clinic_finance_business_command($1, $2::jsonb, $3::uuid) v', [action, JSON.stringify(payload), token || null]))[0].v;
  const pick = async (who, b) => { await db.query('delete from public.admin_active_branch where admin_id = $1', [who]); if (b) await db.query('insert into public.admin_active_branch values ($1,$2)', [who, b]); };
  const def = async f => (await db.query(`select pg_get_functiondef('${f}'::regprocedure) d`)).rows[0].d;
  const one = async sql => Object.values((await db.query(sql)).rows[0])[0];
  const outputs = async who => ({
    tax: await call(who, `select public.clinic_finance_tax_month(${m}) v`), ins: await call(who, `select public.clinic_finance_insurance_month(${m}) v`),
    snapshot: await call(who, `select public.clinic_finance_snapshot(${D} - 30, ${D}, 0) v`),
  });
  const PEOPLE = [['accountant', ACC], ['fm', FM], ['sa_all', SA], ['sa_sono', SA], ['cron', null]];
  const all = async () => { const o = {}; for (const [k, who] of PEOPLE) { await pick(SA, k === 'sa_sono' ? SONO : null); o[k] = await outputs(who); } await pick(SA, null); return o; };
  const month = await one(`select to_char(${m}, 'YYYY-MM-DD')`), from = await one(`select to_char(${m} - interval '2 months', 'YYYY-MM-DD')`), to = await one(`select to_char(${m} + interval '12 months', 'YYYY-MM-DD')`);
  let tok = 500; const T = () => U(++tok);
  const branches = async ids => (await db.query(`select distinct branch_id::text b from (select branch_id from clinic_finance.entries where source_id = any($1::uuid[])
      union all select l.branch_id from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.source_id = any($1::uuid[])) x`, [ids])).rows.map(r => r.b);

  // ---------- C + H2, as live ----------
  await db.exec(MIG); await db.exec(MIG2);
  // the live bodies hash to the prefixes the H3 guards hold (so the happy path below runs the migration file UNCHANGED)
  const H = { 'public.clinic_finance_business_command(text,jsonb,uuid)': 'be7c1d3f', 'clinic_people.finance_business_v1(text,jsonb,uuid)': '5ad2caa5', 'clinic_finance.stamp_branch()': '90259491',
    'clinic_finance.tax_month(date,text)': '2358019f', 'clinic_finance.insurance_month(date)': '21561563', 'clinic_finance.branch_scope_company(jsonb)': 'fe9550fa',
    'clinic_finance.branch_scope_people(jsonb,uuid[])': '93812e0d' };
  for (const [f, h] of Object.entries(H)) { assert.match(MIG3, new RegExp(`'${h}'`), 'the migration guards ' + f + ' with ' + h); assert.equal((await one(`select left(md5(pg_get_functiondef('${f}'::regprocedure)), 8)`)), h, 'fixture hashes as live: ' + f); }
  assert.equal(await one(`select left(md5(pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)), 8)`), 'f7f3f34a', 'post as live');

  // before H3 (rolled back): the bug — a Zamzam payroll approved by the FM picked on Sono lands in Sono
  await db.exec('begin');
  await db.exec(`insert into clinic_people.people values ('${U(69)}','EMP-X','موظف زمزم قديم','EMP-X','${ZM}')`);
  { const c = await cmd(ZACC, 'request', { kind: 'employment', subject: 'EMP-X', reference: 'CNT-X', note: 'عقد تجربة', base: 4000, from, to, employee_name: 'موظف زمزم قديم' }, T());
    await pick(FM, SONO); await cmd(FM, 'review', { id: c, approve: true, note: 'موافقة' });
    const p = await cmd(ZACC, 'request', { kind: 'payroll', subject: 'EMP-X', reference: 'PAY-X', note: 'مرتب تجربة', contract_id: c, month, tax: 100 }, T());
    await cmd(FM, 'review', { id: p, approve: true, note: 'موافقة' }); await pick(FM, null);
    assert.deepEqual(await branches([p]), [SONO], 'before H3: the Zamzam payroll went to Sono (the reviewer\'s picker)'); }
  await db.exec('rollback');

  const before = await all();
  assert.match(before.fm.tax, /موظف سونو/); assert.match(before.fm.snapshot, /PAY-1/);
  // a) the guards refuse a changed live body (and stamp nothing)
  const st0 = await def('clinic_finance.stamp_branch()'), bp0 = await def('clinic_finance.branch_scope_people(jsonb,uuid[])');
  await db.exec(st0.replace('declare b uuid; s uuid; r uuid;', 'declare b uuid; s uuid; r uuid; -- x'));
  await assert.rejects(() => db.exec(MIG3), /نسخة clinic_finance.stamp_branch\(\) على السيرفر اتغيرت — راجع/); await db.exec('rollback');
  await db.exec(st0); assert.equal(await def('clinic_finance.stamp_branch()'), st0);
  await db.exec(bp0.replace('declare fs jsonb;', 'declare  fs jsonb;'));
  await assert.rejects(() => db.exec(MIG3), /نسخة clinic_finance.branch_scope_people على السيرفر اتغيرت — راجع/); await db.exec('rollback');
  await db.exec(bp0); assert.equal(await def('clinic_finance.branch_scope_people(jsonb,uuid[])'), bp0);
  // b) needs H2; rollback before apply refused
  await db.exec('alter table clinic_finance.branch_scope_h2_saved_defs rename to h2_hidden');
  await assert.rejects(() => db.exec(MIG3), /طبّق 20261210700000_finance_branch_scope_h2 الأول/); await db.exec('rollback');
  await db.exec('alter table clinic_finance.h2_hidden rename to branch_scope_h2_saved_defs');
  await assert.rejects(() => db.exec(RB3), /الملف ده مش متطبق/); await db.exec('rollback');
  assert.equal(await one(`select count(*)::int from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'business_requests' and column_name = 'branch_id'`), 0);
  const SIGS = ['public.clinic_finance_business_command(text,jsonb,uuid)', 'clinic_people.finance_business_v1(text,jsonb,uuid)', 'clinic_finance.stamp_branch()', 'clinic_finance.tax_month(date,text)',
    'clinic_finance.insurance_month(date)', 'clinic_finance.branch_scope_company(jsonb)', 'clinic_finance.branch_scope_people(jsonb,uuid[])'];
  const h2Defs = {}; for (const f of SIGS) h2Defs[f] = await def(f);
  await db.exec(MIG3); await assert.rejects(() => db.exec(MIG3), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  for (const f of SIGS) assert.notEqual(await def(f), h2Defs[f], 'patched: ' + f);
  assert.equal(await one(`select count(*)::int from clinic_finance.branch_scope_h3_saved_defs`), 7);
  assert.equal(await one(`select count(*)::int from clinic_finance.business_requests where branch_id <> '${SONO}'`), 0, 'existing requests are Sono');

  // c) byte-identical (snapshot: only the additive business_requests[].branch_id, Sono everywhere)
  const after = await all();
  const strip = s => { if (s.startsWith('ERR')) return s; const j = JSON.parse(s); if (Array.isArray(j.business_requests)) j.business_requests = j.business_requests.map(b => { assert.equal(b.branch_id, SONO); const { branch_id, ...r } = b; return r; }); return JSON.stringify(j); };
  for (const [k] of PEOPLE) {
    assert.equal(after[k].tax, before[k].tax, `H3 byte-identical: ${k} / tax`); assert.equal(after[k].ins, before[k].ins, `H3 byte-identical: ${k} / ins`);
    assert.equal(strip(after[k].snapshot), before[k].snapshot, `H3 snapshot identical but the new branch_id key: ${k}`);
  }
  assert.match(after.fm.snapshot, new RegExp(`"branch_id":"${SONO}"`));

  // d) a Zamzam employee through the real wrapper
  await db.exec(`insert into clinic_people.people values ('${U(62)}','EMP-2','موظف زمزم','EMP-Z','${ZM}');
    insert into clinic_people.tax_entries values ('${U(62)}', ${m}, 'salary_income', 400, 4000, 'T-Z');
    insert into clinic_people.insurance_enrollments values ('${U(62)}', 'social', 'INS-Z', 150, 250, ${m} - 30, null);`);
  const brOf = async id => one(`select branch_id::text from clinic_finance.business_requests where id = '${id}'`);
  const contract = await cmd(ZACC, 'request', { kind: 'employment', subject: 'EMP-Z', reference: 'CNT-Z', note: 'عقد موظف زمزم', base: 5000, from, to, employee_name: 'موظف زمزم' }, T());
  assert.equal(await brOf(contract), ZM, 'employment request → the employee\'s branch');
  await pick(FM, SONO);
  await cmd(FM, 'review', { id: contract, approve: true, note: 'موافقة' });
  const payroll = await cmd(ZACC, 'request', { kind: 'payroll', subject: 'EMP-Z', reference: 'PAY-Z', note: 'مرتب موظف زمزم', contract_id: contract, month, tax: 400, insurance: 150 }, T());
  assert.equal(await brOf(payroll), ZM, 'payroll request → the employee\'s branch');
  await cmd(FM, 'review', { id: payroll, approve: true, note: 'موافقة' });
  assert.equal(await one(`select count(*)::int from clinic_finance.entries where source_id = '${payroll}'`), 3, 'gross + tax + insurance posted');
  assert.deepEqual(await branches([payroll]), [ZM], 'approved by the FM picked on Sono → every entry and line in Zamzam');
  assert.equal(await one(`select coalesce(current_setting('clinic_finance.entry_branch', true), '')`), '', 'the entry branch setting is cleared after the review');
  // an entry posted outside a review still follows the poster's picker (unchanged)
  { await q(FM, `select clinic_finance.post('test_other', '${U(98)}', 'حركة خارج المراجعة', null, '5211', '2131', 1)`); assert.deepEqual(await branches([U(98)]), [SONO]); }
  // salary payment by bank: Zamzam (same bank GL, tagged by branch)
  const pay = await cmd(ZACC, 'request', { kind: 'salary_payment', subject: 'EMP-Z', reference: 'SP-Z', note: 'صرف مرتب زمزم', amount: 4000, method: 'bank' }, T());
  assert.equal(await brOf(pay), ZM);

  // f) the Sono-only accountant: no request for, no review of a Zamzam request
  await assert.rejects(() => cmd(ACC, 'request', { kind: 'advance', subject: 'EMP-Z', reference: 'ADV-S', note: 'سلفة من سونو', amount: 50, method: 'bank' }, T()), /الطلب ده تابع لفرع مش من فروعك/);
  await assert.rejects(() => cmd(ACC, 'review', { id: pay, approve: true, note: 'موافقة' }), /الطلب ده تابع لفرع مش من فروعك/);
  await assert.rejects(() => cmd(ACC, 'review', { id: pay, approve: false, note: 'رفض' }), /الطلب ده تابع لفرع مش من فروعك/);
  assert.equal(await one(`select status from clinic_finance.business_requests where id = '${pay}'`), 'pending');
  await cmd(FM, 'review', { id: pay, approve: true, note: 'موافقة' });
  assert.deepEqual(await branches([pay]), [ZM], 'bank salary payment → Zamzam');
  assert.deepEqual((await db.query(`select l.account, l.debit, l.credit from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.source_id = '${pay}' order by l.account`)).rows.map(r => [r.account, +r.debit, +r.credit]),
    [['1112', 0, 4000], ['2131', 4000, 0]], 'the same bank account 1112');

  // e) cash only from a shift of the same branch
  await assert.rejects(() => cmd(ZACC, 'request', { kind: 'advance', subject: 'EMP-Z', reference: 'ADV-Z1', note: 'سلفة كاش', amount: 100, method: 'cash', shift_id: U(31) }, T()), /الصرف الكاش لازم يكون من خزنة نفس الفرع/);
  await assert.rejects(() => cmd(ZACC, 'request', { kind: 'salary_payment', subject: 'EMP-Z', reference: 'SP-Z2', note: 'صرف كاش', amount: 100, method: 'cash', shift_id: U(31) }, T()), /الصرف الكاش لازم يكون من خزنة نفس الفرع/);
  await assert.rejects(() => cmd(FM, 'request', { kind: 'advance', subject: 'EMP-Z', reference: 'ADV-Z2', note: 'سلفة كاش', amount: 100, method: 'cash', shift_id: U(31) }, T()), /الصرف الكاش لازم يكون من خزنة نفس الفرع/, 'even an FM');
  await assert.rejects(() => cmd(ACC, 'request', { kind: 'asset', subject: 'جهاز سونو', reference: 'AST-S', note: 'جهاز كاش', amount: 300, residual: 0, months: 12, start: month, method: 'cash', shift_id: U(41) }, T()), /الصرف الكاش لازم يكون من خزنة نفس الفرع/, 'a Sono asset from a Zamzam shift');
  const adv = await cmd(ZACC, 'request', { kind: 'advance', subject: 'EMP-Z', reference: 'ADV-Z3', note: 'سلفة كاش', amount: 100, method: 'cash', shift_id: U(41) }, T());
  assert.equal(await brOf(adv), ZM);
  await cmd(FM, 'review', { id: adv, approve: true, note: 'موافقة' });
  assert.deepEqual(await branches([adv]), [ZM], 'cash advance from the Zamzam shift → Zamzam');

  // g) statutory payment capped by the branch's own liability (Zamzam 2143: 150 from the payroll; Sono: 900)
  const st200 = await cmd(ZACC, 'request', { kind: 'statutory_payment', subject: 'تأمينات زمزم', reference: 'ST-Z1', note: 'سداد تأمينات زمزم', amount: 200, method: 'bank', account: '2143' }, T());
  assert.equal(await brOf(st200), ZM, 'statutory payment → the maker\'s branch');
  await assert.rejects(() => cmd(FM, 'review', { id: st200, approve: true, note: 'موافقة' }), /السداد يتجاوز الالتزام المثبت/);
  assert.equal(await one(`select status from clinic_finance.business_requests where id = '${st200}'`), 'pending');
  const st150 = await cmd(ZACC, 'request', { kind: 'statutory_payment', subject: 'تأمينات زمزم', reference: 'ST-Z2', note: 'سداد تأمينات زمزم', amount: 150, method: 'bank', account: '2143' }, T());
  await cmd(FM, 'review', { id: st150, approve: true, note: 'موافقة' });
  assert.deepEqual(await branches([st150]), [ZM]);
  const tx400 = await cmd(ZACC, 'request', { kind: 'statutory_payment', subject: 'كسب عمل زمزم', reference: 'ST-Z3', note: 'سداد ضريبة زمزم', amount: 400, method: 'bank', account: '2142' }, T());
  await cmd(FM, 'review', { id: tx400, approve: true, note: 'موافقة' });
  { // Sono's own cap is its own 900: 901 refused, 900 fine (FM picked on Sono makes it)
    const s1 = await cmd(FM, 'request', { kind: 'statutory_payment', subject: 'تأمينات سونو', reference: 'ST-S1', note: 'سداد تأمينات سونو', amount: 901, method: 'bank', account: '2143' }, T());
    assert.equal(await brOf(s1), SONO);
    await assert.rejects(() => cmd(SA, 'review', { id: s1, approve: true, note: 'موافقة' }), /السداد يتجاوز الالتزام المثبت/);
    await cmd(SA, 'review', { id: s1, approve: false, note: 'رفض' }); }
  await pick(FM, null);

  // i) the request branch never moves
  await assert.rejects(() => db.query(`update clinic_finance.business_requests set branch_id = '${SONO}' where id = '${payroll}'`), /فرع الطلب ثابت ولا يتغير/);
  assert.equal((await db.query(`update clinic_finance.business_requests set review_note = review_note where id = '${payroll}'`)).affectedRows, 1, 'other updates still work');

  // h) statutory payments per branch in the month views; snapshot per request branch
  await db.exec(`insert into clinic_finance.insurance_payments(id, request_id, month, amount, reference) values ('${U(81)}', '${st150}', ${m}, 150, 'ST-Z2');
    insert into clinic_finance.tax_payments(id, request_id, month, tax_type, amount, reference) values ('${U(82)}', '${tx400}', ${m}, 'salary_income', 400, 'ST-Z3');`);
  const zAsset = await cmd(ZACC, 'request', { kind: 'asset', subject: 'جهاز زمزم', reference: 'AST-Z', note: 'جهاز لفرع زمزم', amount: 800, residual: 0, months: 12, start: month, method: 'bank' }, T());
  assert.equal(await brOf(zAsset), ZM, 'asset → the maker\'s branch');
  for (const k of ['accountant', 'sa_sono']) {
    await pick(SA, k === 'sa_sono' ? SONO : null); const o = await outputs(PEOPLE.find(p => p[0] === k)[1]); await pick(SA, null);
    assert.equal(o.tax, after[k].tax, `${k}: Sono tax month unchanged`); assert.equal(o.ins, after[k].ins, `${k}: Sono insurance month unchanged`);
    assert.doesNotMatch(o.tax + o.ins + o.snapshot, /موظف زمزم|EMP-Z|INS-Z|ST-Z|AST-Z|جهاز زمزم/, `${k}: nothing of Zamzam`);
    const s = JSON.parse(o.snapshot);
    assert.deepEqual(s.business_requests.map(b => b.reference).sort(), ['AST-1', 'CNT-1', 'PAY-1', 'ST-S1'], k + ': Sono requests only');
    assert.deepEqual(s.disbursements.map(b => b.id).sort(), [U(74), (await one(`select id::text from clinic_finance.business_requests where reference = 'ST-S1'`))].sort(), k + ': Sono disbursements only');
    assert.ok(s.audit.every(a => [U(72), U(98)].includes(a.entity_id) || a.entity_id === (s.business_requests.find(b => b.reference === 'ST-S1') || {}).id), k + ': no Zamzam request in the audit');
  }
  for (const [label, who] of [['sa_zamzam', SA], ['zamzam_accountant', ZACC]]) {
    if (label === 'sa_zamzam') await pick(SA, ZM);
    const z = await outputs(who); await pick(SA, null);
    const tax = JSON.parse(z.tax), ins = JSON.parse(z.ins), snap = JSON.parse(z.snapshot);
    assert.deepEqual([tax.total_due, tax.payroll_withheld, tax.paid_approved, tax.paid_pending, tax.remaining, tax.liability_balance, tax.payments.map(p => p.reference)], [400, 400, 400, 0, 0, 0, ['ST-Z3']], label + ': tax month with Zamzam\'s own payment');
    assert.deepEqual([ins.payroll_withheld, ins.paid_approved, ins.remaining, ins.liability_balance, ins.payments.map(p => p.reference)], [150, 150, 250, 0, ['ST-Z2']], label + ': insurance month with Zamzam\'s own payment');
    assert.doesNotMatch(z.tax + z.ins, /موظف سونو|INS-1/);
    assert.deepEqual(snap.business_requests.map(b => b.reference).sort(), ['ADV-Z3', 'AST-Z', 'CNT-Z', 'PAY-Z', 'SP-Z', 'ST-Z1', 'ST-Z2', 'ST-Z3'], label + ': Zamzam requests (incl. the no-person asset)');
    assert.ok(snap.business_requests.every(b => b.branch_id === ZM));
    assert.deepEqual(snap.employment_contracts.map(b => b.subject), ['EMP-Z']); assert.deepEqual(snap.employee_balances.map(b => b.subject), ['EMP-Z']);
    const zIds = snap.business_requests.map(b => b.id);
    assert.deepEqual(snap.disbursements.map(b => b.id).sort(), snap.business_requests.filter(b => ['salary_payment', 'advance', 'asset', 'statutory_payment'].includes(b.kind)).map(b => b.id).sort(), label + ': Zamzam disbursements');
    assert.ok(snap.audit.length > 0 && snap.audit.every(a => zIds.includes(a.entity_id)), label + ': only Zamzam requests in the audit');
  }
  { const o = await outputs(SA); const tax = JSON.parse(o.tax), snap = JSON.parse(o.snapshot);
    assert.deepEqual(tax.payments.map(p => p.reference), ['ST-Z3'], 'SA all: every payment'); assert.equal(tax.total_due, 1100);
    assert.ok(snap.business_requests.some(b => b.reference === 'AST-Z') && snap.business_requests.some(b => b.reference === 'AST-1')); }

  // j) exact rollback, then H2's
  await db.exec(RB3);
  for (const f of SIGS) assert.equal(await def(f), h2Defs[f], 'H3 rollback exact: ' + f);
  assert.equal(await one(`select count(*)::int from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'business_requests' and column_name = 'branch_id'`), 0);
  assert.equal(await one(`select to_regclass('clinic_finance.branch_scope_h3_saved_defs')::text`), null);
  assert.equal(await one(`select to_regprocedure('clinic_finance.request_row_hidden(text,jsonb,jsonb,jsonb,boolean,jsonb)')::text`), null);
  assert.equal(await one(`select to_regprocedure('clinic_finance.business_request_branch_stamp()')::text`), null);
  assert.equal(await one(`select count(*)::int from pg_trigger where tgname = 'business_requests_aa_branch_stamp'`), 0);
  for (const [f, h] of Object.entries(H)) assert.equal(await one(`select left(md5(pg_get_functiondef('${f}'::regprocedure)), 8)`), h, 'back to the live hash: ' + f);
  { const t = T(); const x = await cmd(ZACC, 'request', { kind: 'salary_payment', subject: 'EMP-Z', reference: 'SP-Z9', note: 'بعد الرجوع', amount: 10, method: 'bank' }, t); assert.ok(x, 'the command works after the rollback'); }
  await db.exec(RB2);
  assert.equal(await one(`select to_regclass('clinic_finance.branch_scope_h2_saved_defs')::text`), null);
  console.log('PASS finance branch scope H3: guards on the live bodies (hashes as live); needs H2; Sono tax / insurance byte-identical and the snapshot identical but the additive Sono branch_id; Zamzam employment / payroll / salary / advance requests carry Zamzam and their entries + lines stay Zamzam when the FM picked on Sono approves; cash only from a same-branch shift; Sono-only accountant refused on Zamzam requests; statutory cap per branch; payments per branch in tax / insurance months; snapshot requests / disbursements / audit per request branch; branch_id immutable; exact rollback (then H2 rollback); live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
