-- Pictures and files with a COMMENT under «طلب تعديل» (owner 2026-12-29), for every branch.
--   * Same types, size (10 MB), count (3 with each comment), private bucket and per-person folder as the files of a request (20261224430000). A comment may be files only: «ملف مرفق».
--   * public.modification_request_comment_files() stands beside modification_request_comment(), which does not change: a page opened before this file goes on writing comments.
--     The same key sent again records the comment and its files once.
--   * modreq.files.message_id = the comment. The files come with the comment itself (modreq.talk), so whoever is given the comment is given them, and nobody else; the lists of the request's own
--     files leave them out. Opening one asks the same question (modreq.reads_request): the sender of the request, the managers, a person added to it now, each in a branch they may see.
--     Somebody who was removed does not open them any more, not even a file they sent.
-- Our side (database owner), the files that came with comments, newest last. A comment is always a new row of modreq.messages, so the watcher of comments sees it as before:
--   select r.number, m.id comment, m.at, m.body, f.id file, f.path, f.name, f.mime, f.size from modreq.files f join modreq.messages m on m.id = f.message_id join modreq.requests r on r.id = m.request_id
--    where f.id > :last_file_id order by f.id;     -- bucket 'modification-request-files'
-- A function whose md5 is not the expected one stops the file and nothing is applied.
-- After 20261229810000.  Rollback: supabase/rollbacks/20261229830000_request_comment_files.rollback.sql · Live dry-run: tests/request-comment-files-live-rollback.sql · PGlite: tests/request-comment-files-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('modreq.reads_request(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('modreq.file_ok(text)') is null or to_regprocedure('modreq.reads_all_requests()') is null or to_regclass('modreq.messages') is null then raise exception 'طبّق 20261229710000 الأول'; end if;
end $$;

alter table modreq.files add column message_id bigint references modreq.messages(id), add constraint files_message check (message_id is null or request_id is not null and followup_id is null);
create index files_message on modreq.files(message_id) where message_id is not null;

-- may the signed-in person read the conversation of this request now
create function modreq.reads_request(p_request uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from modreq.requests r where r.id = p_request and modreq.branch_ok(r.branch_id) and (r.created_by = public.my_admin_id() or modreq.reads_all_requests() or modreq.on_item(null, r.id))) $$;

-- one more storage rule beside the old ones: exactly the files of a comment the person reads. Read only.
create function public.modification_request_comment_file_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from modreq.files f where f.path = p_name and f.message_id is not null and modreq.reads_request(f.request_id)) $$;
create policy modification_request_comment_files_select on storage.objects for select to authenticated
  using (bucket_id = 'modification-request-files' and public.modification_request_comment_file_allowed(name));

-- p_files: [{path, name}] already uploaded, for a comment that was written in this same call. The same checks as modreq.files_attach, counted per comment.
create function modreq.message_files_attach(p_files jsonb, p_request uuid, p_message bigint) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x jsonb; pth text; ext text; nm text; m jsonb;
begin
  if jsonb_array_length(p_files) > 3 then raise exception '3 ملفات بالكتير'; end if;
  for x in select * from jsonb_array_elements(p_files) loop
    pth := coalesce(x ->> 'path', ''); ext := substring(pth from '\.([a-z]+)$');
    if split_part(pth, '/', 1) is distinct from me::text or not public.modification_request_attachment_allowed(pth, true) then raise exception 'الملف مش مفهوم — اختاره تاني'; end if;
    if exists (select 1 from modreq.files f where f.path = pth) then raise exception 'الملف ده متبعت قبل كده — اختاره تاني'; end if;
    select o.metadata into m from storage.objects o where o.bucket_id = 'modification-request-files' and o.name = pth;
    if not found then raise exception 'الملف ما اترفعش — ارفعه تاني'; end if;
    if split_part(coalesce(m ->> 'mimetype', ''), ';', 1) <> modreq.file_mime(ext) then raise exception 'نوع الملف مش مقبول'; end if;
    if coalesce((m ->> 'size')::bigint, 0) not between 1 and 10485760 then raise exception 'الملف فاضي أو أكبر من 10 ميجا'; end if;
    nm := btrim(regexp_replace(regexp_replace(coalesce(x ->> 'name', ''), U&'[\0001-\001F\007F-\009F\200B-\200F\2028-\202E\2060-\2069\FEFF]', '', 'g'), '\.[^.]*$', ''));
    insert into modreq.files(request_id, message_id, path, name, mime, size) values (p_request, p_message, pth, coalesce(nullif(left(nm, 110), ''), 'ملف') || '.' || ext, modreq.file_mime(ext), (m ->> 'size')::bigint);
  end loop;
end $$;

create function public.modification_request_comment_files(p_id uuid, p_key uuid, p_text text, p_files jsonb) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); m bigint; old boolean; t text := btrim(coalesce(p_text, '')); fs jsonb := coalesce(nullif(p_files, 'null'::jsonb), '[]'::jsonb);
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if jsonb_typeof(fs) <> 'array' then raise exception 'الملفات مش مفهومة — اختارها تاني'; end if;
  if t = '' and fs <> '[]'::jsonb then t := 'ملف مرفق'; end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.comment:' || p_key::text, 0));   -- two presses at once: the second one waits, then finds the comment
  old := exists (select 1 from modreq.messages x where x.client_key = p_key and x.request_id = p_id and x.admin_id = me);
  m := public.modification_request_comment(p_id, p_key, t);   -- who may write, the branch, and the same key again
  if not old then perform modreq.message_files_attach(fs, p_id, m);
  elsif exists (select 1 from jsonb_array_elements(fs) y where not exists (select 1 from modreq.files f where f.message_id = m and f.path = y ->> 'path')) then raise exception 'التعليق ده وصل قبل كده. ابعت الملف في تعليق جديد'; end if;
  return m;
end $$;

-- ---------- four functions of today: each is taken as it is now and only the part below changes ----------
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.talk(uuid,uuid,uuid)', '6430eb0a6c4a91bf49de62795967d213', '67808d8c8038241ba8c9da3913d97249',
      array[$t$'text', m.body, 'by'$t$],
      array[$t$'text', m.body, 'files', (select jsonb_agg(jsonb_build_object('path', f.path, 'name', f.name, 'size', f.size) order by f.id) from modreq.files f where f.message_id = m.id), 'by'$t$]),
    ('modreq.shared_items(uuid)', '77f915a2a3fe46e3d217854862787194', '9c607bcea95f2913a431fa6e202e89c2',
      array[$t$from modreq.files f where f.request_id = r.id)$t$],
      array[$t$from modreq.files f where f.request_id = r.id and f.message_id is null)$t$]),
    ('public.modification_request_files(boolean)', '46e0a4b6a07ac400d487fd3a59f58b50', '4567f1a0a4dc2ad3528f1e7dab6c5c47',
      array[$t$'can_add', not public.ro_is_sup_user(),$t$,
        $t$from (select * from modreq.files x where case$t$],
      array[$t$'can_add', not public.ro_is_sup_user(), 'comments', true,$t$,
        $t$from (select * from modreq.files x where x.message_id is null and case$t$]),
    ('modreq.file_ok(text)', 'a8e582193089b2e26a988ff26530711a', '17f501876f4736339372263027415853',
      array[$t$    and not exists (select 1 from modreq.requests r where r.image_path$t$],
      array[$t$    and not exists (select 1 from modreq.files f where f.path = p_name and f.message_id is not null and not modreq.reads_request(f.request_id))
    and not exists (select 1 from modreq.requests r where r.image_path$t$])) v(sig, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجزء رقم % في % مش موجود مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    execute d;
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع (md5 %)', r.sig, h; end if;
  end loop;
end $p$;

-- grant-decision: modreq.reads_request
-- grant-decision: modreq.message_files_attach
-- grant-decision: public.modification_request_comment_file_allowed
-- grant-decision: public.modification_request_comment_files
revoke all on function modreq.reads_request(uuid), modreq.message_files_attach(jsonb, uuid, bigint) from public, anon, authenticated, service_role;
revoke all on function public.modification_request_comment_file_allowed(text), public.modification_request_comment_files(uuid, uuid, text, jsonb) from public, anon, service_role;
grant execute on function public.modification_request_comment_file_allowed(text), public.modification_request_comment_files(uuid, uuid, text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<
commit;
