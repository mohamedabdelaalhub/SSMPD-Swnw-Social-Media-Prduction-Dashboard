# READ-ONLY
# Reception chat 2 — owner: dental X-ray (0000005) «لسة ما نزلتش على الداشبورد» after #1365 was applied.
# Shows, per viewer (plain reception member, each of the 4 dentists' own logins via clinic_people.people.admin_id, the owner), what the
# screens' data actually carries: public.clinic_reception_snapshot (booking / «إضافة خدمة للزيارة» / multi-pick all filter services by
# data.services + data.provider_service_scopes[provider] + data.provider_restricted) and clinic_finance_doctor_contracts_all (contracts screen).
# Also the raw contract + scope rows. Writes nothing real: one transaction ending in ROLLBACK (plain BEGIN only for the temp table).
# Output: ids / codes / flags / counts only — no names, no patient data.
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
select '01 contract' q, left(c.id::text, 8) id, c.doctor_key, c.service_scope, c.status, c.valid_from, c.valid_to, c.rate, c.ended_at is null open
  from clinic_finance.doctor_contracts c where c.service_scope = '0000005' order by c.doctor_key;
select '02 scope' q, left(sc.provider_id::text, 8) provider, sc.service_code, to_jsonb(sc) - 'provider_id' - 'service_code' rest
  from clinic_reception.provider_service_scopes sc where sc.service_code = '0000005';
select '03 service' q, left(s.id::text, 8) id, s.code, s.department, s.active, s.price, coalesce((to_jsonb(s)->>'placeholder'), '') placeholder, left(s.workspace_id::text, 8) ws
  from clinic_reception.services s where s.code = '0000005';
create temp table dx_vis(who text, viewer text, k text, v text) on commit drop;
do $$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; d date := (now() at time zone 'Africa/Cairo')::date;
  provs constant uuid[] := array['deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a']::uuid[];
  p record; v jsonb; svc jsonb; pid uuid; err text; ca jsonb;
begin
  for p in
    (select 'reception' who, xr_a.id, xr_a.user_id from public.admins xr_a
      where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
        and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                         and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
        and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws)
      order by xr_a.created_at limit 1)
    union all
    (select 'dentist ' || pr.doctor_key, a.id, a.user_id from clinic_reception.providers pr
       join clinic_people.people pp on pp.doctor_key = pr.doctor_key and pp.admin_id is not null and pp.status <> 'ended'
       join public.admins a on a.id = pp.admin_id and a.active and a.user_id is not null
      where pr.id = any(provs))
    union all
    (select 'owner', a.id, a.user_id from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and a.user_id is not null)
  loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', p.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', p.user_id::text, true);
    v := null; err := null;
    begin
      perform set_config('role', 'authenticated', true);
      v := public.clinic_reception_snapshot(ws, d, d);
      perform set_config('role', 'postgres', true);
    exception when others then err := left(sqlstate || ' ' || sqlerrm, 140); perform set_config('role', 'postgres', true); end;
    insert into dx_vis values (p.who, left(p.id::text, 8), 'snapshot_err', coalesce(err, ''));
    if v is not null then
      select e into svc from jsonb_array_elements(coalesce(v->'services', '[]')) e where e->>'code' = '0000005' limit 1;
      insert into dx_vis values (p.who, left(p.id::text, 8), 'svc in services',
        coalesce(jsonb_build_object('dept', svc->'department', 'active', svc->'active', 'placeholder', svc->'placeholder', '_sl', svc->'_sl',
                                    'price_present', svc ? 'price')::text, 'MISSING'));
      insert into dx_vis values (p.who, left(p.id::text, 8), 'in catalog_unavailable',
        (select count(*)::text from jsonb_array_elements(coalesce(v->'catalog_unavailable', '[]')) x where x->>'code' = '0000005' or x->>'name' ~ 'أشعة أسنان'));
      foreach pid in array provs loop
        insert into dx_vis values (p.who, left(p.id::text, 8), 'prov ' || left(pid::text, 8),
          jsonb_build_object(
            'listed', exists (select 1 from jsonb_array_elements(coalesce(v->'providers', '[]')) x where x->>'id' = pid::text),
            'dept', (select x->>'department' from jsonb_array_elements(coalesce(v->'providers', '[]')) x where x->>'id' = pid::text),
            'scope_has_0000005', coalesce(v->'provider_service_scopes'->(pid::text), '[]') ? '0000005',
            'scope_n', jsonb_array_length(case when jsonb_typeof(v->'provider_service_scopes'->(pid::text)) = 'array' then v->'provider_service_scopes'->(pid::text) else '[]' end),
            'restricted', v->'provider_restricted'->(pid::text))::text);
      end loop;
    end if;
    if p.who = 'owner' then
      ca := null; err := null;
      begin
        perform set_config('role', 'authenticated', true);
        ca := to_jsonb(public.clinic_finance_doctor_contracts_all());
        perform set_config('role', 'postgres', true);
      exception when others then err := left(sqlstate || ' ' || sqlerrm, 140); perform set_config('role', 'postgres', true); end;
      insert into dx_vis values (p.who, left(p.id::text, 8), 'contracts_all err/type/keys',
        coalesce(err, '') || ' | ' || coalesce(jsonb_typeof(ca), '') || ' | ' ||
        coalesce((select string_agg(k, ',') from jsonb_object_keys(case when jsonb_typeof(ca) = 'object' then ca else '{}' end) k), ''));
      insert into dx_vis
      select p.who, left(p.id::text, 8), 'contracts_all 0000005 row',
             jsonb_build_object('path', path, 'doctor_key', r->'doctor_key', 'status', r->'status', 'scope', r->'service_scope', 'to', r->'valid_to')::text
        from (select 'root' path, e r from jsonb_array_elements(case when jsonb_typeof(ca) = 'array' then ca else '[]' end) e
              union all
              select kv.key, e from jsonb_each(case when jsonb_typeof(ca) = 'object' then ca else '{}' end) kv,
                                    jsonb_array_elements(case when jsonb_typeof(kv.value) = 'array' then kv.value else '[]' end) e) z
       where z.r::text ~ '0000005';
    end if;
  end loop;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $$;
select '04 view' q, who, viewer, k, v from dx_vis order by who, k;
rollback;
SQL
