-- Live dry-run of 20261215150000_doctor_waiver_rules_a — ONE transaction ending in ROLLBACK (nothing kept).
-- People: THROWAWAY only (new auth users + admins inside this transaction): a plain 'reception' member (view + book) of the live
-- workspace and a 'super_admin' (records the doctor's confirmation with a reference) — the outcome never depends on who is on shift.
-- Fixture (made here, rolled back): ONE throwaway patient, two open visits (one cash, one on payer «تعاقد») and «ordered» lines of ONE
-- borrowed real doctor agreement valid today (rate > 0, linked to an active percent contract valid today, no pending / active term on
-- that code): o_cash (plain), o_offer (offer-priced snapshot), o_sup (snapshot BOM: one real workspace item), o_ins (payer visit, with an
-- approved waiver row made here). No execution, no invoice, no ledger line. Every expected value comes from the system's own functions
-- (fee_rate / fee_rate_base / platform_cut / referral_cut / the lots on hand). Output: one table + «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table wr_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table wr_ctx(k text primary key, v uuid) on commit drop;
create temp table wr_txt(k text primary key, v text) on commit drop;
create function pg_temp.wr_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.wr_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_line_relief(ws, a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.wr_v(k text) returns uuid language sql as $f$ select wr_ctx.v from wr_ctx where wr_ctx.k = $1 $f$;
create function pg_temp.wr_t(k text) returns text language sql as $f$ select wr_txt.v from wr_txt where wr_txt.k = $1 $f$;
create function pg_temp.wr_line(ws uuid, vi uuid, svc uuid, prov uuid, v_price numeric, v_snap jsonb, by_id uuid) returns uuid language plpgsql as $f$
declare v_o uuid; begin
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, discount, snapshot, status, created_by)
    values (ws, vi, svc, prov, v_price, 0, v_snap, 'ordered', by_id) returning id into v_o;
  return v_o; end $f$;
do $pre$
declare ws uuid; rec uuid; rec_u uuid; sa uuid; sa_u uuid; ag record; it record; v_pt uuid; ap1 uuid; ap2 uuid; v1 uuid; v2 uuid; err text; snap jsonb;
  o_cash uuid; o_offer uuid; o_sup uuid; o_ins uuid;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' and w.branch_id = public.default_branch_id() limit 1;
  select da.id agreement_id, da.provider_id, da.rate, da.deduct_material_cost, da.finance_contract_id, da.service_code, s.id service_id, s.price, s.name, s.department
    into ag
    from clinic_reception.doctor_agreements da
    join clinic_reception.providers pr on pr.id = da.provider_id and pr.active
    join clinic_finance.doctor_contracts c on c.id = da.finance_contract_id and c.status = 'active' and c.fee_kind = 'percent'
     and (now() at time zone 'Africa/Cairo')::date between c.valid_from and c.valid_to
    join clinic_reception.services s on s.workspace_id = da.workspace_id and s.code = da.service_code and s.active and s.price >= 100
   where da.workspace_id = ws and da.status = 'active' and da.rate > 0 and (now() at time zone 'Africa/Cairo')::date between da.valid_from and da.valid_to
     and coalesce(s.pricing_evidence->>'source', '') <> 'offer'
     and not exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.contract_id = da.finance_contract_id and t.service_code = da.service_code and t.status in ('pending', 'active'))
   order by da.deduct_material_cost desc, da.rate desc, s.price desc limit 1;
  -- a real workspace item with stock on hand (for the supplies estimate)
  select i.id, i.highest_cost into it from clinic_reception.items i
   where i.workspace_id = ws and exists (select 1 from clinic_reception.lots l join clinic_reception.movements m on m.lot_id = l.id where l.item_id = i.id
                                           and (l.expiry_date is null or l.expiry_date >= current_date) group by l.id having sum(m.quantity) > 0)
   order by i.code limit 1;
  begin
    rec_u := gen_random_uuid(); sa_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (rec_u, 'authenticated', 'authenticated', 'wra-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now()),
             (sa_u, 'authenticated', 'authenticated', 'wra-sa-dryrun-' || left(sa_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (rec_u, 'wra-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true) returning id into rec;
    insert into public.admins(user_id, email, name, role, active)
      values (sa_u, 'wra-sa-dryrun-' || left(sa_u::text, 8) || '@invalid.test', 'تجربة سوبر أدمن (rollback)', 'super_admin', true) returning id into sa;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, rec, array['view', 'book']);
    -- both on the workspace's branch, like a real member (same pattern as tests/pre-service-holds-live-rollback.sql)
    if to_regclass('public.admin_branches') is not null and to_regclass('public.inventory_branches') is not null then
      execute 'insert into public.admin_branches(admin_id, branch_id) select x, $3 from unnest(array[$1, $2]) x
                where exists (select 1 from public.inventory_branches b where b.id = $3) on conflict do nothing' using rec, sa, public.default_branch_id();
    end if;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-WRA-' || left(gen_random_uuid()::text, 6), 'مريض تجربة قواعد التنازل — يتلغي', '', rec) returning id into v_pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now(), now() + interval '15 minutes', 'arrived', rec) returning id into ap1;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now() + interval '20 minutes', now() + interval '35 minutes', 'arrived', rec) returning id into ap2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap1, v_pt, 'open', rec, now()) returning id into v1;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap2, v_pt, 'open', rec, now()) returning id into v2;
    snap := jsonb_build_object('code', ag.service_code, 'name', ag.name || ' (تجربة)', 'department', ag.department, 'bom', '[]'::jsonb);
    o_cash := pg_temp.wr_line(ws, v1, ag.service_id, ag.provider_id, ag.price, snap, rec);
    o_offer := pg_temp.wr_line(ws, v1, ag.service_id, ag.provider_id, round(ag.price * 0.7, 2), snap || jsonb_build_object('pricing_evidence', jsonb_build_object('source', 'offer')), rec);
    o_sup := pg_temp.wr_line(ws, v1, ag.service_id, ag.provider_id, ag.price,
      snap || jsonb_build_object('bom', case when it.id is null then '[]'::jsonb else jsonb_build_array(jsonb_build_object('item_id', it.id, 'quantity', 1, 'included', true)) end), rec);
    o_ins := pg_temp.wr_line(ws, v2, ag.service_id, ag.provider_id, ag.price, snap, rec);
    -- the payer flag AFTER the line exists (an order on a «تعاقد» visit asks the insurer's price list at insert — payer_arrival)
    update clinic_reception.appointments set payer_kind = 'contract' where id = ap2;
    -- an approved per-line waiver on the payer line (as an old row / a cash line later moved to a payer would leave it)
    insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, provider_id, reason, status, confirm_mode, created_by, token, decided_at)
      values (ws, o_ins, 'waiver', 10, round(ag.price * 0.1, 2), ag.price, ag.provider_id, 'تجربة تنازل على خدمة تأمين — يتلغي', 'approved', 'doctor', rec, gen_random_uuid(), now());
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into wr_res(chk, ok, detail) values ('00 fixture (throwaway reception + super admin, 1 patient, 2 open visits, 4 ordered lines of a real agreement valid today with no term)',
    err is null and ws is not null and rec is not null and sa is not null and ag.provider_id is not null and o_cash is not null and o_offer is not null and o_sup is not null and o_ins is not null,
    coalesce(err, 'rate ' || coalesce(ag.rate::text, '-') || ' price ' || coalesce(ag.price::text, '-') || ' deduct ' || coalesce(ag.deduct_material_cost::text, '-') || ' item ' || coalesce(it.id::text, 'none')));
  insert into wr_ctx values ('ws', ws), ('rec_u', rec_u), ('sa_u', sa_u), ('contract', ag.finance_contract_id), ('o_cash', o_cash), ('o_offer', o_offer), ('o_sup', o_sup), ('o_ins', o_ins), ('item', it.id);
  insert into wr_txt values ('rate', ag.rate::text), ('deduct', coalesce(ag.deduct_material_cost, false)::text),
    ('b_cash', coalesce(clinic_reception.line_relief_block(o_cash), '∅')), ('b_offer', coalesce(clinic_reception.line_relief_block(o_offer), '∅')),
    ('b_ins', coalesce(clinic_reception.line_relief_block(o_ins), '∅')), ('fee_ins_before', clinic_reception.fee_rate(o_ins, ag.finance_contract_id, ag.rate)::text);
  insert into wr_res(chk, ok, detail) values ('01 before: the payer line with a waiver row has fee rate 0 (the centre keeps the share) and the waiver is refused on offers',
    clinic_reception.fee_rate(o_ins, ag.finance_contract_id, ag.rate) = 0 and clinic_reception.line_relief_block(o_offer) = 'السعر ده عرض — مفيش خصم تاني عليه'
    and to_regclass('clinic_reception.waiver_rules_a_saved_defs') is null, 'fee ' || coalesce(clinic_reception.fee_rate(o_ins, ag.finance_contract_id, ag.rate)::text, '-'));
end $pre$;

-- >>> body >>>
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
-- <<< body <<<

do $post$
declare ws uuid := pg_temp.wr_v('ws'); rec_u uuid := pg_temp.wr_v('rec_u'); sa_u uuid := pg_temp.wr_v('sa_u'); kc uuid := pg_temp.wr_v('contract');
  o_cash uuid := pg_temp.wr_v('o_cash'); o_offer uuid := pg_temp.wr_v('o_offer'); o_sup uuid := pg_temp.wr_v('o_sup'); o_ins uuid := pg_temp.wr_v('o_ins'); v_item uuid := pg_temp.wr_v('item');
  v_rate numeric := pg_temp.wr_t('rate')::numeric; v_deduct boolean := pg_temp.wr_t('deduct')::boolean;
  r jsonb; ln jsonb; sh jsonb; v_exp numeric; v_sup numeric; v_net numeric; v_r numeric; w record; o record; v_pct numeric;
begin
  if o_cash is null or ws is null then return; end if;
  insert into wr_res(chk, ok, detail) values ('02 discount blocks answer exactly as before (cash / offer / payer)',
    coalesce(clinic_reception.line_relief_block(o_cash), '∅') = pg_temp.wr_t('b_cash') and coalesce(clinic_reception.line_relief_block(o_offer), '∅') = pg_temp.wr_t('b_offer')
    and coalesce(clinic_reception.line_relief_block(o_ins), '∅') = pg_temp.wr_t('b_ins'), pg_temp.wr_t('b_offer'));
  insert into wr_res(chk, ok, detail) values ('03 (d) the waiver block: offer open, payer «أتعابه العادية»',
    clinic_reception.line_relief_waiver_block(o_offer) is null and clinic_reception.line_relief_waiver_block(o_ins) like '%الدكتور بياخد أتعابه العادية%',
    coalesce(clinic_reception.line_relief_waiver_block(o_ins), '-'));
  insert into wr_res(chk, ok, detail) values ('04 (b) the payer line: the doctor''s normal rate despite the waiver row (= fee_rate_base, > 0)',
    clinic_reception.fee_rate(o_ins, kc, v_rate) = clinic_reception.fee_rate_base(o_ins, kc, v_rate) and clinic_reception.fee_rate(o_ins, kc, v_rate) > 0,
    pg_temp.wr_t('fee_ins_before') || ' → ' || clinic_reception.fee_rate(o_ins, kc, v_rate)::text);
  insert into wr_res(chk, ok, detail) values ('05 (b) no term share on a payer line', clinic_reception.line_relief_term_share(o_ins) is null, 'null');
  -- (c) the supplies estimate = 1 × the unit cost of the next on-hand lot of the item (FIFO: expiry, received, id)
  select l.unit_cost into v_exp from clinic_reception.lots l join clinic_reception.movements m on m.lot_id = l.id
   where l.item_id = v_item and l.workspace_id = ws and (l.expiry_date is null or l.expiry_date >= current_date)
   group by l.id, l.unit_cost, l.expiry_date, l.received_at having sum(m.quantity) > 0 order by l.expiry_date nulls last, l.received_at, l.id limit 1;
  v_sup := clinic_reception.line_relief_supplies(o_sup);
  insert into wr_res(chk, ok, detail) values ('06 (c) supplies at current cost = BOM × next on-hand lot (no item with stock → 0)',
    (v_item is null and v_sup = 0) or (v_item is not null and v_sup = round(v_exp, 2)), coalesce(v_sup::text, '-') || ' / ' || coalesce(v_exp::text, '-'));
  sh := clinic_reception.line_relief_share(o_sup, 0);
  select * into o from clinic_reception.orders where id = o_sup;
  v_net := round(o.price * o.quantity, 2);
  v_r := clinic_reception.fee_rate(o_sup, kc, v_rate);
  v_exp := least(v_net, round(greatest(0, v_net - clinic_reception.platform_cut(o_sup, v_net) - clinic_reception.referral_cut(o_sup) - case when v_deduct then v_sup else 0 end) * v_r / 100, 2));
  insert into wr_res(chk, ok, detail) values ('07 (c) the share deducts the supplies only when the agreement does (deduct ' || v_deduct::text || ')',
    (sh->>'share')::numeric = v_exp, coalesce(sh->>'share', '-') || ' / ' || v_exp::text);
  -- (d) the offer line through the screens' RPC, as the throwaway reception and super admin
  perform pg_temp.wr_as(rec_u);
  r := pg_temp.wr_call(ws, 'lines', '{}'::jsonb);
  select l.value into ln from jsonb_array_elements(r->'lines') l where l.value->>'order_id' = o_offer::text;
  insert into wr_res(chk, ok, detail) values ('08 reception «lines»: the offer line carries waiver_block null, block = the offer reason',
    r->>'error' is null and ln is not null and ln ? 'waiver_block' and ln->'waiver_block' = 'null'::jsonb and ln->>'block' = 'السعر ده عرض — مفيش خصم تاني عليه',
    coalesce(r->>'error', left(coalesce(ln::text, 'not listed'), 160)));
  r := pg_temp.wr_call(ws, 'discount_request', jsonb_build_object('order_id', o_offer, 'percent', 60, 'reason', 'تجربة خصم على عرض — يتلغي'));
  insert into wr_res(chk, ok, detail) values ('09 the centre''s exceptional discount on an offer: still refused', coalesce(r->>'error', '') like '%السعر ده عرض%', coalesce(r->>'error', 'accepted!'));
  v_pct := (clinic_reception.line_relief_share(o_offer, 0)->>'percent')::numeric;
  r := pg_temp.wr_call(ws, 'waiver_request', jsonb_build_object('order_id', o_offer, 'reason', 'تجربة تنازل على عرض — يتلغي'));
  insert into wr_res(chk, ok, detail) values ('10 reception asks the doctor waiver on the offer line → pending', r->>'status' = 'pending', coalesce(r->>'error', r->>'status'));
  perform pg_temp.wr_as(sa_u);
  r := pg_temp.wr_call(ws, 'decide', jsonb_build_object('id', r->>'id', 'approve', true, 'confirm_ref', 'تجربة مكالمة مع الدكتور — يتلغي'));
  select * into w from clinic_reception.line_reliefs where order_id = o_offer and kind = 'waiver' and status = 'approved';
  insert into wr_res(chk, ok, detail) values ('11 super admin records it → approved, percent = the share on the OFFER price, the line discount = it (offer guard keeps it)',
    r->>'status' = 'approved' and w.id is not null and w.percent = v_pct and v_pct > 0
    and (select x.discount = w.percent from clinic_reception.orders x where x.id = o_offer) and clinic_reception.fee_rate(o_offer, kc, v_rate) = 0,
    coalesce(r->>'error', r->>'status') || ' ' || coalesce(v_pct::text, '-'));
  update clinic_reception.orders set discount = 99 where id = o_offer;
  insert into wr_res(chk, ok, detail) values ('12 the offer guard: nothing beyond the waiver percent', (select x.discount = w.percent from clinic_reception.orders x where x.id = o_offer), 'guard');
  perform pg_temp.wr_as(rec_u);
  r := pg_temp.wr_call(ws, 'waiver_request', jsonb_build_object('order_id', o_cash, 'reason', 'تجربة — يتلغي'));
  insert into wr_res(chk, ok, detail) values ('13 a plain cash line: the waiver request works as before (pending)', r->>'status' = 'pending', coalesce(r->>'error', r->>'status'));
  r := pg_temp.wr_call(ws, 'waiver_request', jsonb_build_object('order_id', o_ins, 'reason', 'تجربة — يتلغي'));
  insert into wr_res(chk, ok, detail) values ('14 (b) a payer line: the waiver request refused with «أتعابه العادية»', coalesce(r->>'error', '') like '%الدكتور بياخد أتعابه العادية%', coalesce(r->>'error', 'accepted!'));
  insert into wr_res(chk, ok, detail) values ('15 nothing outside the fixture', (select count(*) = 0 from clinic_reception.line_reliefs lr
    where lr.created_at = now() and lr.order_id not in (o_cash, o_offer, o_sup, o_ins)), 'scope');
exception when others then insert into wr_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into wr_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 16, count(*) || ' rows' from wr_res;
select n, chk, ok, detail from wr_res order by n;
rollback;
