// ci:fast
// 20261210960000 «أشعة أسنان» (0000005) for the 4 Sono dentists (PGlite), owner 2026-12-10 (design approved in the main chat; 30% from his
// «مظبوط» to 30% = 90 of 300; all 4; from 2026-12-10 to each doctor's current «قسم:الاسنان» end):
//   - 4 active percent-30 contracts (performed / service / none / proportional_revenue), owner-made and owner-reviewed, «اعتماد استثنائي من المالك»;
//     the end = the doctor's «قسم:الاسنان» end; the scope rows come from the existing trigger (stand-in of sync_scope_from_contracts);
//   - an exact 0000005 contract wins over «قسم:الاسنان» (doctor_contract_for_service, live body) → 30% → 90 on 300; other dental services unchanged;
//   - stops: a doctor without one current «قسم:الاسنان» contract; an existing 0000005 contract; a scope row landing on anyone else (same
//     doctor_key in another workspace); second run refused;
//   - rollback: exact (contracts / scope / autofill gone, audit kept + a rollback row); refused once a contract was used for a fee;
//   - live body verbatim in the dry-run.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite');
const R = f => fs.readFileSync(f, 'utf8');
const MIG = R('supabase/migrations/20261210960000_dental_xray_contracts.sql'), RB = R('supabase/rollbacks/20261210960000_dental_xray_contracts.rollback.sql');
const LIVE = R('tests/dental-xray-contracts-live-rollback.sql');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n') + 16, LIVE.indexOf('\n-- <<< body <<<')).trim(), MIG.slice(MIG.indexOf('begin;\n') + 7, MIG.lastIndexOf('\ncommit;')).trim(), 'live dry-run carries the exact migration body');
assert.match(LIVE.trim(), /rollback;$/);
const WS = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3', OWNER = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', SONO = '00000000-0000-4000-8000-000000000002';
const P = { 'EMP-000021': 'deb27ee9-d513-4a88-8324-933ccb4bfc90', 'EMP-000030': '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'EMP-000033': 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'EMP-000047': 'f4dac349-90a4-4b3d-b859-4d8943ef149a' };
const CF = `create function clinic_finance.doctor_contract_for_service(p_doctor text, p_code text, p_name text, p_department text, p_on date)
 RETURNS SETOF clinic_finance.doctor_contracts LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog', 'public' AS $function$
  with live as (
    select * from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'active' and p_on between c.valid_from and c.valid_to
  ), exact as (
    select * from live c where c.service_scope = p_code or (p_name is not null and c.service_scope = p_name)
  ), dept as (
    select * from live c where nullif(btrim(p_department), '') is not null and c.service_scope = 'قسم:' || btrim(p_department)
  )
  select * from exact union all select * from dept where not exists (select 1 from exact)
$function$;`;
async function setup(extra = '') {
  const db = new PGlite();
  await db.exec(`create schema clinic_finance; create schema clinic_reception; create role anon; create role authenticated;
    create table public.admins(id uuid primary key, role text, active boolean); insert into public.admins values ('${OWNER}', 'super_admin', true);
    create function public.default_branch_id() returns uuid language sql stable as $$ select '${SONO}'::uuid $$;
    create table clinic_finance.owner_override(admin_id uuid primary key, scope text default 'contracts', reason text); insert into clinic_finance.owner_override(admin_id, reason) values ('${OWNER}', 'x');
    create table clinic_reception.workspaces(id uuid primary key, mode text, branch_id uuid); insert into clinic_reception.workspaces values ('${WS}', 'live', '${SONO}'), ('00000000-0000-4000-8000-0000000000aa', 'live', 'b0000000-0000-4000-8000-000000000002');
    create table clinic_reception.providers(id uuid primary key, workspace_id uuid, doctor_key text, department text, active boolean);
    ${Object.entries(P).map(([k, id]) => `insert into clinic_reception.providers values ('${id}', '${WS}', '${k}', 'الاسنان', true);`).join('\n')}
    insert into clinic_reception.providers values ('00000000-0000-4000-8000-0000000000b1', '${WS}', 'EMP-000099', 'الباطنة', true);
    create table clinic_reception.services(id uuid primary key default gen_random_uuid(), workspace_id uuid, code text, department text, price numeric, active boolean);
    insert into clinic_reception.services(workspace_id, code, department, price, active) values ('${WS}', '0000005', 'الاشعة', 300, true);
    create table clinic_reception.provider_service_scopes(provider_id uuid, service_code text, primary key (provider_id, service_code));
    create table clinic_reception.provider_scope_autofill(provider_id uuid, service_code text, contract_id uuid, source text, primary key (provider_id, service_code));
    create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text not null, doctor_name text not null, service_scope text not null,
      valid_from date not null, valid_to date not null, rate numeric(8,4) not null, basis text not null, base_scope text not null, deduction text not null, refund_policy text not null,
      reference text not null, status text not null default 'pending', payload jsonb not null, created_by uuid not null, token uuid not null, created_at timestamptz not null default now(),
      reviewed_by uuid, reviewed_at timestamptz, review_note text, fee_kind text not null default 'percent', ended_at timestamptz, own_patient_rate numeric);
    ${Object.keys(P).map(k => `insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, payload, created_by, token)
      values ('${k}', 'د', 'قسم:الاسنان', '2026-11-09', '2027-12-31', 30, 'performed', 'service', 'none', 'proportional_revenue', 'r', 'active', '{}', '${OWNER}', gen_random_uuid()),
             ('${k}', 'د', '0001393', '2026-11-09', '2027-12-31', 50, 'performed', 'service', 'none', 'proportional_revenue', 'r', 'active', '{}', '${OWNER}', gen_random_uuid());
      insert into clinic_reception.provider_service_scopes values ('${P[k]}', '0001393'), ('${P[k]}', 'قسم:الاسنان');`).join('\n')}
    ${CF}
    create function clinic_reception.sync_scope_from_contracts(p_doctor_key text, p_source text) returns integer language plpgsql as $$
    declare n int := 0; r record; begin
      for r in select distinct on (p.id, c.service_scope) p.id provider_id, c.service_scope code, c.id contract_id from clinic_reception.providers p join clinic_finance.doctor_contracts c on c.doctor_key = p.doctor_key
                where p.active and p.doctor_key = p_doctor_key and c.status = 'active' and c.basis = 'performed' and c.base_scope = 'service' and c.deduction in ('none', 'cost')
                  and not exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = p.id and sc.service_code = c.service_scope) order by p.id, c.service_scope, c.valid_from loop
        insert into clinic_reception.provider_service_scopes values (r.provider_id, r.code) on conflict do nothing;
        if found then n := n + 1; insert into clinic_reception.provider_scope_autofill values (r.provider_id, r.code, r.contract_id, p_source) on conflict do nothing; end if;
      end loop; return n; end $$;
    create function clinic_reception.scope_from_contract_trg() returns trigger language plpgsql as $$ begin
      if new.status = 'active' and new.doctor_key is not null then perform clinic_reception.sync_scope_from_contracts(new.doctor_key, 'contract'); end if; return new; end $$;
    create trigger scope_from_contract after insert or update of status on clinic_finance.doctor_contracts for each row execute function clinic_reception.scope_from_contract_trg();
    create table clinic_finance.audit(id bigserial primary key, actor uuid not null, action text not null, entity_id uuid, detail jsonb not null default '{}', created_at timestamptz default now());
    create table clinic_reception.doctor_agreements(id uuid primary key default gen_random_uuid(), finance_contract_id uuid);
    create table clinic_finance.doctor_allocations(invoice_id uuid primary key default gen_random_uuid(), contract_id uuid);
    ${extra}`);
  return db;
}
const one = async (db, q) => (await db.query(q)).rows[0];
(async () => {
  let db = await setup();
  const sigOther = `select md5(string_agg(to_jsonb(c)::text, '|' order by c.id)) s from clinic_finance.doctor_contracts c where c.service_scope <> '0000005'`;
  const before = (await one(db, sigOther)).s;
  await db.exec(MIG);
  const cs = (await db.query(`select * from clinic_finance.doctor_contracts where service_scope = '0000005' order by doctor_key`)).rows;
  assert.equal(cs.length, 4, '4 contracts');
  for (const c of cs) {
    assert.deepEqual([c.status, String(c.valid_from.toISOString().slice(0, 10)), c.valid_to.toISOString().slice(0, 10), Number(c.rate), c.basis, c.base_scope, c.deduction, c.fee_kind, c.created_by, c.reviewed_by],
      ['active', '2026-12-10', '2027-12-31', 30, 'performed', 'service', 'none', 'percent', OWNER, OWNER], c.doctor_key);
    assert.match(c.review_note, /^اعتماد استثنائي من المالك/); assert.equal(c.payload.doctor_name, undefined, 'no name copied into the payload');
  }
  assert.equal((await one(db, `select count(*)::int n from clinic_reception.provider_service_scopes where service_code = '0000005'`)).n, 4, '4 scope rows (from the trigger)');
  assert.equal((await one(db, `select count(*)::int n from clinic_finance.dental_xray_contracts_applied`)).n, 8, '4 contracts + 4 scope rows recorded');
  assert.equal((await one(db, sigOther)).s, before, 'other contracts byte-identical');
  for (const k of Object.keys(P)) {
    const f = await one(db, `select count(*)::int n, max(rate) rate, max(service_scope) sc from clinic_finance.doctor_contract_for_service('${k}', '0000005', null, 'الاشعة', '2026-12-11')`);
    assert.deepEqual([f.n, Number(f.rate), f.sc, Math.round(300 * f.rate) / 100], [1, 30, '0000005', 90], k + ': X-ray → the new contract, 90 of 300');
    const g = await one(db, `select max(service_scope) sc from clinic_finance.doctor_contract_for_service('${k}', '0001393', null, 'الاسنان', '2026-12-11')`);
    assert.equal(g.sc, '0001393', k + ': other services keep their contract');
  }
  assert.equal((await one(db, `select count(*)::int n from clinic_finance.audit where action = 'dental_xray_contracts_owner'`)).n, 1);
  await assert.rejects(db.exec(MIG), /تم تطبيق هذا الملف من قبل/); await db.exec('rollback');
  // rollback exact
  await db.exec(RB);
  assert.equal((await one(db, `select count(*)::int n from clinic_finance.doctor_contracts where service_scope = '0000005'`)).n, 0);
  assert.equal((await one(db, `select count(*)::int n from clinic_reception.provider_service_scopes where service_code = '0000005'`)).n, 0);
  assert.equal((await one(db, `select count(*)::int n from clinic_reception.provider_scope_autofill`)).n, 0);
  assert.equal((await one(db, sigOther)).s, before, 'rollback: others untouched');
  assert.equal((await one(db, `select count(*)::int n from clinic_finance.audit where action in ('dental_xray_contracts_owner', 'dental_xray_contracts_rollback')`)).n, 2, 'audit kept + rollback row');
  // rollback refused once used
  db = await setup(); await db.exec(MIG);
  await db.exec(`insert into clinic_reception.doctor_agreements(finance_contract_id) select id from clinic_finance.doctor_contracts where service_scope = '0000005' limit 1`);
  await assert.rejects(db.exec(RB), /اتستخدمت في أتعاب/); await db.exec('rollback');
  assert.equal((await one(db, `select count(*)::int n from clinic_finance.doctor_contracts where service_scope = '0000005'`)).n, 4, 'nothing removed');
  // stops
  db = await setup(`update clinic_finance.doctor_contracts set status = 'superseded' where doctor_key = 'EMP-000033' and service_scope = 'قسم:الاسنان';`);
  await assert.rejects(db.exec(MIG), /EMP-000033 مالوش عقد/); await db.exec('rollback');
  db = await setup(`insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, payload, created_by, token)
      values ('EMP-000047', 'د', '0000005', '2026-12-01', '2027-12-31', 20, 'collected', 'service', 'none', 'proportional_revenue', 'r', 'pending', '{}', '${OWNER}', gen_random_uuid());`);
  await assert.rejects(db.exec(MIG), /EMP-000047 عنده عقد 0000005/); await db.exec('rollback');
  db = await setup(`insert into clinic_reception.providers values ('00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000aa', 'EMP-000021', 'الاسنان', true);`);
  await assert.rejects(db.exec(MIG), /لدكتور تاني غير الأربعة/, 'same doctor in another workspace → stop (Sono only)'); await db.exec('rollback');
  assert.equal((await one(db, `select count(*)::int n from clinic_finance.doctor_contracts where service_scope = '0000005'`)).n, 0, 'stopped run keeps nothing');
  console.log('dental-xray-contracts-sql: OK');
})().catch(e => { console.error(e); process.exit(1); });
