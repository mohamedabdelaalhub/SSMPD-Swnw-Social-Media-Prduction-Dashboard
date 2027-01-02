-- A day case that stayed past its limit is seen, and can become a stay (check I-F12).
-- Before: a day case was one line with one price, however long the patient stayed: three days in a bed = 700, and nothing in the file said so.
-- Now a day case that passed the longest time of a day case (the limit of the bed board, inpatient.settings.day_case_minutes) carries a mark: in the list of the files, in the daily review, in the file, and among
--   what is open at the exit permit (20270104470000). Where the hospital chose it (case_file.branches.day_case_stay, off), the patients' accounts turn it into a stay with a written reason: its days are then counted from the entry, by the rules of every stay, and the line of the
--   day case is withdrawn. Nothing is turned by itself: the price stays a decision of the accounts.
-- The bed board then shows an ordinary stay; the patient, the bed and the times do not change.
-- Rollback: supabase/rollbacks/20270104490000_day_case_over_limit.rollback.sql · PGlite: tests/day-case-over-limit-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('case_file.day_case_over(inpatient.stays)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create function case_file.day_case_over(y inpatient.stays) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select y.kind = 'day_case' and coalesce(y.ended_at, now()) > y.started_at + (select make_interval(mins => day_case_minutes) from inpatient.settings where branch_id = y.branch_id) $$;
revoke all on function case_file.day_case_over(inpatient.stays) from public, anon, authenticated;
-- grant-decision: case_file.day_case_over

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
$b$)) v(k, f, a, b) order by k loop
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
