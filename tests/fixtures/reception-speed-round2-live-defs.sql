-- Live bodies read 2026-12-14 (profile 3, rolled back) of the functions 20261214970000_reception_speed_round2.sql patches or relies on.
CREATE OR REPLACE FUNCTION clinic_reception.bridge_snapshot(p_workspace uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$declare v jsonb;manager boolean;me uuid:=clinic_reception.access(p_workspace,'view');begin
 v:=clinic_reception.controls_snapshot(p_workspace,p_from,p_to);manager:=(v->>'can_manage')::boolean;
 if v->'workspace'->>'mode'='live' then
 v:=v||jsonb_build_object('stock',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from(select rx.id item_id,loc.id location_id,coalesce(rl.id,l.id) lot_id,l.lot_number number,l.expiry_date,sum(m.quantity_delta) quantity,case when manager then l.unit_cost end unit_cost from clinic_reception.items rx join public.inventory_lots l on l.item_id=rx.inventory_item_id join public.inventory_movements m on m.lot_id=l.id join clinic_reception.locations loc on loc.inventory_location_id=m.location_id and loc.workspace_id=p_workspace left join clinic_reception.lots rl on rl.inventory_lot_id=l.id and rl.workspace_id=p_workspace where rx.workspace_id=p_workspace group by rx.id,loc.id,rl.id,l.id having sum(m.quantity_delta)<>0)x));end if;
 -- Expose only the authorized archive link, not all clinical sections.
 v:=v||jsonb_build_object('patients',(select coalesce(jsonb_agg(x||jsonb_build_object('archive_patient_id',case when public.has_archive_access() or public.has_archive_review_access() then (select p.patient_id from clinic_reception.patients p where p.id=(x->>'id')::uuid and p.workspace_id=p_workspace) end)),'[]') from jsonb_array_elements(v->'patients') x),
 'actors',(select coalesce(jsonb_agg(jsonb_build_object('id',a.id,'name',coalesce(to_jsonb(a)->>'name',a.role))),'[]') from public.admins a where id in(select actor_id from clinic_reception.audit where workspace_id=p_workspace union select created_by from clinic_reception.patients where workspace_id=p_workspace)),
 'invoice_materials',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from(select i.id invoice_id,it.name,it.unit,m.kind,sum(-m.quantity) quantity,m.sale_price,case when m.kind='sale' then round(sum(-m.quantity)*m.sale_price,2) else 0 end amount from clinic_reception.invoices i join clinic_reception.movements m on m.source_id=i.order_id and m.workspace_id=i.workspace_id and m.kind in ('included','sale') join clinic_reception.items it on it.id=m.item_id where i.workspace_id=p_workspace group by i.id,it.id,m.kind,m.sale_price)x),
 'cutovers',case when manager then(select coalesce(jsonb_agg(to_jsonb(x)-'configuration'),'[]') from clinic_reception.cutovers x where trial_workspace_id=p_workspace) else '[]'::jsonb end,
 'consents',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from clinic_reception.consents x where workspace_id=p_workspace),
 'bridge',jsonb_build_object('live_enabled',(select live_enabled from clinic_reception.settings where id),'communications_enabled',(select communications_enabled from clinic_reception.settings where id),'mode',v->'workspace'->>'mode'));
 return v;
end $function$;

CREATE OR REPLACE FUNCTION clinic_reception.sync_native_links(p_workspace uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$begin
 if not exists(select 1 from clinic_reception.workspaces where id=p_workspace and mode='live') then return;end if;
 perform 1 from clinic_reception.workspaces where id=p_workspace for update;
 update clinic_reception.patients r set file_no=p.patient_code,name=p.full_name,phone=coalesce(p.phone,''),gender=p.gender from public.patients p where r.workspace_id=p_workspace and r.patient_id=p.id;
 update clinic_reception.items r set name=i.name,unit=i.base_unit,markup=i.markup_percent,track_expiry=i.track_lots from public.inventory_items i where r.workspace_id=p_workspace and r.inventory_item_id=i.id;
 -- Shared native identities. No name matching, no opening quantities, no financial posting.
 insert into clinic_reception.items(workspace_id,code,name,unit,markup,inventory_item_id,track_expiry)
 select p_workspace,'INV-'||i.id,i.name,i.base_unit,i.markup_percent,i.id,i.track_lots from public.inventory_items i where i.active and not exists(select 1 from clinic_reception.items mapped where mapped.workspace_id=p_workspace and mapped.inventory_item_id=i.id)
 on conflict(workspace_id,code) do update set name=excluded.name,unit=excluded.unit,markup=excluded.markup,track_expiry=excluded.track_expiry;
 insert into clinic_reception.locations(workspace_id,name,inventory_location_id) select p_workspace,l.name,l.id from public.inventory_locations l where l.active and not exists(select 1 from clinic_reception.locations r where r.workspace_id=p_workspace and r.inventory_location_id=l.id);
 insert into clinic_reception.suppliers(workspace_id,name,inventory_supplier_id) select p_workspace,s.name,s.id from public.inventory_suppliers s where s.active and not exists(select 1 from clinic_reception.suppliers r where r.workspace_id=p_workspace and r.inventory_supplier_id=s.id);
 insert into clinic_reception.registers(workspace_id,name,direction,finance_register_id) select p_workspace,r.name,r.operation_mode,r.id from clinic_finance.registers r where not exists(select 1 from clinic_reception.registers mapped where mapped.workspace_id=p_workspace and mapped.finance_register_id=r.id);
 update clinic_reception.registers mapped set name=r.name,direction=r.operation_mode from clinic_finance.registers r where mapped.workspace_id=p_workspace and mapped.finance_register_id=r.id;
 update clinic_reception.shifts mapped set status=f.status,closed_at=f.closed_at,counted=f.counted,reviewed_by=f.reviewed_by,review_note=f.review_note,
 expected=clinic_finance.shift_cash(f.id),
 difference=f.counted-clinic_finance.shift_cash(f.id)
 from clinic_finance.shifts f where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id;
 insert into clinic_reception.shifts(id,workspace_id,register_id,cashier_id,status,opened_at,closed_at,counted,finance_shift_id)
 select f.id,p_workspace,r.id,f.cashier_id,f.status,f.opened_at,f.closed_at,f.counted,f.id from clinic_finance.shifts f join clinic_reception.registers r on r.finance_register_id=f.register_id and r.workspace_id=p_workspace
 where not exists(select 1 from clinic_reception.shifts mapped where mapped.workspace_id=p_workspace and mapped.finance_shift_id=f.id)
 on conflict(id) do nothing;
end $function$;

CREATE OR REPLACE FUNCTION clinic_reception.has_provider_service_scope(p_provider uuid, p_code text, p_day date)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select clinic_reception.provider_serves_code(p_provider, null, p_code, p_day)
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.provider_serves_code(p_provider uuid, p_department text, p_code text, p_day date DEFAULT NULL::date)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select clinic_reception.provider_serves_code_before_er_nursing(p_provider, p_department, p_code, p_day)
      or clinic_reception.er_nursing_serves(p_provider, p_department, p_code)
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.provider_serves_code_before_er_nursing(p_provider uuid, p_department text, p_code text, p_day date DEFAULT NULL::date)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare pr record; sv record; d date := coalesce(p_day, clinic_reception.today()); dept text;
begin
  select p.id, p.workspace_id, p.department into pr from clinic_reception.providers p where p.id = p_provider and p.active;
  if not found or nullif(btrim(coalesce(p_code, '')), '') is null then return false; end if;
  select s.department, s.name, coalesce(s.placeholder, false) placeholder, s.active into sv
    from clinic_reception.services s where s.workspace_id = pr.workspace_id and s.code = p_code
   order by s.active desc, s.version desc limit 1;
  if not found then return clinic_reception.has_provider_service_scope_before_restricted(p_provider, p_code, d); end if;
  dept := coalesce(nullif(btrim(coalesce(p_department, '')), ''), sv.department);
  if sv.active and clinic_reception.is_basic_service(sv.department, sv.name) then return true; end if;
  if dept = any(clinic_reception.provider_restricted_departments(p_provider)) then
    return sv.placeholder
        or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = p_provider and sc.service_code = p_code);
  end if;
  return pr.department = dept
      or exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = p_provider and pd.department = dept)
      or clinic_reception.has_provider_service_scope_before_restricted(p_provider, p_code, d);
end $function$;

CREATE OR REPLACE FUNCTION clinic_reception.er_nursing_serves(p_provider uuid, p_department text, p_code text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(nullif(btrim(coalesce(p_department, '')), ''), 'الطوارئ') = 'الطوارئ'
     and exists (select 1 from clinic_reception.providers p
                   join clinic_reception.services s on s.workspace_id = p.workspace_id and s.code = p_code and s.active and s.department = 'الطوارئ'
                  where p.id = p_provider and p.active and p.department = 'التمريض')
     and not ('الطوارئ' = any(clinic_reception.provider_restricted_departments(p_provider)))
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.has_provider_service_scope_before_restricted(p_provider uuid, p_code text, p_day date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select clinic_reception.has_provider_service_scope_before_later(p_provider, p_code, p_day)
      or exists (select 1 from clinic_reception.services s join clinic_reception.providers p on p.id = p_provider and p.workspace_id = s.workspace_id
                  where s.placeholder and s.code = p_code and clinic_reception.provider_serves(p_provider, s.department))
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.has_provider_service_scope_before_later(p_provider uuid, p_code text, p_day date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select clinic_reception.has_provider_service_scope_base(p_provider, p_code, p_day)
      -- a unit (no doctor_key: «المعمل», «التمريض») has no contract; its scope rows alone allow the service
      or exists (select 1 from clinic_reception.provider_service_scopes sc
                   join clinic_reception.providers p on p.id = sc.provider_id and p.active and p.doctor_key is null
                  where sc.provider_id = p_provider and sc.service_code = p_code)
      or exists (select 1 from clinic_reception.provider_departments pd
                   join clinic_reception.providers p on p.id = pd.provider_id and p.active
                   join clinic_reception.services s on s.workspace_id = p.workspace_id and s.active and s.code = p_code and s.department = pd.department
                  where pd.provider_id = p_provider)
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.has_provider_service_scope_base(p_provider uuid, p_code text, p_day date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 select clinic_reception.has_provider_service_scope_contract(p_provider,p_code,p_day)
     or exists(select 1 from clinic_reception.providers p join clinic_reception.services s on s.workspace_id=p.workspace_id and s.code=p_code and s.active
               where p.id=p_provider and p.active and clinic_reception.is_basic_service(s.department,s.name))
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.has_provider_service_scope_contract(p_provider uuid, p_code text, p_day date)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
 select count(*)=1
 from clinic_reception.provider_service_scopes scope
 join clinic_reception.providers p on p.id=scope.provider_id and p.active
 join clinic_finance.doctor_contracts c on c.doctor_key=p.doctor_key and c.service_scope=scope.service_code
 where scope.provider_id=p_provider and scope.service_code=p_code
   and c.status='active' and p_day between c.valid_from and c.valid_to
   and c.basis='performed' and c.base_scope='service' and c.deduction in ('none','cost')
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.provider_serves(p_provider uuid, p_department text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select exists (select 1 from clinic_reception.providers p where p.id = p_provider and p.department = p_department)
      or exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = p_provider and pd.department = p_department)
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.provider_restricted_departments(p_provider uuid)
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select coalesce(array_agg(r.department order by r.department), array[]::text[])
    from clinic_reception.provider_restricted_departments_set r
    join clinic_reception.providers p on p.id = r.provider_id and p.active
   where r.provider_id = p_provider
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.is_basic_service(p_department text, p_name text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'pg_catalog'
AS $function$
 select coalesce(p_department, '') = 'خدمات الكشف'
     or clinic_reception.norm_ar(p_name) ~ '^(ال)?(كشف|استشاره|متابعه)'
     or (clinic_reception.norm_ar(p_name) ~ 'منزل'
         and clinic_reception.norm_ar(p_name) ~ '(كشف|زياره|استشاره|متابعه)'
         and clinic_reception.norm_ar(p_name) !~ '(تمريض|ممرض|تحليل|تحاليل|سحب|عينه|اشعه|سونار|رسم|جلسه|علاج طبيعي)')
$function$;

CREATE OR REPLACE FUNCTION clinic_reception.snapshot_before_closures(p_workspace uuid, p_from date DEFAULT CURRENT_DATE, p_to date DEFAULT CURRENT_DATE)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare result jsonb;
begin
 result:=clinic_reception.snapshot_before_provider_scopes(p_workspace,p_from,p_to);
 if result#>>'{workspace,mode}'<>'live' then return result; end if;
 return result||jsonb_build_object('provider_service_scopes',coalesce((
  select jsonb_object_agg(provider_id,codes)
  from (
   select scope.provider_id,jsonb_agg(scope.service_code order by scope.service_code) codes
   from clinic_reception.provider_service_scopes scope
   join clinic_reception.providers p on p.id=scope.provider_id and p.workspace_id=p_workspace
   where clinic_reception.has_provider_service_scope(scope.provider_id,scope.service_code,p_from)
   group by scope.provider_id
  ) allowed
 ),'{}'::jsonb));
end $function$;
