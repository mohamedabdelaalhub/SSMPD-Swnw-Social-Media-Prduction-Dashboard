-- Live dry-run of 20261214130000_ops_approval_step — ONE transaction ending in ROLLBACK (nothing kept, nothing sent).
-- Fixture inside the transaction only: the right is granted to a real reception member, and ONE throwaway «تعديل الزيارة» request
-- (no subject, amount 0) is filed by another plain reception member (docs/LIVE-TESTS.md snippet). No real request, patient, booking or
-- shift is touched. Calls run with each person's own JWT (super admin / approver / filer); the finance step is called as the database
-- owner with the reviewer id, like the RPC does. Output: one table + «999 all checks». Ids / statuses only.
begin;
set local statement_timeout = '120s';
create temp table oa_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table oa_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.oa_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.oa_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_ops_approval(ws, a, p);
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.oa_review(ws uuid, id uuid, me uuid) returns text language plpgsql as $f$
begin perform clinic_reception.review_operation(ws, jsonb_build_object('id', id, 'approve', false, 'note', 'تجربة'), me); return 'ran';
exception when others then return 'ERR ' || left(sqlerrm, 160); end $f$;
do $pre$
declare ws uuid; fa uuid; fu uuid; pa uuid; pu uuid; su uuid; sa uuid; fm uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  -- two plain reception members (docs/LIVE-TESTS.md): the filer and the approver
  select xr_a.id, xr_a.user_id into fa, fu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  select xr_a.id, xr_a.user_id into pa, pu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.id <> fa
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id)
   order by xr_a.created_at limit 1;
  select a.id, a.user_id into sa, su from public.admins a where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at limit 1;
  select a.id into fm from public.admins a where a.active and a.role in ('financial_manager', 'general_manager') order by a.role desc, a.created_at limit 1;
  insert into oa_res(chk, ok, detail) values ('00 fixture (filer + approver reception members, super admin, finance reviewer)', ws is not null and fa is not null and pa is not null and su is not null and fm is not null,
    'filer ' || left(coalesce(fa::text, '-'), 8) || ' approver ' || left(coalesce(pa::text, '-'), 8) || ' su ' || left(coalesce(su::text, '-'), 8) || ' fm ' || left(coalesce(fm::text, '-'), 8));
  if pa is null or fa is null or su is null or fm is null then return; end if;
  insert into oa_ctx values ('ws', ws), ('fa', fa), ('fu', fu), ('pa', pa), ('pu', pu), ('su', su), ('fm', fm);
  insert into oa_res(chk, ok, detail) values ('01 before: no ops approval yet', to_regprocedure('public.clinic_reception_ops_approval(uuid,text,jsonb)') is null, 'absent');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null then raise exception 'review_operation غير موجودة'; end if;
  if to_regprocedure('clinic_reception.review_operation_before_ops(uuid,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.ops_approvers(
  workspace_id uuid not null references clinic_reception.workspaces(id),
  admin_id uuid not null references public.admins(id),
  granted_by uuid not null references public.admins(id), granted_at timestamptz not null default now(),
  primary key (workspace_id, admin_id));
alter table clinic_reception.ops_approvers enable row level security;
revoke all on clinic_reception.ops_approvers from public, anon, authenticated;

alter table clinic_reception.requests
  add column ops_status text check (ops_status in ('pending', 'approved', 'rejected')),
  add column ops_by uuid references public.admins(id), add column ops_at timestamptz, add column ops_note text;

create function clinic_reception.ops_needed(p_kind text, p_payload jsonb) returns boolean language sql immutable set search_path = pg_catalog as $$
  select p_kind = 'visit_edit' or (p_kind = 'service_void' and coalesce((p_payload->>'visit_void')::boolean, false)) $$;

create function clinic_reception.ops_on_request() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'pending' and new.ops_status is null and clinic_reception.ops_needed(new.kind, new.payload)
     and exists (select 1 from clinic_reception.ops_approvers where workspace_id = new.workspace_id) then
    new.ops_status := 'pending';
  end if;
  return new;
end $$;
create trigger trg_ops_on_request before insert on clinic_reception.requests for each row execute function clinic_reception.ops_on_request();

create function clinic_reception.ops_approver(p_workspace uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and exists (select 1 from clinic_reception.ops_approvers where workspace_id = p_workspace and admin_id = public.my_admin_id()) $$;
revoke all on function clinic_reception.ops_needed(text, jsonb), clinic_reception.ops_on_request(), clinic_reception.ops_approver(uuid) from public, anon, authenticated;

-- the financial review waits for ops, and is never done by the person who decided it as ops
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_ops;
revoke all on function clinic_reception.review_operation_before_ops(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_reception.requests%rowtype;
begin
  select * into q from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
  if found and q.ops_status = 'pending' then raise exception 'الطلب ده مستني «اعتماد التشغيل» الأول' using errcode = '42501'; end if;
  if found and q.ops_status = 'approved' and q.ops_by = p_me then
    raise exception 'إنت اعتمدت الطلب ده في التشغيل — المراجعة المالية لحد تاني' using errcode = '42501'; end if;
  return clinic_reception.review_operation_before_ops(p_workspace, p_payload, p_me);
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

-- the finance inbox keeps showing these requests (nothing hidden) and tags the ones still waiting for ops
alter function public.clinic_review_inbox() rename to review_inbox_before_ops;
alter function public.review_inbox_before_ops() set schema clinic_reception;
revoke all on function clinic_reception.review_inbox_before_ops() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.review_inbox_before_ops();
begin
  if r ? 'requests' and jsonb_typeof(r->'requests') = 'array' and jsonb_array_length(r->'requests') > 0 then
    r := jsonb_set(r, '{requests}', (select jsonb_agg(case when e->>'source' = 'rx_request' and exists (
               select 1 from clinic_reception.requests q where q.id::text = e->>'id' and q.ops_status = 'pending')
             then e || '{"ops_pending":true}'::jsonb else e end order by o) from jsonb_array_elements(r->'requests') with ordinality x(e, o)));
  end if;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

create function public.clinic_reception_ops_approval(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'); me uuid := public.my_admin_id(); q clinic_reception.requests%rowtype; ok boolean; note text; aid uuid;
begin
  if me is null or not exists (select 1 from clinic_reception.workspaces where id = p_workspace) then raise exception 'غير مسموح' using errcode = '42501'; end if;
  if p_action in ('approvers', 'grant', 'revoke') then
    if not (public.has_role('super_admin') or public.has_role('general_manager')) then
      raise exception 'صلاحية «اعتماد التشغيل» بيديها السوبر أدمن أو المدير العام بس' using errcode = '42501'; end if;
    if p_action = 'approvers' then
      return coalesce((select jsonb_agg(jsonb_build_object('admin_id', a.id, 'name', a.name, 'role', a.role,
               'ops', exists (select 1 from clinic_reception.ops_approvers o where o.workspace_id = p_workspace and o.admin_id = a.id)) order by a.name)
        from public.admins a where a.active and exists (select 1 from clinic_reception.members m where m.workspace_id = p_workspace and m.admin_id = a.id)), '[]'::jsonb);
    end if;
    aid := nullif(p->>'admin_id', '')::uuid;
    if aid is null or not exists (select 1 from public.admins where id = aid and active) then raise exception 'اختار الموظف'; end if;
    if p_action = 'grant' then
      insert into clinic_reception.ops_approvers(workspace_id, admin_id, granted_by) values (p_workspace, aid, me) on conflict do nothing;
    else
      delete from clinic_reception.ops_approvers where workspace_id = p_workspace and admin_id = aid;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'ops_approver_' || p_action, aid, '{}'::jsonb);
    return jsonb_build_object('admin_id', aid, 'ops', p_action = 'grant');
  end if;
  if not clinic_reception.ops_approver(p_workspace) then raise exception 'الشاشة دي للي عنده «اعتماد التشغيل»' using errcode = '42501'; end if;
  if p_action = 'queue' then
    return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'visit_void', coalesce((r.payload->>'visit_void')::boolean, false),
             'amount', r.amount, 'reason', r.reason, 'payload', r.payload - 'token', 'created_at', r.created_at,
             'created_by', clinic_reception.admin_name(r.created_by), 'mine', r.created_by = me,
             'patient', (select pt.name from clinic_reception.invoices i join clinic_reception.patients pt on pt.id = i.patient_id where i.id = r.subject_id),
             'service', (select o.snapshot->>'name' from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id where i.id = r.subject_id))
             order by r.created_at)
      from clinic_reception.requests r where r.workspace_id = p_workspace and r.status = 'pending' and r.ops_status = 'pending'), '[]'::jsonb);
  elsif p_action = 'decide' then
    select * into q from clinic_reception.requests where workspace_id = p_workspace and id = nullif(p->>'id', '')::uuid for update;
    if not found or q.ops_status is distinct from 'pending' or q.status <> 'pending' then raise exception 'الطلب ده مش مستني اعتماد التشغيل'; end if;
    ok := (p->>'approve')::boolean; note := btrim(coalesce(p->>'note', ''));
    if ok is null or length(note) < 3 then raise exception 'اكتب سبب القرار'; end if;
    if q.created_by = me then raise exception 'مينفعش تعتمد طلب إنت اللي قدّمته' using errcode = '42501'; end if;
    update clinic_reception.requests set ops_status = case when ok then 'approved' else 'rejected' end, ops_by = me, ops_at = now(), ops_note = left(note, 500),
      status = case when ok then status else 'rejected' end, reviewed_by = case when ok then reviewed_by else me end,
      review_note = case when ok then review_note else 'رفض التشغيل: ' || left(note, 480) end
     where id = q.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, case when ok then 'ops_approved' else 'ops_rejected' end, q.id, jsonb_build_object('kind', q.kind, 'note', note));
    return jsonb_build_object('id', q.id, 'ops_status', case when ok then 'approved' else 'rejected' end);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_ops_approval(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_ops_approval(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare ws uuid; fa uuid; fu uuid; pa uuid; pu uuid; su uuid; fm uuid; r jsonb; rid uuid; x text;
begin
  select v into ws from oa_ctx where k = 'ws'; select v into fa from oa_ctx where k = 'fa'; select v into fu from oa_ctx where k = 'fu';
  select v into pa from oa_ctx where k = 'pa'; select v into pu from oa_ctx where k = 'pu'; select v into su from oa_ctx where k = 'su'; select v into fm from oa_ctx where k = 'fm';
  if pa is null then return; end if;
  perform pg_temp.oa_as(fu); r := pg_temp.oa_call(ws, 'grant', jsonb_build_object('admin_id', pa));
  insert into oa_res(chk, ok, detail) values ('02 a reception member cannot grant the right', r->>'error' like '%السوبر أدمن أو المدير العام%', coalesce(r->>'error', 'granted?!'));
  perform pg_temp.oa_as(su); r := pg_temp.oa_call(ws, 'grant', jsonb_build_object('admin_id', pa));
  insert into oa_res(chk, ok, detail) values ('03 super admin grants «اعتماد التشغيل»', (r->>'ops')::boolean, coalesce(r->>'error', r::text));
  insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
    values (ws, 'visit_edit', null, 0, jsonb_build_object('changes', '[]'::jsonb, 'dry_run', true), 'تجربة — تتلغي', '-', fa) returning id into rid;
  insert into oa_res(chk, ok, detail) values ('04 a new «تعديل الزيارة» request starts ops_status pending',
    (select ops_status from clinic_reception.requests where id = rid) = 'pending', coalesce((select ops_status from clinic_reception.requests where id = rid), 'null'));
  x := pg_temp.oa_review(ws, rid, fm);
  insert into oa_res(chk, ok, detail) values ('05 the finance review waits for ops', x like 'ERR%اعتماد التشغيل%', x);
  perform pg_temp.oa_as(pu); r := pg_temp.oa_call(ws, 'queue', '{}');
  insert into oa_res(chk, ok, detail) values ('06 the approver sees it in her queue', r @> jsonb_build_array(jsonb_build_object('id', rid)), coalesce(r->>'error', 'queue'));
  r := pg_temp.oa_call(ws, 'decide', jsonb_build_object('id', rid, 'approve', true, 'note', 'تجربة — موافقة'));
  insert into oa_res(chk, ok, detail) values ('07 the approver approves (status stays pending for finance)',
    r->>'ops_status' = 'approved' and (select status from clinic_reception.requests where id = rid) = 'pending', coalesce(r->>'error', r::text));
  x := pg_temp.oa_review(ws, rid, pa);
  insert into oa_res(chk, ok, detail) values ('08 the same person cannot do the finance step', x like 'ERR%لحد تاني%', x);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into oa_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 9, count(*) filter (where ok) || '/' || count(*) from oa_res;
select n, chk, ok, detail from oa_res order by n;
rollback;
