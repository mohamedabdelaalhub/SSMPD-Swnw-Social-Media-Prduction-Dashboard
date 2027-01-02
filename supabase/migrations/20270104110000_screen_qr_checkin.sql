-- Check-in from the QR on the entrance screen («تسجيل الوصول» on the patient's phone).
-- Before: 1) clinic_reception_checkin_static had a variable and a table alias with the same name (a), so every press ended in «column reference "a.workspace_id" is ambiguous» and no arrival was recorded;
--   2) a number typed with +20 / 0020 found no booking, because the two numbers were compared digit for digit.
-- Now: 1) the variable is named ap; 2) the three functions compare with clinic_reception.phone_key (last 10 digits, at least 8 digits typed), as the booking family offers already do.
-- Unchanged: the place check, the statuses, the day, the 10 minute token, signatures, grants (each function keeps its own), search_path.
-- Rollback: supabase/rollbacks/20270104110000_screen_qr_checkin.rollback.sql — test: tests/screen-qr-checkin-sql.cjs
begin;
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
notify pgrst, 'reload schema';
commit;
