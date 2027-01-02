-- LIVE dry-run of 20270104110000_screen_qr_checkin.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
-- Invented people only; no real person, text or amount is printed (counts at most). Expected: 16 rows, all PASS. Written by a script: tests/live-dry-runs-in-step.cjs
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
do $t$ declare ws uuid; pr uuid; sv uuid; own uuid; t0 timestamptz; s clinic_reception.journey_settings; x text; begin
  select id, owner_id into ws, own from clinic_reception.workspaces where mode = 'live' order by created_at limit 1; insert into _v values ('ws', ws);
  insert into clinic_reception.journey_settings(workspace_id) values (ws) on conflict (workspace_id) do nothing; select * into s from clinic_reception.journey_settings where workspace_id = ws;
  if s.clinic_lat is null or s.clinic_lng is null then update clinic_reception.journey_settings set clinic_lat = 31.2, clinic_lng = 29.9 where workspace_id = ws; end if;
  if not s.qr_enabled then update clinic_reception.journey_settings set qr_enabled = true where workspace_id = ws; end if;
  insert into clinic_reception.providers(id, workspace_id, name, department, branch, capacity, booking_gap) values (pg_temp.v('pr'), ws, 'د. تجربة ' || pg_temp.letters('q' || random()), 'باطنة', 'تجربة', 9, false);
  insert into clinic_reception.services(id, workspace_id, code, name, department, price, minutes) values (pg_temp.v('sv'), ws, 'DRY-' || left(pg_temp.v('sv')::text, 8), 'خدمة تجربة ' || pg_temp.letters('s' || random()), 'باطنة', 0, 10);
  t0 := least(now(), ((clinic_reception.today() + 1)::timestamp at time zone 'Africa/Cairo') - interval '5 minutes');
  foreach x in array array['one', 'two'] loop
    insert into public.patients(id, patient_code, full_name, phone, age, gender) values (pg_temp.v('p.' || x), 'DRY-' || left(pg_temp.v('p.' || x)::text, 8), 'مريض تجربة ' || pg_temp.letters(x || random()), pg_temp.phone(), 30, 'male');
    insert into clinic_reception.patients(id, workspace_id, patient_id, file_no, name, phone, created_by) select pg_temp.v('rp.' || x), ws, p.id, p.patient_code, p.full_name, p.phone, own from public.patients p where p.id = pg_temp.v('p.' || x);
    insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, created_by) values (pg_temp.v('ap.' || x), ws, pg_temp.v('rp.' || x), pg_temp.v('pr'), pg_temp.v('sv'), t0, t0 + interval '10 minutes', own);
  end loop;
  insert into clinic_reception.display_sessions(id, workspace_id, expires_at, created_by) values (pg_temp.v('ds'), ws, now() + interval '1 hour', own);
  insert into clinic_reception.display_qr_tokens(session_id, workspace_id, token, expires_at) values (pg_temp.v('ds'), ws, pg_temp.v('scr'), now() + interval '10 minutes');
end $t$;
-- the patient's phone: search by number, or press «تسجيل الوصول»
create function pg_temp.find(p_phone text, p_far numeric default 0) returns jsonb language sql as $f$ select pg_temp.as_(null, format('select public.clinic_reception_checkin_candidates_screen(%L, %L, %s, %s, 10)', pg_temp.v('scr'), p_phone, s.clinic_lat + p_far, s.clinic_lng)) from clinic_reception.journey_settings s where s.workspace_id = pg_temp.v('ws') $f$;
create function pg_temp.press(p_ap text, p_phone text, p_far numeric default 0) returns jsonb language sql as $f$ select pg_temp.as_(null, format('select public.clinic_reception_checkin_static_screen(%L, %L, %L, %s, %s, 10)', pg_temp.v('scr'), pg_temp.v('ap.' || p_ap), p_phone, s.clinic_lat + p_far, s.clinic_lng)) from clinic_reception.journey_settings s where s.workspace_id = pg_temp.v('ws') $f$;
create function pg_temp.ph(p text) returns text language sql as $f$ select phone from public.patients where id = pg_temp.v('p.' || p) $f$;
insert into _r(step, ok, detail) select '00 the fault before: no arrival is recorded', r->>'_error' ~ 'ambiguous', left(r::text, 120) from (select pg_temp.press('one', pg_temp.ph('one')) r) z;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)'::regprocedure)) = '241a48038ac867125d270e7319b1d8b0' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)'::regprocedure)) <> '0f41a76d045e1e0d8c56f3878d2cf18f' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)'::regprocedure)) <> '529bc26197c423153f15e0f1c9559cc6' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)'::regprocedure)) <> '9e9e6f38cadd7e4f7033b31c2298be11' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.clinic_reception_checkin_static
-- grant-decision: public.clinic_reception_checkin_candidates
-- grant-decision: public.clinic_reception_checkin_candidates_screen
CREATE OR REPLACE FUNCTION public.clinic_reception_checkin_static(p_appointment uuid, p_phone text, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_accuracy double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare ap clinic_reception.appointments%rowtype; actor uuid; tok uuid;begin
  select a.* into ap
  from clinic_reception.appointments a
  join clinic_reception.workspaces w on w.id=a.workspace_id and w.mode='live'
  join clinic_reception.patients p on p.id=a.patient_id
  where a.id=p_appointment
    and a.status in ('booked','arrived')
    and (a.starts_at at time zone 'Africa/Cairo')::date=clinic_reception.today()
    and clinic_reception.phone_key(p.phone)=clinic_reception.phone_key(p_phone)
  for update of a;
  if not found then raise exception 'لم نجد حجز اليوم بهذه البيانات'; end if;
  select owner_id into actor from clinic_reception.workspaces where id=ap.workspace_id;
  insert into clinic_reception.checkin_tokens(workspace_id,appointment_id,expires_at,created_by)
  values(ap.workspace_id,ap.id,now()+interval '10 minutes',actor) returning token into tok;
  return public.clinic_reception_checkin_public(tok,p_lat,p_lng,p_accuracy);
end $function$;
CREATE OR REPLACE FUNCTION public.clinic_reception_checkin_candidates(p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare s clinic_reception.journey_settings%rowtype; ws uuid; dist double precision; result jsonb;
begin
  select w.id into ws
  from clinic_reception.workspaces w
  join clinic_reception.settings st on st.id=w.id
  where w.mode='live' and st.live_enabled
  order by w.created_at
  limit 1;
  if ws is null then return '[]'::jsonb; end if;
  select * into s from clinic_reception.journey_settings where workspace_id=ws;
  if coalesce(s.location_required,true) then
    if s.clinic_lat is null or s.clinic_lng is null then raise exception 'موقع المركز لم يتم اعتماده بعد لتسجيل الوصول بالـ QR'; end if;
    if p_lat is null or p_lng is null then raise exception 'فعّل الموقع لإكمال تسجيل الوصول'; end if;
    dist:=6371000*2*asin(sqrt(power(sin(radians(p_lat-s.clinic_lat)/2),2)+cos(radians(s.clinic_lat))*cos(radians(p_lat))*power(sin(radians(p_lng-s.clinic_lng)/2),2)));
    if dist>s.radius_meters+least(coalesce(p_accuracy,0),100) then raise exception 'أنت خارج نطاق المركز المسموح لتسجيل الوصول'; end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('appointment_id',a.id,'starts_at',a.starts_at,'provider_name',pr.name,'service_name',sv.name) order by a.starts_at),'[]'::jsonb)
  into result
  from clinic_reception.appointments a
  join clinic_reception.workspaces w on w.id=a.workspace_id and w.mode='live'
  join clinic_reception.patients p on p.id=a.patient_id
  join clinic_reception.providers pr on pr.id=a.provider_id
  join clinic_reception.services sv on sv.id=a.service_id
  where a.workspace_id=ws
    and clinic_reception.phone_key(p.phone)=clinic_reception.phone_key(p_phone)
    and (a.starts_at at time zone 'Africa/Cairo')::date=clinic_reception.today()
    and a.status in ('booked','arrived');
  return result;
end $function$;
CREATE OR REPLACE FUNCTION public.clinic_reception_checkin_candidates_screen(p_screen_token uuid, p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  ws uuid;
  s clinic_reception.journey_settings%rowtype;
  dist double precision;
  result jsonb;
begin
  select q.workspace_id into ws
  from clinic_reception.display_qr_tokens q
  join clinic_reception.display_sessions ds on ds.id=q.session_id
  where q.token=p_screen_token
    and q.expires_at>now()
    and ds.revoked_at is null
    and ds.expires_at>now();
  if ws is null then raise exception 'الكود اتجدد. امسح الكود الظاهر على الشاشة مرة أخرى'; end if;

  select * into s from clinic_reception.journey_settings where workspace_id=ws;
  if not coalesce(s.qr_enabled,true) then raise exception 'تسجيل الوصول بالـ QR غير مفعل'; end if;
  if coalesce(s.location_required,true) then
    if s.clinic_lat is null or s.clinic_lng is null then raise exception 'موقع المركز لم يتم اعتماده بعد لتسجيل الوصول بالـ QR'; end if;
    if p_lat is null or p_lng is null then raise exception 'فعّل الموقع لإكمال تسجيل الوصول'; end if;
    dist:=6371000*2*asin(sqrt(power(sin(radians(p_lat-s.clinic_lat)/2),2)+cos(radians(s.clinic_lat))*cos(radians(p_lat))*power(sin(radians(p_lng-s.clinic_lng)/2),2)));
    if dist>s.radius_meters+least(coalesce(p_accuracy,0),100) then raise exception 'أنت خارج نطاق المركز المسموح لتسجيل الوصول'; end if;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('appointment_id',a.id,'starts_at',a.starts_at,'provider_name',pr.name,'service_name',sv.name) order by a.starts_at),'[]'::jsonb)
  into result
  from clinic_reception.appointments a
  join clinic_reception.workspaces w on w.id=a.workspace_id and w.mode='live'
  join clinic_reception.patients p on p.id=a.patient_id
  join clinic_reception.providers pr on pr.id=a.provider_id
  join clinic_reception.services sv on sv.id=a.service_id
  where a.workspace_id=ws
    and clinic_reception.phone_key(p.phone)=clinic_reception.phone_key(p_phone)
    and (a.starts_at at time zone 'Africa/Cairo')::date=clinic_reception.today()
    and a.status in ('booked','arrived');
  return result;
end
$function$;
do $$ begin
  if md5(pg_get_functiondef('public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)'::regprocedure)) <> '241a48038ac867125d270e7319b1d8b0' then raise exception 'نص الدالة على السيرفر بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)'::regprocedure)) <> '5d0bd22ffeed84655d1b707de98fb989' then raise exception 'نص الدالة على السيرفر بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)'::regprocedure)) <> '6d28ba809555181d223ad00dbf5cfb62' then raise exception 'نص الدالة على السيرفر بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['clinic_reception_checkin_candidates', 'clinic_reception_checkin_candidates_screen', 'clinic_reception_checkin_static']) = '' and pg_temp.acl() = (select a from _acl), pg_temp.odd(array['clinic_reception_checkin_candidates', 'clinic_reception_checkin_candidates_screen', 'clinic_reception_checkin_static']);
do $t$
declare at text := 'find'; s text; j jsonb; n int; x text; p text := pg_temp.ph('one'); i int := 1; begin begin
  foreach x in array array[p, '+2' || p, '002' || p, substr(p, 1, 4) || ' ' || substr(p, 5)] loop i := i + 1; j := pg_temp.find(x);
    insert into _r(step, ok, detail) values (lpad(i::text, 2, '0') || ' the booking is found by the number written in way ' || (i - 1), j->0->>'appointment_id' = pg_temp.v('ap.one')::text and jsonb_array_length(j) = 1, left(coalesce(j->>'_error', jsonb_array_length(j) || ' found'), 120)); end loop;
  j := pg_temp.find(right(p, 7)); insert into _r(step, ok, detail) values ('06 seven digits find nothing', j = '[]', left(j::text, 80));
  j := pg_temp.find(p, 1); insert into _r(step, ok, detail) values ('07 far from the clinic: refused, nothing shown', j->>'_error' ~ 'خارج نطاق', left(j::text, 120));
  at := 'press'; j := pg_temp.press('one', pg_temp.ph('two')); insert into _r(step, ok, detail) values ('08 another person''s number does not record this booking', j->>'_error' ~ 'لم نجد', left(j::text, 120));
  j := pg_temp.press('one', p, 1); insert into _r(step, ok, detail) values ('09 far from the clinic: no arrival', j ? '_error' and (select status from clinic_reception.appointments where id = pg_temp.v('ap.one')) = 'booked', left(j::text, 120));
  j := pg_temp.press('one', '+2' || p);
  select count(*) into n from clinic_reception.visits where appointment_id = pg_temp.v('ap.one');
  insert into _r(step, ok, detail) values ('10 the arrival is recorded, with one visit', j->>'ok' = 'true' and n = 1 and (select status = 'arrived' and arrived_at is not null from clinic_reception.appointments where id = pg_temp.v('ap.one')), left(coalesce(j->>'_error', n || ' visit'), 160));
  j := pg_temp.press('one', p); select count(*) into n from clinic_reception.visits where appointment_id = pg_temp.v('ap.one');
  insert into _r(step, ok, detail) values ('11 a second press makes no second visit and no second service', n = 1 and (select count(*) from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where v.appointment_id = pg_temp.v('ap.one')) = 1, n::text);
  insert into _r(step, ok, detail) values ('12 the other booking is untouched', (select status from clinic_reception.appointments where id = pg_temp.v('ap.two')) = 'booked', '');
  insert into _r(step, ok, detail) values ('13 the two doors without a screen code stay closed to the public', not has_function_privilege('anon', 'public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)', 'execute') and not has_function_privilege('anon', 'public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)', 'execute'), '');
exception when others then get stacked diagnostics s = message_text; insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, left(s, 200)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.clinic_reception_checkin_static(uuid,text,double precision,double precision,double precision)'::regprocedure)) <> '241a48038ac867125d270e7319b1d8b0' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_candidates(text,double precision,double precision,double precision)'::regprocedure)) <> '5d0bd22ffeed84655d1b707de98fb989' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_checkin_candidates_screen(uuid,text,double precision,double precision,double precision)'::regprocedure)) <> '6d28ba809555181d223ad00dbf5cfb62' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
end $$;
-- grant-decision: public.clinic_reception_checkin_static
-- grant-decision: public.clinic_reception_checkin_candidates
-- grant-decision: public.clinic_reception_checkin_candidates_screen
CREATE OR REPLACE FUNCTION public.clinic_reception_checkin_static(p_appointment uuid, p_phone text, p_lat double precision DEFAULT NULL::double precision, p_lng double precision DEFAULT NULL::double precision, p_accuracy double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare a clinic_reception.appointments%rowtype; actor uuid; tok uuid;begin
  select a.* into a
  from clinic_reception.appointments a
  join clinic_reception.workspaces w on w.id=a.workspace_id and w.mode='live'
  join clinic_reception.patients p on p.id=a.patient_id
  where a.id=p_appointment
    and a.status in ('booked','arrived')
    and (a.starts_at at time zone 'Africa/Cairo')::date=clinic_reception.today()
    and regexp_replace(p.phone,'\D','','g')=regexp_replace(p_phone,'\D','','g')
    and length(regexp_replace(p_phone,'\D','','g'))>=8
  for update of a;
  if not found then raise exception 'لم نجد حجز اليوم بهذه البيانات'; end if;
  select owner_id into actor from clinic_reception.workspaces where id=a.workspace_id;
  insert into clinic_reception.checkin_tokens(workspace_id,appointment_id,expires_at,created_by)
  values(a.workspace_id,a.id,now()+interval '10 minutes',actor) returning token into tok;
  return public.clinic_reception_checkin_public(tok,p_lat,p_lng,p_accuracy);
end $function$;
CREATE OR REPLACE FUNCTION public.clinic_reception_checkin_candidates(p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare s clinic_reception.journey_settings%rowtype; ws uuid; dist double precision; result jsonb;
begin
  select w.id into ws
  from clinic_reception.workspaces w
  join clinic_reception.settings st on st.id=w.id
  where w.mode='live' and st.live_enabled
  order by w.created_at
  limit 1;
  if ws is null then return '[]'::jsonb; end if;
  select * into s from clinic_reception.journey_settings where workspace_id=ws;
  if coalesce(s.location_required,true) then
    if s.clinic_lat is null or s.clinic_lng is null then raise exception 'موقع المركز لم يتم اعتماده بعد لتسجيل الوصول بالـ QR'; end if;
    if p_lat is null or p_lng is null then raise exception 'فعّل الموقع لإكمال تسجيل الوصول'; end if;
    dist:=6371000*2*asin(sqrt(power(sin(radians(p_lat-s.clinic_lat)/2),2)+cos(radians(s.clinic_lat))*cos(radians(p_lat))*power(sin(radians(p_lng-s.clinic_lng)/2),2)));
    if dist>s.radius_meters+least(coalesce(p_accuracy,0),100) then raise exception 'أنت خارج نطاق المركز المسموح لتسجيل الوصول'; end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('appointment_id',a.id,'starts_at',a.starts_at,'provider_name',pr.name,'service_name',sv.name) order by a.starts_at),'[]'::jsonb)
  into result
  from clinic_reception.appointments a
  join clinic_reception.workspaces w on w.id=a.workspace_id and w.mode='live'
  join clinic_reception.patients p on p.id=a.patient_id
  join clinic_reception.providers pr on pr.id=a.provider_id
  join clinic_reception.services sv on sv.id=a.service_id
  where a.workspace_id=ws
    and regexp_replace(p.phone,'\D','','g')=regexp_replace(p_phone,'\D','','g')
    and length(regexp_replace(p_phone,'\D','','g'))>=8
    and (a.starts_at at time zone 'Africa/Cairo')::date=clinic_reception.today()
    and a.status in ('booked','arrived');
  return result;
end $function$;
CREATE OR REPLACE FUNCTION public.clinic_reception_checkin_candidates_screen(p_screen_token uuid, p_phone text, p_lat double precision, p_lng double precision, p_accuracy double precision DEFAULT NULL::double precision)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  ws uuid;
  s clinic_reception.journey_settings%rowtype;
  dist double precision;
  result jsonb;
begin
  select q.workspace_id into ws
  from clinic_reception.display_qr_tokens q
  join clinic_reception.display_sessions ds on ds.id=q.session_id
  where q.token=p_screen_token
    and q.expires_at>now()
    and ds.revoked_at is null
    and ds.expires_at>now();
  if ws is null then raise exception 'الكود اتجدد. امسح الكود الظاهر على الشاشة مرة أخرى'; end if;

  select * into s from clinic_reception.journey_settings where workspace_id=ws;
  if not coalesce(s.qr_enabled,true) then raise exception 'تسجيل الوصول بالـ QR غير مفعل'; end if;
  if coalesce(s.location_required,true) then
    if s.clinic_lat is null or s.clinic_lng is null then raise exception 'موقع المركز لم يتم اعتماده بعد لتسجيل الوصول بالـ QR'; end if;
    if p_lat is null or p_lng is null then raise exception 'فعّل الموقع لإكمال تسجيل الوصول'; end if;
    dist:=6371000*2*asin(sqrt(power(sin(radians(p_lat-s.clinic_lat)/2),2)+cos(radians(s.clinic_lat))*cos(radians(p_lat))*power(sin(radians(p_lng-s.clinic_lng)/2),2)));
    if dist>s.radius_meters+least(coalesce(p_accuracy,0),100) then raise exception 'أنت خارج نطاق المركز المسموح لتسجيل الوصول'; end if;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('appointment_id',a.id,'starts_at',a.starts_at,'provider_name',pr.name,'service_name',sv.name) order by a.starts_at),'[]'::jsonb)
  into result
  from clinic_reception.appointments a
  join clinic_reception.workspaces w on w.id=a.workspace_id and w.mode='live'
  join clinic_reception.patients p on p.id=a.patient_id
  join clinic_reception.providers pr on pr.id=a.provider_id
  join clinic_reception.services sv on sv.id=a.service_id
  where a.workspace_id=ws
    and regexp_replace(p.phone,'[^0-9]','','g')=regexp_replace(p_phone,'[^0-9]','','g')
    and length(regexp_replace(p_phone,'[^0-9]','','g'))>=8
    and (a.starts_at at time zone 'Africa/Cairo')::date=clinic_reception.today()
    and a.status in ('booked','arrived');
  return result;
end
$function$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
