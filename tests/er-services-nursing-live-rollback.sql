-- Live rollback check for 20261203010000_er_services_by_nursing.sql («خدمات الطوارئ بالتمريض»). ONE transaction ending in ROLLBACK, as
-- postgres. Applies the migration body, then on the LIVE workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3 as Mazen (RECEPTION, admin user
-- f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb, RPC only):
--   E0 the rule «التمريض» × 0000186: before false → after true
--   E1 walk-in «جلسة بخار نيبولايزر» 0000186 with the «التمريض» provider (no booking nurse) + arrive → ok
--   E2 «تنفيذ» without a performer → refused performer_required («مين نفّذ الخدمة؟»)
--   E3 «إنهاء الزيارة» (prepare_finish) before a nurse is chosen → refused performer_required / not ready
--   E4 «تنفيذ» with a nurse → completed, performed_by = nurse, executed_by = Mazen, doctor_fee 0 (0% unit agreement)
--   E5 an ER service NOT flagged nursing added under «التمريض» → performer_required, then completed with the nurse (fee 0)
--   E6 «إنهاء الزيارة» → visit completed
--   E7 walk-in 0000186 with a doctor of another department → still refused «الطبيب خارج تخصص الخدمة»
--   E8 Mazen's snapshot offers 0000186 under «التمريض» (provider_service_scopes), not under the other doctor
-- Nothing is kept. Output: ONE table (step, expected, actual, ok). No patient data.
begin;
set local lock_timeout = '5s';
select set_config('er_live.in_txn', 'yes', true);
do $$ begin
  if current_setting('er_live.in_txn', true) is distinct from 'yes' then
    raise exception 'NOT inside begin … rollback — nothing done; run the whole file as one transaction'; end if;
end $$;
-- >>> BEGIN migration body: supabase/migrations/20261203010000_er_services_by_nursing.sql (without begin / commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.provider_serves_code(uuid,text,text,date)') is null
     or to_regprocedure('clinic_reception.provider_restricted_departments(uuid)') is null
     or to_regprocedure('clinic_reception.order_is_nursing(uuid)') is null
     or to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)') is null then
    raise exception 'طبّق 20261126050000 و20261202110000 الأول'; end if;
  if to_regprocedure('clinic_reception.provider_serves_code_before_er_nursing(uuid,text,text,date)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the pair: in-center nursing provider × an active ER service
create function clinic_reception.er_nursing_serves(p_provider uuid, p_department text, p_code text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(nullif(btrim(coalesce(p_department, '')), ''), 'الطوارئ') = 'الطوارئ'
     and exists (select 1 from clinic_reception.providers p
                   join clinic_reception.services s on s.workspace_id = p.workspace_id and s.code = p_code and s.active and s.department = 'الطوارئ'
                  where p.id = p_provider and p.active and p.department = 'التمريض')
     and not ('الطوارئ' = any(clinic_reception.provider_restricted_departments(p_provider)))
$$;

alter function clinic_reception.provider_serves_code(uuid, text, text, date) rename to provider_serves_code_before_er_nursing;
create function clinic_reception.provider_serves_code(p_provider uuid, p_department text, p_code text, p_day date default null)
returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.provider_serves_code_before_er_nursing(p_provider, p_department, p_code, p_day)
      or clinic_reception.er_nursing_serves(p_provider, p_department, p_code)
$$;

-- «مين نفّذ الخدمة؟»: an ER order done by the nursing provider is a nursing order
alter function clinic_reception.order_is_nursing(uuid) rename to order_is_nursing_before_er;
create function clinic_reception.order_is_nursing(p_order uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.order_is_nursing_before_er(p_order)
      or exists (select 1 from clinic_reception.orders o
                   join clinic_reception.services s on s.id = o.service_id and s.department = 'الطوارئ'
                   join clinic_reception.providers p on p.id = o.provider_id and p.department = 'التمريض'
                  where o.id = p_order)
$$;

revoke all on function clinic_reception.er_nursing_serves(uuid, text, text),
  clinic_reception.provider_serves_code(uuid, text, text, date), clinic_reception.provider_serves_code_before_er_nursing(uuid, text, text, date),
  clinic_reception.order_is_nursing(uuid), clinic_reception.order_is_nursing_before_er(uuid) from public, anon, authenticated;

-- the booking screen: ER codes are part of the «التمريض» provider's scope (live workspace only — the trial gate is department-only)
alter function public.clinic_reception_snapshot(uuid, date, date) rename to snapshot_before_er_nursing;
alter function public.snapshot_before_er_nursing(uuid, date, date) set schema clinic_reception;
create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare result jsonb; cur jsonb; codes jsonb; r record;
begin
  result := clinic_reception.snapshot_before_er_nursing(p_workspace, p_from, p_to);
  if not exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live') then return result; end if;
  select coalesce(jsonb_agg(distinct s.code), '[]'::jsonb) into codes from clinic_reception.services s
   where s.workspace_id = p_workspace and s.active and s.department = 'الطوارئ' and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false);
  if codes = '[]'::jsonb then return result; end if;
  cur := coalesce(result->'provider_service_scopes', '{}'::jsonb);
  for r in select p.id from clinic_reception.providers p
            where p.workspace_id = p_workspace and p.active and p.department = 'التمريض'
              and not ('الطوارئ' = any(clinic_reception.provider_restricted_departments(p.id))) loop
    cur := jsonb_set(cur, array[r.id::text], (select coalesce(jsonb_agg(distinct x), '[]'::jsonb) from (
             select jsonb_array_elements_text(case when jsonb_typeof(cur->(r.id::text)) = 'array' then cur->(r.id::text) else '[]'::jsonb end) x
             union select jsonb_array_elements_text(codes)) q));
  end loop;
  return result || jsonb_build_object('provider_service_scopes', cur);
end $$;

-- the wrapper gets exactly the privileges of the function it wraps
do $$ declare x record; begin
  execute 'revoke all on function public.clinic_reception_snapshot(uuid,date,date) from public, anon, authenticated';
  for x in select a.grantee, a.privilege_type from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) a
            where p.oid = 'clinic_reception.snapshot_before_er_nursing(uuid,date,date)'::regprocedure and a.grantee <> p.proowner loop
    execute format('grant %s on function public.clinic_reception_snapshot(uuid,date,date) to %s', x.privilege_type,
                   case when x.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(x.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_reception.snapshot_before_er_nursing(uuid,date,date) from public, anon, authenticated';
end $$;
-- >>> END migration body <<<
create temp table er_live(n serial, step text, expected text, actual text, ok boolean);
grant insert, select on er_live to authenticated; grant usage on sequence er_live_n_seq to authenticated;
do $$
declare mazen uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; ws uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; mz uuid; np uuid; od record;
  s186 record; ssut record; nurse uuid; src text; pat uuid; pat2 uuid; ap uuid; vis uuid; r jsonb; err text; hint text; o record; g jsonb; vs text;
  osut uuid; snap jsonb; today date := (now() at time zone 'Africa/Cairo' - interval '4 hours')::date;
begin
  select id into mz from public.admins where user_id = mazen and active limit 1;
  select p.id into np from clinic_reception.providers p where p.workspace_id = ws and p.active and p.department = 'التمريض'
   order by (p.name = 'التمريض') desc, p.name limit 1;
  select s.id, s.code, s.name, s.price, s.nursing into s186 from clinic_reception.services s
   where s.workspace_id = ws and s.active and s.code = '0000186' and s.department = 'الطوارئ' limit 1;
  -- an ER service NOT flagged nursing (proves the new «مين نفّذ الخدمة؟» rule) — simple: no supplies list, no device
  select s.id, s.code, s.name into ssut from clinic_reception.services s
   where s.workspace_id = ws and s.active and s.department = 'الطوارئ' and not s.nursing and not coalesce(s.placeholder, false)
     and not coalesce(s.requires_device, false) and jsonb_array_length(coalesce(to_jsonb(s)->'bom', '[]'::jsonb)) = 0
     and not clinic_reception.is_basic_service(s.department, s.name)
   order by s.price, s.name limit 1;
  -- a doctor of another department (not «التمريض», not «الطوارئ») who does not serve 0000186
  select p.id, p.name, p.department into od from clinic_reception.providers p
   where p.workspace_id = ws and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null
     and p.department not in ('التمريض', 'الطوارئ', 'التمريض المنزلي', 'خدمات الكشف')
     and not clinic_reception.provider_serves_code(p.id, 'الطوارئ', '0000186', today)
     and exists (select 1 from clinic_reception.availability a where a.provider_id = p.id and a.ends_at > now())
   order by p.name limit 1;
  select a.id into nurse from public.admins a where a.active and clinic_reception.performer_ok(a.id)
   order by public.has_role_for(a.id, 'nursing') desc, a.created_at limit 1;
  select a.source into src from clinic_reception.appointments a where a.workspace_id = ws and a.source is not null
     and a.source not in ('unknown', 'doctor_referral', 'own_patient', 'referral') group by a.source order by count(*) desc limit 1;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  select x.id into pat2 from clinic_reception.patients x where x.workspace_id = ws and x.id <> pat
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled','no_show') and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  insert into er_live(step, expected, actual, ok) values ('setup', 'live ws + Mazen + «التمريض» provider + 0000186 (الطوارئ) + other-dept doctor + nurse + source + 2 patients',
    'ws ' || coalesce((select mode from clinic_reception.workspaces where id = ws), '?') || ' · 0000186 ' || coalesce(s186.name || ' ' || s186.price || ' nursing=' || s186.nursing, 'MISSING')
      || ' · ER not-nursing ' || coalesce(ssut.code || ' ' || ssut.name, 'none') || ' · other doctor dept ' || coalesce(od.department, '—')
      || ' · nursing provider ' || (np is not null) || ' · nurse ' || (nurse is not null) || ' · source ' || coalesce(src, '—'),
    mz is not null and np is not null and s186.id is not null and od.id is not null and nurse is not null and src is not null and pat is not null and pat2 is not null
      and (select mode from clinic_reception.workspaces where id = ws) = 'live');
  if mz is null or np is null or s186.id is null or od.id is null or nurse is null or src is null or pat is null or pat2 is null then return; end if;
  insert into er_live(step, expected, actual, ok) values ('E0 rule: «التمريض» × 0000186 before → after this file', 'false → true',
    clinic_reception.provider_serves_code_before_er_nursing(np, 'الطوارئ', '0000186', today)::text || ' → ' || clinic_reception.provider_serves_code(np, 'الطوارئ', '0000186', today)::text,
    clinic_reception.provider_serves_code(np, 'الطوارئ', '0000186', today));
  g := clinic_reception.shift_guard_state();
  if coalesce((g->>'locked')::boolean, false) then  -- the shift guard is not what is tested
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', mazen, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mazen::text, true);
  -- E1 walk-in 0000186 with «التمريض» (no booking nurse) + arrive
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat, 'provider_id', np, 'service_id', s186.id, 'same_day_ok', true,
           'source', src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid());
    ap := (r->>'id')::uuid;
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'session'), gen_random_uuid()); vis := (r->>'id')::uuid;
    err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  insert into er_live(step, expected, actual, ok) values ('E1 Mazen walk-in «جلسة بخار نيبولايزر» 0000186 with «التمريض» + arrive', 'ok · visit open',
    err || ' · provider nursing ' || coalesce((select (provider_id = np)::text from clinic_reception.appointments where id = ap), '?'), err = 'ok' and vis is not null);
  if err <> 'ok' then return; end if;
  select id, status, price into o from clinic_reception.orders where visit_id = vis and service_id = s186.id order by created_at limit 1;
  -- E2 «تنفيذ» without a performer → asks (performer_required)
  execute 'set local role authenticated'; hint := null;
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', o.id, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'executed';
  exception when others then err := 'refused'; get stacked diagnostics hint = pg_exception_hint; end;
  execute 'reset role';
  insert into er_live(step, expected, actual, ok) values ('E2 Mazen «تنفيذ» 0000186 / «التمريض», no performer', 'refused · performer_required',
    err || ' · ' || coalesce(hint, ''), err = 'refused' and hint = 'performer_required');
  -- E3 «إنهاء الزيارة» step 1 without a performer → asks too
  execute 'set local role authenticated'; hint := null;
  begin r := public.clinic_reception_journey_prepare_finish(ws, ap, gen_random_uuid()); err := 'ok';
  exception when others then err := 'refused: ' || sqlerrm; get stacked diagnostics hint = pg_exception_hint; end;
  execute 'reset role';
  insert into er_live(step, expected, actual, ok) values ('E3 Mazen «إنهاء الزيارة» (prepare_finish) before choosing the nurse', 'refused · performer_required (or not ready)',
    err || ' · ' || coalesce(hint, '') || ' · ready ' || coalesce(r->>'ready', '—') || ' · ' || coalesce((select status from clinic_reception.orders where id = o.id), '?'),
    (hint = 'performer_required' or (err = 'ok' and not coalesce((r->>'ready')::boolean, false))) and (select status from clinic_reception.orders where id = o.id) = 'ordered');
  r := null;
  -- E4 «تنفيذ» with the nurse → completed, performed_by nurse, no doctor fee
  execute 'set local role authenticated';
  begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', o.id, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run', 'performer_id', nurse), gen_random_uuid()); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select x.status, x.performed_by, x.executed_by, x.doctor_fee, x.net_revenue, ag.rate into o
    from clinic_reception.orders x left join clinic_reception.doctor_agreements ag on ag.id = x.agreement_id where x.id = o.id;
  insert into er_live(step, expected, actual, ok) values ('E4 Mazen «تنفيذ» with the nurse', 'completed · performed_by nurse · executed_by Mazen · doctor_fee 0 (0% unit agreement)',
    err || ' · ' || coalesce(o.status, '?') || ' · nurse ' || coalesce((o.performed_by = nurse)::text, 'empty') || ' · mazen ' || coalesce((o.executed_by = mz)::text, '?')
      || ' · fee ' || coalesce(o.doctor_fee::text, '?') || ' · rate ' || coalesce(o.rate::text, '—') || ' · net ' || coalesce(o.net_revenue::text, '?'),
    err = 'ok' and o.status = 'completed' and o.performed_by = nurse and o.executed_by = mz and o.doctor_fee = 0);
  -- E5 an ER service NOT flagged nursing, added under «التمريض» → nursing by the new rule (asks), then with the nurse
  if ssut.id is null then
    insert into er_live(step, expected, actual, ok) values ('E5 ER service not flagged nursing under «التمريض»', 'n/a', 'no simple non-nursing ER service on live', true);
  else
    hint := null;
    -- every read of clinic_reception.* runs as postgres; only the RPC calls run as Mazen (authenticated)
    execute 'set local role authenticated';
    begin
      r := public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', ssut.id, 'provider_id', np, 'quantity', 1), gen_random_uuid());
      err := 'added';
    exception when others then err := 'ERROR order_add ' || sqlerrm; end;
    execute 'reset role';
    if err = 'added' then
      select id into osut from clinic_reception.orders where visit_id = vis and service_id = ssut.id order by created_at desc limit 1;
      execute 'set local role authenticated';
      begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', osut, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run'), gen_random_uuid()); err := 'executed';
      exception when others then err := 'refused'; get stacked diagnostics hint = pg_exception_hint; end;
      begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', osut, 'additional_confirmed', false, 'materials', '[]'::jsonb, 'material_note', 'dry-run', 'performer_id', nurse), gen_random_uuid());
      exception when others then err := err || ' · then ERROR ' || sqlerrm; end;
      execute 'reset role';
    end if;
    insert into er_live(step, expected, actual, ok) values ('E5 «' || ssut.name || '» (الطوارئ, not flagged) added under «التمريض»: «تنفيذ» without → with the nurse',
      'refused performer_required → completed · performed_by nurse · fee 0',
      err || ' · ' || coalesce(hint, '') || ' → ' || coalesce((select status || ' · nurse ' || coalesce((performed_by = nurse)::text, 'empty') || ' · fee ' || doctor_fee from clinic_reception.orders where id = osut), '?'),
      err = 'refused' and hint = 'performer_required' and (select status = 'completed' and performed_by = nurse and doctor_fee = 0 from clinic_reception.orders where id = osut));
  end if;
  -- E6 «إنهاء الزيارة» now goes through
  execute 'set local role authenticated';
  begin
    r := public.clinic_reception_journey_prepare_finish(ws, ap, gen_random_uuid());
    perform public.clinic_reception_journey_command(ws, 'visit_complete', jsonb_build_object('appointment_id', ap, 'reason', 'dry-run', 'missing_ack', true), gen_random_uuid());
    err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  select status into vs from clinic_reception.visits where id = vis;
  insert into er_live(step, expected, actual, ok) values ('E6 Mazen «إنهاء الزيارة» after the nurse was chosen', 'ready · visit completed',
    err || ' · ready ' || coalesce(r->>'ready', '?') || ' · ' || coalesce(vs, '?'), err = 'ok' and vs = 'completed');
  -- E7 an ER service with a doctor of another department is still refused
  execute 'set local role authenticated';
  begin
    perform public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat2, 'provider_id', od.id, 'service_id', s186.id, 'same_day_ok', true,
           'source', src, 'source_evidence', 'patient', 'payer_kind', 'cash'), gen_random_uuid());
    err := 'booked';
  exception when others then err := 'refused: ' || sqlerrm; end;
  execute 'reset role';
  insert into er_live(step, expected, actual, ok) values ('E7 Mazen walk-in 0000186 with a doctor of «' || od.department || '»', 'refused · «الطبيب خارج تخصص الخدمة»',
    err, err like 'refused:%الطبيب خارج تخصص الخدمة%');
  -- E8 the booking screen: «التمريض» offers 0000186 (snapshot as Mazen)
  execute 'set local role authenticated';
  begin snap := public.clinic_reception_snapshot(ws, today, today); err := 'ok';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  execute 'reset role';
  insert into er_live(step, expected, actual, ok) values ('E8 Mazen snapshot: provider_service_scopes of «التمريض» has 0000186; other doctor not', 'true · false',
    err || ' · ' || coalesce((snap->'provider_service_scopes'->(np::text)) ? '0000186', false)::text || ' · ' || coalesce((snap->'provider_service_scopes'->(od.id::text)) ? '0000186', false)::text,
    err = 'ok' and coalesce((snap->'provider_service_scopes'->(np::text)) ? '0000186', false) and not coalesce((snap->'provider_service_scopes'->(od.id::text)) ? '0000186', false));
end $$;
-- the Masa auto picker re-checked after the body (this file touches clinic_reception.provider_serves_code), as postgres
-- >>> BEGIN masa-auto-service-check (same text in tests/masa-auto-service-live-check.sql; CI: tests/masa-auto-service-guard.cjs) <<<
-- Re-runs the auto picker on the REAL Masa bookings of the last 7 days and compares the department of the picked service with
-- the doctor's own departments (home / provider_departments / scope row). Expected: 0 outside. Reads only.
create function pg_temp.masa_chk_member(p_provider uuid, p_department text, p_code text) returns boolean language sql stable as $f$
  select exists (select 1 from clinic_reception.providers p where p.id = p_provider and p.department = p_department)
      or exists (select 1 from clinic_reception.provider_departments d where d.provider_id = p_provider and d.department = p_department)
      or exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = p_provider and sc.service_code = p_code)
$f$;
create temp table masa_chk as
  with pairs as (select e.provider_id, e.needed_service, count(*) n from clinic_reception.external_bookings e
                  where e.source = 'masa' and e.created_at >= now() - interval '7 days' and e.provider_id is not null group by 1, 2)
  select x.provider_id, x.needed_service, x.n, s.department svc_dept, s.code, s.name svc_name, s.is_home, s.placeholder
    from (select pr.provider_id, pr.needed_service, pr.n, clinic_reception.auto_time_service(p.workspace_id, pr.provider_id, pr.needed_service) svc
            from pairs pr join clinic_reception.providers p on p.id = pr.provider_id) x
    left join clinic_reception.services s on s.id = x.svc;
create temp table masa_chk_result(n serial, step text, expected text, actual text, ok boolean);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: Masa bookings of the last 7 days re-picked (once per doctor + Masa text)', '> 0 (info)',
       coalesce(sum(n), 0) || ' bookings / ' || count(*) || ' pairs (' || coalesce(sum(n) filter (where code is null), 0) || ' → wait for staff)', true from masa_chk;
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked service outside the doctor''s departments', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk where code is not null and not pg_temp.masa_chk_member(provider_id, svc_dept, code);
insert into masa_chk_result(step, expected, actual, ok)
select 'masa check: picked a home / placeholder / non-consult service for a consult text', '0', coalesce(sum(n), 0)::text, coalesce(sum(n), 0) = 0
  from masa_chk c
 where c.code is not null and clinic_reception.consult_kind(c.needed_service) is not null
   and (c.is_home or coalesce(c.placeholder, false) or not clinic_reception.consult_pickable(c.svc_name));
-- >>> END masa-auto-service-check <<<
insert into er_live(step, expected, actual, ok) select step, expected, actual, ok from masa_chk_result order by n;
select step, expected, actual, ok from er_live order by n;
rollback;
