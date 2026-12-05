-- Internal-medicine doctors' titles (owner 2026-12-05 via main chat 7, «اتبعت أكتر من مرة»):
--   «د.أحمد علي ود.أمل علي استشاريين باطنة، ود.عمر خالد أحمد أخصائي باطنة وجهاز هضمي».
-- A. HR file (clinic_people.people.job_title), same effect as an HR «حفظ»: job_title, revision + 1, updated_at, one
--    clinic_people.audit row (action 'person', before / after, reason) with the owner as actor.
--      EMP-000020 د.أحمد علي   «أخصائي باطنة» → «استشاري باطنة»   (the wrong one; the consult contract was made from it)
--      EMP-000034 د.أمل علي    «إستشاري أول  أمراض الكلى و الباطنة» — already a consultant in internal medicine: kept as is
--      EMP-000038 د.عمر خالد   «اخصائي امراض الباطنه والجهاز الهضمي» — already a specialist, internal + GI: kept as is
--    34 / 38 are only checked (consultant / specialist + internal medicine, and GI for 38); a mismatch raises, nothing is rewritten.
-- B. The academic grade shown at booking (clinic_reception.doctor_grades, 20261129210000) is EMPTY for all three today. It is set
--    through the real RPC public.clinic_reception_set_doctor_grade as the owner (audited in clinic_reception.audit 'doctor_grade'):
--      EMP-000020 → consultant, EMP-000034 → consultant, EMP-000038 → specialist.
--    The grade changes no price, scope or agreement by itself (20261129210000). job_title changes nothing automatically either:
--    it is a label on HR / doctor-account screens and HR documents; the reception section (physio / dental / general) reads
--    department + job_title and stays «general» for all three.
-- Idempotent: values already right → notice, nothing written. Anything unexpected → exception (look first).
-- ENDS IN ROLLBACK. To apply: main chat changes the last line to COMMIT.
begin;
select 'before' as step, p.code, p.full_name, p.job_title, p.revision, pr.name as provider, g.grade
  from clinic_people.people p left join clinic_reception.providers pr on pr.doctor_key = p.doctor_key
  left join clinic_reception.doctor_grades g on g.provider_id = pr.id
 where p.code in ('EMP-000020', 'EMP-000034', 'EMP-000038') order by p.code;

-- A. HR job titles
do $$
declare p clinic_people.people%rowtype; after_row clinic_people.people%rowtype; t text;
  owner_admin uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; new_title text := 'استشاري باطنة';
  norm text;
begin
  if not exists (select 1 from public.admins where id = owner_admin) then raise exception 'حساب المالك مش موجود'; end if;
  select * into p from clinic_people.people where code = 'EMP-000020' for update;
  if not found then raise exception 'EMP-000020 مش موجود'; end if;
  if p.full_name <> 'د.أحمد علي' or p.kind <> 'doctor' then raise exception 'EMP-000020 مش د.أحمد علي (%, %) — راجع', p.full_name, p.kind; end if;
  if p.job_title = new_title then raise notice 'EMP-000020 already «%» — nothing written', new_title;
  elsif p.job_title <> 'أخصائي باطنة' then raise exception 'المسمى الحالي لـEMP-000020 «%» مش «أخصائي باطنة» — راجع', p.job_title;
  else
    update clinic_people.people set job_title = new_title, revision = revision + 1, updated_at = now() where id = p.id returning * into after_row;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (owner_admin, 'person', p.id, to_jsonb(p), to_jsonb(after_row) || jsonb_build_object('reason',
      'قرار المالك 2026-12-05: «د.أحمد علي ود.أمل علي استشاريين باطنة، ود.عمر خالد أحمد أخصائي باطنة وجهاز هضمي»'));
  end if;
  -- checks only
  select translate(job_title, 'أإآةى', 'اااهي') into norm from clinic_people.people where code = 'EMP-000034' and full_name = 'د.أمل علي';
  if norm is null or norm not like '%استشاري%' or norm not like '%باطن%' then raise exception 'EMP-000034 مسماه «%» — مش استشاري باطنة، راجع', norm; end if;
  select translate(job_title, 'أإآةى', 'اااهي') into norm from clinic_people.people where code = 'EMP-000038' and full_name like 'د.عمر خالد%';
  if norm is null or norm not like '%اخصائي%' or norm not like '%باطن%' or norm not like '%هضمي%' then
    raise exception 'EMP-000038 مسماه «%» — مش أخصائي باطنة وجهاز هضمي، راجع', norm; end if;
end $$;

-- B. Academic grade at booking, through the RPC as the owner
do $$
declare owner_uid uuid := (select user_id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'); r record; n int := 0;
begin
  if owner_uid is null then raise exception 'حساب المالك مالوش user_id'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  for r in select v.code, v.grade, pr.id provider_id, pr.workspace_id, g.grade cur
             from (values ('EMP-000020', 'consultant'), ('EMP-000034', 'consultant'), ('EMP-000038', 'specialist')) v(code, grade)
             join clinic_people.people p on p.code = v.code
             left join clinic_reception.providers pr on pr.doctor_key = p.doctor_key and pr.active
             left join clinic_reception.doctor_grades g on g.provider_id = pr.id
  loop
    if r.provider_id is null then raise exception '% مالوش طبيب نشط في الاستقبال — راجع', r.code; end if;
    n := n + 1;
    if r.cur is not distinct from r.grade then raise notice '% already %', r.code, r.grade; continue; end if;
    execute 'set local role authenticated';
    perform public.clinic_reception_set_doctor_grade(r.workspace_id, r.provider_id, r.grade);
    execute 'reset role';
  end loop;
  if n <> 3 then raise exception 'لازم 3 أطباء في الاستقبال، لقيت %', n; end if;
end $$;

select 'after' as step, p.code, p.full_name, p.job_title, p.revision, pr.name as provider, g.grade
  from clinic_people.people p left join clinic_reception.providers pr on pr.doctor_key = p.doctor_key
  left join clinic_reception.doctor_grades g on g.provider_id = pr.id
 where p.code in ('EMP-000020', 'EMP-000034', 'EMP-000038') order by p.code;
select 'check' as step, k, ok from (
  select 'emp20_consultant' k, (select job_title = 'استشاري باطنة' from clinic_people.people where code = 'EMP-000020') ok
  union all select 'emp20_audited', exists (select 1 from clinic_people.audit a join clinic_people.people p on p.id = a.record_id
     where p.code = 'EMP-000020' and a.action = 'person' and a.after_data->>'job_title' = 'استشاري باطنة')
  union all select 'emp34_38_untouched', (select count(*) = 2 from clinic_people.people where code in ('EMP-000034', 'EMP-000038') and revision = 3)
  union all select 'grades', (select count(*) = 3 from clinic_people.people p join clinic_reception.providers pr on pr.doctor_key = p.doctor_key and pr.active
     join clinic_reception.doctor_grades g on g.provider_id = pr.id
     where (p.code, g.grade) in (('EMP-000020', 'consultant'), ('EMP-000034', 'consultant'), ('EMP-000038', 'specialist')))
  union all select 'grades_audited', (select count(*) >= 3 from clinic_reception.audit where action = 'doctor_grade' and created_at >= now() - interval '1 minute')) x;
rollback;
