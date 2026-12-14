-- «تنازل الطبيب» — rule (a) STACKING (owner decisions typed 2026-12-14, relayed by main chat 9; PR-B after 20261215150000):
--   «A doctor's waiver waives ONLY his % of the service. With another discount the doctor still waives (fee 0) and the other discount
--    comes off the CENTRE's share; the centre must not keep the doctor's share.»
-- Before: a line with another discount (booking discount, نقابة / نادي / فيزيتا / كارت العيلة / خاص, «نفس خصم الزيارة», staff discount,
-- a generic discount request) refused the per-line waiver and was skipped by the permanent term — but fee_rate still gave the doctor 0
-- under a term, so the centre kept the doctor's share. And a path that set orders.discount outright AFTER a waiver wiped the waiver.
-- Now:
--   * the doctor's waiver (per line or permanent term) applies on top of any other discount: the line discount = the other discount +
--     the doctor's share percent (the share is computed on the line price before the other discount — the other discount is the
--     centre's); the other discount is trimmed (never the waiver) so the patient always pays at least the supplies (current cost);
--   * every path that sets orders.discount outright keeps the waiver on top: BEFORE UPDATE OF discount trigger
--     clinic_reception.line_relief_keep_waiver records the incoming value as «the other discount» of the line
--     (clinic_reception.line_relief_other) and puts the approved reliefs back on top. Not touched: a line on a payer (insurance /
--     contract — rule b: normal fee, no waiver), a package line, an executed / cancelled line, and our own apply;
--   * the centre's «خصم استثنائي» keeps its own rule «مفيش خصمين على نفس الخدمة»: it is still refused on a line with another discount,
--     and while it is approved on a line an outside discount does not change that line (the exceptional one is already above the normal
--     ceiling);
--   * a normal discount request is now allowed on a line with a doctor waiver (refused only while an exceptional discount is pending /
--     approved there).
-- How (nothing removed; old texts saved in clinic_reception.waiver_stacking_saved_defs):
--   new  table clinic_reception.line_relief_other (order → the other discount %, backfilled for lines that already carry reliefs),
--        clinic_reception.line_relief_total(order, other) (the line discount), trigger line_relief_keep_waiver;
--   replaced (own functions, same signatures): line_relief_block_for (the waiver skips the «other discount» check), line_relief_apply
--        (other + reliefs, supplies floor, never re-triggers), line_relief_no_other_discount (refuses only under an exceptional discount).
-- Rollback: supabase/rollbacks/20261215160000_doctor_waiver_stacking.rollback.sql — Live dry-run: tests/doctor-waiver-stacking-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.waiver_stacking_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.waiver_rules_a_saved_defs') is null or to_regprocedure('clinic_reception.line_relief_block_for(uuid,boolean)') is null
     or to_regprocedure('clinic_reception.line_relief_supplies(uuid)') is null or to_regprocedure('clinic_reception.line_relief_payer(uuid)') is null then
    raise exception 'طبّق 20261215150000 (قواعد تنازل الطبيب أ) الأول'; end if;
end $$;

create table clinic_reception.waiver_stacking_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.waiver_stacking_saved_defs enable row level security;
revoke all on clinic_reception.waiver_stacking_saved_defs from public, anon, authenticated;
insert into clinic_reception.waiver_stacking_saved_defs(name, def)
select s, pg_get_functiondef(s::regprocedure) from unnest(array[
  'clinic_reception.line_relief_block_for(uuid,boolean)', 'clinic_reception.line_relief_apply(uuid)', 'clinic_reception.line_relief_no_other_discount()']) s;

-- ------------------------------------------------------------------------------------------------ the other discount of a line
create table clinic_reception.line_relief_other (
  order_id uuid primary key references clinic_reception.orders(id) on delete cascade,
  percent numeric(5,2) not null default 0 check (percent >= 0 and percent <= 100),
  updated_at timestamptz not null default now());
alter table clinic_reception.line_relief_other enable row level security;
revoke all on clinic_reception.line_relief_other from public, anon, authenticated;
-- lines that already carry approved reliefs: their discount is the reliefs (no other discount could coexist before)
insert into clinic_reception.line_relief_other(order_id, percent)
select o.id, greatest(0, least(100, coalesce(o.discount, 0) - coalesce(sum(r.percent), 0)))
  from clinic_reception.orders o join clinic_reception.line_reliefs r on r.order_id = o.id and r.status = 'approved'
 group by o.id, o.discount;

-- the line discount = the other discount + the approved reliefs (centre exceptional + doctor waiver); the other discount is trimmed so
-- the patient pays at least the supplies (current cost); while an exceptional discount is approved the other discount is not added
create function clinic_reception.line_relief_total(p_order uuid, p_other numeric) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v numeric; exc boolean; gross numeric; sup numeric; room numeric;
begin
  select coalesce(sum(percent), 0), coalesce(bool_or(kind = 'discount'), false) into v, exc
    from clinic_reception.line_reliefs where order_id = p_order and status = 'approved';
  if v > 100 then raise exception 'الخصم الاستثنائي + تنازل الطبيب أكتر من سعر الخدمة'; end if;
  if exc or coalesce(p_other, 0) <= 0 then return v; end if;
  select round(o.price * o.quantity, 2) into gross from clinic_reception.orders o where o.id = p_order;
  sup := case when coalesce(gross, 0) > 0 then least(100, clinic_reception.line_relief_supplies(p_order) * 100 / gross) else 0 end;
  room := greatest(0, 100 - sup - v);
  return round(v + least(least(100, p_other), room), 2);
end $$;
revoke all on function clinic_reception.line_relief_total(uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ replaced own functions
-- the waiver no longer looks at other discounts (rule a); the exceptional discount keeps «مفيش خصمين»
create or replace function clinic_reception.line_relief_block_for(p_order uuid, p_waiver boolean) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ap jsonb; mine numeric; quoted boolean := false;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return 'الخدمة مش موجودة'; end if;
  if o.status <> 'ordered' then return 'الخدمة اتنفذت أو اتلغت — الخصم والتنازل قبل التحصيل بس'; end if;
  if o.entitlement_id is not null then return 'خدمة باكج بسعرها المتعاقد عليه'; end if;
  if coalesce(o.price, 0) * coalesce(o.quantity, 1) <= 0 then return 'الخدمة مالهاش سعر'; end if;
  if not coalesce(p_waiver, false) and clinic_reception.order_is_offer(o.id) then return 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
  select to_jsonb(a) into ap from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id;
  if to_regclass('clinic_reception.order_quotes') is not null then
    execute 'select exists (select 1 from clinic_reception.order_quotes q where q.order_id = $1)' into quoted using o.id;
  end if;
  if quoted or coalesce(ap->>'payer_kind', '') = 'contract' then
    return case when coalesce(p_waiver, false) then 'خدمة على جهة تعاقد / تأمين — الدكتور بياخد أتعابه العادية عليها'
                else 'خدمة على جهة تعاقد / تأمين — مفيش خصم استثنائي ولا تنازل عليها' end; end if;
  if coalesce(p_waiver, false) then return null; end if;   -- (a) the doctor's waiver stacks on any other discount
  select coalesce(sum(r.percent), 0) into mine from clinic_reception.line_reliefs r where r.order_id = o.id and r.status = 'approved';
  if coalesce(o.discount, 0) > mine or nullif(ap->>'discount_kind', '') is not null
     or exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = o.id and dr.status in ('pending', 'approved') and dr.percent > 0)
     or coalesce((select x.percent from clinic_reception.line_relief_other x where x.order_id = o.id), 0) > 0 then
    return 'الخدمة عليها خصم تاني — مفيش خصمين على نفس الخدمة'; end if;
  return null;
end $$;

create or replace function clinic_reception.line_relief_apply(p_order uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v numeric; oth numeric; cur numeric;
begin
  select o.discount into cur from clinic_reception.orders o where o.id = p_order;
  select x.percent into oth from clinic_reception.line_relief_other x where x.order_id = p_order;
  if not found then
    -- first relief on this line: whatever discount it carries now is the other discount (no relief was on it yet)
    oth := greatest(0, least(100, coalesce(cur, 0)));
    insert into clinic_reception.line_relief_other(order_id, percent) values (p_order, oth) on conflict (order_id) do nothing;
  end if;
  v := clinic_reception.line_relief_total(p_order, oth);
  perform set_config('clinic.line_relief_apply', '1', true);
  update clinic_reception.orders set discount = v where id = p_order and status = 'ordered';
  if not found then perform set_config('clinic.line_relief_apply', '', true); raise exception 'الخدمة اتنفذت أو اتلغت — الطلب ماينفعش يتطبق'; end if;
  perform set_config('clinic.line_relief_apply', '', true);
  return v;
end $$;

-- a normal discount request is refused only while an EXCEPTIONAL discount is pending / approved on the line (the waiver stacks)
create or replace function clinic_reception.line_relief_no_other_discount() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if coalesce(new.percent, 0) > 0 and exists (select 1 from clinic_reception.line_reliefs r where r.order_id = new.order_id and r.kind = 'discount' and r.status in ('pending', 'approved')) then
    raise exception 'الخدمة دي عليها خصم استثنائي — مفيش خصم تاني عليها'; end if;
  return new;
end $$;

-- ------------------------------------------------------------------------------------------------ every outside path keeps the waiver on top
create function clinic_reception.line_relief_keep_waiver() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if coalesce(current_setting('clinic.line_relief_apply', true), '') = '1' then return new; end if;
  if new.discount is not distinct from old.discount or new.status <> 'ordered' or new.entitlement_id is not null then return new; end if;
  if not exists (select 1 from clinic_reception.line_reliefs r where r.order_id = new.id and r.status = 'approved') then return new; end if;
  if clinic_reception.line_relief_payer(new.id) then return new; end if;   -- (b) a payer line: its own price, no waiver
  insert into clinic_reception.line_relief_other(order_id, percent, updated_at) values (new.id, greatest(0, least(100, coalesce(new.discount, 0))), now())
    on conflict (order_id) do update set percent = excluded.percent, updated_at = now();
  new.discount := clinic_reception.line_relief_total(new.id, greatest(0, least(100, coalesce(new.discount, 0))));
  return new;
end $$;
revoke all on function clinic_reception.line_relief_keep_waiver() from public, anon, authenticated;
create trigger line_relief_keep_waiver before update of discount on clinic_reception.orders
  for each row execute function clinic_reception.line_relief_keep_waiver();

-- open lines that were skipped by an active permanent term because they had another discount: the term applies now
select clinic_reception.line_relief_term_apply(x.id) from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id
 where x.status = 'ordered' and v.status = 'open' and x.entitlement_id is null and coalesce(x.discount, 0) > 0
   and exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.status = 'active' and t.service_code = x.snapshot->>'code')
   and not exists (select 1 from clinic_reception.line_reliefs r where r.order_id = x.id and r.kind = 'waiver' and r.status in ('pending', 'approved'));

notify pgrst, 'reload schema';
commit;
