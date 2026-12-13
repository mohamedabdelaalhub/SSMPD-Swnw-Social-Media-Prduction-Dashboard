-- APPLY (after 20261213980000 is applied, the owner created the login «تجربة اختبار» and the test patient was registered) — flags the
-- test admin and the test patient «تجريبي» so the main reports skip them. Each must be found EXACTLY once by name, else nothing is done.
-- Patient name looked for: «مريض تجربة اختبار» (live Sono reception workspace). Admin name: «تجربة اختبار».
begin;
set local lock_timeout = '5s';
do $$
declare ws uuid; who uuid; adm uuid; pat uuid; n int;
begin
  if to_regprocedure('clinic_finance.is_test(text,text)') is null then raise exception 'طبّق 20261213980000 الأول'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select id into who from public.admins where active and role = 'super_admin' order by created_at limit 1;
  select count(*) into n from public.admins where btrim(name) = 'تجربة اختبار';
  if n <> 1 then raise exception 'المستخدم «تجربة اختبار» لازم يبقى موجود مرة واحدة (لقيته % مرة)', n; end if;
  select id into adm from public.admins where btrim(name) = 'تجربة اختبار';
  select count(*) into n from clinic_reception.patients where workspace_id = ws and btrim(name) = 'مريض تجربة اختبار';
  if n <> 1 then raise exception 'المريض «مريض تجربة اختبار» لازم يبقى موجود مرة واحدة (لقيته % مرة)', n; end if;
  select id into pat from clinic_reception.patients where workspace_id = ws and btrim(name) = 'مريض تجربة اختبار';
  insert into clinic_finance.test_flags(record_type, record_key, label, reason, flagged_by) values
    ('admin', adm::text, 'تجربة اختبار', 'حساب تجربة للاختبارات الحية (اجتماع 2026-12-13)', who),
    ('patient', pat::text, 'مريض تجربة اختبار', 'مريض تجربة للاختبارات الحية (اجتماع 2026-12-13)', who);
end $$;
select record_type, left(record_key, 8) k, label from clinic_finance.test_flags where record_type in ('patient', 'admin') and unflagged_at is null;
commit;
