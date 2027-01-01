-- A bed does not become ready from the bed board before its cleaning was done (check I-F24).
-- Before: with the housekeeping service open, two names typed on the bed board made the bed «فارغ» although nobody had started the cleaning and no step of the disinfection was marked.
-- Now, where housekeeping is open, the two confirmations of the bed board ask for the same thing as the housekeeping screen: the cleaning was started and every step is marked. Where it is not open, as before.
-- The two confirmations from two people stay what they are, in both screens.
-- Rollback: supabase/rollbacks/20270101460000_bed_ready_after_steps.rollback.sql · PGlite: tests/bed-ready-after-steps-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.inpatient_act$',
       $a$    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
$a$,
       $b$    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
    if exists (select 1 from hospital.branches z join hospital.branch_services v on v.branch_id = z.branch_id and v.service = 'housekeeping' and v.is_on where z.branch_id = p_branch and z.support_on) then
      if not exists (select 1 from hospital.clean_jobs j where j.cleaning_id = c.id and j.started_at is not null) then raise exception 'لم يبدأ تنظيف السرير بعد. يبدأه عامل النظافة من شاشة «النظافة»'; end if;
      select string_agg(k, '، ') into t from jsonb_array_elements_text(coalesce(hospital.setting(p_branch, 'deep_steps'), '[]')) k where not exists (select 1 from hospital.clean_jobs j, jsonb_array_elements(j.steps) e where j.cleaning_id = c.id and e->>'step' = k);
      if t is not null then raise exception 'لم تكتمل خطوات التنظيف: %', t; end if;
    end if;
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
