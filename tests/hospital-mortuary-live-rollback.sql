-- The mortuary service of a hospital.
-- A dry run of 20261230125000_hospital_mortuary.sql on the live server, after the files before it are applied. Invented accounts (@invalid.test) and invented patients only.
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
  if to_regclass('hospital.mortuary_cases') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into hospital.services(code, name, sort) values ('mortuary', 'مغسلة الموتى', 92);
insert into hospital.duties(code, name, services, sort) values ('mortuary_worker', 'مسؤول مغسلة الموتى', '{mortuary}', 9201), ('mortuary_supervisor', 'مشرف مغسلة الموتى: توقيع التسليم', '{mortuary}', 9202), ('mortuary_id_viewer', 'المصرح له بهوية المتوفى والمستلم', '{mortuary}', 9203);

create table hospital.mortuary_cases (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null references hospital.branches(branch_id), code text not null, name text not null check (length(btrim(name)) between 2 and 120),
  national_no text check (national_no ~ '^[0-9A-Za-z]{5,20}$'), source text not null check (source in ('inner', 'emergency', 'outside')), died_at timestamptz not null, in_at timestamptz not null check (in_at >= died_at), drawer text check (length(btrim(drawer)) between 1 and 20),
  made_by uuid not null references public.admins(id), made_at timestamptz not null default now(), out_at timestamptz check (out_at >= in_at), unique (branch_id, code), unique (id, branch_id)
);
create unique index mortuary_cases_drawer on hospital.mortuary_cases(branch_id, drawer) where out_at is null and drawer is not null;
create table hospital.mortuary_washing (
  case_id uuid primary key, branch_id uuid not null, washer text not null check (length(btrim(washer)) between 2 and 120), started_at timestamptz not null, ended_at timestamptz check (ended_at >= started_at),
  shroud integer not null default 0 check (shroud >= 0), supplies integer not null default 0 check (supplies >= 0), by_id uuid not null references public.admins(id), at timestamptz not null default now(),
  foreign key (case_id, branch_id) references hospital.mortuary_cases(id, branch_id)
);
create table hospital.mortuary_releases (
  id uuid primary key default gen_random_uuid(), branch_id uuid not null, case_id uuid not null, belongings text not null check (length(btrim(belongings)) between 2 and 1000), receiver text not null check (length(btrim(receiver)) between 2 and 120),
  relation text not null check (length(btrim(relation)) between 2 and 40), file_id uuid not null, paper_no text not null check (length(btrim(paper_no)) between 2 and 60), receiver_sig text not null, made_by uuid not null references public.admins(id), made_at timestamptz not null default now(),
  approval_id uuid not null, supervisor_sig text, done_at timestamptz, refused boolean not null default false,
  foreign key (case_id, branch_id) references hospital.mortuary_cases(id, branch_id), foreign key (file_id, branch_id) references hospital.files(id, branch_id), foreign key (approval_id, branch_id) references hospital.approvals(id, branch_id),
  check ((done_at is null) = (supervisor_sig is null)), check (not (refused and done_at is not null))
);
create unique index mortuary_releases_one on hospital.mortuary_releases(case_id) where not refused;
alter table hospital.mortuary_cases enable row level security;
alter table hospital.mortuary_washing enable row level security;
alter table hospital.mortuary_releases enable row level security;
revoke all on hospital.mortuary_cases, hospital.mortuary_washing, hospital.mortuary_releases from public, anon, authenticated;

create function hospital.mortuary_board(p_branch uuid, p_day date) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (select coalesce(p_day, hospital.day(now())) d, coalesce(p_day, hospital.day(now())) = hospital.day(now()) today)
  select hospital.common(p_branch, 'mortuary') || jsonb_build_object('day', t.d,
    'next_code', (select 'م-' || lpad((coalesce(max(n.last), 0) + 1)::text, 3, '0') from hospital.numbers n where n.branch_id = p_branch and n.kind = 'mortuary'),
    'washers', (select coalesce(jsonb_agg(distinct w.washer), '[]') from hospital.mortuary_washing w where w.branch_id = p_branch),
    'cases', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'code', c.code, 'name', c.name, 'national', case when c.national_no is not null then '•••• ' || right(c.national_no, 4) end, 'source', c.source, 'died_at', c.died_at, 'in_at', c.in_at, 'drawer', c.drawer, 'by', hospital.who(c.made_by), 'out_at', c.out_at,
        'wash', (select jsonb_build_object('washer', w.washer, 'started_at', w.started_at, 'ended_at', w.ended_at, 'shroud', w.shroud, 'supplies', w.supplies) from hospital.mortuary_washing w where w.case_id = c.id),
        'release', (select jsonb_build_object('id', r.id, 'belongings', r.belongings, 'receiver', r.receiver, 'relation', r.relation, 'paper_no', r.paper_no, 'at', r.made_at, 'by', hospital.who(r.made_by), 'receiver_sig', r.receiver_sig, 'supervisor_sig', r.supervisor_sig, 'done_at', r.done_at, 'approval', hospital.approval_json(r.approval_id)) from hospital.mortuary_releases r where r.case_id = c.id and not r.refused),
        'refused', (select s.note from hospital.mortuary_releases r join hospital.approval_steps s on s.approval_id = r.approval_id where r.case_id = c.id and r.refused order by r.made_at desc limit 1)) order by (c.out_at is not null), c.in_at), '[]')
      from hospital.mortuary_cases c where c.branch_id = p_branch and ((t.today and c.out_at is null) or hospital.day(c.in_at) = t.d or hospital.day(c.out_at) = t.d))) from t $$;

create function public.hospital_mortuary(p_branch uuid, p_day date default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin perform hospital.access(p_branch, 'mortuary'); return hospital.mortuary_board(p_branch, p_day); end $$;

-- the national number, or the receiver's identity picture: one opening = one logged reason
create function public.hospital_mortuary_identity(p_branch uuid, p_case uuid, p_what text, p_reason text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := hospital.access(p_branch, 'mortuary', array['mortuary_id_viewer']); c hospital.mortuary_cases; f hospital.files;
begin
  select * into c from hospital.mortuary_cases where id = p_case and branch_id = p_branch;
  if not found then raise exception 'الحالة غير موجودة'; end if;
  if p_what = 'number' then
    if c.national_no is null then raise exception 'الرقم القومي غير مسجل'; end if;
    perform hospital.private_open(p_branch, 'mortuary', 'national_no', c.id::text, p_reason, me);
    return jsonb_build_object('number', c.national_no);
  elsif p_what = 'card' then
    select x.* into f from hospital.mortuary_releases r join hospital.files x on x.id = r.file_id where r.case_id = c.id and not r.refused;
    if not found then raise exception 'صورة البطاقة لم تُرفق'; end if;
    perform hospital.private_open(p_branch, 'mortuary', 'file', f.id::text, p_reason, me);
    return jsonb_build_object('mime', f.mime, 'b64', translate(encode(f.bytes, 'base64'), E'\n', ''));
  end if;
  raise exception 'إجراء غير معروف';
end $$;

create function public.hospital_mortuary_act(p_branch uuid, p_action text, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; c hospital.mortuary_cases; w hospital.mortuary_washing; r hospital.mortuary_releases; v uuid; f uuid; t text; a timestamptz; b timestamptz; was jsonb; st text;
begin
  me := hospital.access(p_branch, 'mortuary', case when p_action in ('sign', 'correct') then array['mortuary_supervisor'] else array['mortuary_worker', 'mortuary_supervisor'] end);
  if p_action <> 'receive' then
    select * into c from hospital.mortuary_cases where id = nullif(p->>'id', '')::uuid and branch_id = p_branch for update;
    if not found then raise exception 'الحالة غير موجودة'; end if;
    if c.out_at is not null then raise exception 'تم تسليم هذه الحالة'; end if;
    if p_action <> 'correct' and btrim(coalesce(p->>'bracelet', '')) <> c.code then raise exception 'كود السوار لا يطابق هذه الحالة'; end if;
  end if;

  if p_action = 'receive' then
    t := hospital.next_no(p_branch, 'mortuary', 'م-', 3);
    if btrim(coalesce(p->>'bracelet', '')) <> t then raise exception 'كود السوار لا يطابق كود الحالة %', t; end if;
    a := inpatient.at(p->>'died_at'); b := inpatient.at(p->>'in_at');
    if b < a then raise exception 'وقت الدخول قبل وقت الوفاة'; end if;
    if b > now() + interval '5 minutes' then raise exception 'وقت الدخول لم يأتِ بعد'; end if;
    st := nullif(btrim(coalesce(p->>'national_no', '')), '');
    if st is not null and st !~ '^[0-9A-Za-z]{5,20}$' then raise exception 'اكتب الرقم القومي بالأرقام، أو اتركه فارغًا'; end if;
    if nullif(btrim(coalesce(p->>'drawer', '')), '') is not null and exists (select 1 from hospital.mortuary_cases where branch_id = p_branch and out_at is null and drawer = btrim(p->>'drawer')) then raise exception 'عين الثلاجة بها حالة أخرى'; end if;
    insert into hospital.mortuary_cases(branch_id, code, name, national_no, source, died_at, in_at, drawer, made_by) values (p_branch, t, hospital.need(p->>'name', 2, 120, 'اكتب اسم المتوفى'), st, hospital.pick(p->>'source', array['inner', 'emergency', 'outside'], 'اختر القسم المحوَّل منه'), a, b,
      nullif(left(btrim(coalesce(p->>'drawer', '')), 20), ''), me) returning id into v;
    perform hospital.log(p_branch, 'mortuary', me, 'receive', v::text);
  elsif p_action = 'wash' then
    select * into w from hospital.mortuary_washing where case_id = c.id;
    if w.ended_at is not null then raise exception 'اكتمل تسجيل التغسيل'; end if;
    a := inpatient.at(p->>'started_at'); b := case when nullif(p->>'ended_at', '') is not null then inpatient.at(p->>'ended_at') end;
    if a < date_trunc('minute', c.in_at) then raise exception 'وقت البدء قبل وقت الدخول'; end if;
    if b < a then raise exception 'وقت الانتهاء قبل وقت البدء'; end if;
    if greatest(a, b) > now() + interval '5 minutes' then raise exception 'الوقت لم يأتِ بعد'; end if;
    insert into hospital.mortuary_washing(case_id, branch_id, washer, started_at, ended_at, shroud, supplies, by_id) values (c.id, p_branch, hospital.need(p->>'washer', 2, 120, 'اكتب اسم المغسِّل أو المغسِّلة'), a, b,
        hospital.num(coalesce(nullif(btrim(p->>'shroud'), ''), '0'), 0, 99, 'اكتب عدد الأكفان'), hospital.num(coalesce(nullif(btrim(p->>'supplies'), ''), '0'), 0, 999, 'اكتب عدد مستلزمات التطهير'), me)
      on conflict (case_id) do update set washer = excluded.washer, started_at = excluded.started_at, ended_at = excluded.ended_at, shroud = excluded.shroud, supplies = excluded.supplies, by_id = excluded.by_id, at = now();
    perform hospital.log(p_branch, 'mortuary', me, 'wash', c.id::text, to_jsonb(w), p - 'bracelet');
  elsif p_action = 'release' then
    if exists (select 1 from hospital.mortuary_releases where case_id = c.id and not refused) then raise exception 'التسليم مسجل وبانتظار توقيع المشرف'; end if;
    select * into w from hospital.mortuary_washing where case_id = c.id;
    if not found then raise exception 'لا يتم التسليم قبل تسجيل التغسيل'; end if;
    if w.ended_at is null then raise exception 'سجل انتهاء التغسيل أولًا'; end if;
    t := hospital.need(p->>'receiver', 2, 120, 'اكتب اسم المستلِم');
    perform hospital.need(p->>'belongings', 2, 1000, 'اكتب جرد الأمانات، أو «لا توجد»'), hospital.need(p->>'relation', 2, 40, 'اكتب صلة القرابة'), hospital.need(p->>'paper_no', 2, 60, 'اكتب رقم تصريح الدفن أو شهادة الوفاة'), hospital.sig(p->>'sig');
    f := hospital.file_add(p_branch, 'mortuary', 'id', 'مستلِم: ' || t, p->'picture', me); v := gen_random_uuid();
    insert into hospital.mortuary_releases(id, branch_id, case_id, belongings, receiver, relation, file_id, paper_no, receiver_sig, made_by, approval_id) values (v, p_branch, c.id, btrim(p->>'belongings'), t, btrim(p->>'relation'), f, btrim(p->>'paper_no'), p->>'sig', me,
      hospital.approval_open(p_branch, 'mortuary', v::text, array['mortuary_supervisor'], me));
    perform hospital.notify(p_branch, 'mortuary', 'mortuary_supervisor', 'تسليم بانتظار توقيعك', 'كود الحالة ' || c.code, true); perform hospital.log(p_branch, 'mortuary', me, 'release', c.id::text);
  elsif p_action = 'sign' then
    select * into r from hospital.mortuary_releases where case_id = c.id and not refused for update;
    if not found then raise exception 'لا يوجد تسليم بانتظار التوقيع'; end if;
    if (p->>'ok')::boolean then t := hospital.sig(p->>'sig'); end if;
    st := hospital.approval_sign(p_branch, r.approval_id, 'mortuary_supervisor', (p->>'ok')::boolean, p->>'note', me);
    if st = 'approved' then update hospital.mortuary_releases set supervisor_sig = t, done_at = now() where id = r.id; update hospital.mortuary_cases set out_at = now() where id = c.id;
    else update hospital.mortuary_releases set refused = true where id = r.id; perform hospital.notify(p_branch, 'mortuary', 'mortuary_worker', 'أُعيد التسليم للتصحيح', 'كود الحالة ' || c.code); end if;
  elsif p_action = 'correct' then
    st := nullif(btrim(coalesce(p->>'national_no', '')), '');
    if st is not null and st !~ '^[0-9A-Za-z]{5,20}$' then raise exception 'اكتب الرقم القومي بالأرقام، أو اتركه فارغًا'; end if;
    t := nullif(left(btrim(coalesce(p->>'drawer', '')), 20), '');
    if t is not null and exists (select 1 from hospital.mortuary_cases where branch_id = p_branch and out_at is null and drawer = t and id <> c.id) then raise exception 'عين الثلاجة بها حالة أخرى'; end if;
    was := jsonb_build_object('name', c.name, 'drawer', c.drawer);
    perform hospital.need(p->>'reason', 3, 300, 'اكتب سبب التصحيح');
    update hospital.mortuary_cases set name = hospital.need(p->>'name', 2, 120, 'اكتب اسم المتوفى'), drawer = t, national_no = coalesce(st, national_no) where id = c.id;
    perform hospital.log(p_branch, 'mortuary', me, 'correct', c.id::text, was, jsonb_build_object('name', btrim(p->>'name'), 'drawer', t, 'national_changed', st is not null and st is distinct from c.national_no), p->>'reason');
  else raise exception 'إجراء غير معروف';
  end if;
  return hospital.mortuary_board(p_branch, null);
end $$;

revoke all on all functions in schema hospital from public, anon, authenticated;
-- grant-decision: hospital.mortuary_board
-- grant-decision: public.hospital_mortuary
-- grant-decision: public.hospital_mortuary_identity
-- grant-decision: public.hospital_mortuary_act
revoke all on function public.hospital_mortuary(uuid, date), public.hospital_mortuary_identity(uuid, uuid, text, text), public.hospital_mortuary_act(uuid, text, jsonb) from public, anon;
grant execute on function public.hospital_mortuary(uuid, date), public.hospital_mortuary_identity(uuid, uuid, text, text), public.hospital_mortuary_act(uuid, text, jsonb) to authenticated;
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
declare z constant uuid := 'b0000000-0000-4000-8000-000000000002'; b jsonb; c text; k uuid; s text := 'M10 60L40 20L70 80L100 40L130 70'; now_ text := to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD"T"HH24:MI'); pic jsonb := jsonb_build_object('mime', 'image/jpeg', 'b64', encode('\xffd8ffe0'::bytea || decode(repeat('07', 300), 'hex'), 'base64'));
begin
  perform pg_temp.me(1); insert into dry(step, ok, actual) select 'switched off: refused', x = '', x from pg_temp.refused(format('select public.hospital_mortuary(%L)', z)) x;
  update hospital.branches set support_on = true where branch_id = z; insert into hospital.branch_services(branch_id, service, is_on, on_at) values (z, 'mortuary', true, now()); perform pg_temp.duty(1, 'mortuary_worker'), pg_temp.duty(2, 'mortuary_supervisor'), pg_temp.duty(3, 'mortuary_id_viewer');
  perform pg_temp.me(5); insert into dry(step, ok, actual) select 'a clinic account: refused', x = '', x from pg_temp.refused(format('select public.hospital_mortuary(%L)', z)) x;
  perform pg_temp.me(1); c := public.hospital_mortuary(z)->>'next_code'; b := public.hospital_mortuary_act(z, 'receive', jsonb_build_object('bracelet', c, 'name', 'حالة تجربة', 'national_no', '00000000004321', 'source', 'outside', 'died_at', now_, 'in_at', now_)); k := (b->'cases'->0->>'id')::uuid;
  insert into dry(step, ok, actual) values ('the national number is masked in the board', position('00000000004321' in b::text) = 0, b->'cases'->0->>'national');
  insert into dry(step, ok, actual) select 'its opening is refused without the duty', x = '', x from pg_temp.refused(format('select public.hospital_mortuary_identity(%L, %L, %L, %L)', z, k, 'number', 'مطابقة الهوية')) x;
  insert into dry(step, ok, actual) select 'no release before the washing is recorded', x = '', x from pg_temp.refused(format('select public.hospital_mortuary_act(%L, %L, %L)', z, 'release', jsonb_build_object('id', k, 'bracelet', c)), 'P0001') x;
  perform public.hospital_mortuary_act(z, 'wash', jsonb_build_object('id', k, 'bracelet', c, 'washer', 'مغسل تجربة', 'started_at', now_, 'ended_at', now_));
  perform public.hospital_mortuary_act(z, 'release', jsonb_build_object('id', k, 'bracelet', c, 'belongings', 'لا توجد', 'receiver', 'مستلم تجربة', 'relation', 'أخ', 'paper_no', '000', 'picture', pic, 'sig', s));
  insert into dry(step, ok, actual) select 'the one who wrote the release cannot sign it', x = '', x from pg_temp.refused(format('select public.hospital_mortuary_act(%L, %L, %L)', z, 'sign', jsonb_build_object('id', k, 'bracelet', c, 'ok', true, 'sig', s))) x;
  perform pg_temp.me(2); b := public.hospital_mortuary_act(z, 'sign', jsonb_build_object('id', k, 'bracelet', c, 'ok', true, 'sig', s)); insert into dry(step, ok, actual) values ('the supervisor''s signature completes it', b->'cases'->0->>'out_at' is not null, null);
  perform pg_temp.me(3); perform public.hospital_mortuary_identity(z, k, 'card', 'إجراء قانوني'); insert into dry(step, ok, actual) select 'an opening is written down', count(*) = 1, count(*)::text from hospital.private_views where service = 'mortuary';
end $$;
-- the way back
set local lock_timeout = '5s';
do $$ begin
  if exists (select 1 from hospital.branches where not setup_mode) then raise exception 'فيه فرع خرج من وضع التجهيز: احفظ بياناته الأول'; end if;
end $$;
drop function public.hospital_mortuary(uuid, date), public.hospital_mortuary_identity(uuid, uuid, text, text), public.hospital_mortuary_act(uuid, text, jsonb);
drop function hospital.mortuary_board(uuid, date);
drop table hospital.mortuary_releases, hospital.mortuary_washing, hospital.mortuary_cases;
delete from hospital.private_views where service = 'mortuary';
delete from hospital.files where service = 'mortuary';
delete from hospital.approval_steps where approval_id in (select id from hospital.approvals where service = 'mortuary');
delete from hospital.approvals where service = 'mortuary';
delete from hospital.notice_seen where notice_id in (select id from hospital.notices where service = 'mortuary');
delete from hospital.notices where service = 'mortuary';
delete from hospital.audit where service = 'mortuary';
delete from hospital.settings where key in (select key from hospital.setting_keys where service = 'mortuary');
delete from hospital.setting_history where key in (select key from hospital.setting_keys where service = 'mortuary');
delete from hospital.setting_keys where service = 'mortuary';
update hospital.duties set services = array_remove(services, 'mortuary') where 'mortuary' = any(services) and cardinality(services) > 1;
delete from hospital.assignments where duty in (select code from hospital.duties where services = array['mortuary']);
delete from hospital.duties where services = array['mortuary'];
delete from hospital.numbers where kind = 'mortuary';
delete from hospital.branch_services where service = 'mortuary';
delete from hospital.services where code = 'mortuary';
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
