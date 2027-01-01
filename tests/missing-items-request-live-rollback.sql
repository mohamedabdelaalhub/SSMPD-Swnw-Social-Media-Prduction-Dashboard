-- live dry-run of 20261228130000_missing_items_request: everything is undone at the end. Invented people and one invented item in a real store; no real person is signed in.
-- The rows below say only right or wrong, never a name or a live figure.
begin;
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _before on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) h, (select array_agg(x::text order by x::text) from unnest(p.proacl) x) acl
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f';

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.inventory_missing(text, jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.inventory_supply_snapshot()') is null or to_regprocedure('public.personal_home_supplies()') is null then raise exception 'طلبات المستلزمات غير مطبقة'; end if;
end $$;

alter table public.inventory_requests add column supply_missing boolean not null default false;
alter table public.inventory_requests add column supply_needed text check (supply_needed in ('today', 'week', 'normal'));

create table clinic_finance.missing_items_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.missing_items_saved_defs enable row level security;
revoke all on clinic_finance.missing_items_saved_defs from public, anon, authenticated;

-- nursing and nothing else
create function clinic_finance.supply_plain_nurse() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.admins a where a.id = public.my_admin_id() and a.role = 'nursing')
     and not exists (select 1 from public.admin_extra_roles x where x.admin_id = public.my_admin_id() and x.role <> 'nursing')
$$;
revoke all on function clinic_finance.supply_plain_nurse() from public, anon, authenticated;

do $patch$
declare r record; d text; fn regprocedure; inbox regprocedure;
begin
  select p.oid::regprocedure into strict inbox from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'clinic_finance') and p.prosrc like '%-- inbox_inventory_4 wrapper%';
  for r in select * from (values
      (1, 'public.inventory_supply_can_request(uuid)', 'a.active and l.active and l.id=p_location', 'a.active and l.active and l.id=p_location and not clinic_finance.supply_plain_nurse()'),
      (2, 'public.inventory_supply_my_access()', 'r.staff_supply and r.requester_id=public.my_admin_id()',
          'r.staff_supply and r.requester_id=public.my_admin_id() and (not clinic_finance.supply_plain_nurse() or r.status=''pending'' or (r.status=''completed'' and r.supply_received_at is null))'),
      (3, 'public.inventory_supply_process(uuid,text,text)', ' if p_action=''dispatch'' and r.status=''completed'' then return; end if;',
          ' if r.supply_missing then raise exception ''هذا طلب نواقص: يعتمده مدير المخزن ولا يُصرف من المخزن''; end if;' || chr(10) || ' if p_action=''dispatch'' and r.status=''completed'' then return; end if;'),
      (4, 'public.inventory_supply_snapshot()', 'jsonb_build_object(''me'',me,', 'jsonb_build_object(''me'',me,''can_missing'',public.has_role(''head_nursing''),'),
      (5, 'public.inventory_supply_snapshot()', 'public.inventory_supply_can_manage(r.supply_location_id) can_manage,',
          'public.inventory_supply_can_manage(r.supply_location_id) can_manage,r.supply_missing missing,r.supply_needed needed,(r.supply_missing and r.status=''pending'' and r.requester_id<>me and public.inventory_location_can(r.supply_location_id,''manager'')) can_approve,'),
      (6, 'public.inventory_supply_snapshot()', '''supply_rejected'',''supply_dispatched''', '''supply_rejected'',''supply_approved'',''supply_dispatched'''),
      (7, 'public.personal_home_supplies()', 'r.status=''pending'' and public.inventory_supply_can_manage(', 'r.status=''pending'' and not r.supply_missing and public.inventory_supply_can_manage('),
      (8, inbox::text, '''inv_supply'', ''kind'', ''supply'', ''id'', q.id,', '''inv_supply'', ''kind'', case when q.supply_missing then ''missing'' else ''supply'' end, ''needed'', q.supply_needed, ''id'', q.id,'),
      (9, inbox::text, '''amount'', case when cost or public.inventory_location_can(q.supply_location_id, ''manage'') then', '''amount'', case when not q.supply_missing and (cost or public.inventory_location_can(q.supply_location_id, ''manage'')) then'),
      (10, inbox::text, '''approve_blocked'', clinic_finance.inbox4_block(''inv_supply'', q.id)', '''approve_blocked'', case when not q.supply_missing then clinic_finance.inbox4_block(''inv_supply'', q.id) end'),
      (11, inbox::text, '''rpc'', ''inventory_supply_process'', ''action'', ''dispatch'')',
          '''rpc'', case when q.supply_missing then ''inventory_missing'' else ''inventory_supply_process'' end, ''action'', case when q.supply_missing then ''approve'' else ''dispatch'' end)'),
      (12, inbox::text, 'q.status = ''pending'' and public.inventory_supply_can_manage(q.supply_location_id)',
          'q.status = ''pending'' and case when q.supply_missing then public.inventory_location_can(q.supply_location_id, ''manager'') else public.inventory_supply_can_manage(q.supply_location_id) end')
    ) v(n, sig, a, b) order by n loop
    fn := to_regprocedure(r.sig); d := pg_get_functiondef(fn);
    if (length(d) - length(replace(d, r.a, ''))) / length(r.a) <> 1 then raise exception 'نقطة الربط رقم % غير موجودة مرة واحدة بالضبط في %', r.n, r.sig; end if;
    insert into clinic_finance.missing_items_saved_defs values (fn::text, d) on conflict do nothing;      -- the first text is the one before this file
    execute replace(d, r.a, r.b);
  end loop;
end $patch$;

-- context {} · create {token, store, needed, note?, lines: [{item, quantity}]}: the head nurse.  approve {id} · reject {id, note}: the manager of the store.
create function public.inventory_missing(p_action text, p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r public.inventory_requests%rowtype; tok uuid; loc uuid; it uuid; q numeric; ln jsonb; rid uuid; why text;
begin
  if me is null then raise exception 'يرجى تسجيل الدخول' using errcode = '42501'; end if;
  p := coalesce(p, '{}'); why := btrim(coalesce(p->>'note', ''));
  if p_action in ('context', 'create') then
    if not public.has_role('head_nursing') then raise exception 'طلب النواقص متاح لرئيس التمريض فقط' using errcode = '42501'; end if;
  elsif p_action is null or p_action not in ('approve', 'reject') then raise exception 'إجراء غير معروف'; end if;

  if p_action = 'context' then
    return jsonb_build_object('stores', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'name', concat_ws(' / ', b.name, l.name),
        'items', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'unit', x.base_unit, 'left', x.n, 'minimum', x.minimum_quantity, 'low', x.n <= x.minimum_quantity)
                    order by (x.n <= x.minimum_quantity) desc, x.name), '[]')
                  from (select i.id, i.name, i.base_unit, i.minimum_quantity, coalesce(s.n, 0) n from public.inventory_items i
                          left join (select m.item_id, sum(m.quantity_delta) n from public.inventory_movements m where m.location_id = l.id group by 1) s on s.item_id = i.id where i.active) x)) order by l.name), '[]')
      from public.inventory_locations l left join public.inventory_branches b on b.id = l.branch_id where l.active and public.inventory_supply_can_request(l.id)));
  end if;

  if p_action = 'create' then
    begin tok := nullif(p->>'token', '')::uuid; loc := nullif(p->>'store', '')::uuid; exception when others then raise exception 'يرجى اختيار المخزن'; end;
    if tok is null or loc is null then raise exception 'يرجى اختيار المخزن'; end if;
    if not public.inventory_supply_can_request(loc) then raise exception 'هذا المخزن غير متاح لطلباتك' using errcode = '42501'; end if;
    if coalesce(p->>'needed', '') not in ('today', 'week', 'normal') then raise exception 'يرجى تحديد موعد الاحتياج'; end if;
    if length(why) > 500 then raise exception 'الحد الأقصى للملاحظة 500 حرف'; end if;
    if jsonb_typeof(p->'lines') is distinct from 'array' or jsonb_array_length(p->'lines') not between 1 and 30 then raise exception 'يرجى إضافة من 1 إلى 30 صنفًا'; end if;
    perform 1 from public.admins where id = me for update;            -- as inventory_supply_create: the same request can't be made twice at the same moment
    select id into rid from public.inventory_requests x where x.requester_id = me and x.supply_token = tok;
    if found then return jsonb_build_object('id', rid); end if;
    insert into public.inventory_requests(request_type, requester_id, note, staff_supply, supply_location_id, supply_token, supply_missing, supply_needed)
      values ('issue', me, why, true, loc, tok, true, p->>'needed') returning id into rid;
    for ln in select * from jsonb_array_elements(p->'lines') loop
      begin it := nullif(ln->>'item', '')::uuid; q := nullif(ln->>'quantity', '')::numeric; exception when others then raise exception 'يرجى مراجعة الصنف والكمية'; end;
      if q is null or q::text in ('NaN', 'Infinity', '-Infinity') or q <= 0 or q > 1000000 or q <> round(q, 3) or not exists (select 1 from public.inventory_items i where i.id = it and i.active)
        then raise exception 'يرجى مراجعة الصنف والكمية'; end if;
      if exists (select 1 from public.inventory_request_lines x where x.request_id = rid and x.item_id = it) then raise exception 'الصنف مكرر. يرجى جمع الكمية في سطر واحد'; end if;
      insert into public.inventory_request_lines(request_id, item_id, quantity) values (rid, it, q);
    end loop;
    insert into public.inventory_audit_events(entity_id, kind, actor_id, detail) values (rid, 'supply_requested', me, 'طلب نواقص');
    return jsonb_build_object('id', rid);
  end if;

  begin select * into r from public.inventory_requests x where x.id = nullif(p->>'id', '')::uuid and x.staff_supply and x.supply_missing for update;
  exception when invalid_text_representation then r := null; end;
  if r.id is null or not public.inventory_location_can(r.supply_location_id, 'manager') then raise exception 'اعتماد النواقص متاح لمدير المخزن فقط' using errcode = '42501'; end if;
  if r.requester_id = me then raise exception 'لا يمكن اعتماد طلبك بنفسك' using errcode = '42501'; end if;
  if r.status = (case p_action when 'approve' then 'approved' else 'rejected' end) then return jsonb_build_object('id', r.id, 'status', r.status); end if;
  if r.status <> 'pending' then raise exception 'تم اتخاذ القرار في هذا الطلب من قبل'; end if;
  if length(why) > 500 or (p_action = 'reject' and length(why) < 2) then raise exception 'يرجى كتابة سبب الرفض'; end if;
  update public.inventory_requests x set status = case p_action when 'approve' then 'approved' else 'rejected' end, reviewer_id = me, review_note = why, reviewed_at = now() where x.id = r.id returning * into r;
  insert into public.inventory_audit_events(entity_id, kind, actor_id, detail)
    values (r.id, case p_action when 'approve' then 'supply_approved' else 'supply_rejected' end, me, case p_action when 'approve' then coalesce(nullif(why, ''), 'اعتماد طلب النواقص') else why end);
  return jsonb_build_object('id', r.id, 'status', r.status);
end $$;
revoke all on function public.inventory_missing(text, jsonb) from public, anon;
grant execute on function public.inventory_missing(text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

create temp table _w(k text primary key, a uuid default gen_random_uuid(), u uuid default gen_random_uuid(), role text, extra text) on commit drop;
insert into _w(k, role, extra) values ('head', 'head_nursing', null), ('extra', 'nursing', 'head_nursing'), ('nurse', 'nursing', null), ('desk', 'reception', null), ('deputy', 'nursing', 'reception'),
  ('accountant', 'accountant', null), ('manager', 'reception', null), ('keeper', 'reception', null), ('owner', 'super_admin', null), ('off', 'head_nursing', null);
-- the server wants an auth.users row behind every admin. The people are made with the triggers off (no contract, no notice for an invented nurse); everything after runs with them on.
set local session_replication_role = replica;
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', k || '-' || left(a::text, 8) || '@invalid.test', now(), now() from _w;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'تجربة ' || k || ' (rollback)', k || '-' || left(a::text, 8) || '@invalid.test', role, k <> 'off' from _w;
insert into public.admin_extra_roles(admin_id, role) select a, extra from _w where extra is not null;
set local session_replication_role = origin;
create function pg_temp.w(p_k text) returns uuid language sql as $$ select a from _w where k = p_k $$;
create function pg_temp.act(p_k text) returns void language plpgsql as $$
declare x uuid;
begin
  select u into x from _w where k = p_k;
  perform set_config('request.jwt.claims', case when x is null then '' else jsonb_build_object('sub', x, 'role', 'authenticated')::text end, true), set_config('request.jwt.claim.sub', coalesce(x::text, ''), true);
end $$;
create function pg_temp.call(p_k text, p_action text, p jsonb default '{}') returns jsonb language plpgsql as $$
declare v jsonb;
begin
  perform pg_temp.act(p_k);
  begin v := public.inventory_missing(p_action, p); exception when others then v := jsonb_build_object('error', sqlerrm, 'state', sqlstate); end;
  perform pg_temp.act(null); return v;
end $$;
create function pg_temp.old(p_k text, p_q text) returns text language plpgsql as $$
declare v text;
begin
  perform pg_temp.act(p_k);
  begin execute p_q into v; exception when others then v := 'error: ' || sqlerrm; end;
  perform pg_temp.act(null); return v;
end $$;

do $t$
declare loc uuid; it uuid; v jsonb; r record; e text; o text; tok uuid := gen_random_uuid(); n0 bigint; l0 bigint; sup text;
begin
  select l.id into loc from public.inventory_locations l where l.active and l.branch_id is not null order by l.id limit 1;
  if loc is null then raise exception 'no store'; end if;
  insert into public.inventory_items(name, category, base_unit, minimum_quantity, created_by) values ('نواقص تجربة rollback', 'عام', 'علبة', 5, pg_temp.w('owner')) returning id into it;
  insert into public.inventory_supply_access(admin_id, location_id, granted_by) select a, loc, pg_temp.w('owner') from _w where k not in ('manager', 'keeper', 'owner');
  insert into public.inventory_location_staff(location_id, admin_id, responsibility) values (loc, pg_temp.w('manager'), 'manager'), (loc, pg_temp.w('keeper'), 'storekeeper');

  insert into _r select 1, pg_temp.old(k, 'select public.inventory_supply_my_access()::text') = case when k in ('nurse', 'off') then 'false' else 'true' end, '«طلب مستلزمات» button: ' || k from _w where k not in ('manager', 'keeper', 'owner');
  insert into _r select 2, (pg_temp.call(k, 'context')->>'state' is not distinct from case when k in ('head', 'extra') then null else '42501' end), 'asks for what is missing: ' || k from _w;
  select count(*) into n0 from public.inventory_movements; select count(*) into l0 from clinic_finance.entries;
  v := pg_temp.call('head', 'create', jsonb_build_object('token', tok, 'store', loc, 'needed', 'week', 'lines', jsonb_build_array(jsonb_build_object('item', it, 'quantity', 20)))); e := v->>'id';
  if e is null then raise exception 'create: %', v->>'error'; end if;
  insert into _r values (3, pg_temp.call('head', 'create', jsonb_build_object('token', tok, 'store', loc, 'needed', 'week', 'lines', jsonb_build_array(jsonb_build_object('item', it, 'quantity', 20))))->>'id' = e, 'the same token twice: one request');
  insert into _r select 4, pg_temp.call(k, 'approve', jsonb_build_object('id', e))->>'state' = '42501', 'does not approve: ' || k from _w where k in ('head', 'extra', 'nurse', 'desk', 'accountant', 'keeper', 'off');
  insert into _r values (5, pg_temp.old('keeper', format('select public.inventory_supply_process(%L, ''dispatch'')::text', e)) like 'error: هذا طلب نواقص%', 'it can not be dispatched from the stock');
  sup := pg_temp.old('manager', 'select public.clinic_review_inbox()::text');
  insert into _r select 6, (select count(*) from jsonb_array_elements(sup::jsonb->'requests') z where z->>'id' = e and z->>'kind' = 'missing' and z->>'action' = 'approve' and z->>'amount' is null and z->>'approve_blocked' is null) = 1, 'it reaches the store manager in «للمراجعة النهاردة», with no amount';
  sup := pg_temp.old('keeper', 'select public.clinic_review_inbox()::text');
  insert into _r select 7, not exists (select 1 from jsonb_array_elements(coalesce(sup::jsonb->'requests', '[]')) z where z->>'id' = e), 'and not the storekeeper';
  insert into _r values (8, pg_temp.call('manager', 'approve', jsonb_build_object('id', e))->>'status' = 'approved' and pg_temp.call('manager', 'approve', jsonb_build_object('id', e))->>'status' = 'approved' and pg_temp.call('manager', 'reject', jsonb_build_object('id', e, 'note', 'سبب')) ? 'error', 'approved once, and the decision stays');
  insert into _r select 9, (select count(*) from public.inventory_movements) = n0 and (select count(*) from clinic_finance.entries) = l0, 'no movement and no ledger entry';
  o := pg_temp.old('desk', format('select public.inventory_supply_create(%L, %L::jsonb, ''طلب عادي'', gen_random_uuid())::text', loc, jsonb_build_array(jsonb_build_object('item_id', it, 'quantity', 1))));
  insert into _r values (10, o not like 'error%' and pg_temp.old('keeper', format('select public.inventory_supply_process(%L, ''reject'', ''سبب'')::text', o)) is not distinct from '', '«طلب مستلزمات» of everyone else works as before');
  insert into _r values (11, pg_temp.old('nurse', format('select public.inventory_supply_create(%L, %L::jsonb, ''طلب عادي'', gen_random_uuid())::text', loc, jsonb_build_array(jsonb_build_object('item_id', it, 'quantity', 1)))) like 'error: غير مسموح%', 'a plain nurse is refused by the server too');
  delete from public.inventory_audit_events where entity_id = e::uuid; delete from public.inventory_request_lines where request_id = e::uuid; delete from public.inventory_requests where id = e::uuid;
exception when others then insert into _r values (99, false, 'stopped: ' || sqlerrm);
end $t$;
insert into _r select 12, not has_function_privilege('anon', 'public.inventory_missing(text, jsonb)', 'execute') and not has_function_privilege('authenticated', 'clinic_finance.supply_plain_nurse()', 'execute')
  and not has_table_privilege('authenticated', 'clinic_finance.missing_items_saved_defs', 'select'), 'signed-in people only; the helper and the saved texts are closed';

-- >>> rollback >>>
do $$ declare r record; begin
  if to_regclass('clinic_finance.missing_items_saved_defs') is null then raise exception 'غير مطبق'; end if;
  if exists (select 1 from public.inventory_requests where supply_missing) then raise exception 'توجد طلبات نواقص مسجلة'; end if;
  for r in select def from clinic_finance.missing_items_saved_defs loop execute r.def; end loop;
end $$;
drop function public.inventory_missing(text, jsonb);
drop function clinic_finance.supply_plain_nurse();
drop table clinic_finance.missing_items_saved_defs;
alter table public.inventory_requests drop column supply_missing, drop column supply_needed;
-- <<< rollback <<<
insert into _r select 13, not exists (
    (select sig, h, acl from _before except select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f')
    union all
    (select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), (select array_agg(x::text order by x::text) from unnest(p.proacl) x) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('clinic_reception', 'clinic_finance', 'public') and p.prokind = 'f' except select sig, h, acl from _before)),
  'the rollback restores every function and grant exactly';
select n, case when ok then 'PASS' else 'FAIL' end result, what from _r order by n;
rollback;
