-- Live dry-run of 20261213990000_custom_package_request — ONE transaction ending in ROLLBACK (nothing kept).
-- Fixture: TWO throwaway reception patients created inside the transaction; a real active cosmetic / derma / laser service, a real doctor
-- and the live Sono workspace are only borrowed (read). No real patient, booking, package or shift is touched.
-- Calls run as a plain reception member with «book» (request) and as a manager (super admin / GM / FM, another person) for the approval.
-- The sale triggers are checked by inserting the package rows directly (rolled back). Output: one table + «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table cp_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table cp_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.cp_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.cp_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_custom_package(ws, a, p);
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ru uuid; ra uuid; mu uuid; ma uuid; prov uuid; svc uuid; v_lp numeric; pa uuid; pb uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'book' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select a.id, a.user_id into ma, mu from public.admins a where a.active and a.user_id is not null and a.role in ('financial_manager', 'general_manager', 'super_admin') and a.id <> ra
   order by a.role, a.created_at limit 1;
  select s.id, s.price into svc, v_lp from clinic_reception.services s
   where s.workspace_id = ws and s.active and s.price > 0 and coalesce(s.department, '') ~ '(تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)' order by s.price desc limit 1;
  select id into prov from clinic_reception.providers where workspace_id = ws order by name limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-A-' || left(gen_random_uuid()::text, 6), 'مريضة تجربة أ — تتلغي', '', ra) returning id into pa;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-B-' || left(gen_random_uuid()::text, 6), 'مريضة تجربة ب — تتلغي', '', ra) returning id into pb;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into cp_res(chk, ok, detail) values ('00 fixture (2 throwaway patients, a derma service, a doctor, reception + manager)',
    err is null and ws is not null and ru is not null and mu is not null and svc is not null and prov is not null and pa is not null,
    coalesce(err, 'service price ' || coalesce(v_lp::text, '-')));
  insert into cp_ctx values ('ws', ws), ('ru', ru), ('mu', mu), ('svc', svc), ('prov', prov), ('pa', pa), ('pb', pb);
  insert into cp_res(chk, ok, detail) values ('01 before: the RPC does not exist', to_regprocedure('public.clinic_reception_custom_package(uuid,text,jsonb)') is null, 'to_regprocedure');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.package_templates') is null or to_regclass('clinic_reception.template_lines') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null then raise exception 'مكونات الباكجات غير موجودة'; end if;
  if to_regclass('clinic_reception.custom_package_requests') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.custom_package_requests(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  patient_id uuid not null references clinic_reception.patients(id),
  provider_id uuid not null references clinic_reception.providers(id),
  service_id uuid not null references clinic_reception.services(id),
  visits int not null check (visits between 1 and 50),
  price_per_visit numeric(14,2) not null check (price_per_visit > 0),
  list_price numeric(14,2) not null check (list_price > 0),
  validity_days int not null default 120 check (validity_days between 7 and 730),
  first_percent numeric(5,2) check (first_percent is null or first_percent between 1 and 100),
  upfront_discount numeric(5,2) not null default 0 check (upfront_discount between 0 and 100),
  check (upfront_discount = 0 or first_percent is not null),
  note text not null default '' check (length(note) <= 500),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  requested_by uuid not null references public.admins(id), requested_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  template_id uuid references clinic_reception.package_templates(id),
  token uuid not null,
  unique (requested_by, token),
  check (price_per_visit <= list_price),
  check (reviewed_by is null or reviewed_by <> requested_by));
create index on clinic_reception.custom_package_requests(workspace_id, status);
alter table clinic_reception.custom_package_requests enable row level security;
revoke all on clinic_reception.custom_package_requests from public, anon, authenticated;

alter table clinic_reception.package_templates
  add column custom_patient_id uuid references clinic_reception.patients(id),
  add column custom_request_id uuid references clinic_reception.custom_package_requests(id);

-- a private template is sold to its patient only, once
create function clinic_reception.custom_package_on_sale() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
declare t clinic_reception.package_templates%rowtype;
begin
  select * into t from clinic_reception.package_templates where id = new.template_id;
  if t.custom_patient_id is not null and t.custom_patient_id <> new.patient_id then
    raise exception 'الباكج المخصوص ده معمول لمريض تاني — مينفعش يتباع لغيره'; end if;
  return new;
end $$;
create function clinic_reception.custom_package_after_sale() returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  update clinic_reception.package_templates set active = false where id = new.template_id and custom_patient_id is not null and active;
  return null;
end $$;
revoke all on function clinic_reception.custom_package_on_sale(), clinic_reception.custom_package_after_sale() from public, anon, authenticated;
create trigger trg_custom_package_on_sale before insert on clinic_reception.packages for each row execute function clinic_reception.custom_package_on_sale();
create trigger trg_custom_package_after_sale after insert on clinic_reception.packages for each row execute function clinic_reception.custom_package_after_sale();

-- the owner's numbers (configurable in one place)
create function clinic_reception.custom_package_limits() returns jsonb language sql immutable as $$
  select jsonb_build_object('floor', 0.5, 'max_upfront', 20, 'sell_days', 30)
$$;
revoke all on function clinic_reception.custom_package_limits() from public, anon, authenticated;

create function clinic_reception.custom_package_approver() returns boolean language sql stable security definer
set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager'))
$$;
revoke all on function clinic_reception.custom_package_approver() from public, anon, authenticated;

create function public.clinic_reception_custom_package(p_workspace uuid, p_action text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid; r clinic_reception.custom_package_requests%rowtype; s clinic_reception.services%rowtype;
  pt clinic_reception.patients%rowtype; pr clinic_reception.providers%rowtype; ppv numeric; vis int; days int; tid uuid; today date := (now() at time zone 'Africa/Cairo')::date; i int;
  lim jsonb := clinic_reception.custom_package_limits(); fp numeric; ud numeric;
begin
  if p_action = 'request' then
    me := clinic_reception.access(p_workspace, 'book');
    select * into r from clinic_reception.custom_package_requests where requested_by = me and token = nullif(p->>'token', '')::uuid;
    if found then return to_jsonb(r); end if;
    select * into pt from clinic_reception.patients where id = nullif(p->>'patient_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'اختار المريض'; end if;
    select * into pr from clinic_reception.providers where id = nullif(p->>'provider_id', '')::uuid and workspace_id = p_workspace;
    if not found then raise exception 'اختار الطبيب اللي اقترح الباكج'; end if;
    select * into s from clinic_reception.services where id = nullif(p->>'service_id', '')::uuid and workspace_id = p_workspace and active;
    if not found or coalesce(s.price, 0) <= 0 then raise exception 'اختار خدمة من قايمة الأسعار'; end if;
    if coalesce(s.department, '') !~ '(تجميل|جلد|ليزر|بشرة|cosmetic|derma|laser)' then raise exception 'الباكج المخصوص للتجميل والجلدية والليزر بس'; end if;
    vis := nullif(p->>'visits', '')::int; ppv := round(nullif(p->>'price_per_visit', '')::numeric, 2); days := coalesce(nullif(p->>'validity_days', '')::int, 120);
    if vis is null or vis not between 1 and 50 then raise exception 'عدد الزيارات من 1 لحد 50'; end if;
    if ppv is null or ppv > s.price or ppv < round(s.price * (lim->>'floor')::numeric, 2) then
      raise exception 'سعر الزيارة لازم يبقى بين % و% جنيه (من %٪ لحد 100٪ من سعر الخدمة)', trim_scale(round(s.price * (lim->>'floor')::numeric, 2)), trim_scale(s.price),
        trim_scale(round((lim->>'floor')::numeric * 100)); end if;
    fp := round(nullif(p->>'first_percent', '')::numeric, 2); ud := coalesce(round(nullif(p->>'upfront_discount', '')::numeric, 2), 0);
    if fp is not null and fp not between 1 and 100 then raise exception 'نسبة الدفعة المقدّمة من 1 لحد 100٪'; end if;
    if ud < 0 or ud > (lim->>'max_upfront')::numeric then raise exception 'خصم الدفع المقدّم من 0 لحد %٪', trim_scale((lim->>'max_upfront')::numeric); end if;
    if ud > 0 and fp is null then raise exception 'خصم الدفع المقدّم لازم معاه نسبة الدفعة المقدّمة'; end if;
    if days not between 7 and 730 then raise exception 'المدة من 7 لحد 730 يوم'; end if;
    insert into clinic_reception.custom_package_requests(workspace_id, patient_id, provider_id, service_id, visits, price_per_visit, list_price, validity_days, first_percent, upfront_discount, note, requested_by, token)
    values (p_workspace, pt.id, pr.id, s.id, vis, ppv, s.price, days, fp, ud, left(btrim(coalesce(p->>'note', '')), 500), me, coalesce(nullif(p->>'token', '')::uuid, gen_random_uuid()))
    returning * into r;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'custom_package_request', r.id, to_jsonb(r));
    return to_jsonb(r);
  end if;

  if p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'view');
    return jsonb_build_object('can_review', clinic_reception.custom_package_approver(), 'items', coalesce((select jsonb_agg(jsonb_build_object(
        'id', x.id, 'status', x.status, 'patient', pa.name, 'file_no', pa.file_no, 'patient_id', x.patient_id, 'doctor', pv.name, 'service', sv.name,
        'visits', x.visits, 'price_per_visit', x.price_per_visit, 'list_price', x.list_price, 'total', round(x.price_per_visit * x.visits * (1 - x.upfront_discount / 100), 2), 'first_percent', x.first_percent, 'upfront_discount', x.upfront_discount,
        'off_percent', round(100 - 100 * x.price_per_visit / x.list_price, 1), 'validity_days', x.validity_days, 'note', x.note,
        'requested_by', (select name from public.admins where id = x.requested_by), 'mine', x.requested_by = me, 'requested_at', x.requested_at,
        'review_note', x.review_note, 'template_id', x.template_id) order by (x.status = 'pending') desc, x.requested_at desc)
      from clinic_reception.custom_package_requests x join clinic_reception.patients pa on pa.id = x.patient_id
      join clinic_reception.providers pv on pv.id = x.provider_id join clinic_reception.services sv on sv.id = x.service_id
      where x.workspace_id = p_workspace and (x.status = 'pending' or x.requested_at > now() - interval '60 days')), '[]'::jsonb));
  end if;

  if p_action in ('review', 'withdraw') then
    me := clinic_reception.access(p_workspace, 'view');
    select * into r from clinic_reception.custom_package_requests where id = nullif(p->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if r.status <> 'pending' then return to_jsonb(r); end if;
    if p_action = 'withdraw' then
      if r.requested_by <> me then raise exception 'اللي طلب بس يقدر يسحب الطلب'; end if;
      update clinic_reception.custom_package_requests set status = 'withdrawn', reviewed_at = now() where id = r.id returning * into r;
    else
      if not clinic_reception.custom_package_approver() then raise exception 'الموافقة للإدارة (السوبر أدمن أو المدير العام أو المدير المالي)' using errcode = '42501'; end if;
      if r.requested_by = me then raise exception 'مينفعش توافق على طلب إنت اللي عامله'; end if;
      if coalesce((p->>'approve')::boolean, false) then
        select * into s from clinic_reception.services where id = r.service_id;
        insert into clinic_reception.package_templates(workspace_id, code, name, version, price, visits, validity_days, terms, active, sell_from, sell_until, min_first_percent, custom_patient_id, custom_request_id)
        values (p_workspace, 'CUST-' || left(r.id::text, 8), 'باكج مخصوص — ' || s.name || ' (' || r.visits || ' زيارة)', 1, round(r.price_per_visit * r.visits * (1 - r.upfront_discount / 100), 2), r.visits,
                r.validity_days, coalesce(nullif(r.note, ''), 'باكج مخصوص بموافقة الإدارة') || case when r.upfront_discount > 0 then ' — خصم ' || trim_scale(r.upfront_discount) || '% بشرط دفعة مقدّمة ' || trim_scale(r.first_percent) || '%' else '' end,
                true, today, today + (lim->>'sell_days')::int, r.first_percent, r.patient_id, r.id)
        returning id into tid;
        for i in 1 .. r.visits loop
          insert into clinic_reception.template_lines(template_id, visit_no, service_id, quantity, standalone_price, service_snapshot) values (tid, i, s.id, 1, s.price, to_jsonb(s));
        end loop;
        update clinic_reception.custom_package_requests set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''), template_id = tid
         where id = r.id returning * into r;
      else
        if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
        update clinic_reception.custom_package_requests set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = r.id returning * into r;
      end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'custom_package_' || r.status, r.id, to_jsonb(r));
    return to_jsonb(r);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_custom_package(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_custom_package(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; mu uuid; svc uuid; prov uuid; pa uuid; pb uuid; v_lp numeric; r jsonb; tid uuid; err text; base jsonb;
begin
  select v into ws from cp_ctx where k = 'ws'; select v into ru from cp_ctx where k = 'ru'; select v into mu from cp_ctx where k = 'mu';
  select v into svc from cp_ctx where k = 'svc'; select v into prov from cp_ctx where k = 'prov'; select v into pa from cp_ctx where k = 'pa'; select v into pb from cp_ctx where k = 'pb';
  if pa is null or svc is null then return; end if;
  select s.price into v_lp from clinic_reception.services s where s.id = svc;
  base := jsonb_build_object('patient_id', pa, 'provider_id', prov, 'service_id', svc, 'visits', 4, 'validity_days', 120, 'note', 'تجربة — تتلغي');
  perform pg_temp.cp_as(ru);
  r := pg_temp.cp_call(ws, 'request', base || jsonb_build_object('price_per_visit', round(v_lp * 0.4, 2), 'token', gen_random_uuid()));
  insert into cp_res(chk, ok, detail) values ('02 price below 50% refused (as reception)', r->>'error' like '%سعر الزيارة%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.cp_call(ws, 'request', base || jsonb_build_object('price_per_visit', round(v_lp * 0.8, 2), 'token', gen_random_uuid()));
  insert into cp_res(chk, ok, detail) values ('03 request 4 visits at 80% → pending (as reception)', r->>'status' = 'pending', coalesce(r->>'error', r->>'status'));
  if r->>'id' is null then return; end if;
  insert into cp_ctx values ('rid', (r->>'id')::uuid);
  r := pg_temp.cp_call(ws, 'review', jsonb_build_object('id', (select v from cp_ctx where k = 'rid'), 'approve', true));
  insert into cp_res(chk, ok, detail) values ('04 reception cannot approve', r->>'error' is not null, coalesce(r->>'error', 'approved?!'));
  perform pg_temp.cp_as(mu);
  r := pg_temp.cp_call(ws, 'list', '{}'::jsonb);
  insert into cp_res(chk, ok, detail) values ('05 manager list: can_review + the request', (r->>'can_review')::boolean and r->'items' @> jsonb_build_array(jsonb_build_object('id', (select v from cp_ctx where k = 'rid'))), coalesce(r->>'error', 'list'));
  r := pg_temp.cp_call(ws, 'review', jsonb_build_object('id', (select v from cp_ctx where k = 'rid'), 'approve', true, 'note', 'تجربة'));
  tid := nullif(r->>'template_id', '')::uuid;
  insert into cp_res(chk, ok, detail) values ('06 manager approves → private template (price = 4 × 80%, 4 lines, 30-day window)',
    r->>'status' = 'approved' and tid is not null
    and (select t.price = round(v_lp * 0.8, 2) * 4 and t.visits = 4 and t.custom_patient_id = pa and t.sell_until = (now() at time zone 'Africa/Cairo')::date + 30 from clinic_reception.package_templates t where t.id = tid)
    and (select count(*) = 4 from clinic_reception.template_lines where template_id = tid), coalesce(r->>'error', r->>'status'));
  if tid is null then return; end if;
  begin insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, created_by)
      values (ws, pb, tid, 'x', 1, 4, current_date + 120, 'x', (select id from public.admins where user_id = ru));
    insert into cp_res(chk, ok, detail) values ('07 selling to ANOTHER patient refused', false, 'inserted?!');
  exception when others then insert into cp_res(chk, ok, detail) values ('07 selling to ANOTHER patient refused', sqlerrm like '%لمريض تاني%', left(sqlerrm, 120)); end;
  begin insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, created_by)
      values (ws, pa, tid, 'x', 1, 4, current_date + 120, 'x', (select id from public.admins where user_id = ru));
    insert into cp_res(chk, ok, detail) values ('08 sold to its patient → template closed (one sale)', not (select active from clinic_reception.package_templates where id = tid), 'closed');
  exception when others then insert into cp_res(chk, ok, detail) values ('08 sold to its patient → template closed (one sale)', false, left(sqlerrm, 160)); end;
  insert into cp_res(chk, ok, detail) values ('09 audit rows', (select count(*) >= 2 from clinic_reception.audit where entity_id = (select v from cp_ctx where k = 'rid') and action like 'custom_package_%'), 'audit');
  -- the owner's upfront-payment discount (patient B, a second throwaway; 6 visits at the full list price)
  perform pg_temp.cp_as(ru);
  base := jsonb_build_object('patient_id', pb, 'provider_id', prov, 'service_id', svc, 'visits', 6, 'validity_days', 120, 'note', 'تجربة خصم مقدّم — تتلغي', 'price_per_visit', v_lp);
  r := pg_temp.cp_call(ws, 'request', base || jsonb_build_object('upfront_discount', 10, 'token', gen_random_uuid()));
  insert into cp_res(chk, ok, detail) values ('10 discount WITHOUT a first % refused', r->>'error' like '%لازم معاه نسبة الدفعة المقدّمة%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.cp_call(ws, 'request', base || jsonb_build_object('first_percent', 100, 'upfront_discount', 21, 'token', gen_random_uuid()));
  insert into cp_res(chk, ok, detail) values ('11 discount above 20% refused', r->>'error' like '%خصم الدفع المقدّم من 0 لحد 20%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.cp_call(ws, 'request', base || jsonb_build_object('first_percent', 100, 'upfront_discount', 10, 'token', gen_random_uuid()));
  if r->>'id' is null then insert into cp_res(chk, ok, detail) values ('12 6 visits, first 100%, 10% off → template = 6 × price × 0.9, min first 100', false, coalesce(r->>'error', 'no id')); return; end if;
  insert into cp_ctx values ('rid2', (r->>'id')::uuid);
  perform pg_temp.cp_as(mu);
  r := pg_temp.cp_call(ws, 'review', jsonb_build_object('id', (select v from cp_ctx where k = 'rid2'), 'approve', true, 'note', 'تجربة'));
  tid := nullif(r->>'template_id', '')::uuid;
  insert into cp_res(chk, ok, detail) values ('12 6 visits, first 100%, 10% off → template = 6 × price × 0.9, min first 100',
    tid is not null and (select t.price = round(v_lp * 6 * 0.9, 2) and t.min_first_percent = 100 and t.custom_patient_id = pb from clinic_reception.package_templates t where t.id = tid),
    coalesce(r->>'error', (select t.price || ' / ' || round(v_lp * 6 * 0.9, 2) || ' / min ' || t.min_first_percent from clinic_reception.package_templates t where t.id = tid)));
  if tid is null then return; end if;
  -- sold to B: the EXISTING first-payment rule (20261123170000) snapshots 100% → the first payment must be the whole price;
  -- the payments trigger refuses anything below package_min_payment().minimum (a payment row itself needs a real shift, so the
  -- minimum the trigger applies is checked, plus that the trigger is there)
  begin
    insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, created_by)
      values (ws, pb, tid, 'x', round(v_lp * 6 * 0.9, 2), 6, current_date + 120, 'x', (select id from public.admins where user_id = ru)) returning id into err;
    insert into cp_res(chk, ok, detail) values ('13 sold: first payment below the whole price refused (min = contract × 100%, payments trigger on)',
      (select p.min_first_percent = 100 from clinic_reception.packages p where p.id = err::uuid)
      and (clinic_reception.package_min_payment(err::uuid)->>'minimum')::numeric = round(v_lp * 6 * 0.9, 2)
      and exists (select 1 from pg_trigger where tgrelid = 'clinic_reception.payments'::regclass and tgfoid = 'clinic_reception.package_offer_on_payment()'::regprocedure and tgenabled <> 'D'),
      clinic_reception.package_min_payment(err::uuid)::text);
  exception when others then insert into cp_res(chk, ok, detail) values ('13 sold: first payment below the whole price refused (min = contract × 100%, payments trigger on)', false, left(sqlerrm, 160)); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into cp_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 14, count(*) filter (where ok) || '/' || count(*) from cp_res;
select n, chk, ok, detail from cp_res order by n;
rollback;
