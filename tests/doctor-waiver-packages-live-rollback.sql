-- Live dry-run of 20261215170000_doctor_waiver_packages — ONE transaction ending in ROLLBACK (nothing kept).
-- People: THROWAWAY only (new auth users + admins inside this transaction): a plain 'reception' member, a financial manager (the term's
-- requester) and a general manager (its approver). Fixture (made here, rolled back): ONE throwaway patient; two throwaway packages on a
-- borrowed sellable template (P1 paid in full, P2 paid only its first-payment %), one entitlement each on the service of a borrowed real agreement valid today
-- (rate > 0, active percent contract, no pending / active term on that code); a throwaway ACTIVE permanent term on that contract + code;
-- package bookings + visits + their package lines. The EXECUTION is reproduced with the exact writes of «تنفيذ» on a package line
-- (invoice, package allocation when paid, package / entitlement figures, then the line → completed with fee 0) so the file's trigger runs
-- on the live tables and posts through the live clinic_reception.post — no real stock, no real shift. Every expected value comes from the
-- system's own functions (fee_rate / fee_rate_base / platform_cut / referral_cut / due). Output: one table + «999 all checks».
begin;
set local statement_timeout = '120s';
create temp table wp_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table wp_ctx(k text primary key, v uuid) on commit drop;
create temp table wp_num(k text primary key, v numeric) on commit drop;
create function pg_temp.wp_v(k text) returns uuid language sql as $f$ select wp_ctx.v from wp_ctx where wp_ctx.k = $1 $f$;
create function pg_temp.wp_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.wp_n(k text) returns numeric language sql as $f$ select wp_num.v from wp_num where wp_num.k = $1 $f$;
do $pre$
declare ws uuid; rec uuid; rec_u uuid; fm uuid; fm_u uuid; gm uuid; gm_u uuid; ag record; tpl uuid; v_pt uuid; err text; snap jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
  p1 uuid; p2 uuid; e1 uuid; e2 uuid; a1 uuid; a2 uuid; a3 uuid; v1 uuid; v2 uuid; v3 uuid; o1 uuid; o2 uuid; tm uuid;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' and w.branch_id = public.default_branch_id() limit 1;
  select da.id agreement_id, da.provider_id, da.rate, da.finance_contract_id, da.service_code, s.id service_id, s.price, s.name, s.department, c.doctor_key
    into ag
    from clinic_reception.doctor_agreements da
    join clinic_reception.providers pr on pr.id = da.provider_id and pr.active
    join clinic_finance.doctor_contracts c on c.id = da.finance_contract_id and c.status = 'active' and c.fee_kind = 'percent'
     and today between c.valid_from and c.valid_to
    join clinic_reception.services s on s.workspace_id = da.workspace_id and s.code = da.service_code and s.active and s.price >= 100
   where da.workspace_id = ws and da.status = 'active' and da.rate > 0 and today between da.valid_from and da.valid_to
     and coalesce(s.pricing_evidence->>'source', '') <> 'offer'
     and not exists (select 1 from clinic_finance.doctor_fee_waiver_terms t where t.contract_id = da.finance_contract_id and t.service_code = da.service_code and t.status in ('pending', 'active'))
   order by da.rate desc, s.price desc limit 1;
  -- a template a package may be sold on today (no private / custom one, inside its sell window)
  select t.id into tpl from clinic_reception.package_templates t
   where t.workspace_id = ws and coalesce((to_jsonb(t)->>'active')::boolean, true) and nullif(to_jsonb(t)->>'custom_patient_id', '') is null
     and coalesce((to_jsonb(t)->>'sell_from')::date, today) <= today and coalesce((to_jsonb(t)->>'sell_until')::date, today) >= today
   order by t.id limit 1;
  begin
    rec_u := gen_random_uuid(); fm_u := gen_random_uuid(); gm_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (rec_u, 'authenticated', 'authenticated', 'wpk-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', now(), now()),
             (fm_u, 'authenticated', 'authenticated', 'wpk-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', now(), now()),
             (gm_u, 'authenticated', 'authenticated', 'wpk-gm-dryrun-' || left(gm_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (rec_u, 'wpk-rec-dryrun-' || left(rec_u::text, 8) || '@invalid.test', 'تجربة استقبال (rollback)', 'reception', true) returning id into rec;
    insert into public.admins(user_id, email, name, role, active)
      values (fm_u, 'wpk-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', 'تجربة مدير مالي (rollback)', 'financial_manager', true) returning id into fm;
    insert into public.admins(user_id, email, name, role, active)
      values (gm_u, 'wpk-gm-dryrun-' || left(gm_u::text, 8) || '@invalid.test', 'تجربة مدير عام (rollback)', 'general_manager', true) returning id into gm;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, rec, array['view', 'book', 'execute']);
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-DRY-WPK-' || left(gen_random_uuid()::text, 6), 'مريض تجربة باكج وتنازل — يتلغي', '', rec) returning id into v_pt;
    insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, funded, recognized, created_by)
      values (ws, v_pt, tpl, 'باكج تجربة مدفوع (rollback)', 800, 2, today + 90, 'تجربة', 0, 0, rec) returning id into p1;
    insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, funded, recognized, created_by)
      values (ws, v_pt, tpl, 'باكج تجربة مش مدفوع (rollback)', 800, 2, today + 90, 'تجربة', 0, 0, rec) returning id into p2;
    update clinic_reception.packages set funded = 800 where id = p1;   -- paid in full
    -- P2 «not fully paid»: only what the live first-payment rule needs before the first session (min_first_percent snapshot, 0 if none)
    update clinic_reception.packages set funded = round(800 * coalesce(to_jsonb(packages)->>'min_first_percent', '0')::numeric / 100, 2) where id = p2;
    snap := jsonb_build_object('code', ag.service_code, 'name', ag.name || ' (تجربة)', 'department', ag.department, 'bom', '[]'::jsonb);
    insert into clinic_reception.entitlements(package_id, visit_no, service_id, quantity, allocated_value, snapshot) values (p1, 1, ag.service_id, 1, 400, snap) returning id into e1;
    insert into clinic_reception.entitlements(package_id, visit_no, service_id, quantity, allocated_value, snapshot) values (p2, 1, ag.service_id, 1, 400, snap) returning id into e2;
    -- the throwaway permanent term (FM requested, GM approved) on the borrowed contract + code
    insert into clinic_finance.doctor_fee_waiver_terms(contract_id, doctor_key, service_code, valid_from, reason, status, created_by, decided_by, decided_at, token)
      values (ag.finance_contract_id, ag.doctor_key, ag.service_code, today, 'تجربة تنازل دائم على الباكج — يتلغي', 'active', fm, gm, now(), gen_random_uuid()) returning id into tm;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now(), now() + interval '15 minutes', 'arrived', rec) returning id into a1;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now() + interval '20 minutes', now() + interval '35 minutes', 'arrived', rec) returning id into a2;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, v_pt, ag.provider_id, ag.service_id, now() + interval '40 minutes', now() + interval '55 minutes', 'arrived', rec) returning id into a3;
    update clinic_reception.appointments set package_id = p1, package_visit_no = 1 where id = a1;
    update clinic_reception.appointments set package_id = p2, package_visit_no = 1 where id = a2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, a1, v_pt, 'open', rec, now()) returning id into v1;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, a2, v_pt, 'open', rec, now()) returning id into v2;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, a3, v_pt, 'open', rec, now()) returning id into v3;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by, entitlement_id)
      values (ws, v1, ag.service_id, ag.provider_id, 1, 400, 0, snap, 'ordered', rec, e1) returning id into o1;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by, entitlement_id)
      values (ws, v2, ag.service_id, ag.provider_id, 1, 400, 0, snap, 'ordered', rec, e2) returning id into o2;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into wp_res(chk, ok, detail) values ('00 fixture (throwaway reception / FM / GM, 1 patient, 2 packages, 1 active term on a real agreement with no term, 3 visits, 2 package lines)',
    err is null and ws is not null and tpl is not null and ag.provider_id is not null and o1 is not null and o2 is not null and tm is not null,
    coalesce(err, 'rate ' || coalesce(ag.rate::text, '-') || ' · template ' || coalesce(tpl::text, 'none')));
  insert into wp_ctx values ('ws', ws), ('rec', rec), ('rec_u', rec_u), ('contract', ag.finance_contract_id), ('agreement', ag.agreement_id), ('prov', ag.provider_id), ('svc', ag.service_id),
    ('pt', v_pt), ('p1', p1), ('p2', p2), ('e1', e1), ('e2', e2), ('v1', v1), ('v2', v2), ('v3', v3), ('o1', o1), ('o2', o2);
  insert into wp_num values ('rate', ag.rate), ('p2_paid', (select funded from clinic_reception.packages where id = p2));
  insert into wp_res(chk, ok, detail) values ('01 before: no package adjustment exists; the term makes the package line''s fee rate 0',
    to_regclass('clinic_reception.package_waiver_shares') is null and clinic_reception.fee_rate(o1, ag.finance_contract_id, ag.rate) = 0,
    coalesce(clinic_reception.fee_rate(o1, ag.finance_contract_id, ag.rate)::text, '-'));
end $pre$;

-- >>> body >>>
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
-- <<< body <<<

do $post$
declare ws uuid := pg_temp.wp_v('ws'); rec uuid := pg_temp.wp_v('rec'); kc uuid := pg_temp.wp_v('contract'); agid uuid := pg_temp.wp_v('agreement');
  prov uuid := pg_temp.wp_v('prov'); svc uuid := pg_temp.wp_v('svc'); pt uuid := pg_temp.wp_v('pt');
  p1 uuid := pg_temp.wp_v('p1'); p2 uuid := pg_temp.wp_v('p2'); e1 uuid := pg_temp.wp_v('e1'); e2 uuid := pg_temp.wp_v('e2');
  v1 uuid := pg_temp.wp_v('v1'); v2 uuid := pg_temp.wp_v('v2'); v3 uuid := pg_temp.wp_v('v3'); o1 uuid := pg_temp.wp_v('o1'); o2 uuid := pg_temp.wp_v('o2');
  v_rate numeric := pg_temp.wp_n('rate'); i1 uuid; i2 uuid; err text; exp numeric; r record; pk record; iv record; ox uuid; oc uuid;
  pre numeric; cov numeric; x numeric; y numeric; cut numeric;
begin
  if o1 is null or ws is null then return; end if;
  perform pg_temp.wp_as(pg_temp.wp_v('rec_u'));   -- «تنفيذ» runs as the signed-in member (the postings carry the actor)
  -- the expected share of a 400 session (no supplies on it): the execution formula at the doctor's normal rate
  exp := least(400, round(greatest(0, 400 - clinic_reception.platform_cut(o1, 400) - clinic_reception.referral_cut(o1)) * clinic_reception.fee_rate_base(o1, kc, v_rate) / 100, 2));
  -- P1 (paid in full): the writes of «تنفيذ» on a package line, then the line → completed with fee 0
  err := null;
  begin
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, package_id, kind, amount, description)
      values (ws, pt, v1, o1, p1, 'service', 400, 'تجربة جلسة باكج') returning id into i1;
    insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (ws, i1, 'package', 400);
    update clinic_reception.packages set recognized = recognized + 400 where id = p1;
    update clinic_reception.entitlements set used = used + 1, recognized = recognized + 400 where id = e1;
    update clinic_reception.orders set status = 'completed', completed_at = now(), executed_by = rec, agreement_id = agid, doctor_fee = 0, net_revenue = 400 where id = o1;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  select * into r from clinic_reception.package_waiver_shares where order_id = o1;
  select * into pk from clinic_reception.packages where id = p1;
  insert into wp_res(chk, ok, detail) values ('02 paid package: the session executed with fee 0 → the share (execution formula, normal rate) goes back to the package',
    err is null and exp > 0 and r.share = exp and r.invoice_part = 0 and r.package_part = exp and r.price_cut = 0,
    coalesce(err, 'share ' || coalesce(r.share::text, '-') || ' / expected ' || exp::text));
  insert into wp_res(chk, ok, detail) values ('03 paid package: recognized = 400 − share, funded 800, price 800 (the share is the patient''s unused package money)',
    pk.recognized = 400 - exp and pk.funded = 800 and pk.contract_price = 800 and pk.funded - pk.recognized = 400 + exp,
    coalesce(pk.recognized::text, '-') || ' / ' || coalesce(pk.funded::text, '-') || ' / ' || coalesce(pk.contract_price::text, '-'));
  -- P2 (partly paid: only its first-payment %): the writes of «تنفيذ» — the package money covers what it can, the rest goes onto the
  -- session invoice (execution adds that unpaid part to funded), then the line → completed with fee 0
  pre := pg_temp.wp_n('p2_paid'); cov := least(pre, 400);
  err := null;
  begin
    insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, package_id, kind, amount, description)
      values (ws, pt, v2, o2, p2, 'service', 400, 'تجربة جلسة باكج') returning id into i2;
    if cov > 0 then insert into clinic_reception.allocations(workspace_id, invoice_id, source, amount) values (ws, i2, 'package', cov); end if;
    update clinic_reception.packages set funded = funded + 400 - cov, recognized = recognized + 400 where id = p2;
    update clinic_reception.entitlements set used = used + 1, recognized = recognized + 400 where id = e2;
    update clinic_reception.orders set status = 'completed', completed_at = now(), executed_by = rec, agreement_id = agid, doctor_fee = 0, net_revenue = 400 where id = o2;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  x := least(exp, 400 - cov); y := exp - x; cut := least(y, greatest(0, 800 - (pre + 400 - cov)));
  select * into r from clinic_reception.package_waiver_shares where order_id = o2;
  select * into pk from clinic_reception.packages where id = p2;
  select i.*, clinic_reception.due(i.id) due_now into iv from clinic_reception.invoices i where i.id = i2;
  insert into wp_res(chk, ok, detail) values ('04 partly-paid package: the unpaid part of the share comes off the session invoice, the rest back to the package',
    err is null and r.share = exp and r.invoice_part = x and r.package_part = y and r.price_cut = cut and iv.amount = 400 - x and iv.due_now = 400 - cov - x,
    coalesce(err, 'paid ' || pre || ' · invoice ' || coalesce(iv.amount::text, '-') || ' due ' || coalesce(iv.due_now::text, '-') || ' · x ' || x || ' y ' || y));
  insert into wp_res(chk, ok, detail) values ('05 partly-paid package: funded / price follow, recognized = 400 − share, owed drops only by the price cut',
    pk.funded = pre + 400 - cov - x and pk.contract_price = 800 - x - cut and pk.recognized = 400 - exp
    and pk.contract_price - pk.funded = (800 - (pre + 400 - cov)) - cut,
    coalesce(pk.funded::text, '-') || ' / ' || coalesce(pk.contract_price::text, '-') || ' / ' || coalesce(pk.recognized::text, '-'));
  insert into wp_res(chk, ok, detail) values ('06 audit: one «package_waiver_share» per adjusted session', (select count(*) = 2 from clinic_reception.audit a
    where a.action = 'package_waiver_share' and a.entity_id in (o1, o2)), 'audit');
  -- the arrival fix: a temporary normal order on a PACKAGE booking takes no term waiver, so «وصول» can replace it
  err := null;
  begin
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by)
      values (ws, v1, svc, prov, 1, 500, 0, jsonb_build_object('code', (select snapshot->>'code' from clinic_reception.orders where id = o1), 'name', 'تجربة', 'bom', '[]'::jsonb), 'ordered', rec)
      returning id into ox;
    delete from clinic_reception.orders where id = ox;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into wp_res(chk, ok, detail) values ('07 arrival fix: a normal order on a package booking gets no term waiver and can be deleted', err is null
    and not exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = ox), coalesce(err, 'deleted'));
  -- a normal (non-package) line of the same doctor + service still gets the term at order time
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, discount, snapshot, status, created_by)
    values (ws, v3, svc, prov, 1, 500, 0, jsonb_build_object('code', (select snapshot->>'code' from clinic_reception.orders where id = o1), 'name', 'تجربة', 'bom', '[]'::jsonb), 'ordered', rec)
    returning id into oc;
  insert into wp_res(chk, ok, detail) values ('08 a cash line of the same doctor + service still takes the term at order time',
    exists (select 1 from clinic_reception.line_reliefs lr where lr.order_id = oc and lr.kind = 'waiver' and lr.confirm_mode = 'term'), 'term');
  insert into wp_res(chk, ok, detail) values ('09 nothing outside the fixture', (select count(*) = 2 from clinic_reception.package_waiver_shares)
    and not exists (select 1 from clinic_reception.line_reliefs lr where lr.created_at = now() and lr.order_id <> oc), 'scope');
exception when others then insert into wp_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into wp_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 10, count(*) || ' rows' from wp_res;
select n, chk, ok, detail from wp_res order by n;
rollback;
