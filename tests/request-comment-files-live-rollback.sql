-- LIVE dry-run of 20261229830000_request_comment_files. ONE transaction ending in ROLLBACK, run as postgres AFTER 20261229810000 and BEFORE this migration: nothing is kept, nobody is told anything.
-- THROWAWAY accounts (@invalid.test), a throwaway branch, invented texts and file rows without content; no real request or account is read out. Output: n | chk | ok | detail. Expect 24 rows, all true.
-- tests/request-comment-files-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint comment_files_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table st_out(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table who(k text primary key, id uuid, u uuid) on commit drop;
create temp table it(k text primary key, v text) on commit drop;
create function pg_temp.now_defs() returns table(sig text, d text, a text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') || ' ' || p.proowner::regrole || ' ' || p.prosecdef || ' ' || coalesce(p.proconfig::text, '')
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or s.nspname = 'public' and (p.proname like 'claude\_%' or p.proname like 'modification\_%' or p.proname like 'personal\_home%' or p.proname like 'support\_%' or p.proname like '%branch%')) $f$;
create temp table defs on commit drop as select * from pg_temp.now_defs();
create temp table msgs on commit drop as select count(*) c, coalesce(max(id), 0) m from modreq.messages;
create function pg_temp.g(p_k text) returns uuid language sql as $f$ select id from who where k = p_k $f$;
create function pg_temp.v(p_k text) returns text language sql as $f$ select v from it where k = p_k $f$;
create function pg_temp.say(what text, good boolean, more text default null) returns void language sql as $f$ insert into st_out(chk, ok, detail) values (what, coalesce(good, false), left(more, 200)) $f$;
create function pg_temp.rpc(p_who text, p_sql text) returns text language plpgsql as $f$
declare v text; home text := current_user; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from who where k = p_who), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', coalesce((select u::text from who where k = p_who), ''), true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then v := 'E: ' || sqlerrm; end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- a file row as storage writes it after an upload; the name is kept under p_k
create function pg_temp.up(p_k text, p_who text, p_ext text, p_mime text, p_size bigint default 900) returns void language plpgsql as $f$
declare n text := pg_temp.g(p_who) || '/' || gen_random_uuid() || '.' || p_ext; begin
  insert into storage.objects(bucket_id, name, metadata) values ('modification-request-files', n, jsonb_build_object('mimetype', p_mime, 'size', p_size)); insert into it values (p_k, n); end $f$;
create function pg_temp.fs(variadic p_k text[]) returns text language sql as $f$ select coalesce(jsonb_agg(jsonb_build_object('path', pg_temp.v(x), 'name', 'ورقة ' || x || '.tmp')), '[]')::text from unnest(p_k) x $f$;
create function pg_temp.com(p_who text, p_key text, p_text text, p_files text) returns text language sql as $f$
  select pg_temp.rpc(p_who, format('select public.modification_request_comment_files(%L, %L, %L, %L)', pg_temp.v('req'), md5(p_key || pg_temp.v('req'))::uuid, p_text, p_files)) $f$;
-- (what a call wrote is seen by the next statement only: such a step writes first, then looks)
-- who opens this file: through the storage rules themselves
create function pg_temp.opens(p_file text) returns text language sql as $f$
  select string_agg(k, ' ' order by k) from (select k, pg_temp.rpc(k, format('select count(*) from storage.objects where bucket_id = %L and name = %L', 'modification-request-files', pg_temp.v(p_file))) c from who) x where c <> '0' $f$;
create function pg_temp.talk(p_j text) returns jsonb language sql as $f$ select x -> 'talk' from jsonb_array_elements(p_j::jsonb -> 'items') x where x ->> 'id' = pg_temp.v('req') $f$;
do $pre$ declare w text; v_u uuid; v_i uuid; b uuid; d uuid := public.default_branch_id(); begin
  insert into public.inventory_branches(name) values ('فرع تجربة ' || left(gen_random_uuid()::text, 8)) returning id into b;
  if exists (select 1 from pg_attribute where attrelid = 'public.branch_settings'::regclass and attname = 'entity_id' and not attisdropped) then
    execute 'insert into public.branch_settings(branch_id, sort, entity_id) select $1, 95, s.entity_id from public.branch_settings s where s.branch_id = $2' using b, d;
  else insert into public.branch_settings(branch_id, sort) values (b, 95); end if;
  -- the sender, a manager of the same branch, the added person, a colleague, the manager of another branch
  foreach w in array array['sender:reception', 'boss:general_manager', 'added:accountant', 'mate:reception', 'far:general_manager'] loop
    v_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (v_u, 'authenticated', 'authenticated', 'cf-' || left(v_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (v_u, 'cf-' || left(v_u::text, 8) || '@invalid.test', 'تجربة ' || split_part(w, ':', 1), split_part(w, ':', 2), true) returning id into v_i;
    insert into who values (split_part(w, ':', 1), v_i, v_u);
    delete from public.admin_branches where admin_id = v_i;
    insert into public.admin_branches(admin_id, branch_id) values (v_i, case when w like 'far:%' then b else d end);
  end loop;
end $pre$;
select pg_temp.up(k, w, e, m) from (values ('own', 'sender', 'pdf', 'application/pdf'), ('a', 'sender', 'png', 'image/png'), ('b', 'sender', 'pdf', 'application/pdf'), ('c', 'sender', 'jpg', 'image/jpeg'), ('d', 'sender', 'csv', 'text/csv'),
  ('e', 'sender', 'pdf', 'application/pdf'), ('wrong', 'sender', 'pdf', 'text/html'), ('m', 'boss', 'pdf', 'application/pdf'), ('p', 'added', 'png', 'image/png')) x(k, w, e, m);
insert into it select 'req', (pg_temp.rpc('sender', format('select public.modification_request_submit_files(%L, %L)', '{"body":"طلب تجربة للتعليقات والملفات"}', pg_temp.fs('own')))::jsonb) ->> 'id';
insert into modreq.item_people(request_id, admin_id, added_by) values (pg_temp.v('req')::uuid, pg_temp.g('added'), pg_temp.g('boss'));
insert into it select 'before', pg_temp.opens('own');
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
insert into it select 'c1', pg_temp.com('sender', 'k1', 'شوف المرفق', pg_temp.fs('a', 'b'));
select pg_temp.say('a comment with a picture and a PDF is recorded with both', x ~ '^[0-9]+$' and (select count(*) from modreq.files f where f.message_id::text = x) = 2, x) from pg_temp.v('c1') x;
insert into it select 'm1', max(id)::text from modreq.messages where request_id = pg_temp.v('req')::uuid;
insert into it select 'c2', pg_temp.com('sender', 'k1', 'شوف المرفق', pg_temp.fs('a', 'b'));
select pg_temp.say('the same press again: the same comment, its files once', x = pg_temp.v('m1') and (select count(*) from modreq.messages where request_id = pg_temp.v('req')::uuid) = 1 and (select count(*) from modreq.files f where f.message_id::text = x) = 2, x) from pg_temp.v('c2') x;
select pg_temp.say('the same key with another file is refused, not lost silently', x like 'E: %وصل قبل كده%', x) from pg_temp.com('sender', 'k1', 'شوف المرفق', pg_temp.fs('a', 'c')) x;
insert into it select 'c3', pg_temp.com('sender', 'k2', '  ', pg_temp.fs('c'));
select pg_temp.say('files only: «ملف مرفق»', (select body from modreq.messages where id::text = x) = 'ملف مرفق' and (select count(*) from modreq.files f where f.message_id::text = x) = 1, x) from pg_temp.v('c3') x;
select pg_temp.say('no words and no files is refused', x like 'E: %اكتب كلامك%', x) from pg_temp.com('sender', 'k3', ' ', '[]') x;
select pg_temp.say('four files with one comment are refused', x like 'E: %3 ملفات%', x) from pg_temp.com('sender', 'k4', 'أربعة', pg_temp.fs('d', 'e', 'wrong', 'a')) x;
select pg_temp.say('a type storage did not record is refused', x like 'E: %نوع الملف%', x) from pg_temp.com('sender', 'k5', 'نوع', pg_temp.fs('wrong')) x;
select pg_temp.say('a file of somebody else is refused', x like 'E: %مش مفهوم%', x) from pg_temp.com('sender', 'k6', 'مش ملفي', pg_temp.fs('m')) x;
select pg_temp.say('a file that was sent already is refused', x like 'E: %متبعت قبل كده%' and y like 'E: %متبعت قبل كده%', x) from pg_temp.com('sender', 'k7', 'تاني', pg_temp.fs('a')) x, pg_temp.com('sender', 'k8', 'ملف الطلب', pg_temp.fs('own')) y;
select pg_temp.say('and none of the refused ones left a comment', count(*) = 2, count(*)::text) from modreq.messages where request_id = pg_temp.v('req')::uuid;
select pg_temp.say('the manager and the added person send files too', x ~ '^[0-9]+$' and y ~ '^[0-9]+$', x || ' ' || y) from pg_temp.com('boss', 'k9', 'رد', pg_temp.fs('m')) x, pg_temp.com('added', 'k10', '', pg_temp.fs('p')) y;
select pg_temp.say('a colleague and the manager of another branch write nothing', x like 'E: %مش موجود%' and y like 'E: %مش موجود%', x || ' ' || y) from pg_temp.com('mate', 'k11', 'لا', '[]') x, pg_temp.com('far', 'k12', 'لا', '[]') y;
insert into it select 'c4', pg_temp.rpc('sender', format('select public.modification_request_comment(%L, gen_random_uuid(), %L)', pg_temp.v('req'), 'من غير ملف'));
select pg_temp.say('the old call goes on as before', x ~ '^[0-9]+$' and not exists (select 1 from modreq.files f where f.message_id::text = x), x) from pg_temp.v('c4') x;
select pg_temp.say('each comment brings its own files: the sender, the manager', a = '2 1 1 1 0' and b = a, a || ' / ' || b) from (select
  (select string_agg(coalesce(jsonb_array_length(m -> 'files'), 0)::text, ' ' order by (m ->> 'id')::bigint) from jsonb_array_elements(pg_temp.talk(pg_temp.rpc('sender', 'select public.modification_request_talks(false)'))) m) a,
  (select string_agg(coalesce(jsonb_array_length(m -> 'files'), 0)::text, ' ' order by (m ->> 'id')::bigint) from jsonb_array_elements(pg_temp.talk(pg_temp.rpc('boss', 'select public.modification_request_talks(true)'))) m) b) x;
select pg_temp.say('the added person too, and the files of the request stay apart', jsonb_array_length(s -> 'files') = 1 and jsonb_path_query_array(s, '$.talk[*].files[*]') @> jsonb_build_array(jsonb_build_object('path', pg_temp.v('m'))) and jsonb_array_length(jsonb_path_query_array(s, '$.talk[*].files[*]')) = 5)
  from (select x s from jsonb_array_elements(pg_temp.rpc('added', 'select public.claude_questions()')::jsonb -> 'shared') x where x ->> 'id' = pg_temp.v('req')) z;
select pg_temp.say('the list of the request''s own files has no file of a comment, and says that comments take files', jsonb_array_length(j -> 'items') = 1 and (j ->> 'comments')::boolean) from (select pg_temp.rpc('sender', 'select public.modification_request_files(false)')::jsonb j) x;
select pg_temp.say('whoever reads the comment opens its files, nobody else', a = 'added boss sender' and b = a and c = a, concat_ws(' / ', a, b, c)) from (select pg_temp.opens('a') a, pg_temp.opens('m') b, pg_temp.opens('p') c) x;
select pg_temp.say('the file of the request itself: the same people as before', pg_temp.opens('own') is not distinct from pg_temp.v('before'), pg_temp.opens('own'));
update modreq.item_people set removed_by = pg_temp.g('boss'), removed_at = now() where request_id = pg_temp.v('req')::uuid;
select pg_temp.say('removed: closed at once, also the file they sent; the others go on', a = 'boss sender' and b = a, concat_ws(' / ', a, b)) from (select pg_temp.opens('a') a, pg_temp.opens('p') b) x;
select pg_temp.say('our side lists them with their comment', count(*) = 5 and bool_and(m.request_id = r.id), count(*)::text) from modreq.files f join modreq.messages m on m.id = f.message_id join modreq.requests r on r.id = m.request_id where r.id::text = pg_temp.v('req');
select pg_temp.say('only signed-in people call the two new functions; the inner ones nobody', (select bool_and(has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute')) from unnest(array['public.modification_request_comment_files(uuid,uuid,text,jsonb)', 'public.modification_request_comment_file_allowed(text)']) f)
  and not (select bool_or(has_function_privilege('authenticated', f, 'execute') or has_function_privilege('anon', f, 'execute')) from unnest(array['modreq.reads_request(uuid)', 'modreq.message_files_attach(jsonb,uuid,bigint)']) f));
select pg_temp.say('four functions changed and no right', string_agg(replace(replace(b.sig, 'modreq.', ''), 'public.', ''), ' ' order by b.sig) filter (where b.d <> c.d) ~ 'file_ok.*shared_items.*talk.*modification_request_files|modification_request_files.*file_ok.*shared_items.*talk' and count(*) filter (where b.d <> c.d) = 4 and count(*) filter (where b.a <> c.a) = 0,
  string_agg(b.sig, ' ') filter (where b.d <> c.d)) from defs b join pg_temp.now_defs() c using (sig);
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regprocedure('modreq.reads_request(uuid)') is null then raise exception 'الملف مش مطبق'; end if; end $$;
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.talk(uuid,uuid,uuid)', '67808d8c8038241ba8c9da3913d97249', '6430eb0a6c4a91bf49de62795967d213',
      array[$t$'text', m.body, 'files', (select jsonb_agg(jsonb_build_object('path', f.path, 'name', f.name, 'size', f.size) order by f.id) from modreq.files f where f.message_id = m.id), 'by'$t$],
      array[$t$'text', m.body, 'by'$t$]),
    ('modreq.shared_items(uuid)', '9c607bcea95f2913a431fa6e202e89c2', '77f915a2a3fe46e3d217854862787194',
      array[$t$from modreq.files f where f.request_id = r.id and f.message_id is null)$t$],
      array[$t$from modreq.files f where f.request_id = r.id)$t$]),
    ('public.modification_request_files(boolean)', '4567f1a0a4dc2ad3528f1e7dab6c5c47', '46e0a4b6a07ac400d487fd3a59f58b50',
      array[$t$from (select * from modreq.files x where x.message_id is null and case$t$,
        $t$'can_add', not public.ro_is_sup_user(), 'comments', true,$t$],
      array[$t$from (select * from modreq.files x where case$t$,
        $t$'can_add', not public.ro_is_sup_user(),$t$]),
    ('modreq.file_ok(text)', '17f501876f4736339372263027415853', 'a8e582193089b2e26a988ff26530711a',
      array[$t$    and not exists (select 1 from modreq.files f where f.path = p_name and f.message_id is not null and not modreq.reads_request(f.request_id))
    and not exists (select 1 from modreq.requests r where r.image_path$t$],
      array[$t$    and not exists (select 1 from modreq.requests r where r.image_path$t$])) v(sig, was, became, old, new) loop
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
drop policy modification_request_comment_files_select on storage.objects;
drop function public.modification_request_comment_files(uuid, uuid, text, jsonb), public.modification_request_comment_file_allowed(text), modreq.message_files_attach(jsonb, uuid, bigint), modreq.reads_request(uuid);
alter table modreq.files drop column message_id;
notify pgrst, 'reload schema';
-- <<< rollback <<<
select pg_temp.say('after the rollback file: every function as before, with the same rights', not exists (select 1 from defs b full join pg_temp.now_defs() c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
select pg_temp.say('and no comment and no file is lost', (select count(*) from modreq.messages) = (select c + 5 from msgs) and (select count(*) from modreq.files f where f.request_id::text = pg_temp.v('req')) = 6);
select n, chk, ok, detail from st_out order by n;
rollback;
