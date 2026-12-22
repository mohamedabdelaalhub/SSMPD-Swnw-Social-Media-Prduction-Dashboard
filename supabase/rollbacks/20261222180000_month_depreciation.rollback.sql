-- Exact rollback of 20261222180000_month_depreciation. Refused once a batch is pending or approved (its record would be lost).
begin;
set local lock_timeout = '5s';
do $$
declare s record;
begin
  if to_regclass('clinic_finance.depreciation_batches') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.depreciation_batches where status in ('pending', 'approved')) then
    raise exception 'فيه إهلاك شهر متبعت أو معتمد — الرجوع ممنوع'; end if;
  if position('month_depreciation wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if position('payload ? ''batch_id''' in pg_get_functiondef('clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure)) = 0 then
    raise exception 'قايمة الطلبات اتغيرت بعد الملف ده — راجع'; end if;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_month_depreciation() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  select * into strict s from clinic_finance.month_depreciation_saved_defs;
  execute s.def;
  drop trigger depreciation_batch_blocks_close on clinic_finance.periods;
  drop function clinic_finance.depreciation_batch_blocks_close();
  drop function public.clinic_finance_month_depreciation(text, jsonb);
  drop function clinic_finance.depreciation_batch_problem(uuid);
  drop function clinic_finance.depreciation_batch_row(clinic_finance.depreciation_batches, uuid);
  drop function clinic_finance.depreciation_month(date, uuid);
  drop table clinic_finance.depreciation_batch_lines;
  drop table clinic_finance.depreciation_batches;
  drop table clinic_finance.month_depreciation_saved_defs;
end $$;
notify pgrst, 'reload schema';
commit;
