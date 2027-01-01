-- Rollback of 20261231980000_lead_booking_who.sql: clinic_reception_prepare_lead goes back letter for letter (md5 checked). Links people chose meanwhile stay.
begin;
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
notify pgrst, 'reload schema';
commit;
