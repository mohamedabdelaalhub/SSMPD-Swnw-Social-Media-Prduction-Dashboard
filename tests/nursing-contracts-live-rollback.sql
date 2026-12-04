-- Live dry-run of scripts/sql/nursing-contracts-2026-12-04.sql (owner 2026-12-04: «كل الممرضين يتعمل لهم عقود خدمات منزلية …»).
-- ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept. The script body is copied verbatim (maker = the first
-- active primary financial_manager, Mahmoud). Then:
--   R) reception (Mazen) cannot file a contract request (refused);
--   S) the maker cannot approve his own requests (contract_review_batch refused);
--   T) a DIFFERENT reviewer (the first active primary general_manager, Shorouk) approves them all in one contract_review_batch;
--   U) every nurse now has an active NUR-F61284 and the full reference set; EMP-000003 resolves exactly ONE contract for
--      NUR-F61284 today through clinic_finance.doctor_contract_for_service (the check behind «حدد عقدًا واحدًا معتمدًا…»).
begin;
create temp table nc_res(n serial, step text, ok boolean, detail text);
create temp table nc_nurse(code text primary key, name text, why text);
create temp table nc_scope(scope text primary key, rate numeric, basis text, base_scope text, deduction text, refund_policy text, fee_kind text,
  valid_from date, valid_to date, reference text);
create temp table nc_count(phase text, code text, active_n int, pending_n int);
create temp table nc_out(n serial, code text, name text, scope text, terms text, result text);
grant select, insert on nc_res, nc_nurse, nc_scope, nc_count, nc_out to authenticated;
grant usage on sequence nc_res_n_seq, nc_out_n_seq to authenticated;
do $$ declare maker_user uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1);
  only_urgent boolean := false;   -- true = only NUR-F61284 for EMP-000003 (tonight's blocker)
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

do $t$
declare mz uuid := (select a.user_id from public.admins a join clinic_people.people p on p.admin_id = a.id where a.active and a.user_id is not null and a.role = 'reception' and p.full_name like 'مازن%' order by a.created_at limit 1);
  fm uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1); gm uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'general_manager' order by a.created_at limit 1);
  ids uuid[]; ok boolean; e text; today date := (now() at time zone 'Africa/Cairo')::date; n_ref int; bad int;
begin
  if mz is null then mz := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'reception' order by a.created_at limit 1); end if;
  select array_agg(c.id) into ids from clinic_finance.doctor_contracts c where c.status = 'pending' and c.created_at = now()
     and c.doctor_key in (select code from nc_nurse);
  insert into nc_res(step, ok, detail) values ('filed', coalesce(array_length(ids, 1), 0) > 0,
    coalesce(array_length(ids, 1), 0) || ' pending requests; errors: ' || (select count(*) from nc_out where result like 'error%'));
  -- R) reception refused
  perform set_config('request.jwt.claims', json_build_object('sub', mz, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mz::text, true); execute 'set local role authenticated';
  ok := false;
  begin
    perform public.clinic_finance_doctor_command('contract', jsonb_build_object('doctor_key', 'EMP-000003', 'doctor_name', 'x', 'scope', 'NUR-F61284',
      'from', today, 'to', today + 30, 'fee_kind', 'percent', 'rate', 20, 'basis', 'performed', 'base_scope', 'service', 'deduction', 'none',
      'refund_policy', 'proportional_revenue', 'reference', 'dry-run'), gen_random_uuid());
  exception when others then ok := true; e := sqlstate || ' ' || left(sqlerrm, 80); end;
  execute 'reset role';
  insert into nc_res(step, ok, detail) values ('R reception cannot file a contract', ok, coalesce(e, 'ALLOWED'));
  -- S) the maker cannot approve his own
  e := null; perform set_config('request.jwt.claims', json_build_object('sub', fm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', fm::text, true); execute 'set local role authenticated';
  ok := false;
  begin
    perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', to_jsonb(ids), 'approve', true, 'note', 'dry-run self'), gen_random_uuid());
  exception when others then ok := true; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into nc_res(step, ok, detail) values ('S maker cannot approve his own', ok and not exists (select 1 from clinic_finance.doctor_contracts where id = any(ids) and status = 'active'), coalesce(e, 'ALLOWED'));
  -- T) a different reviewer approves all
  e := null; perform set_config('request.jwt.claims', json_build_object('sub', gm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm::text, true); execute 'set local role authenticated';
  begin
    perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', to_jsonb(ids), 'approve', true, 'note', 'dry-run approve'), gen_random_uuid());
  exception when others then e := left(sqlerrm, 120); end;
  execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into nc_res(step, ok, detail) values ('T reviewer approves all', e is null and not exists (select 1 from clinic_finance.doctor_contracts where id = any(ids) and status <> 'active'),
    coalesce(e, (select count(*) from clinic_finance.doctor_contracts where id = any(ids) and status = 'active') || ' now active'));
  -- U) result
  select count(*) into n_ref from nc_scope;
  select count(*) into bad from nc_nurse n where (select count(distinct c.service_scope) from clinic_finance.doctor_contracts c
     where c.doctor_key = n.code and c.status = 'active' and today between c.valid_from and c.valid_to and c.service_scope in (select scope from nc_scope)) <> n_ref;
  insert into nc_res(step, ok, detail) values ('U every nurse has the full set', bad = 0 and n_ref = 20, n_ref || ' scopes; nurses short: ' || bad);
  insert into nc_res(step, ok, detail) values ('U EMP-000003 NUR-F61284 resolves one contract',
    (select count(*) from clinic_finance.doctor_contract_for_service('EMP-000003', 'NUR-F61284', null, null, today)) = 1,
    (select count(*) from clinic_finance.doctor_contract_for_service('EMP-000003', 'NUR-F61284', null, null, today)) || ' contract(s)');
  insert into nc_res(step, ok, detail) values ('U rates unchanged (20%)', not exists (select 1 from clinic_finance.doctor_contracts where id = any(ids) and rate <> 20), 'all new contracts 20%');
end $t$;
select phase, code, active_n, pending_n from nc_count order by code, phase desc;
select code, name, scope, terms, result from nc_out order by n;
select step, ok, detail from nc_res order by n;
select 'VERDICT' v, count(*) filter (where ok) || '/' || count(*) passed from nc_res;
rollback;
