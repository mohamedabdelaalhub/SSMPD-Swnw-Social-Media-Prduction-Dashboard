-- Live dry-run of 20261222100000_entity_kinds («أنواع الجهات») — ONE transaction ending in ROLLBACK: nothing is kept.
-- THROWAWAY actors made inside the transaction (auth.users + admins rows with @invalid.test e-mails, rolled back): a reception member with
-- «view, book, collect» on the live Sono workspace and a super admin. ONE throwaway patient; throwaway entities (تجربة), appointments, visits and
-- «ordered» lines (no execution, no collection, no invoice, no ledger line). Real services and one provider are only BORROWED (read).
-- Checks: before any kind the reception answer is ready = false; direct discount / card / cash with the entity's discount (50 % / 30 %) /
-- approval letter / coupon as reception; the client's percent ignored; expired, reused and wrong-way choices refused; the line after arrival;
-- management by role; nothing outside the fixture changed; grants. Output: one table + «999 all checks». Reads no scheduler table.
-- The entity data plan has its own dry-run: tests/entity-kinds-data-live-rollback.sql.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table ek_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ek_ctx(k text primary key, v text) on commit drop;
create function pg_temp.ek_v(k text) returns text language sql as $f$ select v from ek_ctx where ek_ctx.k = $1 $f$;
create function pg_temp.ek_u(k text) returns uuid language sql as $f$ select nullif(v, '')::uuid from ek_ctx where ek_ctx.k = $1 $f$;
-- act as a throwaway user: live reads request.jwt.claims (auth.uid()), the PGlite stand-in reads test.admin
create function pg_temp.ek_as(who text) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.ek_v(who || '_u'), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pg_temp.ek_v(who || '_u'), true);
  perform set_config('test.admin', pg_temp.ek_v(who || '_a'), true); end $f$;
-- one public RPC as that user (role authenticated), back to postgres before anything is written
create function pg_temp.ek_q(who text, q text) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform pg_temp.ek_as(who);
  perform set_config('role', 'authenticated', true);
  execute q into r;
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
create function pg_temp.ek_cmd(a text, p jsonb) returns jsonb language plpgsql as $f$
begin return pg_temp.ek_q('r', format('select public.clinic_reception_command(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.ek_v('ws'), a, p::text)); end $f$;
create function pg_temp.ek_book(svc uuid, n int) returns uuid language plpgsql as $f$
declare a uuid; at_t timestamptz := pg_temp.ek_v('t0')::timestamptz + n * interval '30 minutes'; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.ek_u('ws'), pg_temp.ek_u('pt'), pg_temp.ek_u('prov'), svc, at_t, at_t + interval '15 minutes', 'booked', pg_temp.ek_u('r_a')) returning id into a;
  return a; end $f$;
create function pg_temp.ek_arrive(ap uuid) returns uuid language plpgsql as $f$
declare v uuid; o uuid; s record; begin
  update clinic_reception.appointments set status = 'arrived' where id = ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
    values (pg_temp.ek_u('ws'), ap, pg_temp.ek_u('pt'), 'open', pg_temp.ek_u('r_a'), now()) returning id into v;
  select x.* into s from clinic_reception.services x join clinic_reception.appointments a on a.service_id = x.id where a.id = ap;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    values (pg_temp.ek_u('ws'), v, s.id, pg_temp.ek_u('prov'), s.price,
            jsonb_build_object('code', s.code, 'name', s.name || ' (تجربة)', 'department', s.department, 'bom', '[]'::jsonb), 'ordered', pg_temp.ek_u('r_a')) returning id into o;
  return o; end $f$;
do $pre$
declare ws uuid; ru uuid := gen_random_uuid(); su uuid := gen_random_uuid(); ra uuid; sa uuid; v_pt uuid; v_ptm uuid; prov uuid; cons uuid; other uuid; slot timestamptz; g jsonb;
begin
  insert into ek_res(chk, ok, detail) values ('00a before: not applied', to_regclass('clinic_reception.entity_discount_terms') is null, 'precheck');
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by (to_jsonb(w)->>'branch_id') is not distinct from public.default_branch_id()::text desc, w.id limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (ru, 'authenticated', 'authenticated', 'ek-dryrun-r-' || left(ru::text, 8) || '@invalid.test', now(), now()),
    (su, 'authenticated', 'authenticated', 'ek-dryrun-s-' || left(su::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (ru, 'ek-dryrun-r-' || left(ru::text, 8) || '@invalid.test', 'تجربة الجهات — استقبال (rollback)', 'reception', true),
    (su, 'ek-dryrun-s-' || left(su::text, 8) || '@invalid.test', 'تجربة الجهات — سوبر أدمن (rollback)', 'super_admin', true);
  select id into ra from public.admins where user_id = ru;
  select id into sa from public.admins where user_id = su;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, ra, array['view', 'book', 'collect']);
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, 'ZZ-DRY-EK-' || left(gen_random_uuid()::text, 6), 'مريض تجربة الجهات — يتلغي', '', ra) returning id into v_pt;
  select id into prov from clinic_reception.providers where workspace_id = ws and active order by name limit 1;
  select s.id into cons from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 100 and clinic_reception.is_consultation(s.id)
     and not clinic_reception.service_is_offer(s.id) order by s.price desc, s.code limit 1;
  select s.id into other from clinic_reception.services s where s.workspace_id = ws and s.active and s.price >= 100 and not clinic_reception.is_consultation(s.id)
     and not clinic_reception.service_is_offer(s.id) order by s.price, s.code limit 1;
  -- 12 slots 30 min apart, in the first window of the next 5 days where the borrowed doctor has no booking at all
  select x into slot from generate_series(date_trunc('hour', now()) + interval '1 hour', date_trunc('hour', now()) + interval '120 hours', interval '30 minutes') x
   where not exists (select 1 from clinic_reception.appointments a where a.provider_id = prov and a.starts_at < x + interval '7 hours' and a.ends_at > x - interval '30 minutes') order by x limit 1;
  insert into ek_ctx values ('ws', ws), ('r_u', ru), ('s_u', su), ('r_a', ra), ('s_a', sa), ('pt', v_pt), ('prov', prov), ('cons', cons), ('other', other), ('t0', slot),
    ('entities', (select count(*) || ':' || md5(coalesce(string_agg(id::text || name || entity_type || category, '|' order by id), '')) from public.contracting_entities)),
    ('orders_disc', (select count(*) || ':' || coalesce(sum(discount), 0) from clinic_reception.orders where discount > 0)),
    ('ap_payer', (select md5(coalesce(string_agg(id::text || coalesce(payer_kind, '') || coalesce(discount_kind, '') || coalesce(discount_percent, 0), '|' order by id), '')) from clinic_reception.appointments));
  perform pg_temp.ek_as('r');
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $s$ begin return; end $s$';
        insert into ek_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, 'stubbed in this txn (the throwaway reception member has no open shift)');
      end if;
    exception when others then insert into ek_res(chk, ok, detail) values ('00b shift guard (unrelated)', true, left(sqlerrm, 120)); end;
  end if;
  insert into ek_res(chk, ok, detail) values ('00 fixture: live Sono workspace, throwaway reception + super admin, 1 throwaway patient, a provider, a consultation, another service, a free window',
    ws is not null and ra is not null and sa is not null and v_pt is not null and prov is not null and cons is not null and other is not null and slot is not null, 'slot ' || coalesce(to_char(slot at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'none'));
end $pre$;

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_reception.entity_discount_terms') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.set_payer(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.payer_quote(uuid,uuid)') is null
     or to_regprocedure('clinic_reception.payer_price(uuid,uuid,date)') is null
     or to_regprocedure('clinic_reception.is_consultation(uuid)') is null
     or to_regprocedure('clinic_reception.set_booking_discount(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.order_discount(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.apply_visit_discount(uuid,uuid,text)') is null
     or to_regprocedure('clinic_reception.new_year_exceptional_on(uuid)') is null
     or to_regprocedure('clinic_reception.booking_discount_apply()') is null
     or to_regprocedure('clinic_reception.booking_discount_exclusive()') is null
     or to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.can_manage_contracting_entities()') is null
     or to_regprocedure('public.contracting_entity_in_scope(uuid)') is null then
    raise exception 'المتطلبات ناقصة: طريقة الدفع / خصومات الحجز / العروض / جهات التعاقد'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ the entity
alter table public.contracting_entities
  add column entity_kind text constraint contracting_entities_kind_check
    check (entity_kind in ('contracted', 'direct_discount', 'discount_card', 'cashback_partner', 'closed')),
  add column kind_before_close text,
  add column entity_aliases text[] not null default '{}',
  add column merged_into uuid references public.contracting_entities(id),
  add column reception_default_mode text constraint contracting_entities_default_mode_check
    check (reception_default_mode in ('entity_cash', 'letter', 'coupon')),
  add constraint contracting_entities_merged_check check (merged_into is null or (merged_into <> id and entity_kind = 'closed'));
alter table public.contracting_entities drop constraint contracting_entities_entity_type_check;
alter table public.contracting_entities add constraint contracting_entities_entity_type_check
  check (entity_type in ('school', 'nursery', 'center', 'clinic', 'other', 'union', 'club'));

create table clinic_reception.entity_discount_terms(
  id uuid primary key default gen_random_uuid(),
  entity_id uuid not null references public.contracting_entities(id),
  scope text not null default 'all' check (scope in ('all', 'consultation', 'other')),
  percent numeric(5,2) not null check (percent > 0 and percent <= 50),
  excluded_service_codes text[] not null default '{}',
  valid_from date not null,
  valid_to date,
  notes text not null default '' check (length(notes) <= 500),
  status text not null default 'pending' check (status in ('pending', 'active', 'rejected', 'stopped', 'replaced')),
  source text not null default 'screen',
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  decision_note text,
  check (valid_to is null or valid_to >= valid_from));
create unique index entity_discount_terms_one_active on clinic_reception.entity_discount_terms(entity_id, scope) where status = 'active';
create unique index entity_discount_terms_one_pending on clinic_reception.entity_discount_terms(entity_id, scope) where status = 'pending';
alter table clinic_reception.entity_discount_terms enable row level security;
revoke all on clinic_reception.entity_discount_terms from public, anon, authenticated;

-- approval letters and coupons: one row per service line; a number belongs to ONE visit of the entity
create table clinic_reception.entity_letters(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  entity_id uuid not null references public.contracting_entities(id),
  contract_id uuid not null references public.contracting_entity_contracts(id),
  mode text not null check (mode in ('letter', 'coupon')),
  doc_no text not null,
  doc_key text not null check (length(doc_key) >= 2),
  valid_until date,
  total numeric(14,2) not null check (total > 0),
  claim numeric(14,2) not null check (claim > 0),
  patient_id uuid not null references clinic_reception.patients(id),
  appointment_id uuid not null references clinic_reception.appointments(id),
  order_id uuid references clinic_reception.orders(id),
  service_id uuid not null references clinic_reception.services(id),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  dropped_at timestamptz,
  dropped_reason text,
  check (claim <= total),
  check (mode = 'coupon' or valid_until is not null));
create index entity_letters_doc on clinic_reception.entity_letters(entity_id, mode, doc_key) where dropped_at is null;
create index entity_letters_appointment on clinic_reception.entity_letters(appointment_id) where dropped_at is null;
create unique index entity_letters_order on clinic_reception.entity_letters(order_id) where dropped_at is null and order_id is not null;
alter table clinic_reception.entity_letters enable row level security;
revoke all on clinic_reception.entity_letters from public, anon, authenticated;

alter table clinic_reception.appointments
  add column payer_mode text constraint appointments_payer_mode_check check (payer_mode in ('direct', 'card', 'entity_cash', 'letter', 'coupon')),
  add column payer_entity_id uuid references public.contracting_entities(id),
  add column payer_note text,
  -- what the letter / coupon says, so «تعديل الحجز» opens with the same values (read only while payer_mode is letter / coupon)
  add column payer_claim numeric(14,2),
  add column payer_doc_until date;

create table clinic_reception.entity_kinds_saved_defs(name text primary key, def text not null);
alter table clinic_reception.entity_kinds_saved_defs enable row level security;
revoke all on clinic_reception.entity_kinds_saved_defs from public, anon, authenticated;
-- the discount kind 'entity': two checks extended in place, every existing branch kept
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into strict d from pg_constraint where conrelid = 'clinic_reception.appointments'::regclass and conname = 'appointments_discount_kind_check';
  if position('''offer''::text' in d) = 0 then raise exception 'أنواع الخصم اتغيّرت عن المتوقع'; end if;
  insert into clinic_reception.entity_kinds_saved_defs values ('appointments_discount_kind_check', d);
  insert into clinic_reception.entity_kinds_saved_defs select 'contracting_entities_entity_type_check', $x$check (entity_type in ('school', 'nursery', 'center', 'clinic', 'other'))$x$;
  alter table clinic_reception.appointments drop constraint appointments_discount_kind_check;
  execute 'alter table clinic_reception.appointments add constraint appointments_discount_kind_check ' || replace(d, '''offer''::text', '''offer''::text, ''entity''::text');
  select pg_get_constraintdef(oid) into strict d from pg_constraint where conrelid = 'clinic_reception.appointments'::regclass and conname = 'appointments_discount_complete';
  insert into clinic_reception.entity_kinds_saved_defs values ('appointments_discount_complete', d);
  alter table clinic_reception.appointments drop constraint appointments_discount_complete;
  execute 'alter table clinic_reception.appointments add constraint appointments_discount_complete check ('
    || '(discount_kind is not distinct from ''entity'' and discount_percent > 0 and discount_percent <= 50 and payer_entity_id is not null '
    || 'and length(btrim(coalesce(discount_org_name, ''''))) >= 2 and length(btrim(coalesce(discount_card_no, ''''))) >= 2) or '
    || substring(d from 7) || ')';
end $$;

-- ------------------------------------------------------------------------------------------------ the percent
-- the entity's percent on a service on a day: {percent, term_id} or {reason}
create function clinic_reception.entity_percent(p_entity uuid, p_service uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t clinic_reception.entity_discount_terms%rowtype; cons boolean; code text;
begin
  cons := clinic_reception.is_consultation(p_service);
  select s.code into code from clinic_reception.services s where s.id = p_service;
  select * into t from clinic_reception.entity_discount_terms x
   where x.entity_id = p_entity and x.status = 'active' and p_day >= x.valid_from and (x.valid_to is null or p_day <= x.valid_to)
     and x.scope in ('all', case when cons then 'consultation' else 'other' end)
   order by (x.scope <> 'all') desc limit 1;
  if not found then return jsonb_build_object('reason', 'no_percent'); end if;
  if code = any(t.excluded_service_codes) then return jsonb_build_object('reason', 'excluded'); end if;
  return jsonb_build_object('percent', t.percent, 'term_id', t.id, 'valid_to', t.valid_to);
end $$;

create function clinic_reception.entity_type_label(p_type text) returns text language sql immutable set search_path = pg_catalog as $$
  select case p_type when 'union' then 'نقابة' when 'club' then 'نادي' when 'nursery' then 'حضانة' when 'school' then 'مدرسة' when 'center' then 'مركز' else 'جهة' end $$;
create function clinic_reception.entity_doc_key(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select upper(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩', '0123456789'), '[[:space:]/_.-]+', '', 'g')) $$;
create function clinic_reception.entity_money(p text) returns numeric language plpgsql immutable set search_path = pg_catalog as $$
begin
  if btrim(coalesce(p, '')) !~ '^[0-9]{1,9}(\.[0-9]{1,2})?$' then return null; end if;
  return btrim(p)::numeric;
end $$;

-- validate one choice for a service on a day. Returns {mode, entity_id, entity_name, entity_type, card, until, percent | contract_id, total, claim}
create function clinic_reception.entity_payer_check(p jsonb, p_service uuid, p_day date, p_appointment uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare m text := p->>'payer_mode'; e public.contracting_entities%rowtype; eid uuid; card text; until_d date; pc jsonb; cid uuid; tot numeric; clm numeric; k text; pr jsonb; out jsonb;
begin
  if m is null or m not in ('direct', 'card', 'entity_cash', 'letter', 'coupon') then raise exception 'اختار الزيارة دي هتتحسب إزاي'; end if;
  -- the form's «جهة تعاقد» sends 'contract' for its three ways; what is stored follows the way itself (entity_cash → union, no claim)
  if coalesce(p->>'payer_kind', '') not in ('contract', 'union') or m in ('letter', 'coupon') and p->>'payer_kind' <> 'contract' or m in ('direct', 'card') and p->>'payer_kind' <> 'union' then raise exception 'طريقة الدفع مش راكبة على الاختيار'; end if;
  begin eid := nullif(p->>'payer_entity_id', '')::uuid; exception when others then eid := null; end;
  select * into e from public.contracting_entities where id = eid;
  if eid is null or not found then raise exception 'اختار الجهة'; end if;
  if e.entity_kind is distinct from 'contracted' and m in ('entity_cash', 'letter', 'coupon')
     or m = 'direct' and coalesce(e.entity_kind, '') not in ('direct_discount', 'cashback_partner')
     or m = 'card' and e.entity_kind is distinct from 'discount_card' then
    raise exception 'الجهة دي مش متاحة بالطريقة دي — كلّم الحسابات'; end if;
  card := btrim(coalesce(case when m in ('letter', 'coupon') then p->>'payer_doc_no' else p->>'payer_member_no' end, ''));
  if length(clinic_reception.entity_doc_key(card)) < 2 then
    raise exception '%', case m when 'letter' then 'اكتب رقم الموافقة' when 'coupon' then 'اكتب رقم الكوبون' when 'direct' then 'اكتب رقم الكارنيه / العضوية' when 'card' then 'اكتب رقم الكارت' else 'اكتب رقم الكارنيه' end;
  end if;
  begin until_d := nullif(btrim(coalesce(case when m in ('letter', 'coupon') then p->>'payer_valid_until' else p->>'payer_member_until' end, '')), '')::date;
  exception when others then raise exception 'راجع تاريخ «ساري لحد»'; end;
  if m = 'letter' and until_d is null then
    raise exception 'اكتب الموافقة سارية لحد إمتى'; end if;
  if until_d < p_day then
    raise exception '%', case when m = 'letter' then 'الموافقة دي تاريخها عدّى (' || to_char(until_d, 'YYYY/MM/DD') || ')' when m = 'coupon' then 'الكوبون ده تاريخه عدّى' else 'الكارنيه منتهي قبل يوم الزيارة — الخصم مش متاح' end; end if;
  out := jsonb_build_object('mode', m, 'entity_id', e.id, 'entity_name', e.name, 'entity_type', e.entity_type, 'card', left(card, 60), 'until', until_d,
    'note', nullif(left(btrim(coalesce(p->>'payer_note', '')), 300), ''));

  if m in ('direct', 'card', 'entity_cash') then
    pc := clinic_reception.entity_percent(e.id, p_service, p_day);
    if pc->>'reason' = 'excluded' then raise exception 'الخدمة دي مستثناة من خصم %', e.name; end if;
    if pc->>'percent' is null then raise exception 'خصم % مش متفعّل — كلّم الحسابات', e.name; end if;
    return out || jsonb_build_object('percent', pc->'percent', 'label',
      case when m = 'entity_cash' then 'خصم الجهة' when m = 'card' then 'كارت خصم' else 'خصم مباشر — ' || clinic_reception.entity_type_label(e.entity_type) end
      || ' — ' || e.name || ' ' || trim(to_char((pc->>'percent')::numeric, 'FM990.##')) || '٪ — رقم ' || left(card, 60));
  end if;

  select c.id into cid from public.contracting_entity_contracts c
   where c.entity_id = e.id and c.status = 'active' and (c.start_date is null or c.start_date <= p_day) and (c.end_date is null or c.end_date >= p_day)
   order by (coalesce(to_jsonb(c)->>'booking_billing_kind', 'insurer') = 'insurer') desc, c.start_date desc, c.id limit 1;
  if cid is null then raise exception 'عقد % مش متفعّل — كلّم الحسابات', e.name; end if;
  clm := clinic_reception.entity_money(p->>'payer_claim');
  if m = 'letter' then
    tot := clinic_reception.entity_money(p->>'payer_total');
    if tot is null or tot <= 0 then raise exception 'اكتب إجمالي الجواب'; end if;
    if clm is null or clm <= 0 then raise exception 'اكتب ما يتحمله المشروع'; end if;
    if clm > tot then raise exception 'ما يتحمله المشروع أكبر من إجمالي الجواب'; end if;
  else
    if not clinic_reception.is_consultation(p_service) then raise exception 'الكوبون للكشف بس'; end if;
    pr := clinic_reception.payer_price(cid, p_service, p_day);
    tot := coalesce((pr->>'price')::numeric, (select s.price from clinic_reception.services s where s.id = p_service));
    if clm is null or clm <= 0 then raise exception 'اكتب قيمة الكوبون'; end if;
    if clm > tot then raise exception 'قيمة الكوبون أكبر من سعر الكشف'; end if;
  end if;
  k := clinic_reception.entity_doc_key(card);
  if exists (select 1 from clinic_reception.entity_letters l join clinic_reception.appointments a on a.id = l.appointment_id
               left join clinic_reception.orders o on o.id = l.order_id
              where l.entity_id = e.id and l.mode = m and l.doc_key = k and l.dropped_at is null and l.appointment_id is distinct from p_appointment
                and a.status not in ('cancelled', 'no_show') and coalesce(o.status, 'ordered') <> 'cancelled') then
    raise exception '%', case when m = 'letter' then 'رقم الموافقة ده اتستخدم قبل كده' else 'رقم الكوبون ده اتستخدم قبل كده' end; end if;
  return out || jsonb_build_object('contract_id', cid, 'total', tot, 'claim', clm);
end $$;

-- ------------------------------------------------------------------------------------------------ writes
create function clinic_reception.entity_letter_drop(p_appointment uuid, p_order uuid, p_why text) returns void
language sql security definer set search_path = pg_catalog, public as $$
  update clinic_reception.entity_letters set dropped_at = now(), dropped_reason = p_why
   where appointment_id = p_appointment and dropped_at is null and (p_order is null or order_id = p_order or order_id is null) $$;

create function clinic_reception.entity_letter_add(p_workspace uuid, p_appointment uuid, p_order uuid, p_patient uuid, p_service uuid, c jsonb, p_me uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
declare lid uuid;
begin
  insert into clinic_reception.entity_letters(workspace_id, entity_id, contract_id, mode, doc_no, doc_key, valid_until, total, claim, patient_id, appointment_id, order_id, service_id, created_by)
  values (p_workspace, (c->>'entity_id')::uuid, (c->>'contract_id')::uuid, c->>'mode', c->>'card', clinic_reception.entity_doc_key(c->>'card'),
          (c->>'until')::date, (c->>'total')::numeric, (c->>'claim')::numeric, p_patient, p_appointment, p_order, p_service, p_me)
  returning id into lid;
  return lid;
end $$;

-- two desks typing the same number at once: one waits for the other, then sees it used
create function clinic_reception.entity_letter_lock(p jsonb) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p->>'payer_mode' in ('letter', 'coupon') then
    perform pg_advisory_xact_lock(hashtextextended('entity_letter:' || coalesce(p->>'payer_entity_id', '') || ':' || clinic_reception.entity_doc_key(p->>'payer_doc_no'), 0));
  end if;
end $$;

-- contract_patient_links allows one open link per patient: an existing link to another contract stays as it is
create function clinic_reception.entity_link_patient(p_patient uuid, p_contract uuid, p_member text, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_contract is null then return; end if;
  perform clinic_reception.payer_link_patient(p_patient, p_contract, p_member, p_me);
exception when unique_violation then null;
end $$;

create function clinic_reception.entity_mark_appointment(p_appointment uuid, c jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare claimed boolean := c->>'mode' in ('letter', 'coupon');
begin
  update clinic_reception.appointments set
      payer_kind = case when claimed then 'contract' else 'union' end, payer_mode = c->>'mode', payer_entity_id = (c->>'entity_id')::uuid,
      payer_entity_name = c->>'entity_name', payer_note = c->>'note', payer_pending = false,
      payer_claim = case when claimed then (c->>'claim')::numeric end, payer_doc_until = case when claimed then (c->>'until')::date end,
      payer_contract_id = case when claimed then (c->>'contract_id')::uuid end,
      payer_coupon_no = case when claimed then c->>'card' end, payer_auth_ref = case when claimed then c->>'card' end,
      payer_coverage_percent = case when claimed then round((c->>'claim')::numeric * 100 / (c->>'total')::numeric, 2) end,
      payer_proof_path = null, payer_price = case when claimed then (c->>'total')::numeric end, payer_by = p_me, payer_at = now(),
      discount_kind = case when claimed then discount_kind else 'entity' end,
      discount_percent = case when claimed then discount_percent else (c->>'percent')::numeric end,
      discount_org_type = case when claimed then discount_org_type else 'other' end,
      discount_org_name = case when claimed then discount_org_name else left(c->>'entity_name', 120) end,
      discount_card_no = case when claimed then discount_card_no else c->>'card' end,
      discount_card_expiry = case when claimed then discount_card_expiry else (c->>'until')::date end
   where id = p_appointment;
  -- the cash-back of a partner and the visits report of a contracted entity follow the contract link, as before
  if claimed then perform clinic_reception.entity_link_patient((select patient_id from clinic_reception.appointments where id = p_appointment), (c->>'contract_id')::uuid, c->>'card', p_me);
  elsif (select entity_kind from public.contracting_entities where id = (c->>'entity_id')::uuid) in ('cashback_partner', 'contracted') then
    perform clinic_reception.entity_link_patient((select patient_id from clinic_reception.appointments where id = p_appointment),
      (select k.id from public.contracting_entity_contracts k where k.entity_id = (c->>'entity_id')::uuid and k.status = 'active' order by k.start_date desc, k.id limit 1), c->>'card', p_me);
  end if;
end $$;

create function clinic_reception.entity_letter_release(p_workspace uuid, p_order text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare oid uuid; aid uuid;
begin
  begin oid := nullif(p_order, '')::uuid; exception when others then return; end;
  select v.appointment_id into aid from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
   where o.id = oid and o.workspace_id = p_workspace and o.status = 'ordered';
  if aid is null or not exists (select 1 from clinic_reception.entity_letters l where l.order_id = oid and l.dropped_at is null) then return; end if;
  update clinic_reception.entity_letters set dropped_at = now(), dropped_reason = 'طريقة الدفع اتغيّرت' where order_id = oid and dropped_at is null;
  update clinic_reception.appointments set payer_mode = null, payer_entity_id = null, payer_note = null where id = aid;
end $$;

-- another discount (or none) replaces the entity's: its marks go with it, whichever door changed it
create function clinic_reception.entity_marks_clear() returns trigger language plpgsql set search_path = pg_catalog as $$
begin
  if old.discount_kind = 'entity' and new.discount_kind is distinct from 'entity' and new.payer_mode in ('direct', 'card', 'entity_cash') and new.payer_mode = old.payer_mode then
    new.payer_mode := null; new.payer_entity_id := null; new.payer_note := null;
    if new.payer_kind = 'union' and new.payer_entity_name is not distinct from old.payer_entity_name then new.payer_kind := 'cash'; new.payer_entity_name := null; end if;
  end if;
  return new;
end $$;
create trigger entity_marks_clear before update of discount_kind on clinic_reception.appointments for each row execute function clinic_reception.entity_marks_clear();

-- a booked appointment
alter function clinic_reception.set_payer(uuid, uuid, jsonb, uuid) rename to set_payer_before_entity_kinds;
revoke all on function clinic_reception.set_payer_before_entity_kinds(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_payer(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- entity_kinds wrapper
declare ap clinic_reception.appointments%rowtype; c jsonb; d date; pr numeric;
begin
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace for update;
  if not found then raise exception 'الحجز مش موجود'; end if;
  if ap.status = 'booked' and (ap.payer_mode is not null or ap.discount_kind = 'entity') then   -- a new choice replaces the entity choice
    perform clinic_reception.entity_letter_drop(ap.id, null, 'طريقة الدفع اتغيّرت');
    if ap.discount_kind = 'entity' then perform clinic_reception.set_booking_discount(p_workspace, ap.id, jsonb_build_object('discount_kind', ''), p_me); end if;
    update clinic_reception.appointments set payer_mode = null, payer_entity_id = null, payer_note = null where id = ap.id;
  end if;
  if not (p ? 'payer_mode') or nullif(p->>'payer_mode', '') is null then
    return clinic_reception.set_payer_before_entity_kinds(p_workspace, p_appointment, p, p_me);
  end if;
  if ap.status <> 'booked' then raise exception 'طريقة الدفع بتتعدّل قبل وصول المريض — بعد الوصول من «⋯» في كارت الزيارة'; end if;
  if ap.package_id is not null then raise exception 'حجز الباكج بسعره المتعاقد عليه — طريقة الدفع كاش'; end if;
  d := (ap.starts_at at time zone 'Africa/Cairo')::date;
  perform clinic_reception.entity_letter_lock(p);
  c := clinic_reception.entity_payer_check(p, ap.service_id, d, ap.id);
  -- back to a clean cash booking first: drops a pending approval case and any other discount through the existing path
  perform clinic_reception.set_payer_before_entity_kinds(p_workspace, ap.id, jsonb_build_object('payer_kind', 'cash', 'discount_kind', ''), p_me);
  if c->>'mode' in ('letter', 'coupon') then
    perform clinic_reception.entity_letter_add(p_workspace, ap.id, null, ap.patient_id, ap.service_id, c, p_me);
    perform clinic_reception.entity_mark_appointment(ap.id, c, p_me);
    return jsonb_build_object('id', ap.id, 'payer_kind', 'contract', 'payer_mode', c->>'mode', 'price', c->'total', 'claim', c->'claim',
      'patient_share', ceil((c->>'total')::numeric - (c->>'claim')::numeric));
  end if;
  -- the existing discount path (offer line, package … refusals), then the entity's own percent
  perform clinic_reception.set_booking_discount(p_workspace, ap.id, jsonb_build_object('discount_kind', 'special', 'discount_reason', c->>'label',
    'discount_percent', least((c->>'percent')::numeric, 30)::text), p_me);
  perform clinic_reception.entity_mark_appointment(ap.id, c, p_me);
  select s.price into pr from clinic_reception.services s where s.id = ap.service_id;
  return jsonb_build_object('id', ap.id, 'payer_kind', 'union', 'payer_mode', c->>'mode', 'percent', c->'percent', 'price', pr,
    'patient_share', ceil(pr * (1 - (c->>'percent')::numeric / 100)));
end $$;

-- the quote of a letter / coupon line: price = the total, coverage = the exact entity part
alter function clinic_reception.payer_quote(uuid, uuid) rename to payer_quote_before_entity_kinds;
revoke all on function clinic_reception.payer_quote_before_entity_kinds(uuid, uuid) from public, anon, authenticated;
create function clinic_reception.payer_quote(p_order uuid, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- entity_kinds wrapper
declare o record; l clinic_reception.entity_letters%rowtype; eid uuid; ent text; ec clinic_reception.entity_contracts%rowtype; code text; ref text;
  d date := (now() at time zone 'Africa/Cairo')::date; cov numeric;
begin
  select ord.*, a.id ap_id, a.payer_mode, a.service_id ap_service into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id where ord.id = p_order;
  select * into l from clinic_reception.entity_letters x where x.appointment_id = o.ap_id and x.dropped_at is null
     and (x.order_id = p_order or (x.order_id is null and x.service_id = o.service_id)) order by (x.order_id = p_order) desc nulls last limit 1;
  if not found then
    if o.payer_mode is null then return clinic_reception.payer_quote_before_entity_kinds(p_order, p_me); end if;
    if o.payer_mode in ('letter', 'coupon') and o.service_id = o.ap_service then raise exception 'الجواب / الكوبون متسجل على خدمة تانية — راجع طريقة الدفع'; end if;
    return null;   -- another service of the visit, without a letter: the cash price
  end if;
  if l.valid_until < d then raise exception '% رقم % تاريخه عدّى — راجع طريقة الدفع قبل تسجيل الحضور', case when l.mode = 'letter' then 'جواب الموافقة' else 'الكوبون' end, l.doc_no; end if;
  if o.quantity <> 1 then raise exception 'الجواب / الكوبون لخدمة واحدة — خلي العدد 1'; end if;
  select e.name into ent from public.contracting_entities e where e.id = l.entity_id;
  select id into eid from clinic_reception.entities where workspace_id = o.workspace_id and contracting_entity_id = l.entity_id order by id limit 1;
  if eid is null then
    insert into clinic_reception.entities(workspace_id, name, kind, contracting_entity_id) values (o.workspace_id, ent, 'insurer', l.entity_id) returning id into eid;
  end if;
  code := coalesce(o.snapshot->>'code', (select s.code from clinic_reception.services s where s.id = o.service_id));
  ref := case when l.mode = 'letter' then 'جواب موافقة رقم ' else 'كوبون رقم ' end || l.doc_no;
  cov := l.claim * 100 / l.total;
  -- least(): «تنفيذ» compares with current_date, which is still yesterday just after midnight in Cairo when the server clock is UTC
  insert into clinic_reception.entity_contracts(workspace_id, entity_id, service_code, price, coverage, valid_from, valid_to, reference, terms, status, created_by, reviewed_by, external_contract_id)
    values (o.workspace_id, eid, code, l.total, round(cov, 2), least(d, current_date), coalesce(l.valid_until, d + 1), ref, ref || ' — ' || ent, 'active', p_me, p_me, l.contract_id)
    returning * into ec;
  insert into clinic_reception.order_quotes(order_id, workspace_id, contract_id, snapshot, authorization_ref, quoted_by, quoted_at)
    values (o.id, o.workspace_id, ec.id, to_jsonb(ec) || jsonb_build_object('coverage', cov, 'entity_id', eid, 'entity_name', ent, 'entity_kind', 'insurer',
              'coupon', l.doc_no, 'payer_mode', l.mode, 'letter_id', l.id, 'letter_total', l.total, 'letter_claim', l.claim), l.doc_no, p_me, now())
    on conflict (order_id) do update set contract_id = excluded.contract_id, snapshot = excluded.snapshot, authorization_ref = excluded.authorization_ref,
      quoted_by = excluded.quoted_by, quoted_at = now();
  update clinic_reception.orders set price = l.total, discount = 0 where id = o.id;
  update clinic_reception.entity_letters set order_id = o.id where id = l.id and order_id is null;
  return jsonb_build_object('order_id', o.id, 'price', l.total, 'coverage', round(cov, 2), 'claim', l.claim, 'patient_share', ceil(l.total - l.claim));
end $$;

-- the approved discount line of the entity on one order
create function clinic_reception.entity_order_discount(p_order uuid, p_percent numeric, p_label text, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype;
begin
  select * into o from clinic_reception.orders where id = p_order;
  if clinic_reception.order_is_offer(o.id) then return; end if;
  insert into clinic_reception.discount_requests(workspace_id, order_id, percent, reason, created_by, reviewed_by, status)
    values (o.workspace_id, o.id, p_percent, left('خصم الحجز: ' || p_label, 500), p_me, p_me, 'approved');
  update clinic_reception.orders set discount = p_percent, discount_label = left(p_label, 200) where id = o.id;
end $$;

-- arrival: re-checked on the visit day (card date, percent still active)
create function clinic_reception.entity_discount_arrival(p_order uuid, p_appointment uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ap clinic_reception.appointments%rowtype; pc jsonb; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  select * into o from clinic_reception.orders where id = p_order;
  select * into ap from clinic_reception.appointments where id = p_appointment;
  if ap.discount_card_expiry < d then raise exception 'كارنيه % منتهي — غيّر طريقة الدفع قبل تسجيل الحضور', ap.discount_org_name; end if;
  pc := clinic_reception.entity_percent(ap.payer_entity_id, o.service_id, d);
  if pc->>'percent' is null then raise exception 'خصم % مش متفعّل النهارده — غيّر طريقة الدفع قبل تسجيل الحضور', ap.discount_org_name; end if;
  update clinic_reception.appointments set discount_percent = (pc->>'percent')::numeric where id = ap.id and discount_percent is distinct from (pc->>'percent')::numeric;
  perform clinic_reception.entity_order_discount(o.id, (pc->>'percent')::numeric, clinic_reception.entity_line_label(ap.payer_mode, ap.discount_org_name, (pc->>'percent')::numeric, ap.discount_card_no), coalesce(ap.discount_by, ap.created_by));
end $$;
create function clinic_reception.entity_line_label(p_mode text, p_name text, p_pct numeric, p_card text) returns text language sql immutable set search_path = pg_catalog as $$
  select case p_mode when 'entity_cash' then 'خصم الجهة' when 'card' then 'كارت خصم' else 'خصم مباشر' end || ' — ' || p_name || ' ' || trim(to_char(p_pct, 'FM990.##')) || '٪ — رقم ' || p_card $$;

-- a service added later / «نفس خصم الزيارة»: the entity's percent for THIS service, not a copy of the first line's
alter function clinic_reception.apply_visit_discount(uuid, uuid, text) rename to apply_visit_discount_before_entity_kinds;
revoke all on function clinic_reception.apply_visit_discount_before_entity_kinds(uuid, uuid, text) from public, anon, authenticated;
create function clinic_reception.apply_visit_discount(p_order uuid, p_me uuid, p_prefix text default 'نفس خصم الزيارة: ') returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o clinic_reception.orders%rowtype; ap record; pc jsonb;
begin
  select * into o from clinic_reception.orders where id = p_order for update;
  select a.discount_kind, a.discount_org_name, a.discount_card_no, a.payer_entity_id, a.payer_mode into ap
    from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id where v.id = o.visit_id;
  if not found or ap.discount_kind is distinct from 'entity' then return clinic_reception.apply_visit_discount_before_entity_kinds(p_order, p_me, p_prefix); end if;
  if o.status <> 'ordered' or o.entitlement_id is not null or o.discount > 0 or o.price <= 0 or clinic_reception.order_is_offer(o.id)
     or exists (select 1 from clinic_reception.discount_requests dr where dr.order_id = o.id and dr.status in ('pending', 'approved'))
     or exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id)
     or clinic_reception.new_year_exceptional_on(o.id) then return null; end if;
  pc := clinic_reception.entity_percent(ap.payer_entity_id, o.service_id, (now() at time zone 'Africa/Cairo')::date);
  if pc->>'percent' is null then return null; end if;
  perform clinic_reception.entity_order_discount(o.id, (pc->>'percent')::numeric, clinic_reception.entity_line_label(ap.payer_mode, ap.discount_org_name, (pc->>'percent')::numeric, ap.discount_card_no), p_me);
  return (pc->>'percent')::numeric;
end $$;

-- after arrival, one «ordered» line
create function clinic_reception.entity_order_payer(p_workspace uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o record; ap clinic_reception.appointments%rowtype; c jsonb; out jsonb; d date := (now() at time zone 'Africa/Cairo')::date; oid uuid; other record; same boolean;
begin
  begin oid := nullif(p->>'order_id', '')::uuid; exception when others then oid := null; end;
  select ord.*, v.appointment_id into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
   where ord.id = oid and ord.workspace_id = p_workspace for update of ord;
  if not found then raise exception 'الخدمة مش موجودة'; end if;
  if o.status <> 'ordered' then raise exception 'طريقة الدفع بتتعدّل قبل تنفيذ الخدمة وتحصيلها بس'; end if;
  if o.entitlement_id is not null then raise exception 'خدمة الباكج بسعرها المتعاقد عليه — مينفعش عليها خصم'; end if;
  select * into ap from clinic_reception.appointments where id = o.appointment_id for update;
  perform clinic_reception.entity_letter_lock(p);
  c := clinic_reception.entity_payer_check(p, o.service_id, d, ap.id);
  if clinic_reception.new_year_exceptional_on(o.id) then raise exception 'الخدمة دي عليها خصم استثنائي أو تنازل طبيب — مفيش خصم تاني عليها'; end if;
  if c->>'mode' in ('letter', 'coupon') then
    if o.quantity <> 1 then raise exception 'الجواب / الكوبون لخدمة واحدة — خلي العدد 1'; end if;
    if ap.discount_kind is not null or exists (select 1 from clinic_reception.discount_requests dr join clinic_reception.orders o2 on o2.id = dr.order_id
                where o2.visit_id = o.visit_id and dr.status in ('pending', 'approved')) then
      raise exception 'الزيارة دي عليها خصم — مينفعش معاه تأمين / تعاقد'; end if;
    perform clinic_reception.approval_case_drop(ap.id, o.id, p_me, 'طريقة الدفع اتغيّرت');
    perform clinic_reception.entity_letter_drop(ap.id, o.id, 'طريقة الدفع اتغيّرت');
    perform clinic_reception.entity_letter_add(p_workspace, ap.id, o.id, ap.patient_id, o.service_id, c, p_me);
    perform clinic_reception.entity_mark_appointment(ap.id, c, p_me);
    return clinic_reception.payer_quote(o.id, p_me) || jsonb_build_object('payer_mode', c->>'mode');
  end if;
  if exists (select 1 from clinic_reception.order_quotes q where q.order_id = o.id) then
    raise exception 'الخدمة دي متسجلة بمطالبة على جهة — الغيها وضيفها تاني عشان تتحسب كاش'; end if;
  perform clinic_reception.approval_case_drop(ap.id, o.id, p_me, 'طريقة الدفع اتغيّرت');
  update clinic_reception.appointments set payer_pending = false where id = ap.id and payer_pending;
  out := clinic_reception.order_discount(p_workspace, o.id, jsonb_build_object('discount_kind', 'special', 'discount_reason', c->>'label',
    'discount_percent', least((c->>'percent')::numeric, 30)::text), p_me);
  update clinic_reception.discount_requests set reason = left('خصم الحجز: ' || (c->>'label'), 500), percent = (c->>'percent')::numeric, status = 'approved', reviewed_by = coalesce(reviewed_by, p_me)
   where order_id = o.id and status in ('pending', 'approved');
  perform clinic_reception.entity_mark_appointment(ap.id, c, p_me);
  update clinic_reception.orders set discount = (c->>'percent')::numeric, discount_label = left(c->>'label', 200) where id = o.id;
  -- the visit's other waiting services take this entity's percent too, as a booking discount does
  for other in select id from clinic_reception.orders where visit_id = o.visit_id and id <> o.id and status = 'ordered' order by created_at loop
    perform clinic_reception.apply_visit_discount(other.id, p_me);
  end loop;
  return out || jsonb_build_object('payer_mode', c->>'mode', 'percent', c->'percent', 'status', 'approved',
    'net', ceil(o.price * o.quantity * (1 - (c->>'percent')::numeric / 100)), 'patient_share', ceil(o.price * o.quantity * (1 - (c->>'percent')::numeric / 100)));
end $$;

do $$ begin
  alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_entity_kinds;
  alter function public.command_before_entity_kinds(uuid, text, jsonb, uuid) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.command_before_entity_kinds(uuid, text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- entity_kinds wrapper
declare me uuid; prev record; out jsonb;
begin
  if p_action = 'order_payer' and p_payload->>'payer_kind' = 'contract' and nullif(p_payload->>'payer_mode', '') is null then
    -- the older coverage-% path on a line that had a letter / coupon: the letter is released first (a refusal below undoes this)
    perform clinic_reception.access(p_workspace, 'book');
    perform clinic_reception.entity_letter_release(p_workspace, p_payload->>'order_id');
  end if;
  if p_action is distinct from 'order_payer' or nullif(p_payload->>'payer_mode', '') is null then
    return clinic_reception.command_before_entity_kinds(p_workspace, p_action, p_payload, p_token);
  end if;
  me := clinic_reception.access(p_workspace, 'book');
  if p_token is null then raise exception 'طلب غير صالح'; end if;
  perform 1 from clinic_reception.workspaces where id = p_workspace for update;
  select c.action, c.payload, c.response into prev from clinic_reception.commands c where c.workspace_id = p_workspace and c.actor_id = me and c.token = p_token;
  if found then
    if prev.action <> p_action or prev.payload is distinct from p_payload then raise exception 'مفتاح إعادة المحاولة مرتبط بطلب آخر'; end if;
    return prev.response; end if;
  out := clinic_reception.entity_order_payer(p_workspace, p_payload, me);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'order_payer', (p_payload->>'order_id')::uuid, p_payload || out);
  insert into clinic_reception.commands(workspace_id, actor_id, token, action, payload, response) values (p_workspace, me, p_token, p_action, p_payload, out);
  return out;
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

-- the two trigger bodies: one branch each, exact anchors; and the remembered card number (20261129220000) skips letter / coupon numbers
-- a function behind the read-only wall (20261218610000) is only a wrapper in public; its body is ro_inner.<same signature>, so that one is patched.
-- create or replace keeps its owner and grants, and the public wrapper is not touched.
do $$ declare r record; d text; n int; fn text; begin
  for r in select * from (values
    ('clinic_reception.booking_discount_apply()', $a$  if ap.discount_kind = 'offer' then$a$,
     $b$  if ap.discount_kind = 'entity' then perform clinic_reception.entity_discount_arrival(new.id, ap.id); return new; end if;
  if ap.discount_kind = 'offer' then$b$),
    ('clinic_reception.booking_discount_exclusive()', $a$when 'new_year' then 'رأس السنة'$a$, $b$when 'entity' then 'جهة (' || ap.discount_org_name || ')' when 'new_year' then 'رأس السنة'$b$),
    ('public.clinic_reception_payer_last_cards(uuid,uuid)', $a$ and a.payer_coverage_percent is not null$a$, $b$ and a.payer_coverage_percent is not null and a.payer_mode is null$b$),
    -- «الجهات»: a merged duplicate is one row, under the name that stays
    ('public.contracting_entities_overview_categories()', $a$on e.id = o.entity_id$a$, $b$on e.id = o.entity_id and e.merged_into is null$b$)) x(fn, a, b) loop
    fn := case when to_regprocedure(replace(r.fn, 'public.', 'ro_inner.')) is not null then replace(r.fn, 'public.', 'ro_inner.') else r.fn end;
    continue when to_regprocedure(fn) is null;
    d := pg_get_functiondef(fn::regprocedure);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة الربط في % موجودة % مرة', fn, n; end if;
    insert into clinic_reception.entity_kinds_saved_defs values (fn, d);
    execute replace(d, r.a, r.b);
    if r.fn like 'clinic_reception.%' then execute format('revoke all on function %s from public, anon, authenticated', r.fn); end if;
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ reads
-- the reception form: every entity it may pick for this service on this day (no patient data, no cash-back)
create function public.clinic_reception_entity_options(p_workspace uuid, p_service uuid default null, p_day date default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare d date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date); rows jsonb; cons boolean := p_service is not null and clinic_reception.is_consultation(p_service); base numeric;
begin
  perform clinic_reception.access(p_workspace, 'view');
  select s.price into base from clinic_reception.services s where s.id = p_service;
  select coalesce(jsonb_agg(x order by x->>'name'), '[]'::jsonb) into rows from (
    select jsonb_build_object('id', e.id, 'name', e.name, 'aliases', to_jsonb(e.entity_aliases), 'kind', e.entity_kind, 'type', e.entity_type,
             'type_label', clinic_reception.entity_type_label(e.entity_type), 'default_mode', e.reception_default_mode,
             'percent', case when p_service is not null then clinic_reception.entity_percent(e.id, p_service, d)->'percent' end,
             'reason', case when p_service is not null then clinic_reception.entity_percent(e.id, p_service, d)->'reason' end,
             'percents', (select coalesce(jsonb_agg(jsonb_build_object('scope', t.scope, 'percent', t.percent) order by t.scope), '[]'::jsonb) from clinic_reception.entity_discount_terms t
                            where t.entity_id = e.id and t.status = 'active' and d >= t.valid_from and (t.valid_to is null or d <= t.valid_to)),
             'contract_id', k.id, 'coupon_total', case when cons and k.id is not null then coalesce((clinic_reception.payer_price(k.id, p_service, d)->>'price')::numeric, base) end) x
      from public.contracting_entities e
      left join lateral (select c.id from public.contracting_entity_contracts c where e.entity_kind = 'contracted' and c.entity_id = e.id and c.status = 'active'
                            and (c.start_date is null or c.start_date <= d) and (c.end_date is null or c.end_date >= d)
                          order by (coalesce(to_jsonb(c)->>'booking_billing_kind', 'insurer') = 'insurer') desc, c.start_date desc, c.id limit 1) k on true
     where e.entity_kind in ('contracted', 'direct_discount', 'discount_card', 'cashback_partner') and e.merged_into is null
       and public.contracting_entity_in_scope(e.id)) q;
  return jsonb_build_object('ready', jsonb_array_length(rows) > 0, 'day', d, 'consultation', cons, 'entities', rows);
end $$;
revoke all on function public.clinic_reception_entity_options(uuid, uuid, date) from public, anon;
grant execute on function public.clinic_reception_entity_options(uuid, uuid, date) to authenticated;

-- ------------------------------------------------------------------------------------------------ the management screen
create function clinic_reception.entity_terms_can_decide(p_percent numeric) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('general_manager') or public.has_role('super_admin')
         or (p_percent <= 30 and public.has_role('financial_manager'))) $$;

create function public.contracting_entity_kinds() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare rows jsonb;
begin
  if not (public.can_manage_contracting_entities() or public.has_role('financial_manager') or public.has_role('accountant')) then
    raise exception 'الشاشة دي لإدارة التعاقدات والحسابات' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'name', e.name, 'aliases', to_jsonb(e.entity_aliases), 'kind', e.entity_kind, 'type', e.entity_type,
      'type_label', clinic_reception.entity_type_label(e.entity_type), 'default_mode', e.reception_default_mode,
      'merged_names', (select coalesce(jsonb_agg(m.name order by m.name), '[]'::jsonb) from public.contracting_entities m where m.merged_into = e.id),
      'contracts', (select coalesce(jsonb_agg(jsonb_build_object('status', c.status, 'start', c.start_date, 'end', c.end_date, 'discount', c.discount_percent, 'cashback', c.cashback_percent) order by (c.status = 'active') desc, c.start_date desc), '[]'::jsonb)
                      from public.contracting_entity_contracts c where c.entity_id = e.id),
      'terms', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'scope', t.scope, 'percent', t.percent, 'excluded', to_jsonb(t.excluded_service_codes), 'from', t.valid_from, 'to', t.valid_to,
                  'notes', t.notes, 'status', t.status, 'can_decide', t.status = 'pending' and clinic_reception.entity_terms_can_decide(t.percent)) order by t.scope, t.created_at desc), '[]'::jsonb)
                  from clinic_reception.entity_discount_terms t where t.entity_id = e.id and t.status in ('active', 'pending'))) order by e.name), '[]'::jsonb)
    into rows from public.contracting_entities e where e.merged_into is null and public.contracting_entity_in_scope(e.id);
  return jsonb_build_object('entities', rows, 'can_edit', public.can_manage_contracting_entities(),
    'services', (select coalesce(jsonb_agg(jsonb_build_object('code', x.code, 'name', x.name) order by x.name), '[]'::jsonb)
                   from (select distinct on (s.code) s.code, s.name from clinic_reception.services s join clinic_reception.workspaces w on w.id = s.workspace_id
                          where s.active and w.mode = 'live' order by s.code, s.name) x),
    'can_decide_30', clinic_reception.entity_terms_can_decide(30), 'can_decide_50', clinic_reception.entity_terms_can_decide(50));
end $$;
revoke all on function public.contracting_entity_kinds() from public, anon;
grant execute on function public.contracting_entity_kinds() to authenticated;

create function public.contracting_entity_kinds_command(p_action text, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); e public.contracting_entities%rowtype; t clinic_reception.entity_discount_terms%rowtype; eid uuid; pct numeric; f date; u date; nm text; ty text; sc text; codes text[]; st text; msg text; k text;
begin
  if me is null then raise exception 'سجّل دخولك' using errcode = '42501'; end if;
  if p_action in ('save_discount', 'close', 'reopen') and not public.can_manage_contracting_entities() then
    raise exception 'التعديل لإدارة التعاقدات والمدير العام' using errcode = '42501'; end if;
  begin eid := nullif(p_payload->>'id', '')::uuid; exception when others then eid := null; end;

  if p_action = 'save_discount' then
    pct := clinic_reception.entity_money(p_payload->>'percent'); sc := coalesce(nullif(p_payload->>'scope', ''), 'all');
    if pct is null or pct <= 0 then raise exception 'اكتب نسبة الخصم'; end if;
    if pct > 50 then raise exception 'أقصى نسبة خصم 50٪'; end if;
    if sc not in ('all', 'consultation', 'other') then raise exception 'راجع الخدمات'; end if;
    begin f := nullif(p_payload->>'from', '')::date; u := nullif(p_payload->>'to', '')::date; exception when others then raise exception 'راجع التواريخ'; end;
    if f is null then raise exception 'اكتب الخصم من إمتى'; end if;
    if u < f then raise exception 'تاريخ النهاية قبل البداية'; end if;
    select coalesce(array_agg(distinct x), '{}') into codes from jsonb_array_elements_text(coalesce(p_payload->'excluded', '[]'::jsonb)) x where btrim(x) <> '';
    if eid is null then
      nm := btrim(coalesce(p_payload->>'name', '')); ty := p_payload->>'type';
      if length(nm) < 2 then raise exception 'اكتب اسم الجهة'; end if;
      if coalesce(ty, '') not in ('union', 'club', 'nursery', 'school', 'center') then raise exception 'اختار نوع الجهة'; end if;
      if exists (select 1 from public.contracting_entities x where lower(btrim(x.name)) = lower(nm) or exists (select 1 from unnest(x.entity_aliases) a where lower(btrim(a)) = lower(nm))) then
        raise exception 'الجهة دي متسجلة قبل كده — افتحها وعدّل الخصم'; end if;
      insert into public.contracting_entities(name, entity_type, category, entity_kind, created_by) values (nm, ty, case when ty = 'union' then 'unions' else 'cash' end, 'direct_discount', me) returning * into e;
    else
      select * into e from public.contracting_entities where id = eid for update;
      if not found or not public.contracting_entity_in_scope(eid) then raise exception 'الجهة مش موجودة'; end if;
      if coalesce(e.entity_kind, 'closed') = 'closed' then raise exception 'الجهة دي مقفولة أو نوعها مش متحدد'; end if;
    end if;
    update clinic_reception.entity_discount_terms set status = 'replaced', decided_at = now(), decided_by = me where entity_id = e.id and scope = sc and status = 'pending';
    st := case when clinic_reception.entity_terms_can_decide(pct) then 'active' else 'pending' end;
    if st = 'active' then update clinic_reception.entity_discount_terms set status = 'replaced', decided_at = now(), decided_by = me where entity_id = e.id and scope = sc and status = 'active'; end if;
    insert into clinic_reception.entity_discount_terms(entity_id, scope, percent, excluded_service_codes, valid_from, valid_to, notes, status, created_by, decided_by, decided_at)
      values (e.id, sc, pct, codes, f, u, left(btrim(coalesce(p_payload->>'notes', '')), 500), st, me, case when st = 'active' then me end, case when st = 'active' then now() end) returning * into t;
    msg := 'خصم ' || trim(to_char(pct, 'FM990.##')) || '٪ — ' || case when st = 'active' then 'اتفعّل' else 'مستني اعتماد' end;
  elsif p_action in ('approve', 'reject', 'stop') then
    begin eid := nullif(p_payload->>'term_id', '')::uuid; exception when others then eid := null; end;
    select * into t from clinic_reception.entity_discount_terms where id = eid for update;
    if not found or not public.contracting_entity_in_scope(t.entity_id) then raise exception 'الخصم مش موجود'; end if;
    if t.status <> (case when p_action = 'stop' then 'active' else 'pending' end) then raise exception 'حالة الخصم اتغيّرت — حدّث الصفحة'; end if;
    if not clinic_reception.entity_terms_can_decide(t.percent) and not (p_action = 'stop' and public.has_role('financial_manager')) then
      raise exception '%', case when t.percent > 30 then 'خصم فوق 30٪ اعتماده للمدير العام أو السوبر أدمن' else 'الاعتماد للمدير المالي أو المدير العام' end using errcode = '42501'; end if;
    if p_action in ('reject', 'stop') and length(btrim(coalesce(p_payload->>'note', ''))) < 3 then raise exception 'اكتب السبب'; end if;
    st := case p_action when 'approve' then 'active' when 'reject' then 'rejected' else 'stopped' end;
    if st = 'active' then update clinic_reception.entity_discount_terms set status = 'replaced', decided_at = now(), decided_by = me where entity_id = t.entity_id and scope = t.scope and status = 'active'; end if;
    update clinic_reception.entity_discount_terms set status = st, decided_by = me, decided_at = now(), decision_note = nullif(left(btrim(coalesce(p_payload->>'note', '')), 300), '') where id = t.id;
    select * into e from public.contracting_entities where id = t.entity_id;
    msg := 'خصم ' || trim(to_char(t.percent, 'FM990.##')) || '٪ — ' || case st when 'active' then 'اتعتمد' when 'rejected' then 'اترفض' else 'اتوقف' end;
  elsif p_action in ('close', 'reopen') then
    select * into e from public.contracting_entities where id = eid for update;
    if not found or not public.contracting_entity_in_scope(eid) then raise exception 'الجهة مش موجودة'; end if;
    if p_action = 'close' then
      if e.entity_kind is null or e.entity_kind = 'closed' then raise exception 'الجهة دي مقفولة بالفعل'; end if;
      update public.contracting_entities set kind_before_close = entity_kind, entity_kind = 'closed' where id = e.id;
    else
      k := e.kind_before_close;
      if e.entity_kind is distinct from 'closed' or e.merged_into is not null or k is null then raise exception 'مينفعش ترجّع الجهة دي من هنا — كلّم الحسابات'; end if;
      update public.contracting_entities set entity_kind = k, kind_before_close = null where id = e.id;
    end if;
    st := p_action; msg := case when p_action = 'close' then 'الجهة اتقفلت' else 'الجهة رجعت' end;
  else raise exception 'إجراء غير معروف';
  end if;
  insert into public.contracting_entity_activities(entity_id, activity_type, summary, created_by) values (e.id, 'status_change', msg, me);
  return jsonb_build_object('entity_id', e.id, 'status', st, 'message', msg);
end $$;
revoke all on function public.contracting_entity_kinds_command(text, jsonb) from public, anon;
grant execute on function public.contracting_entity_kinds_command(text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ «للمراجعة النهاردة»
-- owner 2026-12-19: every request waiting for an approval reaches the one who may approve it in the orange inbox. Same rule as the command
-- (entity_terms_can_decide), same RPC. Wraps public.clinic_review_inbox (called first), read-only.
do $$ begin
  if to_regprocedure('public.clinic_review_inbox()') is not null and to_regnamespace('clinic_finance') is not null then
    alter function public.clinic_review_inbox() set schema clinic_finance;
    alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_entity_kinds;
    revoke all on function clinic_finance.review_inbox_before_entity_kinds() from public, anon, authenticated;
    execute $f$
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $b$
-- entity_kinds wrapper
declare r jsonb := clinic_finance.review_inbox_before_entity_kinds(); me uuid := public.my_admin_id(); x jsonb; n int; vis boolean := coalesce((r->>'visible')::boolean, false);
begin
  if me is null then return r; end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'entity_discount', 'kind', t.scope, 'id', t.id, 'entity', e.name, 'entity_type', clinic_reception.entity_type_label(e.entity_type),
             'percent', t.percent, 'excluded', cardinality(t.excluded_service_codes), 'from', t.valid_from, 'to', t.valid_to, 'by', (select a.name from public.admins a where a.id = t.created_by),
             'at', t.created_at, 'reason', nullif(t.notes, ''), 'amount', null, 'mine', not clinic_reception.entity_terms_can_decide(t.percent), 'approve_blocked', null, 'note_required', false,
             'rpc', 'contracting_entity_kinds_command', 'action', 'review') order by t.created_at), '[]'::jsonb)
      into x
      from clinic_reception.entity_discount_terms t join public.contracting_entities e on e.id = t.entity_id
     where t.status = 'pending' and e.entity_kind is distinct from 'closed' and public.contracting_entity_in_scope(e.id)
       and (clinic_reception.entity_terms_can_decide(t.percent) or vis and t.created_by = me);
    if jsonb_array_length(x) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(x) q where not (q->>'mine')::boolean;
    if not vis then
      r := jsonb_build_object('visible', true, 'narrow', true, 'can_review', false, 'requests', '[]'::jsonb, 'shifts', '[]'::jsonb, 'handovers', '[]'::jsonb,
                              'open_shifts', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0));
    end if;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $b$ $f$;
    revoke all on function public.clinic_review_inbox() from public, anon;
    grant execute on function public.clinic_review_inbox() to authenticated;
  end if;
end $$;

-- all revoked in the loop below:
-- grant-decision: clinic_reception.entity_percent
-- grant-decision: clinic_reception.entity_payer_check
-- grant-decision: clinic_reception.entity_letter_drop
-- grant-decision: clinic_reception.entity_letter_add
-- grant-decision: clinic_reception.entity_letter_lock
-- grant-decision: clinic_reception.entity_link_patient
-- grant-decision: clinic_reception.entity_mark_appointment
-- grant-decision: clinic_reception.entity_letter_release
-- grant-decision: clinic_reception.set_payer
-- grant-decision: clinic_reception.payer_quote
-- grant-decision: clinic_reception.entity_order_discount
-- grant-decision: clinic_reception.entity_discount_arrival
-- grant-decision: clinic_reception.apply_visit_discount
-- grant-decision: clinic_reception.entity_order_payer
-- grant-decision: clinic_reception.entity_terms_can_decide
do $$ declare f regprocedure; begin
  for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'clinic_reception'
     and (p.proname like 'entity\_%' or p.proname in ('set_payer', 'payer_quote', 'apply_visit_discount')) and p.prokind = 'f' loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
  end loop;
end $$;
-- <<< body <<<

-- every check in its own block: a failure is reported as «NN … | f | message» and the next check still runs
do $post$
declare ws uuid := pg_temp.ek_u('ws'); cons uuid := pg_temp.ek_u('cons'); other uuid := pg_temp.ek_u('other'); day date := (pg_temp.ek_v('t0')::timestamptz at time zone 'Africa/Cairo')::date;
  sfx text := left(gen_random_uuid()::text, 6); r jsonb; r2 jsonb; ap record; ord record; a uuid; b uuid; o uuid; dd uuid; cc uuid; am uuid; ins uuid; neg uuid; con uuid; price numeric;
begin
  r := pg_temp.ek_q('r', format('select public.clinic_reception_entity_options(%L::uuid, %L::uuid, %L::date)', ws, cons, day));
  insert into ek_res(chk, ok, detail) values ('01 no entity has a kind yet → ready = false, the screens stay as today', r->>'error' is null and (r->>'ready')::boolean = false and not exists (select 1 from public.contracting_entities where entity_kind is not null), coalesce(r->>'error', r->>'ready'));
  -- management: the super admin adds a direct discount; reception cannot
  r := pg_temp.ek_q('r', format('select public.contracting_entity_kinds_command(%L, %L::jsonb)', 'save_discount', jsonb_build_object('name', 'نقابة تجربة ' || sfx, 'type', 'union', 'percent', '30', 'from', day - 6)::text));
  insert into ek_res(chk, ok, detail) values ('02 reception cannot add a discount', r->>'error' like '%لإدارة التعاقدات%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.ek_q('s', format('select public.contracting_entity_kinds_command(%L, %L::jsonb)', 'save_discount', jsonb_build_object('name', 'نقابة تجربة ' || sfx, 'type', 'union', 'percent', '60', 'from', day)::text));
  insert into ek_res(chk, ok, detail) values ('03 above 50 % refused', r->>'error' like '%أقصى نسبة%', coalesce(r->>'error', 'accepted?!'));
  r := pg_temp.ek_q('s', format('select public.contracting_entity_kinds_command(%L, %L::jsonb)', 'save_discount', jsonb_build_object('name', 'نقابة تجربة ' || sfx, 'type', 'union', 'percent', '30', 'from', day - 6)::text));
  dd := (r->>'entity_id')::uuid;
  insert into ek_res(chk, ok, detail) values ('04 super admin adds a direct discount 30 %: active', r->>'error' is null and r->>'status' = 'active', coalesce(r->>'error', r->>'status'));
  r := pg_temp.ek_q('s', 'select public.contracting_entity_kinds()');
  insert into ek_res(chk, ok, detail) values ('05 the management list reads every entity', r->>'error' is null and jsonb_array_length(r->'entities') > 0 and jsonb_array_length(r->'services') > 0, coalesce(r->>'error', jsonb_array_length(r->'entities') || ' entities'));
  begin
    insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('كارت تجربة ' || sfx, 'other', 'cash', 'discount_card') returning id into cc;
    insert into public.contracting_entities(name, entity_type, category, entity_kind, reception_default_mode) values ('نقابة تعاقد تجربة ' || sfx, 'union', 'unions', 'contracted', 'entity_cash') returning id into am;
    insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('شركة تفاوض تجربة ' || sfx, 'other', 'insurance', 'contracted') returning id into neg;
    insert into clinic_reception.entity_discount_terms(entity_id, scope, percent, valid_from, status) values (cc, 'all', 20, day - 6, 'active'), (am, 'consultation', 50, day - 6, 'active'), (am, 'other', 30, day - 6, 'active');
    -- the letter / coupon entity needs an ACTIVE contract: the activation gate (role + documents) belongs to another feature, so the row is set directly as postgres
    insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('شركة تأمين تجربة ' || sfx, 'other', 'insurance', 'contracted') returning id into ins;
    perform pg_temp.ek_as('s');
    insert into public.contracting_entity_contracts(entity_id, status, start_date) values (ins, 'active', day - 6) returning id into con;
    insert into ek_res(chk, ok, detail) values ('06 throwaway card / contracted / insurer with an active contract', con is not null, 'ok');
  exception when others then insert into ek_res(chk, ok, detail) values ('06 throwaway entities', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  r := pg_temp.ek_q('r', format('select public.clinic_reception_entity_options(%L::uuid, %L::uuid, %L::date)', ws, cons, day));
  insert into ek_res(chk, ok, detail) values ('07 reception options on the consultation: 30 / 20 / 50, the insurer has its contract',
    r->>'error' is null and (r->>'ready')::boolean and (select jsonb_object_agg(e->>'id', e->'percent') from jsonb_array_elements(r->'entities') e) @> jsonb_build_object(dd::text, 30, cc::text, 20, am::text, 50)
    and exists (select 1 from jsonb_array_elements(r->'entities') e where e->>'id' = ins::text and e->>'contract_id' = con::text), coalesce(r->>'error', jsonb_array_length(r->'entities') || ' entities'));
  -- direct discount
  begin
    a := pg_temp.ek_book(cons, 0);
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'union', 'payer_mode', 'direct', 'payer_entity_id', dd, 'payer_member_no', 'EK-1', 'discount_percent', '90'));
    select * into ap from clinic_reception.appointments where id = a;
    insert into ek_res(chk, ok, detail) values ('08 direct discount: the ENTITY''s 30 % (client sent 90)', r->>'error' is null and ap.payer_mode = 'direct' and ap.discount_kind = 'entity' and ap.discount_percent = 30, coalesce(r->>'error', 'saved'));
    o := pg_temp.ek_arrive(a);
    insert into ek_res(chk, ok, detail) values ('09 after arrival the line has the 30 %', (select x.discount = 30 from clinic_reception.orders x where x.id = o), (select 'discount ' || x.discount from clinic_reception.orders x where x.id = o));
  exception when others then insert into ek_res(chk, ok, detail) values ('08-09 direct', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  begin
    a := pg_temp.ek_book(other, 1);
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'union', 'payer_mode', 'card', 'payer_entity_id', cc, 'payer_member_no', 'EK-2'));
    insert into ek_res(chk, ok, detail) values ('10 discount card 20 %', r->>'error' is null and (select x.discount_percent = 20 and x.payer_mode = 'card' from clinic_reception.appointments x where x.id = a), coalesce(r->>'error', 'saved'));
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'union', 'payer_mode', 'direct', 'payer_entity_id', cc, 'payer_member_no', 'EK-2'));
    r2 := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'union', 'payer_mode', 'card', 'payer_entity_id', cc, 'payer_member_no', 'EK-2', 'payer_member_until', day - 1));
    insert into ek_res(chk, ok, detail) values ('11 the wrong way, or an expired card: refused', r->>'error' like '%مش متاحة%' and r2->>'error' like '%منتهي%', coalesce(r->>'error', '?') || ' / ' || coalesce(r2->>'error', '?'));
  exception when others then insert into ek_res(chk, ok, detail) values ('10-11 card', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- cash with the entity's discount: per service
  begin
    a := pg_temp.ek_book(cons, 2); b := pg_temp.ek_book(other, 3);
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'contract', 'payer_mode', 'entity_cash', 'payer_entity_id', am, 'payer_member_no', 'EK-3'));
    r2 := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', b, 'payer_kind', 'contract', 'payer_mode', 'entity_cash', 'payer_entity_id', am, 'payer_member_no', 'EK-3'));
    insert into ek_res(chk, ok, detail) values ('12 cash with the entity''s discount: consultation 50 %, another service 30 %, no contract claim',
      coalesce(r->>'error', r2->>'error') is null and (select x.discount_percent = 50 and x.payer_kind = 'union' and x.payer_contract_id is null from clinic_reception.appointments x where x.id = a)
      and (select x.discount_percent = 30 from clinic_reception.appointments x where x.id = b), coalesce(r->>'error', r2->>'error', 'saved'));
  exception when others then insert into ek_res(chk, ok, detail) values ('12 entity cash', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- approval letter 360 = 180 + 180
  begin
    a := pg_temp.ek_book(cons, 4); b := pg_temp.ek_book(cons, 5);
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', ins, 'payer_doc_no', 'EK L-' || sfx, 'payer_valid_until', day + 5, 'payer_total', '360', 'payer_claim', '180'));
    select * into ap from clinic_reception.appointments where id = a;
    insert into ek_res(chk, ok, detail) values ('13 letter: total 360, the entity''s part 180 (50 %)', r->>'error' is null and ap.payer_mode = 'letter' and ap.payer_price = 360 and ap.payer_claim = 180 and ap.payer_coverage_percent = 50 and ap.payer_contract_id = con, coalesce(r->>'error', 'saved'));
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', b, 'payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', ins, 'payer_doc_no', 'ekl' || sfx, 'payer_valid_until', day + 5, 'payer_total', '360', 'payer_claim', '180'));
    insert into ek_res(chk, ok, detail) values ('14 the same approval number on another visit: refused', r->>'error' like '%اتستخدم قبل كده%', coalesce(r->>'error', 'accepted?!'));
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', b, 'payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', ins, 'payer_doc_no', 'EK-X' || sfx, 'payer_valid_until', day - 1, 'payer_total', '360', 'payer_claim', '180'));
    r2 := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', b, 'payer_kind', 'contract', 'payer_mode', 'letter', 'payer_entity_id', neg, 'payer_doc_no', 'EK-Y' || sfx, 'payer_valid_until', day + 1, 'payer_total', '360', 'payer_claim', '180'));
    insert into ek_res(chk, ok, detail) values ('15 an expired letter, or an entity without an active contract: refused', r->>'error' like '%تاريخها عدّى%' and r2->>'error' like '%مش متفعّل%', coalesce(r->>'error', '?') || ' / ' || coalesce(r2->>'error', '?'));
    o := pg_temp.ek_arrive(a);
    select x.price, x.discount into ord from clinic_reception.orders x where x.id = o;
    insert into ek_res(chk, ok, detail) values ('16 after arrival: line price 360, no discount, the letter tied to the line', ord.price = 360 and ord.discount = 0 and exists (select 1 from clinic_reception.entity_letters l where l.order_id = o and l.claim = 180 and l.dropped_at is null), 'price ' || ord.price);
  exception when others then insert into ek_res(chk, ok, detail) values ('13-16 letter', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- coupon
  begin
    a := pg_temp.ek_book(other, 6); b := pg_temp.ek_book(cons, 7);
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', a, 'payer_kind', 'contract', 'payer_mode', 'coupon', 'payer_entity_id', ins, 'payer_doc_no', 'EK-C' || sfx, 'payer_claim', '10'));
    r2 := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', b, 'payer_kind', 'contract', 'payer_mode', 'coupon', 'payer_entity_id', ins, 'payer_doc_no', 'EK-C' || sfx, 'payer_claim', '10'));
    insert into ek_res(chk, ok, detail) values ('17 coupon: consultation only, claim 10', r->>'error' like '%للكشف بس%' and r2->>'error' is null and (select x.payer_claim = 10 and x.payer_mode = 'coupon' from clinic_reception.appointments x where x.id = b), coalesce(r->>'error', '?') || ' / ' || coalesce(r2->>'error', 'saved'));
    r := pg_temp.ek_cmd('set_payer', jsonb_build_object('id', b, 'payer_kind', 'cash'));
    insert into ek_res(chk, ok, detail) values ('18 back to cash: no entity marks left, the coupon number is free', r->>'error' is null and (select x.payer_mode is null and x.payer_entity_id is null and x.discount_kind is null from clinic_reception.appointments x where x.id = b)
      and not exists (select 1 from clinic_reception.entity_letters l where l.appointment_id = b and l.dropped_at is null), coalesce(r->>'error', 'ok'));
  exception when others then insert into ek_res(chk, ok, detail) values ('17-18 coupon', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- after arrival, before collection
  begin
    a := pg_temp.ek_book(cons, 8); o := pg_temp.ek_arrive(a);
    r := pg_temp.ek_cmd('order_payer', jsonb_build_object('order_id', o, 'payer_kind', 'union', 'payer_mode', 'direct', 'payer_entity_id', dd, 'payer_member_no', 'EK-9'));
    insert into ek_res(chk, ok, detail) values ('19 on the visit, before collection: 30 % on the line', r->>'error' is null and (select x.discount = 30 from clinic_reception.orders x where x.id = o), coalesce(r->>'error', 'patient pays ' || (r->>'patient_share')));
  exception when others then insert into ek_res(chk, ok, detail) values ('19 order_payer', false, left(sqlstate || ' ' || sqlerrm, 200)); end;
  -- close → hidden from reception, never deleted
  r := pg_temp.ek_q('s', format('select public.contracting_entity_kinds_command(%L, %L::jsonb)', 'close', jsonb_build_object('id', dd)::text));
  r2 := pg_temp.ek_q('r', format('select public.clinic_reception_entity_options(%L::uuid, %L::uuid, %L::date)', ws, cons, day));
  insert into ek_res(chk, ok, detail) values ('20 a closed entity disappears from reception and stays in the table', r->>'error' is null and not exists (select 1 from jsonb_array_elements(r2->'entities') e where e->>'id' = dd::text) and exists (select 1 from public.contracting_entities where id = dd), coalesce(r->>'error', r2->>'error', 'ok'));
  -- nothing outside the fixture changed
  insert into ek_res(chk, ok, detail) values ('21 real entities, discounts and bookings unchanged',
    (select count(*) || ':' || md5(coalesce(string_agg(id::text || name || entity_type || category, '|' order by id), '')) from public.contracting_entities where id not in (dd, cc, am, neg, ins)) = pg_temp.ek_v('entities')
    and (select count(*) || ':' || coalesce(sum(x.discount), 0) from clinic_reception.orders x join clinic_reception.visits v on v.id = x.visit_id where x.discount > 0 and v.patient_id <> pg_temp.ek_u('pt')) = pg_temp.ek_v('orders_disc')
    and (select md5(coalesce(string_agg(x.id::text || coalesce(x.payer_kind, '') || coalesce(x.discount_kind, '') || coalesce(x.discount_percent, 0), '|' order by x.id), '')) from clinic_reception.appointments x where x.patient_id <> pg_temp.ek_u('pt')) = pg_temp.ek_v('ap_payer'), 'counts / hashes');
  insert into ek_res(chk, ok, detail) values ('22 grants: the 3 RPCs for authenticated only, helpers and tables private',
    has_function_privilege('authenticated', 'public.clinic_reception_entity_options(uuid,uuid,date)', 'execute') and has_function_privilege('authenticated', 'public.contracting_entity_kinds()', 'execute')
    and has_function_privilege('authenticated', 'public.contracting_entity_kinds_command(text,jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_reception_entity_options(uuid,uuid,date)', 'execute') and not has_function_privilege('anon', 'public.contracting_entity_kinds()', 'execute')
    and not has_function_privilege('anon', 'public.contracting_entity_kinds_command(text,jsonb)', 'execute')
    and not has_table_privilege('authenticated', 'clinic_reception.entity_discount_terms', 'select') and not has_table_privilege('authenticated', 'clinic_reception.entity_letters', 'select')
    and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'clinic_reception' and (p.proname like 'entity\_%' or p.proname like '%before\_entity\_kinds') and has_function_privilege('authenticated', p.oid, 'execute')), 'grants');
exception when others then perform set_config('role', 'postgres', true); insert into ek_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into ek_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 23, count(*) || ' rows' from ek_res;
select n, chk, ok, detail from ek_res order by n;
rollback;
