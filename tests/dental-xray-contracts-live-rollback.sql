-- Live dry-run for 20261210960000_dental_xray_contracts.sql («أشعة أسنان» 0000005 for the 4 Sono dentists). ONE transaction ending in
-- ROLLBACK, run as postgres. Nothing is kept (no booking, visit, order, contract or scope row survives). The migration body is copied verbatim
-- between the markers (tests/dental-xray-contracts-sql.cjs checks it). Output: ONE table (step, ok, detail) — counts / codes / error texts
-- of the gate only, no patient or doctor names. The RPC steps run AS a real plain reception account of the Sono live workspace
-- (role authenticated + JWT), through public.clinic_reception_command — the same calls the screen makes (walk_in → arrive → order_add).
-- Expected: every ok = true (last row «all checks»):
--   (a) before: the 4 dentists are refused 0000005 (gate); after: each of the 4 adds 0000005 to a visit (order_add) and a dentist books it
--       directly (walk_in with 0000005);
--   (b) a doctor outside the 4 gets the SAME refusal before and after;
--   (c) the dentists' other contracts, scope rows, accruals and payouts: same md5 before and after;
--   (d) the contract that applies to 0000005 for each dentist is the new one: 30% → 90 on a 300 order; 4 contracts active from 2026-12-10
--       to each doctor's «قسم:الاسنان» end, created and reviewed by the owner; exactly 4 scope rows added, none for anyone else.
begin;
create temp table dx_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table dx_ctx(k text primary key, v text) on commit drop;
create temp table dx_snap(k text primary key, v text) on commit drop;
do $p$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; rec record; other record; svc uuid; xsvc uuid; dsvc uuid; pat1 uuid; pat2 uuid;
  d1 record; r jsonb; ap uuid; vis uuid; err text; e_other text; n int;
begin
  -- a plain reception member of the Sono live workspace (docs/LIVE-TESTS.md plain-admin pick + membership)
  select xr_a.id, xr_a.user_id into rec
    from public.admins xr_a join clinic_reception.members m on m.admin_id = xr_a.id and m.workspace_id = ws
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by cardinality(m.capabilities) desc, xr_a.created_at, xr_a.id
   limit 1;
  if rec.id is null then raise exception 'no plain reception member of the Sono workspace'; end if;
  insert into dx_ctx values ('rec_uid', rec.user_id::text);
  select id into xsvc from clinic_reception.services where workspace_id = ws and code = '0000005' and active;
  insert into dx_ctx values ('xsvc', xsvc::text);
  select p.id, p.doctor_key into d1 from clinic_reception.providers p where p.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') order by p.doctor_key limit 1;
  insert into dx_ctx values ('d1', d1.id::text);
  -- a dental service the first dentist already does (for the walk-in that opens the visit)
  select s.id into dsvc from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false)
     and s.department = 'الاسنان' and clinic_reception.has_provider_service_scope(d1.id, s.code, clinic_reception.today()) order by s.minutes, s.code limit 1;
  -- a doctor outside the 4 who cannot do 0000005 today
  select p.id into other from clinic_reception.providers p where p.workspace_id = ws and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null
     and p.id not in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') and p.department <> 'الاشعة' and not clinic_reception.has_provider_service_scope(p.id, '0000005', clinic_reception.today())
   order by p.doctor_key limit 1;
  insert into dx_ctx values ('other', other.id::text);
  select x.id into pat1 from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days') order by x.created_at desc limit 1;
  select x.id into pat2 from clinic_reception.patients x where x.workspace_id = ws and x.id <> pat1
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days') order by x.created_at desc limit 1;
  insert into dx_ctx values ('pat2', pat2::text);
  insert into dx_res(step, ok, detail) values ('setup: reception member + 0000005 + a dental service + another doctor + 2 patients',
    xsvc is not null and dsvc is not null and other.id is not null and pat1 is not null and pat2 is not null,
    concat_ws(' · ', xsvc is not null, dsvc is not null, other.id is not null, pat1 is not null, pat2 is not null));
  if xsvc is null or dsvc is null or other.id is null or pat1 is null or pat2 is null then return; end if;
  -- (a) before: the gate refuses all 4
  select count(*) into n from clinic_reception.providers p where p.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') and clinic_reception.has_provider_service_scope(p.id, '0000005', clinic_reception.today());
  insert into dx_res(step, ok, detail) values ('(a) before: the 4 dentists cannot do 0000005 (gate)', n = 0, n || ' allowed');
  -- (c) snapshot of everything of theirs that must not change
  insert into dx_snap select 'contracts', md5(coalesce(string_agg(to_jsonb(c)::text, '|' order by c.id), '')) from clinic_finance.doctor_contracts c
   where c.doctor_key in (select doctor_key from clinic_reception.providers where id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a')) and c.service_scope <> '0000005';
  insert into dx_snap select 'scopes', md5(coalesce(string_agg(sc.provider_id || ':' || sc.service_code, '|' order by sc.provider_id, sc.service_code), ''))
    from clinic_reception.provider_service_scopes sc where sc.provider_id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') and sc.service_code <> '0000005';
  insert into dx_snap select 'accruals', md5(coalesce(string_agg(to_jsonb(a)::text, '|' order by a.id), '')) from clinic_finance.doctor_accruals a
   where a.doctor_key in (select doctor_key from clinic_reception.providers where id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a'));
  insert into dx_snap select 'payouts', md5(coalesce(string_agg(to_jsonb(a)::text, '|' order by a.id), '')) from clinic_finance.doctor_payouts a
   where a.doctor_key in (select doctor_key from clinic_reception.providers where id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a'));
  insert into dx_snap select 'other_scopes', count(*)::text from clinic_reception.provider_service_scopes sc where sc.service_code = '0000005' and sc.provider_id not in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a');
  -- the visit (as reception): walk_in with the dental service → arrive
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec.user_id, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (rec.user_id)::text, true); perform set_config('role', 'authenticated', true);
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat1, 'provider_id', d1.id, 'service_id', dsvc, 'same_day_ok', true,
           'source', 'walk_in', 'source_evidence', 'unknown'), gen_random_uuid());
    ap := coalesce(nullif(r->>'id', '')::uuid, nullif(r->>'appointment_id', '')::uuid);
    r := public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'checkup'), gen_random_uuid());
    vis := (r->>'id')::uuid;
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    err := 'ok';
  exception when others then err := sqlerrm; end;
  insert into dx_res(step, ok, detail) values ('setup: reception walk_in + arrive (dental service) → a visit', vis is not null, left(err, 150));
  if vis is null then return; end if;
  insert into dx_ctx values ('vis', vis::text);
  -- (a) before: order_add 0000005 with the dentist is refused
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec.user_id, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (rec.user_id)::text, true); perform set_config('role', 'authenticated', true);
    perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', xsvc, 'provider_id', d1.id, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
    err := 'added';
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  exception when others then err := sqlerrm; end;
  insert into dx_res(step, ok, detail) values ('(a) before: reception order_add 0000005 with a dentist → refused', err like 'راجع الخدمة وطبيبها%', left(err, 150));
  -- (b) before: the other doctor's refusal text
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec.user_id, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (rec.user_id)::text, true); perform set_config('role', 'authenticated', true);
    perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', xsvc, 'provider_id', other.id, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
    e_other := 'added';
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  exception when others then e_other := sqlerrm; end;
  insert into dx_ctx values ('e_other', e_other);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; owner_id uuid; n int;
begin
  if to_regclass('clinic_finance.dental_xray_contracts_applied') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select o.admin_id into owner_id from clinic_finance.owner_override o join public.admins a on a.id = o.admin_id
   where o.scope = 'contracts' and a.active and a.role = 'super_admin';
  if owner_id is null then raise exception 'حساب المالك (owner_override) مش موجود أو مش نشط'; end if;
  if not exists (select 1 from clinic_reception.workspaces w where w.id = ws and w.mode = 'live' and w.branch_id = public.default_branch_id())
    then raise exception 'workspace سونو مش live أو مش على فرع سونو'; end if;
  select count(*) into n from clinic_reception.providers p
   where p.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a')
     and p.workspace_id = ws and p.active and p.department = 'الاسنان' and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null;
  if n <> 4 then raise exception 'أطباء الأسنان الأربعة مش زي المتوقع (لقيت %)', n; end if;
  if not exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.code = '0000005' and s.active and s.department = 'الاشعة' and s.price = 300)
    then raise exception 'خدمة 0000005 (أشعة أسنان، الاشعة، 300) مش نشطة زي المتوقع'; end if;
end $$;

create table clinic_finance.dental_xray_contracts_applied (kind text not null, id uuid not null, provider_id uuid, service_code text,
  created_at timestamptz not null default now(), primary key (kind, id, service_code));
alter table clinic_finance.dental_xray_contracts_applied enable row level security;
revoke all on clinic_finance.dental_xray_contracts_applied from public, anon, authenticated;

do $$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; d constant date := date '2026-12-10';
  owner_id uuid; r record; cid uuid; pl jsonb; ref constant text := 'أشعة أسنان لأطباء الأسنان — 30% — قرار المالك 2026-12-10';
  note constant text := 'اعتماد استثنائي من المالك — أشعة أسنان (0000005) لأطباء الأسنان بنسبة 30% — قرار المالك 2026-12-10';
  ids uuid[] := '{}'; before_other int; after_other int; n int;
begin
  select o.admin_id into owner_id from clinic_finance.owner_override o where o.scope = 'contracts';
  -- 0000005 scope rows of any provider OUTSIDE the 4 dentists, before (must not change)
  select count(*) into before_other from clinic_reception.provider_service_scopes sc where sc.service_code = '0000005'
     and sc.provider_id not in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a');
  for r in
    select p.id provider_id, p.doctor_key from clinic_reception.providers p
     where p.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a')
     order by p.doctor_key
  loop
    -- the doctor's CURRENT department contract gives the end date (exactly one, active, covering the start day)
    select count(*) into n from clinic_finance.doctor_contracts c
     where c.doctor_key = r.doctor_key and c.service_scope = 'قسم:الاسنان' and c.status = 'active' and d between c.valid_from and c.valid_to and c.ended_at is null;
    if n <> 1 then raise exception 'الطبيب % مالوش عقد «قسم:الاسنان» واحد ساري (لقيت %) — وقف', r.doctor_key, n; end if;
    if exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = r.doctor_key and c.service_scope = '0000005'
                and c.status in ('active', 'pending'))
      then raise exception 'الطبيب % عنده عقد 0000005 بالفعل — وقف', r.doctor_key; end if;
    select jsonb_build_object('doctor_key', c.doctor_key, 'doctor_name', c.doctor_name, 'scope', '0000005', 'from', d, 'to', c.valid_to,
             'fee_kind', 'percent', 'rate', 30, 'basis', 'performed', 'base_scope', 'service', 'deduction', 'none',
             'refund_policy', 'proportional_revenue', 'reference', ref, 'note', note, 'end_from_contract', c.id) into pl
      from clinic_finance.doctor_contracts c
     where c.doctor_key = r.doctor_key and c.service_scope = 'قسم:الاسنان' and c.status = 'active' and d between c.valid_from and c.valid_to and c.ended_at is null;
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction,
        refund_policy, reference, status, payload, created_by, token, reviewed_by, reviewed_at, review_note, fee_kind)
    values (r.doctor_key, pl->>'doctor_name', '0000005', d, (pl->>'to')::date, 30, 'performed', 'service', 'none',
        'proportional_revenue', ref, 'active', pl - 'doctor_name', owner_id, gen_random_uuid(), owner_id, now(), note, 'percent')
    returning id into cid;
    insert into clinic_finance.dental_xray_contracts_applied(kind, id, provider_id, service_code) values ('contract', cid, r.provider_id, '0000005');
    ids := ids || cid;
    -- the scope row comes from the existing trigger; record it (and its autofill row) only if this migration created it
    if not exists (select 1 from clinic_reception.provider_service_scopes sc where sc.provider_id = r.provider_id and sc.service_code = '0000005') then
      raise exception 'صف الصلاحية (provider_service_scopes) ماتعملش للطبيب % — راجع', r.doctor_key; end if;
    if exists (select 1 from clinic_reception.provider_scope_autofill a where a.provider_id = r.provider_id and a.service_code = '0000005' and a.contract_id = cid) then
      insert into clinic_finance.dental_xray_contracts_applied(kind, id, provider_id, service_code) values ('scope', r.provider_id, r.provider_id, '0000005');
    end if;
  end loop;
  select count(*) into after_other from clinic_reception.provider_service_scopes sc where sc.service_code = '0000005'
     and sc.provider_id not in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a');
  if after_other <> before_other then raise exception 'اتضاف صف صلاحية 0000005 لدكتور تاني غير الأربعة (% → %) — وقف', before_other, after_other; end if;
  if cardinality(ids) <> 4 then raise exception 'المفروض 4 عقود'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail)
  values (owner_id, 'dental_xray_contracts_owner', null, jsonb_build_object('contracts', to_jsonb(ids), 'service', '0000005', 'rate', 30,
    'from', d, 'reason', 'قرار المالك 2026-12-10 — أشعة أسنان لأطباء الأسنان الأربعة (سونو)'));
end $$;
-- <<< body <<<
do $t$
declare ws constant uuid := 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3'; rec_uid uuid; xsvc uuid; vis uuid; other uuid; pat2 uuid; p record; err text; n int; r jsonb;
  ok_all boolean := true; det text := ''; e_other text; cr record; d1id uuid;
begin
  select v::uuid into rec_uid from dx_ctx where k = 'rec_uid'; select v::uuid into xsvc from dx_ctx where k = 'xsvc';
  select v::uuid into vis from dx_ctx where k = 'vis'; select v::uuid into other from dx_ctx where k = 'other'; select v::uuid into pat2 from dx_ctx where k = 'pat2';
  select v into e_other from dx_ctx where k = 'e_other'; select v::uuid into d1id from dx_ctx where k = 'd1';
  if vis is null then insert into dx_res(step, ok, detail) values ('no visit — steps after the body skipped', false, ''); return; end if;
  -- gate
  select count(*) into n from clinic_reception.providers pp where pp.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') and clinic_reception.has_provider_service_scope(pp.id, '0000005', clinic_reception.today());
  insert into dx_res(step, ok, detail) values ('(a) after: the 4 dentists can do 0000005 (gate)', n = 4, n || ' allowed');
  -- (a) each of the 4 adds 0000005 to the visit (as reception, the real order_add)
  for p in select pp.id, pp.doctor_key from clinic_reception.providers pp where pp.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') order by pp.doctor_key loop
    begin
      perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (rec_uid)::text, true); perform set_config('role', 'authenticated', true);
      perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', xsvc, 'provider_id', p.id, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
      err := 'added';
      perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
    exception when others then err := sqlerrm; end;
    ok_all := ok_all and err = 'added'; det := det || p.doctor_key || '=' || left(err, 60) || '; ';
  end loop;
  insert into dx_res(step, ok, detail) values ('(a) after: reception order_add 0000005 with each of the 4 dentists → added', ok_all, left(det, 200));
  select count(*) into n from clinic_reception.orders o where o.visit_id = vis and o.service_id = xsvc and o.status <> 'cancelled';
  insert into dx_res(step, ok, detail) values ('(a) after: the visit holds the 4 X-ray orders', n = 4, n || ' orders');
  -- (a) booking: a dentist booked directly for 0000005 (walk_in with the X-ray service, another patient)
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (rec_uid)::text, true); perform set_config('role', 'authenticated', true);
    r := public.clinic_reception_command(ws, 'walk_in', jsonb_build_object('patient_id', pat2, 'provider_id', d1id, 'service_id', xsvc,
           'same_day_ok', true, 'source', 'walk_in', 'source_evidence', 'unknown'), gen_random_uuid());
    err := 'booked';
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  exception when others then err := sqlerrm; end;
  insert into dx_res(step, ok, detail) values ('(a) after: reception books 0000005 directly with a dentist (walk_in)', err = 'booked', left(err, 150));
  -- (b) the other doctor: same refusal as before
  begin
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (rec_uid)::text, true); perform set_config('role', 'authenticated', true);
    perform public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', vis, 'service_id', xsvc, 'provider_id', other, 'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
    err := 'added';
    perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  exception when others then err := sqlerrm; end;
  insert into dx_res(step, ok, detail) values ('(b) a doctor outside the 4: the same refusal before and after', err = e_other and err <> 'added', left(err, 150));
  -- (c) nothing else of theirs changed
  insert into dx_res(step, ok, detail) select '(c) dentists'' other contracts unchanged', md5(coalesce(string_agg(to_jsonb(c)::text, '|' order by c.id), '')) = (select v from dx_snap where k = 'contracts'), ''
    from clinic_finance.doctor_contracts c where c.doctor_key in (select doctor_key from clinic_reception.providers where id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a')) and c.service_scope <> '0000005';
  insert into dx_res(step, ok, detail) select '(c) dentists'' other scope rows unchanged', md5(coalesce(string_agg(sc.provider_id || ':' || sc.service_code, '|' order by sc.provider_id, sc.service_code), '')) = (select v from dx_snap where k = 'scopes'), ''
    from clinic_reception.provider_service_scopes sc where sc.provider_id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') and sc.service_code <> '0000005';
  insert into dx_res(step, ok, detail) select '(c) dentists'' accruals unchanged', md5(coalesce(string_agg(to_jsonb(a)::text, '|' order by a.id), '')) = (select v from dx_snap where k = 'accruals'), ''
    from clinic_finance.doctor_accruals a where a.doctor_key in (select doctor_key from clinic_reception.providers where id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a'));
  insert into dx_res(step, ok, detail) select '(c) dentists'' payouts unchanged', md5(coalesce(string_agg(to_jsonb(a)::text, '|' order by a.id), '')) = (select v from dx_snap where k = 'payouts'), ''
    from clinic_finance.doctor_payouts a where a.doctor_key in (select doctor_key from clinic_reception.providers where id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a'));
  insert into dx_res(step, ok, detail) select '(d) nobody else got a 0000005 scope row', count(*)::text = (select v from dx_snap where k = 'other_scopes'), count(*)::text
    from clinic_reception.provider_service_scopes sc where sc.service_code = '0000005' and sc.provider_id not in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a');
  select count(*) into n from clinic_reception.provider_service_scopes sc where sc.service_code = '0000005' and sc.provider_id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a');
  insert into dx_res(step, ok, detail) values ('(d) 4 scope rows for the 4 dentists', n = 4, n::text);
  -- (d) the contracts and the share
  ok_all := true; det := '';
  for cr in select pp.doctor_key, x.* from clinic_reception.providers pp,
             lateral (select count(*) n, max(f.rate) rate, max(f.service_scope) scope from clinic_finance.doctor_contract_for_service(pp.doctor_key, '0000005', null, 'الاشعة', clinic_reception.today()) f) x
            where pp.id in ('deb27ee9-d513-4a88-8324-933ccb4bfc90', '6e19d8ca-690f-471b-a673-74ab30a20bf3', 'aaa02fe3-8d82-46a3-9e2c-4d9b8e6ae2d4', 'f4dac349-90a4-4b3d-b859-4d8943ef149a') order by pp.doctor_key loop
    ok_all := ok_all and cr.n = 1 and cr.scope = '0000005' and cr.rate = 30 and round(300 * cr.rate / 100, 2) = 90;
    det := det || cr.doctor_key || ':' || cr.n || '×' || coalesce(cr.scope, '-') || '@' || coalesce(cr.rate::text, '-') || '; ';
  end loop;
  insert into dx_res(step, ok, detail) values ('(d) the contract for 0000005 = the new one, 30% → 90 on 300 (each dentist)', ok_all, left(det, 200));
  insert into dx_res(step, ok, detail)
  select '(d) 4 contracts: active, from 2026-12-10, to the «قسم:الاسنان» end, owner-made and owner-reviewed', count(*) = 4 and bool_and(
           c.status = 'active' and c.valid_from = date '2026-12-10' and c.rate = 30 and c.fee_kind = 'percent' and c.created_by = o.admin_id and c.reviewed_by = o.admin_id
           and c.review_note like 'اعتماد استثنائي من المالك%'
           and c.valid_to = (select k.valid_to from clinic_finance.doctor_contracts k where k.doctor_key = c.doctor_key and k.service_scope = 'قسم:الاسنان' and k.status = 'active' and date '2026-12-10' between k.valid_from and k.valid_to)),
         string_agg(c.doctor_key || '→' || c.valid_to, ', ' order by c.doctor_key)
    from clinic_finance.doctor_contracts c cross join (select admin_id from clinic_finance.owner_override where scope = 'contracts') o
   where c.id in (select id from clinic_finance.dental_xray_contracts_applied where kind = 'contract');
  insert into dx_res(step, ok, detail) select 'audit row written', count(*) = 1, '' from clinic_finance.audit where action = 'dental_xray_contracts_owner';
end $t$;
select n, step, ok, left(detail, 200) detail from dx_res
union all select 999, 'all checks', bool_and(ok), count(*) || ' checks' from dx_res
order by 1;
rollback;
