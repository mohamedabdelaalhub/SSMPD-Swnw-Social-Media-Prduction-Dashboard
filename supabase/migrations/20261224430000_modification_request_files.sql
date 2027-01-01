-- «طلب تعديل»: up to 3 files with a request — PDF, Excel, Word, PNG / JPG, 10 MB each (asked for by a staff member, passed on by the owner 2026-12-24).
--   * Also with «لسه فيه مشكلة» (3 more each time) and with an answer in «كلود بيسألك» when the question accepts a picture (3 for the question in all).
--   * The picture (modreq.requests.image_path, bucket 'modification-requests', 2 MB) stays exactly as it is. The files live in their OWN private bucket
--     'modification-request-files', so the old bucket's limits do not widen. Name in the bucket: <my admin id>/<uuid>.<ext>; the original name is only a text here.
--   * Read by the one who sent it and the super admin only (not the general manager). A file nobody attached is not opened even by the super admin.
--   * The bucket enforces type and size at upload; the function checks them again from what storage recorded, with the count, the folder and that the file is there.
--   * No existing function or table changes. The three new calls run the old ones and attach the files in the same transaction: all or nothing.
-- For our own reader (database owner): select f.path, f.name, f.mime, f.size, f.followup_id from modreq.files f where f.request_id = … (bucket above).
-- After 20261224290000 and 20261224370000.
-- Rollback: supabase/rollbacks/20261224430000_modification_request_files.rollback.sql · Live dry-run: tests/modification-request-files-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.files') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.modification_request_submit(jsonb)') is null or to_regprocedure('public.modification_request_followup_answer(uuid,text,text,timestamptz)') is null
     or to_regprocedure('public.claude_question_answer(uuid,text,text,text)') is null or to_regprocedure('public.claude_question_picture_allowed(text)') is null then raise exception 'طبّق ملفات «طلب تعديل» و«كلود بيسألك» الأول'; end if;
end $$;

create table modreq.files(
  id bigint generated always as identity primary key,
  request_id uuid references modreq.requests(id) on delete cascade,
  followup_id bigint references modreq.followups(id) on delete cascade,
  question_id uuid references modreq.questions(id) on delete cascade,
  path text not null unique check (length(path) <= 100),
  name text not null check (length(name) between 1 and 130),
  mime text not null,
  size bigint not null check (size between 1 and 10485760),
  at timestamptz not null default now(),
  check (num_nonnulls(request_id, question_id) = 1),
  check (followup_id is null or request_id is not null));
create index files_request on modreq.files(request_id);
create index files_followup on modreq.files(followup_id) where followup_id is not null;
create index files_question on modreq.files(question_id) where question_id is not null;
alter table modreq.files enable row level security;
revoke all on modreq.files from public, anon, authenticated, service_role;

-- ---------- the bucket ----------
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('modification-request-files', 'modification-request-files', false, 10485760, array['application/pdf', 'image/png', 'image/jpeg', 'text/csv',
  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', 'application/vnd.ms-excel',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 'application/msword']::text[])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- the one list of types: the extension of the stored name → the type storage must have recorded (null = not accepted)
create function modreq.file_mime(p_ext text) returns text language sql immutable set search_path = pg_catalog as $$
  select case p_ext when 'pdf' then 'application/pdf' when 'png' then 'image/png' when 'jpg' then 'image/jpeg' when 'csv' then 'text/csv'
    when 'xlsx' then 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' when 'xls' then 'application/vnd.ms-excel'
    when 'docx' then 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' when 'doc' then 'application/msword' end $$;

-- <my admin id>/<uuid>.<ext> — write: your own folder; read: your own, or the super admin once it is attached
create function public.modification_request_attachment_allowed(p_name text, p_write boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|png|jpg|csv|xlsx|xls|docx|doc)$'
    and case when split_part(p_name, '/', 1) = public.my_admin_id()::text then not p_write or not public.ro_is_sup_user()
      else not p_write and modreq.ask_owner() and exists (select 1 from modreq.files f where f.path = p_name) end $$;
create policy modification_request_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'modification-request-files' and public.modification_request_attachment_allowed(name, true));
create policy modification_request_files_select on storage.objects for select to authenticated
  using (bucket_id = 'modification-request-files' and public.modification_request_attachment_allowed(name, false));
-- no update / delete policy: a file that was sent is never replaced or removed from the browser

-- p_files: [{path, name}] already uploaded. Returns how many were attached now (a file already on the same place is not attached twice).
create function modreq.files_attach(p_files jsonb, p_request uuid, p_followup bigint, p_question uuid) returns int
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x jsonb; pth text; ext text; nm text; m jsonb; old modreq.files%rowtype; n int := 0;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_files is null or p_files = 'null'::jsonb then return 0; end if;
  if jsonb_typeof(p_files) <> 'array' then raise exception 'الملفات مش مفهومة — اختارها تاني'; end if;
  if jsonb_array_length(p_files) > 3 then raise exception '3 ملفات بالكتير'; end if;
  for x in select * from jsonb_array_elements(p_files) loop
    pth := coalesce(x ->> 'path', ''); ext := substring(pth from '\.([a-z]+)$');
    if split_part(pth, '/', 1) <> me::text or not public.modification_request_attachment_allowed(pth, true) then raise exception 'الملف مش مفهوم — اختاره تاني'; end if;
    select * into old from modreq.files f where f.path = pth;
    if found then
      if (old.request_id, old.followup_id, old.question_id) is distinct from (p_request, p_followup, p_question) then raise exception 'الملف ده متبعت قبل كده — اختاره تاني'; end if;
      continue;
    end if;
    select o.metadata into m from storage.objects o where o.bucket_id = 'modification-request-files' and o.name = pth;
    if not found then raise exception 'الملف ما اترفعش — ارفعه تاني'; end if;
    if split_part(coalesce(m ->> 'mimetype', ''), ';', 1) <> modreq.file_mime(ext) then raise exception 'نوع الملف مش مقبول'; end if;
    if coalesce((m ->> 'size')::bigint, 0) not between 1 and 10485760 then raise exception 'الملف فاضي أو أكبر من 10 ميجا'; end if;
    -- the original name is only shown: one line, no hidden direction marks, always ending with the real type
    nm := btrim(regexp_replace(regexp_replace(coalesce(x ->> 'name', ''), U&'[\0001-\001F\007F-\009F\200B-\200F\2028-\202E\2060-\2069\FEFF]', '', 'g'), '\.[^.]*$', ''));
    insert into modreq.files(request_id, followup_id, question_id, path, name, mime, size)
      values (p_request, p_followup, p_question, pth, coalesce(nullif(left(nm, 110), ''), 'ملف') || '.' || ext, modreq.file_mime(ext), (m ->> 'size')::bigint);
    n := n + 1;
  end loop;
  if (select count(*) from modreq.files f where (f.request_id, f.followup_id, f.question_id) is not distinct from (p_request, p_followup, p_question)) > 3 then raise exception '3 ملفات بالكتير'; end if;
  return n;
end $$;

-- ---------- the three calls with files: the old call + the files, in one step ----------
create function public.modification_request_submit_files(p jsonb, p_files jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb := public.modification_request_submit(p);
begin
  perform modreq.files_attach(p_files, (r ->> 'id')::uuid, null, null);
  return r;
end $$;

create function public.modification_request_still_files(p_id uuid, p_text text, p_round timestamptz, p_files jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb := public.modification_request_followup_answer(p_id, 'still', p_text, p_round); fid bigint;
begin
  -- the same press twice changes nothing; an answer recorded before (another tab) never takes new files silently
  if (r ->> 'already')::boolean then
    if exists (select 1 from jsonb_array_elements(p_files) x where not exists (select 1 from modreq.files f where f.request_id = p_id and f.path = x ->> 'path')) then raise exception 'حالة الطلب اتغيّرت — افتح «طلباتي» تاني'; end if;
    return r;
  end if;
  select f.id into strict fid from modreq.followups f where f.request_id = p_id and f.round_at = p_round;
  perform modreq.files_attach(p_files, p_id, fid, null);
  return r;
end $$;

create function public.claude_question_answer_files(p_id uuid, p_choice text, p_text text, p_photo text, p_files jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype; r jsonb; last_id bigint; t text := btrim(coalesce(p_text, ''));
begin
  select * into q from modreq.questions where id = p_id and admin_id = public.my_admin_id() for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  if not q.allow_photo then raise exception 'السؤال ده من غير ملفات'; end if;
  if t = '' and nullif(btrim(coalesce(p_choice, '')), '') is null and nullif(btrim(coalesce(p_photo, '')), '') is null and jsonb_typeof(p_files) = 'array' and p_files <> '[]'::jsonb then t := 'ملف مرفق'; end if;
  select max(a.id) into last_id from modreq.question_answers a where a.question_id = p_id;
  r := public.claude_question_answer(p_id, p_choice, t, p_photo);
  if modreq.files_attach(p_files, null, null, p_id) > 0 and (select max(a.id) from modreq.question_answers a where a.question_id = p_id) is not distinct from last_id then
    -- the same words with a new file is a correction too: a numbered row, so the server's watcher sees it
    update modreq.questions set answered_at = now() where id = p_id returning * into q;
    insert into modreq.question_answers(question_id, choice, body, photo_path) values (p_id, q.answer_choice, q.answer_text, q.photo_path);
    r := modreq.ask_json(q);
  end if;
  return r;
end $$;

-- the files of my own requests and answers; p_all: everybody's, for the super admin only (anyone else gets an empty list)
create function public.modification_request_files(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'can_add', not public.ro_is_sup_user(), 'items', coalesce((select jsonb_agg(jsonb_build_object('request_id', f.request_id, 'question_id', f.question_id,
      'round', (select u.at from modreq.followups u where u.id = f.followup_id), 'path', f.path, 'name', f.name, 'size', f.size) order by f.id)
    from (select * from modreq.files x where case when coalesce(p_all, false) then modreq.ask_owner() else x.path like me || '/%' end order by x.id desc limit 2000) f), '[]'::jsonb));
end $$;

-- grant-decision: modreq.file_mime
-- grant-decision: modreq.files_attach
-- grant-decision: public.modification_request_attachment_allowed
-- grant-decision: public.modification_request_submit_files
-- grant-decision: public.modification_request_still_files
-- grant-decision: public.claude_question_answer_files
-- grant-decision: public.modification_request_files
revoke all on function modreq.file_mime(text), modreq.files_attach(jsonb, uuid, bigint, uuid) from public, anon, authenticated, service_role;
revoke all on function public.modification_request_attachment_allowed(text, boolean), public.modification_request_submit_files(jsonb, jsonb), public.modification_request_still_files(uuid, text, timestamptz, jsonb),
  public.claude_question_answer_files(uuid, text, text, text, jsonb), public.modification_request_files(boolean) from public, anon, service_role;
grant execute on function public.modification_request_attachment_allowed(text, boolean), public.modification_request_submit_files(jsonb, jsonb), public.modification_request_still_files(uuid, text, timestamptz, jsonb),
  public.claude_question_answer_files(uuid, text, text, text, jsonb), public.modification_request_files(boolean) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
