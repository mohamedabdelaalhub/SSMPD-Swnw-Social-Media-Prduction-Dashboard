-- Live rollback check for «بدون ميعاد بكذا خدمة» (no migration — client change only). ONE transaction ending in ROLLBACK, run as postgres.
-- Proves the server path the screen uses, AS MAZEN (reception, live member): walk_in (book at now) → arrive → order_add ×2 on the SAME
-- visit (the existing «إضافة خدمة للزيارة» command) → the visit has 3 ordered services and ONE visit; the same service again on that visit is
-- answered by the duplicate-service rule (shown to the user as the refused line). Prefers a lab department; any live provider with ≥ 3
-- active services in its department otherwise. Nothing is kept. Output is ONE table (step, expected, actual, ok), no patient data.
begin;
set local lock_timeout = '5s';
select set_config('wx_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('wx_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
create temp table wx_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on wx_live to authenticated; grant usage on sequence wx_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; ws uuid; pr record; ids uuid[]; pat uuid; ap uuid; vis uuid; r jsonb; err text; n int; nv int;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select p.id, p.department, p.name into pr from clinic_reception.providers p
   where p.workspace_id = ws and p.active
     and (select count(*) from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.department = p.department) >= 3
   order by (p.department ~ 'معمل|تحاليل|مختبر') desc, p.name limit 1;
  select array_agg(id) into ids from (select s.id from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false)
     and s.department = pr.department order by s.minutes, s.name limit 3) x;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  insert into wx_live(step, expected, actual, ok) values ('setup', 'provider + 3 services + patient', coalesce(pr.department, '—') || ' · ' || coalesce(array_length(ids, 1), 0) || ' services', pr.id is not null and array_length(ids, 1) = 3 and pat is not null);
  if pr.id is null or array_length(ids, 1) < 3 or pat is null then return; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', pr.id, 'service_id', ids[1], 'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
    ap := (r->>'id')::uuid; err := 'booked';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  insert into wx_live(step, expected, actual, ok) values ('W1 Mazen: «حضور بدون ميعاد» (walk_in)', 'booked', err, ap is not null);
  if ap is not null then
    begin r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'lab'), gen_random_uuid()); vis := (r->>'id')::uuid; err := 'arrived';
    exception when others then err := 'ERROR ' || sqlerrm; end;
    insert into wx_live(step, expected, actual, ok) values ('W2 Mazen: «تسجيل حضور» → the visit id comes back', 'arrived + visit id', err || coalesce(' · ' || left(vis::text, 8), ''), vis is not null);
  end if;
  if vis is not null then
    begin
      perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', ids[2], 'provider_id', pr.id, 'quantity', 1), gen_random_uuid());
      perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', ids[3], 'provider_id', pr.id, 'quantity', 1), gen_random_uuid()); err := 'added 2';
    exception when others then err := 'ERROR ' || sqlerrm; end;
    insert into wx_live(step, expected, actual, ok) values ('W3 Mazen: order_add ×2 on the same visit (= «إضافة خدمة للزيارة»)', 'added 2', err, err = 'added 2');
    begin perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', ids[2], 'provider_id', pr.id, 'quantity', 1), gen_random_uuid()); err := 'accepted';
    exception when others then err := 'refused: ' || sqlerrm; end;
    insert into wx_live(step, expected, actual, ok) values ('W4 same service again on that visit (info: shown as the refused line)', 'refused or accepted — info', err, true);
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if vis is not null then
    select count(*) into n from clinic_reception.orders o where o.visit_id = vis and o.status <> 'cancelled' and o.service_id = any(ids);
    select count(*) into nv from clinic_reception.visits v where v.appointment_id = ap;
    insert into wx_live(step, expected, actual, ok) values ('W5 one visit with the 3 services', '1 visit · ≥ 3 orders', nv || ' visit · ' || n || ' orders', nv = 1 and n >= 3);
  end if;
end $$;
select step, expected, actual, ok from wx_live order by n;
rollback;
