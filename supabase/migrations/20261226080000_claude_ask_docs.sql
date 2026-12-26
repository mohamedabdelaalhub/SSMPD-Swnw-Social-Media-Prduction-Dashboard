-- A «كلود بيسألك» question can carry up to 3 files from our side (Excel / Word / PDF / CSV / picture), staff request #46.
--   * New: modreq.ask_files. modreq.ask and every existing function are unchanged.
--   * Files live in the private bucket modification-request-files under ask-q/<asked person>/, uploaded by the server only; opened by the person asked and the super admin.
--   * A question with files always accepts files back.
-- After 20261224430000. Does not need 20261226070000.  Rollback: supabase/rollbacks/20261226080000_claude_ask_docs.rollback.sql · Live dry-run: tests/claude-ask-docs-live-rollback.sql
begin;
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
commit;
