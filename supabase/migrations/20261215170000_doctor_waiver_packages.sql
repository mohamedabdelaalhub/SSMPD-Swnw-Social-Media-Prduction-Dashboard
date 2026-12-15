-- «تنازل الطبيب» — rule (e) PACKAGES (owner typed 2026-12-14: «لو دكتور هيتنازل عن نسبته يتخصم نسبة الطبيب من اللي هيتحصل من المريض
-- وتفضل نسبة المركز، إلا إذا حطينا نسبة خصم كمان غير الباقة»; mechanism (1) approved via main chat 9).
-- Before: a package session executed by a doctor whose contract has an active permanent waiver on that service got doctor fee 0 (fee_rate),
-- but the patient got nothing — the centre kept the doctor's share.
-- Now, when such a session is EXECUTED (orders.status ordered → completed, entitlement line, doctor fee 0 by the permanent term, not a
-- payer line), the doctor's share of that session goes to the patient:
--   share = (session value − platform cut − referral cut − the ACTUAL included supplies of the session if deduct_material_cost)
--           × the doctor's normal rate (fee_rate_base) ÷ 100 — the same base the execution fee uses; supplies are never waived;
--   1) the part of the session still unpaid on its invoice (x = least(share, invoice due)) comes off that invoice:
--        invoice amount − x, package funded − x and contract price − x (what is still owed on the package is unchanged), posted
--        «خصم تنازل الطبيب — باكج» Dr 4190 / Cr 1122;
--   2) the rest (y = share − x) was paid from the package money: it goes back to the package as the patient's credit:
--        package recognized − y (the money stays unused on the package), posted «تنازل الطبيب — رصيد للمريض في الباكج» Dr 4190 / Cr 2151;
--        if the package is not fully paid yet, its contract price drops by up to y (owed less) — the package rule funded ≤ contract
--        price keeps the rest as unused package money (the patient's credit, refundable as any unused package money);
--   the session's revenue is therefore (value − share): the centre keeps exactly its own %. entitlements.recognized is unchanged, so the
--   last session of an entitlement still takes its exact remainder.
--   An extra discount on top of a package is rule (a) (20261215160000); package lines carry no other discount today.
-- Bug fix (20261214220000, found here): «وصول» of a PACKAGE booking first inserts a normal order and then deletes it to put the package
-- line(s) in its place; with an active permanent term on that service the term trigger had already written a waiver row on the
-- temporary order, so the delete failed (FK) and the arrival was refused. clinic_reception.line_relief_term_on_order now skips an order
-- whose visit's booking is a package booking (old text saved in clinic_reception.waiver_packages_saved_defs).
-- Every adjustment is one row in clinic_reception.package_waiver_shares (session, package, invoice, share, invoice part, package part,
-- price cut) + clinic_reception.audit. Any failure RAISES (the execution is refused) — the centre must never silently keep the share.
-- Nothing removed. Rollback: supabase/rollbacks/20261215170000_doctor_waiver_packages.rollback.sql (refused once a session was adjusted)
-- Live dry-run: tests/doctor-waiver-packages-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.package_waiver_shares') is not null or to_regclass('clinic_reception.waiver_packages_saved_defs') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.line_relief_term_on_order()') is null then raise exception 'طبّق 20261214220000 الأول'; end if;
  if to_regprocedure('clinic_reception.fee_rate_base(uuid,uuid,numeric)') is null or to_regprocedure('clinic_reception.line_relief_payer(uuid)') is null
     or to_regprocedure('clinic_reception.fee_waived(uuid,uuid)') is null then
    raise exception 'طبّق 20261214220000 و 20261215150000 (قواعد تنازل الطبيب) الأول'; end if;
  if to_regprocedure('clinic_reception.due(uuid)') is null or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null then
    raise exception 'المتطلبات ناقصة: due / post'; end if;
end $$;

create table clinic_reception.waiver_packages_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.waiver_packages_saved_defs enable row level security;
revoke all on clinic_reception.waiver_packages_saved_defs from public, anon, authenticated;
insert into clinic_reception.waiver_packages_saved_defs(name, def)
  values ('clinic_reception.line_relief_term_on_order()', pg_get_functiondef('clinic_reception.line_relief_term_on_order()'::regprocedure));

-- a package booking's temporary order (replaced by the package line(s) at arrival) never takes the term waiver
create or replace function clinic_reception.line_relief_term_on_order() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'ordered' and new.entitlement_id is null
     and exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.status = 'active' and t.service_code = new.snapshot->>'code')
     and not exists (select 1 from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id
                      where v.id = new.visit_id and a.package_id is not null) then
    perform clinic_reception.line_relief_term_apply(new.id);
  end if;
  return null;
end $$;

create table clinic_reception.package_waiver_shares (
  order_id uuid primary key references clinic_reception.orders(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  package_id uuid not null references clinic_reception.packages(id),
  invoice_id uuid references clinic_reception.invoices(id),
  term_id uuid,
  session_value numeric(14,2) not null,
  rate numeric(8,4) not null,
  share numeric(14,2) not null check (share > 0),
  invoice_part numeric(14,2) not null check (invoice_part >= 0),
  package_part numeric(14,2) not null check (package_part >= 0),
  price_cut numeric(14,2) not null check (price_cut >= 0),
  created_at timestamptz not null default now(),
  check (invoice_part + package_part = share));
create index package_waiver_shares_package on clinic_reception.package_waiver_shares(package_id);
alter table clinic_reception.package_waiver_shares enable row level security;
revoke all on clinic_reception.package_waiver_shares from public, anon, authenticated;

-- the doctor's share of one EXECUTED package session under a permanent term (null = nothing to give)
create function clinic_reception.package_waiver_share(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ag clinic_reception.doctor_agreements%rowtype; inv clinic_reception.invoices%rowtype; tm uuid;
  v_extra numeric; v_net numeric; v_sup numeric := 0; v_rate numeric; v_share numeric; d date;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if not found or o.status <> 'completed' or o.entitlement_id is null or coalesce(o.doctor_fee, 0) <> 0 or o.agreement_id is null then return null; end if;
  select * into ag from clinic_reception.doctor_agreements where id = o.agreement_id;
  if not found or ag.finance_contract_id is null then return null; end if;
  if clinic_reception.line_relief_payer(o.id) or not clinic_reception.fee_waived(o.id, ag.finance_contract_id) then return null; end if;
  d := (coalesce(o.completed_at, now()) at time zone 'Africa/Cairo')::date;
  select t.id into tm from clinic_finance.doctor_fee_waiver_terms t
   where t.contract_id = ag.finance_contract_id and t.service_code = o.snapshot->>'code' and t.status in ('active', 'ended')
     and t.valid_from <= d and (t.ended_on is null or d < t.ended_on)
   order by t.valid_from desc limit 1;
  if tm is null then return null; end if;   -- only the permanent term reaches a package line (a per-line waiver is refused there)
  select * into inv from clinic_reception.invoices where order_id = o.id order by created_at limit 1;
  if not found then return null; end if;
  -- the session value = the invoice minus the extra supplies sold at sale price on it
  select coalesce(round(sum(-m.quantity * m.sale_price), 2), 0) into v_extra from clinic_reception.movements m where m.source_id = o.id and m.kind = 'sale';
  v_net := greatest(0, inv.amount - v_extra);
  if coalesce(ag.deduct_material_cost, false) then
    select coalesce(round(sum(-m.quantity * m.unit_cost), 2), 0) into v_sup from clinic_reception.movements m where m.source_id = o.id and m.kind = 'included';
  end if;
  v_rate := coalesce(clinic_reception.fee_rate_base(o.id, ag.finance_contract_id, ag.rate), 0);
  v_share := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o.id, v_net) - clinic_reception.referral_cut(o.id) - v_sup) * v_rate / 100, 2));
  if v_share <= 0 then return null; end if;
  return jsonb_build_object('term_id', tm, 'invoice_id', inv.id, 'value', v_net, 'rate', v_rate, 'supplies', v_sup, 'share', v_share);
end $$;
revoke all on function clinic_reception.package_waiver_share(uuid) from public, anon, authenticated;

create function clinic_reception.package_waiver_on_execute() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare sh jsonb; s numeric; x numeric; y numeric; cut numeric; due numeric; pk clinic_reception.packages%rowtype; inv uuid; dims jsonb;
begin
  if new.entitlement_id is null or old.status is not distinct from new.status or new.status <> 'completed' then return null; end if;
  if exists (select 1 from clinic_reception.package_waiver_shares where order_id = new.id) then return null; end if;
  sh := clinic_reception.package_waiver_share(new.id);
  if sh is null then return null; end if;
  s := (sh->>'share')::numeric; inv := (sh->>'invoice_id')::uuid;
  select p.* into pk from clinic_reception.packages p join clinic_reception.entitlements e on e.package_id = p.id where e.id = new.entitlement_id for update of p;
  if not found then raise exception 'تنازل الطبيب على جلسة باكج: الباكج مش موجود'; end if;
  due := greatest(0, coalesce(clinic_reception.due(inv), 0));
  x := least(s, due); y := s - x;
  cut := least(y, greatest(0, pk.contract_price - pk.funded));   -- what is still owed on the package (unchanged by step 1)
  dims := jsonb_build_object('patient_id', pk.patient_id, 'visit_id', new.visit_id, 'order_id', new.id, 'provider_id', new.provider_id,
    'department', new.snapshot->>'department', 'invoice_id', inv, 'package_id', pk.id);
  if x > 0 then
    update clinic_reception.invoices set amount = amount - x where id = inv;
    perform clinic_reception.post(new.workspace_id, 'package_waiver', new.id, 'خصم تنازل الطبيب — باكج', '4190', '1122', x, dims);
  end if;
  if y > 0 then
    perform clinic_reception.post(new.workspace_id, 'package_waiver_credit', new.id, 'تنازل الطبيب — رصيد للمريض في الباكج', '4190', '2151', y, dims);
  end if;
  update clinic_reception.packages set funded = funded - x, contract_price = contract_price - x - cut, recognized = recognized - s where id = pk.id;
  insert into clinic_reception.package_waiver_shares(order_id, workspace_id, package_id, invoice_id, term_id, session_value, rate, share, invoice_part, package_part, price_cut)
    values (new.id, new.workspace_id, pk.id, inv, (sh->>'term_id')::uuid, (sh->>'value')::numeric, (sh->>'rate')::numeric, s, x, y, cut);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (new.workspace_id, coalesce(public.my_admin_id(), new.executed_by, new.created_by), 'package_waiver_share', new.id,
            sh || jsonb_build_object('invoice_part', x, 'package_part', y, 'price_cut', cut, 'package_id', pk.id));
  return null;
end $$;
revoke all on function clinic_reception.package_waiver_on_execute() from public, anon, authenticated;
create trigger package_waiver_on_execute after update of status on clinic_reception.orders
  for each row execute function clinic_reception.package_waiver_on_execute();

notify pgrst, 'reload schema';
commit;
