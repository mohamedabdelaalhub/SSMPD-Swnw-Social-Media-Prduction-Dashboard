-- Rollback of 20261224280000_safe_cut_over.sql. Refused once a cut-over was done: its entries point at these rows. Anything that wrapped
-- clinic_finance.case_settle_amount after this file must be rolled back first.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare r record; begin
  if to_regclass('clinic_finance.cut_overs') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cut_overs) or exists (select 1 from clinic_finance.lines where account = '1198') then raise exception 'البداية الجديدة اتسجلت — الرجوع ممنوع'; end if;
  if pg_get_functiondef('clinic_finance.case_settle_amount(uuid)'::regprocedure) !~ 'before_cut_over' then raise exception 'فيه تعديل أحدث على حساب التسوية — ارجع عنه الأول'; end if;
  for r in select * from clinic_finance.cut_over_saved_defs loop
    if md5(pg_get_functiondef(r.sig::regprocedure)) is distinct from r.new_md5 then raise exception 'الدالة % اتغيرت بعد الملف ده — ارجع عن الأحدث الأول', r.sig; end if;
    execute r.def;
  end loop;
end $$;
drop trigger level_after_cut_over on clinic_finance.safe_levels;
drop function clinic_finance.level_after_cut_over();
drop function public.clinic_finance_cut_over(text, jsonb, uuid);
drop function clinic_finance.cut_over_state(uuid);
drop function clinic_finance.cut_over_account_ok(text);
drop function clinic_finance.case_settle_amount(uuid);
alter function clinic_finance.case_settle_amount_before_cut_over(uuid) rename to case_settle_amount;
drop function clinic_finance.before_cut_over(uuid);
drop trigger cut_over_line_guard on clinic_finance.lines;
drop function clinic_finance.cut_over_line_guard();
drop function clinic_finance.cut_over_line(uuid);
drop table clinic_finance.cut_over_clears;
drop table clinic_finance.cut_over_counts;
drop table clinic_finance.cut_over_saved_defs;
drop table clinic_finance.cut_overs;
delete from clinic_finance.account_config where code = '1198';
delete from clinic_finance.accounts where code = '1198';
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
