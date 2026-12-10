# READ-ONLY
# Reception chat 2 — X-ray quick booking: the owner's browser shows the dentists WITHOUT the 0000005 scope while the Sono snapshot has it.
# The screen opens the FIRST workspace clinic_reception_workspaces() returns (reception-workspace.js load: spaces[0]). Hypothesis: for the
# owner's real login that is another workspace (a copy with the same doctors / services but no scope rows), or the branch picked changes it.
# Prints ids (8 chars) / counts / flags only: every workspace; for the owner admin and every active super_admin / general_manager with a
# login: active branch, memberships, the ordered clinic_reception_workspaces() list as their JWT, and for each listed workspace the snapshot's
# X-ray service + scope of the providers whose doctor_key is one of the 4 dentists / the radiologist. One transaction ending in ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '180s';
select '01 ws' q, left(w.id::text, 8) ws, w.mode, left(coalesce(w.branch_id::text, '-'), 8) branch,
       (select count(*) from clinic_reception.providers p where p.workspace_id = w.id and p.active) providers,
       (select count(*) from clinic_reception.services s where s.workspace_id = w.id and s.active) services,
       exists (select 1 from clinic_reception.services s where s.workspace_id = w.id and s.active and s.code = '0000005') has_xray,
       (select count(*) from clinic_reception.provider_service_scopes sc join clinic_reception.providers p on p.id = sc.provider_id
         where p.workspace_id = w.id and sc.service_code = '0000005') xray_scopes
  from clinic_reception.workspaces w order by w.mode, w.id;
create temp table xo(who text, k text, v text) on commit drop;
do $$
declare p record; lst jsonb; v jsonb; err text; wsx jsonb; wsid uuid; keys text[]; pr record;
begin
  -- doctor_keys of the 4 dentists + the radiologist (Sono providers)
  select array_agg(distinct doctor_key) into keys from clinic_reception.providers
   where id::text like any (array['deb27ee9%', '6e19d8ca%', 'aaa02fe3%', 'f4dac349%', '64eb29c1%']) and doctor_key is not null;
  insert into xo values ('-', 'doctor_keys', array_to_string(keys, ','));
  for p in select a.id, a.user_id, a.role from public.admins a
            where a.user_id is not null and a.active
              and (a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' or a.role in ('super_admin', 'general_manager')
                   or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role in ('super_admin', 'owner', 'general_manager')))
            order by (a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92') desc, a.created_at limit 8 loop
    insert into xo values (left(p.id::text, 8), 'role / branch picked / memberships',
      p.role || ' / ' || coalesce((select left(branch_id::text, 8) from public.admin_active_branch where admin_id = p.id), 'none') || ' / ' ||
      coalesce((select string_agg(left(m.workspace_id::text, 8), ',') from clinic_reception.members m where m.admin_id = p.id), 'none'));
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p.user_id::text, true);
    lst := null; err := null;
    begin
      perform set_config('role', 'authenticated', true);
      lst := to_jsonb(public.clinic_reception_workspaces());
      perform set_config('role', 'postgres', true);
    exception when others then err := left(sqlstate || ' ' || sqlerrm, 140); perform set_config('role', 'postgres', true); end;
    insert into xo values (left(p.id::text, 8), '1 workspaces() in order',
      coalesce(err, (select string_agg(left(coalesce(e->>'id', e #>> '{}'), 8) || ':' || coalesce(e->>'mode', '?'), ' , ' order by n) from jsonb_array_elements(case when jsonb_typeof(lst) = 'array' then lst else '[]' end) with ordinality x(e, n))));
    for wsx in select e from jsonb_array_elements(case when jsonb_typeof(lst) = 'array' then lst else '[]' end) e loop
      wsid := coalesce(wsx->>'id', wsx #>> '{}')::uuid; v := null; err := null;
      begin
        perform set_config('role', 'authenticated', true);
        v := public.clinic_reception_snapshot(wsid, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
        perform set_config('role', 'postgres', true);
      exception when others then err := left(sqlstate || ' ' || sqlerrm, 140); perform set_config('role', 'postgres', true); end;
      if err is not null then insert into xo values (left(p.id::text, 8), '2 ws ' || left(wsid::text, 8), 'ERR ' || err); continue; end if;
      insert into xo values (left(p.id::text, 8), '2 ws ' || left(wsid::text, 8),
        'xray svc ' || coalesce((select (e->>'department') from jsonb_array_elements(v->'services') e where e->>'code' = '0000005' limit 1), 'NONE')
        || '; doctors: ' || coalesce((select string_agg(left(e->>'id', 8) || '(' || coalesce(e->>'department', '') || ') scope0000005=' ||
              coalesce((v->'provider_service_scopes'->(e->>'id')) ? '0000005', false)::text, ' ; ')
            from jsonb_array_elements(v->'providers') e where e->>'doctor_key' = any (keys)), 'none of the 5'));
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select who, k, v from xo order by who, k;
rollback;
SQL
