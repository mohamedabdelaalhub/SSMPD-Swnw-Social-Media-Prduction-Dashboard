-- DRY-RUN of the whole November home-nurse fix in ONE transaction ending in ROLLBACK (nothing is kept): (1) home contracts from 2026-11-01,
-- (2) the 6 'قسم:الطوارئ' 20% home contracts filed as the owner, (2b) approved by the owner through the real contract_review_batch (his
-- override), (3) the retro — so the PLAN shows what will really be posted. Expected PLAN per nurse: EMP-000003 = 40, EMP-000011 = 10 (total 50).
begin;

set local lock_timeout = '5s';
create temp table hv(id uuid primary key, doctor_key text, service_scope text, old_from date) ;
insert into hv select id, doctor_key, service_scope, valid_from from clinic_finance.doctor_contracts
 where status = 'active' and reference like 'تمريض منزلي — ممرض/ة لوحده 20%%' and valid_from > date '2026-11-01' and valid_to >= date '2026-11-01' for update;
select 'BEFORE' phase, doctor_key, old_from, count(*) from hv group by 2, 3 order by 2, 3;
do $$ declare n int; begin
  if (select count(*) from hv) <> 120 then raise exception 'المتوقع 120 عقد منزلي، لقيت % — راجع قبل التشغيل', (select count(*) from hv); end if;
  select count(*) into n from hv join clinic_finance.doctor_contracts c on c.doctor_key = hv.doctor_key and c.service_scope = hv.service_scope and c.id <> hv.id
   where c.status = 'active' and c.valid_from <= hv.old_from and c.valid_to >= date '2026-11-01';
  if n > 0 then raise exception '% عقد تاني ساري هيتداخل — راجع قبل التشغيل', n; end if;
end $$;
with up as (
  update clinic_finance.doctor_contracts c set valid_from = date '2026-11-01' from hv where hv.id = c.id
  returning c.id, c.doctor_key, c.service_scope, hv.old_from)
insert into clinic_finance.audit(actor, action, entity_id, detail)
select 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'doctor_contract_valid_from', up.id,
       jsonb_build_object('from', up.old_from, 'to', date '2026-11-01', 'doctor_key', up.doctor_key, 'service_scope', up.service_scope,
                          'reason', 'قرار المالك: «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦»', 'script', 'home-nurse-contracts-from-nov-2026-12-05')
  from up;
select 'AFTER' phase, doctor_key, valid_from, count(*) from clinic_finance.doctor_contracts where id in (select id from hv) group by 2, 3 order by 2, 3;
select 'AUDIT' phase, count(*) from clinic_finance.audit where action = 'doctor_contract_valid_from' and detail->>'script' = 'home-nurse-contracts-from-nov-2026-12-05';

create temp table hd_res(code text, contract uuid) ;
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
-- (2b) owner approves the 6 pending requests (owner override, migration 20261205270000 — live)
do $$ declare owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'); ids jsonb;
begin
  select jsonb_agg(c.id) into ids from clinic_finance.doctor_contracts c where c.service_scope = 'قسم:الطوارئ' and c.status = 'pending'
     and c.reference like 'تمريض منزلي%' and c.doctor_key in ('EMP-000001','EMP-000003','EMP-000005','EMP-000007','EMP-000008','EMP-000011');
  if ids is null then raise notice 'مفيش طلبات معلّقة'; return; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  execute 'set local role authenticated';
  perform public.clinic_finance_doctor_command('contract_review_batch', jsonb_build_object('ids', ids, 'approve', true, 'note', 'موافق'), gen_random_uuid());
  execute 'reset role';
end $$;

set local lock_timeout = '5s';
create temp table hr_plan(order_id uuid primary key, ws uuid, code text, day date, net numeric, nurse_admin uuid, nurse_key text, provider_id uuid,
                          rate numeric, amount numeric, dims jsonb, note text) ;
insert into hr_plan(order_id, ws, code, day, net, nurse_admin, dims)
select o.id, o.workspace_id, o.snapshot->>'code', (o.completed_at at time zone 'Africa/Cairo')::date, o.net_revenue, a.nurse_admin_id,
       (select j.dimensions from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'service' and j.source_id = o.id)
  from clinic_reception.orders o
  join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
  join clinic_reception.providers p on p.id = o.provider_id and p.doctor_key is null
  join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id and a.performer_mode = 'nurse_alone'
 where o.status = 'completed' and o.completed_at >= timestamptz '2026-11-01 00:00 Africa/Cairo' and coalesce(o.doctor_fee, 0) = 0
   and not exists (select 1 from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'home_nurse_retro' and j.source_id = o.id);
update hr_plan h set nurse_key = n.nurse_key, provider_id = n.provider_id from (select h2.order_id, x.* from hr_plan h2, clinic_reception.home_nurse_provider(h2.ws, h2.nurse_admin) x) n
 where n.order_id = h.order_id;
update hr_plan h set rate = (select c.rate from clinic_reception.orders o left join clinic_reception.services s on s.workspace_id = o.workspace_id and s.code = o.snapshot->>'code',
       lateral clinic_finance.doctor_contract_for_service(h.nurse_key, o.snapshot->>'code', nullif(btrim(coalesce(o.snapshot->>'name', '')), ''), s.department, h.day) c
       where o.id = h.order_id and c.fee_kind = 'percent' limit 1);
update hr_plan set note = case when nurse_admin is null then 'الحجز مالوش ممرضة' when provider_id is null then 'الممرضة مالهاش حساب مقدّم خدمة'
                               when rate is null then 'مالهاش عقد يومها' when dims is null then 'مفيش قيد خدمة للطلب' end,
                   amount = case when rate is not null then round(net * rate / 100, 2) end;
select 'PLAN' phase, order_id, code, day, net, nurse_key, rate, amount, note from hr_plan order by day;
select 'PLAN per nurse' phase, nurse_key, count(*) orders, sum(amount) total from hr_plan where note is null group by 2 order by 2;
do $$
declare r record; owner_u uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and active);
begin
  if (select count(*) from hr_plan where note is null) = 0 then raise notice 'مفيش حاجة تتسجل'; return; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', owner_u::text, true);
  for r in select * from hr_plan where note is null and amount > 0 order by day loop
    perform clinic_reception.post(r.ws, 'home_nurse_retro', r.order_id, 'نسبة ممرض/ة زيارة منزلية من 1-11-2026 (قرار المالك)', '5111', '2120', r.amount,
      r.dims || jsonb_build_object('provider_id', r.provider_id, 'order_id', r.order_id));
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (r.ws, 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92', 'home_nurse_retro', r.order_id, jsonb_build_object('nurse_key', r.nurse_key, 'rate', r.rate, 'amount', r.amount,
      'reason', 'قرار المالك: «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦»'));
  end loop;
end $$;
select 'AFTER' phase, h.nurse_key, count(j.id) entries, coalesce(sum(l.credit), 0) posted
  from hr_plan h left join clinic_reception.journal j on j.workspace_id = h.ws and j.source = 'home_nurse_retro' and j.source_id = h.order_id
  left join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2120' group by 2 order by 2;
rollback;
