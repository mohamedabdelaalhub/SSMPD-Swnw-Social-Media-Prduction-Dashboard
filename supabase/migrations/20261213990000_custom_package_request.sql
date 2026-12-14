-- «طلب باكج مخصوص» (owner typed 2026-12-13 «ابني طلب باكج الدكتور», relayed by main chat 9): the doctor (or reception on his behalf,
-- naming him) proposes a custom cosmetic / derma / laser package for ONE patient — one service from the catalog, N visits, a price per
-- visit, validity, a note. Management (super admin / general manager / financial manager — never the requester) approves or rejects.
-- An approved request becomes a PRIVATE package template for that patient only; it is sold through the EXISTING package_sell, so the
-- sell-window / first-payment / collection / entitlement / doctor-share rules are unchanged.
--   * price check: price per visit between FLOOR (50%) and 100% of the service's current price (reception catalog = price editor copy);
--   * optional «خصم لو دفع مقدّم» (owner 2026-12-13): a discount on the TOTAL (0..MAX_UPFRONT, 20%) that only exists together with a
--     first-payment % (1..100) — the EXISTING package first-payment rule (min_first_percent, 20261123170000) then forces that upfront
--     payment: the approved template's price = total × (1 − discount) and its min_first_percent = that %;
--   * unsold expiry: the template's sell window is approval day .. +SELL_DAYS (30) (existing sell_until trigger refuses after it);
--   * FLOOR / MAX_UPFRONT / SELL_DAYS are ONE function, clinic_reception.custom_package_limits() — the owner's numbers change there only;
--   * one sale only: after the sale the private template is closed (active = false);
--   * selling it to anyone else is refused (trigger on packages);
--   * the requester may withdraw while pending; every step is audited (clinic_reception.audit).
-- New: clinic_reception.custom_package_requests, package_templates.custom_patient_id / custom_request_id, two triggers,
-- public.clinic_reception_custom_package(ws, action, payload): request / list / review / withdraw. Nothing removed.
-- Rollback: supabase/rollbacks/20261213990000_custom_package_request.rollback.sql — live dry-run: tests/custom-package-live-rollback.sql
begin;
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
commit;
