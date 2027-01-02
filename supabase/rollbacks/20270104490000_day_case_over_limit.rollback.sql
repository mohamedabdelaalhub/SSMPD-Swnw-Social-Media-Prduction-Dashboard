-- Rollback of 20270104490000_day_case_over_limit: a day case is one line again whatever its length, with no mark. A case that was turned into a stay stays a stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^inpatient\.stay_guard$',
       $a$  if new.ended_at is not null then return new; end if;$a$,
       $b$  if new.ended_at is not null then return new; end if;
  if tg_op = 'UPDATE' and new.kind = 'stay' and old.kind = 'day_case' and (new.branch_id, new.patient_id, new.started_at, new.expected_end) = (old.branch_id, old.patient_id, old.started_at, old.expected_end) then return new; end if;   -- only its name changed: the bed and the times are the same$b$),
      (2, '^case_file\.file_row$',
       $a$'is_test', a.is_test, 'sums',$a$,
       $b$'is_test', a.is_test, 'over', case_file.day_case_over(y), 'may_stay', (select day_case_stay from case_file.branches where branch_id = a.branch_id), 'sums',$b$),
      (3, '^hospital\.exit_open$',
       $a$      if (s->>'waiting')::int > 0 then$a$,
       $b$      if case_file.day_case_over(y) and (select day_case_stay from case_file.branches where branch_id = y.branch_id) then i := i || jsonb_build_object('t', 'حالة نهارية تجاوزت مدتها', 'v', 'لم تُحوَّل إلى إقامة', 'money', false); end if;
      if (s->>'waiting')::int > 0 then$b$),
      (4, '^public\.case_file_act$',
       $a$  elsif p_action = 'companion' then
$a$,
       $b$  elsif p_action = 'to_stay' then                                            -- a day case past its limit: its days are counted from the entry
    t := hospital.need(p->>'reason', 3, 500, 'اكتب سبب التحويل');
    if not (select day_case_stay from case_file.branches where branch_id = p_branch) then raise exception 'تحويل الحالة النهارية إلى إقامة غير مفعّل في هذا المستشفى'; end if;
    if not case_file.day_case_over(y) then raise exception 'تُحوَّل الحالة النهارية إلى إقامة بعد تجاوز مدتها فقط'; end if;
    update inpatient.stays set kind = 'stay' where id = y.id;
    perform inpatient.log(p_branch, me, 'to_stay', y.id::text, null, jsonb_build_object('kind', 'day_case'), jsonb_build_object('kind', 'stay'), t);
    perform case_file.log(a, me, 'to_stay', jsonb_build_object('kind', 'day_case'), jsonb_build_object('kind', 'stay'), t);
    perform case_file.sync(a.id);

  elsif p_action = 'companion' then
$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function case_file.day_case_over(inpatient.stays);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
