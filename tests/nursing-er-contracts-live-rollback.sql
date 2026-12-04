-- Live dry-run of scripts/sql/nursing-er-contracts-2026-12-04.sql. ONE transaction ending in ROLLBACK, run as postgres. The body is
-- copied verbatim (maker = the first active primary financial_manager). Then: the maker cannot approve his own; the general manager
-- approves them all; every nurse has the 17 scopes active today at the SAME terms as her 0000180 contract; nothing else changed.
begin;
create temp table er_res(n serial, step text, ok boolean, detail text);
create temp table er_nurse(code text primary key, name text);
create temp table er_count(phase text, code text, n int);
create temp table er_out(n serial, code text, name text, scope text, sname text, result text);
grant select, insert on er_res, er_nurse, er_count, er_out to authenticated; grant usage on sequence er_res_n_seq, er_out_n_seq to authenticated;
do $$ declare maker_user uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1);
  today date := (now() at time zone 'Africa/Cairo')::date; x record; res text; tpl record;
begin
  if maker_user is null then raise exception 'حدد حساب مسؤول الحسابات (maker_user)'; end if;
  -- nurses: linked login role nursing / head_nursing (primary or extra), active / on_leave, classified (HR chat + owner 2026-12-04)
  insert into er_nurse(code, name)
  select p.code, p.full_name from clinic_people.people p join public.admins a on a.id = p.admin_id
   where a.active and p.status in ('active', 'on_leave') and p.kind <> 'unclassified' and p.code like 'EMP-%'
     and (a.role in ('nursing', 'head_nursing') or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role in ('nursing', 'head_nursing')));
  -- terms = the existing in-clinic «بواسطة التمريض» nurse contracts (0000180 غيار كبير بواسطة تمريض, EMP-000001 first): «المتبع مع التمريض»
  select c.rate, c.basis, c.base_scope, c.deduction, c.refund_policy, c.fee_kind, c.valid_to into tpl
    from clinic_finance.doctor_contracts c where c.service_scope = '0000180' and c.status = 'active' order by (c.doctor_key = 'EMP-000001') desc, c.created_at limit 1;
  if tpl.rate is null or tpl.rate <> 20 or tpl.basis <> 'performed' or tpl.base_scope <> 'service' or tpl.deduction <> 'none' then
    raise exception 'شروط عقود التمريض الحالية مش زي المتوقع (20%% performed service none) — راجع قبل التسجيل';
  end if;
  insert into er_count(phase, code, n) select 'before', n.code, (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status in ('active', 'pending') and c.service_scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) from er_nurse n;
  for x in
    select n.code, n.name, s.code scope, s.name sname,
           case when exists (select 1 from clinic_finance.doctor_contracts e where e.doctor_key = n.code and e.service_scope = s.code and e.status in ('active', 'pending') and e.valid_to >= today)
                then 'skip: موجود قبل كده (فعّال أو مستني)' end pre
      from er_nurse n cross join (select distinct on (sv.code) sv.code, sv.name from clinic_reception.services sv
                                   where sv.code in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251') order by sv.code) s
     order by n.code, s.code
  loop
    res := x.pre;
    if res is null then
      perform set_config('request.jwt.claims', json_build_object('sub', maker_user, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', maker_user::text, true);
      execute 'set local role authenticated';
      begin
        perform public.clinic_finance_doctor_command('contract', jsonb_build_object('doctor_key', x.code, 'doctor_name', x.name, 'scope', x.scope,
          'from', today, 'to', tpl.valid_to, 'fee_kind', tpl.fee_kind, 'rate', tpl.rate, 'basis', tpl.basis, 'base_scope', tpl.base_scope,
          'deduction', tpl.deduction, 'refund_policy', tpl.refund_policy, 'reference', 'طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04',
          'note', 'قرار المالك 2026-12-04: «موافق: ٢٠٪ للطوارئ … اتأكد ان ده المتبع مع التمريض» — نفس شروط عقود «بواسطة التمريض»'), gen_random_uuid());
        res := 'طلب اتسجّل — مستني الاعتماد';
      exception when others then res := 'error: ' || sqlerrm; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into er_out(code, name, scope, sname, result) values (x.code, x.name, x.scope, x.sname, res);
  end loop;
  insert into er_count(phase, code, n) select 'after', n.code, (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status in ('active', 'pending') and c.service_scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) from er_nurse n;
  -- new nurses get them too, once the automatic nurse contracts (20261205250000) are applied
  if to_regclass('clinic_finance.nurse_contract_template') is not null then
    insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference, updated_by)
    select s, tpl.rate, tpl.basis, tpl.base_scope, tpl.deduction, tpl.refund_policy, tpl.fee_kind, tpl.valid_to, 'طوارئ بواسطة التمريض — 20% — قرار المالك 2026-12-04', (select id from public.admins where user_id = maker_user)
      from unnest(array['0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251']) s on conflict (scope) do nothing;
  end if;
end $$;

do $t$
declare fm uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1); gm uuid := (select a.user_id from public.admins a where a.active and a.user_id is not null and a.role = 'general_manager' order by a.created_at limit 1); ids uuid[]; ok boolean; e text; bad int; nn int;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  select array_agg(c.id) into ids from clinic_finance.doctor_contracts c where c.status = 'pending' and c.created_at = now() and c.service_scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251');
  select count(*) into nn from er_nurse;
  insert into er_res(step, ok, detail) values ('filed', coalesce(array_length(ids, 1), 0) = nn * 49 - (select count(*) from er_out where result like 'skip%'),
    coalesce(array_length(ids, 1), 0) || ' pending for ' || nn || ' nurses; errors ' || (select count(*) from er_out where result like 'error%'));
  perform set_config('request.jwt.claims', json_build_object('sub', fm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm::text, true);
  execute 'set local role authenticated'; ok := false;
  begin perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', to_jsonb(ids), 'approve', true, 'note', 'dry-run self'), gen_random_uuid());
  exception when others then ok := true; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into er_res(step, ok, detail) values ('maker cannot approve his own', ok, coalesce(e, 'ALLOWED'));
  e := null; perform set_config('request.jwt.claims', json_build_object('sub', gm, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', to_jsonb(ids), 'approve', true, 'note', 'dry-run approve'), gen_random_uuid());
  exception when others then e := left(sqlerrm, 120); end;
  execute 'reset role'; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into er_res(step, ok, detail) values ('general manager approves all', e is null and not exists (select 1 from clinic_finance.doctor_contracts where id = any(ids) and status <> 'active'), coalesce(e, 'ok'));
  select count(*) into bad from clinic_finance.doctor_contracts c join clinic_finance.doctor_contracts r on r.doctor_key = c.doctor_key and r.service_scope = '0000180' and r.status = 'active'
   where c.id = any(ids) and (c.rate, c.basis, c.base_scope, c.deduction, c.refund_policy, c.fee_kind, c.valid_to) is distinct from (r.rate, r.basis, r.base_scope, r.deduction, r.refund_policy, r.fee_kind, r.valid_to);
  insert into er_res(step, ok, detail) values ('same terms as the nurse''s own 0000180 contract', bad = 0, bad || ' differ');
  select count(*) into bad from er_nurse n where (select count(distinct c.service_scope) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status = 'active'
     and today between c.valid_from and c.valid_to and c.service_scope in ('0000167', '0000168', '0000169', '0000170', '0000171', '0000172', '0000173', '0000174', '0000175', '0000177', '0000186', '0000199', '0000200', '0000207', '0000208', '0000210', '0000211', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000226', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) <> 49;
  insert into er_res(step, ok, detail) values ('every nurse has the 49 active', bad = 0, 'nurses short: ' || bad);
  insert into er_res(step, ok, detail) values ('0000172 resolves one contract per nurse', not exists (select 1 from er_nurse n where (select count(*) from clinic_finance.doctor_contract_for_service(n.code, '0000172', null, null, today)) <> 1), 'doctor_contract_for_service');
end $t$;
select phase, code, n from er_count order by code, phase desc;
select step, ok, detail from er_res order by n;
select 'VERDICT' v, count(*) filter (where ok) || '/' || count(*) passed, bool_and(ok) all_ok from er_res;
rollback;
