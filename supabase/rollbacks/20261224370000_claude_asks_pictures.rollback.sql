-- Rollback of 20261224370000_claude_asks_pictures: modreq.ask and modreq.ask_json go back to their text of 20261224290000; the pictures' rule and the two columns go. Questions and answers stay.
-- It stops when a question carries a picture or follows another one: set swnw.claude_asks_pictures_drop = 'yes' first to drop those links. The picture files stay in the
-- private bucket (nobody but the server can open them then). Undo this file before 20261224310000 and 20261224290000.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('public.claude_question_picture_allowed(text)') is null then raise exception 'الملف مش مطبق'; end if;
  if exists (select 1 from modreq.questions where pictures <> '{}' or about_id is not null) and coalesce(current_setting('swnw.claude_asks_pictures_drop', true), '') <> 'yes' then raise exception 'فيه أسئلة معاها صور أو مربوطة بسؤال قديم، والربط ده هيضيع — خد نسخة الأول'; end if;
end $$;
drop policy claude_question_picture_select on storage.objects;
drop function public.claude_question_picture_allowed(text);
create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path) $$;
drop function modreq.ask(uuid, text, text, text[], boolean, text[], bigint);
create function modreq.ask(p_admin uuid, p_body text, p_why text default '', p_choices text[] default '{}', p_photo boolean default false) returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare n bigint; c text[] := array(select btrim(x) from unnest(coalesce(p_choices, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '' order by o);
begin
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and a.user_id is not null and a.role <> 'ai_assistant') then raise exception 'الحساب ده مش موجود أو موقوف'; end if;
  if cardinality(c) > 4 or exists (select 1 from unnest(c) x where length(x) > 60) or cardinality(c) <> (select count(distinct x) from unnest(c) x) then raise exception 'الردود الجاهزة: 4 بالكتير، 60 حرف للواحد، ومن غير تكرار'; end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.ask:' || p_admin::text, 0));
  select q.number into n from modreq.questions q where q.admin_id = p_admin and q.status = 'new' and q.body = btrim(p_body);   -- the bridge sent it twice
  if found then return n; end if;
  insert into modreq.questions(admin_id, body, why, choices, allow_photo, remind_at)
    values (p_admin, btrim(p_body), btrim(regexp_replace(coalesce(p_why, ''), '\s+', ' ', 'g')), c, coalesce(p_photo, false), modreq.ask_remind_at(now())) returning number into n;
  return n;
end $$;
revoke all on function modreq.ask(uuid, text, text, text[], boolean), modreq.ask_json(modreq.questions) from public, anon, authenticated, service_role;
drop index modreq.questions_about;
alter table modreq.questions drop column about_id, drop column pictures;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
