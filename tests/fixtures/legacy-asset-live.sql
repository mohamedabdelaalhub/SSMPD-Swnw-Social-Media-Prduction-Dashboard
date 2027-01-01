CREATE OR REPLACE FUNCTION public.clinic_finance_legacy_asset(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare me uuid:=clinic_finance.require_access('create');r clinic_finance.legacy_assets%rowtype;v uuid;asset uuid;cost numeric;accum numeric;residual numeric;n integer;elapsed integer;j text;begin perform clinic_finance.lock_day();
if exists(select 1 from clinic_finance.manual_batches where kind='opening' and status='approved') then raise exception 'استيراد الأصول القديمة يجب أن يسبق اعتماد الافتتاح العام';end if;
if p_action='request' then
 select * into r from clinic_finance.legacy_assets where created_by=me and token=p_token;if found then if r.payload<>p_payload then raise exception 'مفتاح مستخدم لبيانات أخرى';end if;return r.id;end if;
 if coalesce(length(trim(p_payload->>'subject')),0)<2 or coalesce(length(trim(p_payload->>'reference')),0)<2 or coalesce(length(trim(p_payload->>'note')),0)<3 then raise exception 'بيانات الأصل والمستند مطلوبة';end if;
 foreach j in array array['amount','accumulated','residual'] loop if p_payload->>j is null or p_payload->>j in ('NaN','Infinity','-Infinity') or (p_payload->>j)::numeric<0 or (p_payload->>j)::numeric<>round((p_payload->>j)::numeric,2) then raise exception 'مبالغ الأصل غير صالحة';end if;end loop;
 cost:=(p_payload->>'amount')::numeric;accum:=(p_payload->>'accumulated')::numeric;residual:=(p_payload->>'residual')::numeric;n:=(p_payload->>'months')::integer;elapsed:=(p_payload->>'elapsed')::integer;
 if cost<=0 or residual>=cost or accum>cost-residual or n is null or n not between 1 and 1200 or elapsed is null or elapsed not between 0 and n or nullif(p_payload->>'start','') is null or (date_trunc('month',(p_payload->>'start')::date)+make_interval(months=>elapsed))::date>date_trunc('month',now())::date then raise exception 'العمر أو الأشهر السابقة أو تاريخ التشغيل أو مجمع الإهلاك غير صالح';end if;
 if elapsed=n and accum<>cost-residual then raise exception 'الأصل المنتهي عمره يجب أن يطابق القيمة المتبقية';end if;
 insert into clinic_finance.legacy_assets(subject,reference,payload,created_by,token) values(trim(p_payload->>'subject'),trim(p_payload->>'reference'),p_payload,me,p_token) returning id into v;
elsif p_action='review' then
 perform clinic_finance.require_access('review');select * into r from clinic_finance.legacy_assets where id=(p_payload->>'id')::uuid for update;if not found or r.status<>'pending' or r.created_by=me or coalesce(length(trim(p_payload->>'note')),0)<3 then raise exception 'يلزم أصل معلق ومراجع آخر وسبب القرار';end if;v:=r.id;
 if (p_payload->>'approve')::boolean then
 if exists(select 1 from clinic_finance.business_requests where kind='asset' and status='approved' and subject=r.subject) then raise exception 'معرف الأصل مسجل بالفعل';end if;
 cost:=(r.payload->>'amount')::numeric;accum:=(r.payload->>'accumulated')::numeric;
 insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token,status,reviewed_by,review_note) values('asset',r.subject,'LEGACY-'||r.reference,cost,r.payload||jsonb_build_object('opening_accumulated',accum,'opening_elapsed',(r.payload->>'elapsed')::integer,'method','opening'),r.created_by,gen_random_uuid(),'approved',me,p_payload->>'note') returning id into asset;
 perform clinic_finance.post('legacy_asset_cost',v,'تكلفة أصل افتتاحية '||r.reference,null,'1211','3199',cost);if accum>0 then perform clinic_finance.post('legacy_asset_accumulated',v,'مجمع إهلاك افتتاحي '||r.reference,null,'3199','1291',accum);end if;
 update clinic_finance.legacy_assets set asset_id=asset where id=v;
 end if;
 update clinic_finance.legacy_assets set status=case when (p_payload->>'approve')::boolean then 'approved' else 'rejected' end,reviewed_by=me,review_note=p_payload->>'note' where id=v;
else raise exception 'إجراء غير معروف';end if;insert into clinic_finance.audit(actor,action,entity_id) values(me,'legacy_asset_'||p_action,v);return v;end $function$
;
