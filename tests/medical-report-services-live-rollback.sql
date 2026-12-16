-- Live dry run of 20261216010000_medical_report_services. Ends in ROLLBACK: nothing is kept.
-- The migration body runs verbatim (between the body markers), then the checks, then everything is undone.
-- Rule 9 with THROWAWAY accounts (docs/LIVE-TESTS.md): a throwaway reception login, member of the live workspace (view / book / execute),
-- loads «تشغيل اليوم» (clinic_reception_snapshot — this is what syncs the catalogue) and must find both report services at 150 / 250,
-- then registers a walk-in for a THROWAWAY patient with each service under the unit provider «التقارير الطبية».
-- Expected: 9 PASS rows (mr_result), 0 FAIL.
begin;
create temp table mr_result(n serial, step text, ok boolean, note text);
-- >>> body >>>
do $$
declare
  dept constant text := 'التقارير الطبية';
  svc constant jsonb := '[{"name":"تقرير طبي مع كشف","price":150},{"name":"تقرير طبي بدون كشف","price":250}]';
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  lst uuid; n int; x jsonb; sid uuid; code text; ids jsonb := '[]'; items jsonb := '[]'; provs jsonb := '[]'; w record; pid uuid; br text;
begin
  if exists (select 1 from clinic_prices.audit where action = 'medical_report_services' and details->>'migration' = '20261216010000') then
    raise notice 'medical report services already added by this migration — nothing to do'; return;
  end if;
  if actor is null then raise exception 'no actor for the audit'; end if;
  if exists (select 1 from public.pricing_services where name in ('تقرير طبي مع كشف', 'تقرير طبي بدون كشف')) then
    raise exception 'خدمة «تقرير طبي» موجودة بالفعل — راجعها بدل ما تتضاف تاني'; end if;
  if exists (select 1 from clinic_finance.doctor_contracts c where c.status = 'active' and c.service_scope = 'قسم:' || dept) then
    raise exception 'فيه عقد طبيب بيغطي «قسم:%» — الطبيب هياخد نسبة؛ راجع قبل الإضافة', dept; end if;
  select count(*), min(id::text)::uuid into n, lst from clinic_prices.lists
   where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null;
  if n <> 1 then raise exception 'لازم قائمة أسعار مركز نشطة واحدة بالظبط (لقيت %)', n; end if;

  -- 1 + 2. pricing services and their center-list items
  for x in select * from jsonb_array_elements(svc) loop
    select lpad((max(booking_code::bigint) + 1)::text, 7, '0') into code from public.pricing_services where booking_code ~ '^[0-9]{7}$';
    insert into public.pricing_services(name, category, base_price, supplies_used, profit_margin_percent, active, booking_enabled, canonical_unit,
                                        created_by, booking_code, booking_department, booking_minutes, booking_requires_device)
    values (x->>'name', dept, (x->>'price')::numeric, '[]', 0, true, true, '', actor, code, dept, 10, false)
    returning id into sid;
    insert into clinic_prices.items(list_id, service_id, fixed_price, notes)
    values (lst, sid, (x->>'price')::numeric, 'تقرير طبي — المبلغ كله للمركز (المالك 2026-12-15) — migration 20261216010000');
    ids := ids || jsonb_build_object('service_id', sid, 'name', x->>'name', 'code', code, 'price', (x->>'price')::numeric);
    items := items || to_jsonb(sid::text);
  end loop;

  -- 3. the unit provider in every live workspace (no doctor_key → 0% agreement, no doctor fee)
  for w in select ws.id from clinic_reception.workspaces ws where ws.mode = 'live' order by ws.created_at loop
    select id into pid from clinic_reception.providers where workspace_id = w.id and name = dept;
    if pid is not null then
      if (select doctor_key from clinic_reception.providers where id = pid) is not null then
        raise exception 'فيه مقدم خدمة اسمه «%» مربوط بطبيب — راجعه', dept; end if;
      continue;   -- an existing unit provider of that name is kept as it is
    end if;
    select p.branch into br from clinic_reception.providers p where p.workspace_id = w.id and p.active group by p.branch order by count(*) desc limit 1;
    insert into clinic_reception.providers(workspace_id, name, doctor_key, department, branch, active)
      values (w.id, dept, null, dept, coalesce(br, 'حدائق الأهرام'), true) returning id into pid;
    provs := provs || jsonb_build_object('workspace_id', w.id, 'provider_id', pid);
  end loop;

  insert into clinic_prices.audit(actor_id, action, list_id, details)
  values (actor, 'medical_report_services', lst, jsonb_build_object('migration', '20261216010000', 'services', ids, 'providers', provs,
          'department', dept, 'note', 'المالك 2026-12-15/16 — المبلغ كله للمركز والدكتور ملوش نسبة'));
  raise notice 'medical report services: % on center list %, unit providers: %', ids, lst, provs;
end $$;
-- <<< body <<<
do $$
declare a clinic_prices.audit%rowtype; ws uuid; prov uuid; rec_u uuid; rec uuid; pt uuid; snap jsonb; s jsonb; e jsonb; res jsonb; ok boolean; nt text; snap_err text;
        today date := (now() at time zone 'Africa/Cairo')::date; cnt int;
begin
  select * into a from clinic_prices.audit where action = 'medical_report_services' and details->>'migration' = '20261216010000';
  insert into mr_result(step, ok, note) values ('01 two pricing services, 150 / 250, booking dept «التقارير الطبية»',
    (select count(*) = 2 and bool_and(ps.active and ps.booking_enabled and ps.booking_department = 'التقارير الطبية')
            and bool_or(ps.name = 'تقرير طبي مع كشف' and ps.base_price = 150) and bool_or(ps.name = 'تقرير طبي بدون كشف' and ps.base_price = 250)
       from public.pricing_services ps where ps.id in (select (x->>'service_id')::uuid from jsonb_array_elements(a.details->'services') x)),
    coalesce(a.details->>'services', 'no audit row'));
  insert into mr_result(step, ok, note) values ('02 items on the ACTIVE center list at 150 / 250',
    (select count(*) = 2 and bool_and(i.fixed_price = (x->>'price')::numeric) from jsonb_array_elements(a.details->'services') x
       join clinic_prices.items i on i.service_id = (x->>'service_id')::uuid and i.list_id = a.list_id
       join clinic_prices.lists l on l.id = i.list_id and l.list_kind = 'center' and l.status = 'active'), 'list ' || a.list_id);
  insert into mr_result(step, ok, note) values ('03 price resolves to 150 / 250 today (clinic_prices.resolve)',
    (select bool_and((clinic_prices.resolve((x->>'service_id')::uuid, (x->>'price')::numeric, today)->>'price')::numeric = (x->>'price')::numeric)
       from jsonb_array_elements(a.details->'services') x), null);
  select count(*) into cnt from clinic_reception.workspaces where mode = 'live';
  insert into mr_result(step, ok, note) values ('04 unit provider «التقارير الطبية» in every live workspace, no doctor_key',
    (select count(*) = cnt and bool_and(p.doctor_key is null and p.active and p.department = 'التقارير الطبية')
       from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' where p.name = 'التقارير الطبية'),
    cnt || ' live workspace(s)');
  insert into mr_result(step, ok, note) values ('05 doctor share 0: no active doctor contract covers the codes or «قسم:التقارير الطبية»',
    not exists (select 1 from clinic_finance.doctor_contracts c where c.status = 'active'
                 and (c.service_scope = 'قسم:التقارير الطبية' or c.service_scope in (select x->>'code' from jsonb_array_elements(a.details->'services') x))),
    'the unit provider gets the 0% agreement of 20261126160000 → no 5111 doctor fee');

  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live'
   order by (select count(*) from clinic_reception.appointments ap where ap.workspace_id = w.id) desc, w.id limit 1;
  select id into prov from clinic_reception.providers where workspace_id = ws and name = 'التقارير الطبية';
  rec_u := gen_random_uuid();
  insert into auth.users(id, aud, role, email, created_at, updated_at)
    values (rec_u, 'authenticated', 'authenticated', 'mr-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active)
    values (rec_u, 'mr-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال تقارير (rollback)', 'reception', true) returning id into rec;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, rec, array['view', 'book', 'execute']);
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, 'ZZ-DRY-MR-' || left(gen_random_uuid()::text, 6), 'مريض تجربة تقرير طبي — يتلغي', '', rec) returning id into pt;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    execute 'set local role authenticated';
    snap := public.clinic_reception_snapshot(ws, today, today);
    execute 'reset role';
  exception when others then execute 'reset role'; snap := null; snap_err := sqlerrm; end;
  for e in select * from jsonb_array_elements(a.details->'services') loop
    select x into s from jsonb_array_elements(coalesce(snap->'services', '[]')) x where x->>'code' = e->>'code' and coalesce((x->>'active')::boolean, true) limit 1;
    insert into mr_result(step, ok, note) values ('06 reception «تشغيل اليوم» finds ' || (e->>'name') || ' at ' || (e->>'price'),
      s is not null and (s->>'price')::numeric = (e->>'price')::numeric and s->>'department' = 'التقارير الطبية',
      coalesce(snap_err, coalesce(s->>'code', '-') || ' / ' || coalesce(s->>'price', 'NOT in snapshot')));
    ok := false; nt := null;
    begin
      execute 'set local role authenticated';
      res := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pt, 'provider_id', prov, 'service_id', s->>'id',
               'payer_kind', 'cash', 'confirm_duplicate', true, 'same_day_ok', true, 'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid());
      execute 'reset role';
      -- walk_in books the visit for that service under the unit provider; when it also creates the order, its price must be the list price
      ok := exists (select 1 from clinic_reception.appointments ap where ap.patient_id = pt and ap.provider_id = prov)
            and not exists (select 1 from clinic_reception.orders o join clinic_reception.services rs on rs.id = o.service_id
                             where o.provider_id = prov and rs.code = e->>'code' and o.price <> (e->>'price')::numeric);
      nt := 'walk_in ' || coalesce(res->>'id', res::text) || ' / order price ' || coalesce((select string_agg(o.price::text, ',') from clinic_reception.orders o
              join clinic_reception.services rs on rs.id = o.service_id where o.provider_id = prov and rs.code = e->>'code'), 'no order yet');
    exception when others then execute 'reset role'; nt := sqlerrm; end;
    insert into mr_result(step, ok, note) values ('07 reception adds ' || (e->>'name') || ' under «التقارير الطبية» at ' || (e->>'price'), ok, nt);
  end loop;
end $$;
select n, step, case when ok then 'PASS' else 'FAIL' end result, note from mr_result order by n;
rollback;
