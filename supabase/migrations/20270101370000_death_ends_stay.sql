-- A patient who died in a bed of the hospital leaves the bed when the mortuary receives him (check I-F09).
-- Before: the mortuary's case was a typed name, tied to no stay: the bed stayed «occupied», the days went on being charged, and the kitchen kept his meals.
-- Now, for a case that comes from inside or from the emergency: the patient is picked from those who are on a bed, and the end of the file number on his wristband is typed as a second check, or «ليس على سرير
--   مسجل» is chosen. The stay ends at the time of death, the cleaning of the bed opens, and what was asked for him is closed (20270101360000). The account counts the days until that time by itself.
--   The admission office is told at once, by name and bed.
-- Unchanged: a case from outside, the bracelet, the washing, the release and its signatures, what may be opened by whom. Cases recorded before stay as they are.
-- Rollback: supabase/rollbacks/20270101370000_death_ends_stay.rollback.sql · PGlite: tests/death-ends-stay-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if exists (select 1 from information_schema.columns where table_schema = 'hospital' and table_name = 'mortuary_cases' and column_name = 'stay_id') then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
alter table hospital.mortuary_cases add column stay_id uuid;
alter table hospital.mortuary_cases add constraint mortuary_cases_stay foreign key (stay_id, branch_id) references inpatient.stays(id, branch_id);
create unique index mortuary_cases_stay_once on hospital.mortuary_cases(stay_id) where stay_id is not null;

-- the stay ends at the time of death; the bed is free from there, and its cleaning starts now
create function hospital.death_end(p_branch uuid, p_stay uuid, p_at timestamptz, p_me uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare g inpatient.stay_beds; t timestamptz;
begin
  select * into g from inpatient.stay_beds where stay_id = p_stay and ended_at is null for update;
  if not found then raise exception 'المريض ليس على سرير الآن'; end if;
  t := greatest(p_at, g.started_at);                                          -- moved after the recorded time: the bed's own time wins
  update inpatient.stay_beds set ended_at = t where id = g.id;
  insert into inpatient.cleanings(branch_id, bed_id, cause, started_at, due_at) select p_branch, g.bed_id, 'left', now(), now() + make_interval(mins => cleaning_minutes) from inpatient.settings where branch_id = p_branch;
  update inpatient.stays set ended_at = t where id = p_stay;
  perform inpatient.log(p_branch, p_me, 'left', p_stay::text, g.bed_id, null, jsonb_build_object('ended_at', t), 'وفاة');
  perform hospital.notify(p_branch, 'mortuary', 'admission_office', 'انتهت إقامة بسبب الوفاة', (select full_name from public.patients where id = (select patient_id from inpatient.stays where id = p_stay)) || ' · ' || hospital.stay_bed(p_stay), true);
end $$;
revoke all on function hospital.death_end(uuid, uuid, timestamptz, uuid) from public, anon, authenticated;
-- grant-decision: hospital.death_end

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_mortuary_act$',
       $a$b timestamptz; was jsonb; st text;$a$,
       $b$b timestamptz; was jsonb; st text; r_stay record;$b$),
      (2, '^hospital\.mortuary_board$',
       $a$    'washers', (select$a$,
       $b$    'stays', case when hospital.has_duty(p_branch, array['mortuary_worker', 'mortuary_supervisor']) then (select coalesce(jsonb_agg(jsonb_build_object('id', z.stay_id, 'patient', z.patient, 'place', case when starts_with(z.place, z.unit) then z.place else z.unit || ' · ' || z.place end)), '[]') from hospital.stays_now(p_branch) z where t.today) else '[]' end,
    'washers', (select$b$),
      (3, '^hospital\.mortuary_board$',
       $a$'by', hospital.who(c.made_by), 'out_at', c.out_at,
$a$,
       $b$'by', hospital.who(c.made_by), 'out_at', c.out_at, 'bed', case when c.stay_id is not null then hospital.stay_bed(c.stay_id) end,
$b$),
      (4, '^public\.hospital_mortuary_act$',
       $a$    insert into hospital.mortuary_cases(branch_id, code, name, national_no, source, died_at, in_at, drawer, made_by) values (p_branch, t, hospital.need(p->>'name', 2, 120, 'اكتب اسم المتوفى'), st,$a$,
       $b$    -- a patient of the hospital: the one on the bed, checked by his wristband
    if p->>'source' in ('inner', 'emergency') then
      if nullif(p->>'stay_id', '') is null and (p->>'no_stay') is distinct from 'true' then raise exception 'اختر المريض من المرضى على الأسرّة، أو «ليس على سرير مسجل»'; end if;
      if nullif(p->>'stay_id', '') is not null then
        select y.id, x.full_name, x.patient_code, y.started_at into r_stay from inpatient.stays y join public.patients x on x.id = y.patient_id where y.id::text = p->>'stay_id' and y.branch_id = p_branch and y.ended_at is null for update of y;
        if not found then raise exception 'المريض ليس على سرير الآن'; end if;
        if length(btrim(coalesce(p->>'file_no', ''))) < 4 or right(r_stay.patient_code, length(btrim(p->>'file_no'))) is distinct from upper(btrim(p->>'file_no')) then raise exception 'رقم الملف لا يطابق المريض المختار. اكتب آخر 4 أرقام على الأقل من سوار المريض'; end if;
        if a < date_trunc('minute', r_stay.started_at) then raise exception 'وقت الوفاة قبل دخول المريض'; end if;
        perform hospital.death_end(p_branch, r_stay.id, a, me); p := p || jsonb_build_object('name', r_stay.full_name);
      end if;
    end if;
    insert into hospital.mortuary_cases(stay_id, branch_id, code, name, national_no, source, died_at, in_at, drawer, made_by) values (case when p->>'source' in ('inner', 'emergency') then nullif(p->>'stay_id', '')::uuid end, p_branch, t, hospital.need(p->>'name', 2, 120, 'اكتب اسم المتوفى'), st,$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
