-- Live rollback check for «＋ خدمات متعددة» (no migration — client change only). ONE transaction ending in ROLLBACK, run as postgres.
-- Proves the server path the screen uses, AS MAZEN (reception, live member): walk_in → arrive → order_add ×10 on the SAME visit, one call
-- per line exactly as «أضف الكل (10)» sends them (visit_id, service_id, provider_id, quantity 1) → one visit with 11 ordered services.
-- Prefers the lab department (≥ 11 active services); any live provider with ≥ 11 services in its department otherwise.
-- Nothing is kept. Output is ONE table (step, expected, actual, ok), no patient data.
begin;
set local lock_timeout = '5s';
select set_config('lm_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('lm_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
create temp table lm_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on lm_live to authenticated; grant usage on sequence lm_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; ws uuid; pr record; ids uuid[]; pat uuid; ap uuid; vis uuid; r jsonb; err text; n int; nv int; i int; good int := 0; bad text := '';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select p.id, p.department, p.name into pr from clinic_reception.providers p
   where p.workspace_id = ws and p.active
     and (select count(*) from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.department = p.department) >= 11
   order by (p.department ~ 'معمل|تحاليل|مختبر') desc, p.name limit 1;
  select array_agg(id) into ids from (select s.id from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false)
     and s.department = pr.department order by s.minutes, s.name limit 11) x;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  insert into lm_live(step, expected, actual, ok) values ('setup', 'provider + 11 services + patient', coalesce(pr.department, '—') || ' · ' || coalesce(array_length(ids, 1), 0) || ' services', pr.id is not null and array_length(ids, 1) = 11 and pat is not null);
  if pr.id is null or array_length(ids, 1) < 11 or pat is null then return; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', pr.id, 'service_id', ids[1], 'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
    ap := (r->>'id')::uuid; err := 'booked';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  insert into lm_live(step, expected, actual, ok) values ('L1 Mazen: walk_in (one service)', 'booked', err, ap is not null);
  if ap is not null then
    begin r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'lab'), gen_random_uuid()); vis := (r->>'id')::uuid; err := 'arrived';
    exception when others then err := 'ERROR ' || sqlerrm; end;
    insert into lm_live(step, expected, actual, ok) values ('L2 Mazen: arrive → open visit', 'arrived + visit id', err, vis is not null);
  end if;
  if vis is not null then
    for i in 2..11 loop
      begin
        perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', ids[i], 'provider_id', pr.id, 'quantity', 1), gen_random_uuid());
        good := good + 1;
      exception when others then bad := bad || ' #' || i || ': ' || left(sqlerrm, 80); end;
    end loop;
    insert into lm_live(step, expected, actual, ok) values ('L3 Mazen: «أضف الكل (10)» = order_add ×10, one call per line', '10 added, 0 refused', good || ' added' || coalesce(nullif(bad, ''), ', 0 refused'), good = 10);
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if vis is not null then
    select count(*) into n from clinic_reception.orders o where o.visit_id = vis and o.status = 'ordered' and o.service_id = any(ids) and o.quantity = 1 and o.provider_id = pr.id;
    select count(*) into nv from clinic_reception.visits v where v.appointment_id = ap;
    insert into lm_live(step, expected, actual, ok) values ('L4 one visit with all 11 services (quantity 1, same provider)', '1 visit · 11 orders', nv || ' visit · ' || n || ' orders', nv = 1 and n = 11);
  end if;
end $$;
select step, expected, actual, ok from lm_live order by n;
rollback;
