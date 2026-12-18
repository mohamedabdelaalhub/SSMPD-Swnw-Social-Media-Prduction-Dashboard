-- 2026-12-18 — close the stale PRE-DECEMBER open visits on the LIVE reception workspace (old trial leftovers, ~58 seen by main's
-- dry-run of 20261218460000). Run PART 1 first (read-only preview, file numbers only). PART 2 only on the owner's typed word, via main.
-- A visit is in scope ONLY if ALL hold: live workspace · status 'open' · work day (business_day(opened_at)) before 2026-12-01 ·
-- it has ≥ 1 order and EVERY order is still 'ordered' (nothing executed, nothing cancelled) · no package-session order (entitlement_id) ·
-- no invoice on the visit or its orders · no pre-service cash hold (any status) on the visit / its appointment.
-- PART 2: saves every touched row (full jsonb) in clinic_finance.ops_stale_visits_20261218, then per visit: each waiting order →
-- 'cancelled' + an audit row 'order_cancel' with the reason «تنظيف بيانات تجربة قديمة — بأمر المالك»; the visit → 'completed'
-- (closed_at now, close_note = the reason) + audit 'visit_close'; its appointment → 'completed' (exactly what «إنهاء الزيارة» does).
-- NO journal / ledger / stock / doctor-fee effect (nothing was executed or invoiced). Guards: 1..80 visits, every row saved once.
-- Audit actor = the first active super admin (the owner's order). UNDO at the bottom restores statuses and removes the audit rows.

-- ===================== PART 1 — preview (read-only) =====================
begin read only;
with s as (
  select v.id, v.visit_no, clinic_reception.business_day(v.opened_at) as work_day
    from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
   where v.status = 'open' and clinic_reception.business_day(v.opened_at) < date '2026-12-01'
     and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id)
     and not exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and (o.status <> 'ordered' or o.entitlement_id is not null))
     and not exists (select 1 from clinic_reception.invoices i where i.visit_id = v.id or i.order_id in (select o.id from clinic_reception.orders o where o.visit_id = v.id))
     and not exists (select 1 from clinic_reception.pre_service_holds h where h.visit_id = v.id or h.appointment_id = v.appointment_id))
select work_day, count(*) as visits, string_agg(visit_no::text, ', ' order by visit_no) as visit_nos,
       (select count(*) from clinic_reception.orders o where o.visit_id in (select id from s s2 where s2.work_day = s.work_day)) as orders
  from s group by work_day order by work_day;
rollback;

-- ===================== PART 2 — apply (owner's word only) =====================
begin;
create table if not exists clinic_finance.ops_stale_visits_20261218 (
  kind text not null check (kind in ('visit', 'order', 'appointment')), id uuid not null, row_before jsonb not null,
  saved_at timestamptz not null default now(), primary key (kind, id));
do $$
declare reason text := 'تنظيف بيانات تجربة قديمة — بأمر المالك'; actor uuid; n_v int; n_saved int; n_expect int;
begin
  select a.id into actor from public.admins a where a.active and a.role = 'super_admin' order by a.created_at limit 1;
  if actor is null then raise exception 'no active super admin for the audit rows — stop'; end if;
  create temp table t_v on commit drop as
    select v.id, v.workspace_id, v.appointment_id from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
     where v.status = 'open' and clinic_reception.business_day(v.opened_at) < date '2026-12-01'
       and exists (select 1 from clinic_reception.orders o where o.visit_id = v.id)
       and not exists (select 1 from clinic_reception.orders o where o.visit_id = v.id and (o.status <> 'ordered' or o.entitlement_id is not null))
       and not exists (select 1 from clinic_reception.invoices i where i.visit_id = v.id or i.order_id in (select o.id from clinic_reception.orders o where o.visit_id = v.id))
       and not exists (select 1 from clinic_reception.pre_service_holds h where h.visit_id = v.id or h.appointment_id = v.appointment_id);
  perform 1 from clinic_reception.visits v where v.id in (select id from t_v) for update;
  select count(*) into n_v from t_v;
  if n_v < 1 or n_v > 80 then raise exception 'expected 1..80 stale visits, found % — stop, nothing changed', n_v; end if;
  create temp table t_o on commit drop as select o.id, o.visit_id from clinic_reception.orders o where o.visit_id in (select id from t_v);
  insert into clinic_finance.ops_stale_visits_20261218(kind, id, row_before)
    select 'visit', v.id, to_jsonb(v) from clinic_reception.visits v where v.id in (select id from t_v)
    union all select 'order', o.id, to_jsonb(o) from clinic_reception.orders o where o.id in (select id from t_o)
    union all select 'appointment', a.id, to_jsonb(a) from clinic_reception.appointments a where a.id in (select appointment_id from t_v)
  on conflict do nothing;
  get diagnostics n_saved = row_count;
  select n_v * 2 + (select count(*) from t_o) into n_expect;
  if n_saved <> n_expect then raise exception 'saved % rows, expected % (already run?) — stop', n_saved, n_expect; end if;

  update clinic_reception.orders set status = 'cancelled' where id in (select id from t_o) and status = 'ordered';
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    select v.workspace_id, actor, 'order_cancel', o.id, jsonb_build_object('reason', reason, 'ops', 'stale_cleanup_20261218')
      from t_o o join t_v v on v.id = o.visit_id;
  update clinic_reception.visits set status = 'completed', closed_at = now(), close_note = reason where id in (select id from t_v);
  update clinic_reception.appointments set status = 'completed' where id in (select appointment_id from t_v);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    select workspace_id, actor, 'visit_close', id, jsonb_build_object('reason', reason, 'ops', 'stale_cleanup_20261218') from t_v;
end $$;
-- CHECK: every saved visit is completed, every saved order cancelled
select (select count(*) from clinic_finance.ops_stale_visits_20261218 where kind = 'visit') as visits,
       (select count(*) from clinic_reception.visits v join clinic_finance.ops_stale_visits_20261218 s on s.kind = 'visit' and s.id = v.id where v.status = 'completed') as closed,
       (select count(*) from clinic_finance.ops_stale_visits_20261218 where kind = 'order') as orders,
       (select count(*) from clinic_reception.orders o join clinic_finance.ops_stale_visits_20261218 s on s.kind = 'order' and s.id = o.id where o.status = 'cancelled') as cancelled;
commit;

-- ===================== UNDO (only on the owner's word) =====================
-- begin;
-- update clinic_reception.orders o set status = s.row_before->>'status' from clinic_finance.ops_stale_visits_20261218 s where s.kind = 'order' and s.id = o.id;
-- update clinic_reception.visits v set status = s.row_before->>'status', closed_at = nullif(s.row_before->>'closed_at', '')::timestamptz,
--        close_note = s.row_before->>'close_note' from clinic_finance.ops_stale_visits_20261218 s where s.kind = 'visit' and s.id = v.id;
-- update clinic_reception.appointments a set status = s.row_before->>'status' from clinic_finance.ops_stale_visits_20261218 s where s.kind = 'appointment' and s.id = a.id;
-- delete from clinic_reception.audit where detail->>'ops' = 'stale_cleanup_20261218';
-- commit;
