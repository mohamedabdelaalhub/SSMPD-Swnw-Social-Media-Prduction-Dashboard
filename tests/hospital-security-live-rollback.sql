-- The security service of a hospital.
-- A dry run of 20261230110000_hospital_security.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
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
  if to_regprocedure('hospital.common(uuid, text)') is null then raise exception 'طبّق 20261230100000 الأول'; end if;
  if to_regclass('hospital.gate_entries') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('security', 'الأمن', 88);
insert into hospital.duties(code, name, services, sort) values
  ('guard', 'فرد أمن', '{security}', 8801), ('security_manager', 'مدير الأمن', '{security}', 8802), ('admin_manager', 'المدير الإداري', '{security}', 8803),
  ('admission_office', 'مكتب الدخول: إصدار إذن الخروج', '{security}', 8804), ('department_receiver', 'مستلم القسم للوارد', '{security}', 8805), ('id_viewer', 'المصرح له بصور البطاقات', '{security}', 8806);
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, required, note, sort) values
  ('round_times', 'security', 'مواعيد جولة غرف الإقامة', 'times', '', null, null, '["08:00", "20:00"]', true, '', 8801),
  ('round_late_minutes', 'security', 'تُعد الجولة متأخرة بعد', 'int', 'دقيقة', 1, 600, null, false, 'بدون قيمة لا تُوصف جولة بأنها متأخرة', 8802),
  ('office_check_time', 'security', 'موعد فحص الغرف الإدارية', 'times', '', null, null, null, false, 'بعد انتهاء الدوام', 8803),
  ('shift_times', 'security', 'مواعيد تسليم وردية الأمن', 'times', '', null, null, '["08:00", "20:00"]', false, 'وردية الأمن 12 ساعة: من 08:00 إلى 20:00، ومن 20:00 إلى 08:00', 8804);

create table hospital.gate_entries (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id),
  kind text not null check (kind in ('visitor', 'supplier')), name text not null check (length(btrim(name)) between 1 and 120), id_kind text not null check (id_kind in ('card', 'permit')),
  dest_kind text not null check (dest_kind in ('clinic', 'floor', 'admin', 'stores')), dest text not null default '', car text not null default '',
  in_at timestamptz not null default now(), in_by uuid not null references public.admins(id), out_at timestamptz check (out_at >= in_at), out_by uuid references public.admins(id), check ((out_at is null) = (out_by is null))
);
create index gate_entries_day on hospital.gate_entries(branch_id, in_at desc);
create table hospital.patient_permits (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), kind text not null check (kind in ('exit', 'entry')), no text not null,
  stay_id uuid, booking_id uuid references inpatient.bookings(id), issued_by uuid not null references public.admins(id), issued_at timestamptz not null default now(),
  cleared boolean,                                                             -- the financial clearance, written by the admission office until the bill exists
  state text not null default 'issued' check (state in ('issued', 'used', 'refused')), checked_by uuid references public.admins(id), checked_at timestamptz, note text not null default '',
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), unique (branch_id, no),
  check ((kind = 'exit' and stay_id is not null and booking_id is null and cleared) or (kind = 'entry' and booking_id is not null and stay_id is null)), check ((state = 'issued') = (checked_at is null))
);
create unique index patient_permits_one_exit on hospital.patient_permits(stay_id) where state <> 'refused';
create unique index patient_permits_one_entry on hospital.patient_permits(booking_id) where state = 'used';
create table hospital.companions (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), stay_id uuid not null, name text not null check (length(btrim(name)) between 2 and 120),
  relation text not null check (length(btrim(relation)) between 2 and 40), file_id uuid not null, in_at timestamptz not null default now(), in_by uuid not null references public.admins(id),
  out_at timestamptz check (out_at >= in_at), out_by uuid references public.admins(id), check ((out_at is null) = (out_by is null)),
  foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id), foreign key (file_id, branch_id) references hospital.files(id, branch_id)
);
create table hospital.security_rounds (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), due_at timestamptz not null, started_at timestamptz, started_by uuid references public.admins(id),
  finished_at timestamptz, finished_by uuid references public.admins(id), rooms integer, skip_reason text not null default '', skip_by uuid references public.admins(id), skip_at timestamptz,
  unique (branch_id, due_at), unique (id, branch_id), check (finished_at is null or started_at is not null)
);
create table hospital.round_rooms (
  round_id uuid not null, branch_id uuid not null, place_key text not null, place text not null, ok boolean not null, note text not null default '' check (length(note) <= 300),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), primary key (round_id, place_key), foreign key (round_id, branch_id) references hospital.security_rounds(id, branch_id), check (ok or length(btrim(note)) >= 2)
);
create table hospital.office_checks (
  branch_id uuid not null, day date not null, place_id integer not null, locked boolean not null, lights_off boolean not null, by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  primary key (branch_id, day, place_id), foreign key (place_id, branch_id) references hospital.places(id, branch_id)
);
create table hospital.material_moves (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), dir text not null check (dir in ('out', 'in')),
  kind text not null check (kind in ('material', 'papers', 'device', 'supplies', 'parcel')), title text not null check (length(btrim(title)) between 2 and 120), qty numeric not null check (qty > 0), unit text not null default '',
  dept text not null check (length(btrim(dept)) between 1 and 60), party text not null check (length(btrim(party)) between 2 and 120), carrier text not null default '', car text not null default '', returns boolean, supply_no text not null default '',
  file_id uuid, made_by uuid not null references public.admins(id), made_at timestamptz not null default now(), approval_id uuid,
  done_at timestamptz, done_by uuid references public.admins(id),              -- out: left through the gate · in: the department received it
  foreign key (file_id, branch_id) references hospital.files(id, branch_id), foreign key (approval_id, branch_id) references hospital.approvals(id, branch_id),
  check ((dir = 'out') = (approval_id is not null)), check ((done_at is null) = (done_by is null))
);
create index material_moves_day on hospital.material_moves(branch_id, made_at desc);
create table hospital.incidents (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), kind text not null check (kind in ('fight', 'loss', 'breach', 'emergency')), place text not null check (length(btrim(place)) between 2 and 120),
  severity text not null check (severity in ('low', 'mid', 'high')), action text not null check (length(btrim(action)) between 2 and 500), file_id uuid, made_by uuid not null references public.admins(id), made_at timestamptz not null default now(),
  closed_by uuid references public.admins(id), closed_at timestamptz, unique (id, branch_id), foreign key (file_id, branch_id) references hospital.files(id, branch_id), check ((closed_at is null) = (closed_by is null))
);
create table hospital.incident_notes (
  id bigint generated always as identity primary key, branch_id uuid not null, incident_id uuid not null, note text not null check (length(btrim(note)) between 2 and 500), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  foreign key (incident_id, branch_id) references hospital.incidents(id, branch_id)
);
create table hospital.security_handovers (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), checks jsonb not null, note text not null default '' check (length(note) <= 1000),
  out_by uuid not null references public.admins(id), out_at timestamptz not null default now(), out_sig text not null, in_by uuid references public.admins(id), in_at timestamptz, in_sig text,
  check (in_by is distinct from out_by), check ((in_by is null) = (in_at is null) and (in_by is null) = (in_sig is null))
);
create unique index security_handovers_one_open on hospital.security_handovers(branch_id) where in_by is null;

alter table hospital.gate_entries enable row level security;
alter table hospital.patient_permits enable row level security;
alter table hospital.companions enable row level security;
alter table hospital.security_rounds enable row level security;
alter table hospital.round_rooms enable row level security;
alter table hospital.office_checks enable row level security;
alter table hospital.material_moves enable row level security;
alter table hospital.incidents enable row level security;
alter table hospital.incident_notes enable row level security;
alter table hospital.security_handovers enable row level security;
revoke all on hospital.gate_entries, hospital.patient_permits, hospital.companions, hospital.security_rounds, hospital.round_rooms, hospital.office_checks, hospital.material_moves, hospital.incidents, hospital.incident_notes,
  hospital.security_handovers from public, anon, authenticated;

-- the rounds of a time window, whether somebody opened them or not: from the day the service was opened. end_at = the next round's time
create function hospital.round_slots(p_branch uuid, p_from date, p_to date) returns table (due_at timestamptz, end_at timestamptz) language sql stable security definer set search_path = pg_catalog, public as $$
  select q.due, q.nxt from (select x.due, lead(x.due) over (order by x.due) nxt from (
      select (g::date + t::time) at time zone 'Africa/Cairo' due from generate_series(p_from::timestamp, p_to::timestamp + interval '1 day', interval '1 day') g cross join jsonb_array_elements_text(hospital.setting(p_branch, 'round_times')) t) x) q
   where hospital.day(q.due) <= p_to and q.nxt > (select on_at from hospital.branch_services where branch_id = p_branch and service = 'security') $$;
-- the bed where a stay is now, or was last
create function hospital.stay_bed(p_stay uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(r.name || ' · ', '') || d.name || ' · ' || u.name from inpatient.stay_beds g join inpatient.beds d on d.id = g.bed_id join inpatient.units u on u.id = d.unit_id left join inpatient.rooms r on r.id = d.room_id
   where g.stay_id = p_stay order by g.ended_at desc nulls first, g.id desc limit 1 $$;
create function hospital.entry_no(b inpatient.bookings) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select 'د-' || lpad(count(*)::text, 4, '0') from inpatient.bookings x where x.branch_id = b.branch_id and (x.created_at, x.id) <= (b.created_at, b.id) $$;

create function hospital.security_board(p_branch uuid, p_day date) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (select coalesce(p_day, hospital.day(now())) d, coalesce(p_day, hospital.day(now())) = hospital.day(now()) today)
  select hospital.common(p_branch, 'security') || jsonb_build_object('day', t.d,
    'gate', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'kind', g.kind, 'name', g.name, 'id_kind', g.id_kind, 'dest_kind', g.dest_kind, 'dest', g.dest, 'car', g.car, 'in_at', g.in_at, 'out_at', g.out_at, 'guard', hospital.who(g.in_by)) order by (g.out_at is not null), g.in_at desc), '[]')
      from hospital.gate_entries g where g.branch_id = p_branch and (hospital.day(g.in_at) = t.d or (t.today and g.out_at is null))),
    -- waiting to leave: a permit is out, or the expected end is today or before
    'exits', (select coalesce(jsonb_agg(x.j order by x.o, x.at), '[]') from (
        select jsonb_build_object('stay_id', y.id, 'patient', p.full_name, 'file_no', p.patient_code, 'place', hospital.stay_bed(y.id), 'permit', q.no, 'permit_id', q.id, 'by', hospital.who(q.issued_by), 'expected', y.expected_end,
            'companion', (select string_agg(c.name, '، ' order by c.in_at) from hospital.companions c where c.stay_id = y.id and c.out_at is null), 'left', y.ended_at) j, case when q.id is null then 1 else 0 end o, y.expected_end at
          from inpatient.stays y join public.patients p on p.id = y.patient_id left join hospital.patient_permits q on q.stay_id = y.id and q.kind = 'exit' and q.state <> 'refused'
         where t.today and y.branch_id = p_branch and coalesce(q.state, 'issued') = 'issued' and (q.id is not null or (y.ended_at is null and hospital.day(y.expected_end) <= t.d))) x),
    'exited', (select coalesce(jsonb_agg(jsonb_build_object('patient', p.full_name, 'place', hospital.stay_bed(y.id), 'permit', q.no, 'at', q.checked_at, 'guard', hospital.who(q.checked_by)) order by q.checked_at desc), '[]')
      from hospital.patient_permits q join inpatient.stays y on y.id = q.stay_id join public.patients p on p.id = y.patient_id where q.branch_id = p_branch and q.kind = 'exit' and q.state = 'used' and hospital.day(q.checked_at) = t.d),
    -- expected today (or late): a booking that is still live
    'entries', (select coalesce(jsonb_agg(jsonb_build_object('booking_id', b.id, 'patient', p.full_name, 'file_no', p.patient_code, 'place', u.name || ' · ' || d.name, 'permit', hospital.entry_no(b), 'at', b.arrive_at, 'by', hospital.who(b.created_by),
        'checked_at', q.checked_at, 'guard', hospital.who(q.checked_by)) order by (q.id is not null), b.arrive_at), '[]')
      from inpatient.bookings b join public.patients p on p.id = b.patient_id join inpatient.beds d on d.id = b.bed_id join inpatient.units u on u.id = d.unit_id left join hospital.patient_permits q on q.booking_id = b.id and q.state = 'used'
     where b.branch_id = p_branch and ((t.today and inpatient.live(b) and hospital.day(b.arrive_at) <= t.d) or hospital.day(q.checked_at) = t.d)),
    'companions', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'patient', p.full_name, 'place', hospital.stay_bed(c.stay_id), 'relation', c.relation, 'file', c.file_id, 'in_at', c.in_at, 'out_at', c.out_at, 'valid', y.ended_at is null) order by (c.out_at is not null), c.in_at desc), '[]')
      from hospital.companions c join inpatient.stays y on y.id = c.stay_id join public.patients p on p.id = y.patient_id where c.branch_id = p_branch and (hospital.day(c.in_at) = t.d or hospital.day(c.out_at) = t.d or (t.today and c.out_at is null))),
    'stays', (select coalesce(jsonb_agg(jsonb_build_object('id', y.id, 'name', p.full_name || ' · ' || hospital.stay_bed(y.id)) order by p.full_name), '[]') from inpatient.stays y join public.patients p on p.id = y.patient_id where t.today and y.branch_id = p_branch and y.ended_at is null),
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('key', s.key, 'name', s.name, 'unit', s.unit) order by s.sort), '[]') from hospital.stay_places(p_branch) s),
    'rounds', (select coalesce(jsonb_agg(jsonb_build_object('due_at', s.due_at, 'state', case when r.finished_at is not null then case when r.started_at > s.due_at + make_interval(mins => hospital.setting_int(p_branch, 'round_late_minutes')) then 'late' else 'done' end
            when s.due_at > now() then 'soon' when s.end_at <= now() then 'missed' when r.id is not null then 'running' else 'due' end,
          'started_at', r.started_at, 'finished_at', r.finished_at, 'by', hospital.who(coalesce(r.finished_by, r.started_by)), 'rooms', r.rooms, 'skip_reason', r.skip_reason,
          'checks', (select coalesce(jsonb_object_agg(k.place_key, jsonb_build_object('ok', k.ok, 'note', k.note, 'place', k.place)), '{}') from hospital.round_rooms k where k.round_id = r.id)) order by s.due_at desc), '[]')
      from hospital.round_slots(p_branch, t.d - 1, t.d) s left join hospital.security_rounds r on r.branch_id = p_branch and r.due_at = s.due_at),
    'offices', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'locked', o.locked, 'lights_off', o.lights_off, 'by', hospital.who(o.by_id), 'at', o.at) order by p.id), '[]')
      from hospital.places p left join hospital.office_checks o on o.branch_id = p_branch and o.place_id = p.id and o.day = t.d where p.branch_id = p_branch and p.kind = 'office' and (p.active or o.day is not null)),
    'moves', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'dir', m.dir, 'kind', m.kind, 'title', m.title, 'qty', m.qty, 'unit', m.unit, 'dept', m.dept, 'party', m.party, 'carrier', m.carrier, 'car', m.car, 'returns', m.returns, 'supply_no', m.supply_no, 'file', m.file_id,
          'at', m.made_at, 'guard', hospital.who(m.made_by), 'approval', hospital.approval_json(m.approval_id), 'done_at', m.done_at, 'done_by', hospital.who(m.done_by)) order by (m.done_at is not null), m.made_at desc), '[]')
      from hospital.material_moves m left join hospital.approvals a on a.id = m.approval_id where m.branch_id = p_branch and (hospital.day(m.made_at) = t.d or hospital.day(m.done_at) = t.d or (t.today and m.done_at is null and coalesce(a.state, '') <> 'rejected'))),
    'incidents', (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'kind', i.kind, 'place', i.place, 'severity', i.severity, 'action', i.action, 'file', i.file_id, 'at', i.made_at, 'by', hospital.who(i.made_by), 'closed_at', i.closed_at, 'closed_by', hospital.who(i.closed_by),
          'notes', (select coalesce(jsonb_agg(jsonb_build_object('note', n.note, 'by', hospital.who(n.by_id), 'at', n.at) order by n.id), '[]') from hospital.incident_notes n where n.incident_id = i.id)) order by (i.closed_at is not null), array_position(array['high', 'mid', 'low'], i.severity), i.made_at desc), '[]')
      from hospital.incidents i where i.branch_id = p_branch and (hospital.day(i.made_at) = t.d or hospital.day(i.closed_at) = t.d or (t.today and i.closed_at is null))),
    'handover', (select jsonb_build_object('id', h.id, 'checks', h.checks, 'note', h.note, 'out_by', hospital.who(h.out_by), 'out_at', h.out_at, 'out_sig', h.out_sig, 'mine', h.out_by = public.my_admin_id()) from hospital.security_handovers h where t.today and h.branch_id = p_branch and h.in_by is null),
    'handovers', (select coalesce(jsonb_agg(jsonb_build_object('checks', h.checks, 'note', h.note, 'out_by', hospital.who(h.out_by), 'out_at', h.out_at, 'out_sig', h.out_sig, 'in_by', hospital.who(h.in_by), 'in_at', h.in_at, 'in_sig', h.in_sig) order by h.in_at desc), '[]')
      from (select * from hospital.security_handovers where branch_id = p_branch and in_at is not null and hospital.day(in_at) <= t.d order by in_at desc limit 3) h)) from t $$;

create function public.hospital_security(p_branch uuid, p_day date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'security'); return hospital.security_board(p_branch, p_day); end $$;

create function public.hospital_security_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; v uuid; f uuid; t text; n integer; s record; y inpatient.stays; q hospital.patient_permits; b inpatient.bookings; r hospital.security_rounds; m hospital.material_moves; i hospital.incidents; h hospital.security_handovers; c jsonb; k text;
begin
  me := hospital.access(p_branch, 'security', case p_action when 'exit_permit' then array['admission_office'] when 'move_sign' then array['security_manager', 'admin_manager'] when 'move_received' then array['department_receiver']
    when 'round_skip' then array['guard', 'security_manager'] when 'incident_note' then array['guard', 'security_manager', 'admin_manager'] when 'incident_close' then array['security_manager', 'admin_manager'] else array['guard', 'security_manager'] end);

  if p_action = 'gate_in' then
    insert into hospital.gate_entries(branch_id, kind, name, id_kind, dest_kind, dest, car, in_by) values (p_branch, hospital.pick(p->>'kind', array['visitor', 'supplier'], 'اختر النوع'), hospital.need(p->>'name', 1, 120, 'اكتب الاسم أو الرقم'),
      hospital.pick(p->>'id_kind', array['card', 'permit'], 'اختر نوع الهوية'), hospital.pick(p->>'dest_kind', array['clinic', 'floor', 'admin', 'stores'], 'اختر الجهة المتوجه إليها'), left(btrim(coalesce(p->>'dest', '')), 60), left(btrim(coalesce(p->>'car', '')), 20), me);
  elsif p_action = 'gate_out' then
    update hospital.gate_entries set out_at = now(), out_by = me where id = (p->>'id')::uuid and branch_id = p_branch and out_at is null;
    if not found then raise exception 'تم تسجيل الخروج من قبل'; end if;

  elsif p_action = 'exit_permit' then
    select * into y from inpatient.stays where id = (p->>'stay_id')::uuid and branch_id = p_branch for update;
    if not found or y.ended_at is not null then raise exception 'المريض ليس على سرير الآن'; end if;
    if (p->>'cleared')::boolean is not true then raise exception 'لا يصدر إذن الخروج قبل المخالصة المالية'; end if;
    if exists (select 1 from hospital.patient_permits where stay_id = y.id and state <> 'refused') then raise exception 'إذن الخروج صدر من قبل'; end if;
    insert into hospital.patient_permits(branch_id, kind, no, stay_id, issued_by, cleared) values (p_branch, 'exit', hospital.next_no(p_branch, 'exit_permit', 'خ-'), y.id, me, true) returning id into v;
    perform hospital.log(p_branch, 'security', me, 'exit_permit', v::text, null, jsonb_build_object('stay', y.id));
  elsif p_action = 'exit_check' then
    select * into q from hospital.patient_permits where branch_id = p_branch and kind = 'exit' and id = (p->>'permit_id')::uuid for update;
    if not found then raise exception 'إذن الخروج غير موجود'; end if;
    if q.state <> 'issued' then raise exception 'تم استلام هذا الإذن من قبل'; end if;
    if jsonb_typeof(p->'match') is distinct from 'boolean' then raise exception 'اختر: الإذن مطابق للمريض أم لا'; end if;
    if (p->>'match')::boolean and btrim(coalesce(p->>'no', '')) <> q.no then raise exception 'رقم الإذن لا يطابق هذا المريض'; end if;
    update hospital.patient_permits set state = case when (p->>'match')::boolean then 'used' else 'refused' end, checked_by = me, checked_at = now(), note = left(btrim(coalesce(p->>'no', '')), 40) where id = q.id;
    if (p->>'match')::boolean then
      select * into y from inpatient.stays where id = q.stay_id for update;
      if y.ended_at is null then perform inpatient.leave_bed(y.id, me); end if;
    else perform hospital.notify(p_branch, 'security', 'admission_office', 'إذن خروج غير مطابق', 'رقم الإذن ' || q.no || '. يلزم إصدار إذن جديد.', true); end if;
    perform hospital.log(p_branch, 'security', me, case when (p->>'match')::boolean then 'patient_left' else 'exit_refused' end, q.id::text);
  elsif p_action = 'entry_check' then
    select * into b from inpatient.bookings where id = (p->>'booking_id')::uuid and branch_id = p_branch;
    if not found or not inpatient.live(b) then raise exception 'إذن الدخول لم يعد قائمًا'; end if;
    if jsonb_typeof(p->'match') is distinct from 'boolean' then raise exception 'اختر: الإذن مطابق للمريض أم لا'; end if;
    if exists (select 1 from hospital.patient_permits where booking_id = b.id and state = 'used') then raise exception 'تمت مراجعة هذا الإذن من قبل'; end if;
    if (p->>'match')::boolean then insert into hospital.patient_permits(branch_id, kind, no, booking_id, issued_by, issued_at, state, checked_by, checked_at) values (p_branch, 'entry', hospital.entry_no(b), b.id, b.created_by, b.created_at, 'used', me, now());
    else perform hospital.notify(p_branch, 'security', 'admission_office', 'إذن دخول غير مطابق', 'رقم الإذن ' || hospital.entry_no(b), true); end if;
    perform hospital.log(p_branch, 'security', me, case when (p->>'match')::boolean then 'patient_entered' else 'entry_refused' end, b.id::text);

  elsif p_action = 'companion_in' then
    if not exists (select 1 from inpatient.stays where id = nullif(p->>'stay_id', '')::uuid and branch_id = p_branch and ended_at is null) then raise exception 'اختر المريض'; end if;
    t := hospital.need(p->>'name', 2, 120, 'اكتب اسم المرافق');
    f := hospital.file_add(p_branch, 'security', 'id', 'مرافق: ' || t, p->'picture', me);
    insert into hospital.companions(branch_id, stay_id, name, relation, file_id, in_by) values (p_branch, (p->>'stay_id')::uuid, t, hospital.need(p->>'relation', 2, 40, 'اكتب صلة القرابة'), f, me);
  elsif p_action = 'companion_out' then
    update hospital.companions set out_at = now(), out_by = me where id = (p->>'id')::uuid and branch_id = p_branch and out_at is null;
    if not found then raise exception 'تم تسجيل الخروج من قبل'; end if;

  elsif p_action in ('round_start', 'round_room', 'round_end', 'round_skip') then
    select * into s from hospital.round_slots(p_branch, hospital.day(now()) - 1, hospital.day(now())) x where x.due_at = (p->>'due_at')::timestamptz;
    if not found then raise exception 'الجولة غير موجودة'; end if;
    if p_action = 'round_skip' then
      if s.end_at > now() then raise exception 'موعد الجولة لم ينتهِ بعد'; end if;
      insert into hospital.security_rounds(branch_id, due_at) values (p_branch, s.due_at) on conflict do nothing;
      update hospital.security_rounds set skip_reason = hospital.need(p->>'reason', 3, 300, 'اكتب السبب'), skip_by = me, skip_at = now() where branch_id = p_branch and due_at = s.due_at and finished_at is null and skip_by is null;
      if not found then raise exception 'السبب مسجل من قبل'; end if;
    else
      if s.due_at > now() then raise exception 'لم يحن موعد الجولة'; end if;
      if s.end_at <= now() then raise exception 'انتهى وقت هذه الجولة'; end if;
      insert into hospital.security_rounds(branch_id, due_at, started_at, started_by) values (p_branch, s.due_at, now(), me) on conflict do nothing;
      select * into r from hospital.security_rounds where branch_id = p_branch and due_at = s.due_at for update;
      if r.finished_at is not null then raise exception 'الجولة انتهت'; end if;
      if p_action = 'round_room' then
        select name || ' · ' || unit into t from hospital.stay_places(p_branch) where key = p->>'key';
        if t is null then raise exception 'الغرفة غير موجودة'; end if;
        if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر حالة الغرفة'; end if;
        if not (p->>'ok')::boolean then perform hospital.need(p->>'note', 2, 300, 'اكتب الملاحظة'); end if;
        insert into hospital.round_rooms(round_id, branch_id, place_key, place, ok, note, by_id) values (r.id, p_branch, p->>'key', t, (p->>'ok')::boolean, case when (p->>'ok')::boolean then '' else btrim(p->>'note') end, me)
          on conflict (round_id, place_key) do update set ok = excluded.ok, note = excluded.note, by_id = excluded.by_id, at = now();
      elsif p_action = 'round_end' then
        select count(*) into n from hospital.stay_places(p_branch) x where not exists (select 1 from hospital.round_rooms k where k.round_id = r.id and k.place_key = x.key);
        if n > 0 then raise exception 'لم تُراجع كل الغرف. المتبقي %', n; end if;
        update hospital.security_rounds set finished_at = now(), finished_by = me, rooms = (select count(*) from hospital.round_rooms where round_id = r.id) where id = r.id;
      end if;
    end if;

  elsif p_action = 'offices' then
    if jsonb_typeof(p->'rooms') is distinct from 'array' or jsonb_array_length(p->'rooms') = 0 then raise exception 'اختر حالة غرفة واحدة على الأقل'; end if;
    for c in select * from jsonb_array_elements(p->'rooms') loop
      if not exists (select 1 from hospital.places where id = (c->>'id')::int and branch_id = p_branch and kind = 'office' and active) then raise exception 'الغرفة غير موجودة'; end if;
      insert into hospital.office_checks(branch_id, day, place_id, locked, lights_off, by_id) values (p_branch, hospital.day(now()), (c->>'id')::int, coalesce((c->>'locked')::boolean, false), coalesce((c->>'lights_off')::boolean, false), me)
        on conflict (branch_id, day, place_id) do update set locked = excluded.locked, lights_off = excluded.lights_off, by_id = excluded.by_id, at = now();
    end loop;
    perform hospital.log(p_branch, 'security', me, 'offices', hospital.day(now())::text, null, p->'rooms');

  elsif p_action in ('move_out', 'move_in') then
    k := case p_action when 'move_out' then 'out' else 'in' end; v := gen_random_uuid();
    if k = 'out' and jsonb_typeof(p->'returns') is distinct from 'boolean' then raise exception 'اختر: سيعود أم لا'; end if;
    if jsonb_typeof(p->'picture') = 'object' then f := hospital.file_add(p_branch, 'security', 'photo', 'حركة مواد', p->'picture', me); end if;
    insert into hospital.material_moves(id, branch_id, dir, kind, title, qty, unit, dept, party, carrier, car, returns, supply_no, file_id, made_by, approval_id)
      values (v, p_branch, k, hospital.pick(p->>'kind', case k when 'out' then array['material', 'papers', 'device'] else array['supplies', 'parcel', 'device'] end, 'اختر النوع'), hospital.need(p->>'title', 2, 120, 'اكتب الوصف'),
        hospital.num(p->>'qty', 0.001, 999999, 'اكتب العدد'), left(btrim(coalesce(p->>'unit', '')), 20), hospital.need(p->>'dept', 1, 60, 'اكتب القسم'), hospital.need(p->>'party', 2, 120, case k when 'out' then 'اكتب الجهة' else 'اكتب من أين وصل' end),
        case k when 'out' then hospital.need(p->>'carrier', 2, 120, 'اكتب اسم من يحمله') else '' end, left(btrim(coalesce(p->>'car', '')), 20), case k when 'out' then (p->>'returns')::boolean end, left(btrim(coalesce(p->>'supply_no', '')), 40), f, me,
        case k when 'out' then hospital.approval_open(p_branch, 'security', v::text, array['security_manager', 'admin_manager'], me) end) returning * into m;
    if k = 'out' then perform hospital.notify(p_branch, 'security', d, 'خروج مواد بانتظار موافقتك', m.title || ' · إلى ' || m.party) from unnest(array['security_manager', 'admin_manager']) d;
    else perform hospital.notify(p_branch, 'security', 'department_receiver', 'وارد إلى ' || m.dept, m.title || ' · من ' || m.party); end if;
    perform hospital.log(p_branch, 'security', me, p_action, v::text);
  elsif p_action in ('move_sign', 'move_left', 'move_received') then
    select * into m from hospital.material_moves where id = (p->>'id')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'الحركة غير موجودة'; end if;
    if m.dir <> (case p_action when 'move_received' then 'in' else 'out' end) then raise exception 'إجراء غير معروف'; end if;
    if p_action = 'move_sign' then perform hospital.approval_sign(p_branch, m.approval_id, hospital.pick(p->>'duty', array['security_manager', 'admin_manager'], 'اختر الموافقة'), (p->>'ok')::boolean, p->>'note', me);
    else
      if m.done_at is not null then raise exception 'تم التسجيل من قبل'; end if;
      if m.dir = 'out' and (select state from hospital.approvals where id = m.approval_id) <> 'approved' then raise exception 'لا يخرج شيء قبل موافقة مدير الأمن والمدير الإداري' using errcode = '42501'; end if;
      if m.dir = 'in' and m.made_by = me then raise exception 'يؤكد الاستلام شخص غير من سجَّل الوصول' using errcode = '42501'; end if;
      update hospital.material_moves set done_at = now(), done_by = me where id = m.id;
      perform hospital.log(p_branch, 'security', me, p_action, m.id::text);
    end if;

  elsif p_action = 'incident' then
    if jsonb_typeof(p->'picture') = 'object' then f := hospital.file_add(p_branch, 'security', 'photo', 'بلاغ', p->'picture', me); end if;
    insert into hospital.incidents(branch_id, kind, place, severity, action, file_id, made_by) values (p_branch, hospital.pick(p->>'kind', array['fight', 'loss', 'breach', 'emergency'], 'اختر نوع الواقعة'), hospital.need(p->>'place', 2, 120, 'اكتب الموقع'),
      hospital.pick(p->>'severity', array['low', 'mid', 'high'], 'اختر درجة الخطورة'), hospital.need(p->>'action', 2, 500, 'اكتب الإجراء المتخذ'), f, me) returning * into i;
    if i.severity = 'high' then perform hospital.notify(p_branch, 'security', 'admin_manager', 'بلاغ درجته حرجة', (case i.kind when 'fight' then 'مشادة' when 'loss' then 'فقدان متعلقات' when 'breach' then 'اختراق أمني' else 'طارئ' end) || ' · ' || i.place, true); end if;
    perform hospital.log(p_branch, 'security', me, 'incident', i.id::text, null, jsonb_build_object('severity', i.severity));
  elsif p_action in ('incident_note', 'incident_close') then
    select * into i from hospital.incidents where id = (p->>'id')::uuid and branch_id = p_branch for update;
    if not found or i.closed_at is not null then raise exception 'البلاغ مغلق'; end if;
    insert into hospital.incident_notes(branch_id, incident_id, note, by_id) values (p_branch, i.id, hospital.need(p->>'note', 2, 500, 'اكتب ما تم'), me);
    if p_action = 'incident_close' then update hospital.incidents set closed_at = now(), closed_by = me where id = i.id; end if;
    perform hospital.log(p_branch, 'security', me, p_action, i.id::text);

  elsif p_action = 'handover_give' then
    c := '{}'; for k, t in select * from (values ('keys', 'المفاتيح'), ('radios', 'أجهزة اللاسلكي'), ('cameras', 'الكاميرات'), ('lights', 'الإنارة الخارجية'), ('doors', 'المداخل والمخارج')) q(a, b) loop
      if jsonb_typeof(p->'checks'->k->'ok') is distinct from 'boolean' then raise exception 'اختر حالة: %', t; end if;
      if not (p->'checks'->k->>'ok')::boolean then perform hospital.need(p->'checks'->k->>'note', 2, 300, 'اكتب ملاحظة: ' || t); end if;
      c := c || jsonb_build_object(k, jsonb_build_object('ok', p->'checks'->k->'ok', 'note', case when (p->'checks'->k->>'ok')::boolean then '' else btrim(p->'checks'->k->>'note') end));
    end loop;
    if exists (select 1 from hospital.security_handovers where branch_id = p_branch and in_by is null) then raise exception 'توجد وردية بانتظار توقيع المستلم'; end if;
    insert into hospital.security_handovers(branch_id, checks, note, out_by, out_sig) values (p_branch, c, left(btrim(coalesce(p->>'note', '')), 1000), me, hospital.sig(p->>'sig'));
  elsif p_action = 'handover_take' then
    select * into h from hospital.security_handovers where id = (p->>'id')::uuid and branch_id = p_branch and in_by is null for update;
    if not found then raise exception 'تم توقيع الاستلام من قبل'; end if;
    if h.out_by = me then raise exception 'يوقّع الاستلام شخص غير من سلّم' using errcode = '42501'; end if;
    update hospital.security_handovers set in_by = me, in_at = now(), in_sig = hospital.sig(p->>'sig') where id = h.id;
    perform hospital.log(p_branch, 'security', me, 'handover', h.id::text);
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.security_board(p_branch, null);
end $$;

revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.round_slots
-- grant-decision: hospital.stay_bed
-- grant-decision: hospital.entry_no
-- grant-decision: hospital.security_board
-- grant-decision: public.hospital_security
-- grant-decision: public.hospital_security_act
revoke all on function public.hospital_security(uuid, date), public.hospital_security_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_security(uuid, date), public.hospital_security_act(uuid, text, jsonb) to authenticated;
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
insert into dry(step, ok, actual) select 'every branch is still switched off', not bool_or(support_on), count(*)::text from hospital.branches;
create temp table tp(n int primary key, u uuid default gen_random_uuid(), a uuid default gen_random_uuid());
insert into tp(n) select generate_series(1, 5);
insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'hs-' || n || left(u::text, 8) || '@invalid.test', now(), now() from tp;
insert into public.admins(id, user_id, name, email, role, active) select a, u, 'حساب تجربة ' || n, 'hs-' || n || left(u::text, 8) || '@invalid.test', 'reception', true from tp;
insert into public.admin_branches(admin_id, branch_id) select a, 'b0000000-0000-4000-8000-000000000002' from tp where n <> 5 on conflict do nothing;   -- 5 stays a clinic account
create function pg_temp.me(p int) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', (select u from tp where n = p)::text, true), set_config('request.jwt.claims', jsonb_build_object('sub', (select u from tp where n = p), 'role', 'authenticated')::text, true), set_config('ssmpd.ro', '', true); end $$;
create function pg_temp.duty(p int, d text) returns void language sql as $$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select 'b0000000-0000-4000-8000-000000000002', d, a, a from tp where n = p $$;
-- runs a call that must be refused; '' = refused as it should be
create function pg_temp.refused(p_sql text, p_state text default '42501') returns text language plpgsql as $$ begin execute p_sql; return 'accepted'; exception when others then return case when sqlstate = p_state then '' else sqlstate || ' ' || sqlerrm end; end $$;
do $$
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; b jsonb; m uuid; x text; pic jsonb := jsonb_build_object('mime', 'image/jpeg', 'b64', encode('\xffd8ffe0'::bytea || decode(repeat('07', 300), 'hex'), 'base64'));
  out_ jsonb := '{"kind":"device","title":"جهاز تجربة","qty":"1","dept":"قسم تجربة","party":"جهة تجربة","carrier":"مندوب تجربة","returns":true}';
begin
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'switched off: refused', r = '', r from pg_temp.refused(format('select public.hospital_security(%L)', z)) r;
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on, on_at) values (z, 'security', true, now());
  perform pg_temp.duty(1, 'guard'), pg_temp.duty(2, 'security_manager'), pg_temp.duty(3, 'admin_manager');
  insert into dry(step, ok, actual) select 'no duty: refused', r = '', r from (select pg_temp.me(4)) q, lateral pg_temp.refused(format('select public.hospital_security(%L)', z)) r;
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account: refused', r = '', r from pg_temp.refused(format('select public.hospital_security(%L)', z)) r;
  perform pg_temp.me(1); b := public.hospital_security_act(z, 'gate_in', '{"kind":"visitor","name":"زائر تجربة","id_kind":"card","dest_kind":"admin"}'); insert into dry(step, ok, actual) values ('the gate writes an entry', jsonb_array_length(b->'gate') = 1, null);
  b := public.hospital_security_act(z, 'move_out', out_ || jsonb_build_object('picture', pic)); m := (b->'moves'->0->>'id')::uuid;
  insert into dry(step, ok, actual) select 'nothing leaves before two approvals', r = '', r from pg_temp.refused(format('select public.hospital_security_act(%L, %L, %L)', z, 'move_left', jsonb_build_object('id', m))) r;
  perform pg_temp.me(2); perform public.hospital_security_act(z, 'move_sign', jsonb_build_object('id', m, 'duty', 'security_manager', 'ok', true)); perform pg_temp.me(3); perform public.hospital_security_act(z, 'move_sign', jsonb_build_object('id', m, 'duty', 'admin_manager', 'ok', true));
  perform pg_temp.me(1); b := public.hospital_security_act(z, 'move_left', jsonb_build_object('id', m)); insert into dry(step, ok, actual) values ('it leaves after both', b->'moves'->0->>'done_at' is not null, null);
  b := public.hospital_security_act(z, 'incident', '{"kind":"breach","place":"مكان تجربة","severity":"high","action":"إجراء تجربة"}'); perform pg_temp.me(3); b := public.hospital_security(z);
  insert into dry(step, ok, actual) values ('a critical incident reaches the administrative manager', b->'notices' @> '[{"urgent":true}]', null);
  insert into dry(step, ok, actual) values ('today''s rounds are listed', jsonb_array_length(b->'rounds') between 1 and 4, jsonb_array_length(b->'rounds')::text);
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_security(uuid, date), public.hospital_security_act(uuid, text, jsonb);
drop function hospital.security_board(uuid, date), hospital.entry_no(inpatient.bookings), hospital.stay_bed(uuid), hospital.round_slots(uuid, date, date);
drop table hospital.security_handovers, hospital.incident_notes, hospital.incidents, hospital.material_moves, hospital.office_checks, hospital.round_rooms, hospital.security_rounds, hospital.companions, hospital.patient_permits, hospital.gate_entries;
delete from hospital.private_views where service = 'security';
delete from hospital.files where service = 'security';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'security');
delete from hospital.approvals where service = 'security';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'security');
delete from hospital.notices where service = 'security';
delete from hospital.audit where service = 'security';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'security');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'security');
delete from hospital.setting_keys where service = 'security';
update hospital.duties set services = array_remove(services, 'security') where 'security' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['security']);
delete from hospital.duties where services = array['security'];
delete from hospital.numbers where kind = 'exit_permit';
delete from hospital.branch_services where service = 'security';
delete from hospital.services where code = 'security';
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
