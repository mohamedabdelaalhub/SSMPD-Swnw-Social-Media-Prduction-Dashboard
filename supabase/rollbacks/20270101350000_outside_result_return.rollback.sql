-- Rollback of 20270101350000_outside_result_return: a recorded outside result can only be approved, as before. It is refused while returned results are recorded: their history is not thrown away.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $$ begin if exists (select 1 from lab_rad.outside_returns) then raise exception 'توجد نتائج خارجية أُرجعت. لا رجوع مع بقاء سجلها'; end if; end $$;
drop trigger frozen on lab_rad.outside_arrivals;
create trigger frozen before update or delete on lab_rad.outside_arrivals for each row execute function lab_rad.frozen();
drop function lab_rad.arrival_frozen();

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.lab_rad_outside_act$',
       $a$case when p_action = 'approve' then 'sign' else 'sample' end, 'lab_on')$a$,
       $b$case p_action when 'approve' then 'sign' when 'return' then 'view' else 'sample' end, 'lab_on')$b$),
      (2, '^public\.lab_rad_outside_act$',
       $a$  elsif p_action = 'approve' then
$a$,
       $b$  elsif p_action = 'return' then
    if o.status <> 'reported' then raise exception 'النتيجة لم تصل بعد'; end if;
    if exists (select 1 from lab_rad.outside_approvals where order_id = o.id) then raise exception 'اعتُمدت النتيجة ولا تُرجع'; end if;
    if not lab_rad.may(p_branch, 'sign') and not exists (select 1 from lab_rad.outside_arrivals where order_id = o.id and added_by = me) then raise exception 'يرجعها مدير المعمل أو نائبه، أو من سجّل وصولها' using errcode = '42501'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإرجاع'; end if;
    insert into lab_rad.outside_returns(branch_id, order_id, arrival, arrived_at, reason, returned_by) select branch_id, order_id, to_jsonb(a), a.added_at, left(btrim(p->>'reason'), 500), me from lab_rad.outside_arrivals a where a.order_id = o.id;
    delete from lab_rad.order_files f using lab_rad.outside_arrivals a where a.order_id = o.id and f.order_id = o.id and f.file_id = a.file_id;
    delete from lab_rad.outside_arrivals where order_id = o.id;
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'outside_returned', o.id::text, null, null, p->>'reason');
  elsif p_action = 'approve' then
$b$),
      (3, '^lab_rad\.outside_view$',
       $a$      'approved', (select jsonb_build_object('at', y.approved_at,$a$,
       $b$      'returned', (select jsonb_build_object('at', r.returned_at, 'by', lab_rad.who(r.returned_by), 'reason', r.reason) from lab_rad.outside_returns r where r.order_id = o.id and o.status = 'started' order by r.id desc limit 1),
      'approved', (select jsonb_build_object('at', y.approved_at,$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop table lab_rad.outside_returns;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
