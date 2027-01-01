-- Rollback of 20270101410000_refused_item_to_account: a refused item that was used is again missing from the account. Lines already written stay.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^case_file\.from_operations$',
       $a$case when r.is_test and not a.is_test then ' · تجريبي' else '' end,$a$,
       $b$case when r.waits is not null then ' · ' || r.waits else '' end || case when r.is_test and not a.is_test then ' · تجريبي' else '' end,$b$),
      (2, '^case_file\.from_operations$',
       $a$o.in_at, o.closed_by, 'coverage', null::integer$a$,
       $b$o.in_at, o.closed_by, case when r.waits = 'رفضت الجهة' then 'patient' else 'coverage' end, null::integer$b$),
      (3, '^case_file\.from_operations$',
       $a$and o.closed_at is not null and r.ready order by$a$,
       $b$and o.closed_at is not null order by$b$),
      (4, '^case_file\.sync$',
       $a$op.qty, null, op.at, op.by_id);
  end loop;$a$,
       $b$op.qty, null, op.at, op.by_id);
    if op.bearer <> 'coverage' then update case_file.lines set bearer = op.bearer where account_id = a.id and source = 'operation' and ref = op.ref and reverses is null and not reversed; end if;
  end loop;$b$)) v(k, f, a, b) order by k desc loop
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
