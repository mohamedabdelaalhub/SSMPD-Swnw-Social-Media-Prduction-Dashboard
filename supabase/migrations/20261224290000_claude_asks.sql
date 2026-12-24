-- «كلود بيسألك»: the main chat asks ONE named employee a short question; he answers on the dashboard (owner approved the picture 2026-12-24). The reverse of
-- «طلب تعديل», in the same closed schema (modreq).
--   * Asking, closing and reading answers: only modreq.ask() / modreq.ask_close() / SQL as the database owner (our bridge). No browser role can run them.
--   * An employee sees and answers only his own questions: a ready answer and / or text and / or a photo; he may correct it until the chat closes it.
--     Every answer and every correction is a numbered row of modreq.question_answers (the server's watcher follows the highest number).
--   * The super admin sees all of them with the answers and since when each waits, read only. The read-only supervisor and the managers see nothing of others'.
--   * An answer is information only: no trigger, no other module reads it.
--   * One reminder in the 🔔 bell, 4 working hours (10:00–23:00 Cairo) after the question, without its text. It is worked out when the bell is read: no cron.
--   * Photos: the private bucket 'modification-requests' in its own folder ask/<admin id>/ — the bucket's older rule does not match it, so only the employee
--     himself and the super admin can open them.
-- Rollback: supabase/rollbacks/20261224290000_claude_asks.rollback.sql · Live dry-run: tests/claude-asks-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.requests') is null or to_regclass('storage.objects') is null or to_regprocedure('public.personal_home_inbox()') is null
     or to_regclass('public.personal_notice_reads') is null or to_regprocedure('public.ro_is_sup_user()') is null then raise exception 'مكونات «طلب تعديل» أو الجرس مش موجودة'; end if;
  if to_regclass('modreq.questions') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- 4 working hours after p_at
create function modreq.ask_remind_at(p_at timestamptz) returns timestamptz language plpgsql immutable set search_path = pg_catalog as $$
declare t timestamp := p_at at time zone 'Africa/Cairo'; d date := t::date; need interval := interval '4 hours'; have interval;
begin
  if t::time >= time '23:00' then d := d + 1; t := d + time '10:00'; elsif t::time < time '10:00' then t := d + time '10:00'; end if;
  have := (d + time '23:00') - t;
  if need > have then t := (d + 1) + time '10:00'; need := need - have; end if;
  return (t + need) at time zone 'Africa/Cairo';
end $$;

create table modreq.questions(
  id uuid primary key default gen_random_uuid(),
  number bigint generated always as identity unique,
  admin_id uuid not null references public.admins(id) on delete cascade,
  body text not null check (length(btrim(body)) between 3 and 500),
  why text not null default '' check (length(why) <= 200 and why !~ '[\n\r]'),
  choices text[] not null default '{}' check (cardinality(choices) <= 4),
  allow_photo boolean not null default false,
  status text not null default 'new' check (status in ('new', 'answered', 'closed')),
  created_at timestamptz not null default now(),
  remind_at timestamptz not null,
  seen_at timestamptz,
  answered_at timestamptz,
  answer_choice text,
  answer_text text not null default '' check (length(answer_text) <= 1000),
  photo_path text check (length(photo_path) <= 200),
  closed_at timestamptz,
  check ((status = 'closed') = (closed_at is not null)),
  check (status <> 'answered' or answered_at is not null));
create index questions_person on modreq.questions(admin_id, status);
create table modreq.question_answers(
  id bigint generated always as identity primary key,
  question_id uuid not null references modreq.questions(id) on delete cascade,
  choice text, body text not null default '', photo_path text,
  at timestamptz not null default now());
create index question_answers_question on modreq.question_answers(question_id);
alter table modreq.questions enable row level security;
alter table modreq.question_answers enable row level security;
revoke all on modreq.questions, modreq.question_answers from public, anon, authenticated, service_role;

-- ---------- our side: the database owner only ----------
create function modreq.ask(p_admin uuid, p_body text, p_why text default '', p_choices text[] default '{}', p_photo boolean default false) returns bigint
language plpgsql security definer set search_path = pg_catalog, public as $$
declare n bigint; c text[] := array(select btrim(x) from unnest(coalesce(p_choices, '{}')) with ordinality u(x, o) where btrim(coalesce(x, '')) <> '' order by o);
begin
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and a.user_id is not null and a.role not in ('ai_assistant', 'system_supervisor')) then raise exception 'الحساب ده مش موجود أو موقوف'; end if;
  if cardinality(c) > 4 or exists (select 1 from unnest(c) x where length(x) > 60) or cardinality(c) <> (select count(distinct x) from unnest(c) x) then raise exception 'الردود الجاهزة: 4 بالكتير، 60 حرف للواحد، ومن غير تكرار'; end if;
  perform pg_advisory_xact_lock(hashtextextended('modreq.ask:' || p_admin::text, 0));
  select q.number into n from modreq.questions q where q.admin_id = p_admin and q.status = 'new' and q.body = btrim(p_body);   -- the bridge sent it twice
  if found then return n; end if;
  insert into modreq.questions(admin_id, body, why, choices, allow_photo, remind_at)
    values (p_admin, btrim(p_body), btrim(regexp_replace(coalesce(p_why, ''), '\s+', ' ', 'g')), c, coalesce(p_photo, false), modreq.ask_remind_at(now())) returning number into n;
  return n;
end $$;
create function modreq.ask_close(p_number bigint) returns text language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  update modreq.questions set status = 'closed', closed_at = now() where number = p_number and status <> 'closed';
  return case when found then 'closed' when exists (select 1 from modreq.questions where number = p_number) then 'already closed' else 'not found' end;
end $$;

-- ---------- helpers ----------
create function modreq.ask_owner() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and public.has_role('super_admin') and not public.ro_is_sup_user() $$;
create function modreq.ask_reminders(q modreq.questions) returns int language sql stable set search_path = pg_catalog as $$
  select (coalesce(q.answered_at, q.closed_at, now()) >= q.remind_at)::int $$;
create function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path) $$;
-- ask/<my admin id>/<uuid>.png|jpg — write: your own folder; read: your own, or the super admin
create function public.claude_question_file_allowed(p_name text, p_write boolean) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
    and coalesce(p_name, '') ~ '^ask/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(png|jpg)$'
    and case when split_part(p_name, '/', 2) = public.my_admin_id()::text then not p_write or not public.ro_is_sup_user() else not p_write and modreq.ask_owner() end $$;
create policy claude_question_photo_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'modification-requests' and public.claude_question_file_allowed(name, true));
create policy claude_question_photo_select on storage.objects for select to authenticated
  using (bucket_id = 'modification-requests' and public.claude_question_file_allowed(name, false));

-- ---------- the employee ----------
create function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;

create function public.claude_questions_seen() returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  update modreq.questions set seen_at = now() where admin_id = public.my_admin_id() and status = 'new' and seen_at is null;
end $$;

create function public.claude_question_answer(p_id uuid, p_choice text default null, p_text text default '', p_photo text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype; c text := nullif(btrim(coalesce(p_choice, '')), ''); t text := btrim(coalesce(p_text, '')); f text := nullif(btrim(coalesce(p_photo, '')), '');
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  select * into q from modreq.questions where id = p_id and admin_id = me for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  if q.status = 'closed' then raise exception 'السؤال ده اتقفل، شكرًا'; end if;
  if c is not null and not (c = any(q.choices)) then raise exception 'اختار رد من الموجودين'; end if;
  if length(t) > 1000 then raise exception 'الرد طويل (1000 حرف بالكتير)'; end if;
  if c is null and t = '' and f is null then raise exception 'اختار رد أو اكتبه'; end if;
  if f is not null and f is distinct from q.photo_path then
    if not q.allow_photo then raise exception 'السؤال ده من غير صورة'; end if;
    if split_part(f, '/', 2) <> me::text or not public.claude_question_file_allowed(f, true) or exists (select 1 from modreq.question_answers a where a.photo_path = f)
       or not exists (select 1 from storage.objects o where o.bucket_id = 'modification-requests' and o.name = f) then raise exception 'الصورة ما اترفعتش — ارفعها تاني'; end if;
  end if;
  if q.status = 'answered' and (q.answer_choice, q.answer_text, q.photo_path) is not distinct from (c, t, f) then return modreq.ask_json(q); end if;   -- the same press twice
  update modreq.questions set status = 'answered', answered_at = now(), seen_at = coalesce(seen_at, now()), answer_choice = c, answer_text = t, photo_path = f where id = q.id returning * into q;
  insert into modreq.question_answers(question_id, choice, body, photo_path) values (q.id, c, t, f);
  return modreq.ask_json(q);
end $$;

-- ---------- the owner: everything, read only ----------
create function public.claude_questions_all() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not modreq.ask_owner() then raise exception 'القايمة دي للمالك بس' using errcode = '42501'; end if;
  return jsonb_build_object('waiting', (select count(*) from modreq.questions where status = 'new'),
    'items', coalesce((select jsonb_agg(modreq.ask_json(q) || jsonb_build_object('name', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = q.admin_id), 'seen_at', q.seen_at, 'reminders', modreq.ask_reminders(q))
        order by q.status <> 'new', coalesce(q.answered_at, q.closed_at, q.created_at) desc, q.number desc)
      from (select * from modreq.questions x order by x.status <> 'new', x.created_at desc limit 200) q), '[]'::jsonb));
end $$;

-- ---------- the bell ----------
create function modreq.ask_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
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
alter function public.personal_home_inbox() rename to home_inbox_before_claude_asks;
alter function public.home_inbox_before_claude_asks() set schema modreq;
create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$ select modreq.ask_inbox_merge(modreq.home_inbox_before_claude_asks()) $$;

-- the two lists below cover every function of this file:
-- grant-decision: modreq.ask_remind_at
-- grant-decision: modreq.ask
-- grant-decision: modreq.ask_close
-- grant-decision: modreq.ask_owner
-- grant-decision: modreq.ask_reminders
-- grant-decision: modreq.ask_json
-- grant-decision: modreq.ask_inbox_merge
-- grant-decision: public.claude_question_file_allowed
-- grant-decision: public.claude_questions
-- grant-decision: public.claude_questions_seen
-- grant-decision: public.claude_question_answer
-- grant-decision: public.claude_questions_all
-- grant-decision: public.personal_home_inbox
revoke all on function modreq.ask_remind_at(timestamptz), modreq.ask(uuid, text, text, text[], boolean), modreq.ask_close(bigint), modreq.ask_owner(), modreq.ask_reminders(modreq.questions),
  modreq.ask_json(modreq.questions), modreq.ask_inbox_merge(jsonb), modreq.home_inbox_before_claude_asks() from public, anon, authenticated, service_role;
revoke all on function public.claude_question_file_allowed(text, boolean), public.claude_questions(), public.claude_questions_seen(), public.claude_question_answer(uuid, text, text, text),
  public.claude_questions_all(), public.personal_home_inbox() from public, anon, service_role;
grant execute on function public.claude_question_file_allowed(text, boolean), public.claude_questions(), public.claude_questions_seen(), public.claude_question_answer(uuid, text, text, text),
  public.claude_questions_all() to authenticated;
grant execute on function public.personal_home_inbox() to authenticated, service_role;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
