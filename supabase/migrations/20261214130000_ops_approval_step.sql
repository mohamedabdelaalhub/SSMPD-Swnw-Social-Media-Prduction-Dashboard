-- «اعتماد التشغيل» (owner 2026-12-13 via main chat 9, defaults he left to main: «شروق ودينا يعتمدوا الإلغاء بعد الحضور وتعديل الحجز
-- بالإضافة للحسابات»; a per-member right, order ops THEN finance). Item 3, non-money part.
--   * clinic_reception.ops_approvers — who holds the right (one row per workspace + admin), granted / removed by super admin / GM
--     from the members screen (public.clinic_reception_ops_approval 'grant' / 'revoke'; audited). Starts EMPTY.
--   * clinic_reception.requests + ops_status / ops_by / ops_at / ops_note. A request filed by the reception that is
--       - «الزيارة اتسجلت غلط» (kind service_void with payload.visit_void = true — the cancel after arrival), or
--       - «تعديل الزيارة» (kind visit_edit)
--     starts ops_status = 'pending' WHEN the workspace has at least one ops approver (none → nothing changes, so nothing blocks).
--   * the ops approver decides first ('decide': approve / reject + a note ≥ 3; never the person who filed it). Reject closes the request
--     (status rejected, ops note as the review note). Approve leaves it for the financial reviewer exactly as today.
--   * the financial review (clinic_reception.review_operation, wrapped; previous body kept as review_operation_before_ops) refuses a
--     request still waiting for ops, and refuses a reviewer who already decided it as ops (two different people).
--   * public.clinic_review_inbox (wrapped; previous body moved to clinic_reception.review_inbox_before_ops) keeps listing every
--     request and tags the ones still waiting for ops with ops_pending = true (the inbox shows «مستني اعتماد التشغيل»).
--   * 'queue' lists what waits for ops (approvers only): kind, patient / services / amount / reason / who filed — the same facts the
--     finance inbox shows.
-- No money logic changes: postings stay in the existing finance approval. Nothing removed.
-- Rollback: supabase/rollbacks/20261214130000_ops_approval_step.rollback.sql — Live dry-run: tests/ops-approval-step-live-rollback.sql
begin;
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
commit;
