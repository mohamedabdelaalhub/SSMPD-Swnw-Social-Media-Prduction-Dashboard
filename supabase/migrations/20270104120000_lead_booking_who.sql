-- «احجز للمريض» from a lead: the booking no longer opens on another person's file.
-- Before: a lead is linked to a patient file by the phone alone, and clinic_reception_prepare_lead took that link as it is. One phone for a family: the son's lead opened the booking
--   on his mother's file with no question, also after the lead's name and phone were corrected. With two files on the phone nothing was linked and a third file could be opened.
-- Now, when nobody has said who the visit is for (details empty):
--   the linked file, or the only file on this phone, whose name is the lead's name → goes on as before, no question;
--   files on this phone (or a linked file) with another name → answers needs_details + ask_who + files, and the screen asks «الحجز لمين؟»; nothing is written;
--   no file at all → the details form, as before.
--   With details: the file picked by a person (patient_id) is used, also instead of the link; a typed name without a file finds the same name on the same phone or opens a new file, as before.
--   patient_type follows the file when the link changes («جديد» for a new file, «قديم» for an existing one).
-- An old open page keeps working: it gets the details form with the lead's own name instead of the wrong file.
-- Leads already linked and bookings already made are not touched. Signature, grants, the caller checks, the lock and search_path as before.
-- Rollback: supabase/rollbacks/20270104120000_lead_booking_who.rollback.sql — test: tests/lead-booking-who-sql.cjs
begin;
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
notify pgrst, 'reload schema';
commit;
