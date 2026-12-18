-- Live dry-run of 20261218460000_open_waiting_visits — ONE transaction ending in ROLLBACK (nothing kept, nothing written).
-- As a plain RECEPTION member of a LIVE workspace (docs/LIVE-TESTS.md snippet): the list answers as an array; every row is an OPEN visit of
-- that workspace with ≥1 'ordered' service; rows carry file_no but no patient name / phone; as an active admin who is NOT a member of that
-- workspace and whom access(ws,'view') itself refuses (role-based view — nursing / sono_doctor — is real access, so it is excluded by asking
-- access() first) the call is refused; every row has age_days ≥ 0; anon has no execute. Output: one table + «999 all checks».
begin;
set local statement_timeout = '60s';
create temp table ow_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ow_ctx(k text primary key, v text) on commit drop;
-- does access(ws,'view') refuse this account? (asked as the account itself; role-based view — nursing / sono_doctor — counts as access)
create function pg_temp.ow_can(u uuid, w uuid) returns boolean language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform clinic_reception.access(w, 'view'); return true;
exception when others then return false; end $f$;
do $pre$
declare cu uuid; ws uuid; nu uuid; c record;
begin
  select xr_a.user_id, m.workspace_id into cu, ws from public.admins xr_a
    join clinic_reception.members m on m.admin_id = xr_a.id join clinic_reception.workspaces w on w.id = m.workspace_id and w.mode = 'live'
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  -- the non-member: an active account that is not a member of ws AND that access(ws,'view') really refuses (first 200 candidates)
  for c in select a.user_id from public.admins a
            where a.active and a.user_id is not null
              and not exists (select 1 from clinic_reception.members m where m.admin_id = a.id and m.workspace_id = ws)
            order by a.created_at limit 200 loop
    if not pg_temp.ow_can(c.user_id, ws) then nu := c.user_id; exit; end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into ow_ctx values ('cu', cu), ('ws', ws), ('nu', nu);
  insert into ow_res(chk, ok, detail) values ('00 fixture (plain reception member of a live workspace + an account access() refuses)', cu is not null and ws is not null and nu is not null, coalesce(ws::text, 'none'));
end $pre$;

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.clinic_reception_open_waiting_visits(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.business_day(timestamptz)') is null then
    raise exception 'clinic_reception.access / business_day غير موجودة'; end if;
end $$;

create function public.clinic_reception_open_waiting_visits(p_workspace uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); today date := clinic_reception.business_day(now()); out jsonb;
begin
  select coalesce(jsonb_agg(x order by x->>'opened_at'), '[]'::jsonb) into out from (
    select jsonb_build_object(
             'visit_id', v.id, 'visit_no', v.visit_no, 'appointment_id', v.appointment_id, 'patient_id', v.patient_id,
             'file_no', (select p.file_no from clinic_reception.patients p where p.id = v.patient_id),
             'services', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'name', coalesce(o.snapshot->>'name', 'خدمة')) order by o.created_at), '[]'::jsonb)
                            from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'),
             'opened_at', v.opened_at, 'work_day', clinic_reception.business_day(v.opened_at),
             'before_today', clinic_reception.business_day(v.opened_at) < today,
             'age_days', today - clinic_reception.business_day(v.opened_at),
             'opened_by', coalesce((select a.name from public.admins a where a.id = v.opened_by), '')) x
      from clinic_reception.visits v
     where v.workspace_id = p_workspace and v.status = 'open'
       and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered')
     order by v.opened_at desc limit 200) q;
  return out;
end $$;
revoke all on function public.clinic_reception_open_waiting_visits(uuid) from public, anon;
grant execute on function public.clinic_reception_open_waiting_visits(uuid) to authenticated;

-- <<< body <<<

create function pg_temp.ow_as(u uuid, w uuid) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_open_waiting_visits(w);
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
do $chk$
declare cu uuid := (select v from ow_ctx where k = 'cu'); ws uuid := (select v from ow_ctx where k = 'ws'); nu uuid := (select v from ow_ctx where k = 'nu'); r jsonb;
begin
  r := pg_temp.ow_as(cu, ws);
  insert into ow_res(chk, ok, detail) values ('01 plain reception member: the list answers', jsonb_typeof(r) = 'array', 'rows ' || coalesce(jsonb_array_length(r)::text, left(r::text, 120)));
  insert into ow_res(chk, ok, detail) values ('02 every row = an OPEN visit of this workspace with a waiting service',
    jsonb_typeof(r) = 'array' and not exists (select 1 from jsonb_array_elements(r) e
      where not exists (select 1 from clinic_reception.visits v where v.id = (e->>'visit_id')::uuid and v.workspace_id = ws and v.status = 'open')
         or not exists (select 1 from clinic_reception.orders o where o.visit_id = (e->>'visit_id')::uuid and o.status = 'ordered')
         or jsonb_array_length(e->'services') = 0), '');
  insert into ow_res(chk, ok, detail) values ('03 no patient name / phone keys',
    jsonb_typeof(r) = 'array' and not exists (select 1 from jsonb_array_elements(r) e where e ? 'name' or e ? 'phone' or e ? 'patient_name'), '');
  insert into ow_res(chk, ok, detail) values ('04 nothing the screen does not show: same visits as a direct count',
    jsonb_typeof(r) = 'array' and jsonb_array_length(r) = least(200, (select count(*) from clinic_reception.visits v where v.workspace_id = ws and v.status = 'open'
      and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and o.status = 'ordered'))), '');
  r := pg_temp.ow_as(nu, ws);
  insert into ow_res(chk, ok, detail) values ('05 an account access(ws,''view'') refuses gets no rows', jsonb_typeof(r) = 'object' and r ? 'error', left(r::text, 120));
  insert into ow_res(chk, ok, detail) values ('07 age_days on every row, never negative',
    not exists (select 1 from jsonb_array_elements(pg_temp.ow_as(cu, ws)) e where not (e ? 'age_days') or (e->>'age_days')::int < 0), '');
  insert into ow_res(chk, ok, detail) values ('06 anon has no execute', not has_function_privilege('anon', 'public.clinic_reception_open_waiting_visits(uuid)', 'execute'), '');
end $chk$;

insert into ow_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from ow_res;
select n, ok, chk, detail from ow_res order by n;
rollback;
