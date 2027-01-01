-- Hospital support, service 4: mortuary (owner 2026-12-29). A draft: the branch switch stays off (20261230100000).
-- Receiving with a case code on a bracelet, identity, washing and shrouding, belongings, release with the number of the burial permit or the death certificate and two signatures.
-- New tables in the private schema «hospital» and three public functions. No existing table, function or policy changes.
--   The national number and the receiver's identity picture are never in a list: masked, and opened by the duty mortuary_id_viewer with a reason; each opening is logged.
--   The bracelet must match the case at every step. The release is written by one person and completed by the supervisor's signature from another account.
--   Nobody is released before the washing is recorded, from its start to its end.
--   Not decided, so nothing is assumed: which papers the law asks for, whether a number alone is enough, how long records and identity copies are kept.
--   The supplies are written here only: the stores are not touched by this file.
-- Rollback: supabase/rollbacks/20261230125000_hospital_mortuary.rollback.sql · PGlite: tests/hospital-mortuary-sql.cjs · Live dry-run: tests/hospital-mortuary-live-rollback.sql
begin;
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
commit;
