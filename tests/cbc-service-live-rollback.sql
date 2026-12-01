-- Live dry run of 20261201010000_cbc_service. Ends in ROLLBACK: nothing is kept.
-- Run from the repository root: psql -v ON_ERROR_STOP=1 -f tests/cbc-service-run.psql
--   (the wrapper loads the migration with a TEST price while the real one is not set yet, and the rollback).
-- Rule 9 as real accounts: a real reception member of the live workspace (capability book) loads «تشغيل اليوم»
-- (clinic_reception_snapshot — this is what syncs the catalogue), must find CBC at the Sono price, then books it for an existing patient
-- (book in an open availability window, else walk_in). The booking is undone inside the test. A final table lists every expected step;
-- a step that could not run is false «did not run».
begin;
create temp table cbc_results(step text, ok boolean, note text);
select 'before: CBC services' part, count(*) from public.pricing_services where active and name ~* '(^|[^a-z])cbc([^a-z]|$)|complete blood (picture|count)';
select 'before: proposal' part, status, name, category from clinic_prices.service_proposals where id::text like 'f68e6cb1%';
:body
select 'after: service' part, s.name, s.category, s.base_price, s.booking_enabled, s.booking_code, s.booking_department, s.booking_minutes
  from public.pricing_services s where s.id = (select (details->>'service_id')::uuid from clinic_prices.audit where action = 'cbc_service' and details->>'migration' = '20261201010000');
select 'after: proposal' part, status, left(review_note, 60) note from clinic_prices.service_proposals where id::text like 'f68e6cb1%';
select 'after: syndicate lines linked' part, l->>'list' list, l->>'price' price from clinic_prices.audit a, jsonb_array_elements(a.details->'linked') l
 where a.action = 'cbc_service' and a.details->>'migration' = '20261201010000' order by 2;
do $$
declare ws uuid; rec uuid; rec_role text; sid uuid; price numeric; snap jsonb; svc jsonb; pat uuid; av record; res jsonb; tried int := 0; booked text; err text;
        wins jsonb; lab_provider uuid;
begin
  sid := (select (details->>'service_id')::uuid from clinic_prices.audit where action = 'cbc_service' and details->>'migration' = '20261201010000');
  price := (select (details->>'sono_price')::numeric from clinic_prices.audit where action = 'cbc_service' and details->>'migration' = '20261201010000');
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.appointments a where a.workspace_id = w.id) desc, w.id limit 1;
  select ad.user_id, ad.role into rec, rec_role from public.admins ad join clinic_reception.members m on m.admin_id = ad.id and m.workspace_id = ws
   where ad.active and ad.user_id is not null and 'book' = any(m.capabilities) order by (ad.role = 'reception') desc, ad.created_at limit 1;
  if ws is null or rec is null then insert into cbc_results values ('reception finds CBC', false, 'did not run: no live workspace / reception member'); return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec::text, true);
  execute 'set local role authenticated';
  begin
    snap := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
    select s into svc from jsonb_array_elements(snap->'services') s where (s->>'name') ~* 'cbc' and coalesce((s->>'active')::boolean, true) limit 1;
    execute 'reset role';
    insert into cbc_results values ('reception finds CBC', svc is not null and (svc->>'price')::numeric = price,
      'role ' || rec_role || ': ' || coalesce(svc->>'code', '-') || ' / ' || coalesce(svc->>'name', 'NOT in «تشغيل اليوم»') || ' / ' || coalesce(svc->>'price', '-') || ' (Sono ' || price || ')');
  exception when others then execute 'reset role'; insert into cbc_results values ('reception finds CBC', false, 'role ' || rec_role || ': ' || sqlerrm); return; end;
  if svc is null then insert into cbc_results values ('reception books CBC', false, 'did not run: CBC not found'); return; end if;
  select p.id into pat from clinic_reception.patients p where p.workspace_id = ws order by p.created_at desc limit 1;
  -- the open availability windows are read HERE, as the owner (reception users have no table access); the booking itself goes only
  -- through the public RPC clinic_reception_command, exactly like the screen. Every try is undone (the inner block raises at the end).
  select coalesce(jsonb_agg(jsonb_build_object('provider_id', a.provider_id, 't', greatest(a.starts_at, date_trunc('hour', now()) + interval '2 hours')) order by a.starts_at), '[]')
    into wins from (select * from clinic_reception.availability a where a.workspace_id = ws and a.ends_at > now() + interval '3 hours' order by a.starts_at limit 20) a;
  select pr.id into lab_provider from clinic_reception.providers pr where pr.workspace_id = ws and pr.active and pr.department = svc->>'department' order by pr.name limit 1;
  begin
    execute 'set local role authenticated';
    for av in select (w->>'provider_id')::uuid provider_id, (w->>'t')::timestamptz t from jsonb_array_elements(wins) w loop
      tried := tried + 1;
      begin
        res := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', av.provider_id, 'service_id', svc->>'id',
                 'starts_at', av.t, 'payer_kind', 'cash', 'confirm_duplicate', true), gen_random_uuid());
        booked := 'book: ' || coalesce(res->>'id', res::text); exit;
      exception when others then err := sqlerrm; end;
    end loop;
    if booked is null then
      begin
        res := public.clinic_reception_command(ws, 'walk_in', jsonb_strip_nulls(jsonb_build_object('patient_id', pat, 'provider_id', lab_provider, 'service_id', svc->>'id', 'payer_kind', 'cash', 'confirm_duplicate', true)), gen_random_uuid());
        booked := 'walk_in: ' || coalesce(res->>'id', res::text);
      exception when others then err := coalesce(err || ' | ', '') || 'walk_in: ' || sqlerrm; end;
    end if;
    raise exception using errcode = 'P0001', message = 'cbc-undo', detail = coalesce(booked, '');
  exception when others then
    if sqlerrm = 'cbc-undo' then null; else err := coalesce(err || ' | ', '') || sqlerrm; end if;
  end;
  execute 'reset role';
  insert into cbc_results values ('reception books CBC', booked is not null, coalesce(booked, 'refused after ' || tried || ' window(s): ' || coalesce(err, '?')) || ' (undone)');
end $$;
select 'expected steps' part, e.step, coalesce(d.ok, false) ok, coalesce(d.note, 'did not run') note
  from (values (1, 'reception finds CBC'), (2, 'reception books CBC')) e(n, step) left join cbc_results d on d.step = e.step order by e.n;
create temp table cbc_a as select count(*) n from clinic_prices.audit where action = 'cbc_service';
:body
select 're-run is a no-op (must be t)' part, (select count(*) from clinic_prices.audit where action = 'cbc_service') = (select n from cbc_a) ok;
:rb
select 'rollback: no CBC service, proposal pending, no linked items (must be t)' part,
  not exists (select 1 from public.pricing_services where active and name ~* '(^|[^a-z])cbc([^a-z]|$)|complete blood (picture|count)')
  and (select status from clinic_prices.service_proposals where id::text like 'f68e6cb1%') = 'pending'
  and not exists (select 1 from clinic_prices.items where source_ref->>'migration' = '20261201010000')
  and not exists (select 1 from clinic_prices.audit where action = 'cbc_service') ok;
rollback;
