-- Live dry-run of 20261219500000_new_year_derm_discount («خصم رأس السنة» للجلدية والتجميل) — ONE transaction ending in ROLLBACK.
-- Nothing is kept. Isolated fixture made inside the transaction: ONE throwaway reception patient and throwaway appointments / visits /
-- «ordered» lines on it (no execution, no collection, no invoice, no ledger line). Real services, providers and the live Sono workspace
-- are only BORROWED (read). Role: a plain reception member with «book», picked BY ROLE (never by name), via request.jwt.claims; the
-- super admin only reads the usage report. The unrelated cash-shift guard is stubbed inside the txn if that member has no open shift.
-- Output: (1) one table of checks + «999 all checks»; (2) EVERY active service of the three derm / cosmetics departments with IN / OUT
-- and the reason (department / excluded:<pattern> / excluded:is_home) — the owner's exclusion rule printed, nothing guessed silently.
-- No patient name / phone is printed. Reads no scheduler table and touches nothing outside the reception discount path.
begin;
set local statement_timeout = '120s';
create temp table ny_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ny_ctx(k text primary key, v uuid) on commit drop;
create temp table ny_num(k text primary key, v numeric) on commit drop;
create temp table ny_list(department text, code text, service text, price numeric, offer boolean, verdict text, reason text) on commit drop;
create function pg_temp.ny_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.ny_cmd(ws uuid, a text, p jsonb) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_command(ws, a, p, gen_random_uuid());
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
create function pg_temp.ny_v(k text) returns uuid language sql as $f$ select v from ny_ctx where ny_ctx.k = $1 $f$;
do $pre$
declare ws uuid; ra uuid; ru uuid; su uuid; prov uuid; g jsonb; v_pt uuid;
begin
  insert into ny_res(chk, ok, detail) values ('00a before: not applied', to_regclass('clinic_reception.desk_discount_campaigns') is null, 'to_regclass');
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.admin_id = xr_a.id and m.workspace_id = ws and 'book' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select user_id into su from public.admins where active and user_id is not null and role = 'super_admin' order by created_at limit 1;
  select id into prov from clinic_reception.providers where workspace_id = ws and active order by name limit 1;
  insert into ny_ctx values ('ws', ws), ('ra', ra), ('ru', ru), ('su', su), ('prov', prov);
  -- the existing discounts OUTSIDE the fixture (compared after the body)
  insert into ny_num values ('orders_disc_n', (select count(*) from clinic_reception.orders where discount > 0)),
    ('orders_disc_sum', (select coalesce(sum(discount), 0) from clinic_reception.orders where discount > 0)),
    ('dr_n', (select count(*) from clinic_reception.discount_requests)),
    ('ap_disc_n', (select count(*) from clinic_reception.appointments where discount_kind is not null));
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-NY-' || left(gen_random_uuid()::text, 6), 'مريض تجربة خصم رأس السنة — يتلغي', '', ra) returning id into v_pt;
  exception when others then insert into ny_res(chk, ok, detail) values ('00c throwaway patient', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  insert into ny_ctx values ('pt', v_pt);
  perform pg_temp.ny_as(ru);
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $s$ begin return; end $s$';
        insert into ny_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, 'stubbed in this txn (the reception member had no open shift)');
      end if;
    exception when others then insert into ny_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, left(sqlerrm, 120)); end;
  end if;
  insert into ny_res(chk, ok, detail) values ('00 fixture: live Sono workspace, a plain reception member (by role), a super admin, a provider, 1 throwaway patient',
    ws is not null and ru is not null and su is not null and prov is not null and v_pt is not null, 'ok');
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.desk_discount_campaigns') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.set_booking_discount(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.set_booking_discount_before_offer(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.order_discount(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.order_discount_before_offer(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.booking_discount_max_for(text)') is null
     or to_regprocedure('clinic_reception.booking_discount_apply()') is null
     or to_regprocedure('clinic_reception.order_is_offer(uuid)') is null
     or to_regprocedure('clinic_reception.service_is_offer(uuid)') is null
     or to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)') is null
     or to_regprocedure('public.clinic_reception_invoice_print(uuid,uuid)') is null then
    raise exception 'المتطلبات ناقصة: خصومات الحجز / العروض / الملخص / الفاتورة'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ the campaign table
create table clinic_reception.desk_discount_campaigns (
  code text primary key,
  discount_kind text not null check (discount_kind in ('new_year')),
  label_ar text not null,
  workspace text not null,                       -- a readable name of the branch ('sono')
  branch_id uuid not null,                       -- the reception workspace's branch must be this one
  valid_from date not null,                      -- Cairo days, inclusive (the VISIT day)
  valid_to date not null,
  max_percent numeric(5,2) not null check (max_percent > 0 and max_percent <= 100),
  presets numeric[] not null default '{}',
  department_names text[] not null,
  -- owner addendum 2026-12-19: emergency / surgery / chemo / home nursing / medical reports are OUT even inside the departments.
  -- ILIKE patterns on the service name, its department and its pricing category; home nursing also by services.is_home.
  excluded_specialty_patterns text[] not null default '{}',
  may_replace_offer boolean not null default false,
  created_at timestamptz not null default now(),
  check (valid_to >= valid_from));
alter table clinic_reception.desk_discount_campaigns enable row level security;
revoke all on clinic_reception.desk_discount_campaigns from public, anon, authenticated;
insert into clinic_reception.desk_discount_campaigns(code, discount_kind, label_ar, workspace, branch_id, valid_from, valid_to, max_percent, presets,
    department_names, excluded_specialty_patterns, may_replace_offer)
  values ('new_year_2027', 'new_year', 'خصم رأس السنة', 'sono', '00000000-0000-4000-8000-000000000002', '2026-12-19', '2027-01-15', 50,
    '{25,30,40,50}', array['الجلدية والتجميل', 'جلديه وتجميل', 'نحت وتنسيق القوام'],
    array[
      -- emergency
      '%طوارئ%', '%طواريء%', '%طوارىء%', '%emergency%',
      -- surgery
      '%جراح%', '%surgery%', '%surgical%',
      -- chemo (NOT «كيميائي»: a chemical peel stays in)
      '%كيماوي%', '%كيماويه%', '%chemo%',
      -- home nursing (+ services.is_home)
      '%تمريض%', '%منزل%', '%nursing%', '%home care%',
      -- medical reports
      '%تقرير%', '%تقارير%', '%report%'],
    true);

-- ------------------------------------------------------------------------------------------------ columns / checks
alter table clinic_reception.appointments add column discount_campaign text, add column discount_label text;
alter table clinic_reception.orders add column discount_label text, add column discount_campaign text;
alter table clinic_reception.appointments drop constraint appointments_discount_kind_check;
alter table clinic_reception.appointments add constraint appointments_discount_kind_check
  check (discount_kind in ('syndicate', 'special', 'vezeeta', 'family', 'staff', 'new_year'));
alter table clinic_reception.appointments drop constraint appointments_discount_complete;
alter table clinic_reception.appointments add constraint appointments_discount_complete check (
  discount_kind is null
  or (discount_kind = 'syndicate' and discount_percent is not null and discount_org_type is not null
      and length(btrim(coalesce(discount_org_name, ''))) >= 2 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and length(coalesce(discount_card_path, '')) > 3)
  or (discount_kind = 'special' and discount_percent is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'vezeeta' and discount_percent = 40
      and (length(btrim(coalesce(discount_proof_text, ''))) >= 20
           or (length(btrim(coalesce(discount_card_no, ''))) >= 2 and discount_card_expiry is not null
               and length(coalesce(discount_card_path, '')) > 3)))
  or (discount_kind = 'family' and discount_percent between 10 and 50)
  or (discount_kind = 'staff' and discount_percent is not null and discount_staff_id is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'new_year' and discount_percent > 0 and discount_percent <= 100 and discount_campaign is not null));

-- ------------------------------------------------------------------------------------------------ eligibility
-- is the workspace on the campaign's branch? (workspaces.branch_id, else the default branch = Sono)
create function clinic_reception.desk_campaign_branch_ok(p_workspace uuid, p_branch uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b uuid;
begin
  select nullif(to_jsonb(w)->>'branch_id', '')::uuid into b from clinic_reception.workspaces w where w.id = p_workspace;
  if not found then return false; end if;
  if b is null and to_regprocedure('public.default_branch_id()') is not null then execute 'select public.default_branch_id()' into b; end if;
  return b is not distinct from p_branch and b is not null;
end $$;
revoke all on function clinic_reception.desk_campaign_branch_ok(uuid, uuid) from public, anon, authenticated;

-- why a service is IN / OUT of a campaign's department rule (no date / branch): null = in, else the reason
create function clinic_reception.desk_campaign_service_out(p_code text, p_service uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; s jsonb; cat text; pat text;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code;
  if not found then return 'no_campaign'; end if;
  select to_jsonb(x) into s from clinic_reception.services x where x.id = p_service;
  if s is null then return 'no_service'; end if;
  if not (btrim(coalesce(s->>'department', '')) = any(c.department_names)) then return 'department'; end if;
  if coalesce((s->>'is_home')::boolean, false) then return 'excluded:is_home'; end if;
  begin
    select ps.category into cat from public.pricing_services ps where ps.id = nullif(s->>'pricing_service_id', '')::uuid;
  exception when others then cat := null; end;
  foreach pat in array c.excluded_specialty_patterns loop
    if coalesce(s->>'name', '') ilike pat or coalesce(s->>'department', '') ilike pat or coalesce(cat, '') ilike pat then
      return 'excluded:' || pat; end if;
  end loop;
  return null;
end $$;
revoke all on function clinic_reception.desk_campaign_service_out(text, uuid) from public, anon, authenticated;

-- the campaign of a kind for a service / workspace / visit day: {ok, code, label, max, may_replace_offer, reason}
create function clinic_reception.desk_campaign_check(p_kind text, p_service uuid, p_workspace uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; why text;
begin
  select * into c from clinic_reception.desk_discount_campaigns
   where discount_kind = p_kind and p_day between valid_from and valid_to order by valid_from desc, code limit 1;
  if not found then return jsonb_build_object('ok', false, 'reason', 'date'); end if;
  if not clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id) then
    return jsonb_build_object('ok', false, 'reason', 'branch', 'code', c.code); end if;
  why := clinic_reception.desk_campaign_service_out(c.code, p_service);
  if why is not null then return jsonb_build_object('ok', false, 'reason', why, 'code', c.code); end if;
  return jsonb_build_object('ok', true, 'code', c.code, 'label', c.label_ar, 'max', c.max_percent, 'may_replace_offer', c.may_replace_offer);
end $$;
revoke all on function clinic_reception.desk_campaign_check(text, uuid, uuid, date) from public, anon, authenticated;

-- the cap of a kind for THIS service / visit day / workspace. 'new_year': the campaign cap, or refused. Any other kind: exactly the
-- 1-argument answer (unchanged: vezeeta 40, family 50, staff 40, else booking_discount_max() = 30).
create function clinic_reception.booking_discount_max_for(p_kind text, p_service uuid, p_day date, p_workspace uuid) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  if p_kind is distinct from 'new_year' then return clinic_reception.booking_discount_max_for(p_kind); end if;
  r := clinic_reception.desk_campaign_check('new_year', p_service, p_workspace, p_day);
  if (r->>'ok')::boolean then return (r->>'max')::numeric; end if;
  if r->>'reason' like 'excluded:%' then
    raise exception 'الخدمة دي (طوارئ / جراحة / كيماوي / تمريض منزلي / تقرير طبي) مش داخلة في خصم رأس السنة'; end if;
  raise exception 'خصم رأس السنة للجلدية والتجميل فقط من 19 ديسمبر حتى 15 يناير';
end $$;
revoke all on function clinic_reception.booking_discount_max_for(text, uuid, date, uuid) from public, anon, authenticated;

-- the BASE (non-offer) price of a reception service on a day: the catalogue price exactly as sync_catalog builds it (base + supplies,
-- × margin) through the price resolver WITHOUT the offer layer (clinic_prices.resolve_before_offer, 20261123160000)
create function clinic_reception.desk_campaign_base_price(p_service uuid, p_day date) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare x record; l jsonb; ss record; price numeric; q numeric; ev jsonb; psid uuid;
begin
  select nullif(to_jsonb(s)->>'pricing_service_id', '')::uuid into psid from clinic_reception.services s where s.id = p_service;
  if psid is null then return null; end if;
  select * into x from public.pricing_services where id = psid;
  if not found then return null; end if;
  price := coalesce(x.base_price, 0);
  for l in select * from jsonb_array_elements(coalesce(to_jsonb(x)->'supplies_used', '[]'::jsonb)) loop
    select * into ss from public.pricing_supplies where id = (l->>'supply_id')::uuid;
    begin q := nullif(l->>'quantity', '')::numeric; exception when others then q := null; end;
    if found and q > 0 and coalesce(ss.units_per_package, 0) > 0 then price := price + q * ss.package_price / ss.units_per_package; end if;
  end loop;
  price := round(price * (1 + coalesce(x.profit_margin_percent, 0) / 100), 2);
  if to_regprocedure('clinic_prices.resolve_before_offer(uuid,numeric,date,uuid)') is not null then
    execute 'select clinic_prices.resolve_before_offer($1, $2, $3, null)' into ev using psid, price, p_day;
    if ev ? 'price' and nullif(ev->>'price', '') is not null then price := (ev->>'price')::numeric; end if;
  end if;
  return case when price > 0 then price end;
end $$;
revoke all on function clinic_reception.desk_campaign_base_price(uuid, date) from public, anon, authenticated;

-- the swap on an OFFER line: re-price the order to the base price, record the replaced offer; never both (no discount yet)
create function clinic_reception.desk_campaign_swap_offer(p_order uuid, p_code text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; base numeric; ev jsonb;
begin
  select * into o from clinic_reception.orders where id = p_order for update;
  if not found or not clinic_reception.order_is_offer(o.id) then return null; end if;
  if coalesce(o.discount, 0) > 0 then raise exception 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
  base := clinic_reception.desk_campaign_base_price(o.service_id, (now() at time zone 'Africa/Cairo')::date);
  if base is null then raise exception 'مفيش سعر أساسي للخدمة دي — خليها بسعر العرض'; end if;
  ev := coalesce(o.snapshot->'pricing_evidence', (select s.pricing_evidence from clinic_reception.services s where s.id = o.service_id), '{}'::jsonb);
  update clinic_reception.orders
     set price = base,
         snapshot = jsonb_set(case when o.snapshot ? 'price' then o.snapshot || jsonb_build_object('price', base) else o.snapshot end, '{pricing_evidence}',
                      jsonb_build_object('source', 'base', 'price', base, 'reason', 'السعر الأساسي بدل العرض — ' || p_code,
                        'campaign', p_code, 'replaced_offer', ev, 'offer_price', o.price))
   where id = o.id;
  return jsonb_build_object('order_id', o.id, 'offer_price', o.price, 'base_price', base, 'replaced_offer', ev);
end $$;
revoke all on function clinic_reception.desk_campaign_swap_offer(uuid, text) from public, anon, authenticated;

create function clinic_reception.new_year_percent_ok(p jsonb, p_cap numeric) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
declare v numeric;
begin
  begin v := nullif(btrim(coalesce(p->>'discount_percent', '')), '')::numeric; exception when others then v := null; end;
  if v is null or v <= 0 then raise exception 'اكتب نسبة الخصم'; end if;
  if v > p_cap then raise exception 'أقصى خصم رأس السنة % ٪', p_cap; end if;
  return v;
end $$;
revoke all on function clinic_reception.new_year_percent_ok(jsonb, numeric) from public, anon, authenticated;

-- payer not cash / package booking / exceptional discount → refused (every path; a trigger, so payer edits are covered too)
create function clinic_reception.new_year_appointment_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.discount_kind is distinct from 'new_year' then
    if new.discount_campaign is not null and tg_op = 'UPDATE' then new.discount_campaign := null; new.discount_label := null; end if;
    return new;
  end if;
  if coalesce(to_jsonb(new)->>'payer_kind', 'cash') <> 'cash' then
    raise exception 'خصم رأس السنة للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  if new.package_id is not null then raise exception 'حجز الباكج بسعره المتعاقد عليه — مينفعش عليه خصم رأس السنة'; end if;
  return new;
end $$;
revoke all on function clinic_reception.new_year_appointment_guard() from public, anon, authenticated;
create trigger new_year_appointment_guard before insert or update on clinic_reception.appointments
  for each row execute function clinic_reception.new_year_appointment_guard();

create function clinic_reception.new_year_exceptional_on(p_order uuid) returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare x boolean := false;
begin
  if to_regclass('clinic_reception.line_reliefs') is not null then
    execute 'select exists (select 1 from clinic_reception.line_reliefs r where r.order_id = $1 and r.status in (''pending'', ''approved''))' into x using p_order;
  end if;
  return coalesce(x, false);
end $$;
revoke all on function clinic_reception.new_year_exceptional_on(uuid) from public, anon, authenticated;

create function clinic_reception.new_year_audit(p_ws uuid, p_actor uuid, p_entity uuid, p_detail jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_actor is null then return; end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_ws, p_actor, 'new_year_discount', p_entity, p_detail);
end $$;
revoke all on function clinic_reception.new_year_audit(uuid, uuid, uuid, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ booking side
-- book / walk-in / reschedule / «خصم على الحجز»
alter function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) rename to set_booking_discount_before_new_year;
revoke all on function clinic_reception.set_booking_discount_before_new_year(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_booking_discount(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; cap numeric; pct numeric; chk jsonb; offer boolean; lbl text; q jsonb;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'new_year' then
    perform clinic_reception.set_booking_discount_before_new_year(p_workspace, p_appointment, p, p_me);
    return;
  end if;
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  if coalesce(nullif(p->>'payer_kind', ''), to_jsonb(ap)->>'payer_kind', 'cash') <> 'cash' then
    raise exception 'خصم رأس السنة للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  if ap.package_id is not null then raise exception 'حجز الباكج بسعره المتعاقد عليه — مينفعش عليه خصم رأس السنة'; end if;
  cap := clinic_reception.booking_discount_max_for('new_year', ap.service_id, (ap.starts_at at time zone 'Africa/Cairo')::date, p_workspace);
  chk := clinic_reception.desk_campaign_check('new_year', ap.service_id, p_workspace, (ap.starts_at at time zone 'Africa/Cairo')::date);
  pct := clinic_reception.new_year_percent_ok(p, cap);
  lbl := (chk->>'label') || ' ' || trim(to_char(pct, 'FM990.##')) || '٪';
  offer := clinic_reception.service_is_offer(ap.service_id);
  if offer and not coalesce((chk->>'may_replace_offer')::boolean, false) then raise exception 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
  q := (p - 'discount_reason' - 'discount_percent') || jsonb_build_object('discount_kind', 'special', 'discount_reason', lbl, 'discount_percent', least(pct, 30)::text);
  if offer then
    -- the offer guard (20261123200000) refuses every desk discount on an offer service; 'new_year' SWAPS instead (at arrival the
    -- line is re-priced to the base price and the % applies to it) — so the path under the guard runs, nothing else differs
    perform clinic_reception.set_booking_discount_before_offer(p_workspace, p_appointment, q, p_me);
  else
    perform clinic_reception.set_booking_discount_before_new_year(p_workspace, p_appointment, q, p_me);
  end if;
  update clinic_reception.appointments set discount_kind = 'new_year', discount_percent = pct, discount_campaign = chk->>'code',
      discount_label = lbl, discount_staff_id = null
   where id = p_appointment;
  perform clinic_reception.new_year_audit(p_workspace, p_me, p_appointment, jsonb_build_object('stage', 'booking', 'percent', pct,
    'campaign', chk->>'code', 'service_id', ap.service_id, 'visit_day', (ap.starts_at at time zone 'Africa/Cairo')::date,
    'price', (select s.price from clinic_reception.services s where s.id = ap.service_id),
    'base_price', case when offer then clinic_reception.desk_campaign_base_price(ap.service_id, (ap.starts_at at time zone 'Africa/Cairo')::date) end,
    'replaced_offer', case when offer then (select s.pricing_evidence from clinic_reception.services s where s.id = ap.service_id) end));
end $$;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ visit side
-- «خصم على الزيارة» (after arrival, before execution / collection)
alter function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) rename to order_discount_before_new_year;
revoke all on function clinic_reception.order_discount_before_new_year(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.order_discount(p_workspace uuid, p_order uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o record; cap numeric; pct numeric; chk jsonb; sw jsonb; res jsonb; od record; lbl text; quoted boolean; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'new_year' then
    return clinic_reception.order_discount_before_new_year(p_workspace, p_order, p, p_me);
  end if;
  select ord.id, ord.service_id, ord.entitlement_id, ord.status, ord.price, ord.discount, v.appointment_id, a.payer_kind_j
    into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
    left join lateral (select to_jsonb(x)->>'payer_kind' payer_kind_j from clinic_reception.appointments x where x.id = v.appointment_id) a on true
   where ord.id = p_order and ord.workspace_id = p_workspace;
  if not found then raise exception 'الخدمة مش موجودة'; end if;
  if o.entitlement_id is not null then raise exception 'خدمة الباكج بسعرها المتعاقد عليه — مينفعش عليها خصم'; end if;
  if coalesce(o.payer_kind_j, 'cash') <> 'cash' then raise exception 'خصم رأس السنة للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  if to_regclass('clinic_reception.order_quotes') is not null then   -- an insurance / contract quote on the line = an entity payer
    execute 'select exists (select 1 from clinic_reception.order_quotes q where q.order_id = $1)' into quoted using o.id;
    if quoted then raise exception 'خصم رأس السنة للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  end if;
  if clinic_reception.new_year_exceptional_on(o.id) then raise exception 'الخدمة دي عليها خصم استثنائي أو تنازل طبيب — مفيش خصم تاني عليها'; end if;
  cap := clinic_reception.booking_discount_max_for('new_year', o.service_id, d, p_workspace);
  chk := clinic_reception.desk_campaign_check('new_year', o.service_id, p_workspace, d);
  pct := clinic_reception.new_year_percent_ok(p, cap);
  lbl := (chk->>'label') || ' ' || trim(to_char(pct, 'FM990.##')) || '٪';
  if clinic_reception.order_is_offer(o.id) then
    if not coalesce((chk->>'may_replace_offer')::boolean, false) then raise exception 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
    sw := clinic_reception.desk_campaign_swap_offer(o.id, chk->>'code');   -- base price instead of the offer (never both)
  end if;
  res := clinic_reception.order_discount_before_new_year(p_workspace, p_order,
    (p - 'discount_reason' - 'discount_percent') || jsonb_build_object('discount_kind', 'special', 'discount_reason', lbl, 'discount_percent', least(pct, 30)::text), p_me);
  if o.appointment_id is not null then
    update clinic_reception.appointments set discount_kind = 'new_year', discount_percent = pct, discount_campaign = chk->>'code', discount_label = lbl,
        discount_staff_id = null
     where id = o.appointment_id;
  end if;
  update clinic_reception.discount_requests set reason = 'خصم الحجز: ' || lbl || ' (بعد الوصول)', percent = pct, status = 'approved',
      reviewed_by = coalesce(reviewed_by, p_me)
   where order_id = p_order and reason like 'خصم الحجز: خصم خاص — ' || lbl || '%';
  update clinic_reception.orders set discount = pct, discount_label = lbl, discount_campaign = chk->>'code' where id = p_order;
  select price, quantity into od from clinic_reception.orders where id = p_order;
  perform clinic_reception.new_year_audit(p_workspace, p_me, p_order, jsonb_build_object('stage', 'visit', 'percent', pct, 'campaign', chk->>'code',
    'service_id', o.service_id, 'price', od.price, 'base_price', sw->'base_price', 'offer_price', sw->'offer_price', 'replaced_offer', sw->'replaced_offer'));
  return res || jsonb_build_object('status', 'approved', 'percent', pct, 'label', lbl, 'net', round(od.price * od.quantity * (1 - pct / 100), 2),
    'base_price', sw->'base_price', 'offer_price', sw->'offer_price');
end $$;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ arrival
-- body of 20261122110000 + the 'new_year' branch (re-check on the arrival day, swap an offer line, the campaign cap, the label)
create or replace function clinic_reception.booking_discount_apply() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; why text; ok boolean; pct numeric; used int; cap numeric; chk jsonb; sw jsonb;
begin
  if new.entitlement_id is not null then return new; end if;
  select a.* into ap from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = new.visit_id;
  if not found or ap.discount_kind is null or ap.service_id is distinct from new.service_id then return new; end if;
  if (select count(*) from clinic_reception.orders o where o.visit_id = new.visit_id and o.service_id = new.service_id) > 1 then return new; end if;
  if ap.discount_kind in ('syndicate', 'vezeeta') and ap.discount_card_expiry < (now() at time zone 'Africa/Cairo')::date then
    raise exception 'كارت الخصم (%) منتهي — شيل الخصم من الحجز أو حدّثه قبل تسجيل الحضور',
      case when ap.discount_kind = 'vezeeta' then 'فيزيتا شامل' else ap.discount_org_name end;
  end if;
  pct := ap.discount_percent;
  if ap.discount_kind = 'family' then
    used := clinic_reception.family_visits(ap.patient_id, ap.id);
    pct := clinic_reception.family_percent(used);
    update clinic_reception.appointments set discount_percent = pct where id = ap.id;
  end if;
  if ap.discount_kind = 'new_year' then
    -- the VISIT day decides (owner 2026-12-19): re-checked on the arrival day; outside the window → refused like an expired card
    chk := clinic_reception.desk_campaign_check('new_year', new.service_id, new.workspace_id, (now() at time zone 'Africa/Cairo')::date);
    if not coalesce((chk->>'ok')::boolean, false) then
      raise exception 'خصم رأس السنة انتهى أو مش متاح للخدمة دي (للجلدية والتجميل فقط من 19 ديسمبر حتى 15 يناير) — شيل الخصم من الحجز قبل تسجيل الحضور'; end if;
    cap := (chk->>'max')::numeric;
    if clinic_reception.order_is_offer(new.id) then
      if not coalesce((chk->>'may_replace_offer')::boolean, false) then return new; end if;
      sw := clinic_reception.desk_campaign_swap_offer(new.id, chk->>'code');
    end if;
    why := 'خصم الحجز: ' || coalesce(ap.discount_label, 'خصم رأس السنة ' || trim(to_char(pct, 'FM990.##')) || '٪');
    ok := pct <= cap;
    insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status)
      values (new.workspace_id, new.id, pct, why, coalesce(ap.discount_by, ap.created_by), case when ok then 'approved' else 'pending' end);
    if ok then update clinic_reception.orders set discount = pct, discount_label = ap.discount_label, discount_campaign = ap.discount_campaign where id = new.id; end if;
    perform clinic_reception.new_year_audit(new.workspace_id, coalesce(ap.discount_by, ap.created_by), new.id, jsonb_build_object('stage', 'arrival',
      'percent', pct, 'campaign', ap.discount_campaign, 'service_id', new.service_id, 'price', (select o.price from clinic_reception.orders o where o.id = new.id),
      'base_price', sw->'base_price', 'offer_price', sw->'offer_price', 'replaced_offer', sw->'replaced_offer'));
    return new;
  end if;
  why := 'خصم الحجز: ' || case ap.discount_kind
           when 'syndicate' then case ap.discount_org_type when 'syndicate' then 'نقابة' when 'club' then 'نادي' else 'جهة' end
                || ' — ' || ap.discount_org_name || ' — كارنيه ' || ap.discount_card_no
           when 'vezeeta' then 'فيزيتا شامل — كارت ' || ap.discount_card_no
           when 'family' then 'كارت العيلة — زيارة العيلة رقم ' || (used + 1)
           else 'خصم خاص — ' || ap.discount_reason end;
  ok := pct <= clinic_reception.booking_discount_max_for(ap.discount_kind);
  insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status)
    values (new.workspace_id, new.id, pct, why, coalesce(ap.discount_by, ap.created_by), case when ok then 'approved' else 'pending' end);
  if ok then update clinic_reception.orders set discount = pct where id = new.id; end if;
  return new;
end $$;
revoke all on function clinic_reception.booking_discount_apply() from public, anon, authenticated;

-- «نفس خصم الزيارة» / a service added later: a 'new_year' visit discount is never copied (each line chosen by reception)
create function clinic_reception.new_year_copy_skip() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare k text;
begin
  if new.reason not like '%(نفس خصم الزيارة)' and new.reason not like 'نفس خصم الزيارة: %' then return new; end if;
  select a.discount_kind into k from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id where o.id = new.order_id;
  if k = 'new_year' then return null; end if;
  return new;
end $$;
revoke all on function clinic_reception.new_year_copy_skip() from public, anon, authenticated;
create trigger new_year_copy_skip before insert on clinic_reception.discount_requests
  for each row execute function clinic_reception.new_year_copy_skip();
-- … and the line's discount stays as it was unless it carries its OWN approved «خصم رأس السنة» request
create function clinic_reception.new_year_order_discount() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare k text;
begin
  if coalesce(new.discount, 0) <= 0 or new.discount is not distinct from old.discount then return new; end if;
  select a.discount_kind into k from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = new.visit_id;
  if k is distinct from 'new_year' then return new; end if;
  if exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = new.id and dr.status = 'approved'
               and dr.reason like 'خصم الحجز: %' and dr.reason not like '%(نفس خصم الزيارة)') then return new; end if;
  new.discount := old.discount;
  return new;
end $$;
revoke all on function clinic_reception.new_year_order_discount() from public, anon, authenticated;
create trigger new_year_order_discount before update of discount on clinic_reception.orders
  for each row execute function clinic_reception.new_year_order_discount();

-- the «one discount per visit» refusal names the new kind (body of 20261126170000 + 'new_year')
create or replace function clinic_reception.booking_discount_exclusive() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare oid uuid := new.order_id; ap record;
begin
  select a.discount_kind, a.discount_org_name into ap
    from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
   where o.id = oid;
  if not found or ap.discount_kind is null then return new; end if;
  if tg_table_name = 'discount_requests' and new.reason like 'خصم الحجز: %' then return new; end if;
  raise exception 'الحجز ده عليه خصم % — مينفعش خصم تاني ولا سعر تعاقد عليه',
    case ap.discount_kind when 'syndicate' then 'نقابة / نادي (' || ap.discount_org_name || ')' when 'vezeeta' then 'فيزيتا شامل'
      when 'family' then 'كارت العيلة' when 'staff' then 'العاملين بالمركز' when 'new_year' then 'رأس السنة' else 'خاص' end;
end $$;
revoke all on function clinic_reception.booking_discount_exclusive() from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ reads
-- the chip: the campaigns open for this workspace in [p_from … p_to] (or today), the services they cover, offer base prices
create function clinic_reception.desk_campaigns_for(p_workspace uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return coalesce((select jsonb_agg(jsonb_build_object('code', c.code, 'kind', c.discount_kind, 'label', c.label_ar, 'workspace', c.workspace,
      'valid_from', c.valid_from, 'valid_to', c.valid_to, 'max', c.max_percent, 'presets', to_jsonb(c.presets), 'may_replace_offer', c.may_replace_offer,
      'departments', to_jsonb(c.department_names),
      'service_ids', coalesce((select jsonb_agg(s.id) from clinic_reception.services s where s.workspace_id = p_workspace and s.active
                                 and clinic_reception.desk_campaign_service_out(c.code, s.id) is null), '[]'::jsonb),
      'offer_base', coalesce((select jsonb_object_agg(s.id, clinic_reception.desk_campaign_base_price(s.id, p_day)) from clinic_reception.services s
                                where s.workspace_id = p_workspace and s.active and c.may_replace_offer and clinic_reception.service_is_offer(s.id)
                                  and clinic_reception.desk_campaign_service_out(c.code, s.id) is null), '{}'::jsonb)) order by c.valid_from)
    from clinic_reception.desk_discount_campaigns c
   where p_day <= c.valid_to and p_day + 60 >= c.valid_from and clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id)), '[]'::jsonb);
end $$;
revoke all on function clinic_reception.desk_campaigns_for(uuid, date) from public, anon, authenticated;

do $$
declare g text[];
begin
  g := array(select x from unnest(array['authenticated', 'service_role']) x
              where case when exists (select 1 from pg_roles where rolname = x) then has_function_privilege(x, 'public.clinic_reception_snapshot(uuid,date,date)', 'execute') else false end);
  alter function public.clinic_reception_snapshot(uuid, date, date) rename to snapshot_before_new_year;
  alter function public.snapshot_before_new_year(uuid, date, date) set schema clinic_reception;
  revoke all on function clinic_reception.snapshot_before_new_year(uuid, date, date) from public, anon, authenticated;
  create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
  returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $f$
  declare r jsonb := clinic_reception.snapshot_before_new_year(p_workspace, p_from, p_to);
  begin
    if r is null or jsonb_typeof(r) <> 'object' then return r; end if;
    return r || jsonb_build_object('campaigns', clinic_reception.desk_campaigns_for(p_workspace, (now() at time zone 'Africa/Cairo')::date));
  end $f$;
  revoke all on function public.clinic_reception_snapshot(uuid, date, date) from public, anon, authenticated;
  if cardinality(g) > 0 then execute format('grant execute on function public.clinic_reception_snapshot(uuid, date, date) to %s', array_to_string(g, ', ')); end if;
end $$;

-- the paper: «منه: خصم رأس السنة 40٪ — المبلغ» per line of the visit (amount hidden like every money field when money_scope = none)
do $$
declare g text[];
begin
  g := array(select x from unnest(array['authenticated', 'service_role']) x
              where case when exists (select 1 from pg_roles where rolname = x) then has_function_privilege(x, 'public.clinic_reception_invoice_print(uuid,uuid)', 'execute') else false end);
  alter function public.clinic_reception_invoice_print(uuid, uuid) rename to invoice_print_before_new_year;
  alter function public.invoice_print_before_new_year(uuid, uuid) set schema clinic_reception;
  revoke all on function clinic_reception.invoice_print_before_new_year(uuid, uuid) from public, anon, authenticated;
  create function public.clinic_reception_invoice_print(p_workspace uuid, p_visit uuid) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $f$
  declare r jsonb := clinic_reception.invoice_print_before_new_year(p_workspace, p_visit); hide boolean := false; s text;
  begin
    if r is null or jsonb_typeof(r) <> 'object' then return r; end if;
    if to_regprocedure('public.money_scope()') is not null then execute 'select public.money_scope()' into s; hide := s = 'none'; end if;
    return r || jsonb_build_object('campaign_lines', coalesce((select jsonb_agg(jsonb_build_object('label', o.discount_label, 'service', o.snapshot->>'name',
        'amount', case when hide then null else round(o.price * o.quantity * o.discount / 100, 2) end) order by o.created_at)
      from clinic_reception.orders o where o.visit_id = p_visit and o.workspace_id = p_workspace and o.status <> 'cancelled'
       and o.discount_campaign is not null and o.discount > 0), '[]'::jsonb));
  end $f$;
  revoke all on function public.clinic_reception_invoice_print(uuid, uuid) from public, anon, authenticated;
  if cardinality(g) > 0 then execute format('grant execute on function public.clinic_reception_invoice_print(uuid, uuid) to %s', array_to_string(g, ', ')); end if;
end $$;

-- the usage report: super admin / general manager / financial manager (the people who read the discount reports today)
create function public.clinic_reception_report_campaign_discounts(p_code text default 'new_year_2027') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype;
begin
  if public.my_admin_id() is null or not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')) then
    raise exception 'التقرير ده للسوبر أدمن والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code;
  if not found then raise exception 'العرض مش موجود'; end if;
  return (with l as (
      select o.id, o.price * o.quantity gross, round(o.price * o.quantity * o.discount / 100, 2) amount, o.discount pct,
             coalesce(nullif(btrim(o.snapshot->>'department'), ''), s.department) department,
             (o.snapshot->'pricing_evidence'->>'source') = 'base' and (o.snapshot->'pricing_evidence') ? 'replaced_offer' replaced,
             (select dr.created_by from clinic_reception.discount_requests dr where dr.order_id = o.id and dr.status = 'approved'
               order by dr.id desc limit 1) cashier
        from clinic_reception.orders o left join clinic_reception.services s on s.id = o.service_id
       where o.discount_campaign = p_code and o.status <> 'cancelled' and o.discount > 0)
    select jsonb_build_object('code', c.code, 'label', c.label_ar, 'workspace', c.workspace, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
      'max', c.max_percent, 'count', (select count(*) from l), 'total_discount', coalesce((select sum(amount) from l), 0),
      'avg_percent', coalesce((select round(avg(pct), 1) from l), 0), 'replaced_offer', (select count(*) from l where replaced),
      'by_department', coalesce((select jsonb_agg(x order by x.amount desc) from (select department, replaced, count(*) n, sum(amount) amount
                                   from l group by department, replaced) x), '[]'::jsonb),
      'by_cashier', coalesce((select jsonb_agg(x order by x.n desc) from (select coalesce(ad.name, '—') cashier, count(*) n, round(avg(l.pct), 1) avg_percent,
                                  count(*) filter (where l.pct >= c.max_percent) at_max from l left join public.admins ad on ad.id = l.cashier
                                 group by ad.name) x), '[]'::jsonb)));
end $$;
revoke all on function public.clinic_reception_report_campaign_discounts(text) from public, anon;
grant execute on function public.clinic_reception_report_campaign_discounts(text) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

create function pg_temp.ny_book(svc uuid, at timestamptz) returns uuid language plpgsql as $f$
declare a uuid; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.ny_v('ws'), pg_temp.ny_v('pt'), pg_temp.ny_v('prov'), svc, at, at + interval '15 minutes', 'booked', pg_temp.ny_v('ra')) returning id into a;
  return a; end $f$;
-- «arrival» of a throwaway booking: an open visit + its «ordered» line (the AFTER INSERT trigger booking_discount_apply runs as at arrival)
create function pg_temp.ny_arrive(ap uuid) returns uuid language plpgsql as $f$
declare v uuid; o uuid; s record; begin
  update clinic_reception.appointments set status = 'arrived' where id = ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
    values (pg_temp.ny_v('ws'), ap, pg_temp.ny_v('pt'), 'open', pg_temp.ny_v('ra'), now()) returning id into v;
  select x.* into s from clinic_reception.services x join clinic_reception.appointments a on a.service_id = x.id where a.id = ap;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    values (pg_temp.ny_v('ws'), v, s.id, pg_temp.ny_v('prov'), s.price,
            jsonb_build_object('code', s.code, 'name', s.name || ' (تجربة)', 'department', s.department, 'bom', '[]'::jsonb, 'pricing_evidence', s.pricing_evidence),
            'ordered', pg_temp.ny_v('ra')) returning id into o;
  return o; end $f$;

-- the derm / cosmetics list FIRST, IN / OUT + reason (its own block; printed right away and again at the end)
do $list$
begin
  insert into ny_list
  select s.department, s.code, s.name, s.price, clinic_reception.service_is_offer(s.id),
         case when clinic_reception.desk_campaign_service_out('new_year_2027', s.id) is null then 'IN' else 'OUT' end,
         coalesce(clinic_reception.desk_campaign_service_out('new_year_2027', s.id), '—')
    from clinic_reception.services s
   where s.workspace_id = pg_temp.ny_v('ws') and s.active and btrim(s.department) in ('الجلدية والتجميل', 'جلديه وتجميل', 'نحت وتنسيق القوام');
  insert into ny_res(chk, ok, detail) values ('01 the derm / cosmetics services listed with IN / OUT (see the service table)', (select count(*) > 0 from ny_list),
    (select count(*) filter (where verdict = 'IN') || ' IN · ' || count(*) filter (where verdict = 'OUT') || ' OUT' from ny_list));
exception when others then insert into ny_res(chk, ok, detail) values ('01 the derm / cosmetics list', false, left(sqlstate || ' ' || sqlerrm, 200));
end $list$;
select 'services' tbl, department, code, service, price, offer, verdict, reason from ny_list order by verdict, department, service;

-- every check in its own block: a failure is reported as «NN … | f | message» and the next check still runs
do $post$
declare ws uuid := pg_temp.ny_v('ws'); ru uuid := pg_temp.ny_v('ru'); su uuid := pg_temp.ny_v('su'); ra uuid := pg_temp.ny_v('ra');
  derm uuid; derm_price numeric; ent uuid; offer uuid; offer_price numeric; offer_base numeric; pk uuid;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid; a7 uuid; a8 uuid; o1 uuid; o5 uuid; o6 uuid; o7 uuid; o8 uuid; oe uuid;
  r jsonb; err text; x numeric; snap jsonb; c jsonb; d text; t0 timestamptz := date_trunc('minute', now()) + interval '3 hours';
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if ws is null or ru is null then insert into ny_res(chk, ok, detail) values ('02 fixture missing', false, 'no live workspace / reception member'); return; end if;
  begin
    select s.id, s.price into derm, derm_price from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 100
       and clinic_reception.desk_campaign_service_out('new_year_2027', s.id) is null and not clinic_reception.service_is_offer(s.id) order by s.price desc limit 1;
    select s.id into ent from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0
       and clinic_reception.desk_campaign_service_out('new_year_2027', s.id) = 'department' and not clinic_reception.service_is_offer(s.id) order by s.price desc limit 1;
    select s.id, s.price into offer, offer_price from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0
       and clinic_reception.desk_campaign_service_out('new_year_2027', s.id) is null and clinic_reception.service_is_offer(s.id) order by s.name limit 1;
    if offer is not null then offer_base := clinic_reception.desk_campaign_base_price(offer, today); end if;
    insert into ny_res(chk, ok, detail) values ('02 borrowed services: a derm IN service, a non-derm service' || case when offer is null then ' (no derm offer service live today)' else ', a derm OFFER service' end,
      derm is not null and ent is not null, 'derm price ' || coalesce(derm_price::text, '-') || coalesce(' · offer ' || offer_price || ' → base ' || coalesce(offer_base::text, 'none'), ''));
  exception when others then insert into ny_res(chk, ok, detail) values ('02 borrowed services', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- caps
  begin
    insert into ny_res(chk, ok, detail) values ('03 cap 50 on derm today (Sono)', clinic_reception.booking_discount_max_for('new_year', derm, today, ws) = 50, 'max_for');
  exception when others then insert into ny_res(chk, ok, detail) values ('03 cap 50 on derm today (Sono)', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin x := clinic_reception.booking_discount_max_for('new_year', ent, today, ws); err := 'accepted ' || x;
  exception when others then err := sqlerrm; end;
  insert into ny_res(chk, ok, detail) values ('04 non-derm refused', err like '%للجلدية والتجميل فقط%', err);
  begin x := clinic_reception.booking_discount_max_for('new_year', derm, date '2027-01-16', ws); err := 'accepted ' || x;
  exception when others then err := sqlerrm; end;
  insert into ny_res(chk, ok, detail) values ('05 visit day 2027-01-16 refused', err like '%للجلدية والتجميل فقط%', err);
  begin
    insert into ny_res(chk, ok, detail) values ('06 other kinds unchanged (1-arg = 4-arg): syndicate 30 · special 30 · vezeeta 40 · family 50 · staff 40 · max 30',
      clinic_reception.booking_discount_max() = 30
      and (select bool_and(clinic_reception.booking_discount_max_for(kk) = vv and clinic_reception.booking_discount_max_for(kk, derm, today, ws) = vv)
             from (values ('syndicate', 30), ('special', 30), ('vezeeta', 40), ('family', 50), ('staff', 40)) z(kk, vv)), 'caps');
  exception when others then insert into ny_res(chk, ok, detail) values ('06 other kinds unchanged', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- the chip data on the reception snapshot
  begin
    perform pg_temp.ny_as(ru);
    perform set_config('role', 'authenticated', true);
    begin snap := public.clinic_reception_snapshot(ws, today, today); err := null;
    exception when others then err := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    c := (select e from jsonb_array_elements(coalesce(snap->'campaigns', '[]'::jsonb)) e where e->>'code' = 'new_year_2027');
    insert into ny_res(chk, ok, detail) values ('07 reception snapshot: campaigns has new_year_2027 (cap 50), the derm service in, the non-derm service out',
      err is null and c is not null and (c->>'max')::numeric = 50 and (c->'service_ids') ? derm::text and not (c->'service_ids') ? ent::text,
      coalesce(err, jsonb_array_length(coalesce(c->'service_ids', '[]'::jsonb)) || ' services'));
  exception when others then perform set_config('role', 'postgres', true); insert into ny_res(chk, ok, detail) values ('07 reception snapshot', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- booking discount as reception
  begin
    a1 := pg_temp.ny_book(derm, t0);
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a1, 'discount_kind', 'new_year', 'discount_percent', '51'));
    insert into ny_res(chk, ok, detail) values ('08 reception: 51% refused', r->>'error' like '%أقصى خصم رأس السنة 50%', coalesce(r->>'error', 'accepted?!'));
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a1, 'discount_kind', 'new_year', 'discount_percent', '40'));
    insert into ny_res(chk, ok, detail) values ('09 reception: 40% on derm saved alone (no approval), labelled',
      r->>'error' is null and (select discount_kind = 'new_year' and discount_percent = 40 and discount_label = 'خصم رأس السنة 40٪' from clinic_reception.appointments where id = a1), coalesce(r->>'error', 'saved'));
  exception when others then insert into ny_res(chk, ok, detail) values ('08-09 booking discount on derm', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    a2 := pg_temp.ny_book(ent, t0 + interval '20 minutes');
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a2, 'discount_kind', 'new_year', 'discount_percent', '20'));
    insert into ny_res(chk, ok, detail) values ('10 non-derm booking: new_year refused', r->>'error' like '%للجلدية والتجميل فقط%', coalesce(r->>'error', 'accepted?!'));
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a2, 'discount_kind', 'special', 'discount_percent', '31', 'discount_reason', 'تجربة — يتلغي'));
    insert into ny_res(chk, ok, detail) values ('11 non-derm: «خاص» 31% still refused (30 cap unchanged)', r->>'error' like '%30%', coalesce(r->>'error', 'accepted?!'));
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a2, 'discount_kind', 'special', 'discount_percent', '30', 'discount_reason', 'تجربة — يتلغي'));
    insert into ny_res(chk, ok, detail) values ('12 non-derm: «خاص» 30% still saved', r->>'error' is null and (select discount_kind = 'special' and discount_campaign is null from clinic_reception.appointments where id = a2), coalesce(r->>'error', 'saved'));
  exception when others then insert into ny_res(chk, ok, detail) values ('10-12 non-derm booking', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    a3 := pg_temp.ny_book(derm, timestamptz '2027-01-16 10:00:00+02');
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a3, 'discount_kind', 'new_year', 'discount_percent', '30'));
    insert into ny_res(chk, ok, detail) values ('13 booking for a visit on 2027-01-16: refused', r->>'error' like '%للجلدية والتجميل فقط%', coalesce(r->>'error', 'accepted?!'));
  exception when others then insert into ny_res(chk, ok, detail) values ('13 booking for 2027-01-16', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    a4 := pg_temp.ny_book(derm, t0 + interval '40 minutes');
    update clinic_reception.appointments set payer_kind = 'contract' where id = a4;
    r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a4, 'discount_kind', 'new_year', 'discount_percent', '30'));
    insert into ny_res(chk, ok, detail) values ('14 insurance / contract payer: refused', r->>'error' like '%للكاش بس%', coalesce(r->>'error', 'accepted?!'));
  exception when others then insert into ny_res(chk, ok, detail) values ('14 insurance / contract payer', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    begin update clinic_reception.appointments set payer_kind = 'union' where id = a1; err := 'accepted';
    exception when others then err := sqlerrm; end;
    insert into ny_res(chk, ok, detail) values ('15 union payer on a new_year booking: refused', err like '%للكاش بس%', err);
  exception when others then insert into ny_res(chk, ok, detail) values ('15 union payer', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    select id into pk from clinic_reception.packages where workspace_id = ws order by purchased_at desc limit 1;
    if pk is null then insert into ny_res(chk, ok, detail) values ('16 package booking: refused', true, 'no package row live — covered by the PGlite test');
    else
      begin update clinic_reception.appointments set package_id = pk where id = a1; err := 'accepted';
      exception when others then err := sqlerrm; end;
      insert into ny_res(chk, ok, detail) values ('16 package booking: refused', err like '%الباكج%', err);
    end if;
  exception when others then insert into ny_res(chk, ok, detail) values ('16 package booking', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- arrival auto-apply (the visit day = today, inside the window)
  begin
    o1 := pg_temp.ny_arrive(a1);
    insert into ny_res(chk, ok, detail) values ('17 arrival: 40% approved on the line, label + campaign, request labelled',
      (select o.discount = 40 and o.discount_label = 'خصم رأس السنة 40٪' and o.discount_campaign = 'new_year_2027' from clinic_reception.orders o where o.id = o1)
      and exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = o1 and dr.status = 'approved' and dr.reason = 'خصم الحجز: خصم رأس السنة 40٪'),
      (select 'discount ' || discount from clinic_reception.orders where id = o1));
  exception when others then insert into ny_res(chk, ok, detail) values ('17 arrival auto-apply', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- doctor fee: unchanged mechanics — execution computes it on the net (price × qty − orders.discount)
  begin
    select pg_get_functiondef(p.oid) into d from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'clinic_reception' and p.proname = 'service_operation' limit 1;
    insert into ny_res(chk, ok, detail) values ('18 doctor fee on the net: service_operation net = gross − orders.discount, fee from net',
      d ~ 'discount:=round\(gross\*o\.discount/100,2\);net:=gross-discount;' and d ~ 'fee:=round\(greatest\(0,net', 'md5 ' || left(md5(coalesce(d, '')), 8));
    if o1 is not null and to_regprocedure('clinic_reception.line_relief_share(uuid,numeric)') is not null then
      insert into ny_res(chk, ok, detail) values ('18b doctor share on the line at 40% vs 0% (info)', true,
        coalesce((clinic_reception.line_relief_share(o1, 40)->>'share') || ' vs ' || (clinic_reception.line_relief_share(o1, 0)->>'share'), '-'));
    end if;
  exception when others then insert into ny_res(chk, ok, detail) values ('18 doctor fee on the net', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- a service added later to that visit is not discounted («نفس خصم الزيارة» does not copy new_year)
  begin
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      select ws, o.visit_id, ent, pg_temp.ny_v('prov'), s.price, jsonb_build_object('code', s.code, 'name', s.name || ' (تجربة)', 'department', s.department, 'bom', '[]'::jsonb), 'ordered', ra
        from clinic_reception.orders o, clinic_reception.services s where o.id = o1 and s.id = ent returning id into oe;
    r := pg_temp.ny_cmd(ws, 'visit_same_discount', jsonb_build_object('visit_id', (select visit_id from clinic_reception.orders where id = o1)));
    insert into ny_res(chk, ok, detail) values ('19 not copied to a later service, nor by «نفس خصم الزيارة»', (select discount = 0 from clinic_reception.orders where id = oe), coalesce(r->>'error', r::text));
  exception when others then insert into ny_res(chk, ok, detail) values ('19 not copied', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- exceptional discount pending on a line → new_year refused there
  begin
    a5 := pg_temp.ny_book(derm, t0 + interval '60 minutes'); o5 := pg_temp.ny_arrive(a5);
    perform pg_temp.ny_as(ru); perform set_config('role', 'authenticated', true);
    begin r := public.clinic_reception_line_relief(ws, 'discount_request', jsonb_build_object('order_id', o5, 'percent', 45, 'reason', 'تجربة خصم استثنائي — يتلغي'), gen_random_uuid());
    exception when others then r := jsonb_build_object('error', left(sqlerrm, 160)); end;
    perform set_config('role', 'postgres', true);
    r := pg_temp.ny_cmd(ws, 'order_discount', jsonb_build_object('order_id', o5, 'discount_kind', 'new_year', 'discount_percent', '30'));
    insert into ny_res(chk, ok, detail) values ('20 pending «خصم استثنائي» on the line: new_year refused', r->>'error' like '%خصم استثنائي%', coalesce(r->>'error', 'accepted?!'));
  exception when others then perform set_config('role', 'postgres', true); insert into ny_res(chk, ok, detail) values ('20 exceptional discount', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- «خصم على الزيارة» after arrival
  begin
    a6 := pg_temp.ny_book(derm, t0 + interval '80 minutes'); o6 := pg_temp.ny_arrive(a6);
    r := pg_temp.ny_cmd(ws, 'order_discount', jsonb_build_object('order_id', o6, 'discount_kind', 'new_year', 'discount_percent', '45'));
    insert into ny_res(chk, ok, detail) values ('21 «خصم على الزيارة» 45% by reception: approved, net = price × 55%',
      r->>'status' = 'approved' and (r->>'net')::numeric = round(derm_price * 0.55, 2) and (select discount = 45 from clinic_reception.orders where id = o6), coalesce(r->>'error', r->>'status'));
  exception when others then insert into ny_res(chk, ok, detail) values ('21 «خصم على الزيارة»', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- Candela-like offer line: offer price alone, or base + % (never both)
  begin
    if offer is null or offer_base is null then
      insert into ny_res(chk, ok, detail) values ('22 offer line swap', true, case when offer is null then 'no derm offer service live today — covered by the PGlite test' else 'no base price — the swap is refused there, offer kept' end);
    else
      a7 := pg_temp.ny_book(offer, t0 + interval '100 minutes');
      r := pg_temp.ny_cmd(ws, 'booking_discount', jsonb_build_object('id', a7, 'discount_kind', 'new_year', 'discount_percent', '40'));
      o7 := pg_temp.ny_arrive(a7);
      insert into ny_res(chk, ok, detail) values ('22 offer line + new_year 40%: re-priced to the base, 40% on it, replaced offer recorded (never both)',
        r->>'error' is null and (select o.price = offer_base and o.discount = 40 and o.snapshot->'pricing_evidence'->>'source' = 'base' and o.snapshot->'pricing_evidence' ? 'replaced_offer' from clinic_reception.orders o where o.id = o7),
        coalesce(r->>'error', (select 'price ' || price || ' discount ' || discount from clinic_reception.orders where id = o7)));
      a8 := pg_temp.ny_book(offer, t0 + interval '120 minutes'); o8 := pg_temp.ny_arrive(a8);
      insert into ny_res(chk, ok, detail) values ('23 offer line without a choice: the offer price, no discount', (select price = offer_price and discount = 0 from clinic_reception.orders where id = o8), 'ok');
      r := pg_temp.ny_cmd(ws, 'order_discount', jsonb_build_object('order_id', o8, 'discount_kind', 'special', 'discount_percent', '10', 'discount_reason', 'تجربة — يتلغي'));
      insert into ny_res(chk, ok, detail) values ('24 offer line: «خاص» still refused', r->>'error' like '%عرض%', coalesce(r->>'error', 'accepted?!'));
    end if;
  exception when others then insert into ny_res(chk, ok, detail) values ('22-24 offer line', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- audit + report
  begin
    insert into ny_res(chk, ok, detail) values ('25 audit: who / when / percent per save', (select count(*) >= 3 from clinic_reception.audit where action = 'new_year_discount'
       and entity_id in (a1, o1, o6, coalesce(a7, a1), coalesce(o7, o1)) and actor_id is not null and (detail->>'percent')::numeric > 0), 'audit');
  exception when others then insert into ny_res(chk, ok, detail) values ('25 audit', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    perform pg_temp.ny_as(su); perform set_config('role', 'authenticated', true);
    begin r := public.clinic_reception_report_campaign_discounts('new_year_2027'); exception when others then r := jsonb_build_object('error', left(sqlerrm, 160)); end;
    perform set_config('role', 'postgres', true);
    insert into ny_res(chk, ok, detail) values ('26 super admin: usage report counts the fixture lines', (r->>'count')::int >= 2, coalesce(r->>'error', (r->>'count') || ' lines · ' || (r->>'total_discount')));
    perform pg_temp.ny_as(ru); perform set_config('role', 'authenticated', true);
    begin r := public.clinic_reception_report_campaign_discounts('new_year_2027'); err := 'read?!'; exception when others then err := sqlerrm; end;
    perform set_config('role', 'postgres', true);
    insert into ny_res(chk, ok, detail) values ('27 reception cannot read the report', err like '%للسوبر أدمن%', err);
  exception when others then perform set_config('role', 'postgres', true); insert into ny_res(chk, ok, detail) values ('26-27 report', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- nothing outside the fixture changed
  begin
    insert into ny_res(chk, ok, detail) values ('28 existing discounts outside the fixture unchanged',
      (select count(*) from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where o.discount > 0 and v.patient_id <> pg_temp.ny_v('pt')) = (select v from ny_num where k = 'orders_disc_n')
      and (select coalesce(sum(o.discount), 0) from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where o.discount > 0 and v.patient_id <> pg_temp.ny_v('pt')) = (select v from ny_num where k = 'orders_disc_sum')
      and (select count(*) from clinic_reception.appointments where discount_kind is not null and patient_id <> pg_temp.ny_v('pt')) = (select v from ny_num where k = 'ap_disc_n')
      and not exists (select 1 from clinic_reception.appointments where discount_kind = 'new_year' and patient_id <> pg_temp.ny_v('pt')), 'counts / sums');
  exception when others then insert into ny_res(chk, ok, detail) values ('28 existing discounts unchanged', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
exception when others then perform set_config('role', 'postgres', true); insert into ny_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into ny_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 28, count(*) || ' rows' from ny_res;
select n, chk, ok, detail from ny_res order by n;
select 'services' tbl, department, code, service, price, offer, verdict, reason from ny_list order by verdict, department, service;
rollback;
