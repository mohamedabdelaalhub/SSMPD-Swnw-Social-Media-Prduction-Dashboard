-- Laboratory and radiology, part 4 of 6: the radiology work list with its times, repeats with a reason, key images, and the written reports (X-ray, sonar, doppler).
-- A draft, OFF like the whole module. NO report sentence and NO unit is written here: ready texts and units start EMPTY and are entered by the report doctor. They are never
--   edited: one ends and a new one starts. An approved report never changes: a correction is a new version with a reason, and the old one stays visible.
-- Reused: the doctor's radiology request form; the echo report of the patient's file (public.patient_echo_reports), which is linked, not rebuilt; the patient's files for the
--   images (the existing upload, category «radiology»): here only the file's id is kept, after checking that it belongs to the same patient.
-- X-ray: the technician and the report doctor are both named. Sonar, doppler and echo: the examining doctor. No fee is calculated here.
-- Rollback: supabase/rollbacks/20261230320000_lab_rad_radiology.rollback.sql · PGlite: tests/lab-rad-radiology-sql.cjs · Live dry-run (all parts): tests/lab-rad-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.deliveries') is null then raise exception 'طبّق الجزء الثالث أولًا'; end if;
  if to_regclass('lab_rad.exams') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.patient_files') is null or to_regclass('public.patient_echo_reports') is null then raise exception 'ملفات المرضى أو تقرير الإيكو غير موجود'; end if;
end $$;

create table lab_rad.exams (
  order_id uuid primary key, branch_id uuid not null, device_id integer,
  tech_id uuid references public.admins(id), doctor_id uuid not null references public.admins(id),
  started_by uuid not null references public.admins(id), started_at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz check (ended_at >= started_at),
  films integer check (films between 0 and 50), film_size text not null default '' check (length(film_size) <= 40), prints integer check (prints between 0 and 100),
  note text not null default '' check (length(note) <= 1000), check ((ended_at is null) = (ended_by is null)),
  foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id), foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id)
);
create table lab_rad.repeats (
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null,
  reason text not null check (reason in ('moved', 'position', 'exposure', 'other')), note text not null default '' check (length(note) <= 500), films integer check (films between 0 and 50),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), check (reason <> 'other' or length(btrim(note)) >= 3),
  foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.order_files (                                              -- pictures of an exam (and, in part 6, the file of an outside lab's result)
  order_id uuid not null, branch_id uuid not null, file_id uuid not null, added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  primary key (order_id, file_id), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create table lab_rad.templates (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), kind text not null check (kind in ('xray', 'sonar', 'doppler')),
  name text not null check (length(btrim(name)) between 2 and 80), findings text not null default '' check (length(findings) <= 4000), impression text not null default '' check (length(impression) <= 2000), recommendation text not null default '' check (length(recommendation) <= 2000),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz,
  check ((ended_at is null) = (ended_by is null)), check (length(btrim(findings || impression || recommendation)) > 0), unique (id, branch_id)
);
create unique index templates_name on lab_rad.templates(branch_id, kind, name) where ended_at is null;
create table lab_rad.field_units (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), field text not null check (field in ('psv', 'edv')), unit text not null check (length(btrim(unit)) between 1 and 20),
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(), ended_by uuid references public.admins(id), ended_at timestamptz, check ((ended_at is null) = (ended_by is null))
);
create unique index field_units_one on lab_rad.field_units(branch_id, field) where ended_at is null;
create table lab_rad.exam_reports (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, version integer not null check (version > 0),
  state text not null default 'draft' check (state in ('draft', 'approved')), body jsonb not null default '{}', impression text not null default '' check (length(impression) <= 4000), recommendation text not null default '' check (length(recommendation) <= 4000),
  template_id integer, echo_report_id uuid, reason text not null default '' check (length(reason) <= 500),
  written_by uuid not null references public.admins(id), written_at timestamptz not null default now(), approved_by uuid references public.admins(id), approved_at timestamptz,
  check ((state = 'approved') = (approved_by is not null and approved_at is not null)), check (version = 1 or length(btrim(reason)) >= 3),
  unique (order_id, version), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id), foreign key (template_id, branch_id) references lab_rad.templates(id, branch_id)
);
create unique index exam_reports_one_draft on lab_rad.exam_reports(order_id) where state = 'draft';
alter table lab_rad.exams enable row level security;
alter table lab_rad.repeats enable row level security;
alter table lab_rad.order_files enable row level security;
alter table lab_rad.templates enable row level security;
alter table lab_rad.field_units enable row level security;
alter table lab_rad.exam_reports enable row level security;
revoke all on lab_rad.exams, lab_rad.repeats, lab_rad.order_files, lab_rad.templates, lab_rad.field_units, lab_rad.exam_reports from public, anon, authenticated;

create function lab_rad.end_only() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if to_jsonb(old)->>'ended_at' is not null or to_jsonb(new)->>'ended_at' is null or (to_jsonb(new) - array['ended_by', 'ended_at', 'end_reason']) <> (to_jsonb(old) - array['ended_by', 'ended_at', 'end_reason']) then raise exception 'السجل لا يُعدَّل. يُنهى ويبدأ سجل جديد'; end if;
  return new;
end $$;
create trigger end_only before update or delete on lab_rad.templates for each row execute function lab_rad.end_only();
create trigger end_only before update or delete on lab_rad.field_units for each row execute function lab_rad.end_only();
create trigger frozen before update or delete on lab_rad.repeats for each row execute function lab_rad.frozen();
create function lab_rad.exam_report_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if old.state = 'approved' then raise exception 'التقرير المعتمد لا يُعدَّل. اكتب نسخة جديدة بسبب'; end if;
  return new;
end $$;
create trigger exam_report_guard before update or delete on lab_rad.exam_reports for each row execute function lab_rad.exam_report_guard();
-- ───────────────────────── reading ─────────────────────────
create function lab_rad.exam_report_json(r lab_rad.exam_reports) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'version', r.version, 'state', r.state, 'body', r.body, 'impression', r.impression, 'recommendation', r.recommendation, 'reason', r.reason, 'template_id', r.template_id,
    'echo', (select jsonb_build_object('id', e.id, 'date', e.report_date, 'doctor', e.doctor_name) from public.patient_echo_reports e where e.id = r.echo_report_id), 'echo_linked', r.echo_report_id is not null,
    'written_by', lab_rad.who(r.written_by), 'written_at', r.written_at, 'approved_by', lab_rad.who(r.approved_by), 'approved_at', r.approved_at) end $$;
create function lab_rad.files_json(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'name', f.file_name, 'type', f.mime_type, 'at', x.added_at, 'by', lab_rad.who(x.added_by)) order by x.added_at), '[]') from lab_rad.order_files x join public.patient_files f on f.id = x.file_id where x.order_id = p_order $$;
create function lab_rad.exams_view(p_branch uuid, p_q text) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with k as (select o, x, t.kind from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id join public.patients p on p.id = o.patient_id and p.branch_id = p_branch left join lab_rad.exams x on x.order_id = o.id
    where o.branch_id = p_branch and t.kind <> 'lab' and case when length(btrim(coalesce(p_q, ''))) >= 2 then o.status <> 'closed' and position(lower(btrim(p_q)) in lower(p.full_name || ' ' || p.patient_code)) > 0
      else o.status in ('waiting', 'started', 'ended') or (o.status = 'reported' and exists (select 1 from lab_rad.exam_reports r where r.order_id = o.id and r.approved_at > now() - interval '7 days')) end
    order by o.created_at desc limit 300)
  select lab_rad.base(p_branch) || jsonb_build_object('tests', lab_rad.tests_json(p_branch, false), 'requests', lab_rad.requests_json(p_branch, 'radiology'),
    'approved_today', (select count(distinct order_id) from lab_rad.exam_reports where branch_id = p_branch and approved_at >= lab_rad.day_start()),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'area', area, 'stop', lab_rad.device_gate(id)) order by sort, name), '[]') from lab_rad.devices where branch_id = p_branch and area in ('xray', 'sonar', 'doppler', 'echo') and active),
    'staff', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'duty', s.duty) order by a.name), '[]') from lab_rad.staff s join public.admins a on a.id = s.admin_id and a.active where s.branch_id = p_branch and s.duty in ('rad_tech', 'rad_doctor')),
    'units', (select coalesce(jsonb_object_agg(field, unit), '{}') from lab_rad.field_units where branch_id = p_branch and ended_at is null),
    'templates', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'name', name, 'findings', findings, 'impression', impression, 'recommendation', recommendation, 'by', lab_rad.who(added_by), 'at', added_at) order by kind, name), '[]') from lab_rad.templates where branch_id = p_branch and ended_at is null),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('is_test', (o).is_test, 'files', lab_rad.files_json((o).id), 'deliveries', lab_rad.deliveries_json((o).id),
        'exam', case when (x).order_id is not null then jsonb_build_object('device', (select name from lab_rad.devices where id = (x).device_id), 'tech', lab_rad.who((x).tech_id), 'doctor', lab_rad.who((x).doctor_id), 'started_at', (x).started_at, 'ended_at', (x).ended_at, 'films', (x).films, 'film_size', (x).film_size, 'prints', (x).prints, 'note', (x).note) end,
        'repeats', (select coalesce(jsonb_agg(jsonb_build_object('reason', r.reason, 'note', r.note, 'films', r.films, 'at', r.added_at, 'by', lab_rad.who(r.added_by)) order by r.id), '[]') from lab_rad.repeats r where r.order_id = (k.o).id),
        'draft', lab_rad.exam_report_json((select r from lab_rad.exam_reports r where r.order_id = (k.o).id and r.state = 'draft')),
        'approved', (select coalesce(jsonb_agg(lab_rad.exam_report_json(r) order by r.version desc), '[]') from lab_rad.exam_reports r where r.order_id = (k.o).id and r.state = 'approved'),
        'echo_reports', case when kind = 'echo' and (o).status in ('ended', 'reported') then (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'date', e.report_date, 'doctor', e.doctor_name) order by e.report_date desc), '[]') from public.patient_echo_reports e where e.patient_id = (k.o).patient_id) else '[]' end)
      order by ((o).status = 'reported'), ((o).priority <> 'emergency'), (o).created_at), '[]') from k)) $$;
create function public.lab_rad_exams(p_branch uuid, p_q text default '') returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'radiology_on'); return lab_rad.exams_view(p_branch, p_q); end $$;

-- ───────────────────────── a file of the patient, uploaded by the existing upload, tied to the order ─────────────────────────
create function lab_rad.tie_file(p_branch uuid, me uuid, p_order uuid, p_file uuid, p_category text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare o lab_rad.orders;
begin
  select * into o from lab_rad.orders where id = p_order and branch_id = p_branch;
  if not found or not exists (select 1 from public.patient_files where id = p_file and patient_id = o.patient_id and category = p_category) then raise exception 'الملف ليس من ملف هذا المريض'; end if;
  insert into lab_rad.order_files(order_id, branch_id, file_id, added_by) values (o.id, p_branch, p_file, me) on conflict do nothing;
  perform lab_rad.log(p_branch, me, 'file_added', o.id::text, null, null);
end $$;

-- the shape of a report: what may be written, checked before it is approved. Returns the cleaned body
create function lab_rad.clean_body(p_branch uuid, p_kind text, b jsonb, p_strict boolean) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text; x jsonb; l jsonb := '[]'; f text; n jsonb;
begin
  b := coalesce(b, '{}');
  if p_kind = 'xray' then
    if p_strict and length(btrim(coalesce(b->>'findings', ''))) < 3 then raise exception 'اكتب الوصف'; end if;
    return jsonb_build_object('findings', left(btrim(coalesce(b->>'findings', '')), 4000));
  elsif p_kind = 'sonar' then
    foreach k in array array['liver', 'gallbladder', 'spleen', 'kidneys', 'pelvis', 'obstetrics'] loop
      select e into x from jsonb_array_elements(case when jsonb_typeof(b->'organs') = 'array' then b->'organs' else '[]' end) e where e->>'key' = k limit 1;
      if p_strict and coalesce(x->>'state', '') not in ('normal', 'note', 'not_done') then raise exception 'حدد حالة كل عضو أو «لم يُفحص»'; end if;
      if p_strict and x->>'state' = 'note' and length(btrim(coalesce(x->>'note', ''))) < 2 then raise exception 'اكتب ملاحظة العضو الذي به ملاحظة'; end if;
      l := l || jsonb_build_object('key', k, 'state', case when x->>'state' in ('normal', 'note', 'not_done') then x->>'state' else '' end, 'note', case when x->>'state' = 'note' then left(btrim(coalesce(x->>'note', '')), 1000) else '' end);
    end loop;
    if p_strict and not exists (select 1 from jsonb_array_elements(l) e where e->>'state' <> 'not_done') then raise exception 'لم يُفحص أي عضو'; end if;
    return jsonb_build_object('organs', l);
  elsif p_kind = 'doppler' then
    for x in select e from jsonb_array_elements(case when jsonb_typeof(b->'vessels') = 'array' then b->'vessels' else '[]' end) e limit 30 loop
      if p_strict and btrim(coalesce(x->>'name', '')) = '' then raise exception 'اكتب اسم الوعاء'; end if;
      if p_strict and coalesce(x->>'state', '') not in ('patent', 'thrombosis', 'stenosis') then raise exception 'حدد حالة كل وعاء'; end if;
      n := jsonb_build_object('name', left(btrim(coalesce(x->>'name', '')), 120), 'state', case when x->>'state' in ('patent', 'thrombosis', 'stenosis') then x->>'state' else '' end);
      foreach f in array array['psv', 'edv', 'ri', 'pi'] loop n := n || jsonb_build_object(f, coalesce(trim_scale(lab_rad.num(x->>f, 'القياسات تُكتب بالأرقام'))::text, '')); end loop;
      l := l || n;
    end loop;
    if p_strict and jsonb_array_length(l) = 0 then raise exception 'أضف وعاءً واحدًا على الأقل'; end if;
    return jsonb_build_object('vessels', l, 'units', (select coalesce(jsonb_object_agg(field, unit), '{}') from lab_rad.field_units where branch_id = p_branch and ended_at is null));
  end if;
  raise exception 'تقرير الإيكو يُكتب من ملف المريض';
end $$;

-- ───────────────────────── doing the exam, writing the report ─────────────────────────
create function public.lab_rad_exam_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o lab_rad.orders; v_kind text; e lab_rad.exams; r lab_rad.exam_reports; t lab_rad.templates; m text; v_ver integer; b jsonb; kinds constant text[] := array['xray', 'sonar', 'doppler', 'echo'];
begin
  me := lab_rad.access(p_branch, case when p_action in ('order', 'aside') then 'order' when p_action in ('draft', 'approve', 'echo', 'template', 'template_end', 'unit') then 'report' else 'exam' end, 'radiology_on'); p := coalesce(p, '{}');
  if p_action in ('start', 'repeat', 'end', 'file', 'draft', 'approve', 'echo') then
    select x.* into o from lab_rad.orders x join lab_rad.tests q on q.id = x.test_id where x.id = nullif(p->>'id', '')::uuid and x.branch_id = p_branch and q.kind <> 'lab' for update of x;
    if not found then raise exception 'الطلب غير موجود'; end if;
    select kind into v_kind from lab_rad.tests where id = o.test_id; select * into e from lab_rad.exams where order_id = o.id;
  end if;
  if p_action = 'order' then perform lab_rad.make_orders(p_branch, me, p, kinds);
  elsif p_action = 'aside' then perform lab_rad.set_aside(p_branch, me, p, 'radiology');
  elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting']);
  elsif p_action = 'start' then
    if o.status <> 'waiting' then raise exception 'بدأ الفحص من قبل'; end if;
    perform lab_rad.pay_gate(o.id);
    if nullif(p->>'device_id', '') is not null then
      if not exists (select 1 from lab_rad.devices where id = (p->>'device_id')::integer and branch_id = p_branch and area = v_kind and active) then raise exception 'الجهاز غير موجود'; end if;
      m := lab_rad.device_gate((p->>'device_id')::integer); if m is not null then raise exception '%', m; end if;
    elsif exists (select 1 from lab_rad.devices where branch_id = p_branch and area = v_kind and active) then raise exception 'اختر الجهاز'; end if;
    if v_kind = 'xray' and not exists (select 1 from lab_rad.staff where branch_id = p_branch and duty = 'rad_tech' and admin_id::text = p->>'tech_id') then raise exception 'اختر فني الأشعة المنفذ'; end if;
    if not exists (select 1 from lab_rad.staff where branch_id = p_branch and duty = 'rad_doctor' and admin_id::text = p->>'doctor_id') then raise exception '%', case when v_kind = 'xray' then 'اختر طبيب التقرير' else 'اختر الطبيب الفاحص' end; end if;
    insert into lab_rad.exams(order_id, branch_id, device_id, tech_id, doctor_id, started_by) values (o.id, p_branch, nullif(p->>'device_id', '')::integer, case when v_kind = 'xray' then (p->>'tech_id')::uuid end, (p->>'doctor_id')::uuid, me);
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'exam_started', o.id::text, null, null);
  elsif p_action in ('repeat', 'end') then
    if o.status <> 'started' then raise exception 'المريض ليس على الجهاز الآن'; end if;
    if coalesce(p->>'films', '') !~ '^\d{0,2}$' or coalesce(p->>'prints', '') !~ '^\d{0,3}$' then raise exception 'اكتب العدد بالأرقام'; end if;
    if v_kind = 'xray' and coalesce(p->>'films', '') = '' then raise exception 'اكتب عدد الأفلام، أو 0 للتسليم الرقمي'; end if;
    if p_action = 'repeat' then
      if coalesce(p->>'reason', '') not in ('moved', 'position', 'exposure', 'other') then raise exception 'اختر سبب الإعادة'; end if;
      if p->>'reason' = 'other' and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الإعادة'; end if;
      insert into lab_rad.repeats(branch_id, order_id, reason, note, films, added_by) values (p_branch, o.id, p->>'reason', left(btrim(coalesce(p->>'note', '')), 500), nullif(p->>'films', '')::integer, me);
      perform lab_rad.log(p_branch, me, 'exam_repeated', o.id::text, null, null, p->>'note');
    else
      begin update lab_rad.exams set ended_by = me, ended_at = now(), films = nullif(p->>'films', '')::integer, film_size = left(btrim(coalesce(p->>'film_size', '')), 40), prints = nullif(p->>'prints', '')::integer, note = left(btrim(coalesce(p->>'note', '')), 1000) where order_id = o.id;
      exception when check_violation then raise exception 'راجع عدد الأفلام والصور'; end;
      update lab_rad.orders set status = 'ended' where id = o.id; perform lab_rad.log(p_branch, me, 'exam_ended', o.id::text, null, null);
    end if;
  elsif p_action = 'file' then
    if o.status in ('waiting', 'closed') then raise exception 'ابدأ الفحص أولًا'; end if;
    perform lab_rad.tie_file(p_branch, me, o.id, nullif(p->>'file_id', '')::uuid, 'radiology');
  elsif p_action in ('draft', 'approve', 'echo') then
    if o.status not in ('ended', 'reported') then raise exception 'أنهِ الفحص أولًا'; end if;
    v_ver := 1 + (select count(*) from lab_rad.exam_reports where order_id = o.id and state = 'approved');
    if v_ver > 1 and length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التصحيح'; end if;
    if p_action = 'echo' then
      if v_kind <> 'echo' then raise exception 'الفحص ليس إيكو'; end if;
      if not exists (select 1 from public.patient_echo_reports where id = nullif(p->>'echo_report_id', '')::uuid and patient_id = o.patient_id) then raise exception 'اختر تقرير الإيكو من ملف المريض'; end if;
      insert into lab_rad.exam_reports(branch_id, order_id, version, state, echo_report_id, reason, written_by, approved_by, approved_at) values (p_branch, o.id, v_ver, 'approved', (p->>'echo_report_id')::uuid, left(btrim(coalesce(p->>'reason', '')), 500), me, me, now());
    else
      b := lab_rad.clean_body(p_branch, v_kind, p->'body', p_action = 'approve');
      if p_action = 'approve' and length(btrim(coalesce(p->>'impression', ''))) < 3 then raise exception 'اكتب الخلاصة'; end if;
      if nullif(p->>'template_id', '') is not null and not exists (select 1 from lab_rad.templates where id = (p->>'template_id')::integer and branch_id = p_branch and kind = v_kind) then raise exception 'القالب غير موجود'; end if;
      insert into lab_rad.exam_reports(branch_id, order_id, version, body, impression, recommendation, template_id, reason, written_by) values (p_branch, o.id, v_ver, b, left(btrim(coalesce(p->>'impression', '')), 4000), left(btrim(coalesce(p->>'recommendation', '')), 4000), nullif(p->>'template_id', '')::integer, left(btrim(coalesce(p->>'reason', '')), 500), me)
        on conflict (order_id, version) do update set body = excluded.body, impression = excluded.impression, recommendation = excluded.recommendation, template_id = excluded.template_id, reason = excluded.reason, written_by = excluded.written_by, written_at = now() returning * into r;
      if p_action = 'approve' then update lab_rad.exam_reports set state = 'approved', approved_by = me, approved_at = now() where id = r.id; end if;
    end if;
    if p_action <> 'draft' then update lab_rad.orders set status = 'reported' where id = o.id; perform lab_rad.log(p_branch, me, case when v_ver > 1 then 'report_corrected' else 'report_approved' end, o.id::text, null, jsonb_build_object('version', v_ver), p->>'reason'); end if;
  elsif p_action = 'give' then
    if exists (select 1 from lab_rad.exam_reports where order_id = nullif(p->>'id', '')::uuid and state = 'draft') then raise exception 'التقرير قيد التصحيح. انتظر النسخة الجديدة'; end if;
    perform lab_rad.deliver(p_branch, me, p, (select max(version) from lab_rad.exam_reports where order_id = nullif(p->>'id', '')::uuid and branch_id = p_branch and state = 'approved'));
  elsif p_action in ('template', 'template_end') then
    if nullif(p->>'template_id', '') is not null then
      update lab_rad.templates set ended_by = me, ended_at = now() where id = (p->>'template_id')::integer and branch_id = p_branch and ended_at is null returning * into t; if not found then raise exception 'القالب غير موجود'; end if;
    elsif p_action = 'template_end' then raise exception 'القالب غير موجود'; end if;
    if p_action = 'template' then
      if coalesce(p->>'kind', '') not in ('xray', 'sonar', 'doppler') then raise exception 'اختر نوع الفحص'; end if;
      if length(btrim(coalesce(p->>'name', ''))) < 2 then raise exception 'اكتب اسم القالب'; end if;
      begin insert into lab_rad.templates(branch_id, kind, name, findings, impression, recommendation, added_by) values (p_branch, p->>'kind', btrim(p->>'name'), btrim(coalesce(p->>'findings', '')), btrim(coalesce(p->>'impression', '')), btrim(coalesce(p->>'recommendation', '')), me) returning * into t;
      exception when unique_violation then raise exception 'يوجد قالب بنفس الاسم'; when check_violation then raise exception 'اكتب نص القالب'; end;
    end if;
    perform lab_rad.log(p_branch, me, p_action, t.id::text, null, to_jsonb(t));
  elsif p_action = 'unit' then
    if coalesce(p->>'field', '') not in ('psv', 'edv') then raise exception 'اختر القياس'; end if;
    if btrim(coalesce(p->>'unit', '')) = '' then raise exception 'اكتب الوحدة'; end if;
    update lab_rad.field_units set ended_by = me, ended_at = now() where branch_id = p_branch and field = p->>'field' and ended_at is null;
    begin insert into lab_rad.field_units(branch_id, field, unit, added_by) values (p_branch, p->>'field', btrim(p->>'unit'), me); exception when check_violation then raise exception 'الوحدة أطول من اللازم'; end;
    perform lab_rad.log(p_branch, me, 'field_unit', p->>'field', null, jsonb_build_object('name', p->>'unit'));
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.exams_view(p_branch, p->>'q');
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.end_only
-- grant-decision: lab_rad.exam_report_guard
-- grant-decision: lab_rad.exam_report_json
-- grant-decision: lab_rad.files_json
-- grant-decision: lab_rad.exams_view
-- grant-decision: lab_rad.tie_file
-- grant-decision: lab_rad.clean_body
revoke all on function public.lab_rad_exams(uuid, text), public.lab_rad_exam_act(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_exams(uuid, text), public.lab_rad_exam_act(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_exams
-- grant-decision: public.lab_rad_exam_act

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
