-- The operations service of a hospital.
-- A dry run of 20261231200000_hospital_operations.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
-- ONE transaction ending in ROLLBACK: nothing is kept, nobody is notified. Run as postgres. Output: ONE table, failures first.
begin;
savepoint hospital_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(n serial, step text, ok boolean, actual text);
create temp table was as select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('hospital.clean_open(uuid, text)') is null or to_regprocedure('hospital.stays_now(uuid)') is null or not exists (select 1 from hospital.duties where code = 'duty_doctor')
     or not exists (select 1 from hospital.duties where code = 'medical_manager') then raise exception 'طبّق ملفات الخدمات المساندة الأول'; end if;
  if to_regclass('hospital.operations') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('operations', 'العمليات', 86);
insert into hospital.duties(code, name, services, sort) values
  ('theatre_manager', 'مدير العمليات', '{operations}', 8601), ('theatre_nurse', 'تمريض العمليات', '{operations}', 8602), ('theatre_surgeon', 'الجراح', '{operations}', 8603),
  ('theatre_anaesthetist', 'طبيب التخدير', '{operations}', 8604), ('theatre_approvals', 'تسجيل موافقة الجهة على الغرسات', '{operations}', 8605);
update hospital.duties set services = services || '{operations}' where code in ('admission_office', 'medical_manager', 'duty_doctor');
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, required, note, sort) values
  ('op_gap_minutes', 'operations', 'الفاصل بين عمليتين في نفس الغرفة', 'int', 'دقيقة', 0, 240, null, false, 'بدون قيمة لا يُحسب فاصل', 8601),
  ('op_waive_payer', 'operations', 'في الحالة المنقذة للحياة: تُستكمل موافقة الجهة على الغرسة لاحقًا', 'bool', '', null, null, null, false, 'بدون قيمة لا تبدأ العملية قبل الموافقة', 8602);

-- ───────────────────────── tables ─────────────────────────
-- the hospital's guide of operations: empty at the start
create table hospital.op_guide (
  id integer generated always as identity primary key, branch_id uuid not null references hospital.branches(branch_id), name text not null check (length(btrim(name)) between 2 and 120),
  category text not null check (length(btrim(category)) between 1 and 40), minutes integer not null check (minutes between 5 and 1440),
  kit jsonb not null default '[]' check (jsonb_typeof(kit) = 'array'),         -- the usual kit [{name, qty}], only to fill the issue window
  active boolean not null default true, updated_by uuid not null references public.admins(id), updated_at timestamptz not null default now(), unique (branch_id, name), unique (id, branch_id)
);
-- the wording: ready = {lines} · safety = {in|cut|out: {lines, signers}} · form_* = {text, signers}
create table hospital.op_texts (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), kind text not null check (kind in ('ready', 'safety', 'form_surgery', 'form_anaesthesia')),
  version integer not null, body jsonb not null, made_by uuid not null references public.admins(id), made_at timestamptz not null default now(),
  approved_by uuid references public.admins(id), approved_at timestamptz, retired_at timestamptz, unique (branch_id, kind, version), unique (id, branch_id),
  check ((approved_at is null) = (approved_by is null)), check (retired_at is null or approved_at is not null)
);
create unique index op_texts_one_approved on hospital.op_texts(branch_id, kind) where approved_at is not null and retired_at is null;
create table hospital.operations (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), no text not null, is_test boolean not null,
  stay_id uuid not null, patient_id uuid not null references public.patients(id), guide_id integer not null, name text not null, category text not null,
  room_id integer not null, starts_at timestamptz not null, ends_at timestamptz not null check (ends_at > starts_at), minutes integer not null check (minutes between 5 and 1440),
  surgeon text not null check (length(btrim(surgeon)) between 2 and 120), anaesthetist text not null check (length(btrim(anaesthetist)) between 2 and 120), anaesthesia text not null check (anaesthesia in ('general', 'spinal', 'local')),
  in_at timestamptz, anaesthesia_at timestamptz check (anaesthesia_at >= in_at), incision_at timestamptz check (incision_at >= anaesthesia_at), end_at timestamptz check (end_at >= incision_at),
  left_at timestamptz check (left_at >= end_at), recovery_at timestamptz check (recovery_at >= end_at), back_at timestamptz check (back_at >= coalesce(recovery_at, end_at)),
  next_bed integer, next_unit integer, back_unit integer, clean_job uuid references hospital.clean_jobs(id), cleaned_at timestamptz, cleaned_by uuid references public.admins(id),
  returned_at timestamptz, returned_by uuid references public.admins(id), closed_at timestamptz, closed_by uuid references public.admins(id),
  cancelled_at timestamptz, cancelled_by uuid references public.admins(id), cancel_reason text not null default '' check (length(cancel_reason) <= 300),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), unique (branch_id, no), unique (id, branch_id),
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), foreign key (guide_id, branch_id) references hospital.op_guide(id, branch_id),
  foreign key (room_id, branch_id) references inpatient.beds(id, branch_id), foreign key (next_bed, branch_id) references inpatient.beds(id, branch_id),
  foreign key (next_unit, branch_id) references inpatient.units(id, branch_id), foreign key (back_unit, branch_id) references inpatient.units(id, branch_id),
  check (cancelled_at is null or (in_at is null and length(btrim(cancel_reason)) >= 3 and cancelled_by is not null)), check (anaesthesia_at is null or in_at is not null),
  check (incision_at is null or anaesthesia_at is not null), check (end_at is null or incision_at is not null), check (left_at is null or end_at is not null), check ((recovery_at is null and back_at is null) or left_at is not null),
  check (closed_at is null or back_at is not null),
  constraint operations_room_free exclude using gist (int4range(room_id, room_id, '[]') with &&, tstzrange(starts_at, ends_at) with &&) where (cancelled_at is null)
);
create unique index operations_one_in_room on hospital.operations(room_id) where in_at is not null and left_at is null;
create unique index operations_one_on_recovery on hospital.operations(next_bed) where recovery_at is not null and back_at is null;
create unique index operations_one_per_stay on hospital.operations(stay_id) where in_at is not null and back_at is null;
create index operations_day on hospital.operations(branch_id, starts_at);
create table hospital.op_ready (
  id bigint generated always as identity primary key, branch_id uuid not null, op_id uuid not null, n integer not null, line text not null, note text not null default '' check (length(note) <= 200),
  done_at timestamptz, by_id uuid references public.admins(id), unique (op_id, n), check ((done_at is null) = (by_id is null)), foreign key (op_id, branch_id) references hospital.operations(id, branch_id)
);
create table hospital.op_forms (
  id bigint generated always as identity primary key, branch_id uuid not null, op_id uuid not null, kind text not null check (kind in ('surgery', 'anaesthesia')), who text not null check (who in ('patient', 'guardian', 'delegate')),
  signer text not null default '' check (length(signer) <= 120), signs text[] not null, file_id uuid not null, text_id uuid, by_id uuid not null references public.admins(id), at timestamptz not null default now(), replaced_at timestamptz,
  check (who = 'patient' or length(btrim(signer)) >= 2),
  foreign key (op_id, branch_id) references hospital.operations(id, branch_id), foreign key (file_id, branch_id) references hospital.files(id, branch_id), foreign key (text_id, branch_id) references hospital.op_texts(id, branch_id)
);
create unique index op_forms_one on hospital.op_forms(op_id, kind) where replaced_at is null;
create table hospital.op_waivers (
  id bigint generated always as identity primary key, branch_id uuid not null, op_id uuid not null, step text not null, label text not null, reason text not null check (length(btrim(reason)) between 5 and 300),
  duty text not null check (duty in ('medical_manager', 'duty_doctor')), by_id uuid not null references public.admins(id), at timestamptz not null default now(), unique (op_id, step), foreign key (op_id, branch_id) references hospital.operations(id, branch_id)
);
create table hospital.op_stages (
  id bigint generated always as identity primary key, branch_id uuid not null, op_id uuid not null, stage text not null check (stage in ('in', 'cut', 'out')), lines jsonb not null, need text[] not null check (cardinality(need) > 0), text_id uuid,
  gauze integer check (gauze >= 0), tools integer check (tools >= 0), gauze_added integer not null default 0 check (gauze_added >= 0), tools_added integer not null default 0 check (tools_added >= 0),
  samples text check (samples in ('none', 'sent')), opened_at timestamptz not null default now(), opened_by uuid not null references public.admins(id), done_at timestamptz,
  unique (op_id, stage), unique (id, branch_id), check ((stage = 'in') = (gauze is null and tools is null)), check ((stage = 'out') = (samples is not null)),
  foreign key (op_id, branch_id) references hospital.operations(id, branch_id), foreign key (text_id, branch_id) references hospital.op_texts(id, branch_id)
);
-- every count before leaving the room, also the ones that did not match
create table hospital.op_counts (
  id bigint generated always as identity primary key, branch_id uuid not null, op_id uuid not null, gauze_before integer not null, gauze_added integer not null, gauze_after integer not null, tools_before integer not null, tools_added integer not null, tools_after integer not null,
  ok boolean generated always as (gauze_before + gauze_added = gauze_after and tools_before + tools_added = tools_after) stored,
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), foreign key (op_id, branch_id) references hospital.operations(id, branch_id)
);
create table hospital.op_team (
  id bigint generated always as identity primary key, branch_id uuid not null, op_id uuid not null, role text not null check (role in ('surgeon', 'assistant', 'anaesthetist', 'nurse', 'other')), name text not null check (length(btrim(name)) between 2 and 120),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), ended_at timestamptz, ended_by uuid references public.admins(id), foreign key (op_id, branch_id) references hospital.operations(id, branch_id)
);
create unique index op_team_once on hospital.op_team(op_id, role, name) where ended_at is null;
create table hospital.op_items (
  id uuid primary key default gen_random_uuid(), n bigint generated always as identity, branch_id uuid not null, op_id uuid not null, kind text not null check (kind in ('kit', 'extra', 'implant', 'rental')), name text not null check (length(btrim(name)) between 1 and 120),
  qty numeric not null check (qty > 0), used numeric check (used between 0 and qty), lot text not null default '' check (length(lot) <= 60), supplier text not null default '' check (length(supplier) <= 120), sticker uuid,
  needs_payer boolean not null default false, payer_state text check (payer_state in ('waiting', 'approved', 'refused')), payer_no text not null default '' check (length(payer_no) <= 60), payer_file uuid, payer_note text not null default '' check (length(payer_note) <= 300),
  payer_by uuid references public.admins(id), payer_at timestamptz, signed_at timestamptz, dropped_at timestamptz, dropped_by uuid references public.admins(id), drop_reason text not null default '',
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), unique (id, branch_id), check (needs_payer = (payer_state is not null)), check (kind <> 'kit' or not needs_payer),
  check (payer_state is distinct from 'approved' or (length(btrim(payer_no)) >= 1 and payer_file is not null and payer_by is not null)), check (dropped_at is null or (length(btrim(drop_reason)) >= 3 and coalesce(used, 0) = 0)),
  foreign key (op_id, branch_id) references hospital.operations(id, branch_id), foreign key (sticker, branch_id) references hospital.files(id, branch_id), foreign key (payer_file, branch_id) references hospital.files(id, branch_id)
);
create index op_items_op on hospital.op_items(op_id);
-- signatures: of a stage or of an item outside the kit. One person never signs the same thing twice
create table hospital.op_signs (
  id bigint generated always as identity primary key, branch_id uuid not null, stage_id bigint, item_id uuid, duty text not null references hospital.duties(code), by_id uuid not null references public.admins(id), at timestamptz not null default now(), sig text not null,
  check (num_nonnulls(stage_id, item_id) = 1), unique (stage_id, duty), unique (stage_id, by_id), unique (item_id, duty), unique (item_id, by_id),
  foreign key (stage_id, branch_id) references hospital.op_stages(id, branch_id), foreign key (item_id, branch_id) references hospital.op_items(id, branch_id)
);

alter table hospital.op_guide enable row level security;
alter table hospital.op_texts enable row level security;
alter table hospital.operations enable row level security;
alter table hospital.op_ready enable row level security;
alter table hospital.op_forms enable row level security;
alter table hospital.op_waivers enable row level security;
alter table hospital.op_stages enable row level security;
alter table hospital.op_counts enable row level security;
alter table hospital.op_team enable row level security;
alter table hospital.op_items enable row level security;
alter table hospital.op_signs enable row level security;
revoke all on hospital.op_guide, hospital.op_texts, hospital.operations, hospital.op_ready, hospital.op_forms, hospital.op_waivers, hospital.op_stages, hospital.op_counts, hospital.op_team, hospital.op_items, hospital.op_signs from public, anon, authenticated;

-- whoever writes: the room is a working operating room, and the patient is the one of the stay
create function hospital.op_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from inpatient.beds where id = new.room_id and branch_id = new.branch_id and kind = 'operating_room' and active) then raise exception 'اختر غرفة عمليات تعمل'; end if;
  if not exists (select 1 from inpatient.stays where id = new.stay_id and branch_id = new.branch_id and patient_id = new.patient_id) then raise exception 'المريض ليس من ملفات هذا المستشفى' using errcode = '42501'; end if;
  return new;
end $$;
create trigger op_guard before insert or update of branch_id, room_id, stay_id, patient_id on hospital.operations for each row execute function hospital.op_guard();

-- ───────────────────────── the wording ─────────────────────────
-- what is in force: the approved version; in setup mode without one, a sample that says it is one; otherwise null
create function hospital.op_wording(p_branch uuid, p_kind text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select jsonb_build_object('id', t.id, 'version', t.version, 'sample', false, 'body', t.body) from hospital.op_texts t where t.branch_id = p_branch and t.kind = p_kind and t.approved_at is not null and t.retired_at is null),
    (select jsonb_build_object('id', null, 'version', 0, 'sample', true, 'body', case p_kind
        when 'ready' then '{"lines": ["بند تجهيز تجريبي 1", "بند تجهيز تجريبي 2"]}'::jsonb
        when 'safety' then '{"in": {"lines": ["بند سلامة تجريبي 1", "بند سلامة تجريبي 2"], "signers": ["theatre_anaesthetist"]}, "cut": {"lines": ["بند سلامة تجريبي 3"], "signers": ["theatre_surgeon"]}, "out": {"lines": ["بند سلامة تجريبي 4"], "signers": ["theatre_surgeon", "theatre_nurse"]}}'::jsonb
        else '{"text": "نص تجريبي. يكتبه المستشفى ويعتمده مدير العمليات.", "signers": ["patient", "surgeon", "anaesthetist"]}'::jsonb end) from hospital.branches b where b.branch_id = p_branch and b.setup_mode)) $$;
create function hospital.op_lines(p jsonb, p_max integer, p_message text) returns jsonb language plpgsql immutable set search_path = pg_catalog as $$
declare v jsonb;
begin
  if jsonb_typeof(p) is distinct from 'array' then raise exception '%', p_message; end if;
  select jsonb_agg(btrim(x) order by n) into v from jsonb_array_elements_text(p) with ordinality u(x, n) where btrim(x) <> '';
  if v is null or jsonb_array_length(v) > p_max or exists (select 1 from jsonb_array_elements_text(v) x where length(x) > 200) then raise exception '%', p_message; end if;
  return v;
end $$;
create function hospital.op_who(p jsonb, p_of text[], p_message text) returns jsonb language plpgsql immutable set search_path = pg_catalog as $$
begin
  if jsonb_typeof(p) is distinct from 'array' or p = '[]' or exists (select 1 from jsonb_array_elements_text(p) x where not x = any(p_of)) then raise exception '%', p_message; end if;
  return (select jsonb_agg(o order by n) from unnest(p_of) with ordinality u(o, n) where p ? o);
end $$;
create function hospital.op_body(p_kind text, p jsonb) returns jsonb language plpgsql immutable set search_path = pg_catalog as $$
declare v jsonb := '{}'; k text; t text;
begin
  if p_kind = 'ready' then return jsonb_build_object('lines', hospital.op_lines(p->'lines', 30, 'اكتب بنود التجهيز، كل سطر بند'));
  elsif p_kind = 'safety' then
    for k, t in select * from (values ('in', 'قبل التخدير'), ('cut', 'قبل الشق الجراحي'), ('out', 'قبل خروج المريض')) z(a, b) loop
      v := v || jsonb_build_object(k, jsonb_build_object('lines', hospital.op_lines(p->k->'lines', 30, 'اكتب بنود مرحلة ' || t || '، كل سطر بند'), 'signers', hospital.op_who(p->k->'signers', array['theatre_surgeon', 'theatre_anaesthetist', 'theatre_nurse'], 'اختر من يوقّع مرحلة ' || t)));
    end loop;
    return v;
  end if;
  return jsonb_build_object('text', hospital.need(p->>'text', 10, 8000, 'اكتب نص الإقرار'), 'signers', hospital.op_who(p->'signers', array['patient', 'surgeon', 'anaesthetist', 'witness'], 'اختر من يوقّع الإقرار'));
end $$;

-- ───────────────────────── what is still open ─────────────────────────
-- the steps before the room that are not done. waived = the medical director, or the duty doctor in his place, said it may be completed later
create function hospital.op_open_steps(p_op uuid) returns table(step text, label text, waived boolean) language sql stable security definer set search_path = pg_catalog, public as $$
  select x.step, x.label, exists (select 1 from hospital.op_waivers w where w.op_id = p_op and w.step = x.step) from (
    select 'r:' || r.id step, r.line label, 0 o, r.n::bigint n from hospital.op_ready r where r.op_id = p_op and r.done_at is null
    union all select 'f:' || k.kind, k.label, 1, k.n from (values ('surgery', 'إقرار الجراحة موقّع', 1), ('anaesthesia', 'إقرار التخدير موقّع', 2)) k(kind, label, n) where not exists (select 1 from hospital.op_forms f where f.op_id = p_op and f.kind = k.kind and f.replaced_at is null)
    union all select 'p:' || i.id, 'موافقة الجهة: ' || i.name, 2, i.n from hospital.op_items i where i.op_id = p_op and i.needs_payer and i.payer_state <> 'approved' and i.dropped_at is null) x order by x.o, x.n $$;
-- what the closing still waits for
create function hospital.op_close_missing(p_op uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(x.t order by x.o), '[]') from (
    select 1 o, 'مراحل السلامة الثلاث' t from hospital.operations o where o.id = p_op and (select count(*) from hospital.op_stages s where s.op_id = o.id and s.done_at is not null) < 3
    union all select 2, 'وقت العودة إلى القسم' from hospital.operations o where o.id = p_op and o.back_at is null
    union all select 3, 'خطوة مؤجلة: ' || s.label from hospital.op_open_steps(p_op) s where not (s.step like 'p:%' and exists (select 1 from hospital.op_items i where 'p:' || i.id = s.step and i.payer_state = 'refused' and i.used > 0))
    union all select 4, 'المستخدم من: ' || i.name from hospital.op_items i where i.op_id = p_op and i.dropped_at is null and i.used is null
    union all select 5, 'توقيعا الصنف: ' || i.name from hospital.op_items i where i.op_id = p_op and i.dropped_at is null and i.kind <> 'kit' and i.signed_at is null
    union all select 6, 'تشغيلة الغرسة وموردها وصورة الملصق: ' || i.name from hospital.op_items i where i.op_id = p_op and i.dropped_at is null and i.kind = 'implant' and i.used > 0 and (i.lot = '' or i.supplier = '' or i.sticker is null)
    union all select 7, 'تأكيد تسليم المرتجع للمخزن' from hospital.operations o where o.id = p_op and o.returned_at is null and exists (select 1 from hospital.op_items i where i.op_id = p_op and i.dropped_at is null and i.used < i.qty)) x $$;
create function hospital.op_state(o hospital.operations) returns text language sql immutable set search_path = pg_catalog as $$
  select case when o.cancelled_at is not null then 'cancelled' when o.closed_at is not null then 'closed' when o.back_at is not null then 'back' when o.recovery_at is not null then 'recovery' when o.end_at is not null then 'ended' when o.in_at is not null then 'running' else 'booked' end $$;

-- FOR THE PATIENT'S ACCOUNT (the case file reads it; no client can call it): one row per thing that should reach the account of this operation's stay.
--   source: stable and unique, so a second reading never adds the same row twice · kind: room, room_over, surgeon, assistant, anaesthetist, nurse, other, recovery, kit, extra, implant, rental
--   qty + unit: what was recorded (kit and items: what was USED, after the returns) · waits: why it must not be charged yet, or null
--   ready: the operation is closed and nothing is waited for · is_test: recorded in setup mode. No amount is here: the operations service does not know any.
create function hospital.operation_account(p_branch uuid, p_op uuid) returns table(source text, stay_id uuid, kind text, item text, qty numeric, unit text, waits text, ready boolean, is_test boolean) language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (select * from hospital.operations where id = p_op and branch_id = p_branch and cancelled_at is null and in_at is not null)
  select 'op:' || o.id || ':' || x.src, o.stay_id, x.kind, x.item, x.qty, x.unit, x.waits, o.closed_at is not null and x.waits is null, o.is_test from o cross join lateral (
    select 1 g, 0::bigint n, 'room' src, 'room' kind, 'فتح غرفة العمليات · ' || o.category item, 1::numeric qty, 'عملية' unit, null::text waits
    union all select 2, 0, 'room_over', 'room_over', 'وقت زائد عن المقرر', floor(extract(epoch from o.left_at - o.in_at) / 60) - o.minutes, 'دقيقة', null where floor(extract(epoch from o.left_at - o.in_at) / 60) > o.minutes
    union all select 3, t.id, 'team:' || t.id, t.role, t.name, 1, 'عضو', null from hospital.op_team t where t.op_id = o.id and t.ended_at is null
    union all select 4, 0, 'recovery', 'recovery', 'الإفاقة', greatest(1, floor(extract(epoch from o.back_at - o.recovery_at) / 60)), 'دقيقة', null where o.recovery_at is not null and o.back_at is not null
    union all select 5 + array_position(array['kit', 'extra', 'implant', 'rental'], i.kind), i.n, 'item:' || i.id, i.kind, i.name, i.used, 'عدد',
        case when i.kind <> 'kit' and i.signed_at is null then 'ينتظر التوقيعين' when i.payer_state = 'waiting' then 'ينتظر موافقة الجهة' when i.payer_state = 'refused' then 'رفضت الجهة' end
      from hospital.op_items i where i.op_id = o.id and i.dropped_at is null and i.used > 0) x order by x.g, x.n $$;

-- ───────────────────────── reading ─────────────────────────
create function hospital.op_clean(o hospital.operations) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when o.left_at is null then null when o.cleaned_at is not null then 'clean' when o.clean_job is null then 'manual'
    else (select case when j.done_at is not null then 'clean' when j.started_at is not null then 'now' else 'waiting' end from hospital.clean_jobs j where j.id = o.clean_job) end $$;
create function hospital.op_signs_json(p_stage bigint, p_item uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_object_agg(s.duty, jsonb_build_object('by', hospital.who(s.by_id), 'at', s.at, 'sig', s.sig)), '{}') from hospital.op_signs s where s.stage_id = p_stage or s.item_id = p_item $$;
create function hospital.op_json(p_branch uuid, p_op uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', o.id, 'in_at', o.in_at, 'anaesthesia_at', o.anaesthesia_at, 'incision_at', o.incision_at, 'end_at', o.end_at, 'recovery_at', o.recovery_at, 'back_at', o.back_at, 'left_at', o.left_at, 'closed_at', o.closed_at, 'returned_at', o.returned_at,
    'returned_by', hospital.who(o.returned_by), 'next', coalesce('b:' || o.next_bed, 'u:' || o.next_unit), 'next_name', coalesce((select name from inpatient.beds where id = o.next_bed), (select name from inpatient.units where id = o.next_unit)),
    'back_name', (select name from inpatient.units where id = o.back_unit),
    'payer', y.payer, 'payer_name', y.source_name, 'stay_open', y.ended_at is null,
    'move', case when o.back_at is not null and y.ended_at is null and d.unit_id <> o.back_unit then jsonb_build_object('from', d.name, 'to', (select name from inpatient.units where id = o.back_unit), 'can', inpatient.may('move'),
        'beds', case when inpatient.may('move') then (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'name', z.name) order by z.sort, z.id), '[]') from inpatient.beds z where z.unit_id = o.back_unit and z.active
          and not exists (select 1 from inpatient.stay_beds q where q.bed_id = z.id and q.ended_at is null) and not exists (select 1 from inpatient.cleanings q where q.bed_id = z.id and q.ended_at is null)) end) end,
    'ready', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'line', r.line, 'note', r.note, 'by', hospital.who(r.by_id), 'at', r.done_at) order by r.n), '[]') from hospital.op_ready r where r.op_id = o.id),
    'forms', (select coalesce(jsonb_object_agg(f.kind, jsonb_build_object('who', f.who, 'signer', f.signer, 'signs', f.signs, 'file', f.file_id, 'by', hospital.who(f.by_id), 'at', f.at)), '{}') from hospital.op_forms f where f.op_id = o.id and f.replaced_at is null),
    'open', (select coalesce(jsonb_agg(jsonb_build_object('step', s.step, 'label', s.label, 'waived', s.waived)), '[]') from hospital.op_open_steps(o.id) s),
    'waivers', (select coalesce(jsonb_agg(jsonb_build_object('step', w.step, 'label', w.label, 'reason', w.reason, 'by', hospital.who(w.by_id), 'duty', (select name from hospital.duties where code = w.duty), 'at', w.at) order by w.id), '[]') from hospital.op_waivers w where w.op_id = o.id),
    'stages', (select coalesce(jsonb_object_agg(s.stage, jsonb_build_object('lines', s.lines, 'need', s.need, 'gauze', s.gauze, 'tools', s.tools, 'gauze_added', s.gauze_added, 'tools_added', s.tools_added, 'samples', s.samples, 'at', s.opened_at, 'done_at', s.done_at,
        'signs', hospital.op_signs_json(s.id, null))), '{}') from hospital.op_stages s where s.op_id = o.id),
    'counts', (select coalesce(jsonb_agg(jsonb_build_object('ok', c.ok, 'gauze', c.gauze_before + c.gauze_added, 'gauze_after', c.gauze_after, 'tools', c.tools_before + c.tools_added, 'tools_after', c.tools_after, 'by', hospital.who(c.by_id), 'at', c.at) order by c.id desc), '[]') from hospital.op_counts c where c.op_id = o.id),
    'team', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'role', t.role, 'name', t.name) order by array_position(array['surgeon', 'assistant', 'anaesthetist', 'nurse', 'other'], t.role), t.id), '[]') from hospital.op_team t where t.op_id = o.id and t.ended_at is null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'kind', i.kind, 'name', i.name, 'qty', trim_scale(i.qty), 'used', trim_scale(i.used), 'lot', i.lot, 'supplier', i.supplier, 'sticker', i.sticker, 'payer_state', i.payer_state, 'payer_no', i.payer_no, 'payer_file', i.payer_file,
        'payer_note', i.payer_note, 'payer_by', hospital.who(i.payer_by), 'payer_at', i.payer_at, 'signed_at', i.signed_at, 'signs', hospital.op_signs_json(null, i.id), 'at', i.at) order by i.n), '[]') from hospital.op_items i where i.op_id = o.id and i.dropped_at is null),
    'account', (select coalesce(jsonb_agg(jsonb_build_object('kind', a.kind, 'item', a.item, 'qty', trim_scale(a.qty), 'unit', a.unit, 'waits', a.waits)), '[]') from hospital.operation_account(p_branch, o.id) a),
    'close_missing', hospital.op_close_missing(o.id))
  from hospital.operations o join inpatient.stays y on y.id = o.stay_id left join inpatient.stay_beds g on g.stay_id = y.id and g.ended_at is null left join inpatient.beds d on d.id = g.bed_id where o.id = p_op and o.branch_id = p_branch $$;

create function hospital.operations_board(p_branch uuid, p_op uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select hospital.common(p_branch, 'operations') || jsonb_build_object(
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'kind', d.kind, 'active', d.active) order by d.sort, d.id), '[]') from inpatient.beds d where d.branch_id = p_branch and d.kind in ('operating_room', 'recovery')),
    'units_all', (select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'name', u.name) order by u.sort, u.id), '[]') from inpatient.units u where u.branch_id = p_branch and u.counted),
    'ops', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'no', o.no, 'test', o.is_test, 'patient', p.full_name, 'file_no', p.patient_code, 'name', o.name, 'category', o.category, 'guide_id', o.guide_id, 'stay_id', o.stay_id, 'room_id', o.room_id, 'starts_at', o.starts_at, 'ends_at', o.ends_at,
        'minutes', o.minutes, 'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia, 'state', hospital.op_state(o), 'clean', hospital.op_clean(o), 'in_at', o.in_at, 'left_at', o.left_at, 'closed_at', o.closed_at,
        'from', (select u.name || ' · ' || d.name from inpatient.stay_beds g join inpatient.beds d on d.id = g.bed_id join inpatient.units u on u.id = d.unit_id where g.stay_id = o.stay_id and g.ended_at is null),
        'missing', (select coalesce(jsonb_agg(s.label) filter (where not s.waived), '[]') from hospital.op_open_steps(o.id) s), 'later', (select count(*) from hospital.op_open_steps(o.id) s where s.waived)) order by o.starts_at, o.no), '[]')
      from hospital.operations o join public.patients p on p.id = o.patient_id and p.branch_id = p_branch where o.branch_id = p_branch and o.cancelled_at is null and (o.closed_at is null or o.closed_at > now() - interval '30 days')),
    'stays', case when hospital.has_duty(p_branch, array['admission_office']) then (select coalesce(jsonb_agg(jsonb_build_object('id', s.stay_id, 'patient', s.patient, 'file_no', p.patient_code, 'place', s.unit || ' · ' || s.place, 'payer', y.payer)), '[]')
      from hospital.stays_now(p_branch) s join inpatient.stays y on y.id = s.stay_id join public.patients p on p.id = s.patient_id) else '[]' end,
    'doctors', (select coalesce(jsonb_agg(x.n order by x.n), '[]') from (select full_name n from clinic_people.people where branch_id = p_branch and kind in ('doctor', 'both') and status = 'active' union select surgeon from hospital.operations where branch_id = p_branch union select anaesthetist from hospital.operations where branch_id = p_branch) x),
    'suppliers', (select coalesce(jsonb_agg(x.s order by x.s), '[]') from (select distinct supplier s from hospital.op_items where branch_id = p_branch and supplier <> '') x),
    'guide', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'category', g.category, 'minutes', g.minutes, 'kit', g.kit, 'active', g.active) order by g.name), '[]') from hospital.op_guide g where g.branch_id = p_branch),
    'wording', (select jsonb_object_agg(k, hospital.op_wording(p_branch, k)) from unnest(array['ready', 'safety', 'form_surgery', 'form_anaesthesia']) k),
    'texts', case when hospital.has_duty(p_branch, array['theatre_manager', 'medical_manager']) then (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kind', t.kind, 'version', t.version, 'body', t.body, 'by', hospital.who(t.made_by), 'at', t.made_at, 'approved_by', hospital.who(t.approved_by), 'approved_at', t.approved_at,
        'retired_at', t.retired_at) order by t.kind, t.version desc), '[]') from hospital.op_texts t where t.branch_id = p_branch) else '[]' end,
    'op', case when p_op is not null then hospital.op_json(p_branch, p_op) end) $$;
create function public.hospital_operations(p_branch uuid, p_op uuid default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'operations'); return hospital.operations_board(p_branch, p_op); end $$;

-- ───────────────────────── writing ─────────────────────────
-- writes one signature; the caller must hold the duty. Answers true when every needed signature is there
create function hospital.op_sign(p_branch uuid, p_stage bigint, p_item uuid, p_need text[], p_duty text, p_sig text, p_me uuid) returns boolean language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_duty is null or not p_duty = any(p_need) then raise exception 'اختر من يوقّع'; end if;
  if not hospital.has_duty(p_branch, array[p_duty]) then raise exception 'هذا التوقيع ليس من اختصاصك' using errcode = '42501'; end if;
  if exists (select 1 from hospital.op_signs s where (s.stage_id = p_stage or s.item_id = p_item) and s.duty = p_duty) then raise exception 'تم هذا التوقيع من قبل'; end if;
  if exists (select 1 from hospital.op_signs s where (s.stage_id = p_stage or s.item_id = p_item) and s.by_id = p_me) then raise exception 'التوقيعان لشخصين مختلفين' using errcode = '42501'; end if;
  insert into hospital.op_signs(branch_id, stage_id, item_id, duty, by_id, sig) values (p_branch, p_stage, p_item, p_duty, p_me, hospital.sig(p_sig));
  return (select count(*) from hospital.op_signs s where s.stage_id = p_stage or s.item_id = p_item) >= cardinality(p_need);
end $$;
create function hospital.op_kit(p jsonb) returns jsonb language plpgsql immutable set search_path = pg_catalog as $$
declare l jsonb; v jsonb := '[]';
begin
  if p is null or p = 'null' then return v; end if;
  if jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 100 then raise exception 'اكتب الأصناف، كل سطر صنف وعدده'; end if;
  for l in select * from jsonb_array_elements(p) loop
    v := v || jsonb_build_object('name', hospital.need(l->>'name', 1, 120, 'اكتب اسم كل صنف'), 'qty', hospital.num(l->>'qty', 0.001, 9999, 'اكتب عدد: ' || coalesce(left(l->>'name', 60), 'الصنف')));
  end loop;
  return v;
end $$;

create function public.hospital_operations_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o hospital.operations; g hospital.op_guide; y inpatient.stays; i hospital.op_items; s hospital.op_stages; b hospital.op_stages; t hospital.op_texts; w jsonb; l jsonb; v uuid; f uuid; k text; m text; q text; n integer; a integer; c integer; e integer;
  at_ timestamptz; prev timestamptz; nxt timestamptz; setup boolean; bad boolean := false; signed boolean;
  steps constant text[] := array['in', 'anaesthesia', 'incision', 'end', 'recovery', 'back']; names constant text[] := array['دخول الغرفة', 'بدء التخدير', 'الشق الجراحي', 'انتهاء العملية', 'الإفاقة', 'العودة إلى القسم'];
begin
  me := hospital.access(p_branch, 'operations', case
    when p_action in ('book', 'cancel') then array['admission_office']
    when p_action in ('ready', 'form', 'time', 'team_add', 'team_end', 'item_add') then array['theatre_nurse', 'theatre_manager', 'theatre_surgeon', 'theatre_anaesthetist']
    when p_action in ('stage', 'stage_sign') then array['theatre_nurse', 'theatre_surgeon', 'theatre_anaesthetist']
    when p_action = 'waive' then array['medical_manager', 'duty_doctor']
    when p_action = 'payer' then array['theatre_approvals']
    when p_action = 'item_sign' then array['theatre_surgeon', 'theatre_manager']
    when p_action in ('kit_issue', 'item_use', 'item_drop', 'kit_back', 'cleaned', 'close') then array['theatre_nurse', 'theatre_manager']
    when p_action = 'move' then null                                         -- the bed board's own function decides who may
    when p_action = 'text_save' then array['theatre_manager', 'medical_manager']
    else array['theatre_manager'] end);                                       -- guide_save, text_approve, time_fix, count_fix
  select setup_mode into setup from hospital.branches where branch_id = p_branch;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'بيانات غير كاملة'; end if;

  -- ── settings ──
  if p_action = 'guide_save' then
    m := hospital.need(p->>'name', 2, 120, 'اكتب اسم العملية'); q := hospital.need(p->>'category', 1, 40, 'اكتب الفئة'); n := hospital.num(p->>'minutes', 5, 1440, 'اكتب المدة المعتادة بالدقائق، من 5 إلى 1440')::int; w := hospital.op_kit(p->'kit');
    if exists (select 1 from hospital.op_guide z where z.branch_id = p_branch and z.name = m and z.id is distinct from nullif(p->>'id', '')::int) then raise exception 'العملية مسجلة من قبل'; end if;
    if nullif(p->>'id', '') is null then insert into hospital.op_guide(branch_id, name, category, minutes, kit, updated_by) values (p_branch, m, q, n, w, me) returning * into g; l := null;
    else
      select to_jsonb(z) into l from hospital.op_guide z where z.id = (p->>'id')::int and z.branch_id = p_branch for update;
      if l is null then raise exception 'العملية غير موجودة'; end if;
      update hospital.op_guide set name = m, category = q, minutes = n, kit = w, active = coalesce((p->>'active')::boolean, true), updated_by = me, updated_at = now() where id = (p->>'id')::int returning * into g;
    end if;
    perform hospital.log(p_branch, 'operations', me, p_action, g.id::text, l, to_jsonb(g));
    return hospital.operations_board(p_branch, null);
  elsif p_action = 'text_save' then
    k := hospital.pick(p->>'kind', array['ready', 'safety', 'form_surgery', 'form_anaesthesia'], 'اختر النص'); w := hospital.op_body(k, p->'body');
    perform 1 from hospital.branches where branch_id = p_branch for update;      -- two people saving at once get two numbers
    insert into hospital.op_texts(branch_id, kind, version, body, made_by) values (p_branch, k, (select coalesce(max(version), 0) + 1 from hospital.op_texts where branch_id = p_branch and kind = k), w, me) returning * into t;
    perform hospital.log(p_branch, 'operations', me, p_action, t.id::text, null, jsonb_build_object('kind', k, 'version', t.version));
    return hospital.operations_board(p_branch, null);
  elsif p_action = 'text_approve' then
    select * into t from hospital.op_texts where id = nullif(p->>'id', '')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'النص غير موجود'; end if;
    if t.approved_at is not null then raise exception 'هذه النسخة معتمدة من قبل'; end if;
    update hospital.op_texts set retired_at = now() where branch_id = p_branch and kind = t.kind and approved_at is not null and retired_at is null;
    update hospital.op_texts set approved_at = now(), approved_by = me where id = t.id;
    perform hospital.log(p_branch, 'operations', me, p_action, t.id::text, null, jsonb_build_object('kind', t.kind, 'version', t.version));
    return hospital.operations_board(p_branch, null);
  end if;

  if nullif(p->>'op', '') is not null then
    select * into o from hospital.operations where id = (p->>'op')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'العملية غير موجودة'; end if;
    if o.cancelled_at is not null then raise exception 'العملية ملغاة'; end if;
    if o.closed_at is not null and p_action <> 'move' and p_action <> 'cleaned' then raise exception 'العملية منتهية ولا تُعدَّل'; end if;
  elsif p_action <> 'book' then raise exception 'اختر العملية';
  end if;

  -- ── booking ──
  if p_action = 'book' then
    if o.in_at is not null then raise exception 'دخل المريض الغرفة. لا يُعدَّل الحجز'; end if;
    if not setup then
      select string_agg(z.label, '، ') into m from (values ('ready', 'قائمة التجهيز'), ('safety', 'قائمة السلامة الجراحية'), ('form_surgery', 'إقرار الجراحة'), ('form_anaesthesia', 'إقرار التخدير')) z(kind, label) where hospital.op_wording(p_branch, z.kind) is null;
      if m is not null then raise exception 'لم يعتمد مدير العمليات بعد: %', m; end if;
    end if;
    select z.* into y from inpatient.stays z where z.id = coalesce(o.stay_id, nullif(p->>'stay', '')::uuid) and z.branch_id = p_branch and z.ended_at is null;
    if not found then raise exception 'اختر المريض من الملفات المفتوحة'; end if;
    select * into g from hospital.op_guide where id = nullif(p->>'guide', '')::int and branch_id = p_branch and (active or id = o.guide_id);
    if not found then raise exception 'اختر العملية من الدليل'; end if;
    k := hospital.pick(p->>'anaesthesia', array['general', 'spinal', 'local'], 'اختر التخدير');
    if not exists (select 1 from inpatient.beds d where d.id = nullif(p->>'room', '')::int and d.branch_id = p_branch and d.kind = 'operating_room' and d.active) then raise exception 'اختر غرفة العمليات'; end if;
    perform 1 from inpatient.beds where id = (p->>'room')::int for update;      -- one booking of a room at a time
    at_ := inpatient.at(p->>'starts'); n := hospital.num(p->>'minutes', 5, 1440, 'اكتب المدة المتوقعة بالدقائق، من 5 إلى 1440')::int;
    if at_ < now() - interval '10 minutes' and at_ is distinct from o.starts_at then raise exception 'الموعد فات'; end if;
    if at_ > now() + interval '180 days' then raise exception 'الموعد بعيد جدًا'; end if;
    select z.starts_at, z.ends_at into prev, nxt from hospital.operations z where z.branch_id = p_branch and z.room_id = (p->>'room')::int and z.cancelled_at is null and z.id is distinct from o.id
      and tstzrange(z.starts_at, z.ends_at) && tstzrange(at_ - make_interval(mins => coalesce(hospital.setting_int(p_branch, 'op_gap_minutes'), 0)), at_ + make_interval(mins => n + coalesce(hospital.setting_int(p_branch, 'op_gap_minutes'), 0))) order by z.starts_at limit 1;
    if found then raise exception 'الغرفة محجوزة من % إلى %', inpatient.hm(prev), inpatient.hm(nxt) using errcode = '23P01'; end if;
    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null and z.id is distinct from o.id and tstzrange(z.starts_at, z.ends_at) && tstzrange(at_, at_ + make_interval(mins => n))) then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
    if o.id is null then
      insert into hospital.operations(branch_id, no, is_test, stay_id, patient_id, guide_id, name, category, room_id, starts_at, ends_at, minutes, surgeon, anaesthetist, anaesthesia, created_by)
        values (p_branch, hospital.next_no(p_branch, 'operation', 'ع-'), setup, y.id, y.patient_id, g.id, g.name, g.category, (p->>'room')::int, at_, at_ + make_interval(mins => n), n,
                hospital.need(p->>'surgeon', 2, 120, 'اختر الجراح'), hospital.need(p->>'anaesthetist', 2, 120, 'اختر طبيب التخدير'), k, me) returning * into o;
      insert into hospital.op_ready(branch_id, op_id, n, line) select p_branch, o.id, z.n, z.x from jsonb_array_elements_text(hospital.op_wording(p_branch, 'ready')->'body'->'lines') with ordinality z(x, n);
      insert into hospital.op_team(branch_id, op_id, role, name, by_id) values (p_branch, o.id, 'surgeon', o.surgeon, me), (p_branch, o.id, 'anaesthetist', o.anaesthetist, me);
      perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'حجز عملية', o.no || ' · ' || (select name from inpatient.beds where id = o.room_id) || ' · ' || inpatient.hm(o.starts_at));
      perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes));
    else
      l := jsonb_build_object('guide', o.guide_id, 'room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes, 'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia);
      update hospital.op_team z set ended_at = now(), ended_by = me where z.op_id = o.id and z.ended_at is null and ((z.role = 'surgeon' and z.name = o.surgeon and z.name <> btrim(p->>'surgeon')) or (z.role = 'anaesthetist' and z.name = o.anaesthetist and z.name <> btrim(p->>'anaesthetist')));
      update hospital.operations set guide_id = g.id, name = g.name, category = g.category, room_id = (p->>'room')::int, starts_at = at_, ends_at = at_ + make_interval(mins => n), minutes = n, surgeon = hospital.need(p->>'surgeon', 2, 120, 'اختر الجراح'),
        anaesthetist = hospital.need(p->>'anaesthetist', 2, 120, 'اختر طبيب التخدير'), anaesthesia = k where id = o.id returning * into o;
      insert into hospital.op_team(branch_id, op_id, role, name, by_id) values (p_branch, o.id, 'surgeon', o.surgeon, me), (p_branch, o.id, 'anaesthetist', o.anaesthetist, me) on conflict do nothing;
      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l, jsonb_build_object('guide', o.guide_id, 'room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes, 'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia));
    end if;
    return hospital.operations_board(p_branch, o.id);
  elsif p_action = 'cancel' then
    if o.in_at is not null then raise exception 'دخل المريض الغرفة. لا يُلغى الحجز'; end if;
    update hospital.operations set cancelled_at = now(), cancelled_by = me, cancel_reason = hospital.need(p->>'reason', 3, 300, 'اكتب سبب الإلغاء') where id = o.id;
    perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'إلغاء عملية', o.no);
    perform hospital.log(p_branch, 'operations', me, 'cancelled', o.id::text, null, null, p->>'reason');
    return hospital.operations_board(p_branch, null);

  -- ── before the room ──
  elsif p_action = 'ready' then
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الحالة'; end if;
    if not (p->>'ok')::boolean and o.in_at is not null then raise exception 'دخل المريض الغرفة. لا يُلغى بند تم'; end if;
    update hospital.op_ready set done_at = case when (p->>'ok')::boolean then now() end, by_id = case when (p->>'ok')::boolean then me end, note = left(btrim(coalesce(p->>'note', '')), 200)
      where id = nullif(p->>'id', '')::bigint and op_id = o.id and (done_at is null) = (p->>'ok')::boolean;
    if not found then raise exception 'تغيّر هذا البند. راجع القائمة'; end if;
  elsif p_action = 'form' then
    k := hospital.pick(p->>'kind', array['surgery', 'anaesthesia'], 'اختر الإقرار'); w := hospital.op_wording(p_branch, 'form_' || k);
    if w is null then raise exception 'نص الإقرار غير معتمد'; end if;
    q := hospital.pick(p->>'who', array['patient', 'guardian', 'delegate'], 'اختر من وقّع');
    if q <> 'patient' then m := hospital.need(p->>'signer', 2, 120, 'اكتب اسم من وقّع'); end if;
    l := hospital.op_who(p->'signs', array['patient', 'surgeon', 'anaesthetist', 'witness'], 'حدد التوقيعات الموجودة على الإقرار');
    if not l @> (w->'body'->'signers') then raise exception 'ينقص الإقرار توقيع مطلوب'; end if;
    f := hospital.file_add(p_branch, 'operations', 'photo', 'إقرار · ' || o.no, p->'picture', me);
    update hospital.op_forms set replaced_at = now() where op_id = o.id and kind = k and replaced_at is null;
    insert into hospital.op_forms(branch_id, op_id, kind, who, signer, signs, file_id, text_id, by_id) values (p_branch, o.id, k, q, coalesce(m, ''), array(select jsonb_array_elements_text(l)), f, (w->>'id')::uuid, me);
  elsif p_action = 'waive' then
    if jsonb_typeof(p->'steps') is distinct from 'array' or p->'steps' = '[]' then raise exception 'اختر الخطوات التي تُستكمل لاحقًا'; end if;
    m := hospital.need(p->>'reason', 5, 300, 'اكتب السبب');
    k := case when hospital.has_duty(p_branch, array['medical_manager']) then 'medical_manager' else 'duty_doctor' end; q := '';
    for m, l in select z.x, to_jsonb(u) from jsonb_array_elements_text(p->'steps') z(x) left join hospital.op_open_steps(o.id) u on u.step = z.x loop
      if l->>'step' is null then raise exception 'تغيّرت الخطوات. راجع القائمة'; end if;
      if (l->>'waived')::boolean then continue; end if;
      if m like 'p:%' and hospital.setting(p_branch, 'op_waive_payer') is distinct from 'true' then raise exception 'لا تبدأ العملية قبل وصول موافقة الجهة على الغرسة'; end if;
      insert into hospital.op_waivers(branch_id, op_id, step, label, reason, duty, by_id) values (p_branch, o.id, m, l->>'label', btrim(p->>'reason'), k, me); q := q || case when q = '' then '' else '، ' end || (l->>'label');
    end loop;
    if q = '' then raise exception 'هذه الخطوات مؤجلة من قبل'; end if;
    perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'حالة منقذة للحياة: خطوات تُستكمل لاحقًا', o.no || ' · ' || q, true);
  elsif p_action = 'payer' then
    if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر رد الجهة'; end if;
    select * into i from hospital.op_items where id = nullif(p->>'id', '')::uuid and op_id = o.id and dropped_at is null and needs_payer for update;
    if not found then raise exception 'الغرسة غير موجودة'; end if;
    if i.payer_state = 'approved' then raise exception 'الموافقة مسجلة من قبل'; end if;
    if (p->>'ok')::boolean then
      m := hospital.need(p->>'no', 1, 60, 'اكتب رقم الموافقة'); f := hospital.file_add(p_branch, 'operations', 'photo', 'موافقة غرسة · ' || o.no, p->'picture', me);
      update hospital.op_items set payer_state = 'approved', payer_no = m, payer_file = f, payer_note = '', payer_by = me, payer_at = now() where id = i.id;
    else update hospital.op_items set payer_state = 'refused', payer_note = hospital.need(p->>'note', 3, 300, 'اكتب رد الجهة'), payer_by = me, payer_at = now() where id = i.id; end if;
    perform hospital.notify(p_branch, 'operations', 'theatre_manager', case when (p->>'ok')::boolean then 'وصلت موافقة الجهة' else 'رفضت الجهة الغرسة' end, o.no || ' · ' || i.name, not (p->>'ok')::boolean);

  -- ── the three stages ──
  elsif p_action = 'stage' then
    k := hospital.pick(p->>'stage', array['in', 'cut', 'out'], 'اختر المرحلة'); w := hospital.op_wording(p_branch, 'safety');
    if w is null then raise exception 'قائمة السلامة غير معتمدة'; end if;
    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
    if k = 'in' and o.in_at is null then raise exception 'سجّل دخول الغرفة أولًا'; end if;
    if k = 'cut' and o.anaesthesia_at is null then raise exception 'سجّل بدء التخدير أولًا'; end if;
    if k = 'out' and o.incision_at is null then raise exception 'سجّل الشق الجراحي أولًا'; end if;
    l := w->'body'->k->'lines';
    if jsonb_typeof(p->'ok') is distinct from 'array' or (select count(distinct x) from jsonb_array_elements_text(p->'ok') x where x ~ '^\d{1,2}$' and x::int < jsonb_array_length(l)) < jsonb_array_length(l) then raise exception 'أكّد كل بنود المرحلة'; end if;
    if k <> 'in' then
      n := hospital.num(p->>'gauze', 0, 9999, 'اكتب عدد الشاش')::int; a := hospital.num(p->>'tools', 0, 9999, 'اكتب عدد الآلات')::int;
    end if;
    if k = 'out' then
      select * into b from hospital.op_stages where op_id = o.id and stage = 'cut';
      c := hospital.num(coalesce(nullif(btrim(p->>'gauze_added'), ''), '0'), 0, 9999, 'اكتب عدد الشاش المضاف')::int; e := hospital.num(coalesce(nullif(btrim(p->>'tools_added'), ''), '0'), 0, 9999, 'اكتب عدد الآلات المضافة')::int;
      q := hospital.pick(p->>'samples', array['none', 'sent'], 'اختر حالة العينات');
      if not hospital.has_duty(p_branch, array[coalesce(p->>'duty', '')]) then raise exception 'اختر من يوقّع' using errcode = '42501'; end if;
      insert into hospital.op_counts(branch_id, op_id, gauze_before, gauze_added, gauze_after, tools_before, tools_added, tools_after, by_id) values (p_branch, o.id, b.gauze, c, n, b.tools, e, a, me) returning not ok into bad;
    end if;
    if bad then                                                                -- the stage is not written; the count and the alert are
      perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'العدد غير مطابق قبل خروج المريض', o.no || ' · ' || (select name from inpatient.beds where id = o.room_id) || ' · الشاش ' || n || ' من ' || (b.gauze + c) || ' · الآلات ' || a || ' من ' || (b.tools + e), true);
      perform hospital.log(p_branch, 'operations', me, 'count_mismatch', o.id::text, null, p - 'sig');
      return hospital.operations_board(p_branch, o.id) || '{"mismatch": true}';
    end if;
    insert into hospital.op_stages(branch_id, op_id, stage, lines, need, text_id, gauze, tools, gauze_added, tools_added, samples, opened_by)
      values (p_branch, o.id, k, l, array(select jsonb_array_elements_text(w->'body'->k->'signers')), (w->>'id')::uuid, n, a, coalesce(c, 0), coalesce(e, 0), q, me) returning * into s;
    if hospital.op_sign(p_branch, s.id, null, s.need, p->>'duty', p->>'sig', me) then update hospital.op_stages set done_at = now() where id = s.id; end if;
  elsif p_action = 'stage_sign' then
    select * into s from hospital.op_stages where op_id = o.id and stage = p->>'stage' for update;
    if not found then raise exception 'المرحلة لم تبدأ'; end if;
    if s.done_at is not null then raise exception 'اكتملت المرحلة من قبل'; end if;
    if hospital.op_sign(p_branch, s.id, null, s.need, p->>'duty', p->>'sig', me) then update hospital.op_stages set done_at = now() where id = s.id; end if;
  elsif p_action = 'count_fix' then                                            -- a wrong number typed before the incision: the manager, with a reason
    select * into s from hospital.op_stages where op_id = o.id and stage = 'cut' for update;
    if not found or exists (select 1 from hospital.op_stages where op_id = o.id and stage = 'out') then raise exception 'لا يمكن تصحيح العدد الآن'; end if;
    m := hospital.need(p->>'reason', 5, 300, 'اكتب سبب التصحيح');
    update hospital.op_stages set gauze = hospital.num(p->>'gauze', 0, 9999, 'اكتب عدد الشاش')::int, tools = hospital.num(p->>'tools', 0, 9999, 'اكتب عدد الآلات')::int where id = s.id returning * into b;
    perform hospital.log(p_branch, 'operations', me, p_action, o.id::text, jsonb_build_object('gauze', s.gauze, 'tools', s.tools), jsonb_build_object('gauze', b.gauze, 'tools', b.tools), m);
    return hospital.operations_board(p_branch, o.id);

  -- ── the times ──
  elsif p_action in ('time', 'time_fix') then
    k := hospital.pick(p->>'step', steps, 'اختر الوقت'); n := array_position(steps, k); l := to_jsonb(o);
    at_ := case when nullif(p->>'at', '') is null then now() else inpatient.at(p->>'at') end;
    if at_ > now() then raise exception 'الوقت لم يأتِ بعد'; end if;
    select max((l->>(x || '_at'))::timestamptz) into prev from unnest(steps[1:n - 1]) x;
    if at_ < date_trunc('minute', prev) then raise exception '% قبل %', names[n], names[(select max(z) from generate_series(1, n - 1) z where l->>(steps[z] || '_at') is not null)]; end if;
    at_ := greatest(at_, prev);
    if p_action = 'time_fix' then
      if l->>(k || '_at') is null then raise exception 'الوقت غير مسجل'; end if;
      m := hospital.need(p->>'reason', 5, 300, 'اكتب سبب التصحيح');
      select min((l->>(x || '_at'))::timestamptz) into nxt from unnest(steps[n + 1:6]) x;
      if at_ > nxt then raise exception 'الوقت بعد الخطوة التالية'; end if;
      update hospital.operations set in_at = case k when 'in' then at_ else in_at end, anaesthesia_at = case k when 'anaesthesia' then at_ else anaesthesia_at end, incision_at = case k when 'incision' then at_ else incision_at end, end_at = case k when 'end' then at_ else end_at end,
        recovery_at = case k when 'recovery' then at_ else recovery_at end, back_at = case k when 'back' then at_ else back_at end, left_at = case when k = 'recovery' or (k = 'back' and recovery_at is null) then at_ else left_at end where id = o.id;
      perform hospital.log(p_branch, 'operations', me, p_action, o.id::text, jsonb_build_object(k, l->>(k || '_at')), jsonb_build_object(k, at_), m);
      return hospital.operations_board(p_branch, o.id);
    end if;
    if l->>(k || '_at') is not null then raise exception 'سُجّل هذا الوقت من قبل'; end if;
    if k = 'in' then
      if at_ < now() - interval '24 hours' then raise exception 'الوقت قديم'; end if;
      if not exists (select 1 from inpatient.stays z where z.id = o.stay_id and z.ended_at is null) then raise exception 'انتهت إقامة المريض'; end if;
      select string_agg(z.label, '، ') into m from hospital.op_open_steps(o.id) z where not z.waived;
      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
      if exists (select 1 from hospital.operations z where z.room_id = o.room_id and z.in_at is not null and z.left_at is null) then raise exception 'الغرفة فيها مريض آخر الآن' using errcode = '23P01'; end if;
      if exists (select 1 from hospital.operations z where z.stay_id = o.stay_id and z.in_at is not null and z.back_at is null) then raise exception 'المريض في عملية أخرى الآن' using errcode = '23P01'; end if;
      update hospital.operations set in_at = at_ where id = o.id;
    elsif k in ('anaesthesia', 'incision') then
      if (k = 'anaesthesia' and o.in_at is null) or (k = 'incision' and o.anaesthesia_at is null) then raise exception 'سجّل % أولًا', names[n - 1]; end if;
      if not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = case k when 'anaesthesia' then 'in' else 'cut' end and z.done_at is not null) then raise exception 'أكمل مرحلة السلامة أولًا: %', case k when 'anaesthesia' then 'قبل التخدير' else 'قبل الشق الجراحي' end; end if;
      select string_agg(z.label, '، ') into m from hospital.op_open_steps(o.id) z where not z.waived and z.step like 'p:%';
      if m is not null then raise exception 'لا تبدأ العملية قبل: %', m; end if;
      if k = 'anaesthesia' then update hospital.operations set anaesthesia_at = at_ where id = o.id; else update hospital.operations set incision_at = at_ where id = o.id; end if;
    elsif k = 'end' then
      if o.incision_at is null then raise exception 'سجّل % أولًا', names[3]; end if;
      m := coalesce(p->>'next', '');
      if not (m ~ '^b:\d{1,9}$' and exists (select 1 from inpatient.beds z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.kind = 'recovery' and z.active)) and not (m ~ '^u:\d{1,9}$' and exists (select 1 from inpatient.units z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.counted))
        then raise exception 'اختر مكان المريض بعد العملية'; end if;
      update hospital.operations set end_at = at_, next_bed = case when m like 'b:%' then substr(m, 3)::int end, next_unit = case when m like 'u:%' then substr(m, 3)::int end where id = o.id;
    else
      if o.end_at is null then raise exception 'سجّل % أولًا', names[4]; end if;
      if not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then raise exception 'أكمل مرحلة السلامة أولًا: قبل خروج المريض من الغرفة'; end if;
      if k = 'recovery' then
        m := coalesce(nullif(p->>'next', ''), 'b:' || o.next_bed, '');
        if m !~ '^b:\d{1,9}$' or not exists (select 1 from inpatient.beds z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.kind = 'recovery' and z.active) then raise exception 'اختر سرير الإفاقة'; end if;
        if exists (select 1 from hospital.operations z where z.next_bed = substr(m, 3)::int and z.recovery_at is not null and z.back_at is null) then raise exception 'سرير الإفاقة عليه مريض آخر' using errcode = '23P01'; end if;
        update hospital.operations set recovery_at = at_, left_at = at_, next_bed = substr(m, 3)::int, next_unit = null where id = o.id;
      else
        if o.next_bed is not null and o.recovery_at is null then raise exception 'سجّل الإفاقة أولًا'; end if;
        if not exists (select 1 from inpatient.units z where z.id = nullif(p->>'unit', '')::int and z.branch_id = p_branch and z.counted) then raise exception 'اختر القسم'; end if;
        update hospital.operations set back_at = at_, left_at = coalesce(left_at, at_), back_unit = (p->>'unit')::int where id = o.id;
      end if;
      if o.left_at is null then                                                -- the room is empty now: its time is free again, and its cleaning opens
        update hospital.operations set ends_at = greatest(starts_at + interval '1 minute', least(ends_at, left_at)), clean_job = hospital.clean_open(p_branch, 'b:' || room_id) where id = o.id;
      end if;
    end if;
    perform hospital.log(p_branch, 'operations', me, 'time', o.id::text, null, jsonb_build_object('step', k, 'at', at_), left(btrim(coalesce(p->>'note', '')), 300));
    return hospital.operations_board(p_branch, o.id);
  elsif p_action = 'cleaned' then
    if o.left_at is null or o.clean_job is not null or o.cleaned_at is not null then raise exception 'تنظيف الغرفة يُتابع من خدمة النظافة'; end if;
    update hospital.operations set cleaned_at = now(), cleaned_by = me where id = o.id;
  elsif p_action = 'move' then
    if o.back_at is null then raise exception 'سجّل العودة إلى القسم أولًا'; end if;
    perform public.inpatient_act(p_branch, 'move', jsonb_build_object('stay_id', o.stay_id, 'bed_id', p->>'bed', 'reason', 'بعد العملية ' || o.no));

  -- ── the team ──
  elsif p_action = 'team_add' then
    k := hospital.pick(p->>'role', array['surgeon', 'assistant', 'anaesthetist', 'nurse', 'other'], 'اختر الدور'); m := hospital.need(p->>'name', 2, 120, 'اكتب الاسم');
    if exists (select 1 from hospital.op_team where op_id = o.id and role = k and name = m and ended_at is null) then raise exception 'الاسم مسجل في الفريق'; end if;
    insert into hospital.op_team(branch_id, op_id, role, name, by_id) values (p_branch, o.id, k, m, me);
  elsif p_action = 'team_end' then
    update hospital.op_team set ended_at = now(), ended_by = me where id = nullif(p->>'id', '')::bigint and op_id = o.id and ended_at is null;
    if not found then raise exception 'الاسم غير موجود في الفريق'; end if;

  -- ── the supplies: a record only ──
  elsif p_action in ('kit_issue', 'item_add', 'item_use', 'item_drop') and o.returned_at is not null then raise exception 'سُلّم المرتجع للمخزن. لا تُعدَّل الأصناف';
  elsif p_action = 'kit_issue' then
    w := hospital.op_kit(p->'lines');
    if w = '[]' then raise exception 'اكتب صنفًا واحدًا على الأقل'; end if;
    insert into hospital.op_items(branch_id, op_id, kind, name, qty, by_id) select p_branch, o.id, 'kit', x->>'name', (x->>'qty')::numeric, me from jsonb_array_elements(w) x;
  elsif p_action = 'item_add' then
    k := hospital.pick(p->>'kind', array['extra', 'implant', 'rental'], 'اختر النوع'); m := hospital.need(p->>'name', 1, 120, 'اكتب الصنف');
    signed := false;
    if k = 'implant' and (select payer from inpatient.stays where id = o.stay_id) <> 'cash' then
      if jsonb_typeof(p->'needs_payer') is distinct from 'boolean' then raise exception 'اختر: هل تحتاج الغرسة موافقة الجهة؟'; end if; signed := (p->>'needs_payer')::boolean;
    end if;
    insert into hospital.op_items(branch_id, op_id, kind, name, qty, lot, supplier, needs_payer, payer_state, by_id) values (p_branch, o.id, k, m, hospital.num(p->>'qty', 0.001, 9999, 'اكتب العدد'), left(btrim(coalesce(p->>'lot', '')), 60), left(btrim(coalesce(p->>'supplier', '')), 120),
      signed, case when signed then 'waiting' end, me) returning * into i;
    if signed then perform hospital.notify(p_branch, 'operations', 'theatre_approvals', 'غرسة تحتاج موافقة الجهة', o.no || ' · ' || i.name); end if;
    if coalesce(p->>'sig', '') <> '' then perform hospital.op_sign(p_branch, null, i.id, array['theatre_surgeon', 'theatre_manager'], p->>'duty', p->>'sig', me); end if;
  elsif p_action = 'item_sign' then
    select * into i from hospital.op_items where id = nullif(p->>'id', '')::uuid and op_id = o.id and dropped_at is null and kind <> 'kit' for update;
    if not found then raise exception 'الصنف غير موجود'; end if;
    if hospital.op_sign(p_branch, null, i.id, array['theatre_surgeon', 'theatre_manager'], p->>'duty', p->>'sig', me) then update hospital.op_items set signed_at = now() where id = i.id; end if;
  elsif p_action = 'item_use' then                                             -- {lines: [{id, used, lot, supplier, sticker}]}
    if jsonb_typeof(p->'lines') is distinct from 'array' or p->'lines' = '[]' then raise exception 'اكتب المستخدم'; end if;
    for l in select * from jsonb_array_elements(p->'lines') loop
      select * into i from hospital.op_items where id = nullif(l->>'id', '')::uuid and op_id = o.id and dropped_at is null for update;
      if not found then raise exception 'الصنف غير موجود'; end if;
      f := case when jsonb_typeof(l->'sticker') = 'object' then hospital.file_add(p_branch, 'operations', 'photo', 'ملصق غرسة · ' || o.no, l->'sticker', me) else i.sticker end;
      update hospital.op_items set used = hospital.num(l->>'used', 0, i.qty, 'المستخدم من ' || i.name || ': من 0 إلى ' || trim_scale(i.qty)), lot = left(btrim(coalesce(l->>'lot', i.lot)), 60), supplier = left(btrim(coalesce(l->>'supplier', i.supplier)), 120), sticker = f where id = i.id;
    end loop;
  elsif p_action = 'item_drop' then
    m := hospital.need(p->>'reason', 3, 300, 'اكتب سبب الحذف');
    select * into i from hospital.op_items where id = nullif(p->>'id', '')::uuid and op_id = o.id and dropped_at is null for update;
    if not found then raise exception 'الصنف غير موجود'; end if;
    if i.used > 0 then raise exception 'استُخدم الصنف ولا يُحذف'; end if;
    update hospital.op_items set dropped_at = now(), dropped_by = me, drop_reason = m where id = i.id;
  elsif p_action = 'kit_back' then
    if o.returned_at is not null then raise exception 'سُلّم المرتجع من قبل'; end if;
    select string_agg(z.name, '، ') into m from hospital.op_items z where z.op_id = o.id and z.dropped_at is null and z.used is null;
    if m is not null then raise exception 'اكتب المستخدم أولًا: %', m; end if;
    if not exists (select 1 from hospital.op_items z where z.op_id = o.id and z.dropped_at is null and z.used < z.qty) then raise exception 'لا يوجد مرتجع'; end if;
    update hospital.operations set returned_at = now(), returned_by = me where id = o.id;
  elsif p_action = 'close' then
    w := hospital.op_close_missing(o.id);
    if w <> '[]' then raise exception 'ينقص قبل الإنهاء: %', (select string_agg(x, '، ') from jsonb_array_elements_text(w) x); end if;
    update hospital.operations set closed_at = now(), closed_by = me where id = o.id;
  else raise exception 'إجراء غير معروف';
  end if;
  perform hospital.log(p_branch, 'operations', me, p_action, o.id::text, null, p - 'sig' - 'picture' - 'lines', coalesce(p->>'reason', ''));
  return hospital.operations_board(p_branch, o.id);
exception when exclusion_violation then
  if sqlerrm ~ '[؀-ۿ]' then raise; end if;
  raise exception 'الغرفة محجوزة في هذا الوقت' using errcode = '23P01';
when unique_violation then raise exception 'سجّل شخص آخر نفس الخطوة الآن. راجع الشاشة' using errcode = '23505';
end $$;

-- ───────────────────────── rights ─────────────────────────
revoke all on function hospital.op_guard() from public, anon, authenticated;
-- grant-decision: hospital.op_guard
revoke all on function hospital.op_wording(uuid, text) from public, anon, authenticated;
-- grant-decision: hospital.op_wording
revoke all on function hospital.op_open_steps(uuid) from public, anon, authenticated;
-- grant-decision: hospital.op_open_steps
revoke all on function hospital.op_close_missing(uuid) from public, anon, authenticated;
-- grant-decision: hospital.op_close_missing
revoke all on function hospital.operation_account(uuid, uuid) from public, anon, authenticated;
-- grant-decision: hospital.operation_account
revoke all on function hospital.op_clean(hospital.operations) from public, anon, authenticated;
-- grant-decision: hospital.op_clean
revoke all on function hospital.op_signs_json(bigint, uuid) from public, anon, authenticated;
-- grant-decision: hospital.op_signs_json
revoke all on function hospital.op_json(uuid, uuid) from public, anon, authenticated;
-- grant-decision: hospital.op_json
revoke all on function hospital.operations_board(uuid, uuid) from public, anon, authenticated;
-- grant-decision: hospital.operations_board
revoke all on function hospital.op_sign(uuid, bigint, uuid, text[], text, text, uuid) from public, anon, authenticated;
-- grant-decision: hospital.op_sign
revoke all on all functions in schema hospital from public, anon, authenticated;
revoke all on function public.hospital_operations(uuid, uuid) from public, anon;
-- grant-decision: public.hospital_operations
revoke all on function public.hospital_operations_act(uuid, text, jsonb) from public, anon;
-- grant-decision: public.hospital_operations_act
grant execute on function public.hospital_operations(uuid, uuid), public.hospital_operations_act(uuid, text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
insert into dry(step, ok, actual) select 'nothing outside the hospital schema changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
insert into dry(step, ok, actual) select 'every table: row security, the wall, no client right', bool_and(c.relrowsecurity and exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall')
    and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete') and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')), count(*)::text from pg_class c where c.relnamespace = 'hospital'::regnamespace and c.relkind = 'r';
insert into dry(step, ok, actual) select 'inside functions closed to clients, the doors closed to visitors', bool_and(case when n.nspname = 'hospital' then not has_function_privilege('authenticated', p.oid, 'execute') else has_function_privilege('authenticated', p.oid, 'execute') end
    and not has_function_privilege('anon', p.oid, 'execute')), count(*)::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'hospital' or p.proname like 'hospital\_%';
insert into dry(step, ok, actual) select 'this service is off in every branch', count(*) = 0, count(*)::text from hospital.branch_services where service = 'operations' and is_on;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 9);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'op-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'op-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 9 on conflict do nothing;   -- 9 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', (select u from tp where n = p)::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
-- the invented patients are added while nobody is signed in: a trigger stamps a patient with the signed-in person's own branch
select set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claims', '', true);
create temp table pt(id uuid);
with x as (insert into public.patients(full_name, phone, age, branch_id, created_by) select 'مريض تجربة عمليات ' || case n when 1 then 'أول' else 'ثان' end, '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), 30, 'b0000000-0000-4000-8000-000000000002', (select a from tp where n = 1) from generate_series(1, 2) n returning id) insert into pt select id from x;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; sg constant text := 'M10 60L40 20L70 80L100 40L130 70'; pic jsonb := jsonb_build_object('mime', 'image/jpeg', 'b64', encode(decode('ffd8ffe0', 'hex') || decode(repeat('07', 400), 'hex'), 'base64'));
  b jsonb; x jsonb; op text; op2 text; stay uuid[]; bed int; room int; rec int; v uuid; k text; r record; g int; t0 text := to_char((now() + interval '1 minute') at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI');
begin
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'switched off: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations(%L)', z)) q;
  update hospital.branches set support_on = true, setup_mode = true where branch_id = z;
  insert into dry(step, ok, actual) select 'the hospital is on but this service is not: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations(%L)', z)) q;
  insert into hospital.branch_services(branch_id, service, is_on, on_at) values (z, 'operations', true, now()), (z, 'housekeeping', true, now()) on conflict (branch_id, service) do update set is_on = true;
  insert into dry(step, ok, actual) select 'on, but no duty: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations(%L)', z)) q;
  perform pg_temp.duty(1, 'admission_office'), pg_temp.duty(2, 'theatre_manager'), pg_temp.duty(3, 'theatre_nurse'), pg_temp.duty(4, 'theatre_surgeon'), pg_temp.duty(5, 'theatre_anaesthetist'), pg_temp.duty(6, 'theatre_approvals'), pg_temp.duty(7, 'duty_doctor');
  perform pg_temp.me(9); insert into dry(step, ok, actual) select 'a clinic account: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations(%L)', z)) q;
  select id into room from inpatient.beds where branch_id = z and kind = 'operating_room' and active order by id limit 1; select id into rec from inpatient.beds where branch_id = z and kind = 'recovery' and active order by id limit 1;
  for r in select p.id, row_number() over () n from pt p loop
    select d.id into bed from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.branch_id = z and d.active and u.counted and inpatient.conflict(d.id, now(), now() + interval '2 days', false, null, null) is null and not exists (select 1 from inpatient.cleanings c where c.bed_id = d.id and c.ended_at is null)
      and not exists (select 1 from inpatient.stay_beds s where s.bed_id = d.id and s.ended_at is null) order by d.id limit 1;
    insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (z, r.id, 'stay', now(), now() + interval '2 days', 'د. تجربة', 'direct', 'insurance', true, true, (select a from tp where n = 1)) returning id into v;
    insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (z, v, bed, now(), (select a from tp where n = 1)); stay[r.n] := v;
  end loop;
  perform pg_temp.me(2); b := public.hospital_operations_act(z, 'guide_save', '{"name": "عملية تجريبية 1", "category": "متوسطة", "minutes": "60", "kit": [{"name": "صنف تجريبي 1", "qty": "3"}]}'); g := (select (q->>'id')::int from jsonb_array_elements(b->'guide') q where q->>'name' = 'عملية تجريبية 1');
  insert into dry(step, ok, actual) select 'the theatre manager does not book: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''book'', ''{}'')', z)) q;
  perform pg_temp.me(1); x := jsonb_build_object('stay', stay[1], 'guide', g, 'room', room, 'starts', t0, 'minutes', '60', 'surgeon', 'د. تجربة 1', 'anaesthetist', 'د. تجربة 2', 'anaesthesia', 'general');
  b := public.hospital_operations_act(z, 'book', x); op := b->'op'->>'id'; insert into dry(step, ok, actual) values ('booked, and marked as a test', exists (select 1 from hospital.operations where id = op::uuid and is_test), b->'ops'->0->>'no');
  insert into dry(step, ok, actual) select 'the same room at the same time: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''book'', %L)', z, x || jsonb_build_object('stay', stay[2])), '23P01') q;
  insert into dry(step, ok, actual) select 'also for whoever writes the table', q = '', q from pg_temp.refused(format('insert into hospital.operations(branch_id, no, is_test, stay_id, patient_id, guide_id, name, category, room_id, starts_at, ends_at, minutes, surgeon, anaesthetist, anaesthesia, created_by) select branch_id, no || ''x'', true, stay_id, patient_id, guide_id, name, category, room_id, starts_at, ends_at, minutes, surgeon, anaesthetist, anaesthesia, created_by from hospital.operations where id = %L', op), '23P01') q;
  perform pg_temp.me(3); insert into dry(step, ok, actual) select 'into the room before the list is complete: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''time'', %L)', z, jsonb_build_object('op', op, 'step', 'in')), 'P0001') q;
  b := public.hospital_operations_act(z, 'item_add', jsonb_build_object('op', op, 'kind', 'implant', 'name', 'غرسة تجريبية', 'qty', '1', 'needs_payer', true)); v := (b->'op'->'items'->0->>'id')::uuid;
  perform pg_temp.me(7); insert into dry(step, ok, actual) select 'the duty doctor cannot put off the payer''s approval', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''waive'', %L)', z, jsonb_build_object('op', op, 'steps', jsonb_build_array('p:' || v), 'reason', 'سبب تجريبي')), 'P0001') q;
  b := public.hospital_operations_act(z, 'waive', jsonb_build_object('op', op, 'steps', jsonb_build_array('f:surgery', 'f:anaesthesia'), 'reason', 'سبب تجريبي')); perform pg_temp.me(3);
  for x in select q from jsonb_array_elements(b->'op'->'ready') q loop perform public.hospital_operations_act(z, 'ready', jsonb_build_object('op', op, 'id', x->>'id', 'ok', true)); end loop;
  insert into dry(step, ok, actual) select 'the implant''s approval did not come: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''time'', %L)', z, jsonb_build_object('op', op, 'step', 'in')), 'P0001') q;
  perform pg_temp.me(6); perform public.hospital_operations_act(z, 'payer', jsonb_build_object('op', op, 'id', v, 'ok', true, 'no', 'AP-1', 'picture', pic));
  perform pg_temp.me(3); b := public.hospital_operations_act(z, 'time', jsonb_build_object('op', op, 'step', 'in')); insert into dry(step, ok, actual) values ('then he enters; what was put off is still open', b->'op'->>'in_at' is not null and jsonb_array_length(b->'op'->'open') = 2, null);
  insert into dry(step, ok, actual) select 'anaesthesia before the first stage: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''time'', %L)', z, jsonb_build_object('op', op, 'step', 'anaesthesia')), 'P0001') q;
  perform pg_temp.me(5); perform public.hospital_operations_act(z, 'stage', jsonb_build_object('op', op, 'stage', 'in', 'ok', '["0", "1"]'::jsonb, 'duty', 'theatre_anaesthetist', 'sig', sg)); perform public.hospital_operations_act(z, 'time', jsonb_build_object('op', op, 'step', 'anaesthesia'));
  perform pg_temp.me(4); perform public.hospital_operations_act(z, 'stage', jsonb_build_object('op', op, 'stage', 'cut', 'ok', '["0"]'::jsonb, 'gauze', '10', 'tools', '20', 'duty', 'theatre_surgeon', 'sig', sg)); perform public.hospital_operations_act(z, 'time', jsonb_build_object('op', op, 'step', 'incision'));
  x := jsonb_build_object('op', op, 'stage', 'out', 'ok', '["0"]'::jsonb, 'gauze', '9', 'tools', '20', 'samples', 'none', 'duty', 'theatre_surgeon', 'sig', sg); b := public.hospital_operations_act(z, 'stage', x);
  insert into dry(step, ok, actual) select 'a count that does not match: no stage, and the manager is told', (b->>'mismatch')::boolean and b->'op'->'stages'->'out' is null and exists (select 1 from hospital.notices where branch_id = z and duty = 'theatre_manager' and urgent and title like 'العدد غير مطابق%'), null;
  perform public.hospital_operations_act(z, 'stage', x || '{"gauze": "10"}'); perform pg_temp.me(3); perform public.hospital_operations_act(z, 'stage_sign', jsonb_build_object('op', op, 'stage', 'out', 'duty', 'theatre_nurse', 'sig', sg));
  perform public.hospital_operations_act(z, 'time', jsonb_build_object('op', op, 'step', 'end', 'next', 'b:' || rec)); b := public.hospital_operations_act(z, 'time', jsonb_build_object('op', op, 'step', 'recovery'));
  insert into dry(step, ok, actual) select 'the cleaning of the room opened by itself', exists (select 1 from hospital.clean_jobs j join hospital.operations o on o.clean_job = j.id where o.id = op::uuid and j.kind = 'after_case' and j.done_at is null), null;
  insert into dry(step, ok, actual) select 'the account list has quantities and no amount', count(*) >= 3 and bool_and(qty > 0) and not bool_or(ready), string_agg(kind, ',') from hospital.operation_account(z, op::uuid);
  insert into dry(step, ok, actual) select 'closing with open steps: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''close'', %L)', z, jsonb_build_object('op', op)), 'P0001') q;
  update hospital.branches set setup_mode = false where branch_id = z; perform pg_temp.me(1);
  insert into dry(step, ok, actual) select 'outside setup mode without an approved wording: refused', q = '', q from pg_temp.refused(format('select public.hospital_operations_act(%L, ''book'', %L)', z, jsonb_build_object('stay', stay[2], 'guide', g, 'room', room, 'starts', t0, 'minutes', '60')), 'P0001') q;
  update hospital.branches set setup_mode = true where branch_id = z;
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_operations(uuid, uuid), public.hospital_operations_act(uuid, text, jsonb);
drop function hospital.operations_board(uuid, uuid), hospital.op_json(uuid, uuid), hospital.op_signs_json(bigint, uuid), hospital.op_sign(uuid, bigint, uuid, text[], text, text, uuid), hospital.operation_account(uuid, uuid), hospital.op_close_missing(uuid),
  hospital.op_open_steps(uuid), hospital.op_clean(hospital.operations), hospital.op_state(hospital.operations), hospital.op_wording(uuid, text), hospital.op_body(text, jsonb), hospital.op_lines(jsonb, integer, text), hospital.op_who(jsonb, text[], text), hospital.op_kit(jsonb);
drop table hospital.op_signs, hospital.op_items, hospital.op_team, hospital.op_counts, hospital.op_stages, hospital.op_waivers, hospital.op_forms, hospital.op_ready, hospital.operations, hospital.op_texts, hospital.op_guide;
drop function hospital.op_guard();
delete from hospital.numbers where kind = 'operation';
delete from hospital.private_views where service = 'operations';
delete from hospital.files where service = 'operations';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'operations');
delete from hospital.notices where service = 'operations';
delete from hospital.audit where service = 'operations';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'operations');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'operations');
delete from hospital.setting_keys where service = 'operations';
update hospital.duties set services = array_remove(services, 'operations') where 'operations' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['operations']);
delete from hospital.duties where services = array['operations'];
delete from hospital.branch_services where service = 'operations';
delete from hospital.services where code = 'operations';
notify pgrst, 'reload schema';
insert into dry(step, ok, actual) select 'after the way back nothing else changed', (select h from was) = h, null from (select md5(string_agg(x, '|' order by x)) h from (
    select 'f' || p.oid::regprocedure::text || md5(pg_get_functiondef(p.oid)) || coalesce(p.proacl::text, '') x from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where p.prokind in ('f', 'p') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_' and p.proname not like 'hospital\_%'
    union all select 'c' || a.attrelid::regclass::text || a.attname || a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace
      where a.attnum > 0 and not a.attisdropped and c.relkind in ('r', 'p', 'v') and n.nspname not in ('pg_catalog', 'information_schema', 'hospital') and n.nspname !~ '^pg_'
    union all select 't' || t.tgrelid::regclass::text || t.tgname from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname <> 'hospital'
    union all select 'p' || p.polrelid::regclass::text || p.polname from pg_policy p) q) z;
select n, step "check", ok, actual detail from dry order by ok nulls first, n;
rollback;
