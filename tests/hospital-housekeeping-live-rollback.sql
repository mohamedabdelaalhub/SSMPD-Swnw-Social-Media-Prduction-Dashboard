-- The housekeeping service of a hospital.
-- A dry run of 20261230115000_hospital_housekeeping.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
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
  if to_regclass('hospital.clean_jobs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('housekeeping', 'النظافة', 89);
insert into hospital.duties(code, name, services, sort) values
  ('cleaner', 'عامل نظافة', '{housekeeping}', 8901), ('cleaning_supervisor', 'مشرف النظافة', '{housekeeping}', 8902), ('ward_nurse', 'تمريض: تأكيد جاهزية السرير', '{housekeeping}', 8903),
  ('cleaning_requester', 'قسم يطلب التنظيف', '{housekeeping}', 8904), ('maintenance', 'الصيانة: أعطال المرور اليومي', '{housekeeping}', 8905);
insert into hospital.setting_keys(key, service, label, kind, unit, lo, hi, start, required, note, sort) values
  ('clean_after_exit', 'housekeeping', 'تعقيم تلقائي بعد خروج المريض أو نقله', 'bool', '', null, null, 'true', true, 'يشمل الرعاية المركزة', 8901),
  ('clean_after_case', 'housekeeping', 'تعقيم تلقائي بعد كل حالة بغرف العمليات', 'bool', '', null, null, 'true', true, 'يعمل مع خطوة العمليات', 8902),
  ('theatre_minutes', 'housekeeping', 'المدة المتوقعة لتعقيم غرفة العمليات', 'int', 'دقيقة', 5, 600, null, false, 'يحددها مسؤول مكافحة العدوى', 8903),
  ('deep_steps', 'housekeeping', 'خطوات التعقيم', 'lines', '', null, null, null, false, 'يحددها مسؤول مكافحة العدوى', 8904);

create table hospital.clean_jobs (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id),
  cleaning_id uuid unique references inpatient.cleanings(id),                  -- the bed board's own row, for a bed after a patient; null = a request made here
  place_key text not null, place text not null, kind text not null check (kind in ('after_exit', 'after_case', 'normal', 'urgent', 'spill', 'theatre_prep')), dept text not null default '', auto boolean not null default false,
  asked_at timestamptz not null default now(), asked_by uuid references public.admins(id), started_at timestamptz check (started_at >= asked_at), started_by uuid references public.admins(id),
  steps jsonb not null default '[]', done_at timestamptz, done_by uuid references public.admins(id), check ((cleaning_id is not null) = (kind = 'after_exit')), check (done_at is null or started_at is not null)
);
create index clean_jobs_day on hospital.clean_jobs(branch_id, asked_at desc);
create table hospital.clean_rounds (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), floor text not null check (length(btrim(floor)) between 1 and 60),
  by_id uuid not null references public.admins(id), at timestamptz not null default now(), unique (id, branch_id)
);
create table hospital.clean_scores (
  id bigint generated always as identity primary key, branch_id uuid not null, round_id uuid not null, item text not null check (item in ('baths', 'halls', 'reception', 'rooms')), score text not null check (score in ('good', 'fair', 'bad')),
  note text not null default '' check (length(note) <= 300), kind text check (kind in ('cleaning', 'fault')), file_id uuid,
  fixed_at timestamptz, fixed_by uuid references public.admins(id), fix_note text not null default '',
  unique (round_id, item), foreign key (round_id, branch_id) references hospital.clean_rounds(id, branch_id), foreign key (file_id, branch_id) references hospital.files(id, branch_id),
  check (score <> 'bad' or length(btrim(note)) >= 2), check ((note = '') = (kind is null)), check (fixed_at is null or kind = 'fault')
);
alter table hospital.clean_jobs enable row level security;
alter table hospital.clean_rounds enable row level security;
alter table hospital.clean_scores enable row level security;
revoke all on hospital.clean_jobs, hospital.clean_rounds, hospital.clean_scores from public, anon, authenticated;

-- every place on the map: active beds (the operating rooms too) and the general areas the hospital added
create function hospital.clean_places(p_branch uuid) returns table (key text, name text, unit text, counted boolean, sort bigint) language sql stable security definer set search_path = pg_catalog, public as $$
  select x.key, x.name, x.unit, x.counted, row_number() over (order by x.o, x.us, x.bs) from (
    select 'b:' || d.id key, coalesce(r.name || ' · ', '') || d.name name, u.name unit, u.counted, 0 o, u.sort us, d.sort * 1000 + d.id bs from inpatient.beds d join inpatient.units u on u.id = d.unit_id left join inpatient.rooms r on r.id = d.room_id where d.branch_id = p_branch and d.active
    union all select 'p:' || p.id, p.name, 'مناطق عامة', false, 1, 0, p.id from hospital.places p where p.branch_id = p_branch and p.kind = 'area' and p.active) x $$;
-- all the work of a branch in one list: the bed board's cleanings and the requests made here
create function hospital.clean_list(p_branch uuid) returns table (id text, cleaning_id uuid, job_id uuid, place_key text, place text, kind text, dept text, auto boolean, asked_at timestamptz, started_at timestamptz, worker text, steps jsonb,
  nurse text, nurse_id uuid, nurse_at timestamptz, supervisor text, supervisor_id uuid, supervisor_at timestamptz, done_at timestamptz) language sql stable security definer set search_path = pg_catalog, public as $$
  select 'c:' || c.id, c.id, j.id, 'b:' || c.bed_id, coalesce(r.name || ' · ', '') || d.name || ' · ' || u.name, 'after_exit', '', true, c.started_at, j.started_at, hospital.who(j.started_by), coalesce(j.steps, '[]'),
         c.nursing_name, c.nursing_by, c.nursing_at, c.supervision_name, c.supervision_by, c.supervision_at, c.ended_at
    from inpatient.cleanings c join inpatient.beds d on d.id = c.bed_id join inpatient.units u on u.id = d.unit_id left join inpatient.rooms r on r.id = d.room_id left join hospital.clean_jobs j on j.cleaning_id = c.id
   where c.branch_id = p_branch and (hospital.setting(p_branch, 'clean_after_exit') = 'true' or j.id is not null)
  union all select 'j:' || j.id, null, j.id, j.place_key, j.place, j.kind, j.dept, j.auto, j.asked_at, j.started_at, hospital.who(j.started_by), j.steps, null, null, null, null, null, null, j.done_at from hospital.clean_jobs j where j.branch_id = p_branch and j.cleaning_id is null $$;
-- for the operations step (not built): opens the cleaning after a case. No client can call it
create function hospital.clean_open(p_branch uuid, p_place_key text) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare v uuid;
begin
  if not exists (select 1 from hospital.branch_services where branch_id = p_branch and service = 'housekeeping' and is_on) or hospital.setting(p_branch, 'clean_after_case') is distinct from 'true' then return null; end if;
  insert into hospital.clean_jobs(branch_id, place_key, place, kind, auto) select p_branch, x.key, x.name || ' · ' || x.unit, 'after_case', true from hospital.clean_places(p_branch) x where x.key = p_place_key returning id into v;
  return v;
end $$;

create function hospital.housekeeping_board(p_branch uuid, p_day date) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (select coalesce(p_day, hospital.day(now())) d, coalesce(p_day, hospital.day(now())) = hospital.day(now()) today),
  l as (select x.* from hospital.clean_list(p_branch) x, t where (t.today and x.done_at is null) or hospital.day(x.asked_at) = t.d or hospital.day(x.done_at) = t.d)
  select hospital.common(p_branch, 'housekeeping') || jsonb_build_object('day', t.d, 'clean_minutes', (select cleaning_minutes from inpatient.settings where branch_id = p_branch),
    'rooms', (select coalesce(jsonb_agg(jsonb_build_object('key', p.key, 'name', p.name, 'unit', p.unit, 'state', case when w.started then 'now' when w.deep then 'deep' when w.id is not null then 'normal' else 'ready' end, 'since', coalesce(w.since, z.at), 'auto', w.auto, 'kind', w.kind, 'job', w.id) order by p.sort), '[]')
      from hospital.clean_places(p_branch) p
      left join lateral (select x.id, x.auto, x.kind, x.started_at is not null started, x.kind in ('after_exit', 'after_case') deep, coalesce(x.started_at, x.asked_at) since from l x where x.place_key = p.key and x.done_at is null
                          order by x.started_at is null, x.kind not in ('after_exit', 'after_case'), x.asked_at limit 1) w on true
      left join lateral (select max(x.done_at) at from hospital.clean_list(p_branch) x where x.place_key = p.key) z on true),
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'place_key', x.place_key, 'place', x.place, 'kind', x.kind, 'dept', x.dept, 'auto', x.auto, 'asked_at', x.asked_at, 'started_at', x.started_at, 'done_at', x.done_at, 'worker', x.worker, 'steps', x.steps, 'bed', x.cleaning_id is not null,
        'minutes', case when x.started_at is not null then round(extract(epoch from x.started_at - x.asked_at) / 60) end, 'nurse', x.nurse, 'nurse_at', x.nurse_at, 'supervisor', x.supervisor, 'supervisor_at', x.supervisor_at,
        'mine', public.my_admin_id() in (x.nurse_id, x.supervisor_id)) order by (x.done_at is not null), (x.started_at is not null), x.asked_at), '[]') from l x),
    'average', (select round(avg(extract(epoch from x.started_at - x.asked_at) / 60)) from l x where hospital.day(x.started_at) = t.d),
    'rounds', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'floor', r.floor, 'by', hospital.who(r.by_id), 'at', r.at, 'scores', (select jsonb_object_agg(s.item, jsonb_build_object('score', s.score, 'note', s.note, 'kind', s.kind, 'file', s.file_id)) from hospital.clean_scores s where s.round_id = r.id)) order by r.at desc), '[]')
      from hospital.clean_rounds r where r.branch_id = p_branch and hospital.day(r.at) = t.d),
    'faults', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'item', s.item, 'floor', r.floor, 'note', s.note, 'file', s.file_id, 'at', r.at, 'by', hospital.who(r.by_id), 'fixed_at', s.fixed_at, 'fixed_by', hospital.who(s.fixed_by), 'fix_note', s.fix_note) order by (s.fixed_at is not null), r.at), '[]')
      from hospital.clean_scores s join hospital.clean_rounds r on r.id = s.round_id where s.branch_id = p_branch and s.kind = 'fault' and ((t.today and s.fixed_at is null) or hospital.day(r.at) = t.d or hospital.day(s.fixed_at) = t.d))) from t $$;

create function public.hospital_housekeeping(p_branch uuid, p_day date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'housekeeping'); return hospital.housekeeping_board(p_branch, p_day); end $$;

create function public.hospital_housekeeping_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; x record; j hospital.clean_jobs; c inpatient.cleanings; s hospital.clean_scores; v uuid; f uuid; k text; t text; q jsonb; todo jsonb; pl record;
begin
  me := hospital.access(p_branch, 'housekeeping', case p_action when 'ask' then array['cleaning_requester', 'ward_nurse', 'cleaning_supervisor'] when 'start' then array['cleaner', 'cleaning_supervisor'] when 'step' then array['cleaner', 'cleaning_supervisor'] when 'done' then array['cleaner', 'cleaning_supervisor']
    when 'confirm' then array['ward_nurse', 'cleaning_supervisor'] when 'fixed' then array['maintenance'] else array['cleaning_supervisor'] end);

  if p_action = 'ask' then
    select * into pl from hospital.clean_places(p_branch) z where z.key = p->>'place_key';
    if not found then raise exception 'اختر المكان'; end if;
    k := hospital.pick(p->>'kind', array['normal', 'urgent', 'spill', 'theatre_prep'], 'اختر نوع الطلب');
    if k = 'theatre_prep' and (pl.counted or pl.key !~ '^b:') then raise exception 'التجهيز لغرف العمليات فقط'; end if;
    if exists (select 1 from hospital.clean_jobs z where z.branch_id = p_branch and z.place_key = pl.key and z.kind = k and z.done_at is null) then raise exception 'يوجد طلب مفتوح لنفس المكان'; end if;
    insert into hospital.clean_jobs(branch_id, place_key, place, kind, dept, asked_by) values (p_branch, pl.key, pl.name || ' · ' || pl.unit, k, hospital.need(p->>'dept', 1, 60, 'اكتب القسم الطالب'), me);
    perform hospital.notify(p_branch, 'housekeeping', 'cleaner', 'طلب تنظيف', pl.name || ' · ' || pl.unit, k = 'spill');

  elsif p_action in ('start', 'step', 'done', 'confirm') then
    select * into x from hospital.clean_list(p_branch) z where z.id = p->>'id';
    if not found or x.done_at is not null then raise exception 'الطلب انتهى'; end if;
    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update; else select * into j from hospital.clean_jobs where id = x.job_id for update; end if;
    if p_action = 'start' then
      if x.started_at is not null then raise exception 'بدأ التنظيف من قبل'; end if;
      if x.cleaning_id is not null then insert into hospital.clean_jobs(branch_id, cleaning_id, place_key, place, kind, auto, asked_at, started_at, started_by) values (p_branch, c.id, x.place_key, x.place, 'after_exit', true, x.asked_at, now(), me);
      else update hospital.clean_jobs set started_at = now(), started_by = me where id = j.id; end if;
    else
      if x.started_at is null then raise exception 'ابدأ التنظيف أولًا'; end if;
      todo := case when x.kind in ('after_exit', 'after_case') then coalesce(hospital.setting(p_branch, 'deep_steps'), '[]') else '[]' end;
      if p_action = 'step' then
        t := p->>'step'; if not todo ? coalesce(t, '') then raise exception 'الخطوة غير موجودة'; end if;
        if jsonb_typeof(p->'ok') is distinct from 'boolean' then raise exception 'اختر الحالة'; end if;
        update hospital.clean_jobs set steps = (select coalesce(jsonb_agg(y), '[]') from jsonb_array_elements(steps) y where y->>'step' <> t) || case when (p->>'ok')::boolean then jsonb_build_array(jsonb_build_object('step', t, 'by', me, 'at', now())) else '[]' end where id = x.job_id;
      else
        select string_agg(y, '، ') into t from jsonb_array_elements_text(todo) y where not exists (select 1 from jsonb_array_elements(x.steps) z where z->>'step' = y);
        if t is not null then raise exception 'لم تكتمل الخطوات: %', t; end if;
        if p_action = 'done' then
          if x.cleaning_id is not null then raise exception 'السرير يصبح جاهزًا بتأكيد التمريض وتأكيد الإشراف'; end if;
          update hospital.clean_jobs set done_at = now(), done_by = me where id = j.id;
        else
          -- the two confirmations of a bed, on the bed board's own row: two accounts, and the cleaner never confirms his own work
          if x.cleaning_id is null then raise exception 'إجراء غير معروف'; end if;
          k := hospital.pick(p->>'side', array['nurse', 'supervisor'], 'اختر التأكيد');
          if not hospital.has_duty(p_branch, array[case k when 'nurse' then 'ward_nurse' else 'cleaning_supervisor' end]) then raise exception 'هذا التأكيد ليس من اختصاصك' using errcode = '42501'; end if;
          if me in (c.nursing_by, c.supervision_by) then raise exception 'التأكيدان لشخصين مختلفين' using errcode = '42501'; end if;
          if me = (select started_by from hospital.clean_jobs where id = x.job_id) then raise exception 'لا يؤكد النظافة من قام بها' using errcode = '42501'; end if;
          if k = 'nurse' then
            if c.nursing_at is not null then raise exception 'تم هذا التأكيد من قبل'; end if;
            update inpatient.cleanings set nursing_name = left(hospital.who(me), 120), nursing_by = me, nursing_at = now() where id = c.id returning * into c;
          else
            if c.supervision_at is not null then raise exception 'تم هذا التأكيد من قبل'; end if;
            update inpatient.cleanings set supervision_name = left(hospital.who(me), 120), supervision_by = me, supervision_at = now() where id = c.id returning * into c;
          end if;
          perform inpatient.log(p_branch, me, case k when 'nurse' then 'clean_nursing' else 'clean_supervision' end, c.id::text, c.bed_id, null, jsonb_build_object('name', hospital.who(me)));
          if c.nursing_at is not null and c.supervision_at is not null then
            update inpatient.cleanings set ended_at = now() where id = c.id; update hospital.clean_jobs set done_at = now(), done_by = me where id = x.job_id;
            perform inpatient.log(p_branch, me, 'bed_ready', c.id::text, c.bed_id, null, null);
          end if;
        end if;
      end if;
    end if;
    perform hospital.log(p_branch, 'housekeeping', me, p_action, x.id, null, p);

  elsif p_action = 'round' then
    if jsonb_typeof(p->'scores') is distinct from 'object' then raise exception 'اختر التقييم'; end if;
    insert into hospital.clean_rounds(branch_id, floor, by_id) values (p_branch, hospital.need(p->>'floor', 1, 60, 'اكتب الدور'), me) returning id into v;
    for k, t in select * from (values ('baths', 'الحمامات'), ('halls', 'الممرات'), ('reception', 'الاستقبال'), ('rooms', 'الغرف')) z(a, b) loop
      q := p->'scores'->k; f := null;
      if q is null or jsonb_typeof(q) <> 'object' then raise exception 'اختر تقييم: %', t; end if;
      perform hospital.pick(q->>'score', array['good', 'fair', 'bad'], 'اختر تقييم: ' || t);
      if q->>'score' = 'bad' and length(btrim(coalesce(q->>'note', ''))) < 2 then raise exception 'اكتب ملاحظة: %', t; end if;
      if btrim(coalesce(q->>'note', '')) <> '' then
        perform hospital.pick(q->>'kind', array['cleaning', 'fault'], 'اختر نوع الملاحظة: ' || t);
        if jsonb_typeof(q->'picture') = 'object' then f := hospital.file_add(p_branch, 'housekeeping', 'photo', 'المرور اليومي: ' || t, q->'picture', me); end if;
        if q->>'kind' = 'fault' then perform hospital.notify(p_branch, 'housekeeping', 'maintenance', 'عطل صيانة', t || ' · ' || btrim(p->>'floor') || ' · ' || left(btrim(q->>'note'), 200)); end if;
      end if;
      insert into hospital.clean_scores(branch_id, round_id, item, score, note, kind, file_id) values (p_branch, v, k, q->>'score', left(btrim(coalesce(q->>'note', '')), 300), case when btrim(coalesce(q->>'note', '')) <> '' then q->>'kind' end, f);
    end loop;
    perform hospital.log(p_branch, 'housekeeping', me, 'round', v::text);
  elsif p_action = 'fixed' then
    update hospital.clean_scores set fixed_at = now(), fixed_by = me, fix_note = hospital.need(p->>'note', 2, 300, 'اكتب ما تم') where id = (p->>'id')::bigint and branch_id = p_branch and kind = 'fault' and fixed_at is null;
    if not found then raise exception 'العطل مسجل إصلاحه من قبل'; end if;
    perform hospital.log(p_branch, 'housekeeping', me, 'fixed', p->>'id');
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.housekeeping_board(p_branch, null);
end $$;

revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.clean_places
-- grant-decision: hospital.clean_list
-- grant-decision: hospital.clean_open
-- grant-decision: hospital.housekeeping_board
-- grant-decision: public.hospital_housekeeping
-- grant-decision: public.hospital_housekeeping_act
revoke all on function public.hospital_housekeeping(uuid, date), public.hospital_housekeeping_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_housekeeping(uuid, date), public.hospital_housekeeping_act(uuid, text, jsonb) to authenticated;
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
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; b jsonb; j text; c uuid; bed int; k text;
begin
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'switched off: refused', r = '', r from pg_temp.refused(format('select public.hospital_housekeeping(%L)', z)) r;
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on, on_at) values (z, 'housekeeping', true, now());
  perform pg_temp.duty(1, 'cleaner'), pg_temp.duty(2, 'ward_nurse'), pg_temp.duty(3, 'cleaning_supervisor');
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account: refused', r = '', r from pg_temp.refused(format('select public.hospital_housekeeping(%L)', z)) r;
  select d.id into bed from inpatient.beds d where d.branch_id = z and d.active and not exists (select 1 from inpatient.cleanings x where x.bed_id = d.id and x.ended_at is null) order by d.id desc limit 1;
  insert into inpatient.cleanings(branch_id, bed_id, cause, started_at, due_at) values (z, bed, 'left', now(), now() + interval '1 hour') returning id into c; j := 'c:' || c;
  perform pg_temp.me(1); b := public.hospital_housekeeping(z); insert into dry(step, ok, actual) values ('a bed to clean is a request by itself', b->'jobs' @> jsonb_build_array(jsonb_build_object('id', j)), null);
  perform public.hospital_housekeeping_act(z, 'start', jsonb_build_object('id', j)); perform pg_temp.me(2); perform public.hospital_housekeeping_act(z, 'confirm', jsonb_build_object('id', j, 'side', 'nurse'));
  insert into dry(step, ok, actual) select 'one confirmation does not free the bed', ended_at is null, null from inpatient.cleanings where id = c;
  perform pg_temp.me(3); perform public.hospital_housekeeping_act(z, 'confirm', jsonb_build_object('id', j, 'side', 'supervisor')); insert into dry(step, ok, actual) select 'the second one does', ended_at is not null, null from inpatient.cleanings where id = c;
  k := public.hospital_housekeeping(z)->'rooms'->0->>'key'; b := public.hospital_housekeeping_act(z, 'ask', jsonb_build_object('place_key', k, 'kind', 'spill', 'dept', 'قسم تجربة')); insert into dry(step, ok, actual) values ('a request by hand is written', jsonb_array_length(b->'jobs') >= 2, null);
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_housekeeping(uuid, date), public.hospital_housekeeping_act(uuid, text, jsonb);
drop function hospital.housekeeping_board(uuid, date), hospital.clean_open(uuid, text), hospital.clean_list(uuid), hospital.clean_places(uuid);
drop table hospital.clean_scores, hospital.clean_rounds, hospital.clean_jobs;
delete from hospital.private_views where service = 'housekeeping';
delete from hospital.files where service = 'housekeeping';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'housekeeping');
delete from hospital.approvals where service = 'housekeeping';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'housekeeping');
delete from hospital.notices where service = 'housekeeping';
delete from hospital.audit where service = 'housekeeping';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'housekeeping');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'housekeeping');
delete from hospital.setting_keys where service = 'housekeeping';
update hospital.duties set services = array_remove(services, 'housekeeping') where 'housekeeping' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['housekeeping']);
delete from hospital.duties where services = array['housekeeping'];
delete from hospital.branch_services where service = 'housekeeping';
delete from hospital.services where code = 'housekeeping';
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
