-- «عقود الأطباء» shows EVERY contract (main chat 7, 2026-11-30, owner screenshot: «سارية + قيد الاعتماد (500)» = «الكل (500)»).
-- clinic_finance_snapshot returns doctor_contracts with «order by created_at desc limit 500», so on live (540 active + 1 rejected)
-- 40 older contracts never reached the screen and the chips counted the list, not the table. راجعت قرارات المالك.
--   * public.clinic_finance_doctor_contracts_all() — read only, same visibility as the snapshot (finance view + (reviewer OR
--     own OR active)); returns every visible contract (no 500 cap; safety cap 20000 with a 'truncated' flag) and the server's
--     own counts: total, by status, and doctors. The screen swaps the snapshot list for this one; the chips use these counts.
--   * Nothing else changes: the snapshot keeps its 500 list (other screens load the full one through the same call).
-- Rollback: supabase/rollbacks/20261130300000_doctor_contracts_all.rollback.sql
do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regprocedure('clinic_finance.allowed(text)') is null then raise exception 'عقود الأطباء غير موجودة'; end if;
  if to_regprocedure('public.clinic_finance_doctor_contracts_all()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
begin;
create function public.clinic_finance_doctor_contracts_all() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); reviewer boolean := clinic_finance.allowed('review'); n bigint; rows jsonb;
begin
  select count(*) into n from clinic_finance.doctor_contracts c where reviewer or c.created_by = me or c.status = 'active';
  select coalesce(jsonb_agg(x order by x->>'doctor_name', x->>'created_at' desc), '[]'::jsonb) into rows
    from (select to_jsonb(c) x from clinic_finance.doctor_contracts c where reviewer or c.created_by = me or c.status = 'active'
          order by c.created_at desc, c.id desc limit 20000) t;
  return jsonb_build_object('contracts', rows, 'total', n, 'truncated', n > 20000,
    'by_status', (select coalesce(jsonb_object_agg(status, k), '{}'::jsonb) from (select c.status, count(*) k from clinic_finance.doctor_contracts c
                   where reviewer or c.created_by = me or c.status = 'active' group by c.status) s),
    'doctors', (select count(distinct c.doctor_key) from clinic_finance.doctor_contracts c where reviewer or c.created_by = me or c.status = 'active'));
end $$;
revoke all on function public.clinic_finance_doctor_contracts_all() from public, anon;
grant execute on function public.clinic_finance_doctor_contracts_all() to authenticated;
commit;
