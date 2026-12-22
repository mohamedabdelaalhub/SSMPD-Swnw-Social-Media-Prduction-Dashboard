-- READY FILE while parts A and B are NOT on the server: the same steps as tests/rx-adherence-live-rollback.sql with both migration bodies in the same rolled-back
-- transaction. Once part A is applied it refuses to run («تم تطبيق هذا الملف من قبل»): use tests/rx-adherence-live-rollback.sql after B is applied.
-- Live dry-run of 20261222320000_rx_adherence.sql (what the patient did with his prescription). ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Needs 20261222300000_rx_portal_doses and 20261222310000_rx_form_context on the server (before that: tests/rx-adherence-with-parts-live-rollback.sql). Only invented rows made here are written; no real patient or doctor is
-- read out. «Today's case» is answered for the invented patient only, inside this transaction.
-- Output: ONE table, FAILURES FIRST. tests/rx-adherence-live-sql.cjs fails if the two bodies differ from the files, and runs this file on PGlite.
begin;
savepoint rx_live_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
create temp table dry(step text, expected text, actual text, ok boolean); grant all on dry to public;
-- >>> BEGIN part A body (verbatim) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.patient_prescriptions') is null or to_regclass('public.patient_visit_medications') is null
     or to_regclass('public.patient_medication_dose_completions') is null or to_regclass('public.patient_portal_visibility') is null
     or to_regclass('public.patient_portal_audit_log') is null or to_regclass('clinic_reception.doctor_day_saved_defs') is null
     or to_regprocedure('public.set_patient_visit_medications(uuid,jsonb)') is null or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
  if exists (select 1 from clinic_reception.doctor_day_saved_defs where sig = 'rx-prior:public.set_patient_visit_medications(uuid,jsonb)') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
insert into clinic_reception.doctor_day_saved_defs(sig, def)
  values ('rx-prior:public.set_patient_visit_medications(uuid,jsonb)', pg_get_functiondef('public.set_patient_visit_medications(uuid,jsonb)'::regprocedure));

-- ===================================================================== 1. the prescription's lines
alter table public.patient_prescriptions add column if not exists lines jsonb not null default '[]'::jsonb;
alter table public.patient_prescriptions add column if not exists rx_free_text text;
comment on column public.patient_prescriptions.lines is
  'Medicine / exercise lines as the doctor wrote them. rx_text is built from them (trigger rx_lines_before). Never sent to the portal as is: stop_reason is for staff.';
comment on column public.patient_prescriptions.rx_free_text is 'Free text printed last. null = a prescription written before the lines existed (rx_text only).';

create table if not exists public.patient_rx_items (
  id uuid primary key default gen_random_uuid(),
  prescription_id uuid not null references public.patient_prescriptions(id) on delete cascade,
  line_id uuid not null,
  kind text not null check (kind in ('drug', 'exercise')),
  name text not null, dose text not null default '', how text not null default '', note text not null default '',
  freq text not null check (freq in ('d1', 'd2', 'd3', 'h12', 'h8', 'h6')),
  days integer not null check (days between 1 and 365),
  start_date date,
  first_times time[] not null default '{}',            -- as written (one for «every N hours»)
  times time[] not null default '{}',                  -- every clock time of a day; empty for an exercise
  per_day integer not null check (per_day between 1 and 4),
  course_start timestamp not null, course_end timestamp not null,   -- end is exclusive
  dose_from timestamp not null,                        -- an edited line starts from the next dose
  dose_until timestamp,                                -- exclusive; null = open
  ended_reason text check (ended_reason in ('replaced', 'stopped', 'untracked')),
  created_by uuid references public.admins(id), created_at timestamptz not null default now(),
  check ((dose_until is null) = (ended_reason is null))
);
create index if not exists patient_rx_items_rx_idx on public.patient_rx_items (prescription_id);
create unique index if not exists patient_rx_items_open_line on public.patient_rx_items (prescription_id, line_id) where dose_until is null;

create table if not exists public.patient_rx_dose_records (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.patient_rx_items(id) on delete cascade,
  dose_key text not null, scheduled_at timestamp not null,
  status text not null check (status in ('taken', 'missed')),
  recorded_by_account_id uuid references public.patient_accounts(id) on delete set null,
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  unique (item_id, dose_key)
);

alter table public.patient_rx_items enable row level security;
alter table public.patient_rx_dose_records enable row level security;
revoke all on public.patient_rx_items, public.patient_rx_dose_records from public, anon, authenticated;
grant select on public.patient_rx_items, public.patient_rx_dose_records to authenticated;
grant select, insert, update, delete on public.patient_rx_items, public.patient_rx_dose_records to service_role;
-- whoever can read the prescription (the sub-select runs under the reader's own RLS) reads its schedule and records
drop policy if exists "rx items read" on public.patient_rx_items;
create policy "rx items read" on public.patient_rx_items for select to authenticated
  using (exists (select 1 from public.patient_prescriptions p where p.id = prescription_id));
drop policy if exists "rx dose records read" on public.patient_rx_dose_records;
create policy "rx dose records read" on public.patient_rx_dose_records for select to authenticated
  using (exists (select 1 from public.patient_rx_items i where i.id = item_id));

-- ---------------------------------------------------------------- small helpers
create or replace function public.rx_now() returns timestamp language sql stable set search_path = pg_catalog as $$
  select now() at time zone 'Africa/Cairo'
$$;
create or replace function public.rx_day_word(n integer) returns text language sql immutable set search_path = pg_catalog as $$
  select case when n = 1 then 'لمدة يوم واحد' when n = 2 then 'لمدة يومين' when n <= 10 then 'لمدة ' || n || ' أيام' else 'لمدة ' || n || ' يومًا' end
$$;
create or replace function public.rx_freq_word(f text) returns text language sql immutable set search_path = pg_catalog as $$
  select case f when 'd1' then 'مرة يوميًا' when 'd2' then 'مرتان يوميًا' when 'd3' then '3 مرات يوميًا' when 'h12' then 'كل 12 ساعة'
                when 'h8' then 'كل 8 ساعات' when 'h6' then 'كل 6 ساعات' when 'prn' then 'عند اللزوم' end
$$;

-- one line checked and cleaned; raises a message the doctor can act on
create or replace function public.rx_line_clean(l jsonb) returns jsonb language plpgsql stable set search_path = pg_catalog, public as $$
declare k text := coalesce(l->>'kind', 'drug'); nm text := btrim(coalesce(l->>'name', '')); f text := nullif(l->>'freq', '');
  d integer; st date; t text[] := '{}'; need integer; x text; v_id uuid; what text;
begin
  if jsonb_typeof(l) <> 'object' or k not in ('drug', 'exercise') then raise exception 'سطر غير صالح في الروشتة'; end if;
  what := case k when 'drug' then 'الدواء' else 'التمرين' end;
  if nm = '' then raise exception 'اكتب اسم %', what; end if;
  if length(nm) > 200 then raise exception 'اسم % أطول من المسموح', what; end if;
  begin v_id := (l->>'id')::uuid; exception when others then v_id := null; end;
  if v_id is null then raise exception 'سطر غير صالح في الروشتة'; end if;
  if f is not null and f not in ('d1', 'd2', 'd3', 'h12', 'h8', 'h6', 'prn') or (k = 'exercise' and f not in ('d1', 'd2', 'd3')) then
    raise exception 'عدد المرات غير صالح: %', nm; end if;
  if nullif(btrim(coalesce(l->>'days', '')), '') is not null then
    if btrim(l->>'days') !~ '^[0-9]{1,3}$' or btrim(l->>'days')::int not between 1 and 365 then raise exception 'عدد الأيام من 1 إلى 365: %', nm; end if;
    d := btrim(l->>'days')::int;
  end if;
  if k = 'drug' and f is not null and f <> 'prn' then
    begin st := nullif(l->>'start', '')::date; exception when others then raise exception 'يوم البداية غير صالح: %', nm; end;
    if st > public.rx_now()::date + 365 then raise exception 'يوم البداية غير صالح: %', nm; end if;
    need := case f when 'd2' then 2 when 'd3' then 3 else 1 end;
    for i in 0 .. need - 1 loop
      x := coalesce(case when jsonb_typeof(l->'times') = 'array' then l->'times'->>i end, '');
      if x <> '' and x !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then raise exception 'موعد غير صالح: %', nm; end if;
      if x <> '' and x = any(t) then raise exception 'مواعيد الجرعات مكررة: %', nm; end if;
      t := t || x;
    end loop;
  end if;
  return jsonb_strip_nulls(jsonb_build_object('id', v_id, 'kind', k, 'name', nm, 'name_ar', nullif(left(btrim(coalesce(l->>'name_ar', '')), 200), ''),
    'form', nullif(left(btrim(coalesce(l->>'form', '')), 60), ''), 'manual', case when k = 'drug' then coalesce(l->>'manual', 'true') = 'true' end,
    'dose', nullif(left(btrim(coalesce(l->>'dose', '')), 200), ''), 'how', nullif(left(btrim(coalesce(l->>'how', '')), 200), ''),
    'note', nullif(left(btrim(coalesce(l->>'note', '')), 300), ''), 'freq', f, 'days', d, 'start', st, 'times', to_jsonb(t)));
end $$;
-- complete enough to be followed in the portal
create or replace function public.rx_line_tracked(l jsonb) returns boolean language sql immutable set search_path = pg_catalog as $$
  select coalesce(l->>'freq', 'prn') <> 'prn' and l ? 'days' and not coalesce((l->>'stopped')::boolean, false)
     and (l->>'kind' = 'exercise' or (l ? 'start' and jsonb_array_length(l->'times') > 0 and not l->'times' ? ''))
$$;
create or replace function public.rx_line_text(l jsonb) returns text language sql immutable set search_path = pg_catalog, public as $$
  select concat_ws('، ', nullif(l->>'dose', ''), nullif(l->>'how', ''), public.rx_freq_word(l->>'freq'),
                   case when l ? 'days' then public.rx_day_word((l->>'days')::int) end, nullif(l->>'note', ''))
$$;

create or replace function public.rx_lines_before() returns trigger language plpgsql set search_path = pg_catalog, public as $$
declare out_l jsonb := '[]'::jsonb; e jsonb; c jsonb; o jsonb; ids text[] := '{}'; drugs text := ''; exs text := ''; n integer := 0; line text;
begin
  if tg_op = 'UPDATE' and new.lines is not distinct from old.lines and new.rx_free_text is not distinct from old.rx_free_text then
    if new.rx_text is distinct from old.rx_text and old.lines <> '[]'::jsonb then   -- a screen opened before this change: it knows only rx_text
      raise exception 'حدّث الصفحة ثم عدّل الروشتة'; end if;
    return new;
  end if;
  if new.lines is null or jsonb_typeof(new.lines) <> 'array' or jsonb_array_length(new.lines) > 40 then raise exception 'أسطر الروشتة غير صالحة'; end if;
  if new.lines = '[]'::jsonb and new.rx_free_text is null then return new; end if;   -- the old form
  new.rx_free_text := left(btrim(coalesce(new.rx_free_text, '')), 5000);
  for e in select x from jsonb_array_elements(new.lines) with ordinality as t(x, i) order by i loop
    c := public.rx_line_clean(e);
    if c->>'id' = any(ids) then raise exception 'سطر مكرر في الروشتة'; end if;
    ids := ids || (c->>'id');
    o := null;
    if tg_op = 'UPDATE' then select x into o from jsonb_array_elements(old.lines) x where x->>'id' = c->>'id' limit 1; end if;
    if coalesce((o->>'stopped')::boolean, false) then c := o;                         -- once stopped it stays as it was
    elsif coalesce((e->>'stopped')::boolean, false) and o is not null then
      c := o || jsonb_strip_nulls(jsonb_build_object('stopped', true, 'stopped_at', public.rx_now(), 'stop_reason', nullif(left(btrim(coalesce(e->>'stop_reason', '')), 300), '')));
    end if;
    out_l := out_l || jsonb_build_array(c);
    if not coalesce((c->>'stopped')::boolean, false) then
      line := public.rx_line_text(c);
      if c->>'kind' = 'drug' then
        n := n + 1;
        drugs := drugs || case when drugs = '' then '' else E'\n' end || n || ') ' || (c->>'name') || case when c ? 'form' then '، ' || (c->>'form') else '' end
              || case when line = '' then '' else E'\n' || line end;
      else exs := exs || E'\n' || (c->>'name') || case when line = '' then '' else '، ' || line end; end if;
    end if;
  end loop;
  new.lines := out_l;
  new.rx_text := concat_ws(E'\n\n', nullif(drugs, ''), case when exs <> '' then 'التمارين' || exs end, nullif(new.rx_free_text, ''));
  if new.rx_text = '' and out_l = '[]'::jsonb then raise exception 'أضف دواءً أو تمرينًا، أو اكتب نص الروشتة'; end if;
  return new;
end $$;
drop trigger if exists rx_lines_before on public.patient_prescriptions;
create trigger rx_lines_before before insert or update on public.patient_prescriptions for each row execute function public.rx_lines_before();

create or replace function public.rx_lines_after() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_now timestamp := public.rx_now(); cut timestamp := date_trunc('minute', public.rx_now()) + interval '1 minute';
  today date := public.rx_now()::date; me uuid := public.my_admin_id();
  l jsonb; cur public.patient_rx_items; ft time[]; tt time[]; per integer; st date; d integer; cs timestamp; df timestamp; seen uuid[] := '{}'; lid uuid;
begin
  if tg_op = 'INSERT' and auth.uid() is not null then
    -- owner decision 1 (2026-12-22): the patient sees the prescription as soon as it is saved
    insert into public.patient_portal_visibility(patient_id, entity_type, entity_id, portal_status, updated_by)
      values (new.patient_id, 'prescription', new.id, 'approved', me) on conflict (entity_type, entity_id) do nothing;
    insert into public.patient_portal_audit_log(patient_id, actor_admin_id, action, entity_type, entity_id, metadata)
      values (new.patient_id, me, 'portal_visibility_approved', 'prescription', new.id, '{"by":"save"}');
  end if;
  if tg_op = 'UPDATE' and new.lines is not distinct from old.lines then return null; end if;
  for l in select x from jsonb_array_elements(new.lines) x loop
    lid := (l->>'id')::uuid;
    if not public.rx_line_tracked(l) then continue; end if;
    seen := seen || lid; d := (l->>'days')::int; cur := null;
    select * into cur from public.patient_rx_items where prescription_id = new.id and line_id = lid and dose_until is null for update;
    if l->>'kind' = 'exercise' then
      ft := '{}'; tt := '{}'; st := null; per := right(l->>'freq', 1)::int;
    else
      select array_agg(x::time order by i) into ft from jsonb_array_elements_text(l->'times') with ordinality as t(x, i);
      st := (l->>'start')::date;
      if left(l->>'freq', 1) = 'h' then   -- every 6 / 8 / 12 hours = the same clock times every day
        per := 24 / substr(l->>'freq', 2)::int;
        select array_agg(x order by x) into tt from (select ft[1] + make_interval(hours => k * substr(l->>'freq', 2)::int) x from generate_series(0, per - 1) k) z;
      else per := array_length(ft, 1); select array_agg(x order by x) into tt from unnest(ft) x; end if;
    end if;
    if cur.id is not null and (cur.kind, cur.name, cur.dose, cur.how, cur.note, cur.freq, cur.days, cur.first_times) =
         (l->>'kind', l->>'name', coalesce(l->>'dose', ''), coalesce(l->>'how', ''), coalesce(l->>'note', ''), l->>'freq', d, ft)
       and cur.start_date is not distinct from st then continue; end if;                 -- unchanged: untouched
    if l->>'kind' = 'exercise' then df := today + 1; else df := cut; end if;              -- exercises have no clock time: from tomorrow
    if cur.id is not null and cur.course_start < df and cur.start_date is not distinct from st then
      cs := cur.course_start;                                                             -- same course: only what is left of it changes
    elsif l->>'kind' = 'exercise' then cs := df;
    else
      select min(z.dd + x) into cs from generate_series(greatest(st, cut::date), greatest(st, cut::date) + 1, interval '1 day') g(g0),
        lateral (select g.g0::date dd) z, unnest(tt) x where z.dd + x >= cut;
    end if;
    if cur.id is not null then update public.patient_rx_items set dose_until = greatest(df, dose_from), ended_reason = 'replaced' where id = cur.id; end if;
    insert into public.patient_rx_items(prescription_id, line_id, kind, name, dose, how, note, freq, days, start_date, first_times, times, per_day,
        course_start, course_end, dose_from, created_by)
      values (new.id, lid, l->>'kind', l->>'name', coalesce(l->>'dose', ''), coalesce(l->>'how', ''), coalesce(l->>'note', ''), l->>'freq', d, st, ft, tt, per,
        cs, cs + make_interval(days => d), greatest(df, cs), me);
  end loop;
  -- a line that is gone, stopped, or no longer complete: no more doses, everything recorded stays
  update public.patient_rx_items i set
      dose_until = greatest(i.dose_from, case when i.kind = 'exercise' then today::timestamp else cut end),
      ended_reason = case when exists (select 1 from jsonb_array_elements(new.lines) x where x->>'id' = i.line_id::text and not coalesce((x->>'stopped')::boolean, false))
                          then 'untracked' else 'stopped' end
   where i.prescription_id = new.id and i.dose_until is null and not i.line_id = any(seen);
  return null;
end $$;
drop trigger if exists rx_lines_after on public.patient_prescriptions;
create trigger rx_lines_after after insert or update on public.patient_prescriptions for each row execute function public.rx_lines_after();

-- a delete never takes the patient's records with it (deleting the patient himself still works)
create or replace function public.rx_keep_records() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_table_name = 'patient_prescriptions' then
    if exists (select 1 from public.patients where id = old.patient_id)
       and exists (select 1 from public.patient_rx_dose_records r join public.patient_rx_items i on i.id = r.item_id where i.prescription_id = old.id) then
      raise exception 'سجّل المريض جرعات على هذه الروشتة، فلا يمكن حذفها. يمكنك إيقاف الدواء من «تعديل».' using errcode = '23503'; end if;
  elsif exists (select 1 from public.patient_visits where id = old.visit_id)
     and exists (select 1 from public.patient_medication_dose_completions where medication_id = old.id) then
    raise exception 'سجّل المريض جرعات لهذا الدواء، فلا يمكن حذفه.' using errcode = '23503';
  end if;
  return old;
end $$;
drop trigger if exists rx_keep_records on public.patient_prescriptions;
create trigger rx_keep_records before delete on public.patient_prescriptions for each row execute function public.rx_keep_records();
drop trigger if exists rx_keep_records on public.patient_visit_medications;
create trigger rx_keep_records before delete on public.patient_visit_medications for each row execute function public.rx_keep_records();

-- ===================================================================== 2. today's visit medicines keep their dose records
alter table public.patient_visit_medications add column if not exists dose_from timestamp;    -- null = from the start
alter table public.patient_visit_medications add column if not exists dose_until timestamp;   -- exclusive; null = the whole course

create or replace function public.visit_medication_has_records(p_id uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.patient_medication_dose_completions where medication_id = p_id)
$$;

create or replace function public.set_patient_visit_medications(p_visit_id uuid, p_medications jsonb)
returns setof public.patient_visit_medications language plpgsql security invoker set search_path = public as $$
declare v_patient_id uuid; x record; m public.patient_visit_medications; keep uuid[] := '{}'; fresh jsonb := '[]'::jsonb; retired boolean := false;
  cut timestamp := date_trunc('minute', public.rx_now()) + interval '1 minute';
begin
 if jsonb_typeof(coalesce(p_medications,'[]'::jsonb)) <> 'array' then raise exception 'INVALID_MEDICATIONS'; end if;
 select patient_id into v_patient_id from public.patient_visits where id=p_visit_id;
 if v_patient_id is null then raise exception 'VISIT_NOT_FOUND'; end if;
 if not (public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(v_patient_id)) then raise exception 'NOT_ALLOWED'; end if;
 -- the same medicine and schedule keeps its row (and the patient's records); only its texts may change
 for x in select e.j, r.* from jsonb_array_elements(coalesce(p_medications,'[]'::jsonb)) with ordinality as e(j,i),
     lateral jsonb_to_record(e.j) as r(medicine_name text,strength text,dosage text,frequency_hours integer,duration_days integer,start_date date,start_time time,instructions text,status text) order by e.i loop
  select * into m from public.patient_visit_medications v where v.visit_id=p_visit_id and not v.id=any(keep) and v.medicine_name=trim(x.medicine_name)
    and v.frequency_hours=x.frequency_hours and v.duration_days=x.duration_days and v.start_date=coalesce(x.start_date,current_date) and v.start_time=coalesce(x.start_time,time '08:00')
    order by (v.dose_until is null) desc, v.created_at, v.id limit 1;
  if not found then fresh := fresh || jsonb_build_array(x.j); continue; end if;
  keep := keep || m.id;
  if m.dose_until is null then
   update public.patient_visit_medications set strength=nullif(trim(x.strength),''),dosage=nullif(trim(x.dosage),''),instructions=nullif(trim(x.instructions),''),
     status=coalesce(nullif(x.status,''),'active'),updated_at=now() where id=m.id;
  end if;
 end loop;
 for m in select * from public.patient_visit_medications where visit_id=p_visit_id and dose_until is null and not id=any(keep) loop
  if public.visit_medication_has_records(m.id) then
   update public.patient_visit_medications set status='stopped',dose_until=cut,updated_at=now() where id=m.id; retired := true;
  else delete from public.patient_visit_medications where id=m.id; end if;
 end loop;
 insert into public.patient_visit_medications(visit_id,medicine_name,strength,dosage,frequency_hours,duration_days,start_date,start_time,instructions,status,dose_from)
 select p_visit_id,nullif(trim(r.medicine_name),''),nullif(trim(r.strength),''),nullif(trim(r.dosage),''),r.frequency_hours,r.duration_days,coalesce(r.start_date,current_date),coalesce(r.start_time,time '08:00'),nullif(trim(r.instructions),''),coalesce(nullif(r.status,''),'active'),case when retired then cut end
 from jsonb_to_recordset(fresh) as r(medicine_name text,strength text,dosage text,frequency_hours integer,duration_days integer,start_date date,start_time time,instructions text,status text);
 return query select * from public.patient_visit_medications where visit_id=p_visit_id order by created_at,id;
end $$;

-- ===================================================================== 3. schedules
-- every dose of an item: from its schedule, plus anything already recorded (a record never disappears)
create or replace function public.rx_item_doses(p_item uuid)
returns table(dose_key text, at timestamp, occ integer, status text, recorded_at timestamptz)
language sql stable security invoker set search_path = pg_catalog, public as $$
  with i as (select * from public.patient_rx_items where id = p_item),
  s as (
    select to_char(g.d::date + x, 'YYYY-MM-DD"T"HH24:MI') k, g.d::date + x a, null::integer o
      from i, generate_series(i.dose_from::date, i.course_end::date, interval '1 day') g(d), unnest(i.times) x
     where i.kind = 'drug' and g.d::date + x >= i.dose_from and g.d::date + x < least(i.course_end, coalesce(i.dose_until, 'infinity'))
    union all
    select to_char(g.d, 'YYYY-MM-DD') || '#' || n, g.d, n
      from i, generate_series(i.dose_from::date::timestamp, i.course_end, interval '1 day') g(d), generate_series(1, i.per_day) n
     where i.kind = 'exercise' and g.d >= i.dose_from and g.d < least(i.course_end, coalesce(i.dose_until, 'infinity')))
  select coalesce(s.k, r.dose_key), coalesce(s.a, r.scheduled_at), coalesce(s.o, nullif(split_part(r.dose_key, '#', 2), '')::int), r.status, r.updated_at
    from s full join (select * from public.patient_rx_dose_records where item_id = p_item) r on r.dose_key = s.k
$$;
create or replace function public.visit_medication_doses(p_id uuid)
returns table(dose_key text, at timestamp, status text, recorded_at timestamptz)
language sql stable security invoker set search_path = pg_catalog, public as $$
  with m as (select * from public.patient_visit_medications where id = p_id),
  s as (select a from m, generate_series(m.start_date + m.start_time, m.start_date + m.start_time + make_interval(days => m.duration_days), make_interval(hours => m.frequency_hours)) a
         where a < m.start_date + m.start_time + make_interval(days => m.duration_days)
           and a >= coalesce(m.dose_from, '-infinity') and a < coalesce(m.dose_until, 'infinity') and (m.status = 'active' or m.dose_until is not null))
  select coalesce(to_char(s.a, 'YYYY-MM-DD"T"HH24:MI'), r.scheduled_key), coalesce(s.a, r.scheduled_date + r.scheduled_time), r.status, r.updated_at
    from s full join (select * from public.patient_medication_dose_completions where medication_id = p_id) r on r.scheduled_key = to_char(s.a, 'YYYY-MM-DD"T"HH24:MI')
$$;

-- ===================================================================== 4. the patient portal (service_role only)
-- the files this account may open now: active + activated account, approved access, not revoked, not expired
create or replace function public.patient_portal_rx_patients(p_account uuid) returns setof uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select distinct x.patient_id from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
   where a.id = p_account and a.status = 'active' and a.activation_completed_at is not null
     and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())
$$;

create or replace function public.patient_portal_rx_plan(p_account uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v_now timestamp := public.rx_now(); today date := public.rx_now()::date; out_v jsonb;
begin
  with src as (   -- one row per medicine / exercise; grp = its prescription or visit
    select i.id, 'rx'::text src, p.id grp, p.patient_id, i.kind, i.name, i.per_day,
           case i.kind when 'drug' then i.dose else i.how end info, i.note, p.doctor_name doctor, least(i.course_end, coalesce(i.dose_until, 'infinity')) ends,
           case when i.ended_reason = 'stopped' and i.course_end > v_now then i.dose_until::date end stopped_on
      from public.patient_rx_items i join public.patient_prescriptions p on p.id = i.prescription_id
     where p.patient_id in (select public.patient_portal_rx_patients(p_account))
       and not exists (select 1 from public.patient_portal_visibility v where v.entity_type = 'prescription' and v.entity_id = p.id and v.portal_status in ('hidden', 'internal'))
    union all
    select m.id, 'visit', t.id, t.patient_id, 'drug', concat_ws(' ', m.medicine_name, m.strength), null,
           concat_ws('، ', nullif(btrim(m.dosage), ''), 'كل ' || m.frequency_hours || ' ساعة', public.rx_day_word(m.duration_days)), coalesce(m.instructions, ''), t.doctor_name,
           least(m.start_date + m.start_time + make_interval(days => m.duration_days), coalesce(m.dose_until, 'infinity')), null
      from public.patient_visit_medications m join public.patient_visits t on t.id = m.visit_id
     where t.patient_id in (select public.patient_portal_rx_patients(p_account)) and (m.status = 'active' or m.dose_until is not null)
       and not exists (select 1 from public.patient_portal_visibility v where v.entity_type = 'visit' and v.entity_id = t.id and v.portal_status in ('hidden', 'internal'))),
  -- what is running now (or ended since yesterday); when nothing is, the last course only
  g as (select patient_id, src, grp, max(ends) ends from src group by 1, 2, 3),
  scope as (select g.* from g where g.ends > today - 1
            or (g.ends = (select max(z.ends) from g z where z.patient_id = g.patient_id))),
  s as (select src.* from src join scope using (patient_id, src, grp)),
  d as (select s.*, x.dose_key, x.at, x.occ, x.status, x.recorded_at from s, lateral (
          select dose_key, at, occ, status, recorded_at from public.rx_item_doses(s.id) where s.src = 'rx'
          union all select dose_key, at, null, status, recorded_at from public.visit_medication_doses(s.id) where s.src = 'visit') x)
  select jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'), 'today', today, 'patients', coalesce(jsonb_agg(jsonb_build_object(
      'id', pt.id, 'name', pt.full_name,
      'totals', (select jsonb_build_object('total', count(*), 'due', count(*) filter (where d.at <= v_now), 'taken', count(*) filter (where d.status = 'taken'),
                   'missed', count(*) filter (where d.status = 'missed'), 'unrecorded', count(*) filter (where d.at <= v_now and d.status is null))
                   from d where d.patient_id = pt.id and d.kind = 'drug'),
      'first_day', (select min(d.at)::date from d where d.patient_id = pt.id),
      'last_dose', (select to_char(max(d.at), 'YYYY-MM-DD"T"HH24:MI') from d where d.patient_id = pt.id and d.kind = 'drug'),
      'finished', not exists (select 1 from d where d.patient_id = pt.id and (d.at > v_now or (d.kind = 'exercise' and d.at >= today))),
      'stopped', coalesce((select jsonb_agg(jsonb_build_object('kind', s.kind, 'name', s.name, 'on', s.stopped_on) order by s.stopped_on desc, s.name) from s where s.patient_id = pt.id and s.stopped_on is not null), '[]'::jsonb),
      'doses', coalesce((select jsonb_agg(jsonb_build_object('src', d.src, 'item', d.id, 'key', d.dose_key, 'kind', d.kind, 'date', d.at::date,
                   'time', case when d.kind = 'drug' then to_char(d.at, 'HH24:MI') end, 'occ', d.occ, 'of', case when d.kind = 'exercise' then d.per_day end,
                   'name', d.name, 'info', d.info, 'note', d.note, 'doctor', d.doctor, 'status', d.status,
                   'due', d.at <= v_now, 'open', d.at <= v_now and today <= d.at::date + 1) order by d.at, d.name, d.occ)
                   from d where d.patient_id = pt.id and d.at >= today - 30 and d.at < today + 3), '[]'::jsonb)
    ) order by pt.full_name, pt.id), '[]'::jsonb))
    into out_v from public.patients pt where pt.id in (select public.patient_portal_rx_patients(p_account));
  return out_v;
end $$;

-- p_status: taken | missed | clear (the patient takes back what he pressed). An exercise is only taken / clear.
create or replace function public.patient_portal_rx_record(p_account uuid, p_source text, p_item uuid, p_key text, p_status text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v_patient uuid; v_kind text; v_at timestamp; v_grp uuid; v_now timestamp := public.rx_now(); v_type text;
begin
  if p_source not in ('rx', 'visit') or p_status not in ('taken', 'missed', 'clear') or p_item is null or p_key is null then raise exception 'INVALID_DOSE'; end if;
  if p_source = 'rx' then
    select p.patient_id, i.kind, p.id into v_patient, v_kind, v_grp from public.patient_rx_items i join public.patient_prescriptions p on p.id = i.prescription_id
     where i.id = p_item for share of i;                       -- an edit of the schedule at the same moment waits
    v_type := 'prescription';
  else
    select t.patient_id, 'drug', t.id into v_patient, v_kind, v_grp from public.patient_visit_medications m join public.patient_visits t on t.id = m.visit_id
     where m.id = p_item and (m.status = 'active' or m.dose_until is not null) for share of m;
    v_type := 'visit';
  end if;
  -- the same answer for «not yours», «hidden» and «does not exist»
  if v_patient is null or not exists (select 1 from public.patient_portal_rx_patients(p_account) x where x = v_patient)
     or exists (select 1 from public.patient_portal_visibility v where v.entity_type = v_type and v.entity_id = v_grp and v.portal_status in ('hidden', 'internal')) then
    raise exception 'NO_APPROVED_MEDICAL_ACCESS' using errcode = '42501'; end if;
  if v_kind = 'exercise' and p_status = 'missed' then raise exception 'INVALID_DOSE'; end if;
  if p_source = 'rx' then select x.at into v_at from public.rx_item_doses(p_item) x where x.dose_key = p_key;
  else select x.at into v_at from public.visit_medication_doses(p_item) x where x.dose_key = p_key; end if;
  if v_at is null then raise exception 'DOSE_NOT_AVAILABLE'; end if;
  if v_at > v_now then raise exception 'DOSE_NOT_DUE'; end if;
  if v_now::date > v_at::date + 1 then raise exception 'DOSE_CLOSED'; end if;   -- owner decision 2: until the end of the next day
  if p_source = 'rx' then
    if p_status = 'clear' then delete from public.patient_rx_dose_records where item_id = p_item and dose_key = p_key;
    else insert into public.patient_rx_dose_records(item_id, dose_key, scheduled_at, status, recorded_by_account_id) values (p_item, p_key, v_at, p_status, p_account)
      on conflict (item_id, dose_key) do update set status = excluded.status, recorded_by_account_id = excluded.recorded_by_account_id, updated_at = now(); end if;
  elsif p_status = 'clear' then delete from public.patient_medication_dose_completions where medication_id = p_item and scheduled_key = p_key;
  else
    insert into public.patient_medication_dose_completions(medication_id, scheduled_key, scheduled_date, scheduled_time, status, taken_at, recorded_by_account_id)
      values (p_item, p_key, v_at::date, v_at::time, p_status, case when p_status = 'taken' then now() end, p_account)
      on conflict (medication_id, scheduled_key) do update set status = excluded.status, taken_at = excluded.taken_at,
        recorded_by_account_id = excluded.recorded_by_account_id, updated_at = now();
  end if;
  insert into public.patient_portal_audit_log(account_id, patient_id, action, entity_type, entity_id, metadata)
    values (p_account, v_patient, 'medicine_dose_recorded', case p_source when 'rx' then 'patient_rx_items' else 'patient_visit_medications' end, p_item,
            jsonb_build_object('key', p_key, 'status', p_status));
  return jsonb_build_object('ok', true, 'key', p_key, 'status', nullif(p_status, 'clear'));
end $$;

-- ===================================================================== 5. grants
revoke all on function public.rx_now() from public, anon, authenticated;
revoke all on function public.rx_day_word(integer) from public, anon, authenticated;
revoke all on function public.rx_freq_word(text) from public, anon, authenticated;
revoke all on function public.rx_line_clean(jsonb) from public, anon, authenticated;
revoke all on function public.rx_line_tracked(jsonb) from public, anon, authenticated;
revoke all on function public.rx_line_text(jsonb) from public, anon, authenticated;
revoke all on function public.rx_lines_before() from public, anon, authenticated;
revoke all on function public.rx_lines_after() from public, anon, authenticated;
revoke all on function public.rx_keep_records() from public, anon, authenticated;
revoke all on function public.visit_medication_has_records(uuid) from public, anon, authenticated;
revoke all on function public.rx_item_doses(uuid) from public, anon, authenticated;
revoke all on function public.visit_medication_doses(uuid) from public, anon, authenticated;
revoke all on function public.patient_portal_rx_patients(uuid) from public, anon, authenticated;
revoke all on function public.patient_portal_rx_plan(uuid) from public, anon, authenticated;
revoke all on function public.patient_portal_rx_record(uuid,text,uuid,text,text) from public, anon, authenticated;
-- the BEFORE trigger and set_patient_visit_medications run as the staff member himself; the readers run under his RLS
-- grant-decision: public.visit_medication_has_records — yes / no for one visit medicine, needed by set_patient_visit_medications (security invoker)
grant execute on function public.rx_now(), public.rx_day_word(integer), public.rx_freq_word(text), public.rx_line_clean(jsonb), public.rx_line_tracked(jsonb), public.rx_line_text(jsonb),
  public.visit_medication_has_records(uuid), public.rx_item_doses(uuid), public.visit_medication_doses(uuid) to authenticated, service_role;
grant execute on function public.patient_portal_rx_patients(uuid), public.patient_portal_rx_plan(uuid), public.patient_portal_rx_record(uuid, text, uuid, text, text) to service_role;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- >>> END part A body <<<
-- >>> BEGIN part B body (verbatim) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('public.patient_rx_items') is null or to_regprocedure('public.rx_item_doses(uuid)') is null then raise exception 'طبّق 20261222300000_rx_portal_doses أولًا'; end if;
  if to_regprocedure('public.doctor_day_case_patient(uuid)') is null or to_regprocedure('public.report_my_doctor_keys()') is null
     or to_regprocedure('public.patient_in_scope(uuid)') is null or to_regprocedure('public.instinct_not_ai()') is null
     or to_regclass('clinic_reception.visit_triage') is null then raise exception 'مكونات ناقصة — راجع الترتيب'; end if;
end $$;

create or replace function public.rx_form_context(p_patient uuid, p_rx uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_now timestamp := public.rx_now(); is_full boolean; is_case boolean; is_author boolean; d jsonb; src text; docs jsonb; r public.patient_prescriptions; rx jsonb;
  lo timestamptz := public.staff_bd_lo(clinic_reception.business_day(now())); hi timestamptz := public.staff_bd_lo(clinic_reception.business_day(now()) + 1);
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  is_full := public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(p_patient);
  is_case := public.doctor_day_case_patient(p_patient);
  is_author := exists (select 1 from public.patient_prescriptions x where x.id = p_rx and x.patient_id = p_patient and x.created_by = me)
    and (is_case or public.has_archive_review_access() or public.can_access_leads());   -- wrote it and can still read it
  if not coalesce(is_full or is_case or is_author, false) or not public.instinct_not_ai()
     or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'لا يمكنك كتابة روشتة لهذا المريض' using errcode = '42501'; end if;

  -- one doctor, or nobody
  select jsonb_agg(x), 'case' into d, src from (select distinct on (pr.doctor_key) pr.name, pr.department specialty from clinic_reception.appointments a
      join clinic_reception.patients rp on rp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id
     where rp.patient_id = p_patient and clinic_reception.doctor_day_own(a.id) order by pr.doctor_key, a.starts_at) x;
  if d is null then
    select jsonb_agg(x), 'account' into d, src from (select distinct on (btrim(p.doctor_key)) p.name, p.department specialty from clinic_reception.providers p
        join clinic_reception.workspaces w on w.id = p.workspace_id
       where w.mode = 'live' and p.active and btrim(p.doctor_key) in (select btrim(k) from public.report_my_doctor_keys() k) order by btrim(p.doctor_key), p.name) x;
  end if;
  if d is null then
    select jsonb_agg(x), 'visit' into d, src from (select distinct pr.name, pr.department specialty from clinic_reception.appointments a
        join clinic_reception.patients rp on rp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id join clinic_reception.workspaces w on w.id = a.workspace_id
       where rp.patient_id = p_patient and w.mode = 'live' and a.starts_at >= lo and a.starts_at < hi
         and a.status not in ('cancelled', 'no_show') and coalesce(a.source, '') <> 'sandbox') x;
  end if;
  if jsonb_array_length(coalesce(d, '[]'::jsonb)) = 1 then d := d->0 || jsonb_build_object('source', src); else d := null; end if;
  select coalesce(jsonb_agg(jsonb_build_object('name', x.name, 'specialty', x.department) order by x.name), '[]'::jsonb) into docs
    from (select distinct on (btrim(p.doctor_key)) p.name, p.department from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
           where w.mode = 'live' and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null order by btrim(p.doctor_key), p.name) x;

  if p_rx is not null then
    select * into r from public.patient_prescriptions where id = p_rx and patient_id = p_patient;
    if r.id is null then raise exception 'الروشتة غير موجودة' using errcode = 'P0002'; end if;
    rx := jsonb_build_object('can_edit', coalesce(is_full or is_author, false),
      'portal_status', (select v.portal_status from public.patient_portal_visibility v where v.entity_type = 'prescription' and v.entity_id = r.id),
      'items', (select coalesce(jsonb_agg(jsonb_build_object('line_id', i.line_id, 'kind', i.kind, 'per_day', i.per_day, 'left', z.n, 'next', to_char(z.a, 'YYYY-MM-DD"T"HH24:MI'))), '[]'::jsonb)
                  from public.patient_rx_items i cross join lateral (select count(*) n, min(q.at) a from public.rx_item_doses(i.id) q where q.at > v_now) z
                 where i.prescription_id = r.id and i.dose_until is null));
  end if;

  return jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'), 'doctor', d, 'doctors', docs, 'rx', rx,
    'allergies', (select coalesce(jsonb_agg(jsonb_build_object('text', z.t, 'from', z.f)), '[]'::jsonb) from (
        select coalesce(nullif(btrim(x->>'medication'), ''), 'مسجَّلة بلا تفاصيل') t, 'file' f from public.patient_medical_profile mp,
               jsonb_array_elements(case when jsonb_typeof(mp.chronic_conditions) = 'array' then mp.chronic_conditions else '[]'::jsonb end) x
         where mp.patient_id = p_patient and x->>'name' = 'drug_allergies' and lower(coalesce(x->>'has', '')) in ('true', 'yes', '1', 'نعم')
        union all
        (select btrim(t.allergies), 'triage' from clinic_reception.visit_triage t join clinic_reception.patients rp on rp.id = t.patient_id
           join clinic_reception.workspaces w on w.id = t.workspace_id
          where rp.patient_id = p_patient and w.mode = 'live' and nullif(btrim(t.allergies), '') is not null order by t.updated_at desc limit 1)) z),
    'portal_active', exists (select 1 from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
        where x.patient_id = p_patient and a.status = 'active' and a.activation_completed_at is not null
          and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())),
    'nutrition', (select jsonb_build_object('date', n.visit_date, 'name', n.template_name_snapshot, 'meals', n.meals) from public.patient_nutrition_visits n
        where n.patient_id = p_patient and jsonb_typeof(n.meals) = 'array' and jsonb_array_length(n.meals) > 0 order by n.visit_date desc, n.id limit 1));
end $$;
revoke all on function public.rx_form_context(uuid, uuid) from public, anon;
grant execute on function public.rx_form_context(uuid, uuid) to authenticated;

create or replace function public.rx_author() returns trigger language plpgsql set search_path = pg_catalog, public as $$
begin
  if auth.uid() is not null then
    if tg_op = 'INSERT' then new.created_by := public.my_admin_id(); else new.created_by := old.created_by; end if;
  end if;
  return new;
end $$;
revoke all on function public.rx_author() from public, anon, authenticated;
drop trigger if exists rx_author on public.patient_prescriptions;
create trigger rx_author before insert or update on public.patient_prescriptions for each row execute function public.rx_author();

drop policy if exists "author update" on public.patient_prescriptions;
create policy "author update" on public.patient_prescriptions for update to authenticated
  using (created_by = public.my_admin_id() and (public.doctor_day_case_patient(patient_id) or public.has_archive_access() or public.has_archive_review_access()
         or public.can_access_leads() or public.is_assigned_doctor_for_patient(patient_id)))
  with check (created_by = public.my_admin_id() and (public.doctor_day_case_patient(patient_id) or public.has_archive_access() or public.has_archive_review_access()
         or public.can_access_leads() or public.is_assigned_doctor_for_patient(patient_id)));

-- >>> END part B body <<<
-- >>> BEGIN migration body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.rx_form_context(uuid,uuid)') is null or to_regprocedure('public.visit_medication_doses(uuid)') is null then
    raise exception 'طبّق 20261222300000_rx_portal_doses ثم 20261222310000_rx_form_context أولًا'; end if;
end $$;

create or replace function public.rx_adherence(p_patient uuid, p_rx uuid default null, p_visit uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v_now timestamp := public.rx_now(); today date := public.rx_now()::date; is_case boolean; out_v jsonb;
begin
  if me is null then raise exception 'سجّل الدخول أولًا' using errcode = '42501'; end if;
  is_case := coalesce(public.doctor_day_case_patient(p_patient), false);
  if not coalesce(is_case or public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.is_assigned_doctor_for_patient(p_patient), false)
     or not public.instinct_not_ai() or (public.patient_branch_ids() is not null and not public.patient_in_scope(p_patient)) then
    raise exception 'لا يمكنك عرض جرعات هذا المريض' using errcode = '42501'; end if;

  with src as (
    select i.id, 'rx'::text src, p.id grp, p.report_date dt, p.created_at made, p.doctor_name doctor, i.kind, i.name, i.per_day
      from public.patient_rx_items i join public.patient_prescriptions p on p.id = i.prescription_id
     where p.patient_id = p_patient and p_visit is null and (p_rx is null or p.id = p_rx)
    union all
    select m.id, 'visit', t.id, t.visit_date, t.created_at, t.doctor_name, 'drug', concat_ws(' ', m.medicine_name, m.strength), null
      from public.patient_visit_medications m join public.patient_visits t on t.id = m.visit_id
     where t.patient_id = p_patient and p_rx is null and (p_visit is null or t.id = p_visit)),
  d as (select src.*, x.at, x.occ, x.status, case src.kind when 'drug' then x.at <= v_now else x.at::date < today end due from src, lateral (
          select at, occ, status from public.rx_item_doses(src.id) where src.src = 'rx'
          union all select at, null, status from public.visit_medication_doses(src.id) where src.src = 'visit') x),
  pick as (select d.src, d.grp, d.dt, d.doctor from d group by d.src, d.grp, d.dt, d.made, d.doctor order by bool_or(d.due) desc, d.dt desc, d.made desc, d.grp limit 1),
  z as (select d.* from d join pick using (src, grp))
  select jsonb_build_object('src', k.src, 'id', k.grp, 'date', k.dt, 'doctor', k.doctor,
      'visible', not exists (select 1 from public.patient_portal_visibility v where v.entity_type = case k.src when 'rx' then 'prescription' else 'visit' end
                               and v.entity_id = k.grp and v.portal_status in ('hidden', 'internal')),
      'can_edit', k.src = 'rx' and coalesce(public.has_archive_access() or public.can_manage_all_content() or public.is_assigned_doctor_for_patient(p_patient)
                               or (select p.created_by = me from public.patient_prescriptions p where p.id = k.grp), false),
      'total', (select count(*) from z where kind = 'drug'),
      'drugs', (select jsonb_build_object('due', count(*), 'taken', count(*) filter (where status = 'taken'), 'missed', count(*) filter (where status = 'missed'),
                  'unrecorded', count(*) filter (where status is null)) from z where kind = 'drug' and due),
      'exercises', (select jsonb_build_object('due', count(*), 'done', count(*) filter (where status = 'taken')) from z where kind = 'exercise' and due),
      'older', exists (select 1 from z where due and at < today - 29),
      'doses', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'name', name, 'day', at::date, 'time', case when kind = 'drug' then to_char(at, 'HH24:MI') end,
                  'occ', occ, 'of', per_day, 'status', status) order by at::date desc, kind, at, name, occ) from z where due and at >= today - 29), '[]'::jsonb))
    into out_v from pick k;

  return coalesce(out_v, '{}'::jsonb) || jsonb_build_object('now', to_char(v_now, 'YYYY-MM-DD"T"HH24:MI'),
    'portal_active', exists (select 1 from public.patient_account_access x join public.patient_accounts a on a.id = x.account_id
        where x.patient_id = p_patient and a.status = 'active' and a.activation_completed_at is not null
          and x.verification_status = 'approved' and x.revoked_at is null and (x.expires_at is null or x.expires_at > now())),
    'nutrition', exists (select 1 from public.patient_nutrition_visits n where n.patient_id = p_patient and jsonb_typeof(n.meals) = 'array' and jsonb_array_length(n.meals) > 0));
end $$;
revoke all on function public.rx_adherence(uuid, uuid, uuid) from public, anon;
grant execute on function public.rx_adherence(uuid, uuid, uuid) to authenticated;

-- >>> END migration body <<<
insert into dry select 'A1 anon cannot run it, staff can', 'false true', x, x = 'false true' from (select has_function_privilege('anon', 'public.rx_adherence(uuid,uuid,uuid)', 'execute')::text || ' ' || has_function_privilege('authenticated', 'public.rx_adherence(uuid,uuid,uuid)', 'execute')::text x) z;
create function pg_temp.act(p_uid uuid) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims', coalesce(json_build_object('sub', p_uid, 'role', 'authenticated')::text, ''), true); perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), true); end $$;
create function pg_temp.no(p_sql text) returns text language plpgsql as $$ begin execute p_sql; return 'ALLOWED'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
-- An invented patient the way the live guards want it: a name of letters only, an age, and a phone nobody has («019» is no operator's prefix). The branch is given
-- here because it can never change afterwards.
create function pg_temp.patient(p_name text, p_branch uuid) returns uuid language plpgsql as $$ declare ph text; r uuid; begin
  loop ph := '019' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'); exit when not exists (select 1 from public.patients p where psychcare.phone(p.phone) = psychcare.phone(ph)); end loop;
  insert into public.patients(full_name, phone, age, branch_id, created_by) values (p_name, ph, 30, p_branch, public.my_admin_id()) returning id into r; return r; end $$;
create or replace function public.doctor_day_case_patient(p_patient uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_patient is not null and p_patient = nullif(current_setting('t.case', true), '')::uuid and auth.uid() = nullif(current_setting('t.doc', true), '')::uuid $$;
do $$
declare boss uuid; boss_admin uuid; doc uuid; doc_admin uuid; sup uuid; p1 uuid; p2 uuid; rx uuid; it uuid; ex uuid; v uuid; vm uuid; js jsonb; x text; br uuid[]; home uuid; d date := public.rx_now()::date; n int;
begin
  select xr_a.id, xr_a.user_id into boss_admin, boss from public.admins xr_a where xr_a.active and xr_a.role = 'super_admin' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if boss is null then raise exception 'no super_admin account to test with'; end if;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'sono_doctor', signed in, no privileged extra role, no archive access of his own
  select xr_a.id, xr_a.user_id into doc_admin, doc from public.admins xr_a
   where xr_a.active and xr_a.role = 'sono_doctor' and xr_a.user_id is not null and not coalesce(xr_a.has_archive_access, false)
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if doc is null then insert into dry values ('D0 a plain doctor account', 'one', 'none: the doctor steps were not run', false); end if;
  -- the patients belong to the doctor's branch; a manager who is looking at another branch sees all of them for this transaction only
  perform pg_temp.act(doc); br := case when doc is not null then public.patient_branch_ids() end; home := coalesce(br[1], public.default_branch_id());
  perform pg_temp.act(boss); if public.patient_branch_ids() is not null and not (home = any(public.patient_branch_ids())) then delete from public.admin_active_branch where admin_id = boss_admin; end if;
  p1 := pg_temp.patient('مريض اختبار تراجع التزام أول', home); p2 := pg_temp.patient('مريض اختبار تراجع التزام ثان', home);
  insert into public.patient_prescriptions(patient_id, created_by, rx_text) values (p1, boss_admin, 'نص تجريبي') returning id into rx;
  -- a course that started 3 days ago: midnight every day, 10 days; and an exercise twice a day
  insert into public.patient_rx_items(prescription_id, line_id, kind, name, freq, days, times, per_day, course_start, course_end, dose_from)
    values (rx, gen_random_uuid(), 'drug', 'Demo Drug A', 'd1', 10, '{00:00}', 1, d - 3, d + 7, d - 3) returning id into it;
  insert into public.patient_rx_items(prescription_id, line_id, kind, name, freq, days, per_day, course_start, course_end, dose_from)
    values (rx, gen_random_uuid(), 'exercise', 'تمرين تجريبي', 'd2', 10, 2, d - 3, d + 7, d - 3) returning id into ex;
  insert into public.patient_rx_dose_records(item_id, dose_key, scheduled_at, status) values
    (it, to_char(d - 3, 'YYYY-MM-DD') || 'T00:00', d - 3, 'taken'), (it, to_char(d - 2, 'YYYY-MM-DD') || 'T00:00', d - 2, 'missed'), (ex, to_char(d - 1, 'YYYY-MM-DD') || '#1', d - 1, 'taken');

  set local role authenticated; js := public.rx_adherence(p1); reset role;
  insert into dry values ('B1 only doses already due, three separate counts', '10: due 4, taken 1, missed 1, unrecorded 2', format('%s: due %s, taken %s, missed %s, unrecorded %s', js->>'total', js#>>'{drugs,due}', js#>>'{drugs,taken}', js#>>'{drugs,missed}', js#>>'{drugs,unrecorded}'),
    js->>'total' = '10' and js->'drugs' = '{"due":4,"taken":1,"missed":1,"unrecorded":2}');
  insert into dry values ('B2 exercises up to yesterday', '1 of 6', (js#>>'{exercises,done}') || ' of ' || (js#>>'{exercises,due}'), js->'exercises' = '{"due":6,"done":1}');
  insert into dry values ('B3 no portal account is said', 'false', js->>'portal_active', js->>'portal_active' = 'false');
  -- a visit with medicines, for the second patient
  insert into public.patient_visits(patient_id, doctor_name) values (p2, 'طبيب تجربة') returning id into v;
  insert into public.patient_visit_medications(visit_id, medicine_name, frequency_hours, duration_days, start_date, start_time) values (v, 'Demo Drug V', 24, 5, d - 1, time '00:00') returning id into vm;
  set local role authenticated; js := public.rx_adherence(p2, null, v); reset role;
  insert into dry values ('B4 a visit''s medicines', 'visit 5 2', (js->>'src') || ' ' || (js->>'total') || ' ' || (js#>>'{drugs,due}'), js->>'src' = 'visit' and js->>'total' = '5' and js#>>'{drugs,due}' = '2');
  if doc is not null then
    perform pg_temp.act(doc); set local role authenticated;
    x := pg_temp.no(format('select public.rx_adherence(%L)', p1)); reset role; insert into dry values ('D1 a doctor, a patient who is not his', '42501', x, x like '42501%');
    perform set_config('t.case', p1::text, true); perform set_config('t.doc', doc::text, true); set local role authenticated;
    js := public.rx_adherence(p1);
    insert into dry values ('D2 the doctor of today''s case sees the counts, not an edit button for somebody else''s prescription', '4 false', (js#>>'{drugs,due}') || ' ' || (js->>'can_edit'), js#>>'{drugs,due}' = '4' and js->>'can_edit' = 'false');
    js := public.rx_adherence(p1, null, v); insert into dry values ('D3 another patient''s visit by its id', 'nothing', coalesce(js->>'id', 'nothing'), js->>'id' is null);
    x := pg_temp.no(format('select public.rx_adherence(%L)', p2)); reset role; insert into dry values ('D4 the other patient', '42501', x, x like '42501%');
    perform set_config('t.case', '', true);
  end if;
  select xr_a.user_id into sup from public.admins xr_a where xr_a.active and xr_a.role = 'system_supervisor' and xr_a.user_id is not null
    and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner')) order by xr_a.created_at, xr_a.id limit 1;
  if sup is null then insert into dry values ('S1 read-only supervisor', 'answers or is refused, writes nothing', 'no such account (not tested)', true);
  else perform pg_temp.act(sup); set local role authenticated; x := pg_temp.no(format('select public.rx_adherence(%L)', p1)); reset role;
    insert into dry values ('S1 read-only supervisor', 'answers or is refused', x, x = 'ALLOWED' or x like '42501%'); end if;
  perform pg_temp.act(null);
end $$;
-- >>> BEGIN rollback body (verbatim, without begin/commit) <<<
set local lock_timeout = '5s';
drop function if exists public.rx_adherence(uuid, uuid, uuid);
-- >>> END rollback body <<<
insert into dry select 'R1 rollback: the function is gone', '0', count(*)::text, count(*) = 0 from pg_proc where proname = 'rx_adherence';
select step, expected, actual, case when ok then 'PASS' else 'FAIL' end result from dry order by coalesce(ok, false), step;
rollback;
