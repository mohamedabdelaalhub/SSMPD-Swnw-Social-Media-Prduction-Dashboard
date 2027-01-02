-- LIVE dry-run of 20270104140000_triage_not_empty.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
-- Invented people only; no real person, text or amount is printed (counts at most). Expected: 17 rows, all PASS. Written by a script: tests/live-dry-runs-in-step.cjs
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
do $t$ declare ws uuid; own uuid; i int; begin
  select id, owner_id into ws, own from clinic_reception.workspaces where mode = 'live' order by created_at limit 1; insert into _v values ('ws', ws);
  perform pg_temp.person('one', 'nursing'); perform pg_temp.person('two', 'nursing'); perform pg_temp.person('desk', 'reception');
  execute 'set local session_replication_role = replica';   -- no message is prepared and no opening hour stops the run
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pg_temp.v('rp'), ws, 'DRY-' || left(pg_temp.v('rp')::text, 8), 'مريض تجربة ' || pg_temp.letters('t' || random()), '', own);
  insert into clinic_reception.providers(id, workspace_id, name, department, branch, capacity, booking_gap) values (pg_temp.v('pr'), ws, 'د. تجربة ' || pg_temp.letters('q' || random()), 'باطنة', 'تجربة', 20, false);
  insert into clinic_reception.services(id, workspace_id, code, name, department, price, minutes) values (pg_temp.v('sv'), ws, 'DRY-' || left(pg_temp.v('sv')::text, 8), 'خدمة تجربة ' || pg_temp.letters('s' || random()), 'باطنة', 0, 10);
  for i in 1 .. 12 loop insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by) values (pg_temp.v('ap.' || i), ws, pg_temp.v('rp'), pg_temp.v('pr'), pg_temp.v('sv'), now(), now() + interval '10 minutes', 'arrived', own); end loop;
  execute 'set local session_replication_role = origin'; end $t$;
-- a save through the door the screen uses
create function pg_temp.save(p_who text, p_i int, p_base int, p_form jsonb) returns jsonb language sql as $f$ select pg_temp.as_(p_who, format('select public.clinic_reception_nursing(%L, %L, %L)', pg_temp.v('ws'), 'triage_save',
  '{"status": "recorded", "chronic_diseases": []}'::jsonb || p_form || jsonb_build_object('appointment_id', pg_temp.v('ap.' || p_i), 'base_revision', p_base, 'form_key', p_who || p_i))) $f$;
create function pg_temp.row_(p_i int) returns clinic_reception.visit_triage language sql as $f$ select t from clinic_reception.visit_triage t where t.appointment_id = pg_temp.v('ap.' || p_i) $f$;
insert into _r(step, ok, detail) select '00 the fault before: an empty check is told to the doctor as done', r->>'ok' = 'true' and (pg_temp.row_(1)).status = 'recorded', left(coalesce(r->>'_error', ''), 160) from (select pg_temp.save('one', 1, 0, '{}') r) z;
create temp table _was on commit drop as select md5(string_agg(t::text, '|' order by appointment_id)) h from clinic_reception.visit_triage t;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.triage_must_say(jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('clinic_reception.nursing_before_vitals(uuid,text,jsonb)'::regprocedure)) <> '7a804cd2ef5e51e52cea05d3dcb2d73e' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
create function clinic_reception.triage_must_say(p jsonb) returns void
language plpgsql immutable set search_path = pg_catalog as $$
begin
  if (nullif(p->>'bp_sys', '') is null) <> (nullif(p->>'bp_dia', '') is null) or (p->'vital_states'->>'bp' = 'measured' and nullif(p->>'bp_sys', '') is null) then
    raise exception 'اكتب رقمين ضغط الدم، الانقباضي والانبساطي، أو اختار «رفض» أو «متعملش».'; end if;
  if exists (select 1 from (values ('pulse', 'pulse'), ('temp', 'temp_c'), ('spo2', 'spo2'), ('weight', 'weight_kg'), ('sugar', 'sugar_mgdl')) v(k, f)
              where p->'vital_states'->>v.k = 'measured' and nullif(p->>v.f, '') is null) then
    raise exception 'قياس مكتوب عليه «اتقاس» من غير رقم. اكتب الرقم، أو اختار «رفض» أو «متعملش».'; end if;
  if not exists (select 1 from unnest(array['bp_sys', 'pulse', 'temp_c', 'spo2', 'weight_kg', 'sugar_mgdl', 'on_chronic_meds', 'recent_surgery',
                                            'chronic_meds', 'surgery_note', 'allergies', 'chronic_other', 'chief_complaint', 'nursing_note']) f where nullif(btrim(p->>f), '') is not null)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(p->'chronic_diseases') = 'array' then p->'chronic_diseases' else '[]' end) x where btrim(x) <> '')
     and not exists (select 1 from jsonb_each_text(case when jsonb_typeof(p->'vital_states') = 'object' then p->'vital_states' else '{}' end) s where s.value in ('refused', 'not_done')) then
    raise exception 'لسه ما كتبتش أي قياس أو إجابة. اكتب القياسات، أو اختار «رفض» أو «متعملش».'; end if;
end $$;
revoke all on function clinic_reception.triage_must_say(jsonb) from public, anon, authenticated;

do $m$ declare g regprocedure := 'clinic_reception.nursing_before_vitals(uuid,text,jsonb)'; d text := pg_get_functiondef(g);
  a constant text := $a$    st := case when p->>'status' = 'draft' then 'draft' else 'recorded' end;$a$;
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  execute replace(d, a, a || E'\n    if st = \'recorded\' then perform clinic_reception.triage_must_say(p); end if;');
end $m$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['clinic_reception.nursing_before_vitals', 'clinic_reception.triage_must_say']) = '', pg_temp.odd(array['clinic_reception.nursing_before_vitals', 'clinic_reception.triage_must_say']);
insert into _r(step, ok, detail) select '02 no check already saved was touched', h = (select md5(string_agg(t::text, '|' order by appointment_id)) from clinic_reception.visit_triage t), '' from _was;
insert into _r(step, ok, detail) select '03 the new function is closed to users', not has_function_privilege('authenticated', 'clinic_reception.triage_must_say(jsonb)', 'execute') and not has_function_privilege('anon', 'clinic_reception.triage_must_say(jsonb)', 'execute'), '';
do $t$
declare at text := 'save'; s text; j jsonb; c clinic_reception.visit_triage; x record; i int := 1; begin begin
  for x in select * from (values ('04 an empty check is refused', '{}', 'لسه ما كتبتش'), ('05 one number of the blood pressure is refused', '{"bp_sys": 180}', 'رقمين ضغط الدم'), ('06 «اتقاس» with no number is refused', '{"allergies": "لا يوجد", "vital_states": {"pulse": "measured"}}', 'من غير رقم')) q(say, f, want) loop
    i := i + 1; j := pg_temp.save('one', i, 0, x.f::jsonb); insert into _r(step, ok, detail) values (x.say || ', and nothing is written', j->>'_error' ~ x.want and (pg_temp.row_(i)).appointment_id is null, left(j::text, 140)); end loop;
  for x in select * from (values ('07 a full pressure is saved', '{"bp_sys": 120, "bp_dia": 80}', 'recorded'), ('08 a pressed «رفض» alone is an answer', '{"vital_states": {"bp": "refused"}}', 'recorded'), ('09 a note alone is an answer', '{"nursing_note": "ملاحظة تجربة"}', 'recorded'),
      ('10 «لا» to the medicines is an answer', '{"on_chronic_meds": false}', 'recorded'), ('11 a draft may stay half written', '{"status": "draft", "bp_sys": 180}', 'draft')) q(say, f, want) loop
    i := i + 1; j := pg_temp.save('one', i, 0, x.f::jsonb); c := pg_temp.row_(i); insert into _r(step, ok, detail) values (x.say, j->>'ok' = 'true' and c.status = x.want, left(coalesce(j->>'_error', c.status), 140)); end loop;
  at := 'two nurses';   -- with the two-nurses rule on the server (20261231950000): the merged check is what is judged
  j := pg_temp.save('one', 11, 0, '{"bp_sys": 150, "bp_dia": 95}'); j := pg_temp.save('two', 11, 0, '{}'); c := pg_temp.row_(11);
  insert into _r(step, ok, detail) values ('12 an older empty form beside a colleague''s check: her reading stays', c.bp_sys = 150 and c.bp_dia = 95 and c.status = 'recorded', left(coalesce(j->>'_error', j->>'kept', ''), 140));
  j := pg_temp.save('one', 12, 0, '{"status": "draft", "bp_sys": 170}'); j := pg_temp.save('two', 12, 0, '{"pulse": 80}'); c := pg_temp.row_(12);
  insert into _r(step, ok, detail) values ('13 half a pressure in a colleague''s draft does not stop a correct save, and is not lost (with «one nurse per patient» on the server the second nurse is stopped first)', (j->>'ok' = 'true' and c.status = 'recorded' and c.pulse = 80 and c.nursing_note ~ '170') or (j->>'_error' ~ 'مع زميلك الآن' and c.status = 'draft' and c.bp_sys = 170), left(coalesce(j->>'_error', c.nursing_note), 140));
  j := pg_temp.save('desk', 2, 0, '{"pulse": 80}'); insert into _r(step, ok, detail) values ('14 reception may not save a check, as before', j ? '_error', left(j::text, 140));
exception when others then get stacked diagnostics s = message_text; insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, left(s, 200)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $m$ declare g regprocedure := 'clinic_reception.nursing_before_vitals(uuid,text,jsonb)'; d text := pg_get_functiondef(g);
  a constant text := E'\n    if st = \'recorded\' then perform clinic_reception.triage_must_say(p); end if;';
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  execute replace(d, a, '');
end $m$;
drop function clinic_reception.triage_must_say(jsonb);
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
