-- LIVE dry-run of the laboratory files of the hospital's check: 20270104425000 (choices, all off), 430000 (age before a result), 455000 (a wrong paper goes back), 475000 (a patient
-- on a bed), and their rollbacks. ONE transaction ending in ROLLBACK: nothing is kept. Invented people, tests and values only; real rows are only counted.
-- Run BEFORE any of the files 20270104425000-505000 is applied. Expected: 11 rows, all PASS.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '110s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _v(k text primary key, v uuid) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ select v from _v where k = p $f$;
create function pg_temp.say(p_step text, p_ok boolean, p_detail text default '') returns void language sql as $f$ insert into _r(step, ok, detail) values (p_step, coalesce(p_ok, false), left(p_detail, 300)) $f$;
-- one call as an invented person: the answer, or {"_error": "..."}
create function pg_temp.as_(p_who text, p_sql text) returns jsonb language plpgsql as $f$
declare v jsonb; m text; s text; home text := current_user; u text := pg_temp.v('u.' || p_who)::text; begin
  perform set_config('ssmpd.ro', '', true), set_config('ssmpd.ro_ws', '', true), set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true), set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then get stacked diagnostics m = message_text, s = returned_sqlstate; v := jsonb_build_object('_error', s || ' ' || left(m, 200)); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true), set_config('request.jwt.claim.role', '', true);
  return coalesce(v, '{}'::jsonb); end $f$;
create function pg_temp.shape() returns table(k text, d text) language sql as $f$
  select 'f ' || p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace n on n.oid = p.pronamespace where p.prokind = 'f' and n.nspname in ('public', 'hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad') and not exists (select 1 from pg_depend x where x.objid = p.oid and x.deptype = 'e')
  union all select 'c ' || a.attrelid::regclass::text || '.' || a.attname, a.atttypid::regtype::text || a.attnotnull::text from pg_attribute a join pg_class c on c.oid = a.attrelid join pg_namespace n on n.oid = c.relnamespace where a.attnum > 0 and not a.attisdropped and c.relkind = 'r' and n.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad')
  union all select 't ' || t.tgrelid::regclass::text || ' ' || t.tgname, pg_get_triggerdef(t.oid) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace n on n.oid = c.relnamespace where not t.tgisinternal and n.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad')
  union all select 'k ' || x.conrelid::regclass::text, string_agg(pg_get_constraintdef(x.oid), ' ; ' order by pg_get_constraintdef(x.oid)) from pg_constraint x join pg_namespace n on n.oid = x.connamespace where n.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad') group by x.conrelid $f$;
create temp table _shape on commit drop as select * from pg_temp.shape();
-- the number of rows of every table of the hospital, before and after the files (counts only)
create function pg_temp.rows_() returns table(t text, c bigint) language plpgsql as $f$ declare x record; begin
  for x in select c.oid::regclass::text n from pg_class c join pg_namespace s on s.oid = c.relnamespace where c.relkind = 'r' and s.nspname in ('hospital', 'hospital_bill', 'case_file', 'inpatient', 'lab_rad') and c.relname not in ('setting_keys', 'outside_returns') loop
    t := x.n; execute 'select count(*) from ' || x.n into c; return next; end loop; end $f$;
create temp table _rows on commit drop as select * from pg_temp.rows_();
create temp table _psy on commit drop as select md5(pg_get_functiondef('public.psychology_snapshot'::regproc)) h;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if exists (select 1 from hospital.setting_keys where key = 'kitchen_allergy_doctor') then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
insert into hospital.setting_keys(key, service, label, kind, start, note, sort) values
  ('kitchen_allergy_doctor', 'kitchen', 'طلب إضافي لمريض لديه حساسية أو صنف ممنوع: ينتظر الطبيب المناوب', 'bool', 'false', 'وهي متوقفة تظهر الحساسية بالأحمر فقط', 9150),
  ('op_both_reason', 'operations', 'الجراح أو طبيب التخدير في عمليتين في الوقت نفسه: يلزم سبب مكتوب', 'bool', 'false', 'وهي متوقفة يظهر التعارض فقط', 8690);
alter table case_file.branches add column receipt_second boolean not null default false, add column day_case_stay boolean not null default false;
alter table lab_rad.settings add column range_note_on boolean not null default false;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^lab_rad\.make_orders$',
       $a$elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
$a$,
       $b$elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
  -- 20270104430000: empty = as in his file; different from his file = confirmed by the one who typed it
  if v_age is null and pat.age is not null then v_age := pat.age; v_unit := 'year'; end if;
  if v_sex is null and pat.gender in ('male', 'female') then v_sex := pat.gender; end if;
  if (p->>'age_ok') is distinct from 'true' and (abs(lab_rad.days(v_age, v_unit) / 365.25 - pat.age) > 1 or v_sex <> pat.gender) then
    raise exception 'السن أو النوع المكتوب غير المسجل في ملف المريض. راجع المريض، أو أكّد أن المكتوب هو الصحيح'; end if;
$b$),
      (2, '^public\.lab_rad_result_act$',
       $a$        g := lab_rad.fit(a.id, o); m := substring(v from '^[<>]');$a$,
       $b$        g := lab_rad.fit(a.id, o);
        if g.id is null and (o.age_value is null or o.sex is null) and exists (select 1 from lab_rad.ranges z where z.analyte_id = a.id and z.ended_at is null) then
          raise exception 'اكتب سن المريض ونوعه أولًا من «تصحيح السن أو النوع»، ولو كان السن تقديريًا. حدود «%» تختلف بهما', a.name; end if;
        m := substring(v from '^[<>]');$b$),
      (3, '^public\.lab_rad_result_act$',
       $a$أرجع النتيجة للفني لحفظها من جديد', m; end if;
$a$,
       $b$أرجع النتيجة للفني لحفظها من جديد', m; end if;
      select string_agg(q.name, '، ') into m from lab_rad.result_values z join lab_rad.analytes q on q.id = z.analyte_id where z.result_id = r.id and z.flag = 'none' and exists (select 1 from lab_rad.ranges k where k.analyte_id = q.id and k.ended_at is null);
      if m is not null and (o.age_value is null or o.sex is null) then raise exception 'سن المريض أو نوعه غير مكتوب، فلم تُقارن القيمة بأي حد: %. أرجع النتيجة للفني', m; end if;
      if m is not null and (select range_note_on from lab_rad.settings where branch_id = p_branch) and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'لا يوجد مدى مرجعي لسن المريض أو نوعه: %. راجع القيمة واكتب ملاحظة قبل الاعتماد', m; end if;
$b$)) v(k, f, a, b) order by k loop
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
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regclass('lab_rad.outside_returns') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

create table lab_rad.outside_returns (                                          -- an arrival that was returned, as it was recorded; never changed
  id bigint generated always as identity primary key, branch_id uuid not null, order_id uuid not null, arrival jsonb not null, arrived_at timestamptz not null, reason text not null check (length(btrim(reason)) between 3 and 500),
  returned_by uuid not null references public.admins(id), returned_at timestamptz not null default now(), foreign key (order_id, branch_id) references lab_rad.orders(id, branch_id)
);
create index outside_returns_order on lab_rad.outside_returns(order_id, id desc);
alter table lab_rad.outside_returns enable row level security;
revoke all on lab_rad.outside_returns from public, anon, authenticated;
create trigger frozen before update or delete on lab_rad.outside_returns for each row execute function lab_rad.frozen();
-- an arrival leaves its place only after its copy is written, whoever writes
create function lab_rad.arrival_frozen() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_op = 'DELETE' and exists (select 1 from lab_rad.outside_returns r where r.order_id = old.order_id and r.arrived_at = old.added_at and r.arrival = to_jsonb(old)) then return old; end if;
  raise exception 'السجل لا يُعدَّل ولا يُحذف';
end $$;
revoke all on function lab_rad.arrival_frozen() from public, anon, authenticated;
-- grant-decision: lab_rad.arrival_frozen
drop trigger frozen on lab_rad.outside_arrivals;
create trigger frozen before update or delete on lab_rad.outside_arrivals for each row execute function lab_rad.arrival_frozen();

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.lab_rad_outside_act$',
       $a$case when p_action = 'approve' then 'sign' else 'sample' end, 'lab_on')$a$,
       $b$case p_action when 'approve' then 'sign' when 'return' then 'view' else 'sample' end, 'lab_on')$b$),
      (2, '^public\.lab_rad_outside_act$',
       $a$  elsif p_action = 'approve' then
$a$,
       $b$  elsif p_action = 'return' then
    if o.status <> 'reported' then raise exception 'النتيجة لم تصل بعد'; end if;
    if exists (select 1 from lab_rad.outside_approvals where order_id = o.id) then raise exception 'اعتُمدت النتيجة ولا تُرجع'; end if;
    if not lab_rad.may(p_branch, 'sign') and not exists (select 1 from lab_rad.outside_arrivals where order_id = o.id and added_by = me) then raise exception 'يرجعها مدير المعمل أو نائبه، أو من سجّل وصولها' using errcode = '42501'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإرجاع'; end if;
    insert into lab_rad.outside_returns(branch_id, order_id, arrival, arrived_at, reason, returned_by) select branch_id, order_id, to_jsonb(a), a.added_at, left(btrim(p->>'reason'), 500), me from lab_rad.outside_arrivals a where a.order_id = o.id;
    delete from lab_rad.order_files f using lab_rad.outside_arrivals a where a.order_id = o.id and f.order_id = o.id and f.file_id = a.file_id;
    delete from lab_rad.outside_arrivals where order_id = o.id;
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'outside_returned', o.id::text, null, null, p->>'reason');
  elsif p_action = 'approve' then
$b$),
      (3, '^lab_rad\.outside_view$',
       $a$      'approved', (select jsonb_build_object('at', y.approved_at,$a$,
       $b$      'returned', (select jsonb_build_object('at', r.returned_at, 'by', lab_rad.who(r.returned_by), 'reason', r.reason) from lab_rad.outside_returns r where r.order_id = o.id and o.status = 'started' order by r.id desc limit 1),
      'approved', (select jsonb_build_object('at', y.approved_at,$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^lab_rad\.make_orders$',
       $a$v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb;$a$,
       $b$v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb; v_stay inpatient.stays;$b$),
      (2, '^lab_rad\.make_orders$',
       $a$  v_age := lab_rad.num(p->>'age_value',$a$,
       $b$  -- a patient on a bed: his order belongs to his stay, with its payer
  select * into v_stay from inpatient.stays where branch_id = p_branch and patient_id = pat.id and ended_at is null order by started_at desc limit 1;
  if found then p := p || jsonb_build_object('source', case when p->>'source' = 'clinics' then 'inpatient' else p->>'source' end, 'payer', v_stay.payer);
  elsif p->>'source' = 'inpatient' and exists (select 1 from inpatient.settings where branch_id = p_branch and inpatient_on) then raise exception 'المريض ليس على سرير الآن. اختر «العيادات» أو «الطوارئ»'; end if;
  v_age := lab_rad.num(p->>'age_value',$b$),
      (3, '^public\.lab_rad_patients$',
       $a$'age', x.age, 'sex', x.gender)$a$,
       $b$'age', x.age, 'sex', x.gender, 'inside', (select jsonb_build_object('place', hospital.stay_bed(y.id), 'payer', y.payer) from inpatient.stays y where y.branch_id = p_branch and y.patient_id = x.id and y.ended_at is null order by y.started_at desc limit 1))$b$)) v(k, f, a, b) order by k loop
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
select pg_temp.say('the files add no row and change no count in the hospital''s tables', not exists (select * from _rows except select * from pg_temp.rows_()), (select count(*) || ' tables' from _rows));
select pg_temp.say('the live psychology list is not touched', (select h from _psy) = md5(pg_get_functiondef('public.psychology_snapshot'::regproc)));
create function pg_temp.z() returns uuid language sql as $f$ select 'b0000000-0000-4000-8000-000000000002'::uuid $f$;
-- one action of a hospital screen, as an invented person
create function pg_temp.do_(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language sql as $f$ select pg_temp.as_(p_who, format('select to_jsonb(public.%I(%L, %L, %L))', p_fn, pg_temp.z(), p_action, p)) $f$;
create function pg_temp.duty(p_who text, variadic p_duties text[]) returns void language sql as $f$ insert into hospital.assignments(branch_id, duty, admin_id, given_by) select pg_temp.z(), d, pg_temp.v('a.' || p_who), pg_temp.v('a.boss') from unnest(p_duties) d $f$;
create function pg_temp.local_(t timestamptz) returns text language sql as $f$ select to_char(t at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI') $f$;
-- an invented patient, and a stay on a free bed
create function pg_temp.patient(p_key text, p_name text, p_age int, p_sex text) returns uuid language plpgsql as $f$ declare i uuid; begin
  insert into public.patients(full_name, phone, age, gender, branch_id, created_by) values (p_name, '010' || lpad((floor(random() * 1e8))::bigint::text, 8, '0'), coalesce(p_age, 30), coalesce(p_sex, 'male'), pg_temp.z(), pg_temp.v('a.boss')) returning id into i;
  if p_age is null then execute 'set local session_replication_role = replica'; update public.patients set age = null, gender = null where id = i; execute 'set local session_replication_role = origin'; end if;   -- an old file without an age
  insert into _v values ('p.' || p_key, i); return i; end $f$;
create function pg_temp.admit(p_key text, p_from interval, p_kind text default 'stay', p_payer text default 'cash') returns uuid language plpgsql as $f$ declare i uuid; bed int; begin
  select d.id into bed from inpatient.beds d join inpatient.units u on u.id = d.unit_id where d.branch_id = pg_temp.z() and d.active and u.counted and d.kind = 'normal' and not exists (select 1 from inpatient.cleanings c where c.bed_id = d.id and c.ended_at is null)
    and not exists (select 1 from inpatient.stay_beds s where s.bed_id = d.id and s.ended_at is null) and not exists (select 1 from inpatient.bookings b where b.bed_id = d.id and inpatient.live(b)) order by d.id limit 1;
  insert into inpatient.stays(branch_id, patient_id, kind, started_at, expected_end, doctor, source, payer, order_reviewed, is_test, created_by) values (pg_temp.z(), pg_temp.v('p.' || p_key), p_kind, now() - p_from, case when p_kind = 'day_case' then now() - p_from else now() end + interval '5 hours', 'د. تجربة', 'direct', p_payer, true, true, pg_temp.v('a.boss')) returning id into i;
  insert into inpatient.stay_beds(branch_id, stay_id, bed_id, started_at, created_by) values (pg_temp.z(), i, bed, now() - p_from, pg_temp.v('a.boss')); insert into _v values ('s.' || p_key, i); return i; end $f$;
do $t$
declare x record; u uuid; a uuid; z uuid := pg_temp.z(); j jsonb; k jsonb; b jsonb; s text; at text := 'people'; res jsonb := '[]'; home text := current_user; t text; an text; o jsonb; ent jsonb; i1 uuid; i2 uuid; i3 uuid; f uuid;
begin
  begin
  for x in select * from (values ('boss', 'super_admin', 'مالك تجربة وهمي'), ('boss2', 'reception', 'مدير معمل وهمي'), ('tech', 'nursing', 'فني تجربة وهمي')) q(k, r, nm) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'hlab-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'hlab-' || left(u::text, 8) || '@invalid.test', x.nm, x.r, true) returning id into a;
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;
  insert into public.admin_branches(admin_id, branch_id) select q.v, z from _v q where q.k like 'a.%' on conflict do nothing;
    at := 'patients'; perform pg_temp.patient('kid', 'مريض تجربة صغير', 8, 'male'), pg_temp.patient('none', 'مريض تجربة بلا سن', null, null), pg_temp.patient('baby', 'مريضة تجربة رضيعة', 0, 'female'), pg_temp.patient('bed', 'مريض تجربة داخلي', 30, 'male');
    at := 'laboratory'; update lab_rad.settings set enabled = true, lab_on = true, radiology_on = true, lab_mode = 'inside' where branch_id = z; update inpatient.settings set inpatient_on = true where branch_id = z;
    perform pg_temp.do_('boss', 'lab_rad_setup', 'staff_add', jsonb_build_object('admin_id', pg_temp.v('a.tech'), 'duty', 'lab_tech')), pg_temp.do_('boss', 'lab_rad_setup', 'staff_add', jsonb_build_object('admin_id', pg_temp.v('a.boss2'), 'duty', 'lab_manager'));
    j := pg_temp.do_('boss', 'lab_rad_setup', 'test', '{"kind": "lab", "lab_unit": "chemistry", "name": "تحليل تجربة وهمي", "code": "ZZTRY", "tube": "أنبوبة", "request_names": ""}'); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    select (e->>'id') into t from jsonb_array_elements(j->'tests') e where e->>'code' = 'ZZTRY';
    at := 'ranges'; j := pg_temp.do_('boss2', 'lab_rad_ranges', 'analyte', jsonb_build_object('test_id', t, 'name', 'مؤشر تجربة', 'kind', 'number', 'unit', 'و')); if j ? '_error' then raise exception '%', j->>'_error'; end if; an := j->'analytes'->0->>'id';
    j := pg_temp.do_('boss2', 'lab_rad_ranges', 'range', jsonb_build_object('test_id', t, 'analyte_id', an, 'sex', 'any', 'from', '1', 'from_unit', 'year', 'to', '120', 'to_unit', 'year', 'low', '10', 'high', '20', 'crit_low', '5', 'crit_high', '40')); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    o := jsonb_build_object('test_ids', jsonb_build_array(t), 'source', 'emergency', 'payer', 'cash', 'doctor', 'د. تجربة', 'age_value', '', 'age_unit', '', 'sex', '');
    at := 'age'; j := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.kid'), 'age_value', '42', 'age_unit', 'year', 'sex', 'male'));
  res := res || jsonb_build_array(jsonb_build_array('another patient''s age is refused until it is confirmed', coalesce(j->>'_error' like '%غير المسجل في ملف المريض%', false), left(coalesce(j->>'_error', 'accepted'), 300)));
    j := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.kid')));
  res := res || jsonb_build_array(jsonb_build_array('an empty age and sex come from the patient''s file', coalesce((select age_value = 8 and age_unit = 'year' and sex = 'male' from lab_rad.orders where patient_id = pg_temp.v('p.kid')), false), left(coalesce(j->>'_error', 'recorded'), 300)));
    at := 'values';
    for x in select * from (values ('none', ''), ('baby', '5')) q(k, d) loop
      j := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.' || x.k)) || case when x.d = '' then '{}'::jsonb else jsonb_build_object('age_value', x.d, 'age_unit', 'day', 'sex', 'female') end); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    end loop;
    for x in select id from lab_rad.orders where test_id::text = t loop
      perform pg_temp.do_('tech', 'lab_rad_sample_act', 'collect', jsonb_build_object('id', x.id)); perform pg_temp.do_('tech', 'lab_rad_sample_act', 'receive', jsonb_build_object('id', x.id, 'code', (select code from lab_rad.samples where order_id = x.id)));
    end loop;
    ent := jsonb_build_object('by_hand', true, 'values', jsonb_build_array(jsonb_build_object('analyte_id', an::int, 'value', '85'))); select id into i1 from lab_rad.orders where patient_id = pg_temp.v('p.none'); select id into i2 from lab_rad.orders where patient_id = pg_temp.v('p.baby');
    j := pg_temp.do_('tech', 'lab_rad_result_act', 'enter', ent || jsonb_build_object('id', i1));
  res := res || jsonb_build_array(jsonb_build_array('a value waits for the patient''s age and sex', coalesce(j->>'_error' like '%سن المريض%' and not exists (select 1 from lab_rad.results where order_id = i1), false), left(coalesce(j->>'_error', 'accepted'), 300)));
    perform pg_temp.do_('tech', 'lab_rad_result_act', 'age', jsonb_build_object('id', i1, 'age_value', '30', 'age_unit', 'year', 'sex', 'male')); j := pg_temp.do_('tech', 'lab_rad_result_act', 'enter', ent || jsonb_build_object('id', i1));
  res := res || jsonb_build_array(jsonb_build_array('with the age written, the same value is critical', coalesce((select v.flag from lab_rad.result_values v join lab_rad.results r on r.id = v.result_id where r.order_id = i1) = 'critical', false), left(coalesce(j->>'_error', 'entered'), 300)));
    at := 'note'; j := pg_temp.do_('tech', 'lab_rad_result_act', 'enter', ent || jsonb_build_object('id', i2)); if j ? '_error' then raise exception '%', j->>'_error'; end if; select id into i3 from lab_rad.results where order_id = i2;
    update lab_rad.settings set range_note_on = true where branch_id = z; j := pg_temp.do_('boss2', 'lab_rad_result_act', 'approve', jsonb_build_object('result_id', i3)); update lab_rad.settings set range_note_on = false where branch_id = z; k := pg_temp.do_('boss2', 'lab_rad_result_act', 'approve', jsonb_build_object('result_id', i3));
  res := res || jsonb_build_array(jsonb_build_array('no range for this age: approved as today; a note is asked for only when the laboratory chose it', coalesce(j->>'_error' like '%لا يوجد مدى مرجعي%' and not k ? '_error', false), left(coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'approved'), 300)));
    at := 'inside'; perform pg_temp.admit('bed', interval '2 hours', 'stay', 'insurance'); j := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.bed'), 'source', 'clinics'));
  res := res || jsonb_build_array(jsonb_build_array('a patient on a bed: the test is recorded inside, with the payer of his stay', coalesce((select source = 'inpatient' and payer = 'insurance' from lab_rad.orders where patient_id = pg_temp.v('p.bed')), false), left(coalesce(j->>'_error', 'recorded'), 300)));
    j := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.kid'), 'source', 'inpatient')); k := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.kid'), 'source', 'clinics'));
  res := res || jsonb_build_array(jsonb_build_array('«الداخلي» for somebody who is on no bed is refused; the clinics go on', coalesce(j->>'_error' like '%ليس على سرير%' and not k ? '_error', false), left(coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'recorded'), 300)));
    at := 'outside'; update lab_rad.settings set lab_mode = 'outside', outside_lab = 'معمل خارجي وهمي' where branch_id = z; j := pg_temp.do_('tech', 'lab_rad_sample_act', 'order', o || jsonb_build_object('patient_id', pg_temp.v('p.none'), 'source', 'emergency')); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    select id into i1 from lab_rad.orders where patient_id = pg_temp.v('p.none') and route = 'outside'; insert into public.patient_files(patient_id, category, file_name, mime_type, drive_file_id, checksum) values (pg_temp.v('p.none'), 'lab_result', 'تجربة.pdf', 'application/pdf', 'zz-try-' || gen_random_uuid(), 'zz-try-' || gen_random_uuid()) returning id into f;
    perform pg_temp.do_('tech', 'lab_rad_sample_act', 'collect', jsonb_build_object('id', i1)); j := pg_temp.do_('tech', 'lab_rad_outside_act', 'send', jsonb_build_object('id', i1, 'carrier', 'مندوب وهمي')); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    j := pg_temp.do_('tech', 'lab_rad_outside_act', 'arrive', jsonb_build_object('id', i1, 'file_id', f, 'critical', false)); if j ? '_error' then raise exception '%', j->>'_error'; end if;
    begin delete from lab_rad.outside_arrivals where order_id = i1; s := 'deleted'; exception when others then s := sqlerrm; end; j := pg_temp.do_('boss2', 'lab_rad_outside_act', 'return', jsonb_build_object('id', i1, 'reason', 'ملف غير صحيح'));
  res := res || jsonb_build_array(jsonb_build_array('a wrong paper goes back before its approval, with its copy kept; nobody deletes one by hand', coalesce(s like '%لا يُحذف%' and not j ? '_error' and (select status from lab_rad.orders where id = i1) = 'started' and (select reason from lab_rad.outside_returns where order_id = i1) = 'ملف غير صحيح' and exists (select 1 from public.patient_files where id = f), false), left(coalesce(j->>'_error', s), 300)));
    raise exception using errcode = 'ZZ001';   -- everything of the trial goes back here; the answers stay
  exception when sqlstate 'ZZ001' then null;
    when others then get stacked diagnostics s = pg_exception_context; res := res || jsonb_build_array(jsonb_build_array('STOPPED at ' || at, false, left(sqlerrm || ' | ' || s, 500)));
  end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  insert into _r(step, ok, detail) select e->>0, (e->>1)::boolean, e->>2 from jsonb_array_elements(res) e;
end $t$;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^lab_rad\.make_orders$',
       $a$v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb;$a$,
       $b$v_req uuid := nullif(p->>'request_id', '')::uuid; v_kind text; labels jsonb; v_stay inpatient.stays;$b$),
      (2, '^lab_rad\.make_orders$',
       $a$  v_age := lab_rad.num(p->>'age_value',$a$,
       $b$  -- a patient on a bed: his order belongs to his stay, with its payer
  select * into v_stay from inpatient.stays where branch_id = p_branch and patient_id = pat.id and ended_at is null order by started_at desc limit 1;
  if found then p := p || jsonb_build_object('source', case when p->>'source' = 'clinics' then 'inpatient' else p->>'source' end, 'payer', v_stay.payer);
  elsif p->>'source' = 'inpatient' and exists (select 1 from inpatient.settings where branch_id = p_branch and inpatient_on) then raise exception 'المريض ليس على سرير الآن. اختر «العيادات» أو «الطوارئ»'; end if;
  v_age := lab_rad.num(p->>'age_value',$b$),
      (3, '^public\.lab_rad_patients$',
       $a$'age', x.age, 'sex', x.gender)$a$,
       $b$'age', x.age, 'sex', x.gender, 'inside', (select jsonb_build_object('place', hospital.stay_bed(y.id), 'payer', y.payer) from inpatient.stays y where y.branch_id = p_branch and y.patient_id = x.id and y.ended_at is null order by y.started_at desc limit 1))$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';

do $$ begin if exists (select 1 from lab_rad.outside_returns) then raise exception 'توجد نتائج خارجية أُرجعت. لا رجوع مع بقاء سجلها'; end if; end $$;
drop trigger frozen on lab_rad.outside_arrivals;
create trigger frozen before update or delete on lab_rad.outside_arrivals for each row execute function lab_rad.frozen();
drop function lab_rad.arrival_frozen();

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.lab_rad_outside_act$',
       $a$case when p_action = 'approve' then 'sign' else 'sample' end, 'lab_on')$a$,
       $b$case p_action when 'approve' then 'sign' when 'return' then 'view' else 'sample' end, 'lab_on')$b$),
      (2, '^public\.lab_rad_outside_act$',
       $a$  elsif p_action = 'approve' then
$a$,
       $b$  elsif p_action = 'return' then
    if o.status <> 'reported' then raise exception 'النتيجة لم تصل بعد'; end if;
    if exists (select 1 from lab_rad.outside_approvals where order_id = o.id) then raise exception 'اعتُمدت النتيجة ولا تُرجع'; end if;
    if not lab_rad.may(p_branch, 'sign') and not exists (select 1 from lab_rad.outside_arrivals where order_id = o.id and added_by = me) then raise exception 'يرجعها مدير المعمل أو نائبه، أو من سجّل وصولها' using errcode = '42501'; end if;
    if length(btrim(coalesce(p->>'reason', ''))) < 3 then raise exception 'اكتب سبب الإرجاع'; end if;
    insert into lab_rad.outside_returns(branch_id, order_id, arrival, arrived_at, reason, returned_by) select branch_id, order_id, to_jsonb(a), a.added_at, left(btrim(p->>'reason'), 500), me from lab_rad.outside_arrivals a where a.order_id = o.id;
    delete from lab_rad.order_files f using lab_rad.outside_arrivals a where a.order_id = o.id and f.order_id = o.id and f.file_id = a.file_id;
    delete from lab_rad.outside_arrivals where order_id = o.id;
    update lab_rad.orders set status = 'started' where id = o.id; perform lab_rad.log(p_branch, me, 'outside_returned', o.id::text, null, null, p->>'reason');
  elsif p_action = 'approve' then
$b$),
      (3, '^lab_rad\.outside_view$',
       $a$      'approved', (select jsonb_build_object('at', y.approved_at,$a$,
       $b$      'returned', (select jsonb_build_object('at', r.returned_at, 'by', lab_rad.who(r.returned_by), 'reason', r.reason) from lab_rad.outside_returns r where r.order_id = o.id and o.status = 'started' order by r.id desc limit 1),
      'approved', (select jsonb_build_object('at', y.approved_at,$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop table lab_rad.outside_returns;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^lab_rad\.make_orders$',
       $a$elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
$a$,
       $b$elsif v_unit is null or v_unit not in ('day', 'month', 'year') then raise exception 'اختر وحدة السن'; end if;
  -- 20270104430000: empty = as in his file; different from his file = confirmed by the one who typed it
  if v_age is null and pat.age is not null then v_age := pat.age; v_unit := 'year'; end if;
  if v_sex is null and pat.gender in ('male', 'female') then v_sex := pat.gender; end if;
  if (p->>'age_ok') is distinct from 'true' and (abs(lab_rad.days(v_age, v_unit) / 365.25 - pat.age) > 1 or v_sex <> pat.gender) then
    raise exception 'السن أو النوع المكتوب غير المسجل في ملف المريض. راجع المريض، أو أكّد أن المكتوب هو الصحيح'; end if;
$b$),
      (2, '^public\.lab_rad_result_act$',
       $a$        g := lab_rad.fit(a.id, o); m := substring(v from '^[<>]');$a$,
       $b$        g := lab_rad.fit(a.id, o);
        if g.id is null and (o.age_value is null or o.sex is null) and exists (select 1 from lab_rad.ranges z where z.analyte_id = a.id and z.ended_at is null) then
          raise exception 'اكتب سن المريض ونوعه أولًا من «تصحيح السن أو النوع»، ولو كان السن تقديريًا. حدود «%» تختلف بهما', a.name; end if;
        m := substring(v from '^[<>]');$b$),
      (3, '^public\.lab_rad_result_act$',
       $a$أرجع النتيجة للفني لحفظها من جديد', m; end if;
$a$,
       $b$أرجع النتيجة للفني لحفظها من جديد', m; end if;
      select string_agg(q.name, '، ') into m from lab_rad.result_values z join lab_rad.analytes q on q.id = z.analyte_id where z.result_id = r.id and z.flag = 'none' and exists (select 1 from lab_rad.ranges k where k.analyte_id = q.id and k.ended_at is null);
      if m is not null and (o.age_value is null or o.sex is null) then raise exception 'سن المريض أو نوعه غير مكتوب، فلم تُقارن القيمة بأي حد: %. أرجع النتيجة للفني', m; end if;
      if m is not null and (select range_note_on from lab_rad.settings where branch_id = p_branch) and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'لا يوجد مدى مرجعي لسن المريض أو نوعه: %. راجع القيمة واكتب ملاحظة قبل الاعتماد', m; end if;
$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';
alter table case_file.branches drop column receipt_second, drop column day_case_stay;
alter table lab_rad.settings drop column range_note_on;
delete from hospital.setting_history where key in ('kitchen_allergy_doctor', 'op_both_reason');
delete from hospital.settings where key in ('kitchen_allergy_doctor', 'op_both_reason');
delete from hospital.setting_keys where key in ('kitchen_allergy_doctor', 'op_both_reason');
-- <<< rollback <<<
select pg_temp.say('the rollbacks give back every function, column, trigger, check and grant', not exists ((select * from _shape except select * from pg_temp.shape()) union all (select * from pg_temp.shape() except select * from _shape)), (select count(*) || ' objects' from _shape));
select lpad(n::text, 2, '0') as n, case when ok then 'PASS' else 'FAIL' end as result, step, detail from _r order by _r.n;
rollback;
