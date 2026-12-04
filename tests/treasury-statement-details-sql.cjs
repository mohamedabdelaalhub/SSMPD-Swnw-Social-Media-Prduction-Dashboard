// ci:fast
// كشف الخزينة — تفاصيل الحركة (20261201230000, PGlite): the REAL migration + rollback over a stand-in of the previous statement
// (same name, arguments and answer shape) and the real reception tables it reads (journal / payments / allocations / invoices / orders /
// providers / services / patients / shifts).
//   finance role: a cash collection row gets payment_method cash, patient, doctors and services of its invoice («، » between two);
//     an expense row gets nothing; the treasury statement gets «noncash» (instapay / pos / wallet of that register's shifts in the period,
//     with names and a total per method), never added to the cash balance; another register's or the trial workspace's are not there;
//   a reviewer without a finance role: the previous answer exactly (no patient name, no noncash);
//   grants copied, the kept body closed; rollback restores; the migration applies again.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  const U = (n) => '00000000-0000-0000-0000-' + Buffer.from(n).toString('hex').padStart(12, '0');
  await db.exec(`create role authenticated; create role anon; create role service_role;
    create schema clinic_finance; create schema clinic_reception;
    create table public.admins(id uuid primary key, role text, active boolean default true);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
    create function public.has_role(p text) returns boolean language sql stable security definer as $$
      select exists(select 1 from public.admins where id=public.my_admin_id() and active and role=p)
          or exists(select 1 from public.admin_extra_roles r join public.admins a on a.id=r.admin_id where a.id=public.my_admin_id() and a.active and r.role=p)$$;
    create function public.money_scope() returns text language sql stable security definer as $$
      select case when public.my_admin_id() is null then 'none'
        when public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant') then 'all'
        when public.has_role('reception') then 'reception' else 'none' end$$;
    create function clinic_finance.require_access(p text) returns void language plpgsql as $$begin if not (public.money_scope()='all' or public.has_role('auditor')) then raise exception 'ليس لديك صلاحية' using errcode='42501'; end if; end$$;
    create table clinic_finance.registers(id uuid primary key, name text);
    create table clinic_finance.shifts(id uuid primary key, register_id uuid);
    create table clinic_finance.entries(id uuid primary key, source text, source_id uuid, business_date date, event_no serial, shift_id uuid, description text);
    create table clinic_finance.lines(entry_id uuid, account text, debit numeric default 0, credit numeric default 0);
    create table clinic_reception.workspaces(id uuid primary key, mode text);
    create table clinic_reception.patients(id uuid primary key, workspace_id uuid, name text);
    create table clinic_reception.providers(id uuid primary key, name text);
    create table clinic_reception.services(id uuid primary key, name text);
    create table clinic_reception.orders(id uuid primary key, visit_id uuid, service_id uuid, provider_id uuid, status text default 'ordered');
    create table clinic_reception.invoices(id uuid primary key, patient_id uuid, visit_id uuid, order_id uuid);
    create table clinic_reception.shifts(id uuid primary key, finance_shift_id uuid);
    create table clinic_reception.payments(id uuid primary key, workspace_id uuid, patient_id uuid, method text, shift_id uuid, amount numeric, reference text, created_at timestamptz);
    create table clinic_reception.allocations(id uuid primary key, invoice_id uuid, payment_id uuid);
    create table clinic_reception.journal(id uuid primary key, source text, source_id uuid, dimensions jsonb default '{}');
    -- stand-in of the previous statement: same signature, rows of the register's cash account
    create function public.clinic_finance_account_statement(p_code text,p_from date,p_to date,p_children boolean default true,p_register uuid default null,p_offset integer default 0,p_limit integer default 200,p_asof bigint default null)
    returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $$
    begin perform clinic_finance.require_access('review');
      return jsonb_build_object('code','1111','name','خزينة','from',p_from,'to',p_to,'opening',100,'count',(select count(*) from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where l.account='1111'),
        'rows',coalesce((select jsonb_agg(jsonb_build_object('entry_id',e.id,'source',e.source,'serial',e.event_no,'debit',l.debit,'credit',l.credit,'description',e.description) order by e.event_no)
          from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where l.account='1111'),'[]'));
    end $$;
    revoke all on function public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint) from public, anon;
    grant execute on function public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint) to authenticated;
    grant usage on schema clinic_finance, clinic_reception to authenticated;`);
  const A = { fm: U('01'), auditor: U('02'), acc_x: U('03') };
  const W = U('w1'), WT = U('w2'), REG = U('r1'), REG2 = U('r2'), FS = U('f1'), FS2 = U('f2'), RS = U('s1'), RS2 = U('s2'), RST = U('s3');
  await db.exec(`insert into public.admins values ('${A.fm}','financial_manager',true),('${A.auditor}','auditor',true),('${A.acc_x}','page_manager',true);
    insert into public.admin_extra_roles values ('${A.acc_x}','accountant');
    insert into clinic_reception.workspaces values ('${W}','live'),('${WT}','trial');
    insert into clinic_finance.registers values ('${REG}','خزينة مازن'),('${REG2}','الرئيسية'); insert into clinic_finance.shifts values ('${FS}','${REG}'),('${FS2}','${REG2}');
    insert into clinic_reception.shifts values ('${RS}','${FS}'),('${RS2}','${FS2}'),('${RST}','${FS}');
    insert into clinic_reception.patients values ('${U('p1')}','${W}','مريض تجريبي 1'),('${U('p2')}','${W}','مريض تجريبي 2'),('${U('p3')}','${WT}','مريض تجريبي (تجربة)');
    insert into clinic_reception.providers values ('${U('d1')}','د. أ'),('${U('d2')}','د. ب');
    insert into clinic_reception.services values ('${U('v1')}','كشف'),('${U('v2')}','سونار');
    insert into clinic_reception.orders values ('${U('o1')}','${U('a1')}','${U('v1')}','${U('d1')}','completed'),('${U('o2')}','${U('a2')}','${U('v1')}','${U('d1')}','completed'),
      ('${U('o3')}','${U('a2')}','${U('v2')}','${U('d2')}','ordered'),('${U('o4')}','${U('a2')}','${U('v2')}','${U('d1')}','cancelled');
    insert into clinic_reception.invoices values ('${U('i1')}','${U('p1')}','${U('a1')}','${U('o1')}'),('${U('i2')}','${U('p2')}','${U('a2')}',null);
    -- cash collection (invoice i1), cash collection (invoice i2 with two orders), an expense, non-cash collections
    insert into clinic_reception.payments values
      ('${U('y1')}','${W}','${U('p1')}','cash','${RS}',350,'RC-1','2026-11-30 09:00+02'),
      ('${U('y2')}','${W}','${U('p2')}','cash','${RS}',820,'RC-2','2026-11-30 10:00+02'),
      ('${U('y3')}','${W}','${U('p1')}','instapay','${RS}',450,'IPN-1','2026-11-30 11:00+02'),
      ('${U('y4')}','${W}','${U('p2')}','pos','${RS}',600,'POS-1','2026-11-30 12:00+02'),
      ('${U('y5')}','${W}','${U('p1')}','instapay','${RS2}',999,'IPN-OTHER-REGISTER','2026-11-30 12:00+02'),
      ('${U('y6')}','${WT}','${U('p3')}','wallet','${RST}',77,'TRIAL','2026-11-30 12:00+02'),
      ('${U('y7')}','${W}','${U('p2')}','wallet','${RS}',50,'VF-OUT-OF-PERIOD','2026-12-05 12:00+02');
    insert into clinic_reception.allocations values ('${U('l1')}','${U('i1')}','${U('y1')}'),('${U('l2')}','${U('i2')}','${U('y2')}'),('${U('l3')}','${U('i1')}','${U('y3')}'),('${U('l4')}','${U('i2')}','${U('y4')}');
    insert into clinic_reception.journal values ('${U('j1')}','invoice_payment','${U('y1')}','{"invoice_id":"${U('i1')}"}'),('${U('j2')}','invoice_payment','${U('y2')}','{"invoice_id":"${U('i2')}"}');
    insert into clinic_finance.entries(id,source,source_id,business_date,shift_id,description) values
      ('${U('e1')}','reception_invoice_payment','${U('j1')}','2026-11-30','${FS}','تحصيل فاتورة'),
      ('${U('e2')}','reception_invoice_payment','${U('j2')}','2026-11-30','${FS}','تحصيل فاتورة'),
      ('${U('e3')}','shift_expense','${U('x1')}','2026-11-30','${FS}','أدوات نظافة');
    insert into clinic_finance.lines values ('${U('e1')}','1111',350,0),('${U('e2')}','1111',820,0),('${U('e3')}','1111',0,145);`);
  const as = async (who, sql) => { await db.exec(`reset role; select set_config('test.admin','${who}',false); set role authenticated;`); try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); } };
  const st = async (who) => (await as(who, `select public.clinic_finance_account_statement(null,'2026-11-30','2026-11-30',true,'${REG}',0,200,null) r`))[0].r;
  const before = { fm: await st(A.fm), auditor: await st(A.auditor) };
  const M = fs.readFileSync('supabase/migrations/20261201230000_treasury_statement_details.sql', 'utf8');
  const R = fs.readFileSync('supabase/rollbacks/20261201230000_treasury_statement_details.rollback.sql', 'utf8');
  const LIVE = fs.readFileSync('tests/treasury-statement-details-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const check = async () => {
    for (const who of [A.fm, A.acc_x]) {
      const r = await st(who), rows = r.rows;
      assert.deepEqual(rows.map((x) => [x.payment_method, x.patient_name, x.doctor_names, x.service_names]), [
        ['cash', 'مريض تجريبي 1', 'د. أ', 'كشف'], ['cash', 'مريض تجريبي 2', 'د. أ، د. ب', 'سونار، كشف'], [undefined, undefined, undefined, undefined]], 'rows enriched');
      assert.deepEqual(rows.map((x) => [x.debit, x.credit]), before.fm.rows.map((x) => [x.debit, x.credit]), 'amounts unchanged');
      assert.equal(r.opening, before.fm.opening); assert.equal(r.count, before.fm.count);
      const nc = r.noncash;
      assert.deepEqual(nc.rows.map((x) => [x.payment_method, x.patient_name, x.doctor_names, x.service_names, Number(x.amount), x.reference]), [
        ['instapay', 'مريض تجريبي 1', 'د. أ', 'كشف', 450, 'IPN-1'], ['pos', 'مريض تجريبي 2', 'د. أ، د. ب', 'سونار، كشف', 600, 'POS-1']], 'non-cash of this register in the period only');
      assert.deepEqual(Object.fromEntries(Object.entries(nc.totals).map(([k, v]) => [k, Number(v)])), { instapay: 450, pos: 600 }); assert.equal(Number(nc.total), 1050); assert.equal(nc.count, 2);
    }
    assert.deepEqual(await st(A.auditor), before.auditor, 'a reviewer without a finance role: previous answer exactly');
    assert.ok(!JSON.stringify(await st(A.auditor)).includes('مريض'), 'no patient name for a non-finance reviewer');
    const gl = (await as(A.fm, `select public.clinic_finance_account_statement('1111','2026-11-30','2026-11-30',true,null,0,200,null) r`))[0].r;
    assert.ok(!('noncash' in gl) && gl.rows[0].patient_name === 'مريض تجريبي 1', 'general ledger: rows enriched, no noncash');
    await assert.rejects(() => as(U('zz'), `select public.clinic_finance_account_statement(null,'2026-11-30','2026-11-30',true,'${REG}',0,200,null)`), /ليس لديك صلاحية/);
    const ex = async (fn) => (await db.query(`select has_function_privilege('authenticated', '${fn}', 'execute') a`)).rows[0].a;
    assert.equal(await ex('public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)'), true);
    for (const fn of ['clinic_finance.account_statement_before_details(text,date,date,boolean,uuid,integer,integer,bigint)', 'clinic_finance.statement_entry_details(uuid)', 'clinic_finance.statement_invoice_people(uuid)'])
      assert.equal(await ex(fn), false, fn + ' closed');
  };
  await check();
  await db.exec(R);
  assert.deepEqual(await st(A.fm), before.fm, 'rollback: previous answer'); assert.equal(await (async () => (await db.query(`select to_regprocedure('clinic_finance.statement_entry_details(uuid)') p`)).rows[0].p)(), null);
  assert.equal((await db.query(`select has_function_privilege('authenticated', 'public.clinic_finance_account_statement(text,date,date,boolean,uuid,integer,integer,bigint)', 'execute') a`)).rows[0].a, true, 'rollback: grant back');
  await db.exec(M); await check();
  console.log('treasury-statement-details-sql: ok');
})().catch((e) => { console.error(e); process.exit(1); });
