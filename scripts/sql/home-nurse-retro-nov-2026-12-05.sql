-- ⚠ 2026-12-20: this script once counted in-centre nursing as home (performer_mode only); it now requires a home-visit order on the visit,
-- and 20261220060000_nurse_share_home_only reverses what it posted on in-centre visits.
-- Owner 2026-12-05: «التمريض هياخد نسبة ٢٠ ٪ من خدمات المنزلي بداية من ١ نوفمبر ٢٠٢٦». RUN AFTER home-nurse-contracts-from-nov-2026-12-05.sql.
-- Home-nursing bookings («ممرض/ة لوحده») that were EXECUTED ON THE UNIT «التمريض» (0%) since 2026-11-01 paid the nurse nothing. This posts
-- the nurse's share as ONE dated adjustment per order through the normal reception posting (clinic_reception.post):
--   source 'home_nurse_retro' (source_id = the order), 5111 → 2120, provider = the BOOKING nurse's own reception provider
--   (clinic_reception.home_nurse_provider), same patient / visit / invoice dimensions as the order's own 'service' entry, so her balance,
--   «صرف الحساب» and «صرف مستحقات بالفواتير» pick it up (payable once the patient paid the invoice);
--   amount = round(order net_revenue × her contract rate on that day / 100, 2) — contract from clinic_finance.doctor_contract_for_service
--   (needs the 2026-11-01 start applied first, else the order is listed as «مالهاش عقد يومها» and skipped).
-- Frozen orders are NOT edited. One audit row per order (clinic_reception.audit 'home_nurse_retro') quoting the owner.
-- Live 2026-12-05: 5 orders (0000172 حقنة عضل, 50 each) → EMP-000003 شهد مختار 4 × 10 = 40, EMP-000011 احمد علاء الدين 1 × 10 = 10; total 50.
-- Runs the posting as the owner's account (authenticated window) so access / audit carry him.
-- ROLLBACK BY DEFAULT: prints the PLAN (per order + per nurse) and AFTER; the main chat changes the last line to COMMIT (owner's words).
begin;
set local lock_timeout = '5s';
create temp table hr_plan(order_id uuid primary key, ws uuid, code text, day date, net numeric, nurse_admin uuid, nurse_key text, provider_id uuid,
                          rate numeric, amount numeric, dims jsonb, note text) on commit drop;
insert into hr_plan(order_id, ws, code, day, net, nurse_admin, dims)
select o.id, o.workspace_id, o.snapshot->>'code', (o.completed_at at time zone 'Africa/Cairo')::date, o.net_revenue, a.nurse_admin_id,
       (select j.dimensions from clinic_reception.journal j where j.workspace_id = o.workspace_id and j.source = 'service' and j.source_id = o.id)
  from clinic_reception.orders o
  join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
  join clinic_reception.providers p on p.id = o.provider_id and p.doctor_key is null
  join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id and a.performer_mode = 'nurse_alone'
 where o.status = 'completed' and o.completed_at >= timestamptz '2026-11-01 00:00 Africa/Cairo' and coalesce(o.doctor_fee, 0) = 0
   -- 2026-12-20 (owner: «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط»): only a visit carrying a home-visit order
   and exists (select 1 from clinic_reception.orders o2 left join clinic_reception.services s2 on s2.id = o2.service_id
                where o2.visit_id = o.visit_id and o2.status <> 'cancelled'
                  and (coalesce(s2.is_home, false) or btrim(coalesce(o2.snapshot->>'name', s2.name, '')) like 'خدمة تمريض منزلي%رسوم الزيارة%'))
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
rollback;   -- change to COMMIT to apply (main chat, owner's words) — AFTER the contracts start on 2026-11-01
