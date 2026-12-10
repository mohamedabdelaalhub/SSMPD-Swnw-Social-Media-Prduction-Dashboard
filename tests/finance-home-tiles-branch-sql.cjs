// ci:fast
// 20261210440000 «كروت الصفحة الرئيسية للحسابات بالفرع» (PGlite) on the LIVE body of public.clinic_finance_overview() (read 2026-12-10 through
// the mailbox, after PR A: tests/fixtures/finance-home-tiles-overview-live.sql) with the live clinic_finance.doctor_view_branches() (#1335)
// and the PR A helpers verbatim. Owner 2026-12-10 (screenshot, «زمزم» picked, «مستحقات الأطباء 10,518.02 ج — 18 أطباء»): «الحاجات دي كلها
// المفروض ما تظهرش في زمزم».
//   1) Sono only: the overview is BYTE-IDENTICAL before / after for a Sono accountant, the FM, SA «all», SA on Sono;
//   2) with Zamzam doctor dues + a pending bank statement: SA on Zamzam → doctor dues = Zamzam only, no bank reminder; SA on Sono → Sono
//      dues; SA «all» → both; the Sono accountant unchanged; ssmpd.doctor_branch is restored after the call;
//   3) second run refused, exact rollback, live body verbatim.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210440000_finance_home_tiles_branch.sql'), RB = R('supabase/rollbacks/20261210440000_finance_home_tiles_branch.rollback.sql');
const MIG_A = R('supabase/migrations/20261210150000_finance_branch_scope_a.sql');
const HELPERS = MIG_A.slice(MIG_A.indexOf('create function clinic_finance.visible_branches()'), MIG_A.indexOf('revoke all on function clinic_finance.visible_branches()'));
const LIVE = R('tests/finance-home-tiles-branch-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const OV = R('tests/fixtures/finance-home-tiles-overview-live.sql');
const U = n => '00000000-0000-4000-8000-' + String(n).padStart(12, '0');
const SONO = '00000000-0000-4000-8000-000000000002', ZM = 'b0000000-0000-4000-8000-000000000002';
const SA = U(1), FM = U(2), ACC = U(3), REC = U(4), ZREC = U(5);
const SMAIN = U(11);
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
    set check_function_bodies = off;
    create table public.admins(id uuid primary key, role text, name text, active boolean default true);
    insert into public.admins values ('${SA}','super_admin','مالك تجربة'),('${FM}','financial_manager','مدير مالي تجربة'),('${ACC}','accountant','محاسب سونو تجربة'),
      ('${REC}','reception','استقبال سونو تجربة'),('${ZREC}','reception','استقبال زمزم تجربة');
    create function public.my_admin_id() returns uuid language sql stable as $$ select nullif(current_setting('test.me', true), '')::uuid $$;
    create function public.has_role(text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = $1) $$;
    create function public.sees_all_branches() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table public.admin_branches(admin_id uuid, branch_id uuid); insert into public.admin_branches values ('${ZREC}','${ZM}');
    create table public.admin_active_branch(admin_id uuid primary key, branch_id uuid);
    create function public.my_branch_ids() returns uuid[] language sql stable as $$
      select case when public.my_admin_id() is null then '{}'::uuid[] when public.sees_all_branches() then array['${SONO}'::uuid, '${ZM}'::uuid]
        else coalesce((select array_agg(branch_id) from public.admin_branches where admin_id = public.my_admin_id()), array[public.default_branch_id()]) end $$;
    -- live public.active_branch_id(), verbatim
    create function public.active_branch_id() returns uuid language sql stable security definer set search_path to 'pg_catalog', 'public' as $$
  select coalesce((select a.branch_id from public.admin_active_branch a where a.admin_id = public.my_admin_id() and a.branch_id = any(public.my_branch_ids())),
                  case when cardinality(public.my_branch_ids()) = 1 then (public.my_branch_ids())[1] end) $$;
    create function public.write_branch_id() returns uuid language sql stable as $$ select coalesce(public.active_branch_id(), public.default_branch_id()) $$;
    create table clinic_finance.registers(id uuid primary key, name text, branch_id uuid not null, treasury_kind text, account_code text, assigned_to uuid, created_at timestamptz default now(), parent_register_id uuid);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid, cashier_id uuid, status text default 'open', opened_at timestamptz default now(), ended_at timestamptz, closed_at timestamptz,
      counted numeric, opening_book numeric default 0, denominations jsonb, end_counts jsonb, end_counted numeric, is_main boolean default false, reviewed_by uuid, branch_id uuid not null);
    create table clinic_finance.invoices(id uuid primary key, reference text, amount numeric, created_by uuid, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.payments(id uuid primary key, invoice_id uuid, shift_id uuid, method text, amount numeric, created_by uuid, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.requests(id uuid primary key, kind text, shift_id uuid, payment_id uuid, invoice_id uuid, amount numeric, created_by uuid, created_at timestamptz default now(), status text, branch_id uuid not null);
    create table clinic_finance.accounts(code text primary key, name text, kind text);
    create table clinic_finance.entries(id uuid primary key, business_date date, created_at timestamptz default now(), branch_id uuid not null, shift_id uuid, description text, event_no bigserial);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_finance.treasury_transfers(id uuid primary key, from_shift uuid, to_register uuid, to_shift uuid, amount numeric, reference text, status text, reviewed_at timestamptz, created_by uuid, created_at timestamptz default now(), branch_id uuid not null);
    create table clinic_finance.recurring_expenses(id uuid primary key, branch_id uuid not null);
    create table clinic_finance.audit(id bigserial primary key, actor uuid, action text, entity_id uuid, detail jsonb, created_at timestamptz default now());
    create table clinic_finance.periods(closed_through date);
    create table clinic_finance.blind_count_settings(id boolean primary key, enabled boolean); insert into clinic_finance.blind_count_settings values (true, true);
    create table clinic_finance.main_custody_log(id uuid primary key default gen_random_uuid(), register_id uuid not null, from_admin uuid not null, to_admin uuid not null, counted numeric, expected numeric, reason text not null check (reason in ('vacation','absent','return','other')), note text, created_at timestamptz default now(), seen_at timestamptz, check (from_admin <> to_admin));
    create table clinic_finance.cash_cases(id uuid primary key, shift_id uuid not null unique, difference numeric not null check (difference <> 0), status text not null default 'recorded' check (status in ('recorded','reviewed','responsibility','decided')));
    create table clinic_finance.count_attempts(id uuid primary key default gen_random_uuid(), shift_id uuid, counted numeric, counts jsonb, matched boolean, created_by uuid, created_at timestamptz default now());
    create table clinic_finance.count_check_settings(id boolean primary key, enabled boolean, updated_at timestamptz, updated_by uuid); insert into clinic_finance.count_check_settings values (true, true, now(), null);
    create table clinic_finance.doctor_payouts(gross numeric, withheld numeric, created_at timestamptz default now(), status text, shift_id uuid);
    create table clinic_finance.business_requests(amount numeric, created_at timestamptz default now(), kind text, status text);
    create table clinic_finance.supplier_actions(amount numeric, created_at timestamptz default now(), kind text, status text, shift_id uuid);
    create table clinic_finance.advance_uses(payment_id uuid);
    create table clinic_finance.journal_operations(actor uuid, token uuid, action text, payload jsonb, result jsonb);
    create table clinic_finance.advances(method text, amount numeric, shift_id uuid, status text, created_at timestamptz default now());
    create table clinic_finance.insurance_claim_receipts(amount numeric, shift_id uuid, created_at timestamptz default now());
    create table clinic_finance.insurance_actions(kind text, status text, amount numeric, reviewed_at timestamptz, created_at timestamptz default now());
    create table clinic_finance.insurance_claims(id uuid primary key, created_at timestamptz default now());
    create table clinic_finance.claim_followups(id uuid, claim_id uuid, due_date date, created_at timestamptz);
    create table clinic_finance.bank_statements(status text, to_date date);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid);
    create table clinic_reception.payments(id uuid primary key, workspace_id uuid, shift_id uuid, method text, amount numeric, created_at timestamptz default now(), finance_payment_id uuid);
    create table clinic_reception.requests(id uuid primary key, workspace_id uuid, kind text, status text, amount numeric, created_at timestamptz default now());
    create table clinic_reception.journal(workspace_id uuid, source text, source_id uuid, created_at timestamptz);
    create function clinic_finance.require_access(text) returns uuid language plpgsql stable as $$ begin if public.my_admin_id() is null then raise exception 'سجل الدخول'; end if; return public.my_admin_id(); end $$;
    create function clinic_finance.allowed(p text) returns boolean language sql stable as $$ select not public.has_role('reception') or p in ('view','create') $$;
    create function clinic_finance.can_view_books() returns boolean language sql stable as $$ select not public.has_role('reception') $$;
    create function clinic_finance.main_custodian() returns boolean language sql stable as $$ select public.has_role('super_admin') or public.has_role('financial_manager') $$;
    create function clinic_finance.shift_cash(uuid) returns numeric language sql stable as $$ select 100::numeric $$;
    create function clinic_finance.claim_due(uuid) returns numeric language sql stable as $$ select 0::numeric $$;
    create function clinic_finance.doctor_accounts() returns jsonb language sql stable as $$ select '{"doctors":[]}'::jsonb $$;
    create function clinic_finance.blind_reveal(jsonb, uuid) returns jsonb language sql stable as $$ select $1 $$;
    -- the layers between snapshot_base and the public snapshot, reduced to what matters here: the handover layer replaces «registers»
    -- with every register and adds every handover (live handover_snapshot_base for a reviewer), plus a list of plain settings
    create function clinic_finance.snapshot_pre_blind_switch(p_from date, p_to date, p_offset integer default 0) returns jsonb language sql stable as $$
      select clinic_finance.snapshot_base(p_from, p_to, p_offset) || jsonb_build_object(
        'registers', (select coalesce(jsonb_agg(to_jsonb(r) order by name), '[]') from clinic_finance.registers r),
        'treasury_transfers', (select coalesce(jsonb_agg(to_jsonb(t) order by created_at desc), '[]') from clinic_finance.treasury_transfers t),
        'treasury_staff', (select jsonb_agg(jsonb_build_object('id', id, 'name', name) order by name) from public.admins),
        'disbursements', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'shift_id', r.shift_id, 'amount', r.amount)), '[]') from clinic_finance.requests r),
        -- the live shape that leaked in the first live dry-run: the booking snapshot embedded as «advance_data», its registers WITHOUT branch_id
        'advance_data', jsonb_build_object('can_review', true, 'registers', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'operation_mode', 'both') order by r.name), '[]') from clinic_finance.registers r),
          'shifts', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'status', s.status, 'register', jsonb_build_object('id', s.register_id))), '[]') from clinic_finance.shifts s))) $$;
    insert into clinic_finance.accounts values ('0102010101','الخزينة الرئيسية','asset'),('0102010201','تحصيل','asset'),('0501','مصروفات','expense'),('0102010203','الخزينة الرئيسية — زمزم','asset'),('0102010204','تحصيل زمزم','asset');
    insert into clinic_reception.workspaces values ('${U(90)}','live');`);
  await db.exec(`create table clinic_finance.branch_scope_a_saved_defs(name text);
    -- live clinic_finance.doctor_view_branches() (#1335), verbatim
    create function clinic_finance.doctor_view_branches() returns uuid[] language plpgsql stable security definer set search_path to 'pg_catalog', 'public' as $f$
declare b uuid := nullif(current_setting('ssmpd.doctor_branch', true), '')::uuid;
begin
  if b is not null then
    if public.my_admin_id() is not null and not public.sees_all_branches() and not coalesce(b = any(public.my_branch_ids()), false) then
      raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
    return array[b];
  end if;
  if public.my_admin_id() is null or public.sees_all_branches() then return null; end if;
  return public.my_branch_ids();
end $f$;
    create table clinic_finance.doctor_dues_rows(doctor_key text, branch_id uuid, amount numeric);
    insert into clinic_finance.doctor_dues_rows values ('dr-sono', '${SONO}', 10518.02);
    -- doctor_accounts reduced to what matters: payable per doctor on doctor_view_branches() (the live one filters its rows the same way)
    create or replace function clinic_finance.doctor_accounts() returns jsonb language sql stable as $f$
      select jsonb_build_object('doctors', coalesce(jsonb_agg(jsonb_build_object('doctor_key', doctor_key, 'payable_now', s)), '[]'::jsonb)) from (
        select doctor_key, sum(amount) s from clinic_finance.doctor_dues_rows where clinic_finance.doctor_view_branches() is null or branch_id = any(clinic_finance.doctor_view_branches()) group by doctor_key) x $f$;
    ${HELPERS}`);
  await db.exec(OV);
  await db.exec(`insert into clinic_finance.registers values ('${SMAIN}','الخزينة الرئيسية','${SONO}','main','0102010101',null, now() - interval '90 days', null);
    insert into clinic_finance.bank_statements values ('done', current_date - 3);`);
  const as = async (who, sql) => { await db.query("select set_config('test.me',$1,false)", [who || '']); try { return (await db.query(sql)).rows; } finally { await db.query("select set_config('test.me','',false)"); } };
  const pick = async (who, b) => { await db.query('delete from public.admin_active_branch where admin_id = $1', [who]); if (b) await db.query('insert into public.admin_active_branch values ($1,$2)', [who, b]); };
  const ov = async who => JSON.stringify((await as(who, `select public.clinic_finance_overview() - 'generated_at' v`))[0].v);
  const PEOPLE = [['accountant', ACC], ['fm', FM], ['sa_all', SA], ['sa_sono', SA]];
  const all = async () => { const o = {}; for (const [k, who] of PEOPLE) { await pick(SA, k === 'sa_sono' ? SONO : null); o[k] = await ov(who); } await pick(SA, null); return o; };
  const before = await all();
  await pick(SA, ZM); const zBefore = JSON.parse(await ov(SA)); await pick(SA, null);
  assert.equal(zBefore.doctor_dues_now.amount, 10518.02, 'before: SA on Zamzam saw Sono doctor dues (the owner screenshot)');
  await assert.rejects(() => db.exec(RB), /الملف ده مش متطبق/); await db.exec('rollback');
  await db.exec(MIG); await assert.rejects(() => db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const after = await all();
  for (const [k] of PEOPLE) assert.equal(after[k], before[k], 'Sono byte-identical: ' + k);
  await db.exec(`insert into clinic_finance.doctor_dues_rows values ('dr-zm', '${ZM}', 700); insert into clinic_finance.bank_statements values ('pending', current_date - 20);`);
  await pick(SA, ZM); const z = JSON.parse(await ov(SA)); await pick(SA, null);
  assert.deepEqual([z.doctor_dues_now.amount, z.doctor_dues_now.doctors], [700, 1], 'SA on Zamzam: Zamzam doctor dues only');
  assert.ok(!z.needs.some(n => n.kind === 'bank_reconcile'), 'SA on Zamzam: no bank reminder (bank statements are Sono\'s)');
  const [st] = await as(SA, `select current_setting('ssmpd.doctor_branch', true) v`); assert.ok(!st.v, 'ssmpd.doctor_branch restored');
  await pick(SA, SONO); const s = JSON.parse(await ov(SA)); await pick(SA, null);
  assert.equal(s.doctor_dues_now.amount, 10518.02, 'SA on Sono: Sono dues');
  const a = JSON.parse(await ov(SA)); assert.equal(a.doctor_dues_now.amount, 11218.02, 'SA «all»: both');
  const acc = JSON.parse(await ov(ACC)); assert.equal(acc.doctor_dues_now.amount, 10518.02, 'Sono accountant: Sono dues');
  assert.ok(acc.needs.some(n => n.kind === 'bank_reconcile'), 'Sono accountant: the bank reminder stays');
  // direct: a Sono-scoped accountant cannot point the setting at Zamzam
  await assert.rejects(() => as(ACC, `select set_config('ssmpd.doctor_branch', '${ZM}', false), public.clinic_finance_overview()`), /الفرع ده مش من فروعك/, 'Sono accountant forcing Zamzam: refused');
  await db.query("select set_config('ssmpd.doctor_branch', '', false)");
  // rollback: exact body
  await db.exec(RB);
  assert.equal((await db.query(`select pg_get_functiondef('public.clinic_finance_overview()'::regprocedure) d`)).rows[0].d.trim(), OV.trim(), 'rollback exact');
  console.log('PASS finance home tiles: overview byte-identical for Sono accountant / FM / SA all / SA Sono; SA on Zamzam: doctor dues Zamzam only (was Sono 10,518.02), no bank reminder; SA on Sono: Sono; SA all: both; setting restored; a Sono accountant forcing Zamzam refused; exact rollback; live body verbatim.');
})().catch(e => { console.error(e); process.exit(1); });
