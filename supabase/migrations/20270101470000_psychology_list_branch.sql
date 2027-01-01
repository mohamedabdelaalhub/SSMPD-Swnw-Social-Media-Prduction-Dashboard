-- The list of the psychology and speech screen shows the patients of the chosen branch (check I-F27).
-- Before: the list «patients» of public.psychology_snapshot had no branch: with the clinics chosen, patients of the hospital showed with their names and phones, and the other way round.
-- Now the list follows the rule of every other list of patients, public.patient_branch_ok, as its search already does. Who may open which file does not change.
-- Rollback: supabase/rollbacks/20270101470000_psychology_list_branch.rollback.sql · PGlite: tests/psychology-list-branch-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.psychology_snapshot$',
       $a$from public.patients p where psychcare.own_patient(p.id) or exists(select 1 from psychcare.requests where patient_id=p.id and requested_by=me and status='approved' and expires_at>now()))$a$,
       $b$from public.patients p where public.patient_branch_ok(p.branch_id) and (psychcare.own_patient(p.id) or exists(select 1 from psychcare.requests where patient_id=p.id and requested_by=me and status='approved' and expires_at>now())))$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
