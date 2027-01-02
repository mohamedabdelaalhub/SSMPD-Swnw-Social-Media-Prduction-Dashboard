-- LIVE dry-run of 20270104100000_followup_attended.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
-- Invented people only; no real person, text or amount is printed (counts at most). Expected: 19 rows, all PASS. Written by a script: tests/live-dry-runs-in-step.cjs
-- fails when the two bodies below differ from the files.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.defs() returns table(f text, h text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || p.proowner || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where p.prokind = 'f' and n.nspname in ('public', 'clinic_reception', 'clinic_finance') and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e') $f$;
create temp table _defs on commit drop as select * from pg_temp.defs();
create function pg_temp.changed() returns text language sql as $f$ select coalesce(string_agg(split_part(coalesce(a.f, b.f), '(', 1), ', ' order by coalesce(a.f, b.f)), '') from _defs a full join pg_temp.defs() b using (f) where a.h is distinct from b.h $f$;
-- the changed functions against the expected ones, as sets (the server sorts names in another order than a local copy): '' = exactly these; +name = not expected, -name = missing
create function pg_temp.odd(p_expected text[]) returns text language sql as $f$
  select coalesce(string_agg(case when e.f is null then '+' || c.f else '-' || e.f end, ', '), '')
    from (select distinct split_part(coalesce(a.f, b.f), '(', 1) f from _defs a full join pg_temp.defs() b using (f) where a.h is distinct from b.h) c
    full join (select distinct x f from unnest(p_expected) x) e using (f) where c.f is null or e.f is null $f$;
create function pg_temp.acl() returns text language sql as $f$ select md5(string_agg(f || substr(h, 33), '|' order by f)) from pg_temp.defs() $f$;
create temp table _acl on commit drop as select pg_temp.acl() a;
create temp table _v(k text primary key, v uuid default gen_random_uuid()) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ insert into _v(k) values (p) on conflict (k) do update set k = excluded.k returning v $f$;
create function pg_temp.letters(p text) returns text language sql as $f$ select translate(left(md5(p), 7), '0123456789abcdef', 'ابتجحدرسصطعفقكلم') $f$;   -- an invented word, letters only
create function pg_temp.person(p_who text, p_role text) returns uuid language plpgsql as $f$ declare u uuid := pg_temp.v('u.' || p_who); a uuid; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'dry-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'dry-' || left(u::text, 8) || '@invalid.test', 'موظف تجربة ' || pg_temp.letters(u::text), p_role, true) returning id into a;
  insert into _v values ('a.' || p_who, a); return a; end $f$;
create function pg_temp.sign(p_who text) returns void language plpgsql as $f$ declare u text := case when p_who is null then '' else pg_temp.v('u.' || p_who)::text end; begin
  perform set_config('request.jwt.claims', case when u = '' then '' else jsonb_build_object('sub', u, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', u, true), set_config('request.jwt.claim.role', case when u = '' then '' else 'authenticated' end, true); end $f$;
-- one call as an invented person (null = the patient's phone, no account): the answer, or the error
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; begin
  perform pg_temp.sign(p_who); perform set_config('role', case when p_who is null then 'anon' else 'authenticated' end, true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 160)); end;
  perform set_config('role', home, true); perform pg_temp.sign(null); return v; end $f$;
create function pg_temp.phone() returns text language sql volatile as $f$ select '011' || lpad((floor(random() * 1e8))::bigint::text, 8, '0') $f$;
create function pg_temp.fu(p_k text, p_due int, p_status text, p_visits jsonb) returns void language plpgsql as $f$ declare d date := (now() at time zone 'Africa/Cairo')::date; x jsonb; begin
  insert into public.patients(id, patient_code, full_name, phone, age, gender) values (pg_temp.v('p.' || p_k), 'DRY-' || left(pg_temp.v('p.' || p_k)::text, 8), 'مريض تجربة ' || pg_temp.letters(p_k || random()), pg_temp.phone(), 30, 'male');
  insert into public.patient_visits(id, patient_id, visit_date, doctor_name, encounter_type, follow_up_date, follow_up_status) values (pg_temp.v('v.' || p_k), pg_temp.v('p.' || p_k), d - 14, 'د. تجربة أول', 'checkup', d + p_due, p_status);
  for x in select * from jsonb_array_elements(p_visits) loop insert into public.patient_visits(patient_id, visit_date, doctor_name, encounter_type) values (pg_temp.v('p.' || p_k), d + (x->>0)::int, x->>1, x->>2); end loop; end $f$;
create function pg_temp.st(p_k text) returns text language sql as $f$ select follow_up_status from public.patient_visits where id = pg_temp.v('v.' || p_k) $f$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) = 'fdea6fabd337c93a6e15b2c5b6593db5' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> '230f2c965a8b9c6e54852d510a736d47' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.refresh_overdue_followups
create or replace function public.refresh_overdue_followups() returns integer
language plpgsql security definer set search_path to 'public' as $function$
declare
  changed_count integer;
begin
  perform public.require_staff_caller();
  with due as (
    select v.id,
           bool_or(c.visit_date >= v.follow_up_date or c.same_doctor) as maybe,
           bool_or(c.follow_up and (c.same_doctor or c.no_doctor) or c.same_doctor and c.visit_date >= v.follow_up_date) as this_one
      from public.patient_visits v
      left join lateral (
        select x.visit_date, x.encounter_type = 'follow_up' as follow_up,
               btrim(coalesce(x.doctor_name, '')) = '' or btrim(coalesce(v.doctor_name, '')) = '' as no_doctor,
               btrim(coalesce(x.doctor_name, '')) = btrim(coalesce(v.doctor_name, '')) and btrim(coalesce(v.doctor_name, '')) <> '' as same_doctor
          from public.patient_visits x where x.patient_id = v.patient_id and x.id <> v.id and x.visit_date > v.visit_date) c on true
     where v.follow_up_date is not null
       and v.follow_up_status in ('pending', 'rescheduled')
       and v.follow_up_date < timezone('Africa/Cairo', now())::date
     group by v.id)
  update public.patient_visits p
  set follow_up_status = case when due.this_one then 'attended' else 'no_show' end,
      follow_up_status_at = now()
  from due
  where p.id = due.id and (coalesce(due.this_one, false) or not coalesce(due.maybe, false));

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> 'fdea6fabd337c93a6e15b2c5b6593db5' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['refresh_overdue_followups']) = '' and pg_temp.acl() = (select a from _acl), pg_temp.odd(array['refresh_overdue_followups']);
do $t$
declare at text := 'fixture'; s text; c record; n int; n2 int; h text; h2 text; j jsonb; begin begin
  perform pg_temp.person('nurse', 'nursing');
  for c in select * from (values ('same', -1, 'pending', '[[-1, "د. تجربة أول", "checkup"]]'), ('late', -5, 'rescheduled', '[[-2, "د. تجربة أول", "checkup"]]'), ('nodoctor', -1, 'pending', '[[-1, null, "follow_up"]]'),
      ('early', -1, 'pending', '[[-3, "د. تجربة أول", "follow_up"]]'), ('earlyother', -1, 'pending', '[[-3, "د. تجربة أول", "checkup"]]'), ('earlyelse', -1, 'pending', '[[-3, "د. تجربة ثان", "checkup"]]'),
      ('other', -1, 'pending', '[[-1, "د. تجربة ثان", "checkup"]]'), ('none', -1, 'pending', '[]'), ('today', 0, 'pending', '[]'), ('absent', -1, 'no_show', '[[-1, "د. تجربة أول", "checkup"]]'), ('done', -1, 'attended', '[]')) q(k, due, st, v)
  loop perform pg_temp.fu(c.k, c.due, c.st, c.v::jsonb); end loop;
  select md5(string_agg(id || follow_up_status, '|' order by id)) into h from public.patient_visits where follow_up_status not in ('pending', 'rescheduled') or follow_up_date is null or follow_up_date >= (now() at time zone 'Africa/Cairo')::date;
  create temp table _was on commit drop as select id, follow_up_status st from public.patient_visits;
  at := 'run'; j := pg_temp.as_(null, 'select to_jsonb(public.refresh_overdue_followups())');
  insert into _r(step, ok, detail) values ('02 without an account it is refused', j ? '_error', j::text);
  j := pg_temp.as_('nurse', 'select to_jsonb(public.refresh_overdue_followups())');
  insert into _r(step, ok, detail) values ('03 a nurse''s save runs it', not j ? '_error', left(j::text, 80));
  for c in select * from (values ('same', 'attended', '04 came that day to the same doctor'), ('late', 'attended', '05 came three days late'), ('nodoctor', 'attended', '06 a follow-up visit with no doctor written'), ('early', 'attended', '07 came two days EARLY for the follow-up'),
      ('earlyother', 'pending', '08 an earlier visit to the same doctor, not written as a follow-up: a person decides'), ('earlyelse', 'no_show', '09 an earlier visit to another doctor is not this follow-up'), ('other', 'pending', '10 came that day to another doctor: a person decides'),
      ('none', 'no_show', '11 did not come'), ('today', 'pending', '12 due today'), ('absent', 'no_show', '13 marked absent by a person: stays'), ('done', 'attended', '14 marked attended: stays')) q(k, want, say)
  loop insert into _r(step, ok, detail) values (c.say, pg_temp.st(c.k) = c.want, pg_temp.st(c.k)); end loop;
  select md5(string_agg(p.id || p.follow_up_status, '|' order by p.id)) into h2 from public.patient_visits p join _was w on w.id = p.id where w.st not in ('pending', 'rescheduled') or p.follow_up_date is null or p.follow_up_date >= (now() at time zone 'Africa/Cairo')::date;
  insert into _r(step, ok, detail) values ('15 no row that was already decided, or is not due, was touched', h = h2, '');
  j := pg_temp.as_('nurse', 'select to_jsonb(public.refresh_overdue_followups())');
  insert into _r(step, ok, detail) values ('16 a second run changes nothing', j = '0', j::text);
  select count(*) filter (where p.follow_up_status = 'attended'), count(*) filter (where p.follow_up_status in ('pending', 'rescheduled')) into n, n2 from public.patient_visits p join _was w using (id) where w.st in ('pending', 'rescheduled') and p.follow_up_date < (now() at time zone 'Africa/Cairo')::date;
  insert into _r(step, ok, detail) values ('17 counts only, invented ones included: now attended / left for a person', true, n || ' / ' || n2);
exception when others then get stacked diagnostics s = message_text; insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, left(s, 200)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> 'fdea6fabd337c93a6e15b2c5b6593db5' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
end $$;
-- grant-decision: public.refresh_overdue_followups
CREATE OR REPLACE FUNCTION public.refresh_overdue_followups()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  changed_count integer;
begin
  perform public.require_staff_caller();
  update public.patient_visits
  set follow_up_status = 'no_show',
      follow_up_status_at = now()
  where follow_up_date is not null
    and follow_up_status in ('pending', 'rescheduled')
    and follow_up_date < timezone('Africa/Cairo', now())::date;

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.refresh_overdue_followups()'::regprocedure)) <> '230f2c965a8b9c6e54852d510a736d47' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
