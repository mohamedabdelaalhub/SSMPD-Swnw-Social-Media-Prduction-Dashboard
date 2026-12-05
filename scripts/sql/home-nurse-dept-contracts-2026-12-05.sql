-- Owner 2026-12-05: «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦» — ANY nursing service done in a home visit, not only the 20
-- codes of the home set. Live 2026-12-05: every active nursing service (services.nursing) is in department «الطوارئ» (19 codes: 0000167 0000168
-- 0000169 0000171 0000172 0000173 0000174 0000175 0000177 0000180 0000181 0000182 0000183 0000186 0000198 0000199 0000203 0000207 0000226), the
-- visit fee NUR-F61284 is in «التمريض المنزلي» and already has its own exact contract. So ONE department contract per nurse covers them all:
--   scope 'قسم:الطوارئ', 20%, performed / service / no deduction, 2026-11-01 → 2027-12-31, home reference below.
-- Exact-code contracts still win (contract resolution: exact code first, then the department). In the centre it never pays: in-centre nursing
-- runs on the unit «التمريض» (0%) and #1150 refuses a nurse as provider there; the automatic share (#1154 migration) only fires for «ممرض/ة لوحده».
-- Files them through the real RPC clinic_finance_doctor_command('contract') as the OWNER's account → PENDING (maker-checker); the owner approves
-- them with «اعتماد المحدد» (his override). Same-token replay safe (one token per nurse). Also adds the row to the nurse template (new nurses).
-- ROLLBACK BY DEFAULT: prints BEFORE / AFTER; the main chat changes the last line to COMMIT (owner's words). Then: approve, then run the retro.
begin;
create temp table hd_res(code text, contract uuid) on commit drop;
select 'BEFORE' phase, c.doctor_key, c.service_scope, c.status from clinic_finance.doctor_contracts c
 where c.service_scope = 'قسم:الطوارئ' and c.doctor_key in ('EMP-000001','EMP-000003','EMP-000005','EMP-000007','EMP-000008','EMP-000011') order by 2;
do $$
declare owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active and role = 'super_admin');
  p record; v uuid; ref text := 'تمريض منزلي — ممرض/ة لوحده 20% — قرار المالك 2026-12-05 (كل خدمات التمريض في الزيارة المنزلية)';
begin
  if owner_u is null then raise exception 'حساب المالك مش موجود أو مش سوبر أدمن'; end if;
  if exists (select 1 from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
              where s.nursing and s.active and s.department not in ('الطوارئ', 'التمريض المنزلي')) then
    raise exception 'فيه خدمة تمريض في قسم تاني غير الطوارئ — راجع قبل التشغيل'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  for p in select pp.code, pp.full_name from clinic_people.people pp where pp.code in ('EMP-000001','EMP-000003','EMP-000005','EMP-000007','EMP-000008','EMP-000011') order by pp.code loop
    continue when exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = p.code and c.service_scope = 'قسم:الطوارئ' and c.status in ('active', 'pending'));
    execute 'set local role authenticated';
    v := public.clinic_finance_doctor_command('contract', jsonb_build_object('doctor_key', p.code, 'doctor_name', p.full_name, 'scope', 'قسم:الطوارئ',
           'from', '2026-11-01', 'to', '2027-12-31', 'rate', 20, 'fee_kind', 'percent', 'basis', 'performed', 'base_scope', 'service', 'deduction', 'none',
           'refund_policy', 'proportional_revenue', 'reference', ref), md5('home-nurse-dept-2026-12-05|' || p.code)::uuid);
    execute 'reset role';
    insert into hd_res values (p.code, v);
  end loop;
  execute 'set local role authenticated';
  perform public.clinic_finance_nurse_template('set', jsonb_build_object('scope', 'قسم:الطوارئ', 'rate', 20, 'valid_to', '2027-12-31', 'reference', ref));
  execute 'reset role';
end $$;
select 'AFTER' phase, c.doctor_key, c.service_scope, c.status, c.valid_from, c.valid_to, c.rate from clinic_finance.doctor_contracts c
 where c.service_scope = 'قسم:الطوارئ' and c.doctor_key in ('EMP-000001','EMP-000003','EMP-000005','EMP-000007','EMP-000008','EMP-000011') order by 2;
select 'TEMPLATE' phase, scope, rate, active, reference from clinic_finance.nurse_contract_template where scope = 'قسم:الطوارئ';
rollback;   -- change to COMMIT to apply (main chat, owner's words); then the owner approves the 6 pending requests; then run the retro script
