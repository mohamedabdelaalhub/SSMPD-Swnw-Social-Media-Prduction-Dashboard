-- Live dry-run of 20261215400000_modification_requests («طلب تعديل» → إيميل Muse) — ONE transaction ending in ROLLBACK (nothing kept,
-- no e-mail sent: the edge function is not called; its queue RPCs are called as the service role inside the transaction).
-- People: a THROWAWAY employee (role reception) and a THROWAWAY general manager (new auth users + admins inside this transaction), so no
-- real account's extra roles can change the result (docs/LIVE-TESTS.md). The screenshot object is a row in storage.objects inside the
-- transaction (no file is uploaded). Run the WHOLE file as postgres. Output: one table + «999 all checks».
do $$ begin
  if to_regclass('modreq.requests') is not null then raise exception '20261215400000 already applied — this dry-run is for before the apply'; end if;
end $$;

begin;
set local statement_timeout = '60s';
create temp table mr_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table mr_ctx(k text primary key, v text) on commit drop;
create function pg_temp.mr_as(u uuid, r text) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', r)::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true);
  perform set_config('request.jwt.claim.role', r, true); end $f$;
-- call a function as that person (role authenticated / service_role), return the jsonb or 'ERR …'
create function pg_temp.mr_call(u uuid, r text, q text) returns text language plpgsql as $f$
declare x text; begin
  perform pg_temp.mr_as(u, r);
  perform set_config('role', r, true);
  execute q into x;
  perform set_config('role', 'postgres', true);
  return x;
exception when others then perform set_config('role', 'postgres', true); return 'ERR ' || left(sqlerrm, 180); end $f$;

-- >>> MIGRATION BODY: supabase/migrations/20261215400000_modification_requests.sql (between its begin; / commit;) >>>

do $$ begin
  if to_regclass('modreq.requests') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('public.admins') is null or to_regclass('storage.buckets') is null or to_regclass('storage.objects') is null then
    raise exception 'جداول الحسابات / التخزين مش موجودة';
  end if;
  if to_regprocedure('public.my_admin_id()') is null or to_regprocedure('public.has_role(text)') is null then
    raise exception 'دوال الحسابات المطلوبة مش موجودة';
  end if;
end $$;

create schema modreq;
revoke all on schema modreq from public, anon, authenticated;

create table modreq.requests(
  id uuid primary key default gen_random_uuid(),
  number bigint generated always as identity unique,
  created_by uuid not null references public.admins(id),
  created_by_name text not null default '' check (length(created_by_name) <= 200),
  created_by_title text not null default '' check (length(created_by_title) <= 120),
  screen text not null default '' check (screen ~ '^[A-Za-z0-9_:.-]{0,60}$'),
  screen_label text not null default '' check (length(screen_label) <= 120),
  branch_id uuid,
  branch_name text not null default '' check (length(branch_name) <= 120),
  body text not null check (length(btrim(body)) between 10 and 2000),
  image_path text unique check (image_path is null or length(image_path) <= 200),
  status text not null default 'new' check (status in ('new', 'in_progress', 'done', 'rejected')),
  status_note text not null default '' check (length(status_note) <= 500),
  status_by uuid references public.admins(id),
  status_at timestamptz,
  mail_status text not null default 'pending' check (mail_status in ('pending', 'sending', 'sent', 'failed')),
  mail_attempts int not null default 0,
  mail_error text check (mail_error is null or length(mail_error) <= 200),
  mail_token uuid,
  mail_claimed_at timestamptz,
  mail_sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now());
create index requests_created on modreq.requests(created_at desc);
create index requests_by_day on modreq.requests(created_by, created_at desc);

create table modreq.status_log(
  id bigint generated always as identity primary key,
  request_id uuid not null references modreq.requests(id) on delete cascade,
  from_status text,
  to_status text not null,
  note text not null default '',
  actor uuid references public.admins(id),
  at timestamptz not null default now());
create index status_log_request on modreq.status_log(request_id, at);

alter table modreq.requests enable row level security;
alter table modreq.status_log enable row level security;
revoke all on modreq.requests, modreq.status_log from public, anon, authenticated;

-- ---------- helpers (not callable by clients) ----------
create function modreq.mgr() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('super_admin') or public.has_role('general_manager'))
$$;
create function modreq.service() returns boolean language sql stable as $$
  select coalesce(auth.role(), '') = 'service_role' or session_user = 'postgres'
$$;
create function modreq.daily_limit() returns int language sql immutable as $$ select 20 $$;
create function modreq.today_start() returns timestamptz language sql stable as $$
  select (date_trunc('day', now() at time zone 'Africa/Cairo')) at time zone 'Africa/Cairo'
$$;
create function modreq.used_today(p_admin uuid) returns int language sql stable security definer set search_path = pg_catalog, public as $$
  select count(*)::int from modreq.requests where created_by = p_admin and created_at >= modreq.today_start()
$$;
-- the e-mail text: the WHOLE request (2000 letters at most, line breaks kept), long digit runs (phones / national ids / file numbers) masked
create function modreq.mail_text(p text) returns text language sql immutable as $$
  select left(regexp_replace(regexp_replace(btrim(coalesce(p, '')), '[0-9]{6,}', '••••••', 'g'), '[٠-٩]{6,}', '••••••', 'g'), 2000)
$$;
create function modreq.row_json(r modreq.requests, p_full boolean) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', r.id, 'number', r.number, 'created_by', r.created_by, 'created_by_name', r.created_by_name,
    'created_by_title', r.created_by_title,
    'screen', r.screen, 'screen_label', r.screen_label, 'branch_name', r.branch_name, 'body', r.body,
    'image_path', r.image_path, 'status', r.status, 'status_note', r.status_note, 'status_at', r.status_at,
    'status_by_name', (select a.name from public.admins a where a.id = r.status_by),
    'mail_status', r.mail_status, 'mail_sent_at', r.mail_sent_at, 'created_at', r.created_at)
  || case when p_full then jsonb_build_object('mail_attempts', r.mail_attempts, 'mail_error', r.mail_error,
       'history', coalesce((select jsonb_agg(jsonb_build_object('from', l.from_status, 'to', l.to_status, 'note', l.note, 'at', l.at,
          'by', (select a.name from public.admins a where a.id = l.actor)) order by l.at, l.id)
          from modreq.status_log l where l.request_id = r.id), '[]'::jsonb)) else '{}'::jsonb end
$$;
revoke all on function modreq.mgr(), modreq.service(), modreq.daily_limit(), modreq.today_start(), modreq.used_today(uuid),
  modreq.mail_text(text), modreq.row_json(modreq.requests, boolean) from public, anon, authenticated;

-- ---------- the screenshot bucket ----------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('modification-requests', 'modification-requests', false, 2097152, array['image/png', 'image/jpeg']::text[])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
-- '<my admin id>/<uuid>.png|jpg' — your own folder only; reading: your own, or a manager
create function public.modification_request_file_allowed(p_name text, p_write boolean) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg)$'
    and (split_part(p_name, '/', 1) = public.my_admin_id()::text or (not p_write and modreq.mgr()))
$$;
revoke all on function public.modification_request_file_allowed(text, boolean) from public, anon;
grant execute on function public.modification_request_file_allowed(text, boolean) to authenticated;
drop policy if exists modification_requests_insert on storage.objects;
create policy modification_requests_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'modification-requests' and public.modification_request_file_allowed(name, true));
drop policy if exists modification_requests_select on storage.objects;
create policy modification_requests_select on storage.objects for select to authenticated
  using (bucket_id = 'modification-requests' and public.modification_request_file_allowed(name, false));
-- deliberately NO update / delete policy: a screenshot is never replaced or removed from the browser

-- ---------- employees ----------
-- p: {body, screen, screen_label, image_path}
create function public.modification_request_submit(p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); nm text; jt text := ''; hn text; hj text; txt text; scr text; lbl text; img text; bid uuid; bname text := ''; r modreq.requests%rowtype;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'بيانات الطلب ناقصة'; end if;
  perform pg_advisory_xact_lock(hashtext('modreq:' || me::text));
  if modreq.used_today(me) >= modreq.daily_limit() then
    raise exception 'وصلت لحد % طلبات النهارده — ابعت الباقي بكرة', modreq.daily_limit() using errcode = 'P0001';
  end if;
  txt := btrim(coalesce(p ->> 'body', ''));
  if length(txt) < 10 then raise exception 'اكتب المشكلة أو التعديل المطلوب (10 حروف على الأقل)'; end if;
  if length(txt) > 2000 then raise exception 'الوصف طويل قوي (2000 حرف بالكتير)'; end if;
  scr := left(btrim(coalesce(p ->> 'screen', '')), 60);
  if scr !~ '^[A-Za-z0-9_:.-]{0,60}$' then scr := ''; end if;
  lbl := left(btrim(regexp_replace(coalesce(p ->> 'screen_label', ''), '\s+', ' ', 'g')), 120);
  img := nullif(btrim(coalesce(p ->> 'image_path', '')), '');
  if img is not null then
    if img !~ ('^' || me::text || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg)$') then
      raise exception 'الصورة مش مفهومة — ارفعها تاني';
    end if;
    if not exists (select 1 from storage.objects o where o.bucket_id = 'modification-requests' and o.name = img) then
      raise exception 'الصورة ما اترفعتش — ارفعها تاني';
    end if;
    if exists (select 1 from modreq.requests where image_path = img) then raise exception 'الصورة دي متبعتة في طلب تاني'; end if;
  end if;
  select coalesce(nullif(btrim(a.name), ''), a.email, '') into nm from public.admins a where a.id = me;
  -- the full name + job title from the HR file when the employee has one (the account name otherwise)
  if to_regclass('clinic_people.people') is not null then
    if to_regclass('clinic_people.jobs') is not null then
      execute 'select nullif(btrim(p.full_name), ''''), coalesce(nullif(btrim(p.job_title), ''''), j.title_ar, '''')
                 from clinic_people.people p left join clinic_people.jobs j on j.id = p.job_id where p.admin_id = $1 limit 1' into hn, hj using me;
    else
      execute 'select nullif(btrim(full_name), ''''), coalesce(btrim(job_title), '''') from clinic_people.people where admin_id = $1 limit 1' into hn, hj using me;
    end if;
    nm := coalesce(hn, nm); jt := coalesce(hj, '');
  end if;
  if to_regprocedure('public.active_branch_id()') is not null then
    execute 'select public.active_branch_id()' into bid;
    if bid is not null and to_regclass('public.inventory_branches') is not null then
      execute 'select name from public.inventory_branches where id = $1' into bname using bid;
    end if;
  end if;
  insert into modreq.requests(created_by, created_by_name, created_by_title, screen, screen_label, branch_id, branch_name, body, image_path)
    values (me, left(coalesce(nm, ''), 200), left(coalesce(jt, ''), 120), scr, lbl, bid, left(coalesce(bname, ''), 120), txt, img)
    returning * into r;
  insert into modreq.status_log(request_id, from_status, to_status, note, actor) values (r.id, null, 'new', '', me);
  return modreq.row_json(r, false) || jsonb_build_object('used_today', modreq.used_today(me), 'daily_limit', modreq.daily_limit());
end $$;

create function public.modification_request_mine() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('is_manager', modreq.mgr(), 'used_today', modreq.used_today(me), 'daily_limit', modreq.daily_limit(),
    'items', coalesce((select jsonb_agg(modreq.row_json(r, false) order by r.created_at desc)
      from (select * from modreq.requests where created_by = me order by created_at desc limit 50) r), '[]'::jsonb));
end $$;

-- the page asks the edge function to e-mail this request: the one who sent it (while not sent yet) or a manager
create function public.modification_request_notify_allowed(p_id uuid) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r modreq.requests%rowtype;
begin
  if me is null then return false; end if;
  select * into r from modreq.requests where id = p_id;
  if not found then return false; end if;
  return modreq.mgr() or (r.created_by = me and r.mail_status in ('pending', 'failed'));
end $$;

-- ---------- managers (super admin / general manager) ----------
create function public.modification_request_list(p_status text default null) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not modreq.mgr() then raise exception 'كل الطلبات للمالك والإدارة بس' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('new', 'in_progress', 'done', 'rejected') then raise exception 'حالة غير معروفة'; end if;
  return jsonb_build_object(
    'counts', (select jsonb_build_object('all', count(*), 'new', count(*) filter (where status = 'new'),
        'in_progress', count(*) filter (where status = 'in_progress'), 'done', count(*) filter (where status = 'done'),
        'rejected', count(*) filter (where status = 'rejected'), 'mail_failed', count(*) filter (where mail_status = 'failed'))
      from modreq.requests),
    'items', coalesce((select jsonb_agg(modreq.row_json(r, true) order by r.created_at desc)
      from (select * from modreq.requests where p_status is null or status = p_status order by created_at desc limit 500) r), '[]'::jsonb));
end $$;

create function public.modification_request_set_status(p_id uuid, p_status text, p_note text default '') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r modreq.requests%rowtype; n text := left(btrim(coalesce(p_note, '')), 500); old text;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not modreq.mgr() then raise exception 'تغيير الحالة للمالك والإدارة بس' using errcode = '42501'; end if;
  if p_status not in ('new', 'in_progress', 'done', 'rejected') then raise exception 'حالة غير معروفة'; end if;
  if p_status = 'rejected' and n = '' then raise exception 'اكتب سبب الرفض'; end if;
  select * into r from modreq.requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if r.status = p_status and r.status_note = n then return modreq.row_json(r, true); end if;
  old := r.status;
  update modreq.requests set status = p_status, status_note = n, status_by = me, status_at = now(), updated_at = now()
   where id = p_id returning * into r;
  insert into modreq.status_log(request_id, from_status, to_status, note, actor) values (p_id, old, p_status, n, me);
  return modreq.row_json(r, true);
end $$;

-- «أعد الإرسال»: back to 'pending' so the edge function can send it again (not while a send is running, < 5 minutes)
create function public.modification_request_requeue(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r modreq.requests%rowtype;
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if not modreq.mgr() then raise exception 'إعادة الإرسال للمالك والإدارة بس' using errcode = '42501'; end if;
  select * into r from modreq.requests where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if r.mail_status = 'sending' and r.mail_claimed_at > now() - interval '5 minutes' then raise exception 'الإيميل بيتبعت دلوقتي — استنى دقيقة'; end if;
  update modreq.requests set mail_status = 'pending', mail_token = null, updated_at = now() where id = p_id returning * into r;
  return modreq.row_json(r, true);
end $$;

-- ---------- server only (edge function, service role) ----------
create function public.modification_request_mail_claim(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r modreq.requests%rowtype; tok uuid := gen_random_uuid();
begin
  if not modreq.service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  select * into r from modreq.requests where id = p_id for update;
  if not found then return jsonb_build_object('status', 'missing'); end if;
  if r.mail_status = 'sent' then return jsonb_build_object('status', 'already_sent'); end if;
  if r.mail_status = 'sending' and r.mail_claimed_at > now() - interval '5 minutes' then return jsonb_build_object('status', 'busy'); end if;
  update modreq.requests set mail_status = 'sending', mail_token = tok, mail_claimed_at = now(), mail_attempts = mail_attempts + 1, updated_at = now()
   where id = p_id returning * into r;
  return jsonb_build_object('status', 'ready', 'token', tok, 'number', r.number, 'created_by_name', r.created_by_name,
    'created_by_title', r.created_by_title,
    'screen', r.screen, 'screen_label', r.screen_label, 'branch_name', r.branch_name, 'created_at', r.created_at,
    'text', modreq.mail_text(r.body), 'has_image', r.image_path is not null);
end $$;

create function public.modification_request_mail_result(p_id uuid, p_token uuid, p_ok boolean, p_error text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r modreq.requests%rowtype;
begin
  if not modreq.service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  select * into r from modreq.requests where id = p_id for update;
  if not found or r.mail_token is distinct from p_token or r.mail_status <> 'sending' then return jsonb_build_object('status', 'stale'); end if;
  update modreq.requests set mail_status = case when p_ok then 'sent' else 'failed' end,
         mail_sent_at = case when p_ok then now() else mail_sent_at end,
         mail_error = case when p_ok then null else left(coalesce(nullif(btrim(p_error), ''), 'EMAIL_SEND_FAILED'), 200) end,
         mail_token = null, updated_at = now()
   where id = p_id returning * into r;
  return jsonb_build_object('status', r.mail_status);
end $$;

revoke all on function public.modification_request_submit(jsonb), public.modification_request_mine(), public.modification_request_notify_allowed(uuid),
  public.modification_request_list(text), public.modification_request_set_status(uuid, text, text), public.modification_request_requeue(uuid),
  public.modification_request_mail_claim(uuid), public.modification_request_mail_result(uuid, uuid, boolean, text) from public, anon;
grant execute on function public.modification_request_submit(jsonb), public.modification_request_mine(), public.modification_request_notify_allowed(uuid),
  public.modification_request_list(text), public.modification_request_set_status(uuid, text, text), public.modification_request_requeue(uuid) to authenticated;
revoke all on function public.modification_request_mail_claim(uuid), public.modification_request_mail_result(uuid, uuid, boolean, text) from authenticated;
grant execute on function public.modification_request_mail_claim(uuid), public.modification_request_mail_result(uuid, uuid, boolean, text) to service_role;

notify pgrst, 'reload schema';
-- <<< END MIGRATION BODY <<<

do $t$
declare emp uuid; emp_u uuid := gen_random_uuid(); gm uuid; gm_u uuid := gen_random_uuid(); err text; r jsonb; x text; rid uuid; rid2 uuid; img text; tok text; i int;
begin
  begin
    insert into auth.users(id, aud, role, email, created_at, updated_at) values
      (emp_u, 'authenticated', 'authenticated', 'mr-emp-dryrun-' || left(emp_u::text, 8) || '@invalid.test', now(), now()),
      (gm_u, 'authenticated', 'authenticated', 'mr-gm-dryrun-' || left(gm_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (emp_u, 'mr-emp-dryrun-' || left(emp_u::text, 8) || '@invalid.test', 'تجربة موظف (rollback)', 'reception', true) returning id into emp;
    insert into public.admins(user_id, email, name, role, active)
      values (gm_u, 'mr-gm-dryrun-' || left(gm_u::text, 8) || '@invalid.test', 'تجربة مدير عام (rollback)', 'general_manager', true) returning id into gm;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into mr_res(chk, ok, detail) values ('00 fixture: throwaway employee + general manager', err is null and emp is not null and gm is not null, coalesce(err, 'ok'));

  insert into mr_res(chk, ok, detail) select '01 bucket private, 2 MB, png/jpeg; 2 storage policies', b.public = false and b.file_size_limit = 2097152
    and b.allowed_mime_types = array['image/png', 'image/jpeg']::text[]
    and (select count(*) from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname like 'modification_requests_%') = 2,
    b.public || ' ' || b.file_size_limit from storage.buckets b where b.id = 'modification-requests';

  -- the employee submits (server records name / branch / time)
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_submit('{"body":"قصير","screen":"home"}')::text$q$);
  insert into mr_res(chk, ok, detail) values ('02 too short refused', x like 'ERR %10 حروف%', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_submit('{"body":"زرار الحفظ مش شغال في الشاشة دي — تجربة تراجع","screen":"reception_services","screen_label":"خدمات العيادات الخارجية","created_by_name":"مزوّر"}')::text$q$);
  r := case when x like 'ERR%' then null else x::jsonb end; rid := (r->>'id')::uuid;
  insert into mr_res(chk, ok, detail) values ('03 submit saved as new / pending mail, name from the server, limit 20', r is not null and r->>'status' = 'new' and r->>'mail_status' = 'pending'
    and r->>'created_by_name' = 'تجربة موظف (rollback)' and (r->>'used_today')::int = 1 and (r->>'daily_limit')::int = 20, left(x, 180));
  insert into mr_ctx values ('rid', rid::text);
  -- the sender's full name + job title from the HR file (owner 2026-12-15); skipped (shown) if the throwaway HR file cannot be made
  declare hr_err text; begin
    begin
      insert into clinic_people.people(admin_id, full_name, job_title) values (emp, 'تجربة موظف بالاسم الكامل (rollback)', 'وظيفة تجربة');
    exception when others then hr_err := left(sqlstate || ' ' || sqlerrm, 160); end;
    if hr_err is null then
      x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_submit('{"body":"تجربة اسم الموظف الكامل والوظيفة"}')::text$q$);
      insert into mr_res(chk, ok, detail) values ('03b sender full name + job title from the HR file', x not like 'ERR%'
        and x::jsonb->>'created_by_name' = 'تجربة موظف بالاسم الكامل (rollback)' and x::jsonb->>'created_by_title' = 'وظيفة تجربة', left(x, 180));
    else
      x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_submit('{"body":"تجربة اسم الموظف الكامل والوظيفة"}')::text$q$);
      insert into mr_res(chk, ok, detail) values ('03b sender name (HR file SKIPPED, account name used)', x not like 'ERR%'
        and x::jsonb->>'created_by_name' = 'تجربة موظف (rollback)', 'SKIPPED HR file: ' || hr_err);
    end if;
  end;

  -- screenshot: own folder only (storage policy as the employee), must exist, used once
  img := emp::text || '/' || gen_random_uuid()::text || '.png';
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$select public.modification_request_submit(jsonb_build_object('body','الصورة مرفقة — تجربة تراجع طويلة','image_path',%L))::text$q$, img));
  insert into mr_res(chk, ok, detail) values ('04 image not uploaded → refused', x like 'ERR %ما اترفعتش%', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$with i as (insert into storage.objects(bucket_id, name) values ('modification-requests', %L) returning 1) select count(*)::text from i$q$, gm::text || '/' || gen_random_uuid()::text || '.png'));
  insert into mr_res(chk, ok, detail) values ('05 storage: employee cannot write into another folder', x like 'ERR %', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$with i as (insert into storage.objects(bucket_id, name) values ('modification-requests', %L) returning 1) select count(*)::text from i$q$, img));
  insert into mr_res(chk, ok, detail) values ('06 storage: employee writes into his own folder', x = '1', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$select public.modification_request_submit(jsonb_build_object('body','الصورة مرفقة — تجربة تراجع طويلة','image_path',%L))::text$q$, img));
  r := case when x like 'ERR%' then null else x::jsonb end; rid2 := (r->>'id')::uuid;
  insert into mr_res(chk, ok, detail) values ('07 submit with the uploaded screenshot', r is not null and r->>'image_path' = img, left(x, 160));
  x := pg_temp.mr_call(gm_u, 'authenticated', format($q$select count(*)::text from storage.objects where bucket_id = 'modification-requests' and name = %L$q$, img));
  insert into mr_res(chk, ok, detail) values ('08 storage: a manager can read it', x = '1', x);

  -- employee: own only; no list / status / requeue / mail RPCs; tables closed
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_mine()::text$q$);
  insert into mr_res(chk, ok, detail) values ('09 «طلباتي»: his 3, not a manager', x not like 'ERR%' and jsonb_array_length(x::jsonb->'items') = 3 and (x::jsonb->>'is_manager')::boolean = false, left(x, 120));
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_list(null)::text$q$);
  insert into mr_res(chk, ok, detail) values ('10 employee: list refused', x like 'ERR %للمالك والإدارة بس%', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$select public.modification_request_set_status(%L,'done','')::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('11 employee: status refused', x like 'ERR %للمالك والإدارة بس%', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$select public.modification_request_mail_claim(%L)::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('12 employee: mail queue refused', x like 'ERR %permission denied%' or x like 'ERR %للسيرفر بس%', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select count(*)::text from modreq.requests$q$);
  insert into mr_res(chk, ok, detail) values ('13 employee: table closed', x like 'ERR %permission denied%', x);
  x := pg_temp.mr_call(emp_u, 'authenticated', format($q$select public.modification_request_notify_allowed(%L)::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('14 employee may ask to e-mail his own pending request', x = 'true', x);

  -- manager: list, status (+ reason for reject), history
  x := pg_temp.mr_call(gm_u, 'authenticated', $q$select public.modification_request_list(null)::text$q$);
  insert into mr_res(chk, ok, detail) values ('15 GM: list sees the new ones with the sender name', x not like 'ERR%' and (select count(*) from jsonb_array_elements(x::jsonb->'items') e
    where (e->>'id')::uuid in (rid, rid2) and e->>'created_by_name' <> '' and e ? 'created_by_title') = 2, left(x, 120));
  x := pg_temp.mr_call(gm_u, 'authenticated', format($q$select public.modification_request_set_status(%L,'rejected','')::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('16 GM: reject without a reason refused', x like 'ERR %سبب الرفض%', x);
  x := pg_temp.mr_call(gm_u, 'authenticated', format($q$select public.modification_request_set_status(%L,'in_progress','شغالين عليه')::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('17 GM: in progress + history', x not like 'ERR%' and x::jsonb->>'status' = 'in_progress' and jsonb_array_length(x::jsonb->'history') = 2, left(x, 160));
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_mine()::text$q$);
  insert into mr_res(chk, ok, detail) values ('18 employee sees the status + note', x like '%شغالين عليه%' and x like '%in_progress%', left(x, 120));

  -- mail queue as the service role: claim (masked summary, no full text / image) → failed → requeue → claim → sent
  update modreq.requests set body = body || ' 01012345678' || chr(10) || 'سطر تاني ' || repeat('ب', 1500) || ' آخر كلمة' where id = rid;
  x := pg_temp.mr_call(null, 'service_role', format($q$select public.modification_request_mail_claim(%L)::text$q$, rid));
  tok := case when x like 'ERR%' then null else x::jsonb->>'token' end;
  insert into mr_res(chk, ok, detail) values ('19 service: claim ready, sender name, FULL text with digits masked, no image path', tok is not null and x::jsonb->>'status' = 'ready'
    and x::jsonb->>'created_by_name' = 'تجربة موظف (rollback)' and x::jsonb ? 'created_by_title'
    and x not like '%01012345678%' and x::jsonb->>'text' like '%••••••%' and x::jsonb->>'text' like '%آخر كلمة' and length(x::jsonb->>'text') > 1500
    and not (x::jsonb ? 'image_path'), left(x, 200));
  x := pg_temp.mr_call(null, 'service_role', format($q$select public.modification_request_mail_claim(%L)::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('20 service: second claim while sending = busy', x like '%busy%', x);
  x := pg_temp.mr_call(null, 'service_role', format($q$select public.modification_request_mail_result(%L,%L,false,'EMAIL_NOT_CONFIGURED')::text$q$, rid, tok));
  insert into mr_res(chk, ok, detail) values ('21 service: failed recorded, request kept', x like '%failed%' and exists (select 1 from modreq.requests where id = rid and mail_status = 'failed' and status = 'in_progress'), x);
  x := pg_temp.mr_call(gm_u, 'authenticated', format($q$select public.modification_request_requeue(%L)::text$q$, rid));
  insert into mr_res(chk, ok, detail) values ('22 GM: «أعد الإرسال» → pending', x like '%"mail_status": "pending"%', left(x, 160));
  x := pg_temp.mr_call(null, 'service_role', format($q$select public.modification_request_mail_claim(%L)::text$q$, rid));
  tok := case when x like 'ERR%' then null else x::jsonb->>'token' end;
  x := pg_temp.mr_call(null, 'service_role', format($q$select public.modification_request_mail_result(%L,%L,true,null)::text$q$, rid, tok));
  insert into mr_res(chk, ok, detail) values ('23 service: sent; employee can no longer trigger it', x like '%sent%'
    and pg_temp.mr_call(emp_u, 'authenticated', format($q$select public.modification_request_notify_allowed(%L)::text$q$, rid)) = 'false', x);

  -- daily limit: 20 a day (owner 2026-12-15)
  for i in 1..17 loop
    x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_submit('{"body":"طلب إضافي للتجربة في نفس اليوم"}')::text$q$);
  end loop;
  x := pg_temp.mr_call(emp_u, 'authenticated', $q$select public.modification_request_submit('{"body":"الطلب رقم 21 في نفس اليوم"}')::text$q$);
  insert into mr_res(chk, ok, detail) values ('24 the 21st request today is refused', x like 'ERR %وصلت لحد 20%', x);

  insert into mr_res(chk, ok, detail) values ('25 grants: anon has nothing, authenticated not on the mail queue',
    not has_function_privilege('anon', 'public.modification_request_submit(jsonb)', 'execute')
    and has_function_privilege('authenticated', 'public.modification_request_submit(jsonb)', 'execute')
    and not has_function_privilege('authenticated', 'public.modification_request_mail_claim(uuid)', 'execute')
    and has_function_privilege('service_role', 'public.modification_request_mail_claim(uuid)', 'execute'), 'grants');
exception when others then insert into mr_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $t$;

-- >>> ROLLBACK BODY: supabase/rollbacks/20261215400000_modification_requests.rollback.sql (between its begin; / commit;) >>>
drop policy if exists modification_requests_insert on storage.objects;
drop policy if exists modification_requests_select on storage.objects;
drop function if exists public.modification_request_file_allowed(text, boolean);
drop function if exists public.modification_request_submit(jsonb);
drop function if exists public.modification_request_mine();
drop function if exists public.modification_request_notify_allowed(uuid);
drop function if exists public.modification_request_list(text);
drop function if exists public.modification_request_set_status(uuid, text, text);
drop function if exists public.modification_request_requeue(uuid);
drop function if exists public.modification_request_mail_claim(uuid);
drop function if exists public.modification_request_mail_result(uuid, uuid, boolean, text);
drop schema if exists modreq cascade;
notify pgrst, 'reload schema';
-- <<< END ROLLBACK BODY <<<
insert into mr_res(chk, ok, detail) select '26 rollback body: schema, functions and policies gone (bucket kept)',
  to_regclass('modreq.requests') is null and to_regprocedure('public.modification_request_submit(jsonb)') is null
  and not exists (select 1 from pg_policies where policyname like 'modification_requests_%'), 'rollback';

insert into mr_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 28, count(*) || ' rows' from mr_res;
select n, chk, ok, left(detail, 200) as detail from mr_res order by n;
rollback;
