-- Live dry-run of 20261220080000_leave_manager_step (leave: the direct manager first, then HR) — ONE transaction ending in ROLLBACK: nothing
-- kept. THROWAWAY actors and employee files (rolled back): su super_admin (owner level) · hr page_manager with HR access · mg page_manager, the
-- direct manager of em · em page_manager employee · e2 page_manager employee with no manager · pu page_manager (refused). Leaves dated 2099.
-- 00 body applied · 01 em's own leave waits for mg · 02 no step for an employee without a manager, nor when the manager makes the request ·
-- 03 orange button: mg gets the manager row, hr does not see the waiting leave (but sees e2's), the owner level sees it flagged · 04 HR's
-- decision is refused while the manager waits · 05 pu, em himself and a reason-less manager are refused · 06 mg approves → HR now sees it, mg's
-- row is gone · 07 the manager (given HR access) cannot give the final approval · 08 the HR officer approves → approved · 09 mg rejects another
-- leave → it ends rejected with his reason, HR has no row · 10 the owner level decides a waiting leave without the manager · 11 the rollback
-- block (verbatim) restores the inbox exactly and drops the columns. No names printed.
begin;
set local statement_timeout = '60s';
create temp table lm_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table lm_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare u uuid; a uuid; k text; sa uuid;
begin
  foreach k in array array['su', 'hr', 'mg', 'em', 'e2', 'pu'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'lm-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    if k = 'hr' then   -- HR access is granted only under a super admin's claims
      perform set_config('request.jwt.claims', jsonb_build_object('sub', (select vv from lm_ctx where kk = 'su'), 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', (select vv from lm_ctx where kk = 'su'), true);
    end if;
    insert into public.admins(user_id, email, name, role, active, has_hr_access)
      values (u, 'lm-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'su' then 'super_admin' else 'page_manager' end, true, k = 'hr') returning id into a;
    perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    insert into lm_ctx values (k, u), (k || '_a', a);
  end loop;
  sa := (select vv from lm_ctx where kk = 'su_a')::uuid;
  insert into clinic_people.people(admin_id, full_name, kind, status, created_by) values ((select vv from lm_ctx where kk = 'mg_a')::uuid, 'تجربة مدير', 'employee', 'active', sa) returning id into u;
  insert into lm_ctx values ('mg_p', u);
  insert into clinic_people.people(admin_id, full_name, kind, status, manager_id, created_by) values ((select vv from lm_ctx where kk = 'em_a')::uuid, 'تجربة موظف', 'employee', 'active', u, sa) returning id into u;
  insert into lm_ctx values ('em_p', u);
  insert into clinic_people.people(admin_id, full_name, kind, status, created_by) values ((select vv from lm_ctx where kk = 'e2_a')::uuid, 'تجربة موظف ثاني', 'employee', 'active', sa) returning id into u;
  insert into lm_ctx values ('e2_p', u), ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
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
create function pg_temp.lm_as(k text, q text) returns jsonb language plpgsql as $f$
declare u text := (select vv from lm_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a leave request made through the real RPC as actor k for person p (one annual day in 2099)
create function pg_temp.lm_leave(k text, p text, d text) returns text language plpgsql as $f$
declare v jsonb;
begin
  v := pg_temp.lm_as(k, format($q$select to_jsonb(public.hr_command('request', jsonb_build_object('person_id', %L, 'kind', 'leave', 'leave_type', 'annual',
         'from_date', %L, 'to_date', %L, 'units', 1, 'note', 'تجربة إجازة (rollback)')))$q$, (select vv from lm_ctx where kk = p), d, d));
  if v ? 'error' then return 'ERR ' || (v->>'error'); end if;
  return v #>> '{}';
end $f$;
create function pg_temp.lm_row(k text, src text, id text) returns jsonb language sql as $f$
  select pg_temp.lm_as(k, format($q$select e from jsonb_array_elements(coalesce(public.clinic_review_inbox()->'requests', '[]')) e where e->>'source' = %L and e->>'id' = %L$q$, src, id))
$f$;
create function pg_temp.lm_review(k text, id text, decision text) returns jsonb language sql as $f$
  select pg_temp.lm_as(k, format($q$select to_jsonb(public.hr_command('request_review', jsonb_build_object('id', %L, 'decision', %L, 'review_note', 'قرار تجربة')))$q$, id, decision))
$f$;
create function pg_temp.lm_mgr(k text, id text, act text, note text) returns jsonb language sql as $f$
  select pg_temp.lm_as(k, format($q$select public.hr_leave_manager(%L, jsonb_build_object('id', %L, 'note', %L))$q$, act, id, note))
$f$;
do $t$
declare l1 text; l2 text; l3 text; l4 text; l5 text; r clinic_people.requests; v jsonb; v2 jsonb; v3 jsonb;
begin
  insert into lm_res(chk, ok, detail) values ('00 body applied', to_regprocedure('public.hr_leave_manager(text,jsonb)') is not null
    and exists (select 1 from pg_trigger where tgname = 'requests_leave_manager_route') and exists (select 1 from pg_trigger where tgname = 'requests_leave_manager_guard'), '');
  l1 := pg_temp.lm_leave('em', 'em_p', '2099-03-02');
  select * into r from clinic_people.requests where id = nullif(l1, '')::uuid;
  insert into lm_res(chk, ok, detail) values ('01 the employee''s own leave waits for his direct manager',
    l1 not like 'ERR%' and r.manager_status = 'waiting' and r.manager_admin_id::text = (select vv from lm_ctx where kk = 'mg_a') and r.status = 'pending', l1);
  l2 := pg_temp.lm_leave('e2', 'e2_p', '2099-03-03');
  -- the manager makes it (inserted directly: hr_command lets only HR or the employee file it) → straight to HR
  insert into clinic_people.requests(person_id, kind, leave_type, from_date, to_date, units, note, created_by)
  values ((select vv from lm_ctx where kk = 'em_p')::uuid, 'leave', 'annual', '2099-03-04', '2099-03-04', 1, 'تجربة إجازة (rollback)', (select vv from lm_ctx where kk = 'mg_a')::uuid)
  returning id::text into l3;
  insert into lm_res(chk, ok, detail) values ('02 no manager step: no manager / the manager is the requester',
    l2 not like 'ERR%' and l3 not like 'ERR%'
    and (select manager_status from clinic_people.requests where id = l2::uuid) is null and (select manager_status from clinic_people.requests where id = l3::uuid) is null, l2 || ' / ' || l3);
  v := pg_temp.lm_row('mg', 'hr_leave_manager', l1); v2 := pg_temp.lm_row('hr', 'hr_request', l1); v3 := pg_temp.lm_row('su', 'hr_request', l1);
  insert into lm_res(chk, ok, detail) values ('03 orange button: manager row for mg, held back for HR (e2 shown), flagged for the owner level',
    v->>'rpc' = 'hr_leave_manager' and not (v->>'mine')::boolean and v2 is null and pg_temp.lm_row('hr', 'hr_request', l2) is not null
    and (v3->>'manager_waiting')::boolean and pg_temp.lm_row('pu', 'hr_leave_manager', l1) is null and pg_temp.lm_row('hr', 'hr_leave_manager', l1) is null,
    coalesce(v->>'error', '') || coalesce(v2::text, '') || coalesce(v3->>'error', ''));
  v := pg_temp.lm_review('hr', l1, 'approved'); v2 := pg_temp.lm_review('hr', l1, 'rejected');
  insert into lm_res(chk, ok, detail) values ('04 HR''s decision refused while the manager waits', v->>'error' like '%المدير المباشر%' and v2->>'error' like '%المدير المباشر%', coalesce(v->>'error', v::text));
  v := pg_temp.lm_mgr('pu', l1, 'approve', 'موافق'); v2 := pg_temp.lm_mgr('em', l1, 'approve', 'موافق'); v3 := pg_temp.lm_mgr('mg', l1, 'approve', '');
  insert into lm_res(chk, ok, detail) values ('05 refused: not the manager / the employee himself / no reason', v ? 'error' and v2 ? 'error' and v3->>'error' like '%سبب%',
    coalesce(v->>'error', '') || ' | ' || coalesce(v2->>'error', '') || ' | ' || coalesce(v3->>'error', ''));
  v := pg_temp.lm_mgr('mg', l1, 'approve', 'موافق — الوردية متغطية');
  insert into lm_res(chk, ok, detail) values ('06 the manager approves → HR sees it, the manager row is gone',
    v->>'manager_status' = 'approved' and v->>'status' = 'pending' and pg_temp.lm_row('hr', 'hr_request', l1) is not null and pg_temp.lm_row('mg', 'hr_leave_manager', l1) is null,
    coalesce(v->>'error', v::text));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select vv from lm_ctx where kk = 'su'), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', (select vv from lm_ctx where kk = 'su'), true);
  update public.admins set has_hr_access = true where id = (select vv from lm_ctx where kk = 'mg_a')::uuid;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  v := pg_temp.lm_review('mg', l1, 'approved');
  insert into lm_res(chk, ok, detail) values ('07 the manager cannot also give the final approval', v->>'error' like '%غير المدير المباشر%', coalesce(v->>'error', v::text));
  v := pg_temp.lm_review('hr', l1, 'approved');
  insert into lm_res(chk, ok, detail) values ('08 the HR officer gives the final approval', not (v ? 'error') and (select status from clinic_people.requests where id = l1::uuid) = 'approved',
    coalesce(v->>'error', ''));
  l4 := pg_temp.lm_leave('em', 'em_p', '2099-03-09');
  v := pg_temp.lm_mgr('mg', l4, 'reject', 'الوردية مش متغطية');
  select * into r from clinic_people.requests where id = nullif(l4, '')::uuid;
  insert into lm_res(chk, ok, detail) values ('09 the manager rejects → ended, his reason kept, no HR row',
    r.status = 'rejected' and r.manager_status = 'rejected' and r.review_note like 'رفض المدير المباشر:%' and pg_temp.lm_row('hr', 'hr_request', l4) is null,
    coalesce(v->>'error', ''));
  l5 := pg_temp.lm_leave('em', 'em_p', '2099-03-10');
  v := pg_temp.lm_review('su', l5, 'rejected');
  insert into lm_res(chk, ok, detail) values ('10 the owner level decides without waiting', not (v ? 'error') and (select status from clinic_people.requests where id = l5::uuid) = 'rejected',
    coalesce(v->>'error', ''));
end $t$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_leave_mgr() set schema public;
alter function public.review_inbox_before_leave_mgr() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.hr_leave_manager(text, jsonb);
drop trigger requests_leave_manager_guard on clinic_people.requests;
drop trigger requests_leave_manager_route on clinic_people.requests;
drop function clinic_people.leave_manager_guard();
drop function clinic_people.leave_manager_route();
drop function clinic_people.leave_manager_waiting(uuid);
drop function clinic_people.direct_manager_admin(uuid);
alter table clinic_people.requests drop column manager_note, drop column manager_at, drop column manager_by, drop column manager_status,
  drop column manager_admin_id;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into lm_res(chk, ok, detail) values ('11 rollback block restores the inbox exactly and drops the columns',
  md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from lm_ctx where kk = 'inbox_md5')
  and to_regprocedure('public.hr_leave_manager(text,jsonb)') is null
  and not exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'requests' and column_name like 'manager\_%'), '');
select chk, ok, detail from lm_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from lm_res
order by 1;
rollback;
