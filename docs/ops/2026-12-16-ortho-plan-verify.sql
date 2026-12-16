-- READ-ONLY verification after applying 20261216570000 + the ortho templates (2026-12-16). ONE transaction ending in ROLLBACK.
-- Calls the reception snapshot as a plain RECEPTION account (docs/LIVE-TESTS.md snippet) and as the workspace manager, exactly what
-- the screens get. Prints flags / counts only (no patient names or phones).
begin;
set local statement_timeout = '120s';
create temp table ov_res(n serial, chk text, ok boolean, detail text) on commit drop;
do $$
declare ws uuid; cu uuid; su uuid; r jsonb; tl jsonb; d text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  insert into ov_res(chk, ok, detail) values ('00 info: live workspaces (id prefix, branch) and the one picked', true,
    (select string_agg(left(w.id::text, 8) || ' br ' || left(coalesce(w.branch_id::text, '-'), 8), ', ') from clinic_reception.workspaces w where w.mode = 'live')
    || ' | picked ' || left(coalesce(ws::text, '-'), 8) || ' | default_branch ' || left(coalesce(public.default_branch_id()::text, 'null'), 8));
  insert into ov_res(chk, ok, detail) values ('00b info: every ORTHO-% template (ws, active, orthodontic, lines)', true,
    coalesce((select string_agg(t.code || ' ws ' || left(t.workspace_id::text, 8) || ' act ' || t.active || ' ortho ' || coalesce(to_jsonb(t)->>'orthodontic', '-')
      || ' lines ' || (select count(*) from clinic_reception.template_lines l where l.template_id = t.id), '; ' order by t.code)
      from clinic_reception.package_templates t where t.code like 'ORTHO-%'), 'none'));
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  insert into ov_res(chk, ok, detail) values ('01 applied: lab_cost column, takes table, fee line + sale lines patched, command + snapshot wrappers',
    to_regclass('clinic_reception.ortho_lab_takes') is not null
    and exists (select 1 from information_schema.columns where table_schema = 'clinic_reception' and table_name = 'packages' and column_name = 'lab_cost')
    and position('ortho_lab_take(o.id,' in d) > 0 and position('ortho_deposit(p_payload,tp.price)' in d) > 0
    and to_regprocedure('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)') is not null
    and to_regprocedure('clinic_reception.snapshot_before_ortho_plan(uuid,date,date)') is not null, 'md5 ' || md5(d));
  insert into ov_res(chk, ok, detail) values ('02 the 4 ortho templates are active, one line each, flagged orthodontic',
    (select count(*) from clinic_reception.package_templates t where t.workspace_id = ws and t.active and t.code in ('ORTHO-0000131','ORTHO-0000132','ORTHO-0000133','ORTHO-0000134')
       and to_jsonb(t)->>'orthodontic' = 'true' and (select count(*) from clinic_reception.template_lines l where l.template_id = t.id) = 1) = 4,
    coalesce((select string_agg(t.code || ' ' || t.price || ' / ' || t.visits || 'v', ', ' order by t.code) from clinic_reception.package_templates t
      where t.workspace_id = ws and t.active and t.code like 'ORTHO-%'), 'none in the picked workspace'));
  select xr_a.user_id into cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id)
   order by xr_a.created_at limit 1;
  select a.user_id into su from public.admins a where a.active and a.user_id is not null and a.id = (select owner_id from clinic_reception.workspaces where id = ws);
  -- as reception
  perform set_config('request.jwt.claims', jsonb_build_object('sub', cu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cu::text, true);
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
  exception when others then r := jsonb_build_object('error', left(sqlerrm, 140)); end;
  perform set_config('role', 'postgres', true);
  select jsonb_agg(jsonb_build_object('code', x->>'code', 'ortho', x->>'orthodontic', 'has_price', x ? 'price', 'sell_from', x->>'sell_from', 'sell_until', x->>'sell_until'))
    into tl from jsonb_array_elements(coalesce(r->'templates', '[]'::jsonb)) x where x->>'code' like 'ORTHO-%';
  insert into ov_res(chk, ok, detail) values ('03 reception snapshot: ortho templates visible + flagged (the sale form needs orthodontic=true)',
    r->>'error' is null and jsonb_array_length(coalesce(tl, '[]')) = 4 and not exists (select 1 from jsonb_array_elements(tl) y where y->>'ortho' is distinct from 'true'),
    left(coalesce(r->>'error', tl::text, 'templates ' || jsonb_array_length(coalesce(r->'templates', '[]'::jsonb)) || ', none ORTHO'), 150));
  insert into ov_res(chk, ok, detail) values ('04 reception snapshot: ortho_finish_enabled true, can_manage false (button hidden), money_hidden ' || coalesce(r->>'money_hidden', '-'),
    coalesce((r->>'ortho_finish_enabled')::boolean, false) and coalesce((r->>'can_manage')::boolean, false) = false and r ? 'ortho_lab_taken',
    'can_manage ' || coalesce(r->>'can_manage', '-'));
  insert into ov_res(chk, ok, detail) values ('05 reception snapshot: templates carry a price (needed to fill the plan price) — info', true,
    coalesce((select string_agg((y->>'code') || ':' || (y->>'has_price'), ' ') from jsonb_array_elements(tl) y), '-'));
  -- as the workspace manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su::text, true);
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
  exception when others then r := jsonb_build_object('error', left(sqlerrm, 140)); end;
  perform set_config('role', 'postgres', true);
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into ov_res(chk, ok, detail) values ('06 manager snapshot: can_manage true, ortho_finish_enabled, templates priced',
    r->>'error' is null and coalesce((r->>'can_manage')::boolean, false) and coalesce((r->>'ortho_finish_enabled')::boolean, false)
    and (select count(*) from jsonb_array_elements(coalesce(r->'templates', '[]'::jsonb)) x where x->>'code' like 'ORTHO-%' and (x->>'price')::numeric > 0) = 4,
    left(coalesce(r->>'error', 'can_manage ' || coalesce(r->>'can_manage', '-') || ' finish ' || coalesce(r->>'ortho_finish_enabled', '-')
      || ' ortho priced ' || (select count(*) from jsonb_array_elements(coalesce(r->'templates', '[]'::jsonb)) x where x->>'code' like 'ORTHO-%' and (x->>'price')::numeric > 0)
      || ' / templates ' || jsonb_array_length(coalesce(r->'templates', '[]'::jsonb))), 150));
end $$;
insert into ov_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 8, count(*) filter (where ok) || '/' || count(*) from ov_res;
select n, chk, ok, detail from ov_res order by n;
rollback;
