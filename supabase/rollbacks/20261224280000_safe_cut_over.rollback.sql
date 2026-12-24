-- Rollback of 20261224280000_safe_cut_over.sql. Refused once a cut-over was done: its entries point at these rows. Anything that wrapped
-- clinic_finance.case_settle_amount after this file must be rolled back first.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ declare f text; def text; a text; b text; begin
  if to_regclass('clinic_finance.cut_overs') is null then raise exception 'الملف مش متطبّق'; end if;
  if exists (select 1 from clinic_finance.cut_overs) or exists (select 1 from clinic_finance.lines where account = '1198') then raise exception 'البداية الجديدة اتسجلت — الرجوع ممنوع'; end if;
  if pg_get_functiondef('clinic_finance.case_settle_amount(uuid)'::regprocedure) !~ 'before_cut_over' then raise exception 'فيه تعديل أحدث على حساب التسوية — ارجع عنه الأول'; end if;
  foreach f in array array['clinic_finance.cash_line_guard()', 'clinic_finance.ended_shift_entry_guard()'] loop
    def := pg_get_functiondef(f::regprocedure);
    if f like '%cash_line_guard%' then b := 'e.source<>''cash_case_settlement'''; a := 'e.source not in (''cash_case_settlement'',''cut_over_place'',''cut_over_rest'')';
    else b := '''treasury_transfer_out'',''treasury_binding'',''cash_case_settlement'''; a := b || ',''cut_over_place'',''cut_over_rest'''; end if;
    if (length(def) - length(replace(def, a, ''))) / length(a) <> 1 then raise exception 'الدالة % اتغيرت بعد الملف ده — راجع قبل الرجوع', f; end if;
    execute replace(def, a, b);
  end loop;
end $$;
drop function public.clinic_finance_cut_over(text, jsonb, uuid);
drop function clinic_finance.cut_over_state(uuid);
drop function clinic_finance.case_settle_amount(uuid);
alter function clinic_finance.case_settle_amount_before_cut_over(uuid) rename to case_settle_amount;
drop function clinic_finance.before_cut_over(uuid);
drop trigger cut_over_line_guard on clinic_finance.lines;
drop function clinic_finance.cut_over_line_guard();
drop function clinic_finance.cut_over_line(uuid);
drop table clinic_finance.cut_over_clears;
drop table clinic_finance.cut_overs;
delete from clinic_finance.account_config where code = '1198';
delete from clinic_finance.accounts where code = '1198';
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
