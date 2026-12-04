-- Owner 2026-12-04 ~20:45Z: «يا سيدي كل الممرضين يتعمل لهم عقود خدمات منزلية ويتعمل لهم عقود خدمات تمريض».
-- URGENT PART ONLY: NUR-F61284 (home-nursing visit fee) for EMP-000003 شهد مختار, so reception can save her home visit tonight.
-- Filed as NORMAL contract requests (maker-checker), like the 2026-11-20 set itself (made by the super admin, approved by the GM):
-- nothing becomes active here; a DIFFERENT finance account approves them in «الحسابات ← الأطباء» (one by one or «اعتماد الكل»).
-- Terms are copied from the live reference contract of each scope (EMP-000001 first): 20%, performed, service, no deduction,
-- proportional_revenue, same dates (NUR-F61284: 2026-11-27 .. 2027-12-31), same reference. No new rate is invented.
-- Nurses = active HR people (EMP-) with the nursing / head_nursing role (primary or extra) or in the «التمريض» department.
-- The 20-scope set already covers the in-clinic nursing services of الطوارئ / الكيماوي «بواسطة التمريض» (owner 2026-11-20).
-- RE-RUN SAFE: a scope the nurse already has (active or pending) prints «skip».
-- Default = DRY-RUN: ends in ROLLBACK. The main chat sets maker_user and changes the last line to COMMIT.
begin;
set local lock_timeout = '5s';
create temp table nc_nurse(code text primary key, name text, why text);
create temp table nc_scope(scope text primary key, rate numeric, basis text, base_scope text, deduction text, refund_policy text, fee_kind text,
  valid_from date, valid_to date, reference text);
create temp table nc_count(phase text, code text, active_n int, pending_n int);
create temp table nc_out(n serial, code text, name text, scope text, terms text, result text);
do $$ declare maker_user uuid := null; -- << auth.users id of the finance account that files the requests (the main chat fills it);
  only_urgent boolean := true;   -- true = only NUR-F61284 for EMP-000003 (tonight's blocker)
  today date := (now() at time zone 'Africa/Cairo')::date; x record; res text;
begin
  if maker_user is null then raise exception 'حدد حساب مسؤول الحسابات (maker_user)'; end if;
  -- nurses = active HR people with the nursing / head_nursing role (primary or extra) or in the nursing department
  insert into nc_nurse(code, name, why)
  select p.code, p.full_name,
         concat_ws(' + ', case when a.role in ('nursing', 'head_nursing') then 'role ' || a.role end,
                   case when exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('nursing', 'head_nursing')) then 'extra nursing role' end,
                   case when p.department = 'التمريض' then 'قسم التمريض' end)
    from clinic_people.people p left join public.admins a on a.id = p.admin_id
   where p.status = 'active' and p.code like 'EMP-%' and (p.end_date is null or p.end_date >= today)
     and (a.role in ('nursing', 'head_nursing') or p.department = 'التمريض'
          or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('nursing', 'head_nursing')));
  -- the reference set: every scope that has an active «تمريض منزلي — ممرض/ة لوحده 20%» contract (owner 2026-11-20), with its terms
  insert into nc_scope(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_from, valid_to, reference)
  select distinct on (c.service_scope) c.service_scope, c.rate, c.basis, c.base_scope, c.deduction, c.refund_policy, c.fee_kind,
         c.valid_from, c.valid_to, c.reference
    from clinic_finance.doctor_contracts c
   where c.status = 'active' and c.reference like 'تمريض منزلي — ممرض/ة لوحده 20%%' and c.valid_to >= today
   order by c.service_scope, (c.doctor_key = 'EMP-000001') desc, c.created_at;
  insert into nc_count(phase, code, active_n, pending_n)
  select 'before', n.code,
         (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status = 'active' and c.reference like 'تمريض منزلي%%'),
         (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status = 'pending' and c.reference like 'تمريض منزلي%%')
    from nc_nurse n;
  for x in
    select n.code, n.name, s.*,
           case when exists (select 1 from clinic_finance.doctor_contracts e where e.doctor_key = n.code and e.service_scope = s.scope
                              and e.status in ('active', 'pending') and e.valid_to >= today)
                then 'skip: موجود قبل كده (فعّال أو مستني)' end pre
      from nc_nurse n cross join nc_scope s
     where not only_urgent or (n.code = 'EMP-000003' and s.scope = 'NUR-F61284')
     order by n.code, s.scope
  loop
    res := x.pre;
    if res is null then
      perform set_config('request.jwt.claims', json_build_object('sub', maker_user, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', maker_user::text, true);
      execute 'set local role authenticated';
      begin
        perform public.clinic_finance_doctor_command('contract', jsonb_build_object('doctor_key', x.code, 'doctor_name', x.name,
          'scope', x.scope, 'from', x.valid_from, 'to', x.valid_to, 'fee_kind', x.fee_kind, 'rate', x.rate, 'basis', x.basis,
          'base_scope', x.base_scope, 'deduction', x.deduction, 'refund_policy', x.refund_policy, 'reference', x.reference,
          'note', 'قرار المالك 2026-12-04: «كل الممرضين يتعمل لهم عقود خدمات منزلية ويتعمل لهم عقود خدمات تمريض» — نفس شروط باقي الممرضين'),
          gen_random_uuid());
        res := 'طلب اتسجّل — مستني الاعتماد';
      exception when others then res := 'error: ' || sqlerrm; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into nc_out(code, name, scope, terms, result) values (x.code, x.name, x.scope,
      x.rate::numeric(6,2) || '% ' || x.basis || ' من ' || x.valid_from || ' لـ ' || x.valid_to, res);
  end loop;
  insert into nc_count(phase, code, active_n, pending_n)
  select 'after', n.code,
         (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status = 'active' and c.reference like 'تمريض منزلي%%'),
         (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status = 'pending' and c.reference like 'تمريض منزلي%%')
    from nc_nurse n;
end $$;
select phase, code, active_n, pending_n from nc_count order by code, phase desc;   -- per-nurse before / after
select code, name, scope, terms, result from nc_out order by n;
rollback; -- << COMMIT only after the owner approves; then a second finance account approves the pending requests
