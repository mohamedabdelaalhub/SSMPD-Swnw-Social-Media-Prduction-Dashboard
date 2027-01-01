-- Rollback of 20270101420000_days_rule_of_exit: every stay is counted by the rule of today again, also one that ended.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.days$',
       $a$  select * into strict s from case_file.branches where branch_id = p_branch;
  a := case_file.day_of(p_branch, p_from);$a$,
       $b$  s := case_file.rule_at(p_branch, case when p_gone then p_to else 'infinity' end);                                                           -- gone: the rule of the day he left
  a := ((p_from at time zone 'Africa/Cairo') - (s.day_start - time '00:00'))::date;$b$),
      (2, '^case_file\.days$',
       $a$z := greatest(a, case_file.day_of(p_branch, p_to));$a$,
       $b$z := greatest(a, ((p_to at time zone 'Africa/Cairo') - (s.day_start - time '00:00'))::date);$b$),
      (3, '^case_file\.days$',
       $a$at := greatest(p_from, case_file.day_starts(p_branch, day));$a$,
       $b$at := greatest(p_from, (day + s.day_start) at time zone 'Africa/Cairo');$b$),
      (4, '^case_file\.days$',
       $a$p_from < case_file.day_starts(p_branch, a) then$a$,
       $b$p_from < (a + s.day_start) at time zone 'Africa/Cairo' then$b$),
      (5, '^case_file\.from_companion$',
       $a$m.from_at < case_file.day_starts(a.branch_id, d.day + 1)$a$,
       $b$m.from_at < ((d.day + 1) + (case_file.rule_at(a.branch_id, coalesce(y.ended_at, 'infinity'))).day_start) at time zone 'Africa/Cairo'$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function case_file.rule_at(uuid, timestamptz);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
