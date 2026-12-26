-- «كلود بيسألك»: several comments on one question (staff request #45; picture approved 2026-12-26).
--   * A comment (text and / or a ready answer, a photo, files) is its own row of modreq.question_answers (kind 'comment'), with its time. Nothing is edited or overwritten.
--   * The question stays open ('new') until «خلصت» (claude_question_done): status 'answered' + one row of kind 'done'. The server's watcher that follows the highest row number sees both.
--   * The old calls (claude_question_answer / _files) stay as they were (rows of kind 'answer'), so a tab opened before this file loses nothing.
--   * answer_choice / answer_text / photo_path of the question hold the latest comment, as they held the latest answer.
--   * No new table. No reminder once a comment came.
-- After 20261224430000.  Rollback: supabase/rollbacks/20261226070000_claude_asks_comments.rollback.sql · Live dry-run: tests/claude-asks-comments-live-rollback.sql
begin;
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
commit;
