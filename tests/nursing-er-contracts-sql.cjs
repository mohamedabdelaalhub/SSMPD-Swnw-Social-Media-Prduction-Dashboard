// ci:fast
// PGlite check of scripts/sql/nursing-er-contracts-2026-12-04.sql + tests/nursing-er-contracts-live-rollback.sql over stand-ins
// (owner 2026-12-04: «موافق: ٢٠٪ للطوارئ … اتأكد ان ده المتبع مع التمريض»).
const { PGlite } = require('@electric-sql/pglite'); const fs = require('fs'); const assert = require('node:assert/strict');
(async () => {
  const db = new PGlite();
  await db.exec(`create role authenticated; create schema clinic_people; create schema clinic_finance; create schema clinic_reception; create schema auth;
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid default gen_random_uuid(), role text, active boolean default true, created_at timestamptz default clock_timestamp());
  create table public.admin_extra_roles(admin_id uuid, role text);
  create table clinic_people.people(id uuid default gen_random_uuid(), code text, full_name text, admin_id uuid, status text default 'active', kind text default 'employee');
  create table clinic_reception.services(code text, name text);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text, doctor_name text, service_scope text,
    valid_from date, valid_to date, rate numeric, basis text, base_scope text, deduction text, refund_policy text, reference text, status text,
    fee_kind text default 'percent', created_by uuid, created_at timestamptz default now());
  grant usage on schema clinic_finance, clinic_people, clinic_reception, auth to authenticated; grant select on all tables in schema public, clinic_people, clinic_finance, clinic_reception to authenticated;
  create function public.clinic_finance_doctor_command(a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$
  declare me uuid := (select id from public.admins where user_id = auth.uid()); r text := (select role from public.admins where user_id = auth.uid());
  begin
    if a = 'contract' then
      if r not in ('financial_manager','super_admin','general_manager') then raise exception 'role' using errcode='42501'; end if;
      insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, fee_kind, created_by)
      values (p->>'doctor_key', p->>'doctor_name', p->>'scope', (p->>'from')::date, (p->>'to')::date, (p->>'rate')::numeric, p->>'basis', p->>'base_scope', p->>'deduction', p->>'refund_policy', p->>'reference', 'pending', p->>'fee_kind', me);
    elsif a = 'contract_review_batch' then
      if exists (select 1 from clinic_finance.doctor_contracts c where c.id in (select jsonb_array_elements_text(p->'ids')::uuid) and c.created_by = me) then raise exception 'own'; end if;
      update clinic_finance.doctor_contracts set status = 'active' where id in (select jsonb_array_elements_text(p->'ids')::uuid);
    end if; return '{}';
  end $$;
  grant execute on function public.clinic_finance_doctor_command(text, jsonb, uuid) to authenticated;
  create function clinic_finance.doctor_contract_for_service(p_doctor text, p_code text, p_name text, p_department text, p_on date)
  returns setof clinic_finance.doctor_contracts language sql stable as $$
    select * from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'active' and p_on between c.valid_from and c.valid_to and c.service_scope = p_code $$;
  insert into public.admins(role) values ('financial_manager'), ('general_manager');`);
  const codes = ["0000167", "0000168", "0000169", "0000170", "0000171", "0000172", "0000173", "0000174", "0000175", "0000177", "0000186", "0000199", "0000200", "0000207", "0000208", "0000210", "0000211", "0000212", "0000213", "0000216", "0000217", "0000218", "0000219", "0000220", "0000221", "0000222", "0000223", "0000224", "0000225", "0000226", "0000227", "0000228", "0000231", "0000232", "0000234", "0000235", "0000236", "0000237", "0000239", "0000240", "0000243", "0000244", "0000245", "0000246", "0000247", "0000248", "0000249", "0000250", "0000251"];
  for (const c of codes) await db.query(`insert into clinic_reception.services values ($1, 'svc '||$1), ($1, 'svc '||$1||' v2')`, [c]);
  const nurse = async (code, role, extra) => { const [a] = (await db.query(`insert into public.admins(role) values ($1) returning id`, [role])).rows;
    if (extra) await db.query(`insert into public.admin_extra_roles values ($1, $2)`, [a.id, extra]);
    await db.query(`insert into clinic_people.people(code, full_name, admin_id) values ($1, 'n', $2)`, [code, a.id]);
    await db.query(`insert into clinic_finance.doctor_contracts(doctor_key, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status) values ($1,'0000180','2026-11-20','2027-12-31',20,'performed','service','none','proportional_revenue','r','active')`, [code]); };
  await nurse('EMP-000001', 'nursing'); await nurse('EMP-000005', 'nursing'); await nurse('EMP-000090', 'page_manager', 'head_nursing');
  await db.query(`insert into public.admins(role) values ('reception')`);
  const sql = fs.readFileSync('scripts/sql/nursing-er-contracts-2026-12-04.sql', 'utf8').replace(/maker_user uuid := null;/, `maker_user uuid := (select user_id from public.admins where role='financial_manager');`);
  let out = (await db.exec(sql)).filter(r => r.rows && r.rows.length);
  const filed = out[1].rows.filter(r => r.result.startsWith('طلب'));
  assert.equal(filed.length, 3 * 49, '49 scopes × 3 nurses (incl. extra head_nursing)'); assert.equal(out[1].rows.filter(r => r.result.startsWith('error')).length, 0);
  out = (await db.exec(fs.readFileSync('tests/nursing-er-contracts-live-rollback.sql', 'utf8'))).filter(r => r.rows && r.rows.length);
  assert.deepEqual(out[out.length - 1].rows[0].passed, '6/6', JSON.stringify(out[out.length - 2].rows));
  // terms differ → the script refuses
  await db.exec(`update clinic_finance.doctor_contracts set deduction = 'supplies' where service_scope = '0000180'`);
  await assert.rejects(db.exec(sql), /شروط عقود التمريض الحالية/); await db.exec('rollback');
  console.log('PASS nursing ER contracts (PGlite stand-ins): 49 scopes × every nurse / head nurse as pending requests at the 0000180 terms, live test 6/6, refuses when the reference terms differ');
})().catch(e => { console.error(e); process.exit(1); });
