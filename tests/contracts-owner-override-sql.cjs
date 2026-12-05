// ci:fast
// Owner-only exception to maker≠checker on contracts (20261205270000). PGlite stand-in: the LIVE bodies of the contract command chain
// (tests/helpers/contracts-owner-override-live-defs.json, read from production 2026-12-04) on stub tables; then the migration, real calls
// as owner / general manager / financial manager / another super admin, and the rollback restoring the bodies byte-for-byte (md5).
const assert = require('assert'), fs = require('fs'), path = require('path');
const { PGlite } = require('@electric-sql/pglite');
const root = path.join(__dirname, '..');
const defs = JSON.parse(fs.readFileSync(path.join(__dirname, 'helpers/contracts-owner-override-live-defs.json'), 'utf8'));
const mig = fs.readFileSync(path.join(root, 'supabase/migrations/20261205270000_contracts_owner_override.sql'), 'utf8');
const rb = fs.readFileSync(path.join(root, 'supabase/rollbacks/20261205270000_contracts_owner_override.rollback.sql'), 'utf8');
const OWNER = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', GM = '00000000-0000-0000-0000-0000000000a2', FM = '00000000-0000-0000-0000-0000000000a3', SA2 = '00000000-0000-0000-0000-0000000000a4';
(async () => {
  const db = new PGlite();
  await db.exec(`
    create role anon; create role authenticated; create schema clinic_finance;
    create table public.admins(id uuid primary key, user_id uuid, role text, active boolean default true, is_system_identity boolean default false, created_at timestamptz default now());
    insert into public.admins(id,user_id,role) values ('${OWNER}','${OWNER}','super_admin'),('${GM}','${GM}','general_manager'),('${FM}','${FM}','financial_manager'),('${SA2}','${SA2}','super_admin');
    create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = nullif(current_setting('request.jwt.claim.sub', true), '')::uuid and active $$;
    create function public.has_role(r text) returns boolean language sql stable as $$ select exists(select 1 from public.admins where id = public.my_admin_id() and role = r) $$;
    create function public.finance_module_allowed(a text, b text) returns boolean language sql as $$ select true $$;
    create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text, doctor_name text, service_scope text, valid_from date, valid_to date,
      rate numeric, basis text, base_scope text, deduction text, refund_policy text, reference text, status text default 'pending', payload jsonb, created_by uuid, token uuid,
      created_at timestamptz default now(), reviewed_by uuid, reviewed_at timestamptz, review_note text, supersedes uuid, superseded_valid_to date, fee_kind text, fixed_amount numeric,
      end_request_last_day date, end_request_reason text, end_requested_by uuid, end_requested_at timestamptz, end_request_token uuid, ended_by uuid, ended_at timestamptz, end_reason text, own_patient_rate numeric);
    create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(), doctor_key text, gross numeric, withheld numeric, method text, shift_id uuid, reference text,
      period_from date, period_to date, payload jsonb, created_by uuid, token uuid, status text default 'pending', reviewed_by uuid, reviewed_at timestamptz, review_note text);
    create table clinic_finance.audit(id bigserial primary key, actor uuid, action text, entity_id uuid, detail jsonb, created_at timestamptz default now());
    create function clinic_finance.lock_day() returns void language sql as $$ select $$;
    create function clinic_finance.check_department_scope(s text) returns void language sql as $$ select $$;`);
  for (const k of ['allowed', 'require_access', 'doctor_command_before_departments', 'clinic_finance_doctor_contract_end', 'doctor_command_before_payout2', 'doctor_command_before_fixed', 'clinic_finance_doctor_command'])
    await db.exec(defs[k]);
  const md5 = async sig => (await db.query(`select md5(prosrc) m from pg_proc where oid = '${sig}'::regprocedure`)).rows[0].m;
  assert.equal(await md5('clinic_finance.doctor_command_before_departments(text,jsonb,uuid)'), '8fa4f7627ef8774a34e92636e26124b3', 'stand-in = live body');
  assert.equal(await md5('public.clinic_finance_doctor_contract_end(text,jsonb,uuid)'), '3a4b0ca5616e16334bc3b95c88096b9d', 'stand-in = live body');
  const as = u => db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [u]);
  const mk = async (by, key) => (await db.query(`insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token)
     values ($1,'تجربة','قسم:طوارئ','2026-12-01','2099-12-31',20,'performed','service','none','proportional_revenue','ref','{}',$2,gen_random_uuid()) returning id`, [key, by])).rows[0].id;
  const cmd = (a, p) => db.query(`select public.clinic_finance_doctor_command($1, $2::jsonb, gen_random_uuid()) v`, [a, JSON.stringify(p)]);
  const fails = async (f, re) => { try { await f(); } catch (e) { assert(re.test(e.message), e.message); return; } assert.fail('should be refused'); };
  const row = async id => (await db.query(`select * from clinic_finance.doctor_contracts where id = $1`, [id])).rows[0];

  // before the migration: the owner cannot approve his own (today's rule)
  const pre = await mk(OWNER, 'K0'); await as(OWNER);
  await fails(() => cmd('contract_review', { id: pre, approve: true, note: 'موافق' }), /لا يمكنك اعتماد عقدك/);

  await db.exec(mig);
  await as(OWNER); assert.equal((await db.query(`select public.clinic_finance_owner_override() v`)).rows[0].v, true);
  for (const u of [GM, FM, SA2]) { await as(u); assert.equal((await db.query(`select public.clinic_finance_owner_override() v`)).rows[0].v, false, u); }

  // owner: single + bulk on his own → active, marked, audited
  const o1 = await mk(OWNER, 'K1'), o2 = await mk(OWNER, 'K2'), o3 = await mk(OWNER, 'K3'), og = await mk(OWNER, 'K4');
  await as(OWNER); await cmd('contract_review', { id: o1, approve: true, note: 'موافق' });
  let r = await row(o1); assert.equal(r.status, 'active'); assert.equal(r.review_note, 'اعتماد استثنائي من المالك — موافق'); assert.equal(r.reviewed_by, OWNER);
  await cmd('contract_review_batch', { ids: [o2, o3, pre], approve: true, note: 'موافق' });
  for (const id of [o2, o3, pre]) { r = await row(id); assert.equal(r.status, 'active'); assert(r.review_note.startsWith('اعتماد استثنائي من المالك — ')); }
  assert.equal(+(await db.query(`select count(*) n from clinic_finance.audit where action = 'doctor_contract_owner_self_review'`)).rows[0].n, 4);
  // owner still needs a 3+ letter note
  const o5 = await mk(OWNER, 'K5'); await fails(() => cmd('contract_review', { id: o5, approve: true, note: 'ok' }), /لا يمكنك اعتماد عقدك/);

  // everyone else keeps maker≠checker
  for (const u of [GM, FM, SA2]) {
    const own = await mk(u, 'X' + u.slice(-2)); await as(u);
    await fails(() => cmd('contract_review', { id: own, approve: true, note: 'موافق' }), /لا يمكنك اعتماد عقدك/);
    await fails(() => cmd('contract_review_batch', { ids: [own], approve: true, note: 'موافق' }), /لا يمكنك اعتماد عقدك/);
    assert.equal((await row(own)).status, 'pending');
  }
  // GM reviews the owner's contract normally — no mark
  await as(GM); await cmd('contract_review', { id: og, approve: true, note: 'موافق' }); r = await row(og); assert.equal(r.review_note, 'موافق');

  // «إنهاء عقد»: owner approves his own request (marked); GM can't approve his own
  await as(OWNER);
  await db.query(`select public.clinic_finance_doctor_contract_end('request', $1::jsonb, gen_random_uuid())`, [JSON.stringify({ id: o1, last_day: '2099-06-30', reason: 'تجربة إنهاء' })]);
  await db.query(`select public.clinic_finance_doctor_contract_end('review', $1::jsonb, gen_random_uuid())`, [JSON.stringify({ id: o1, approve: true, note: 'موافق' })]);
  r = await row(o1); assert.equal(String(r.valid_to.toISOString()).slice(0, 10), '2099-06-30'); assert(r.end_reason.endsWith('اعتماد استثنائي من المالك — موافق'), r.end_reason);
  assert.equal(+(await db.query(`select count(*) n from clinic_finance.audit where action = 'doctor_contract_end_owner_self_review'`)).rows[0].n, 1);
  await as(GM);
  await db.query(`select public.clinic_finance_doctor_contract_end('request', $1::jsonb, gen_random_uuid())`, [JSON.stringify({ id: o2, last_day: '2099-06-30', reason: 'تجربة إنهاء' })]);
  await fails(() => db.query(`select public.clinic_finance_doctor_contract_end('review', $1::jsonb, gen_random_uuid())`, [JSON.stringify({ id: o2, approve: true, note: 'موافق' })]), /منشئ طلب الإنهاء/);

  // the override row of a deactivated owner does nothing; a super admin without the row gets nothing
  await db.exec(`update public.admins set role = 'general_manager' where id = '${OWNER}'`);
  const o6 = await mk(OWNER, 'K6'); await as(OWNER); await fails(() => cmd('contract_review', { id: o6, approve: true, note: 'موافق' }), /لا يمكنك اعتماد عقدك/);
  await db.exec(`update public.admins set role = 'super_admin' where id = '${OWNER}'`);

  // rollback restores both bodies byte-for-byte and the owner is refused again
  await db.exec(rb);
  assert.equal(await md5('clinic_finance.doctor_command_before_departments(text,jsonb,uuid)'), '8fa4f7627ef8774a34e92636e26124b3');
  assert.equal(await md5('public.clinic_finance_doctor_contract_end(text,jsonb,uuid)'), '3a4b0ca5616e16334bc3b95c88096b9d');
  await as(OWNER); await fails(() => cmd('contract_review', { id: o6, approve: true, note: 'موافق' }), /لا يمكنك اعتماد عقدك/);
  console.log('PASS contracts owner override: owner self-approve single/bulk/end marked + audited, GM/FM/other SA refused, GM normal review unmarked, note rule kept, rollback byte-exact');
})().catch(e => { console.error(e); process.exit(1); });
