-- LIVE dry-run of 20261224430000_modification_request_files — ONE transaction ending in ROLLBACK: no request is sent, nobody is asked anything and no file is uploaded (only
-- rows of storage.objects that are undone). As postgres, after 20261224370000 is applied. THROWAWAY staff only (@invalid.test), invented words; no real request is read or printed.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table rf_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table rf_ctx(k text primary key, v text) on commit drop;
create temp table rf_defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('modreq', 'public') and p.prokind = 'f';
create function pg_temp.g(k text) returns text language sql as $f$ select v from rf_ctx where rf_ctx.k = $1 $f$;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into rf_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.rpc(p_who text, p_sql text, p jsonb default '{}') returns jsonb language plpgsql as $f$
declare u text; v jsonb; home text := current_user; begin
  select user_id::text into u from public.admins where id = pg_temp.g(p_who)::uuid;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p; exception when others then v := jsonb_build_object('error', sqlerrm, 'code', sqlstate); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
-- an "uploaded" file of this person: the row storage keeps, with the type and size it recorded
create function pg_temp.up(p_who text, p_ext text, p_mime text, p_size bigint default 2000) returns text language plpgsql as $f$
declare n text := pg_temp.g(p_who) || '/' || gen_random_uuid() || '.' || p_ext; begin
  insert into storage.objects(bucket_id, name, metadata) values ('modification-request-files', n, jsonb_build_object('mimetype', p_mime, 'size', p_size)); return n; end $f$;
create function pg_temp.send(p_who text, p_files jsonb, p jsonb default '{"body":"طلب تجربة ومعاه ملف"}') returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, 'select public.modification_request_submit_files($1->''p'', $1->''f'')', jsonb_build_object('p', p, 'f', p_files)) $f$;
create function pg_temp.still(p_id uuid, p_round timestamptz, p_files jsonb) returns jsonb language sql as $f$
  select pg_temp.rpc('ana', 'select public.modification_request_still_files(($1->>''id'')::uuid, ''لسه السعر غلط'', ($1->>''r'')::timestamptz, $1->''f'')', jsonb_build_object('id', p_id, 'r', p_round, 'f', p_files)) $f$;
create function pg_temp.ans(p_id uuid, p_text text, p_files jsonb) returns jsonb language sql as $f$
  select pg_temp.rpc('ana', 'select public.claude_question_answer_files(($1->>''id'')::uuid, null, $1->>''t'', null, $1->''f'')', jsonb_build_object('id', p_id, 't', p_text, 'f', p_files)) $f$;
create function pg_temp.one(p text, nm text default 'أسعار.xlsx') returns jsonb language sql as $f$ select jsonb_build_array(jsonb_build_object('path', p, 'name', nm)) $f$;
create function pg_temp.items(p_who text, p_all boolean default false) returns jsonb language sql as $f$ select pg_temp.rpc(p_who, 'select public.modification_request_files(($1->>''a'')::boolean)', jsonb_build_object('a', p_all))->'items' $f$;
-- how many files of the two throwaway employees this person can open
create function pg_temp.sees(p_who text) returns int language sql as $f$
  select (pg_temp.rpc(p_who, 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-request-files'' and split_part(name, ''/'', 1) in ($1->>''a'', $1->>''b'')', jsonb_build_object('a', pg_temp.g('ana'), 'b', pg_temp.g('ben'))))::text::int $f$;
create function pg_temp.puts(p_who text, p_name text) returns text language sql as $f$
  select coalesce(v->>'code', v::text) from pg_temp.rpc(p_who, 'with x as (insert into storage.objects(bucket_id, name) values (''modification-request-files'', $1->>''n'') returning 1) select to_jsonb(count(*)) from x', jsonb_build_object('n', p_name)) v $f$;
do $pre$ declare k text; u uuid; i uuid; begin
  foreach k in array array['ana:reception', 'ben:accountant', 'gm:general_manager', 'own:super_admin'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'rf-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'rf-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k, split_part(k, ':', 2), true) returning id into i;
    insert into rf_ctx values (split_part(k, ':', 1), i);
  end loop;
end $pre$;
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
do $do$ declare ana text := pg_temp.g('ana'); v jsonb; r uuid; rd timestamptz; q bigint; qid uuid; a bigint; f1 text; f2 text; f3 text; f4 text; f5 text; pic text; pdf text := 'application/pdf'; begin
  perform pg_temp.say(1, 'the bucket: private, 10 MB, the eight types only; the picture bucket did not change', (select not public and file_size_limit = 10485760 and cardinality(allowed_mime_types) = 8 from storage.buckets where id = 'modification-request-files')
    and (select file_size_limit = 2097152 and allowed_mime_types = array['image/png', 'image/jpeg'] from storage.buckets where id = 'modification-requests'));
  f1 := pg_temp.up('ana', 'xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'); f2 := pg_temp.up('ana', 'pdf', pdf); f3 := pg_temp.up('ana', 'csv', 'text/csv'); f4 := pg_temp.up('ana', 'pdf', pdf); f5 := pg_temp.up('ben', 'pdf', pdf);
  perform pg_temp.say(1, 'uploaded and not attached: its person only, not the super admin', pg_temp.sees('ana') = 4 and pg_temp.sees('ben') = 1 and pg_temp.sees('own') = 0 and pg_temp.sees('gm') = 0);
  perform pg_temp.say(2, 'refused: another person''s file, a missing one, a wrong type, too big, a macro name, four files — and no request is left behind',
    pg_temp.send('ana', pg_temp.one(f5))->>'error' like 'الملف مش مفهوم%' and pg_temp.send('ana', pg_temp.one(ana || '/' || gen_random_uuid() || '.pdf'))->>'error' like 'الملف ما اترفعش%'
    and pg_temp.send('ana', pg_temp.one(pg_temp.up('ana', 'pdf', 'text/html')))->>'error' like 'نوع الملف%' and pg_temp.send('ana', pg_temp.one(pg_temp.up('ana', 'pdf', pdf, 10485761)))->>'error' like '%10 ميجا'
    and pg_temp.send('ana', pg_temp.one(ana || '/' || gen_random_uuid() || '.xlsm'))->>'error' like 'الملف مش مفهوم%' and pg_temp.send('ana', pg_temp.one(f1) || pg_temp.one(f2) || pg_temp.one(f3) || pg_temp.one(f4))->>'error' like '3 ملفات%'
    and not exists (select 1 from modreq.requests where created_by = ana::uuid));
  pic := ana || '/' || gen_random_uuid() || '.png'; insert into storage.objects(bucket_id, name, metadata) values ('modification-requests', pic, '{"mimetype":"image/png","size":900}');
  v := pg_temp.send('ana', pg_temp.one(f1, E'أسعار\n<b>\u202Efdp.exe') || pg_temp.one(f2, 'عقد.PDF'), jsonb_build_object('body', 'طلب تجربة بصورة وملفين', 'image_path', pic)); r := (v->>'id')::uuid;
  perform pg_temp.say(3, 'one request with the picture and two files; the names are plain text ending with the real type', r is not null and (select image_path = pic from modreq.requests where id = r)
    and (select array_agg(name order by id) from modreq.files where request_id = r) = array['أسعار<b>fdp.xlsx', 'عقد.pdf'], v->>'error');
  perform pg_temp.say(3, 'the sender and the super admin open them; a colleague and the general manager do not', pg_temp.sees('own') = 2 and pg_temp.sees('ben') = 1 and pg_temp.sees('gm') = 0
    and jsonb_array_length(pg_temp.items('ana')) = 2 and pg_temp.items('ben') = '[]' and pg_temp.items('own') = '[]' and exists (select 1 from jsonb_array_elements(pg_temp.items('own', true)) x where x->>'path' = f1)
    and pg_temp.items('gm', true) = '[]' and pg_temp.items('ana', true) = '[]');
  perform pg_temp.say(3, 'a file is sent once; the old call without files works as before', pg_temp.send('ana', pg_temp.one(f1))->>'error' like 'الملف ده متبعت%' and pg_temp.rpc('ana', 'select public.modification_request_submit(''{"body":"طلب تجربة من غير ملفات"}'')')->>'number' is not null);
  perform pg_temp.say(4, 'a browser writes in its own folder and the known types only; nobody replaces or deletes', pg_temp.puts('ana', ana || '/' || gen_random_uuid() || '.docx') = '1'
    and (select bool_and(pg_temp.puts(k, n) = '42501') from (values ('ben', ana || '/' || gen_random_uuid() || '.pdf'), ('own', ana || '/' || gen_random_uuid() || '.pdf'), ('ana', ana || '/' || gen_random_uuid() || '.docm'), ('ana', ana || '/' || gen_random_uuid() || '.zip'), ('ana', ana || '/x.pdf')) t(k, n))
    and (select count(*) = 2 and bool_and(cmd in ('INSERT', 'SELECT')) from pg_policies where schemaname = 'storage' and policyname like 'modification\_request\_files%'));
  update modreq.followup_start set at = now() - interval '2 hours'; rd := now() - interval '1 hour'; update modreq.requests set status = 'done', status_note = 'اتظبط', status_at = rd where id = r;
  v := pg_temp.still(r, rd, pg_temp.one(f3, 'تاني.csv'));
  perform pg_temp.say(5, '«لسه فيه مشكلة» with a file: the same number comes back with it, tied to that answer', v->>'state' = 'still' and (select x->'round' = v->'rounds'->0->'at' from jsonb_array_elements(pg_temp.items('ana')) x where x->>'path' = f3), v->>'error');
  perform pg_temp.say(5, 'pressed twice: nothing doubles; other files after the answer are refused, not dropped', pg_temp.still(r, rd, pg_temp.one(f3))->>'already' = 'true' and pg_temp.still(r, rd, pg_temp.one(f4))->>'error' like 'حالة الطلب%' and (select count(*) from modreq.files where request_id = r) = 3);
  q := modreq.ask(ana::uuid, 'ابعت الأسعار التجربة؟', '', '{}', true); select id into qid from modreq.questions where number = q; v := pg_temp.ans(qid, '', pg_temp.one(f4, 'رد.pdf')); select max(id) into a from modreq.question_answers where question_id = qid;
  perform pg_temp.say(6, 'an answer that is only a file', v->>'status' = 'answered' and v->>'answer_text' = 'ملف مرفق' and exists (select 1 from modreq.files where question_id = qid and path = f4), v->>'error');
  v := pg_temp.ans(qid, 'ملف مرفق', pg_temp.one(f4) || pg_temp.one(pg_temp.up('ana', 'doc', 'application/msword'), 'x.doc'));
  perform pg_temp.say(6, 'the same words with one more file: a new numbered answer', (select max(id) > a from modreq.question_answers where question_id = qid) and (select count(*) from modreq.files where question_id = qid) = 2, v->>'error');
  q := modreq.ask(ana::uuid, 'سؤال تجربة من غير صور؟', '', '{}', false); perform pg_temp.say(6, 'a question that takes no picture takes no file', pg_temp.ans((select id from modreq.questions where number = q), 'كلام', '[]')->>'error' like '%من غير ملفات');
  perform pg_temp.say(7, 'rights: nothing for anon; the table and the helpers are closed to every browser role; RLS on', (select relrowsecurity from pg_class where oid = 'modreq.files'::regclass)
    and not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) z where has_table_privilege(z, 'modreq.files', 'select') or has_table_privilege(z, 'modreq.files', 'insert') or has_function_privilege(z, 'modreq.files_attach(jsonb, uuid, bigint, uuid)', 'execute'))
    and not exists (select 1 from unnest(array['modification_request_submit_files(jsonb, jsonb)', 'modification_request_still_files(uuid, text, timestamptz, jsonb)', 'claude_question_answer_files(uuid, text, text, text, jsonb)', 'modification_request_files(boolean)', 'modification_request_attachment_allowed(text, boolean)']) s where has_function_privilege('anon', 'public.' || s, 'execute'))
    and (to_regprocedure('public.ro_wall()') is null or exists (select 1 from pg_trigger where tgrelid = 'modreq.files'::regclass and not tgisinternal)));
end $do$;
do $$ begin perform set_config('swnw.modreq_files_drop', 'yes', true); end $$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.files') is null then raise exception 'الملف مش مطبق'; end if;
  if exists (select 1 from modreq.files) and coalesce(current_setting('swnw.modreq_files_drop', true), '') <> 'yes' then raise exception 'فيه ملفات مربوطة بطلبات، والربط ده هيضيع — خد نسخة الأول'; end if;
end $$;
drop policy modification_request_files_insert on storage.objects;
drop policy modification_request_files_select on storage.objects;
drop function public.modification_request_files(boolean), public.claude_question_answer_files(uuid, text, text, text, jsonb), public.modification_request_still_files(uuid, text, timestamptz, jsonb),
  public.modification_request_submit_files(jsonb, jsonb), modreq.files_attach(jsonb, uuid, bigint, uuid), public.modification_request_attachment_allowed(text, boolean), modreq.file_mime(text);
drop table modreq.files;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts everything back: same functions, same rights; requests, answers and pictures stay', to_regclass('modreq.files') is null and (select count(*) from modreq.requests where created_by = pg_temp.g('ana')::uuid) = 2
    and not exists (select 1 from pg_policies where schemaname = 'storage' and policyname like 'modification\_request\_files%') and pg_temp.sees('ana') = 0
    and not exists (select 1 from rf_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('modreq', 'public') and p.prokind = 'f') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
end $do$;
select n, chk, ok, detail from rf_out order by n, chk;
rollback;
