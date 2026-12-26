-- LIVE dry-run of 20261226120000_questions_decisions — ONE transaction ending in ROLLBACK: nobody is asked, nothing is approved, no file is uploaded (only rows of storage.objects that are undone).
-- As postgres, after 20261226100000 is applied and BEFORE this migration. THROWAWAY staff only (@invalid.test), invented questions; no real question is read or printed. Expect 44 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '60s';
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
-- our side: the call as the database owner; an error comes back as text
create function pg_temp.us(p_sql text) returns text language plpgsql as $f$ declare v text; begin execute p_sql into v; return v; exception when others then return 'E: ' || sqlerrm; end $f$;
create function pg_temp.id_of(p_n bigint) returns uuid language sql as $f$ select id from modreq.questions where number = p_n $f$;
create function pg_temp.answer(p_who text, p_id uuid, t text, p_done boolean default true) returns jsonb language plpgsql as $f$ declare v jsonb; begin
  v := pg_temp.rpc(p_who, 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, $1->>''t'')', jsonb_build_object('id', p_id, 't', t));
  if p_done and not v ? 'error' then v := pg_temp.rpc(p_who, 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', p_id)); end if; return v; end $f$;
do $pre$ declare k text; u uuid; i uuid; n bigint; begin
  foreach k in array array['ana:reception', 'mgr:super_admin', 'own:super_admin', 'sup:system_supervisor'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ca-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'ca-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || k, split_part(k, ':', 2), true) returning id into i;
    insert into ca_ctx values (split_part(k, ':', 1), i);
  end loop;
  -- rows from before the change: answered, closed without an answer, open, open with one comment
  foreach k in array array['old1', 'old2', 'old3', 'old4'] loop n := modreq.ask(pg_temp.g('ana')::uuid, 'سؤال تجربة قديم ' || k || '؟'); insert into ca_ctx values (k, n); end loop;
  perform pg_temp.answer('ana', pg_temp.id_of(pg_temp.g('old1')::bigint), 'رد تجربة قديم'); perform modreq.ask_close(pg_temp.g('old2')::bigint); perform pg_temp.answer('ana', pg_temp.id_of(pg_temp.g('old4')::bigint), 'نص رد', false);
end $pre$;
create temp table ca_old on commit drop as select id, md5(concat_ws('|', admin_id, body, why, choices, status, created_at, answered_at, answer_choice, answer_text, photo_path, closed_at, about_id, pictures)) m from modreq.questions;
create temp table ca_olda on commit drop as select id, md5(concat_ws('|', question_id, choice, body, photo_path, at, kind)) m from modreq.question_answers;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('public.claude_question_done(uuid)') is null or to_regclass('modreq.question_docs') is null then raise exception 'طبّق 20261226070000 و20261226080000 الأول'; end if;
  if exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_answer_text_check') then raise exception 'طبّق 20261226100000 الأول'; end if;
  if to_regclass('modreq.decider') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- tables ----------
create table modreq.decider(
  one boolean primary key default true check (one),
  admin_id uuid not null references public.admins(id) on delete cascade,
  at timestamptz not null default now());

alter table modreq.questions
  add column source text not null default 'ask' check (source in ('ask', 'change', 'import')),
  add column source_key text unique,
  add column source_note text not null default '',
  add column search_only boolean not null default false,
  add column last_answer_id bigint,                 -- the latest ANSWER (kind 'answer' / 'comment')
  add column void_answer_id bigint,                 -- the owner took back his own answers up to this one
  add column thread_at timestamptz,                 -- the latest message
  add column reasked_at timestamptz,
  add column needs_approval boolean,                -- null = our side has not looked at the answer yet
  add column plan_action text not null default '',
  add column plan_not text not null default '',
  add column plan_answer_id bigint,                 -- the answer the plan was written for
  add column plan_at timestamptz,
  add column turn_at timestamptz not null default now(),   -- since when it waits for the owner
  add column decision text check (decision in ('approved', 'rejected')),
  add column decided_at timestamptz,
  add column decided_by uuid,
  add column decision_note text not null default '',
  add column decision_answer_id bigint,
  add column decision_hash text,
  add column decision_seen jsonb,                   -- the full copy of what he saw
  add column changed jsonb,                         -- what he had seen before it changed (or before «اسأل تاني»)
  add column owner_seen_at timestamptz,
  add column started_at timestamptz,
  add column finished_at timestamptz,
  add column result text not null default '',
  add constraint questions_decision_whole check ((decision is null) = (decided_at is null) and (decision is null or (decided_by is not null and decision_hash is not null and decision_seen is not null))),
  add constraint questions_plan_text check (needs_approval is not true or plan_action <> ''),
  add constraint questions_work_order check (finished_at is null or started_at is not null);
-- modreq.ask keeps its limit of 500 letters; an old decision may be longer
alter table modreq.questions drop constraint questions_body_check;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) >= 3 and (length(btrim(body)) <= 500 or source <> 'ask'));

alter table modreq.question_answers drop constraint question_answers_kind_check;
alter table modreq.question_answers add constraint question_answers_kind_check check (kind in ('answer', 'comment', 'done', 'message'));
alter table modreq.question_answers add column via text not null default 'dashboard' check (via in ('dashboard', 'chat', 'import'));

-- one conversation per question (or, later, per «طلب تعديل»). kind: ask = «اسأل كلود» · comment · reply = Claude · again = the owner's «اسأل تاني»
create table modreq.messages(
  id bigint generated always as identity primary key,
  question_id uuid references modreq.questions(id),
  request_id uuid references modreq.requests(id),
  kind text not null check (kind in ('ask', 'comment', 'reply', 'again')),
  admin_id uuid references public.admins(id),       -- null = Claude
  body text not null check (btrim(body) <> ''),
  at timestamptz not null default now(),
  client_key uuid unique,
  check (num_nonnulls(question_id, request_id) = 1),
  check ((kind = 'reply') = (admin_id is null)));
create index messages_question on modreq.messages(question_id, id) where question_id is not null;
create index messages_request on modreq.messages(request_id, id) where request_id is not null;

create table modreq.question_events(
  id bigint generated always as identity primary key,
  question_id uuid not null references modreq.questions(id),
  kind text not null check (kind in ('asked', 'answered', 'messaged', 'replied', 'planned', 'approved', 'invalidated', 'rejected', 'asked_again', 'undone', 'begun', 'finished', 'reopened_as')),
  at timestamptz not null default now(),
  by_admin uuid,                                    -- null = our side
  answer_id bigint,
  hash text,
  detail jsonb not null default '{}');
create index question_events_question on modreq.question_events(question_id, id);
alter table modreq.decider enable row level security;
alter table modreq.messages enable row level security;
alter table modreq.question_events enable row level security;
revoke all on modreq.decider, modreq.messages, modreq.question_events from public, anon, authenticated, service_role;

-- ---------- who decides, and in what state a question is ----------
create function modreq.decider_id() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$ select d.admin_id from modreq.decider d $$;
create function modreq.is_decider() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(public.my_admin_id() = modreq.decider_id(), false) and public.has_role('super_admin') and not public.ro_is_sup_user() $$;
create function modreq.must_decide() returns void language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin if modreq.is_decider() is not true then raise exception 'الأسئلة والقرارات من حساب المالك بس' using errcode = '42501'; end if; end $$;
create function modreq.set_decider(p_admin uuid) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and a.user_id is not null
       and (a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role = 'super_admin'))) then raise exception 'لازم حساب سوبر أدمن شغال'; end if;
  insert into modreq.decider(admin_id) values (p_admin) on conflict (one) do update set admin_id = excluded.admin_id, at = now();
  return 'ok';
end $$;

-- me = the owner's own answer · ok = his approval · team = the person asked · review = answered, our side has not looked yet (or it changed since) · run = decided, being done
-- archive: done · no = rejected · info = «للعلم» · closed = without an answer · ref = an old decision, search only
create function modreq.q_state(q modreq.questions) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when q.search_only then 'ref' when q.finished_at is not null then 'done' when q.started_at is not null or q.decision = 'approved' then 'run' when q.decision = 'rejected' then 'no'
    when q.status = 'new' and q.admin_id = modreq.decider_id() then 'me'
    when q.needs_approval is not null and q.plan_answer_id is not distinct from q.last_answer_id then
      case when q.needs_approval then 'ok' when q.plan_action <> '' and q.admin_id = modreq.decider_id() then 'run' else 'info' end   -- his own answer IS the decision
    when q.needs_approval is not null then 'review'
    when q.last_answer_id is null and q.status = 'closed' then 'closed'
    when q.status = 'new' then 'team' else 'review' end $$;

-- what counts: the answers (a correction by the old call replaces the one before it) with their files + the plan. No message of any kind.
create function modreq.q_seen(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('answers', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'at', to_char(a.at at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'choice', a.choice, 'text', a.body, 'photo_path', a.photo_path,
        'files', (select coalesce(jsonb_agg(f.name || ' · ' || f.path order by f.id), '[]'::jsonb) from modreq.files f where f.question_id = q.id and (f.answer_id = a.id or f.answer_id is null and a.id = q.last_answer_id))) order by a.id)
      from modreq.question_answers a where a.question_id = q.id and a.id > coalesce(q.void_answer_id, 0) and (a.kind = 'comment' or a.kind = 'answer' and a.id = (select max(x.id) from modreq.question_answers x where x.question_id = q.id and x.kind = 'answer'))), '[]'::jsonb),
    'action', q.plan_action, 'not', q.plan_not, 'needs', q.needs_approval) $$;
create function modreq.q_hash(q modreq.questions) returns text language sql stable security definer set search_path = pg_catalog, public as $$ select encode(sha256(convert_to(modreq.q_seen(q)::text, 'UTF8')), 'hex') $$;
create function modreq.q_log(p_q uuid, p_kind text, p_by uuid default null, p_answer bigint default null, p_hash text default null, p_detail jsonb default '{}', p_at timestamptz default now()) returns void
language sql security definer set search_path = pg_catalog, public as $$ insert into modreq.question_events(question_id, kind, by_admin, answer_id, hash, detail, at) values (p_q, p_kind, p_by, p_answer, p_hash, coalesce(p_detail, '{}'), p_at) $$;

-- the approval (or the refusal) no longer matches what is there now
create function modreq.q_invalidate(q modreq.questions, p_why text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform modreq.q_log(q.id, 'invalidated', null, q.decision_answer_id, q.decision_hash, jsonb_build_object('why', p_why, 'was', q.decision));
  update modreq.questions set changed = q.decision_seen || jsonb_build_object('why', p_why, 'was', q.decision, 'decided_at', q.decided_at), decision = null, decided_at = null, decided_by = null, decision_note = '',
    decision_answer_id = null, decision_hash = null, decision_seen = null where id = q.id;
end $$;

-- the open question that already carries a change after the work began, if there is one
create function modreq.q_child(p_q uuid) returns modreq.questions language sql security definer set search_path = pg_catalog, public as $$
  select x from modreq.questions x where x.about_id = p_q and x.source = 'change' and x.started_at is null and x.decision is distinct from 'rejected' order by x.number desc limit 1 for update $$;
-- a change after the work began: a new linked question that carries the new answer (or the open one takes it)
create function modreq.q_after(q modreq.questions, p_choice text, p_body text, p_photo text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare c modreq.questions%rowtype := modreq.q_child(q.id);
begin
  if c.id is null then
    insert into modreq.questions(admin_id, body, why, choices, status, remind_at, answered_at, answer_choice, answer_text, photo_path, about_id, source)
      values (q.admin_id, q.body, 'الرد اتغيّر بعد ما التنفيذ بدأ', q.choices, 'answered', now(), now(), p_choice, p_body, p_photo, q.id, 'change') returning * into c;
    perform modreq.q_log(q.id, 'reopened_as', null, null, null, jsonb_build_object('number', c.number));
  else
    update modreq.questions set answered_at = now(), answer_choice = p_choice, answer_text = p_body, photo_path = p_photo where id = c.id;
  end if;
  insert into modreq.question_answers(question_id, choice, body, photo_path, kind) values (c.id, p_choice, p_body, p_photo, 'comment');
  return c.number;
end $$;

-- ---------- triggers ----------
create function modreq.q_asked() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform modreq.q_log(new.id, 'asked', null, null, null, jsonb_strip_nulls(jsonb_build_object('source', new.source, 'note', nullif(new.source_note, ''))), new.created_at); return null; end $$;
create trigger q_asked after insert on modreq.questions for each row execute function modreq.q_asked();

create function modreq.q_answered() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype;
begin
  if new.kind not in ('answer', 'comment') then return null; end if;
  select * into q from modreq.questions where id = new.question_id for update;
  perform modreq.q_log(q.id, 'answered', q.admin_id, new.id, null, jsonb_build_object('via', new.via), new.at);
  if q.started_at is not null then perform modreq.q_after(q, new.choice, new.body, new.photo_path); return null; end if;
  if q.decision is not null then perform modreq.q_invalidate(q, 'answer'); end if;
  update modreq.questions set last_answer_id = new.id where id = q.id;
  return null;
end $$;
create trigger q_answered after insert on modreq.question_answers for each row execute function modreq.q_answered();

create function modreq.q_keep() returns trigger language plpgsql set search_path = pg_catalog as $$ begin raise exception 'السجل ده ما بيتمسحش ولا بيتعدّل'; end $$;
create trigger q_keep before delete on modreq.questions for each row execute function modreq.q_keep();
create trigger q_keep before update or delete on modreq.question_answers for each row execute function modreq.q_keep();
create trigger q_keep before update or delete on modreq.messages for each row execute function modreq.q_keep();
create trigger q_keep before update or delete on modreq.question_events for each row execute function modreq.q_keep();
create trigger q_keep_all before truncate on modreq.question_answers for each statement execute function modreq.q_keep();
create trigger q_keep_all before truncate on modreq.messages for each statement execute function modreq.q_keep();
create trigger q_keep_all before truncate on modreq.question_events for each statement execute function modreq.q_keep();

-- ---------- what is there already: the log from the rows, and every old answer «للعلم» (no flood of approvals) ----------
insert into modreq.question_events(question_id, kind, at, answer_id, by_admin, detail)
  select x.id, x.kind, x.at, x.answer_id, x.by_admin, '{"old":true}' from (
    select q.id, 'asked' kind, q.created_at at, null::bigint answer_id, null::uuid by_admin from modreq.questions q
    union all select a.question_id, 'answered', a.at, a.id, q.admin_id from modreq.question_answers a join modreq.questions q on q.id = a.question_id where a.kind <> 'done') x order by x.at, x.answer_id nulls first;
update modreq.questions set turn_at = created_at;
update modreq.questions q set last_answer_id = l.id from (select question_id, max(id) id from modreq.question_answers where kind <> 'done' group by 1) l where l.question_id = q.id;
update modreq.questions set needs_approval = false, plan_answer_id = last_answer_id, plan_at = now(), owner_seen_at = now() where status <> 'new' and last_answer_id is not null;

-- ---------- the conversation ----------
-- written by our side (p_admin null) or by the public calls below; a person's message also adds the empty row the server's watcher follows
create function modreq.say(p_question uuid, p_request uuid, p_admin uuid, p_kind text, p_text text, p_key uuid default null) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare m bigint;
begin
  insert into modreq.messages(question_id, request_id, admin_id, kind, body, client_key) values (p_question, p_request, p_admin, p_kind, btrim(p_text), p_key) returning id into m;
  if p_question is not null then
    if p_admin is not null then insert into modreq.question_answers(question_id, kind) values (p_question, 'message'); end if;
    update modreq.questions set thread_at = now() where id = p_question;
    if p_kind <> 'again' then perform modreq.q_log(p_question, case when p_admin is null then 'replied' else 'messaged' end, p_admin, null, null, jsonb_build_object('message', m, 'kind', p_kind)); end if;
  end if;
  return m;
end $$;
-- by: claude | me (p_person) | owner | other. A name only for «other».
create function modreq.talk(p_question uuid, p_request uuid, p_person uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', m.id, 'kind', m.kind, 'at', m.at, 'text', m.body, 'by', case when m.admin_id is null then 'claude' when m.admin_id = p_person then 'me' when m.admin_id = modreq.decider_id() then 'owner' else 'other' end,
      'name', case when m.admin_id is distinct from p_person and m.admin_id is distinct from modreq.decider_id() then (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = m.admin_id) end)) order by m.id), '[]'::jsonb)
  from modreq.messages m where m.question_id = p_question or m.request_id = p_request $$;

-- p_kind: ask («اسأل كلود», the person asked, while the question is open) | comment (the person asked and the owner, any time). No limit on the text.
create function public.claude_question_message(p_id uuid, p_key uuid, p_kind text, p_text text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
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

-- ---------- our side: the database owner only ----------
create function modreq.q_get(p_number bigint) returns modreq.questions language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype;
begin
  select * into q from modreq.questions x where x.number = p_number for update;
  if not found or q.search_only then raise exception 'السؤال رقم % مش موجود', p_number; end if;
  return q;
end $$;

-- p_answer: the answer the plan was written for (max id of kind 'answer' / 'comment'); a newer one → refused, so no answer is classified unread.
-- p_needs true = changes money, prices, permissions or the system. Returns the number the plan sits on (another one when the work had already begun).
create function modreq.plan(p_number bigint, p_answer bigint, p_needs boolean, p_action text default '', p_not text default '') returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype := modreq.q_get(p_number); a text := btrim(coalesce(p_action, '')); n text := btrim(coalesce(p_not, '')); c modreq.questions%rowtype; l record; k bigint;
begin
  if p_needs is null then raise exception 'حدّد: محتاج اعتماد ولا للعلم'; end if;
  if p_needs and a = '' then raise exception 'اكتب كلود هيعمل إيه'; end if;
  if q.last_answer_id is null then raise exception 'السؤال رقم % لسه من غير رد', p_number; end if;
  if p_answer is distinct from q.last_answer_id then raise exception 'فيه رد أجدد على السؤال رقم % (رد %)، اقراه الأول', p_number, q.last_answer_id; end if;
  if q.started_at is not null then
    if (a, n, p_needs) is not distinct from (q.plan_action, q.plan_not, q.needs_approval) then return q.number; end if;
    c := modreq.q_child(q.id); if c.id is not null then raise exception 'التنفيذ بدأ، وفيه سؤال تابع مفتوح رقم %: اكتب عليه', c.number; end if;
    select x.choice, x.body, x.photo_path into l from modreq.question_answers x where x.id = q.last_answer_id;
    k := modreq.q_after(q, l.choice, l.body, l.photo_path);
    return modreq.plan(k, (select x.last_answer_id from modreq.questions x where x.number = k), p_needs, a, n);
  end if;
  if q.status = 'new' and q.admin_id = modreq.decider_id() then raise exception 'المالك لسه بيرد على السؤال رقم %', p_number; end if;
  if (p_needs, a, n, p_answer) is not distinct from (q.needs_approval, q.plan_action, q.plan_not, q.plan_answer_id) then return q.number; end if;   -- sent twice
  if q.decision is not null then perform modreq.q_invalidate(q, 'action'); end if;
  update modreq.questions set needs_approval = p_needs, plan_action = a, plan_not = n, plan_answer_id = p_answer, plan_at = now(), turn_at = now(), owner_seen_at = null where id = q.id;
  perform modreq.q_log(q.id, 'planned', null, p_answer, null, jsonb_build_object('needs', p_needs, 'action', a, 'not', n));
  return q.number;
end $$;
create function modreq.plan_info(p_number bigint, p_answer bigint) returns bigint language sql security definer set search_path = pg_catalog, public as $$ select modreq.plan(p_number, p_answer, false) $$;

-- the only door to the work: refuses unless the decision is there now, by the deciding account, for exactly this answer and this plan
create function modreq.begin_work(p_number bigint) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype := modreq.q_get(p_number); h text := modreq.q_hash(q); own boolean;
begin
  if q.started_at is not null then raise exception 'السؤال رقم % بدأ تنفيذه قبل كده', p_number; end if;
  own := coalesce(q.admin_id = modreq.decider_id() and q.status <> 'new' and q.needs_approval is false and q.plan_action <> '', false);   -- his own answer is the decision
  if (q.last_answer_id is not null and q.plan_answer_id = q.last_answer_id and (own or q.decision = 'approved' and q.decided_by = modreq.decider_id() and q.decision_answer_id = q.last_answer_id and q.decision_hash = h)) is not true then
    raise exception 'مفيش اعتماد ساري على السؤال رقم % بالرد والتنفيذ الحاليين', p_number; end if;
  update modreq.questions set started_at = now() where id = q.id;
  perform modreq.q_log(q.id, 'begun', null, q.last_answer_id, h);
  return modreq.q_seen(q) || jsonb_build_object('number', q.number, 'question', q.body, 'decided_at', q.decided_at);
end $$;
create function modreq.finish_work(p_number bigint, p_result text) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype := modreq.q_get(p_number); r text := btrim(coalesce(p_result, ''));
begin
  if q.started_at is null then raise exception 'السؤال رقم % لسه ما بدأش تنفيذه', p_number; end if;
  if r = '' then raise exception 'اكتب النتيجة'; end if;
  if q.finished_at is not null then return 'already finished'; end if;
  update modreq.questions set finished_at = now(), result = r where id = q.id;
  perform modreq.q_log(q.id, 'finished', null, q.last_answer_id, null, jsonb_build_object('result', r));
  return 'finished';
end $$;

-- the owner answered HIS OWN question in the chat: his words as they are, marked «في الشات». Never an approval of somebody else's answer. Returns the answer's id.
create function modreq.record_chat_answer(p_number bigint, p_text text, p_at timestamptz default now()) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype := modreq.q_get(p_number); r bigint;
begin
  if (q.admin_id = modreq.decider_id()) is not true then raise exception 'ده لأسئلة المالك بس'; end if;
  if btrim(coalesce(p_text, '')) = '' then raise exception 'اكتب كلامه بنصه'; end if;
  if p_at is null or p_at > now() + interval '1 minute' then raise exception 'الوقت مش مظبوط'; end if;
  if q.status = 'closed' then raise exception 'السؤال رقم % مقفول', p_number; end if;
  select a.id into r from modreq.question_answers a where a.question_id = q.id and a.via = 'chat' and a.body = p_text and a.id = q.last_answer_id and q.status = 'answered';
  if found then return r; end if;   -- recorded twice
  update modreq.questions set status = 'answered', answered_at = p_at, answer_choice = null, answer_text = p_text, photo_path = null where id = q.id;
  insert into modreq.question_answers(question_id, body, kind, via, at) values (q.id, p_text, 'comment', 'chat', p_at) returning id into r;
  return r;
end $$;

-- Claude under the question: not an answer, no row the watcher follows, changes no approval. Returns the message's id.
create function modreq.ask_reply(p_number bigint, p_text text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype := modreq.q_get(p_number); m modreq.messages%rowtype;
begin
  if btrim(coalesce(p_text, '')) = '' then raise exception 'اكتب الرد'; end if;
  select * into m from modreq.messages x where x.question_id = q.id order by x.id desc limit 1;
  if m.kind = 'reply' and m.body = btrim(p_text) then return m.id; end if;   -- sent twice
  return modreq.say(q.id, null, null, 'reply', p_text);
end $$;

-- an old question or decision with its own date and where it came from; the same key twice = the same row. p_admin null = the owner.
-- without an answer it waits like any question; p_action = what was already done for it; p_search_only = an old decision found by search only.
create function modreq.import_old(p_key text, p_admin uuid, p_body text, p_answer text, p_asked_at timestamptz, p_answered_at timestamptz default null, p_source text default '', p_action text default '', p_search_only boolean default false) returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare who uuid := coalesce(p_admin, modreq.decider_id()); q modreq.questions%rowtype; n bigint; t text := btrim(coalesce(p_answer, '')); done timestamptz := coalesce(p_answered_at, p_asked_at); act text := btrim(coalesce(p_action, ''));
begin
  if btrim(coalesce(p_key, '')) = '' then raise exception 'مفتاح المصدر ناقص'; end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.import:' || p_key, 0));
  select x.number into n from modreq.questions x where x.source_key = p_key; if found then return n; end if;
  if who is null or not exists (select 1 from public.admins a where a.id = who) then raise exception 'الشخص مش معروف'; end if;
  if p_asked_at is null or done < p_asked_at or done > now() then raise exception 'التواريخ مش مظبوطة'; end if;
  if t = '' and (act <> '' or p_search_only) then raise exception 'الرد ناقص'; end if;
  insert into modreq.questions(admin_id, body, status, created_at, remind_at, answered_at, seen_at, answer_text, source, source_key, source_note, search_only)
    values (who, btrim(p_body), case when t = '' then 'new' else 'answered' end, p_asked_at, modreq.ask_remind_at(now()), case when t <> '' then done end, case when t <> '' then done end, t, 'import', p_key, btrim(coalesce(p_source, '')), coalesce(p_search_only, false)) returning * into q;
  if t <> '' then
    insert into modreq.question_answers(question_id, body, kind, via, at) values (q.id, t, 'comment', 'import', done);
    update modreq.questions set needs_approval = false, plan_action = act, plan_answer_id = last_answer_id, plan_at = done, owner_seen_at = now(), started_at = case when act <> '' then done end, finished_at = case when act <> '' then done end where id = q.id;
  end if;
  return q.number;
end $$;

-- ---------- the owner's tab: reading ----------
create function public.claude_decisions_allowed() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$ select modreq.is_decider() is true $$;
create function modreq.q_who(p_admin uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', a.id, 'name', coalesce(nullif(btrim(a.name), ''), a.email), 'me', a.id is not distinct from modreq.decider_id()) from public.admins a where a.id = p_admin $$;
create function modreq.q_when(q modreq.questions) returns timestamptz language sql immutable set search_path = pg_catalog as $$ select coalesce(q.finished_at, q.decided_at, q.answered_at, q.closed_at, q.created_at) $$;
create function modreq.q_day(q modreq.questions) returns date language sql stable set search_path = pg_catalog as $$ select (coalesce(q.finished_at, q.decided_at, q.answered_at, q.closed_at, q.created_at) at time zone 'Africa/Cairo')::date $$;

-- one line of a list: long texts are cut here only; the window reads the whole question
create function modreq.q_line(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'who', modreq.q_who(q.admin_id), 'state', modreq.q_state(q), 'body', left(q.body, 600), 'why', q.why, 'created_at', q.created_at, 'turn_at', q.turn_at, 'when', modreq.q_when(q),
    'decided_at', q.decided_at, 'started_at', q.started_at, 'why_changed', q.changed ->> 'why', 'source', q.source, 'fresh', q.owner_seen_at is null and modreq.q_state(q) = 'info' and q.admin_id is distinct from modreq.decider_id(), 'open', q.status = 'new',
    'answer', (select left(concat_ws(', ', a.choice, nullif(a.body, '')), 240) from modreq.question_answers a where a.id = q.last_answer_id and a.id > coalesce(q.void_answer_id, 0)),
    'messages', (select count(*) from modreq.messages m where m.question_id = q.id),
    'last', (select jsonb_build_object('kind', m.kind, 'by', case when m.admin_id is null then 'claude' when m.admin_id = q.admin_id then 'me' else 'owner' end, 'text', left(m.body, 240), 'after', m.at > coalesce((select a.at from modreq.question_answers a where a.id = q.last_answer_id), '-infinity'))
      from modreq.messages m where m.question_id = q.id order by m.id desc limit 1)) $$;

create function modreq.q_days(p_before date) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  with d as (select modreq.q_day(q) d, count(*) n from modreq.questions q where modreq.q_state(q) in ('done', 'no', 'info', 'closed') and (p_before is null or modreq.q_day(q) < p_before) group by 1 order by 1 desc limit 11)
  select jsonb_build_object('days', coalesce((select jsonb_agg(jsonb_build_object('day', x.d, 'n', x.n) order by x.d desc) from (select * from d order by d.d desc limit 10) x), '[]'::jsonb), 'more', (select count(*) > 10 from d)) $$;

create function public.claude_decisions_board() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; n jsonb;
begin
  perform modreq.must_decide();
  with s as materialized (select x.id, x.number, modreq.q_state(x) st, x.turn_at since from modreq.questions x where x.finished_at is null and not x.search_only),
    k as (select s.*, row_number() over (partition by s.st order by s.since, s.number) i from s where s.st in ('me', 'ok', 'team', 'review', 'run'))
  select jsonb_object_agg(g.st, g.l), jsonb_object_agg(g.st, g.c) into r, n from (
    select k.st, jsonb_agg(modreq.q_line(q) order by k.i) filter (where k.i <= 50) l, count(*) c from k join modreq.questions q on q.id = k.id group by k.st) g;
  return jsonb_build_object('lists', coalesce(r, '{}'), 'counts', coalesce(n, '{}'), 'archive', modreq.q_days(null),
    'fresh', (select count(*) from modreq.questions q where q.owner_seen_at is null and q.needs_approval is false and q.admin_id is distinct from modreq.decider_id() and modreq.q_state(q) = 'info'),
    'people', coalesce((select jsonb_agg(modreq.q_who(p.admin_id) order by p.admin_id is distinct from modreq.decider_id(), p.n desc) from (select admin_id, count(*) n from modreq.questions group by 1 order by 2 desc limit 200) p), '[]'::jsonb));
end $$;
create function public.claude_decisions_days(p_before date) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$ begin perform modreq.must_decide(); return modreq.q_days(p_before); end $$;
create function public.claude_decisions_day(p_day date, p_skip int default 0) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb; n int; sk int := greatest(0, least(coalesce(p_skip, 0), 100000));
begin
  perform modreq.must_decide();
  select jsonb_agg(modreq.q_line(q) order by x.i) filter (where x.i <= sk + 30), count(*) into r, n from (
    select z.id, row_number() over (order by modreq.q_when(z) desc, z.number desc) i from modreq.questions z where modreq.q_day(z) = p_day and modreq.q_state(z) in ('done', 'no', 'info', 'closed') order by 2 limit 31 offset sk) x join modreq.questions q on q.id = x.id;
  return jsonb_build_object('items', coalesce(r, '[]'::jsonb), 'more', n > 30);
end $$;

-- أإآ→ا, ة→ه, ى→ي, no diacritics, no tatweel, digits 0-9, one space
create function modreq.norm(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select btrim(regexp_replace(lower(translate(regexp_replace(coalesce(p, ''), '[\u0610-\u061A\u0640\u064B-\u065F\u0670\u200B-\u200F\u202A-\u202E\u2066-\u2069]', '', 'g'), 'أإآٱةى٠١٢٣٤٥٦٧٨٩', 'ااااهي0123456789')), '\s+', ' ', 'g')) $$;
-- the question, every answer, the conversation, the plan, the decision's note and the result
create function modreq.q_text(q modreq.questions) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select modreq.norm(concat_ws(' | ', q.body, q.why, q.plan_action, q.plan_not, q.decision_note, q.result, q.changed ->> 'action',
    (select string_agg(concat_ws(' ', a.choice, a.body), ' | ') from modreq.question_answers a where a.question_id = q.id), (select string_agg(m.body, ' | ') from modreq.messages m where m.question_id = q.id),
    (select string_agg(e.detail ->> 'note', ' | ') from modreq.question_events e where e.question_id = q.id and e.kind = 'rejected'))) $$;
-- where the word is, when the line itself does not show it: the piece of text around it
create function modreq.q_hit(q modreq.questions, w text[]) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('in', t.k, 'text', case when p.at > 160 then '…' || substring(t.v from p.at - 60 for 240) else left(t.v, 240) end) from (
    select 1 o, 'answer' k, concat_ws(', ', a.choice, nullif(a.body, '')) v from modreq.question_answers a where a.question_id = q.id
    union all select 2, 'message', m.body from modreq.messages m where m.question_id = q.id
    union all select 3, 'action', q.plan_action union all select 4, 'note', q.decision_note union all select 5, 'result', q.result) t, lateral (select strpos(modreq.norm(t.v), w[1]) at) p
   where p.at > 0 order by t.o limit 1 $$;
-- every word must be there; compared as it is (strpos), so % and _ mean nothing special. A whole number also finds the question of that number.
create function public.claude_decisions_search(p_q text default '', p_who uuid default null, p_state text default '', p_skip int default 0) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare k text := modreq.norm(left(p_q, 200)); w text[]; st text := coalesce(p_state, ''); sk int := greatest(0, least(coalesce(p_skip, 0), 100000)); r jsonb; n int;
begin
  perform modreq.must_decide();
  if st not in ('', 'wait', 'done', 'no', 'info') then raise exception 'الفلتر مش مفهوم'; end if;
  if k = '' and p_who is null and st = '' then return '{"items":[],"more":false}'::jsonb; end if;
  w := case when k = '' then '{}' else string_to_array(k, ' ') end;
  select jsonb_agg(modreq.q_line(q) || jsonb_build_object('hit', modreq.q_hit(q, w)) order by x.i) filter (where x.i <= sk + 30), count(*) into r, n from (
    select z.id, row_number() over (order by modreq.q_when(z) desc, z.number desc) i from modreq.questions z
     where (p_who is null or z.admin_id = p_who)
       and (st = '' or modreq.q_state(z) = any(case st when 'wait' then '{me,ok,team,review,run}'::text[] when 'info' then '{info,closed}'::text[] else array[st] end))
       and (k = '' or z.number::text = k or not exists (select 1 from (select modreq.q_text(z) v offset 0) h, unnest(w) y where strpos(h.v, y) = 0))
     order by 2 limit 31 offset sk) x join modreq.questions q on q.id = x.id;
  return jsonb_build_object('items', coalesce(r, '[]'::jsonb), 'more', n > 30);
end $$;

create function public.claude_decision_get(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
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
create function public.claude_decision_seen(p_id uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform modreq.must_decide(); update modreq.questions set owner_seen_at = now() where id = p_id and owner_seen_at is null; end $$;

-- ---------- the owner's tab: deciding ----------
-- p_act: approve | reject | ask. p_answer + p_hash: what his screen showed. Everything is read again under the lock.
create function public.claude_decision_set(p_id uuid, p_act text, p_answer bigint, p_hash text, p_text text default '') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype; st text; seen jsonb; h text; t text := btrim(coalesce(p_text, ''));
begin
  perform modreq.must_decide();
  if p_act is null or p_act not in ('approve', 'reject', 'ask') then raise exception 'الطلب مش مفهوم'; end if;
  select * into q from modreq.questions where id = p_id and not search_only for update; if not found then raise exception 'السؤال ده مش موجود'; end if;
  st := modreq.q_state(q); seen := modreq.q_seen(q); h := modreq.q_hash(q);
  if q.decision = (case p_act when 'approve' then 'approved' when 'reject' then 'rejected' end) and q.decision_hash = p_hash and st in ('run', 'no') then return public.claude_decision_get(q.id); end if;   -- the same press twice
  if p_answer is distinct from q.last_answer_id or p_hash is distinct from h then raise exception 'الرد اتغيّر، أو اللي هيتعمل اتغيّر، وانت بتقرا. اقرا الجديد وقرّر تاني.' using hint = 'changed'; end if;
  if p_act = 'ask' then
    if q.admin_id = me then raise exception 'ده سؤالك إنت'; end if;
    if st not in ('ok', 'review', 'info') then raise exception 'السؤال ده حالته اتغيّرت. افتحه تاني.' using hint = 'changed'; end if;
    if length(t) < 3 then raise exception 'اكتب سؤالك الأول'; end if;
    if not exists (select 1 from public.admins a where a.id = q.admin_id and a.active) then raise exception 'حساب الشخص ده موقوف'; end if;
    perform modreq.say(q.id, null, me, 'again', t);
    -- open again for the same person; the plan was for the answer before the question
    update modreq.questions set status = 'new', closed_at = null, seen_at = null, reasked_at = now(), turn_at = now(), remind_at = modreq.ask_remind_at(now()), needs_approval = null, plan_action = '', plan_not = '', plan_answer_id = null, plan_at = null,
      changed = case when q.needs_approval then seen || '{"why":"asked_again"}' else q.changed end where id = q.id;
    perform modreq.q_log(q.id, 'asked_again', me, q.last_answer_id, h, seen || jsonb_build_object('text', t));
  else
    if st <> 'ok' then raise exception 'السؤال ده حالته اتغيّرت. افتحه تاني.' using hint = 'changed'; end if;
    update modreq.questions set decision = case p_act when 'approve' then 'approved' else 'rejected' end, decided_at = now(), decided_by = me, decision_note = case p_act when 'reject' then t else '' end, decision_answer_id = q.last_answer_id, decision_hash = h, decision_seen = seen where id = q.id;
    perform modreq.q_log(q.id, case p_act when 'approve' then 'approved' else 'rejected' end, me, q.last_answer_id, h, seen || jsonb_build_object('note', t));
  end if;
  return public.claude_decision_get(q.id);
end $$;
-- takes back an approval, a refusal, or his own answer, until the work begins
create function public.claude_decision_undo(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare q modreq.questions%rowtype; own boolean;
begin
  perform modreq.must_decide();
  select * into q from modreq.questions where id = p_id and not search_only for update; if not found then raise exception 'السؤال ده مش موجود'; end if;
  if q.started_at is not null then raise exception 'كلود بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.' using hint = 'changed'; end if;
  own := q.admin_id = public.my_admin_id() and q.decision is null;
  if own and q.status = 'new' or not own and q.decision is null then return public.claude_decision_get(q.id); end if;   -- the same press twice
  if own and modreq.q_state(q) not in ('run', 'review', 'ok') then raise exception 'السؤال ده حالته اتغيّرت. افتحه تاني.' using hint = 'changed'; end if;
  perform modreq.q_log(q.id, 'undone', public.my_admin_id(), q.last_answer_id, q.decision_hash, jsonb_build_object('was', coalesce(q.decision, 'answer')));
  if own then update modreq.questions set status = 'new', closed_at = null, void_answer_id = q.last_answer_id, turn_at = now(), needs_approval = null, plan_action = '', plan_not = '', plan_answer_id = null, plan_at = null where id = q.id;
  else update modreq.questions set decision = null, decided_at = null, decided_by = null, decision_note = '', decision_answer_id = null, decision_hash = null, decision_seen = null, turn_at = now() where id = q.id; end if;
  return public.claude_decision_get(q.id);
end $$;
-- his own question: one press = the answer + «خلصت»
create function public.claude_decision_reply(p_id uuid, p_key uuid, p_choice text default null, p_text text default '') returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform modreq.must_decide();
  if not exists (select 1 from modreq.questions q where q.id = p_id and q.admin_id = public.my_admin_id()) then raise exception 'السؤال ده مش ليك' using errcode = '42501'; end if;
  perform public.claude_question_comment(p_id, p_key, p_choice, p_text);
  perform public.claude_question_done(p_id);
  return public.claude_decision_get(p_id);
end $$;

-- ---------- what was there: the same functions, with the owner's own account instead of «any super admin» for questions ----------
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
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.is_decider(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new' and not q.search_only), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null and x.status <> 'new' and not x.search_only order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;
create or replace function public.claude_questions_all() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not modreq.is_decider() then raise exception 'القايمة دي للمالك بس' using errcode = '42501'; end if;
  return jsonb_build_object('waiting', (select count(*) from modreq.questions where status = 'new'),
    'items', coalesce((select jsonb_agg(modreq.ask_json(q) || jsonb_build_object('name', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = q.admin_id), 'seen_at', q.seen_at, 'reminders', modreq.ask_reminders(q))
        order by q.status <> 'new', coalesce(q.answered_at, q.closed_at, q.created_at) desc, q.number desc)
      from (select * from modreq.questions x where not x.search_only order by x.status <> 'new', x.created_at desc limit 200) q), '[]'::jsonb));
end $$;
create or replace function public.claude_question_file_allowed(p_name text, p_write boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^ask/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg)$'
    and case when split_part(p_name, '/', 2) = public.my_admin_id()::text then not p_write or not public.ro_is_sup_user() else not p_write and modreq.is_decider() end $$;
create or replace function public.claude_question_picture_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(p_name, '') like 'ask-q/%' and public.my_admin_id() is not null
    and exists (select 1 from modreq.questions q where p_name = any(q.pictures) and (q.admin_id = public.my_admin_id() or modreq.is_decider())) $$;
create or replace function public.claude_question_doc_allowed(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and exists (select 1 from modreq.question_docs d join modreq.questions q on q.id = d.question_id
    where d.path = p_name and (q.admin_id = public.my_admin_id() or modreq.is_decider())) $$;
create or replace function public.claude_question_docs(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); every boolean := coalesce(p_all, false);
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if every and not modreq.is_decider() then raise exception 'القايمة دي للمالك بس' using errcode = '42501'; end if;
  return jsonb_build_object('items', coalesce((select jsonb_agg(jsonb_build_object('question_id', d.question_id, 'path', d.path, 'name', d.name, 'size', d.size) order by q.number, d.position)
    from modreq.question_docs d join modreq.questions q on q.id = d.question_id where every or q.admin_id = me), '[]'::jsonb));
end $$;
-- «طلب تعديل» keeps its files for every super admin; only the files of a question are the owner's
create or replace function public.modification_request_attachment_allowed(p_name text, p_write boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|png|jpg|csv|xlsx|xls|docx|doc)$'
    and case when split_part(p_name, '/', 1) = public.my_admin_id()::text then not p_write or not public.ro_is_sup_user()
      else not p_write and exists (select 1 from modreq.files f where f.path = p_name and case when f.question_id is null then modreq.ask_owner() else modreq.is_decider() end) end $$;
create or replace function public.modification_request_files(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'can_add', not public.ro_is_sup_user(), 'items', coalesce((select jsonb_agg(jsonb_build_object('request_id', f.request_id, 'question_id', f.question_id, 'answer_id', f.answer_id,
      'round', (select u.at from modreq.followups u where u.id = f.followup_id), 'path', f.path, 'name', f.name, 'size', f.size) order by f.id)
    from (select * from modreq.files x where case when coalesce(p_all, false) then (case when x.question_id is null then (select modreq.ask_owner()) else (select modreq.is_decider()) end) else x.path like me || '/%' end order by x.id desc limit 2000) f), '[]'::jsonb));
end $$;
-- «خلصت» after «اسأل تاني» needs a new answer
create or replace function public.claude_question_done(p_id uuid) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  select * into q from modreq.questions where id = p_id and admin_id = me for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  if q.status = 'answered' then return modreq.ask_json(q); end if;   -- the same press twice
  if q.status = 'closed' then raise exception 'السؤال ده اتقفل، شكرًا'; end if;
  if q.answered_at is null or q.answered_at < q.reasked_at then raise exception 'اكتب تعليق أو اختار رد الأول'; end if;
  update modreq.questions set status = 'answered', answered_at = now() where id = q.id returning * into q;
  insert into modreq.question_answers(question_id, kind) values (q.id, 'done');
  return modreq.ask_json(q);
end $$;
create or replace function modreq.ask_signal() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into public.claude_ask_signals as s (recipient_admin_id)
    select a.id from public.admins a where a.active and a.id in (new.admin_id, modreq.decider_id()) order by a.id
    on conflict (recipient_admin_id) do update set n = s.n + 1, at = now();
  return null;
exception when others then return null;
end $$;
drop trigger ask_signal on modreq.questions;
create trigger ask_signal after insert or update of status, answered_at, thread_at, plan_at, decision, changed, started_at, finished_at on modreq.questions for each row execute function modreq.ask_signal();

-- the bell, always without the text. The person asked: the 4-hour reminder as before (again after «اسأل تاني»; no message stops it). The owner: ONE line a day, from 9:00 Cairo,
-- while something has been waiting for him since before that, instead of one line per question. Both: the latest message of somebody else on a question of theirs, until they
-- write under it (the owner: comments, and Claude's reply where he had written; not «اسأل كلود»).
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

-- ---------- rights ----------
-- grant-decision: modreq.decider_id
-- grant-decision: modreq.is_decider
-- grant-decision: modreq.must_decide
-- grant-decision: modreq.set_decider
-- grant-decision: modreq.q_state
-- grant-decision: modreq.q_seen
-- grant-decision: modreq.q_hash
-- grant-decision: modreq.q_log
-- grant-decision: modreq.q_invalidate
-- grant-decision: modreq.q_child
-- grant-decision: modreq.q_after
-- grant-decision: modreq.q_asked
-- grant-decision: modreq.q_answered
-- grant-decision: modreq.q_keep
-- grant-decision: modreq.say
-- grant-decision: modreq.talk
-- grant-decision: public.claude_question_message
-- grant-decision: modreq.q_get
-- grant-decision: modreq.plan
-- grant-decision: modreq.plan_info
-- grant-decision: modreq.begin_work
-- grant-decision: modreq.finish_work
-- grant-decision: modreq.record_chat_answer
-- grant-decision: modreq.ask_reply
-- grant-decision: modreq.import_old
-- grant-decision: public.claude_decisions_allowed
-- grant-decision: modreq.q_who
-- grant-decision: modreq.q_when
-- grant-decision: modreq.q_day
-- grant-decision: modreq.q_line
-- grant-decision: modreq.q_days
-- grant-decision: public.claude_decisions_board
-- grant-decision: public.claude_decisions_days
-- grant-decision: public.claude_decisions_day
-- grant-decision: modreq.norm
-- grant-decision: modreq.q_text
-- grant-decision: modreq.q_hit
-- grant-decision: public.claude_decisions_search
-- grant-decision: public.claude_decision_get
-- grant-decision: public.claude_decision_seen
-- grant-decision: public.claude_decision_set
-- grant-decision: public.claude_decision_undo
-- grant-decision: public.claude_decision_reply
-- grant-decision: modreq.ask_json
-- grant-decision: modreq.ask_signal
-- grant-decision: modreq.ask_inbox_merge
-- grant-decision: public.claude_questions
-- grant-decision: public.claude_questions_all
-- grant-decision: public.claude_question_done
-- grant-decision: public.claude_question_file_allowed
-- grant-decision: public.claude_question_picture_allowed
-- grant-decision: public.claude_question_doc_allowed
-- grant-decision: public.claude_question_docs
-- grant-decision: public.modification_request_attachment_allowed
-- grant-decision: public.modification_request_files
revoke all on function modreq.decider_id(), modreq.is_decider(), modreq.must_decide(), modreq.set_decider(uuid), modreq.q_state(modreq.questions), modreq.q_seen(modreq.questions), modreq.q_hash(modreq.questions),
  modreq.q_log(uuid, text, uuid, bigint, text, jsonb, timestamptz), modreq.q_invalidate(modreq.questions, text), modreq.q_child(uuid), modreq.q_after(modreq.questions, text, text, text), modreq.q_asked(), modreq.q_answered(), modreq.q_keep(), modreq.q_get(bigint),
  modreq.say(uuid, uuid, uuid, text, text, uuid), modreq.talk(uuid, uuid, uuid), modreq.plan(bigint, bigint, boolean, text, text), modreq.plan_info(bigint, bigint), modreq.begin_work(bigint), modreq.finish_work(bigint, text),
  modreq.record_chat_answer(bigint, text, timestamptz), modreq.ask_reply(bigint, text), modreq.import_old(text, uuid, text, text, timestamptz, timestamptz, text, text, boolean), modreq.q_who(uuid), modreq.q_when(modreq.questions),
  modreq.q_day(modreq.questions), modreq.q_line(modreq.questions), modreq.q_days(date), modreq.norm(text), modreq.q_text(modreq.questions), modreq.q_hit(modreq.questions, text[]) from public, anon, authenticated, service_role;
revoke all on function public.claude_question_message(uuid, uuid, text, text), public.claude_decisions_allowed(), public.claude_decisions_board(), public.claude_decisions_days(date), public.claude_decisions_day(date, int),
  public.claude_decisions_search(text, uuid, text, int), public.claude_decision_get(uuid), public.claude_decision_seen(uuid), public.claude_decision_set(uuid, text, bigint, text, text), public.claude_decision_undo(uuid),
  public.claude_decision_reply(uuid, uuid, text, text) from public, anon, service_role;
grant execute on function public.claude_question_message(uuid, uuid, text, text), public.claude_decisions_allowed(), public.claude_decisions_board(), public.claude_decisions_days(date), public.claude_decisions_day(date, int),
  public.claude_decisions_search(text, uuid, text, int), public.claude_decision_get(uuid), public.claude_decision_seen(uuid), public.claude_decision_set(uuid, text, bigint, text, text), public.claude_decision_undo(uuid),
  public.claude_decision_reply(uuid, uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.st(p_n bigint) returns text language sql as $f$ select modreq.q_state(q) from modreq.questions q where q.number = p_n $f$;
create function pg_temp.lastid(p_n bigint) returns bigint language sql as $f$ select last_answer_id from modreq.questions where number = p_n $f$;
create function pg_temp.plan(p_n bigint, p_needs boolean, a text default '') returns text language sql as $f$ select pg_temp.us(format('select modreq.plan(%s, %s, %L, %L)', p_n, coalesce(pg_temp.lastid(p_n)::text, 'null'), p_needs, a)) $f$;
create function pg_temp.get(p_who text, p_n bigint) returns jsonb language sql as $f$ select pg_temp.rpc(p_who, 'select public.claude_decision_get(($1->>''id'')::uuid)', jsonb_build_object('id', pg_temp.id_of(p_n))) $f$;
create function pg_temp.decide(p_who text, p_n bigint, act text, shown jsonb, t text default '') returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, 'select public.claude_decision_set(($1->>''id'')::uuid, $1->>''act'', ($1->>''a'')::bigint, $1->>''h'', $1->>''t'')', jsonb_build_object('id', pg_temp.id_of(p_n), 'act', act, 'a', shown->'answer_id', 'h', shown->'hash', 't', t)) $f$;
create function pg_temp.undo(p_who text, p_n bigint) returns jsonb language sql as $f$ select pg_temp.rpc(p_who, 'select public.claude_decision_undo(($1->>''id'')::uuid)', jsonb_build_object('id', pg_temp.id_of(p_n))) $f$;
create function pg_temp.msg(p_who text, p_n bigint, knd text, t text, k uuid default gen_random_uuid()) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, 'select to_jsonb(public.claude_question_message(($1->>''id'')::uuid, ($1->>''k'')::uuid, $1->>''kind'', $1->>''t''))', jsonb_build_object('id', pg_temp.id_of(p_n), 'k', k, 'kind', knd, 't', t)) $f$;
create function pg_temp.find(p_who text, w text, st text default '') returns jsonb language sql as $f$ select pg_temp.rpc(p_who, 'select public.claude_decisions_search($1->>''q'', null, $1->>''s'')', jsonb_build_object('q', w, 's', st)) $f$;
create function pg_temp.has(r jsonb, p_n bigint) returns boolean language sql as $f$ select exists (select 1 from jsonb_array_elements(r->'items') x where (x->>'number')::bigint = p_n) $f$;
create function pg_temp.newq(p_who text, b text) returns bigint language sql as $f$ select modreq.ask(pg_temp.g(p_who)::uuid, b) $f$;
create function pg_temp.bell(p_who text, p_key text) returns bigint language sql as $f$ select count(*) from jsonb_array_elements(pg_temp.rpc(p_who, 'select modreq_inbox.v from (select public.personal_home_inbox() v) modreq_inbox')->'notices') x where x->>'key' like p_key $f$;
do $do$ declare ana text := pg_temp.g('ana'); own text := pg_temp.g('own'); a bigint; b bigint; c bigint; k uuid := gen_random_uuid(); v jsonb; v2 jsonb; s text; n bigint; top bigint; f text; bad text := ''; w text; o bigint[] := array(select pg_temp.g(x)::bigint from unnest(array['old1','old2','old3','old4']) x); d date := (now() at time zone 'Africa/Cairo')::date; h text;
begin
  -- what was there
  perform pg_temp.say(1, 'every old question and answer is unchanged, letter by letter', not exists (select 1 from ca_old x left join modreq.questions q on q.id = x.id where x.m is distinct from md5(concat_ws('|', q.admin_id, q.body, q.why, q.choices, q.status, q.created_at, q.answered_at, q.answer_choice, q.answer_text, q.photo_path, q.closed_at, q.about_id, q.pictures)))
    and not exists (select 1 from ca_olda x left join modreq.question_answers q on q.id = x.id where x.m is distinct from md5(concat_ws('|', q.question_id, q.choice, q.body, q.photo_path, q.at, q.kind))));
  perform pg_temp.say(1, 'old rows: answered = info, closed without an answer, open = with the team; no old row waits for an approval', array(select pg_temp.st(x) from unnest(o) x) = array['info', 'closed', 'team', 'team'] and not exists (select 1 from ca_old x join modreq.questions q on q.id = x.id where modreq.q_state(q) in ('ok', 'run', 'done', 'no', 'review', 'ref')));
  -- who
  v := pg_temp.rpc('own', 'select public.claude_decisions_board()'); v2 := pg_temp.rpc('own', 'select public.claude_questions_all()');
  perform pg_temp.say(2, 'no deciding account written: nobody, not even a super admin, reads the tab or the full list', v->>'code' = '42501' and v2->>'code' = '42501' and pg_temp.rpc('own', 'select to_jsonb(public.claude_decisions_allowed())') = 'false');
  s := pg_temp.us(format('select modreq.set_decider(%L)', ana)) || pg_temp.us(format('select modreq.set_decider(%L)', own));
  perform pg_temp.say(2, 'the deciding account must be an active super admin', s like 'E: %ok' and (select count(*) = 1 and min(x.admin_id::text) = own from modreq.decider x), s);
  a := pg_temp.newq('ana', 'سؤال تجربة للاعتماد؟'); perform pg_temp.answer('ana', pg_temp.id_of(a), 'رد التجربة الأول');
  perform pg_temp.say(3, 'an answer nobody looked at yet is «review», never lost', pg_temp.st(a) = 'review' and pg_temp.rpc('own', 'select public.claude_decisions_board()')->'lists'->'review' @> jsonb_build_array(jsonb_build_object('number', a)));
  perform pg_temp.say(3, 'a plan needs its text and the answer it was written for', pg_temp.plan(a, true, '') like 'E: %' and pg_temp.us(format('select modreq.plan(%s, %s, true, ''x'')', a, pg_temp.lastid(a) - 1)) like 'E: فيه رد أجدد%' and pg_temp.us(format('select modreq.plan(%s, null, false)', a)) like 'E: %');
  perform pg_temp.say(3, 'planned with an approval → it waits for him', pg_temp.plan(a, true, 'تنفيذ تجربة أ') = a::text and pg_temp.st(a) = 'ok');
  v := pg_temp.get('own', a);
  foreach w in array array['mgr', 'ana', 'sup'] loop
    foreach f in array array['claude_decisions_board()', 'claude_decisions_days(null)', format('claude_decisions_day(%L)', d), 'claude_decisions_search(''تجربة'')', format('claude_decision_get(%L)', pg_temp.id_of(a)), 'claude_questions_all()', 'claude_question_docs(true)', format('claude_decision_undo(%L)', pg_temp.id_of(a)),
        format('claude_decision_set(%L, ''approve'', %s, %L)', pg_temp.id_of(a), v->>'answer_id', v->>'hash'), format('claude_decision_set(%L, ''reject'', %s, %L)', pg_temp.id_of(a), v->>'answer_id', v->>'hash'), format('claude_decision_set(%L, ''ask'', %s, %L, ''سؤال'')', pg_temp.id_of(a), v->>'answer_id', v->>'hash'),
        format('claude_decision_reply(%L, gen_random_uuid(), null, ''رد'')', pg_temp.id_of(a))] loop
      if pg_temp.rpc(w, 'select public.' || f)->>'code' is distinct from '42501' then bad := bad || w || ' ' || left(f, 30) || '; '; end if;
    end loop; end loop;
  perform pg_temp.say(4, 'another super admin, an employee and the read-only supervisor: refused in all 12 calls', bad = '' and pg_temp.st(a) = 'ok', bad);
  perform pg_temp.say(4, 'our side''s functions and the tables: closed to every browser role', not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace, unnest(array['anon', 'authenticated', 'service_role']) r where s.nspname = 'modreq' and p.proname = any(array['plan', 'plan_info', 'begin_work', 'finish_work', 'record_chat_answer', 'ask_reply', 'import_old', 'set_decider', 'say', 'q_log', 'q_seen', 'is_decider', 'ask']) and has_function_privilege(r, p.oid, 'execute'))
    and not exists (select 1 from unnest(array['modreq.decider', 'modreq.messages', 'modreq.question_events', 'modreq.questions']) t, unnest(array['anon', 'authenticated', 'service_role']) r where has_table_privilege(r, t, 'select,insert,update,delete')) and (select bool_and(relrowsecurity) from pg_class where oid in ('modreq.decider'::regclass, 'modreq.messages'::regclass, 'modreq.question_events'::regclass)));
  perform pg_temp.say(4, 'anon has none of the new calls', not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and (p.proname like 'claude\_decision%' or p.proname = 'claude_question_message') and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('service_role', p.oid, 'execute'))));
  -- approve, and the change before the work begins
  perform pg_temp.say(5, 'the work cannot begin without his approval', pg_temp.us(format('select modreq.begin_work(%s)', a)) like 'E: مفيش اعتماد%');
  perform pg_temp.answer('ana', pg_temp.id_of(a), 'x');   -- the question is finished: refused, changes nothing
  s := pg_temp.rpc('ana', 'select public.claude_question_answer(($1->>''id'')::uuid, null, ''رد التجربة التاني'')', jsonb_build_object('id', pg_temp.id_of(a)))->>'status';   -- an old tab corrects its answer
  v2 := pg_temp.decide('own', a, 'approve', v);
  perform pg_temp.say(5, 'the answer changed while he was reading: the press is refused in plain words', s = 'answered' and v2->>'error' like 'الرد اتغيّر%' and pg_temp.st(a) = 'review', v2->>'error');
  perform pg_temp.plan(a, true, 'تنفيذ تجربة أ'); v := pg_temp.get('own', a); perform pg_temp.plan(a, true, 'تنفيذ تجربة ب'); v2 := pg_temp.decide('own', a, 'approve', v);
  perform pg_temp.say(5, 'the plan changed while he was reading: refused too', v2->>'error' like 'الرد اتغيّر%' and pg_temp.st(a) = 'ok', v2->>'error');
  v := pg_temp.get('own', a); v2 := pg_temp.decide('own', a, 'approve', v); perform pg_temp.decide('own', a, 'approve', v);
  perform pg_temp.say(6, 'approved once: who, when, the answer, the hash and the full copy are kept', v2->>'state' = 'run' and (select q.decided_by = own::uuid and q.decision_answer_id = q.last_answer_id and q.decision_hash = v->>'hash' and q.decision_seen->>'action' = 'تنفيذ تجربة ب' and q.decision_seen->'answers'->-1->>'text' = 'رد التجربة التاني' from modreq.questions q where q.number = a)
    and (select count(*) from modreq.question_events e where e.question_id = pg_temp.id_of(a) and e.kind = 'approved') = 1, v2->>'error');
  -- messages change nothing
  h := v->>'hash'; select max(id) into top from modreq.question_answers;
  v2 := pg_temp.msg('ana', a, 'comment', 'تعليق تجربة من الموظفة'); perform pg_temp.us(format('select modreq.ask_reply(%s, ''رد كلود على التعليق'')', a)); perform pg_temp.msg('own', a, 'comment', 'تعليق المالك');
  perform pg_temp.say(7, 'comments and Claude''s reply: same state, same hash, the approval stays', pg_temp.st(a) = 'run' and pg_temp.get('own', a)->>'hash' = h and jsonb_array_length(pg_temp.get('own', a)->'talk') = 3 and (select q.answer_text = 'رد التجربة التاني' and q.last_answer_id = q.decision_answer_id from modreq.questions q where q.number = a), v2->>'error');
  perform pg_temp.say(7, 'the server''s watcher sees both people''s comments, not Claude''s reply', (select count(*) from modreq.question_answers x where x.id > top) = 2 and not exists (select 1 from modreq.question_answers x where x.id > top and x.kind <> 'message'));
  -- a new answer before the work begins
  perform pg_temp.rpc('ana', 'select public.claude_question_answer(($1->>''id'')::uuid, null, ''رد التجربة التالت'')', jsonb_build_object('id', pg_temp.id_of(a)));
  perform pg_temp.say(8, 'a new answer before the work begins: the approval stops counting, the work is refused', pg_temp.st(a) = 'review' and pg_temp.us(format('select modreq.begin_work(%s)', a)) like 'E: %' and (select decision is null from modreq.questions where number = a));
  perform pg_temp.plan(a, true, 'تنفيذ تجربة ج'); v := pg_temp.get('own', a);
  perform pg_temp.say(8, 'it returns to him with the old and the new text', v->>'state' = 'ok' and v->'old'->>'action' = 'تنفيذ تجربة ب' and v->'old'->'answers'->-1->>'text' = 'رد التجربة التاني' and v->>'action' = 'تنفيذ تجربة ج' and v->>'answer' = 'رد التجربة التالت' and v->>'why_changed' = 'answer');
  perform pg_temp.decide('own', a, 'approve', v); perform pg_temp.plan(a, true, 'تنفيذ تجربة د');
  perform pg_temp.say(8, 'another plan after the approval: it stops counting too', pg_temp.st(a) = 'ok' and pg_temp.us(format('select modreq.begin_work(%s)', a)) like 'E: %' and pg_temp.get('own', a)->>'why_changed' = 'action');
  -- undo, reject, begin, finish
  perform pg_temp.decide('own', a, 'reject', pg_temp.get('own', a), 'سبب تجربة للرفض'); s := pg_temp.st(a); v := pg_temp.undo('own', a);
  perform pg_temp.say(9, 'a refusal with its reason, taken back before the work begins', s = 'no' and v->>'state' = 'ok' and exists (select 1 from modreq.question_events e where e.question_id = pg_temp.id_of(a) and e.kind = 'rejected' and e.detail->>'note' = 'سبب تجربة للرفض'), v->>'error');
  perform pg_temp.decide('own', a, 'approve', pg_temp.get('own', a)); perform pg_temp.undo('own', a); s := pg_temp.us(format('select modreq.begin_work(%s)', a));
  perform pg_temp.say(9, 'an approval taken back: the work is refused', s like 'E: %' and pg_temp.st(a) = 'ok');
  perform pg_temp.decide('own', a, 'approve', pg_temp.get('own', a)); s := pg_temp.us(format('select modreq.begin_work(%s)', a));
  perform pg_temp.say(10, 'approved → the work begins once, with what he approved', s::jsonb->>'action' = 'تنفيذ تجربة د' and pg_temp.us(format('select modreq.begin_work(%s)', a)) like 'E: %بدأ%' and pg_temp.undo('own', a)->>'error' like 'كلود بدأ%');
  -- a change after the work began
  perform pg_temp.rpc('ana', 'select public.claude_question_answer(($1->>''id'')::uuid, null, ''رد بعد التنفيذ'')', jsonb_build_object('id', pg_temp.id_of(a)));
  perform pg_temp.rpc('ana', 'select public.claude_question_answer(($1->>''id'')::uuid, null, ''رد بعد التنفيذ تاني'')', jsonb_build_object('id', pg_temp.id_of(a)));
  select count(*), max(q.number) into n, b from modreq.questions q where q.about_id = pg_temp.id_of(a) and q.source = 'change';
  perform pg_temp.say(11, 'an answer after the work began: one new linked question carries it; the first one goes on as it was', n = 1 and pg_temp.st(b) = 'review' and pg_temp.get('own', b)->>'answer' = 'رد بعد التنفيذ تاني' and pg_temp.st(a) = 'run' and (select decision = 'approved' and changed is not null from modreq.questions where number = a));
  perform pg_temp.say(11, 'the work is finished with its result', pg_temp.us(format('select modreq.finish_work(%s, '''')', a)) like 'E: %' and pg_temp.us(format('select modreq.finish_work(%s, ''نتيجة تجربة'')', a)) = 'finished' and pg_temp.st(a) = 'done' and pg_temp.us(format('select modreq.finish_work(%s, ''x'')', b)) like 'E: %');
  -- «اسأل كلود» and «اسأل تاني»
  c := pg_temp.newq('ana', 'سؤال تجربة محتاج توضيح؟'); select max(id) into top from modreq.question_answers;
  v := pg_temp.msg('ana', c, 'ask', 'تقصد إيه بالظبط؟', k); perform pg_temp.msg('ana', c, 'ask', 'تقصد إيه بالظبط؟', k);
  perform pg_temp.say(12, '«اسأل كلود» is not an answer: the question still waits, once, and the watcher sees it', pg_temp.st(c) = 'team' and (select status = 'new' and answered_at is null and answer_text = '' and last_answer_id is null from modreq.questions where number = c) and (select count(*) from modreq.messages where question_id = pg_temp.id_of(c)) = 1 and (select count(*) from modreq.question_answers where id > top) = 1, v->>'error');
  perform pg_temp.us(format('select modreq.ask_reply(%s, ''أقصد كذا'')', c)); perform pg_temp.us(format('select modreq.ask_reply(%s, ''أقصد كذا'')', c));
  v := pg_temp.rpc('ana', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', pg_temp.id_of(c)));
  update modreq.questions set remind_at = now() - interval '1 minute' where number = c;
  perform pg_temp.say(12, 'Claude''s reply is not an answer: «خلصت» is refused, the reminder still comes, and the bell says he replied', v->>'error' like 'اكتب%' and pg_temp.bell('ana', 'claude_ask:' || pg_temp.id_of(c)) = 1 and pg_temp.bell('ana', 'claude_msg:%') >= 1 and (select count(*) from modreq.messages where question_id = pg_temp.id_of(c)) = 2, v->>'error');
  perform pg_temp.answer('ana', pg_temp.id_of(c), 'أول رد'); perform pg_temp.plan(c, true, 'خطة أولى'); v := pg_temp.decide('own', c, 'ask', pg_temp.get('own', c), 'وضّح أكتر؟');
  perform pg_temp.say(13, '«اسأل تاني» stays in the same thread: the same question opens again for the same person, and is not his to approve', v->>'state' = 'team' and (select status = 'new' from modreq.questions where number = c) and v->'talk'->-1->>'kind' = 'again' and not exists (select 1 from modreq.questions where about_id = pg_temp.id_of(c)) and pg_temp.us(format('select modreq.begin_work(%s)', c)) like 'E: %', v->>'error');
  perform pg_temp.answer('ana', pg_temp.id_of(c), 'التوضيح'); perform pg_temp.plan(c, true, 'خطة تانية'); v := pg_temp.get('own', c);
  perform pg_temp.say(13, 'the new answer comes back to him, both answers there, with what was planned before', v->>'state' = 'ok' and jsonb_array_length(v->'answers') = 2 and v->'old'->>'action' = 'خطة أولى');
  -- his own questions
  b := pg_temp.newq('own', 'سؤال تجربة للمالك؟'); s := pg_temp.st(b); v := pg_temp.rpc('own', 'select public.claude_decision_reply(($1->>''id'')::uuid, gen_random_uuid(), null, ''ردي'')', jsonb_build_object('id', pg_temp.id_of(b)));
  perform pg_temp.plan(b, false, 'أمشي على رده');
  perform pg_temp.say(14, 'his own question: his answer is the decision, the work may begin', s = 'me' and v->>'state' = 'review' and pg_temp.st(b) = 'run', v->>'error');
  v := pg_temp.undo('own', b); s := pg_temp.us(format('select modreq.begin_work(%s)', b));
  perform pg_temp.say(14, 'he takes his answer back: it waits for him again, the work is refused', v->>'state' = 'me' and s like 'E: %', v->>'error');
  perform pg_temp.us(format('select modreq.record_chat_answer(%s, %L)', b, '  كلامه بنصه زي ما هو  ')); perform pg_temp.us(format('select modreq.record_chat_answer(%s, %L)', b, '  كلامه بنصه زي ما هو  ')); v := pg_temp.get('own', b);
  perform pg_temp.say(15, 'an answer from the chat: letter by letter, once, marked; the one he took back is marked old', v->'answers'->-1->>'text' = '  كلامه بنصه زي ما هو  ' and v->'answers'->-1->>'via' = 'chat' and jsonb_array_length(v->'answers') = 2 and (v->'answers'->0->>'old')::boolean and not (v->'answers'->1->>'old')::boolean and pg_temp.us(format('select modreq.record_chat_answer(%s, ''x'')', c)) like 'E: %');
  -- what the person sees
  v := pg_temp.rpc('ana', 'select public.claude_questions()'); v2 := pg_temp.rpc('mgr', 'select public.claude_questions()');
  perform pg_temp.say(16, 'the person: her own questions and one word on each; no plan, no reason, no hash', (select x->>'outcome' from jsonb_array_elements(v->'answered') x where (x->>'number')::bigint = a) = 'done' and (select x->>'outcome' from jsonb_array_elements(v->'answered') x where (x->>'number')::bigint = c) = 'wait'
    and v::text not like '%تنفيذ تجربة%' and v::text not like '%سبب تجربة%' and v::text not like '%خطة%' and v::text not like '%سؤال تجربة للمالك%', v->>'error');
  perform pg_temp.say(16, 'the other super admin: only his own list, not «the owner» any more; «طلب تعديل» files still his', not (v2->>'is_owner')::boolean and jsonb_array_length(v2->'open') = 0 and pg_temp.msg('mgr', a, 'comment', 'x')->>'code' = '42501' and not (pg_temp.rpc('mgr', 'select public.modification_request_files(true)') ? 'error'));
  -- files and pictures of a question
  f := 'ask/' || ana || '/' || gen_random_uuid() || '.jpg'; insert into storage.objects(bucket_id, name) values ('modification-requests', f);
  perform pg_temp.say(17, 'a photo of an answer: the person and the deciding account, not another super admin', pg_temp.rpc('ana', 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-requests'' and name = $1->>''f''', jsonb_build_object('f', f)) = '1' and pg_temp.rpc('own', 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-requests'' and name = $1->>''f''', jsonb_build_object('f', f)) = '1'
    and pg_temp.rpc('mgr', 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-requests'' and name = $1->>''f''', jsonb_build_object('f', f)) = '0');
  -- search
  b := modreq.import_old('test:1', ana::uuid, 'هل الإجازة بتتحسب للمُمَرِّضة؟ 100% أو 50_50', 'أيوه، على مدرسـة التمريض', now() - interval '40 days', now() - interval '39 days', 'ملف تجربة'); n := modreq.import_old('test:1', ana::uuid, 'حاجة تانية', 'x', now());
  perform pg_temp.say(18, 'an old question: its own date, once per key, in the archive of its day as «للعلم»', n = b and pg_temp.st(b) = 'info' and pg_temp.has(pg_temp.rpc('own', 'select public.claude_decisions_day(($1->>''d'')::date)', jsonb_build_object('d', ((now() - interval '39 days') at time zone 'Africa/Cairo')::date)), b));
  n := modreq.import_old('test:2', null, 'قرار تجربة قديم للبحث فقط', 'قرار', now() - interval '60 days', null, 'قرارات', '', true); v := pg_temp.find('own', 'قرار تجربه قديم');
  perform pg_temp.say(18, 'an old decision: found by search only', pg_temp.st(n) = 'ref' and pg_temp.has(v, n) and not pg_temp.has(pg_temp.rpc('own', 'select public.claude_decisions_day(($1->>''d'')::date)', jsonb_build_object('d', ((now() - interval '60 days') at time zone 'Africa/Cairo')::date)), n) and pg_temp.rpc('own', 'select public.claude_questions()')::text not like '%قرار تجربة قديم%');
  perform pg_temp.say(19, 'search: hamza, ة / ه, diacritics, tatweel; % and _ are only letters', pg_temp.has(pg_temp.find('own', 'الاجازه للممرضه'), b) and pg_temp.has(pg_temp.find('own', 'مدرسة'), b) and pg_temp.has(pg_temp.find('own', '100%'), b) and pg_temp.has(pg_temp.find('own', '50_50'), b) and not pg_temp.has(pg_temp.find('own', '100_'), b) and not pg_temp.has(pg_temp.find('own', '%زز%'), b));
  perform pg_temp.say(19, 'search reads the answers, the plan, the reason, the result and the conversation', pg_temp.has(pg_temp.find('own', 'التجربه التاني'), a) and pg_temp.has(pg_temp.find('own', 'تنفيذ تجربة د'), a) and pg_temp.has(pg_temp.find('own', 'سبب تجربة للرفض'), a) and pg_temp.has(pg_temp.find('own', 'نتيجة تجربة'), a) and pg_temp.has(pg_temp.find('own', 'رد كلود على التعليق'), a) and pg_temp.has(pg_temp.find('own', 'تعليق المالك', 'done'), a) and not pg_temp.has(pg_temp.find('own', 'تعليق المالك', 'no'), a));
  -- the owner's morning line
  update modreq.questions set turn_at = now() - interval '2 days' where number = c; v := pg_temp.rpc('own', 'select public.personal_home_inbox()');
  perform pg_temp.say(20, 'the owner: one line from 9:00 while something waits, without a text, and no line per question', pg_temp.bell('own', 'claude_decisions:%') = (case when (now() at time zone 'Africa/Cairo')::time >= '09:00' then 1 else 0 end) and pg_temp.bell('own', 'claude_ask:%') = 0 and pg_temp.bell('mgr', 'claude_decisions:%') = 0 and v::text not like '%محتاج توضيح%', v->>'error');
  perform pg_temp.say(20, 'a comment is in the other side''s bell without its text, not in its writer''s', pg_temp.bell('ana', 'claude_msg:' || (select max(m.id) from modreq.messages m where m.question_id = pg_temp.id_of(a))) = 1 and pg_temp.bell('own', 'claude_msg:' || (select max(m.id) from modreq.messages m where m.question_id = pg_temp.id_of(a))) = 0 and pg_temp.rpc('ana', 'select public.personal_home_inbox()')::text not like '%تعليق المالك%');
  -- the log
  bad := ''; foreach f in array array['update modreq.question_events set kind = ''asked''', 'delete from modreq.question_events', 'truncate modreq.question_events', 'update modreq.messages set body = ''x''', 'delete from modreq.messages', 'delete from modreq.question_answers', 'update modreq.question_answers set body = ''x''', 'delete from modreq.questions'] loop
    if pg_temp.us(f) not like 'E: السجل ده%' then bad := bad || f || '; '; end if; end loop;
  perform pg_temp.say(21, 'the log, the conversation, the answers and the questions cannot be erased or rewritten, even by the database owner', bad = '', bad);
  perform pg_temp.say(21, 'the log of one question has every step', array['asked', 'answered', 'planned', 'approved', 'invalidated', 'messaged', 'replied', 'rejected', 'undone', 'begun', 'finished', 'reopened_as'] <@ array(select e.kind from modreq.question_events e where e.question_id = pg_temp.id_of(a)));
  -- the bridge's calls keep their form
  perform pg_temp.say(22, 'ask / ask_files / ask_close have the same form and rights', to_regprocedure('modreq.ask(uuid,text,text,text[],boolean,text[],bigint)') is not null and to_regprocedure('modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint)') is not null and modreq.ask_close(c) = 'closed' and pg_temp.st(c) = 'ok');
end $do$;
do $$ begin perform set_config('swnw.questions_decisions_drop', 'yes', true); end $$;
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
do $do$ begin
  perform pg_temp.say(23, 'the rollback file puts the functions and rights back; every row from before is as it was', not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
      from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a)
    and not exists (select 1 from ca_olda x left join modreq.question_answers q on q.id = x.id where x.m is distinct from md5(concat_ws('|', q.question_id, q.choice, q.body, q.photo_path, q.at, q.kind))));
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
