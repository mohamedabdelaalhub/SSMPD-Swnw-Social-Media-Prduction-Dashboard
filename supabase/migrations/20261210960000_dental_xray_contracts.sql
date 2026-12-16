-- «أشعة أسنان» (service 0000005, dept «الاشعة», 300) for the 4 Sono dentists (owner 2026-12-10, main chat: design approved; doctor share
-- 30% — the owner answered «مظبوط» to the example 30% = 90 of 300, so his apply words re-confirm the rate; all 4 dentists; from TODAY
-- 2026-12-10 to the end of each doctor's CURRENT «قسم:الاسنان» contract, read live at apply time — 2027-12-31 on the 2026-12-10 read).
-- Today the order / booking gate refuses it («راجع الخدمة وطبيبها»): a dentist's department is «الاسنان», the service's «الاشعة».
-- The existing mechanism only — nothing new in the gate:
--   * ONE active clinic_finance.doctor_contracts row per dentist: service_scope '0000005', percent 30, basis 'performed', base 'service',
--     deduction 'none', refund 'proportional_revenue'. An exact-code contract wins over «قسم:…» in clinic_finance.doctor_contract_for_service,
--     so the X-ray is paid 30% and every other dental service keeps its contract.
--   * ACTIVE at once — the owner's own contract exception (20261205270000, clinic_finance.owner_override): created_by = reviewed_by = the
--     owner, review_note «اعتماد استثنائي من المالك — …», audit 'dental_xray_contracts_owner'. The owner's typed apply words ARE the approval.
--   * The existing AFTER trigger scope_from_contract (20261123150000) adds the clinic_reception.provider_service_scopes row (+ its
--     provider_scope_autofill row) for each dentist's provider — checked below: exactly the 4 Sono providers, nobody else.
-- Sono only (workspace dc6e99a1… / the 4 provider ids), additive only, nothing removed. Everything created is recorded in
-- clinic_finance.dental_xray_contracts_applied so the rollback removes exactly that (refused if a contract was already used for a fee).
-- Rollback: supabase/rollbacks/20261210960000_dental_xray_contracts.rollback.sql — live dry-run: tests/dental-xray-contracts-live-rollback.sql
begin;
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
commit;
