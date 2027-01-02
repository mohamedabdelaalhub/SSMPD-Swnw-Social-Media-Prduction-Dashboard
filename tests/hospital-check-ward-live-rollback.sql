-- LIVE dry-run of the ward and operating-room files of the hospital's check: 20270104425000 (choices, all off), 435000 (kitchen), 440000, 445000, 450000, 495000 (operations),
-- 460000, 465000 (the end of a stay, a death), 505000 (a bed is ready after its cleaning), and their rollbacks. ONE transaction ending in ROLLBACK: nothing is kept. Invented people only.
-- Run BEFORE any of the files 20270104425000-505000 is applied. Expected: 15 rows, all PASS.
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

do $$ begin if to_regprocedure('hospital.diet_alert(text, text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

-- what must be seen before anything is given to the patient ('' = nothing is written). «لا يوجد» typed in the box is nothing
create function hospital.diet_alert(p_allergy text, p_forbidden text) returns text language sql immutable set search_path = pg_catalog as $$
  select concat_ws(' · ', 'حساسية: ' || a.v, 'ممنوع: ' || f.v) from (select nullif(regexp_replace(btrim(coalesce(p_allergy, '')), '^(لا|لا يوجد|لا توجد|مفيش|لايوجد|none|no|nil|-|\.)$', '', 'i'), '') v) a,
    (select nullif(regexp_replace(btrim(coalesce(p_forbidden, '')), '^(لا|لا يوجد|لا توجد|مفيش|لايوجد|none|no|nil|-|\.)$', '', 'i'), '') v) f $$;
-- the diet that was in force at a moment is not the one of now: its kind, its allergy or its forbidden food
create function hospital.diet_changed(p_stay uuid, p_at timestamptz) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select (d.diet, d.allergy, d.forbidden) is distinct from (n.diet, n.allergy, n.forbidden) from hospital.diet_orders d, hospital.diet_now(p_stay) n where d.stay_id = p_stay and d.doctor_at <= p_at order by d.id desc limit 1), false) $$;
-- in the operating room or in the recovery now
create function hospital.in_theatre(p_stay uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from hospital.operations o where o.stay_id = p_stay and o.in_at is not null and o.back_at is null and o.cancelled_at is null) $$;
revoke all on function hospital.diet_alert(text, text), hospital.diet_changed(uuid, timestamptz), hospital.in_theatre(uuid) from public, anon, authenticated;
-- grant-decision: hospital.diet_alert
-- grant-decision: hospital.diet_changed
-- grant-decision: hospital.in_theatre

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.order_conflict$',
       $a$when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي' else '' end$a$,
       $b$when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي'
      when hospital.diet_alert(o.allergy, o.forbidden) <> '' and (select hospital.setting(y.branch_id, 'kitchen_allergy_doctor') = 'true' from inpatient.stays y where y.id = p_stay) then 'حساسية أو ممنوع مسجل' else '' end$b$),
      (2, '^hospital\.order_conflict$',
       $a$when o.timing = 'theatre' then 'المريض بالعمليات'$a$,
       $b$when o.timing = 'theatre' or hospital.in_theatre(p_stay) then 'المريض بالعمليات'$b$),
      (3, '^hospital\.kitchen_board$',
       $a$'note', coalesce(k.note, ''),
$a$,
       $b$'note', coalesce(k.note, ''), 'inside', hospital.in_theatre(s.stay_id),
        'operation', (select min(z.starts_at) from hospital.operations z where z.stay_id = s.stay_id and z.in_at is null and z.cancelled_at is null and z.starts_at between now() - interval '3 hours' and now() + interval '24 hours'),
$b$),
      (4, '^hospital\.kitchen_board$',
       $a$and (hospital.diet_now(x.stay_id)).diet is distinct from x.diet)$a$,
       $b$and ((hospital.diet_now(x.stay_id)).diet is distinct from x.diet or hospital.diet_changed(x.stay_id, h.approved_at)))$b$),
      (5, '^public\.hospital_kitchen_act$',
       $a$to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.diet is distinct from x.diet then$a$,
       $b$to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.timing = 'theatre' or hospital.in_theatre(x.stay_id) then raise exception 'المريض بالعمليات. لا تُسلَّم وجبته قبل عودته وتعديل مواعيده'; end if;
        if x.state = 'postponed' and not (x.reason = 'fasting' and d.timing = 'fasting') then raise exception 'الوجبة مؤجلة. حدِّث أمر الوجبة، أو غيّر حالتها أولًا'; end if;
        if d.diet is distinct from x.diet or hospital.diet_changed(x.stay_id, h.approved_at) then$b$),
      (6, '^public\.hospital_kitchen_act$',
       $a$      if o.who = 'patient' and o.doctor_by is null and hospital.order_conflict(o.stay_id, o.item_id) <> '' then raise exception 'تغيّر النظام الغذائي بعد الطلب. اسأل الطبيب أو سجّل طلبًا جديدًا'; end if;$a$,
       $b$      t := case when o.who = 'patient' then hospital.order_conflict(o.stay_id, o.item_id) else '' end; d := hospital.diet_now(o.stay_id);
      if t <> '' and hospital.in_theatre(o.stay_id) then raise exception 'المريض بالعمليات. لا يُسلَّم الطلب قبل عودته'; end if;
      -- the doctor's approval is of the diet he saw, not of one written after it
      if t <> '' and (o.doctor_by is null or d.doctor_at > o.doctor_at) then raise exception 'تغيّر النظام الغذائي بعد الطلب (%). ارفض الطلب وسجّل طلبًا جديدًا ليراه الطبيب', t; end if;$b$)) v(k, f, a, b) order by k loop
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

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l,$a$,
       $b$      -- 20270104440000: what was signed or prepared for another operation, surgeon or anaesthesia does not cover this one
      w := '[]';
      if (l->>'guide')::int <> o.guide_id or l->>'surgeon' <> o.surgeon then w := w || '["surgery"]'; end if;
      if (l->>'guide')::int <> o.guide_id or l->>'anaesthetist' <> o.anaesthetist or l->>'anaesthesia' <> o.anaesthesia then w := w || '["anaesthesia"]'; end if;
      if w <> '[]' then
        update hospital.op_forms set replaced_at = now() where op_id = o.id and replaced_at is null and w ? kind;
        update hospital.op_ready set done_at = null, by_id = null, note = left(concat_ws(' · ', nullif(note, ''), 'تم قبل تغيير الحجز'), 200) where op_id = o.id and done_at is not null;
        update hospital.op_waivers set step = 'old:' || id || ':' || step, label = label || ' · قبل تغيير الحجز' where op_id = o.id and (step like 'r:%' or step like 'f:%' and w ? substr(step, 3));
        perform hospital.notify(p_branch, 'operations', 'theatre_nurse', 'تغيّر حجز عملية: أعد التجهيز والإقرار', o.no || ' · ' || o.name);
        l := l || jsonb_build_object('retired', w);
      end if;
      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l,$b$),
      (2, '^public\.hospital_operations_act$',
       $a$  elsif p_action = 'team_end' then
$a$,
       $b$  elsif p_action = 'team_end' then
    select t2.role, t2.name into k, m from hospital.op_team t2 where t2.id = nullif(p->>'id', '')::bigint and t2.op_id = o.id and t2.ended_at is null;
    if k in ('surgeon', 'anaesthetist') then
      if o.in_at is null and m = (case k when 'surgeon' then o.surgeon else o.anaesthetist end) then raise exception '% يتغيّر من «تعديل الحجز»، لأن الإقرار باسمه', case k when 'surgeon' then 'الجراح' else 'طبيب التخدير' end; end if;
      if not exists (select 1 from hospital.op_team z where z.op_id = o.id and z.role = k and z.ended_at is null and z.id <> (p->>'id')::bigint) then raise exception 'لا تبقى العملية دون %. أضف الآخر أولًا', case k when 'surgeon' then 'جراح' else 'طبيب تخدير' end; end if;
    end if;
$b$),
      (3, '^hospital\.op_close_missing$',
       $a$    union all select 2, 'وقت العودة إلى القسم'$a$,
       $b$    union all select 1, 'اسم ' || k.t || ' في الفريق' from (values ('surgeon', 'الجراح'), ('anaesthetist', 'طبيب التخدير')) k(r, t) where not exists (select 1 from hospital.op_team z where z.op_id = p_op and z.role = k.r and z.ended_at is null)
    union all select 2, 'وقت العودة إلى القسم'$b$)) v(k, f, a, b) order by k loop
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

do $$ begin if to_regprocedure('hospital.room_dirty(uuid, integer)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

-- what the operating room still waits for: the operation or the request, so a reason given for one never covers the next. null = clean
create function hospital.room_dirty(p_branch uuid, p_room integer) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select z.id::text from (select o.* from hospital.operations o where o.branch_id = p_branch and o.room_id = p_room and o.left_at is not null order by o.left_at desc limit 1) z
      where hospital.op_clean((select o from hospital.operations o where o.id = z.id)) <> 'clean' and not exists (select 1 from hospital.clean_jobs j where j.branch_id = p_branch and j.place_key = 'b:' || p_room and j.done_at > z.left_at)),
    (select j.id::text from hospital.clean_jobs j where j.branch_id = p_branch and j.place_key = 'b:' || p_room and j.done_at is null order by j.asked_at limit 1)) $$;
revoke all on function hospital.room_dirty(uuid, integer) from public, anon, authenticated;
-- grant-decision: hospital.room_dirty

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.op_open_steps$',
       $a$and i.payer_state <> 'approved' and i.dropped_at is null) x order by$a$,
       $b$and i.payer_state <> 'approved' and i.dropped_at is null
    union all select 'c:' || d.v, 'تنظيف غرفة العمليات', 3, 0 from hospital.operations o cross join lateral (select hospital.room_dirty(o.branch_id, o.room_id) v) d where o.id = p_op and o.in_at is null and o.cancelled_at is null and o.starts_at < now() + interval '2 hours' and d.v is not null) x order by$b$),
      (2, '^public\.hospital_operations_act$',
       $a$      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
$a$,
       $b$      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
      m := hospital.room_dirty(p_branch, o.room_id);
      if m is not null and not exists (select 1 from hospital.op_waivers z where z.op_id = o.id and z.step = 'c:' || m) then raise exception 'لا يدخل المريض الغرفة قبل: تنظيف غرفة العمليات'; end if;
$b$),
      (3, '^public\.hospital_operations_act$',
       $a$    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null$a$,
       $b$    -- the operation that is running may pass its time: the room is not free before it is expected to end, and never now
    select greatest(least(z.ends_at, z.in_at + make_interval(mins => z.minutes)), now() + interval '15 minutes') into nxt from hospital.operations z where z.branch_id = p_branch and z.room_id = (p->>'room')::int and z.in_at is not null and z.left_at is null and z.id is distinct from o.id;
    if found and at_ < nxt then raise exception 'الغرفة فيها مريض الآن، والمتوقع بعد %', inpatient.hm(nxt) using errcode = '23P01'; end if;
    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null$b$),
      (4, '^public\.hospital_housekeeping_act$',
       $a$    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$a$,
       $b$    if p_action in ('start', 'done') and x.kind in ('after_case', 'theatre_prep') and exists (select 1 from hospital.operations z where z.branch_id = p_branch and 'b:' || z.room_id = x.place_key and z.in_at is not null and z.left_at is null) then
      raise exception 'المريض داخل الغرفة الآن. يبدأ التعقيم وينتهي بعد خروجه'; end if;
    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$b$)) v(k, f, a, b) order by k loop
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

do $$ begin if exists (select 1 from information_schema.columns where table_schema = 'hospital' and table_name = 'operations' and column_name = 'aborted_at') then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
alter table hospital.operations add column aborted_at timestamptz check (aborted_at >= in_at), add column aborted_by uuid references public.admins(id), add column abort_reason text not null default '' check (length(abort_reason) <= 300), add column abort_sig text;
alter table hospital.operations add constraint operations_aborted check ((aborted_at is null) = (aborted_by is null) and (aborted_at is null or (incision_at is null and length(btrim(abort_reason)) >= 5 and abort_sig is not null)));
do $c$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'hospital.operations'::regclass and contype = 'c' and pg_get_constraintdef(oid) = 'CHECK (((end_at IS NULL) OR (incision_at IS NOT NULL)))';
  if c is null then raise exception 'شرط الأوقات في العمليات غير متوقع — لم يُطبَّق أي شيء'; end if;
  execute format('alter table hospital.operations drop constraint %I', c);
  execute format('alter table hospital.operations add constraint %I check (end_at is null or incision_at is not null or aborted_at is not null)', c);
end $c$;

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$    when p_action = 'payer' then array['theatre_approvals']
$a$,
       $b$    when p_action = 'payer' then array['theatre_approvals']
    when p_action = 'abort' then array['theatre_surgeon', 'theatre_anaesthetist', 'theatre_manager']
$b$),
      (2, '^public\.hospital_operations_act$',
       $a$    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
$a$,
       $b$    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
    if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ'; end if;
$b$),
      (3, '^public\.hospital_operations_act$',
       $a$    elsif k in ('anaesthesia', 'incision') then
$a$,
       $b$    elsif k in ('anaesthesia', 'incision') then
      if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ'; end if;
$b$),
      (4, '^public\.hospital_operations_act$',
       $a$      if not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then$a$,
       $b$      if o.aborted_at is null and not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then$b$),
      (5, '^public\.hospital_operations_act$',
       $a$  elsif p_action = 'cleaned' then
    if o.left_at$a$,
       $b$  elsif p_action = 'abort' then                                                -- inside the room and nothing was cut: the case ends here, with the reason
    if o.in_at is null then raise exception 'المريض لم يدخل الغرفة. استخدم «إلغاء الحجز»'; end if;
    if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ من قبل'; end if;
    if o.incision_at is not null then raise exception 'تم الشق الجراحي. سجّل انتهاء العملية بخطواتها'; end if;
    q := hospital.need(p->>'reason', 5, 300, 'اكتب سبب عدم إجراء العملية'); k := hospital.sig(p->>'sig'); m := coalesce(p->>'next', '');
    if not (m ~ '^b:\d{1,9}$' and exists (select 1 from inpatient.beds z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.kind = 'recovery' and z.active)) and not (m ~ '^u:\d{1,9}$' and exists (select 1 from inpatient.units z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.counted))
      then raise exception 'اختر إلى أين ينتقل المريض'; end if;
    prev := coalesce(o.anaesthesia_at, o.in_at); at_ := case when nullif(p->>'at', '') is null then now() else inpatient.at(p->>'at') end;
    if at_ > now() then raise exception 'الوقت لم يأتِ بعد'; end if;
    if at_ < date_trunc('minute', prev) then raise exception 'الوقت قبل آخر خطوة مسجلة'; end if;
    at_ := greatest(at_, prev);
    update hospital.operations set aborted_at = at_, aborted_by = me, abort_reason = q, abort_sig = k, end_at = at_, next_bed = case when m like 'b:%' then substr(m, 3)::int end, next_unit = case when m like 'u:%' then substr(m, 3)::int end where id = o.id;
    perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'لم تُجرَ العملية', o.no || ' · ' || q, true);
  elsif p_action = 'cleaned' then
    if o.left_at$b$),
      (6, '^hospital\.op_close_missing$',
       $a$where o.id = p_op and (select count(*) from hospital.op_stages s$a$,
       $b$where o.id = p_op and o.aborted_at is null and (select count(*) from hospital.op_stages s$b$),
      (7, '^hospital\.op_close_missing$',
       $a$from hospital.op_open_steps(p_op) s where not ($a$,
       $b$from hospital.op_open_steps(p_op) s where not exists (select 1 from hospital.operations z where z.id = p_op and z.aborted_at is not null) and not ($b$),
      (8, '^hospital\.op_close_missing$',
       $a$and i.kind <> 'kit' and i.signed_at is null$a$,
       $b$and i.kind <> 'kit' and i.signed_at is null and (i.used is distinct from 0 or not exists (select 1 from hospital.operations z where z.id = p_op and z.aborted_at is not null))$b$),
      (9, '^hospital\.operation_account$',
       $a$'فتح غرفة العمليات · ' || o.category item$a$,
       $b$'فتح غرفة العمليات · ' || o.category || case when o.aborted_at is not null then ' · لم تُجرَ العملية' else '' end item$b$),
      (10, '^hospital\.operation_account$',
       $a$select 3, t.id, 'team:' || t.id, t.role, t.name, 1$a$,
       $b$select 3, t.id, 'team:' || t.id, t.role, t.name || case when o.aborted_at is not null then ' · لم تُجرَ العملية' else '' end, 1$b$),
      (11, '^hospital\.op_json$',
       $a$'returned_at', o.returned_at,
$a$,
       $b$'returned_at', o.returned_at, 'aborted_at', o.aborted_at, 'abort_reason', o.abort_reason, 'aborted_by', hospital.who(o.aborted_by),
$b$),
      (12, '^hospital\.operations_board$',
       $a$'left_at', o.left_at, 'closed_at', o.closed_at,
$a$,
       $b$'left_at', o.left_at, 'closed_at', o.closed_at, 'aborted', o.aborted_at is not null,
$b$),
      (13, '^public\.lab_rad_exam_act$',
       $a$elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting']);$a$,
       $b$elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting', 'started']);$b$)) v(k, f, a, b) order by k loop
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

do $$ begin if to_regprocedure('hospital.stay_ended()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

-- a meal that will not be delivered any more: the row stays, with its reason; no list and no count reads it
do $c$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'hospital.meal_lines'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%postponed%' and pg_get_constraintdef(oid) like '%waiting%';
  if c is null then raise exception 'شرط حالة الوجبة غير متوقع — لم يُطبَّق أي شيء'; end if;
  execute format('alter table hospital.meal_lines drop constraint %I', c);
  alter table hospital.meal_lines add constraint meal_lines_state_check check (state in ('waiting', 'delivered', 'postponed', 'cancelled'));
end $c$;
do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.kitchen_board$',
       $a$where h.branch_id = p_branch and h.day = today and h.meal = m))) from unnest($a$,
       $b$where h.branch_id = p_branch and h.day = today and h.meal = m and x.state <> 'cancelled'))) from unnest($b$),
      (2, '^public\.hospital_kitchen_act$',
       $a$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state <> 'delivered' and ($a$,
       $b$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state not in ('delivered', 'cancelled') and ($b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$    if not found then raise exception 'الوجبة غير موجودة'; end if;
$a$,
       $b$    if not found then raise exception 'الوجبة غير موجودة'; end if;
    if x.state = 'cancelled' then raise exception 'أُلغيت الوجبة: %', x.note; end if;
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

create function hospital.stay_ended() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); why constant text := 'انتهت إقامة المريض'; r record; who_ text := (select full_name from public.patients where id = new.patient_id);
begin
  for r in select o.* from hospital.operations o where o.stay_id = new.id and o.in_at is null and o.cancelled_at is null for update loop
    update hospital.operations set cancelled_at = now(), cancelled_by = coalesce(me, r.created_by), cancel_reason = why where id = r.id;
    perform hospital.notify(new.branch_id, 'operations', 'theatre_manager', 'إلغاء عملية: ' || why, r.no || ' · ' || inpatient.hm(r.starts_at));
    perform hospital.log(new.branch_id, 'operations', me, 'cancelled', r.id::text, null, null, why);
  end loop;
  for r in select o.*, exists (select 1 from hospital.charges c where c.service = 'kitchen' and c.source = o.id::text and c.paid_at is not null) paid from hospital.hotel_orders o where o.stay_id = new.id and o.state in ('doctor', 'open') for update of o loop
    if r.paid then perform hospital.notify(new.branch_id, 'kitchen', 'hotel_accounts', 'طلب مسدد لم يُسلَّم والمريض خرج', r.name || ' · ' || r.place || ' · ' || who_, true); continue; end if;
    update hospital.hotel_orders set state = 'cancelled', close_note = why where id = r.id;
    update hospital.charges set cancelled_at = now() where service = 'kitchen' and source = r.id::text and cancelled_at is null;
    perform hospital.log(new.branch_id, 'kitchen', me, 'order_cancel', r.id::text, null, jsonb_build_object('name', r.name), why);
  end loop;
  update hospital.meal_lines l set state = 'cancelled', reason = null, note = left(concat_ws(' · ', nullif(l.note, ''), why), 500) from hospital.meal_sheets h where h.id = l.sheet_id and h.day >= hospital.day(now()) and l.stay_id = new.id and l.state in ('waiting', 'postponed');
  for r in select o.id, o.status, o.created_by from lab_rad.orders o where o.branch_id = new.branch_id and o.patient_id = new.patient_id and o.source <> 'clinics' and o.status in ('waiting', 'rejected') and o.created_at >= new.started_at for update loop
    update lab_rad.orders set status = 'closed', close_reason = why where id = r.id;
    perform lab_rad.log(new.branch_id, coalesce(me, r.created_by), 'order_closed', r.id::text, jsonb_build_object('status', r.status), null, why);
  end loop;
  return null;
end $$;
revoke all on function hospital.stay_ended() from public, anon, authenticated;
-- grant-decision: hospital.stay_ended
create trigger stay_ended after update of ended_at on inpatient.stays for each row when (old.ended_at is null and new.ended_at is not null) execute function hospital.stay_ended();
-- <<< body <<<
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
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
$a$,
       $b$then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
    -- the surgeon or the anaesthetist is in another operation then: only with a reason
    select string_agg(distinct q.who || ' ' || q.name || ' له ' || z.no || ' من ' || inpatient.hm(z.starts_at) || ' إلى ' || inpatient.hm(z.ends_at), '، ') into m
      from (values ('الجراح', btrim(p->>'surgeon')), ('طبيب التخدير', btrim(p->>'anaesthetist'))) q(who, name) join hospital.operations z on z.branch_id = p_branch and z.cancelled_at is null and z.left_at is null and z.id is distinct from o.id
        and q.name in (btrim(z.surgeon), btrim(z.anaesthetist)) and tstzrange(z.starts_at, z.ends_at) && tstzrange(at_, at_ + make_interval(mins => n));
    if m is not null and hospital.setting(p_branch, 'op_both_reason') = 'true' and length(btrim(coalesce(p->>'both', ''))) < 3 then raise exception '%. غيّر الموعد، أو اكتب سبب الجمع بين العمليتين', m; end if;
$b$),
      (2, '^public\.hospital_operations_act$',
       $a$perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes));$a$,
       $b$perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes), case when m is not null then concat_ws(': ', m, nullif(btrim(p->>'both'), '')) else '' end);$b$),
      (3, '^public\.hospital_operations_act$',
       $a$'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia));
$a$,
       $b$'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia), case when m is not null then concat_ws(': ', m, nullif(btrim(p->>'both'), '')) else '' end);
$b$),
      (4, '^public\.inpatient_act$',
       $a$then raise exception 'المريض موجود على سرير الآن'; end if;
    insert into inpatient.bookings($a$,
       $b$then raise exception 'المريض موجود على سرير الآن'; end if;
    select z.* into b from inpatient.bookings z where z.branch_id = p_branch and z.patient_id = (p->>'patient_id')::uuid and inpatient.live(z) and tstzrange(z.arrive_at, z.until_at) && tstzrange(v_from, v_to) order by z.arrive_at limit 1;
    if found then raise exception 'المريض له حجز قائم على % من % إلى %. ألغِه أولًا أو اختر موعدًا آخر', (select e.name || ' · ' || q.name from inpatient.beds e join inpatient.units q on q.id = e.unit_id where e.id = b.bed_id), inpatient.hm(b.arrive_at), inpatient.hm(b.until_at); end if;
    insert into inpatient.bookings($b$)) v(k, f, a, b) order by k loop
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

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.inpatient_act$',
       $a$    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
$a$,
       $b$    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
    if exists (select 1 from hospital.branches z join hospital.branch_services v on v.branch_id = z.branch_id and v.service = 'housekeeping' and v.is_on where z.branch_id = p_branch and z.support_on) then
      if not exists (select 1 from hospital.clean_jobs j where j.cleaning_id = c.id and j.started_at is not null) then raise exception 'لم يبدأ تنظيف السرير بعد. يبدأه عامل النظافة من شاشة «النظافة»'; end if;
      select string_agg(k, '، ') into t from jsonb_array_elements_text(coalesce(hospital.setting(p_branch, 'deep_steps'), '[]')) k where not exists (select 1 from hospital.clean_jobs j, jsonb_array_elements(j.steps) e where j.cleaning_id = c.id and e->>'step' = k);
      if t is not null then raise exception 'لم تكتمل خطوات التنظيف: %', t; end if;
    end if;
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
declare x record; u uuid; a uuid; z uuid := pg_temp.z(); j jsonb; k jsonb; b jsonb; s text; at text := 'people'; res jsonb := '[]'; home text := current_user; g1 int; g2 int; room int; room2 int; rec int; item int; ln uuid; job uuid; op text; op2 text; t text; bk jsonb; sg text := 'M10 60L40 20L70 80L100 40L130 70'; pic jsonb := jsonb_build_object('mime', 'image/jpeg', 'b64', encode(decode('ffd8ffe0', 'hex') || decode(repeat('07', 400), 'hex'), 'base64'));
begin
  begin
  for x in select * from (values ('boss', 'super_admin', 'مالك تجربة وهمي'), ('office', 'reception', 'مكتب دخول وهمي'), ('nurse', 'nursing', 'ممرض تجربة وهمي'), ('surgeon', 'nursing', 'جراح تجربة وهمي'), ('drug', 'nursing', 'طبيب تخدير وهمي')) q(k, r, nm) loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'hward-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'hward-' || left(u::text, 8) || '@invalid.test', x.nm, x.r, true) returning id into a;
    insert into _v values ('u.' || x.k, u), ('a.' || x.k, a);
  end loop;
  insert into public.admin_branches(admin_id, branch_id) select q.v, z from _v q where q.k like 'a.%' on conflict do nothing;
    at := 'services'; perform pg_temp.patient('one', 'مريض تجربة أول', 30, 'male'), pg_temp.patient('two', 'مريض تجربة ثان', 40, 'male'), pg_temp.patient('late', 'مريض تجربة ثالث', 50, 'male');
    update hospital.branches set support_on = true, setup_mode = true where branch_id = z; update inpatient.settings set inpatient_on = true where branch_id = z;
    insert into hospital.branch_services(branch_id, service, is_on, on_at, changed_by) select z, q, true, now(), pg_temp.v('a.boss') from unnest(array['operations', 'kitchen', 'prices', 'housekeeping', 'mortuary', 'security']) q on conflict (branch_id, service) do update set is_on = true;
    perform pg_temp.duty('office', 'admission_office'), pg_temp.duty('nurse', 'theatre_manager', 'theatre_nurse', 'kitchen_staff', 'cleaner', 'cleaning_requester'), pg_temp.duty('surgeon', 'theatre_surgeon', 'mortuary_worker'), pg_temp.duty('drug', 'theatre_anaesthetist', 'duty_doctor');
    perform pg_temp.admit('one', interval '3 hours'), pg_temp.admit('two', interval '3 hours'), pg_temp.admit('late', interval '3 hours');
    select id into room from inpatient.beds where branch_id = z and kind = 'operating_room' and active order by id limit 1; select id into rec from inpatient.beds where branch_id = z and kind = 'recovery' and active order by id limit 1;
    insert into inpatient.beds(branch_id, unit_id, name, kind, sort) select branch_id, unit_id, 'غرفة تجربة وهمية', kind, 998 from inpatient.beds where id = room returning id into room2;
    at := 'operation'; b := pg_temp.do_('nurse', 'hospital_operations_act', 'guide_save', '{"name": "عملية تجربة وهمية", "category": "متوسطة", "minutes": "60", "kit": []}'); if b ? '_error' then raise exception '%', b->>'_error'; end if; b := pg_temp.do_('nurse', 'hospital_operations_act', 'guide_save', '{"name": "عملية تجربة أخرى", "category": "كبرى", "minutes": "60", "kit": []}'); if b ? '_error' then raise exception '%', b->>'_error'; end if;
    select (q->>'id')::int into g1 from jsonb_array_elements(b->'guide') q where q->>'name' = 'عملية تجربة وهمية'; select (q->>'id')::int into g2 from jsonb_array_elements(b->'guide') q where q->>'name' = 'عملية تجربة أخرى';
    bk := jsonb_build_object('stay', pg_temp.v('s.one'), 'guide', g1, 'room', room, 'starts', pg_temp.local_(now() + interval '1 minute'), 'minutes', '60', 'surgeon', 'د. تجربة أول', 'anaesthetist', 'د. تجربة ثان', 'anaesthesia', 'general');
    j := pg_temp.do_('office', 'hospital_operations_act', 'book', bk); if j ? '_error' then raise exception '%', j->>'_error'; end if; op := j->'op'->>'id';
    for x in select id from hospital.op_ready where op_id::text = op loop perform pg_temp.do_('nurse', 'hospital_operations_act', 'ready', jsonb_build_object('op', op, 'id', x.id, 'ok', true)); end loop;
    foreach s in array array['surgery', 'anaesthesia'] loop j := pg_temp.do_('nurse', 'hospital_operations_act', 'form', jsonb_build_object('op', op, 'kind', s, 'who', 'patient', 'signs', '["patient", "surgeon", "anaesthetist"]'::jsonb, 'picture', pic)); if j ? '_error' then raise exception '%', j->>'_error'; end if; end loop;
    j := pg_temp.do_('office', 'hospital_operations_act', 'book', bk || jsonb_build_object('op', op, 'guide', g2, 'surgeon', 'د. تجربة بديل')); if j ? '_error' then raise exception '%', j->>'_error'; end if;
  res := res || jsonb_build_array(jsonb_build_array('another operation and surgeon: the signed forms and the preparation are asked for again', coalesce((select count(*) from hospital.op_forms where op_id::text = op and replaced_at is null) = 0 and not exists (select 1 from hospital.op_ready where op_id::text = op and done_at is not null), false), left((select count(*) from hospital.op_forms where op_id::text = op)::text || ' old forms kept', 300)));
    k := pg_temp.do_('nurse', 'hospital_operations_act', 'team_end', jsonb_build_object('op', op, 'id', (select id from hospital.op_team where op_id::text = op and role = 'surgeon' and ended_at is null limit 1)));
  res := res || jsonb_build_array(jsonb_build_array('the surgeon is not taken off the team before the room', coalesce(k->>'_error' like '%تعديل الحجز%', false), left(coalesce(k->>'_error', 'removed'), 300)));
    at := 'two rooms'; k := bk || jsonb_build_object('stay', pg_temp.v('s.two'), 'room', room2, 'surgeon', 'د. تجربة بديل', 'anaesthetist', 'د. تجربة رابع');
    insert into hospital.settings(branch_id, key, value, updated_by) values (z, 'op_both_reason', 'true', pg_temp.v('a.boss')) on conflict (branch_id, key) do update set value = 'true'; j := pg_temp.do_('office', 'hospital_operations_act', 'book', k); delete from hospital.settings where branch_id = z and key = 'op_both_reason'; b := pg_temp.do_('office', 'hospital_operations_act', 'book', k);
  res := res || jsonb_build_array(jsonb_build_array('one surgeon in two rooms: booked as today and named in the log; a reason is asked for only when the hospital chose it', coalesce(j->>'_error' like '%سبب الجمع%' and not b ? '_error' and exists (select 1 from hospital.audit where object = b->'op'->>'id' and reason like '%د. تجربة بديل%'), false), left(coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(b->>'_error', 'booked'), 300)));
    op2 := b->'op'->>'id'; perform pg_temp.do_('office', 'hospital_operations_act', 'cancel', jsonb_build_object('op', op2, 'reason', 'سبب تجربة'));
    at := 'dirty room'; for x in select id from hospital.op_ready where op_id::text = op loop perform pg_temp.do_('nurse', 'hospital_operations_act', 'ready', jsonb_build_object('op', op, 'id', x.id, 'ok', true)); end loop;
    foreach s in array array['surgery', 'anaesthesia'] loop perform pg_temp.do_('nurse', 'hospital_operations_act', 'form', jsonb_build_object('op', op, 'kind', s, 'who', 'patient', 'signs', '["patient", "surgeon", "anaesthetist"]'::jsonb, 'picture', pic)); end loop;
    insert into hospital.clean_jobs(branch_id, place_key, place, kind, asked_by) select z, 'b:' || room, 'غرفة تجربة', 'theatre_prep', pg_temp.v('a.nurse') returning id into job;
    j := pg_temp.do_('nurse', 'hospital_operations_act', 'time', jsonb_build_object('op', op, 'step', 'in')); update hospital.clean_jobs set started_at = now(), started_by = pg_temp.v('a.nurse'), done_at = now(), done_by = pg_temp.v('a.nurse') where id = job; k := pg_temp.do_('nurse', 'hospital_operations_act', 'time', jsonb_build_object('op', op, 'step', 'in'));
  res := res || jsonb_build_array(jsonb_build_array('nobody enters a room that waits for its cleaning; then he enters', coalesce(j->>'_error' like '%تنظيف غرفة العمليات%' and not k ? '_error', false), left(coalesce(j->>'_error', 'entered') || ' / ' || coalesce(k->>'_error', 'entered'), 300)));
    execute 'set local session_replication_role = replica'; update hospital.operations set starts_at = now() - interval '90 minutes', ends_at = now() - interval '30 minutes', in_at = now() - interval '85 minutes' where id::text = op; execute 'set local session_replication_role = origin';   -- it runs past its time
    k := pg_temp.do_('office', 'hospital_operations_act', 'book', bk || jsonb_build_object('stay', pg_temp.v('s.two'), 'surgeon', 'د. تجربة خامس', 'anaesthetist', 'د. تجربة رابع', 'starts', pg_temp.local_(now() + interval '2 minutes'), 'minutes', '5'));
  res := res || jsonb_build_array(jsonb_build_array('a room with a patient inside is not free, although his time has passed', coalesce(k->>'_error' like '%فيها مريض الآن%', false), left(coalesce(k->>'_error', 'booked'), 300)));
    at := 'kitchen'; insert into hospital.hotel_items(branch_id, name, kind, unit, diets) values (z, 'صنف تجربة وهمي', 'food', 'قطعة', array['normal']) returning id into item;
    insert into hospital.diet_orders(branch_id, stay_id, diet, allowed, forbidden, allergy, timing, doctor_by, doctor_at) values (z, pg_temp.v('s.one'), 'normal', '', '', '', 'normal', pg_temp.v('a.drug'), now() - interval '2 hours'), (z, pg_temp.v('s.two'), 'normal', '', '', 'حساسية وهمية', 'normal', pg_temp.v('a.drug'), now() - interval '2 hours'), (z, pg_temp.v('s.late'), 'normal', '', '', '', 'normal', pg_temp.v('a.drug'), now() - interval '2 hours');
    s := hospital.order_conflict(pg_temp.v('s.two'), item); insert into hospital.settings(branch_id, key, value, updated_by) values (z, 'kitchen_allergy_doctor', 'true', pg_temp.v('a.boss')) on conflict (branch_id, key) do update set value = 'true'; t := hospital.order_conflict(pg_temp.v('s.two'), item); delete from hospital.settings where branch_id = z and key = 'kitchen_allergy_doctor';
  res := res || jsonb_build_array(jsonb_build_array('an extra order of a patient with an allergy: as today; to the doctor only when the hospital chose it', coalesce(s = '' and t like '%حساسية%', false), left('«' || s || '» / «' || t || '»', 300)));
    b := pg_temp.do_('nurse', 'hospital_kitchen_act', 'sheet', '{"meal": "dinner", "doctors": "0"}'); if b ? '_error' then raise exception '%', b->>'_error'; end if; select l.id into ln from hospital.meal_lines l where l.stay_id = pg_temp.v('s.one') and l.kind = 'patient' order by l.id limit 1; j := pg_temp.do_('nurse', 'hospital_kitchen_act', 'deliver', jsonb_build_object('id', ln));
  res := res || jsonb_build_array(jsonb_build_array('no meal is given to a patient inside the operating room', coalesce(j->>'_error' like '%بالعمليات%', false), left(coalesce(j->>'_error', 'delivered'), 300)));
    insert into hospital.diet_orders(branch_id, stay_id, diet, allowed, forbidden, allergy, timing, doctor_by, doctor_at) values (z, pg_temp.v('s.two'), 'normal', '', '', 'حساسية أخرى', 'normal', pg_temp.v('a.drug'), now() + interval '1 second'); update hospital.meal_sheets set approved_at = now() - interval '1 minute' where branch_id = z;
    select l.id into ln from hospital.meal_lines l where l.stay_id = pg_temp.v('s.two') and l.kind = 'patient' order by l.id limit 1; j := pg_temp.do_('nurse', 'hospital_kitchen_act', 'deliver', jsonb_build_object('id', ln));
  res := res || jsonb_build_array(jsonb_build_array('an allergy written after the order of the meal: refresh first', coalesce(j->>'_error' like '%حدِّث أمر الوجبة%', false), left(coalesce(j->>'_error', 'delivered'), 300)));
    at := 'not done'; j := pg_temp.do_('surgeon', 'hospital_operations_act', 'abort', jsonb_build_object('op', op, 'reason', 'سبب تجربة طويل', 'next', 'b:' || rec, 'sig', sg)); if j ? '_error' then raise exception '%', j->>'_error'; end if; k := pg_temp.do_('nurse', 'hospital_operations_act', 'time', jsonb_build_object('op', op, 'step', 'recovery'));
  res := res || jsonb_build_array(jsonb_build_array('entered and not done: the case ends with its reason and goes to the recovery, without an incision', coalesce(not k ? '_error' and (select aborted_at is not null and incision_at is null and left_at is not null from hospital.operations where id::text = op), false), left(coalesce(k->>'_error', 'in the recovery'), 300)));
    at := 'death'; k := bk || jsonb_build_object('stay', pg_temp.v('s.late'), 'room', room2, 'surgeon', 'د. تجربة سادس', 'anaesthetist', 'د. تجربة سابع', 'starts', pg_temp.local_(now() + interval '5 hours')); j := pg_temp.do_('office', 'hospital_operations_act', 'book', k); if j ? '_error' then raise exception '%', j->>'_error'; end if; op2 := j->'op'->>'id';
    b := pg_temp.as_('surgeon', format('select public.hospital_mortuary(%L)', z)); if b ? '_error' then raise exception '%', b->>'_error'; end if; select right(patient_code, 4) into s from public.patients where id = pg_temp.v('p.late');
    k := jsonb_build_object('bracelet', b->>'next_code', 'name', '', 'national_no', '', 'source', 'inner', 'stay_id', pg_temp.v('s.late'), 'file_no', 'xxxx', 'died_at', pg_temp.local_(now() - interval '1 hour'), 'in_at', pg_temp.local_(now()), 'drawer', '997'); j := pg_temp.do_('surgeon', 'hospital_mortuary_act', 'receive', k); k := pg_temp.do_('surgeon', 'hospital_mortuary_act', 'receive', k || jsonb_build_object('file_no', s));
  res := res || jsonb_build_array(jsonb_build_array('the wristband is checked; then the stay ends at the time of death and the bed waits for its cleaning', coalesce(j->>'_error' like '%رقم الملف لا يطابق%' and not k ? '_error' and (select ended_at is not null and ended_at < now() from inpatient.stays where id = pg_temp.v('s.late')) and exists (select 1 from inpatient.cleanings c join inpatient.stay_beds g on g.bed_id = c.bed_id where g.stay_id = pg_temp.v('s.late') and c.ended_at is null), false), left(coalesce(j->>'_error', 'accepted') || ' / ' || coalesce(k->>'_error', 'received'), 300)));
  res := res || jsonb_build_array(jsonb_build_array('what was only asked for him is closed; his meal is marked cancelled, not deleted', coalesce((select cancel_reason from hospital.operations where id::text = op2) = 'انتهت إقامة المريض' and exists (select 1 from hospital.meal_lines where stay_id = pg_temp.v('s.late') and state = 'cancelled' and note like '%انتهت إقامة%'), false), left((select string_agg(distinct state, ',') from hospital.meal_lines where stay_id = pg_temp.v('s.late')), 300)));
    at := 'bed'; select c.id into job from inpatient.cleanings c join inpatient.stay_beds g on g.bed_id = c.bed_id where g.stay_id = pg_temp.v('s.late') and c.ended_at is null limit 1; j := pg_temp.do_('boss', 'inpatient_act', 'clean', jsonb_build_object('id', job, 'nursing', 'ممرض تجربة'));
  res := res || jsonb_build_array(jsonb_build_array('with housekeeping open, a bed is not confirmed before its cleaning has started', coalesce(j->>'_error' like '%لم يبدأ تنظيف السرير%', false), left(coalesce(j->>'_error', 'confirmed'), 300)));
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
      (1, '^public\.inpatient_act$',
       $a$    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
$a$,
       $b$    if not found or c.ended_at is not null then raise exception 'التنظيف انتهى من قبل'; end if;
    if exists (select 1 from hospital.branches z join hospital.branch_services v on v.branch_id = z.branch_id and v.service = 'housekeeping' and v.is_on where z.branch_id = p_branch and z.support_on) then
      if not exists (select 1 from hospital.clean_jobs j where j.cleaning_id = c.id and j.started_at is not null) then raise exception 'لم يبدأ تنظيف السرير بعد. يبدأه عامل النظافة من شاشة «النظافة»'; end if;
      select string_agg(k, '، ') into t from jsonb_array_elements_text(coalesce(hospital.setting(p_branch, 'deep_steps'), '[]')) k where not exists (select 1 from hospital.clean_jobs j, jsonb_array_elements(j.steps) e where j.cleaning_id = c.id and e->>'step' = k);
      if t is not null then raise exception 'لم تكتمل خطوات التنظيف: %', t; end if;
    end if;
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

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
$a$,
       $b$then raise exception 'المريض له عملية أخرى في هذا الوقت'; end if;
    -- the surgeon or the anaesthetist is in another operation then: only with a reason
    select string_agg(distinct q.who || ' ' || q.name || ' له ' || z.no || ' من ' || inpatient.hm(z.starts_at) || ' إلى ' || inpatient.hm(z.ends_at), '، ') into m
      from (values ('الجراح', btrim(p->>'surgeon')), ('طبيب التخدير', btrim(p->>'anaesthetist'))) q(who, name) join hospital.operations z on z.branch_id = p_branch and z.cancelled_at is null and z.left_at is null and z.id is distinct from o.id
        and q.name in (btrim(z.surgeon), btrim(z.anaesthetist)) and tstzrange(z.starts_at, z.ends_at) && tstzrange(at_, at_ + make_interval(mins => n));
    if m is not null and hospital.setting(p_branch, 'op_both_reason') = 'true' and length(btrim(coalesce(p->>'both', ''))) < 3 then raise exception '%. غيّر الموعد، أو اكتب سبب الجمع بين العمليتين', m; end if;
$b$),
      (2, '^public\.hospital_operations_act$',
       $a$perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes));$a$,
       $b$perform hospital.log(p_branch, 'operations', me, 'booked', o.id::text, null, jsonb_build_object('room', o.room_id, 'starts_at', o.starts_at, 'minutes', o.minutes), case when m is not null then concat_ws(': ', m, nullif(btrim(p->>'both'), '')) else '' end);$b$),
      (3, '^public\.hospital_operations_act$',
       $a$'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia));
$a$,
       $b$'surgeon', o.surgeon, 'anaesthetist', o.anaesthetist, 'anaesthesia', o.anaesthesia), case when m is not null then concat_ws(': ', m, nullif(btrim(p->>'both'), '')) else '' end);
$b$),
      (4, '^public\.inpatient_act$',
       $a$then raise exception 'المريض موجود على سرير الآن'; end if;
    insert into inpatient.bookings($a$,
       $b$then raise exception 'المريض موجود على سرير الآن'; end if;
    select z.* into b from inpatient.bookings z where z.branch_id = p_branch and z.patient_id = (p->>'patient_id')::uuid and inpatient.live(z) and tstzrange(z.arrive_at, z.until_at) && tstzrange(v_from, v_to) order by z.arrive_at limit 1;
    if found then raise exception 'المريض له حجز قائم على % من % إلى %. ألغِه أولًا أو اختر موعدًا آخر', (select e.name || ' · ' || q.name from inpatient.beds e join inpatient.units q on q.id = e.unit_id where e.id = b.bed_id), inpatient.hm(b.arrive_at), inpatient.hm(b.until_at); end if;
    insert into inpatient.bookings($b$)) v(k, f, a, b) order by k desc loop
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
-- >>> rollback >>>
set local lock_timeout = '5s';

drop trigger stay_ended on inpatient.stays;
drop function hospital.stay_ended();
-- the old rule knows no «cancelled»: such a meal goes back to «postponed», with its note
update hospital.meal_lines set state = 'postponed', reason = 'other' where state = 'cancelled';
alter table hospital.meal_lines drop constraint meal_lines_state_check;
alter table hospital.meal_lines add constraint meal_lines_state_check check (state in ('waiting', 'delivered', 'postponed'));
do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.kitchen_board$',
       $a$where h.branch_id = p_branch and h.day = today and h.meal = m))) from unnest($a$,
       $b$where h.branch_id = p_branch and h.day = today and h.meal = m and x.state <> 'cancelled'))) from unnest($b$),
      (2, '^public\.hospital_kitchen_act$',
       $a$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state <> 'delivered' and ($a$,
       $b$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state not in ('delivered', 'cancelled') and ($b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$    if not found then raise exception 'الوجبة غير موجودة'; end if;
$a$,
       $b$    if not found then raise exception 'الوجبة غير موجودة'; end if;
    if x.state = 'cancelled' then raise exception 'أُلغيت الوجبة: %', x.note; end if;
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

do $$ begin if exists (select 1 from hospital.operations where aborted_at is not null) then raise exception 'توجد عمليات مسجلة «لم تُجرَ». لا رجوع قبل مراجعتها'; end if; end $$;
do $c$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'hospital.operations'::regclass and contype = 'c' and pg_get_constraintdef(oid) = 'CHECK (((end_at IS NULL) OR (incision_at IS NOT NULL) OR (aborted_at IS NOT NULL)))';
  if c is null then raise exception 'شرط الأوقات في العمليات غير متوقع — لم يُطبَّق أي شيء'; end if;
  execute format('alter table hospital.operations drop constraint %I', c);
  execute format('alter table hospital.operations add constraint %I check (end_at is null or incision_at is not null)', c);
end $c$;

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$    when p_action = 'payer' then array['theatre_approvals']
$a$,
       $b$    when p_action = 'payer' then array['theatre_approvals']
    when p_action = 'abort' then array['theatre_surgeon', 'theatre_anaesthetist', 'theatre_manager']
$b$),
      (2, '^public\.hospital_operations_act$',
       $a$    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
$a$,
       $b$    if exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = k) then raise exception 'بدأت هذه المرحلة من قبل'; end if;
    if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ'; end if;
$b$),
      (3, '^public\.hospital_operations_act$',
       $a$    elsif k in ('anaesthesia', 'incision') then
$a$,
       $b$    elsif k in ('anaesthesia', 'incision') then
      if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ'; end if;
$b$),
      (4, '^public\.hospital_operations_act$',
       $a$      if not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then$a$,
       $b$      if o.aborted_at is null and not exists (select 1 from hospital.op_stages z where z.op_id = o.id and z.stage = 'out' and z.done_at is not null) then$b$),
      (5, '^public\.hospital_operations_act$',
       $a$  elsif p_action = 'cleaned' then
    if o.left_at$a$,
       $b$  elsif p_action = 'abort' then                                                -- inside the room and nothing was cut: the case ends here, with the reason
    if o.in_at is null then raise exception 'المريض لم يدخل الغرفة. استخدم «إلغاء الحجز»'; end if;
    if o.aborted_at is not null then raise exception 'سُجّل أن العملية لم تُجرَ من قبل'; end if;
    if o.incision_at is not null then raise exception 'تم الشق الجراحي. سجّل انتهاء العملية بخطواتها'; end if;
    q := hospital.need(p->>'reason', 5, 300, 'اكتب سبب عدم إجراء العملية'); k := hospital.sig(p->>'sig'); m := coalesce(p->>'next', '');
    if not (m ~ '^b:\d{1,9}$' and exists (select 1 from inpatient.beds z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.kind = 'recovery' and z.active)) and not (m ~ '^u:\d{1,9}$' and exists (select 1 from inpatient.units z where z.id = substr(m, 3)::int and z.branch_id = p_branch and z.counted))
      then raise exception 'اختر إلى أين ينتقل المريض'; end if;
    prev := coalesce(o.anaesthesia_at, o.in_at); at_ := case when nullif(p->>'at', '') is null then now() else inpatient.at(p->>'at') end;
    if at_ > now() then raise exception 'الوقت لم يأتِ بعد'; end if;
    if at_ < date_trunc('minute', prev) then raise exception 'الوقت قبل آخر خطوة مسجلة'; end if;
    at_ := greatest(at_, prev);
    update hospital.operations set aborted_at = at_, aborted_by = me, abort_reason = q, abort_sig = k, end_at = at_, next_bed = case when m like 'b:%' then substr(m, 3)::int end, next_unit = case when m like 'u:%' then substr(m, 3)::int end where id = o.id;
    perform hospital.notify(p_branch, 'operations', 'theatre_manager', 'لم تُجرَ العملية', o.no || ' · ' || q, true);
  elsif p_action = 'cleaned' then
    if o.left_at$b$),
      (6, '^hospital\.op_close_missing$',
       $a$where o.id = p_op and (select count(*) from hospital.op_stages s$a$,
       $b$where o.id = p_op and o.aborted_at is null and (select count(*) from hospital.op_stages s$b$),
      (7, '^hospital\.op_close_missing$',
       $a$from hospital.op_open_steps(p_op) s where not ($a$,
       $b$from hospital.op_open_steps(p_op) s where not exists (select 1 from hospital.operations z where z.id = p_op and z.aborted_at is not null) and not ($b$),
      (8, '^hospital\.op_close_missing$',
       $a$and i.kind <> 'kit' and i.signed_at is null$a$,
       $b$and i.kind <> 'kit' and i.signed_at is null and (i.used is distinct from 0 or not exists (select 1 from hospital.operations z where z.id = p_op and z.aborted_at is not null))$b$),
      (9, '^hospital\.operation_account$',
       $a$'فتح غرفة العمليات · ' || o.category item$a$,
       $b$'فتح غرفة العمليات · ' || o.category || case when o.aborted_at is not null then ' · لم تُجرَ العملية' else '' end item$b$),
      (10, '^hospital\.operation_account$',
       $a$select 3, t.id, 'team:' || t.id, t.role, t.name, 1$a$,
       $b$select 3, t.id, 'team:' || t.id, t.role, t.name || case when o.aborted_at is not null then ' · لم تُجرَ العملية' else '' end, 1$b$),
      (11, '^hospital\.op_json$',
       $a$'returned_at', o.returned_at,
$a$,
       $b$'returned_at', o.returned_at, 'aborted_at', o.aborted_at, 'abort_reason', o.abort_reason, 'aborted_by', hospital.who(o.aborted_by),
$b$),
      (12, '^hospital\.operations_board$',
       $a$'left_at', o.left_at, 'closed_at', o.closed_at,
$a$,
       $b$'left_at', o.left_at, 'closed_at', o.closed_at, 'aborted', o.aborted_at is not null,
$b$),
      (13, '^public\.lab_rad_exam_act$',
       $a$elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting']);$a$,
       $b$elsif p_action = 'close' then perform lab_rad.close_order(p_branch, me, p, kinds, array['waiting', 'started']);$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

alter table hospital.operations drop constraint operations_aborted;
alter table hospital.operations drop column aborted_at, drop column aborted_by, drop column abort_reason, drop column abort_sig;
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.op_open_steps$',
       $a$and i.payer_state <> 'approved' and i.dropped_at is null) x order by$a$,
       $b$and i.payer_state <> 'approved' and i.dropped_at is null
    union all select 'c:' || d.v, 'تنظيف غرفة العمليات', 3, 0 from hospital.operations o cross join lateral (select hospital.room_dirty(o.branch_id, o.room_id) v) d where o.id = p_op and o.in_at is null and o.cancelled_at is null and o.starts_at < now() + interval '2 hours' and d.v is not null) x order by$b$),
      (2, '^public\.hospital_operations_act$',
       $a$      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
$a$,
       $b$      if m is not null then raise exception 'لا يدخل المريض الغرفة قبل: %', m; end if;
      m := hospital.room_dirty(p_branch, o.room_id);
      if m is not null and not exists (select 1 from hospital.op_waivers z where z.op_id = o.id and z.step = 'c:' || m) then raise exception 'لا يدخل المريض الغرفة قبل: تنظيف غرفة العمليات'; end if;
$b$),
      (3, '^public\.hospital_operations_act$',
       $a$    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null$a$,
       $b$    -- the operation that is running may pass its time: the room is not free before it is expected to end, and never now
    select greatest(least(z.ends_at, z.in_at + make_interval(mins => z.minutes)), now() + interval '15 minutes') into nxt from hospital.operations z where z.branch_id = p_branch and z.room_id = (p->>'room')::int and z.in_at is not null and z.left_at is null and z.id is distinct from o.id;
    if found and at_ < nxt then raise exception 'الغرفة فيها مريض الآن، والمتوقع بعد %', inpatient.hm(nxt) using errcode = '23P01'; end if;
    if exists (select 1 from hospital.operations z where z.stay_id = y.id and z.cancelled_at is null and z.back_at is null$b$),
      (4, '^public\.hospital_housekeeping_act$',
       $a$    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$a$,
       $b$    if p_action in ('start', 'done') and x.kind in ('after_case', 'theatre_prep') and exists (select 1 from hospital.operations z where z.branch_id = p_branch and 'b:' || z.room_id = x.place_key and z.in_at is not null and z.left_at is null) then
      raise exception 'المريض داخل الغرفة الآن. يبدأ التعقيم وينتهي بعد خروجه'; end if;
    if x.cleaning_id is not null then select * into c from inpatient.cleanings where id = x.cleaning_id for update;$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function hospital.room_dirty(uuid, integer);
-- <<< rollback <<<
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^public\.hospital_operations_act$',
       $a$      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l,$a$,
       $b$      -- 20270104440000: what was signed or prepared for another operation, surgeon or anaesthesia does not cover this one
      w := '[]';
      if (l->>'guide')::int <> o.guide_id or l->>'surgeon' <> o.surgeon then w := w || '["surgery"]'; end if;
      if (l->>'guide')::int <> o.guide_id or l->>'anaesthetist' <> o.anaesthetist or l->>'anaesthesia' <> o.anaesthesia then w := w || '["anaesthesia"]'; end if;
      if w <> '[]' then
        update hospital.op_forms set replaced_at = now() where op_id = o.id and replaced_at is null and w ? kind;
        update hospital.op_ready set done_at = null, by_id = null, note = left(concat_ws(' · ', nullif(note, ''), 'تم قبل تغيير الحجز'), 200) where op_id = o.id and done_at is not null;
        update hospital.op_waivers set step = 'old:' || id || ':' || step, label = label || ' · قبل تغيير الحجز' where op_id = o.id and (step like 'r:%' or step like 'f:%' and w ? substr(step, 3));
        perform hospital.notify(p_branch, 'operations', 'theatre_nurse', 'تغيّر حجز عملية: أعد التجهيز والإقرار', o.no || ' · ' || o.name);
        l := l || jsonb_build_object('retired', w);
      end if;
      perform hospital.log(p_branch, 'operations', me, 'rebooked', o.id::text, l,$b$),
      (2, '^public\.hospital_operations_act$',
       $a$  elsif p_action = 'team_end' then
$a$,
       $b$  elsif p_action = 'team_end' then
    select t2.role, t2.name into k, m from hospital.op_team t2 where t2.id = nullif(p->>'id', '')::bigint and t2.op_id = o.id and t2.ended_at is null;
    if k in ('surgeon', 'anaesthetist') then
      if o.in_at is null and m = (case k when 'surgeon' then o.surgeon else o.anaesthetist end) then raise exception '% يتغيّر من «تعديل الحجز»، لأن الإقرار باسمه', case k when 'surgeon' then 'الجراح' else 'طبيب التخدير' end; end if;
      if not exists (select 1 from hospital.op_team z where z.op_id = o.id and z.role = k and z.ended_at is null and z.id <> (p->>'id')::bigint) then raise exception 'لا تبقى العملية دون %. أضف الآخر أولًا', case k when 'surgeon' then 'جراح' else 'طبيب تخدير' end; end if;
    end if;
$b$),
      (3, '^hospital\.op_close_missing$',
       $a$    union all select 2, 'وقت العودة إلى القسم'$a$,
       $b$    union all select 1, 'اسم ' || k.t || ' في الفريق' from (values ('surgeon', 'الجراح'), ('anaesthetist', 'طبيب التخدير')) k(r, t) where not exists (select 1 from hospital.op_team z where z.op_id = p_op and z.role = k.r and z.ended_at is null)
    union all select 2, 'وقت العودة إلى القسم'$b$)) v(k, f, a, b) order by k desc loop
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

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.order_conflict$',
       $a$when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي' else '' end$a$,
       $b$when not o.diet = any(i.diets) then 'مخالف للنظام الغذائي'
      when hospital.diet_alert(o.allergy, o.forbidden) <> '' and (select hospital.setting(y.branch_id, 'kitchen_allergy_doctor') = 'true' from inpatient.stays y where y.id = p_stay) then 'حساسية أو ممنوع مسجل' else '' end$b$),
      (2, '^hospital\.order_conflict$',
       $a$when o.timing = 'theatre' then 'المريض بالعمليات'$a$,
       $b$when o.timing = 'theatre' or hospital.in_theatre(p_stay) then 'المريض بالعمليات'$b$),
      (3, '^hospital\.kitchen_board$',
       $a$'note', coalesce(k.note, ''),
$a$,
       $b$'note', coalesce(k.note, ''), 'inside', hospital.in_theatre(s.stay_id),
        'operation', (select min(z.starts_at) from hospital.operations z where z.stay_id = s.stay_id and z.in_at is null and z.cancelled_at is null and z.starts_at between now() - interval '3 hours' and now() + interval '24 hours'),
$b$),
      (4, '^hospital\.kitchen_board$',
       $a$and (hospital.diet_now(x.stay_id)).diet is distinct from x.diet)$a$,
       $b$and ((hospital.diet_now(x.stay_id)).diet is distinct from x.diet or hospital.diet_changed(x.stay_id, h.approved_at)))$b$),
      (5, '^public\.hospital_kitchen_act$',
       $a$to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.diet is distinct from x.diet then$a$,
       $b$to_char(d.fasting_until at time zone 'Africa/Cairo', 'HH24:MI'); end if;
        if d.timing = 'theatre' or hospital.in_theatre(x.stay_id) then raise exception 'المريض بالعمليات. لا تُسلَّم وجبته قبل عودته وتعديل مواعيده'; end if;
        if x.state = 'postponed' and not (x.reason = 'fasting' and d.timing = 'fasting') then raise exception 'الوجبة مؤجلة. حدِّث أمر الوجبة، أو غيّر حالتها أولًا'; end if;
        if d.diet is distinct from x.diet or hospital.diet_changed(x.stay_id, h.approved_at) then$b$),
      (6, '^public\.hospital_kitchen_act$',
       $a$      if o.who = 'patient' and o.doctor_by is null and hospital.order_conflict(o.stay_id, o.item_id) <> '' then raise exception 'تغيّر النظام الغذائي بعد الطلب. اسأل الطبيب أو سجّل طلبًا جديدًا'; end if;$a$,
       $b$      t := case when o.who = 'patient' then hospital.order_conflict(o.stay_id, o.item_id) else '' end; d := hospital.diet_now(o.stay_id);
      if t <> '' and hospital.in_theatre(o.stay_id) then raise exception 'المريض بالعمليات. لا يُسلَّم الطلب قبل عودته'; end if;
      -- the doctor's approval is of the diet he saw, not of one written after it
      if t <> '' and (o.doctor_by is null or d.doctor_at > o.doctor_at) then raise exception 'تغيّر النظام الغذائي بعد الطلب (%). ارفض الطلب وسجّل طلبًا جديدًا ليراه الطبيب', t; end if;$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function hospital.diet_alert(text, text);
drop function hospital.diet_changed(uuid, timestamptz);
drop function hospital.in_theatre(uuid);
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
