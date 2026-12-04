// ci:fast
// «فصل الأرقام المالية» PR2b (20261205220500, PGlite): the REAL PR2 + PR2b migrations + PR2b rollback over stand-ins of the live RPCs.
//   reception: «حركات اليوم» without doctor_fee per service and without platform_share (shares_hidden), own payouts kept; the doctors
//     BOARD without payable / held / paid today / pending gross (state kept), the DETAIL of a doctor unchanged; snapshot orders
//     without net_revenue; customer service still refused the payout (PR2).
//   GM / accountant / an extra finance role: byte-identical answers. Rollback: back to PR2.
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
    create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb language sql security definer as $$select case when p_action='board' then '{"doctors":[{"name":"د. سامي","state":"ready","linked":true,"payable":900,"held":50,"paid_today":0,"pending":{"id":"x","gross":300}}]}'::jsonb else '{"provider_id":"d1","payable":900,"invoices":[{"fee":200,"amount":400}]}'::jsonb end$$;
    create function public.clinic_reception_invoice_print(p_workspace uuid, p_visit uuid) returns jsonb language sql security definer as $$select '{"invoice_no":"INV-1","lines":[{"name":"كشف","price":400,"net":360}],"total":360,"paid":10}'::jsonb$$;
    create function public.clinic_reception_multi_payments(p jsonb default '{}') returns jsonb language sql stable security definer as $$select '{"receipts":3,"multi":1,"multi_visits":2,"rows":[{"amount":500}]}'::jsonb$$;
    create function public.clinic_reception_legacy_packages(p_workspace uuid, p_patient uuid default null) returns jsonb language sql stable security definer as $$select '{"can_review":false,"pending":[{"name":"قديم","total":1500,"lines":[{"service":"ليزر","value":300}]}],"sessions":[{"package":"قديم","value":300,"left":2}]}'::jsonb$$;
    create function public.clinic_reception_package_cancel_quote(p_workspace uuid, p_package uuid) returns jsonb language sql stable security definer as $$select '{"package_id":"k1","method":"prorata","prorata_refund":800,"refundable":800,"shortfall":0}'::jsonb$$;
    create function public.clinic_reception_visit_supplies(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb language sql security definer as $$select '{"lines":[{"item":"شاش","quantity":2,"billed":true,"amount":30}],"items":[{"id":"m1","name":"شاش","sale_price":15}]}'::jsonb$$;
    create function public.clinic_finance_day_movements(p_shift uuid default null, p_from date default null, p_to date default null, p_cashier uuid default null) returns jsonb
      language sql stable security definer as $$select '{"manager":false,"visits":[{"id":"v1","patient":"منى","services":[{"id":"o1","name":"كشف","due":360,"collected_here":360,"doctor_fee":200,"finance_invoice_id":"f1"}]}],
        "channels":{"f1":{"name":"فيزيتا","kind":"platform","payable":"platform","platform_share":90,"patient_discount":0}},"payouts":[{"id":"q1","amount":500,"doctor_name":"د. سامي"}],"shifts":[]}'::jsonb$$;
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
  const one = async (who, sql) => (await as(who, `select ${sql} r`))[0].r;
  const dm = (who) => one(who, 'public.clinic_finance_day_movements(null, null, null, null)');
  const board = (who) => one(who, `public.clinic_reception_doctor_payout('board','{}')`);
  const detail = (who) => one(who, `public.clinic_reception_doctor_payout('detail','{}')`);
  const snap = (who) => one(who, `public.clinic_reception_snapshot(${W})`);
  await db.exec(fs.readFileSync('supabase/migrations/20261205210000_money_scope_reception.sql', 'utf8'));
  const before = {}; for (const k of ['rec', 'gm', 'acc', 'nurse_fm']) before[k] = { dm: await dm(P[k]), board: await board(P[k]), detail: await detail(P[k]), snap: await snap(P[k]) };
  const M = fs.readFileSync('supabase/migrations/20261205220500_money_scope_reception_shares.sql', 'utf8');
  await db.exec(M); await assert.rejects(() => db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  const LIVE = fs.readFileSync('tests/money-scope-reception-shares-live-rollback.sql', 'utf8');
  assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), M.slice(M.indexOf('begin;\n') + 7, M.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
  // money roles: identical
  for (const k of ['gm', 'acc', 'nurse_fm']) {
    assert.deepEqual(await dm(P[k]), before[k].dm, k + ' day movements'); assert.deepEqual(await board(P[k]), before[k].board, k + ' board');
    assert.deepEqual(await detail(P[k]), before[k].detail, k + ' detail'); assert.deepEqual(await snap(P[k]), before[k].snap, k + ' snapshot');
  }
  // reception
  const d = await dm(P.rec);
  assert.equal(d.shares_hidden, true); assert.ok(!('doctor_fee' in d.visits[0].services[0]), 'no doctor share');
  assert.equal(d.visits[0].services[0].collected_here, 360, 'own collection kept');
  assert.deepEqual(d.channels.f1, { name: 'فيزيتا', kind: 'platform', payable: 'platform', patient_discount: 0 }, 'no platform share');
  assert.deepEqual(d.payouts, before.rec.dm.payouts, 'payouts from own drawer kept');
  const b = await board(P.rec);
  assert.deepEqual(b.doctors, [{ name: 'د. سامي', state: 'ready', linked: true, pending: { id: 'x' } }], 'board: no amounts, state kept'); assert.equal(b.amounts_hidden, true);
  assert.deepEqual(await detail(P.rec), before.rec.detail, 'detail of the doctor in front: unchanged');
  const s = await snap(P.rec);
  assert.ok(!('net_revenue' in s.orders[0]) && !('doctor_fee' in s.orders[0]) && !('cost' in s.orders[0]), 'no net revenue for reception');
  assert.equal(s.orders[0].price, 400); assert.equal(s.invoices[0].due, 350, 'reception keeps patient amounts'); assert.equal(s.money_hidden, false);
  await assert.rejects(() => as(P.cs, `select public.clinic_reception_doctor_payout('board','{}')`), /متاح للاستقبال والحسابات بس/, 'CS still refused');
  const priv = async (fn, role) => (await db.query(`select has_function_privilege('${role}', '${fn}', 'EXECUTE') p`)).rows[0].p;
  assert.equal(await priv('public.clinic_finance_day_movements(uuid,date,date,uuid)', 'authenticated'), true);
  assert.equal(await priv('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)', 'authenticated'), false, 'kept body closed');
  // rollback → PR2 behaviour
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205220500_money_scope_reception_shares.rollback.sql', 'utf8'));
  assert.deepEqual(await dm(P.rec), before.rec.dm); assert.deepEqual(await board(P.rec), before.rec.board); assert.deepEqual(await snap(P.rec), before.rec.snap);
  assert.equal(await priv('public.clinic_finance_day_movements(uuid,date,date,uuid)', 'authenticated'), true, 'rollback keeps the grant');
  console.log('PASS money scope reception shares (PGlite, real PR2 + PR2b migrations / rollback): reception day movements without doctor / platform shares (own collections + payouts kept), board without amounts (state kept), detail unchanged, snapshot without net revenue; GM / accountant / extra finance unchanged; CS still refused; rollback.');
})().catch((e) => { console.error(e); process.exit(1); });
