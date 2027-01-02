-- LIVE dry-run of 20270103410000_booking_documents — ONE transaction ending in ROLLBACK: nothing is kept, no message leaves. As postgres.
-- THROWAWAY rows only: seven staff (@invalid.test), three patients, their files (no real Drive id), two entities, one contract, bookings in a free window.
-- ONLY AFTER CLOSING: the new tables point at bookings, patient files, staff and entities, so writes to those wait until its rollback (a few seconds).
-- Every step goes through the RPC the screen will call, signed in as that person. Real rows are only read: the INFO rows print counts by type, no names.
begin;
set local lock_timeout = '3s';
-- >>> needs >>>
-- applied here too when they are not on the server yet (undone with the rest)
do $need$ begin if to_regclass('clinic_reception.booking_order_settings') is null then execute $file$
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'مكونات الاستقبال غير موجودة'; end if;
  if to_regclass('clinic_reception.booking_order_settings') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.booking_order_settings(
  id boolean primary key default true check (id),
  is_on boolean not null default false,
  only_users uuid[] default '{}',                            -- '{}' = nobody, null = everyone
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (not is_on or only_users is null or cardinality(only_users) > 0)
);
insert into clinic_reception.booking_order_settings default values;
alter table clinic_reception.booking_order_settings enable row level security;
revoke all on clinic_reception.booking_order_settings from public, anon, authenticated;

-- is the person signed in one of them? (an import has nobody signed in: only «everyone» covers it)
create function clinic_reception.booking_switch_mine(p_users uuid[]) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_users is null or coalesce(public.my_admin_id() = any(p_users), false) $$;
revoke all on function clinic_reception.booking_switch_mine(uuid[]) from public, anon, authenticated;

-- who a switch opens for, from what the owner sent. Never by silence: names, or «everyone» in so many words
create function clinic_reception.booking_switch_users(p jsonb) returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare u uuid[];
begin
  if p ? 'only_users' then
    if jsonb_typeof(p->'only_users') is distinct from 'array' or p->>'everyone' = 'true' then raise exception 'اختار موظف بالاسم أو «الكل»، مش الاتنين'; end if;
    begin select array_agg(distinct x::uuid) into u from jsonb_array_elements_text(p->'only_users') x; exception when invalid_text_representation then raise exception 'رقم الحساب غير صالح'; end;
    if u is null then raise exception 'اختار موظف واحد على الأقل'; end if;
    if (select count(*) from public.admins a where a.id = any(u) and a.active) <> cardinality(u) then raise exception 'فيه حساب مش موجود أو موقوف'; end if;
    return u;
  end if;
  if p->>'everyone' is distinct from 'true' then raise exception 'اختار موظف بالاسم أو «الكل»'; end if;
  return null;
end $$;
revoke all on function clinic_reception.booking_switch_users(jsonb) from public, anon, authenticated;

create function public.clinic_reception_booking_switches(p_workspace uuid, p_action text default 'mine', p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); u uuid[]; docs text := 'off'; mix text := 'off'; yes boolean;
begin
  me := clinic_reception.access(p_workspace, 'view');
  if p_action = 'mine' then
    if to_regprocedure('clinic_reception.booking_documents_shown(uuid)') is not null then execute 'select clinic_reception.booking_documents_shown($1)' into docs using p_workspace; end if;
    if to_regprocedure('clinic_reception.booking_mix_mode()') is not null then execute 'select clinic_reception.booking_mix_mode()' into mix; end if;
    return jsonb_build_object('order', (select s.is_on and clinic_reception.booking_switch_mine(s.only_users) from clinic_reception.booking_order_settings s),
      'documents', coalesce(docs, 'off'), 'mix', coalesce(mix, 'off'));
  elsif p_action = 'order' then
    if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
    if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
    if p ? 'on' then
      if p->>'on' not in ('true', 'false') then raise exception 'اختار: مفتوح أو مقفول'; end if;
      yes := (p->>'on')::boolean;
      u := case when yes then clinic_reception.booking_switch_users(p) else '{}'::uuid[] end;
      update clinic_reception.booking_order_settings set is_on = yes, only_users = u, updated_by = me, updated_at = now();
      insert into clinic_reception.audit(workspace_id, actor_id, action, detail) values (p_workspace, me, 'booking_order_setting', jsonb_build_object('on', yes, 'everyone', yes and u is null, 'only_users', to_jsonb(u)));
    end if;
    return (select jsonb_build_object('on', s.is_on, 'everyone', s.is_on and s.only_users is null, 'only_users', to_jsonb(s.only_users)) from clinic_reception.booking_order_settings s);
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_reception_booking_switches(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_switches(uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
$file$; end if; end $need$;
-- <<< needs <<<
set local statement_timeout = '60s';
create temp table bd_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table bd_ctx(k text primary key, v text) on commit drop;
create temp table bd_real on commit drop as select 'f' k, count(*) c, coalesce(sum(hashtext(f::text)::bigint), 0) h from public.patient_files f
  union all select 'a', count(*), coalesce(sum(hashtext(a::text)::bigint), 0) from clinic_reception.appointments a;
create temp table bd_defs on commit drop as select p.oid, md5(pg_get_functiondef(p.oid)) d, p.proacl::text a from pg_proc p join pg_namespace s on s.oid = p.pronamespace
  where s.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f';
create function pg_temp.g(k text) returns text language sql as $f$ select v from bd_ctx where bd_ctx.k = $1 $f$;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into bd_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
-- one call signed in as a throwaway person; an error comes back as {"error": …}
create function pg_temp.rpc(p_who text, p_sql text, p_a text, p_b jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb; home text := current_user; h text; begin
  select user_id::text into u from public.admins where id = pg_temp.g(p_who)::uuid;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_a, p_b; exception when others then get stacked diagnostics h = pg_exception_hint; v := jsonb_build_object('error', sqlerrm, 'code', sqlstate, 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.docs(p_who text, p_ap uuid) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.clinic_reception_booking_documents(%L, $1::uuid)', pg_temp.g('ws')), p_ap::text, null) $f$;
create function pg_temp.cmd(p_who text, p_action text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.clinic_reception_booking_documents_command(%L, $1, $2)', pg_temp.g('ws')), p_action, p) $f$;
create function pg_temp.miss(p_ap uuid) returns text language plpgsql as $f$ begin return coalesce((select string_agg(x, ',') from jsonb_array_elements_text(clinic_reception.booking_documents_state(p_ap)->'missing') x), ''); end $f$;
create function pg_temp.file(p_patient text, p_cat text, p_label text, p_status text default 'pending', p_sum text default null) returns uuid language plpgsql as $f$
declare i uuid; begin
  insert into public.patient_files(patient_id, category, drive_file_id, file_name, other_description, review_status, checksum, uploaded_by)
    values (pg_temp.g(p_patient)::uuid, p_cat, 'dry-run-' || gen_random_uuid(), 'dry-run.jpg', p_label, p_status, coalesce(p_sum, gen_random_uuid()::text), pg_temp.g('desk')::uuid) returning id into i;
  return i; end $f$;
-- a booking of the throwaway patient, paid the way p says (columns of the appointment)
create function pg_temp.book(p_patient text, p jsonb default '{}') returns uuid language plpgsql as $f$
declare a uuid; k int; t timestamptz; begin
  update bd_ctx set v = (v::int + 1)::text where bd_ctx.k = 'n' returning v::int into k; t := pg_temp.g('t0')::timestamptz + k * interval '20 minutes';
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.g('ws')::uuid, pg_temp.g(p_patient)::uuid, pg_temp.g('prov')::uuid, pg_temp.g(coalesce(p->>'svc', 'svc'))::uuid, t, t + interval '10 minutes', 'booked', pg_temp.g('desk')::uuid) returning id into a;
  update clinic_reception.appointments set payer_kind = coalesce(p->>'kind', 'cash'), payer_mode = p->>'mode', payer_pending = coalesce((p->>'pending')::boolean, false), payer_coverage_percent = (p->>'cov')::numeric,
         payer_entity_id = pg_temp.g(p->>'ent')::uuid, payer_contract_id = case when p->>'kind' = 'contract' then pg_temp.g('con')::uuid end, payer_proof_path = p->>'proof', payer_by = pg_temp.g('desk')::uuid, payer_at = now() where id = a;
  return a; end $f$;
create function pg_temp.arrive(p_who text, p_ap uuid, p_tok uuid default gen_random_uuid()) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.clinic_reception_command(%L, $1, $2, %L)', pg_temp.g('ws'), p_tok), 'arrive', jsonb_build_object('id', p_ap, 'confirm_overlap', true)) $f$;
create function pg_temp.stat(p_ap uuid) returns text language sql as $f$ select status from clinic_reception.appointments where id = p_ap $f$;
do $pre$
declare w uuid; pv uuid; t timestamptz; sfx text := left(gen_random_uuid()::text, 6); r text; u uuid; i uuid; boss uuid; e uuid; c uuid; s clinic_reception.services%rowtype; k text;
begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select id into pv from clinic_reception.providers where workspace_id = w and active order by id limit 1;
  select x into t from generate_series(date_trunc('hour', now()) + interval '30 days', date_trunc('hour', now()) + interval '60 days', interval '1 hour') x
   where extract(hour from x at time zone 'Africa/Cairo') = 8 and not exists (select 1 from clinic_reception.appointments a where a.provider_id = pv and a.starts_at < x + interval '13 hours' and a.ends_at > x - interval '30 minutes') order by x limit 1;
  insert into bd_ctx values ('ws', w), ('prov', pv), ('t0', t), ('n', '-1');
  foreach k in array array['desk:reception', 'nurse:nursing', 'boss:general_manager', 'boss2:general_manager', 'root:super_admin', 'other:designer', 'sup:system_supervisor'] loop
    r := split_part(k, ':', 2); u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'bd-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'bd-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k, case when r = 'system_supervisor' then 'reception' else r end, true) returning id into i;
    if r = 'system_supervisor' then   -- his one entity first, then the role (20270103530000 refuses the role without it; before that file the order does not matter)
      if to_regclass('public.admin_branches') is not null then
        execute 'delete from public.admin_branches where admin_id = $1' using i;
        execute 'insert into public.admin_branches(admin_id, branch_id) select $1, coalesce(x.branch_id, public.default_branch_id()) from clinic_reception.workspaces x where x.id = $2' using i, w;
      end if;
      -- a role is changed by a signed-in super admin only: the throwaway one made above
      perform set_config('request.jwt.claims', jsonb_build_object('sub', x.user_id, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', x.user_id::text, true) from public.admins x where x.id = pg_temp.g('root')::uuid;
      update public.admins set role = r where id = i;
      perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
    end if;
    insert into bd_ctx values (split_part(k, ':', 1), i);
  end loop;
  foreach k in array array['adult', 'child', 'filekid'] loop
    insert into public.patients(full_name, phone, age, created_by) values ('مريض تجربة تراجع ' || case k when 'adult' then 'أول' when 'child' then 'تاني' else 'تالت' end, '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), case k when 'filekid' then 12 else 30 end, pg_temp.g('desk')::uuid) returning id into i;
    insert into bd_ctx values (k || '_file', i);
    insert into clinic_reception.patients(workspace_id, patient_id, file_no, name, phone, birth_date, created_by) values (w, i, 'ZZ-BD-' || k || sfx, 'تجربة — يتلغي', '',
      case k when 'adult' then date '1990-01-01' when 'child' then (t at time zone 'Africa/Cairo')::date - 3650 end, pg_temp.g('desk')::uuid) returning id into i;
    insert into bd_ctx values (k, i);
  end loop;
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('جهة تجربة أ ' || sfx, 'other', 'insurance', 'contracted') returning id into e;
  insert into public.contracting_entity_contracts(entity_id, status, start_date) values (e, 'active', current_date - 6) returning id into c;
  insert into bd_ctx values ('entA', e), ('con', c);
  insert into public.contracting_entities(name, entity_type, category, entity_kind) values ('جهة تجربة ب ' || sfx, 'other', 'insurance', 'contracted') returning id into e;
  insert into bd_ctx values ('entB', e);
  select x.* into s from clinic_reception.services x where x.workspace_id = w and x.active and x.price >= 100 and not coalesce(x.placeholder, false) order by x.price, x.id limit 1;
  foreach k in array array['svc:خدمة تجربة', 'cons:كشف تجربة'] loop
    s.id := gen_random_uuid(); s.code := 'ZZ-BD-' || split_part(k, ':', 1); s.name := split_part(k, ':', 2); s.version := 1; s.price := 500; s.pricing_service_id := null; s.pricing_evidence := '{}'; s.requires_device := false;
    insert into clinic_reception.services select s.*; insert into bd_ctx values (split_part(k, ':', 1), s.id);
  end loop;
  perform pg_temp.say(0, 'fixture ready', w is not null and pv is not null and t is not null and s.id is not null);
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('public.patient_files') is null or to_regclass('clinic_reception.entity_letters') is null or to_regclass('public.contracting_entity_contracts') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.is_consultation(uuid)') is null
     or to_regprocedure('clinic_reception.booking_switch_mine(uuid[])') is null or to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.ro_shape(text,jsonb)') is null or to_regprocedure('public.ro_is_sup_user()') is null then
    raise exception 'مكونات الحجز أو ملفات المرضى غير موجودة — طبّق 20270103400000 الأول'; end if;
  if to_regclass('clinic_reception.booking_documents') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.booking_mix_settings') is not null then raise exception 'الملف ده قبل 20270103420000 — ارجع عنه الأول'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ tables
create table clinic_reception.booking_documents(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  file_id uuid not null references public.patient_files(id) on delete cascade,
  doc_type text not null check (doc_type in ('national_id', 'birth_certificate', 'coverage_card', 'approval_letter', 'coupon')),
  entity_id uuid references public.contracting_entities(id),
  card_expiry date,
  linked_by uuid not null references public.admins(id),
  linked_at timestamptz not null default now(),
  unlinked_by uuid references public.admins(id),
  unlinked_at timestamptz,
  unlink_reason text,
  check (doc_type = 'coverage_card' or card_expiry is null),
  check ((doc_type in ('national_id', 'birth_certificate')) = (entity_id is null)),
  check ((unlinked_at is null and unlinked_by is null and unlink_reason is null) or (unlinked_at is not null and unlinked_by is not null and length(btrim(unlink_reason)) >= 3))
);
create unique index booking_documents_one on clinic_reception.booking_documents(appointment_id, doc_type, file_id) where unlinked_at is null;
create index booking_documents_file on clinic_reception.booking_documents(file_id) where unlinked_at is null;

create table clinic_reception.booking_document_exceptions(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  need_key text not null,                 -- the payer it was asked for; another payer needs a new exception
  missing text[] not null check (cardinality(missing) > 0),
  status text not null default 'pending' check (status in ('pending', 'allowed', 'refused', 'replaced')),
  asked_by uuid not null references public.admins(id),
  asked_at timestamptz not null default now(),
  ask_reason text not null check (length(btrim(ask_reason)) >= 5),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  decide_reason text,
  check (decided_by is distinct from asked_by),
  check (status not in ('allowed', 'refused') or (decided_by is not null and decided_at is not null and length(btrim(coalesce(decide_reason, ''))) >= 5))
);
create unique index booking_document_exceptions_one on clinic_reception.booking_document_exceptions(appointment_id) where status = 'pending';
create index booking_document_exceptions_booking on clinic_reception.booking_document_exceptions(appointment_id, asked_at desc);
create index booking_document_exceptions_waiting on clinic_reception.booking_document_exceptions(workspace_id) where status = 'pending';

create table clinic_reception.booking_document_settings(
  id boolean primary key default true check (id),
  mode text not null default 'off' check (mode in ('off', 'warn', 'refuse')),
  starts_on date,                                            -- bookings whose visit day is on or after it
  only_users uuid[] default '{}',                            -- whose arrivals: '{}' = nobody, null = everyone
  consult_needs_approval boolean not null default true,      -- the approval letter for a CONSULTATION paid the old contract way
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (mode = 'off' or starts_on is not null and (only_users is null or cardinality(only_users) > 0))
);
insert into clinic_reception.booking_document_settings default values;

alter table clinic_reception.booking_documents enable row level security;
alter table clinic_reception.booking_document_exceptions enable row level security;
alter table clinic_reception.booking_document_settings enable row level security;
revoke all on clinic_reception.booking_documents, clinic_reception.booking_document_exceptions, clinic_reception.booking_document_settings from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ small pieces
create function clinic_reception.booking_document_label(p_type text) returns text language sql immutable set search_path = pg_catalog as $$
  select case p_type when 'national_id' then 'صورة البطاقة' when 'birth_certificate' then 'شهادة الميلاد' when 'coverage_card' then 'كارنيه الجهة'
                     when 'approval_letter' then 'جواب الموافقة' when 'coupon' then 'صورة الكوبون' end $$;
revoke all on function clinic_reception.booking_document_label(text) from public, anon, authenticated;

create function clinic_reception.booking_document_labels(p_types text[]) returns text language sql immutable set search_path = pg_catalog as $$
  select string_agg(clinic_reception.booking_document_label(t), '، ' order by i) from unnest(p_types) with ordinality u(t, i) $$;
revoke all on function clinic_reception.booking_document_labels(text[]) from public, anon, authenticated;

-- a duplicate entity that was merged is the same entity as the one it went into
create function clinic_reception.booking_document_entity(p_entity uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(e.merged_into, e.id) from public.contracting_entities e where e.id = p_entity $$;
revoke all on function clinic_reception.booking_document_entity(uuid) from public, anon, authenticated;

-- whoever books (reception, customer service) or marks arrival (reception, nursing, doctor assistant, head nursing)
create function clinic_reception.booking_documents_writer(p_workspace uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  begin return clinic_reception.access(p_workspace, 'book'); exception when insufficient_privilege then null; end;
  return clinic_reception.access(p_workspace, 'execute');
end $$;
revoke all on function clinic_reception.booking_documents_writer(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ what the booking needs and what is missing
create function clinic_reception.booking_documents_state(p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ap clinic_reception.appointments%rowtype; pt clinic_reception.patients%rowtype; st clinic_reception.booking_document_settings%rowtype;
  d date; letter boolean; coupon boolean; ent uuid; ent_name text; reason text; needs text[] := '{}'; child boolean; age_known boolean := true; live boolean;
  t text; r record; item jsonb; items jsonb := '[]'; miss text[] := '{}'; k text; proof boolean; ok_ex boolean; active boolean; msg text;
begin
  select * into ap from clinic_reception.appointments where id = p_appointment;
  if not found then raise exception 'الحجز مش موجود'; end if;
  select * into st from clinic_reception.booking_document_settings;
  d := (ap.starts_at at time zone 'Africa/Cairo')::date;
  active := coalesce(st.mode <> 'off' and d >= st.starts_on and clinic_reception.booking_switch_mine(st.only_users), false);

  select coalesce(bool_or(l.mode = 'letter'), false), coalesce(bool_or(l.mode = 'coupon'), false), (array_agg(l.entity_id order by l.created_at desc, l.id))[1]
    into letter, coupon, ent from clinic_reception.entity_letters l where l.appointment_id = ap.id and l.dropped_at is null;
  letter := letter or coalesce(ap.payer_mode = 'letter', false); coupon := coupon or coalesce(ap.payer_mode = 'coupon', false);
  if letter or coupon then
    reason := case when letter then 'letter' else 'coupon' end;
    needs := array['identity', 'coverage_card'] || case when letter then array['approval_letter'] else '{}'::text[] end || case when coupon then array['coupon'] else '{}'::text[] end;
  elsif ap.package_id is not null then reason := 'package';
  elsif ap.payer_kind = 'contract' and ap.payer_pending then reason := 'waiting_approval'; needs := array['identity', 'coverage_card'];
  elsif ap.payer_kind = 'contract' and ap.payer_mode is null and ap.payer_coverage_percent > 0 then
    reason := 'contract'; needs := array['identity', 'coverage_card'];
    if st.consult_needs_approval or not clinic_reception.is_consultation(ap.service_id) then needs := needs || 'approval_letter'::text; end if;
  elsif ap.payer_mode in ('direct', 'card', 'entity_cash') then reason := 'entity_discount';
  elsif ap.payer_kind = 'contract' then reason := 'contract_no_share';
  else reason := 'cash'; end if;

  if cardinality(needs) > 0 then
    ent := clinic_reception.booking_document_entity(coalesce(ent, ap.payer_entity_id, (select c.entity_id from public.contracting_entity_contracts c where c.id = ap.payer_contract_id)));
    select e.name into ent_name from public.contracting_entities e where e.id = ent;
    select * into pt from clinic_reception.patients where id = ap.patient_id;
    if pt.birth_date is not null then child := pt.birth_date > (d - interval '16 years')::date;
    else select p.age < 16 into child from public.patients p where p.id = pt.patient_id; end if;
    age_known := child is not null;
    needs := array_replace(needs, 'identity', case when child then 'birth_certificate' else 'national_id' end);
    live := exists (select 1 from clinic_reception.workspaces w where w.id = ap.workspace_id and w.mode = 'live');

    foreach t in array needs loop
      -- the best link of this type: usable first, then this booking's own, then the newest
      select x.*, x.problem is null usable into r from (
        select l.id, l.file_id, l.card_expiry, l.linked_at, l.appointment_id = ap.id own, f.review_status,
               case when f.review_status = 'rejected' then 'rejected'
                    when t in ('coverage_card', 'approval_letter', 'coupon') and clinic_reception.booking_document_entity(l.entity_id) is distinct from ent then 'other_entity'
                    when t = 'coverage_card' and l.card_expiry < d then 'expired'
                    when t = 'coverage_card' and l.card_expiry is null and l.appointment_id <> ap.id then 'no_expiry' end problem
          from public.patient_files f join clinic_reception.booking_documents l on l.file_id = f.id and l.unlinked_at is null
         where f.patient_id = pt.patient_id and l.doc_type = t
           and (l.workspace_id = ap.workspace_id or live and exists (select 1 from clinic_reception.workspaces w where w.id = l.workspace_id and w.mode = 'live'))
           and (t not in ('approval_letter', 'coupon') or l.appointment_id = ap.id)) x
       order by (x.problem is null) desc, x.own desc, x.linked_at desc, x.id limit 1;
      item := jsonb_build_object('type', t, 'label', clinic_reception.booking_document_label(t), 'ok', coalesce(r.usable, false), 'state', case when r.usable then 'ok' else coalesce(r.problem, 'missing') end,
        'source', case when r.id is null then null when r.own then 'booking' else 'stored' end, 'link_id', r.id, 'file_id', r.file_id, 'review_status', r.review_status,
        'card_expiry', r.card_expiry, 'linked_at', r.linked_at);
      if t = 'approval_letter' and not coalesce(r.usable, false) and reason = 'contract' and length(coalesce(ap.payer_proof_path, '')) > 3 then
        proof := false;
        if to_regclass('storage.objects') is not null then
          execute 'select exists (select 1 from storage.objects o where o.bucket_id = ''booking-discount-cards'' and o.name = $1)' into proof using ap.payer_proof_path;
        end if;
        if proof then item := item || jsonb_build_object('ok', true, 'state', 'ok', 'source', 'payer_proof', 'link_id', null, 'file_id', null, 'review_status', null, 'linked_at', ap.payer_at); end if;
      end if;
      items := items || jsonb_build_array(item);
      if not (item->>'ok')::boolean then miss := miss || t; end if;
    end loop;
  end if;

  k := reason || ':' || coalesce(ent::text, '');
  ok_ex := cardinality(miss) > 0 and exists (select 1 from clinic_reception.booking_document_exceptions x
                                                 where x.appointment_id = ap.id and x.status = 'allowed' and x.need_key = k and x.missing @> miss);
  if cardinality(miss) > 0 then msg := 'ناقص: ' || clinic_reception.booking_document_labels(miss); end if;
  return jsonb_build_object('appointment_id', ap.id, 'visit_day', d, 'reason', reason, 'need_key', k, 'entity_id', ent, 'entity_name', ent_name,
    'required', items, 'missing', to_jsonb(miss), 'complete', cardinality(miss) = 0, 'excepted', ok_ex, 'message', msg,
    'age_known', age_known, 'archive_linked', cardinality(needs) = 0 or pt.patient_id is not null,
    'setting', jsonb_build_object('mode', coalesce(st.mode, 'off'), 'starts_on', st.starts_on, 'active', active),
    'arrival', case when cardinality(miss) = 0 or ok_ex or not active then 'ok' else st.mode end);
end $$;
revoke all on function clinic_reception.booking_documents_state(uuid) from public, anon, authenticated;

-- {arrival: ok | warn | refuse, missing, message}. While the setting is off it reads one row and leaves.
create function clinic_reception.booking_documents_arrival(p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s jsonb;
begin
  if not exists (select 1 from clinic_reception.booking_document_settings where mode <> 'off') then return jsonb_build_object('arrival', 'ok', 'missing', '[]'::jsonb, 'message', null); end if;
  s := clinic_reception.booking_documents_state(p_appointment);
  return jsonb_build_object('arrival', s->'arrival', 'missing', s->'missing', 'message', s->'message');
end $$;
revoke all on function clinic_reception.booking_documents_arrival(uuid) from public, anon, authenticated;

-- «تسجيل حضور»: null = go on · a text = go on and say it · refuse → the arrival stops here. Only a live booking that is still waiting: a repeated press gets its saved answer
create function clinic_reception.booking_documents_gate(p_workspace uuid, p_payload jsonb) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a uuid; s jsonb;
begin
  if not exists (select 1 from clinic_reception.booking_document_settings where mode <> 'off') then return null; end if;
  begin
    select x.id into a from clinic_reception.appointments x join clinic_reception.workspaces w on w.id = x.workspace_id and w.mode = 'live'
     where x.workspace_id = p_workspace and x.id = nullif(p_payload->>'id', '')::uuid and x.status = 'booked';
  exception when invalid_text_representation then return null; end;             -- the action itself says what is wrong
  if a is null then return null; end if;
  s := clinic_reception.booking_documents_arrival(a);
  if s->>'arrival' = 'refuse' then
    raise exception '% — ارفع المستندات من كارت الحجز في «المواعيد»، أو اطلب من هناك موافقة المدير على الحضور من غيرها', s->>'message' using hint = 'booking_documents';
  end if;
  return case when s->>'arrival' = 'warn' then s->>'message' end;
end $$;
revoke all on function clinic_reception.booking_documents_gate(uuid, jsonb) from public, anon, authenticated;

-- what the screen of the caller shows: off, warn or refuse. Whoever may allow an exception sees the papers too, so the named person's requests get an answer
create function clinic_reception.booking_documents_shown(p_workspace uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare st clinic_reception.booking_document_settings%rowtype;
begin
  select * into st from clinic_reception.booking_document_settings;
  if st.mode = 'off' or clinic_reception.booking_switch_mine(st.only_users) then return st.mode; end if;
  begin perform clinic_reception.access(p_workspace, 'review'); return st.mode; exception when insufficient_privilege then return 'off'; end;
end $$;
revoke all on function clinic_reception.booking_documents_shown(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the read
create function clinic_reception.booking_documents_read(p_workspace uuid, p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid; ap clinic_reception.appointments%rowtype; s jsonb; arch uuid; can_link boolean := true; can_review boolean := true; sup boolean := public.ro_is_sup_user(); ex jsonb; links jsonb; old jsonb;
begin
  me := clinic_reception.access(p_workspace, 'view');
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  s := clinic_reception.booking_documents_state(ap.id);
  begin perform clinic_reception.booking_documents_writer(p_workspace); exception when others then can_link := false; end;
  begin perform clinic_reception.access(p_workspace, 'review'); exception when others then can_review := false; end;
  select p.patient_id into arch from clinic_reception.patients p where p.id = ap.patient_id;

  select coalesce(jsonb_agg(jsonb_build_object('link_id', l.id, 'type', l.doc_type, 'label', clinic_reception.booking_document_label(l.doc_type), 'file_id', l.file_id,
           'review_status', f.review_status, 'card_expiry', l.card_expiry, 'linked_at', l.linked_at, 'linked_by_name', a.name) order by l.linked_at, l.id), '[]')
    into links from clinic_reception.booking_documents l join public.patient_files f on f.id = l.file_id left join public.admins a on a.id = l.linked_by
   where l.appointment_id = ap.id and l.unlinked_at is null;

  -- the patient's files nobody confirmed the type of yet: a guess from the upload screen's own label (never the free text itself), counted only after a link
  select coalesce(jsonb_agg(jsonb_build_object('file_id', y.id, 'category', y.category, 'guess', y.guess, 'guess_label', clinic_reception.booking_document_label(y.guess),
           'review_status', y.review_status, 'uploaded_at', y.uploaded_at) order by y.uploaded_at desc, y.id), '[]') into old
    from (select f.id, f.category, f.review_status, f.uploaded_at,
                 case when f.other_description like 'صورة شهادة ميلاد الطفل%' then 'birth_certificate' when f.other_description like 'صورة البطاقة%' then 'national_id'
                      when f.other_description like 'صورة كارنيه العلاج%' then 'coverage_card' when f.other_description like 'صورة الموافقة%' then 'approval_letter'
                      when f.other_description like 'صورة الكوبون%' then 'coupon' end guess
            from public.patient_files f
           where f.patient_id = arch and f.category in ('id_document', 'insurance') and f.review_status <> 'rejected'
             and not exists (select 1 from clinic_reception.booking_documents l where l.file_id = f.id and l.unlinked_at is null)
           order by f.uploaded_at desc, f.id limit 30) y;

  select jsonb_build_object('id', x.id, 'status', x.status, 'missing', to_jsonb(x.missing), 'missing_labels', clinic_reception.booking_document_labels(x.missing),
           'asked_by_name', a.name, 'asked_at', x.asked_at, 'ask_reason', x.ask_reason, 'decided_by_name', b.name, 'decided_at', x.decided_at, 'decide_reason', x.decide_reason,
           'covers_now', x.status = 'allowed' and x.need_key = s->>'need_key' and to_jsonb(x.missing) @> (s->'missing'))
    into ex from clinic_reception.booking_document_exceptions x left join public.admins a on a.id = x.asked_by left join public.admins b on b.id = x.decided_by
   where x.appointment_id = ap.id and x.status <> 'replaced' order by x.asked_at desc, x.id limit 1;

  return s || jsonb_build_object('links', links, 'unconfirmed', old, 'exception', ex, 'archive_patient_id', arch, 'can_link', can_link and not sup,
    'can_ask', can_link and not sup and ap.status = 'booked' and not (s->>'complete')::boolean and not (s->>'excepted')::boolean and coalesce(ex->>'status', '') <> 'pending',
    'can_decide', can_review and not sup and ap.status = 'booked' and coalesce(ex->>'status', '') = 'pending'
                  and not exists (select 1 from clinic_reception.booking_document_exceptions x where x.appointment_id = ap.id and x.asked_by = me));
end $$;
revoke all on function clinic_reception.booking_documents_read(uuid, uuid) from public, anon, authenticated;

create function public.clinic_reception_booking_documents(p_workspace uuid, p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return public.ro_shape('patients', clinic_reception.booking_documents_read(p_workspace, p_appointment)); end $$;
revoke all on function public.clinic_reception_booking_documents(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_booking_documents(uuid, uuid) to authenticated;

-- the exceptions waiting for a manager
create function public.clinic_reception_booking_documents_waiting(p_workspace uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid; v jsonb;
begin
  me := clinic_reception.access(p_workspace, 'review');
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'appointment_id', x.appointment_id, 'starts_at', ap.starts_at, 'patient', jsonb_build_object('name', p.name, 'file_no', p.file_no),
           'missing', to_jsonb(x.missing), 'missing_labels', clinic_reception.booking_document_labels(x.missing), 'asked_by_name', a.name, 'asked_at', x.asked_at, 'ask_reason', x.ask_reason,
           'can_decide', not public.ro_is_sup_user() and not exists (select 1 from clinic_reception.booking_document_exceptions y where y.appointment_id = x.appointment_id and y.asked_by = me))
           order by ap.starts_at, x.id), '[]') into v
    from clinic_reception.booking_document_exceptions x join clinic_reception.appointments ap on ap.id = x.appointment_id and ap.status = 'booked'
    join clinic_reception.patients p on p.id = ap.patient_id left join public.admins a on a.id = x.asked_by
   where x.workspace_id = p_workspace and x.status = 'pending';
  return public.ro_shape('patients', jsonb_build_object('rows', v));
end $$;
revoke all on function public.clinic_reception_booking_documents_waiting(uuid) from public, anon;
grant execute on function public.clinic_reception_booking_documents_waiting(uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ the actions
create function public.clinic_reception_booking_documents_command(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); ap clinic_reception.appointments%rowtype; f public.patient_files%rowtype; l clinic_reception.booking_documents%rowtype;
  x clinic_reception.booking_document_exceptions%rowtype; s jsonb; who uuid[]; aid uuid; fid uuid; lid uuid; xid uuid; t text; why text; exp date; ent uuid; arch uuid; miss text[]; yes boolean; day date;
begin
  if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
  begin
    aid := nullif(p->>'appointment_id', '')::uuid; fid := nullif(p->>'file_id', '')::uuid; lid := nullif(p->>'link_id', '')::uuid; xid := nullif(p->>'exception_id', '')::uuid;
  exception when others then raise exception 'طلب غير صالح'; end;
  why := left(btrim(coalesce(p->>'reason', '')), 500);

  if p_action = 'setting' then                                                   -- the owner's switch
    me := clinic_reception.access(p_workspace, 'view');
    if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
    t := p->>'mode';
    if t is null or t not in ('off', 'warn', 'refuse') then raise exception 'اختار: مقفول أو تنبيه أو منع'; end if;
    begin day := nullif(p->>'starts_on', '')::date; exception when others then raise exception 'راجع تاريخ البداية'; end;
    if t <> 'off' and day is null then raise exception 'اختار تاريخ البداية'; end if;
    who := case when t = 'off' then '{}'::uuid[] else clinic_reception.booking_switch_users(p) end;
    update clinic_reception.booking_document_settings set mode = t, starts_on = day, only_users = who, updated_by = me, updated_at = now(),
           consult_needs_approval = case when p ? 'consult_needs_approval' then clinic_reception.rcm_truthy(p->>'consult_needs_approval') else consult_needs_approval end;
    insert into clinic_reception.audit(workspace_id, actor_id, action, detail)
      select p_workspace, me, 'booking_documents_setting', jsonb_build_object('mode', mode, 'starts_on', starts_on, 'everyone', only_users is null, 'only_users', to_jsonb(only_users), 'consult_needs_approval', consult_needs_approval) from clinic_reception.booking_document_settings;
    return (select jsonb_build_object('mode', mode, 'starts_on', starts_on, 'everyone', only_users is null, 'only_users', to_jsonb(only_users), 'consult_needs_approval', consult_needs_approval) from clinic_reception.booking_document_settings);

  elsif p_action = 'link' then
    me := clinic_reception.booking_documents_writer(p_workspace);
    select * into ap from clinic_reception.appointments where id = aid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحجز مش موجود'; end if;
    if ap.status in ('cancelled', 'no_show') then raise exception 'الحجز ده ملغي'; end if;
    t := p->>'type';
    if t is null or clinic_reception.booking_document_label(t) is null then raise exception 'اختار نوع الورقة'; end if;
    select r.patient_id into arch from clinic_reception.patients r where r.id = ap.patient_id;
    if arch is null then raise exception 'ملف المريض مش مربوط بأرشيف المرضى'; end if;
    perform pg_advisory_xact_lock(hashtextextended('booking_documents:' || arch::text, 0));
    select * into f from public.patient_files where id = fid;
    if not found or f.patient_id <> arch then raise exception 'الملف ده مش بتاع المريض ده'; end if;
    if f.review_status = 'rejected' then raise exception 'الملف ده اترفض في المراجعة — ارفع صورة تانية'; end if;
    if f.category not in ('id_document', 'insurance', 'other') then raise exception 'الملف ده مش بطاقة ولا ورق جهة'; end if;
    if t in ('coverage_card', 'approval_letter', 'coupon') then
      s := clinic_reception.booking_documents_state(ap.id); ent := (s->>'entity_id')::uuid;
      if ent is null then raise exception 'الحجز ده مش على جهة — سجّل طريقة الدفع الأول'; end if;
    end if;
    if t = 'coverage_card' then
      begin exp := nullif(btrim(coalesce(p->>'card_expiry', '')), '')::date; exception when others then raise exception 'راجع تاريخ انتهاء الكارنيه'; end;
      if exp < (ap.starts_at at time zone 'Africa/Cairo')::date then raise exception 'الكارنيه منتهي قبل يوم الزيارة'; end if;
    elsif t in ('approval_letter', 'coupon') and exists (
        select 1 from public.patient_files f2 join clinic_reception.booking_documents l2 on l2.file_id = f2.id and l2.unlinked_at is null and l2.doc_type = t and l2.appointment_id <> ap.id
          join clinic_reception.appointments a2 on a2.id = l2.appointment_id and a2.status not in ('cancelled', 'no_show')
         where f2.patient_id = arch and (f2.id = f.id or f2.checksum = f.checksum)) then
      raise exception '%', case when t = 'coupon' then 'صورة الكوبون دي متسجلة على زيارة تانية — كل زيارة ليها كوبون جديد' else 'جواب الموافقة ده متسجل على زيارة تانية — كل زيارة ليها جواب جديد' end;
    end if;
    select * into l from clinic_reception.booking_documents where appointment_id = ap.id and doc_type = t and file_id = f.id and unlinked_at is null;
    if l.id is null then
      insert into clinic_reception.booking_documents(workspace_id, appointment_id, file_id, doc_type, entity_id, card_expiry, linked_by) values (p_workspace, ap.id, f.id, t, ent, exp, me) returning * into l;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_link', ap.id, jsonb_build_object('link', l.id, 'file', f.id, 'type', t, 'entity', ent, 'card_expiry', exp));
    elsif l.entity_id is distinct from ent or coalesce(exp, l.card_expiry) is distinct from l.card_expiry then   -- the same press again with a corrected date / another payer
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_update', ap.id, jsonb_build_object('link', l.id, 'from', jsonb_build_object('entity', l.entity_id, 'card_expiry', l.card_expiry),
                'to', jsonb_build_object('entity', ent, 'card_expiry', coalesce(exp, l.card_expiry))));
      update clinic_reception.booking_documents set entity_id = ent, card_expiry = coalesce(exp, card_expiry) where id = l.id;
    end if;
    return jsonb_build_object('link_id', l.id, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id));

  elsif p_action = 'unlink' then
    me := clinic_reception.booking_documents_writer(p_workspace);
    if length(why) < 3 then raise exception 'اكتب سبب الشيل'; end if;
    select * into l from clinic_reception.booking_documents where id = lid and workspace_id = p_workspace for update;
    if not found then raise exception 'الورقة دي مش مربوطة'; end if;
    if l.unlinked_at is null then
      update clinic_reception.booking_documents set unlinked_by = me, unlinked_at = now(), unlink_reason = why where id = l.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_unlink', l.appointment_id, jsonb_build_object('link', l.id, 'file', l.file_id, 'type', l.doc_type, 'reason', why));
    end if;
    return jsonb_build_object('link_id', l.id, 'documents', public.clinic_reception_booking_documents(p_workspace, coalesce(aid, l.appointment_id)));

  elsif p_action = 'exception_ask' then
    me := clinic_reception.booking_documents_writer(p_workspace);
    select * into ap from clinic_reception.appointments where id = aid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحجز مش موجود'; end if;
    if ap.status <> 'booked' then raise exception 'الاستثناء بيتطلب قبل وصول المريض'; end if;
    if length(why) < 5 then raise exception 'اكتب سبب الاستثناء (5 حروف على الأقل)'; end if;
    s := clinic_reception.booking_documents_state(ap.id);
    if (s->>'complete')::boolean then raise exception 'مفيش ورق ناقص للحجز ده'; end if;
    if (s->>'excepted')::boolean then raise exception 'الحجز ده عليه استثناء موافق عليه'; end if;
    miss := array(select jsonb_array_elements_text(s->'missing'));
    select * into x from clinic_reception.booking_document_exceptions where appointment_id = ap.id and status = 'pending' for update;
    if x.id is null or x.need_key <> s->>'need_key' or not (x.missing @> miss) then
      if x.id is not null then update clinic_reception.booking_document_exceptions set status = 'replaced' where id = x.id; end if;
      insert into clinic_reception.booking_document_exceptions(workspace_id, appointment_id, need_key, missing, asked_by, ask_reason) values (p_workspace, ap.id, s->>'need_key', miss, me, why) returning * into x;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_exception_ask', ap.id, jsonb_build_object('exception', x.id, 'missing', to_jsonb(miss), 'reason', why));
    end if;
    return jsonb_build_object('exception_id', x.id, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id));

  elsif p_action = 'exception_decide' then
    me := clinic_reception.access(p_workspace, 'review');
    if p->>'approve' is null or lower(p->>'approve') not in ('true', 'false') then raise exception 'اختار: موافقة أو رفض'; end if;
    yes := lower(p->>'approve') = 'true';
    if length(why) < 5 then raise exception 'اكتب سبب القرار (5 حروف على الأقل)'; end if;
    select * into ap from clinic_reception.appointments where id = (select e.appointment_id from clinic_reception.booking_document_exceptions e where e.id = xid and e.workspace_id = p_workspace) for update;
    if not found then raise exception 'الطلب ده مش موجود'; end if;
    select * into x from clinic_reception.booking_document_exceptions where id = xid for update;
    if x.status = (case when yes then 'allowed' else 'refused' end) and x.decided_by = me then
      return jsonb_build_object('exception_id', x.id, 'status', x.status, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id)); end if;
    if x.status <> 'pending' then raise exception 'الطلب ده اترد عليه قبل كده'; end if;
    if exists (select 1 from clinic_reception.booking_document_exceptions y where y.appointment_id = ap.id and y.asked_by = me) then
      raise exception 'اللي طلب الاستثناء ما ينفعش يوافق عليه — لازم حد تاني' using errcode = '42501'; end if;
    if ap.status <> 'booked' then raise exception 'الحجز ده مابقاش مستني وصول'; end if;
    if yes then
      s := clinic_reception.booking_documents_state(ap.id);
      if s->>'need_key' <> x.need_key or not (to_jsonb(x.missing) @> (s->'missing')) then raise exception 'الورق المطلوب اتغيّر بعد الطلب — اطلب استثناء جديد'; end if;
    end if;
    update clinic_reception.booking_document_exceptions set status = case when yes then 'allowed' else 'refused' end, decided_by = me, decided_at = now(), decide_reason = why where id = x.id returning * into x;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, case when yes then 'booking_document_exception_allow' else 'booking_document_exception_refuse' end, ap.id, jsonb_build_object('exception', x.id, 'missing', to_jsonb(x.missing), 'reason', why));
    return jsonb_build_object('exception_id', x.id, 'status', x.status, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id));
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_reception_booking_documents_command(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_documents_command(uuid, text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ «تسجيل حضور» asks (three anchors, each exactly once)
do $patch$
declare sig text := case when to_regprocedure('ro_inner.clinic_reception_command(uuid,text,jsonb,uuid)') is not null then 'ro_inner' else 'public' end || '.clinic_reception_command(uuid,text,jsonb,uuid)';
  d text := pg_get_functiondef(sig::regprocedure); i int; n int;
  p text[] := array[
    $a$declare ap record; old_s record;$a$, $b$declare docs_warn text; ap record; old_s record;$b$,
    $a$  select a.id, a.service_id, a.status into ap from clinic_reception.appointments a where$a$,
    $b$  if p_action = 'arrive' then docs_warn := clinic_reception.booking_documents_gate(p_workspace, p_payload); end if;   -- booking_documents: null while its switch is off
  select a.id, a.service_id, a.status into ap from clinic_reception.appointments a where$b$,
    $a$  return out;
end $a$, $b$  if docs_warn is not null and jsonb_typeof(out) = 'object' then out := out || jsonb_build_object('documents_warning', docs_warn); end if;
  return out;
end $b$];
begin
  for i in 1 .. array_length(p, 1) / 2 loop
    n := (length(d) - length(replace(d, p[2 * i - 1], ''))) / length(p[2 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, sig, n; end if;
    d := replace(d, p[2 * i - 1], p[2 * i]);
  end loop;
  execute d;
end $patch$;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- 1. what is needed comes from the booking
do $do$ declare a uuid; v text; begin
  perform pg_temp.say(1, 'cash / entity cash / direct discount / discount card: nothing is needed', pg_temp.miss(pg_temp.book('adult')) = '' and pg_temp.miss(pg_temp.book('adult', '{"kind":"union","mode":"entity_cash","ent":"entA"}')) = ''
    and pg_temp.miss(pg_temp.book('adult', '{"kind":"union","mode":"direct","ent":"entA"}')) = '' and pg_temp.miss(pg_temp.book('adult', '{"kind":"union","mode":"card","ent":"entA"}')) = '');
  v := pg_temp.miss(pg_temp.book('adult', '{"kind":"contract","mode":"letter","ent":"entA","cov":50}')); perform pg_temp.say(1, 'letter: ID + card + letter', v = 'national_id,coverage_card,approval_letter', v);
  v := pg_temp.miss(pg_temp.book('child', '{"kind":"contract","mode":"letter","ent":"entA","cov":50}')); perform pg_temp.say(1, 'under 16: the birth certificate instead of the ID', v = 'birth_certificate,coverage_card,approval_letter', v);
  a := pg_temp.book('filekid', '{"kind":"contract","mode":"coupon","ent":"entA","cov":50}');
  v := pg_temp.miss(a); perform pg_temp.say(1, 'coupon: identity + card + coupon; no birth date → the age on the patient file (12)', v = 'birth_certificate,coverage_card,coupon', v);
  v := pg_temp.miss(pg_temp.book('adult', '{"kind":"contract","pending":true}')); perform pg_temp.say(1, 'approval still waiting: ID + card', v = 'national_id,coverage_card', v);
  v := pg_temp.miss(pg_temp.book('adult', '{"kind":"contract","cov":80}')); perform pg_temp.say(1, 'the old contract way with a percent: ID + card + letter', v = 'national_id,coverage_card,approval_letter', v);
  v := pg_temp.miss(pg_temp.book('adult', '{"kind":"contract","cov":0}')); perform pg_temp.say(1, 'the old contract way, the entity bears nothing: nothing', v = '', v);
end $do$;
-- 2. linking, who may, what is refused, one row for a repeated press
do $do$ declare a uuid; b uuid; idf uuid; card uuid; ltr uuid; rej uuid; foreign_file uuid; lab uuid; v jsonb; w jsonb; n int; m text; lk text; begin
  a := pg_temp.book('adult', '{"kind":"contract","mode":"letter","ent":"entA","cov":50}');
  idf := pg_temp.file('adult_file', 'id_document', 'صورة البطاقة أو تحقيق الشخصية أو شهادة الميلاد (أقل من 16 سنة)'); card := pg_temp.file('adult_file', 'insurance', 'صورة كارنيه العلاج أو النقابة أو التأمين أو جهة التعاقد', 'approved');
  ltr := pg_temp.file('adult_file', 'insurance', 'صورة الموافقة أو خطاب التحمل'); rej := pg_temp.file('adult_file', 'id_document', null, 'rejected'); foreign_file := pg_temp.file('child_file', 'id_document', null); lab := pg_temp.file('adult_file', 'lab_result', null);
  v := pg_temp.docs('desk', a);
  perform pg_temp.say(2, 'old files are offered with a guess and are not counted', jsonb_array_length(v->'missing') = 3 and jsonb_array_length(v->'unconfirmed') = 3
    and (select string_agg(x->>'guess', ',' order by x->>'guess') from jsonb_array_elements(v->'unconfirmed') x) = 'approval_letter,coverage_card,national_id' and (v->>'can_link')::boolean, v->>'error');
  v := pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', idf, 'type', 'national_id'));
  w := pg_temp.cmd('nurse', 'link', jsonb_build_object('appointment_id', a, 'file_id', idf, 'type', 'national_id'));
  select count(*) into n from clinic_reception.booking_documents where appointment_id = a;
  perform pg_temp.say(2, 'the desk links, the nurse presses again: one row, one audit row', v->>'link_id' = w->>'link_id' and n = 1 and (select count(*) from clinic_reception.audit where entity_id = a and action = 'booking_document_link') = 1, concat_ws(' / ', v->>'error', w->>'error', n));
  perform pg_temp.say(2, 'refused: another role, another patient''s file, a rejected file, a lab file, a wrong type, an expired card',
    pg_temp.cmd('other', 'link', jsonb_build_object('appointment_id', a, 'file_id', idf, 'type', 'national_id')) ? 'error' and pg_temp.docs('other', a) ? 'error'
    and pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', foreign_file, 'type', 'national_id'))->>'error' like '%مش بتاع المريض%'
    and pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', rej, 'type', 'national_id'))->>'error' like '%اترفض%'
    and pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', lab, 'type', 'national_id')) ? 'error'
    and pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', idf, 'type', 'passport'))->>'error' like '%نوع الورقة%'
    and pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', card, 'type', 'coverage_card', 'card_expiry', '2020-01-01'))->>'error' like '%منتهي%');
  v := pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', card, 'type', 'coverage_card', 'card_expiry', (pg_temp.g('t0')::timestamptz + interval '20 days')::date));
  w := pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', a, 'file_id', ltr, 'type', 'approval_letter'));
  lk := w->>'link_id';
  perform pg_temp.say(2, 'all linked: complete', (w#>>'{documents,complete}')::boolean, concat_ws(' / ', v->>'error', w->>'error', w#>>'{documents,message}'));
  v := pg_temp.docs('sup', a); w := pg_temp.cmd('sup', 'link', jsonb_build_object('appointment_id', a, 'file_id', ltr, 'type', 'coupon'));
  perform pg_temp.say(2, 'the read-only supervisor sees it and cannot write', (v->>'complete')::boolean and not (v->>'can_link')::boolean and w->>'code' = '42501', concat_ws(' / ', v->>'error', w->>'error'));
  -- 3. the next visit
  b := pg_temp.book('adult', '{"kind":"contract","mode":"letter","ent":"entA","cov":50}'); m := pg_temp.miss(b); perform pg_temp.say(3, 'next visit, same entity: only a new letter', m = 'approval_letter', m);
  v := pg_temp.cmd('desk', 'link', jsonb_build_object('appointment_id', b, 'file_id', ltr, 'type', 'approval_letter')); perform pg_temp.say(3, 'last visit''s letter is refused', v->>'error' like '%زيارة تانية%', v->>'error');
  m := pg_temp.miss(pg_temp.book('adult', '{"kind":"contract","mode":"letter","ent":"entB","cov":50}')); perform pg_temp.say(3, 'another entity: its own card', m = 'coverage_card,approval_letter', m);
  update clinic_reception.booking_documents set card_expiry = (pg_temp.g('t0')::timestamptz)::date - 1 where file_id = card; m := pg_temp.miss(b);
  perform pg_temp.say(3, 'the card ended before the visit day: missing, said as expired', m = 'coverage_card,approval_letter' and clinic_reception.booking_documents_state(b)->'required' @> '[{"type":"coverage_card","state":"expired"}]', m);
  update public.patient_files set review_status = 'rejected' where id = idf; m := pg_temp.miss(a); perform pg_temp.say(3, 'rejected in review later: it stops counting', m = 'national_id,coverage_card', m);
  update public.patient_files set review_status = 'approved' where id = idf;
  -- 4. unlink
  v := pg_temp.cmd('desk', 'unlink', jsonb_build_object('link_id', lk)); w := pg_temp.cmd('desk', 'unlink', jsonb_build_object('link_id', lk, 'reason', 'تجربة شيل'));
  perform pg_temp.say(4, 'unlink needs a reason, then the letter is missing again', v->>'error' like '%سبب%' and w#>'{documents,missing}' ? 'approval_letter' and exists (select 1 from clinic_reception.audit where entity_id = a and action = 'booking_document_unlink'), coalesce(w->>'error', w#>>'{documents,message}'));
end $do$;
-- 5. the approval photo of the old contract way, in its own bucket
do $do$ declare a uuid; m text; m2 text; p text := 'dry-run/' || gen_random_uuid(); begin
  a := pg_temp.book('adult', jsonb_build_object('kind', 'contract', 'cov', 80, 'proof', p)); m := pg_temp.miss(a);
  insert into storage.objects(bucket_id, name) values ('booking-discount-cards', p); m2 := pg_temp.miss(a);
  perform pg_temp.say(5, 'the approval photo of the old way counts only when the file is really there', m like '%approval_letter%' and m2 not like '%approval_letter%', m || ' → ' || m2);
exception when others then perform pg_temp.say(5, 'the approval photo of the old way', false, sqlerrm); end $do$;
-- 6. the exception, 7. the setting
do $do$ declare a uuid; c uuid; v jsonb; w jsonb; x text; q jsonb; begin
  c := pg_temp.book('adult'); a := pg_temp.book('filekid', '{"kind":"contract","mode":"coupon","ent":"entA","cov":50}');
  v := pg_temp.cmd('boss', 'exception_ask', jsonb_build_object('appointment_id', a, 'reason', 'تجربة استثناء')); x := v->>'exception_id';
  w := pg_temp.cmd('boss', 'exception_decide', jsonb_build_object('exception_id', x, 'approve', true, 'reason', 'تجربة موافقة'));
  perform pg_temp.say(6, 'the manager who asked cannot allow it', w->>'code' = '42501', coalesce(v->>'error', w->>'error'));
  perform pg_temp.say(6, 'the desk and the nurse cannot allow it', pg_temp.cmd('desk', 'exception_decide', jsonb_build_object('exception_id', x, 'approve', true, 'reason', 'تجربة موافقة'))->>'code' = '42501'
    and pg_temp.cmd('nurse', 'exception_decide', jsonb_build_object('exception_id', x, 'approve', true, 'reason', 'تجربة موافقة'))->>'code' = '42501');
  q := pg_temp.rpc('boss2', format('select public.clinic_reception_booking_documents_waiting(%L)', pg_temp.g('ws')), '', null);
  perform pg_temp.say(6, 'another manager sees it waiting with the missing list, and must write why', exists (select 1 from jsonb_array_elements(q->'rows') r where r->>'id' = x and (r->>'can_decide')::boolean and jsonb_array_length(r->'missing') = 3)
    and pg_temp.cmd('boss2', 'exception_decide', jsonb_build_object('exception_id', x, 'approve', true))->>'error' like '%سبب%', q->>'error');
  perform pg_temp.say(7, 'the setting: only the super admin; off → arrival ok', pg_temp.cmd('boss', 'setting', '{"mode":"refuse","starts_on":"2026-01-01","everyone":true}')->>'code' = '42501' and clinic_reception.booking_documents_arrival(a)->>'arrival' = 'ok');
  v := pg_temp.cmd('root', 'setting', '{"mode":"refuse","starts_on":"2026-01-01","everyone":true}');
  perform pg_temp.say(7, 'refuse from a past date: this booking would be refused, a cash one would not', clinic_reception.booking_documents_arrival(a)->>'arrival' = 'refuse' and clinic_reception.booking_documents_arrival(c)->>'arrival' = 'ok', v->>'error');
  w := pg_temp.cmd('boss2', 'exception_decide', jsonb_build_object('exception_id', x, 'approve', true, 'reason', 'تجربة موافقة'));
  perform pg_temp.say(6, 'the other manager allows it: stored, the missing list still shown, arrival ok', w->>'status' = 'allowed' and (w#>>'{documents,excepted}')::boolean and jsonb_array_length(w#>'{documents,missing}') = 3 and clinic_reception.booking_documents_arrival(a)->>'arrival' = 'ok', w->>'error');
  update clinic_reception.appointments set payer_mode = 'letter' where id = a;
  perform pg_temp.say(6, 'the payer changed: the exception does not cover it', clinic_reception.booking_documents_arrival(a)->>'arrival' = 'refuse');
  v := pg_temp.cmd('root', 'setting', jsonb_build_object('mode', 'warn', 'starts_on', (pg_temp.g('t0')::timestamptz + interval '300 days')::date, 'everyone', true));
  perform pg_temp.say(7, 'a visit before the start date is not touched', clinic_reception.booking_documents_arrival(a)->>'arrival' = 'ok', v->>'error');
  perform pg_temp.cmd('root', 'setting', '{"mode":"off"}');
end $do$;
-- 8. «تسجيل حضور» itself, through the command every staff door uses
do $do$ declare a uuid; b uuid; c uuid; e uuid; cash uuid; done uuid; tok uuid := gen_random_uuid(); v jsonb; w jsonb; x text; L jsonb := '{"kind":"contract","pending":true}'; sw text := format('select public.clinic_reception_booking_switches(%L)', pg_temp.g('ws')); begin
  done := pg_temp.book('adult', L); v := pg_temp.arrive('desk', done, tok);
  perform pg_temp.say(8, 'off: a booking without its papers arrives as today, with nothing added to the answer', clinic_reception.booking_documents_state(done)->'missing' <> '[]' and not v ? 'error' and not v ? 'documents_warning' and pg_temp.stat(done) = 'arrived', v->>'error');
  a := pg_temp.book('adult', L); b := pg_temp.book('adult', L); c := pg_temp.book('adult', L); e := pg_temp.book('adult', L); cash := pg_temp.book('adult');
  v := pg_temp.cmd('root', 'setting', jsonb_build_object('mode', 'refuse', 'starts_on', '2026-01-01', 'only_users', jsonb_build_array(pg_temp.g('desk'))));
  w := pg_temp.arrive('desk', a);
  perform pg_temp.say(8, 'refuse, for the named person: the arrival stops, says what is missing and what to do, and the booking still waits', w->>'hint' = 'booking_documents' and w->>'error' like 'ناقص: %موافقة المدير%' and pg_temp.stat(a) = 'booked', coalesce(v->>'error', w->>'error'));
  w := pg_temp.arrive('root', b); perform pg_temp.say(8, 'the same booking state for somebody who is not named: arrives as today', not w ? 'error' and pg_temp.stat(b) = 'arrived', w->>'error');
  w := pg_temp.arrive('desk', cash); perform pg_temp.say(8, 'a cash booking of the named person arrives', not w ? 'error' and pg_temp.stat(cash) = 'arrived', w->>'error');
  w := pg_temp.arrive('desk', done, tok); perform pg_temp.say(8, 'the same press again of an arrival made before the switch: the saved answer, not a refusal', not w ? 'error', w->>'error');
  perform pg_temp.say(8, 'what each screen shows: the named person and whoever may allow it: refuse; another: off', pg_temp.rpc('desk', sw, '', null)->>'documents' = 'refuse' and pg_temp.rpc('boss', sw, '', null)->>'documents' = 'refuse' and pg_temp.rpc('nurse', sw, '', null)->>'documents' = 'off',
    concat_ws(' / ', pg_temp.rpc('desk', sw, '', null)::text, pg_temp.rpc('boss', sw, '', null)::text, pg_temp.rpc('nurse', sw, '', null)::text));
  x := pg_temp.cmd('desk', 'exception_ask', jsonb_build_object('appointment_id', a, 'reason', 'تجربة استثناء'))->>'exception_id';
  v := pg_temp.cmd('boss', 'exception_decide', jsonb_build_object('exception_id', x, 'approve', true, 'reason', 'تجربة موافقة')); w := pg_temp.arrive('desk', a);
  perform pg_temp.say(8, 'the manager allows it with a written reason: the same person arrives him', not w ? 'error' and pg_temp.stat(a) = 'arrived', coalesce(v->>'error', w->>'error'));
  v := pg_temp.cmd('root', 'setting', jsonb_build_object('mode', 'warn', 'starts_on', '2026-01-01', 'only_users', jsonb_build_array(pg_temp.g('desk')))); w := pg_temp.arrive('desk', c);
  perform pg_temp.say(8, 'warn: arrives, and the answer says what is missing', w->>'documents_warning' like 'ناقص: %' and pg_temp.stat(c) = 'arrived', coalesce(v->>'error', w->>'error', w->>'documents_warning'));
  v := pg_temp.cmd('root', 'setting', '{"mode":"refuse","starts_on":"2026-01-01"}'); perform pg_temp.say(8, 'it opens for names or for «الكل» in so many words, never by silence', v->>'error' like '%الكل%', v->>'error');
  perform pg_temp.cmd('root', 'setting', '{"mode":"off"}'); w := pg_temp.arrive('desk', e);
  perform pg_temp.say(8, 'closed again: as today', not w ? 'error' and pg_temp.stat(e) = 'arrived' and pg_temp.rpc('desk', sw, '', null)->>'documents' = 'off', w->>'error');
end $do$;
do $do$ begin perform pg_temp.say(8, 'rights: tables and inner functions are private, RLS on, the wall is on the three tables',
  (select count(*) = 3 and bool_and(c.relrowsecurity) and bool_and(not has_table_privilege('authenticated', c.oid, 'select') and not has_table_privilege('anon', c.oid, 'select'))
          and bool_and(exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall'))
     from pg_class c where c.oid in ('clinic_reception.booking_documents'::regclass, 'clinic_reception.booking_document_exceptions'::regclass, 'clinic_reception.booking_document_settings'::regclass))
  and (select bool_and(not has_function_privilege('anon', p.oid, 'execute') and has_function_privilege('authenticated', p.oid, 'execute') = (s.nspname = 'public'))
         from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.proname like '%booking\_document%')
  and (select count(*) = 1 and bool_and(p.proname = 'clinic_reception_command' and p.proacl::text is not distinct from b.a) from bd_defs b join pg_proc p on p.oid = b.oid where md5(pg_get_functiondef(p.oid)) <> b.d)); end $do$;
-- INFO: real bookings of the last 30 days, counts only
do $do$ declare t0 timestamptz := clock_timestamp(); n int; need int; short int; by_type text; by_reason text; noage int; proof int; cons int; begin
  create temp table bd_info on commit drop as select a.id, a.service_id, clinic_reception.booking_documents_state(a.id) s from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    where a.starts_at >= now() - interval '30 days' and a.starts_at < now() and a.status not in ('cancelled', 'no_show');
  select count(*), count(*) filter (where jsonb_array_length(s->'required') > 0), count(*) filter (where jsonb_array_length(s->'missing') > 0), count(*) filter (where not (s->>'age_known')::boolean),
         count(*) filter (where s->'required' @> '[{"source":"payer_proof"}]'), count(*) filter (where s->>'reason' = 'contract' and s->'missing' ? 'approval_letter' and clinic_reception.is_consultation(service_id))
    into n, need, short, noage, proof, cons from bd_info;
  select string_agg(x.t || ' ' || x.c, ', ' order by x.t) into by_type from (select t, count(*) c from bd_info, jsonb_array_elements_text(s->'missing') t group by t) x;
  select string_agg(x.t || ' ' || x.c, ', ' order by x.t) into by_reason from (select s->>'reason' t, count(*) c from bd_info group by 1) x;
  perform pg_temp.say(9, 'INFO last 30 days: bookings / need documents / would miss some today', true, n || ' / ' || need || ' / ' || short || ' — took ' || round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  perform pg_temp.say(9, 'INFO would miss, by type', true, coalesce(by_type, 'none'));
  perform pg_temp.say(9, 'INFO bookings by way of payment', true, coalesce(by_reason, 'none'));
  perform pg_temp.say(9, 'INFO age unknown / approval photo of the old way counted / consultations of the old way that miss only because a letter is asked', true, noage || ' / ' || proof || ' / ' || cons);
end $do$;
-- the rollback refuses while links are saved; here they are the throwaway ones
set local swnw.booking_documents_drop = 'yes';
-- >>> rollback >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('clinic_reception.booking_documents') is null then raise exception 'الملف مش مطبق'; end if;
  if to_regclass('clinic_reception.booking_mix_settings') is not null then raise exception 'ارجع عن 20270103420000 الأول'; end if;
  if (exists (select 1 from clinic_reception.booking_documents) or exists (select 1 from clinic_reception.booking_document_exceptions))
     and coalesce(current_setting('swnw.booking_documents_drop', true), '') <> 'yes' then
    raise exception 'فيه ورق أو استثناءات متسجلة هتضيع — خد نسخة منها الأول'; end if;
end $$;
do $unpatch$
declare sig text := case when to_regprocedure('ro_inner.clinic_reception_command(uuid,text,jsonb,uuid)') is not null then 'ro_inner' else 'public' end || '.clinic_reception_command(uuid,text,jsonb,uuid)';
  d text := pg_get_functiondef(sig::regprocedure); i int;
  p text[] := array[$b$declare docs_warn text; ap record;$b$, $a$declare ap record;$a$,
    $b$  if p_action = 'arrive' then docs_warn := clinic_reception.booking_documents_gate(p_workspace, p_payload); end if;   -- booking_documents: null while its switch is off
$b$, '',
    $b$  if docs_warn is not null and jsonb_typeof(out) = 'object' then out := out || jsonb_build_object('documents_warning', docs_warn); end if;
$b$, ''];
begin
  for i in 1 .. 3 loop
    if (length(d) - length(replace(d, p[2 * i - 1], ''))) <> length(p[2 * i - 1]) then raise exception 'دالة الاستقبال اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول'; end if;
    d := replace(d, p[2 * i - 1], p[2 * i]);
  end loop;
  execute d;
end $unpatch$;
drop function public.clinic_reception_booking_documents_command(uuid, text, jsonb);
drop function public.clinic_reception_booking_documents_waiting(uuid);
drop function public.clinic_reception_booking_documents(uuid, uuid);
drop function clinic_reception.booking_documents_read(uuid, uuid);
drop function clinic_reception.booking_documents_shown(uuid);
drop function clinic_reception.booking_documents_gate(uuid, jsonb);
drop function clinic_reception.booking_documents_arrival(uuid);
drop function clinic_reception.booking_documents_state(uuid);
drop function clinic_reception.booking_documents_writer(uuid);
drop function clinic_reception.booking_document_entity(uuid);
drop function clinic_reception.booking_document_labels(text[]);
drop function clinic_reception.booking_document_label(text);
drop table clinic_reception.booking_document_settings;
drop table clinic_reception.booking_document_exceptions;
drop table clinic_reception.booking_documents;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(10, 'the rollback removes everything of this file and no other function changed', to_regclass('clinic_reception.booking_documents') is null
    and not exists (select 1 from pg_proc where proname like '%booking\_document%') and not exists (select 1 from bd_defs b left join pg_proc p on p.oid = b.oid where p.oid is null or md5(pg_get_functiondef(p.oid)) <> b.d or p.proacl::text is distinct from b.a));
  perform pg_temp.say(10, 'no real file or booking changed', not exists (select 1 from bd_real r join (
      select 'f' k, count(*) c, coalesce(sum(hashtext(f::text)::bigint), 0) h from public.patient_files f where f.patient_id not in (select v::uuid from bd_ctx where k like '%\_file')
      union all select 'a', count(*), coalesce(sum(hashtext(a::text)::bigint), 0) from clinic_reception.appointments a where a.patient_id not in (select v::uuid from bd_ctx where k in ('adult', 'child', 'filekid'))) n on n.k = r.k
    where r.c <> n.c or r.h <> n.h));
end $do$;
select n, case when ok then 'PASS' else 'FAIL' end result, chk, ok, detail from bd_out order by n, chk;
rollback;
