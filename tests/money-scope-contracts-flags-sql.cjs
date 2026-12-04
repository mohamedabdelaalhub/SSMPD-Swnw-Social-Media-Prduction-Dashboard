// ci:fast
// «فصل الأرقام المالية» PR4 (20261205230000, PGlite): the REAL migration + rollback over the real contracting overview
// (supabase/contracting_entities.sql), the real categories RPC (20261020040832), the real cost helpers and inventory wrapper
// (20261128140000) and the contracting tables' real SELECT policy (20261027202352).
//   contract manager: revenue / cashback / net are NULL (counts, names, statuses identical); no direct row of partner
//     collections / settlements, contracting_hub_rows gives the same rows without amounts; the settlement is still created,
//     amounts not echoed; an extra finance role and GM keep every number;
//   inventory: a storekeeper (can_manage, not a cost viewer) no longer receives cost / invoice totals / markup;
//   HR / price lists: a flag holder whose money_scope is not 'all' gets no money; the FM flag holder and an employee's own
//     data are unchanged; commands are not wrapped;
//   rollback restores every function, grant, policy and the inventory wrapper; the migration can be applied again.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const U = (n) => '00000000-0000-0000-0000-0000000000' + n;
  const P = { cm: U('01'), gm: U('02'), cm_fm: U('03'), nurse: U('04'), keeper: U('05'), acc: U('06'), hr_nurse: U('07'), fm_hr: U('08'), pl_pm: U('09'), emp: U('10') };
  const E = U('a1');
  await db.exec(`create role authenticated; create role anon; create role service_role;
    create schema clinic_reception; create schema clinic_people; create schema clinic_prices;
    create table public.admins(id uuid primary key, role text, active boolean default true, has_hr_access boolean default false, has_price_lists_access boolean default false, salary numeric);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and role=p)
          or exists(select 1 from public.admin_extra_roles r join public.admins a on a.id=r.admin_id where a.id=public.my_admin_id() and a.active and r.role=p)$$;
    create function public.money_scope() returns text language sql stable security definer as $$
      select case when public.my_admin_id() is null then 'none'
        when public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant') then 'all'
        when public.has_role('reception') then 'reception' else 'none' end$$;
    create function public.is_controlled_finance() returns boolean language sql stable as $$select false$$;
    create function public.finance_module_allowed(text, text) returns boolean language sql stable as $$select false$$;
    create table public.contracting_entities(id uuid primary key, name text, entity_type text, category text default 'cash');
    create table public.contracting_entity_contracts(id uuid primary key default gen_random_uuid(), entity_id uuid, status text, start_date date, end_date date, created_at timestamptz default now());
    create table public.contracting_entity_activities(entity_id uuid, next_follow_up_date date);
    create table public.fin_rows(entity_id uuid, contract_id uuid, patient_id uuid, patient_name text, patient_code text, invoices_count bigint, documented_revenue numeric, cashback_due numeric, net_after_cashback numeric);
    create table public.contracting_partner_transactions(id uuid primary key default gen_random_uuid(), entity_id uuid, service_name text, eligible boolean default true,
      gross_amount numeric, member_discount_amount numeric, collected_amount numeric, refunded_amount numeric, transaction_date date default current_date, created_at timestamptz default now());
    create table public.contracting_settlements(id uuid primary key default gen_random_uuid(), entity_id uuid, period_start date, period_end date, eligible_revenue numeric,
      referral_count int, completed_count int, incentive_amount numeric, adjustments numeric default 0, status text default 'under_review', created_at timestamptz default now());
    grant select, insert, update, delete on all tables in schema public to authenticated;
    revoke all on public.fin_rows from authenticated;`);
  // the real contracting access helper + overview + categories
  const CE = fs.readFileSync('supabase/contracting_entities.sql', 'utf8');
  const cut = (src, a, b) => src.slice(src.indexOf(a), src.indexOf(';', src.indexOf(b)) + 1);
  await db.exec(cut(CE, 'create or replace function public.can_manage_contracting_entities()', 'grant execute on function public.can_manage_contracting_entities() to authenticated'));
  await db.exec(`create function public.contract_entity_financial_rows(p_entity_id uuid default null)
      returns table(entity_id uuid,contract_id uuid,patient_id uuid,patient_name text,patient_code text,invoices_count bigint,documented_revenue numeric,cashback_due numeric,net_after_cashback numeric)
      language sql stable security definer set search_path=pg_catalog,public as $$
      select * from public.fin_rows f where public.can_manage_contracting_entities() and (p_entity_id is null or f.entity_id = p_entity_id) $$;
    revoke all on function public.contract_entity_financial_rows(uuid) from public, anon, authenticated;
    grant execute on function public.contract_entity_financial_rows(uuid) to authenticated;`);
  await db.exec(cut(CE, 'create or replace function public.contracting_entities_overview()', 'grant execute on function public.contracting_entities_overview() to authenticated'));
  const CAT = fs.readFileSync('supabase/migrations/20261020040832_contracting_entity_categories.sql', 'utf8');
  await db.exec(CAT.slice(CAT.indexOf('create function public.contracting_entities_overview_categories()')));
  // the real SELECT / write policies of the contracting tables
  const HARD = fs.readFileSync('supabase/migrations/20261027202352_contracting_access_hardening.sql', 'utf8');
  const vRead = HARD.match(/v_read text := '([\s\S]*?)';\n/)[1].replace(/''/g, "'");
  for (const t of ['contracting_partner_transactions', 'contracting_settlements']) {
    await db.exec(`alter table public.${t} enable row level security;
      create policy contracting_security_select on public.${t} for select to authenticated using (${vRead});
      create policy contracting_security_insert on public.${t} for insert to authenticated with check (${vRead});
      create policy instinct_ai_block on public.${t} as restrictive for all to authenticated using (true) with check (true);`);
  }
  await db.exec(`create function public.contracting_create_settlement(p_entity uuid, p_month date default null) returns jsonb
      language plpgsql security definer set search_path = pg_catalog, public as $$
      declare r public.contracting_settlements;
      begin
        if not public.can_manage_contracting_entities() then raise exception 'ليس لديك صلاحية إنشاء تسوية'; end if;
        insert into public.contracting_settlements(entity_id, period_start, period_end, eligible_revenue, referral_count, completed_count, incentive_amount)
          values (p_entity, date_trunc('month', coalesce(p_month, current_date)), date_trunc('month', coalesce(p_month, current_date)) + interval '1 month - 1 day', 12000, 9, 4, 600) returning * into r;
        return to_jsonb(r);
      end $$;
    revoke all on function public.contracting_create_settlement(uuid, date) from public, anon;
    grant execute on function public.contracting_create_settlement(uuid, date) to authenticated;`);
  // the real cost helpers + the current inventory wrapper (20261128140000)
  const HC = fs.readFileSync('supabase/migrations/20261128140000_hide_supply_cost.sql', 'utf8');
  await db.exec(cut(HC, 'create or replace function clinic_reception.can_see_cost()', 'grant execute on function clinic_reception.can_see_cost() to authenticated'));
  await db.exec(cut(HC, 'create or replace function clinic_reception.strip_cost(', 'revoke all on function clinic_reception.strip_cost(jsonb, text[]) from public, anon'));
  await db.exec(`create function clinic_reception.inventory_snapshot_full(p_location uuid) returns jsonb language sql stable security definer as $$
      select jsonb_build_object('can_manage', public.has_role('storekeeper') or public.has_role('general_manager'),
        'items', jsonb_build_array(jsonb_build_object('name', 'شاش', 'current_average_cost', 12, 'reference_purchase_price', 10, 'sale_price', 25, 'minimum_quantity', 5, 'stock', 40)),
        'movements', jsonb_build_array(jsonb_build_object('quantity', 3, 'unit_cost', 11, 'total_cost', 33)),
        'supplier_invoices', jsonb_build_array(jsonb_build_object('reference', 'F-1', 'invoice_total', 900, 'supplier_name', 'مورد')),
        'pricing_settings', jsonb_build_object('configured', true, 'markup_percent', 30))$$;`);
  const wrapStart = HC.indexOf('create function public.inventory_workspace_snapshot');
  await db.exec(HC.slice(wrapStart, HC.indexOf('end $$;', wrapStart) + 7) + `
    revoke all on function public.inventory_workspace_snapshot(uuid) from public, anon;
    grant execute on function public.inventory_workspace_snapshot(uuid) to authenticated;`);
  // HR / price-list flags
  await db.exec(`create function clinic_people.manage() returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and (has_hr_access or public.has_role('super_admin') or public.has_role('general_manager')))$$;
    create function clinic_prices.manage() returns boolean language sql stable security definer set search_path=pg_catalog,public as $$
      select public.has_role('super_admin') or public.has_role('general_manager') or exists(select 1 from public.admins where id=public.my_admin_id() and has_price_lists_access)$$;
    grant usage on schema clinic_people, clinic_prices, clinic_reception to authenticated;
    grant execute on function clinic_people.manage(), clinic_prices.manage() to authenticated;
    create function public.hr_workspace(p_month date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
    begin
      if clinic_people.manage() then
        return jsonb_build_object('employees', (select jsonb_agg(jsonb_build_object('id', id, 'role', role, 'salary', salary, 'work_days', 26) order by id) from public.admins), 'employees_count', (select count(*) from public.admins));
      end if;
      return jsonb_build_object('me', (select jsonb_build_object('id', id, 'salary', salary, 'net_pay', salary - 100) from public.admins where id = public.my_admin_id()));
    end $$;
    create function public.hr_payroll_command(p_action text, p_payload jsonb) returns jsonb language sql security definer as $$ select jsonb_build_object('net_total', 50000) $$;
    create function public.price_lists_workspace() returns jsonb language sql stable security definer as $$
      select jsonb_build_object('lists', jsonb_build_array(jsonb_build_object('name', 'قائمة', 'services_count', 3, 'items', jsonb_build_array(jsonb_build_object('service', 'كشف', 'price', 300)))))
      where clinic_prices.manage() $$;
    revoke all on function public.hr_workspace(date), public.hr_payroll_command(text, jsonb), public.price_lists_workspace() from public, anon;
    grant execute on function public.hr_workspace(date), public.hr_payroll_command(text, jsonb), public.price_lists_workspace() to authenticated;`);

  await db.exec(`insert into public.admins(id, role, has_hr_access, has_price_lists_access, salary) values
      ('${P.cm}','contract_manager',false,false,8000),('${P.gm}','general_manager',false,false,20000),('${P.cm_fm}','contract_manager',false,false,9000),
      ('${P.nurse}','nursing',false,false,5000),('${P.keeper}','storekeeper',false,false,6000),('${P.acc}','accountant',false,false,10000),
      ('${P.hr_nurse}','nursing',true,false,5500),('${P.fm_hr}','financial_manager',true,false,15000),('${P.pl_pm}','page_manager',false,true,7000),('${P.emp}','designer',false,false,7500);
    insert into public.admin_extra_roles values ('${P.cm_fm}','financial_manager');
    insert into public.contracting_entities(id, name, entity_type) values ('${E}','نقابة','union');
    insert into public.contracting_entity_contracts(entity_id, status, start_date, end_date) values ('${E}','active','2026-01-01','2026-12-31');
    insert into public.fin_rows values ('${E}', null, gen_random_uuid(), 'مريض أ', 'P-1', 2, 3000, 300, 2700), ('${E}', null, gen_random_uuid(), 'مريض ب', 'P-2', 1, 1000, 100, 900);
    insert into public.contracting_partner_transactions(entity_id, service_name, gross_amount, member_discount_amount, collected_amount, refunded_amount) values ('${E}','كشف',500,50,450,0),('${E}','أشعة',800,80,720,20);
    insert into public.contracting_settlements(entity_id, period_start, period_end, eligible_revenue, referral_count, completed_count, incentive_amount) values ('${E}','2026-10-01','2026-10-31',1150,4,2,57.5);`);

  const as = async (who, sql) => { await db.exec(`reset role; select set_config('test.admin','${who}',false); set role authenticated;`); try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); } };
  const j = (x) => JSON.parse(JSON.stringify(x));
  const keysDeep = (v, out = new Set()) => { if (Array.isArray(v)) v.forEach((x) => keysDeep(x, out)); else if (v && typeof v === 'object') for (const [k, x] of Object.entries(v)) { out.add(k); keysDeep(x, out); } return out; };

  // before
  assert.equal(Number((await as(P.cm, 'select documented_revenue from public.contracting_entities_overview_categories()'))[0].documented_revenue), 4000, 'before: contract manager reads revenue');
  assert.equal((await as(P.cm, 'select count(*)::int n from public.contracting_partner_transactions'))[0].n, 2, 'before: contract manager reads collections');
  assert.ok(keysDeep((await as(P.keeper, 'select public.inventory_workspace_snapshot(null) s'))[0].s).has('current_average_cost'), 'before: storekeeper (can_manage) receives cost');
  const overviewBefore = j(await as(P.gm, 'select * from public.contracting_entities_overview_categories()'));
  const finBeforeGM = j(await as(P.gm, `select * from public.contract_entity_financial_rows('${E}') order by patient_code`));
  const invBeforeAcc = j((await as(P.acc, 'select public.inventory_workspace_snapshot(null) s'))[0].s);

  const M = fs.readFileSync('supabase/migrations/20261205230000_money_scope_contracts_flags.sql', 'utf8');
  const R = fs.readFileSync('supabase/rollbacks/20261205230000_money_scope_contracts_flags.rollback.sql', 'utf8');
  const LIVE = fs.readFileSync('tests/money-scope-contracts-flags-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  const check = async () => {
    // 1) contracts
    const ov = j(await as(P.cm, 'select * from public.contracting_entities_overview_categories()'));
    assert.equal(ov.length, 1); assert.equal(ov[0].documented_revenue, null); assert.equal(ov[0].cashback_due, null);
    assert.equal(Number(ov[0].patients_count), 2, 'counts stay'); assert.equal(ov[0].entity_name, 'نقابة'); assert.equal(ov[0].category, 'cash');
    const fin = j(await as(P.cm, `select * from public.contract_entity_financial_rows('${E}') order by patient_code`));
    assert.deepEqual(fin.map((r) => [r.patient_name, Number(r.invoices_count), r.documented_revenue, r.cashback_due, r.net_after_cashback]), [['مريض أ', 2, null, null, null], ['مريض ب', 1, null, null, null]]);
    assert.deepEqual(j(await as(P.gm, 'select * from public.contracting_entities_overview_categories()')), overviewBefore, 'GM: identical');
    assert.deepEqual(j(await as(P.gm, `select * from public.contract_entity_financial_rows('${E}') order by patient_code`)), finBeforeGM, 'GM: identical');
    assert.equal(Number((await as(P.cm_fm, 'select documented_revenue from public.contracting_entities_overview()'))[0].documented_revenue), 4000, 'extra finance role keeps revenue');
    // 2) partner collections / settlements
    assert.equal((await as(P.cm, 'select count(*)::int n from public.contracting_partner_transactions'))[0].n, 0, 'no direct collection row for the contract manager');
    assert.equal((await as(P.cm, 'select count(*)::int n from public.contracting_settlements'))[0].n, 0);
    assert.equal((await as(P.gm, 'select count(*)::int n from public.contracting_partner_transactions'))[0].n, 2, 'GM reads directly');
    const tx = j((await as(P.cm, `select public.contracting_hub_rows('transactions', '${E}') r`))[0].r);
    assert.equal(tx.money_hidden, true); assert.equal(tx.rows.length, 2);
    assert.deepEqual(tx.rows.map((r) => [r.service_name, r.eligible]).sort(), [['أشعة', true], ['كشف', true]]);
    for (const r of tx.rows) for (const k of ['gross_amount', 'member_discount_amount', 'collected_amount', 'refunded_amount']) assert.ok(!(k in r), 'no ' + k);
    const st = j((await as(P.cm, `select public.contracting_hub_rows('settlements', '${E}') r`))[0].r);
    assert.equal(st.rows.length, 1); assert.equal(st.rows[0].referral_count, 4); assert.equal(st.rows[0].status, 'under_review');
    for (const k of ['eligible_revenue', 'incentive_amount', 'adjustments']) assert.ok(!(k in st.rows[0]), 'no ' + k);
    const txGM = j((await as(P.gm, `select public.contracting_hub_rows('transactions', '${E}') r`))[0].r);
    assert.equal(txGM.money_hidden, false); assert.equal(txGM.rows.reduce((n, r) => n + Number(r.collected_amount), 0), 1170);
    await assert.rejects(() => as(P.nurse, `select public.contracting_hub_rows('transactions', '${E}')`), /ليس لديك صلاحية/);
    await assert.rejects(() => as(P.cm, `select public.contracting_hub_rows('x', '${E}')`), /مصدر غير معروف/);
    // 3) settlement creation
    const made = j((await as(P.cm, `select public.contracting_create_settlement('${E}', '2026-11-01') r`))[0].r);
    assert.equal(made.money_hidden, true); assert.equal(made.referral_count, 9); assert.ok(made.id);
    for (const k of ['eligible_revenue', 'incentive_amount', 'adjustments']) assert.ok(!(k in made), 'not echoed: ' + k);
    const madeGM = j((await as(P.gm, `select public.contracting_create_settlement('${E}', '2026-09-01') r`))[0].r);
    assert.equal(Number(madeGM.incentive_amount), 600); assert.ok(!('money_hidden' in madeGM));
    await db.exec(`delete from public.contracting_settlements where period_start in ('2026-11-01', '2026-09-01')`);
    // 4) inventory
    const kp = j((await as(P.keeper, 'select public.inventory_workspace_snapshot(null) s'))[0].s);
    const kk = keysDeep(kp);
    for (const k of ['current_average_cost', 'unit_cost', 'total_cost', 'invoice_total']) assert.ok(!kk.has(k), 'storekeeper: no ' + k);
    assert.equal(kp.can_see_cost, false); assert.equal(kp.can_manage, true); assert.equal(kp.items[0].sale_price, 25, 'list price stays'); assert.equal(kp.items[0].stock, 40);
    assert.equal(kp.items[0].reference_purchase_price, 10, 'item-card input kept for the store manager (saved back by the form)'); assert.equal(kp.pricing_settings.markup_percent, 30, 'percentage');
    const ns = j((await as(P.nurse, 'select public.inventory_workspace_snapshot(null) s'))[0].s);
    assert.ok(!keysDeep(ns).has('reference_purchase_price') && !keysDeep(ns).has('current_average_cost'), 'nurse (not a store manager): no purchase price, as before');
    assert.equal(kp.supplier_invoices[0].reference, 'F-1', 'the invoice list stays (no total)'); assert.equal(kp.pricing_settings.configured, true);
    const ac = j((await as(P.acc, 'select public.inventory_workspace_snapshot(null) s'))[0].s);
    assert.equal(ac.can_see_cost, true); assert.deepEqual(Object.assign({}, ac, { money_hidden: undefined, can_see_cost: undefined }), Object.assign({}, invBeforeAcc, { money_hidden: undefined, can_see_cost: undefined }), 'accountant: identical');
    // 5) HR / price-list flags
    const hn = j((await as(P.hr_nurse, 'select public.hr_workspace() r'))[0].r);
    assert.equal(hn.money_hidden, true); assert.equal(hn.employees_count, 10); assert.equal(hn.employees[0].work_days, 26);
    assert.ok(hn.employees.every((e) => !('salary' in e)), 'flag holder (nursing): no salary');
    const fh = j((await as(P.fm_hr, 'select public.hr_workspace() r'))[0].r);
    assert.ok(!('money_hidden' in fh) && fh.employees.every((e) => 'salary' in e), 'FM flag holder: salaries');
    const me = j((await as(P.emp, 'select public.hr_workspace() r'))[0].r);
    assert.equal(Number(me.me.salary), 7500, 'own data untouched'); assert.equal(Number(me.me.net_pay), 7400);
    assert.equal(Number(j((await as(P.hr_nurse, `select public.hr_payroll_command('x', '{}') r`))[0].r).net_total), 50000, 'commands not wrapped');
    const pl = j((await as(P.pl_pm, 'select public.price_lists_workspace() r'))[0].r);
    assert.equal(pl.money_hidden, true); assert.equal(pl.lists[0].services_count, 3); assert.ok(!('price' in pl.lists[0].items[0]));
    assert.equal(j((await as(P.gm, 'select public.price_lists_workspace() r'))[0].r).lists[0].items[0].price, 300);
    // 6) grants
    const ex = async (fn) => (await db.query(`select has_function_privilege('authenticated', '${fn}', 'execute') a, has_function_privilege('anon', '${fn}', 'execute') b`)).rows[0];
    for (const fn of ['public.contract_entity_financial_rows(uuid)', 'public.contracting_entities_overview()', 'public.contracting_create_settlement(uuid,date)', 'public.contracting_hub_rows(text,uuid)', 'public.hr_workspace(date)', 'public.price_lists_workspace()'])
      assert.deepEqual(await ex(fn), { a: true, b: false }, fn);
    for (const fn of ['public.contract_entity_financial_rows_before_money_scope(uuid)', 'public.contracting_entities_overview_before_money_scope()', 'public.contracting_create_settlement_before_money_scope(uuid,date)', 'public.hr_workspace_before_money_scope(date)'])
      assert.equal((await ex(fn)).a, false, fn + ' not callable');
    // writes still allowed for the contract manager (insert policy untouched)
    await as(P.cm, `insert into public.contracting_partner_transactions(entity_id, service_name, collected_amount) values ('${E}', 'تحليل', 100)`);
    await db.exec(`delete from public.contracting_partner_transactions where service_name = 'تحليل'`);
  };
  await check();

  // rollback → before, then the migration applies again
  await db.exec(R);
  assert.equal(Number((await as(P.cm, 'select documented_revenue from public.contracting_entities_overview_categories()'))[0].documented_revenue), 4000, 'rollback: revenue back');
  assert.equal((await as(P.cm, 'select count(*)::int n from public.contracting_partner_transactions'))[0].n, 2, 'rollback: policy back');
  assert.ok(keysDeep((await as(P.keeper, 'select public.inventory_workspace_snapshot(null) s'))[0].s).has('current_average_cost'), 'rollback: inventory wrapper back');
  assert.equal(Number(j((await as(P.hr_nurse, 'select public.hr_workspace() r'))[0].r).employees[0].salary), 8000, 'rollback: HR back');
  const left = (await db.query(`select count(*)::int n from pg_proc where proname like '%_before_money_scope' or proname in ('contracting_hub_rows', 'money_strip_keys')`)).rows[0].n;
  assert.equal(left, 0, 'rollback: nothing left');
  assert.deepEqual(await (async () => (await db.query(`select has_function_privilege('authenticated', 'public.contracting_entities_overview()', 'execute') a`)).rows[0])(), { a: true });
  await db.exec(M); await check();
  console.log('money-scope-contracts-flags-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
