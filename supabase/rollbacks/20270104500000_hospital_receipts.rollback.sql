-- Rollback of 20270104500000_hospital_receipts: the amount, the cancelling and the number of a receipt are again taken without a question.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.case_file_act$',
       $a$t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if exists (select 1 from case_file.payments$a$,
       $b$t := hospital.need(p->>'receipt', 1, 60, 'اكتب رقم الإيصال');
      if v <> z.amount and (p->>'differs') is distinct from 'true' then raise exception 'المبلغ المستلم غير المطلوب (%). راجع الرقم، أو أكّد أنه صحيح', to_char(z.amount, 'FM999,999,990.##'); end if;
      if exists (select 1 from case_file.payments$b$),
      (2, '^public\.case_file_act$',
       $a$      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled'$a$,
       $b$      if p_action = 'void' and z.received_by = me and (select receipt_second from case_file.branches where branch_id = p_branch) then raise exception 'يلغي الإيصال شخص غير من سجّله' using errcode = '42501'; end if;
      t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب الإلغاء');
      update case_file.payments set state = 'cancelled'$b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;$a$,
       $b$      if exists (select 1 from hospital.charges c where c.branch_id = p_branch and c.paid_at is not null and c.receipt_no = t and c.stay_id is distinct from o.stay_id) then raise exception 'رقم الإيصال مسجل لمريض آخر'; end if;
      update hospital.charges set paid_at = now(), paid_by = me, receipt_no = t where service = 'kitchen' and source = o.id::text and paid_at is null;$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
