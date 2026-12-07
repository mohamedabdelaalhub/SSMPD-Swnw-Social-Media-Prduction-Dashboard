-- Live dry-run (rolled back) of 20261206670000_supplies_included_by_list_text.sql: the migration body verbatim, then on the LIVE workspace:
--   0. INFO: how many reception services are «شاملة» by their Sono text, and how many entity-list names say «شاملة»;
--   1. the text rule on real names (a Sono «شامل المستلزمات» service → true; «غير شامل» never true);
--   2. a PLAIN reception account lists the services: the Sono-text service comes back by_text = true with no manual flag;
--   3. a real order (if any): its state (text_included / can_request) agrees with the rule.
-- Nothing stays: ROLLBACK at the end.
begin;
set local lock_timeout = '5s';

do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'services' and column_name = 'supplies_included') then
    raise exception 'طبّق 20261206650000 (شاملة / غير شاملة) الأول'; end if;
  if to_regprocedure('clinic_reception.text_supplies_included(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function clinic_reception.text_supplies_included(p text) returns boolean language sql immutable as $$
  select x ~ 'شامل' and x ~ '(مستلزم|ادوي|دواء)' and x !~ 'غير\s*شامل'
    from (select regexp_replace(translate(coalesce(p, ''), 'أإآةى', 'اااهي'), '[ً-ْـ]', '', 'g') x) t
$$;

-- the Sono name of a reception service (قايمة سونو)
create function clinic_reception.service_sono_name(p_service uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select ps.name from clinic_reception.services s join public.pricing_services ps on ps.id = nullif(to_jsonb(s)->>'pricing_service_id', '')::uuid
                    where s.id = p_service),
                  (select s.name from clinic_reception.services s where s.id = p_service))
$$;
create function clinic_reception.service_text_included(p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.text_supplies_included(clinic_reception.service_sono_name(p_service))
$$;

-- the texts of the list the order is priced with
create function clinic_reception.order_price_texts(p_order uuid) returns text[]
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; q record; en jsonb; out text[] := '{}'; ps uuid; al text[];
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return out; end if;
  select x.contract_id, x.snapshot, x.quoted_at into q from clinic_reception.order_quotes x where x.order_id = o.id;
  if q.contract_id is not null then
    begin
      en := clinic_reception.entity_service_name(q.contract_id, o.service_id, (coalesce(q.quoted_at, now()) at time zone 'Africa/Cairo')::date);
    exception when others then en := null; end;
    if nullif(q.snapshot->>'entity_service_name', '') is not null then out := out || (q.snapshot->>'entity_service_name'); end if;
    if nullif(en->>'name', '') is not null then out := out || (en->>'name'); end if;
    if en->>'list_id' is not null and to_regclass('clinic_prices.aliases') is not null then
      ps := nullif((select to_jsonb(s)->>'pricing_service_id' from clinic_reception.services s where s.id = o.service_id), '')::uuid;
      execute 'select coalesce(array_agg(a.external_name), ''{}'') from clinic_prices.aliases a where a.service_id = $1 and a.list_id = $2'
        into al using ps, (en->>'list_id')::uuid;
      out := out || coalesce(al, '{}');
    end if;
    if cardinality(out) > 0 then return out; end if;   -- the entity has its own name(s): that list decides
  end if;
  return array[clinic_reception.service_sono_name(o.service_id)];   -- cash, or the entity uses the Sono name
end $$;
create function clinic_reception.order_text_included(p_order uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from unnest(clinic_reception.order_price_texts(p_order)) t where clinic_reception.text_supplies_included(t))
$$;
-- one order: the text of its list OR the manual flag OR its approved request
create function clinic_reception.order_supplies_included(p_order uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.supplies_included from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id where o.id = p_order), false)
      or exists (select 1 from clinic_reception.supplies_mode_requests r where r.order_id = p_order and r.status = 'approved')
      or clinic_reception.order_text_included(p_order)
$$;
revoke all on function clinic_reception.text_supplies_included(text), clinic_reception.service_sono_name(uuid), clinic_reception.service_text_included(uuid),
  clinic_reception.order_price_texts(uuid), clinic_reception.order_text_included(uuid), clinic_reception.order_supplies_included(uuid) from public, anon, authenticated;

create or replace function clinic_reception.supplies_included(p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select case
    when exists (select 1 from clinic_reception.orders o where o.id::text = nullif(current_setting('clinic_reception.supply_order', true), '') and o.service_id = p_service)
      then clinic_reception.order_supplies_included(nullif(current_setting('clinic_reception.supply_order', true), '')::uuid)
    else coalesce((select s.supplies_included from clinic_reception.services s where s.id = p_service), false) or clinic_reception.service_text_included(p_service)
  end
$$;

create or replace function clinic_reception.supplies_invoice_note(p_order uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; inc boolean; names text; sales text; base text;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'completed' then return; end if;
  inc := clinic_reception.order_supplies_included(o.id);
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
   where not clinic_reception.order_supplies_included(nullif(e->>'order_id', '')::uuid)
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
             'by_text', clinic_reception.service_text_included(s.id), 'sono_name', clinic_reception.service_sono_name(s.id),
             'supplies', jsonb_array_length(coalesce(s.bom, '[]'::jsonb))) order by s.supplies_included desc, s.name), '[]'::jsonb)
      into v from (select * from clinic_reception.services s0 where s0.workspace_id = ws and s0.active and not coalesce((to_jsonb(s0)->>'placeholder')::boolean, false)
                     and (q is null or s0.name ilike '%' || q || '%' or coalesce(s0.department, '') ilike '%' || q || '%') order by s0.supplies_included desc, s0.name limit 400) s;
    return jsonb_build_object('rows', v, 'can_set', clinic_reception.supplies_mode_setter(),
      'counts', (select jsonb_build_object('included', count(*) filter (where s9.supplies_included or clinic_reception.service_text_included(s9.id)),
                                           'not_included', count(*) filter (where not (s9.supplies_included or clinic_reception.service_text_included(s9.id))))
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
    return jsonb_build_object('order_id', o.id, 'order_status', o.status, 'text_included', clinic_reception.order_text_included(o.id),
      'price_text', (select string_agg(x, ' / ') from unnest(clinic_reception.order_price_texts(o.id)) x),
      'service_included', coalesce((select s.supplies_included from clinic_reception.services s where s.id = o.service_id), false),
      'request', case when rq.id is null then null else jsonb_build_object('id', rq.id, 'status', rq.status, 'reason', rq.reason, 'note', rq.decision_note, 'mine', rq.requested_by = me) end,
      'can_request', o.status = 'ordered' and not clinic_reception.order_text_included(o.id));
  elsif p_action = 'request' then
    me := clinic_reception.access(ws, 'book');
    why := btrim(coalesce(p_payload->>'reason', ''));
    if length(why) < 3 then raise exception 'اكتب اللايحة أو السبب (٣ حروف على الأقل)'; end if;
    select * into o from clinic_reception.orders where id = nullif(p_payload->>'order_id', '')::uuid and workspace_id = ws for update;
    if not found then raise exception 'الخدمة مش موجودة على الزيارة'; end if;
    if o.status <> 'ordered' then raise exception 'الخدمة اتنفذت خلاص — «شاملة» لازم تتطلب قبل التنفيذ'; end if;
    if coalesce((select s.supplies_included from clinic_reception.services s where s.id = o.service_id), false) then raise exception 'الخدمة دي شاملة أصلاً'; end if;
    if clinic_reception.order_text_included(o.id) then raise exception 'الخدمة دي شاملة من نص قايمة الأسعار أصلاً'; end if;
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

create temp table slt(step text, ok boolean, detail text) on commit drop;
grant all on slt to authenticated, service_role;
do $$
declare ws uuid; rec_admin uuid; rec_uid uuid; n_sono int; n_total int; n_ent int; sv record; l jsonb; od uuid; st jsonb; bad int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select count(*) filter (where clinic_reception.service_text_included(s.id)), count(*) into n_sono, n_total
    from clinic_reception.services s where s.workspace_id = ws and s.active;
  select count(*) into n_ent from clinic_prices.items i where clinic_reception.text_supplies_included(i.external_name);
  insert into slt values ('0 INFO', true, n_sono || ' of ' || n_total || ' active reception services شاملة by the Sono text · ' || n_ent || ' entity-list lines say شاملة');
  -- 1) the rule on real names
  select count(*) into bad from public.pricing_services ps where clinic_reception.text_supplies_included(ps.name)
     and translate(ps.name, 'أإآةى', 'اااهي') ~ 'غير\s*شامل';
  select s.id, s.name, clinic_reception.service_sono_name(s.id) sono into sv from clinic_reception.services s
   where s.workspace_id = ws and s.active and clinic_reception.service_text_included(s.id) and not s.supplies_included order by s.name limit 1;
  insert into slt values ('1 text rule on real names', bad = 0 and (sv.id is null or clinic_reception.text_supplies_included(sv.sono)),
    coalesce(sv.sono, 'no Sono-شاملة reception service') || ' · «غير شامل» matched: ' || bad);
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select o.id into od from clinic_reception.orders o where o.workspace_id = ws order by o.created_at desc limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  if sv.id is not null then l := public.clinic_reception_supplies_mode(ws, 'services', jsonb_build_object('q', sv.name)); end if;
  if od is not null then st := public.clinic_reception_supplies_mode(ws, 'order', jsonb_build_object('order_id', od)); end if;
  execute 'reset role';
  insert into slt values ('2 reception list shows by_text', sv.id is null
    or exists (select 1 from jsonb_array_elements(l->'rows') e where e->>'id' = sv.id::text and (e->>'by_text')::boolean and not (e->>'included')::boolean),
    coalesce(sv.name, 'skipped — no Sono-شاملة service'));
  insert into slt values ('3 order state follows the rule', od is null
    or ((st->>'text_included')::boolean = clinic_reception.order_text_included(od)
        and (not (st->>'text_included')::boolean or not (st->>'can_request')::boolean)),
    coalesce(st::text, 'skipped — no order'));
end $$;
select step, ok, detail from slt order by step;
do $$ begin if exists (select 1 from slt where not ok) then raise exception 'supplies_included_by_list_text live check failed'; end if; end $$;
rollback;
