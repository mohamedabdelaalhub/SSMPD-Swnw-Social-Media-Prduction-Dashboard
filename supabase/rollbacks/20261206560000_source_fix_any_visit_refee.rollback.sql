-- Rollback of 20261206560000_source_fix_any_visit_refee.sql: «تصحيح المصدر» goes back to the 20261202210000 function (unknown-only list,
-- source change only). Fee corrections already posted stay: they are normal reception journal entries (their rows stay readable in
-- clinic_reception.source_fix_fees, kept on purpose).
begin;
drop function if exists public.clinic_reception_source_fix(uuid, text, jsonb);
drop function if exists clinic_reception.source_fix_list_all(uuid, jsonb);
alter function clinic_reception.source_fix_before_refee(uuid, text, jsonb) set schema public;
alter function public.source_fix_before_refee(uuid, text, jsonb) rename to clinic_reception_source_fix;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;
commit;
