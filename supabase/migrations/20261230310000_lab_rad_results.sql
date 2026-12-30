-- Laboratory and radiology, part 2 of 6: typed results, reference ranges and critical limits, the critical notice, and the two signatures. A draft, OFF like the whole module.
-- NO range, critical limit or unit is written here: the tables start EMPTY. Only the lab manager enters them; a range is never edited: it ends and a new one starts, so the
--   history stays. A value takes a copy of the range that fits the patient's age and sex on that day. No fitting range = no judgement («لا يوجد مدى مرجعي مسجل»), never a guess.
-- A critical value cannot be approved before its notice is recorded: who was told, his role, when, how, whether he read it back, and who told him.
-- Two signatures: the technician who entered (level 1), then the lab manager or, at night, his deputy on duty (level 2). The one who entered never approves, whatever duties he has.
--   The deputy signs and returns only: ranges, critical limits and tests stay with the lab manager. The hours of the night are not written: no clock stops the deputy.
-- An approved result is never changed or deleted (triggers): a correction is a new version with a reason, and the old one stays visible.
-- Rollback: supabase/rollbacks/20261230310000_lab_rad_results.rollback.sql · PGlite: tests/lab-rad-results-sql.cjs · Live dry-run (all parts): tests/lab-rad-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('lab_rad.orders') is null then raise exception 'طبّق الجزء الأول أولًا'; end if;
  if to_regclass('lab_rad.results') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table lab_rad.analytes (
  id integer generated always as identity primary key, branch_id uuid not null references lab_rad.settings(branch_id), test_id integer not null,
  name text not null check (length(btrim(name)) between 1 and 120), kind text not null check (kind in ('number', 'text')),
  unit text not null default '' check (length(unit) <= 40),                    -- as the lab manager wrote it; '' = none was registered
  active boolean not null default true, sort integer not null default 50, added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  unique (id, branch_id), foreign key (test_id, branch_id) references lab_rad.tests(id, branch_id)
);
create unique index analytes_name on lab_rad.analytes(test_id, name) where active;
create table lab_rad.ranges (
  id integer generated always as identity primary key, branch_id uuid not null, analyte_id integer not null,
  sex text not null check (sex in ('any', 'male', 'female')), age_from integer not null default 0 check (age_from >= 0), age_to integer check (age_to > age_from),   -- days; age_to is not included, null = no end
  from_text text not null default '', to_text text not null default '',        -- as typed, for the screen
  low numeric, high numeric, crit_low numeric, crit_high numeric,
  added_by uuid not null references public.admins(id), added_at timestamptz not null default now(),
  ended_by uuid references public.admins(id), ended_at timestamptz, end_reason text not null default '' check (length(end_reason) <= 500),
  check (coalesce(low, high, crit_low, crit_high) is not null), check (low < high), check (crit_low < crit_high), check (crit_low < low), check (crit_high > high), check (crit_low < high), check (crit_high > low),
  check ((ended_at is null) = (ended_by is null)), check (ended_at is null or length(btrim(end_reason)) >= 3),
  unique (id, branch_id), foreign key (analyte_id, branch_id) references lab_rad.analytes(id, branch_id)
);
create table lab_rad.results (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, order_id uuid not null, version integer not null check (version > 0),
  state text not null default 'entered' check (state in ('entered', 'replaced', 'returned', 'approved')),
  device_id integer, note text not null default '' check (length(note) <= 1000), reason text not null default '' check (length(reason) <= 500),
  entered_by uuid not null references public.admins(id), entered_at timestamptz not null default now(),
  returned_by uuid references public.admins(id), returned_at timestamptz, return_reason text not null default '' check (length(return_reason) <= 500),
  approved_by uuid references public.admins(id), approved_at timestamptz, approve_note text not null default '' check (length(approve_note) <= 1000),
  check (version = 1 or length(btrim(reason)) >= 3),
  check ((state = 'approved') = (approved_by is not null and approved_at is not null)), check (approved_by is distinct from entered_by),       -- the maker is never the checker
  check ((state = 'returned') = (returned_by is not null and returned_at is not null)), check (state <> 'returned' or length(btrim(return_reason)) >= 3),
  unique (id, branch_id), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id), foreign key (device_id, branch_id) references lab_rad.devices(id, branch_id)
);
create unique index results_one_open on lab_rad.results(order_id) where state = 'entered';
create unique index results_version on lab_rad.results(order_id, version) where state = 'approved';
create table lab_rad.result_values (
  id bigint generated always as identity primary key, branch_id uuid not null, result_id uuid not null, analyte_id integer not null,
  sign text not null default '' check (sign in ('', '<', '>')), value numeric, words text not null default '' check (length(words) <= 500), unit text not null,
  range_id integer, low numeric, high numeric, crit_low numeric, crit_high numeric,
  flag text not null check (flag in ('normal', 'low', 'high', 'critical', 'unsure', 'none', 'text', 'skipped')),
  check ((flag in ('text', 'skipped')) = (value is null)), check ((flag = 'none') = (range_id is null and value is not null)),
  unique (result_id, analyte_id), unique (id, branch_id),
  foreign key (result_id, branch_id) references lab_rad.results(id, branch_id), foreign key (analyte_id, branch_id) references lab_rad.analytes(id, branch_id), foreign key (range_id, branch_id) references lab_rad.ranges(id, branch_id)
);
create table lab_rad.critical_notices (
  value_id bigint primary key, branch_id uuid not null,
  told_name text not null check (length(btrim(told_name)) between 2 and 120), told_role text not null check (told_role in ('doctor', 'emergency', 'nursing')), told_at timestamptz not null,
  method text not null check (method in ('phone', 'in_person', 'other')), read_back boolean not null, note text not null default '' check (length(note) <= 500),
  told_by uuid not null references public.admins(id), recorded_at timestamptz not null default now(),
  foreign key (value_id, branch_id) references lab_rad.result_values(id, branch_id)
);
alter table lab_rad.analytes enable row level security;
alter table lab_rad.ranges enable row level security;
alter table lab_rad.results enable row level security;
alter table lab_rad.result_values enable row level security;
alter table lab_rad.critical_notices enable row level security;
revoke all on lab_rad.analytes, lab_rad.ranges, lab_rad.results, lab_rad.result_values, lab_rad.critical_notices from public, anon, authenticated;

-- ───────────────────────── what can never change, whoever writes ─────────────────────────
create function lab_rad.frozen() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' then raise exception 'السجل لا يُحذف'; end if;
  if tg_table_name = 'results' then
    if old.state <> 'entered' then raise exception 'النتيجة المعتمدة لا تُعدَّل. سجّل تصحيحًا بسبب'; end if;
    if (to_jsonb(new) - array['state', 'returned_by', 'returned_at', 'return_reason', 'approved_by', 'approved_at', 'approve_note']) <> (to_jsonb(old) - array['state', 'returned_by', 'returned_at', 'return_reason', 'approved_by', 'approved_at', 'approve_note'])
      then raise exception 'القيم المسجلة لا تُعدَّل. أدخل نتيجة جديدة'; end if;
  elsif tg_table_name = 'ranges' then
    if old.ended_at is not null or new.ended_at is null or (to_jsonb(new) - array['ended_by', 'ended_at', 'end_reason']) <> (to_jsonb(old) - array['ended_by', 'ended_at', 'end_reason']) then raise exception 'المدى لا يُعدَّل. يُنهى ويُسجَّل مدى جديد'; end if;
  else raise exception 'السجل لا يُعدَّل'; end if;
  return new;
end $$;
create trigger frozen before update or delete on lab_rad.results for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.result_values for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.critical_notices for each row execute function lab_rad.frozen();
create trigger frozen before update or delete on lab_rad.ranges for each row execute function lab_rad.frozen();
create function lab_rad.value_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin if (select state from lab_rad.results where id = new.result_id) is distinct from 'entered' then raise exception 'النتيجة المعتمدة لا تُعدَّل. سجّل تصحيحًا بسبب'; end if; return new; end $$;
create trigger value_guard before insert on lab_rad.result_values for each row execute function lab_rad.value_guard();
-- never two ranges for the same person: the analyte's row is locked, then the running ranges are compared
create function lab_rad.range_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform 1 from lab_rad.analytes where id = new.analyte_id and active and kind = 'number' for update; if not found then raise exception 'المؤشر متوقف أو ليس رقميًا'; end if;
  if exists (select 1 from lab_rad.ranges r where r.analyte_id = new.analyte_id and r.ended_at is null and (r.sex = 'any' or new.sex = 'any' or r.sex = new.sex) and int4range(r.age_from, r.age_to) && int4range(new.age_from, new.age_to))
    then raise exception 'يوجد مدى سارٍ لنفس السن والنوع. أنهِه أو عدّله أولًا'; end if;
  return new;
end $$;
create trigger range_guard before insert on lab_rad.ranges for each row execute function lab_rad.range_guard();

-- ───────────────────────── the judgement ─────────────────────────
create function lab_rad.days(p_value numeric, p_unit text) returns integer language sql immutable set search_path = pg_catalog as $$ select round(p_value * case p_unit when 'day' then 1 when 'month' then 30.4375 when 'year' then 365.25 end)::integer $$;
-- the one running range that covers this patient for sure. The age is known to its unit (40 years = any day of that year), so a range that covers only a part of it is not used
create function lab_rad.fit(p_analyte integer, o lab_rad.orders) returns lab_rad.ranges language sql stable security definer set search_path = pg_catalog, public as $$
  select r from lab_rad.ranges r where r.analyte_id = p_analyte and r.ended_at is null and (r.sex = 'any' or r.sex = o.sex)
    and ((r.age_from = 0 and r.age_to is null) or (o.age_value is not null and r.age_from <= lab_rad.days(o.age_value, o.age_unit) and (r.age_to is null or r.age_to >= lab_rad.days(o.age_value + 1, o.age_unit)))) limit 1 $$;
-- «<» and «>» are results the device could not count further: judged only when certain, else «unsure». A value ON a critical limit is critical; a value ON a normal limit is normal
create function lab_rad.judge(p_sign text, v numeric, r lab_rad.ranges) returns text language sql immutable set search_path = pg_catalog as $$
  select case when r.id is null then 'none'
    when p_sign = '' then case when v <= r.crit_low or v >= r.crit_high then 'critical' when v < r.low then 'low' when v > r.high then 'high' when r.low is null and r.high is null then 'unsure' else 'normal' end
    when p_sign = '<' then case when v <= r.crit_low then 'critical' when r.crit_low is null and v <= r.low then 'low' when r.crit_low is null and r.low is null and v <= r.high then 'normal' else 'unsure' end
    else case when v >= r.crit_high then 'critical' when r.crit_high is null and v >= r.high then 'high' when r.crit_high is null and r.high is null and v >= r.low then 'normal' else 'unsure' end end $$;
-- may this device be used now? (part 5 replaces it with the quality log and the faults)
create function lab_rad.device_gate(p_device integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select null::text $$;

-- ───────────────────────── reading ─────────────────────────
create function lab_rad.range_json(r lab_rad.ranges) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'sex', r.sex, 'from', r.from_text, 'to', r.to_text, 'low', r.low, 'high', r.high, 'crit_low', r.crit_low, 'crit_high', r.crit_high,
    'added_by', lab_rad.who(r.added_by), 'added_at', r.added_at, 'ended_by', lab_rad.who(r.ended_by), 'ended_at', r.ended_at, 'end_reason', r.end_reason) end $$;
create function lab_rad.result_json(r lab_rad.results) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when r.id is null then null else jsonb_build_object('id', r.id, 'version', r.version, 'state', r.state, 'note', r.note, 'reason', r.reason, 'device', (select name from lab_rad.devices where id = r.device_id), 'device_id', r.device_id,
    'entered_by', lab_rad.who(r.entered_by), 'entered_by_id', r.entered_by, 'entered_at', r.entered_at, 'approved_by', lab_rad.who(r.approved_by), 'approved_at', r.approved_at, 'approve_note', r.approve_note,
    'returned_by', lab_rad.who(r.returned_by), 'returned_at', r.returned_at, 'return_reason', r.return_reason,
    'values', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'analyte_id', a.id, 'name', a.name, 'unit', v.unit, 'sign', v.sign, 'value', v.value, 'words', v.words, 'flag', v.flag, 'low', v.low, 'high', v.high, 'crit_low', v.crit_low, 'crit_high', v.crit_high,
        'notice', (select jsonb_build_object('told_name', n.told_name, 'told_role', n.told_role, 'told_at', n.told_at, 'method', n.method, 'read_back', n.read_back, 'note', n.note, 'told_by', lab_rad.who(n.told_by)) from lab_rad.critical_notices n where n.value_id = v.id)) order by a.sort, a.id), '[]')
      from lab_rad.result_values v join lab_rad.analytes a on a.id = v.analyte_id where v.result_id = r.id)) end $$;
create function lab_rad.results_view(p_branch uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select lab_rad.base(p_branch) || jsonb_build_object(
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'lab_unit', lab_unit, 'stop', lab_rad.device_gate(id)) order by sort, name), '[]') from lab_rad.devices where branch_id = p_branch and area = 'lab' and active),
    'orders', (select coalesce(jsonb_agg(lab_rad.order_json(o) || jsonb_build_object('sample', lab_rad.sample_json(o.id),
        'analytes', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'unit', a.unit, 'kind', a.kind, 'range', lab_rad.range_json(lab_rad.fit(a.id, o)), 'other_ranges', exists (select 1 from lab_rad.ranges x where x.analyte_id = a.id and x.ended_at is null)) order by a.sort, a.id), '[]') from lab_rad.analytes a where a.test_id = o.test_id and a.active),
        'result', lab_rad.result_json((select r from lab_rad.results r where r.order_id = o.id and r.state = 'entered')),
        'returned', lab_rad.result_json((select r from lab_rad.results r where r.order_id = o.id and r.state = 'returned' and r.entered_at = (select max(entered_at) from lab_rad.results z where z.order_id = o.id) limit 1)),
        'approved', (select coalesce(jsonb_agg(lab_rad.result_json(r) order by r.version desc), '[]') from lab_rad.results r where r.order_id = o.id and r.state = 'approved'))
        order by (o.status = 'approved'), (o.priority <> 'emergency'), o.created_at), '[]')
      from lab_rad.orders o join lab_rad.tests t on t.id = o.test_id where o.branch_id = p_branch and t.kind = 'lab' and o.route = 'inside'
       and (o.status in ('received', 'entered') or (o.status = 'approved' and exists (select 1 from lab_rad.results r where r.order_id = o.id and r.approved_at >= lab_rad.day_start()))))) $$;
create function public.lab_rad_results(p_branch uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform lab_rad.access(p_branch, 'view', 'lab_on'); return lab_rad.results_view(p_branch); end $$;

-- ───────────────────────── entering, telling, approving ─────────────────────────
create function public.lab_rad_result_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; o lab_rad.orders; r lab_rad.results; a lab_rad.analytes; g lab_rad.ranges; x jsonb; v_id uuid; v_ver integer; v text; m text; v_told timestamptz; val lab_rad.result_values; n integer := 0;
begin
  me := lab_rad.access(p_branch, case when p_action in ('approve', 'return') then 'sign' else 'result' end, 'lab_on'); p := coalesce(p, '{}');
  if p_action in ('enter', 'age') then
    select q.* into o from lab_rad.orders q join lab_rad.tests t on t.id = q.test_id where q.id = nullif(p->>'id', '')::uuid and q.branch_id = p_branch and t.kind = 'lab' and q.route = 'inside' for update of q;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if o.status not in ('received', 'entered', 'approved') then raise exception 'العينة لم تُستلم في المعمل بعد'; end if;
  end if;
  if p_action = 'age' then
    if o.status = 'approved' then raise exception 'السن والنوع لا يتغيّران بعد الاعتماد'; end if;
    if coalesce(p->>'age_value', '') !~ '^\d{1,4}$' or coalesce(p->>'age_unit', '') not in ('day', 'month', 'year') or coalesce(p->>'sex', '') not in ('male', 'female') then raise exception 'اكتب السن ووحدته والنوع'; end if;
    update lab_rad.orders set age_value = (p->>'age_value')::integer, age_unit = p->>'age_unit', sex = p->>'sex' where id = o.id;
    perform lab_rad.log(p_branch, me, 'age_fixed', o.id::text, jsonb_build_object('age', o.age_value, 'unit', o.age_unit, 'sex', o.sex), jsonb_build_object('age', p->>'age_value', 'unit', p->>'age_unit', 'sex', p->>'sex'));
  elsif p_action = 'enter' then
    v_ver := 1 + (select count(*) from lab_rad.results where order_id = o.id and state = 'approved');
    if v_ver > 1 and length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التصحيح'; end if;
    if nullif(p->>'device_id', '') is not null then
      if not exists (select 1 from lab_rad.devices where id = (p->>'device_id')::integer and branch_id = p_branch and area = 'lab' and active) then raise exception 'الجهاز غير موجود'; end if;
      m := lab_rad.device_gate((p->>'device_id')::integer); if m is not null then raise exception '%', m; end if;
    elsif exists (select 1 from lab_rad.devices where branch_id = p_branch and area = 'lab' and active) and not coalesce((p->>'by_hand')::boolean, false) then raise exception 'اختر الجهاز أو «يدوي»'; end if;
    if jsonb_typeof(p->'values') is distinct from 'array' then raise exception 'أدخل القيم'; end if;
    if not exists (select 1 from lab_rad.analytes where test_id = o.test_id and active) then raise exception 'لا توجد مؤشرات مسجلة لهذا الفحص. يضيفها مدير المعمل'; end if;
    update lab_rad.results set state = 'replaced' where order_id = o.id and state = 'entered';
    insert into lab_rad.results(branch_id, order_id, version, device_id, note, reason, entered_by) values (p_branch, o.id, v_ver, nullif(p->>'device_id', '')::integer, left(btrim(coalesce(p->>'note', '')), 1000), left(btrim(coalesce(p->>'reason', '')), 500), me) returning id into v_id;
    for a in select * from lab_rad.analytes where test_id = o.test_id and active order by sort, id loop
      select e into x from jsonb_array_elements(p->'values') e where e->>'analyte_id' = a.id::text limit 1;
      v := btrim(coalesce(x->>'value', ''));
      if coalesce((x->>'skip')::boolean, false) then insert into lab_rad.result_values(branch_id, result_id, analyte_id, unit, flag) values (p_branch, v_id, a.id, a.unit, 'skipped');
      elsif v = '' then raise exception 'أدخل قيمة «%» أو اختر «لم يُقَس»', a.name;
      elsif a.kind = 'text' then insert into lab_rad.result_values(branch_id, result_id, analyte_id, unit, words, flag) values (p_branch, v_id, a.id, a.unit, left(v, 500), 'text'); n := n + 1;
      else
        if v !~ '^[<>]?\s*-?\d{1,9}(\.\d{1,6})?$' then raise exception 'قيمة «%» تُكتب بالأرقام', a.name; end if;
        g := lab_rad.fit(a.id, o); m := substring(v from '^[<>]'); v := btrim(regexp_replace(v, '^[<>]', ''));
        insert into lab_rad.result_values(branch_id, result_id, analyte_id, sign, value, unit, range_id, low, high, crit_low, crit_high, flag)
          values (p_branch, v_id, a.id, coalesce(m, ''), v::numeric, a.unit, g.id, g.low, g.high, g.crit_low, g.crit_high, lab_rad.judge(coalesce(m, ''), v::numeric, g)); n := n + 1;
      end if;
    end loop;
    if n = 0 then raise exception 'أدخل قيمة واحدة على الأقل'; end if;
    update lab_rad.orders set status = 'entered' where id = o.id;
    perform lab_rad.log(p_branch, me, case when v_ver > 1 then 'correction_entered' else 'result_entered' end, o.id::text, null, jsonb_build_object('result', v_id, 'version', v_ver), p->>'reason');
  elsif p_action = 'notice' then
    select z.* into val from lab_rad.result_values z join lab_rad.results q on q.id = z.result_id where z.id = nullif(p->>'value_id', '')::bigint and z.branch_id = p_branch and z.flag = 'critical' and q.state = 'entered';
    if not found then raise exception 'القيمة غير موجودة أو ليست حرجة'; end if;
    if exists (select 1 from lab_rad.critical_notices where value_id = val.id) then raise exception 'التبليغ مسجل من قبل'; end if;
    if length(btrim(coalesce(p->>'told_name', ''))) < 2 then raise exception 'اكتب اسم من تم تبليغه'; end if;
    if coalesce(p->>'told_role', '') not in ('doctor', 'emergency', 'nursing') then raise exception 'اختر صفته'; end if;
    if coalesce(p->>'method', '') not in ('phone', 'in_person', 'other') then raise exception 'اختر طريقة التبليغ'; end if;
    if jsonb_typeof(p->'read_back') is distinct from 'boolean' then raise exception 'اختر إذا كان أعاد قراءة القيمة'; end if;
    if coalesce(p->>'told_at', '') !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d$' then raise exception 'اكتب وقت التبليغ'; end if;
    v_told := (p->>'told_at')::timestamp at time zone 'Africa/Cairo';
    if v_told > now() then raise exception 'وقت التبليغ لم يأتِ بعد'; end if;
    if v_told < (select received_at from lab_rad.samples s join lab_rad.results q on q.order_id = s.order_id where q.id = val.result_id and s.rejected_at is null) - interval '1 minute' then raise exception 'وقت التبليغ قبل استلام العينة'; end if;
    insert into lab_rad.critical_notices(value_id, branch_id, told_name, told_role, told_at, method, read_back, note, told_by) values (val.id, p_branch, btrim(p->>'told_name'), p->>'told_role', v_told, p->>'method', (p->>'read_back')::boolean, left(btrim(coalesce(p->>'note', '')), 500), me);
    perform lab_rad.log(p_branch, me, 'critical_told', val.id::text, null, jsonb_build_object('name', p->>'told_name'));
  elsif p_action in ('approve', 'return') then
    select * into r from lab_rad.results where id = nullif(p->>'result_id', '')::uuid and branch_id = p_branch for update;
    if not found or r.state <> 'entered' then raise exception 'النتيجة تغيّرت. راجع القائمة مرة أخرى'; end if;
    select * into o from lab_rad.orders where id = r.order_id for update;
    if p_action = 'return' then
      if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإرجاع'; end if;
      update lab_rad.results set state = 'returned', returned_by = me, returned_at = now(), return_reason = left(btrim(p->>'reason'), 500) where id = r.id;
      update lab_rad.orders set status = 'received' where id = o.id;
      perform lab_rad.log(p_branch, me, 'result_returned', o.id::text, null, jsonb_build_object('result', r.id), p->>'reason');
    else
      if r.entered_by = me then raise exception 'من أدخل النتيجة لا يعتمدها'; end if;
      if exists (select 1 from lab_rad.result_values z where z.result_id = r.id and z.flag = 'critical' and not exists (select 1 from lab_rad.critical_notices c where c.value_id = z.id)) then raise exception 'لا تُعتمد النتيجة قبل توثيق تبليغ القيمة الحرجة'; end if;
      select string_agg(q.name, '، ') into m from lab_rad.result_values z join lab_rad.analytes q on q.id = z.analyte_id where z.result_id = r.id and z.value is not null and (lab_rad.fit(q.id, o)).id is distinct from z.range_id;
      if m is not null then raise exception 'تغيّر المدى المرجعي بعد الإدخال: %. أرجع النتيجة للفني لحفظها من جديد', m; end if;
      update lab_rad.results set state = 'approved', approved_by = me, approved_at = now(), approve_note = left(btrim(coalesce(p->>'note', '')), 1000) where id = r.id;
      update lab_rad.orders set status = 'approved' where id = o.id;
      perform lab_rad.log(p_branch, me, 'result_approved', o.id::text, null, jsonb_build_object('result', r.id, 'version', r.version), p->>'note');
    end if;
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.results_view(p_branch);
end $$;

-- ───────────────────────── what the lab manager enters ─────────────────────────
create function public.lab_rad_ranges(p_branch uuid, p_action text default 'view', p jsonb default '{}') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; t lab_rad.tests; a lab_rad.analytes; r lab_rad.ranges; f numeric; e numeric; u1 text := nullif(p->>'from_unit', ''); u2 text := nullif(p->>'to_unit', ''); d1 integer; d2 integer;
begin
  me := lab_rad.access(p_branch, case p_action when 'view' then 'view' else 'approve' end); p := coalesce(p, '{}');
  select * into t from lab_rad.tests where id = nullif(p->>'test_id', '')::integer and branch_id = p_branch and kind = 'lab'; if not found then raise exception 'الفحص غير موجود'; end if;
  if p_action not in ('view', 'analyte') then select * into a from lab_rad.analytes where id = nullif(p->>'analyte_id', '')::integer and test_id = t.id for update; if not found then raise exception 'المؤشر غير موجود'; end if; end if;
  if p_action = 'view' then null;
  elsif p_action = 'analyte' then
    if btrim(coalesce(p->>'name', '')) = '' then raise exception 'اكتب اسم المؤشر'; end if;
    if coalesce(p->>'kind', '') not in ('number', 'text') then raise exception 'اختر نوع النتيجة'; end if;
    begin insert into lab_rad.analytes(branch_id, test_id, name, kind, unit, added_by) values (p_branch, t.id, btrim(p->>'name'), p->>'kind', btrim(coalesce(p->>'unit', '')), me) returning * into a;
    exception when unique_violation then raise exception 'المؤشر موجود بالفعل'; when check_violation then raise exception 'راجع اسم المؤشر ووحدته'; end;
    perform lab_rad.log(p_branch, me, 'analyte_added', a.id::text, null, to_jsonb(a));
  elsif p_action = 'analyte_stop' then
    if not a.active then raise exception 'المؤشر متوقف بالفعل'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب السبب'; end if;
    update lab_rad.ranges set ended_by = me, ended_at = now(), end_reason = left(btrim(p->>'reason'), 500) where analyte_id = a.id and ended_at is null;
    update lab_rad.analytes set active = false where id = a.id;
    perform lab_rad.log(p_branch, me, 'analyte_stopped', a.id::text, to_jsonb(a), null, p->>'reason');
  elsif p_action in ('range', 'range_end') then
    if nullif(p->>'range_id', '') is not null then
      select * into r from lab_rad.ranges where id = (p->>'range_id')::integer and analyte_id = a.id and ended_at is null; if not found then raise exception 'المدى غير سارٍ'; end if;
      if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب التغيير'; end if;
      update lab_rad.ranges set ended_by = me, ended_at = now(), end_reason = left(btrim(p->>'reason'), 500) where id = r.id;
    elsif p_action = 'range_end' then raise exception 'المدى غير سارٍ'; end if;
    if p_action = 'range' then
      f := lab_rad.num(p->>'from', 'اكتب السن بالأرقام'); e := lab_rad.num(p->>'to', 'اكتب السن بالأرقام');
      if (f is not null and coalesce(u1, '') not in ('day', 'month', 'year')) or (e is not null and coalesce(u2, '') not in ('day', 'month', 'year')) then raise exception 'اختر وحدة السن'; end if;
      d1 := coalesce(lab_rad.days(f, u1), 0); d2 := lab_rad.days(e, u2);
      begin
        insert into lab_rad.ranges(branch_id, analyte_id, sex, age_from, age_to, from_text, to_text, low, high, crit_low, crit_high, added_by)
          values (p_branch, a.id, coalesce(nullif(p->>'sex', ''), '-'), d1, d2, case when f is not null then trim_scale(f) || ' ' || u1 else '' end, case when e is not null then trim_scale(e) || ' ' || u2 else '' end,
            lab_rad.num(p->>'low', 'الحدود تُكتب بالأرقام'), lab_rad.num(p->>'high', 'الحدود تُكتب بالأرقام'), lab_rad.num(p->>'crit_low', 'الحدود تُكتب بالأرقام'), lab_rad.num(p->>'crit_high', 'الحدود تُكتب بالأرقام'), me) returning * into r;
      exception when check_violation then raise exception 'راجع النوع والسن وترتيب الحدود: الحرج الأدنى، ثم أقل الطبيعي، ثم أعلى الطبيعي، ثم الحرج الأعلى'; end;
    end if;
    perform lab_rad.log(p_branch, me, case p_action when 'range' then 'range_set' else 'range_ended' end, r.id::text, case when p_action = 'range_end' then to_jsonb(r) end, case when p_action = 'range' then to_jsonb(r) || jsonb_build_object('name', a.name) end, p->>'reason');
  else raise exception 'إجراء غير معروف'; end if;
  return lab_rad.base(p_branch) || jsonb_build_object('test', jsonb_build_object('id', t.id, 'name', t.name, 'code', t.code), 'analytes', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'kind', q.kind, 'unit', q.unit, 'active', q.active, 'added_by', lab_rad.who(q.added_by), 'added_at', q.added_at,
      'ranges', (select coalesce(jsonb_agg(lab_rad.range_json(z) order by (z.ended_at is not null), z.age_from, z.id desc), '[]') from lab_rad.ranges z where z.analyte_id = q.id)) order by q.active desc, q.sort, q.id), '[]') from lab_rad.analytes q where q.test_id = t.id));
end $$;

revoke all on all functions in schema lab_rad from public, anon, authenticated;
-- grant-decision: lab_rad.frozen
-- grant-decision: lab_rad.value_guard
-- grant-decision: lab_rad.range_guard
-- grant-decision: lab_rad.fit
-- grant-decision: lab_rad.device_gate
-- grant-decision: lab_rad.range_json
-- grant-decision: lab_rad.result_json
-- grant-decision: lab_rad.results_view
revoke all on function public.lab_rad_results(uuid), public.lab_rad_result_act(uuid, text, jsonb), public.lab_rad_ranges(uuid, text, jsonb) from public, anon;
grant execute on function public.lab_rad_results(uuid), public.lab_rad_result_act(uuid, text, jsonb), public.lab_rad_ranges(uuid, text, jsonb) to authenticated;
-- grant-decision: public.lab_rad_results
-- grant-decision: public.lab_rad_result_act
-- grant-decision: public.lab_rad_ranges

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
