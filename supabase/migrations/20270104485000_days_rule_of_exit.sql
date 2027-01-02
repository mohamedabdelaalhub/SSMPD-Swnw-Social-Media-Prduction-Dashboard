-- A new rule for counting the days does not change the account of a patient who has left (check I-F11).
-- Before: the days of a stay were always counted by the rule of today. A change of «ساعات يوم الخروج» rewrote the account of everybody who left in the last three days, and the reading of every older one.
-- Now a stay that ended is counted by the rule that was in force when the patient left: the setup screen already keeps each change with its time and what was before it (case_file.setting_history).
--   A patient who is still inside is counted by the rule of today, as before.
-- The companion's days follow the same rule. Lines that an earlier change already moved are not moved back.
-- Rollback: supabase/rollbacks/20270104485000_days_rule_of_exit.rollback.sql · PGlite: tests/days-rule-of-exit-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('case_file.rule_at(uuid, timestamptz)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
-- the rule in force at a moment: what the first change after it replaced; no change since = the rule of now
create function case_file.rule_at(p_branch uuid, p_at timestamptz) returns case_file.branches language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s case_file.branches; h jsonb;
begin
  select * into strict s from case_file.branches where branch_id = p_branch;
  select before into h from case_file.setting_history where branch_id = p_branch and what = 'rules' and at > p_at order by id limit 1;
  if found and h is not null then
    s.day_start := coalesce((h->>'day_start')::time, s.day_start); s.leave_hours := coalesce((h->>'leave_hours')::integer, s.leave_hours);
    s.short_stay := coalesce(h->>'short_stay', s.short_stay); s.before_start := coalesce(h->>'before_start', s.before_start);
  end if;
  return s;
end $$;
revoke all on function case_file.rule_at(uuid, timestamptz) from public, anon, authenticated;
-- grant-decision: case_file.rule_at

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
       $b$m.from_at < ((d.day + 1) + (case_file.rule_at(a.branch_id, coalesce(y.ended_at, 'infinity'))).day_start) at time zone 'Africa/Cairo'$b$)) v(k, f, a, b) order by k loop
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
