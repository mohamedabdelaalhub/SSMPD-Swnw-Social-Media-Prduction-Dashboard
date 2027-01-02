-- LIVE dry-run of 20270104120000_lead_booking_who.sql and its rollback. ONE transaction ending in ROLLBACK, run as postgres: nothing is kept.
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
do $t$ declare x record; begin
  perform pg_temp.person('desk', 'reception'); perform pg_temp.person('cs', 'customer_service'); perform pg_temp.person('csb', 'customer_service'); perform pg_temp.person('nurse', 'nursing');
  insert into _v select 'ws', id from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  create temp table _ph on commit drop as select k, pg_temp.phone() ph from unnest(array['fam', 'solo', 'pair', 'free']) k;
  for x in select * from (values ('mother', 'fam', 'سيدة تجربة عائلة'), ('solo', 'solo', 'مريض تجربة وحيد'), ('pa', 'pair', 'أخ تجربة كبير'), ('pb', 'pair', 'أخت تجربة صغيرة')) q(k, ph, nm) loop
    insert into public.patients(id, patient_code, full_name, phone, phone_normalized, age, gender) select pg_temp.v('p.' || x.k), 'DRY-' || left(pg_temp.v('p.' || x.k)::text, 8), x.nm, f.ph, '+2' || f.ph, 40, 'male' from _ph f where f.k = x.ph; end loop;
  for x in select * from (values ('son', 'fam', 'ابن تجربة عائلة', 'mother'), ('same', 'solo', 'مريض تجربة', 'solo'), ('two', 'pair', 'أخت تجربة صغيرة', null), ('who', 'pair', 'خال تجربة بعيد', null), ('new', 'free', 'زائر تجربة جديد', null)) q(k, ph, nm, link) loop
    insert into public.leads(id, customer_name, phone_raw, phone_normalized, source, interested_service, patient_id, patient_type, assigned_to)
      select pg_temp.v('l.' || x.k), x.nm, f.ph, '+2' || f.ph, 'phone', 'checkup', case when x.link is not null then pg_temp.v('p.' || x.link) end, 'existing', pg_temp.v('a.cs') from _ph f where f.k = x.ph; end loop;
end $t$;
create function pg_temp.book(p_who text, p_lead text, p_d jsonb default '{}') returns jsonb language sql as $f$ select pg_temp.as_(p_who, format('select public.clinic_reception_prepare_lead(%L, %L)', pg_temp.v('l.' || p_lead), p_d)) $f$;
savepoint before_;
insert into _r(step, ok, detail) select '00 the fault before: the son''s lead opens his mother''s file', r->>'patient_id' = pg_temp.v('p.mother')::text, left(coalesce(r->>'_error', ''), 120) from (select pg_temp.book('desk', 'son') r) z;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.clinic_reception_prepare_lead(uuid,jsonb)'::regprocedure)) = '7b4828b090137396e95f09834ed78b28' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if md5(pg_get_functiondef('public.clinic_reception_prepare_lead(uuid,jsonb)'::regprocedure)) <> '60a145a1132c8680c8c40d4c87b14866' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
-- grant-decision: public.clinic_reception_prepare_lead
CREATE OR REPLACE FUNCTION public.clinic_reception_prepare_lead(p_lead uuid, p_details jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();l public.leads%rowtype;p public.patients%rowtype;w uuid;n text;ph text;a integer;created boolean:=false;linked jsonb;matches integer;chosen uuid;files jsonb;
begin
 if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية حجز من الليدز' using errcode='42501';end if;
 if jsonb_typeof(p_details) is distinct from 'object' or octet_length(p_details::text)>4000 then raise exception 'بيانات غير صالحة';end if;
 select * into l from public.leads where id=p_lead for update;
 if not found or not(public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('reception') or public.has_role('customer_service') and l.assigned_to=me) then raise exception 'الليد خارج صلاحيتك' using errcode='42501';end if;
 select id into w from clinic_reception.workspaces where mode='live' and (select live_enabled from clinic_reception.settings where id);
 if w is null then raise exception 'مساحة الحجز المتصلة غير متاحة؛ راجع الإدارة';end if;
 perform clinic_reception.access(w,'book');
 chosen:=nullif(p_details->>'patient_id','')::uuid; -- the file a person picked; a typed name without a file never falls back to the linked one
 if p_details='{}'::jsonb then
  -- nobody has said yet who the visit is for: the linked file and every active file on the lead's phone, «fits» = the lead's name is that file's name (whole, or its first words)
  select jsonb_agg(jsonb_build_object('patient_id',x.id,'full_name',x.full_name,'patient_code',x.patient_code,'age',x.age,'fits',x.fits,'linked',x.linked) order by x.linked desc,x.created_at)
   into files from (select pt.id,pt.full_name,pt.patient_code,pt.age,pt.created_at,pt.id is not distinct from l.patient_id linked,
     psychcare.name(l.customer_name)<>'' and psychcare.name(pt.full_name)<>'' and (starts_with(psychcare.name(pt.full_name)||' ',psychcare.name(l.customer_name)||' ') or starts_with(psychcare.name(l.customer_name)||' ',psychcare.name(pt.full_name)||' ')) fits
    from public.patients pt where pt.status='active' and (pt.id=l.patient_id or length(psychcare.phone(coalesce(l.phone_raw,l.phone_normalized)))>=8 and psychcare.phone(pt.phone)=psychcare.phone(coalesce(l.phone_raw,l.phone_normalized)) and public.patient_branch_ok(pt.branch_id))) x;
  select case when bool_or((f->>'linked')::boolean) or count(*)=1 then ((array_agg(f->>'patient_id' order by (f->>'linked')::boolean desc))[1])::uuid end into chosen
   from jsonb_array_elements(coalesce(files,'[]'::jsonb)) f where (f->>'fits')::boolean;
  if chosen is null and files is not null then
   return jsonb_build_object('needs_details',true,'ask_who',true,'files',files,'workspace',w,'full_name',l.customer_name,'phone',coalesce(l.phone_raw,l.phone_normalized),'age',null,'patient_id',null);
  end if;
  chosen:=coalesce(chosen,l.patient_id); -- a linked file that is not active still stops below, as before
 end if;
 if chosen is not null then
  select * into p from public.patients where id=chosen and status='active' for update;
  if not found then raise exception 'ملف المريض غير متاح؛ راجع الأرشيف';end if;
 end if;
 n:=case when trim(coalesce(p.full_name,'')) ~ '[[:alpha:]]+[[:space:]]+[[:alpha:]]+' then p.full_name else coalesce(nullif(trim(p_details->>'full_name'),''),nullif(trim(p.full_name),''),l.customer_name) end;
 ph:=case when psychcare.phone(p.phone) ~ '^[0-9]{8,15}$' then p.phone else coalesce(nullif(trim(p_details->>'phone'),''),nullif(trim(p.phone),''),l.phone_raw,l.phone_normalized) end;
 a:=coalesce(p.age,nullif(p_details->>'age','')::integer);
 if p.id is null then
  perform pg_advisory_xact_lock(hashtextextended(psychcare.phone(ph),781));
  select count(*) into matches from public.patients x where psychcare.phone(x.phone)=psychcare.phone(ph) and psychcare.name(x.full_name)=psychcare.name(n);
  if matches>1 then raise exception 'يوجد أكثر من ملف مطابق؛ اختر رقم الملف من البحث';end if;
  if matches=1 then
   select * into p from public.patients x where psychcare.phone(x.phone)=psychcare.phone(ph) and psychcare.name(x.full_name)=psychcare.name(n) for update;
   if p.status<>'active' then raise exception 'الملف المطابق غير نشط؛ راجع الأرشيف';end if;
   n:=p.full_name;ph:=p.phone;a:=coalesce(p.age,a);
  end if;
 end if;
 if p_details-'patient_id'='{}'::jsonb then
  if p.id is null or a is null or trim(coalesce(n,'')) !~ '[[:alpha:]]+[[:space:]]+[[:alpha:]]+' or psychcare.phone(ph)!~'^[0-9]{8,15}$' then
   return jsonb_build_object('needs_details',true,'workspace',w,'full_name',n,'phone',ph,'age',a,'patient_id',p.id);
  end if;
 end if;
 perform psychcare.check_basics(n,ph,a);
 if p.id is null then
  insert into public.patients(full_name,phone,phone_normalized,age,created_by) values(n,ph,'+'||psychcare.phone(ph),a,me) returning * into p;created:=true;
 elsif (p.full_name,p.phone,p.age) is distinct from (n,ph,a) then
  update public.patients set full_name=n,phone=ph,phone_normalized='+'||psychcare.phone(ph),age=a where id=p.id returning * into p;
 end if;
 update public.leads set patient_id=p.id,patient_type=case when l.patient_id is distinct from p.id or patient_type is null then case when created then 'new' else 'existing' end else patient_type end where id=l.id;
 linked:=public.clinic_reception_command(w,'patient_attach',jsonb_build_object('patient_id',p.id),gen_random_uuid());
 insert into clinic_reception.audit(workspace_id,actor_id,action,entity_id,detail) values(w,me,'lead_patient_prepared',p.id,jsonb_build_object('lead_id',l.id,'created',created));
 return jsonb_build_object('needs_details',false,'workspace',w,'patient_id',p.id,'reception_patient_id',linked->>'id','patient_code',p.patient_code,'created',created);
end $function$;
do $$ begin
  if md5(pg_get_functiondef('public.clinic_reception_prepare_lead(uuid,jsonb)'::regprocedure)) <> '7b4828b090137396e95f09834ed78b28' then raise exception 'نص الدالة بعد التطبيق مختلف عن المتوقع — لم يُطبَّق أي شيء'; end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
insert into _r(step, ok, detail) select '01 only what should change did; owners and rights as before', pg_temp.odd(array['clinic_reception_prepare_lead']) = '' and pg_temp.acl() = (select a from _acl), pg_temp.odd(array['clinic_reception_prepare_lead']);
do $t$
declare at text := 'ask'; s text; j jsonb; n int; n0 int; d jsonb; begin begin
  select count(*) into n0 from public.patients;
  j := pg_temp.book('desk', 'son');
  insert into _r(step, ok, detail) values ('02 the son''s lead: the screen asks who it is for, with the mother''s file as a choice', j->>'ask_who' = 'true' and jsonb_array_length(j->'files') = 1 and j->'files'->0->>'patient_id' = pg_temp.v('p.mother')::text and j->>'patient_id' is null, left(coalesce(j->>'_error', ''), 160));
  insert into _r(step, ok, detail) select '03 asking writes nothing', (select count(*) from public.patients) = n0 and l.patient_id = pg_temp.v('p.mother'), '' from public.leads l where l.id = pg_temp.v('l.son');
  j := pg_temp.book('desk', 'same'); insert into _r(step, ok, detail) values ('04 the lead''s name is the first words of the file''s: no question', j->>'needs_details' = 'false' and j->>'patient_id' = pg_temp.v('p.solo')::text, left(coalesce(j->>'_error', j::text), 160));
  j := pg_temp.book('cs', 'two'); insert into _r(step, ok, detail) values ('05 two files on the phone, one has the name: that one', j->>'needs_details' = 'false' and j->>'patient_id' = pg_temp.v('p.pb')::text, left(coalesce(j->>'_error', ''), 160));
  j := pg_temp.book('cs', 'who'); insert into _r(step, ok, detail) values ('06 two files, neither has the name: both are offered', j->>'ask_who' = 'true' and jsonb_array_length(j->'files') = 2, left(coalesce(j->>'_error', ''), 160));
  j := pg_temp.book('desk', 'who', jsonb_build_object('patient_id', pg_temp.v('p.pa'))); insert into _r(step, ok, detail) values ('07 the file a person picks is used', j->>'patient_id' = pg_temp.v('p.pa')::text, left(coalesce(j->>'_error', ''), 160));
  select jsonb_build_object('full_name', 'ابن تجربة عائلة', 'phone', ph, 'age', 9) into d from _ph where k = 'fam';
  j := pg_temp.book('desk', 'son', d); insert into _r(step, ok, detail) values ('08 «حد تاني» with a name: a new file, never the mother''s', j->>'created' = 'true' and j->>'patient_id' <> pg_temp.v('p.mother')::text, left(coalesce(j->>'_error', ''), 160));
  insert into _r(step, ok, detail) select '09 the lead follows the new file', l.patient_id::text = j->>'patient_id' and l.patient_type = 'new', coalesce(l.patient_type, '') from public.leads l where l.id = pg_temp.v('l.son');
  j := pg_temp.book('desk', 'son', d); insert into _r(step, ok, detail) values ('10 the same press again makes no second file', j->>'created' = 'false' and (select count(*) from public.patients) = n0 + 1, left(coalesce(j->>'_error', ''), 160));
  j := pg_temp.book('desk', 'new'); insert into _r(step, ok, detail) values ('11 a number with no file: the details form, as before', j->>'needs_details' = 'true' and not j ? 'ask_who', left(coalesce(j->>'_error', ''), 160));
  insert into _r(step, ok, detail) values ('12 the mother''s file is as it was', (select full_name = 'سيدة تجربة عائلة' and age = 40 from public.patients where id = pg_temp.v('p.mother')), '');
  j := pg_temp.book('csb', 'who'); insert into _r(step, ok, detail) values ('13 customer service on somebody else''s lead: refused, no name told', j ? '_error' and not j ? 'files', left(j::text, 120));
  j := pg_temp.book('nurse', 'son'); insert into _r(step, ok, detail) values ('14 a nurse: refused', j ? '_error', left(j::text, 120));
exception when others then get stacked diagnostics s = message_text; insert into _r(step, ok, detail) values ('XX stopped at ' || at, false, left(s, 200)); end;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if md5(pg_get_functiondef('public.clinic_reception_prepare_lead(uuid,jsonb)'::regprocedure)) <> '7b4828b090137396e95f09834ed78b28' then raise exception 'نص الدالة على السيرفر مختلف عن المتوقع — لم يُرجَع أي شيء'; end if;
end $$;
-- grant-decision: public.clinic_reception_prepare_lead
CREATE OR REPLACE FUNCTION public.clinic_reception_prepare_lead(p_lead uuid, p_details jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=public.my_admin_id();l public.leads%rowtype;p public.patients%rowtype;w uuid;n text;ph text;a integer;created boolean:=false;linked jsonb;matches integer;chosen uuid;
begin
 if me is null or not public.can_access_leads() then raise exception 'لا توجد صلاحية حجز من الليدز' using errcode='42501';end if;
 if jsonb_typeof(p_details) is distinct from 'object' or octet_length(p_details::text)>4000 then raise exception 'بيانات غير صالحة';end if;
 select * into l from public.leads where id=p_lead for update;
 if not found or not(public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('reception') or public.has_role('customer_service') and l.assigned_to=me) then raise exception 'الليد خارج صلاحيتك' using errcode='42501';end if;
 select id into w from clinic_reception.workspaces where mode='live' and (select live_enabled from clinic_reception.settings where id);
 if w is null then raise exception 'مساحة الحجز المتصلة غير متاحة؛ راجع الإدارة';end if;
 perform clinic_reception.access(w,'book');
 chosen:=coalesce(l.patient_id,nullif(p_details->>'patient_id','')::uuid);
 if chosen is not null then
  select * into p from public.patients where id=chosen and status='active' for update;
  if not found then raise exception 'ملف المريض غير متاح؛ راجع الأرشيف';end if;
 end if;
 n:=case when trim(coalesce(p.full_name,'')) ~ '[[:alpha:]]+[[:space:]]+[[:alpha:]]+' then p.full_name else coalesce(nullif(trim(p_details->>'full_name'),''),nullif(trim(p.full_name),''),l.customer_name) end;
 ph:=case when psychcare.phone(p.phone) ~ '^[0-9]{8,15}$' then p.phone else coalesce(nullif(trim(p_details->>'phone'),''),nullif(trim(p.phone),''),l.phone_raw,l.phone_normalized) end;
 a:=coalesce(p.age,nullif(p_details->>'age','')::integer);
 if p.id is null then
  perform pg_advisory_xact_lock(hashtextextended(psychcare.phone(ph),781));
  select count(*) into matches from public.patients x where psychcare.phone(x.phone)=psychcare.phone(ph) and psychcare.name(x.full_name)=psychcare.name(n);
  if matches>1 then raise exception 'يوجد أكثر من ملف مطابق؛ اختر رقم الملف من البحث';end if;
  if matches=1 then
   select * into p from public.patients x where psychcare.phone(x.phone)=psychcare.phone(ph) and psychcare.name(x.full_name)=psychcare.name(n) for update;
   if p.status<>'active' then raise exception 'الملف المطابق غير نشط؛ راجع الأرشيف';end if;
   n:=p.full_name;ph:=p.phone;a:=coalesce(p.age,a);
  end if;
 end if;
 if p_details='{}'::jsonb then
  if p.id is null or a is null or trim(coalesce(n,'')) !~ '[[:alpha:]]+[[:space:]]+[[:alpha:]]+' or psychcare.phone(ph)!~'^[0-9]{8,15}$' then
   return jsonb_build_object('needs_details',true,'workspace',w,'full_name',n,'phone',ph,'age',a,'patient_id',p.id);
  end if;
 end if;
 perform psychcare.check_basics(n,ph,a);
 if p.id is null then
  insert into public.patients(full_name,phone,phone_normalized,age,created_by) values(n,ph,'+'||psychcare.phone(ph),a,me) returning * into p;created:=true;
 elsif (p.full_name,p.phone,p.age) is distinct from (n,ph,a) then
  update public.patients set full_name=n,phone=ph,phone_normalized='+'||psychcare.phone(ph),age=a where id=p.id returning * into p;
 end if;
 update public.leads set patient_id=p.id,patient_type=coalesce(patient_type,case when created then 'new' else 'existing' end) where id=l.id;
 linked:=public.clinic_reception_command(w,'patient_attach',jsonb_build_object('patient_id',p.id),gen_random_uuid());
 insert into clinic_reception.audit(workspace_id,actor_id,action,entity_id,detail) values(w,me,'lead_patient_prepared',p.id,jsonb_build_object('lead_id',l.id,'created',created));
 return jsonb_build_object('needs_details',false,'workspace',w,'patient_id',p.id,'reception_patient_id',linked->>'id','patient_code',p.patient_code,'created',created);
end $function$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '98 rollback: every function letter for letter, rights as before', pg_temp.changed() = '', pg_temp.changed();
insert into _r(step, ok, detail) select '999 all', bool_and(ok), count(*) filter (where ok) || ' of ' || count(*) from _r;
select case when ok then 'PASS' else 'FAIL' end as r, step, detail from _r order by n;
rollback;
