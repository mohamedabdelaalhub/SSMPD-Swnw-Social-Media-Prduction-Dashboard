-- Live dry-run of 20261215160000_doctor_waiver_stacking — ONE transaction ending in ROLLBACK (nothing kept).
-- People: THROWAWAY only (new auth users + admins inside this transaction): a plain 'reception' member (view + book) of the live
-- workspace and a 'super_admin' (records the doctor's confirmation with a reference). Fixture (made here, rolled back): ONE throwaway
-- patient, two open visits (cash + payer «تعاقد»), «ordered» lines of ONE borrowed real agreement valid today (rate > 0, active percent
-- contract, no pending / active term on that code): o1 (a normal 10% discount), o2 (no discount), o_ins (payer visit, an approved waiver
-- row made here). No execution, no invoice, no ledger line. The real open lines' discounts are snapshotted before the body: after it,
-- the only real lines allowed to change are the ones the active permanent terms now cover (the backfill of rule a). Output: one table +
-- «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table ws_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ws_ctx(k text primary key, v uuid) on commit drop;
create temp table ws_real(order_id uuid primary key, discount numeric) on commit drop;
create function pg_temp.ws_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.ws_call(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_line_relief(ws, a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 160)); end $f$;
create function pg_temp.ws_v(k text) returns uuid language sql as $f$ select ws_ctx.v from ws_ctx where ws_ctx.k = $1 $f$;
create function pg_temp.ws_line(ws uuid, vi uuid, svc uuid, prov uuid, v_price numeric, v_snap jsonb, by_id uuid) returns uuid language plpgsql as $f$
declare v_o uuid; begin
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, discount, snapshot, status, created_by)
    values (ws, vi, svc, prov, v_price, 0, v_snap, 'ordered', by_id) returning id into v_o;
  return v_o; end $f$;
do $pre$
declare ws uuid; rec uuid; rec_u uuid; sa uuid; sa_u uuid; ag record; v_pt uuid; ap1 uuid; ap2 uuid; v1 uuid; v2 uuid; err text; snap jsonb;
  o1 uuid; o2 uuid; o_ins uuid; r jsonb;
begin
  insert into ws_real select o.id, o.discount from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where o.status = 'ordered' and v.status = 'open';
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' and w.branch_id = public.default_branch_id() limit 1;
  select da.id agreement_id, da.provider_id, da.rate, da.finance_contract_id, da.service_code, s.id service_id, s.price, s.name, s.department
    into ag
    from clinic_reception.doctor_agreements da
    join clinic_reception.providers pr on pr.id = da.provider_id and pr.active
    join clinic_finance.doctor_contracts c on c.id = da.finance_contract_id and c.status = 'active' and c.fee_kind = 'percent'
     and (now() at time zone 'Africa/Cairo')::date between c.valid_from and c.valid_to
    join clinic_reception.services s on s.workspace_id = da.workspace_id and s.code = da.service_code and s.active and s.price >= 100
   where da.workspace_id = ws and da.status = 'active' and da.rate > 0 and (now() at time zone 'Africa/Cairo')::date between da.valid_from and da.valid_to
     and coalesce(s.pricing_evidence->>'source', '') <> 'offer'
     and not exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.contract_id = da.finance_contract_id and t.service_code = da.service_code and t.status in ('pending', 'active'))
   order by da.rate desc, s.price desc limit 1;
  begin
    rec_u := gen_random_uuid(); sa_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (rec_u, 'authenticated', 'authenticated', 'wst-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now()),
             (sa_u, 'authenticated', 'authenticated', 'wst-sa-dryrun-' || left(sa_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (rec_u, 'wst-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true) returning id into rec;
    insert into public.admins(user_id, email, name, role, active)
      values (sa_u, 'wst-sa-dryrun-' || left(sa_u::text, 8) || '@invalid.test', 'تجربة سوبر أدمن (rollback)', 'super_admin', true) returning id into sa;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, rec, array['view', 'book']);
    -- both on the workspace's branch, like a real member (same pattern as tests/pre-service-holds-live-rollback.sql)
    if to_regclass('public.admin_branches') is not null and to_regclass('public.inventory_branches') is not null then
      execute 'insert into public.admin_branches(admin_id, branch_id) select x, $3 from unnest(array[$1, $2]) x
                where exists (select 1 from public.inventory_branches b where b.id = $3) on conflict do nothing' using rec, sa, public.default_branch_id();
    end if;
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-WST-' || left(gen_random_uuid()::text, 6), 'مريض تجربة تنازل فوق خصم — يتلغي', '', rec) returning id into v_pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now(), now() + interval '15 minutes', 'arrived', rec) returning id into ap1;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now() + interval '20 minutes', now() + interval '35 minutes', 'arrived', rec) returning id into ap2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap1, v_pt, 'open', rec, now()) returning id into v1;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, ap2, v_pt, 'open', rec, now()) returning id into v2;
    snap := jsonb_build_object('code', ag.service_code, 'name', ag.name || ' (تجربة)', 'department', ag.department, 'bom', '[]'::jsonb);
    o1 := pg_temp.ws_line(ws, v1, ag.service_id, ag.provider_id, ag.price, snap, rec);
    update clinic_reception.orders set discount = 10 where id = o1;
    o2 := pg_temp.ws_line(ws, v1, ag.service_id, ag.provider_id, ag.price, snap, rec);
    o_ins := pg_temp.ws_line(ws, v2, ag.service_id, ag.provider_id, ag.price, snap, rec);
    -- the payer flag AFTER the line exists (an order on a «تعاقد» visit asks the insurer's price list at insert — payer_arrival)
    update clinic_reception.appointments set payer_kind = 'contract' where id = ap2;
    insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, provider_id, reason, status, confirm_mode, created_by, token, decided_at)
      values (ws, o_ins, 'waiver', 10, round(ag.price * 0.1, 2), ag.price, ag.provider_id, 'تجربة تنازل على خدمة تأمين — يتلغي', 'approved', 'doctor', rec, gen_random_uuid(), now());
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into ws_res(chk, ok, detail) values ('00 fixture (throwaway reception + super admin, 1 patient, 2 open visits, 3 ordered lines of a real agreement valid today with no term)',
    err is null and ws is not null and rec is not null and sa is not null and ag.provider_id is not null and o1 is not null and o2 is not null and o_ins is not null,
    coalesce(err, 'rate ' || coalesce(ag.rate::text, '-') || ' price ' || coalesce(ag.price::text, '-') || ' · ' || (select count(*) from ws_real)::text || ' real open lines'));
  insert into ws_ctx values ('ws', ws), ('rec', rec), ('rec_u', rec_u), ('sa_u', sa_u), ('contract', ag.finance_contract_id), ('o1', o1), ('o2', o2), ('o_ins', o_ins);
  perform pg_temp.ws_as(rec_u);
  r := pg_temp.ws_call(ws, 'waiver_request', jsonb_build_object('order_id', o1, 'reason', 'تجربة — يتلغي'));
  insert into ws_res(chk, ok, detail) values ('01 before: the waiver on a line with another discount is refused (and the 20261215150000 helpers exist)',
    coalesce(r->>'error', '') like '%خصم تاني%' and to_regprocedure('clinic_reception.line_relief_block_for(uuid,boolean)') is not null
    and to_regclass('clinic_reception.line_relief_other') is null, coalesce(r->>'error', 'accepted!'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $pre$;

-- >>> body >>>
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
-- <<< body <<<

do $post$
declare ws uuid := pg_temp.ws_v('ws'); rec uuid := pg_temp.ws_v('rec'); rec_u uuid := pg_temp.ws_v('rec_u'); sa_u uuid := pg_temp.ws_v('sa_u'); kc uuid := pg_temp.ws_v('contract');
  o1 uuid := pg_temp.ws_v('o1'); o2 uuid := pg_temp.ws_v('o2'); o_ins uuid := pg_temp.ws_v('o_ins');
  r jsonb; p1 numeric; p2 numeric; v_rate numeric; d numeric; n_changed int; n_bad int;
begin
  if o1 is null or ws is null then return; end if;
  select da.rate into v_rate from clinic_reception.doctor_agreements da join clinic_reception.orders o on o.provider_id = da.provider_id and da.service_code = o.snapshot->>'code'
   where o.id = o1 and da.workspace_id = ws and da.status = 'active' and (now() at time zone 'Africa/Cairo')::date between da.valid_from and da.valid_to order by da.valid_from desc limit 1;
  -- (a) other discount first, then the per-line waiver
  p1 := (clinic_reception.line_relief_share(o1, 0)->>'percent')::numeric;
  perform pg_temp.ws_as(rec_u);
  r := pg_temp.ws_call(ws, 'waiver_request', jsonb_build_object('order_id', o1, 'reason', 'تجربة تنازل فوق خصم — يتلغي'));
  insert into ws_res(chk, ok, detail) values ('02 reception asks the waiver on the line with a 10% discount → pending', r->>'status' = 'pending', coalesce(r->>'error', r->>'status'));
  perform pg_temp.ws_as(sa_u);
  r := pg_temp.ws_call(ws, 'decide', jsonb_build_object('id', r->>'id', 'approve', true, 'confirm_ref', 'تجربة مكالمة مع الدكتور — يتلغي'));
  select o.discount into d from clinic_reception.orders o where o.id = o1;
  insert into ws_res(chk, ok, detail) values ('03 super admin records it → discount = 10 + the share on the LINE price; the other part remembered; fee rate 0',
    r->>'status' = 'approved' and p1 > 0 and d = 10 + p1 and (select x.percent from clinic_reception.line_relief_other x where x.order_id = o1) = 10
    and clinic_reception.fee_rate(o1, kc, v_rate) = 0, coalesce(r->>'error', r->>'status') || ' · ' || coalesce(d::text, '-') || ' = 10 + ' || coalesce(p1::text, '-'));
  -- outside paths keep the waiver on top
  update clinic_reception.orders set discount = 20 where id = o1;
  select o.discount into d from clinic_reception.orders o where o.id = o1;
  insert into ws_res(chk, ok, detail) values ('04 an outside path sets 20 → 20 + the waiver', d = 20 + p1, d::text);
  update clinic_reception.orders set discount = 0 where id = o1;
  select o.discount into d from clinic_reception.orders o where o.id = o1;
  insert into ws_res(chk, ok, detail) values ('05 the other discount removed → the waiver stays', d = p1, d::text);
  -- waiver first, then another discount
  p2 := (clinic_reception.line_relief_share(o2, 0)->>'percent')::numeric;
  perform pg_temp.ws_as(rec_u);
  r := pg_temp.ws_call(ws, 'waiver_request', jsonb_build_object('order_id', o2, 'reason', 'تجربة — يتلغي'));
  perform pg_temp.ws_as(sa_u);
  r := pg_temp.ws_call(ws, 'decide', jsonb_build_object('id', r->>'id', 'approve', true, 'confirm_ref', 'تجربة مكالمة مع الدكتور — يتلغي'));
  update clinic_reception.orders set discount = 15 where id = o2;
  select o.discount into d from clinic_reception.orders o where o.id = o2;
  insert into ws_res(chk, ok, detail) values ('06 waiver first, then a 15% discount → 15 + the waiver', r->>'status' = 'approved' and d = 15 + p2, coalesce(r->>'error', d::text));
  -- the exceptional discount keeps «مفيش خصمين»
  perform pg_temp.ws_as(rec_u);
  r := pg_temp.ws_call(ws, 'discount_request', jsonb_build_object('order_id', o2, 'percent', 45, 'reason', 'تجربة خصم استثنائي — يتلغي'));
  insert into ws_res(chk, ok, detail) values ('07 the exceptional discount on a line with another discount: still refused', coalesce(r->>'error', '') like '%خصم تاني%', coalesce(r->>'error', 'accepted!'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  -- a normal discount request on a waived line is accepted now
  begin
    insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, status, created_by) values (ws, o2, 5, 'تجربة طلب خصم — يتلغي', 'pending', rec);
    insert into ws_res(chk, ok, detail) values ('08 a normal discount request on a waived line: accepted', true, 'inserted');
  exception when others then insert into ws_res(chk, ok, detail) values ('08 a normal discount request on a waived line: accepted', false, left(sqlerrm, 160)); end;
  -- (b) a payer line is never stacked
  update clinic_reception.orders set discount = 30 where id = o_ins;
  insert into ws_res(chk, ok, detail) values ('09 a payer line with a waiver row: an outside 30% stays 30 (no waiver on top)',
    (select o.discount = 30 from clinic_reception.orders o where o.id = o_ins), (select o.discount::text from clinic_reception.orders o where o.id = o_ins));
  -- real lines: changed only where an active permanent term now covers them (the rule-a backfill)
  select count(*), count(*) filter (where not exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = x.order_id and lr.kind = 'waiver' and lr.confirm_mode = 'term' and lr.created_at = now()))
    into n_changed, n_bad
    from ws_real x join clinic_reception.orders o on o.id = x.order_id where o.discount is distinct from x.discount;
  insert into ws_res(chk, ok, detail) values ('10 real open lines: only the ones the active terms now cover changed (rule-a backfill)', n_bad = 0,
    n_changed || ' changed by the term backfill, ' || n_bad || ' unexpected');
  insert into ws_res(chk, ok, detail) values ('11 the backfilled «other» of lines that already had reliefs = discount − reliefs (nothing re-priced)',
    not exists (select 1 from clinic_reception.line_relief_other x join clinic_reception.orders o on o.id = x.order_id
                 where x.order_id not in (o1, o2, o_ins)
                   and o.status = 'ordered' and not exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = o.id and lr.confirm_mode = 'term' and lr.created_at = now())
                   and o.discount <> clinic_reception.line_relief_total(o.id, x.percent)), 'total');
exception when others then insert into ws_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into ws_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 12, count(*) || ' rows' from ws_res;
select n, chk, ok, detail from ws_res order by n;
rollback;
