-- Rollback of 20270104110000_screen_qr_checkin.sql: the three functions go back letter for letter (md5 checked). Arrivals recorded meanwhile stay.
begin;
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
notify pgrst, 'reload schema';
commit;
