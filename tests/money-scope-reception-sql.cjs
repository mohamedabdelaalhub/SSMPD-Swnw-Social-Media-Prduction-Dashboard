// ci:fast
// «فصل الأرقام المالية» PR2 (20261205210000, PGlite): the REAL migration + rollback over stand-ins of the seven reception RPCs that
// return the same shapes as live (amounts, dues, credits, nested order snapshot, payments, shifts, packages …).
//   customer service: snapshot without any amount, with has_due / has_credit / unpaid / billable_priced flags, list prices kept
//     (services / orders / templates / items, nested orders.snapshot.price), percentages kept, money_hidden = true;
//   nursing: the same but without list prices either;
//   reception / GM / accountant / an extra finance role: byte-identical payload (+ money_hidden = false);
//   doctor payout refused for customer service / nursing, passes for reception; invoice print / legacy packages / cancel quote /
//   visit supplies stripped for 'none'; multi-payments empty for 'none'; grants copied, old bodies closed; rollback.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create role anon; create role service_role; create schema clinic_reception; create schema clinic_finance;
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
    create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date) returns jsonb
      language sql security definer as $$select '{
        "patients":[{"id":"p1","name":"منى","due":350,"credit":0},{"id":"p2","name":"سارة","due":0,"credit":120}],
        "services":[{"id":"s1","name":"كشف","price":400,"cost":90,"doctor_fee":200}],
        "orders":[{"id":"o1","visit_id":"v1","price":400,"quantity":1,"discount":10,"net_revenue":160,"doctor_fee":200,"status":"ordered","snapshot":{"name":"كشف","price":400,"cost":90}}],
        "invoices":[{"id":"i1","visit_id":"v1","order_id":"o1","amount":360,"due":350,"credit_amount":0,"payer_amount":0,"status":"open"},{"id":"i2","amount":100,"due":0,"status":"paid"}],
        "payments":[{"id":"y1","amount":10,"method":"cash","cashier_id":"c9"}],
        "packages":[{"id":"k1","name":"باكج ليزر","contract_price":3000,"paid":1000,"due":2000,"funded":1000,"status":"active","installments":[{"due_on":"2026-12-10","amount":500,"invoice_id":"i1"}]}],
        "templates":[{"id":"t1","name":"6 جلسات","price":2500}],
        "items":[{"id":"m1","name":"شاش","sale_price":15},{"id":"m2","name":"قطن","sale_price":0}],
        "shifts":[{"id":"sh1","status":"closed","expected":5000,"difference":-20,"counted":4980}],
        "appointments":[{"id":"a1","discount_percent":10,"status":"arrived"}],
        "settings":{"follow_up_fee":100,"shift_expense_allowance":500,"name":"live"},
        "total_due":350}'::jsonb$$;
    create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb language sql security definer as $$select '{"doctors":[{"name":"د. سامي","payable":900}]}'::jsonb$$;
    create function public.clinic_reception_invoice_print(p_workspace uuid, p_visit uuid) returns jsonb language sql security definer as $$select '{"invoice_no":"INV-1","lines":[{"name":"كشف","price":400,"net":360}],"total":360,"paid":10}'::jsonb$$;
    create function public.clinic_reception_multi_payments(p jsonb default '{}') returns jsonb language sql stable security definer as $$select '{"receipts":3,"multi":1,"multi_visits":2,"rows":[{"amount":500}]}'::jsonb$$;
    create function public.clinic_reception_legacy_packages(p_workspace uuid, p_patient uuid default null) returns jsonb language sql stable security definer as $$select '{"can_review":false,"pending":[{"name":"قديم","total":1500,"lines":[{"service":"ليزر","value":300}]}],"sessions":[{"package":"قديم","value":300,"left":2}]}'::jsonb$$;
    create function public.clinic_reception_package_cancel_quote(p_workspace uuid, p_package uuid) returns jsonb language sql stable security definer as $$select '{"package_id":"k1","method":"prorata","prorata_refund":800,"refundable":800,"shortfall":0}'::jsonb$$;
    create function public.clinic_reception_visit_supplies(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language sql security definer as $$select '{"lines":[{"item":"شاش","quantity":2,"billed":true,"amount":30}],"items":[{"id":"m1","name":"شاش","sale_price":15}]}'::jsonb$$;
    revoke execute on all functions in schema public from public;  -- live: every one of these is revoked from public / anon
    grant execute on all functions in schema public to authenticated;
    grant execute on function public.clinic_reception_snapshot(uuid,date,date) to service_role;`);
  const U = (n) => '00000000-0000-0000-0000-0000000000' + n;
  const P = { cs: U('01'), nurse: U('02'), rec: U('03'), gm: U('04'), acc: U('05'), nurse_fm: U('06'), sono: U('07') };
  await db.exec(`insert into public.admins values ('${P.cs}','customer_service',true),('${P.nurse}','nursing',true),('${P.rec}','reception',true),
    ('${P.gm}','general_manager',true),('${P.acc}','accountant',true),('${P.nurse_fm}','nursing',true),('${P.sono}','sono_doctor',true);
    insert into public.admin_extra_roles values ('${P.nurse_fm}','financial_manager');`);
  const W = "'00000000-0000-0000-0000-00000000aaaa'";
  const as = async (who, sql) => { await db.exec(`reset role; select set_config('test.admin','${who}',false); set role authenticated;`); try { return (await db.query(sql)).rows; } finally { await db.exec('reset role'); } };
  const snap = async (who) => (await as(who, `select public.clinic_reception_snapshot(${W}) s`))[0].s;
  const base = await snap(P.rec);

  const M = fs.readFileSync('supabase/migrations/20261205210000_money_scope_reception.sql', 'utf8');
  const LIVE = fs.readFileSync('tests/money-scope-reception-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  assert.match(LIVE, /\nrollback;\s*$/, 'live dry-run ends in rollback');
  await db.exec(M);
  await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');

  // money roles + reception: identical payload
  for (const k of ['rec', 'gm', 'acc', 'nurse_fm']) {
    const s = await snap(P[k]);
    assert.equal(s.money_hidden, false, k);
    const t = { ...s }; delete t.money_hidden;
    assert.deepEqual(t, base, k + ': payload unchanged');
  }
  // the leak check: no money key left anywhere for 'none'
  const moneyLeft = (j, keep, path = '') => {
    const out = [];
    const walk = (v, p, last) => {
      if (Array.isArray(v)) v.forEach((x, i) => walk(x, p + '[' + i + ']', last));
      else if (v && typeof v === 'object') Object.entries(v).forEach(([k, x]) => walk(x, p + '.' + k, k));
      else if (typeof v === 'number' && !['quantity', 'discount', 'discount_percent', 'left'].includes(last) && !(keep || []).includes(last)) out.push(p);
    };
    walk(j, path, ''); return out;
  };
  // customer service
  const cs = await snap(P.cs);
  assert.equal(cs.money_hidden, true);
  assert.deepEqual(moneyLeft(cs, ['price', 'sale_price']), [], 'CS: no amount left except list prices');
  assert.deepEqual(cs.patients.map((p) => [p.has_due, p.has_credit, 'due' in p, 'credit' in p]), [[true, false, false, false], [false, true, false, false]], 'patients flags');
  assert.deepEqual(cs.invoices.map((i) => [i.unpaid, 'amount' in i, 'due' in i, i.status]), [[true, false, false, 'open'], [false, false, false, 'paid']], 'invoices flags');
  assert.equal(cs.packages[0].has_due, true); assert.ok(!('contract_price' in cs.packages[0]) && !('paid' in cs.packages[0]) && !('funded' in cs.packages[0]));
  assert.deepEqual(cs.packages[0].installments, [{ due_on: '2026-12-10', invoice_id: 'i1' }], 'nested installment amount gone, date + link kept');
  assert.equal(cs.services[0].price, 400, 'CS keeps the service list price'); assert.ok(!('cost' in cs.services[0]) && !('doctor_fee' in cs.services[0]));
  assert.equal(cs.orders[0].price, 400); assert.equal(cs.orders[0].discount, 10, 'discount percent kept'); assert.ok(!('net_revenue' in cs.orders[0]) && !('doctor_fee' in cs.orders[0]));
  assert.deepEqual(cs.orders[0].snapshot, { name: 'كشف', price: 400 }, 'nested snapshot: list price kept, cost gone');
  assert.equal(cs.templates[0].price, 2500); assert.equal(cs.items[0].sale_price, 15); assert.equal(cs.items[0].billable_priced, true); assert.equal(cs.items[1].billable_priced, false);
  assert.deepEqual(cs.payments, [{ id: 'y1', method: 'cash', cashier_id: 'c9' }], 'payments without amount');
  assert.deepEqual(cs.shifts, [{ id: 'sh1', status: 'closed' }], 'shifts without expected / difference / counted');
  assert.equal(cs.appointments[0].discount_percent, 10);
  assert.deepEqual(cs.settings, { name: 'live' }, 'settings fees / allowances gone');
  assert.ok(!('total_due' in cs), 'top-level money scalar gone');
  // nursing / sono doctor: not even list prices
  for (const k of ['nurse', 'sono']) {
    const n = await snap(P[k]);
    assert.deepEqual(moneyLeft(n), [], k + ': no number that is money');
    assert.ok(!('price' in n.services[0]) && !('price' in n.orders[0]) && !('sale_price' in n.items[0]) && !('price' in n.templates[0]), k + ': no list prices');
    assert.equal(n.items[0].billable_priced, true, k + ': billable flag kept for «تنفيذ الكل»');
  }

  // doctor payout
  for (const k of ['cs', 'nurse', 'sono']) await assert.rejects(() => as(P[k], `select public.clinic_reception_doctor_payout('board','{}')`), /متاح للاستقبال والحسابات بس/, k);
  for (const k of ['rec', 'gm', 'nurse_fm']) assert.equal((await as(P[k], `select public.clinic_reception_doctor_payout('board','{}') r`))[0].r.doctors[0].payable, 900, k);
  // invoice print / legacy / cancel quote / visit supplies
  const one = async (who, sql) => (await as(who, `select ${sql} r`))[0].r;
  assert.deepEqual(await one(P.cs, `public.clinic_reception_invoice_print(${W}, ${W})`), { invoice_no: 'INV-1', lines: [{ name: 'كشف' }], money_hidden: true });
  assert.equal((await one(P.rec, `public.clinic_reception_invoice_print(${W}, ${W})`)).total, 360);
  assert.deepEqual(await one(P.cs, `public.clinic_reception_legacy_packages(${W}, null)`), { can_review: false, pending: [{ name: 'قديم', lines: [{ service: 'ليزر' }] }], sessions: [{ package: 'قديم', left: 2 }] });
  assert.equal((await one(P.rec, `public.clinic_reception_legacy_packages(${W}, null)`)).pending[0].total, 1500);
  assert.deepEqual(await one(P.nurse, `public.clinic_reception_package_cancel_quote(${W}, ${W})`), { package_id: 'k1', method: 'prorata' });
  assert.equal((await one(P.acc, `public.clinic_reception_package_cancel_quote(${W}, ${W})`)).refundable, 800);
  assert.deepEqual(await one(P.nurse, `public.clinic_reception_visit_supplies(${W}, 'list', '{}')`), { lines: [{ item: 'شاش', quantity: 2, billed: true }], items: [{ id: 'm1', name: 'شاش' }] });
  assert.equal((await one(P.rec, `public.clinic_reception_visit_supplies(${W}, 'list', '{}')`)).lines[0].amount, 30);
  assert.deepEqual(await one(P.cs, `public.clinic_reception_multi_payments('{}')`), { receipts: 0, multi: 0, multi_visits: 0, rows: [], money_hidden: true });
  assert.equal((await one(P.rec, `public.clinic_reception_multi_payments('{}')`)).receipts, 3);
  // grants: new public functions as before, kept bodies closed
  const priv = async (fn, role) => (await db.query(`select has_function_privilege('${role}', '${fn}', 'EXECUTE') p`)).rows[0].p;
  assert.equal(await priv('public.clinic_reception_snapshot(uuid,date,date)', 'service_role'), true, 'service_role grant copied');
  assert.equal(await priv('public.clinic_reception_snapshot(uuid,date,date)', 'anon'), false);
  for (const f of ['clinic_reception.snapshot_before_money_scope(uuid,date,date)', 'clinic_finance.doctor_payout_before_money_scope(text,jsonb,uuid)', 'clinic_reception.multi_payments_before_money_scope(jsonb)'])
    assert.equal(await priv(f, 'authenticated'), false, f + ' closed');

  // rollback
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205210000_money_scope_reception.rollback.sql', 'utf8'));
  assert.deepEqual(await snap(P.cs), base, 'rollback: CS gets the old payload');
  assert.equal((await as(P.cs, `select public.clinic_reception_doctor_payout('board','{}') r`))[0].r.doctors[0].payable, 900, 'rollback: payout back');
  assert.equal(await priv('public.clinic_reception_snapshot(uuid,date,date)', 'service_role'), true, 'rollback keeps the grants');
  assert.equal((await db.query(`select to_regprocedure('clinic_reception.money_strip(jsonb,text[],int)') p`)).rows[0].p, null);
  console.log('PASS money scope reception (PGlite, real migration/rollback): CS snapshot without amounts (flags + list prices kept), nursing/sono without list prices, reception/GM/accountant/extra-finance unchanged; payout refused for none; print/legacy/cancel/supplies stripped; multi-payments empty; grants copied; rollback.');
})().catch((e) => { console.error(e); process.exit(1); });
