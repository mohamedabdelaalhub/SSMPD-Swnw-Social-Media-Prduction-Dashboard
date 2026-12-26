-- Rollback of 20261226120000_questions_decisions: the owner's tab, the decisions, the conversation and the log go; the changed functions return to their previous bodies.
-- Every question and answer stays. Decisions, plans, messages and the log are LOST: with any of them present take a copy, then set swnw.questions_decisions_drop = 'yes'.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.decider') is null then raise exception 'الملف مش مطبق'; end if;
  if (exists (select 1 from modreq.messages) or exists (select 1 from modreq.question_events where kind not in ('asked', 'answered')) or exists (select 1 from modreq.questions where source <> 'ask'))
     and coalesce(current_setting('swnw.questions_decisions_drop', true), '') <> 'yes' then raise exception 'فيه قرارات أو تعليقات: الرجوع بيشيلها. خد نسخة الأول'; end if;
end $$;
drop trigger q_asked on modreq.questions;
drop trigger q_keep on modreq.questions;
drop trigger q_answered on modreq.question_answers;
drop trigger q_keep on modreq.question_answers;
drop trigger q_keep_all on modreq.question_answers;
drop trigger ask_signal on modreq.questions;
create or replace function modreq.ask_signal() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into public.claude_ask_signals as s (recipient_admin_id)
    select a.id from public.admins a where a.active and (a.id = new.admin_id or a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role = 'super_admin')) order by a.id
    on conflict (recipient_admin_id) do update set n = s.n + 1, at = now();
  return null;
exception when others then return null;
end $$;
create trigger ask_signal after insert or update of status, answered_at on modreq.questions for each row execute function modreq.ask_signal();
create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path, 'pictures', to_jsonb(q.pictures),
    -- every comment, and for an answer sent by the old call only its latest text (a correction is not shown twice)
    'comments', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'choice', a.choice, 'text', a.body, 'photo_path', a.photo_path) order by a.id) from modreq.question_answers a
      where a.question_id = q.id and (a.kind = 'comment' or a.id = (select max(x.id) from modreq.question_answers x where x.question_id = q.id and x.kind = 'answer'))), '[]'::jsonb),
    'about', (select jsonb_build_object('number', b.number, 'body', left(b.body, 160), 'answer', left(concat_ws(' — ', b.answer_choice, nullif(b.answer_text, '')), 160)) from modreq.questions b where b.id = q.about_id)) $$;
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null and x.status <> 'new' order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;
create or replace function public.claude_questions_all() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not modreq.ask_owner() then raise exception 'القايمة دي للمالك بس' using errcode = '42501'; end if;
  return jsonb_build_object('waiting', (select count(*) from modreq.questions where status = 'new'),
    'items', coalesce((select jsonb_agg(modreq.ask_json(q) || jsonb_build_object('name', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = q.admin_id), 'seen_at', q.seen_at, 'reminders', modreq.ask_reminders(q))
        order by q.status <> 'new', coalesce(q.answered_at, q.closed_at, q.created_at) desc, q.number desc)
      from (select * from modreq.questions x order by x.status <> 'new', x.created_at desc limit 200) q), '[]'::jsonb));
end $$;
create or replace function public.claude_question_file_allowed(p_name text, p_write boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^ask/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg)$'
    and case when split_part(p_name, '/', 2) = public.my_admin_id()::text then not p_write or not public.ro_is_sup_user() else not p_write and modreq.ask_owner() end $$;
create or replace function public.claude_question_picture_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_name, '') like 'ask-q/%' and public.my_admin_id() is not null
    and exists (select 1 from modreq.questions q where p_name = any(q.pictures) and (q.admin_id = public.my_admin_id() or modreq.ask_owner())) $$;
create or replace function public.claude_question_doc_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and exists (select 1 from modreq.question_docs d join modreq.questions q on q.id = d.question_id
    where d.path = p_name and (q.admin_id = public.my_admin_id() or modreq.ask_owner())) $$;
create or replace function public.claude_question_docs(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); every boolean := coalesce(p_all, false);
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if every and not modreq.ask_owner() then raise exception 'القايمة دي للمالك بس' using errcode = '42501'; end if;
  return jsonb_build_object('items', coalesce((select jsonb_agg(jsonb_build_object('question_id', d.question_id, 'path', d.path, 'name', d.name, 'size', d.size) order by q.number, d.position)
    from modreq.question_docs d join modreq.questions q on q.id = d.question_id where every or q.admin_id = me), '[]'::jsonb));
end $$;
create or replace function public.modification_request_attachment_allowed(p_name text, p_write boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|png|jpg|csv|xlsx|xls|docx|doc)$'
    and case when split_part(p_name, '/', 1) = public.my_admin_id()::text then not p_write or not public.ro_is_sup_user()
      else not p_write and modreq.ask_owner() and exists (select 1 from modreq.files f where f.path = p_name) end $$;
create or replace function public.modification_request_files(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'can_add', not public.ro_is_sup_user(), 'items', coalesce((select jsonb_agg(jsonb_build_object('request_id', f.request_id, 'question_id', f.question_id, 'answer_id', f.answer_id,
      'round', (select u.at from modreq.followups u where u.id = f.followup_id), 'path', f.path, 'name', f.name, 'size', f.size) order by f.id)
    from (select * from modreq.files x where case when coalesce(p_all, false) then modreq.ask_owner() else x.path like me || '/%' end order by x.id desc limit 2000) f), '[]'::jsonb));
end $$;
create or replace function public.claude_question_done(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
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
drop function public.claude_question_message(uuid, uuid, text, text), public.claude_decisions_allowed(), public.claude_decisions_board(), public.claude_decisions_days(date), public.claude_decisions_day(date, int),
  public.claude_decisions_search(text, uuid, text, int), public.claude_decision_get(uuid), public.claude_decision_seen(uuid), public.claude_decision_set(uuid, text, bigint, text, text), public.claude_decision_undo(uuid),
  public.claude_decision_reply(uuid, uuid, text, text);
drop function modreq.plan_info(bigint, bigint), modreq.plan(bigint, bigint, boolean, text, text), modreq.begin_work(bigint), modreq.finish_work(bigint, text), modreq.record_chat_answer(bigint, text, timestamptz), modreq.ask_reply(bigint, text),
  modreq.import_old(text, uuid, text, text, timestamptz, timestamptz, text, text, boolean), modreq.say(uuid, uuid, uuid, text, text, uuid), modreq.talk(uuid, uuid, uuid), modreq.q_get(bigint), modreq.q_hit(modreq.questions, text[]), modreq.q_text(modreq.questions),
  modreq.norm(text), modreq.q_days(date), modreq.q_line(modreq.questions), modreq.q_day(modreq.questions), modreq.q_when(modreq.questions), modreq.q_who(uuid), modreq.q_asked(), modreq.q_answered(), modreq.q_after(modreq.questions, text, text, text),
  modreq.q_child(uuid), modreq.q_invalidate(modreq.questions, text), modreq.q_log(uuid, text, uuid, bigint, text, jsonb, timestamptz), modreq.q_hash(modreq.questions), modreq.q_seen(modreq.questions), modreq.q_state(modreq.questions),
  modreq.must_decide(), modreq.is_decider(), modreq.decider_id(), modreq.set_decider(uuid);
drop table modreq.messages, modreq.question_events, modreq.decider;
drop function modreq.q_keep();
-- rows that only the new file could write stay, unchecked
alter table modreq.question_answers drop constraint question_answers_kind_check, drop column via;
alter table modreq.question_answers add constraint question_answers_kind_check check (kind in ('answer', 'comment', 'done')) not valid;
alter table modreq.questions drop constraint questions_body_check, drop constraint questions_decision_whole, drop constraint questions_plan_text, drop constraint questions_work_order;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) between 3 and 500) not valid;
alter table modreq.questions drop column source, drop column source_key, drop column source_note, drop column search_only, drop column last_answer_id, drop column void_answer_id, drop column thread_at, drop column reasked_at, drop column needs_approval,
  drop column plan_action, drop column plan_not, drop column plan_answer_id, drop column plan_at, drop column turn_at, drop column decision, drop column decided_at, drop column decided_by, drop column decision_note, drop column decision_answer_id,
  drop column decision_hash, drop column decision_seen, drop column changed, drop column owner_seen_at, drop column started_at, drop column finished_at, drop column result;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
