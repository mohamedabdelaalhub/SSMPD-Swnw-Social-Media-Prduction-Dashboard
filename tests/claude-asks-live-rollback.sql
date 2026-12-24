-- LIVE dry-run of 20261224290000_claude_asks — ONE transaction ending in ROLLBACK: nothing is kept, nobody is asked anything. As postgres.
-- THROWAWAY staff only (@invalid.test) and invented questions; each step goes through the RPC the screen calls, signed in as that person. No answer, name or
-- figure of a real question is printed. The bell's function is replaced inside the transaction, so run it at a quiet moment (about a second).
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table ca_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table ca_ctx(k text primary key, v text) on commit drop;
create temp table ca_defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('modreq', 'public') and p.prokind = 'f';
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
do $do$ begin insert into ca_ctx values ('bell', (pg_temp.rpc('ana', 'select public.personal_home_inbox()') - 'generated_at')::text); end $do$;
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
do $do$ declare a bigint; b bigint; c bigint; v jsonb; w jsonb; q text; q2 text; f text; n int; begin
  a := modreq.ask(pg_temp.g('ana')::uuid, 'سؤال تجربة أول؟', 'عشان تجربة', array['أيوه', 'لأ'], true); b := modreq.ask(pg_temp.g('ana')::uuid, 'سؤال تجربة تاني؟'); c := modreq.ask(pg_temp.g('ben')::uuid, 'سؤال تجربة لغيرها؟');
  perform pg_temp.say(1, 'asked; the same question sent twice is one question; not to the read-only supervisor', a < b and b < c and modreq.ask(pg_temp.g('ana')::uuid, 'سؤال تجربة أول؟') = a);
  begin perform modreq.ask(pg_temp.g('sup')::uuid, 'سؤال تجربة؟'); perform pg_temp.say(1, 'the supervisor cannot be asked', false); exception when others then perform pg_temp.say(1, 'the supervisor cannot be asked', true, sqlerrm); end;
  select id::text into q from modreq.questions where number = a; select id::text into q2 from modreq.questions where number = c;
  v := pg_temp.rpc('ana', 'select public.claude_questions()'); w := pg_temp.rpc('ben', 'select public.claude_questions()');
  perform pg_temp.say(2, 'each person gets only the questions sent to them', jsonb_array_length(v->'open') = 2 and jsonb_array_length(w->'open') = 1 and not (v->>'is_owner')::boolean and v#>>'{open,0,id}' = q, coalesce(v->>'error', w->>'error'));
  perform pg_temp.say(2, 'nobody else can answer it, nor the owner', pg_temp.ans('ben', q, 'أيوه')->>'code' = '42501' and pg_temp.ans('own', q, 'أيوه')->>'code' = '42501' and pg_temp.ans('sup', q, 'أيوه')->>'code' = '42501' and pg_temp.ans('gm', q, 'أيوه')->>'code' = '42501');
  perform pg_temp.say(2, 'asking, closing and the tables are closed to every browser account, the owner included',
    pg_temp.rpc('own', 'select to_jsonb(modreq.ask(gen_random_uuid(), ''xxxx''))')->>'code' = '42501' and pg_temp.rpc('own', 'select to_jsonb(modreq.ask_close(1))')->>'code' = '42501' and pg_temp.rpc('own', 'select to_jsonb(count(*)) from modreq.questions')->>'code' = '42501' and pg_temp.rpc('own', 'select to_jsonb(count(*)) from modreq.question_answers')->>'code' = '42501');
  perform pg_temp.rpc('ana', 'select to_jsonb(1) from (select public.claude_questions_seen()) x');
  v := pg_temp.ans('ana', q, 'أيوه'); w := pg_temp.ans('ana', q, 'أيوه'); select count(*) into n from modreq.question_answers x where x.question_id = q::uuid;
  perform pg_temp.say(3, 'answered; the same press twice is one answer', v->>'status' = 'answered' and w->>'answer_choice' = 'أيوه' and n = 1, coalesce(v->>'error', w->>'error'));
  f := 'ask/' || pg_temp.g('ana') || '/' || gen_random_uuid() || '.jpg';
  perform pg_temp.say(3, 'refused: a made-up ready answer, an empty answer, a photo that is not there', pg_temp.ans('ana', q, 'ممكن')->>'error' like '%الموجودين%' and pg_temp.ans('ana', q)->>'error' like '%اكتبه%' and pg_temp.ans('ana', q, 'لأ', '', f)->>'error' like '%الصورة%');
  v := pg_temp.rpc('ana', 'with i as (insert into storage.objects(bucket_id, name) values (''modification-requests'', $1->>''f'') returning 1) select to_jsonb(count(*)) from i', jsonb_build_object('f', f));
  w := pg_temp.ans('ana', q, 'لأ', 'تصحيح تجربة', f); select count(*) into n from modreq.question_answers x where x.question_id = q::uuid;
  perform pg_temp.say(4, 'the photo goes to the own folder; the correction is a second numbered row', v::text = '1' and w->>'photo_path' = f and n = 2, coalesce(v->>'error', w->>'error'));
  v := pg_temp.rpc('ben', 'with i as (insert into storage.objects(bucket_id, name) values (''modification-requests'', $1->>''f'') returning 1) select to_jsonb(count(*)) from i', jsonb_build_object('f', replace(f, '.jpg', '.png')));
  perform pg_temp.say(4, 'nobody writes in another''s folder; the photo opens for its owner and the super admin only', v->>'code' = '42501'
    and (select bool_and((pg_temp.rpc(k, 'select to_jsonb(count(*)) from storage.objects where bucket_id = ''modification-requests'' and name = $1->>''f''', jsonb_build_object('f', f))::text = '1') = (k in ('ana', 'own'))) from unnest(array['ana', 'own', 'ben', 'gm', 'sup']) k), v->>'error');
  v := pg_temp.rpc('own', 'select public.claude_questions_all()');
  perform pg_temp.say(5, 'the owner sees every question with its answer; manager, accountant and supervisor do not', (select count(*) from jsonb_array_elements(v->'items') x where x->>'number' in (a::text, b::text, c::text)) = 3 and (select x->>'answer_text' from jsonb_array_elements(v->'items') x where x->>'number' = a::text) = 'تصحيح تجربة'
    and (select bool_and(pg_temp.rpc(k, 'select public.claude_questions_all()')->>'code' = '42501') from unnest(array['gm', 'ben', 'sup']) k), v->>'error');
  perform pg_temp.say(6, 'the bell before the reminder time: as it was', (pg_temp.rpc('ana', 'select public.personal_home_inbox()') - 'generated_at')::text = pg_temp.g('bell'));
  update modreq.questions set remind_at = now() - interval '1 minute' where number in (a, b);
  v := pg_temp.rpc('ana', 'select public.personal_home_inbox()'); w := v->'notices';
  perform pg_temp.say(6, 'after 4 working hours: one unread reminder for the open question only, without its text', (select count(*) = 1 and bool_and(x->>'message' not like '%تجربة%' and x->>'read' = 'false') from jsonb_array_elements(w) x where x->>'type' = 'claude_ask') and (v->>'unread')::int = (pg_temp.g('bell')::jsonb->>'unread')::int + 1, v->>'error');
  v := pg_temp.rpc('ana', 'select to_jsonb(1) from (select public.personal_home_read(array[$1->>''k''])) x', jsonb_build_object('k', (select x->>'key' from jsonb_array_elements(w) x where x->>'type' = 'claude_ask')));
  perform pg_temp.say(6, 'read once, it stays read', pg_temp.rpc('ana', 'select public.personal_home_inbox()')->>'unread' = pg_temp.g('bell')::jsonb->>'unread', v->>'error');
  perform pg_temp.say(7, 'closed: no more answers, no more reminder', modreq.ask_close(a) = 'closed' and modreq.ask_close(a) = 'already closed' and modreq.ask_close(b) = 'closed' and pg_temp.ans('ana', q, 'أيوه')->>'error' like '%اتقفل%'
    and not exists (select 1 from jsonb_array_elements(pg_temp.rpc('ana', 'select public.personal_home_inbox()')->'notices') x where x->>'type' = 'claude_ask') and jsonb_array_length(pg_temp.rpc('ana', 'select public.claude_questions()')->'open') = 0);
  perform pg_temp.say(8, 'tables: RLS on, the read-only wall on; no trigger runs anything else', (select count(*) = 2 and bool_and(x.relrowsecurity and (select array_agg(t.tgname::text) from pg_trigger t where t.tgrelid = x.oid and not t.tgisinternal) = array['_ro_wall']) from pg_class x where x.oid in ('modreq.questions'::regclass, 'modreq.question_answers'::regclass)));
end $do$;
set local swnw.claude_asks_drop = 'yes';
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('modreq.questions') is null then raise exception 'الملف مش مطبق'; end if;
  if position('ask_inbox_merge' in pg_get_functiondef('public.personal_home_inbox()'::regprocedure)) = 0 then raise exception 'فيه ملف أحدث فوق الجرس — ارجع عنه الأول'; end if;
  if exists (select 1 from modreq.questions) and coalesce(current_setting('swnw.claude_asks_drop', true), '') <> 'yes' then raise exception 'فيه أسئلة وردود متسجلة هتضيع — خد نسخة منها الأول'; end if;
end $$;
drop function public.personal_home_inbox();
alter function modreq.home_inbox_before_claude_asks() rename to personal_home_inbox;
alter function modreq.personal_home_inbox() set schema public;
revoke all on function public.personal_home_inbox() from public, anon;
grant execute on function public.personal_home_inbox() to authenticated, service_role;
drop policy claude_question_photo_insert on storage.objects;
drop policy claude_question_photo_select on storage.objects;
drop function public.claude_questions_all();
drop function public.claude_question_answer(uuid, text, text, text);
drop function public.claude_questions_seen();
drop function public.claude_questions();
drop function public.claude_question_file_allowed(text, boolean);
drop function modreq.ask_inbox_merge(jsonb);
drop function modreq.ask_json(modreq.questions);
drop function modreq.ask_reminders(modreq.questions);
drop function modreq.ask_owner();
drop function modreq.ask_close(bigint);
drop function modreq.ask(uuid, text, text, text[], boolean);
drop table modreq.question_answers;
drop table modreq.questions;
drop function modreq.ask_remind_at(timestamptz);
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts everything back: same functions, same rights', to_regclass('modreq.questions') is null and not exists (select 1 from pg_policy where polname like 'claude\_question%')
    and not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('modreq', 'public') and p.prokind = 'f') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
