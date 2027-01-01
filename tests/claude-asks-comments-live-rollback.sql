-- LIVE dry-run of 20261226070000_claude_asks_comments — ONE transaction ending in ROLLBACK: nobody is asked anything and no file is uploaded (only rows of storage.objects that are undone).
-- As postgres, after 20261224430000 is applied and BEFORE this migration. THROWAWAY staff only (@invalid.test), invented questions; no real question is read or printed. Expect 13 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table ca_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table ca_ctx(k text primary key, v text) on commit drop;
create temp table ca_defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%';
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
  if to_regclass('modreq.files') is null or to_regprocedure('public.claude_question_answer_files(uuid,text,text,text,jsonb)') is null then raise exception 'طبّق 20261224430000 الأول'; end if;
  if to_regprocedure('public.claude_question_done(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table modreq.question_answers
  add column kind text not null default 'answer' check (kind in ('answer', 'comment', 'done')),
  add column client_key uuid;
create unique index question_answers_key on modreq.question_answers(question_id, client_key) where client_key is not null;
alter table modreq.files add column answer_id bigint references modreq.question_answers(id) on delete set null;

create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path, 'pictures', to_jsonb(q.pictures),
    -- every comment, and for an answer sent by the old call only its latest text (a correction is not shown twice)
    'comments', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'choice', a.choice, 'text', a.body, 'photo_path', a.photo_path) order by a.id) from modreq.question_answers a
      where a.question_id = q.id and (a.kind = 'comment' or a.id = (select max(x.id) from modreq.question_answers x where x.question_id = q.id and x.kind = 'answer'))), '[]'::jsonb),
    'about', (select jsonb_build_object('number', b.number, 'body', left(b.body, 160), 'answer', left(concat_ws(' — ', b.answer_choice, nullif(b.answer_text, '')), 160)) from modreq.questions b where b.id = q.about_id)) $$;

create function public.claude_question_comment(p_id uuid, p_key uuid, p_choice text default null, p_text text default '', p_photo text default null, p_files jsonb default '[]') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype; aid bigint; c text := nullif(btrim(coalesce(p_choice, '')), ''); t text := btrim(coalesce(p_text, '')); f text := nullif(btrim(coalesce(p_photo, '')), '');
  files boolean := coalesce(case when jsonb_typeof(p_files) = 'array' then jsonb_array_length(p_files) > 0 end, false);
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_key is null then raise exception 'التعليق مش مفهوم — جرّب تاني'; end if;
  select * into q from modreq.questions where id = p_id and admin_id = me for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  if exists (select 1 from modreq.question_answers a where a.question_id = q.id and a.client_key = p_key) then return modreq.ask_json(q); end if;   -- the same comment sent again
  if q.status <> 'new' then raise exception '%', case when q.status = 'closed' then 'السؤال ده اتقفل، شكرًا' else 'السؤال ده خلص، شكرًا' end; end if;
  if c is not null and not (c = any(q.choices)) then raise exception 'اختار رد من الموجودين'; end if;
  if length(t) > 1000 then raise exception 'التعليق طويل (1000 حرف بالكتير)'; end if;
  if files and not q.allow_photo then raise exception 'السؤال ده من غير ملفات'; end if;
  if c is null and t = '' and f is null then
    if not files then raise exception 'اختار رد أو اكتب تعليق'; end if;
    t := 'ملف مرفق';
  end if;
  if f is not null then
    if not q.allow_photo then raise exception 'السؤال ده من غير صورة'; end if;
    if split_part(f, '/', 2) <> me::text or not public.claude_question_file_allowed(f, true) or exists (select 1 from modreq.question_answers a where a.photo_path = f)
       or not exists (select 1 from storage.objects o where o.bucket_id = 'modification-requests' and o.name = f) then raise exception 'الصورة ما اترفعتش — ارفعها تاني'; end if;
  end if;
  insert into modreq.question_answers(question_id, choice, body, photo_path, kind, client_key) values (q.id, c, t, f, 'comment', p_key) returning id into aid;
  if files then
    if exists (select 1 from modreq.files x, jsonb_array_elements(p_files) y where x.path = y ->> 'path' and x.question_id = q.id) then raise exception 'الملف ده متبعت قبل كده — اختاره تاني'; end if;
    perform modreq.files_attach(p_files, null, null, q.id);
    update modreq.files x set answer_id = aid where x.question_id = q.id and x.path in (select y ->> 'path' from jsonb_array_elements(p_files) y);
  end if;
  -- the question stays 'new' (open) until «خلصت»; answered_at = the latest comment, which also tells an open dashboard
  update modreq.questions set answered_at = now(), seen_at = coalesce(seen_at, now()), answer_choice = c, answer_text = t, photo_path = f where id = q.id returning * into q;
  return modreq.ask_json(q);
end $$;

create function public.claude_question_done(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  select * into q from modreq.questions where id = p_id and admin_id = me for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  if q.status = 'answered' then return modreq.ask_json(q); end if;   -- the same press twice
  if q.status = 'closed' then raise exception 'السؤال ده اتقفل، شكرًا'; end if;
  if q.answered_at is null then raise exception 'اكتب تعليق أو اختار رد الأول'; end if;
  update modreq.questions set status = 'answered', answered_at = now() where id = q.id returning * into q;
  insert into modreq.question_answers(question_id, kind) values (q.id, 'done');
  return modreq.ask_json(q);
end $$;

create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null and x.status <> 'new' order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;

create or replace function modreq.ask_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); extra jsonb; n int;
begin
  if me is null or base is null or jsonb_typeof(base->'notices') is distinct from 'array' then return base; end if;
  select jsonb_agg(x.j order by x.at desc), count(*) filter (where not (x.j->>'read')::boolean) into extra, n from (
    select q.remind_at at, jsonb_build_object('key', 'claude_ask:' || q.id, 'type', 'claude_ask', 'id', q.id::text, 'at', q.remind_at, 'native_read', false, 'message', 'تذكير: كلود مستني ردك على سؤال',
             'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = 'claude_ask:' || q.id)) j
      from modreq.questions q where q.admin_id = me and q.status = 'new' and q.answered_at is null and q.remind_at <= now() order by q.remind_at desc limit 10) x;
  if extra is null then return base; end if;
  return base || jsonb_build_object('notices', (select jsonb_agg(v order by (v->>'at')::timestamptz desc) from jsonb_array_elements(base->'notices' || extra) v), 'unread', coalesce((base->>'unread')::int, 0) + n);
exception when others then return base;
end $$;

create or replace function public.modification_request_files(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'can_add', not public.ro_is_sup_user(), 'items', coalesce((select jsonb_agg(jsonb_build_object('request_id', f.request_id, 'question_id', f.question_id, 'answer_id', f.answer_id,
      'round', (select u.at from modreq.followups u where u.id = f.followup_id), 'path', f.path, 'name', f.name, 'size', f.size) order by f.id)
    from (select * from modreq.files x where case when coalesce(p_all, false) then modreq.ask_owner() else x.path like me || '/%' end order by x.id desc limit 2000) f), '[]'::jsonb));
end $$;

-- grant-decision: modreq.ask_json
-- grant-decision: public.claude_questions
-- grant-decision: modreq.ask_inbox_merge
-- grant-decision: public.modification_request_files
-- grant-decision: public.claude_question_comment
-- grant-decision: public.claude_question_done
revoke all on function public.claude_question_comment(uuid, uuid, text, text, text, jsonb), public.claude_question_done(uuid) from public, anon, service_role;
grant execute on function public.claude_question_comment(uuid, uuid, text, text, text, jsonb), public.claude_question_done(uuid) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare ana text := pg_temp.g('ana'); ben text := pg_temp.g('ben'); a bigint; qid text; o text; v jsonb; v2 jsonb; k1 uuid := gen_random_uuid(); ph text; ok1 boolean; f1 text; n bigint; top bigint;
begin
  a := modreq.ask(ana::uuid, 'سؤال تجربة للتعليقات؟', '', array['أيوه', 'لأ'], true); select q.id::text into qid from modreq.questions q where q.number = a;
  -- an answer given before the change, by the old call, still shows once
  perform modreq.ask(ben::uuid, 'سؤال تجربة قديم؟', '', '{}', false); select q.id::text into o from modreq.questions q where q.admin_id = ben::uuid;
  perform pg_temp.rpc('ben', 'select public.claude_question_answer(($1->>''id'')::uuid, null, ''رد قديم'')', jsonb_build_object('id', o));
  v := pg_temp.rpc('ben', 'select public.claude_questions()');
  perform pg_temp.say(1, 'the old call still answers; its answer shows as one comment', jsonb_array_length(v->'answered'->0->'comments') = 1 and v->'answered'->0->'comments'->0->>'text' = 'رد قديم' and v->'answered'->0->>'status' = 'answered', v->>'error');
  v := pg_temp.rpc('ana', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', qid));
  perform pg_temp.say(2, 'done before any comment: refused', v->>'error' like 'اكتب تعليق%', v->>'error');
  v := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, ($1->>''k'')::uuid, ''أيوه'')', jsonb_build_object('id', qid, 'k', k1));
  v2 := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, ($1->>''k'')::uuid, ''أيوه'')', jsonb_build_object('id', qid, 'k', k1));
  perform pg_temp.say(3, 'a ready answer is a comment; the question stays open; the same comment sent again is not doubled', v->>'status' = 'new' and jsonb_array_length(v2->'comments') = 1, coalesce(v->>'error', v2->>'error'));
  ph := 'ask/' || ana || '/' || gen_random_uuid() || '.jpg'; f1 := ana || '/' || gen_random_uuid() || '.pdf';
  insert into storage.objects(bucket_id, name) values ('modification-requests', ph); insert into storage.objects(bucket_id, name, metadata) values ('modification-request-files', f1, '{"mimetype":"application/pdf","size":900}');
  v := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, ''تاني تعليق'', $1->>''ph'', $1->''f'')', jsonb_build_object('id', qid, 'ph', ph, 'f', jsonb_build_array(jsonb_build_object('path', f1, 'name', 'ورقة.pdf'))));
  v2 := pg_temp.rpc('ana', 'select public.modification_request_files()');
  perform pg_temp.say(4, 'a second comment with a photo and a file: both comments kept in order, the file sits on the second', jsonb_array_length(v->'comments') = 2 and v->'comments'->0->>'choice' = 'أيوه' and v->'comments'->1->>'photo_path' = ph
    and (v2->'items'->0->>'answer_id')::bigint = (v->'comments'->1->>'id')::bigint, coalesce(v->>'error', v2->>'error'));
  v := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, repeat(''س'', 1001))', jsonb_build_object('id', qid));
  perform pg_temp.say(5, 'over 1000 letters: refused, nothing cut', v->>'error' like 'التعليق طويل%', v->>'error');
  v := pg_temp.rpc('ben', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, ''مش سؤالي'')', jsonb_build_object('id', qid));
  v2 := pg_temp.rpc('ben', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', qid));
  perform pg_temp.say(5, 'another person cannot comment or finish it', v->>'code' = '42501' and v2->>'code' = '42501');
  v := pg_temp.rpc('ana', 'select public.claude_questions()');
  perform pg_temp.say(6, 'while open it is in «open» only', jsonb_array_length(v->'open') = 1 and jsonb_array_length(v->'answered') = 0, v->>'error');
  select max(x.id) into top from modreq.question_answers x;
  v := pg_temp.rpc('ana', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', qid));
  v2 := pg_temp.rpc('ana', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', qid));
  select count(*) into n from modreq.question_answers x where x.question_id = qid::uuid and x.id > top and x.kind = 'done';
  perform pg_temp.say(7, '«خلصت» closes it once, one new row for the watcher; the comments stay', v->>'status' = 'answered' and n = 1 and jsonb_array_length(v2->'comments') = 2, coalesce(v->>'error', v2->>'error'));
  v := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, ''بعد الانتهاء'')', jsonb_build_object('id', qid));
  perform pg_temp.say(7, 'no comment after «خلصت»', v->>'error' like 'السؤال ده خلص%', v->>'error');
  v := pg_temp.rpc('own', 'select public.claude_questions_all()');
  perform pg_temp.say(8, 'the owner''s list carries the comments', exists (select 1 from jsonb_array_elements(v->'items') x where (x->>'number')::bigint = a and jsonb_array_length(x->'comments') = 2), v->>'error');
  perform pg_temp.say(8, 'rights: signed-in users only; the tables stay closed', not has_function_privilege('anon', 'public.claude_question_done(uuid)', 'execute') and not has_function_privilege('service_role', 'public.claude_question_done(uuid)', 'execute')
    and not has_table_privilege('authenticated', 'modreq.question_answers', 'select'));
  v := pg_temp.rpc('sup', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', qid));
  perform pg_temp.say(8, 'the read-only supervisor cannot finish anyone''s question', v ? 'error', v->>'error');
end $do$;
do $$ begin perform set_config('swnw.claude_asks_comments_drop', 'yes', true); end $$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('public.claude_question_done(uuid)') is null then raise exception 'الملف مش مطبق'; end if;
  if exists (select 1 from modreq.question_answers where kind <> 'answer') and coalesce(current_setting('swnw.claude_asks_comments_drop', true), '') <> 'yes' then raise exception 'فيه تعليقات: الرجوع بيخلي الشاشة تعرض آخر تعليق بس (الصفوف بتفضل). خد نسخة الأول'; end if;
end $$;
drop function public.claude_question_comment(uuid, uuid, text, text, text, jsonb), public.claude_question_done(uuid);
create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path, 'pictures', to_jsonb(q.pictures),
    'about', (select jsonb_build_object('number', b.number, 'body', left(b.body, 160), 'answer', left(concat_ws(' — ', b.answer_choice, nullif(b.answer_text, '')), 160)) from modreq.questions b where b.id = q.about_id)) $$;

create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;

create or replace function modreq.ask_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); extra jsonb; n int;
begin
  if me is null or base is null or jsonb_typeof(base->'notices') is distinct from 'array' then return base; end if;
  select jsonb_agg(x.j order by x.at desc), count(*) filter (where not (x.j->>'read')::boolean) into extra, n from (
    select q.remind_at at, jsonb_build_object('key', 'claude_ask:' || q.id, 'type', 'claude_ask', 'id', q.id::text, 'at', q.remind_at, 'native_read', false, 'message', 'تذكير: كلود مستني ردك على سؤال',
             'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = 'claude_ask:' || q.id)) j
      from modreq.questions q where q.admin_id = me and q.status = 'new' and q.remind_at <= now() order by q.remind_at desc limit 10) x;
  if extra is null then return base; end if;
  return base || jsonb_build_object('notices', (select jsonb_agg(v order by (v->>'at')::timestamptz desc) from jsonb_array_elements(base->'notices' || extra) v), 'unread', coalesce((base->>'unread')::int, 0) + n);
exception when others then return base;
end $$;

create or replace function public.modification_request_files(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'can_add', not public.ro_is_sup_user(), 'items', coalesce((select jsonb_agg(jsonb_build_object('request_id', f.request_id, 'question_id', f.question_id,
      'round', (select u.at from modreq.followups u where u.id = f.followup_id), 'path', f.path, 'name', f.name, 'size', f.size) order by f.id)
    from (select * from modreq.files x where case when coalesce(p_all, false) then modreq.ask_owner() else x.path like me || '/%' end order by x.id desc limit 2000) f), '[]'::jsonb));
end $$;

-- grant-decision: modreq.ask_json
-- grant-decision: public.claude_questions
-- grant-decision: modreq.ask_inbox_merge
-- grant-decision: public.modification_request_files
-- grant-decision: public.claude_question_comment
-- grant-decision: public.claude_question_done
alter table modreq.files drop column answer_id;
drop index modreq.question_answers_key;
alter table modreq.question_answers drop column client_key, drop column kind;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts the functions and rights back; the rows stay', not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
      from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a)
    and (select count(*) from modreq.question_answers x join modreq.questions q on q.id = x.question_id where q.admin_id = pg_temp.g('ana')::uuid) = 3);
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
