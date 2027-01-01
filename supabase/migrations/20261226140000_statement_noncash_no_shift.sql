-- «كشف الخزينة» ← «تحصيلات غير نقدية»: a receipt recorded without a drawer shift (InstaPay, wallet, bank: payments.shift_id is null) was left out, because
-- the section reached the drawer only through payments.shift_id. The accounts were right all the time; only this list and its totals were short.
-- Now such a receipt belongs to the shift of the person who recorded it, by the rule the shift report already uses
-- (clinic_finance.no_shift_payment_shift, 20261222090000): the person's shift that covers the moment, an ordinary drawer before the main safe, then the
-- latest opened. One shift, so one drawer. A receipt recorded by someone without a shift at that moment stays out, as before.
-- «ملخص الفترة», Excel and the print read the same section, so they follow. A receipt that has a shift (cash, card) is reached as before.
-- One join changes in one function. No table, balance, entry, grant or access changes, and payments.shift_id is not filled in.
-- Rollback: supabase/rollbacks/20261226140000_statement_noncash_no_shift.rollback.sql - live dry-run: tests/statement-noncash-no-shift-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $patch$
declare f regprocedure; d text; n int; a text := $a$        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
$a$; b text := $b$        join clinic_finance.shifts fs on fs.id = case when p.shift_id is null then clinic_finance.no_shift_payment_shift(p.created_by, p.created_at)
          else (select rs.finance_shift_id from clinic_reception.shifts rs where rs.id = p.shift_id) end
$b$;
begin
  if to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') is null then raise exception 'طبّق 20261222090000 (إيصال من غير وردية لوردية واحدة) الأول'; end if;
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
  execute replace(d, a, b);
end $patch$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
