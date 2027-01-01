-- The same gap as 20261226140000 (the treasury statement), in the two other places that reached the receipts only through payments.shift_id:
--   * report_cash_closing («الإقفال اليومي للخزنة» in the reports, and the payment-method chart that reads it): its InstaPay / wallet and bank columns
--   * clinic_finance_my_shift_collections («اللي حصّلته في ورديتك»): the cashier's own open shift
-- A non-cash receipt without a drawer shift now counts on the shift of the person who recorded it, by the rule the shift report already uses
-- (clinic_finance.no_shift_payment_shift, 20261222090000), so on one shift only. Recorded by someone without a shift: stays out, as before.
-- Expected, counted and difference are cash and are not touched. No table, entry, balance, grant or access changes; payments.shift_id is not filled in.
-- Does not need 20261226140000 and can be applied before or after it.
-- Rollback: supabase/rollbacks/20261226150000_noncash_other_readers.rollback.sql - live dry-run: tests/noncash-other-readers-live-rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body >>>
do $patch$
declare q record; f regprocedure; d text; n int;
begin
  if to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') is null then raise exception 'طبّق 20261222090000 (إيصال من غير وردية لوردية واحدة) الأول'; end if;
  for q in select * from (values
    ('report_cash_closing', $a$      left join clinic_reception.payments p on p.shift_id = sh.id
$a$, $b$      left join (select y.method, y.amount, y.shift_id sid from clinic_reception.payments y where y.shift_id is not null
                 union all
                 select y.method, y.amount, (select z.id from clinic_reception.shifts z where z.workspace_id = y.workspace_id
                     and z.finance_shift_id = clinic_finance.no_shift_payment_shift(y.created_by, y.created_at) order by z.id limit 1)
                   from clinic_reception.payments y where y.shift_id is null and y.method <> 'cash' and y.created_at >= p_from::timestamp at time zone 'Africa/Cairo') p on p.sid = sh.id
$b$),
    ('clinic_finance_my_shift_collections', $a$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
$a$, $b$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.workspaces rw on rw.id=rp.workspace_id and rw.mode='live'
         where rp.shift_id is null and rp.method<>'cash' and rp.created_by=me and rp.created_at>=fs.opened_at and clinic_finance.no_shift_payment_shift(rp.created_by,rp.created_at)=fs.id
        union all
$b$)) t(fn, old_, new_) loop
    -- found by its text, exactly one, in public or behind the read-only wall (ro_inner)
    select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('ro_inner', 'public') and p.proname = q.fn and position(q.old_ in p.prosrc) > 0;
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', q.fn, n; end if;
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, q.old_, ''))) / length(q.old_) <> 1 then raise exception 'نقطة التعديل متكررة في % — مفيش حاجة اتطبقت', q.fn; end if;
    execute replace(d, q.old_, q.new_);
  end loop;
end $patch$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
