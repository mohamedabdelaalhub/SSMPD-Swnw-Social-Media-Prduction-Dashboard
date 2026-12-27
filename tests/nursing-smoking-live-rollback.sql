-- Live dry-run of 20261227100000_nursing_smoking.sql. ONE transaction ending in ROLLBACK, run as postgres; nothing is kept. No real patient, account or note is
-- read out. The calls made are refusals only (no signed-in account, and random ids), so nothing is written. Output: ONE table, FAILURES FIRST.
-- tests/nursing-smoking-sql.cjs fails if the two bodies differ from the files, and tries the accepting paths on PGlite with invented rows.
begin;
savepoint smoking_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, ok boolean, actual text);
create temp table was as select md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) dd,
  (select coalesce(string_agg(x.g, ', ' order by x.g), '') from (select coalesce(r.rolname, 'PUBLIC') || ':' || e.privilege_type || case when e.is_grantable then '*' else '' end g
    from pg_proc f cross join lateral aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) e left join pg_roles r on r.oid = e.grantee where f.oid = 'public.doctor_day(text,jsonb)'::regprocedure) x) acl,
  (select count(*) from public.patient_medical_profile) n, (select coalesce(md5(string_agg(md5(t::text), '' order by t.patient_id)), '') from public.patient_medical_profile t) h;
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.nursing_smoking(uuid,jsonb)') is not null or to_regprocedure('clinic_reception.doctor_day_before_smoking(text,jsonb)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.doctor_day(text,jsonb)') is null or to_regprocedure('clinic_reception.is_nurse(uuid)') is null or to_regprocedure('clinic_reception.my_nursing_sections(date)') is null
     or to_regprocedure('clinic_reception.appointment_section(uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null
     or to_regclass('public.patient_medical_profile') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create table if not exists clinic_reception.smoking_log(
  id bigint generated always as identity primary key,
  patient_id uuid not null,
  appointment_id uuid not null,
  actor_id uuid not null,
  before jsonb,
  after jsonb not null,
  created_at timestamptz not null default now());
alter table clinic_reception.smoking_log enable row level security;
revoke all on clinic_reception.smoking_log from public, anon, authenticated;

create function public.nursing_smoking(p_appointment uuid, p_value jsonb default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a clinic_reception.appointments; rp clinic_reception.patients; cc jsonb; was jsonb; entry jsonb; out jsonb;
  st text; kd text; per int; yrs int;
begin
  if me is null or not clinic_reception.is_nurse(me) then raise exception 'تسجيل التدخين للتمريض فقط' using errcode = '42501'; end if;
  select x.* into a from clinic_reception.appointments x join clinic_reception.workspaces w on w.id = x.workspace_id
   where x.id = p_appointment and w.mode = 'live' and coalesce(x.source, '') <> 'sandbox' and x.status not in ('cancelled', 'no_show')
     and (x.starts_at at time zone 'Africa/Cairo')::date = clinic_reception.today()
     and clinic_reception.appointment_section(x.provider_id) = any(clinic_reception.my_nursing_sections(clinic_reception.today()));
  if not found then raise exception 'هذه الزيارة ليست من زيارات اليوم في قسمك' using errcode = '42501'; end if;
  perform clinic_reception.access(a.workspace_id, 'view');
  select * into rp from clinic_reception.patients where id = a.patient_id;
  if rp.patient_id is null then raise exception 'المريض مش مربوط بملف في الأرشيف'; end if;

  if p_value is not null then
    st := p_value->>'status'; kd := nullif(p_value->>'kind', '');
    if st is null or st not in ('current', 'quit', 'never') then raise exception 'اختر: مدخن / كان بيدخن وبطّل / مش مدخن'; end if;
    if kd is not null and kd not in ('cigarettes', 'shisha', 'vape') then raise exception 'نوع التدخين غير معروف'; end if;
    if coalesce(p_value->>'per_day', '') !~ '^[0-9]{0,3}$' or coalesce(p_value->>'since_years', '') !~ '^[0-9]{0,3}$' then raise exception 'اكتب أرقام صحيحة'; end if;
    per := nullif(p_value->>'per_day', '')::int; yrs := nullif(p_value->>'since_years', '')::int;
    if st = 'never' then per := null; yrs := null; kd := null; end if;
    if st = 'current' and per is null then raise exception 'اكتب الكمية في اليوم'; end if;
    if per is not null and (per < 1 or per > 200) then raise exception 'الكمية في اليوم من 1 إلى 200'; end if;
    if yrs is not null and yrs > 100 then raise exception 'عدد السنين من 0 إلى 100'; end if;
    insert into public.patient_medical_profile(patient_id, chronic_conditions, updated_by, updated_at) values (rp.patient_id, '[]'::jsonb, me, now()) on conflict (patient_id) do nothing;
  end if;

  if p_value is null then select chronic_conditions into cc from public.patient_medical_profile where patient_id = rp.patient_id;
  else select chronic_conditions into cc from public.patient_medical_profile where patient_id = rp.patient_id for update; end if;
  if cc is null or jsonb_typeof(cc) <> 'array' then
    if p_value is not null and cc is not null then raise exception 'التاريخ الصحي في ملف المريض يحتاج مراجعة قبل التسجيل'; end if;
    cc := '[]';
  end if;
  -- the smoking entry in force: a ticked one first (old files wrote the Arabic word)
  select e into was from jsonb_array_elements(cc) with ordinality t(e, n) where jsonb_typeof(e) = 'object' and e->>'name' in ('smoking', 'التدخين')
   order by (lower(coalesce(e->>'has', '')) in ('true', 'yes', '1', 'نعم')) desc, n limit 1;
  if p_value is null then return jsonb_build_object('smoking', was); end if;

  entry := coalesce(was, '{}'::jsonb) || jsonb_build_object('name', 'smoking', 'has', st = 'current', 'medication', coalesce(was->>'medication', ''), 'status', st,
    'per_day', per, 'kind', kd, 'since_years', yrs, 'recorded_by', me,
    'recorded_by_name', coalesce((select name from public.admins where id = me), ''), 'recorded_at', now());
  -- every other entry is kept exactly as it was, in its place; the smoking entry (and any duplicate of it, now in the log) becomes one
  select coalesce(jsonb_agg(e order by n), '[]') into out from jsonb_array_elements(cc) with ordinality t(e, n)
   where not (jsonb_typeof(e) = 'object' and coalesce(e->>'name', '') in ('smoking', 'التدخين'));
  update public.patient_medical_profile set chronic_conditions = out || jsonb_build_array(entry), updated_by = me, updated_at = now() where patient_id = rp.patient_id;
  insert into clinic_reception.smoking_log(patient_id, appointment_id, actor_id, before, after)
    select rp.patient_id, a.id, me, jsonb_agg(e order by n), entry from jsonb_array_elements(cc) with ordinality t(e, n) where jsonb_typeof(e) = 'object' and e->>'name' in ('smoking', 'التدخين');
  return jsonb_build_object('ok', true, 'smoking', entry);
end $$;
revoke all on function public.nursing_smoking(uuid, jsonb) from public, anon;
grant execute on function public.nursing_smoking(uuid, jsonb) to authenticated;   -- grant-decision: public.nursing_smoking — nursing accounts only (checked inside), owner approval required

-- ---------------------------------------------------------------- the doctor's sheet
alter function public.doctor_day(text, jsonb) rename to doctor_day_before_smoking;
alter function public.doctor_day_before_smoking(text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.doctor_day_before_smoking(text, jsonb) from public, anon, authenticated;

create function public.doctor_day(p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.doctor_day_before_smoking(p_action, p_payload);   -- every check of the previous body comes first
  if p_action = 'patient' then
    r := r || jsonb_build_object('smoking', (select e from public.patient_medical_profile mp,
        jsonb_array_elements(case when jsonb_typeof(mp.chronic_conditions) = 'array' then mp.chronic_conditions else '[]'::jsonb end) with ordinality t(e, n)
       where mp.patient_id = (r->>'archive_patient_id')::uuid and jsonb_typeof(e) = 'object' and e->>'name' in ('smoking', 'التدخين')
       order by (lower(coalesce(e->>'has', '')) in ('true', 'yes', '1', 'نعم')) desc, n limit 1));
  end if;
  return r;
end $$;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;   -- grant-decision: public.doctor_day — same as before

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- >>> END migration body <<<
insert into dry select 'the new door exists, for signed-in accounts only', has_function_privilege('authenticated', 'public.nursing_smoking(uuid,jsonb)', 'execute') and not has_function_privilege('anon', 'public.nursing_smoking(uuid,jsonb)', 'execute'), null;
insert into dry select 'the previous doctor_day is not callable from outside', not has_function_privilege('authenticated', 'clinic_reception.doctor_day_before_smoking(text,jsonb)', 'execute'), null;
insert into dry select 'the log is closed to clients', not has_table_privilege('authenticated', 'clinic_reception.smoking_log', 'select,insert,update,delete'), null;
insert into dry select 'the previous body is the live one, unchanged', (select dd from was) = md5(replace(pg_get_functiondef('clinic_reception.doctor_day_before_smoking(text,jsonb)'::regprocedure), 'clinic_reception.doctor_day_before_smoking', 'public.doctor_day')), null;
do $$ declare m text; begin
  begin perform public.nursing_smoking(gen_random_uuid()); m := 'accepted';
  exception when others then m := sqlstate || ' ' || sqlerrm; end;
  insert into dry values ('no signed-in account: refused', m like '42501 %', m);
  begin perform public.nursing_smoking(gen_random_uuid(), '{"status":"never"}'); m := 'accepted';
  exception when others then m := sqlstate || ' ' || sqlerrm; end;
  insert into dry values ('no signed-in account cannot write', m like '42501 %', m);
end $$;
insert into dry select 'no medical profile changed', (select n from was) = count(*) and (select h from was) = coalesce(md5(string_agg(md5(t::text), '' order by t.patient_id)), ''), null from public.patient_medical_profile t;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
drop function public.nursing_smoking(uuid, jsonb);
drop function public.doctor_day(text, jsonb);
alter function clinic_reception.doctor_day_before_smoking(text, jsonb) set schema public;
alter function public.doctor_day_before_smoking(text, jsonb) rename to doctor_day;
revoke all on function public.doctor_day(text, jsonb) from public, anon;
grant execute on function public.doctor_day(text, jsonb) to authenticated;   -- grant-decision: public.doctor_day — same as before
do $$ begin
  if not exists (select 1 from clinic_reception.smoking_log) then drop table clinic_reception.smoking_log; end if;
end $$;
notify pgrst, 'reload schema';
-- >>> END rollback body <<<
insert into dry select 'after the rollback doctor_day has the same body', w.dd = n.dd, case when w.dd <> n.dd then 'before ' || w.dd || ' · after ' || n.dd end
  from was w, (select md5(pg_get_functiondef('public.doctor_day(text,jsonb)'::regprocedure)) dd) n;
insert into dry select 'after the rollback doctor_day has the same grants', w.acl = n.acl, case when w.acl <> n.acl then 'before ' || w.acl || ' · after ' || n.acl end
  from was w, (select (select coalesce(string_agg(x.g, ', ' order by x.g), '') from (select coalesce(r.rolname, 'PUBLIC') || ':' || e.privilege_type || case when e.is_grantable then '*' else '' end g
    from pg_proc f cross join lateral aclexplode(coalesce(f.proacl, acldefault('f', f.proowner))) e left join pg_roles r on r.oid = e.grantee where f.oid = 'public.doctor_day(text,jsonb)'::regprocedure) x) acl) n;
insert into dry select 'after the rollback the door and the log are gone', to_regprocedure('public.nursing_smoking(uuid,jsonb)') is null and to_regclass('clinic_reception.smoking_log') is null, null;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok, step;
rollback;
