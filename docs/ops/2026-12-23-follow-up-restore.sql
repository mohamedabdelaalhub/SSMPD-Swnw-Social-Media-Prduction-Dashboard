-- OPS — the free follow-up («متابعة واحدة خلال 14 يوم») that stopped when the consult prices changed. Two parts, one transaction:
--   (a) the 27 rules again, on the current version of each service, with the same terms. Refused if any of them already has a rule.
--   (b) the free follow-up for every consult finished while the rule was lost (12 on 2026-12-23, more every working day), counted from the day of
--       the consult. No function opens one for an old consult (it is a trigger that counts from today), so the same row is written directly.
-- It also COUNTS who came back inside the 14 days and was charged. It refunds nothing: that is the owner's decision.
-- Run it AFTER 20261223280000 (#1736), or the rules are lost again at the next price change.
-- DRY-RUN as shipped (ROLLBACK). Real run = COMMIT, only with the owner's words in the main chat. Undo: docs/ops/2026-12-23-follow-up-restore-undo.sql
-- Counts, service codes and amounts only: no names, no phones.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $$ begin
  if to_regprocedure('clinic_reception.service_settings_carry_rows()') is null then raise exception 'طبّق 20261223280000 (#1736) الأول'; end if;
  if to_regclass('clinic_reception.follow_up_restore_20261223') is not null then raise exception 'السكريبت ده اتشغّل قبل كده'; end if;
end $$;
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
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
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
rollback;   -- DRY-RUN. Real run: COMMIT (owner's words).
