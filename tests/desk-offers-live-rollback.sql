-- Live dry-run of 20261220130000_desk_offers («العروض») — ONE transaction ending in ROLLBACK: nothing is kept.
-- THROWAWAY actors made inside the transaction (auth.users + admins rows with @invalid.test e-mails, rolled back): a reception member with
-- «book» on the live Sono workspace and a super admin. ONE throwaway patient; throwaway appointments / visits / «ordered» lines on it
-- (no execution, no collection, no invoice, no ledger line). Real services and providers are only BORROWED (read).
-- Checks: the New-Year chip becomes a fixed 50 % offer (existing New-Year bookings keep their percent, now kind «offer»); the New-Year price
-- list becomes an offer (dental 25 %, others 50 %, the list's services minus the chip's departments; the list itself untouched); the list /
-- picker / manage RPCs by role; a booking takes the OFFER's percent (the client's ignored); out-of-scope and contract payer refused; arrival
-- puts it on the line; «نفس خصم الزيارة» never copies it; create → book → end → refused; audit; nothing outside the fixture changed; grants.
-- Output: one table + «999 all checks». No names / phones printed. Reads no scheduler table.
begin;
set local statement_timeout = '120s';
create temp table of_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table of_ctx(k text primary key, v text) on commit drop;
create function pg_temp.of_v(k text) returns text language sql as $f$ select v from of_ctx where of_ctx.k = $1 $f$;
create function pg_temp.of_u(k text) returns uuid language sql as $f$ select nullif(v, '')::uuid from of_ctx where of_ctx.k = $1 $f$;
-- act as a throwaway user: live reads request.jwt.claims (auth.uid()), the PGlite stand-in reads test.admin
create function pg_temp.of_as(who text) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.of_v(who || '_u'), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pg_temp.of_v(who || '_u'), true);
  perform set_config('test.admin', pg_temp.of_v(who || '_a'), true); end $f$;
-- one public RPC as that user (role authenticated), back to postgres before anything is written
create function pg_temp.of_q(who text, q text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform pg_temp.of_as(who);
  perform set_config('role', 'authenticated', true);
  execute q into r;
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
create function pg_temp.of_cmd(a text, p jsonb) returns jsonb language plpgsql as $f$
begin return pg_temp.of_q('r', format('select public.clinic_reception_command(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.of_v('ws'), a, p::text)); end $f$;
create function pg_temp.of_book(svc uuid, at timestamptz) returns uuid language plpgsql as $f$
declare a uuid; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.of_u('ws'), pg_temp.of_u('pt'), pg_temp.of_u('prov'), svc, at, at + interval '15 minutes', 'booked', pg_temp.of_u('r_a')) returning id into a;
  return a; end $f$;
create function pg_temp.of_arrive(ap uuid) returns uuid language plpgsql as $f$
declare v uuid; o uuid; s record; begin
  update clinic_reception.appointments set status = 'arrived' where id = ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
    values (pg_temp.of_u('ws'), ap, pg_temp.of_u('pt'), 'open', pg_temp.of_u('r_a'), now()) returning id into v;
  select x.* into s from clinic_reception.services x join clinic_reception.appointments a on a.service_id = x.id where a.id = ap;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    values (pg_temp.of_u('ws'), v, s.id, pg_temp.of_u('prov'), s.price,
            jsonb_build_object('code', s.code, 'name', s.name || ' (تجربة)', 'department', s.department, 'bom', '[]'::jsonb),
            'ordered', pg_temp.of_u('r_a')) returning id into o;
  return o; end $f$;
do $pre$
declare ws uuid; ru uuid := gen_random_uuid(); su uuid := gen_random_uuid(); ra uuid; sa uuid; v_pt uuid; prov uuid; derm uuid; g jsonb;
begin
  insert into of_res(chk, ok, detail) values ('00a before: not applied (no offer_saved_defs), the chip is still kind new_year, the New-Year list is an active offer',
    to_regclass('clinic_reception.offer_saved_defs') is null
    and exists (select 1 from clinic_reception.desk_discount_campaigns where code = 'new_year_2027' and discount_kind = 'new_year')
    and exists (select 1 from clinic_prices.lists where id = 'a1502b18-c42d-4659-a75f-62c68f041b3e' and status = 'active'), 'precheck');
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by (to_jsonb(w)->>'branch_id') is not distinct from public.default_branch_id()::text desc, w.id limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (ru, 'authenticated', 'authenticated', 'of-dryrun-r-' || left(ru::text, 8) || '@invalid.test', now(), now()),
    (su, 'authenticated', 'authenticated', 'of-dryrun-s-' || left(su::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (ru, 'of-dryrun-r-' || left(ru::text, 8) || '@invalid.test', 'تجربة العروض — استقبال (rollback)', 'reception', true),
    (su, 'of-dryrun-s-' || left(su::text, 8) || '@invalid.test', 'تجربة العروض — سوبر أدمن (rollback)', 'super_admin', true);
  select id into ra from public.admins where user_id = ru;
  select id into sa from public.admins where user_id = su;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, ra, array['view', 'book']);
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, 'ZZ-DRY-OF-' || left(gen_random_uuid()::text, 6), 'مريض تجربة العروض — يتلغي', '', ra) returning id into v_pt;
  select id into prov from clinic_reception.providers where workspace_id = ws and active order by name limit 1;
  select s.id into derm from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 100
     and clinic_reception.desk_campaign_service_out('new_year_2027', s.id) is null and not clinic_reception.service_is_offer(s.id) order by s.price desc, s.code limit 1;
  insert into of_ctx values ('ws', ws), ('r_u', ru), ('s_u', su), ('r_a', ra), ('s_a', sa), ('pt', v_pt), ('prov', prov), ('derm', derm),
    ('ny_n', (select count(*) from clinic_reception.appointments where discount_kind = 'new_year')),
    ('orders_disc', (select count(*) || ':' || coalesce(sum(discount), 0) from clinic_reception.orders where discount > 0)),
    ('ap_disc', (select count(*) || ':' || coalesce(sum(discount_percent), 0) from clinic_reception.appointments where discount_kind is not null)),
    ('list_md5', (select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.id), '')) from clinic_prices.items i where i.list_id = 'a1502b18-c42d-4659-a75f-62c68f041b3e')),
    ('list_row', (select md5(to_jsonb(l)::text) from clinic_prices.lists l where l.id = 'a1502b18-c42d-4659-a75f-62c68f041b3e'));
  perform pg_temp.of_as('r');
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $s$ begin return; end $s$';
        insert into of_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, 'stubbed in this txn (the throwaway reception member has no open shift)');
      end if;
    exception when others then insert into of_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, left(sqlerrm, 120)); end;
  end if;
  insert into of_res(chk, ok, detail) values ('00 fixture: live Sono workspace, throwaway reception (book) + super admin, 1 throwaway patient, a provider, a chip (derm) service',
    ws is not null and ra is not null and sa is not null and v_pt is not null and prov is not null and derm is not null, 'actors ' || left(ra::text, 8) || ' / ' || left(sa::text, 8));
end $pre$;

-- >>> body >>>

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

-- <<< body <<<

-- every check in its own block: a failure is reported as «NN … | f | message» and the next check still runs
do $post$
declare ws uuid := pg_temp.of_u('ws'); derm uuid := pg_temp.of_u('derm'); lsvc uuid; dent uuid; outs uuid; c record; r jsonb; err text;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid; a7 uuid; o1 uuid; oe uuid; newc text; lcode text;
  t0 timestamptz := date_trunc('minute', now()) + interval '5 minutes'; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  -- the fixture bookings: 7 slots 30 min apart (the 5-minute gap rule per doctor), in the first window of the next 30 hours where the
  -- borrowed doctor has no booking at all from 30 min before to 4 h after (live 2026-12-20: back-to-back slots were refused)
  select g into t0 from generate_series(date_trunc('hour', now()) + interval '1 hour', date_trunc('hour', now()) + interval '30 hours', interval '30 minutes') g
   where not exists (select 1 from clinic_reception.appointments a where a.provider_id = pg_temp.of_u('prov')
                       and a.starts_at < g + interval '4 hours' and a.ends_at > g - interval '30 minutes')
   order by g limit 1;
  -- borrowed services after the body: a list service (50 %), a dental list service (25 %, if any), a service in no offer.
  -- The list services are priced by the New-Year list (service_is_offer = true while it is active); the offer may replace that price.
  select s.id, s.code into lsvc, lcode from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0
     and clinic_reception.desk_offer_service_out('new_year_2027_list', s.id, null) is null and clinic_reception.desk_offer_percent('new_year_2027_list', s.id) = 50
     order by s.price desc, s.code limit 1;
  select s.id into dent from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0
     and clinic_reception.desk_offer_service_out('new_year_2027_list', s.id, null) is null and clinic_reception.desk_offer_percent('new_year_2027_list', s.id) = 25
     order by s.price desc, s.code limit 1;
  select s.id into outs from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0
     and clinic_reception.desk_offer_service_out('new_year_2027_list', s.id, null) is not null and clinic_reception.desk_offer_service_out('new_year_2027', s.id, null) is not null
     and not clinic_reception.service_is_offer(s.id) order by s.price desc, s.code limit 1;
  insert into of_res(chk, ok, detail) values ('01 borrowed after the body: a list service (50 %), a service in no offer' || case when dent is null then ' (no dental list service)' else ', a dental list service (25 %)' end,
    lsvc is not null and outs is not null and t0 is not null,
    'list ' || coalesce(lcode, 'none') || ' · dental ' || (dent is not null) || ' · out ' || (outs is not null) || ' · slot ' || coalesce(to_char(t0 at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'none'));
  -- the chip
  begin
    select * into c from clinic_reception.desk_discount_campaigns where code = 'new_year_2027';
    insert into of_res(chk, ok, detail) values ('02 the chip → kind offer, fixed 50 %, may replace an offer price; earlier New-Year bookings → kind offer, percent kept',
      c.discount_kind = 'offer' and c.offer_percent = 50 and c.may_replace_offer and c.segment = 'all'
      and not exists (select 1 from clinic_reception.appointments where discount_kind = 'new_year')
      and (select count(*) from clinic_reception.appointments where discount_kind = 'offer' and discount_campaign = 'new_year_2027') = pg_temp.of_v('ny_n')::bigint,
      c.label_ar || ' · ' || pg_temp.of_v('ny_n') || ' bookings');
  exception when others then insert into of_res(chk, ok, detail) values ('02 the chip', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- the New-Year list
  begin
    select * into c from clinic_reception.desk_discount_campaigns where code = 'new_year_2027_list';
    insert into of_res(chk, ok, detail) values ('03 the New-Year list → offer: 50 %, dental 25 %, its services minus the chip departments; the price list untouched',
      c.discount_kind = 'offer' and c.offer_percent = 50 and (c.dept_percents->>'الاسنان')::numeric = 25 and cardinality(c.scope_service_codes) > 0
      and not exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.code = any(c.scope_service_codes) and s.active
                        and btrim(s.department) = any(array(select unnest(x.department_names) from clinic_reception.desk_discount_campaigns x where x.code = 'new_year_2027')))
      and (select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.id), '')) from clinic_prices.items i where i.list_id = 'a1502b18-c42d-4659-a75f-62c68f041b3e') = pg_temp.of_v('list_md5')
      and (select md5(to_jsonb(l)::text) from clinic_prices.lists l where l.id = 'a1502b18-c42d-4659-a75f-62c68f041b3e') = pg_temp.of_v('list_row'),
      cardinality(c.scope_service_codes) || ' service codes (live before the fix: 1140, 12 of them chip-department codes) · chip-dept clash '
      || (select count(*) from clinic_reception.services s where s.workspace_id = ws and s.code = any(c.scope_service_codes) and s.active
            and btrim(s.department) = any(array(select unnest(x.department_names) from clinic_reception.desk_discount_campaigns x where x.code = 'new_year_2027')))
      || ' · list items same ' || ((select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.id), '')) from clinic_prices.items i where i.list_id = 'a1502b18-c42d-4659-a75f-62c68f041b3e') = pg_temp.of_v('list_md5'))
      || ' · list row same ' || ((select md5(to_jsonb(l)::text) from clinic_prices.lists l where l.id = 'a1502b18-c42d-4659-a75f-62c68f041b3e') = pg_temp.of_v('list_row')));
  exception when others then insert into of_res(chk, ok, detail) values ('03 the New-Year list', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- the list RPC by role
  r := pg_temp.of_q('r', format('select public.clinic_reception_offers_list(%L::uuid)', ws));
  insert into of_res(chk, ok, detail) values ('04 reception: offers_list reads both offers, cannot manage',
    r->>'error' is null and (r->>'can_manage')::boolean = false
    and (select count(*) from jsonb_array_elements(coalesce(r->'offers', '[]'::jsonb)) e where e->>'code' in ('new_year_2027', 'new_year_2027_list')) = 2,
    coalesce(r->>'error', jsonb_array_length(coalesce(r->'offers', '[]'::jsonb)) || ' offers'));
  r := pg_temp.of_q('s', 'select public.clinic_reception_offers_list()');
  insert into of_res(chk, ok, detail) values ('05 super admin: offers_list without a workspace, can manage', r->>'error' is null and (r->>'can_manage')::boolean, coalesce(r->>'error', 'ok'));
  -- the picker
  r := pg_temp.of_q('r', format('select public.clinic_reception_offers_for(%L::uuid, %L::uuid, %L::uuid, %L::uuid, %L::date)', ws, derm, pg_temp.of_v('prov'), pg_temp.of_v('pt'), today));
  insert into of_res(chk, ok, detail) values ('06 picker on the chip service: the chip offer at 50 %',
    r->>'error' is null and exists (select 1 from jsonb_array_elements(coalesce(r->'offers', '[]'::jsonb)) e where e->>'code' = 'new_year_2027' and (e->>'percent')::numeric = 50),
    coalesce(r->>'error', jsonb_array_length(coalesce(r->'offers', '[]'::jsonb)) || ' offers'));
  r := pg_temp.of_q('r', format('select public.clinic_reception_offers_for(%L::uuid, %L::uuid, %L::uuid, %L::uuid, %L::date)', ws, outs, pg_temp.of_v('prov'), pg_temp.of_v('pt'), today));
  insert into of_res(chk, ok, detail) values ('07 picker on a service in no offer: neither New-Year offer listed',
    r->>'error' is null and not exists (select 1 from jsonb_array_elements(coalesce(r->'offers', '[]'::jsonb)) e where e->>'code' in ('new_year_2027', 'new_year_2027_list')),
    coalesce(r->>'error', 'ok'));
  -- bookings by reception
  begin
    a1 := pg_temp.of_book(derm, t0);
    r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a1, 'discount_kind', 'offer', 'discount_campaign', 'new_year_2027', 'discount_percent', '10'));
    insert into of_res(chk, ok, detail) values ('08 chip service + the chip offer (client sent 10): saved at the OFFER''s 50 %, kind offer, labelled',
      r->>'error' is null and (select discount_kind = 'offer' and discount_percent = 50 and discount_campaign = 'new_year_2027' and discount_label like '%50٪%' from clinic_reception.appointments where id = a1),
      coalesce(r->>'error', 'saved'));
  exception when others then insert into of_res(chk, ok, detail) values ('08 chip booking', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    a2 := pg_temp.of_book(lsvc, t0 + interval '30 minutes');
    r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a2, 'discount_kind', 'offer', 'discount_campaign', 'new_year_2027_list'));
    insert into of_res(chk, ok, detail) values ('09 list service + the list offer: 50 %',
      r->>'error' is null and (select discount_percent = 50 and discount_campaign = 'new_year_2027_list' from clinic_reception.appointments where id = a2), coalesce(r->>'error', 'saved'));
    if dent is not null then
      a3 := pg_temp.of_book(dent, t0 + interval '60 minutes');
      r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a3, 'discount_kind', 'offer', 'discount_campaign', 'new_year_2027_list'));
      insert into of_res(chk, ok, detail) values ('10 dental list service + the list offer: 25 %',
        r->>'error' is null and (select discount_percent = 25 from clinic_reception.appointments where id = a3), coalesce(r->>'error', 'saved'));
    else insert into of_res(chk, ok, detail) values ('10 dental 25 %', true, 'no dental list service live — covered by the PGlite test'); end if;
  exception when others then insert into of_res(chk, ok, detail) values ('09-10 list bookings', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    a4 := pg_temp.of_book(outs, t0 + interval '90 minutes');
    r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a4, 'discount_kind', 'offer', 'discount_campaign', 'new_year_2027_list'));
    insert into of_res(chk, ok, detail) values ('11 a service in no offer: refused, nothing saved', r->>'error' like '%العرض%'
      and (select discount_kind is null from clinic_reception.appointments where id = a4), coalesce(r->>'error', 'accepted?!'));
    a5 := pg_temp.of_book(derm, t0 + interval '120 minutes');
    update clinic_reception.appointments set payer_kind = 'contract' where id = a5;
    r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a5, 'discount_kind', 'offer', 'discount_campaign', 'new_year_2027'));
    insert into of_res(chk, ok, detail) values ('12 contract payer: refused', r->>'error' like '%للكاش بس%', coalesce(r->>'error', 'accepted?!'));
  exception when others then insert into of_res(chk, ok, detail) values ('11-12 refusals', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- arrival puts it on the line; «نفس خصم الزيارة» never copies it
  begin
    o1 := pg_temp.of_arrive(a1);
    insert into of_res(chk, ok, detail) values ('13 arrival: 50 % on the line with the offer code',
      (select o.discount = 50 and o.discount_campaign = 'new_year_2027' from clinic_reception.orders o where o.id = o1), (select 'discount ' || discount from clinic_reception.orders where id = o1));
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      select ws, o.visit_id, outs, pg_temp.of_u('prov'), s.price, jsonb_build_object('code', s.code, 'name', s.name || ' (تجربة)', 'department', s.department, 'bom', '[]'::jsonb), 'ordered', pg_temp.of_u('r_a')
        from clinic_reception.orders o, clinic_reception.services s where o.id = o1 and s.id = outs returning id into oe;
    r := pg_temp.of_cmd('visit_same_discount', jsonb_build_object('visit_id', (select visit_id from clinic_reception.orders where id = o1)));
    insert into of_res(chk, ok, detail) values ('14 a later service: not discounted, not by «نفس خصم الزيارة» either', (select discount = 0 from clinic_reception.orders where id = oe), coalesce(r->>'error', 'ok'));
  exception when others then insert into of_res(chk, ok, detail) values ('13-14 arrival', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- manage: reception refused; validation; create → book → end → refused
  r := pg_temp.of_q('r', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'create', jsonb_build_object('label', 'عرض تجربة', 'percent', 20, 'valid_from', today, 'valid_to', today + 2, 'service_codes', jsonb_build_array(lcode))::text));
  insert into of_res(chk, ok, detail) values ('15 reception cannot add an offer', r->>'error' like '%للسوبر أدمن%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.of_q('s', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'create', jsonb_build_object('label', 'عرض تجربة', 'percent', 0, 'valid_from', today, 'valid_to', today + 2, 'service_codes', jsonb_build_array(lcode))::text));
  insert into of_res(chk, ok, detail) values ('16 super admin: percent 0 refused', r->>'error' like '%من 1 لـ 100%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.of_q('s', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'create', jsonb_build_object('label', 'عرض تجربة', 'percent', 20, 'valid_from', today - 10, 'valid_to', today - 1, 'service_codes', jsonb_build_array(lcode))::text));
  insert into of_res(chk, ok, detail) values ('17 super admin: a period already over refused', r->>'error' like '%خلصت%', coalesce(r->>'error', 'accepted?!'));
  begin
    r := pg_temp.of_q('s', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'create', jsonb_build_object('label', 'عرض تجربة — يتلغي', 'description', 'تجربة', 'percent', 20, 'valid_from', today, 'valid_to', today + 2, 'service_codes', jsonb_build_array(lcode), 'segment', 'all')::text));
    newc := r->>'code';
    insert into of_res(chk, ok, detail) values ('18 super admin: adds an offer (active, Sono branch, created_by recorded)', r->>'error' is null and r->>'status' = 'active'
      and exists (select 1 from clinic_reception.desk_discount_campaigns x where x.code = newc and x.created_by = pg_temp.of_u('s_a') and x.discount_kind = 'offer'), coalesce(r->>'error', 'ok'));
    a6 := pg_temp.of_book(lsvc, t0 + interval '150 minutes');
    r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a6, 'discount_kind', 'offer', 'discount_campaign', newc));
    insert into of_res(chk, ok, detail) values ('19 reception books with the new offer: 20 %', r->>'error' is null and (select discount_percent = 20 and discount_campaign = newc from clinic_reception.appointments where id = a6), coalesce(r->>'error', 'saved'));
    r := pg_temp.of_q('s', format('select public.clinic_reception_offers_manage(%L, %L::jsonb)', 'end', jsonb_build_object('code', newc)::text));
    insert into of_res(chk, ok, detail) values ('20 super admin ends it', r->>'error' is null and r->>'status' = 'ended', coalesce(r->>'error', 'ok'));
    a7 := pg_temp.of_book(lsvc, t0 + interval '180 minutes');
    r := pg_temp.of_cmd('booking_discount', jsonb_build_object('id', a7, 'discount_kind', 'offer', 'discount_campaign', newc));
    insert into of_res(chk, ok, detail) values ('21 an ended offer: refused', r->>'error' like '%اتقفل%', coalesce(r->>'error', 'accepted?!'));
  exception when others then insert into of_res(chk, ok, detail) values ('18-21 create / end', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- audit
  begin
    insert into of_res(chk, ok, detail) values ('22 audit: who / percent / offer per save', (select count(*) >= 3 from clinic_reception.audit where action = 'desk_offer'
       and entity_id in (a1, a2, o1, coalesce(a6, a1)) and actor_id is not null and (detail->>'percent')::numeric > 0 and detail->>'campaign' is not null), 'audit');
  exception when others then insert into of_res(chk, ok, detail) values ('22 audit', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- nothing outside the fixture changed
  begin
    insert into of_res(chk, ok, detail) values ('23 discounts outside the fixture unchanged (lines and bookings: count + sum)',
      (select count(*) || ':' || coalesce(sum(o.discount), 0) from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where o.discount > 0 and v.patient_id <> pg_temp.of_u('pt')) = pg_temp.of_v('orders_disc')
      and (select count(*) || ':' || coalesce(sum(discount_percent), 0) from clinic_reception.appointments where discount_kind is not null and patient_id <> pg_temp.of_u('pt')) = pg_temp.of_v('ap_disc'), 'counts / sums');
  exception when others then insert into of_res(chk, ok, detail) values ('23 outside unchanged', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- grants
  begin
    insert into of_res(chk, ok, detail) values ('24 grants: the 3 RPCs for authenticated only, every helper private',
      has_function_privilege('authenticated', 'public.clinic_reception_offers_list(uuid)', 'execute')
      and has_function_privilege('authenticated', 'public.clinic_reception_offers_for(uuid,uuid,uuid,uuid,date)', 'execute')
      and has_function_privilege('authenticated', 'public.clinic_reception_offers_manage(text,jsonb)', 'execute')
      and not has_function_privilege('anon', 'public.clinic_reception_offers_list(uuid)', 'execute')
      and not has_function_privilege('anon', 'public.clinic_reception_offers_for(uuid,uuid,uuid,uuid,date)', 'execute')
      and not has_function_privilege('anon', 'public.clinic_reception_offers_manage(text,jsonb)', 'execute')
      and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'clinic_reception'
                        and (p.proname like 'desk_offer%' or p.proname like '%before_offers') and has_function_privilege('authenticated', p.oid, 'execute')), 'grants');
  exception when others then insert into of_res(chk, ok, detail) values ('24 grants', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
exception when others then perform set_config('role', 'postgres', true); insert into of_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into of_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 25, count(*) || ' rows' from of_res;
select n, chk, ok, detail from of_res order by n;
rollback;
