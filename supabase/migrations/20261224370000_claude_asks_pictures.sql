-- «كلود بيسألك» with pictures (owner 2026-12-24: why is a picture not sent to the person whose opinion we need).
--   * A question can carry up to 3 pictures from our side (a screen sample): the same private bucket 'modification-requests', own folder ask-q/<asked person>/.
--     Uploaded by the server only; read only by the person asked and the super admin, and only once a question carries the picture.
--   * modreq.ask gets two more arguments: p_pictures (already uploaded paths) and p_about (the number of an earlier ANSWERED question of the SAME person),
--     shown as «بخصوص ردك على سؤال …». The old call with 5 arguments works as it is.
--   * The same question sent twice is still one question; the same words with other pictures while it waits are refused, not dropped silently.
-- After 20261224290000 and 20261224310000.
-- Rollback: supabase/rollbacks/20261224370000_claude_asks_pictures.rollback.sql · Live dry-run: tests/claude-asks-pictures-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('modreq.ask(uuid, text, text, text[], boolean)') is null or to_regclass('public.claude_ask_signals') is null then raise exception 'طبّق 20261224290000 و20261224310000 الأول (أو الملف ده مطبق من قبل)'; end if;
end $$;

alter table modreq.questions
  add column pictures text[] not null default '{}' check (cardinality(pictures) <= 3 and array_position(pictures, null) is null),
  add column about_id uuid references modreq.questions(id) on delete set null;
create index questions_about on modreq.questions(about_id) where about_id is not null;

-- the pictures are uploaded FIRST; the question is inserted with them in one step, so nobody ever sees it without them
drop function modreq.ask(uuid, text, text, text[], boolean);
create function modreq.ask(p_admin uuid, p_body text, p_why text default '', p_choices text[] default '{}', p_photo boolean default false, p_pictures text[] default '{}', p_about bigint default null) returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare n bigint; q modreq.questions%rowtype; ab uuid; pics text[] := coalesce(p_pictures, '{}');
  c text[] := array(select btrim(x) from unnest(coalesce(p_choices, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '' order by o);
begin
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and a.user_id is not null and a.role <> 'ai_assistant') then raise exception 'الحساب ده مش موجود أو موقوف'; end if;
  if cardinality(c) > 4 or exists (select 1 from unnest(c) x where length(x) > 60) or cardinality(c) <> (select count(distinct x) from unnest(c) x) then raise exception 'الردود الجاهزة: 4 بالكتير، 60 حرف للواحد، ومن غير تكرار'; end if;
  if cardinality(pics) > 3 or cardinality(pics) <> (select count(distinct x) from unnest(pics) x) then raise exception 'الصور: 3 بالكتير، ومن غير تكرار'; end if;
  if exists (select 1 from unnest(pics) x where x !~ ('^ask-q/' || p_admin || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg)$')
       or not exists (select 1 from storage.objects o where o.bucket_id = 'modification-requests' and o.name = x)) then raise exception 'الصورة ما اترفعتش في مكان الموظف ده'; end if;
  if p_about is not null then
    select x.id into ab from modreq.questions x where x.number = p_about and x.admin_id = p_admin and x.answered_at is not null;
    if not found then raise exception 'السؤال القديم لازم يكون لنفس الموظف وعليه رد'; end if;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.ask:' || p_admin::text, 0));
  select * into q from modreq.questions x where x.admin_id = p_admin and x.status = 'new' and x.body = btrim(p_body);   -- the bridge sent it twice
  if found then
    if (q.pictures, q.about_id) is distinct from (pics, ab) then raise exception 'نفس السؤال مستني رد بصور أو سؤال قديم مختلف — اقفله الأول (رقم %)', q.number; end if;
    return q.number;
  end if;
  insert into modreq.questions(admin_id, body, why, choices, allow_photo, remind_at, pictures, about_id)
    values (p_admin, btrim(p_body), btrim(regexp_replace(coalesce(p_why, ''), '\s+', ' ', 'g')), c, coalesce(p_photo, false), modreq.ask_remind_at(now()), pics, ab) returning number into n;
  return n;
end $$;

-- the same question + its pictures and the earlier question it follows (cut short: only to remind)
create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path, 'pictures', to_jsonb(q.pictures),
    'about', (select jsonb_build_object('number', b.number, 'body', left(b.body, 160), 'answer', left(concat_ws(' — ', b.answer_choice, nullif(b.answer_text, '')), 160)) from modreq.questions b where b.id = q.about_id)) $$;

-- ask-q/<the asked person's id>/<uuid>.png|jpg — read only: a picture that a question carries, by the person asked or the super admin. No browser writes there.
create function public.claude_question_picture_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_name, '') like 'ask-q/%' and public.my_admin_id() is not null
    and exists (select 1 from modreq.questions q where p_name = any(q.pictures) and (q.admin_id = public.my_admin_id() or modreq.ask_owner())) $$;
create policy claude_question_picture_select on storage.objects for select to authenticated
  using (bucket_id = 'modification-requests' and public.claude_question_picture_allowed(name));

-- grant-decision: modreq.ask
-- grant-decision: modreq.ask_json
-- grant-decision: public.claude_question_picture_allowed
revoke all on function modreq.ask(uuid, text, text, text[], boolean, text[], bigint), modreq.ask_json(modreq.questions) from public, anon, authenticated, service_role;
revoke all on function public.claude_question_picture_allowed(text) from public, anon, service_role;
grant execute on function public.claude_question_picture_allowed(text) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
