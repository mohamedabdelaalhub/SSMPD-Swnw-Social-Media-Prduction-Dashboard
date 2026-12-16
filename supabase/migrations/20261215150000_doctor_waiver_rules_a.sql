-- «تنازل الطبيب» — rules PR-A (owner decisions typed 2026-12-14, relayed by main chat 9; follow-up of 20261214170000 / 20261214220000):
--   (b) insurance / contract lines: the doctor takes his NORMAL fee on the whole line — no waiver of any kind applies to a line on a
--       payer (a contract quote → claim, or the booking payer «تعاقد / تأمين»); the patient pays per contract as usual and the insurer
--       claim is untouched. clinic_reception.fee_waived is false on such a line (so fee_rate gives the doctor's normal rate even under a
--       permanent term or a per-line waiver row), and the term share of such a line is null (nothing is taken off the patient).
--   (c) the supplies estimate in the doctor's share = the CURRENT cost of the service's included supplies (snapshot BOM × quantity ×
--       the unit cost of the next on-hand lot, FIFO like clinic_reception.consume; the item's highest_cost when nothing is on hand),
--       deducted ONLY when the doctor's agreement has deduct_material_cost — the same base the execution fee uses:
--       share = (net − platform cut − referral cut − supplies if deduct_material_cost) × rate ÷ 100. Supplies are never waived: the
--       patient always pays at least the supplies part.
--   (d) offer-priced services: the doctor's waiver (per line or permanent term) now applies; the share is computed on the OFFER price
--       (orders.price). The centre's «خصم استثنائي» on an offer line stays refused (owner 2026-11-24: one discount only — العرض).
--       clinic_reception.offer_order_discount_zero lets orders.discount carry exactly the approved waiver percent on an offer line.
-- Packages (rule e) and stacking with another discount (rule a) are separate PRs (20261215170000 / 20261215160000); package and
-- other-discount lines behave as today here.
-- How (nothing removed; old texts saved in clinic_reception.waiver_rules_a_saved_defs for the exact rollback):
--   new  clinic_reception.line_relief_supplies(order) / line_relief_payer(order) / line_relief_block_for(order, waiver) /
--        line_relief_waiver_block(order);
--   replaced (own functions of 170000 / 220000 / 20261123200000, same signatures, grants kept): line_relief_block (= block_for(…, false):
--        identical answers), line_relief_share, line_relief_term_share, line_relief_term_apply, fee_waived, offer_order_discount_zero;
--   public.clinic_reception_line_relief (anchored, each anchor its exact expected count): a waiver request / confirmation checks
--        line_relief_waiver_block; the 'lines' read adds 'waiver_block' (the screen shows «تنازل الطبيب» on an offer line).
-- Rollback: supabase/rollbacks/20261215150000_doctor_waiver_rules_a.rollback.sql — Live dry-run: tests/doctor-waiver-rules-a-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.waiver_rules_a_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.waiver_followup_saved_defs') is null or to_regprocedure('clinic_reception.line_relief_term_apply(uuid)') is null
     or to_regprocedure('clinic_reception.fee_rate_base(uuid,uuid,numeric)') is null then
    raise exception 'طبّق 20261214220000 (متابعة تنازل الطبيب) الأول'; end if;
  if to_regprocedure('clinic_reception.offer_order_discount_zero()') is null or to_regclass('clinic_reception.lots') is null
     or to_regclass('clinic_reception.movements') is null then
    raise exception 'المتطلبات ناقصة: offer_order_discount_zero / lots / movements'; end if;
end $$;

create table clinic_reception.waiver_rules_a_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.waiver_rules_a_saved_defs enable row level security;
revoke all on clinic_reception.waiver_rules_a_saved_defs from public, anon, authenticated;
insert into clinic_reception.waiver_rules_a_saved_defs(name, def)
select s, pg_get_functiondef(s::regprocedure) from unnest(array[
  'clinic_reception.line_relief_block(uuid)', 'clinic_reception.line_relief_share(uuid,numeric)', 'clinic_reception.line_relief_term_share(uuid)',
  'clinic_reception.line_relief_term_apply(uuid)', 'clinic_reception.fee_waived(uuid,uuid)', 'clinic_reception.offer_order_discount_zero()',
  'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)']) s;

-- ------------------------------------------------------------------------------------------------ (c) supplies at current cost
create function clinic_reception.line_relief_supplies(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(round(sum(b.qty * coalesce(
      (select l.unit_cost from clinic_reception.lots l join clinic_reception.movements m on m.lot_id = l.id
        where l.workspace_id = o.workspace_id and l.item_id = b.item_id and (l.expiry_date is null or l.expiry_date >= current_date)
        group by l.id, l.unit_cost, l.expiry_date, l.received_at having sum(m.quantity) > 0
        order by l.expiry_date nulls last, l.received_at, l.id limit 1),
      (select i.highest_cost from clinic_reception.items i where i.id = b.item_id), 0)), 2), 0)
    from clinic_reception.orders o
    cross join lateral (select nullif(x->>'item_id', '')::uuid item_id, coalesce((x->>'quantity')::numeric, 0) * coalesce(o.quantity, 1) qty
                          from jsonb_array_elements(case when jsonb_typeof(o.snapshot->'bom') = 'array' then o.snapshot->'bom' else '[]'::jsonb end) x
                         where coalesce((x->>'included')::boolean, true)) b
   where o.id = p_order and b.item_id is not null $$;
revoke all on function clinic_reception.line_relief_supplies(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ (b) a line on a payer
create function clinic_reception.line_relief_payer(p_order uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare quoted boolean := false; pk text;
begin
  if to_regclass('clinic_reception.order_quotes') is not null then
    execute 'select exists (select 1 from clinic_reception.order_quotes q where q.order_id = $1)' into quoted using p_order;
  end if;
  if quoted then return true; end if;
  select to_jsonb(a)->>'payer_kind' into pk from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id where o.id = p_order;
  return coalesce(pk, '') = 'contract';
end $$;
revoke all on function clinic_reception.line_relief_payer(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ blocks: discount (as before) / waiver (offer allowed)
create function clinic_reception.line_relief_block_for(p_order uuid, p_waiver boolean) returns text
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
  select coalesce(sum(r.percent), 0) into mine from clinic_reception.line_reliefs r where r.order_id = o.id and r.status = 'approved';
  if coalesce(o.discount, 0) > mine or nullif(ap->>'discount_kind', '') is not null
     or exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = o.id and dr.status in ('pending', 'approved') and dr.percent > 0) then
    return 'الخدمة عليها خصم تاني — مفيش خصمين على نفس الخدمة'; end if;
  return null;
end $$;
revoke all on function clinic_reception.line_relief_block_for(uuid, boolean) from public, anon, authenticated;

create or replace function clinic_reception.line_relief_block(p_order uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.line_relief_block_for(p_order, false) $$;

create function clinic_reception.line_relief_waiver_block(p_order uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.line_relief_block_for(p_order, true) $$;
revoke all on function clinic_reception.line_relief_waiver_block(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the shares: supplies-aware (c), payer → none (b)
create or replace function clinic_reception.line_relief_share(p_order uuid, p_centre numeric) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; v_gross numeric; v_net numeric; v_rate numeric; v_share numeric; v_sup numeric := 0;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return jsonb_build_object('gross', 0, 'share', 0); end if;
  v_gross := round(o.price * o.quantity, 2);
  select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and (now() at time zone 'Africa/Cairo')::date between x.valid_from and x.valid_to
   order by x.valid_from desc limit 1;
  if not found then return jsonb_build_object('gross', v_gross, 'share', 0, 'rate', null); end if;
  v_net := round(v_gross * (1 - coalesce(p_centre, 0) / 100), 2);
  v_rate := coalesce(clinic_reception.fee_rate(o.id, ag.finance_contract_id, ag.rate), 0);
  if coalesce(ag.deduct_material_cost, false) then v_sup := clinic_reception.line_relief_supplies(o.id); end if;
  v_share := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o.id, v_net) - clinic_reception.referral_cut(o.id) - v_sup) * v_rate / 100, 2));
  return jsonb_build_object('gross', v_gross, 'share', v_share, 'rate', v_rate, 'percent', case when v_gross > 0 then round(v_share * 100 / v_gross, 2) else 0 end);
end $$;

create or replace function clinic_reception.line_relief_term_share(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; tm clinic_finance.doctor_fee_waiver_terms%rowtype;
  v_today date := (now() at time zone 'Africa/Cairo')::date; v_gross numeric; v_net numeric; v_rate numeric; v_share numeric; v_centre numeric; v_sup numeric := 0;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found then return null; end if;
  if clinic_reception.line_relief_payer(o.id) then return null; end if;   -- (b) insurance / contract: the doctor's normal fee, nothing off
  select * into ag from clinic_reception.doctor_agreements x
   where x.workspace_id = o.workspace_id and x.provider_id = o.provider_id and x.service_code = o.snapshot->>'code' and x.status = 'active'
     and v_today between x.valid_from and x.valid_to and x.finance_contract_id is not null
   order by x.valid_from desc limit 1;
  if not found then return null; end if;
  select * into tm from clinic_finance.doctor_fee_waiver_terms t
   where t.contract_id = ag.finance_contract_id and t.service_code = o.snapshot->>'code' and t.status = 'active'
     and t.valid_from <= v_today and (t.ended_on is null or v_today < t.ended_on)
   order by t.valid_from desc limit 1;
  if not found then return null; end if;
  v_gross := round(o.price * o.quantity, 2);
  if v_gross <= 0 then return null; end if;
  v_centre := coalesce((select rr.percent from clinic_reception.line_reliefs rr where rr.order_id = o.id and rr.kind = 'discount' and rr.status = 'approved'), 0);
  v_net := round(v_gross * (1 - v_centre / 100), 2);
  v_rate := coalesce(clinic_reception.fee_rate_base(o.id, ag.finance_contract_id, ag.rate), 0);
  if coalesce(ag.deduct_material_cost, false) then v_sup := clinic_reception.line_relief_supplies(o.id); end if;
  v_share := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o.id, v_net) - clinic_reception.referral_cut(o.id) - v_sup) * v_rate / 100, 2));
  return jsonb_build_object('term_id', tm.id, 'gross', v_gross, 'rate', v_rate, 'share', v_share,
    'percent', round(v_share * 100 / v_gross, 2));
end $$;

-- the term on a clean line — an offer line is clean for the waiver (d)
create or replace function clinic_reception.line_relief_term_apply(p_order uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; sh jsonb; pct numeric; r clinic_reception.line_reliefs%rowtype;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'ordered' or o.entitlement_id is not null then return null; end if;
  if exists (select 1 from clinic_reception.line_reliefs x where x.order_id = o.id and x.kind = 'waiver' and x.status in ('pending', 'approved')) then return null; end if;
  if clinic_reception.line_relief_waiver_block(o.id) is not null then return null; end if;
  sh := clinic_reception.line_relief_term_share(o.id);
  pct := (sh->>'percent')::numeric;
  if sh is null or coalesce(pct, 0) <= 0 then return null; end if;
  begin
    insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, provider_id, reason, status, confirm_mode, created_by, token, decided_at)
      values (o.workspace_id, o.id, 'waiver', pct, round(o.price * o.quantity * pct / 100, 2), round(o.price * o.quantity, 2), o.provider_id,
              'تنازل دائم في عقد الدكتور على الخدمة دي', 'approved', 'term', o.created_by, gen_random_uuid(), now())
      returning * into r;
    perform clinic_reception.line_relief_apply(o.id);
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (o.workspace_id, o.created_by, 'line_relief_waiver_term', r.id, (to_jsonb(r) - 'token') || jsonb_build_object('term_id', sh->>'term_id'));
  exception when others then return null;
  end;
  return pct;
end $$;

-- (b) no waiver on a payer line: the doctor's normal rate
create or replace function clinic_reception.fee_waived(p_order uuid, p_contract uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select not clinic_reception.line_relief_payer(p_order) and (
      exists (select 1 from clinic_reception.line_reliefs r join clinic_reception.orders o on o.id = r.order_id
                  where r.order_id = p_order and r.kind = 'waiver' and r.status = 'approved' and r.provider_id = o.provider_id)
      or (p_contract is not null and exists (
           select 1 from clinic_finance.doctor_fee_waiver_terms t join clinic_reception.orders o on o.id = p_order
            where t.contract_id = p_contract and t.service_code = o.snapshot->>'code' and t.status in ('active', 'ended')
              and t.valid_from <= (coalesce(o.completed_at, now()) at time zone 'Africa/Cairo')::date
              and (t.ended_on is null or (coalesce(o.completed_at, now()) at time zone 'Africa/Cairo')::date < t.ended_on)))) $$;

-- (d) an offer line keeps no discount — except exactly its approved doctor waiver
create or replace function clinic_reception.offer_order_discount_zero() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.discount > 0 and new.entitlement_id is null
     and coalesce(new.snapshot->'pricing_evidence'->>'source', (select s.pricing_evidence->>'source' from clinic_reception.services s where s.id = new.service_id)) = 'offer' then
    new.discount := least(new.discount, coalesce((select sum(r.percent) from clinic_reception.line_reliefs r
                                                   where r.order_id = new.id and r.kind = 'waiver' and r.status = 'approved'), 0));
  end if;
  return new;
end $$;

-- ------------------------------------------------------------------------------------------------ the RPC (in place)
do $$
declare d text := pg_get_functiondef('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'::regprocedure); p record; n int;
begin
  for p in select * from (values
      ($a$    blk := clinic_reception.line_relief_block(o.id);$a$,
       $b$    blk := case when p_action = 'waiver_request' then clinic_reception.line_relief_waiver_block(o.id) else clinic_reception.line_relief_block(o.id) end;$b$, 1),
      ($a$blk := clinic_reception.line_relief_block(r.order_id);$a$,
       $b$blk := case when r.kind = 'waiver' then clinic_reception.line_relief_waiver_block(r.order_id) else clinic_reception.line_relief_block(r.order_id) end;$b$, 3),
      ($a$'block', clinic_reception.line_relief_block(oo.id),$a$,
       $b$'block', clinic_reception.line_relief_block(oo.id), 'waiver_block', clinic_reception.line_relief_waiver_block(oo.id),$b$, 1)) x(a, b, k) loop
    n := (length(d) - length(replace(d, p.a, ''))) / length(p.a);
    if n <> p.k then raise exception 'clinic_reception_line_relief: السطر المتوقع موجود % مرة (لازم %): % (md5 %)', n, p.k, left(p.a, 60), md5(d); end if;
    d := replace(d, p.a, p.b);
  end loop;
  execute d;
end $$;

notify pgrst, 'reload schema';
commit;
