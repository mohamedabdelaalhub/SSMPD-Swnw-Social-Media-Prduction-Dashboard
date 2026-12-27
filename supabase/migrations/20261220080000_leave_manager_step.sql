-- 20261220080000 — leave requests: the direct manager first, then HR. Owner 2026-12-20 (typed in the main chat, relayed by Main 10), to
-- «المدير المباشر يعتمد إجازة الموظف اللي تحته، ولا شؤون العاملين بس زي دلوقتي؟»: «الاتنين».
-- (1) A NEW leave request (clinic_people.requests kind 'leave') whose employee has an active direct manager (people.manager_id → a person not
--     ended, with an active dashboard account) starts with manager_status 'waiting' for that account. No manager, a manager without an
--     active account, or a manager who is the one creating the request (or the employee himself) → no manager step: straight to HR as today.
--     Requests already pending when this is applied are untouched (no manager step).
-- (2) The manager decides with public.hr_leave_manager('approve' | 'reject', {id, note}) — only the stored manager, never the requester, a
--     reason of 3+ letters. Approve → manager_status 'approved' and the request stays pending for HR. Reject → the request ends: status
--     'rejected', reviewed_by = the manager, review_note = his reason (HR still sees it in the employee's file).
-- (3) HR's final decision (hr_command 'request_review', unchanged) is refused while the manager step waits, and the final approver must be
--     another person than the manager who approved (a guard trigger on clinic_people.requests). The owner level (super admin / general
--     manager, clinic_people.is_owner_level()) may decide without waiting — a stuck request (manager away) is not blocked forever.
--     If the stored manager's account is no longer active, or the employee's manager changed, the step no longer blocks HR.
-- (4) The orange button «للمراجعة النهاردة»: the manager gets one row per waiting leave (source 'hr_leave_manager', approve / reject);
--     HR's existing 'hr_request' row for a leave still waiting for its manager is held back (not actionable yet, not counted), except for
--     the owner level, who sees it flagged «لسه مستني المدير المباشر» and may decide it. Wrapper by rename of public.clinic_review_inbox.
-- Rollback: supabase/rollbacks/20261220080000_leave_manager_step.rollback.sql — Live dry-run: tests/leave-manager-step-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.hr_leave_manager(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('clinic_people.is_owner_level()') is null
     or to_regprocedure('public.hr_command(text,jsonb)') is null or to_regclass('clinic_people.requests') is null then
    raise exception 'المكونات المطلوبة مش موجودة'; end if;
end $$;
-- >>> body >>>
alter table clinic_people.requests
  add column manager_admin_id uuid references public.admins(id),
  add column manager_status text check (manager_status in ('waiting', 'approved', 'rejected')),
  add column manager_by uuid references public.admins(id),
  add column manager_at timestamptz,
  add column manager_note text;

-- the active direct manager's account of an employee (null = none)
create function clinic_people.direct_manager_admin(p_person uuid) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select m.admin_id from clinic_people.people p join clinic_people.people m on m.id = p.manager_id
    join public.admins a on a.id = m.admin_id and a.active
   where p.id = p_person and m.status <> 'ended' and m.admin_id is distinct from p.admin_id
$$;
revoke all on function clinic_people.direct_manager_admin(uuid) from public, anon, authenticated;

-- (1) routing at creation
create function clinic_people.leave_manager_route() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare mgr uuid;
begin
  new.manager_admin_id := null; new.manager_status := null; new.manager_by := null; new.manager_at := null; new.manager_note := null;
  if new.kind = 'leave' and new.status = 'pending' then
    mgr := clinic_people.direct_manager_admin(new.person_id);
    if mgr is not null and mgr is distinct from new.created_by then
      new.manager_admin_id := mgr; new.manager_status := 'waiting';
    end if;
  end if;
  return new;
end $$;
revoke all on function clinic_people.leave_manager_route() from public, anon, authenticated;
create trigger requests_leave_manager_route before insert on clinic_people.requests for each row execute function clinic_people.leave_manager_route();

-- is the manager step still blocking this request?
create function clinic_people.leave_manager_waiting(p_id uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select r.status = 'pending' and r.manager_status = 'waiting'
                          and r.manager_admin_id is not distinct from clinic_people.direct_manager_admin(r.person_id)
                     from clinic_people.requests r where r.id = p_id), false)
$$;
revoke all on function clinic_people.leave_manager_waiting(uuid) from public, anon, authenticated;

-- (3) HR's decision waits for the manager; the final approver is another person than the manager
create function clinic_people.leave_manager_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if old.kind = 'leave' and old.status = 'pending' and new.status in ('approved', 'rejected') and not clinic_people.is_owner_level() then
    if old.manager_status = 'waiting' and new.manager_status = 'waiting'
       and old.manager_admin_id is not distinct from clinic_people.direct_manager_admin(old.person_id) then
      raise exception 'الإجازة مستنية موافقة المدير المباشر الأول';
    end if;
    if new.status = 'approved' and old.manager_status = 'approved' and new.reviewed_by is not distinct from old.manager_by then
      raise exception 'الاعتماد النهائي لازم يكون من شخص غير المدير المباشر اللي وافق';
    end if;
  end if;
  return new;
end $$;
revoke all on function clinic_people.leave_manager_guard() from public, anon, authenticated;
create trigger requests_leave_manager_guard before update on clinic_people.requests for each row execute function clinic_people.leave_manager_guard();

-- (2) the manager's decision
create function public.hr_leave_manager(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r clinic_people.requests; v_note text := btrim(coalesce(p->>'note', '')); afterj jsonb;
begin
  if me is null then raise exception 'سجل الدخول'; end if;
  if p_action not in ('approve', 'reject') then raise exception 'إجراء غير معروف'; end if;
  select * into r from clinic_people.requests where id = nullif(p->>'id', '')::uuid for update;
  if not found or r.kind <> 'leave' or r.status <> 'pending' or r.manager_status is distinct from 'waiting' then
    raise exception 'الطلب مش مستني موافقة مدير مباشر'; end if;
  if r.manager_admin_id is distinct from me or clinic_people.direct_manager_admin(r.person_id) is distinct from me then
    raise exception 'الموافقة دي للمدير المباشر للموظف بس'; end if;
  if r.created_by = me or exists (select 1 from clinic_people.people where id = r.person_id and admin_id = me) then
    raise exception 'لازم حد غير اللي عمل الطلب'; end if;
  if length(v_note) < 3 then raise exception 'اكتب سبب القرار'; end if;
  if p_action = 'approve' then
    update clinic_people.requests set manager_status = 'approved', manager_by = me, manager_at = now(), manager_note = v_note
     where id = r.id returning to_jsonb(clinic_people.requests.*) into afterj;
  else
    update clinic_people.requests set manager_status = 'rejected', manager_by = me, manager_at = now(), manager_note = v_note,
           status = 'rejected', reviewed_by = me, review_note = 'رفض المدير المباشر: ' || v_note
     where id = r.id returning to_jsonb(clinic_people.requests.*) into afterj;
  end if;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (me, 'leave_manager_' || p_action, r.id, to_jsonb(r), afterj);
  return jsonb_build_object('id', r.id, 'manager_status', afterj->>'manager_status', 'status', afterj->>'status');
end $$;
revoke all on function public.hr_leave_manager(text, jsonb) from public, anon;
grant execute on function public.hr_leave_manager(text, jsonb) to authenticated;

-- (4) the orange button
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_leave_mgr;
revoke all on function clinic_finance.review_inbox_before_leave_mgr() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- leave_manager_step wrapper
declare r jsonb := clinic_finance.review_inbox_before_leave_mgr(); me uuid := public.my_admin_id(); sup boolean := false; own boolean := false;
  keep jsonb; held int := 0; part jsonb := '[]'::jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  begin execute 'select clinic_people.is_owner_level()' into own; exception when others then own := false; end;
  own := coalesce(own, false);
  -- HR rows of leaves still waiting for the manager: held back and not counted (owner level: shown, flagged manager_waiting)
  begin
    if jsonb_typeof(r->'requests') = 'array' then
      if own then
        select coalesce(jsonb_agg(case when e->>'source' = 'hr_request' and clinic_people.leave_manager_waiting((e->>'id')::uuid)
                                       then e || jsonb_build_object('manager_waiting', true)
                                       else e end order by o), '[]'::jsonb)
          into keep from jsonb_array_elements(r->'requests') with ordinality x(e, o);
      else
        select coalesce(jsonb_agg(e order by o) filter (where not w), '[]'::jsonb),
               count(*) filter (where w and not coalesce((e->>'mine')::boolean, false))
          into keep, held
          from (select e, o, e->>'source' = 'hr_request' and clinic_people.leave_manager_waiting((e->>'id')::uuid) w
                  from jsonb_array_elements(r->'requests') with ordinality x(e, o)) t;
      end if;
      r := jsonb_set(r, '{requests}', keep);
    end if;
  exception when others then held := 0; end;
  -- the manager's own rows
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_leave_manager', 'kind', q.leave_type, 'id', q.id, 'amount', null,
             'person', p.full_name, 'department', nullif(p.department, ''), 'leave_type', q.leave_type,
             'from', q.from_date, 'to', q.to_date, 'units', q.units, 'rule_breaks', to_jsonb(q.rule_breaks),
             'by', (select a.name from public.admins a where a.id = q.created_by), 'at', q.created_at, 'reason', q.note,
             'mine', false, 'approve_blocked', null,
             'note_required', true, 'rpc', 'hr_leave_manager', 'action', 'approve') order by q.created_at), '[]'::jsonb)
      into part
      from clinic_people.requests q join clinic_people.people p on p.id = q.person_id
     where q.kind = 'leave' and q.status = 'pending' and q.manager_status = 'waiting' and q.manager_admin_id = me
       and clinic_people.direct_manager_admin(q.person_id) = me and q.created_by <> me and p.admin_id is distinct from me;
  exception when others then part := '[]'::jsonb; end;
  n := jsonb_array_length(part) - held;
  if jsonb_array_length(part) > 0 then r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part); end if;
  if n <> 0 then
    r := jsonb_set(r, '{counts,requests}', to_jsonb(greatest(coalesce((r#>>'{counts,requests}')::int, 0) + n, 0)));
    r := jsonb_set(r, '{counts,total}', to_jsonb(greatest(coalesce((r#>>'{counts,total}')::int, 0) + n, 0)));
  end if;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
