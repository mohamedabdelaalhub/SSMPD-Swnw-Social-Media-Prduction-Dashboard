-- Owner 2026-12-05 (relayed by main chat 7, «ودا أولوية»; rate confirmed «نفس نسبته الحالية تمام»):
--   د.أحمد علي (EMP-000020) is a CONSULTANT (internal medicine) — he must be on «كشف الاستشاري» 0001372, not «كشف الأخصائي» 0001371.
--   (د.أمل علي EMP-000034 = consultant on 0001372 — correct; د.عمر خالد أحمد EMP-000038 = specialist IM & GI on 0001371 — correct.)
-- Live 2026-12-05: his only current contract is baece115… on 0001371: 50% performed / service / no deduction / proportional_revenue,
-- own-patient rate 60%, 2026-12-04 → 2027-12-31, «قرار المالك 2026-12-02 — نسبة مريض الدكتور نفسه». 0 completed 0001371/0001372 orders so far.
-- Files TWO PENDING requests through the real RPCs as the OWNER's account (maker-checker; he approves them in «مراجعة كل المعلّق»):
--   1. clinic_finance_doctor_command('contract'): 0001372, SAME terms (50%, own-patient 60%), from 2026-12-05 to 2027-12-31.
--   2. clinic_finance_doctor_contract_end('request'): end baece115 (0001371) with last day 2026-12-05.
-- Replay-safe (fixed tokens). ROLLBACK BY DEFAULT: prints BEFORE / AFTER; main chat changes the last line to COMMIT (owner's words).
begin;
select 'BEFORE' phase, c.id, c.service_scope, c.rate, c.status, c.valid_from, c.valid_to, c.end_request_last_day from clinic_finance.doctor_contracts c
 where c.doctor_key = 'EMP-000020' and c.service_scope in ('0001371', '0001372') order by c.service_scope, c.valid_from;
do $$
declare owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active and role = 'super_admin');
  cur clinic_finance.doctor_contracts%rowtype; v uuid; e uuid; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if owner_u is null then raise exception 'حساب المالك مش موجود أو مش سوبر أدمن'; end if;
  select * into cur from clinic_finance.doctor_contracts where id = 'baece115-b12e-4fa6-89e1-483666250c3e';
  if not found or cur.doctor_key <> 'EMP-000020' or cur.service_scope <> '0001371' or cur.status <> 'active' or cur.rate <> 50 or cur.fee_kind <> 'percent'
     or cur.ended_at is not null or cur.end_request_last_day is not null then raise exception 'عقد 0001371 الحالي اتغير — راجع قبل التشغيل'; end if;
  if exists (select 1 from clinic_finance.doctor_contracts c where c.doctor_key = 'EMP-000020' and c.service_scope = '0001372' and c.status in ('active', 'pending')) then
    raise exception 'فيه عقد 0001372 لد.أحمد علي موجود أو مستني المراجعة'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated';
  v := public.clinic_finance_doctor_command('contract', jsonb_build_object('doctor_key', 'EMP-000020', 'doctor_name', cur.doctor_name, 'scope', '0001372',
         'from', today::text, 'to', '2027-12-31', 'rate', 50, 'fee_kind', 'percent', 'basis', cur.basis, 'base_scope', cur.base_scope, 'deduction', cur.deduction,
         'refund_policy', cur.refund_policy, 'own_patient_rate', cur.own_patient_rate,
         'reference', 'قرار المالك 2026-12-05 — د.أحمد علي استشاري باطنة: كشف الاستشاري بنفس نسبة عقده (50%، مريضه 60%)'),
         md5('ahmed-ali-consultant-2026-12-05|contract')::uuid);
  e := public.clinic_finance_doctor_contract_end('request', jsonb_build_object('id', cur.id, 'last_day', today::text,
         'reason', 'قرار المالك 2026-12-05: د.أحمد علي استشاري — بيتحوّل لكشف الاستشاري 0001372'), md5('ahmed-ali-consultant-2026-12-05|end')::uuid);
  execute 'reset role';
  raise notice 'PENDING contract 0001372: %   END request on 0001371: % (last day %)', v, e, today;
end $$;
select 'AFTER' phase, c.id, c.service_scope, c.rate, c.payload->>'own_patient_rate' own_rate, c.status, c.valid_from, c.valid_to, c.end_request_last_day, c.end_request_reason
  from clinic_finance.doctor_contracts c where c.doctor_key = 'EMP-000020' and c.service_scope in ('0001371', '0001372') order by c.service_scope, c.valid_from;
rollback;   -- change to COMMIT to apply (main chat, owner's words); then the owner approves both in «مراجعة كل المعلّق»
