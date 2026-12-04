// ci:fast
// PGlite check of scripts/sql/nursing-contracts-*.sql + tests/nursing-contracts-live-rollback.sql over stand-ins (owner 2026-12-04, nurses' contracts).
const { PGlite } = require('@electric-sql/pglite'); const fs = require('fs');
(async () => {
  const db = new PGlite();
  await db.exec(`
  create role authenticated; create schema clinic_people; create schema clinic_finance; create schema auth;
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, role text, active boolean default true, created_at timestamptz default now());
  create table public.admin_extra_roles(admin_id uuid, role text);
  create table clinic_people.people(id uuid default gen_random_uuid(), code text, full_name text, admin_id uuid, department text, status text, end_date date);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(), doctor_key text, doctor_name text, service_scope text,
    valid_from date, valid_to date, rate numeric, basis text, base_scope text, deduction text, refund_policy text, reference text, status text,
    fee_kind text, created_by uuid, created_at timestamptz default now(), reviewed_by uuid);
  grant usage on schema clinic_finance, clinic_people, auth to authenticated; grant select on all tables in schema public, clinic_people, clinic_finance to authenticated;
  create function public.clinic_finance_doctor_command(a text, p jsonb, t uuid) returns jsonb language plpgsql security definer as $$
  declare me uuid := (select id from public.admins where user_id = auth.uid()); r text := (select role from public.admins where user_id = auth.uid());
  begin
    if a = 'contract' then
      if r not in ('financial_manager','super_admin','general_manager','accountant') then raise exception 'role' using errcode='42501'; end if;
      insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, fee_kind, created_by)
      values (p->>'doctor_key', p->>'doctor_name', p->>'scope', (p->>'from')::date, (p->>'to')::date, (p->>'rate')::numeric, p->>'basis', p->>'base_scope', p->>'deduction', p->>'refund_policy', p->>'reference', 'pending', p->>'fee_kind', me);
    elsif a = 'contract_review_batch' then
      if exists (select 1 from clinic_finance.doctor_contracts c where c.id in (select jsonb_array_elements_text(p->'ids')::uuid) and c.created_by = me) then raise exception 'own'; end if;
      update clinic_finance.doctor_contracts set status = 'active', reviewed_by = me where id in (select jsonb_array_elements_text(p->'ids')::uuid);
    end if; return '{}';
  end $$;
  grant execute on function public.clinic_finance_doctor_command(text, jsonb, uuid) to authenticated;
  create function clinic_finance.doctor_contract_for_service(p_doctor text, p_code text, p_name text, p_department text, p_on date)
  returns setof clinic_finance.doctor_contracts language sql stable as $$
    select * from clinic_finance.doctor_contracts c where c.doctor_key = p_doctor and c.status = 'active' and p_on between c.valid_from and c.valid_to and c.service_scope = p_code $$;
  `);
  // fixtures: 6 nurses, EMP-000001 has 20 scopes; others 19 (no NUR-F61284); fm, gm, reception Mazen
  const ins = async (role, code, name, dept) => { const r = await db.query(`insert into public.admins(user_id, role) values (gen_random_uuid(), $1) returning id`, [role]);
    if (code) await db.query(`insert into clinic_people.people(code, full_name, admin_id, department, status) values ($1,$2,$3,$4,'active')`, [code, name, r.rows[0].id, dept]); };
  for (const c of ['EMP-000001','EMP-000003','EMP-000005','EMP-000007','EMP-000008','EMP-000011']) await ins('nursing', c, 'n'+c, c==='EMP-000005'?'العلاج الطبيعي':'التمريض');
  await ins('financial_manager'); await ins('general_manager'); await ins('reception', 'EMP-000090', 'مازن', 'الاستقبال');
  const scopes = Array.from({length:19}, (_,i)=>'00001'+String(80+i)); 
  for (const c of ['EMP-000001','EMP-000003','EMP-000005','EMP-000007','EMP-000008','EMP-000011']) for (const s of scopes.concat(c==='EMP-000001'?['NUR-F61284']:[]))
    await db.query(`insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, fee_kind) values ($1,'x',$2,$3,'2027-12-31',20,'performed','service','none','proportional_revenue','تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-11-20','active','percent')`, [c, s, s==='NUR-F61284'?'2026-11-27':'2026-11-20']);
  const run = async (f, maker) => { let sql = fs.readFileSync(f, 'utf8'); if (maker) sql = sql.replace(/maker_user uuid := null;/, `maker_user uuid := (select user_id from public.admins where role='financial_manager');`);
    const out = await db.exec(sql); return out.filter(r => r.rows && r.rows.length).map(r => r.rows); };
  const u = await run('scripts/sql/nursing-contracts-urgent-2026-12-04.sql', true); const assert = require('node:assert/strict'); assert.deepEqual(u[1].filter(r=>r.result.startsWith('طلب')).map(r=>r.code+' '+r.scope), ['EMP-000003 NUR-F61284']); console.log('URGENT filed:', JSON.stringify(u[1].filter(r=>r.result.startsWith('طلب')).map(r=>r.code+' '+r.scope)), 'rows', u[1].length);
  const f = await run('scripts/sql/nursing-contracts-2026-12-04.sql', true); console.log('FULL:', JSON.stringify(f[0]), JSON.stringify(f[1].map(r=>r.code+' '+r.scope+' '+r.result.slice(0,12))));
  const t = await run('tests/nursing-contracts-live-rollback.sql'); assert.equal(t[t.length-1][0].passed, '7/7'); assert.equal(f[1].filter(r=>r.result.startsWith('طلب')).length, 5); console.log('TEST:', JSON.stringify(t[t.length-2]), JSON.stringify(t[t.length-1]));
  let e=null; try { await run('scripts/sql/nursing-contracts-2026-12-04.sql', false); } catch (x) { e = x.message; } assert.match(String(e), /maker_user/); console.log('PASS nursing contracts scripts (PGlite stand-ins)');
})().catch(e => { console.error('FAIL', e.message); process.exit(1); });
