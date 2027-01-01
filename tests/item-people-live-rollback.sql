-- LIVE dry-run of 20261226130000_item_people — ONE transaction ending in ROLLBACK: nobody is added to anything and no file is uploaded (only rows of storage.objects that are undone).
-- As postgres, after 20261226120000 is applied and BEFORE this migration. THROWAWAY staff only (@invalid.test), invented texts; no real question or request is read or printed. Expect 18 rows, all ok.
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
do $pre$ declare k text; u uuid; i uuid; begin
  foreach k in array array['ana:reception', 'ben:accountant', 'cat:reception', 'mgr:general_manager', 'own:super_admin', 'sup:system_supervisor'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'ca-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'ca-' || left(u::text, 8) || '@invalid.test', 'تجربة ' || split_part(k, ':', 1), split_part(k, ':', 2), true) returning id into i;
    insert into ca_ctx values (split_part(k, ':', 1), i);
  end loop;
  perform modreq.set_decider(pg_temp.g('own')::uuid);   -- undone with the rest
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('modreq.messages') is null or to_regprocedure('modreq.say(uuid,uuid,uuid,text,text,uuid)') is null then raise exception 'طبّق 20261226120000 الأول'; end if;
  if to_regclass('modreq.item_people') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table modreq.item_people(
  id bigint generated always as identity primary key,
  question_id uuid references modreq.questions(id),
  request_id uuid references modreq.requests(id),
  admin_id uuid not null references public.admins(id),
  added_by uuid not null references public.admins(id),
  added_at timestamptz not null default now(),
  removed_by uuid references public.admins(id),
  removed_at timestamptz,
  check (num_nonnulls(question_id, request_id) = 1),
  check ((removed_by is null) = (removed_at is null)));
create unique index item_people_question on modreq.item_people(question_id, admin_id) where removed_at is null and question_id is not null;
create unique index item_people_request on modreq.item_people(request_id, admin_id) where removed_at is null and request_id is not null;
create index item_people_person on modreq.item_people(admin_id) where removed_at is null;
alter table modreq.item_people enable row level security;
revoke all on modreq.item_people from public, anon, authenticated, service_role;
create trigger q_keep before delete on modreq.item_people for each row execute function modreq.q_keep();
create trigger q_keep_all before truncate on modreq.item_people for each statement execute function modreq.q_keep();

alter table modreq.question_events alter column question_id drop not null, add column request_id uuid references modreq.requests(id), drop constraint question_events_kind_check;
alter table modreq.question_events add constraint question_events_one check (num_nonnulls(question_id, request_id) = 1),
  add constraint question_events_kind_check check (kind in ('asked', 'answered', 'messaged', 'replied', 'planned', 'approved', 'invalidated', 'rejected', 'asked_again', 'undone', 'begun', 'finished', 'reopened_as', 'person_added', 'person_removed'));

-- am I added to this item now?
create function modreq.on_item(p_question uuid, p_request uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from modreq.item_people p where p.admin_id = public.my_admin_id() and p.removed_at is null and (p.question_id = p_question or p.request_id = p_request)) $$;
create function modreq.people(p_question uuid, p_request uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(btrim(a.name), ''), a.email)) order by p.id), '[]'::jsonb) from modreq.item_people p join public.admins a on a.id = p.admin_id
   where p.removed_at is null and (p.question_id = p_question or p.request_id = p_request) $$;

-- an open dashboard knows within seconds (the same counter as «كلود بيسألك»). Never stops the comment itself.
create function modreq.signal(p_who uuid[]) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into public.claude_ask_signals as s (recipient_admin_id) select a.id from public.admins a where a.active and a.id = any(p_who) order by a.id on conflict (recipient_admin_id) do update set n = s.n + 1, at = now();
exception when others then null;
end $$;
create function modreq.message_signal() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform modreq.signal(array(select p.admin_id from modreq.item_people p where p.removed_at is null and (p.question_id = new.question_id or p.request_id = new.request_id))
    || case when new.request_id is not null then array[modreq.decider_id(), (select r.created_by from modreq.requests r where r.id = new.request_id)] else '{}'::uuid[] end);
  return null;
end $$;
create trigger message_signal after insert on modreq.messages for each row execute function modreq.message_signal();

-- ---------- the deciding account: who is added ----------
create function public.claude_people_options() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform modreq.must_decide();
  return coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', coalesce(nullif(btrim(a.name), ''), a.email)) order by coalesce(nullif(btrim(a.name), ''), a.email))
    from (select * from public.admins x where x.active and x.user_id is not null and x.role <> 'ai_assistant' and x.id is distinct from modreq.decider_id() limit 1000) a), '[]'::jsonb);
end $$;
create function public.claude_person_set(p_kind text, p_id uuid, p_admin uuid, p_on boolean) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q uuid := case when p_kind = 'question' then p_id end; r uuid := case when p_kind = 'request' then p_id end; own uuid; pid bigint;
begin
  perform modreq.must_decide();
  if p_kind is null or p_kind not in ('question', 'request') or p_on is null then raise exception 'الطلب مش مفهوم'; end if;
  if q is not null then select x.admin_id into own from modreq.questions x where x.id = q and not x.search_only for update; else select x.created_by into own from modreq.requests x where x.id = r for update; end if;
  if own is null then raise exception 'مش موجود'; end if;
  select p.id into pid from modreq.item_people p where p.admin_id = p_admin and p.removed_at is null and (p.question_id = q or p.request_id = r);
  if p_on and pid is null then
    if p_admin = me or p_admin = own then raise exception 'الشخص ده موجود فيه أصلًا'; end if;
    if not exists (select 1 from public.admins a where a.id = p_admin and a.active and a.user_id is not null and a.role <> 'ai_assistant') then raise exception 'الحساب ده موقوف'; end if;
    insert into modreq.item_people(question_id, request_id, admin_id, added_by) values (q, r, p_admin, me);
  elsif not p_on and pid is not null then
    update modreq.item_people set removed_by = me, removed_at = now() where id = pid;
  else return modreq.people(q, r); end if;   -- the same press twice
  insert into modreq.question_events(question_id, request_id, kind, by_admin, detail) values (q, r, case when p_on then 'person_added' else 'person_removed' end, me, jsonb_build_object('person', p_admin));
  perform modreq.signal(array[p_admin, own]);
  return modreq.people(q, r);
end $$;

-- ---------- what an added person reads: the item, its answers, its conversation, its attachments ----------
create function modreq.shared_items(p_me uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(x.j || jsonb_build_object('can', not public.ro_is_sup_user()) order by x.id desc), '[]'::jsonb) from (   -- can: a read-only account reads it and writes nothing
    select p.id, case when p.question_id is not null then (select jsonb_build_object('type', 'question', 'id', q.id, 'number', q.number, 'who', (select coalesce(nullif(btrim(a.name), ''), a.email) from public.admins a where a.id = q.admin_id), 'body', q.body, 'why', q.why, 'at', q.created_at,
          'pictures', to_jsonb(q.pictures), 'docs', coalesce((select jsonb_agg(jsonb_build_object('path', d.path, 'name', d.name, 'size', d.size) order by d.position) from modreq.question_docs d where d.question_id = q.id), '[]'::jsonb),
          'files', coalesce((select jsonb_agg(jsonb_build_object('path', f.path, 'name', f.name, 'size', f.size) order by f.id) from modreq.files f where f.question_id = q.id), '[]'::jsonb),
          'answers', coalesce((select jsonb_agg(jsonb_build_object('at', s.at, 'text', concat_ws(', ', s.choice, nullif(s.body, '')), 'photo_path', s.photo_path) order by s.id) from modreq.question_answers s where s.question_id = q.id and s.id > coalesce(q.void_answer_id, 0)
            and (s.kind = 'comment' or s.kind = 'answer' and s.id = (select max(z.id) from modreq.question_answers z where z.question_id = q.id and z.kind = 'answer'))), '[]'::jsonb),
          'talk', modreq.talk(q.id, null, p_me), 'people', modreq.people(q.id, null)) from modreq.questions q where q.id = p.question_id)
      else (select jsonb_build_object('type', 'request', 'id', r.id, 'number', r.number, 'who', r.created_by_name, 'body', r.body, 'why', r.screen_label, 'at', r.created_at, 'status', r.status, 'image_path', r.image_path,
          'files', coalesce((select jsonb_agg(jsonb_build_object('path', f.path, 'name', f.name, 'size', f.size) order by f.id) from modreq.files f where f.request_id = r.id), '[]'::jsonb),
          'talk', modreq.talk(null, r.id, p_me), 'people', modreq.people(null, r.id)) from modreq.requests r where r.id = p.request_id) end j
    from (select * from modreq.item_people i where i.admin_id = p_me and i.removed_at is null order by i.id desc limit 50) p) x $$;
-- one more storage rule beside the old ones: exactly the attachments of an item he is on now. Read only.
create function public.claude_shared_file_allowed(p_bucket text, p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from modreq.item_people p where p.admin_id = public.my_admin_id() and p.removed_at is null and case p_bucket
    when 'modification-requests' then exists (select 1 from modreq.questions q where q.id = p.question_id and p_name = any(q.pictures)) or exists (select 1 from modreq.question_answers a where a.question_id = p.question_id and a.photo_path = p_name)
      or exists (select 1 from modreq.requests r where r.id = p.request_id and r.image_path = p_name)
    when 'modification-request-files' then exists (select 1 from modreq.question_docs d where d.question_id = p.question_id and d.path = p_name) or exists (select 1 from modreq.files f where f.path = p_name and (f.question_id = p.question_id or f.request_id = p.request_id))
    else false end) $$;
create policy claude_shared_file_select on storage.objects for select to authenticated
  using (bucket_id in ('modification-requests', 'modification-request-files') and public.claude_shared_file_allowed(bucket_id, name));

-- ---------- «طلب تعديل»: the conversation ----------
create function modreq.reads_all_requests() returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ok boolean := modreq.mgr();
begin if to_regprocedure('modreq.can_read_all()') is not null then execute 'select modreq.can_read_all()' into ok; end if; return coalesce(ok, false); end $$;
create function public.modification_request_comment(p_id uuid, p_key uuid, p_text text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); m bigint;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_key is null then raise exception 'التعليق مش مفهوم، جرّب تاني'; end if;
  perform 1 from modreq.requests r where r.id = p_id and (r.created_by = me or modreq.mgr() or modreq.on_item(null, r.id)) for update;
  if not found then raise exception 'الطلب ده مش موجود' using errcode = '42501'; end if;
  if not exists (select 1 from modreq.requests r where r.id = p_id and (r.created_by = me or modreq.mgr() or modreq.on_item(null, r.id))) then raise exception 'الطلب ده مش موجود' using errcode = '42501'; end if;   -- removed while waiting for the lock
  select x.id into m from modreq.messages x where x.client_key = p_key and x.request_id = p_id and x.admin_id = me; if found then return m; end if;   -- sent again
  if btrim(coalesce(p_text, '')) = '' then raise exception 'اكتب كلامك الأول'; end if;
  return modreq.say(null, p_id, me, 'comment', p_text, p_key);
end $$;
-- the conversations of my own requests, or of all of them for whoever reads the whole list already; only requests that have one
create function public.modification_request_talks(p_all boolean default false) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); every boolean := coalesce(p_all, false);
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if every and not modreq.reads_all_requests() then raise exception 'كل الطلبات للمالك والإدارة بس' using errcode = '42501'; end if;
  return jsonb_build_object('decider', modreq.is_decider() is true, 'can_write', not public.ro_is_sup_user(), 'items', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'talk', modreq.talk(null, r.id, me), 'people', modreq.people(null, r.id)))
    from (select x.id from modreq.requests x where every or x.created_by = me order by x.created_at desc limit case when every then 500 else 50 end) r
    where exists (select 1 from modreq.messages m where m.request_id = r.id) or exists (select 1 from modreq.item_people p where p.request_id = r.id and p.removed_at is null)), '[]'::jsonb));
end $$;
-- our side: Claude's comment under a request. Not the reply of the management (status_note), and no state changes.
create function modreq.request_reply(p_number bigint, p_text text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare r uuid; m modreq.messages%rowtype;
begin
  if btrim(coalesce(p_text, '')) = '' then raise exception 'اكتب الرد'; end if;
  select x.id into r from modreq.requests x where x.number = p_number for update; if not found then raise exception 'الطلب رقم % مش موجود', p_number; end if;
  select * into m from modreq.messages x where x.request_id = r order by x.id desc limit 1;
  if m.kind = 'reply' and m.body = btrim(p_text) then return m.id; end if;   -- sent twice
  return modreq.say(null, r, null, 'reply', p_text);
end $$;

-- ---------- the same functions as 20261226120000 + the added person ----------
create or replace function modreq.ask_json(q modreq.questions) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why', q.why, 'choices', to_jsonb(q.choices), 'allow_photo', q.allow_photo, 'status', q.status,
    'created_at', q.created_at, 'answered_at', q.answered_at, 'answer_choice', q.answer_choice, 'answer_text', q.answer_text, 'photo_path', q.photo_path, 'pictures', to_jsonb(q.pictures),
    -- every comment, and for an answer sent by the old call only its latest text (a correction is not shown twice)
    'comments', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'choice', a.choice, 'text', a.body, 'photo_path', a.photo_path) order by a.id) from modreq.question_answers a
      where a.question_id = q.id and (a.kind = 'comment' or a.id = (select max(x.id) from modreq.question_answers x where x.question_id = q.id and x.kind = 'answer'))), '[]'::jsonb),
    -- the conversation under it (never an answer), and what became of the answer: one word, no plan and no reason
    'talk', modreq.talk(q.id, null, q.admin_id), 'people', modreq.people(q.id, null),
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
    'talk', modreq.talk(q.id, null, q.admin_id), 'people', modreq.people(q.id, null),
    'about', (select jsonb_build_object('id', b.id, 'number', b.number, 'body', left(b.body, 300)) from modreq.questions b where b.id = q.about_id),
    'next', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'number', b.number) order by b.number) from modreq.questions b where b.about_id = q.id), '[]'::jsonb),
    'log', coalesce((select jsonb_agg(jsonb_build_object('kind', e.kind, 'at', e.at, 'via', e.detail ->> 'via', 'why', e.detail ->> 'why', 'number', e.detail ->> 'number') order by e.id) from (select * from modreq.question_events x where x.question_id = q.id and x.kind not in ('messaged', 'replied') order by x.id desc limit 100) e), '[]'::jsonb));
end $$;
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.is_decider(), 'pulse', public.claude_questions_pulse(), 'shared', modreq.shared_items(me),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new' and not q.search_only), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null and x.status <> 'new' and not x.search_only order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;
create or replace function public.claude_question_message(p_id uuid, p_key uuid, p_kind text, p_text text) returns bigint language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q modreq.questions%rowtype; m bigint;
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_key is null or p_kind is null or p_kind not in ('ask', 'comment') then raise exception 'الرسالة مش مفهومة، جرّب تاني'; end if;
  select * into q from modreq.questions x where x.id = p_id and not x.search_only and (x.admin_id = me or modreq.is_decider() or modreq.on_item(x.id, null)) for update;
  if not found then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;
  if q.admin_id <> me and not modreq.is_decider() and not modreq.on_item(q.id, null) then raise exception 'السؤال ده مش موجود' using errcode = '42501'; end if;   -- removed while waiting for the lock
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
      union all
      -- «طلب تعديل», and what somebody was added to: the latest message of somebody else, until they write under it
      (select z.at, 'claude_msg:' || z.mid, case when z.added then 'claude_ask' else 'modreq_msg' end, z.id, 'تعليق جديد على ' || z.what || ' رقم ' || z.number from (
          select distinct on (m.request_id, m.question_id) m.id mid, m.at, m.admin_id, coalesce(m.request_id, m.question_id)::text id, case when m.request_id is null then 'السؤال' else 'طلب التعديل' end what,
              coalesce(r.number, q.number) number, modreq.on_item(m.question_id, m.request_id) added, r.created_by = me mine, m.request_id
            from modreq.messages m left join modreq.requests r on r.id = m.request_id left join modreq.questions q on q.id = m.question_id
            where m.at > now() - interval '14 days' and m.admin_id is distinct from me and (m.kind <> 'reply' or r.created_by = me or exists (select 1 from modreq.messages y where y.admin_id = me and y.id < m.id and (y.request_id = m.request_id or y.question_id = m.question_id)))
            order by m.request_id, m.question_id, m.id desc) z
        where (z.added or z.request_id is not null and (z.mine or own or modreq.mgr() and exists (select 1 from modreq.messages y where y.request_id = z.request_id and y.admin_id = me)))
          and not exists (select 1 from modreq.messages y where y.admin_id = me and y.id > z.mid and (y.request_id = z.request_id or z.request_id is null and y.question_id::text = z.id)) order by z.at desc limit 10)
      union all
      (select p.added_at, 'claude_added:' || p.id, 'claude_ask', coalesce(p.question_id, p.request_id)::text, 'المدير ضافك للتعليق على ' || case when p.request_id is null then 'سؤال' else 'طلب تعديل' end
        from modreq.item_people p where p.admin_id = me and p.removed_at is null and p.added_at > now() - interval '14 days' order by p.added_at desc limit 10)
      union all select nine, 'claude_decisions:' || day, 'claude_decisions', '', case when w = 1 then 'فيه سؤال مستنيك' when w = 2 then 'فيه سؤالين مستنيينك' else 'فيه ' || w || case when w <= 10 then ' أسئلة مستنياك' else ' سؤال مستنيك' end end || ' في «الأسئلة والقرارات»' where w > 0) y) x;
  if extra is null then return base; end if;
  return base || jsonb_build_object('notices', (select jsonb_agg(v order by (v->>'at')::timestamptz desc) from jsonb_array_elements(base->'notices' || extra) v), 'unread', coalesce((base->>'unread')::int, 0) + n);
exception when others then return base;
end $$;

-- ---------- rights ----------
-- grant-decision: modreq.on_item
-- grant-decision: modreq.people
-- grant-decision: modreq.signal
-- grant-decision: modreq.message_signal
-- grant-decision: public.claude_people_options
-- grant-decision: public.claude_person_set
-- grant-decision: modreq.shared_items
-- grant-decision: public.claude_shared_file_allowed
-- grant-decision: modreq.reads_all_requests
-- grant-decision: public.modification_request_comment
-- grant-decision: public.modification_request_talks
-- grant-decision: modreq.request_reply
-- grant-decision: modreq.ask_json
-- grant-decision: public.claude_decision_get
-- grant-decision: public.claude_questions
-- grant-decision: public.claude_question_message
-- grant-decision: modreq.ask_inbox_merge
revoke all on function modreq.on_item(uuid, uuid), modreq.people(uuid, uuid), modreq.signal(uuid[]), modreq.message_signal(), modreq.shared_items(uuid), modreq.reads_all_requests(), modreq.request_reply(bigint, text) from public, anon, authenticated, service_role;
revoke all on function public.claude_people_options(), public.claude_person_set(text, uuid, uuid, boolean), public.claude_shared_file_allowed(text, text), public.modification_request_comment(uuid, uuid, text), public.modification_request_talks(boolean) from public, anon, service_role;
grant execute on function public.claude_people_options(), public.claude_person_set(text, uuid, uuid, boolean), public.claude_shared_file_allowed(text, text), public.modification_request_comment(uuid, uuid, text), public.modification_request_talks(boolean) to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.set(p_who text, knd text, p_id uuid, p_admin text, p_on boolean) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, 'select public.claude_person_set($1->>''k'', ($1->>''id'')::uuid, ($1->>''a'')::uuid, ($1->>''on'')::boolean)', jsonb_build_object('k', knd, 'id', p_id, 'a', pg_temp.g(p_admin), 'on', p_on)) $f$;
create function pg_temp.com(p_who text, knd text, p_id uuid, t text, k uuid default gen_random_uuid()) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, case knd when 'request' then 'select to_jsonb(public.modification_request_comment(($1->>''id'')::uuid, ($1->>''k'')::uuid, $1->>''t''))' else 'select to_jsonb(public.claude_question_message(($1->>''id'')::uuid, ($1->>''k'')::uuid, ''comment'', $1->>''t''))' end, jsonb_build_object('id', p_id, 'k', k, 't', t)) $f$;
create function pg_temp.shared(p_who text) returns jsonb language sql as $f$ select coalesce(pg_temp.rpc(p_who, 'select public.claude_questions()')->'shared', '[]'::jsonb) $f$;
create function pg_temp.sees(p_who text, b text, f text) returns boolean language sql as $f$ select pg_temp.rpc(p_who, 'select to_jsonb(count(*)) from storage.objects where bucket_id = $1->>''b'' and name = $1->>''f''', jsonb_build_object('b', b, 'f', f)) = '1' $f$;
create function pg_temp.bell(p_who text, p_type text, p_id text) returns bigint language sql as $f$ select count(*) from jsonb_array_elements(pg_temp.rpc(p_who, 'select public.personal_home_inbox()')->'notices') x where x->>'type' = p_type and x->>'id' = p_id $f$;
do $do$ declare ana text := pg_temp.g('ana'); q uuid; q2 uuid; r uuid; n bigint; rn bigint; v jsonb; v2 jsonb; img text; pic text; doc text; f1 text; f2 text; k uuid := gen_random_uuid(); before text; h text; w text; bad text := ''; top bigint;
begin
  n := modreq.ask(ana::uuid, 'سؤال تجربة للمشاركة؟', '', '{}', true); select id into q from modreq.questions where number = n; select id into q2 from modreq.questions where number = modreq.ask(ana::uuid, 'سؤال تجربة تاني خاص؟');
  pic := 'ask-q/' || ana || '/' || gen_random_uuid() || '.jpg'; img := ana || '/' || gen_random_uuid() || '.png'; doc := 'ask-q/' || ana || '/' || gen_random_uuid() || '.pdf'; f1 := ana || '/' || gen_random_uuid() || '.pdf'; f2 := ana || '/' || gen_random_uuid() || '.pdf';
  insert into storage.objects(bucket_id, name, metadata) values ('modification-requests', pic, '{}'), ('modification-requests', img, '{}'), ('modification-request-files', doc, '{"mimetype":"application/pdf","size":10}'), ('modification-request-files', f1, '{"mimetype":"application/pdf","size":10}'), ('modification-request-files', f2, '{"mimetype":"application/pdf","size":10}');
  update modreq.questions set pictures = array[pic] where id = q; insert into modreq.question_docs values (q, 1, doc, 'ورقة تجربة.pdf', 'application/pdf', 10);
  v := pg_temp.rpc('ana', 'select public.modification_request_submit_files(jsonb_build_object(''body'', ''طلب تجربة للتعليقات والمشاركة'', ''screen'', ''home'', ''image_path'', $1->>''i''), $1->''f'')', jsonb_build_object('i', img, 'f', jsonb_build_array(jsonb_build_object('path', f1, 'name', 'ملف.pdf')))); r := (v->>'id')::uuid; rn := (v->>'number')::bigint;
  v2 := pg_temp.rpc('ana', 'select public.modification_request_submit_files(jsonb_build_object(''body'', ''طلب تجربة تاني خاص بيها''), $1->''f'')', jsonb_build_object('f', jsonb_build_array(jsonb_build_object('path', f2, 'name', 'سر.pdf'))));
  select md5(x::text) into before from modreq.requests x where x.id = r;
  -- comments under a request
  v := pg_temp.com('ana', 'request', r, 'تعليق صاحبة الطلب', k); perform pg_temp.com('ana', 'request', r, 'تعليق صاحبة الطلب', k); perform modreq.request_reply(rn, 'كلود بيسأل: على أنهي موبايل؟'); perform modreq.request_reply(rn, 'كلود بيسأل: على أنهي موبايل؟'); perform pg_temp.com('own', 'request', r, 'تعليق المالك');
  v2 := pg_temp.rpc('ana', 'select public.modification_request_talks()');
  perform pg_temp.say(1, 'a request: its author, Claude and the deciding account in one conversation, each once, in order', v2->'items'->0->'talk' @> '[{"by":"me"},{"by":"claude"},{"by":"owner"}]' and jsonb_array_length(v2->'items'->0->'talk') = 3 and not (v2->>'decider')::boolean, coalesce(v->>'error', v2->>'error'));
  perform pg_temp.say(1, 'the request itself did not change: state, reply, follow-up, dates', (select md5(x::text) = before from modreq.requests x where x.id = r) and not exists (select 1 from modreq.followups x where x.request_id = r) and (select count(*) from modreq.status_log x where x.request_id = r) = 1);
  perform pg_temp.say(1, 'a manager who reads all requests may comment; another employee and the read-only supervisor may not', not (pg_temp.com('mgr', 'request', r, 'تعليق المدير') ? 'error') and pg_temp.com('ben', 'request', r, 'x')->>'code' = '42501' and pg_temp.com('sup', 'request', r, 'x') ? 'error' and pg_temp.rpc('ben', 'select public.modification_request_talks(true)')->>'code' = '42501');
  -- who adds
  foreach w in array array['ana', 'ben', 'mgr', 'sup'] loop if pg_temp.set(w, 'request', r, 'ben', true)->>'code' is distinct from '42501' or pg_temp.rpc(w, 'select public.claude_people_options()')->>'code' is distinct from '42501' then bad := bad || w; end if; end loop;
  perform pg_temp.say(2, 'only the deciding account adds a person or reads the names to choose from', bad = '' and jsonb_array_length(pg_temp.rpc('own', 'select public.claude_people_options()')) >= 4, bad);
  perform pg_temp.say(2, 'before: the other person has nothing: no item, no file', pg_temp.shared('ben') = '[]' and not pg_temp.sees('ben', 'modification-requests', pic) and not pg_temp.sees('ben', 'modification-requests', img) and not pg_temp.sees('ben', 'modification-request-files', f1) and pg_temp.com('ben', 'question', q, 'x')->>'code' = '42501');
  select x.n into top from public.claude_ask_signals x where x.recipient_admin_id = pg_temp.g('ben')::uuid;
  v := pg_temp.set('own', 'question', q, 'ben', true); perform pg_temp.set('own', 'question', q, 'ben', true); perform pg_temp.set('own', 'request', r, 'ben', true);
  perform pg_temp.say(3, 'added once, his page is told, and it is in the log', jsonb_array_length(v) = 1 and (select x.n from public.claude_ask_signals x where x.recipient_admin_id = pg_temp.g('ben')::uuid) > coalesce(top, 0) and (select count(*) from modreq.question_events e where e.kind = 'person_added' and (e.question_id = q or e.request_id = r)) = 2, v->>'error');
  perform pg_temp.say(3, 'the person asked cannot be added to her own question; a read-only account that is added reads it and still writes nothing', pg_temp.set('own', 'question', q, 'ana', true) ? 'error' and not (pg_temp.set('own', 'question', q, 'sup', true) ? 'error') and pg_temp.shared('sup')->0->>'can' = 'false' and pg_temp.shared('ben')->0->>'can' = 'true' and pg_temp.com('sup', 'question', q, 'x') ? 'error' and jsonb_array_length(pg_temp.set('own', 'question', q, 'sup', false)) = 1);
  -- an answer and a plan, then what the added person reads
  perform pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, ''رد صاحبة السؤال'')', jsonb_build_object('id', q)); perform pg_temp.rpc('ana', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', q));
  perform modreq.plan(n, (select last_answer_id from modreq.questions where id = q), true, 'خطة سرية للتجربة'); v := pg_temp.rpc('own', 'select public.claude_decision_get(($1->>''id'')::uuid)', jsonb_build_object('id', q)); h := v->>'hash';
  perform pg_temp.rpc('own', 'select public.claude_decision_set(($1->>''id'')::uuid, ''reject'', ($1->>''a'')::bigint, $1->>''h'', ''سبب سري للتجربة'')', jsonb_build_object('id', q, 'a', v->'answer_id', 'h', h));
  v2 := pg_temp.shared('ben');
  perform pg_temp.say(4, 'he reads the two items with the answer, the conversation and the attachments, and nothing else', jsonb_array_length(v2) = 2 and v2::text like '%رد صاحبة السؤال%' and v2::text like '%تعليق المالك%' and v2::text like '%ورقة تجربة%' and v2::text not like '%خاص%' and v2::text not like '%سر.pdf%');
  perform pg_temp.say(4, 'never the plan, the decision or its reason; and he is not among those asked', v2::text not like '%سري%' and v2::text not like '%hash%' and v2::text not like '%rejected%' and jsonb_array_length(pg_temp.rpc('ben', 'select public.claude_questions()')->'open') = 0 and jsonb_array_length(pg_temp.rpc('ben', 'select public.claude_questions()')->'answered') = 0);
  perform pg_temp.say(5, 'files: exactly those of the two items, in the right bucket', pg_temp.sees('ben', 'modification-requests', pic) and pg_temp.sees('ben', 'modification-requests', img) and pg_temp.sees('ben', 'modification-request-files', doc) and pg_temp.sees('ben', 'modification-request-files', f1) and not pg_temp.sees('ben', 'modification-request-files', f2)
    and not pg_temp.sees('cat', 'modification-requests', pic) and not pg_temp.sees('cat', 'modification-requests', img) and not pg_temp.sees('cat', 'modification-request-files', f1) and pg_temp.rpc('ben', 'select to_jsonb(public.claude_shared_file_allowed(''modification-requests'', $1->>''f''))', jsonb_build_object('f', f1)) = 'false');
  v := pg_temp.com('ben', 'question', q, 'تعليق الشخص المضاف'); perform pg_temp.com('ben', 'request', r, 'تعليق المضاف على الطلب');
  perform pg_temp.say(6, 'he comments; his comment changes no state and no hash', not (v ? 'error') and (select decision = 'rejected' and decision_hash = h and modreq.q_hash(x) = h from modreq.questions x where x.id = q) and pg_temp.rpc('own', 'select public.claude_decision_get(($1->>''id'')::uuid)', jsonb_build_object('id', q))->'talk'->-1->>'name' = 'تجربة ben', v->>'error');
  perform pg_temp.say(6, 'he cannot answer, finish, ask Claude, decide, read the full item, or change a request', pg_temp.rpc('ben', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, ''x'')', jsonb_build_object('id', q)) ? 'error' and pg_temp.rpc('ben', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', q)) ? 'error'
    and pg_temp.rpc('ben', 'select to_jsonb(public.claude_question_message(($1->>''id'')::uuid, gen_random_uuid(), ''ask'', ''x''))', jsonb_build_object('id', q)) ? 'error' and pg_temp.rpc('ben', 'select public.claude_decision_get(($1->>''id'')::uuid)', jsonb_build_object('id', q))->>'code' = '42501' and pg_temp.rpc('ben', 'select public.modification_request_set_status(($1->>''id'')::uuid, ''done'')', jsonb_build_object('id', r))->>'code' = '42501');
  -- the bell, without the text
  perform pg_temp.say(7, 'the bell: the author of the request and the deciding account hear of his comment, he does not hear of his own', pg_temp.bell('ana', 'modreq_msg', r::text) = 1 and pg_temp.bell('own', 'modreq_msg', r::text) = 1 and pg_temp.bell('ben', 'modreq_msg', r::text) = 0 and pg_temp.bell('mgr', 'modreq_msg', r::text) = 1 and pg_temp.bell('cat', 'modreq_msg', r::text) = 0
    and pg_temp.rpc('own', 'select public.personal_home_inbox()')::text not like '%تعليق المضاف%');
  perform modreq.request_reply(rn, 'رد كلود على المضاف');
  perform pg_temp.say(7, 'a later message reaches the added person, beside the line that he was added', pg_temp.bell('ben', 'claude_ask', r::text) = 2 and pg_temp.bell('ben', 'claude_ask', q::text) = 1);
  -- removed
  v := pg_temp.set('own', 'request', r, 'ben', false); perform pg_temp.set('own', 'question', q, 'ben', false); perform pg_temp.set('own', 'question', q, 'ben', false);
  perform pg_temp.say(8, 'removed: the items, the files, the comments and the bell stop at once', v = '[]' and pg_temp.shared('ben') = '[]' and not pg_temp.sees('ben', 'modification-requests', pic) and not pg_temp.sees('ben', 'modification-requests', img) and not pg_temp.sees('ben', 'modification-request-files', doc) and not pg_temp.sees('ben', 'modification-request-files', f1)
    and pg_temp.com('ben', 'question', q, 'x')->>'code' = '42501' and pg_temp.com('ben', 'request', r, 'x')->>'code' = '42501' and pg_temp.bell('ben', 'claude_ask', r::text) = 0, v->>'error');
  perform pg_temp.say(8, 'what he wrote stays with his name; the log has the removal', pg_temp.rpc('ana', 'select public.modification_request_talks()')::text like '%تعليق المضاف على الطلب%' and pg_temp.rpc('ana', 'select public.modification_request_talks()')::text like '%تجربة ben%' and (select count(*) from modreq.question_events e where e.kind = 'person_removed' and e.detail->>'person' = pg_temp.g('ben') and (e.question_id = q or e.request_id = r)) = 2 and (select count(*) from modreq.item_people p where p.admin_id = pg_temp.g('ben')::uuid) = 2);
  perform pg_temp.say(9, 'rights: signed-in users only; the table and our side''s call are closed', not exists (select 1 from unnest(array['anon', 'service_role']) x, unnest(array['public.claude_person_set(text,uuid,uuid,boolean)', 'public.modification_request_comment(uuid,uuid,text)', 'public.modification_request_talks(boolean)', 'public.claude_people_options()']) y where has_function_privilege(x, y, 'execute'))
    and not has_function_privilege('authenticated', 'modreq.request_reply(bigint,text)', 'execute') and not has_table_privilege('authenticated', 'modreq.item_people', 'select') and (select relrowsecurity from pg_class where oid = 'modreq.item_people'::regclass));
end $do$;
do $$ begin perform set_config('swnw.item_people_drop', 'yes', true); end $$;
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
do $do$ begin
  perform pg_temp.say(10, 'the rollback file puts the functions and rights back; the comments stay', not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
      from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a)
    and (select count(*) from modreq.messages m where m.admin_id = pg_temp.g('ben')::uuid) = 2);
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
