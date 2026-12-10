-- Live dry-run for 20261210950000_hr_doctor_licences.sql («تراخيص الأطباء», owner 2026-12-10, mockup #1352 approved). ONE transaction
-- ending in ROLLBACK, run as postgres. The migration body and the rollback body are copied verbatim between the markers
-- (tests/hr-doctor-licences-sql.cjs checks it). Nothing is uploaded and no real doctor's data is touched: the 2 doctors are temp files
-- made inside the transaction («طبيب تجربة …»), every row is rolled back.
-- Accounts: the real first super_admin (no «Admin Test»); 4 THROW-AWAY logins created inside the transaction (auth.users + admins,
-- «…-dryrun-…@invalid.test»): «HR» (reception + has_hr_access), «branch manager Zamzam» (general_manager + admin_branches = Zamzam),
-- «the doctor» (reception, linked to the Sono temp doctor) and «plain» (reception) — all rolled back.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   A. board: owner sees both temp doctors (missing) and can_edit; HR can_edit; the Zamzam manager sees the Zamzam doctor only, can_edit
--      false; the doctor login and anon are refused; anon has no EXECUTE;
--   B. save: the Zamzam manager refused; HR refused without expiry AND without the box; HR saves the Sono doctor (expires in 20 days) and
--      the Zamzam doctor (no expiry box); a second «save» without licence_id refused; the log has the rows;
--   C. scope: the Zamzam manager reads the Zamzam doctor, is refused the Sono one; the doctor reads his own (mine) read-only;
--   D. bell (the REAL personal_home_inbox chain): the doctor gets «بتاعك هينتهي»; the owner gets the Sono doctor at stage 30; the Zamzam
--      manager gets nothing (his doctor has no expiry); a non-doctor plain login's inbox is identical before / after the migration;
--   E. renew: HR renews the Sono doctor → one current, the old one in «older», log «renew»; the doctor's bell notice is gone;
--   F. the rollback refuses while licences exist; after deleting the temp rows it restores the bell chain (same body as before) and drops
--      every function, both tables and the empty bucket.
begin;
create temp table lc_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table lc_people(label text, admin_id uuid, user_id uuid) on commit drop;
create temp table lc_r(n serial, r text) on commit drop;
create temp table lc_ids(label text primary key, id uuid) on commit drop;
do $p$
declare k text; u uuid; a uuid; owner_id uuid;
begin
  insert into lc_people select 'sa', xa.id, xa.user_id from public.admins xa where xa.active and xa.user_id is not null and xa.role = 'super_admin' and coalesce(xa.name, '') <> 'Admin Test' order by xa.created_at, xa.id limit 1;
  if not exists (select 1 from lc_people where label = 'sa') then raise exception 'no super_admin login to test with'; end if;
  if not exists (select 1 from clinic_finance.branch_list where id = 'b0000000-0000-4000-8000-000000000002' and active) then raise exception 'Zamzam branch not active'; end if;
  -- 4 throw-away logins made inside this transaction (auth user + admins row), never depending on how many real logins exist
  foreach k in array array['hr', 'gmz', 'doc', 'plain'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'lic-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'lic-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة تراخيص ' || k || ' (rollback)',
              case k when 'gmz' then 'general_manager' else 'reception' end, true)
      returning id into a;
    insert into lc_people values (k, a, u);
  end loop;
  set local session_replication_role = replica;
  update public.admins set has_hr_access = true where id = (select admin_id from lc_people where label = 'hr');
  set local session_replication_role = origin;
  delete from public.admin_branches where admin_id = (select admin_id from lc_people where label = 'gmz');
  insert into public.admin_branches(admin_id, branch_id) values ((select admin_id from lc_people where label = 'gmz'), 'b0000000-0000-4000-8000-000000000002');
  if not (select has_hr_access from public.admins where id = (select admin_id from lc_people where label = 'hr')) then raise exception 'temp HR login has no has_hr_access'; end if;
  select admin_id into owner_id from lc_people where label = 'sa';
  insert into clinic_people.people(admin_id, full_name, kind, department, branch_id, created_by)
  values ((select admin_id from lc_people where label = 'doc'), 'طبيب تجربة سونو', 'doctor', 'الباطنة', public.default_branch_id(), owner_id);
  insert into lc_ids select 'dso', id from clinic_people.people where admin_id = (select admin_id from lc_people where label = 'doc');
  insert into clinic_people.people(full_name, kind, department, branch_id, created_by)
  values ('طبيب تجربة زمزم', 'doctor', 'العظام', 'b0000000-0000-4000-8000-000000000002', owner_id);
  insert into lc_ids select 'dzm', id from clinic_people.people where full_name = 'طبيب تجربة زمزم' order by created_at desc limit 1;
end $p$;
create function pg_temp.lc_sign(p_label text) returns void language plpgsql as $f$
declare u uuid;
begin
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  if p_label = 'none' then return; end if;
  select fp.user_id into u from lc_people fp where fp.label = p_label;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
end $f$;
create function pg_temp.lc_try(p_label text, p_sql text) returns text language plpgsql as $f$
declare v jsonb;
begin
  perform pg_temp.lc_sign(p_label);
  begin
    execute p_sql into v;
    perform pg_temp.lc_sign('none'); insert into lc_r(r) values (coalesce(v::text, 'OK')); return coalesce(v::text, 'OK');
  exception when others then perform pg_temp.lc_sign('none'); insert into lc_r(r) values ('ERR ' || sqlstate || ' ' || sqlerrm); return 'ERR ' || sqlstate || ' ' || sqlerrm; end;
end $f$;
create function pg_temp.lc_id(p text) returns text language sql as $f$ select id::text from lc_ids where label = p $f$;
create temp table lc_before(plain_inbox text, chain text) on commit drop;
insert into lc_before select pg_temp.lc_try('plain', 'select public.personal_home_inbox()'),
  coalesce(pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')), '') || '#' || coalesce(pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')), '');
create function pg_temp.lc_j(p text) returns jsonb language plpgsql as $f$ begin return p::jsonb; exception when others then return jsonb_build_object('error', p); end $f$;
-- >>> body >>>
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
               case n.stage when 'exp' then 'ترخيص مزاولة المهنة بتاعك انتهى يوم ' || to_char(n.expires_on, 'YYYY-MM-DD') || ' — ابعت التجديد للموارد البشرية'
                 else 'ترخيص مزاولة المهنة بتاعك هينتهي يوم ' || to_char(n.expires_on, 'YYYY-MM-DD') || ' — ابعت التجديد للموارد البشرية' end
             else case n.stage when 'exp' then 'ترخيص منتهي: ' || n.full_name || coalesce(nullif(' · ' || n.branch, ' · '), '') || ' — انتهى يوم ' || to_char(n.expires_on, 'YYYY-MM-DD')
                 when '7' then 'باقي أسبوع على انتهاء ترخيص ' || n.full_name || coalesce(nullif(' · ' || n.branch, ' · '), '') || ' — ' || to_char(n.expires_on, 'YYYY-MM-DD')
                 else 'ترخيص هينتهي بعد شهر: ' || n.full_name || coalesce(nullif(' · ' || n.branch, ' · '), '') || ' — ' || to_char(n.expires_on, 'YYYY-MM-DD') end end,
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
-- <<< body <<<
-- A
insert into lc_res(step, ok, detail) select 'A anon has no EXECUTE', not has_function_privilege('anon', 'public.hr_licences(text,jsonb)', 'execute'), '';
select pg_temp.lc_try('sa', 'select public.hr_licences(''board'')');
insert into lc_res(step, ok, detail) select 'A owner board: both temp doctors missing, can_edit',
  (select count(*) from jsonb_array_elements(pg_temp.lc_j(r)->'doctors') d where d->>'person_id' in (pg_temp.lc_id('dso'), pg_temp.lc_id('dzm')) and d->>'state' = 'missing') = 2
  and (pg_temp.lc_j(r)->>'can_edit')::boolean, left(r, 200) from lc_r order by n desc limit 1;
select pg_temp.lc_try('hr', 'select public.hr_licences(''board'')');
insert into lc_res(step, ok, detail) select 'A HR board can_edit', (pg_temp.lc_j(r)->>'can_edit')::boolean, left(r, 120) from lc_r order by n desc limit 1;
select pg_temp.lc_try('gmz', 'select public.hr_licences(''board'')');
insert into lc_res(step, ok, detail) select 'A Zamzam manager: Zamzam doctors only, cannot edit',
  not (pg_temp.lc_j(r)->>'can_edit')::boolean and (select bool_and(d->>'branch_id' = 'b0000000-0000-4000-8000-000000000002') from jsonb_array_elements(pg_temp.lc_j(r)->'doctors') d)
  and exists (select 1 from jsonb_array_elements(pg_temp.lc_j(r)->'doctors') d where d->>'person_id' = pg_temp.lc_id('dzm')), left(r, 200) from lc_r order by n desc limit 1;
select pg_temp.lc_try('doc', 'select public.hr_licences(''board'')');
insert into lc_res(step, ok, detail) select 'A the doctor login refused the board', r like 'ERR 42501%', r from lc_r order by n desc limit 1;
-- B
select pg_temp.lc_try('gmz', format('select public.hr_licences(''save'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dzm'), 'number', 'TEST-1', 'no_expiry', true)));
insert into lc_res(step, ok, detail) select 'B branch manager cannot save', r like 'ERR 42501%للموارد البشرية بس%', r from lc_r order by n desc limit 1;
select pg_temp.lc_try('hr', format('select public.hr_licences(''save'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dso'), 'number', 'TEST-1')));
insert into lc_res(step, ok, detail) select 'B no expiry and no box → refused', r like 'ERR 22023%مش مكتوب عليه تاريخ انتهاء%', r from lc_r order by n desc limit 1;
select pg_temp.lc_try('hr', format('select public.hr_licences(''save'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dso'), 'number', 'TEST-1', 'issued_on', '2024-03-01', 'expires_on', (clinic_people.licence_today() + 20)::text)));
insert into lc_res(step, ok, detail) select 'B HR saves the Sono doctor → soon, 20 days', pg_temp.lc_j(r)->>'state' = 'soon' and (pg_temp.lc_j(r)#>>'{licence,days_left}')::int = 20 and jsonb_array_length(pg_temp.lc_j(r)->'log') = 1, left(r, 200) from lc_r order by n desc limit 1;
insert into lc_ids select 'lso', (pg_temp.lc_j(r)#>>'{licence,id}')::uuid from lc_r order by n desc limit 1;
select pg_temp.lc_try('hr', format('select public.hr_licences(''save'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dzm'), 'number', 'TEST-2', 'no_expiry', true)));
insert into lc_res(step, ok, detail) select 'B HR saves the Zamzam doctor with no expiry', pg_temp.lc_j(r)->>'state' = 'no_expiry', left(r, 200) from lc_r order by n desc limit 1;
select pg_temp.lc_try('hr', format('select public.hr_licences(''save'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dso'), 'number', 'TEST-3', 'no_expiry', true)));
insert into lc_res(step, ok, detail) select 'B a second save without licence_id refused', r like 'ERR 40001%', r from lc_r order by n desc limit 1;
insert into lc_res(step, ok, detail) select 'B log rows = 2', (select count(*) from clinic_people.licence_log where person_id in (pg_temp.lc_id('dso')::uuid, pg_temp.lc_id('dzm')::uuid)) = 2, '';
-- C
select pg_temp.lc_try('gmz', format('select public.hr_licences(''person'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dzm'))));
insert into lc_res(step, ok, detail) select 'C Zamzam manager reads his doctor', pg_temp.lc_j(r)->>'state' = 'no_expiry' and not (pg_temp.lc_j(r)->>'can_edit')::boolean, left(r, 160) from lc_r order by n desc limit 1;
select pg_temp.lc_try('gmz', format('select public.hr_licences(''person'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dso'))));
insert into lc_res(step, ok, detail) select 'C Zamzam manager refused the Sono doctor', r like 'ERR 42501%', r from lc_r order by n desc limit 1;
select pg_temp.lc_try('doc', 'select public.hr_licences(''mine'')');
insert into lc_res(step, ok, detail) select 'C the doctor reads his own, read-only', (pg_temp.lc_j(r)#>>'{licence,id}') = pg_temp.lc_id('lso') and not (pg_temp.lc_j(r)->>'can_edit')::boolean and pg_temp.lc_j(r)->'log' = '[]'::jsonb, left(r, 160) from lc_r order by n desc limit 1;
-- D
select pg_temp.lc_try('doc', 'select public.personal_home_inbox()');
insert into lc_res(step, ok, detail) select 'D the doctor''s bell: «بتاعك هينتهي»', exists (select 1 from jsonb_array_elements(pg_temp.lc_j(r)->'notices') x where x->>'key' = 'hr_licence:' || pg_temp.lc_id('lso') || ':30' and x->>'message' like '%بتاعك هينتهي%'), left(r, 160) from lc_r order by n desc limit 1;
select pg_temp.lc_try('sa', 'select public.personal_home_inbox()');
insert into lc_res(step, ok, detail) select 'D the owner''s bell has the Sono doctor at 30 days', exists (select 1 from jsonb_array_elements(pg_temp.lc_j(r)->'notices') x where x->>'key' = 'hr_licence:' || pg_temp.lc_id('lso') || ':30'), left(r, 160) from lc_r order by n desc limit 1;
select pg_temp.lc_try('gmz', 'select public.personal_home_inbox()');
insert into lc_res(step, ok, detail) select 'D the Zamzam manager''s bell has no temp-doctor notice', not exists (select 1 from jsonb_array_elements(pg_temp.lc_j(r)->'notices') x where x->>'key' like 'hr_licence:' || pg_temp.lc_id('lso') || '%'), left(r, 160) from lc_r order by n desc limit 1;
insert into lc_res(step, ok, detail) select 'D a plain login''s inbox identical before / after', pg_temp.lc_try('plain', 'select public.personal_home_inbox()') = b.plain_inbox, left(b.plain_inbox, 120) from lc_before b;
select pg_temp.lc_try('doc', format('select public.hr_licence_notice(%L)', pg_temp.lc_id('lso')));
insert into lc_res(step, ok, detail) select 'D the doctor opens his notice (own, no board button)', (pg_temp.lc_j(r)->>'own')::boolean and not (pg_temp.lc_j(r)->>'can_open_board')::boolean, left(r, 160) from lc_r order by n desc limit 1;
select pg_temp.lc_try('gmz', format('select public.hr_licence_notice(%L)', pg_temp.lc_id('lso')));
insert into lc_res(step, ok, detail) select 'D the Zamzam manager cannot open a Sono licence notice', r like 'ERR 42501%', r from lc_r order by n desc limit 1;
select pg_temp.lc_try('sa', format('select public.hr_licence_notice(%L)', pg_temp.lc_id('lso')));
insert into lc_res(step, ok, detail) select 'D the owner opens it with the board button', (pg_temp.lc_j(r)->>'can_open_board')::boolean and not (pg_temp.lc_j(r)->>'own')::boolean, left(r, 160) from lc_r order by n desc limit 1;
-- E
select pg_temp.lc_try('hr', format('select public.hr_licences(''renew'', %L)', jsonb_build_object('person_id', pg_temp.lc_id('dso'), 'licence_id', pg_temp.lc_id('lso'), 'number', 'TEST-4', 'expires_on', (clinic_people.licence_today() + 1825)::text)));
insert into lc_res(step, ok, detail) select 'E renew: valid, the old one in «older», log renew', pg_temp.lc_j(r)->>'state' = 'valid' and (pg_temp.lc_j(r)#>>'{older,0,id}') = pg_temp.lc_id('lso') and pg_temp.lc_j(r)#>>'{log,0,action}' = 'renew'
  and (select count(*) from clinic_people.licences where person_id = pg_temp.lc_id('dso')::uuid and status = 'current') = 1, left(r, 200) from lc_r order by n desc limit 1;
select pg_temp.lc_try('doc', 'select public.personal_home_inbox()');
insert into lc_res(step, ok, detail) select 'E the doctor''s notice is gone after renewal', not exists (select 1 from jsonb_array_elements(pg_temp.lc_j(r)->'notices') x where x->>'type' = 'hr_licence'), left(r, 160) from lc_r order by n desc limit 1;
-- F
do $f$ begin
  begin
    if exists (select 1 from clinic_people.licences) then raise exception 'فيه تراخيص متسجلة'; end if;
    insert into lc_res(step, ok, detail) values ('F rollback guard sees the licences', false, 'no rows?');
  exception when others then insert into lc_res(step, ok, detail) values ('F rollback guard refuses while licences exist', sqlerrm like 'فيه تراخيص متسجلة%', sqlerrm); end;
end $f$;
delete from clinic_people.licence_log where person_id in (pg_temp.lc_id('dso')::uuid, pg_temp.lc_id('dzm')::uuid);
delete from clinic_people.licences where person_id in (pg_temp.lc_id('dso')::uuid, pg_temp.lc_id('dzm')::uuid);
set constraints all immediate; -- fire the deferred licence FK checks now, so the rollback body can drop the tables in this transaction
-- >>> rollback >>>
do $$ begin
  if to_regclass('clinic_people.licences') is not null and exists (select 1 from clinic_people.licences) then
    raise exception 'فيه تراخيص متسجلة — الرجوع هيمسحها. صدّرها الأول وبعدين امسحها يدوي لو المالك وافق'; end if;
end $$;

do $$ declare inner_def text; top_def text; begin
  if to_regprocedure('clinic_finance.home_inbox_before_hr_licences()') is not null then
    inner_def := case when to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null
                      then pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')) end;
    top_def := case when to_regprocedure('public.personal_home_inbox()') is not null
                    then pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')) end;
    if coalesce(inner_def, '') like '%licence_inbox_merge%' then
      drop function clinic_finance.home_inbox_before_unread_daily();
      alter function clinic_finance.home_inbox_before_hr_licences() rename to home_inbox_before_unread_daily;
    elsif coalesce(top_def, '') like '%licence_inbox_merge%' then
      drop function public.personal_home_inbox();
      alter function clinic_finance.home_inbox_before_hr_licences() set schema public;
      alter function public.home_inbox_before_hr_licences() rename to personal_home_inbox;
      grant execute on function public.personal_home_inbox() to authenticated;
    else
      raise exception 'سلسلة الجرس اتغيّرت بعد الملف ده — راجعها يدوي';
    end if;
  end if;
end $$;

drop function if exists public.hr_licence_notice(uuid);
drop function if exists clinic_people.licence_inbox_merge(jsonb);
drop function if exists clinic_people.licence_notices_feed();
drop function if exists public.hr_licences(text, jsonb);
drop function if exists clinic_people.licence_fields(jsonb, uuid, text);
drop function if exists clinic_people.licence_person(uuid, boolean);
drop policy if exists hr_licences_insert on storage.objects;
drop policy if exists hr_licences_select on storage.objects;
drop function if exists public.hr_licence_file_allowed(text, boolean);
delete from storage.buckets b where b.id = 'hr-licences' and not exists (select 1 from storage.objects o where o.bucket_id = 'hr-licences');
drop function if exists clinic_people.licence_json(clinic_people.licences);
drop table if exists clinic_people.licence_log;
drop table if exists clinic_people.licences;
drop function if exists clinic_people.licence_state(boolean, date);
drop function if exists clinic_people.licence_today();
drop function if exists clinic_people.licence_sees(uuid);
drop function if exists clinic_people.licence_all();
drop function if exists clinic_people.licence_editor();
-- <<< rollback <<<
insert into lc_res(step, ok, detail) select 'F rollback restores the bell chain and drops everything',
  (coalesce(pg_get_functiondef(to_regprocedure('clinic_finance.home_inbox_before_unread_daily()')), '') || '#' || coalesce(pg_get_functiondef(to_regprocedure('public.personal_home_inbox()')), '')) = b.chain
  and to_regprocedure('public.hr_licences(text,jsonb)') is null and to_regprocedure('public.hr_licence_notice(uuid)') is null
  and to_regprocedure('clinic_people.licence_notices_feed()') is null and to_regclass('clinic_people.licences') is null and to_regclass('clinic_people.licence_log') is null
  and not exists (select 1 from storage.buckets where id = 'hr-licences') and not exists (select 1 from pg_policies where policyname like 'hr_licences_%'), '' from lc_before b;
select n, step, ok, left(detail, 200) as detail from lc_res order by n;
select 'all_ok' as part, bool_and(ok) as all_ok, count(*) as checks from lc_res;
rollback;
