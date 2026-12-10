# READ-ONLY
# Reception chat 2 — owner bug: quick booking «أشعة أسنان» auto-picks the radiologist and drops the X-ray when the dentist is chosen.
# DOM repro with a hand-made snapshot does NOT reproduce it, so this dumps exactly what the booking window gets from the live
# snapshot for the X-ray service (0000005) and the radiologist (64eb29c1…) + the 4 dentists, as the OWNER's JWT and a plain reception
# member's JWT: the service row (minus pricing_evidence), every snapshot key that mentions the service id / code or those providers,
# their provider rows (keys + department/active/capacity/booking_gap/doctor_key — no names), scopes, restrictions, consultation scopes,
# basic_service_ids membership, and today's availability / appointments counts per provider. One transaction ending in ROLLBACK.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table xd(who text, k text, v text) on commit drop;
do $$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; d date := (now() at time zone 'Africa/Cairo')::date;
  p record; v jsonb; err text; sid text; pv record; k text;
  provs constant text[] := array['deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a'];
  rad text;
begin
  select id::text into rad from clinic_reception.providers where workspace_id = ws and id::text like '64eb29c1%' limit 1;
  for p in
    (select 'owner' who, a.user_id from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and a.user_id is not null)
    union all
    (select 'reception', xr_a.user_id from public.admins xr_a
      where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
        and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                         and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
        and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws)
      order by xr_a.created_at limit 1)
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p.user_id::text, true);
    v := null; err := null;
    begin
      perform set_config('role', 'authenticated', true);
      v := public.clinic_reception_snapshot(ws, d, d);
      perform set_config('role', 'postgres', true);
    exception when others then err := left(sqlstate || ' ' || sqlerrm, 160); perform set_config('role', 'postgres', true); end;
    if err is not null then insert into xd values (p.who, 'ERR', err); continue; end if;
    select e->>'id' into sid from jsonb_array_elements(v->'services') e where e->>'code' = '0000005' limit 1;
    insert into xd values (p.who, 'radiologist id', coalesce(rad, 'NOT FOUND'));
    insert into xd select p.who, 'svc 0000005', (e - 'pricing_evidence' - 'name')::text from jsonb_array_elements(v->'services') e where e->>'code' = '0000005';
    insert into xd values (p.who, 'basic_service_ids has it', coalesce((v->'basic_service_ids') ? sid, false)::text);
    -- every top-level key whose text mentions the service id / code (where the booking window could filter on)
    for k in select key from jsonb_each(v) loop
      if (v->k)::text like '%' || sid || '%' or (v->k)::text like '%"0000005"%' then
        insert into xd values (p.who, 'key mentions svc', k || ' (' || octet_length((v->k)::text) || ' B)');
      end if;
    end loop;
    for pv in select unnest(array_append(provs, rad)) pid loop
      insert into xd select p.who, 'provider ' || left(pv.pid, 8), (e - 'name')::text from jsonb_array_elements(v->'providers') e where e->>'id' = pv.pid;
      insert into xd values (p.who, 'scope ' || left(pv.pid, 8), coalesce(v->'provider_service_scopes'->pv.pid, 'null')::text);
      insert into xd values (p.who, 'restricted ' || left(pv.pid, 8), coalesce(v->'provider_restricted'->pv.pid, 'null')::text);
      insert into xd values (p.who, 'consult ' || left(pv.pid, 8), coalesce(v->'consultation_scopes'->pv.pid, 'null')::text);
      insert into xd values (p.who, 'avail today ' || left(pv.pid, 8),
        (select count(*) || ' rows; now inside: ' || coalesce(bool_or(now() between (a->>'starts_at')::timestamptz and (a->>'ends_at')::timestamptz), false)
           from jsonb_array_elements(coalesce(v->'availability', '[]')) a where a->>'provider_id' = pv.pid));
      -- any other key that is an object keyed by provider id
      for k in select key from jsonb_each(v) where jsonb_typeof(value) = 'object' and value ? pv.pid
                 and key not in ('provider_service_scopes', 'provider_restricted', 'consultation_scopes') loop
        insert into xd values (p.who, 'other ' || k || ' ' || left(pv.pid, 8), left((v->k->pv.pid)::text, 300));
      end loop;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select who, k, v from xd order by who, k;
rollback;
SQL
