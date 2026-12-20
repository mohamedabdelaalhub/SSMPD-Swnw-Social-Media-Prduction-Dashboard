-- Live dry-run of 20261220140000_candela_package_offer («وايت فرايداي — كانديلا» as a package-price offer) — ONE transaction ending in ROLLBACK:
-- nothing is kept. If «العروض» (20261220130000) is not live yet, its exact body is applied first INSIDE this transaction (block «desk offers
-- body», skipped when already applied). THROWAWAY actors (auth.users + admins with @invalid.test e-mails): a reception member («view»,
-- «book») of the live Sono workspace and a super admin; ONE throwaway patient; throwaway package sales on it (no payment, no invoice, no
-- ledger line). Real templates / pricing packages are only read.
-- Checks: 00a before · 00 fixture · 01 the offer row, period 2026-12-20 → 2027-01-15, 12 areas, the 3 above-list areas left out, list prices
-- untouched · 02 the picker · 03 a sale with the offer: contract price / allocations at the offer price, recorded + audited · 04 without it:
-- the list price · 05 refusals (installments ≠ offer price, orthodontic terms, an area not in the offer, unknown code) · 06 «العروض» list ·
-- 07 stop: reception refused, super admin yes, then a sale is refused · 08 grants · 09 nothing outside the fixture changed · 14 the rollback
-- block (verbatim) restores service_operation, «العروض» list / manage (bodies + grants) and the triggers exactly.
-- Output: one table + «999 all checks». No names / phones printed. Reads no scheduler table.
begin;
set local statement_timeout = '120s';
create temp table cp_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table cp_ctx(k text primary key, v text) on commit drop;
create function pg_temp.cp_v(k text) returns text language sql as $f$ select v from cp_ctx where cp_ctx.k = $1 $f$;
create function pg_temp.cp_u(k text) returns uuid language sql as $f$ select nullif(v, '')::uuid from cp_ctx where cp_ctx.k = $1 $f$;
create function pg_temp.cp_as(who text) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.cp_v(who || '_u'), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pg_temp.cp_v(who || '_u'), true);
  perform set_config('test.admin', pg_temp.cp_v(who || '_a'), true); end $f$;
create function pg_temp.cp_q(who text, q text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform pg_temp.cp_as(who);
  perform set_config('role', 'authenticated', true);
  execute q into r;
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
create function pg_temp.cp_sell(p jsonb) returns jsonb language plpgsql as $f$
begin return pg_temp.cp_q('r', format('select public.clinic_reception_command(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.cp_v('ws'), 'package_sell', p::text)); end $f$;
create function pg_temp.cp_tpl(area text) returns uuid language sql as $f$
  select t.id from clinic_reception.package_templates t join public.pricing_packages p on p.id = t.pricing_package_id
   where t.workspace_id = pg_temp.cp_u('ws') and t.active and p.active and p.name ~ 'كانديلا' and p.name ~ '3 جلسات'
     and btrim(regexp_replace(p.name, '^.*3 جلسات\s*[—-]\s*', '')) = area order by t.version desc limit 1 $f$;
create function pg_temp.cp_pkg(id uuid) returns jsonb language plpgsql as $f$ begin return (
  select jsonb_build_object('cp', k.contract_price, 'alloc', (select sum(allocated_value) from clinic_reception.entitlements e where e.package_id = k.id),
    'sold', (select offer_price from clinic_reception.desk_offer_package_sales s where s.package_id = k.id),
    'audit', (select count(*) from clinic_reception.audit a where a.action = 'desk_offer' and a.entity_id = k.id))
  from clinic_reception.packages k where k.id = $1); end $f$;
do $pre$
declare ws uuid; ru uuid := gen_random_uuid(); su uuid := gen_random_uuid(); ra uuid; sa uuid; v_pt uuid; g jsonb;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by (to_jsonb(w)->>'branch_id') is not distinct from public.default_branch_id()::text desc, w.id limit 1;
  insert into cp_res(chk, ok, detail) values ('00a before: not applied, the Candela 3-session templates are active on the live workspace',
    to_regclass('clinic_reception.package_offer_saved') is null
    and (select count(*) from clinic_reception.package_templates t join public.pricing_packages p on p.id = t.pricing_package_id
          where t.workspace_id = ws and t.active and p.active and p.name ~ 'كانديلا' and p.name ~ '3 جلسات') >= 15, 'precheck');
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (ru, 'authenticated', 'authenticated', 'cp-dryrun-r-' || left(ru::text, 8) || '@invalid.test', now(), now()),
    (su, 'authenticated', 'authenticated', 'cp-dryrun-s-' || left(su::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (ru, 'cp-dryrun-r-' || left(ru::text, 8) || '@invalid.test', 'تجربة عرض كانديلا — استقبال (rollback)', 'reception', true),
    (su, 'cp-dryrun-s-' || left(su::text, 8) || '@invalid.test', 'تجربة عرض كانديلا — سوبر أدمن (rollback)', 'super_admin', true);
  select id into ra from public.admins where user_id = ru;
  select id into sa from public.admins where user_id = su;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, ra, array['view', 'book']);
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, 'ZZ-DRY-CP-' || left(gen_random_uuid()::text, 6), 'مريضة تجربة عرض كانديلا — تتلغي', '', ra) returning id into v_pt;
  insert into cp_ctx values ('ws', ws), ('r_u', ru), ('s_u', su), ('r_a', ra), ('s_a', sa), ('pt', v_pt),
    ('pp_md5', (select md5(string_agg(to_jsonb(p)::text, '|' order by p.id)) from public.pricing_packages p)),
    ('pkg_n', (select count(*) from clinic_reception.packages));
  perform pg_temp.cp_as('r');
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $s$ begin return; end $s$';
        insert into cp_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, 'stubbed in this txn (the throwaway reception member has no open shift)');
      end if;
    exception when others then insert into cp_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, left(sqlerrm, 120)); end;
  end if;
  -- the catalogue sync package_sell runs first, done here so the template ids read below stay the active ones
  if to_regprocedure('clinic_reception.sync_catalog(uuid)') is not null then perform clinic_reception.sync_catalog(ws); end if;
  insert into cp_ctx values ('tp_md5', (select md5(string_agg(t.id::text || ':' || t.price, '|' order by t.id)) from clinic_reception.package_templates t where t.active));
  insert into cp_res(chk, ok, detail) values ('00 fixture: live Sono workspace, throwaway reception (view, book) + super admin, 1 throwaway patient',
    ws is not null and ra is not null and sa is not null and v_pt is not null, 'actors ' || left(ra::text, 8) || ' / ' || left(sa::text, 8));
end $pre$;
-- «العروض» (20261220130000) if not live yet: its exact body, in this transaction
do $cp_pre$ begin
  if to_regclass('clinic_reception.offer_saved_defs') is null then
    execute $cp_desk$
-- >>> desk offers body >>>

do $$ begin
  if to_regclass('clinic_reception.desk_discount_campaigns') is null then raise exception 'خصم رأس السنة (20261219500000) لازم يتطبق الأول'; end if;
  if to_regclass('clinic_reception.offer_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.set_booking_discount_before_new_year(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.order_discount_before_new_year(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.set_booking_discount_before_offer(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.desk_campaign_swap_offer(uuid,text)') is null
     or to_regprocedure('clinic_reception.desk_campaign_branch_ok(uuid,uuid)') is null
     or to_regprocedure('clinic_reception.desk_campaign_base_price(uuid,date)') is null
     or to_regprocedure('clinic_reception.new_year_exceptional_on(uuid)') is null
     or to_regprocedure('clinic_reception.order_is_offer(uuid)') is null
     or to_regprocedure('clinic_reception.service_is_offer(uuid)') is null
     or to_regprocedure('clinic_reception.new_year_appointment_guard()') is null
     or to_regprocedure('clinic_reception.new_year_copy_skip()') is null
     or to_regprocedure('clinic_reception.new_year_order_discount()') is null
     or to_regprocedure('clinic_reception.booking_discount_exclusive()') is null
     or to_regprocedure('clinic_reception.booking_discount_apply()') is null then
    raise exception 'المتطلبات ناقصة: خصم رأس السنة / العروض'; end if;
  -- the bodies this file re-creates must be the New-Year ones (anchors), otherwise nothing is applied
  if position($a$if ap.discount_kind = 'new_year' then$a$ in pg_get_functiondef('clinic_reception.booking_discount_apply()'::regprocedure)) = 0
     or position($a$when 'new_year' then 'رأس السنة'$a$ in pg_get_functiondef('clinic_reception.booking_discount_exclusive()'::regprocedure)) = 0
     or position($a$if new.discount_kind is distinct from 'new_year' then$a$ in pg_get_functiondef('clinic_reception.new_year_appointment_guard()'::regprocedure)) = 0
     or position($a$if k = 'new_year' then return null; end if;$a$ in pg_get_functiondef('clinic_reception.new_year_copy_skip()'::regprocedure)) = 0
     or position($a$if k is distinct from 'new_year' then return new; end if;$a$ in pg_get_functiondef('clinic_reception.new_year_order_discount()'::regprocedure)) = 0 then
    raise exception 'دوال خصم رأس السنة اتغيّرت عن النسخة المتوقعة — راجع الفرق قبل التطبيق'; end if;
  if (select count(*) from clinic_reception.desk_discount_campaigns where code = 'new_year_2027' and discount_kind = 'new_year') <> 1 then
    raise exception 'عرض رأس السنة new_year_2027 مش موجود بالشكل المتوقع'; end if;
  if (select count(*) from clinic_prices.lists where id = 'a1502b18-c42d-4659-a75f-62c68f041b3e' and list_kind = 'offer' and status = 'active') <> 1 then
    raise exception 'قائمة عرض رأس السنة a1502b18 مش موجودة أو مش شغالة'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ saved bodies (exact rollback)
create table clinic_reception.offer_saved_defs(name text primary key, def text not null);
alter table clinic_reception.offer_saved_defs enable row level security;
revoke all on clinic_reception.offer_saved_defs from public, anon, authenticated;
insert into clinic_reception.offer_saved_defs(name, def)
  select p, pg_get_functiondef(p::regprocedure) from unnest(array['clinic_reception.booking_discount_apply()', 'clinic_reception.booking_discount_exclusive()',
    'clinic_reception.new_year_appointment_guard()', 'clinic_reception.new_year_copy_skip()', 'clinic_reception.new_year_order_discount()']) p;

-- ------------------------------------------------------------------------------------------------ the offer columns
alter table clinic_reception.desk_discount_campaigns
  add column offer_percent numeric(5,2) constraint desk_offer_percent_chk check (offer_percent is null or (offer_percent > 0 and offer_percent <= 100)),
  add column dept_percents jsonb not null default '{}'::jsonb,
  add column scope_service_codes text[] not null default '{}',
  add column scope_providers uuid[] not null default '{}',
  add column excluded_service_codes text[] not null default '{}',
  add column segment text not null default 'all' constraint desk_offer_segment_chk check (segment in ('all', 'min_visits', 'visited_department')),
  add column segment_min_visits integer constraint desk_offer_min_visits_chk check (segment_min_visits is null or segment_min_visits between 1 and 1000),
  add column segment_department text,
  add column description text not null default '',
  add column source text not null default 'manual',
  add column created_by uuid references public.admins(id),
  add column ended_at timestamptz,
  add column ended_by uuid references public.admins(id);
alter table clinic_reception.desk_discount_campaigns drop constraint desk_discount_campaigns_discount_kind_check;
alter table clinic_reception.desk_discount_campaigns add constraint desk_discount_campaigns_discount_kind_check check (discount_kind in ('new_year', 'offer'));
alter table clinic_reception.desk_discount_campaigns add constraint desk_offer_complete check (discount_kind <> 'offer' or (
  offer_percent is not null
  and cardinality(department_names) + cardinality(scope_service_codes) + cardinality(scope_providers) > 0
  and jsonb_typeof(dept_percents) = 'object'
  and (segment <> 'min_visits' or segment_min_visits is not null)
  and (segment <> 'visited_department' or length(btrim(coalesce(segment_department, ''))) >= 2)
  and length(btrim(label_ar)) between 3 and 80 and length(description) <= 500));

alter table clinic_reception.appointments drop constraint appointments_discount_kind_check;
alter table clinic_reception.appointments add constraint appointments_discount_kind_check
  check (discount_kind in ('syndicate', 'special', 'vezeeta', 'family', 'staff', 'new_year', 'offer'));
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
  or (discount_kind = 'new_year' and discount_percent > 0 and discount_percent <= 100 and discount_campaign is not null)
  or (discount_kind = 'offer' and discount_percent > 0 and discount_percent <= 100 and discount_campaign is not null));

-- ------------------------------------------------------------------------------------------------ eligibility
-- why a service / provider is IN / OUT of an offer's scope: null = in, else the reason
create function clinic_reception.desk_offer_service_out(p_code text, p_service uuid, p_provider uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; s jsonb; cat text; pat text;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code and discount_kind = 'offer';
  if not found then return 'no_offer'; end if;
  select to_jsonb(x) into s from clinic_reception.services x where x.id = p_service;
  if s is null then return 'no_service'; end if;
  if not (btrim(coalesce(s->>'department', '')) = any(c.department_names)
          or coalesce(s->>'code', '') = any(c.scope_service_codes)
          or (p_provider is not null and p_provider = any(c.scope_providers))) then return 'scope'; end if;
  if coalesce(s->>'code', '') = any(c.excluded_service_codes) then return 'excluded:service'; end if;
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
revoke all on function clinic_reception.desk_offer_service_out(text, uuid, uuid) from public, anon, authenticated;

-- the percent of an offer on a service: the department's own percent, else the offer percent
create function clinic_reception.desk_offer_percent(p_code text, p_service uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select (c.dept_percents->>btrim(s.department))::numeric from clinic_reception.services s where s.id = p_service
                    and c.dept_percents ? btrim(s.department)), c.offer_percent)
    from clinic_reception.desk_discount_campaigns c where c.code = p_code and c.discount_kind = 'offer'
$$;
revoke all on function clinic_reception.desk_offer_percent(text, uuid) from public, anon, authenticated;

-- the patient's visits before the visit day (Cairo), and the departments seen before it
create function clinic_reception.desk_offer_visits(p_patient uuid, p_day date) returns integer
language sql stable security definer set search_path = pg_catalog, public as $$
  select count(*)::int from clinic_reception.visits v where v.patient_id = p_patient and (v.opened_at at time zone 'Africa/Cairo')::date < p_day
$$;
revoke all on function clinic_reception.desk_offer_visits(uuid, date) from public, anon, authenticated;

create function clinic_reception.desk_offer_patient_out(p_code text, p_patient uuid, p_day date) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; n int;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code and discount_kind = 'offer';
  if not found then return 'no_offer'; end if;
  if c.segment = 'all' then return null; end if;
  if p_patient is null then return 'segment'; end if;
  if c.segment = 'min_visits' then
    n := clinic_reception.desk_offer_visits(p_patient, p_day);
    return case when n >= c.segment_min_visits then null else 'segment:visits' end;
  end if;
  if exists (select 1 from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
               left join clinic_reception.services s on s.id = o.service_id
              where v.patient_id = p_patient and o.status <> 'cancelled' and (v.opened_at at time zone 'Africa/Cairo')::date < p_day
                and btrim(coalesce(nullif(o.snapshot->>'department', ''), s.department, '')) = btrim(c.segment_department)) then return null; end if;
  return 'segment:department';
end $$;
revoke all on function clinic_reception.desk_offer_patient_out(text, uuid, date) from public, anon, authenticated;

-- one offer for a line: {ok, code, label, percent, may_replace_offer, reason}
create function clinic_reception.desk_offer_check(p_code text, p_service uuid, p_provider uuid, p_patient uuid, p_workspace uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; why text;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code and discount_kind = 'offer';
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_offer'); end if;
  if c.ended_at is not null then return jsonb_build_object('ok', false, 'reason', 'ended', 'code', c.code); end if;
  if p_day is null or p_day < c.valid_from or p_day > c.valid_to then return jsonb_build_object('ok', false, 'reason', 'date', 'code', c.code); end if;
  if not clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id) then return jsonb_build_object('ok', false, 'reason', 'branch', 'code', c.code); end if;
  why := clinic_reception.desk_offer_service_out(c.code, p_service, p_provider);
  if why is not null then return jsonb_build_object('ok', false, 'reason', why, 'code', c.code); end if;
  why := clinic_reception.desk_offer_patient_out(c.code, p_patient, p_day);
  if why is not null then return jsonb_build_object('ok', false, 'reason', why, 'code', c.code); end if;
  return jsonb_build_object('ok', true, 'code', c.code, 'label', c.label_ar, 'percent', clinic_reception.desk_offer_percent(c.code, p_service),
    'may_replace_offer', c.may_replace_offer);
end $$;
revoke all on function clinic_reception.desk_offer_check(text, uuid, uuid, uuid, uuid, date) from public, anon, authenticated;

-- the refusal text of a failed check
create function clinic_reception.desk_offer_refusal(p jsonb) returns text language sql immutable set search_path = pg_catalog as $$
  select case
    when p->>'reason' = 'no_offer' then 'العرض ده مش موجود'
    when p->>'reason' = 'ended' then 'العرض ده اتقفل'
    when p->>'reason' = 'date' then 'العرض ده مش شغال في يوم الزيارة'
    when p->>'reason' = 'branch' then 'العرض ده مش للفرع ده'
    when p->>'reason' like 'excluded:%' then 'الخدمة دي مستثناة من العرض'
    when p->>'reason' = 'scope' then 'العرض ده مش على الخدمة دي'
    when p->>'reason' like 'segment%' then 'المريض مش من المرضى اللي عليهم العرض'
    else 'العرض مش متاح' end
$$;
revoke all on function clinic_reception.desk_offer_refusal(jsonb) from public, anon, authenticated;

create function clinic_reception.desk_offer_label(p_label text, p_pct numeric) returns text language sql immutable set search_path = pg_catalog as $$
  select p_label || ' ' || trim(to_char(p_pct, 'FM990.##')) || '٪'
$$;
revoke all on function clinic_reception.desk_offer_label(text, numeric) from public, anon, authenticated;

create function clinic_reception.desk_offer_audit(p_ws uuid, p_actor uuid, p_entity uuid, p_detail jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_actor is null then return; end if;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_ws, p_actor, 'desk_offer', p_entity, p_detail);
end $$;
revoke all on function clinic_reception.desk_offer_audit(uuid, uuid, uuid, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ booking side
alter function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) rename to set_booking_discount_before_offers;
revoke all on function clinic_reception.set_booking_discount_before_offers(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_booking_discount(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; pct numeric; chk jsonb; offer boolean; lbl text; q jsonb; d date; v_code text;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'offer' then
    perform clinic_reception.set_booking_discount_before_offers(p_workspace, p_appointment, p, p_me);
    return;
  end if;
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  if coalesce(nullif(p->>'payer_kind', ''), to_jsonb(ap)->>'payer_kind', 'cash') <> 'cash' then
    raise exception 'العروض للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  if ap.package_id is not null then raise exception 'حجز الباكج بسعره المتعاقد عليه — مينفعش عليه عرض'; end if;
  v_code := nullif(btrim(coalesce(p->>'discount_campaign', '')), '');
  if v_code is null then raise exception 'اختار العرض'; end if;
  d := (ap.starts_at at time zone 'Africa/Cairo')::date;
  chk := clinic_reception.desk_offer_check(v_code, ap.service_id, ap.provider_id, ap.patient_id, p_workspace, d);
  if not coalesce((chk->>'ok')::boolean, false) then raise exception '%', clinic_reception.desk_offer_refusal(chk); end if;
  pct := (chk->>'percent')::numeric;   -- the offer's percent, never the client's
  lbl := clinic_reception.desk_offer_label(chk->>'label', pct);
  offer := clinic_reception.service_is_offer(ap.service_id);
  if offer and not coalesce((chk->>'may_replace_offer')::boolean, false) then raise exception 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
  q := (p - 'discount_reason' - 'discount_percent' - 'discount_campaign') || jsonb_build_object('discount_kind', 'special', 'discount_reason', lbl, 'discount_percent', least(pct, 30)::text);
  if offer then
    perform clinic_reception.set_booking_discount_before_offer(p_workspace, p_appointment, q, p_me);
  else
    perform clinic_reception.set_booking_discount_before_new_year(p_workspace, p_appointment, q, p_me);
  end if;
  update clinic_reception.appointments set discount_kind = 'offer', discount_percent = pct, discount_campaign = chk->>'code',
      discount_label = lbl, discount_staff_id = null
   where id = p_appointment;
  perform clinic_reception.desk_offer_audit(p_workspace, p_me, p_appointment, jsonb_build_object('stage', 'booking', 'percent', pct,
    'campaign', chk->>'code', 'service_id', ap.service_id, 'visit_day', d,
    'price', (select s.price from clinic_reception.services s where s.id = ap.service_id),
    'base_price', case when offer then clinic_reception.desk_campaign_base_price(ap.service_id, d) end));
end $$;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ visit side
alter function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) rename to order_discount_before_offers;
revoke all on function clinic_reception.order_discount_before_offers(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.order_discount(p_workspace uuid, p_order uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o record; pct numeric; chk jsonb; sw jsonb; res jsonb; od record; lbl text; quoted boolean; v_code text; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'offer' then
    return clinic_reception.order_discount_before_offers(p_workspace, p_order, p, p_me);
  end if;
  select ord.id, ord.service_id, ord.provider_id, ord.entitlement_id, ord.status, ord.price, ord.discount, v.appointment_id, v.patient_id, a.payer_kind_j
    into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
    left join lateral (select to_jsonb(x)->>'payer_kind' payer_kind_j from clinic_reception.appointments x where x.id = v.appointment_id) a on true
   where ord.id = p_order and ord.workspace_id = p_workspace;
  if not found then raise exception 'الخدمة مش موجودة'; end if;
  if o.entitlement_id is not null then raise exception 'خدمة الباكج بسعرها المتعاقد عليه — مينفعش عليها خصم'; end if;
  if coalesce(o.payer_kind_j, 'cash') <> 'cash' then raise exception 'العروض للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  if to_regclass('clinic_reception.order_quotes') is not null then
    execute 'select exists (select 1 from clinic_reception.order_quotes q where q.order_id = $1)' into quoted using o.id;
    if quoted then raise exception 'العروض للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  end if;
  if clinic_reception.new_year_exceptional_on(o.id) then raise exception 'الخدمة دي عليها خصم استثنائي أو تنازل طبيب — مفيش خصم تاني عليها'; end if;
  v_code := nullif(btrim(coalesce(p->>'discount_campaign', '')), '');
  if v_code is null then raise exception 'اختار العرض'; end if;
  chk := clinic_reception.desk_offer_check(v_code, o.service_id, o.provider_id, o.patient_id, p_workspace, d);
  if not coalesce((chk->>'ok')::boolean, false) then raise exception '%', clinic_reception.desk_offer_refusal(chk); end if;
  pct := (chk->>'percent')::numeric;
  lbl := clinic_reception.desk_offer_label(chk->>'label', pct);
  if clinic_reception.order_is_offer(o.id) then
    if not coalesce((chk->>'may_replace_offer')::boolean, false) then raise exception 'السعر ده عرض — مفيش خصم تاني عليه'; end if;
    sw := clinic_reception.desk_campaign_swap_offer(o.id, chk->>'code');
  end if;
  res := clinic_reception.order_discount_before_new_year(p_workspace, p_order,
    (p - 'discount_reason' - 'discount_percent' - 'discount_campaign') || jsonb_build_object('discount_kind', 'special', 'discount_reason', lbl, 'discount_percent', least(pct, 30)::text), p_me);
  if o.appointment_id is not null then
    update clinic_reception.appointments set discount_kind = 'offer', discount_percent = pct, discount_campaign = chk->>'code', discount_label = lbl,
        discount_staff_id = null
     where id = o.appointment_id;
  end if;
  update clinic_reception.discount_requests set reason = 'خصم الحجز: ' || lbl || ' (بعد الوصول)', percent = pct, status = 'approved',
      reviewed_by = coalesce(reviewed_by, p_me)
   where order_id = p_order and reason like 'خصم الحجز: خصم خاص — ' || lbl || '%';
  update clinic_reception.orders set discount = pct, discount_label = lbl, discount_campaign = chk->>'code' where id = p_order;
  select price, quantity into od from clinic_reception.orders where id = p_order;
  perform clinic_reception.desk_offer_audit(p_workspace, p_me, p_order, jsonb_build_object('stage', 'visit', 'percent', pct, 'campaign', chk->>'code',
    'service_id', o.service_id, 'price', od.price, 'base_price', sw->'base_price', 'offer_price', sw->'offer_price'));
  return res || jsonb_build_object('status', 'approved', 'percent', pct, 'label', lbl, 'net', round(od.price * od.quantity * (1 - pct / 100), 2),
    'base_price', sw->'base_price', 'offer_price', sw->'offer_price');
end $$;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ arrival (current body + the 'offer' branch)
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
  if ap.discount_kind = 'offer' then
    -- the VISIT day decides: re-checked on the arrival day (date, branch, scope, patients); outside → refused like an expired card
    chk := clinic_reception.desk_offer_check(ap.discount_campaign, new.service_id, new.provider_id, ap.patient_id, new.workspace_id, (now() at time zone 'Africa/Cairo')::date);
    if not coalesce((chk->>'ok')::boolean, false) then
      raise exception '% — شيل العرض من الحجز قبل تسجيل الحضور', clinic_reception.desk_offer_refusal(chk); end if;
    cap := (chk->>'percent')::numeric;
    pct := least(pct, cap);
    if clinic_reception.order_is_offer(new.id) then
      if not coalesce((chk->>'may_replace_offer')::boolean, false) then return new; end if;
      sw := clinic_reception.desk_campaign_swap_offer(new.id, chk->>'code');
    end if;
    why := 'خصم الحجز: ' || coalesce(ap.discount_label, clinic_reception.desk_offer_label(chk->>'label', pct));
    insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, status)
      values (new.workspace_id, new.id, pct, why, coalesce(ap.discount_by, ap.created_by), 'approved');
    update clinic_reception.orders set discount = pct, discount_label = ap.discount_label, discount_campaign = ap.discount_campaign where id = new.id;
    perform clinic_reception.desk_offer_audit(new.workspace_id, coalesce(ap.discount_by, ap.created_by), new.id, jsonb_build_object('stage', 'arrival',
      'percent', pct, 'campaign', ap.discount_campaign, 'service_id', new.service_id, 'price', (select o.price from clinic_reception.orders o where o.id = new.id),
      'base_price', sw->'base_price', 'offer_price', sw->'offer_price'));
    return new;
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

-- the «one discount per visit» refusal names the offer (current body + 'offer')
create or replace function clinic_reception.booking_discount_exclusive() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare oid uuid := new.order_id; ap record;
begin
  select a.discount_kind, a.discount_org_name, a.discount_label into ap
    from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
   where o.id = oid;
  if not found or ap.discount_kind is null then return new; end if;
  if tg_table_name = 'discount_requests' and new.reason like 'خصم الحجز: %' then return new; end if;
  raise exception 'الحجز ده عليه خصم % — مينفعش خصم تاني ولا سعر تعاقد عليه',
    case ap.discount_kind when 'syndicate' then 'نقابة / نادي (' || ap.discount_org_name || ')' when 'vezeeta' then 'فيزيتا شامل'
      when 'family' then 'كارت العيلة' when 'staff' then 'العاملين بالمركز' when 'new_year' then 'رأس السنة'
      when 'offer' then 'عرض (' || coalesce(ap.discount_label, '') || ')' else 'خاص' end;
end $$;
revoke all on function clinic_reception.booking_discount_exclusive() from public, anon, authenticated;

-- the New-Year guards: an offer is checked the same way (cash only, no package) and keeps its campaign
create or replace function clinic_reception.new_year_appointment_guard() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.discount_kind is distinct from 'new_year' and new.discount_kind is distinct from 'offer' then
    if new.discount_campaign is not null and tg_op = 'UPDATE' then new.discount_campaign := null; new.discount_label := null; end if;
    return new;
  end if;
  if coalesce(to_jsonb(new)->>'payer_kind', 'cash') <> 'cash' then
    if new.discount_kind = 'offer' then raise exception 'العروض للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
    raise exception 'خصم رأس السنة للكاش بس — مينفعش مع تأمين / تعاقد / نقابة'; end if;
  if new.package_id is not null then
    if new.discount_kind = 'offer' then raise exception 'حجز الباكج بسعره المتعاقد عليه — مينفعش عليه عرض'; end if;
    raise exception 'حجز الباكج بسعره المتعاقد عليه — مينفعش عليه خصم رأس السنة'; end if;
  return new;
end $$;
revoke all on function clinic_reception.new_year_appointment_guard() from public, anon, authenticated;

create or replace function clinic_reception.new_year_copy_skip() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare k text;
begin
  if new.reason not like '%(نفس خصم الزيارة)' and new.reason not like 'نفس خصم الزيارة: %' then return new; end if;
  select a.discount_kind into k from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id where o.id = new.order_id;
  if k in ('new_year', 'offer') then return null; end if;
  return new;
end $$;
revoke all on function clinic_reception.new_year_copy_skip() from public, anon, authenticated;

create or replace function clinic_reception.new_year_order_discount() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare k text;
begin
  if coalesce(new.discount, 0) <= 0 or new.discount is not distinct from old.discount then return new; end if;
  select a.discount_kind into k from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = new.visit_id;
  if k is distinct from 'new_year' and k is distinct from 'offer' then return new; end if;
  if exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = new.id and dr.status = 'approved'
               and dr.reason like 'خصم الحجز: %' and dr.reason not like '%(نفس خصم الزيارة)') then return new; end if;
  new.discount := old.discount;
  return new;
end $$;
revoke all on function clinic_reception.new_year_order_discount() from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ reads
-- who manages offers (and reads every offer without a workspace)
create function clinic_reception.desk_offer_manager() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager'))
$$;
revoke all on function clinic_reception.desk_offer_manager() from public, anon, authenticated;

-- one offer as the screens show it (no patient data)
create function clinic_reception.desk_offer_json(c clinic_reception.desk_discount_campaigns, p_day date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('code', c.code, 'label', c.label_ar, 'description', c.description, 'percent', c.offer_percent,
    'dept_percents', c.dept_percents, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
    'status', case when c.ended_at is not null or p_day > c.valid_to then 'ended' when p_day < c.valid_from then 'upcoming' else 'active' end,
    'ended_at', c.ended_at, 'departments', to_jsonb(c.department_names),
    'services', coalesce((select jsonb_agg(jsonb_build_object('code', x.code, 'name', x.name) order by x.name)
                            from (select distinct on (s.code) s.code, s.name from clinic_reception.services s where s.code = any(c.scope_service_codes)
                                   order by s.code, s.active desc, s.version desc) x), '[]'::jsonb),
    'service_count', cardinality(c.scope_service_codes),
    'providers', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name) order by p.name) from clinic_reception.providers p
                             where p.id = any(c.scope_providers)), '[]'::jsonb),
    'excluded', coalesce((select jsonb_agg(jsonb_build_object('code', x.code, 'name', x.name) order by x.name)
                            from (select distinct on (s.code) s.code, s.name from clinic_reception.services s where s.code = any(c.excluded_service_codes)
                                   order by s.code, s.active desc, s.version desc) x), '[]'::jsonb),
    'excluded_count', cardinality(c.excluded_service_codes),
    'segment', c.segment, 'segment_min_visits', c.segment_min_visits, 'segment_department', c.segment_department,
    'may_replace_offer', c.may_replace_offer, 'source', c.source,
    'created_by', (select a.name from public.admins a where a.id = c.created_by),
    'uses', (select count(*) from clinic_reception.orders o where o.discount_campaign = c.code and o.status <> 'cancelled' and o.discount > 0))
$$;
revoke all on function clinic_reception.desk_offer_json(clinic_reception.desk_discount_campaigns, date) from public, anon, authenticated;

-- every offer (the «العروض» screen): managers, or reception staff of the workspace
create function public.clinic_reception_offers_list(p_workspace uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d date := (now() at time zone 'Africa/Cairo')::date; mgr boolean := clinic_reception.desk_offer_manager();
begin
  if not mgr then
    if p_workspace is null then raise exception 'العروض لموظفين الاستقبال والإدارة بس' using errcode = '42501'; end if;
    perform clinic_reception.access(p_workspace, 'view');
  end if;
  return jsonb_build_object('today', d, 'can_manage', mgr,
    'offers', coalesce((select jsonb_agg(clinic_reception.desk_offer_json(c, d) order by (c.ended_at is not null or d > c.valid_to), c.valid_from desc, c.code)
                          from clinic_reception.desk_discount_campaigns c
                         where c.discount_kind = 'offer' and (p_workspace is null or clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id))), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_offers_list(uuid) from public, anon;
grant execute on function public.clinic_reception_offers_list(uuid) to authenticated;

-- the offers a line can take (the reception picker): only those that apply to this service / doctor / patient / visit day
create function public.clinic_reception_offers_for(p_workspace uuid, p_service uuid, p_provider uuid default null, p_patient uuid default null, p_day date default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare d date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date); s record; base numeric; offer boolean; r jsonb := '[]'::jsonb; c record; chk jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  select id, price, department, name into s from clinic_reception.services where id = p_service and workspace_id = p_workspace;
  if not found then raise exception 'الخدمة مش موجودة'; end if;
  offer := clinic_reception.service_is_offer(s.id);
  base := case when offer then clinic_reception.desk_campaign_base_price(s.id, d) end;
  for c in select * from clinic_reception.desk_discount_campaigns x where x.discount_kind = 'offer' and x.ended_at is null and d between x.valid_from and x.valid_to
            order by x.valid_from, x.code loop
    chk := clinic_reception.desk_offer_check(c.code, s.id, p_provider, p_patient, p_workspace, d);
    if coalesce((chk->>'ok')::boolean, false) and (not offer or (c.may_replace_offer and base is not null)) then
      r := r || jsonb_build_object('code', c.code, 'label', c.label_ar, 'description', c.description, 'percent', (chk->>'percent')::numeric,
        'valid_from', c.valid_from, 'valid_to', c.valid_to, 'segment', c.segment, 'segment_min_visits', c.segment_min_visits,
        'segment_department', c.segment_department, 'departments', to_jsonb(c.department_names),
        'excluded_count', cardinality(c.excluded_service_codes), 'service_count', cardinality(c.scope_service_codes),
        'price', coalesce(base, s.price), 'net', round(coalesce(base, s.price) * (1 - (chk->>'percent')::numeric / 100), 2), 'replaces_offer_price', offer);
    end if;
  end loop;
  return jsonb_build_object('day', d, 'price', s.price, 'offer_price', offer, 'base_price', base,
    'visits', case when p_patient is not null then clinic_reception.desk_offer_visits(p_patient, d) end, 'offers', r);
end $$;
revoke all on function public.clinic_reception_offers_for(uuid, uuid, uuid, uuid, date) from public, anon;
grant execute on function public.clinic_reception_offers_for(uuid, uuid, uuid, uuid, date) to authenticated;

-- ------------------------------------------------------------------------------------------------ manage (super admin / GM / FM)
create function public.clinic_reception_offers_manage(p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); lbl text; descr text; pct numeric; vf date; vt date; deps text[]; codes text[]; provs uuid[]; excl text[];
  seg text; segn int; segd text; dp jsonb := '{}'::jsonb; k text; v numeric; v_code text; c clinic_reception.desk_discount_campaigns%rowtype;
  d date := (now() at time zone 'Africa/Cairo')::date; br uuid;
begin
  if not clinic_reception.desk_offer_manager() then
    raise exception 'إضافة وإيقاف العروض للسوبر أدمن والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
  if p_action = 'end' then
    select * into c from clinic_reception.desk_discount_campaigns where desk_discount_campaigns.code = p->>'code' and discount_kind = 'offer' for update;
    if not found then raise exception 'العرض مش موجود'; end if;
    if c.ended_at is not null or c.valid_to < d then raise exception 'العرض ده منتهي بالفعل'; end if;
    update clinic_reception.desk_discount_campaigns x set ended_at = now(), ended_by = me where x.code = c.code;
    return clinic_reception.desk_offer_json((select x from clinic_reception.desk_discount_campaigns x where x.code = c.code), d);
  end if;
  if p_action is distinct from 'create' then raise exception 'إجراء غير معروف'; end if;
  lbl := btrim(coalesce(p->>'label', ''));
  if length(lbl) < 3 or length(lbl) > 80 then raise exception 'اكتب اسم العرض (3 حروف لـ 80)'; end if;
  descr := btrim(coalesce(p->>'description', ''));
  if length(descr) > 500 then raise exception 'الوصف أطول من 500 حرف'; end if;
  begin pct := nullif(btrim(coalesce(p->>'percent', '')), '')::numeric; exception when others then pct := null; end;
  if pct is null or pct <= 0 or pct > 100 or pct <> round(pct, 2) then raise exception 'نسبة الخصم من 1 لـ 100'; end if;
  begin vf := (p->>'valid_from')::date; vt := (p->>'valid_to')::date; exception when others then vf := null; end;
  if vf is null or vt is null or vt < vf then raise exception 'راجع الفترة (من / إلى)'; end if;
  if vt < d then raise exception 'الفترة خلصت قبل النهارده'; end if;
  if vt > vf + 366 then raise exception 'الفترة أطول من سنة'; end if;
  deps := array(select distinct btrim(x) from jsonb_array_elements_text(coalesce(p->'departments', '[]'::jsonb)) x where length(btrim(x)) >= 2);
  codes := array(select distinct btrim(x) from jsonb_array_elements_text(coalesce(p->'service_codes', '[]'::jsonb)) x where length(btrim(x)) >= 1);
  excl := array(select distinct btrim(x) from jsonb_array_elements_text(coalesce(p->'excluded_codes', '[]'::jsonb)) x where length(btrim(x)) >= 1);
  begin provs := array(select distinct x::uuid from jsonb_array_elements_text(coalesce(p->'providers', '[]'::jsonb)) x);
  exception when others then raise exception 'راجع الأطباء'; end;
  if cardinality(deps) + cardinality(codes) + cardinality(provs) = 0 then raise exception 'اختار الخدمات اللي عليها العرض (قسم / طبيب / خدمات)'; end if;
  if cardinality(deps) > 60 or cardinality(codes) > 3000 or cardinality(excl) > 3000 or cardinality(provs) > 200 then raise exception 'القايمة كبيرة جداً'; end if;
  if exists (select 1 from unnest(deps) x where not exists (select 1 from clinic_reception.services s where btrim(s.department) = x)) then
    raise exception 'فيه قسم مش موجود في الخدمات'; end if;
  if exists (select 1 from unnest(codes || excl) x where not exists (select 1 from clinic_reception.services s where s.code = x)) then
    raise exception 'فيه خدمة مش موجودة'; end if;
  if exists (select 1 from unnest(provs) x where not exists (select 1 from clinic_reception.providers pr where pr.id = x)) then
    raise exception 'فيه طبيب مش موجود'; end if;
  if jsonb_typeof(coalesce(p->'dept_percents', '{}'::jsonb)) <> 'object' then raise exception 'راجع نسب الأقسام'; end if;
  for k, v in select key, nullif(value #>> '{}', '')::numeric from jsonb_each(coalesce(p->'dept_percents', '{}'::jsonb)) loop
    if v is null or v <= 0 or v > 100 or v <> round(v, 2) then raise exception 'نسبة القسم % من 1 لـ 100', k; end if;
    dp := dp || jsonb_build_object(btrim(k), v);
  end loop;
  seg := coalesce(nullif(p->>'segment', ''), 'all');
  if seg not in ('all', 'min_visits', 'visited_department') then raise exception 'راجع المرضى'; end if;
  if seg = 'min_visits' then
    begin segn := (p->>'segment_min_visits')::int; exception when others then segn := null; end;
    if segn is null or segn < 1 or segn > 1000 then raise exception 'اكتب عدد الزيارات'; end if;
  end if;
  if seg = 'visited_department' then
    segd := btrim(coalesce(p->>'segment_department', ''));
    if not exists (select 1 from clinic_reception.services s where btrim(s.department) = segd) then raise exception 'اختار القسم'; end if;
  end if;
  select x.branch_id into br from clinic_reception.desk_discount_campaigns x where x.code = 'new_year_2027';   -- the Sono branch (same as every offer)
  if br is null then raise exception 'مفيش فرع للعروض'; end if;
  v_code := 'offer_' || to_char(now() at time zone 'Africa/Cairo', 'YYYYMMDD') || '_' || substr(md5(gen_random_uuid()::text), 1, 6);
  insert into clinic_reception.desk_discount_campaigns(code, discount_kind, label_ar, workspace, branch_id, valid_from, valid_to, max_percent, presets,
      department_names, excluded_specialty_patterns, may_replace_offer, offer_percent, dept_percents, scope_service_codes, scope_providers,
      excluded_service_codes, segment, segment_min_visits, segment_department, description, source, created_by)
    values (v_code, 'offer', lbl, 'sono', br, vf, vt, pct, '{}', deps,
      (select x.excluded_specialty_patterns from clinic_reception.desk_discount_campaigns x where x.code = 'new_year_2027'),
      true, pct, dp, codes, provs, excl, seg, segn, segd, descr, 'manual', me);
  return clinic_reception.desk_offer_json((select x from clinic_reception.desk_discount_campaigns x where x.code = v_code), d);
end $$;
revoke all on function public.clinic_reception_offers_manage(text, jsonb) from public, anon;
grant execute on function public.clinic_reception_offers_manage(text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ conversions (owner)
-- (1) the New-Year derm chip → the same offer, fixed 50 % (same departments / exclusions); bookings made with the chip keep their percent
update clinic_reception.desk_discount_campaigns set discount_kind = 'offer', offer_percent = 50, label_ar = 'عرض رأس السنة — الجلدية والتجميل',
    description = 'بمناسبة رأس السنة: خصم 50٪ على الجلدية والتجميل ونحت وتنسيق القوام (ما عدا الطوارئ والجراحة والكيماوي والتمريض المنزلي والتقارير الطبية).',
    source = 'chip:new_year_2027'
 where code = 'new_year_2027';
update clinic_reception.appointments set discount_kind = 'offer' where discount_kind = 'new_year' and discount_campaign = 'new_year_2027';
-- (2) the New-Year price list a1502b18 → an offer: dental 25 %, the other specialties 50 %, the list's services (by reception code) minus
--     the ones the chip already covers (its departments), same exclusions, same window, Sono. The list itself is ended separately.
insert into clinic_reception.desk_discount_campaigns(code, discount_kind, label_ar, workspace, branch_id, valid_from, valid_to, max_percent, presets,
    department_names, excluded_specialty_patterns, may_replace_offer, offer_percent, dept_percents, scope_service_codes, description, source)
  select 'new_year_2027_list', 'offer', 'عرض رأس السنة', 'sono', c.branch_id, l.valid_from, l.valid_to, 50, '{}', '{}', c.excluded_specialty_patterns, true,
    50, jsonb_build_object('الاسنان', 25, 'الأسنان', 25),
    array(select distinct s.code from clinic_prices.items i join clinic_reception.services s on s.pricing_service_id = i.service_id
           where i.list_id = l.id and s.active and not (btrim(s.department) = any(c.department_names)) order by s.code),
    'بمناسبة رأس السنة: خصم 50٪ على الكشوفات والتحاليل والأشعة والعلاج الطبيعي وباقي التخصصات، و25٪ على الأسنان (ما عدا الطوارئ والجراحة والكيماوي والتمريض المنزلي والتقارير الطبية).',
    'price_list:a1502b18-c42d-4659-a75f-62c68f041b3e'
    from clinic_prices.lists l, clinic_reception.desk_discount_campaigns c
   where l.id = 'a1502b18-c42d-4659-a75f-62c68f041b3e' and c.code = 'new_year_2027';
do $$ begin
  if (select cardinality(scope_service_codes) from clinic_reception.desk_discount_campaigns where code = 'new_year_2027_list') is distinct from
     (select count(distinct s.code)::int from clinic_prices.items i join clinic_reception.services s on s.pricing_service_id = i.service_id
       where i.list_id = 'a1502b18-c42d-4659-a75f-62c68f041b3e' and s.active
         and not (btrim(s.department) = any(array(select unnest(x.department_names) from clinic_reception.desk_discount_campaigns x where x.code = 'new_year_2027'))))
     or (select cardinality(scope_service_codes) from clinic_reception.desk_discount_campaigns where code = 'new_year_2027_list') = 0 then
    raise exception 'تحويل قائمة رأس السنة لعرض: عدد الخدمات مش مطابق'; end if;
end $$;

notify pgrst, 'reload schema';
-- <<< desk offers body <<<
$cp_desk$;
    insert into cp_res(chk, ok, detail) values ('00p prerequisite: «العروض» applied in this transaction (not live yet)', true, '');
  else
    insert into cp_res(chk, ok, detail) values ('00p prerequisite: «العروض» already live', true, '');
  end if;
end $cp_pre$;
insert into cp_ctx values
  ('so_md5', md5(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure))),
  ('ol_md5', (select md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p where p.oid = 'public.clinic_reception_offers_list(uuid)'::regprocedure)),
  ('om_md5', (select md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p where p.oid = 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure)),
  ('tg', (select coalesce(string_agg(tgname, ',' order by tgname), '') from pg_trigger where tgrelid = 'clinic_reception.packages'::regclass and not tgisinternal)),
  ('con', (select string_agg(conname || ':' || md5(pg_get_constraintdef(oid)), ',' order by conname) from pg_constraint where conrelid = 'clinic_reception.desk_discount_campaigns'::regclass));

-- >>> body >>>

do $$
declare d text;
begin
  if to_regclass('clinic_reception.offer_saved_defs') is null or to_regprocedure('public.clinic_reception_offers_list(uuid)') is null
     or to_regprocedure('public.clinic_reception_offers_manage(text,jsonb)') is null then
    raise exception 'العروض (20261220130000) لازم تتطبق الأول'; end if;
  if to_regclass('clinic_reception.package_offer_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  if (length(d) - length(replace(d, '  insert into clinic_reception.packages(workspace_id,patient_id,template_id,name,contract_price,visits,expires_on,terms,created_by)', '')))
       / length('  insert into clinic_reception.packages(workspace_id,patient_id,template_id,name,contract_price,visits,expires_on,terms,created_by)') <> 1 then
    raise exception 'مكان بيع الباكج في service_operation اتغير'; end if;
  if position($a$p_payload ? 'offer'$a$ in d) > 0 then raise exception 'service_operation فيها عرض بالفعل'; end if;
end $$;

-- the exact bodies / grants this file replaces (the rollback restores them)
create table clinic_reception.package_offer_saved(name text primary key, def text not null, acl text);
alter table clinic_reception.package_offer_saved enable row level security;
revoke all on clinic_reception.package_offer_saved from public, anon, authenticated;
insert into clinic_reception.package_offer_saved values
  ('service_operation', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure), null),
  ('offers_list', '', (select proacl::text from pg_proc where oid = 'public.clinic_reception_offers_list(uuid)'::regprocedure)),
  ('offers_manage', '', (select proacl::text from pg_proc where oid = 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure));

-- ------------------------------------------------------------------------------------------------ the offer kind + its lines
alter table clinic_reception.desk_discount_campaigns drop constraint desk_discount_campaigns_discount_kind_check;
alter table clinic_reception.desk_discount_campaigns add constraint desk_discount_campaigns_discount_kind_check
  check (discount_kind in ('new_year', 'offer', 'package_price'));
alter table clinic_reception.desk_discount_campaigns add constraint desk_package_offer_complete check (discount_kind <> 'package_price' or (
  offer_percent is null and segment = 'all' and length(btrim(label_ar)) between 3 and 80 and length(description) <= 500));

create table clinic_reception.desk_offer_packages (
  campaign_code text not null references clinic_reception.desk_discount_campaigns(code),
  pricing_package_id uuid not null references public.pricing_packages(id),
  offer_price numeric(14,2) not null check (offer_price > 0),
  list_price numeric(14,2) not null check (list_price > offer_price),   -- the list price checked when the offer was made («بدل»)
  primary key (campaign_code, pricing_package_id));
alter table clinic_reception.desk_offer_packages enable row level security;
revoke all on clinic_reception.desk_offer_packages from public, anon, authenticated;

create table clinic_reception.desk_offer_package_sales (
  package_id uuid primary key references clinic_reception.packages(id),
  campaign_code text not null references clinic_reception.desk_discount_campaigns(code),
  list_price numeric(14,2) not null,
  offer_price numeric(14,2) not null,
  created_at timestamptz not null default now());
alter table clinic_reception.desk_offer_package_sales enable row level security;
revoke all on clinic_reception.desk_offer_package_sales from public, anon, authenticated;

-- one package offer for a template: {ok, code, label, price, offer_price, reason}
create function clinic_reception.desk_package_offer_check(p_code text, p_template uuid, p_workspace uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; t clinic_reception.package_templates%rowtype; op numeric;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code and discount_kind = 'package_price';
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_offer'); end if;
  if c.ended_at is not null then return jsonb_build_object('ok', false, 'reason', 'ended', 'code', c.code); end if;
  if p_day is null or p_day < c.valid_from or p_day > c.valid_to then return jsonb_build_object('ok', false, 'reason', 'date', 'code', c.code); end if;
  if not clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id) then return jsonb_build_object('ok', false, 'reason', 'branch', 'code', c.code); end if;
  select * into t from clinic_reception.package_templates where id = p_template and workspace_id = p_workspace and active;
  if not found then return jsonb_build_object('ok', false, 'reason', 'package', 'code', c.code); end if;
  if to_jsonb(t)->>'custom_patient_id' is not null or coalesce((to_jsonb(t)->>'variable_visits')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', 'package', 'code', c.code); end if;
  select l.offer_price into op from clinic_reception.desk_offer_packages l
   where l.campaign_code = c.code and l.pricing_package_id = (to_jsonb(t)->>'pricing_package_id')::uuid;
  if op is null then return jsonb_build_object('ok', false, 'reason', 'package', 'code', c.code); end if;
  if op >= t.price then return jsonb_build_object('ok', false, 'reason', 'not_lower', 'code', c.code); end if;
  return jsonb_build_object('ok', true, 'code', c.code, 'label', c.label_ar, 'description', c.description, 'price', t.price, 'offer_price', op,
    'valid_from', c.valid_from, 'valid_to', c.valid_to);
end $$;
revoke all on function clinic_reception.desk_package_offer_check(text, uuid, uuid, date) from public, anon, authenticated;

-- the sale price with the offer (called from service_operation, before the packages insert); remembered for the after-insert record
create function clinic_reception.desk_package_offer_price(p_workspace uuid, p_template uuid, p_payload jsonb) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare chk jsonb;
begin
  if p_payload ? 'orthodontic_terms' or p_payload ? 'visit_terms' then
    raise exception 'عرض الباكج على سعره الثابت بس — من غير جدول تقويم ولا زيارات متغيرة'; end if;
  chk := clinic_reception.desk_package_offer_check(p_payload->>'offer', p_template, p_workspace, (now() at time zone 'Africa/Cairo')::date);
  if not coalesce((chk->>'ok')::boolean, false) then
    raise exception '%', case chk->>'reason'
      when 'no_offer' then 'العرض ده مش موجود' when 'ended' then 'العرض ده اتقفل' when 'date' then 'العرض ده مش شغال النهارده'
      when 'branch' then 'العرض ده مش للفرع ده' when 'package' then 'العرض ده مش على الباكج ده'
      when 'not_lower' then 'سعر الباكج النهارده مش أعلى من سعر العرض — بيعه بسعره' else 'العرض مش متاح' end; end if;
  perform set_config('clinic_reception.package_offer',
    jsonb_build_object('code', chk->>'code', 'template', p_template, 'list', (chk->>'price')::numeric, 'price', (chk->>'offer_price')::numeric)::text, true);
  return (chk->>'offer_price')::numeric;
end $$;
revoke all on function clinic_reception.desk_package_offer_price(uuid, uuid, jsonb) from public, anon, authenticated;

create function clinic_reception.desk_package_offer_after_sale() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v text := current_setting('clinic_reception.package_offer', true); j jsonb;
begin
  if coalesce(v, '') = '' then return null; end if;
  j := v::jsonb;
  if j->>'template' is distinct from new.template_id::text then return null; end if;
  perform set_config('clinic_reception.package_offer', '', true);
  if new.contract_price <> (j->>'price')::numeric then raise exception 'سعر الباكج مش زي سعر العرض'; end if;
  insert into clinic_reception.desk_offer_package_sales(package_id, campaign_code, list_price, offer_price)
    values (new.id, j->>'code', (j->>'list')::numeric, (j->>'price')::numeric);
  perform clinic_reception.desk_offer_audit(new.workspace_id, new.created_by, new.id,
    jsonb_build_object('kind', 'package_price', 'code', j->>'code', 'list_price', j->'list', 'offer_price', j->'price'));
  return null;
end $$;
revoke all on function clinic_reception.desk_package_offer_after_sale() from public, anon, authenticated;
create trigger trg_desk_package_offer_after_sale after insert on clinic_reception.packages
  for each row execute function clinic_reception.desk_package_offer_after_sale();

-- service_operation: one anchored block right before the packages insert (after every earlier patch, so it sets the final price)
do $migration$
declare
  original text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  marker constant text := '  insert into clinic_reception.packages(workspace_id,patient_id,template_id,name,contract_price,visits,expires_on,terms,created_by)';
  revised text;
begin
  revised := replace(original, marker, $patch$
  -- desk package offer (20261220140000): the price the patient pays = the offer price
  if nullif(btrim(coalesce(p_payload->>'offer', '')), '') is not null then
   tp.price := clinic_reception.desk_package_offer_price(p_workspace, tp.id, p_payload);
  end if;
$patch$ || marker);
  if position($a$p_payload ? 'offer'$a$ in revised) > 0 or position('clinic_reception.desk_package_offer_price(p_workspace, tp.id, p_payload)' in revised) = 0 then
    raise exception 'Package offer patch did not apply'; end if;
  execute revised;
end $migration$;

-- ------------------------------------------------------------------------------------------------ screens
create function clinic_reception.desk_package_offer_json(c clinic_reception.desk_discount_campaigns, p_day date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('code', c.code, 'kind', 'package_price', 'label', c.label_ar, 'description', c.description, 'percent', null,
    'valid_from', c.valid_from, 'valid_to', c.valid_to,
    'status', case when c.ended_at is not null or p_day > c.valid_to then 'ended' when p_day < c.valid_from then 'upcoming' else 'active' end,
    'ended_at', c.ended_at, 'departments', '[]'::jsonb, 'services', '[]'::jsonb, 'service_count', 0, 'providers', '[]'::jsonb,
    'excluded', '[]'::jsonb, 'excluded_count', 0, 'segment', 'all', 'segment_min_visits', null, 'segment_department', null,
    'may_replace_offer', false, 'source', c.source,
    'packages', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'list_price', l.list_price, 'offer_price', l.offer_price) order by p.name)
                            from clinic_reception.desk_offer_packages l join public.pricing_packages p on p.id = l.pricing_package_id
                           where l.campaign_code = c.code), '[]'::jsonb),
    'package_count', (select count(*) from clinic_reception.desk_offer_packages l where l.campaign_code = c.code),
    'created_by', (select a.name from public.admins a where a.id = c.created_by),
    'uses', (select count(*) from clinic_reception.desk_offer_package_sales s where s.campaign_code = c.code))
$$;
revoke all on function clinic_reception.desk_package_offer_json(clinic_reception.desk_discount_campaigns, date) from public, anon, authenticated;

-- the package offers a template can take today (the «تعاقد باكج» picker)
create function public.clinic_reception_package_offers_for(p_workspace uuid, p_template uuid, p_patient uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d date := (now() at time zone 'Africa/Cairo')::date; t clinic_reception.package_templates%rowtype; r jsonb := '[]'::jsonb; c record; chk jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  select * into t from clinic_reception.package_templates where id = p_template and workspace_id = p_workspace;
  if not found then raise exception 'الباكج مش موجود'; end if;
  for c in select * from clinic_reception.desk_discount_campaigns x where x.discount_kind = 'package_price' and x.ended_at is null
              and d between x.valid_from and x.valid_to order by x.valid_from, x.code loop
    chk := clinic_reception.desk_package_offer_check(c.code, t.id, p_workspace, d);
    if coalesce((chk->>'ok')::boolean, false) then
      r := r || jsonb_build_object('code', c.code, 'label', c.label_ar, 'description', c.description, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
        'price', (chk->>'price')::numeric, 'offer_price', (chk->>'offer_price')::numeric,
        'saving', (chk->>'price')::numeric - (chk->>'offer_price')::numeric);
    end if;
  end loop;
  return jsonb_build_object('day', d, 'price', t.price, 'offers', r);
end $$;
revoke all on function public.clinic_reception_package_offers_for(uuid, uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_package_offers_for(uuid, uuid, uuid) to authenticated;

-- «العروض»: the % offers (as before) + the package offers
alter function public.clinic_reception_offers_list(uuid) set schema clinic_reception;
alter function clinic_reception.clinic_reception_offers_list(uuid) rename to offers_list_before_packages;
revoke all on function clinic_reception.offers_list_before_packages(uuid) from public, anon, authenticated;
create function public.clinic_reception_offers_list(p_workspace uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.offers_list_before_packages(p_workspace); d date := (r->>'today')::date;
begin
  return jsonb_set(r, '{offers}', coalesce((
    select jsonb_agg(x.o order by (x.o->>'status' = 'ended'), (x.o->>'valid_from') desc, x.o->>'code')
      from (select jsonb_array_elements(r->'offers') o
            union all
            select clinic_reception.desk_package_offer_json(c, d) from clinic_reception.desk_discount_campaigns c
             where c.discount_kind = 'package_price' and (p_workspace is null or clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id))) x),
    '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_offers_list(uuid) from public, anon;
grant execute on function public.clinic_reception_offers_list(uuid) to authenticated;

-- «إيقاف العرض» works on a package offer too (adding one stays a migration step: the % form is unchanged)
alter function public.clinic_reception_offers_manage(text, jsonb) set schema clinic_reception;
alter function clinic_reception.clinic_reception_offers_manage(text, jsonb) rename to offers_manage_before_packages;
revoke all on function clinic_reception.offers_manage_before_packages(text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_offers_manage(p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_action = 'end' and exists (select 1 from clinic_reception.desk_discount_campaigns x where x.code = p->>'code' and x.discount_kind = 'package_price') then
    if not clinic_reception.desk_offer_manager() then
      raise exception 'إضافة وإيقاف العروض للسوبر أدمن والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
    select * into c from clinic_reception.desk_discount_campaigns x where x.code = p->>'code' for update;
    if c.ended_at is not null or c.valid_to < d then raise exception 'العرض ده منتهي بالفعل'; end if;
    update clinic_reception.desk_discount_campaigns x set ended_at = now(), ended_by = public.my_admin_id() where x.code = c.code;
    return clinic_reception.desk_package_offer_json((select x from clinic_reception.desk_discount_campaigns x where x.code = c.code), d);
  end if;
  return clinic_reception.offers_manage_before_packages(p_action, p);
end $$;
revoke all on function public.clinic_reception_offers_manage(text, jsonb) from public, anon;
grant execute on function public.clinic_reception_offers_manage(text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ data: Candela White Friday
do $seed$
declare
  v_code constant text := 'candela_white_friday_2026';
  v_from constant date := '2026-12-20';     -- owner 2026-12-20: from today
  v_to constant date := '2027-01-15';       -- … to 2027-01-15 inclusive
  -- [area, White Friday price, today's list price checked live 2026-12-20]
  areas constant jsonb := '[["البطن",1180,1200],["البكيني",480,500],["البكيني ولاين البكيني وتحت الإبط",750,900],["الجسم كامل بالبطن والضهر",6350,6500],
                            ["الجسم كامل بدون البطن والضهر",4850,5000],["المؤخرة",1080,1100],["الموستاج",120,150],["الوجه",380,385],
                            ["اليدين بالكامل",1270,1300],["تحت الإبط",380,385],["نصف الرجلين",1270,1300],["نصف اليدين",980,1000]]';
  x jsonb; n int; pid uuid; br uuid;
begin
  select branch_id into br from clinic_reception.desk_discount_campaigns where code = 'new_year_2027';   -- the Sono branch (as every offer)
  if br is null then raise exception 'مفيش فرع للعروض'; end if;
  insert into clinic_reception.desk_discount_campaigns(code, discount_kind, label_ar, workspace, branch_id, valid_from, valid_to, max_percent, presets,
      department_names, excluded_specialty_patterns, may_replace_offer, description, source)
    values (v_code, 'package_price', 'وايت فرايداي — كانديلا 3 جلسات', 'sono', br, v_from, v_to, 100, '{}', '{}', '{}', false,
      'سعر الوايت فرايداي على باكجات ليزر كانديلا 3 جلسات (12 منطقة) — سعر الباكج الأساسي في قايمة الأسعار زي ما هو، والعرض اختيار وقت التعاقد.',
      'white_friday');
  for x in select * from jsonb_array_elements(areas) loop
    select count(*), min(p.id::text)::uuid into n, pid from public.pricing_packages p
     where p.active and p.name ~ 'كانديلا' and p.name ~ '3 جلسات'
       and btrim(regexp_replace(p.name, '^.*3 جلسات\s*[—-]\s*', '')) = x->>0 and p.booking_fixed_price = (x->>2)::numeric;
    if n <> 1 then raise exception 'باكج المنطقة «%» بسعر % لقيته % مرة', x->>0, x->>2, n; end if;
    insert into clinic_reception.desk_offer_packages(campaign_code, pricing_package_id, offer_price, list_price)
      values (v_code, pid, (x->>1)::numeric, (x->>2)::numeric);
  end loop;
  if (select count(*) from clinic_reception.desk_offer_packages where campaign_code = v_code) <> 12 then raise exception 'عدد مناطق العرض مش 12'; end if;
end $seed$;

-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

do $t$
declare d date := (now() at time zone 'Africa/Cairo')::date; c clinic_reception.desk_discount_campaigns%rowtype; v jsonb; v2 jsonb; v3 jsonb;
  k1 uuid; k2 uuid; t_b uuid; t_bw uuid; t_f uuid; t_o uuid; acc jsonb := '[]'::jsonb;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = 'candela_white_friday_2026';
  acc := acc || jsonb_build_array(jsonb_build_array('01 the offer: package_price, 2026-12-20 → 2027-01-15, Sono branch, 12 areas at the White Friday price, the 3 above-list areas out, list prices untouched',
    c.discount_kind = 'package_price' and c.valid_from = '2026-12-20' and c.valid_to = '2027-01-15' and c.branch_id = '00000000-0000-4000-8000-000000000002'
    and (select count(*) from clinic_reception.desk_offer_packages where campaign_code = c.code) = 12
    and not exists (select 1 from clinic_reception.desk_offer_packages l join public.pricing_packages p on p.id = l.pricing_package_id
                     where l.campaign_code = c.code and btrim(regexp_replace(p.name, '^.*3 جلسات\s*[—-]\s*', '')) in ('البطن والضهر', 'الرجلين بالكامل', 'الوجه والرقبة'))
    and exists (select 1 from clinic_reception.desk_offer_packages l join public.pricing_packages p on p.id = l.pricing_package_id
                 where l.campaign_code = c.code and btrim(regexp_replace(p.name, '^.*3 جلسات\s*[—-]\s*', '')) = 'البطن' and l.offer_price = 1180 and l.list_price = 1200)
    and (select md5(string_agg(to_jsonb(p)::text, '|' order by p.id)) from public.pricing_packages p) = pg_temp.cp_v('pp_md5'), c.code));
  -- run after 2027-01-15 too: the period moved around today inside this transaction only
  if d not between c.valid_from and c.valid_to then
    update clinic_reception.desk_discount_campaigns set valid_from = least(valid_from, d), valid_to = greatest(valid_to, d) where code = c.code; end if;
  t_b := pg_temp.cp_tpl('البطن'); t_bw := pg_temp.cp_tpl('البطن والضهر'); t_f := pg_temp.cp_tpl('الوجه');
  select t.id into t_o from clinic_reception.package_templates t where t.workspace_id = pg_temp.cp_u('ws') and t.active and coalesce((to_jsonb(t)->>'variable_visits')::boolean, false) = false
     and t.pricing_package_id is not null and not exists (select 1 from clinic_reception.desk_offer_packages l where l.pricing_package_id = t.pricing_package_id) order by t.code limit 1;
  -- 02 the picker
  v := pg_temp.cp_q('r', format('select public.clinic_reception_package_offers_for(%L::uuid, %L::uuid, %L::uuid)', pg_temp.cp_v('ws'), t_b, pg_temp.cp_v('pt')));
  v2 := pg_temp.cp_q('r', format('select public.clinic_reception_package_offers_for(%L::uuid, %L::uuid)', pg_temp.cp_v('ws'), t_bw));
  v3 := pg_temp.cp_q('r', format('select public.clinic_reception_package_offers_for(%L::uuid, %L::uuid)', pg_temp.cp_v('ws'), t_o));
  acc := acc || jsonb_build_array(jsonb_build_array('02 picker: «البطن» 1180 instead of 1200; an above-list area and another package: none',
    jsonb_array_length(v->'offers') = 1 and (v#>>'{offers,0,offer_price}')::numeric = 1180 and (v->>'price')::numeric = 1200
    and jsonb_array_length(v2->'offers') = 0 and (t_o is null or jsonb_array_length(v3->'offers') = 0),
    left(coalesce(v->>'error', v::text), 160) || ' | ' || left(coalesce(v2->>'error', ''), 80)));
  -- 03 a sale with the offer
  v := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_b, 'offer', c.code));
  k1 := nullif(v->>'id', '')::uuid; v2 := pg_temp.cp_pkg(k1);
  acc := acc || jsonb_build_array(jsonb_build_array('03 sale with the offer: contract 1180, allocations 1180, recorded + audited',
    k1 is not null and (v2->>'cp')::numeric = 1180 and (v2->>'alloc')::numeric = 1180 and (v2->>'sold')::numeric = 1180 and (v2->>'audit')::int = 1,
    left(coalesce(v->>'error', v2::text, ''), 200)));
  -- 04 without it
  v := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_b));
  k2 := nullif(v->>'id', '')::uuid; v2 := pg_temp.cp_pkg(k2);
  acc := acc || jsonb_build_array(jsonb_build_array('04 sale without the offer: the list price, nothing recorded',
    k2 is not null and (v2->>'cp')::numeric = 1200 and v2->>'sold' is null, left(coalesce(v->>'error', v2::text, ''), 200)));
  -- 05 refusals
  v := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_f, 'offer', c.code,
         'installments', jsonb_build_array(jsonb_build_object('due_on', d + 30, 'amount', 385))));
  v2 := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_f, 'offer', c.code, 'orthodontic_terms', jsonb_build_object('schedule', 'visit')));
  v3 := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_bw, 'offer', c.code));
  -- each refusal on its own row with its own message (live 2026-12-20: one combined row hid which case differed)
  acc := acc || jsonb_build_array(jsonb_build_array('05a refused: installments that add up to the LIST price (the offer price is the total)',
    coalesce(v->>'error', '') like '%إجمالي الأقساط%' and v->>'id' is null, left(coalesce(v->>'error', v::text), 160)));
  -- orthodontic terms: refused (by the offer, or earlier by the package rules for a non-dental package) and nothing sold
  acc := acc || jsonb_build_array(jsonb_build_array('05b refused: orthodontic terms with the offer (any refusal, nothing sold)',
    coalesce(v2->>'error', '') <> '' and v2->>'id' is null, left(coalesce(v2->>'error', v2::text), 160)));
  acc := acc || jsonb_build_array(jsonb_build_array('05c refused: an area not in the offer',
    coalesce(v3->>'error', '') like '%مش على الباكج ده%' and v3->>'id' is null, left(coalesce(v3->>'error', v3::text), 160)));
  v := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_b, 'offer', 'nope'));
  acc := acc || jsonb_build_array(jsonb_build_array('05d refused: an unknown offer code',
    coalesce(v->>'error', '') like '%مش موجود%' and v->>'id' is null, left(coalesce(v->>'error', v::text), 160)));
  -- 06 «العروض»
  v := pg_temp.cp_q('r', format('select public.clinic_reception_offers_list(%L::uuid)', pg_temp.cp_v('ws')));
  acc := acc || jsonb_build_array(jsonb_build_array('06 «العروض» (reception): the package offer with 12 packages and 1 sale, the % offers still there, cannot manage',
    not (v->>'can_manage')::boolean and exists (select 1 from jsonb_array_elements(v->'offers') e where e->>'code' = c.code and e->>'kind' = 'package_price'
      and (e->>'package_count')::int = 12 and (e->>'uses')::int = 1 and e->>'status' = 'active')
    and exists (select 1 from jsonb_array_elements(v->'offers') e where e->>'code' = 'new_year_2027'), left(coalesce(v->>'error', ''), 160)));
  -- 07 stop
  v := pg_temp.cp_q('r', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'end', jsonb_build_object('code', c.code)));
  v2 := pg_temp.cp_q('s', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'end', jsonb_build_object('code', c.code)));
  v3 := pg_temp.cp_sell(jsonb_build_object('patient_id', pg_temp.cp_v('pt'), 'template_id', t_b, 'offer', c.code));
  acc := acc || jsonb_build_array(jsonb_build_array('07 stop: reception refused, super admin stops it, then a sale with it is refused',
    v ? 'error' and v2->>'status' = 'ended' and coalesce(v3->>'error', '') like '%اتقفل%',
    left(coalesce(v->>'error', ''), 80) || ' | ' || left(coalesce(v2->>'error', v2->>'status', ''), 80) || ' | ' || left(coalesce(v3->>'error', ''), 80)));
  -- 08 grants
  acc := acc || jsonb_build_array(jsonb_build_array('08 grants: the 3 RPCs for authenticated, every helper private',
    has_function_privilege('authenticated', 'public.clinic_reception_package_offers_for(uuid,uuid,uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.clinic_reception_offers_list(uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.clinic_reception_offers_manage(text,jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_reception_package_offers_for(uuid,uuid,uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.desk_package_offer_price(uuid,uuid,jsonb)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.desk_package_offer_check(text,uuid,uuid,date)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.offers_list_before_packages(uuid)', 'execute')
    and not has_function_privilege('authenticated', 'clinic_reception.offers_manage_before_packages(text,jsonb)', 'execute'), ''));
  -- 09 outside the fixture
  acc := acc || jsonb_build_array(jsonb_build_array('09 outside unchanged: pricing packages, active template prices, packages other than the 2 throwaway sales',
    (select md5(string_agg(to_jsonb(p)::text, '|' order by p.id)) from public.pricing_packages p) = pg_temp.cp_v('pp_md5')
    and (select md5(string_agg(t.id::text || ':' || t.price, '|' order by t.id)) from clinic_reception.package_templates t where t.active) = pg_temp.cp_v('tp_md5')
    and (select count(*) from clinic_reception.packages) = pg_temp.cp_v('pkg_n')::bigint + 2, ''));
  insert into cp_res(chk, ok, detail) select e->>0, (e->>1)::boolean, e->>2 from jsonb_array_elements(acc) e;
exception when others then insert into cp_res(chk, ok, detail) values ('98 block error', false, left(sqlerrm, 200));
end $t$;
-- >>> rollback >>>
drop trigger trg_desk_package_offer_after_sale on clinic_reception.packages;
do $r$ begin execute (select def from clinic_reception.package_offer_saved where name = 'service_operation'); end $r$;

drop function public.clinic_reception_offers_manage(text, jsonb);
alter function clinic_reception.offers_manage_before_packages(text, jsonb) rename to clinic_reception_offers_manage;
alter function clinic_reception.clinic_reception_offers_manage(text, jsonb) set schema public;
drop function public.clinic_reception_offers_list(uuid);
alter function clinic_reception.offers_list_before_packages(uuid) rename to clinic_reception_offers_list;
alter function clinic_reception.clinic_reception_offers_list(uuid) set schema public;
-- grants exactly as saved (same entries, same order; the owner's own entry is implicit)
do $r$
declare f record; e record;
begin
  for f in select s.acl, x.oid from clinic_reception.package_offer_saved s
             join (values ('offers_list', 'public.clinic_reception_offers_list(uuid)'::regprocedure::oid),
                          ('offers_manage', 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure::oid)) x(name, oid) on x.name = s.name loop
    execute format('revoke all on function %s from public', f.oid::regprocedure);
    for e in select a.grantee::regrole::text as g from pg_proc p, aclexplode(p.proacl) a where p.oid = f.oid and a.grantee <> 0 and a.grantee <> p.proowner loop
      execute format('revoke all on function %s from %I', f.oid::regprocedure, e.g);
    end loop;
    if f.acl is not null then
      for e in select case when a.grantee = 0 then 'public' else quote_ident(a.grantee::regrole::text) end as g, u.ord
                 from unnest(f.acl::aclitem[]) with ordinality as u(item, ord), lateral aclexplode(array[u.item]) a, pg_proc p
                where p.oid = f.oid and a.grantee <> p.proowner order by u.ord loop
        execute format('grant execute on function %s to %s', f.oid::regprocedure, e.g);
      end loop;
    end if;
  end loop;
end $r$;

drop function public.clinic_reception_package_offers_for(uuid, uuid, uuid);
drop function clinic_reception.desk_package_offer_json(clinic_reception.desk_discount_campaigns, date);
drop function clinic_reception.desk_package_offer_after_sale();
drop function clinic_reception.desk_package_offer_price(uuid, uuid, jsonb);
drop function clinic_reception.desk_package_offer_check(text, uuid, uuid, date);
drop table clinic_reception.desk_offer_package_sales;
drop table clinic_reception.desk_offer_packages;
delete from clinic_reception.desk_discount_campaigns where discount_kind = 'package_price';
alter table clinic_reception.desk_discount_campaigns drop constraint desk_package_offer_complete;
alter table clinic_reception.desk_discount_campaigns drop constraint desk_discount_campaigns_discount_kind_check;
alter table clinic_reception.desk_discount_campaigns add constraint desk_discount_campaigns_discount_kind_check check (discount_kind in ('new_year', 'offer'));
drop table clinic_reception.package_offer_saved;
-- <<< rollback <<<
insert into cp_res(chk, ok, detail) values ('14 rollback block restores service_operation, «العروض» list / manage (bodies + grants), triggers and constraints exactly',
  md5(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure)) = pg_temp.cp_v('so_md5')
  and (select md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p where p.oid = 'public.clinic_reception_offers_list(uuid)'::regprocedure) = pg_temp.cp_v('ol_md5')
  and (select md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p where p.oid = 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure) = pg_temp.cp_v('om_md5')
  and (select coalesce(string_agg(tgname, ',' order by tgname), '') from pg_trigger where tgrelid = 'clinic_reception.packages'::regclass and not tgisinternal) = pg_temp.cp_v('tg')
  and (select string_agg(conname || ':' || md5(pg_get_constraintdef(oid)), ',' order by conname) from pg_constraint where conrelid = 'clinic_reception.desk_discount_campaigns'::regclass) = pg_temp.cp_v('con')
  and to_regclass('clinic_reception.desk_offer_packages') is null and to_regprocedure('public.clinic_reception_package_offers_for(uuid,uuid,uuid)') is null,
  concat_ws(' ', 'so=' || coalesce((md5(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure)) = pg_temp.cp_v('so_md5'))::text, 'null'),
    'ol=' || coalesce(((select md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p where p.oid = 'public.clinic_reception_offers_list(uuid)'::regprocedure) = pg_temp.cp_v('ol_md5'))::text, 'null'),
    'om=' || coalesce(((select md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, '')) from pg_proc p where p.oid = 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure) = pg_temp.cp_v('om_md5'))::text, 'null'),
    'tg=' || coalesce(((select coalesce(string_agg(tgname, ',' order by tgname), '') from pg_trigger where tgrelid = 'clinic_reception.packages'::regclass and not tgisinternal) = pg_temp.cp_v('tg'))::text, 'null'),
    'con=' || coalesce(((select string_agg(conname || ':' || md5(pg_get_constraintdef(oid)), ',' order by conname) from pg_constraint where conrelid = 'clinic_reception.desk_discount_campaigns'::regclass) = pg_temp.cp_v('con'))::text, 'null'),
    (select 'offers_list acl=' || coalesce(proacl::text, 'null') from pg_proc where oid = 'public.clinic_reception_offers_list(uuid)'::regprocedure),
    (select 'offers_manage acl=' || coalesce(proacl::text, 'null') from pg_proc where oid = 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure)));
select chk, ok, detail from cp_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from cp_res
order by 1;
rollback;
