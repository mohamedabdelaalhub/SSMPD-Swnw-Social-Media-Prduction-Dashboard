// Orthodontic installment plan (owner 2026-12-16): SQL behaviour of 20261216570000_ortho_installment_plan.
// Synthetic data only. Plan 10000 over 4 visits, deposit typed 1000, lab cost 3000, doctor 30%:
//   visit 1 (2500): lab take 2500 → fee 0; visit 2 (2500): take 500 → fee 600; then «التقويم خلص بدري» merges 3+4 → visit 3 (5000) fee 1500.
const assert = require('node:assert/strict'), fs = require('node:fs'), boot = require('./helpers/reception.cjs'), { randomUUID } = require('crypto');
const MIG = 'supabase/migrations/20261216570000_ortho_installment_plan.sql', RB = 'supabase/rollbacks/20261216570000_ortho_installment_plan.rollback.sql';
(async () => {
  { const L = fs.readFileSync('tests/ortho-installment-plan-live-rollback.sql', 'utf8'), M = fs.readFileSync(MIG, 'utf8');
    assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0], M.split('\nbegin;\n')[1].split('\ncommit;')[0], 'live dry-run body == migration body'); }
  const { db, as, rpc, id } = await boot(['reception_services_packages']);
  const w = await rpc('clinic_reception_bootstrap');
  const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  const snap = () => rpc('clinic_reception_snapshot', { p_workspace: w, p_from: date, p_to: date });
  const cmd = (p_action, p_payload, p_token = randomUUID()) => rpc('clinic_reception_command', { p_workspace: w, p_action, p_payload, p_token });
  const q = async (sql, args = []) => { await db.exec('reset role'); const r = (await db.query(sql, args)).rows; return r; };
  const s0 = await snap();
  const patient = s0.patients[0].id, provider = s0.providers[0].id;

  await db.exec('reset role');
  for (const f of ['20261114170000_reception_orthodontic_terms', '20261114171500_reception_split_receipt', '20261114174500_reception_plan_amendments'])
    await db.exec(fs.readFileSync('supabase/migrations/' + f + '.sql', 'utf8'));
  // stand-ins for live pieces the base chain lacks: approved corrections (requests) and the doctor-waiver supplies base
  await db.exec("create table clinic_reception.requests(id uuid primary key default gen_random_uuid(), subject_id uuid, kind text, status text, amount numeric)");
  await db.exec("create function clinic_reception.line_relief_supplies(p_order uuid) returns numeric language sql stable as $$ select 7::numeric $$");
  // live fee line shape (20261126200000 / 20261202240000): platform + referral cuts come off the base before the rate
  await db.exec(`create function clinic_reception.platform_cut(o uuid, n numeric) returns numeric language sql stable as $$ select coalesce(nullif(current_setting('test.cut',true),'')::numeric,0) $$;
    create table clinic_reception.test_referral(order_id uuid primary key, v numeric);
    create function clinic_reception.referral_cut(o uuid) returns numeric language sql stable as $$ select coalesce((select v from clinic_reception.test_referral where order_id=o),0) $$;
    -- like the live one: (re)computes the automatic commission, STORES it, then returns it
    create function clinic_reception.referral_cut_final(o uuid, n numeric, c numeric) returns numeric language plpgsql as $$ begin
      insert into clinic_reception.test_referral values (o, coalesce(nullif(current_setting('test.ref',true),'')::numeric,0))
        on conflict (order_id) do update set v = excluded.v;
      return clinic_reception.referral_cut(o); end $$;
    grant all on clinic_reception.test_referral to authenticated;
    create function clinic_reception.package_waiver_share(p_order uuid) returns jsonb language sql stable as $$ select '{"value":2500,"rate":30,"supplies":0,"share":750}'::jsonb $$;`);
  { const d = (await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
    const a = 'fee:=round(greatest(0,net-case', b = 'fee:=round(greatest(0,net-clinic_reception.platform_cut(o.id,net)-clinic_reception.referral_cut_final(o.id,net,included_cost)-case';
    assert.equal(d.split(a).length, 2); await db.exec(d.replace(a, b)); }
  const before = (await db.query("select md5(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure)) m")).rows[0].m;
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  assert((await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d
    .includes('ortho_lab_take(o.id,net-clinic_reception.platform_cut(o.id,net)-clinic_reception.referral_cut_final(o.id,net,included_cost)-case'), 'take base = the fee line\'s own cuts');
  await assert.rejects(() => db.exec(fs.readFileSync(MIG, 'utf8')), /من قبل/, 'double apply refused');
  await db.exec('rollback');
  await as(1);

  await cmd('member', { admin_id: id(2), capabilities: ['view', 'manage', 'review', 'warehouse', 'execute', 'collect', 'book'] });
  const service = (await cmd('service', { code: 'ORTHO-T', name: 'تقويم تجربة', department: 'عيادة تجربة', price: 10000, minutes: 30, bom: [] })).id;
  const ag = (await cmd('agreement', { provider_id: provider, service_code: 'ORTHO-T', rate: 30, deduct_material_cost: false, from: new Date(Date.parse(date) - 86400000).toISOString().slice(0, 10), to: '2030-01-01', reference: 'AG-ORTHO' })).id;
  await as(2); await cmd('agreement_review', { id: ag, approve: true }); await as(1);
  const tpl = (await cmd('template', { code: 'ORTHO-PLAN', name: 'خطة تقويم', price: 10000, visits: 1, validity_days: 730, terms: 'تقويم بالأقساط', lines: [{ visit_no: 1, service_id: service, quantity: 1 }] })).id;
  await q('update clinic_reception.package_templates set orthodontic=true where id=$1', [tpl]); await as(1);
  await cmd('availability', { provider_id: provider, starts_at: date + 'T06:00:00Z', ends_at: date + 'T20:00:00Z' });
  const register = (await cmd('register', { name: 'خزينة', direction: 'both' })).id;
  const shift = (await cmd('shift_open', { register_id: register })).id;

  const lines = (dep, n, rest) => [{ due_on: date, amount: dep }, ...Array.from({ length: n }, (_, i) => ({ due_on: date, amount: rest[i] }))];
  const terms = extra => ({ price: '10000', visits: '4', days: '730', schedule: 'visit', ...extra });

  // 1) deposit typed by reception (1000, not the old 2500) + lab cost stored
  const pkg = (await cmd('package_sell', { patient_id: patient, template_id: tpl, orthodontic_terms: terms({ deposit: '1000', lab_cost: '3000' }), installments: lines(1000, 4, [2250, 2250, 2250, 2250]) })).id;
  let row = (await q('select lab_cost, payment_schedule, contract_price from clinic_reception.packages where id=$1', [pkg]))[0];
  assert.equal(Number(row.lab_cost), 3000); assert.equal(row.payment_schedule, 'visit'); assert.equal(Number(row.contract_price), 10000);
  await as(1);
  // old clients (no deposit) still need the quarter; a wrong deposit / lab cost is refused
  const old = (await cmd('package_sell', { patient_id: patient, template_id: tpl, orthodontic_terms: terms({}), installments: lines(2500, 4, [1875, 1875, 1875, 1875]) })).id;
  assert.equal(Number((await q('select lab_cost from clinic_reception.packages where id=$1', [old]))[0].lab_cost), 0); await as(1);
  await assert.rejects(() => cmd('package_sell', { patient_id: patient, template_id: tpl, orthodontic_terms: terms({}), installments: lines(1000, 4, [2250, 2250, 2250, 2250]) }), /المقدم/);
  await assert.rejects(() => cmd('package_sell', { patient_id: patient, template_id: tpl, orthodontic_terms: terms({ deposit: '20000' }), installments: lines(1000, 4, [2250, 2250, 2250, 2250]) }), /المقدم/);
  await assert.rejects(() => cmd('package_sell', { patient_id: patient, template_id: tpl, orthodontic_terms: terms({ deposit: '1000', lab_cost: '99999' }), installments: lines(1000, 4, [2250, 2250, 2250, 2250]) }), /تكلفة التقويم/);

  // 2) deposit collected; visit 1 executed: lab 3000 > 2500 → fee 0, take 2500
  await cmd('collect', { patient_id: patient, package_id: pkg, amount: '1000', method: 'cash', reference: 'DEP-1', shift_id: shift });
  const visit = async (n, hour) => {
    const a = (await cmd('book', { patient_id: patient, provider_id: provider, service_id: service, starts_at: date + 'T' + hour + ':00:00Z', package_id: pkg, package_visit_no: n })).id;
    const v = (await cmd('arrive', { id: a })).id;
    const o = (await snap()).orders.find(x => x.visit_id === v);
    await cmd('execute', { id: o.id });
    return (await q('select doctor_fee, net_revenue from clinic_reception.orders where id=$1', [o.id]))[0];
  };
  // visit 1 has a platform cut of 1000 and an automatic internal referral of 400: the fee base is 1100, so the take is 1100
  // (never more than the base the fee really has; the referral comes from the same referral_cut_final call as the fee line)
  await db.query("select set_config('test.cut','1000',false), set_config('test.ref','400',false)");
  let o1 = await visit(1, '07'); await as(1);
  await db.query("select set_config('test.cut','0',false), set_config('test.ref','0',false)");
  assert.equal(Number(o1.net_revenue), 2500); assert.equal(Number(o1.doctor_fee), 0, 'visit 1: lab absorbs the whole (cut) base');
  assert.equal(Number((await q('select amount from clinic_reception.ortho_lab_takes t join clinic_reception.orders o on o.id=t.order_id join clinic_reception.entitlements e on e.id=o.entitlement_id where e.visit_no=1 and e.package_id=$1', [pkg]))[0].amount), 1100, 'take = net − platform − referral commission');
  await as(1);
  // 3) visit 2: remaining lab 1900 → fee (2500-1900)*30% = 180; unfunded part stays on the patient
  let o2 = await visit(2, '09'); await as(1);
  assert.equal(Number(o2.doctor_fee), 180, 'visit 2: carried lab 1900');
  // package waiver share (#1461) on that visit is computed after the take: (2500 − 1900) × 30% = 180
  assert.equal(Number((await q("select clinic_reception.package_waiver_share(o.id)->>'share' s from clinic_reception.orders o join clinic_reception.entitlements e on e.id=o.entitlement_id where e.visit_no=2 and e.package_id=$1", [pkg]))[0].s), 180);
  await as(1);
  let s = await snap();
  assert.equal(Number(s.ortho_lab_taken[pkg]), 3000, 'whole lab cost absorbed');
  assert.equal(s.ortho_finish_enabled, true);
  const p = s.packages.find(x => x.id === pkg);
  assert.equal(Number(p.due), 4000, 'unpaid visits stay on the patient (5000 recognized − 1000 deposit)');
  // waiver base (#1459–#1461) loses the same take
  assert.equal(Number((await q('select clinic_reception.line_relief_supplies(id) v from clinic_reception.orders where entitlement_id=(select id from clinic_reception.entitlements where package_id=$1 and visit_no=1)', [pkg]))[0].v), 1107);
  await as(1);
  // FIFO: a 3000 payment settles the oldest visit invoice first
  await cmd('collect', { patient_id: patient, package_id: pkg, amount: '3000', method: 'cash', reference: 'INST-2', shift_id: shift });
  const inv = await q("select i.created_at, clinic_reception.due(i.id) d from clinic_reception.invoices i where package_id=$1 order by created_at, id", [pkg]); await as(1);
  assert.deepEqual(inv.map(r => Number(r.d)), [0, 1000], 'oldest invoice settled first');

  // a credit note of half of visit 1's invoice gives back half of its take (550) to the next visits
  await q("insert into clinic_reception.requests(subject_id, kind, status, amount) select i.id, 'credit_note', 'approved', 1250 from clinic_reception.invoices i join clinic_reception.orders o on o.id=i.order_id join clinic_reception.entitlements e on e.id=o.entitlement_id where e.package_id=$1 and e.visit_no=1 and i.kind='service'", [pkg]);
  assert.equal(Number((await q('select clinic_reception.ortho_lab_used($1) u', [pkg]))[0].u), 2450);
  await as(1);
  // 4) «التقويم خلص بدري» — refused for reception (no manage), short reason, unknown doctor
  await as(3);
  await assert.rejects(() => cmd('ortho_finish_early', { package_id: pkg, provider_id: provider, reason: 'الدكتور أكد إن التقويم خلص' }));
  await as(1);
  await assert.rejects(() => cmd('ortho_finish_early', { package_id: pkg, provider_id: provider, reason: 'خلص' }), /سبب/);
  await assert.rejects(() => cmd('ortho_finish_early', { package_id: pkg, provider_id: randomUUID(), reason: 'الدكتور أكد إن التقويم خلص' }), /الدكتور/);
  await q("update clinic_reception.providers set doctor_key=null where id=$1", [provider]); await as(1);
  await assert.rejects(() => cmd('ortho_finish_early', { package_id: pkg, provider_id: provider, reason: 'الدكتور أكد إن التقويم خلص' }), /مش وحدة/, 'a unit / non-doctor provider is refused');
  await q("update clinic_reception.providers set doctor_key='DR-ORTHO-TEST' where id=$1", [provider]); await as(1);
  const tok = randomUUID(), payload = { package_id: pkg, provider_id: provider, reason: 'الدكتور أكد إن التقويم خلص بدري' };
  const fin = await cmd('ortho_finish_early', payload, tok);
  assert.equal(fin.final_visit, 3); assert.equal(Number(fin.final_value), 5000);
  assert.deepEqual(await cmd('ortho_finish_early', payload, tok), { id: pkg }, 'idempotent retry');
  const ents = await q('select visit_no, allocated_value from clinic_reception.entitlements where package_id=$1 order by visit_no', [pkg]);
  assert.deepEqual(ents.map(e => [e.visit_no, Number(e.allocated_value)]), [[1, 2500], [2, 2500], [3, 5000]]);
  assert.equal((await q('select visits from clinic_reception.packages where id=$1', [pkg]))[0].visits, 3);
  assert.equal(ents.reduce((a, e) => a + Number(e.allocated_value), 0), 10000, 'price unchanged');
  await as(1);
  // 5) the final visit recognizes the remainder through the normal execute path; it absorbs the 550 given back: (5000 − 550) × 30% = 1335
  const o3 = await visit(3, '11'); await as(1);
  assert.equal(Number(o3.net_revenue), 5000); assert.equal(Number(o3.doctor_fee), 1335);
  await assert.rejects(() => cmd('ortho_finish_early', { package_id: pkg, provider_id: provider, reason: 'تاني مرة بعد التنفيذ' }), /مفيش زيارات/);

  // regression (live dry-run 2026-12-16): a take on an order with no service invoice must count fully, not scale to 0
  { const r = await q(`with o as (select id from clinic_reception.orders where entitlement_id is null and status='completed' limit 1),
      ins as (insert into clinic_reception.ortho_lab_takes(order_id, package_id, amount) select o.id, $1, 100 from o
              where not exists (select 1 from clinic_reception.invoices i where i.order_id = o.id and i.kind='service') returning order_id)
      select (select count(*) from ins)::int n`, [old]);
    if (r[0].n) { assert.equal(Number((await q('select clinic_reception.ortho_lab_used($1) u', [old]))[0].u), 100, 'no invoice → whole take');
      await q('delete from clinic_reception.ortho_lab_takes where package_id=$1', [old]); }
    else { await q("insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by) select workspace_id, visit_id, service_id, provider_id, 0, '{}', 'completed', created_by from clinic_reception.orders limit 1");
      await q("insert into clinic_reception.ortho_lab_takes(order_id, package_id, amount) select id, $1, 100 from clinic_reception.orders o where price=0 and not exists (select 1 from clinic_reception.invoices i where i.order_id=o.id) limit 1", [old]);
      assert.equal(Number((await q('select clinic_reception.ortho_lab_used($1) u', [old]))[0].u), 100, 'no invoice → whole take');
      await q('delete from clinic_reception.ortho_lab_takes where package_id=$1', [old]); } }
  await as(1);
  // 6) a non-ortho order is untouched (no lab take)
  assert.equal(Number((await q('select coalesce(sum(amount),0) s from clinic_reception.ortho_lab_takes where package_id=$1', [old]))[0].s), 0);

  // 7) rollback restores service_operation byte-for-byte and keeps the data in a backup table; re-apply works
  await db.exec(fs.readFileSync(RB, 'utf8'));
  assert.equal((await db.query("select md5(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure)) m")).rows[0].m, before);
  assert.equal(Number((await db.query('select sum(amount) s from clinic_reception.ortho_lab_backup')).rows[0].s), 3550);
  assert.equal((await db.query("select clinic_reception.package_waiver_share(gen_random_uuid())->>'share' s")).rows[0].s, '750', 'waiver share restored');
  assert.equal(Number((await db.query('select clinic_reception.line_relief_supplies(gen_random_uuid()) v')).rows[0].v), 7, 'waiver base restored');
  await db.exec('drop table clinic_reception.ortho_lab_backup');
  await db.exec(fs.readFileSync(MIG, 'utf8'));
  console.log('ortho-installment-plan-sql: ok');
})().catch(e => { console.error(e); process.exit(1); });
