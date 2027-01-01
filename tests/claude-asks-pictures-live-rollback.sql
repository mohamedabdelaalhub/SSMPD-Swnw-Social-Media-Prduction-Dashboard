-- LIVE dry-run of 20261224370000_claude_asks_pictures — ONE transaction ending in ROLLBACK: nobody is asked anything and no file is uploaded (only rows of storage.objects that are
-- undone). As postgres, after 20261224310000 is applied. THROWAWAY staff only (@invalid.test), invented questions; no real question is read or printed.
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
do $do$ declare a bigint; b bigint; c bigint; v jsonb; ana text := pg_temp.g('ana'); ben text := pg_temp.g('ben'); p1 text; p2 text; p3 text; px text; n0 bigint; ok1 boolean := false; ok2 boolean := false; ok3 boolean := false; ok4 boolean := false; m text; begin
  p1 := 'ask-q/' || ana || '/' || gen_random_uuid() || '.png'; p2 := 'ask-q/' || ana || '/' || gen_random_uuid() || '.jpg'; p3 := 'ask-q/' || ana || '/' || gen_random_uuid() || '.png'; px := 'ask-q/' || ben || '/' || gen_random_uuid() || '.png';
  begin perform modreq.ask(ana::uuid, 'سؤال تجربة بصورة ناقصة؟', '', '{}', false, array[p1]); exception when others then ok1 := sqlerrm like 'الصورة ما اترفعتش%'; end;
  perform pg_temp.say(1, 'a picture that is not uploaded yet: refused, no question appears', ok1 and not exists (select 1 from modreq.questions where admin_id = ana::uuid));
  insert into storage.objects(bucket_id, name) values ('modification-requests', p1), ('modification-requests', p2), ('modification-requests', p3), ('modification-requests', px);
  perform pg_temp.say(1, 'an uploaded picture without a question opens for nobody', (select bool_and(pg_temp.rpc(k, 'select to_jsonb(count(*)) from storage.objects where name like ''ask-q/%''')::text = '0') from unnest(array['ana', 'ben', 'gm', 'own', 'sup']) k));
  a := modreq.ask(ana::uuid, 'رأيك في الشاشة التجربة دي؟', '', array['حلوة', 'محتاجة تعديل'], false, array[p1, p2]); v := pg_temp.rpc('ana', 'select public.claude_questions()');
  perform pg_temp.say(2, 'the question comes with its pictures, in order, and tells its person once', v->'open'->0->'pictures' = to_jsonb(array[p1, p2]) and v->'open'->0->'about' = 'null'::jsonb and v->>'pulse' = '1', v->>'error');
  perform pg_temp.say(2, 'only the person asked and the super admin open them; the picture no question carries stays closed', pg_temp.rpc('ana', 'select to_jsonb(count(*)) from storage.objects where name like ''ask-q/%''')::text = '2' and pg_temp.rpc('own', 'select to_jsonb(count(*)) from storage.objects where name like ''ask-q/' || ana || '%''')::text = '2'
    and (select bool_and(pg_temp.rpc(k, 'select to_jsonb(count(*)) from storage.objects where name like ''ask-q/%''')::text = '0') from unnest(array['ben', 'gm', 'sup']) k));
  perform pg_temp.say(2, 'no browser writes in ask-q/, not even the owner', (select bool_and(pg_temp.rpc(k, 'with x as (insert into storage.objects(bucket_id, name) values (''modification-requests'', ''ask-q/' || pg_temp.g(k) || '/' || gen_random_uuid() || '.png'') returning 1) select to_jsonb(count(*)) from x')->>'code' = '42501') from unnest(array['ana', 'own', 'sup']) k));
  v := pg_temp.rpc('own', 'select public.claude_questions_all()');
  perform pg_temp.say(3, 'the owner''s list carries the pictures', exists (select 1 from jsonb_array_elements(v->'items') x where (x->>'number')::bigint = a and x->'pictures' = to_jsonb(array[p1, p2])), v->>'error');
  perform pg_temp.say(3, 'sent twice: one question; the same words with another picture: refused', modreq.ask(ana::uuid, 'رأيك في الشاشة التجربة دي؟', '', array['حلوة', 'محتاجة تعديل'], false, array[p1, p2]) = a);
  begin perform modreq.ask(ana::uuid, 'رأيك في الشاشة التجربة دي؟', '', '{}', false, array[p3]); exception when others then ok2 := sqlerrm like 'نفس السؤال%'; end;
  begin perform modreq.ask(ana::uuid, 'صورة حد تاني؟', '', '{}', false, array[px]); exception when others then ok3 := sqlerrm like 'الصورة ما اترفعتش%'; end;
  begin perform modreq.ask(ana::uuid, 'سؤال قبل الرد؟', '', '{}', false, '{}', a); exception when others then ok4 := sqlerrm like 'السؤال القديم%'; end;
  perform pg_temp.say(3, 'refused: other pictures while it waits, another person''s folder, following a question that has no answer yet', ok2 and ok3 and ok4);
  v := pg_temp.ans('ana', (select id::text from modreq.questions where number = a), 'محتاجة تعديل', 'الزرار صغير'); b := modreq.ask(ana::uuid, 'كده أحسن؟', '', array['أيوه', 'لأ'], false, array[p3], a); v := pg_temp.rpc('ana', 'select public.claude_questions()');
  perform pg_temp.say(4, 'the next question follows an answered one: its words and the answer', v->'open'->0->'about' = jsonb_build_object('number', a, 'body', 'رأيك في الشاشة التجربة دي؟', 'answer', 'محتاجة تعديل — الزرار صغير') and v->'open'->0->'pictures' = to_jsonb(array[p3]), v->>'error');
  ok1 := false; begin perform modreq.ask(ben::uuid, 'سؤال عن رد حد تاني؟', '', '{}', false, '{}', a); exception when others then ok1 := sqlerrm like 'السؤال القديم%'; end;
  c := modreq.ask(ben::uuid, 'سؤال عادي تجربة؟', '', array['أيوه', 'لأ'], false); v := pg_temp.rpc('ben', 'select public.claude_questions()');
  perform pg_temp.say(4, 'another person''s answer never travels; the old call with 5 arguments works', ok1 and c > b and v->'open'->0->'pictures' = '[]'::jsonb and v->'open'->0->'about' = 'null'::jsonb);
  perform pg_temp.say(5, 'rights: no browser role and not the service role can ask', not exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) r where has_function_privilege(r, 'modreq.ask(uuid, text, text, text[], boolean, text[], bigint)', 'execute') or has_function_privilege(r, 'modreq.ask_json(modreq.questions)', 'execute'))
    and not has_function_privilege('anon', 'public.claude_question_picture_allowed(text)', 'execute') and pg_temp.rpc('ana', 'select to_jsonb(modreq.ask(public.my_admin_id(), ''سؤال''))')->>'code' = '42501');
end $do$;
do $$ begin perform set_config('swnw.claude_asks_pictures_drop', 'yes', true); end $$;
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
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts everything back: same functions, same rights, the questions and answers stay', (select count(*) from modreq.questions where admin_id in (pg_temp.g('ana')::uuid, pg_temp.g('ben')::uuid)) = 3 and not exists (select 1 from pg_policies where policyname = 'claude_question_picture_select')
    and not exists (select 1 from pg_attribute where attrelid = 'modreq.questions'::regclass and attname in ('pictures', 'about_id') and not attisdropped)
    and not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('modreq', 'public') and p.prokind = 'f') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
