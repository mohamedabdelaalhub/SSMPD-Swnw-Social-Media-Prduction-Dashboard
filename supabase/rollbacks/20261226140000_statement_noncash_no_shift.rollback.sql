-- Exact rollback of 20261226140000_statement_noncash_no_shift: the one join goes back to its text.
begin;
set local lock_timeout = '5s';
-- >>> rollback >>>
do $patch$
declare f regprocedure; d text; n int; a text := $a$        join clinic_finance.shifts fs on fs.id = case when p.shift_id is null then clinic_finance.no_shift_payment_shift(p.created_by, p.created_at)
          else (select rs.finance_shift_id from clinic_reception.shifts rs where rs.id = p.shift_id) end
$a$; b text := $b$        join clinic_reception.shifts rs on rs.id = p.shift_id
        join clinic_finance.shifts fs on fs.id = rs.finance_shift_id
$b$;
begin
  -- the body sits behind the read-only wall (ro_inner, 20261218610000) or, without the wall, in public: found by its text, exactly one
  select count(*), min(p.oid::regprocedure::text)::regprocedure into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('ro_inner', 'public') and p.proname = 'clinic_finance_account_statement' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'نقطة التعديل في كشف الخزينة لقيتها % مرة بدل 1 — مفيش حاجة اتطبقت', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة التعديل متكررة في كشف الخزينة — مفيش حاجة اتطبقت'; end if;
  execute replace(d, a, b);
end $patch$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
