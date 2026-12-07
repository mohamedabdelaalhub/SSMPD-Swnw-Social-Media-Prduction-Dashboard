-- Rollback of 20261206670000_supplies_included_by_list_text.sql: the four functions go back to their 20261206650000 text (manual flag +
-- approved request only), the text helpers go.
begin;
create or replace function clinic_reception.supplies_included(p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.supplies_included from clinic_reception.services s where s.id = p_service), false)
      or exists (select 1 from clinic_reception.supplies_mode_requests r join clinic_reception.orders o on o.id = r.order_id
                  where r.status = 'approved' and o.service_id = p_service
                    and r.order_id::text = nullif(current_setting('clinic_reception.supply_order', true), ''))
$$;
create or replace function clinic_reception.supplies_invoice_note(p_order uuid) returns void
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
create or replace function clinic_reception.visit_missing_billable(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(e), '[]'::jsonb)
    from jsonb_array_elements(clinic_reception.visit_missing_billable_before_supplies_mode(p_visit)) e
   where not exists (select 1 from clinic_reception.supplies_mode_requests r where r.order_id::text = e->>'order_id' and r.status = 'approved')
$$;
create or replace function public.clinic_reception_supplies_mode(p_workspace uuid, p_action text, p_payload jsonb default '{}')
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
drop function if exists clinic_reception.order_supplies_included(uuid);
drop function if exists clinic_reception.order_text_included(uuid);
drop function if exists clinic_reception.order_price_texts(uuid);
drop function if exists clinic_reception.service_text_included(uuid);
drop function if exists clinic_reception.service_sono_name(uuid);
drop function if exists clinic_reception.text_supplies_included(text);
commit;
