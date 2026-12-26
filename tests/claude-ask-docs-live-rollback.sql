-- LIVE dry-run of 20261226080000_claude_ask_docs — ONE transaction ending in ROLLBACK: nobody is asked anything and no file is uploaded (only rows of storage.objects that are undone).
-- As postgres, after 20261224430000 is applied and BEFORE this migration. THROWAWAY staff only (@invalid.test), invented questions; no real question is read or printed. Expect 11 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table ca_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table ca_ctx(k text primary key, v text) on commit drop;
create temp table ca_defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%' or p.proname like 'personal\_home%';
create function pg_temp.g(k text) returns text language sql as $f$ select v from ca_ctx where ca_ctx.k = $1 $f$;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into ca_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.rpc(p_who text, p_sql text, p jsonb default '{}') returns jsonb language plpgsql as $f$
declare u text; v jsonb; home text := current_user; begin
  select user_id::text into u from public.admins where id = pg_temp.g(p_who)::uuid;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p; exception when others then v := jsonb_build_object('error', sqlerrm, 'code', sqlstate); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.ans(p_who text, p_id text, c text default null, t text default '', f text default null) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, 'select public.claude_question_answer(($1->>''id'')::uuid, $1->>''c'', $1->>''t'', $1->>''f'')', jsonb_build_object('id', p_id, 'c', c, 't', t, 'f', f)) $f$;
do $pre$ declare k text; u uuid; i uuid; begin
  foreach k in array array['ana:reception', 'ben:accountant', 'gm:general_manager', 'own:super_admin', 'sup:system_supervisor'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ca-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'ca-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k, split_part(k, ':', 2), true) returning id into i;
    insert into ca_ctx values (split_part(k, ':', 1), i);
  end loop;
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('modreq.ask(uuid, text, text, text[], boolean, text[], bigint)') is null or to_regprocedure('modreq.file_mime(text)') is null then raise exception 'طبّق 20261224370000 و20261224430000 الأول'; end if;
  if to_regclass('modreq.question_docs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table modreq.question_docs(
  question_id uuid not null references modreq.questions(id) on delete cascade,
  position smallint not null check (position between 1 and 3),
  path text not null unique,
  name text not null check (length(name) between 1 and 120),
  mime text not null,
  size bigint not null check (size between 1 and 10485760),
  primary key (question_id, position));
alter table modreq.question_docs enable row level security;
revoke all on modreq.question_docs from public, anon, authenticated, service_role;

-- the files are uploaded FIRST by the server (bucket modification-request-files, ask-q/<asked person>/); question and files appear in one step
create function modreq.ask_files(p_admin uuid, p_body text, p_files jsonb, p_why text default '', p_choices text[] default '{}', p_photo boolean default false, p_pictures text[] default '{}', p_about bigint default null) returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare n bigint; qid uuid; x jsonb; i int := 0; pth text; ext text; nm text; m jsonb; paths text[]; old boolean;
begin
  if jsonb_typeof(p_files) is distinct from 'array' then raise exception 'قايمة الملفات مش مفهومة'; end if;
  if jsonb_array_length(p_files) not between 1 and 3 then raise exception 'من ملف لـ3 ملفات'; end if;
  paths := array(select e ->> 'path' from jsonb_array_elements(p_files) with ordinality u(e, o) order by o);
  if array_position(paths, null) is not null or cardinality(paths) <> (select count(distinct v) from unnest(paths) v) then raise exception 'مكان الملف ناقص أو متكرر'; end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.ask:' || p_admin::text, 0));
  select q.id into qid from modreq.questions q where q.admin_id = p_admin and q.status = 'new' and q.body = btrim(p_body);
  old := found;
  n := modreq.ask(p_admin, p_body, p_why, p_choices, true, p_pictures, p_about);   -- the person can always send files back
  select q.id into qid from modreq.questions q where q.number = n for update;
  if exists (select 1 from modreq.question_docs d where d.question_id = qid) then   -- the bridge sent it twice
    if array(select d.path from modreq.question_docs d where d.question_id = qid order by d.position) is distinct from paths then raise exception 'نفس السؤال مستني رد بملفات تانية'; end if;
    return n;
  end if;
  -- an open question with the same words but no files is not silently given some
  if old then raise exception 'نفس السؤال مستني رد من غير ملفات'; end if;
  for x in select e from jsonb_array_elements(p_files) with ordinality u(e, o) order by o loop
    i := i + 1; pth := x ->> 'path'; ext := substring(pth from '\.([a-z]+)$');
    if pth !~ ('^ask-q/' || p_admin || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|png|jpg|csv|xlsx|xls|docx|doc)$') then raise exception 'مكان الملف مش مقبول'; end if;
    select o.metadata into m from storage.objects o where o.bucket_id = 'modification-request-files' and o.name = pth;
    if not found then raise exception 'الملف ما اترفعش في مكان الموظف ده'; end if;
    if split_part(coalesce(m ->> 'mimetype', ''), ';', 1) <> modreq.file_mime(ext) then raise exception 'نوع الملف مش مقبول'; end if;
    if coalesce((m ->> 'size')::bigint, 0) not between 1 and 10485760 then raise exception 'الملف فاضي أو أكبر من 10 ميجا'; end if;
    nm := btrim(regexp_replace(regexp_replace(coalesce(x ->> 'name', ''), U&'[\0001-\001F\007F-\009F\200B-\200F\2028-\202E\2060-\2069\FEFF]', '', 'g'), '\.[^.]*$', ''));
    insert into modreq.question_docs(question_id, position, path, name, mime, size) values (qid, i, pth, coalesce(nullif(left(nm, 110), ''), 'ملف') || '.' || ext, modreq.file_mime(ext), (m ->> 'size')::bigint);
  end loop;
  return n;
end $$;

-- who opens a question's file: the person asked and the super admin, and only once a question carries it
create function public.claude_question_doc_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and exists (select 1 from modreq.question_docs d join modreq.questions q on q.id = d.question_id
    where d.path = p_name and (q.admin_id = public.my_admin_id() or modreq.ask_owner())) $$;
create policy claude_question_doc_select on storage.objects for select to authenticated
  using (bucket_id = 'modification-request-files' and name like 'ask-q/%' and public.claude_question_doc_allowed(name));

create function public.claude_question_docs(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); every boolean := coalesce(p_all, false);
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if every and not modreq.ask_owner() then raise exception 'القايمة دي للمالك بس' using errcode = '42501'; end if;
  return jsonb_build_object('items', coalesce((select jsonb_agg(jsonb_build_object('question_id', d.question_id, 'path', d.path, 'name', d.name, 'size', d.size) order by q.number, d.position)
    from modreq.question_docs d join modreq.questions q on q.id = d.question_id where every or q.admin_id = me), '[]'::jsonb));
end $$;

-- grant-decision: modreq.ask_files
-- grant-decision: public.claude_question_doc_allowed
-- grant-decision: public.claude_question_docs
revoke all on function modreq.ask_files(uuid, text, jsonb, text, text[], boolean, text[], bigint) from public, anon, authenticated, service_role;
revoke all on function public.claude_question_doc_allowed(text), public.claude_question_docs(boolean) from public, anon, service_role;
grant execute on function public.claude_question_doc_allowed(text), public.claude_question_docs(boolean) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare ana text := pg_temp.g('ana'); ben text := pg_temp.g('ben'); a bigint; qid text; p1 text; p2 text; px text; v jsonb; m text; ok1 boolean := false; ok2 boolean := false; ok3 boolean := false; f jsonb; meta jsonb := '{"mimetype":"application/pdf","size":900}';
begin
  p1 := 'ask-q/' || ana || '/' || gen_random_uuid() || '.pdf'; p2 := 'ask-q/' || ana || '/' || gen_random_uuid() || '.pdf'; px := 'ask-q/' || ben || '/' || gen_random_uuid() || '.pdf';
  f := jsonb_build_array(jsonb_build_object('path', p1, 'name', 'كشف <تجربة>.pdf'));
  begin perform modreq.ask_files(ana::uuid, 'سؤال تجربة بملف ناقص؟', f); exception when others then ok1 := sqlerrm like 'الملف ما اترفعش%'; end;
  perform pg_temp.say(1, 'a file that is not uploaded: refused, no question appears', ok1 and not exists (select 1 from modreq.questions where admin_id = ana::uuid));
  insert into storage.objects(bucket_id, name, metadata) values ('modification-request-files', p1, meta), ('modification-request-files', p2, meta), ('modification-request-files', px, meta);
  perform pg_temp.say(1, 'an uploaded file without a question opens for nobody', (select bool_and(pg_temp.rpc(k, 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-request-files'' and name like ''ask-q/%''')::text = '0') from unnest(array['ana', 'ben', 'gm', 'own', 'sup']) k));
  begin perform modreq.ask_files(ana::uuid, 'ملف حد تاني تجربة؟', jsonb_build_array(jsonb_build_object('path', px, 'name', 'x'))); exception when others then ok2 := sqlerrm like 'مكان الملف%'; end;
  perform pg_temp.say(1, 'a file from another person''s folder: refused, no question', ok2 and not exists (select 1 from modreq.questions where admin_id = ana::uuid));
  a := modreq.ask_files(ana::uuid, 'راجع الكشف التجربة وابعته تاني؟', f); select q.id::text into qid from modreq.questions q where q.number = a;
  perform pg_temp.say(2, 'sent twice: one question; other files for the same words: refused', modreq.ask_files(ana::uuid, 'راجع الكشف التجربة وابعته تاني؟', f) = a);
  begin perform modreq.ask_files(ana::uuid, 'راجع الكشف التجربة وابعته تاني؟', jsonb_build_array(jsonb_build_object('path', p2, 'name', 'x'))); exception when others then ok3 := sqlerrm like 'نفس السؤال%'; end;
  perform pg_temp.say(2, 'refused: the second send with another file', ok3);
  v := pg_temp.rpc('ana', 'select public.claude_question_docs()');
  perform pg_temp.say(3, 'the person sees name and size; the question accepts files back', v->'items'->0->>'name' = 'كشف <تجربة>.pdf' and v->'items'->0->>'size' = '900' and v->'items'->0->>'question_id' = qid and (select allow_photo from modreq.questions where id = qid::uuid), v->>'error');
  perform pg_temp.say(3, 'only the person asked and the super admin open the file', pg_temp.rpc('ana', 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-request-files'' and name like ''ask-q/%''')::text = '1' and pg_temp.rpc('own', 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-request-files'' and name like ''ask-q/%''')::text = '1'
    and (select bool_and(pg_temp.rpc(k, 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-request-files'' and name like ''ask-q/%''')::text = '0') from unnest(array['ben', 'gm', 'sup']) k));
  perform pg_temp.say(4, 'another person''s list is empty; only the owner reads all', jsonb_array_length(pg_temp.rpc('ben', 'select public.claude_question_docs()')->'items') = 0 and pg_temp.rpc('ben', 'select public.claude_question_docs(true)')->>'code' = '42501'
    and exists (select 1 from jsonb_array_elements(pg_temp.rpc('own', 'select public.claude_question_docs(true)')->'items') x where x->>'question_id' = qid));
  perform pg_temp.say(5, 'no browser writes in ask-q/', (select bool_and(pg_temp.rpc(k, 'with x as (insert into storage.objects(bucket_id, name) values (''modification-request-files'', ''ask-q/' || pg_temp.g(k) || '/' || gen_random_uuid() || '.pdf'') returning 1) select to_jsonb(count(*)) from x') ? 'error') from unnest(array['ana', 'own']) k));
  perform pg_temp.say(5, 'rights: no browser role and not the service role can ask; the table is closed', not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r where has_function_privilege(r, 'modreq.ask_files(uuid, text, jsonb, text, text[], boolean, text[], bigint)', 'execute') or has_table_privilege(r, 'modreq.question_docs', 'select'))
    and not has_function_privilege('anon', 'public.claude_question_docs(boolean)', 'execute'));
end $do$;
do $$ begin perform set_config('swnw.claude_ask_docs_drop', 'yes', true); end $$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.question_docs') is null then raise exception 'الملف مش مطبق'; end if;
  if exists (select 1 from modreq.question_docs) and coalesce(current_setting('swnw.claude_ask_docs_drop', true), '') <> 'yes' then raise exception 'فيه أسئلة معاها ملفات، والربط ده هيضيع. خد نسخة الأول'; end if;
end $$;
drop policy claude_question_doc_select on storage.objects;
drop function public.claude_question_doc_allowed(text), public.claude_question_docs(boolean), modreq.ask_files(uuid, text, jsonb, text, text[], boolean, text[], bigint);
drop table modreq.question_docs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts everything back; the questions stay', to_regclass('modreq.question_docs') is null and exists (select 1 from modreq.questions where admin_id = pg_temp.g('ana')::uuid)
    and not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
      from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%' or p.proname like 'personal\_home%') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
