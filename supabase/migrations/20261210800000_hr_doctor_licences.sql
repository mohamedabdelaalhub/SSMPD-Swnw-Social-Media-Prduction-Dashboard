-- HR «تراخيص الأطباء» — practice licences of doctors + expiry alerts (owner 2026-12-10, mockup #1352 approved «نموذج التراخيص موافق
-- عليه»; decision file 02-work-and-accounts/2026-12-10-hr-credentials-basics.md). ADDITIVE ONLY: 2 new tables, 1 private bucket,
-- new functions, and one more layer on the bell (the previous inbox body is kept, renamed, and comes back in the rollback).
--
-- Owner's rules:
--   * one type for now: «ترخيص مزاولة المهنة» (kind = 'practice'); it must exist for every doctor (people.kind doctor / both, not ended)
--     — a doctor without one is «ناقص»;
--   * only HR enters it (has_hr_access; super_admin as the owner) — never their own;
--   * the expiry date is OPTIONAL: either a date copied from the real licence, or the box «مش مكتوب عليه تاريخ انتهاء» (no_expiry);
--     one of the two is required, so HR has to look at the licence. no_expiry = no alert at all;
--   * alerts 30 days before, again 7 days before, red when expired — alerts only, nothing is blocked (scheduling untouched);
--   * who sees what: owner / financial manager / HR → every branch; the branch manager (a general_manager login, scoped by
--     admin_branches → my_branch_ids()) → only the doctors whose primary branch (people.branch_id) is his; the doctor → his own.
-- Bell: type 'hr_licence', key hr_licence:<licence id>:30|7|exp — only the latest stage reached, shown for 60 days after it.
-- RPC public.hr_licences(p_action, p_payload): board / person / mine / save / renew.
-- Photo of the licence: private bucket «hr-licences», <person_id>/<uuid>.<jpg|png|webp|pdf>, 5 MB; INSERT = the licence editor,
-- SELECT = whoever may read that doctor's licence; no UPDATE / DELETE policy (append-only). The browser reads it with a short signed URL.
-- Rollback: supabase/rollbacks/20261210800000_hr_doctor_licences.rollback.sql.
begin;
do $g$ begin
  if to_regclass('clinic_people.people') is null or to_regprocedure('public.my_branch_ids()') is null
     or to_regprocedure('public.sees_all_branches()') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'طبّق الموارد البشرية والفروع الأول'; end if;
  if not exists (select 1 from information_schema.columns where table_schema = 'clinic_people' and table_name = 'people' and column_name = 'branch_id') then
    raise exception 'طبّق 20261210520000 (فرع الموظف) الأول'; end if;
  if to_regclass('clinic_people.licences') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then raise exception 'Storage مش موجود على السيرفر'; end if;
end $g$;

create table clinic_people.licences(
  id uuid primary key default gen_random_uuid(),
  person_id uuid not null references clinic_people.people(id),
  kind text not null default 'practice' check (kind = 'practice'),
  number text not null check (length(btrim(number)) between 2 and 60),
  issuer text not null default 'وزارة الصحة' check (length(btrim(issuer)) between 2 and 120),
  issued_on date,
  expires_on date,
  no_expiry boolean not null default false,
  file_path text check (file_path is null or file_path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|pdf)$'),
  note text not null default '' check (length(note) <= 500),
  status text not null default 'current' check (status in ('current', 'replaced')),
  replaced_by uuid references clinic_people.licences(id) deferrable initially deferred,
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (no_expiry = (expires_on is null)),
  check (expires_on is null or issued_on is null or expires_on > issued_on),
  check ((status = 'replaced') = (replaced_by is not null)));
create unique index licences_one_current on clinic_people.licences(person_id, kind) where status = 'current';
create index licences_person on clinic_people.licences(person_id, created_at desc);

create table clinic_people.licence_log(
  id bigserial primary key,
  licence_id uuid not null references clinic_people.licences(id),
  person_id uuid not null references clinic_people.people(id),
  action text not null check (action in ('add', 'edit', 'renew')),
  before jsonb,
  after jsonb not null,
  actor uuid not null references public.admins(id),
  at timestamptz not null default now());
create index licence_log_person on clinic_people.licence_log(person_id, at desc);
alter table clinic_people.licences enable row level security;
alter table clinic_people.licence_log enable row level security;
revoke all on clinic_people.licences, clinic_people.licence_log from public, anon, authenticated;
revoke all on sequence clinic_people.licence_log_id_seq from public, anon, authenticated;

-- who may enter licences: HR (has_hr_access) or the owner (super_admin)
create function clinic_people.licence_editor() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and exists (select 1 from public.admins a where a.id = public.my_admin_id() and a.active
    and (a.has_hr_access or public.has_role('super_admin'))) $$;
-- every branch: editor, owner, financial manager
create function clinic_people.licence_all() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_people.licence_editor() or (public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('financial_manager'))) $$;
-- may read this doctor's licence (not counting his own)
create function clinic_people.licence_sees(p_person uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (clinic_people.licence_all()
    or (public.has_role('general_manager') and exists (select 1 from clinic_people.people p where p.id = p_person and p.branch_id = any(public.my_branch_ids())))) $$;
create function clinic_people.licence_today() returns date language sql stable set search_path = pg_catalog as $$
  select (now() at time zone 'Africa/Cairo')::date $$;
-- missing / no_expiry / valid / soon (≤ 30 days) / expired (the expiry day itself is still valid)
create function clinic_people.licence_state(p_has boolean, p_expires date) returns text language sql stable set search_path = pg_catalog as $$
  select case when not coalesce(p_has, false) then 'missing' when p_expires is null then 'no_expiry'
    when p_expires < clinic_people.licence_today() then 'expired' when p_expires <= clinic_people.licence_today() + 30 then 'soon' else 'valid' end $$;
revoke all on function clinic_people.licence_editor(), clinic_people.licence_all(), clinic_people.licence_sees(uuid),
  clinic_people.licence_today(), clinic_people.licence_state(boolean, date) from public, anon, authenticated;

create function clinic_people.licence_json(l clinic_people.licences) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when l.id is null then null else jsonb_build_object('id', l.id, 'person_id', l.person_id, 'kind', l.kind, 'number', l.number, 'issuer', l.issuer,
    'issued_on', l.issued_on, 'expires_on', l.expires_on, 'no_expiry', l.no_expiry, 'file_path', l.file_path, 'note', l.note, 'status', l.status,
    'state', clinic_people.licence_state(true, l.expires_on),
    'days_left', case when l.expires_on is null then null else l.expires_on - clinic_people.licence_today() end,
    'created_at', l.created_at, 'updated_at', l.updated_at) end $$;
revoke all on function clinic_people.licence_json(clinic_people.licences) from public, anon, authenticated;

-- the photo bucket
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('hr-licences', 'hr-licences', false, 5242880, array['image/jpeg', 'image/png', 'image/webp', 'application/pdf']::text[])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
create function public.hr_licence_file_allowed(p_name text, p_write boolean) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|png|webp|pdf)$'
    and public.my_admin_id() is not null
    and exists (select 1 from clinic_people.people p where p.id::text = split_part(p_name, '/', 1) and p.kind in ('doctor', 'both')
      and case when p_write then clinic_people.licence_editor() and p.admin_id is distinct from public.my_admin_id()
               else clinic_people.licence_sees(p.id) or p.admin_id = public.my_admin_id() end) $$;
revoke all on function public.hr_licence_file_allowed(text, boolean) from public, anon;
grant execute on function public.hr_licence_file_allowed(text, boolean) to authenticated;
drop policy if exists hr_licences_insert on storage.objects;
create policy hr_licences_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'hr-licences' and public.hr_licence_file_allowed(name, true));
drop policy if exists hr_licences_select on storage.objects;
create policy hr_licences_select on storage.objects for select to authenticated
  using (bucket_id = 'hr-licences' and public.hr_licence_file_allowed(name, false));
-- deliberately NO update / delete policy: a licence photo is never replaced or removed from the browser

-- one doctor's card: licence + older ones + log
create function clinic_people.licence_person(p_person uuid, p_log boolean) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare pr clinic_people.people%rowtype; cur clinic_people.licences%rowtype;
begin
  select * into pr from clinic_people.people where id = p_person;
  if not found then raise exception 'الملف غير موجود' using errcode = '42501'; end if;
  if pr.kind not in ('doctor', 'both') then return jsonb_build_object('person_id', pr.id, 'is_doctor', false); end if;
  select * into cur from clinic_people.licences where person_id = pr.id and kind = 'practice' and status = 'current';
  return jsonb_build_object('person_id', pr.id, 'is_doctor', true, 'full_name', pr.full_name,
    'can_edit', clinic_people.licence_editor() and pr.admin_id is distinct from public.my_admin_id() and pr.status <> 'ended',
    'state', clinic_people.licence_state(cur.id is not null, cur.expires_on), 'licence', clinic_people.licence_json(cur),
    'older', coalesce((select jsonb_agg(clinic_people.licence_json(o) order by o.created_at desc) from clinic_people.licences o
                        where o.person_id = pr.id and o.status = 'replaced'), '[]'::jsonb),
    'log', case when p_log then coalesce((select jsonb_agg(jsonb_build_object('action', g.action, 'at', g.at, 'by', coalesce(a.name, ''),
                   'number', g.after->>'number', 'expires_on', g.after->>'expires_on', 'no_expiry', (g.after->>'no_expiry')::boolean) order by g.at desc, g.id desc)
                 from clinic_people.licence_log g left join public.admins a on a.id = g.actor where g.person_id = pr.id), '[]'::jsonb) else '[]'::jsonb end);
end $$;
revoke all on function clinic_people.licence_person(uuid, boolean) from public, anon, authenticated;

-- validated fields of a save / renew
create function clinic_people.licence_fields(p jsonb, p_person uuid, p_old_path text) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare num text := btrim(coalesce(p->>'number', '')); iss text := btrim(coalesce(nullif(p->>'issuer', ''), 'وزارة الصحة'));
  i date; e date; ne boolean := coalesce((p->>'no_expiry')::boolean, false); fp text := nullif(btrim(coalesce(p->>'file_path', '')), '');
  nt text := btrim(coalesce(p->>'note', ''));
begin
  begin i := nullif(p->>'issued_on', '')::date; e := nullif(p->>'expires_on', '')::date;
  exception when others then raise exception 'التاريخ مش مظبوط' using errcode = '22023'; end;
  if length(num) < 2 or length(num) > 60 then raise exception 'اكتب رقم الترخيص' using errcode = '22023'; end if;
  if length(iss) > 120 then raise exception 'اسم الجهة طويل' using errcode = '22023'; end if;
  if length(nt) > 500 then raise exception 'الملاحظة طويلة' using errcode = '22023'; end if;
  if ne and e is not null then raise exception 'يا إما تاريخ انتهاء يا إما «مش مكتوب عليه تاريخ انتهاء» — مش الاتنين' using errcode = '22023'; end if;
  if not ne and e is null then raise exception 'اكتب تاريخ الانتهاء من الترخيص، أو علّم «مش مكتوب عليه تاريخ انتهاء»' using errcode = '22023'; end if;
  if e is not null and i is not null and e <= i then raise exception 'تاريخ الانتهاء لازم يبقى بعد تاريخ الإصدار' using errcode = '22023'; end if;
  if i is not null and i > clinic_people.licence_today() then raise exception 'تاريخ الإصدار لسه مجاش' using errcode = '22023'; end if;
  if fp is not null and fp is distinct from p_old_path then
    if split_part(fp, '/', 1) <> p_person::text or not exists (select 1 from storage.objects so where so.bucket_id = 'hr-licences' and so.name = fp) then
      raise exception 'صورة الترخيص مش متسجلة — ارفعها تاني' using errcode = '22023'; end if;
  end if;
  return jsonb_build_object('number', num, 'issuer', iss, 'issued_on', i, 'expires_on', e, 'no_expiry', ne, 'file_path', fp, 'note', nt);
end $$;
revoke all on function clinic_people.licence_fields(jsonb, uuid, text) from public, anon, authenticated;

create function public.hr_licences(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a text := lower(coalesce(p_action, '')); p jsonb := coalesce(p_payload, '{}'::jsonb);
  pid uuid; pr clinic_people.people%rowtype; cur clinic_people.licences%rowtype; f jsonb; nid uuid; rows jsonb; viewer boolean;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if a = 'mine' then
    select * into pr from clinic_people.people where admin_id = me and status <> 'ended' order by created_at limit 1;
    if not found then return jsonb_build_object('is_doctor', false); end if;
    return clinic_people.licence_person(pr.id, false) - 'can_edit' || jsonb_build_object('can_edit', false);
  end if;
  viewer := clinic_people.licence_all() or public.has_role('general_manager');
  if a = 'board' then
    if not viewer then raise exception 'الشاشة دي للموارد البشرية والإدارة' using errcode = '42501'; end if;
    select coalesce(jsonb_agg(x order by (x->>'rank')::int, x->>'full_name'), '[]'::jsonb) into rows from (
      select jsonb_build_object('person_id', d.id, 'code', d.code, 'full_name', d.full_name, 'department', d.department, 'branch_id', d.branch_id,
               'branch_name', coalesce(b.name_ar, ''), 'state', clinic_people.licence_state(l.id is not null, l.expires_on), 'licence', clinic_people.licence_json(l),
               'can_edit', clinic_people.licence_editor() and d.admin_id is distinct from me,
               'rank', case clinic_people.licence_state(l.id is not null, l.expires_on) when 'expired' then 0 when 'soon' then 1 when 'missing' then 2 when 'no_expiry' then 3 else 4 end) x
        from clinic_people.people d
        left join clinic_people.licences l on l.person_id = d.id and l.kind = 'practice' and l.status = 'current'
        left join clinic_finance.branch_list b on b.id = d.branch_id
       where d.kind in ('doctor', 'both') and d.status <> 'ended' and clinic_people.licence_sees(d.id)) q;
    return jsonb_build_object('today', clinic_people.licence_today(), 'can_edit', clinic_people.licence_editor(), 'all_branches', clinic_people.licence_all(),
      'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name_ar) order by b.sort) from clinic_finance.branch_list b
                             where b.active and (clinic_people.licence_all() or b.id = any(public.my_branch_ids()))), '[]'::jsonb),
      'doctors', rows,
      'counts', jsonb_build_object(
        'expired', (select count(*) from jsonb_array_elements(rows) r where r->>'state' = 'expired'),
        'soon', (select count(*) from jsonb_array_elements(rows) r where r->>'state' = 'soon'),
        'ok', (select count(*) from jsonb_array_elements(rows) r where r->>'state' in ('valid', 'no_expiry')),
        'missing', (select count(*) from jsonb_array_elements(rows) r where r->>'state' = 'missing')));
  end if;
  begin pid := nullif(p->>'person_id', '')::uuid; exception when others then pid := null; end;
  if pid is null then raise exception 'اختار الطبيب' using errcode = '22023'; end if;
  select * into pr from clinic_people.people where id = pid;
  if not found then raise exception 'الملف غير موجود' using errcode = '42501'; end if;
  if a = 'person' then
    if pr.admin_id = me then return clinic_people.licence_person(pid, false) - 'can_edit' || jsonb_build_object('can_edit', false); end if;
    if not clinic_people.licence_sees(pid) then raise exception 'مش مسموحلك تشوف ترخيص الطبيب ده' using errcode = '42501'; end if;
    return clinic_people.licence_person(pid, true);
  end if;
  if a not in ('save', 'renew') then raise exception 'إجراء غير معروف' using errcode = '22023'; end if;
  if not clinic_people.licence_editor() then raise exception 'تسجيل التراخيص للموارد البشرية بس' using errcode = '42501'; end if;
  if pr.admin_id = me then raise exception 'مينفعش تسجّل ترخيصك بنفسك — زميلك في الموارد البشرية يسجّله' using errcode = '42501'; end if;
  if pr.kind not in ('doctor', 'both') then raise exception 'الترخيص ده للأطباء بس' using errcode = '22023'; end if;
  if pr.status = 'ended' then raise exception 'الطبيب ده خلّص شغله' using errcode = '22023'; end if;
  select * into cur from clinic_people.licences where person_id = pid and kind = 'practice' and status = 'current' for update;
  if a = 'save' then
    if cur.id is null then
      if nullif(p->>'licence_id', '') is not null then raise exception 'الترخيص اتغيّر — افتح الملف تاني' using errcode = '40001'; end if;
      f := clinic_people.licence_fields(p, pid, null);
      insert into clinic_people.licences(person_id, number, issuer, issued_on, expires_on, no_expiry, file_path, note, created_by, updated_by)
      values (pid, f->>'number', f->>'issuer', (f->>'issued_on')::date, (f->>'expires_on')::date, (f->>'no_expiry')::boolean, f->>'file_path', f->>'note', me, me)
      returning id into nid;
      insert into clinic_people.licence_log(licence_id, person_id, action, before, after, actor) values (nid, pid, 'add', null, f, me);
    else
      if nullif(p->>'licence_id', '') is distinct from cur.id::text then
        raise exception 'الطبيب ليه ترخيص متسجل — استخدم «تعديل» أو «تجديد»' using errcode = '40001'; end if;
      f := clinic_people.licence_fields(p, pid, cur.file_path);
      update clinic_people.licences set number = f->>'number', issuer = f->>'issuer', issued_on = (f->>'issued_on')::date, expires_on = (f->>'expires_on')::date,
        no_expiry = (f->>'no_expiry')::boolean, file_path = coalesce(f->>'file_path', cur.file_path), note = f->>'note', updated_by = me, updated_at = now()
       where id = cur.id;
      insert into clinic_people.licence_log(licence_id, person_id, action, before, after, actor)
      values (cur.id, pid, 'edit', clinic_people.licence_json(cur) - 'state' - 'days_left', f, me);
      nid := cur.id;
    end if;
  else -- renew: the old one stays in the history, the new one becomes current
    if cur.id is null or nullif(p->>'licence_id', '') is distinct from cur.id::text then
      raise exception 'مفيش ترخيص حالي للتجديد — افتح الملف تاني' using errcode = '40001'; end if;
    f := clinic_people.licence_fields(p, pid, null);
    if (f->>'expires_on')::date is not null and cur.expires_on is not null and (f->>'expires_on')::date <= cur.expires_on then
      raise exception 'تاريخ الانتهاء الجديد لازم يبقى بعد القديم (%)', to_char(cur.expires_on, 'YYYY-MM-DD') using errcode = '22023'; end if;
    -- old → replaced (pointing at the new one; the FK is checked at commit), then the new one becomes the current one
    nid := gen_random_uuid();
    update clinic_people.licences set status = 'replaced', replaced_by = nid, updated_by = me, updated_at = now() where id = cur.id;
    insert into clinic_people.licences(id, person_id, number, issuer, issued_on, expires_on, no_expiry, file_path, note, created_by, updated_by)
    values (nid, pid, f->>'number', f->>'issuer', (f->>'issued_on')::date, (f->>'expires_on')::date, (f->>'no_expiry')::boolean, f->>'file_path', f->>'note', me, me);
    insert into clinic_people.licence_log(licence_id, person_id, action, before, after, actor)
    values (nid, pid, 'renew', clinic_people.licence_json(cur) - 'state' - 'days_left', f, me);
  end if;
  return clinic_people.licence_person(pid, true) || jsonb_build_object('saved_id', nid);
end $$;
revoke all on function public.hr_licences(text, jsonb) from public, anon;
grant execute on function public.hr_licences(text, jsonb) to authenticated;

-- the bell: one notice per licence — the latest stage reached (30 days / 7 days / expired), shown for 60 days after that day
create function clinic_people.licence_notices_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); t date := clinic_people.licence_today(); rd text[] := '{}'; out_rows jsonb;
begin
  if me is null then return '[]'::jsonb; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'select coalesce(array_agg(notice_key), ''{}'') from public.personal_notice_reads where admin_id = $1 and notice_key like ''hr_licence:%''' into rd using me;
  end if;
  with l as (
    select l.id, l.expires_on, p.full_name, p.admin_id = me as own, coalesce(b.name_ar, '') as branch
      from clinic_people.licences l join clinic_people.people p on p.id = l.person_id
      left join clinic_finance.branch_list b on b.id = p.branch_id
     where l.status = 'current' and l.expires_on is not null and p.kind in ('doctor', 'both') and p.status <> 'ended'
       and l.expires_on <= t + 30 and l.expires_on >= t - 60
       and (p.admin_id = me or clinic_people.licence_sees(p.id))),
  s as (
    select l.*, case when l.expires_on < t then 'exp' when l.expires_on <= t + 7 then '7' else '30' end as stage from l),
  n as (
    select s.*, case s.stage when 'exp' then s.expires_on + 1 when '7' then s.expires_on - 7 else s.expires_on - 30 end as day from s)
  select coalesce(jsonb_agg(jsonb_build_object('key', 'hr_licence:' || n.id || ':' || n.stage, 'type', 'hr_licence', 'id', n.id::text,
           'at', ((n.day::timestamp + time '08:00') at time zone 'Africa/Cairo'), 'native_read', false,
           'message', case when n.own then
               case n.stage when 'exp' then '🪪 ترخيص مزاولة المهنة بتاعك انتهى يوم ' || to_char(n.expires_on, 'YYYY-MM-DD') || ' — ابعت التجديد للموارد البشرية'
                 else '🪪 ترخيص مزاولة المهنة بتاعك هينتهي يوم ' || to_char(n.expires_on, 'YYYY-MM-DD') || ' — ابعت التجديد للموارد البشرية' end
             else case n.stage when 'exp' then '🪪 ترخيص منتهي: ' || n.full_name || coalesce(nullif(' · ' || n.branch, ' · '), '') || ' — انتهى يوم ' || to_char(n.expires_on, 'YYYY-MM-DD')
                 when '7' then '🪪 باقي أسبوع على انتهاء ترخيص ' || n.full_name || coalesce(nullif(' · ' || n.branch, ' · '), '') || ' — ' || to_char(n.expires_on, 'YYYY-MM-DD')
                 else '🪪 ترخيص هينتهي بعد شهر: ' || n.full_name || coalesce(nullif(' · ' || n.branch, ' · '), '') || ' — ' || to_char(n.expires_on, 'YYYY-MM-DD') end end,
           'read', ('hr_licence:' || n.id || ':' || n.stage) = any(rd)) order by n.day desc), '[]'::jsonb)
    into out_rows from n where n.day <= t and n.day > t - 60;
  return out_rows;
end $$;
create function clinic_people.licence_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_people.licence_notices_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function clinic_people.licence_notices_feed(), clinic_people.licence_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no licence notices in the bell'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_hr_licences;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_people.licence_inbox_merge(clinic_finance.home_inbox_before_hr_licences())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_hr_licences() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    alter function public.personal_home_inbox() rename to home_inbox_before_hr_licences;
    alter function public.home_inbox_before_hr_licences() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_people.licence_inbox_merge(clinic_finance.home_inbox_before_hr_licences())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_hr_licences() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no licence notices in the bell'; end if;
end $$;

-- open one bell notice: the licence (only for someone who may read it)
create function public.hr_licence_notice(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); l clinic_people.licences%rowtype; pr clinic_people.people%rowtype;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  select * into l from clinic_people.licences where id = p_id;
  if found then select * into pr from clinic_people.people where id = l.person_id; end if;
  if l.id is null or not (pr.admin_id = me or clinic_people.licence_sees(pr.id)) then
    raise exception 'الإشعار ده مش ليك أو مش موجود' using errcode = '42501'; end if;
  return jsonb_build_object('own', pr.admin_id = me, 'full_name', pr.full_name, 'person_id', pr.id, 'licence', clinic_people.licence_json(l),
    'current', l.status = 'current', 'can_open_board', clinic_people.licence_all() or public.has_role('general_manager'));
end $$;
revoke all on function public.hr_licence_notice(uuid) from public, anon;
grant execute on function public.hr_licence_notice(uuid) to authenticated;

commit;
