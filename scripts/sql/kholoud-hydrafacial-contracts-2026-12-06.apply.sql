-- APPLY (COMMIT) — scripts/sql/kholoud-hydrafacial-contracts-2026-12-06.apply.sql — only after the dry-run passed, with the owner's word
begin;
-- عقد د. خلود شلتوت (EMP-000006): الهيدرافيشال القديم 0001261 (600) والجديد 0001429 «جلسة هيدرافيشال + 3 ماسكات» (800) — 20% بنفس شروط
-- تنظيفاتها (owner 2026-12-06 via main chat 7: «اه نفس النسبة ٢٠ لخلود، ضيفها في عقدها»). Official path: public.clinic_finance_doctor_command
-- 'contract' then 'contract_review' — both as the OWNER, the review through the owner's exceptional approval (clinic_finance.is_owner_override,
-- audited «doctor_contract_owner_self_review», note prefixed «اعتماد استثنائي من المالك»). Terms copied from her active contract for 0001245
-- (performed / service / deduction none / proportional_revenue, valid to 2027-12-31); valid from today. The reception scope rows are added by
-- the existing trigger (clinic_reception.sync_scope_from_contracts) once a contract is active.
do $$
declare own_u uuid; t clinic_finance.doctor_contracts%rowtype; code text; v uuid; pl jsonb; today date := (now() at time zone 'Africa/Cairo')::date; prov uuid;
begin
  select user_id into own_u from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', own_u::text, true);
  if not clinic_finance.is_owner_override() then raise exception 'اعتماد المالك الاستثنائي للعقود مش مفعّل لحسابه'; end if;
  select * into t from clinic_finance.doctor_contracts where id = '3e00e638-ee4e-44b4-91f7-1ad62df44da7';
  if t.id is null or t.status <> 'active' or t.doctor_key <> 'EMP-000006' or t.rate <> 20 then raise exception 'عقد القالب (0001245) اتغيّر — راجع'; end if;
  if not exists (select 1 from public.pricing_services where booking_code = '0001261' and active) or not exists (select 1 from public.pricing_services where booking_code = '0001429' and active) then
    raise exception 'خدمة من الاتنين مش موجودة أو مش مفعّلة'; end if;
  foreach code in array array['0001261', '0001429'] loop
    if exists (select 1 from clinic_finance.doctor_contracts where doctor_key = 'EMP-000006' and service_scope = code and status in ('active', 'pending')) then
      raise exception 'فيه عقد لد. خلود على % قبل كده', code; end if;
    pl := t.payload || jsonb_build_object('scope', code, 'from', today, 'to', t.valid_to, 'rate', 20,
            'reference', 'أمر المالك 2026-12-06 — نفس نسبة تنظيفات البشرة 20%');
    v := public.clinic_finance_doctor_command('contract', pl, gen_random_uuid());
    perform public.clinic_finance_doctor_command('contract_review', jsonb_build_object('id', v, 'approve', true,
              'note', 'أمر المالك 2026-12-06: «اه نفس النسبة ٢٠ لخلود، ضيفها في عقدها»'), gen_random_uuid());
    if not exists (select 1 from clinic_finance.doctor_contracts c where c.id = v and c.status = 'active' and c.rate = 20 and c.service_scope = code
                     and c.basis = t.basis and c.base_scope = t.base_scope and c.deduction = t.deduction and c.refund_policy = t.refund_policy
                     and c.valid_from = today and c.valid_to = t.valid_to) then raise exception 'عقد % ما اتعتمدش صح', code; end if;
    raise notice 'contract % for % active', v, code;
  end loop;
  -- reception: provider scope rows (trigger) + the booking gate for today
  select id into prov from clinic_reception.providers where doctor_key = 'EMP-000006' and active limit 1;
  if prov is null then raise exception 'د. خلود مش متسجّلة مقدم خدمة في الاستقبال'; end if;
  perform clinic_reception.sync_scope_from_contracts('EMP-000006', 'contract');
  if not (clinic_reception.has_provider_service_scope(prov, '0001261', today) and clinic_reception.has_provider_service_scope(prov, '0001429', today)) then
    raise exception 'الاستقبال لسه مش شايفها للخدمتين'; end if;
  raise notice 'OK: د. خلود — 0001261 و0001429 بـ20%%، وظاهرة في الاستقبال للخدمتين';
end $$;
select c.service_scope, c.rate, c.status, c.valid_from, c.valid_to, c.review_note from clinic_finance.doctor_contracts c
 where c.doctor_key = 'EMP-000006' and c.service_scope in ('0001261', '0001429') order by 1;
commit;
