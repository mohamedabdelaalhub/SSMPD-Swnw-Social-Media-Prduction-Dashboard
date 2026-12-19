-- Exact rollback of 20261219240000_intermediate_last_ended: restores the saved body of public.clinic_finance_intermediate_holder()
-- (without `last_ended_at`) and drops the saved-body table. Read-only function; no data touched.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare d text;
begin
  if to_regclass('clinic_finance.inter_last_ended_saved') is null then raise exception 'الملف 20261219240000 مش متطبّق'; end if;
  select def into d from clinic_finance.inter_last_ended_saved where name = 'intermediate_holder'; execute d;
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;
drop table clinic_finance.inter_last_ended_saved;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
