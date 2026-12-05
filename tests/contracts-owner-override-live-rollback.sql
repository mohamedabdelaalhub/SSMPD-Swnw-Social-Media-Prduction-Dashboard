-- Live dry-run for 20261205270000_contracts_owner_override.sql (owner-only exception to maker≠checker on contracts). ONE transaction ending
-- in ROLLBACK, run as postgres. Fixtures (6 test contracts on doctor keys ZZ-OWNTEST-*) are read/copied as postgres; every RPC call runs
-- in an authenticated window as the REAL account: the owner (admin bd5a528f…), general_manager Shorouk, financial_manager Mahmoud, and
-- another active super admin if there is one. Nothing is kept: no contract, audit row, table or function survives.
-- Expected VERDICT: PASS with every step ok.
begin;
select set_config('oo_live.in_txn', 'yes', true);
create temp table oo_res(n serial, step text, ok boolean, detail text);
grant select, insert on oo_res to authenticated; grant usage on sequence oo_res_n_seq to authenticated;
create temp table oo_ids(k text primary key, id uuid);
grant select on oo_ids to authenticated;
do $p$ begin
  if current_setting('oo_live.in_txn', true) is distinct from 'yes' then raise exception 'NOT inside begin … rollback — nothing done'; end if;
end $p$;

-- >>> body >>>


do $$ begin
  if to_regclass('clinic_finance.doctor_contracts') is null or to_regclass('clinic_finance.audit') is null then raise exception 'clinic_finance مش موجود'; end if;
  if to_regclass('clinic_finance.owner_override') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'clinic_finance.doctor_command_before_departments(text,jsonb,uuid)'::regprocedure) <> '8fa4f7627ef8774a34e92636e26124b3'
    then raise exception 'doctor_command_before_departments اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.clinic_finance_doctor_contract_end(text,jsonb,uuid)'::regprocedure) <> '3a4b0ca5616e16334bc3b95c88096b9d'
    then raise exception 'clinic_finance_doctor_contract_end اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
  if not exists (select 1 from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active and role = 'super_admin') then
    raise exception 'حساب المالك مش موجود أو مش سوبر أدمن'; end if;
end $$;

create table clinic_finance.owner_override(
  admin_id uuid primary key references public.admins(id),
  scope text not null default 'contracts' check (scope = 'contracts'),
  reason text not null,
  created_at timestamptz not null default now());
alter table clinic_finance.owner_override enable row level security;
revoke all on clinic_finance.owner_override from public, anon, authenticated;
insert into clinic_finance.owner_override(admin_id, reason) values ('bd5a528f-af8d-4ada-afe9-ce64e68b1d92',
  'قرار المالك 2026-12-04: إنشاء العقود واعتمادها بشكل منفرد لو المراجعين مش موجودين');

create function clinic_finance.is_owner_override() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and public.has_role('super_admin') and exists (
    select 1 from clinic_finance.owner_override o join public.admins a on a.id = o.admin_id
     where o.admin_id = public.my_admin_id() and o.scope = 'contracts' and a.active)
$$;
revoke all on function clinic_finance.is_owner_override() from public, anon;

create function public.clinic_finance_owner_override() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.is_owner_override()
$$;
revoke all on function public.clinic_finance_owner_override() from public, anon;
grant execute on function public.clinic_finance_owner_override() to authenticated;

CREATE OR REPLACE FUNCTION clinic_finance.doctor_command_before_departments(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare o clinic_finance.doctor_contracts%rowtype;me uuid;v_id uuid;c clinic_finance.doctor_contracts%rowtype;r clinic_finance.doctor_payouts%rowtype;amount numeric;tax numeric;approval boolean;
begin perform clinic_finance.lock_day();
 if p_action='contract' then me:=clinic_finance.require_access('create');select * into c from clinic_finance.doctor_contracts where created_by=me and token=p_token;if found then if c.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return c.id;end if;
 if length(trim(coalesce(p_payload->>'doctor_key','')))<2 or length(trim(coalesce(p_payload->>'doctor_name','')))<2 or length(trim(coalesce(p_payload->>'scope','')))<2 or length(trim(coalesce(p_payload->>'reference','')))<2 or (p_payload->>'rate')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'راجع بيانات الطبيب والعقد والنسبة';end if;
 insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token) values(trim(p_payload->>'doctor_key'),trim(p_payload->>'doctor_name'),trim(p_payload->>'scope'),(p_payload->>'from')::date,(p_payload->>'to')::date,(p_payload->>'rate')::numeric,p_payload->>'basis',p_payload->>'base_scope',p_payload->>'deduction',p_payload->>'refund_policy',trim(p_payload->>'reference'),p_payload,me,p_token) returning id into v_id;
 elsif p_action='contract_review' then me:=clinic_finance.require_access('review');select * into c from clinic_finance.doctor_contracts where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or (c.created_by=me and not clinic_finance.is_owner_override()) or c.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'العقد غير متاح أو لا يمكنك اعتماد عقدك';end if;
 if c.created_by=me then p_payload:=p_payload||jsonb_build_object('note','اعتماد استثنائي من المالك — '||trim(p_payload->>'note'));
  insert into clinic_finance.audit(actor,action,entity_id,detail) values(me,'doctor_contract_owner_self_review',c.id,jsonb_build_object('approve',approval,'note',p_payload->>'note','doctor_key',c.doctor_key,'service_scope',c.service_scope,'rate',c.rate));end if;
  if approval and c.supersedes is not null then
  select * into o from clinic_finance.doctor_contracts where id=c.supersedes for update;
  if o.status<>'active' then raise exception 'العقد الأصلي لم يعد معتمدًا؛ ارفض هذا التعديل وسجّل تعديلًا جديدًا';end if;
  if c.valid_from<=(now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ سريان التعديل مضى؛ ارفضه وسجّل تعديلًا بتاريخ لاحق';end if;
  if o.valid_to>=c.valid_from then
   update clinic_finance.doctor_contracts set superseded_valid_to=o.valid_to where id=c.id;
   if c.valid_from>o.valid_from then update clinic_finance.doctor_contracts set valid_to=c.valid_from-1 where id=o.id;
   else update clinic_finance.doctor_contracts set status='superseded' where id=o.id;end if;
  end if;
 end if;
 if approval and exists(select 1 from clinic_finance.doctor_contracts where doctor_key=c.doctor_key and service_scope=c.service_scope and status='active' and valid_from<=c.valid_to and valid_to>=c.valid_from) then raise exception 'فترة العقد تتداخل مع عقد معتمد لنفس الطبيب والخدمة';end if;
 update clinic_finance.doctor_contracts set status=case when approval then 'active' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=c.id;v_id:=c.id;
  elsif p_action='contract_revise' then me:=clinic_finance.require_access('create');select * into c from clinic_finance.doctor_contracts where created_by=me and token=p_token;if found then if c.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return c.id;end if;
 select * into o from clinic_finance.doctor_contracts where id=nullif(p_payload->>'supersedes','')::uuid for update;
 if not found or o.status<>'active' then raise exception 'يمكن تعديل عقد معتمد فقط';end if;
 if length(trim(coalesce(p_payload->>'reference','')))<2 or (p_payload->>'rate')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'راجع النسبة ومرجع التعديل';end if;
 if (p_payload->>'from')::date<=(now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ سريان التعديل لازم يكون بعد النهارده';end if;
 if (p_payload->>'from')::date<o.valid_from or (p_payload->>'from')::date>o.valid_to then raise exception 'تاريخ سريان التعديل لازم يقع داخل فترة العقد الحالي';end if;
 insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token,supersedes) values(o.doctor_key,o.doctor_name,o.service_scope,(p_payload->>'from')::date,(p_payload->>'to')::date,(p_payload->>'rate')::numeric,p_payload->>'basis',p_payload->>'base_scope',p_payload->>'deduction','proportional_revenue',trim(p_payload->>'reference'),p_payload,me,p_token,o.id) returning id into v_id;
elsif p_action='payout' then me:=clinic_finance.require_access('create');select * into r from clinic_finance.doctor_payouts where created_by=me and token=p_token;if found then if r.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return r.id;end if;
 amount:=(p_payload->>'gross')::numeric;tax:=(p_payload->>'withheld')::numeric;
 if amount is null or amount<=0 or amount::text in ('NaN','Infinity','-Infinity') or amount<>round(amount,2) or tax is null or tax<0 or tax>amount or tax<>round(tax,2) then raise exception 'راجع مبالغ التسوية';end if;
 if length(trim(coalesce(p_payload->>'reference','')))<2 then raise exception 'مرجع السداد لازم يكون حرفين على الأقل (مثلاً رقم الإيصال أو التحويل)';end if;
 if amount+coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key=p_payload->>'doctor_key' and status='pending'),0)>clinic_finance.doctor_balance(p_payload->>'doctor_key') then raise exception 'المبلغ يتجاوز رصيد الطبيب المتاح';end if;
 if p_payload->>'method'='cash' then perform clinic_finance.check_shift((p_payload->>'shift_id')::uuid);perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,'pay');end if;
 insert into clinic_finance.doctor_payouts(doctor_key,gross,withheld,method,shift_id,reference,period_from,period_to,payload,created_by,token) values(p_payload->>'doctor_key',amount,tax,p_payload->>'method',case when p_payload->>'method'='cash' then (p_payload->>'shift_id')::uuid end,trim(p_payload->>'reference'),(p_payload->>'from')::date,(p_payload->>'to')::date,p_payload,me,p_token) returning id into v_id;
 elsif p_action='payout_review' then me:=clinic_finance.require_access('review');select * into r from clinic_finance.doctor_payouts where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or r.created_by=me or r.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'التسوية غير متاحة أو لا يمكنك اعتماد طلبك';end if;
 if approval then if r.gross>clinic_finance.doctor_balance(r.doctor_key) then raise exception 'رصيد الطبيب تغير؛ أعد مراجعة التسوية';end if;
 if r.gross>r.withheld then perform clinic_finance.post('doctor_payment',r.id,'صرف مستحقات طبيب — '||r.reference,r.shift_id,'2120',case when r.method='cash' then '1111' else '1112' end,r.gross-r.withheld);end if;
 if r.withheld>0 then perform clinic_finance.post('doctor_withholding',r.id,'ضريبة مستقطعة موثقة — '||r.reference,null,'2120','2141',r.withheld);end if;end if;
 update clinic_finance.doctor_payouts set status=case when approval then 'approved' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=r.id;v_id:=r.id;
 else raise exception 'إجراء غير معروف';end if;
 insert into clinic_finance.audit(actor,action,entity_id,detail) values(me,'doctor_'||p_action,v_id,jsonb_build_object('note',p_payload->>'note'));return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_contract_end(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid;
  c clinic_finance.doctor_contracts%rowtype;
  today date := (now() at time zone 'Africa/Cairo')::date;
  v_last date;
  v_reason text;
  v_ok boolean;
begin
  if p_action = 'request' then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p_payload->>'id','')::uuid for update;
    if not found then raise exception 'العقد غير موجود'; end if;
    if c.end_request_token = p_token and c.end_requested_by = me then return c.id; end if;
    if c.status <> 'active' then raise exception 'يمكن إنهاء عقد معتمد فقط'; end if;
    if c.end_request_last_day is not null then raise exception 'فيه طلب إنهاء للعقد ده مستني المراجعة'; end if;
    if exists (select 1 from clinic_finance.doctor_contracts r where r.supersedes = c.id and r.status = 'pending') then
      raise exception 'فيه تعديل للعقد ده مستني المراجعة؛ راجعه الأول';
    end if;
    v_last := nullif(p_payload->>'last_day','')::date;
    v_reason := trim(coalesce(p_payload->>'reason',''));
    if v_last is null then raise exception 'اختار آخر يوم يسري فيه العقد'; end if;
    if v_last < today then raise exception 'آخر يوم لازم يكون النهارده أو بعده؛ مفيش إنهاء بأثر رجعي'; end if;
    if v_last >= c.valid_to then raise exception 'العقد بينتهي أصلًا يوم %؛ اختار يوم قبله', c.valid_to; end if;
    if length(v_reason) < 5 then raise exception 'اكتب سبب الإنهاء (٥ حروف على الأقل)'; end if;
    update clinic_finance.doctor_contracts
       set end_request_last_day = v_last, end_request_reason = v_reason, end_requested_by = me, end_requested_at = now(), end_request_token = p_token
     where id = c.id;
    return c.id;

  elsif p_action = 'review' then
    me := clinic_finance.require_access('review');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p_payload->>'id','')::uuid for update;
    if not found then raise exception 'العقد غير موجود'; end if;
    if c.end_request_last_day is null then raise exception 'مفيش طلب إنهاء مستني للعقد ده'; end if;
    if c.end_requested_by = me and not clinic_finance.is_owner_override() then raise exception 'منشئ طلب الإنهاء لا يعتمد طلبه؛ لازم حساب تاني'; end if;
    if c.end_requested_by = me then
      p_payload := p_payload || jsonb_build_object('note', 'اعتماد استثنائي من المالك' || coalesce(' — ' || nullif(trim(p_payload->>'note'), ''), ''));
      insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'doctor_contract_end_owner_self_review', c.id,
        jsonb_build_object('approve', (p_payload->>'approve')::boolean, 'note', p_payload->>'note', 'last_day', c.end_request_last_day));
    end if;
    v_ok := (p_payload->>'approve')::boolean;
    if v_ok is null then raise exception 'حدد القرار'; end if;
    if v_ok then
      if c.status <> 'active' then raise exception 'العقد لم يعد معتمدًا؛ ارفض الطلب'; end if;
      if c.end_request_last_day < today then raise exception 'آخر يوم في الطلب مضى؛ ارفضه وسجّل طلب جديد'; end if;
      if exists (select 1 from clinic_finance.doctor_contracts r where r.supersedes = c.id and r.status = 'pending') then
        raise exception 'فيه تعديل للعقد ده مستني المراجعة؛ راجعه الأول';
      end if;
      update clinic_finance.doctor_contracts
         set valid_to = case when c.end_request_last_day >= c.valid_from then c.end_request_last_day else c.valid_to end,
             status = case when c.end_request_last_day < c.valid_from then 'superseded' else c.status end,
             ended_by = me, ended_at = now(), end_reason = c.end_request_reason || coalesce(' — ' || nullif(trim(p_payload->>'note'),''), ''),
             end_request_last_day = null, end_request_reason = null, end_requested_by = null, end_requested_at = null, end_request_token = null
       where id = c.id;
    else
      update clinic_finance.doctor_contracts
         set end_request_last_day = null, end_request_reason = null, end_requested_by = null, end_requested_at = null, end_request_token = null
       where id = c.id;
    end if;
    return c.id;
  end if;
  raise exception 'إجراء غير معروف';
end $function$;

-- <<< body <<<

-- fixtures (as postgres): copy one real pending contract's terms onto test keys, valid 2026-12-01 … 2099-12-31 (no overlap with anything real)
do $f$
declare owner_a uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  gm_a uuid := (select id from public.admins where active and role = 'general_manager' order by created_at limit 1);
  fm_a uuid := (select id from public.admins where active and role = 'financial_manager' order by created_at limit 1);
  src clinic_finance.doctor_contracts%rowtype; k text; mk uuid; v uuid;
begin
  select * into src from clinic_finance.doctor_contracts where status = 'pending' and created_by = owner_a order by created_at limit 1;
  if not found then select * into src from clinic_finance.doctor_contracts order by created_at desc limit 1; end if;
  foreach k in array array['own1','own2','own3','own_gm_reviews','gm_own','fm_own'] loop
    mk := case k when 'gm_own' then gm_a when 'fm_own' then fm_a else owner_a end;
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
      refund_policy, reference, payload, created_by, token, fee_kind, fixed_amount, own_patient_rate)
    values ('ZZ-OWNTEST-' || k, 'تجربة استثناء المالك', src.service_scope, date '2026-12-01', date '2099-12-31', src.rate, src.basis, src.base_scope,
      src.deduction, src.refund_policy, 'تجربة — ' || k, src.payload, mk, gen_random_uuid(), src.fee_kind, src.fixed_amount, src.own_patient_rate)
    returning id into v;
    insert into oo_ids values (k, v);
  end loop;
end $f$;

do $t$
declare
  owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92');
  gm_u uuid := (select user_id from public.admins where active and role = 'general_manager' order by created_at limit 1);
  fm_u uuid := (select user_id from public.admins where active and role = 'financial_manager' order by created_at limit 1);
  sa2_u uuid := (select user_id from public.admins where active and role = 'super_admin' and id <> 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'
                   and user_id is not null and not coalesce(is_system_identity, false) order by created_at limit 1);
  c clinic_finance.doctor_contracts%rowtype; ok boolean; e text; b boolean; n int;
begin
  -- 1) flag: owner true, GM/FM false
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated'; b := public.clinic_finance_owner_override(); execute 'reset role';
  insert into oo_res(step, ok, detail) values ('owner flag = true', b is true, coalesce(b::text, 'null'));
  perform set_config('request.jwt.claims', json_build_object('sub', gm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm_u::text, true);
  execute 'set local role authenticated'; b := public.clinic_finance_owner_override(); execute 'reset role';
  insert into oo_res(step, ok, detail) values ('general manager flag = false', b is false, coalesce(b::text, 'null'));
  perform set_config('request.jwt.claims', json_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  execute 'set local role authenticated'; b := public.clinic_finance_owner_override(); execute 'reset role';
  insert into oo_res(step, ok, detail) values ('financial manager flag = false', b is false, coalesce(b::text, 'null'));

  -- 2) owner approves his own contract (single)
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated'; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', (select id from oo_ids where k = 'own1'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then e := sqlstate || ' ' || left(sqlerrm, 90); end;
  execute 'reset role';
  select * into c from clinic_finance.doctor_contracts where id = (select id from oo_ids where k = 'own1');
  insert into oo_res(step, ok, detail) values ('owner self-approves one: active + note prefix', e is null and c.status = 'active' and c.review_note = 'اعتماد استثنائي من المالك — موافق'
    and c.reviewed_by = c.created_by, coalesce(e, c.status || ' / ' || c.review_note));
  insert into oo_res(step, ok, detail) values ('audit row doctor_contract_owner_self_review', exists (select 1 from clinic_finance.audit where action = 'doctor_contract_owner_self_review'
    and entity_id = c.id and (detail->>'approve')::boolean and detail->>'note' like 'اعتماد استثنائي من المالك%'), '');

  -- 3) owner bulk (contract_review_batch) includes his own
  execute 'set local role authenticated'; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', jsonb_build_array((select id from oo_ids where k = 'own2'), (select id from oo_ids where k = 'own3')),
    'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then e := sqlstate || ' ' || left(sqlerrm, 90); end;
  execute 'reset role';
  select count(*) into n from clinic_finance.doctor_contracts where id in (select id from oo_ids where k in ('own2', 'own3')) and status = 'active' and review_note like 'اعتماد استثنائي من المالك — %';
  insert into oo_res(step, ok, detail) values ('owner bulk approves 2 of his own', e is null and n = 2, coalesce(e, n::text));

  -- 4) GM cannot self-approve; FM cannot self-approve
  perform set_config('request.jwt.claims', json_build_object('sub', gm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm_u::text, true);
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', (select id from oo_ids where k = 'gm_own'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then ok := sqlerrm like '%لا يمكنك اعتماد عقدك%'; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into oo_res(step, ok, detail) values ('general manager self-approve refused', ok, coalesce(e, 'ALLOWED'));
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', jsonb_build_array((select id from oo_ids where k = 'gm_own')), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then ok := sqlerrm like '%لا يمكنك اعتماد عقدك%'; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into oo_res(step, ok, detail) values ('general manager self-approve via bulk refused', ok, coalesce(e, 'ALLOWED'));
  -- GM still reviews the owner's contract normally (no override mark)
  execute 'set local role authenticated'; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', (select id from oo_ids where k = 'own_gm_reviews'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then e := sqlstate || ' ' || left(sqlerrm, 90); end;
  execute 'reset role';
  select * into c from clinic_finance.doctor_contracts where id = (select id from oo_ids where k = 'own_gm_reviews');
  insert into oo_res(step, ok, detail) values ('general manager reviews owner''s contract: normal note', e is null and c.status = 'active' and c.review_note = 'موافق', coalesce(e, c.status || ' / ' || c.review_note));

  perform set_config('request.jwt.claims', json_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', (select id from oo_ids where k = 'fm_own'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then ok := sqlerrm like '%لا يمكنك اعتماد عقدك%'; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into oo_res(step, ok, detail) values ('financial manager self-approve refused', ok, coalesce(e, 'ALLOWED'));

  -- 5) another super admin (not the owner) cannot self-approve
  if sa2_u is not null then
    update clinic_finance.doctor_contracts set created_by = (select id from public.admins where user_id = sa2_u) where id = (select id from oo_ids where k = 'fm_own');
    perform set_config('request.jwt.claims', json_build_object('sub', sa2_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sa2_u::text, true);
    execute 'set local role authenticated'; ok := false; e := null;
    begin perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', (select id from oo_ids where k = 'fm_own'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
    exception when others then ok := sqlerrm like '%لا يمكنك اعتماد عقدك%'; e := left(sqlerrm, 80); end;
    execute 'reset role';
    insert into oo_res(step, ok, detail) values ('other super admin self-approve refused', ok, coalesce(e, 'ALLOWED'));
  else
    insert into oo_res(step, ok, detail) values ('other super admin self-approve refused', true, 'skipped: no other human super admin');
  end if;

  -- 6) «إنهاء عقد»: owner requests and approves his own end request; GM's own end request stays refused
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated'; e := null;
  begin
    perform public.clinic_finance_doctor_contract_end('request', jsonb_build_object('id', (select id from oo_ids where k = 'own1'), 'last_day', '2099-06-30', 'reason', 'تجربة إنهاء'), gen_random_uuid());
    perform public.clinic_finance_doctor_contract_end('review', jsonb_build_object('id', (select id from oo_ids where k = 'own1'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then e := sqlstate || ' ' || left(sqlerrm, 90); end;
  execute 'reset role';
  select * into c from clinic_finance.doctor_contracts where id = (select id from oo_ids where k = 'own1');
  insert into oo_res(step, ok, detail) values ('owner approves his own end request (marked)', e is null and c.valid_to = date '2099-06-30' and c.end_reason like '%اعتماد استثنائي من المالك — موافق'
    and exists (select 1 from clinic_finance.audit where action = 'doctor_contract_end_owner_self_review' and entity_id = c.id), coalesce(e, c.valid_to::text || ' / ' || coalesce(c.end_reason, '')));
  perform set_config('request.jwt.claims', json_build_object('sub', gm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm_u::text, true);
  execute 'set local role authenticated'; ok := false; e := null;
  begin
    perform public.clinic_finance_doctor_contract_end('request', jsonb_build_object('id', (select id from oo_ids where k = 'own2'), 'last_day', '2099-06-30', 'reason', 'تجربة إنهاء'), gen_random_uuid());
    perform public.clinic_finance_doctor_contract_end('review', jsonb_build_object('id', (select id from oo_ids where k = 'own2'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then ok := sqlerrm like '%منشئ طلب الإنهاء لا يعتمد طلبه%'; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into oo_res(step, ok, detail) values ('general manager approving his own end request refused', ok, coalesce(e, 'ALLOWED'));

  -- 7) the override table is not readable by a signed-in user
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated'; ok := false; e := null;
  begin perform count(*) from clinic_finance.owner_override; exception when others then ok := sqlstate = '42501'; e := sqlstate; end;
  execute 'reset role';
  insert into oo_res(step, ok, detail) values ('owner_override table closed to authenticated', ok, coalesce(e, 'READABLE'));
end $t$;

-- rollback body, then the owner is refused again (the exception is gone)


CREATE OR REPLACE FUNCTION clinic_finance.doctor_command_before_departments(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare o clinic_finance.doctor_contracts%rowtype;me uuid;v_id uuid;c clinic_finance.doctor_contracts%rowtype;r clinic_finance.doctor_payouts%rowtype;amount numeric;tax numeric;approval boolean;
begin perform clinic_finance.lock_day();
 if p_action='contract' then me:=clinic_finance.require_access('create');select * into c from clinic_finance.doctor_contracts where created_by=me and token=p_token;if found then if c.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return c.id;end if;
 if length(trim(coalesce(p_payload->>'doctor_key','')))<2 or length(trim(coalesce(p_payload->>'doctor_name','')))<2 or length(trim(coalesce(p_payload->>'scope','')))<2 or length(trim(coalesce(p_payload->>'reference','')))<2 or (p_payload->>'rate')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'راجع بيانات الطبيب والعقد والنسبة';end if;
 insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token) values(trim(p_payload->>'doctor_key'),trim(p_payload->>'doctor_name'),trim(p_payload->>'scope'),(p_payload->>'from')::date,(p_payload->>'to')::date,(p_payload->>'rate')::numeric,p_payload->>'basis',p_payload->>'base_scope',p_payload->>'deduction',p_payload->>'refund_policy',trim(p_payload->>'reference'),p_payload,me,p_token) returning id into v_id;
 elsif p_action='contract_review' then me:=clinic_finance.require_access('review');select * into c from clinic_finance.doctor_contracts where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or c.created_by=me or c.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'العقد غير متاح أو لا يمكنك اعتماد عقدك';end if;
  if approval and c.supersedes is not null then
  select * into o from clinic_finance.doctor_contracts where id=c.supersedes for update;
  if o.status<>'active' then raise exception 'العقد الأصلي لم يعد معتمدًا؛ ارفض هذا التعديل وسجّل تعديلًا جديدًا';end if;
  if c.valid_from<=(now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ سريان التعديل مضى؛ ارفضه وسجّل تعديلًا بتاريخ لاحق';end if;
  if o.valid_to>=c.valid_from then
   update clinic_finance.doctor_contracts set superseded_valid_to=o.valid_to where id=c.id;
   if c.valid_from>o.valid_from then update clinic_finance.doctor_contracts set valid_to=c.valid_from-1 where id=o.id;
   else update clinic_finance.doctor_contracts set status='superseded' where id=o.id;end if;
  end if;
 end if;
 if approval and exists(select 1 from clinic_finance.doctor_contracts where doctor_key=c.doctor_key and service_scope=c.service_scope and status='active' and valid_from<=c.valid_to and valid_to>=c.valid_from) then raise exception 'فترة العقد تتداخل مع عقد معتمد لنفس الطبيب والخدمة';end if;
 update clinic_finance.doctor_contracts set status=case when approval then 'active' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=c.id;v_id:=c.id;
  elsif p_action='contract_revise' then me:=clinic_finance.require_access('create');select * into c from clinic_finance.doctor_contracts where created_by=me and token=p_token;if found then if c.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return c.id;end if;
 select * into o from clinic_finance.doctor_contracts where id=nullif(p_payload->>'supersedes','')::uuid for update;
 if not found or o.status<>'active' then raise exception 'يمكن تعديل عقد معتمد فقط';end if;
 if length(trim(coalesce(p_payload->>'reference','')))<2 or (p_payload->>'rate')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'راجع النسبة ومرجع التعديل';end if;
 if (p_payload->>'from')::date<=(now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ سريان التعديل لازم يكون بعد النهارده';end if;
 if (p_payload->>'from')::date<o.valid_from or (p_payload->>'from')::date>o.valid_to then raise exception 'تاريخ سريان التعديل لازم يقع داخل فترة العقد الحالي';end if;
 insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,basis,base_scope,deduction,refund_policy,reference,payload,created_by,token,supersedes) values(o.doctor_key,o.doctor_name,o.service_scope,(p_payload->>'from')::date,(p_payload->>'to')::date,(p_payload->>'rate')::numeric,p_payload->>'basis',p_payload->>'base_scope',p_payload->>'deduction','proportional_revenue',trim(p_payload->>'reference'),p_payload,me,p_token,o.id) returning id into v_id;
elsif p_action='payout' then me:=clinic_finance.require_access('create');select * into r from clinic_finance.doctor_payouts where created_by=me and token=p_token;if found then if r.payload is distinct from p_payload then raise exception 'مفتاح طلب مختلف';end if;return r.id;end if;
 amount:=(p_payload->>'gross')::numeric;tax:=(p_payload->>'withheld')::numeric;
 if amount is null or amount<=0 or amount::text in ('NaN','Infinity','-Infinity') or amount<>round(amount,2) or tax is null or tax<0 or tax>amount or tax<>round(tax,2) then raise exception 'راجع مبالغ التسوية';end if;
 if length(trim(coalesce(p_payload->>'reference','')))<2 then raise exception 'مرجع السداد لازم يكون حرفين على الأقل (مثلاً رقم الإيصال أو التحويل)';end if;
 if amount+coalesce((select sum(gross) from clinic_finance.doctor_payouts where doctor_key=p_payload->>'doctor_key' and status='pending'),0)>clinic_finance.doctor_balance(p_payload->>'doctor_key') then raise exception 'المبلغ يتجاوز رصيد الطبيب المتاح';end if;
 if p_payload->>'method'='cash' then perform clinic_finance.check_shift((p_payload->>'shift_id')::uuid);perform clinic_finance.register_direction((p_payload->>'shift_id')::uuid,'pay');end if;
 insert into clinic_finance.doctor_payouts(doctor_key,gross,withheld,method,shift_id,reference,period_from,period_to,payload,created_by,token) values(p_payload->>'doctor_key',amount,tax,p_payload->>'method',case when p_payload->>'method'='cash' then (p_payload->>'shift_id')::uuid end,trim(p_payload->>'reference'),(p_payload->>'from')::date,(p_payload->>'to')::date,p_payload,me,p_token) returning id into v_id;
 elsif p_action='payout_review' then me:=clinic_finance.require_access('review');select * into r from clinic_finance.doctor_payouts where id=(p_payload->>'id')::uuid for update;approval:=(p_payload->>'approve')::boolean;
 if not found or r.created_by=me or r.status<>'pending' or approval is null or length(trim(coalesce(p_payload->>'note','')))<3 then raise exception 'التسوية غير متاحة أو لا يمكنك اعتماد طلبك';end if;
 if approval then if r.gross>clinic_finance.doctor_balance(r.doctor_key) then raise exception 'رصيد الطبيب تغير؛ أعد مراجعة التسوية';end if;
 if r.gross>r.withheld then perform clinic_finance.post('doctor_payment',r.id,'صرف مستحقات طبيب — '||r.reference,r.shift_id,'2120',case when r.method='cash' then '1111' else '1112' end,r.gross-r.withheld);end if;
 if r.withheld>0 then perform clinic_finance.post('doctor_withholding',r.id,'ضريبة مستقطعة موثقة — '||r.reference,null,'2120','2141',r.withheld);end if;end if;
 update clinic_finance.doctor_payouts set status=case when approval then 'approved' else 'rejected' end,reviewed_by=me,reviewed_at=now(),review_note=p_payload->>'note' where id=r.id;v_id:=r.id;
 else raise exception 'إجراء غير معروف';end if;
 insert into clinic_finance.audit(actor,action,entity_id,detail) values(me,'doctor_'||p_action,v_id,jsonb_build_object('note',p_payload->>'note'));return v_id;
end $function$;

CREATE OR REPLACE FUNCTION public.clinic_finance_doctor_contract_end(p_action text, p_payload jsonb, p_token uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  me uuid;
  c clinic_finance.doctor_contracts%rowtype;
  today date := (now() at time zone 'Africa/Cairo')::date;
  v_last date;
  v_reason text;
  v_ok boolean;
begin
  if p_action = 'request' then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p_payload->>'id','')::uuid for update;
    if not found then raise exception 'العقد غير موجود'; end if;
    if c.end_request_token = p_token and c.end_requested_by = me then return c.id; end if;
    if c.status <> 'active' then raise exception 'يمكن إنهاء عقد معتمد فقط'; end if;
    if c.end_request_last_day is not null then raise exception 'فيه طلب إنهاء للعقد ده مستني المراجعة'; end if;
    if exists (select 1 from clinic_finance.doctor_contracts r where r.supersedes = c.id and r.status = 'pending') then
      raise exception 'فيه تعديل للعقد ده مستني المراجعة؛ راجعه الأول';
    end if;
    v_last := nullif(p_payload->>'last_day','')::date;
    v_reason := trim(coalesce(p_payload->>'reason',''));
    if v_last is null then raise exception 'اختار آخر يوم يسري فيه العقد'; end if;
    if v_last < today then raise exception 'آخر يوم لازم يكون النهارده أو بعده؛ مفيش إنهاء بأثر رجعي'; end if;
    if v_last >= c.valid_to then raise exception 'العقد بينتهي أصلًا يوم %؛ اختار يوم قبله', c.valid_to; end if;
    if length(v_reason) < 5 then raise exception 'اكتب سبب الإنهاء (٥ حروف على الأقل)'; end if;
    update clinic_finance.doctor_contracts
       set end_request_last_day = v_last, end_request_reason = v_reason, end_requested_by = me, end_requested_at = now(), end_request_token = p_token
     where id = c.id;
    return c.id;

  elsif p_action = 'review' then
    me := clinic_finance.require_access('review');
    select * into c from clinic_finance.doctor_contracts where id = nullif(p_payload->>'id','')::uuid for update;
    if not found then raise exception 'العقد غير موجود'; end if;
    if c.end_request_last_day is null then raise exception 'مفيش طلب إنهاء مستني للعقد ده'; end if;
    if c.end_requested_by = me then raise exception 'منشئ طلب الإنهاء لا يعتمد طلبه؛ لازم حساب تاني'; end if;
    v_ok := (p_payload->>'approve')::boolean;
    if v_ok is null then raise exception 'حدد القرار'; end if;
    if v_ok then
      if c.status <> 'active' then raise exception 'العقد لم يعد معتمدًا؛ ارفض الطلب'; end if;
      if c.end_request_last_day < today then raise exception 'آخر يوم في الطلب مضى؛ ارفضه وسجّل طلب جديد'; end if;
      if exists (select 1 from clinic_finance.doctor_contracts r where r.supersedes = c.id and r.status = 'pending') then
        raise exception 'فيه تعديل للعقد ده مستني المراجعة؛ راجعه الأول';
      end if;
      update clinic_finance.doctor_contracts
         set valid_to = case when c.end_request_last_day >= c.valid_from then c.end_request_last_day else c.valid_to end,
             status = case when c.end_request_last_day < c.valid_from then 'superseded' else c.status end,
             ended_by = me, ended_at = now(), end_reason = c.end_request_reason || coalesce(' — ' || nullif(trim(p_payload->>'note'),''), ''),
             end_request_last_day = null, end_request_reason = null, end_requested_by = null, end_requested_at = null, end_request_token = null
       where id = c.id;
    else
      update clinic_finance.doctor_contracts
         set end_request_last_day = null, end_request_reason = null, end_requested_by = null, end_requested_at = null, end_request_token = null
       where id = c.id;
    end if;
    return c.id;
  end if;
  raise exception 'إجراء غير معروف';
end $function$;

drop function public.clinic_finance_owner_override();
drop function clinic_finance.is_owner_override();
drop table clinic_finance.owner_override;

do $$ begin
  if (select md5(prosrc) from pg_proc where oid = 'clinic_finance.doctor_command_before_departments(text,jsonb,uuid)'::regprocedure) <> '8fa4f7627ef8774a34e92636e26124b3'
    or (select md5(prosrc) from pg_proc where oid = 'public.clinic_finance_doctor_contract_end(text,jsonb,uuid)'::regprocedure) <> '3a4b0ca5616e16334bc3b95c88096b9d'
    then raise exception 'الاسترجاع مش مطابق للنسخة الأصلية'; end if;
end $$;


do $r$
declare owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'); ok boolean := false; e text;
begin
  update clinic_finance.doctor_contracts set status = 'pending', reviewed_by = null, reviewed_at = null, review_note = null where id = (select id from oo_ids where k = 'own3');
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', (select id from oo_ids where k = 'own3'), 'approve', true, 'note', 'موافق'), gen_random_uuid());
  exception when others then ok := sqlerrm like '%لا يمكنك اعتماد عقدك%'; e := left(sqlerrm, 80); end;
  execute 'reset role';
  insert into oo_res(step, ok, detail) values ('after rollback body: owner self-approve refused again', ok, coalesce(e, 'ALLOWED'));
  insert into oo_res(step, ok, detail) values ('after rollback body: table + functions gone', to_regclass('clinic_finance.owner_override') is null
    and to_regprocedure('public.clinic_finance_owner_override()') is null and to_regprocedure('clinic_finance.is_owner_override()') is null, '');
end $r$;

select n, step, ok, detail from oo_res order by n;
select case when bool_and(ok) and count(*) = 16 then 'VERDICT: PASS' else 'VERDICT: FAIL' end || ' (' || count(*) filter (where ok) || '/' || count(*) || ')' verdict from oo_res;
rollback;
