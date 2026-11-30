-- «عقود الأطباء» — the redesigned tab's numbers + the owner's «تجريبي» doctors hidden (main chat 7, 2026-11-30; owner «موافق على تصور
-- العقود»; owner chose «علامة تجريبي، نخفيه بس علشان ممكن نحتاج نرجعه» — flag 8bc03050 on EMP-000059 set by the main chat). راجعت قرارات المالك.
-- 20261130300000 (live since 17:06Z) stays as it is; this file replaces public.clinic_finance_doctor_contracts_all() in place:
--   * same visibility and the same 'contracts' / 'total' / 'by_status' / 'doctors' / 'truncated' keys (the screens already read them);
--   * new counts: doctors_active, active_now (active, not ended, valid today or later), ending_30 (active_now ending within 30 days),
--     'today' (Cairo);
--   * doctors with an ACTIVE «تجريبي» flag (clinic_finance.test_flags record_type 'doctor_key', unflagged_at and deleted_at null) are
--     left out of the list and every count and returned in 'test_keys' so the screens hide them too. Nothing is deleted or ended;
--     removing the flag (clinic_finance_test_unflag) brings the doctor back at once.
-- Rollback: supabase/rollbacks/20261130310000_doctor_contracts_all_v2.rollback.sql (back to the 20261130300000 body)
do $$ begin
  if to_regprocedure('public.clinic_finance_doctor_contracts_all()') is null then raise exception 'طبّق 20261130300000_doctor_contracts_all الأول'; end if;
  if to_regclass('clinic_finance.test_flags') is null then raise exception 'طبّق «حذف سجل تجريبي» (20261109130000) الأول'; end if;
  if pg_get_functiondef('public.clinic_finance_doctor_contracts_all()'::regprocedure) like '%test_keys%' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
begin;
create or replace function public.clinic_finance_doctor_contracts_all() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); reviewer boolean := clinic_finance.allowed('review');
  today date := (now() at time zone 'Africa/Cairo')::date; tk text[]; rows jsonb; r jsonb;
begin
  select coalesce(array_agg(distinct f.record_key), '{}') into tk from clinic_finance.test_flags f
   where f.record_type = 'doctor_key' and f.unflagged_at is null and f.deleted_at is null;
  with v as (select c.* from clinic_finance.doctor_contracts c
              where (reviewer or c.created_by = me or c.status = 'active') and not (c.doctor_key = any (tk)))
  select jsonb_build_object(
    'total', (select count(*) from v),
    'by_status', (select coalesce(jsonb_object_agg(status, k), '{}'::jsonb) from (select status, count(*) k from v group by status) s),
    'doctors', (select count(distinct doctor_key) from v),
    'doctors_active', (select count(distinct doctor_key) from v where status = 'active' and ended_at is null and valid_to >= today),
    'active_now', (select count(*) from v where status = 'active' and ended_at is null and valid_to >= today),
    'ending_30', (select count(*) from v where status = 'active' and ended_at is null and valid_to between today and today + 30),
    'today', today) into r;
  select coalesce(jsonb_agg(x order by x->>'doctor_name', x->>'created_at' desc), '[]'::jsonb) into rows
    from (select to_jsonb(c) x from clinic_finance.doctor_contracts c
           where (reviewer or c.created_by = me or c.status = 'active') and not (c.doctor_key = any (tk))
           order by c.created_at desc, c.id desc limit 20000) t;
  return r || jsonb_build_object('contracts', rows, 'truncated', (r->>'total')::bigint > 20000, 'test_keys', to_jsonb(tk));
end $$;
revoke all on function public.clinic_finance_doctor_contracts_all() from public, anon;
grant execute on function public.clinic_finance_doctor_contracts_all() to authenticated;
commit;
