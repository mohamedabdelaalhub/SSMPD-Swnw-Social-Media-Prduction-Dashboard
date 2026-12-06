-- «خدمة شاملة / غير شاملة الأدوية والمستلزمات» (owner 2026-12-06 «ابدأ» on docs/ui-references/mockups/service-supplies-included.html,
-- after د. دينا's rule; owner answers: «الخدمات كلها غير شاملة الحسابات بتعلم انها شاملة» · «باسماء الاصناف من غير سعر» ·
-- «علي اعلي سعر تم الشراء به من المورد» · «اللي بيعلم موظف الريسيبشن بناد علي الايحة اللي بيتعامل بيها المريض» ·
-- «نسيب اسثتناء لصنف او اكتر» · «بالنسبة ل شاملة لازم موافقة المدير المالي» · «القاعدة الاساسية ان الخدمات معظمها غير شامل»).
-- 1. clinic_reception.services.supplies_included (default false = «غير شاملة» for EVERY service, owner). The accounts
--    (accountant / financial manager / general manager / super admin) mark a service «شاملة».
-- 2. The one billing rule, clinic_reception.item_billable(service, item) (20261125200000), now reads:
--      the per-service exception (clinic_reception.service_billing — «استثناء لصنف أو أكتر», unchanged) first; otherwise
--      «شاملة» service → the item's own flag (inventory_items.patient_billable — an item billed even inside a شاملة service);
--      «غير شاملة» service → billed at the stock sale price, when the item HAS a sale price (an item with no sale price stays at
--      cost, so it never blocks an execution).
--    Sale price itself is unchanged: highest supplier purchase cost × (1 + margin), «سعر ثابت» items fixed (owner «علي اعلي سعر»).
-- 3. Per visit, by the patient's price list (owner): reception asks «شاملة» for one ordered service
--    (clinic_reception.supplies_mode_requests) → المدير المالي approves / rejects (maker ≠ checker) in «للمراجعة النهاردة».
--    Until approved the service is billed «غير شاملة». Only before the service is executed.
--    The execution and «مستلزمات الزيارة» know the order through a transaction setting (clinic_reception.supply_order) set by the
--    wrappers of public.clinic_reception_command('execute') and public.clinic_reception_visit_supplies('add'/'check');
--    clinic_reception.visit_missing_billable leaves approved «شاملة» orders out.
-- 4. The invoice line (clinic_reception.invoices.description) after execution: «شاملة» → «<service> — شاملة الأدوية والمستلزمات:
--    <item names, no price>» (owner); «غير شاملة» with charged items → «<service> — أدوية ومستلزمات: <item> × qty = value، …».
-- 5. public.clinic_reception_supplies_mode(workspace, action, payload): services / set / order / request / approve / reject / cancel.
-- Wrapped (previous kept): public.clinic_reception_command → clinic_reception.command_before_supplies_mode;
-- public.clinic_reception_visit_supplies → clinic_reception.visit_supplies_before_supplies_mode;
-- clinic_reception.visit_missing_billable → clinic_reception.visit_missing_billable_before_supplies_mode;
-- public.clinic_review_inbox → clinic_reception.review_inbox_before_supplies_mode. item_billable's previous text is restored by the rollback.
-- Nothing existing is removed. Rollback: supabase/rollbacks/20261206650000_service_supplies_included.rollback.sql
-- Live dry-run (rolled back): tests/service-supplies-included-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.item_billable(uuid,uuid)') is null or to_regprocedure('public.clinic_reception_visit_supplies(uuid,text,jsonb)') is null
     or to_regprocedure('clinic_reception.visit_missing_billable(uuid)') is null or to_regprocedure('public.clinic_review_inbox()') is null then
    raise exception 'طبّق «المستلزمات في الخدمة» (20261125200000) الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'services' and column_name = 'supplies_included') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.services add column supplies_included boolean not null default false;

create table clinic_reception.supplies_mode_requests (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  order_id uuid not null references clinic_reception.orders(id),
  service_id uuid,
  reason text not null check (length(btrim(reason)) between 3 and 300),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid not null references public.admins(id), requested_at timestamptz not null default now(),
  decided_by uuid references public.admins(id), decided_at timestamptz, decision_note text check (decision_note is null or length(decision_note) <= 300));
create unique index supplies_mode_one_open on clinic_reception.supplies_mode_requests(order_id) where status in ('pending', 'approved');
alter table clinic_reception.supplies_mode_requests enable row level security;
revoke all on clinic_reception.supplies_mode_requests from public, anon, authenticated;

-- is this service «شاملة» (for the order being executed / given supplies, an approved request counts too)?
create function clinic_reception.supplies_included(p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.supplies_included from clinic_reception.services s where s.id = p_service), false)
      or exists (select 1 from clinic_reception.supplies_mode_requests r join clinic_reception.orders o on o.id = r.order_id
                  where r.status = 'approved' and o.service_id = p_service
                    and r.order_id::text = nullif(current_setting('clinic_reception.supply_order', true), ''))
$$;
revoke all on function clinic_reception.supplies_included(uuid) from public, anon, authenticated;

create or replace function clinic_reception.item_billable(p_service uuid, p_item uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(
    (select b.billable from clinic_reception.service_billing b where b.service_id = p_service and b.item_id = p_item),
    case when clinic_reception.supplies_included(p_service)
         then (select i.patient_billable from clinic_reception.items i where i.id = p_item)
         else (select coalesce(i.sale_price, 0) > 0 from clinic_reception.items i where i.id = p_item) end,
    false)
$$;
revoke all on function clinic_reception.item_billable(uuid, uuid) from public, anon, authenticated;

-- the invoice line after execution (owner: «شاملة» names without prices; «غير شاملة» the charged items)
create function clinic_reception.supplies_invoice_note(p_order uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; inc boolean; names text; sales text; base text;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'completed' then return; end if;
  inc := coalesce((select s.supplies_included from clinic_reception.services s where s.id = o.service_id), false)
      or exists (select 1 from clinic_reception.supplies_mode_requests r where r.order_id = o.id and r.status = 'approved');
  select string_agg(distinct i.name, '، ') into names from clinic_reception.movements m join clinic_reception.items i on i.id = m.item_id
   where m.workspace_id = o.workspace_id and m.source_id = o.id and m.kind = 'included';
  select string_agg(x.name || ' × ' || trim(to_char(x.q, 'FM999990.###')) || ' = ' || trim(to_char(x.v, 'FM9999990.00')), '، ' order by x.name) into sales
    from (select i.name, sum(abs(m.quantity)) q, sum(round(abs(m.quantity) * m.sale_price, 2)) v
            from clinic_reception.movements m join clinic_reception.items i on i.id = m.item_id
           where m.workspace_id = o.workspace_id and m.source_id = o.id and m.kind = 'sale' group by i.name) x;
  base := coalesce(o.snapshot->>'name', '');
  update clinic_reception.invoices set description = left(description ||
           case when inc then ' — شاملة الأدوية والمستلزمات' || coalesce(': ' || names, '')
                when sales is not null then ' — أدوية ومستلزمات: ' || sales else '' end, 900)
   where order_id = o.id and kind = 'service' and position(' — ' in description) = 0
     and (inc or sales is not null);
end $$;
revoke all on function clinic_reception.supplies_invoice_note(uuid) from public, anon, authenticated;

-- execution knows its order
alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_supplies_mode;
alter function public.command_before_supplies_mode(uuid, text, jsonb, uuid) set schema clinic_reception;
revoke all on function clinic_reception.command_before_supplies_mode(uuid, text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; oid uuid;
begin
  if p_action is distinct from 'execute' then return clinic_reception.command_before_supplies_mode(p_workspace, p_action, p_payload, p_token); end if;
  begin oid := nullif(p_payload->>'id', '')::uuid; exception when others then oid := null; end;
  perform set_config('clinic_reception.supply_order', coalesce(oid::text, ''), true);
  begin
    r := clinic_reception.command_before_supplies_mode(p_workspace, p_action, p_payload, p_token);
  exception when others then
    perform set_config('clinic_reception.supply_order', '', true); raise;
  end;
  perform set_config('clinic_reception.supply_order', '', true);
  if oid is not null then perform clinic_reception.supplies_invoice_note(oid); end if;
  return r;
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

alter function public.clinic_reception_visit_supplies(uuid, text, jsonb) rename to visit_supplies_before_supplies_mode;
alter function public.visit_supplies_before_supplies_mode(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.visit_supplies_before_supplies_mode(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_visit_supplies(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  if p_action in ('add', 'check') then
    perform set_config('clinic_reception.supply_order', coalesce(nullif(p_payload->>'order_id', ''), ''), true);
    begin
      r := clinic_reception.visit_supplies_before_supplies_mode(p_workspace, p_action, p_payload);
    exception when others then
      perform set_config('clinic_reception.supply_order', '', true); raise;
    end;
    perform set_config('clinic_reception.supply_order', '', true);
    return r;
  end if;
  return clinic_reception.visit_supplies_before_supplies_mode(p_workspace, p_action, p_payload);
end $$;
revoke all on function public.clinic_reception_visit_supplies(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_visit_supplies(uuid, text, jsonb) to authenticated;

alter function clinic_reception.visit_missing_billable(uuid) rename to visit_missing_billable_before_supplies_mode;
create function clinic_reception.visit_missing_billable(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(e), '[]'::jsonb)
    from jsonb_array_elements(clinic_reception.visit_missing_billable_before_supplies_mode(p_visit)) e
   where not exists (select 1 from clinic_reception.supplies_mode_requests r where r.order_id::text = e->>'order_id' and r.status = 'approved')
$$;
revoke all on function clinic_reception.visit_missing_billable(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.visit_missing_billable_before_supplies_mode(uuid) from public, anon, authenticated;

-- who marks a service «شاملة»: the accounts
create function clinic_reception.supplies_mode_setter() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('accountant') or public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin')
$$;
revoke all on function clinic_reception.supplies_mode_setter() from public, anon, authenticated;

create function public.clinic_reception_supplies_mode(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare ws uuid := p_workspace; me uuid; q text; o clinic_reception.orders%rowtype; rq clinic_reception.supplies_mode_requests%rowtype;
  svc clinic_reception.services%rowtype; why text; note text; nid uuid; v jsonb;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if ws is null then
    select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
    if ws is null then raise exception 'مساحة الاستقبال الحية مش موجودة'; end if;
  end if;
  if p_action = 'services' then
    me := clinic_reception.access(ws, 'view');
    q := nullif(btrim(coalesce(p_payload->>'q', '')), '');
    select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'department', s.department, 'included', s.supplies_included,
             'supplies', jsonb_array_length(coalesce(s.bom, '[]'::jsonb))) order by s.supplies_included desc, s.name), '[]'::jsonb)
      into v from (select * from clinic_reception.services s0 where s0.workspace_id = ws and s0.active and not coalesce((to_jsonb(s0)->>'placeholder')::boolean, false)
                     and (q is null or s0.name ilike '%' || q || '%' or coalesce(s0.department, '') ilike '%' || q || '%') order by s0.supplies_included desc, s0.name limit 400) s;
    return jsonb_build_object('rows', v, 'can_set', clinic_reception.supplies_mode_setter(),
      'counts', (select jsonb_build_object('included', count(*) filter (where supplies_included), 'not_included', count(*) filter (where not supplies_included))
                   from clinic_reception.services s9 where s9.workspace_id = ws and s9.active and not coalesce((to_jsonb(s9)->>'placeholder')::boolean, false)));
  elsif p_action = 'set' then
    me := clinic_reception.access(ws, 'view');
    if not clinic_reception.supplies_mode_setter() then raise exception 'تعليم الخدمة «شاملة» للحسابات بس' using errcode = '42501'; end if;
    select * into svc from clinic_reception.services where id = nullif(p_payload->>'service_id', '')::uuid and workspace_id = ws for update;
    if not found then raise exception 'الخدمة مش موجودة'; end if;
    if (p_payload->>'included') is null then raise exception 'اختار شاملة أو غير شاملة'; end if;
    update clinic_reception.services set supplies_included = (p_payload->>'included')::boolean where id = svc.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'supplies_included_set', svc.id, jsonb_build_object('from', svc.supplies_included, 'to', (p_payload->>'included')::boolean, 'service', svc.name));
    return jsonb_build_object('ok', true, 'id', svc.id, 'included', (p_payload->>'included')::boolean);
  elsif p_action = 'order' then
    me := clinic_reception.access(ws, 'view');
    select * into o from clinic_reception.orders where id = nullif(p_payload->>'order_id', '')::uuid and workspace_id = ws;
    if not found then raise exception 'الخدمة مش موجودة على الزيارة'; end if;
    select * into rq from clinic_reception.supplies_mode_requests where order_id = o.id order by requested_at desc limit 1;
    return jsonb_build_object('order_id', o.id, 'order_status', o.status,
      'service_included', coalesce((select s.supplies_included from clinic_reception.services s where s.id = o.service_id), false),
      'request', case when rq.id is null then null else jsonb_build_object('id', rq.id, 'status', rq.status, 'reason', rq.reason, 'note', rq.decision_note, 'mine', rq.requested_by = me) end,
      'can_request', o.status = 'ordered');
  elsif p_action = 'request' then
    me := clinic_reception.access(ws, 'book');
    why := btrim(coalesce(p_payload->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب اللايحة أو السبب (٣ حروف على الأقل)'; end if;
    select * into o from clinic_reception.orders where id = nullif(p_payload->>'order_id', '')::uuid and workspace_id = ws for update;
    if not found then raise exception 'الخدمة مش موجودة على الزيارة'; end if;
    if o.status <> 'ordered' then raise exception 'الخدمة اتنفذت خلاص — «شاملة» لازم تتطلب قبل التنفيذ'; end if;
    if coalesce((select s.supplies_included from clinic_reception.services s where s.id = o.service_id), false) then raise exception 'الخدمة دي شاملة أصلاً'; end if;
    if exists (select 1 from clinic_reception.supplies_mode_requests where order_id = o.id and status in ('pending', 'approved')) then
      raise exception 'فيه طلب «شاملة» على نفس الخدمة قبل كده'; end if;
    insert into clinic_reception.supplies_mode_requests(workspace_id, order_id, service_id, reason, requested_by)
      values (ws, o.id, o.service_id, left(why, 300), me) returning id into nid;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'supplies_included_requested', o.id, jsonb_build_object('request', nid, 'reason', why, 'service', o.snapshot->>'name'));
    return jsonb_build_object('id', nid, 'status', 'pending');
  elsif p_action in ('approve', 'reject', 'cancel') then
    me := public.my_admin_id();
    if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
    select * into rq from clinic_reception.supplies_mode_requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = ws for update;
    if not found then raise exception 'الطلب مش موجود'; end if;
    if rq.status <> 'pending' then raise exception 'الطلب ده اتقرر قبل كده'; end if;
    note := nullif(btrim(coalesce(p_payload->>'note', '')), '');
    if p_action = 'cancel' then
      if rq.requested_by <> me and not clinic_finance.allowed('review') then raise exception 'اللي طلب بس اللي يقدر يسحب الطلب' using errcode = '42501'; end if;
    else
      if not clinic_finance.allowed('review') then raise exception 'القرار ده للمدير المالي أو الإدارة بس' using errcode = '42501'; end if;
      if rq.requested_by = me then raise exception 'مينفعش تعتمد طلب إنت اللي طلبته' using errcode = '42501'; end if;
      if p_action = 'reject' and coalesce(length(note), 0) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      if p_action = 'approve' and (select status from clinic_reception.orders where id = rq.order_id) <> 'ordered' then
        raise exception 'الخدمة اتنفذت خلاص قبل الموافقة — اتحاسبت «غير شاملة»؛ ارفض الطلب أو اعمل إشعار دائن'; end if;
    end if;
    update clinic_reception.supplies_mode_requests set status = case p_action when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end,
      decided_by = me, decided_at = now(), decision_note = left(note, 300) where id = rq.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'supplies_included_' || case p_action when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end, rq.order_id,
              jsonb_build_object('request', rq.id, 'note', note));
    return jsonb_build_object('id', rq.id, 'status', case p_action when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_supplies_mode(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_supplies_mode(uuid, text, jsonb) to authenticated;

-- «للمراجعة النهاردة»: pending «شاملة» requests for the finance reviewers
alter function public.clinic_review_inbox() rename to review_inbox_before_supplies_mode;
alter function public.review_inbox_before_supplies_mode() set schema clinic_reception;
revoke all on function clinic_reception.review_inbox_before_supplies_mode() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.review_inbox_before_supplies_mode(); me uuid := public.my_admin_id(); part jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or not clinic_finance.allowed('review') then return r; end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'supplies_mode', 'id', x.id, 'kind', 'supplies_mode', 'workspace_id', x.workspace_id,
        'amount', round(o.price * o.quantity * (1 - o.discount / 100), 2), 'visit_no', v.visit_no, 'patient', p.name, 'doctor', pr.name,
        'service', o.snapshot->>'name', 'reason', x.reason, 'by', coalesce(nullif(trim(ad.name), ''), ad.email), 'at', x.requested_at,
        'mine', x.requested_by = me, 'rpc', 'clinic_reception_supplies_mode') order by x.requested_at), '[]'::jsonb)
      into part
      from clinic_reception.supplies_mode_requests x
      join clinic_reception.orders o on o.id = x.order_id
      left join clinic_reception.visits v on v.id = o.visit_id
      left join clinic_reception.patients p on p.id = v.patient_id
      left join clinic_reception.providers pr on pr.id = o.provider_id
      left join public.admins ad on ad.id = x.requested_by
     where x.status = 'pending';
  exception when others then part := '[]'::jsonb; end;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

commit;
