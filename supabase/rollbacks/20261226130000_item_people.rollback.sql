-- Rollback of 20261226130000_item_people: nobody is added to an item any more, and requests have no conversation on screen. The five functions return to 20261226120000.
-- Comments stay in modreq.messages; who was added is LOST: with people or request rows in the log take a copy, then set swnw.item_people_drop = 'yes'.
begin;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.item_people') is null then raise exception 'الملف مش مطبق'; end if;
  if (exists (select 1 from modreq.item_people) or exists (select 1 from modreq.messages where request_id is not null)) and coalesce(current_setting('swnw.item_people_drop', true), '') <> 'yes' then raise exception 'فيه ناس مضافة أو تعليقات على الطلبات: الرجوع بيشيل الإضافة. خد نسخة الأول'; end if;
end $$;
drop policy claude_shared_file_select on storage.objects;
drop trigger message_signal on modreq.messages;
create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path, 'pictures', to_jsonb(q.pictures),
    -- every comment, and for an answer sent by the old call only its latest text (a correction is not shown twice)
    'comments', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'choice', a.choice, 'text', a.body, 'photo_path', a.photo_path) order by a.id) from modreq.question_answers a
      where a.question_id = q.id and (a.kind = 'comment' or a.id = (select max(x.id) from modreq.question_answers x where x.question_id = q.id and x.kind = 'answer'))), '[]'::jsonb),
    -- the conversation under it (never an answer), and what became of the answer: one word, no plan and no reason
    'talk', modreq.talk(q.id, null, q.admin_id),
    'outcome', (select case when x.last_answer_id is null then null else case modreq.q_state(x) when 'ok' then 'wait' when 'run' then 'approved' when 'done' then 'done' when 'no' then 'no' else 'got' end end from modreq.questions x where x.id = q.id),
    'about', (select jsonb_build_object('number', b.number, 'body', left(b.body, 160), 'answer', left(concat_ws(' — ', b.answer_choice, nullif(b.answer_text, '')), 160)) from modreq.questions b where b.id = q.about_id)) $$;
create or replace function public.claude_decision_get(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype;
begin
  perform modreq.must_decide();
  select * into q from modreq.questions where id = p_id; if not found then raise exception 'السؤال ده مش موجود'; end if;
  return modreq.q_line(q) || jsonb_build_object('body', q.body, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'pictures', to_jsonb(q.pictures), 'answer_id', q.last_answer_id, 'hash', modreq.q_hash(q),
    'action', q.plan_action, 'not', q.plan_not, 'needs', q.needs_approval, 'old', q.changed, 'decision', q.decision, 'note', q.decision_note, 'finished_at', q.finished_at, 'result', q.result, 'source_note', q.source_note,
    'docs', coalesce((select jsonb_agg(jsonb_build_object('path', d.path, 'name', d.name, 'size', d.size) order by d.position) from modreq.question_docs d where d.question_id = q.id), '[]'::jsonb),
    -- old: corrected or taken back · late: came after the work began (it is on the linked question)
    'answers', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'text', concat_ws(', ', a.choice, nullif(a.body, '')), 'via', a.via, 'photo_path', a.photo_path,
        'old', a.id <= coalesce(q.void_answer_id, 0) or a.kind = 'answer' and a.id < (select max(x.id) from modreq.question_answers x where x.question_id = q.id and x.kind = 'answer'), 'late', q.started_at is not null and a.id > q.last_answer_id,
        'files', (select coalesce(jsonb_agg(jsonb_build_object('path', f.path, 'name', f.name, 'size', f.size) order by f.id), '[]'::jsonb) from modreq.files f where f.question_id = q.id and (f.answer_id = a.id or f.answer_id is null and a.id = q.last_answer_id))) order by a.id)
      from modreq.question_answers a where a.question_id = q.id and a.kind in ('answer', 'comment')), '[]'::jsonb),
    'talk', modreq.talk(q.id, null, q.admin_id),
    'about', (select jsonb_build_object('id', b.id, 'number', b.number, 'body', left(b.body, 300)) from modreq.questions b where b.id = q.about_id),
    'next', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'number', b.number) order by b.number) from modreq.questions b where b.about_id = q.id), '[]'::jsonb),
    'log', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'at', e.at, 'via', e.detail ->> 'via', 'why', e.detail ->> 'why', 'number', e.detail ->> 'number') order by e.id) from (select * from modreq.question_events x where x.question_id = q.id and x.kind not in ('messaged', 'replied') order by x.id desc limit 100) e), '[]'::jsonb));
end $$;
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.is_decider(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new' and not q.search_only), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null and x.status <> 'new' and not x.search_only order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;
create or replace function public.claude_question_message(p_id uuid, p_key uuid, p_kind text, p_text text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype; m bigint;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_key is null or p_kind is null or p_kind not in ('ask', 'comment') then raise exception 'الرسالة مش مفهومة، جرّب تاني'; end if;
  select * into q from modreq.questions x where x.id = p_id and not x.search_only and (x.admin_id = me or modreq.is_decider()) for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  select x.id into m from modreq.messages x where x.client_key = p_key and x.question_id = q.id and x.admin_id = me; if found then return m; end if;   -- sent again
  if btrim(coalesce(p_text, '')) = '' then raise exception 'اكتب كلامك الأول'; end if;
  if p_kind = 'ask' and (q.admin_id <> me or q.status <> 'new') then raise exception 'السؤال ده خلص. ابعتها تعليق.'; end if;
  return modreq.say(q.id, null, me, p_kind, p_text, p_key);
end $$;
create or replace function modreq.ask_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); extra jsonb; n int; own boolean; day date := (now() at time zone 'Africa/Cairo')::date; nine timestamptz; w int := 0;
begin
  if me is null or base is null or jsonb_typeof(base->'notices') is distinct from 'array' then return base; end if;
  own := modreq.is_decider() is true; nine := (day + time '09:00') at time zone 'Africa/Cairo';
  if own and now() >= nine then select count(*) into w from modreq.questions q where q.turn_at <= nine and q.finished_at is null and modreq.q_state(q) in ('me', 'ok'); end if;
  select jsonb_agg(x.j order by x.at desc), count(*) filter (where not (x.j->>'read')::boolean) into extra, n from (
    select y.at, jsonb_build_object('key', y.k, 'type', y.t, 'id', y.id, 'at', y.at, 'native_read', false, 'message', y.m, 'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = y.k)) j from (
      (select q.remind_at at, 'claude_ask:' || q.id || case when q.reasked_at is not null then ':' || extract(epoch from q.reasked_at)::bigint else '' end k, 'claude_ask' t, q.id::text id, 'تذكير: كلود مستني ردك على سؤال' m
        from modreq.questions q where not own and q.admin_id = me and q.status = 'new' and (q.answered_at is null or q.answered_at < q.reasked_at) and q.remind_at <= now() order by q.remind_at desc limit 10)
      union all
      (select m.at, 'claude_msg:' || m.id, case when own then 'claude_decisions' else 'claude_ask' end, q.id::text,
          case when m.kind = 'again' then 'فيه سؤال تاني تحت ردك في «كلود بيسألك»' when m.kind = 'reply' then 'كلود رد عليك تحت السؤال رقم ' || q.number else 'تعليق جديد على السؤال رقم ' || q.number end
        from modreq.questions q join lateral (select z.* from modreq.messages z where z.question_id = q.id and z.admin_id is distinct from me
            and (q.admin_id = me or z.kind = 'comment' or z.kind = 'reply' and exists (select 1 from modreq.messages y where y.question_id = q.id and y.admin_id = me and y.id < z.id)) order by z.id desc limit 1) m on true
        where (own or q.admin_id = me) and q.thread_at > now() - interval '14 days' and m.at > now() - interval '14 days'
          and not exists (select 1 from modreq.messages y where y.question_id = q.id and y.admin_id = me and y.id > m.id) and not (q.admin_id = me and exists (select 1 from modreq.question_answers a where a.question_id = q.id and a.kind in ('answer', 'comment') and a.at > m.at))
        order by m.at desc limit 10)
      union all select nine, 'claude_decisions:' || day, 'claude_decisions', '', case when w = 1 then 'فيه سؤال مستنيك' when w = 2 then 'فيه سؤالين مستنيينك' else 'فيه ' || w || case when w <= 10 then ' أسئلة مستنياك' else ' سؤال مستنيك' end end || ' في «الأسئلة والقرارات»' where w > 0) y) x;
  if extra is null then return base; end if;
  return base || jsonb_build_object('notices', (select jsonb_agg(v order by (v->>'at')::timestamptz desc) from jsonb_array_elements(base->'notices' || extra) v), 'unread', coalesce((base->>'unread')::int, 0) + n);
exception when others then return base;
end $$;
drop function public.claude_people_options(), public.claude_person_set(text, uuid, uuid, boolean), public.claude_shared_file_allowed(text, text), public.modification_request_comment(uuid, uuid, text), public.modification_request_talks(boolean),
  modreq.request_reply(bigint, text), modreq.reads_all_requests(), modreq.shared_items(uuid), modreq.message_signal(), modreq.signal(uuid[]), modreq.people(uuid, uuid), modreq.on_item(uuid, uuid);
drop table modreq.item_people;
-- the log keeps the lines of a request too, unchecked
alter table modreq.question_events drop constraint question_events_one, drop constraint question_events_kind_check, drop column request_id;
alter table modreq.question_events add constraint question_events_kind_check check (kind in ('asked', 'answered', 'messaged', 'replied', 'planned', 'approved', 'invalidated', 'rejected', 'asked_again', 'undone', 'begun', 'finished', 'reopened_as')) not valid;
do $$ begin if not exists (select 1 from modreq.question_events where question_id is null) then alter table modreq.question_events alter column question_id set not null; end if; end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
