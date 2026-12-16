-- «تقرير طبي مع كشف» 150 / «تقرير طبي بدون كشف» 250 as center services (owner 2026-12-15, docs/owner-decisions/02-work-and-accounts/
-- 2026-12-15-medical-report-approval.md: «التقرير ده خدمة: مع كشف بـ 150، ولو لوحده من غير كشف بـ 250، والفلوس كلها للمركز والدكتور ملوش
-- نسبة»; 2026-12-16 via main 9: «مش هضيفهم بنفسي، ضيفهم انت»). Data only — no function / table / existing row is changed:
--   1. two pricing services (category / booking department «التقارير الطبية», 10 minutes, no supplies, margin 0), base price 150 / 250,
--      booking codes = the next free 7-digit codes (as 20261201010000 CBC did).
--   2. the active center price list («قائمة أسعار سونو / دار النقاهة», list_kind 'center', no contract) gets one item each at the same
--      fixed price, so the price is explicit on the list (not only through its 'base' fallback).
--   3. every LIVE reception workspace gets a unit provider «التقارير الطبية» (doctor_key NULL, own department «التقارير الطبية»,
--      branch copied from that workspace's providers). A unit provider has no doctor contract: clinic_reception.sync_doctor_contract
--      (20261126160000) gives it an active 0% agreement, so executing a report posts NO doctor fee — the whole amount stays with the
--      centre. «مع كشف»: the doctor's own consultation line keeps its usual share; the report line is a separate 150 under this provider.
--   4. Reception: nothing else is written; clinic_reception.sync_catalog copies both services on the next load at the resolved price.
-- Guards: stops if a «تقرير طبي» pricing service already exists, if a doctor contract already covers «قسم:التقارير الطبية» (a doctor
-- would then get a share), or if there is not exactly one active center list. Idempotent (audit marker). Audit: clinic_prices.audit
-- action 'medical_report_services' with every id, so the rollback removes exactly these rows.
-- Rollback: supabase/rollbacks/20261216010000_medical_report_services.rollback.sql (refused once a report service was ordered).
-- Live dry-run: tests/medical-report-services-live-rollback.sql
begin;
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
commit;
