-- LIVE test of docs/ops/2026-12-23-follow-up-restore.sql and its undo (ends in ROLLBACK; nothing stays). It can run BEFORE #1736 is applied.
-- Run it, check the rows, undo it, check that nothing is left. Counts, codes and amounts only.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table fr_state on commit drop as select md5(coalesce((select string_agg(to_jsonb(r)::text, '|' order by r.service_id) from clinic_reception.follow_up_rules r), '')) rules, md5(coalesce((select string_agg(to_jsonb(f)::text, '|' order by f.id) from clinic_reception.visit_follow_ups f), '')) ups;
-- >>> body >>>
create table clinic_reception.follow_up_restore_20261223(id uuid primary key default gen_random_uuid(), kind text not null check (kind in ('rule', 'follow_up')), target uuid not null, source uuid not null, row_md5 text not null, at timestamptz not null default now());
alter table clinic_reception.follow_up_restore_20261223 enable row level security;
revoke all on clinic_reception.follow_up_restore_20261223 from public, anon, authenticated;
do $do$
declare n int; bad int;
begin
  create temp table fr_lost on commit drop as
    select distinct on (o.workspace_id, coalesce(o.pricing_service_id::text, o.code)) o.id old_id, o.workspace_id, o.pricing_service_id, o.code, o.created_at old_at, r.included_count, r.valid_days, r.active rule_on, r.note, r.updated_by, r.updated_at rule_at,
           (select c.id from clinic_reception.services c where c.workspace_id = o.workspace_id and c.active and (c.pricing_service_id = o.pricing_service_id or c.code = o.code) order by c.pricing_service_id = o.pricing_service_id desc nulls last limit 1) new_id
      from clinic_reception.follow_up_rules r join clinic_reception.services o on o.id = r.service_id and not o.active join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
     order by o.workspace_id, coalesce(o.pricing_service_id::text, o.code), o.created_at desc, o.version desc;
  delete from fr_lost where new_id is null;   -- the service is off now
  select count(*), count(*) filter (where exists (select 1 from clinic_reception.follow_up_rules x where x.service_id = l.new_id)) into n, bad from fr_lost l;
  if bad > 0 then raise exception 'فيه % خدمة عندها قاعدة متابعة على السعر الحالي — شغّل الكشف تاني وراجع', bad; end if;
  if n <> 27 or (select count(distinct new_id) from fr_lost) <> 27 then raise exception 'عدد الخدمات % مش 27 — شغّل الكشف تاني وراجع', n; end if;
  if exists (select 1 from fr_lost where (included_count, valid_days, rule_on) is distinct from (1, 14, true)) then raise exception 'فيه قاعدة شروطها مش «متابعة واحدة خلال 14 يوم» — راجع'; end if;
  -- the consults finished while the rule was lost: on a version with no rule, made after the version that had it, finished after the rule was set.
  -- The other conditions are the ones of follow_up_order_after (20261128160000): finished, not from a package, not itself a follow-up
  create temp table fr_orders on commit drop as
    select o.id, o.workspace_id, o.visit_id, v.patient_id, o.provider_id, o.service_id, l.code, l.included_count, l.valid_days, o.completed_at, (o.completed_at at time zone 'Africa/Cairo')::date done_on
      from fr_lost l join clinic_reception.services z on z.workspace_id = l.workspace_id and (z.pricing_service_id = l.pricing_service_id or z.code = l.code) and z.created_at > l.old_at
      join clinic_reception.orders o on o.service_id = z.id and o.status = 'completed' and o.completed_at > l.rule_at and o.entitlement_id is null and not (o.snapshot ? 'follow_up')
      join clinic_reception.visits v on v.id = o.visit_id
     where not exists (select 1 from clinic_reception.follow_up_rules y where y.service_id = z.id) and not exists (select 1 from clinic_reception.visit_follow_ups f where f.origin_order_id = o.id);
  select count(*) into n from fr_orders;
  if n not between 12 and 60 then raise exception 'عدد الكشوفات % مش متوقع (كانوا 12) — وقف وراجع', n; end if;
  -- (a) the rules, same terms, same person who set them
  insert into clinic_reception.follow_up_rules(service_id, workspace_id, included_count, valid_days, active, note, updated_by, updated_at)
    select new_id, workspace_id, included_count, valid_days, rule_on, note, updated_by, rule_at from fr_lost;
  insert into clinic_reception.follow_up_restore_20261223(kind, target, source, row_md5)
    select 'rule', l.new_id, l.old_id, md5(to_jsonb(r)::text) from fr_lost l join clinic_reception.follow_up_rules r on r.service_id = l.new_id;
  -- (b) the free follow-ups: the row the trigger would have opened, counted from the day the consult was finished
  insert into clinic_reception.visit_follow_ups(workspace_id, origin_visit_id, origin_order_id, patient_id, provider_id, service_id, included, expires_on)
    select workspace_id, visit_id, id, patient_id, provider_id, service_id, included_count, done_on + valid_days from fr_orders;
  insert into clinic_reception.follow_up_restore_20261223(kind, target, source, row_md5)
    select 'follow_up', f.id, o.id, md5(to_jsonb(f)::text) from fr_orders o join clinic_reception.visit_follow_ups f on f.origin_order_id = o.id;
end $do$;
-- <<< body <<<
create temp table fr_out(n int, chk text, ok boolean, detail text) on commit drop;
insert into fr_out select 1, 'every active service whose rule was lost has the same rule again', count(*) = 27 and bool_and((r.included_count, r.valid_days, r.active, r.note) is not distinct from (l.included_count, l.valid_days, l.rule_on, l.note)), count(*)::text from fr_lost l left join clinic_reception.follow_up_rules r on r.service_id = l.new_id;
insert into fr_out select 2, 'one follow-up per consult, 1 visit left, last day = the consult day + 14', count(*) = (select count(*) from fr_orders) and bool_and(f.expires_on = o.done_on + 14 and clinic_reception.follow_up_left(f.id) = 1 and f.provider_id = o.provider_id and f.patient_id = o.patient_id), count(*)::text from fr_orders o join clinic_reception.visit_follow_ups f on f.origin_order_id = o.id;
create temp table fr_report on commit drop as
select 'rules restored' what, count(*)::text n, '1 free visit / 14 days' detail from clinic_reception.follow_up_restore_20261223 where kind = 'rule'
union all select 'free follow-ups opened', count(*)::text, string_agg(code || ': ' || k, ' · ' order by code) from (select code, count(*) k from fr_orders group by code) q having count(*) > 0
union all select 'follow-ups opened, total', count(*)::text, 'already out of date: ' || count(*) filter (where f.expires_on < clinic_reception.today()) || ' · last days ' || min(f.expires_on) || ' to ' || max(f.expires_on)
  from clinic_reception.follow_up_restore_20261223 t join clinic_reception.visit_follow_ups f on f.id = t.target where t.kind = 'follow_up'
-- came back to the same doctor inside the 14 days and was charged: a second consult at full price, or a «متابعة» with the fee. Before any invoice refund
union all select 'came back and charged: ' || case when b.fee then 'follow-up fee' else 'second consult' end, count(*)::text, 'consults: ' || count(distinct b.origin) || ' · amount: ' || sum(b.amount)
  from (select distinct on (x.id) x.id, o.id origin, x.snapshot ? 'follow_up' fee, round(x.price * x.quantity * (1 - x.discount / 100), 2) amount from fr_orders o
      join clinic_reception.visits v on v.patient_id = o.patient_id and v.id <> o.visit_id join clinic_reception.orders x on x.visit_id = v.id and x.provider_id = o.provider_id and x.status = 'completed' and x.entitlement_id is null
        and x.completed_at > o.completed_at and (x.completed_at at time zone 'Africa/Cairo')::date <= o.done_on + o.valid_days and x.price > 0
      join clinic_reception.services s on s.id = x.service_id and clinic_reception.consult_kind(s.name) in ('K', 'S', 'F') order by x.id, o.completed_at desc) b group by b.fee;
insert into fr_out select 3, 'INFO ' || what, true, n || ' · ' || coalesce(detail, '') from fr_report;
-- >>> undo >>>
do $do$
declare used int; changed int;
begin
  if to_regclass('clinic_reception.follow_up_restore_20261223') is null then raise exception 'السكريبت ده مش متشغّل'; end if;
  select count(*) into used from clinic_reception.follow_up_restore_20261223 t where t.kind = 'follow_up' and (exists (select 1 from clinic_reception.follow_up_uses u where u.follow_up_id = t.target)
      or exists (select 1 from clinic_reception.follow_up_extensions x where x.follow_up_id = t.target) or exists (select 1 from clinic_reception.appointments a where a.follow_up_id = t.target));
  select count(*) into changed from clinic_reception.follow_up_restore_20261223 t left join clinic_reception.follow_up_rules r on t.kind = 'rule' and r.service_id = t.target
      left join clinic_reception.visit_follow_ups f on t.kind = 'follow_up' and f.id = t.target where t.row_md5 is distinct from md5(coalesce(to_jsonb(r), to_jsonb(f))::text);
  if used + changed > 0 then raise exception 'فيه % متابعة اتحجزت أو اتمدّت و% صف اتغيّر بعد التشغيل — الرجوع هيضيّع شغل، راجع الأول', used, changed; end if;
  delete from clinic_reception.visit_follow_ups f using clinic_reception.follow_up_restore_20261223 t where t.kind = 'follow_up' and f.id = t.target;
  delete from clinic_reception.follow_up_rules r using clinic_reception.follow_up_restore_20261223 t where t.kind = 'rule' and r.service_id = t.target;
end $do$;
drop table clinic_reception.follow_up_restore_20261223;
-- <<< undo <<<
insert into fr_out select 4, 'after the undo everything is as it was', s.rules = md5(coalesce((select string_agg(to_jsonb(r)::text, '|' order by r.service_id) from clinic_reception.follow_up_rules r), '')) and s.ups = md5(coalesce((select string_agg(to_jsonb(f)::text, '|' order by f.id) from clinic_reception.visit_follow_ups f), '')), null from fr_state s;
select n, chk, ok, detail from fr_out order by n, chk;
rollback;
