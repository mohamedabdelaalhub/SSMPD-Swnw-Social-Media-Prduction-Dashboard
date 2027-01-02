-- Rollback of 20270104465000_death_ends_stay: a case of the mortuary is a typed name again. Stays that ended by a death stay ended.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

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
    insert into hospital.mortuary_cases(stay_id, branch_id, code, name, national_no, source, died_at, in_at, drawer, made_by) values (case when p->>'source' in ('inner', 'emergency') then nullif(p->>'stay_id', '')::uuid end, p_branch, t, hospital.need(p->>'name', 2, 120, 'اكتب اسم المتوفى'), st,$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function hospital.death_end(uuid, uuid, timestamptz, uuid);
drop index hospital.mortuary_cases_stay_once;
alter table hospital.mortuary_cases drop column stay_id;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
