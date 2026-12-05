-- OBSOLETE — DO NOT RUN (owner 2026-12-04, relayed by main chat 7): «بيعملها دكتور الطواري والتمريض / النسب بتاعتهم ٢٠٪ منها لو
-- خدمات خارجي / لو داخل المركز مش بياخدوا نسب عليها» and «التمريض مش بياخذ اي نسب علي خدمات تحدث داخل المركز ولكن بياخد من خدمات
-- تحدث منزلية». Casts / splints / bandages / removals get NO nurse contracts. Kept only as the record of what was proposed (rule 11);
-- the guard below now refuses every run, whatever owner_approved says.
-- FOLLOW-UP (NOT APPROVED YET): nurses 20% on 32 more ER services — casts, splints, bandages, tapes, removing casts / stitches.
-- The first 17 ER services were filed on live from scripts/sql/nursing-er-contracts-2026-12-04.sql (2026-12-04, 102 pending).
-- These 32 wait for the owner's answer to «مين بيعمل الجبس والجبائر والأربطة؟». The script REFUSES to run until owner_approved is set
-- to true by the main chat. Same mechanics as the first script: terms copied from the live 0000180 «بواسطة التمريض» contract (refused
-- if they differ), normal pending requests (maker-checker), re-run safe; if the automatic nurse contracts (20261205250000) are applied,
-- the 32 scopes are also added to the nurses' template.
-- Services: removals 0000212 فك الجبس, 0000213 فك غرز; bandages / tapes 0000208, 0000216, 0000222, 0000225;
--   casts / splints 0000217–0000221, 0000223, 0000224, 0000227, 0000228, 0000231, 0000232, 0000234–0000237, 0000239, 0000240,
--   0000243–0000251.
-- Default = DRY-RUN: ends in ROLLBACK.
begin;
set local lock_timeout = '5s';
create temp table er_nurse(code text primary key, name text);
create temp table er_count(phase text, code text, n int);
create temp table er_out(n serial, code text, name text, scope text, sname text, result text);
do $$ declare owner_approved boolean := false; -- << the main chat sets true ONLY after the owner approves THESE 32 services
  maker_user uuid := null; -- << auth.users id of the finance account that files the requests (the main chat fills it);
  today date := (now() at time zone 'Africa/Cairo')::date; x record; res text; tpl record;
begin
  raise exception 'ملف ملغي بقرار المالك 2026-12-04: الجبس والجبائر والأربطة مفيش عليها نسبة للتمريض — الملف ده مش بيشتغل';
  if not owner_approved then raise exception 'المالك لسه ما وافقش على الجبس والجبائر والأربطة — الملف ده مش هيشتغل'; end if;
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
  insert into er_count(phase, code, n) select 'before', n.code, (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status in ('active', 'pending') and c.service_scope in ('0000208', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) from er_nurse n;
  for x in
    select n.code, n.name, s.code scope, s.name sname,
           case when exists (select 1 from clinic_finance.doctor_contracts e where e.doctor_key = n.code and e.service_scope = s.code and e.status in ('active', 'pending') and e.valid_to >= today)
                then 'skip: موجود قبل كده (فعّال أو مستني)' end pre
      from er_nurse n cross join (select distinct on (sv.code) sv.code, sv.name from clinic_reception.services sv
                                   where sv.code in ('0000208', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251') order by sv.code) s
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
          'deduction', tpl.deduction, 'refund_policy', tpl.refund_policy, 'reference', 'جبس وجبائر وأربطة بواسطة التمريض — 20% — قرار المالك',
          'note', 'متابعة لعقود طوارئ التمريض (2026-12-04) — الجبس والجبائر والأربطة بعد موافقة المالك — نفس شروط عقود «بواسطة التمريض»'), gen_random_uuid());
        res := 'طلب اتسجّل — مستني الاعتماد';
      exception when others then res := 'error: ' || sqlerrm; end;
      execute 'reset role';
      perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into er_out(code, name, scope, sname, result) values (x.code, x.name, x.scope, x.sname, res);
  end loop;
  insert into er_count(phase, code, n) select 'after', n.code, (select count(*) from clinic_finance.doctor_contracts c where c.doctor_key = n.code and c.status in ('active', 'pending') and c.service_scope in ('0000208', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251')) from er_nurse n;
  -- new nurses get them too, once the automatic nurse contracts (20261205250000) are applied
  if to_regclass('clinic_finance.nurse_contract_template') is not null then
    insert into clinic_finance.nurse_contract_template(scope, rate, basis, base_scope, deduction, refund_policy, fee_kind, valid_to, reference, updated_by)
    select s, tpl.rate, tpl.basis, tpl.base_scope, tpl.deduction, tpl.refund_policy, tpl.fee_kind, tpl.valid_to, 'جبس وجبائر وأربطة بواسطة التمريض — 20% — قرار المالك', (select id from public.admins where user_id = maker_user)
      from unnest(array['0000208', '0000212', '0000213', '0000216', '0000217', '0000218', '0000219', '0000220', '0000221', '0000222', '0000223', '0000224', '0000225', '0000227', '0000228', '0000231', '0000232', '0000234', '0000235', '0000236', '0000237', '0000239', '0000240', '0000243', '0000244', '0000245', '0000246', '0000247', '0000248', '0000249', '0000250', '0000251']) s on conflict (scope) do nothing;
  end if;
end $$;
select phase, code, n from er_count order by code, phase desc;
select code, name, scope, sname, result from er_out order by n;
rollback; -- << COMMIT only after the owner approves; then a second finance account approves the pending requests
