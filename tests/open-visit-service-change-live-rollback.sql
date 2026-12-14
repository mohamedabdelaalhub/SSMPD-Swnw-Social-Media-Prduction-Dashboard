-- Live dry-run of 20261214200000_open_visit_service_change — ONE transaction ending in ROLLBACK (nothing kept, nothing sent, nothing posted).
-- Fixture inside the transaction only: a THROWAWAY patient + an OPEN visit (today) with ONE WAITING service (a real live doctor / service,
-- catalog read only), a second live doctor of the same department, and another live service of that department. Calls run as a plain
-- reception member (docs/LIVE-TESTS.md snippet, own JWT, needs the 'execute' right). order_add needs an open cash shift for desk roles
-- (existing shift guard): the dry-run sets the transaction-local flag clinic_reception.performer_exec (the one the performer screen uses)
-- so no real shift is opened or touched. Waiting services carry no invoice / journal, so nothing is posted. Output: one table + «999».
begin;
set local statement_timeout = '120s';
create temp table ov_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ov_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.ov_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.ov_cmd(ws uuid, a text, p jsonb, t uuid default gen_random_uuid()) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_command(ws, a, p, t);
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
do $pre$
declare ws uuid; ra uuid; ru uuid; p1 uuid; p2 uuid; px uuid; dept text; s1 uuid; s2 uuid; sx uuid; pt uuid; ap uuid; vi uuid; od uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id and 'execute' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  -- a department with two active doctors and two active services both doctors serve
  select p.department, p.id into dept, p1 from clinic_reception.providers p
   where p.workspace_id = ws and p.active
     and exists (select 1 from clinic_reception.providers q where q.workspace_id = ws and q.active and q.department = p.department and q.id <> p.id
                   and clinic_reception.provider_serves_code(q.id, p.department, (select s.code from clinic_reception.services s where s.workspace_id = ws and s.active and s.department = p.department order by s.name limit 1), clinic_reception.today()))
     and (select count(*) from clinic_reception.services s where s.workspace_id = ws and s.active and s.department = p.department
            and clinic_reception.provider_serves_code(p.id, p.department, s.code, clinic_reception.today())) >= 2
   order by p.name limit 1;
  select s.id into s1 from clinic_reception.services s where s.workspace_id = ws and s.active and s.department = dept
     and clinic_reception.provider_serves_code(p1, dept, s.code, clinic_reception.today()) order by s.name limit 1;
  select s.id into s2 from clinic_reception.services s where s.workspace_id = ws and s.active and s.department = dept and s.id <> s1
     and clinic_reception.provider_serves_code(p1, dept, s.code, clinic_reception.today()) order by s.name limit 1;
  select q.id into p2 from clinic_reception.providers q where q.workspace_id = ws and q.active and q.department = dept and q.id <> p1
     and clinic_reception.provider_serves_code(q.id, dept, (select code from clinic_reception.services where id = s1), clinic_reception.today()) order by q.name limit 1;
  select q.id into px from clinic_reception.providers q where q.workspace_id = ws and q.active
     and not clinic_reception.provider_serves_code(q.id, dept, (select code from clinic_reception.services where id = s1), clinic_reception.today()) order by q.name limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, p1, s1, now() - interval '20 minutes', now() + interval '10 minutes', 'arrived', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
      values (ws, ap, pt, 'open', ra, now() - interval '15 minutes') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      select ws, vi, s.id, p1, s.price, to_jsonb(s), 'ordered', ra from clinic_reception.services s where s.id = s1 returning id into od;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into ov_res(chk, ok, detail) values ('00 fixture (throwaway patient / open visit / one waiting service; 2 doctors + 2 services of one department; a reception member)',
    err is null and od is not null and ru is not null and p2 is not null and s2 is not null,
    coalesce(err, 'rx ' || left(coalesce(ru::text, '-'), 8) || ' dept ' || coalesce(dept, '-') || ' other-dept doctor ' || case when px is null then 'none' else 'yes' end));
  if od is null or ru is null or p2 is null or s2 is null then return; end if;
  insert into ov_ctx values ('ws', ws), ('ru', ru), ('ra', ra), ('od', od), ('vi', vi), ('p1', p1), ('p2', p2), ('s1', s1), ('s2', s2);
  if px is not null then insert into ov_ctx values ('px', px); end if;
  insert into ov_res(chk, ok, detail) values ('01 before: no order_swap action',
    to_regprocedure('clinic_reception.command_before_open_visit_change(uuid,text,jsonb,uuid)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null then raise exception 'clinic_reception_command غير موجودة'; end if;
  if to_regprocedure('clinic_reception.command_before_open_visit_change(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.provider_serves_code(uuid,text,text,date)') is null then raise exception 'provider_serves_code غير موجودة'; end if;
  if to_regprocedure('clinic_reception.scope_refusal(uuid,text,text,text)') is null then raise exception 'scope_refusal غير موجودة'; end if;
end $$;

do $$ begin
  alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_open_visit_change;
  alter function public.command_before_open_visit_change(uuid, text, jsonb, uuid) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.command_before_open_visit_change(uuid, text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- open_visit_service_change wrapper
declare me uuid; o clinic_reception.orders%rowtype; vs clinic_reception.visits%rowtype; s clinic_reception.services%rowtype;
  prev clinic_reception.commands%rowtype; prov uuid; c jsonb; a jsonb; outcome jsonb; hit boolean;
begin
  if p_action is distinct from 'order_swap' and p_action is distinct from 'order_provider' then
    return clinic_reception.command_before_open_visit_change(p_workspace, p_action, p_payload, p_token);
  end if;
  if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' then raise exception 'طلب غير صالح'; end if;
  me := clinic_reception.access(p_workspace, 'execute');
  select * into prev from clinic_reception.commands where workspace_id = p_workspace and actor_id = me and token = p_token;
  if found then
    if prev.action <> p_action or prev.payload is distinct from p_payload then raise exception 'مفتاح إعادة المحاولة مرتبط بطلب آخر'; end if;
    return prev.response;
  end if;
  begin
    select * into o from clinic_reception.orders where workspace_id = p_workspace and id = nullif(p_payload->>'order_id', '')::uuid for update;
  exception when invalid_text_representation then o := null; end;
  if o.id is null then raise exception 'الخدمة مش موجودة على الزيارة'; end if;
  select * into vs from clinic_reception.visits where id = o.visit_id;
  if vs.status is distinct from 'open' then raise exception 'الزيارة خلصت — التعديل بعد «إنهاء» بيعدّي على الموافقات'; end if;
  if o.status <> 'ordered' then raise exception 'الخدمة دي اتنفذت — التغيير هنا للخدمات اللي لسه ما اتنفذتش'; end if;
  -- a «خصم استثنائي / تنازل الطبيب» on this line (#1443, when present) stays tied to the old service / doctor: cancel it first
  if to_regclass('clinic_reception.line_reliefs') is not null then
    execute 'select exists (select 1 from clinic_reception.line_reliefs where order_id = $1 and status in (''pending'', ''approved''))' into hit using o.id;
    if hit then raise exception 'على الخدمة دي خصم استثنائي أو تنازل طبيب — ألغيه الأول وبعدين غيّر'; end if;
  end if;

  if p_action = 'order_provider' then
    begin prov := nullif(p_payload->>'provider_id', '')::uuid; exception when invalid_text_representation then prov := null; end;
    if prov is null then raise exception 'اختار الدكتور'; end if;
    if prov = o.provider_id then raise exception 'ده نفس الدكتور'; end if;
    if not exists (select 1 from clinic_reception.providers p where p.id = prov and p.workspace_id = p_workspace and p.active
                     and clinic_reception.provider_serves_code(p.id, o.snapshot->>'department', o.snapshot->>'code', clinic_reception.today())) then
      raise exception '%', clinic_reception.scope_refusal(prov, o.snapshot->>'department', o.snapshot->>'code', 'الدكتور ده مش بيعمل الخدمة دي');
    end if;
    update clinic_reception.orders set provider_id = prov where id = o.id;
    -- the doctor's permanent waiver terms are evaluated on order insert (#1447, when present): evaluate them for the new doctor too
    if to_regprocedure('clinic_reception.line_relief_term_apply(uuid)') is not null then
      execute 'select clinic_reception.line_relief_term_apply($1)' using o.id;
    end if;
    outcome := jsonb_build_object('id', o.id, 'order_id', o.id, 'from_provider', o.provider_id, 'provider_id', prov);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'order_provider', o.id, jsonb_build_object('visit_id', o.visit_id, 'from', o.provider_id, 'to', prov, 'service', o.snapshot->>'name'));
  else
    select * into s from clinic_reception.services where workspace_id = p_workspace and id = nullif(p_payload->>'service_id', '')::uuid and active;
    if s.id is null then raise exception 'اختار الخدمة الجديدة'; end if;
    -- the two EXISTING actions, through the full command chain (shift guard, duplicate confirm, doctor scope, insert triggers)
    c := public.clinic_reception_command(p_workspace, 'order_cancel',
           jsonb_build_object('id', o.id, 'reason', 'تغيير الخدمة إلى «' || s.name || '»'), md5(p_token::text || ':swap-cancel')::uuid);
    a := public.clinic_reception_command(p_workspace, 'order_add',
           jsonb_strip_nulls(jsonb_build_object('visit_id', o.visit_id, 'service_id', s.id,
             'provider_id', coalesce(nullif(p_payload->>'provider_id', ''), o.provider_id::text),
             'quantity', coalesce(nullif(p_payload->>'quantity', ''), o.quantity::text),
             'confirm_duplicate', case when (p_payload->>'confirm_duplicate') = 'true' then true end)),
           md5(p_token::text || ':swap-add')::uuid);
    outcome := jsonb_build_object('id', a->>'id', 'order_id', a->>'id', 'cancelled_order_id', o.id, 'service', s.name);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'order_swap', o.id, jsonb_build_object('visit_id', o.visit_id, 'from_service', o.snapshot->>'name', 'to_service', s.name,
              'new_order_id', a->>'id', 'from_provider', o.provider_id, 'to_provider', coalesce(nullif(p_payload->>'provider_id', ''), o.provider_id::text)));
  end if;
  insert into clinic_reception.commands values (p_workspace, me, p_token, p_action, p_payload, outcome);
  return outcome;
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; ra uuid; od uuid; vi uuid; p1 uuid; p2 uuid; px uuid; s1 uuid; s2 uuid; r jsonb; t uuid := gen_random_uuid(); nw uuid;
begin
  select v into ws from ov_ctx where k = 'ws'; select v into ru from ov_ctx where k = 'ru'; select v into ra from ov_ctx where k = 'ra';
  select v into od from ov_ctx where k = 'od'; select v into vi from ov_ctx where k = 'vi'; select v into p1 from ov_ctx where k = 'p1';
  select v into p2 from ov_ctx where k = 'p2'; select v into px from ov_ctx where k = 'px'; select v into s1 from ov_ctx where k = 's1'; select v into s2 from ov_ctx where k = 's2';
  if od is null then return; end if;
  perform set_config('clinic_reception.performer_exec', ws::text, true);   -- test only: no real shift needed for order_add (see header)
  perform pg_temp.ov_as(ru);
  r := pg_temp.ov_cmd(ws, 'order_provider', jsonb_build_object('order_id', od, 'provider_id', p2));
  insert into ov_res(chk, ok, detail) values ('02 «دكتور تاني»: the waiting service moves to the second doctor in place',
    (r->>'provider_id')::uuid = p2 and (select provider_id = p2 and status = 'ordered' from clinic_reception.orders where id = od), coalesce(r->>'error', 'moved'));
  if px is not null then
    r := pg_temp.ov_cmd(ws, 'order_provider', jsonb_build_object('order_id', od, 'provider_id', px));
    insert into ov_res(chk, ok, detail) values ('03 a doctor who does not serve the service is refused', r ? 'error', coalesce(r->>'error', 'accepted?!'));
  else
    insert into ov_res(chk, ok, detail) values ('03 a doctor who does not serve the service is refused', true, 'n/a: every live doctor serves it');
  end if;
  r := pg_temp.ov_cmd(ws, 'order_swap', jsonb_build_object('order_id', od, 'service_id', s2, 'provider_id', p1), t);
  nw := nullif(r->>'order_id', '')::uuid;
  insert into ov_res(chk, ok, detail) values ('04 «غيّر الخدمة»: old cancelled + new waiting service on the same visit, one tap',
    nw is not null and (select status from clinic_reception.orders where id = od) = 'cancelled'
    and (select service_id = s2 and provider_id = p1 and status = 'ordered' and visit_id = vi from clinic_reception.orders where id = nw), coalesce(r->>'error', 'swapped'));
  r := pg_temp.ov_cmd(ws, 'order_swap', jsonb_build_object('order_id', od, 'service_id', s2, 'provider_id', p1), t);
  insert into ov_res(chk, ok, detail) values ('05 same token replays (no second order)',
    nullif(r->>'order_id', '')::uuid = nw and (select count(*) from clinic_reception.orders where visit_id = vi and status = 'ordered') = 1, coalesce(r->>'error', 'replayed'));
  update clinic_reception.orders set status = 'completed' where id = nw;
  r := pg_temp.ov_cmd(ws, 'order_provider', jsonb_build_object('order_id', nw, 'provider_id', p2));
  insert into ov_res(chk, ok, detail) values ('06 an executed service is refused (after-finish approvals)', coalesce(r->>'error', '') like '%اتنفذت%', coalesce(r->>'error', 'accepted?!'));
  insert into ov_res(chk, ok, detail) values ('07 nothing posted for the visit (no invoice, no journal)',
    not exists (select 1 from clinic_reception.invoices where visit_id = vi), 'no invoice');
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into ov_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 8, count(*) filter (where ok) || '/' || count(*) from ov_res;
select n, chk, ok, detail from ov_res order by n;
rollback;
