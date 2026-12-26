-- LIVE dry-run of 20261226100000_claude_asks_long_answers — ONE transaction ending in ROLLBACK: nobody is asked anything.
-- As postgres, BEFORE this migration (after 20261226070000 and 080000). THROWAWAY staff only (@invalid.test), invented questions; no real question is read or printed. Expect 8 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table ca_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table ca_ctx(k text primary key, v text) on commit drop;
create temp table ca_defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') a
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'modreq' or p.proname like 'claude\_%' or p.proname like 'modification\_request%' or p.proname like 'personal\_home%';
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
  if to_regprocedure('public.claude_question_done(uuid)') is null then raise exception 'طبّق 20261226070000 الأول'; end if;
  if exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_answer_text_check' and pg_get_constraintdef(oid) like '%20000%') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table modreq.questions drop constraint questions_answer_text_check;
alter table modreq.questions add constraint questions_answer_text_check check (length(answer_text) <= 20000);

do $p$ declare f text; d text; a text := 'length(t) > 1000'; b text := 'length(t) > 20000'; am text := 'الرد طويل (1000 حرف بالكتير)'; bm text := 'الرد طويل (20000 حرف بالكتير)'; begin
  foreach f in array array['public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if f like '%comment%' then am := replace(am, 'الرد طويل', 'التعليق طويل'); bm := replace(bm, 'الرد طويل', 'التعليق طويل'); end if;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or position(am in d) = 0 then raise exception 'الدالة % مش زي المتوقع', f; end if;
    execute replace(replace(d, a, b), am, bm);
  end loop;
end $p$;

notify pgrst, 'reload schema';
-- <<< body <<<
do $do$ declare ana text := pg_temp.g('ana'); qid text; oid_ text; v jsonb; long text := repeat('توضيح كامل ', 1364); too text := repeat('س', 20001); n bigint;
begin
  long := left(long, 15000);
  n := modreq.ask(ana::uuid, 'سؤال تجربة للرد الطويل؟'); select q.id::text into qid from modreq.questions q where q.number = n;
  n := modreq.ask(ana::uuid, 'سؤال تجربة للنداء القديم؟'); select q.id::text into oid_ from modreq.questions q where q.number = n;
  v := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, $1->>''t'')', jsonb_build_object('id', qid, 't', long));
  perform pg_temp.say(1, 'a 15,000-letter Arabic comment is saved and read back whole', v->'comments'->0->>'text' = btrim(long) and v->>'answer_text' = btrim(long)
    and (select a.body from modreq.question_answers a where a.question_id = qid::uuid) = btrim(long) and length(btrim(long)) > 14900, v->>'error');
  v := pg_temp.rpc('ana', 'select public.claude_questions()');
  perform pg_temp.say(1, 'the window reads it whole', exists (select 1 from jsonb_array_elements(v->'open') x where x->>'id' = qid and x->'comments'->0->>'text' = btrim(long)), v->>'error');
  v := pg_temp.rpc('ana', 'select public.claude_question_comment(($1->>''id'')::uuid, gen_random_uuid(), null, $1->>''t'')', jsonb_build_object('id', qid, 't', too));
  perform pg_temp.say(2, '20,001 letters: refused, nothing saved', v->>'error' like 'التعليق طويل (20000%' and (select count(*) from modreq.question_answers a where a.question_id = qid::uuid) = 1, v->>'error');
  v := pg_temp.ans('ana', oid_, null, long);
  perform pg_temp.say(3, 'the old call takes the long answer too', v->>'answer_text' = btrim(long), v->>'error');
  v := pg_temp.ans('ana', oid_, null, too);
  perform pg_temp.say(3, 'and refuses 20,001', v->>'error' like 'الرد طويل (20000%', v->>'error');
  v := pg_temp.rpc('ana', 'select public.claude_question_done(($1->>''id'')::uuid)', jsonb_build_object('id', qid));
  perform pg_temp.say(4, '«خلصت» works on a question with a long comment', v->>'status' = 'answered', v->>'error');
  perform pg_temp.say(5, 'rights unchanged', not exists (select 1 from ca_defs b join pg_proc p on p.oid::regprocedure::text = b.sig where b.a is distinct from coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '')));
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_answer_text_check' and pg_get_constraintdef(oid) like '%20000%') then raise exception 'الملف مش مطبق'; end if;
end $$;
do $p$ declare f text; d text; a text := 'length(t) > 20000'; b text := 'length(t) > 1000'; am text := 'الرد طويل (20000 حرف بالكتير)'; bm text := 'الرد طويل (1000 حرف بالكتير)'; begin
  foreach f in array array['public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)'] loop
    d := pg_get_functiondef(f::regprocedure);
    if f like '%comment%' then am := replace(am, 'الرد طويل', 'التعليق طويل'); bm := replace(bm, 'الرد طويل', 'التعليق طويل'); end if;
    if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or position(am in d) = 0 then raise exception 'الدالة % مش زي المتوقع', f; end if;
    execute replace(replace(d, a, b), am, bm);
  end loop;
end $p$;
-- saved long answers stay; while one exists the column keeps its wider guard (else «خلصت» on that question would fail)
do $$ begin
  if not exists (select 1 from modreq.questions where length(answer_text) > 1000) then
    alter table modreq.questions drop constraint questions_answer_text_check;
    alter table modreq.questions add constraint questions_answer_text_check check (length(answer_text) <= 1000);
  end if;
end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts the functions back; the long texts stay', not exists (select 1 from ca_defs b where b.d is distinct from md5(pg_get_functiondef(to_regprocedure(b.sig))))
    and (select count(*) from modreq.questions where admin_id = pg_temp.g('ana')::uuid and length(answer_text) > 1000) = 2);
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
