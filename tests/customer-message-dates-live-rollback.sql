-- LIVE dry-run of 20270104160000_customer_message_dates.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
-- Invented people only; no real person, text or amount is printed (counts at most). Expected: 7 rows, all PASS. Written by a script: tests/live-dry-runs-in-step.cjs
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
do $t$ declare ws uuid; own uuid; begin
  select id, owner_id into ws, own from clinic_reception.workspaces where mode = 'live' order by created_at limit 1; insert into _v values ('ws', ws);
  perform pg_temp.person('desk', 'reception');
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pg_temp.v('rp'), ws, 'DRY-' || left(pg_temp.v('rp')::text, 8), 'مريض تجربة ' || pg_temp.letters('m' || random()), '', own);
  insert into clinic_reception.providers(id, workspace_id, name, department, branch, capacity, booking_gap) values (pg_temp.v('pr'), ws, 'د. تجربة ' || pg_temp.letters('q' || random()), 'باطنة', 'تجربة', 9, false);
  insert into clinic_reception.services(id, workspace_id, code, name, department, price, minutes) values (pg_temp.v('sv'), ws, 'DRY-' || left(pg_temp.v('sv')::text, 8), 'خدمة تجربة ' || pg_temp.letters('s' || random()), 'باطنة', 0, 10); end $t$;
create function pg_temp.book(p_k text, p_at timestamptz) returns void language sql as $f$ insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, created_by) values (pg_temp.v('ap.' || p_k), pg_temp.v('ws'), pg_temp.v('rp'), pg_temp.v('pr'), pg_temp.v('sv'), p_at, p_at + interval '10 minutes', pg_temp.v('a.desk')) $f$;
create function pg_temp.msg(p_k text, p_kind text) returns text language sql as $f$ select replace(body, (select name from clinic_reception.patients where id = pg_temp.v('rp')), '(الاسم)') from clinic_reception.outbox where appointment_id = pg_temp.v('ap.' || p_k) and kind = p_kind order by created_at desc limit 1 $f$;
create function pg_temp.at_() returns timestamptz language sql as $f$ select ((now() at time zone 'Africa/Cairo')::date + 20 + time '20:55') at time zone 'Africa/Cairo' $f$;
select pg_temp.book('old', pg_temp.at_());
insert into _r(step, ok, detail) select '00 the fault before: the date in the database''s own format', pg_temp.msg('old', 'confirmation') ~ '[0-9]{4}-[0-9]{2}-[0-9]{2} 20:55', coalesce(pg_temp.msg('old', 'confirmation'), 'no message');
create temp table _out on commit drop as select md5(coalesce(string_agg(id || body || status, '|' order by id), '')) h from clinic_reception.outbox;
-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare q text := pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure);
        r text := pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure);
begin
  if md5(q) = 'e7ea50405db942531095d6f57222c45a' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('meetings.when_txt(timestamptz)') is null then raise exception 'طبّق 20261215700000 الأول'; end if;
  if md5(q) <> '133e5316456736cd103c338ca4cb4ca1' or md5(r) <> '53bf1364280516ac64074592deffd283' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  q := replace(q, $a$||coalesce(v_patient,'المريض')||'، '
      ||to_char(new.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')||'، '$a$, $b$||coalesce(v_patient||'، ','')
      ||'يوم '||replace(meetings.when_txt(new.starts_at),' · ',' الساعة ')||'، '$b$);
  r := replace(r, $a$to_char(a.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')$a$, $b$'يوم '||replace(meetings.when_txt(a.starts_at),' · ',' الساعة ')$b$);
  execute q; execute r;
  if md5(pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure)) <> 'e7ea50405db942531095d6f57222c45a' or md5(pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure)) <> 'd241224bcbe80861fd3ee1cf8b29a40c' then
    raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['clinic_reception.queue_appointment_communications', 'clinic_reception_journey_reschedule']) = '' and pg_temp.acl() = (select a from _acl), pg_temp.odd(array['clinic_reception.queue_appointment_communications', 'clinic_reception_journey_reschedule']);
insert into _r(step, ok, detail) select '02 no message already prepared was changed', h = (select md5(coalesce(string_agg(id || body || status, '|' order by id), '')) from clinic_reception.outbox), '' from _out;
do $t$
declare at text := 'book'; s text; m text; j jsonb; begin begin
  perform pg_temp.book('new', pg_temp.at_() + interval '7 days'); m := pg_temp.msg('new', 'confirmation');
  insert into _r(step, ok, detail) values ('03 a new booking says the day in words and the hour', m ~ '(الاسم).*يوم .* الساعة 8:55 م' and m !~ '[0-9]{4}-', m);
  update clinic_reception.appointments set starts_at = pg_temp.at_() + interval '8 days', ends_at = pg_temp.at_() + interval '8 days 10 minutes' where id = pg_temp.v('ap.new'); m := pg_temp.msg('new', 'reschedule');
  insert into _r(step, ok, detail) values ('04 a changed time says it in words too', m ~ 'يوم .* الساعة 8:55 م' and m !~ '[0-9]{4}-', m);
exception when others then get stacked diagnostics s = message_text; insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, left(s, 200)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$
declare q text := pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure);
        r text := pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure);
begin
  if md5(q) <> 'e7ea50405db942531095d6f57222c45a' or md5(r) <> 'd241224bcbe80861fd3ee1cf8b29a40c' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  q := replace(q, $b$||coalesce(v_patient||'، ','')
      ||'يوم '||replace(meetings.when_txt(new.starts_at),' · ',' الساعة ')||'، '$b$, $a$||coalesce(v_patient,'المريض')||'، '
      ||to_char(new.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')||'، '$a$);
  r := replace(r, $b$'يوم '||replace(meetings.when_txt(a.starts_at),' · ',' الساعة ')$b$, $a$to_char(a.starts_at at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')$a$);
  execute q; execute r;
  if md5(pg_get_functiondef('clinic_reception.queue_appointment_communications()'::regprocedure)) <> '133e5316456736cd103c338ca4cb4ca1' or md5(pg_get_functiondef('public.clinic_reception_journey_reschedule(uuid, uuid, timestamptz, uuid)'::regprocedure)) <> '53bf1364280516ac64074592deffd283' then
    raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
