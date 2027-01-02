-- LIVE dry-run of 20270104130000_allergy_none_words.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
-- Invented people only; no real person, text or amount is printed (counts at most). Expected: 10 rows, all PASS. Written by a script: tests/live-dry-runs-in-step.cjs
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
create temp table _w on commit drop as select * from (values
  ('لا يوجد', true), ('لا يوجد، مفيش', true), ('لا توجد حساسية، لا يوجد', true), ('لا يعاني من حساسية', true), ('بدون حساسية', true), ('ليس لديه حساسية من الأدوية', true), ('معندوش حساسية', true), ('NKDA', true), ('no known drug allergies', true),
  ('لا يوجد، بنسلين', false), ('لا توجد حساسية إلا من السلفا', false), ('لا يوجد غير البنسلين', false), ('بنسلين', false), ('لا يعاني من حساسية، أسبرين', false), ('لا يتحمل الأسبرين', false), ('لا يعرف', false), ('لا/نعم', false), ('نعم', false), ('،', false), ('', false), (null, false)) q(t, want);
do $t$ begin
  insert into _v select 'ws', id from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
end $t$;
create function pg_temp.pat(p_k text, p_text text) returns jsonb language plpgsql as $f$ declare own uuid; ws uuid := pg_temp.v('ws'); begin
  select owner_id into own from clinic_reception.workspaces where id = ws;
  insert into public.patients(id, patient_code, full_name, phone, age, gender) values (pg_temp.v('p.' || p_k), 'DRY-' || left(pg_temp.v('p.' || p_k)::text, 8), 'مريض تجربة ' || pg_temp.letters(p_k || random()), pg_temp.phone(), 30, 'male');
  insert into clinic_reception.patients(id, workspace_id, patient_id, file_no, name, phone, created_by) select pg_temp.v('rp.' || p_k), ws, p.id, p.patient_code, p.full_name, p.phone, own from public.patients p where p.id = pg_temp.v('p.' || p_k);
  insert into clinic_reception.providers(id, workspace_id, name, department, branch, capacity, booking_gap) values (pg_temp.v('pr'), ws, 'د. تجربة وهمي', 'باطنة', 'تجربة', 9, false) on conflict do nothing;
  insert into clinic_reception.services(id, workspace_id, code, name, department, price, minutes) values (pg_temp.v('sv'), ws, 'DRY-' || left(pg_temp.v('sv')::text, 8), 'خدمة تجربة', 'باطنة', 0, 10) on conflict do nothing;
  insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, created_by) values (pg_temp.v('ap.' || p_k), ws, pg_temp.v('rp.' || p_k), pg_temp.v('pr'), pg_temp.v('sv'), now(), now() + interval '10 minutes', own);
  insert into clinic_reception.visit_triage(appointment_id, workspace_id, patient_id, allergies) values (pg_temp.v('ap.' || p_k), ws, pg_temp.v('rp.' || p_k), p_text);
  return public.patient_allergy_core(pg_temp.v('p.' || p_k)); end $f$;
insert into _r(step, ok, detail) select '00 the fault before: two nurses who wrote «no» show a warning', j->>'state' = 'known', j->>'state' from (select pg_temp.pat('two', 'لا يوجد، مفيش') j) z;
create temp table _old on commit drop as select allergies t, public.allergy_none(allergies) was from (select distinct allergies from clinic_reception.visit_triage where nullif(btrim(allergies), '') is not null) x;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) = 'd8b3c377590abb1856a3168e5e718855' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> '7a1815c549fb006c76b013e9ce2ea7fc' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.allergy_none
create or replace function public.allergy_none(p text) returns boolean language sql immutable set search_path = pg_catalog, public as $$
  select coalesce(bool_and(n ~ ('^(لا|لا يوجد|لا توجد|لايوجد|لاتوجد|مفيش|مافيش|بدون|ليس (لديه|لديها|عنده|عندها)|لا (يعاني|تعاني)( من)?|(ما ?)?(عندوش|عندهاش)|معندوش|معندهاش|no|no known|none|nil|nka|nkda)'
      || '( (اي )?(drug )?(حساسيه|allergy|allergies)( (من|ضد) (اي )?(ال)?(ادويه|دواء))?)?$')), false)
    from (select public.allergy_norm(x) n from regexp_split_to_table(coalesce(p, ''), '[،,؛;/|' || chr(10) || chr(13) || ']+') x) z where n <> ''
$$;
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> 'd8b3c377590abb1856a3168e5e718855' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['allergy_none']) = '' and pg_temp.acl() = (select a from _acl), pg_temp.odd(array['allergy_none']);
insert into _r(step, ok, detail) select '02 every wording is read as it was meant', bool_and(public.allergy_none(t) = want), coalesce(string_agg(t, ' | ') filter (where public.allergy_none(t) <> want), count(*) || ' wordings') from _w;
insert into _r(step, ok, detail) select '03 the doctor reads: asked, none', j->>'state' = 'none' and j->>'text' ~ 'سُئل المريض', j->>'state' from (select public.patient_allergy_core(pg_temp.v('p.two')) j) z;
insert into _r(step, ok, detail) select '04 «no» beside a name stays a warning, text as written', j->>'state' = 'known' and j->>'text' ~ 'بنسلين', j->>'state' from (select pg_temp.pat('one', 'لا يوجد، بنسلين') j) z;
insert into _r(step, ok, detail) select '05 nothing written is still «not asked»', j->>'state' = 'not_asked', j->>'state' from (select pg_temp.pat('blank', null) j) z;
insert into _r(step, ok, detail) select '06 no text that read as «none» turned into something else', not exists (select 1 from _old where was and not public.allergy_none(t)), '';
insert into _r(step, ok, detail) select '07 counts only: different texts in the pre-examinations / newly read as «none»', true, count(*) || ' / ' || count(*) filter (where not was and public.allergy_none(t)) from _old;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> 'd8b3c377590abb1856a3168e5e718855' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
end $$;
-- grant-decision: public.allergy_none
CREATE OR REPLACE FUNCTION public.allergy_none(p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select public.allergy_norm(p) ~ '^(لا|لا يوجد|لا توجد|لايوجد|لاتوجد|مفيش|مافيش|no|none|nil|nka|nkda)( (اي )?(حساسيه|allergy|allergies)( (من|ضد) (اي )?(ال)?(ادويه|دواء))?)?$'
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.allergy_none(text)'::regprocedure)) <> '7a1815c549fb006c76b013e9ce2ea7fc' then raise exception 'لم ترجع الدالة إلى نصها السابق — لم يُرجَع أي شيء'; end if;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
