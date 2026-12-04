// ci:fast
// New nurses → standard nursing contract REQUESTS automatically (20261205250000, PGlite): the REAL migration + rollback over stand-ins
// of admins / admin_extra_roles / clinic_people.people / doctor_contracts / audit. Owner 2026-12-04.
const { PGlite } = require('@electric-sql/pglite'); const fs = require('fs'); const assert = require('node:assert/strict');
(async () => {
  const db = new PGlite();
  await db.exec(`create role anon; create role authenticated; create schema clinic_finance; create schema clinic_people; create schema auth;
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid default gen_random_uuid(), role text, active boolean default true, created_at timestamptz default clock_timestamp());
  create table public.admin_extra_roles(admin_id uuid, role text);
  create function public.my_admin_id() returns uuid language sql stable as $$ select id from public.admins where user_id = auth.uid() $$;
  create function public.has_role(r text) returns boolean language sql stable as $$ select exists (select 1 from public.admins a where a.user_id = auth.uid() and (a.role = r or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = r))) $$;
  create function clinic_finance.require_access(a text) returns uuid language plpgsql as $$ begin if not (public.has_role('super_admin') or public.has_role('financial_manager') or public.has_role('general_manager')) then raise exception 'no' using errcode = '42501'; end if; return public.my_admin_id(); end $$;
  create sequence clinic_people.person_code;
  create table clinic_people.people(id uuid primary key default gen_random_uuid(), code text not null unique default 'EMP-'||lpad(nextval('clinic_people.person_code')::text,6,'0'),
    admin_id uuid unique, full_name text, kind text default 'employee', status text default 'active', created_by uuid);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text, doctor_name text, service_scope text,
    valid_from date, valid_to date, rate numeric, basis text, base_scope text, deduction text, refund_policy text, reference text, status text default 'pending',
    payload jsonb, created_by uuid, token uuid, created_at timestamptz default clock_timestamp(), fee_kind text default 'percent', ended_at timestamptz);
  create table clinic_finance.audit(id bigint generated always as identity, actor uuid not null, action text, entity_id uuid, detail jsonb default '{}');`);
  const REF = 'تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-11-20';
  const q = async (s, p) => (await db.query(s, p)).rows;
  const [sa] = await q(`insert into public.admins(role) values ('super_admin') returning id, user_id`);
  const [gm] = await q(`insert into public.admins(role) values ('general_manager') returning id, user_id`);
  const mk = async (role, status = 'active', kind = 'employee') => { const [a] = await q(`insert into public.admins(role) values ($1) returning id, user_id`, [role]);
    const [p] = await q(`insert into clinic_people.people(admin_id, full_name, status, kind, created_by) values ($1, 'x', $2, $3, $4) returning id, code`, [a.id, status, kind, gm.id]); return { aid: a.id, user_id: a.user_id, pid: p.id, code: p.code }; };
  const nurse1 = await mk('nursing');   // the reference nurse (before the migration: no trigger yet)
  for (const s of ['0000180', '0000181', 'NUR-F61284']) await q(`insert into clinic_finance.doctor_contracts(doctor_key, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status) values ($1,$2,'2026-11-20','2027-12-31',20,'performed','service','none','proportional_revenue',$3,'active')`, [nurse1.code, s, REF]);
  await q(`insert into clinic_finance.doctor_contracts(doctor_key, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status) values ('EMP-X','0000032','2026-12-01','2027-12-31',20,'performed','service','supplies','proportional_revenue','المالك 2026-12-02: 20% من رسم القلب','active')`);
  const ERREF = 'تمريض طوارئ داخل المركز — ممرض/ة 20% — قرار المالك 2026-12-04';
  for (const [s2, st] of [['0000172', 'pending'], ['0000175', 'pending'], ['0000999', 'rejected']]) await q(`insert into clinic_finance.doctor_contracts(doctor_key, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status) values ($1,$2,'2026-12-04','2027-12-31',20,'performed','service','none','proportional_revenue',$3,$4)`, [nurse1.code, s2, ERREF, st]);
  const M = fs.readFileSync('supabase/migrations/20261205250000_nurse_contracts_auto.sql', 'utf8');
  await db.exec(M);
  const tpl = await q(`select scope, rate::float from clinic_finance.nurse_contract_template order by scope`);
  const ER = ['0000172', '0000175'];
  assert.deepEqual(tpl.map(r => r.scope), ['0000172', '0000175', '0000180', '0000181', 'NUR-F61284'], 'live reference set + the filed ER requests, nothing else (heart contract and rejected ER rows not taken)');
  const T = tpl.length;
  assert.ok((await q(`select bool_and(rate = 20 and basis = 'performed' and deduction = 'none') ok from clinic_finance.nurse_contract_template`))[0].ok, 'ER rows copy the 0000180 terms');
  const pend = async code => (await q(`select service_scope, status, created_by, payload->>'scope' ps, token is not null tk, valid_from = (now() at time zone 'Africa/Cairo')::date vf from clinic_finance.doctor_contracts where doctor_key = $1 order by service_scope`, [code]));
  // 1) role change to nursing (as the super admin in the panel) → 3 pending requests, maker = the super admin
  const n2 = await mk('reception');
  assert.equal((await pend(n2.code)).length, 0, 'not a nurse → nothing');
  await q(`select set_config('request.jwt.claim.sub', $1, false)`, [sa.user_id]);
  await q(`update public.admins set role = 'nursing' where id = $1`, [n2.aid]);
  let r = await pend(n2.code);
  assert.equal(r.length, T); assert.ok(['0000180', '0000181', 'NUR-F61284', '0000172'].every(c => r.some(x => x.service_scope === c)));
  assert.ok(r.every(x => x.status === 'pending' && x.created_by === sa.id && x.ps === x.service_scope && x.tk && x.vf));
  // re-trigger: no duplicates
  await q(`update public.admins set active = false where id = $1`, [n2.aid]); await q(`update public.admins set active = true where id = $1`, [n2.aid]);
  await q(`update clinic_people.people set status = 'active' where code = $1`, [n2.code]);
  assert.equal((await pend(n2.code)).length, T, 'repeat files nothing');
  // 2) extra role 'nursing' → files; head_nursing → nothing
  const n3 = await mk('page_manager'); await q(`insert into public.admin_extra_roles values ($1, 'nursing')`, [n3.aid]);
  assert.equal((await pend(n3.code)).length, T, 'extra nursing role counts');
  const n4 = await mk('reception'); await q(`select set_config('request.jwt.claim.sub', $1, false)`, [sa.user_id]); await q(`update public.admins set role = 'head_nursing' where id = $1`, [n4.aid]);
  assert.equal((await pend(n4.code)).length, T, 'head_nursing counts (owner 2026-12-04)');
  const n4b = await mk('designer'); await q(`insert into public.admin_extra_roles values ($1, 'head_nursing')`, [n4b.aid]); assert.equal((await pend(n4b.code)).length, T, 'extra head_nursing counts');
  // 3) hire: people inserted 'needs_setup' / 'unclassified' → nothing; HR completes → files; maker = people.created_by when no login
  await q(`select set_config('request.jwt.claim.sub', '', false)`);
  const n5 = await mk('nursing', 'needs_setup', 'unclassified'); assert.equal((await pend(n5.code)).length, 0, 'preliminary file → nothing');
  await q(`update clinic_people.people set status = 'active', kind = 'employee' where code = $1`, [n5.code]);
  r = await pend(n5.code); assert.equal(r.length, T); assert.ok(r.every(x => x.created_by === gm.id), 'maker = people.created_by');
  // the existing reference nurse: has everything → nothing
  await q(`update clinic_people.people set status = 'active' where code = $1`, [nurse1.code]); assert.equal((await pend(nurse1.code)).length, 6, 'same status → trigger does not fire');
  await q(`update clinic_people.people set status = 'on_leave' where code = $1`, [nurse1.code]); assert.equal((await pend(nurse1.code)).length, 6, 'status change → nothing missing (has the 5 + a rejected 0000999)');
  // a rejected scope is never re-filed
  await q(`update clinic_finance.doctor_contracts set status = 'rejected' where doctor_key = $1 and service_scope = '0000172'`, [nurse1.code]);
  await q(`update clinic_people.people set status = 'active' where code = $1`, [nurse1.code]);
  assert.equal((await q(`select count(*)::int n from clinic_finance.doctor_contracts where doctor_key = $1 and service_scope = '0000172'`, [nurse1.code]))[0].n, 1, 'rejected 0000172 not re-filed');
  // audit
  assert.equal((await q(`select count(*)::int n from clinic_finance.audit where action = 'nurse_contracts_auto'`))[0].n, 5);
  // 4) a failure inside never blocks the HR write
  await db.exec(`alter table clinic_finance.audit alter column actor set data type uuid; alter table clinic_finance.audit add constraint no_ins check (action <> 'nurse_contracts_auto') not valid;`);
  const n6 = await mk('reception'); await q(`update public.admins set role = 'nursing' where id = $1`, [n6.aid]);
  assert.equal((await q(`select role from public.admins where id = $1`, [n6.aid]))[0].role, 'nursing', 'role change saved despite the error');
  assert.equal((await pend(n6.code)).length, 0, 'the failed attempt left nothing half-filed');
  await db.exec(`alter table clinic_finance.audit drop constraint no_ins`);
  // 5) template API: list for finance, set/off/run_all for the super admin only
  await db.exec(`grant usage on schema clinic_finance, clinic_people, auth to authenticated; grant select on all tables in schema public to authenticated;`);
  const as = async (u, sql, p) => { await q(`select set_config('request.jwt.claim.sub', $1, false)`, [u]); await db.exec('set role authenticated');
    try { return (await db.query(sql, p)).rows; } finally { await db.exec('reset role'); } };
  assert.equal((await as(gm.user_id, `select public.clinic_finance_nurse_template('list') r`))[0].r.rows.length, T);
  await assert.rejects(as(gm.user_id, `select public.clinic_finance_nurse_template('set', '{"scope":"0000172","rate":20,"valid_to":"2027-12-31","reference":"x y z"}')`), /السوبر أدمن/);
  await as(sa.user_id, `select public.clinic_finance_nurse_template('set', '{"scope":"0000998","rate":20,"valid_to":"2027-12-31","reference":"اختبار قايمة"}')`);
  await as(sa.user_id, `select public.clinic_finance_nurse_template('off', '{"scope":"0000181"}')`);
  const ra = (await as(sa.user_id, `select public.clinic_finance_nurse_template('run_all') r`))[0].r;
  assert.equal(ra.filed, 6 + T, 'run_all: the new scope 0000998 for the 6 nurses with the full set + every active scope (all but 0000181, plus 0000999) for the nurse whose first attempt failed');
  assert.ok(!(await pend(n2.code)).some(x => x.service_scope === '0000181' && x.status !== 'pending'), 'off keeps existing requests');
  await assert.rejects(as(n2.user_id, `select public.clinic_finance_nurse_template('list')`), /no/);
  // 6) applied twice → refused; rollback; re-apply
  await assert.rejects(db.exec(M), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205250000_nurse_contracts_auto.rollback.sql', 'utf8'));
  const n7 = await mk('reception'); await q(`update public.admins set role = 'nursing' where id = $1`, [n7.aid]); assert.equal((await pend(n7.code)).length, 0, 'after rollback: no trigger');
  await db.exec(M); assert.ok((await q(`select count(*)::int n from clinic_finance.nurse_contract_template`))[0].n >= 2);
  console.log('PASS nurse contracts auto (PGlite, real migration/rollback): template seeded from the live set, role / extra role / hire paths file pending requests once, head_nursing included, preliminary files excluded, maker chain, errors never block HR, super-admin-only template API, rollback / re-apply.');
})().catch(e => { console.error(e); process.exit(1); });
