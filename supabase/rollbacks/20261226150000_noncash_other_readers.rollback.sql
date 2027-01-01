-- Exact rollback of 20261226150000_noncash_other_readers: the two texts go back.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $patch$
declare q record; f regprocedure; d text; n int;
begin
  for q in select * from (values
    ('report_cash_closing', $a$      left join (select y.method, y.amount, y.shift_id sid from clinic_reception.payments y where y.shift_id is not null
                 union all
                 select y.method, y.amount, (select z.id from clinic_reception.shifts z where z.workspace_id = y.workspace_id
                     and z.finance_shift_id = clinic_finance.no_shift_payment_shift(y.created_by, y.created_at) order by z.id limit 1)
                   from clinic_reception.payments y where y.shift_id is null and y.method <> 'cash' and y.created_at >= p_from::timestamp at time zone 'Africa/Cairo') p on p.sid = sh.id
$a$, $b$      left join clinic_reception.payments p on p.shift_id = sh.id
$b$),
    ('clinic_finance_my_shift_collections', $a$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
        union all
        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.workspaces rw on rw.id=rp.workspace_id and rw.mode='live'
         where rp.shift_id is null and rp.method<>'cash' and rp.created_by=me and rp.created_at>=fs.opened_at and clinic_finance.no_shift_payment_shift(rp.created_by,rp.created_at)=fs.id
        union all
$a$, $b$        select rp.method,rp.amount from clinic_reception.payments rp join clinic_reception.shifts rs on rs.id=rp.shift_id where rs.finance_shift_id=fs.id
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
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
