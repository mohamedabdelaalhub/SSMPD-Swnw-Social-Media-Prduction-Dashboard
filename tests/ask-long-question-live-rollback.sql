-- LIVE dry-run of 20261229800000_ask_long_question: ONE transaction ending in ROLLBACK, nobody is asked anything. THROWAWAY person (@invalid.test), invented texts; no real question is read or printed. Expect 9 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table lq_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table lq_ctx(id uuid, u uuid) on commit drop;
create temp table lq_defs on commit drop as select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'claude\_%');
create temp table lq_was on commit drop as select count(*) n, md5(coalesce(string_agg(md5(q::text), '' order by q.id), '')) h from modreq.questions q;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into lq_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.try(p_len int) returns text language plpgsql as $f$ declare r bigint; begin
  r := modreq.ask(p_admin => (select id from lq_ctx), p_body => repeat('س', p_len), p_choices => array['نعم', 'لا']); return 'ok:' || r; exception when others then return 'no: ' || sqlerrm; end $f$;
do $pre$ declare u uuid := gen_random_uuid(); i uuid; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'lq-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'lq-' || left(u::text, 8) || '@invalid.test', 'تجربة', 'reception', true) returning id into i;
  insert into lq_ctx values (i, u);
end $pre$;
select pg_temp.say(1, 'before: 500 letters pass, 501 are refused', pg_temp.try(500) like 'ok:%' and pg_temp.try(501) like 'no:%');
-- >>> body >>>
set local lock_timeout = '3s';
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_body_check';
  if d like '%20000%' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if d is null or d not like '%500%' then raise exception 'حد نص السؤال مش زي المتوقع'; end if;
end $$;
alter table modreq.questions drop constraint questions_body_check;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) between 3 and 20000);
notify pgrst, 'reload schema';
-- <<< body <<<
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_body_check' and pg_get_constraintdef(oid) like '%20000%') then raise exception 'الملف مش مطبق'; end if;
end $$;
do $$ declare n int; begin
  select count(*) into n from modreq.questions where source = 'ask' and length(btrim(body)) > 500;
  -- an open long question could not be answered under the old check (every change of a row is checked): stop instead of locking it
  if n > 0 then raise exception 'فيه % سؤال أطول من 500 حرف: الرجوع يقفل الرد عليهم', n; end if;
end $$;
alter table modreq.questions drop constraint questions_body_check;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) >= 3 and (length(btrim(body)) <= 500 or source <> 'ask'));
notify pgrst, 'reload schema';
-- <<< rollback <<<
select pg_temp.say(9, 'the way back: 500 pass, 501 are refused', pg_temp.try(500) like 'ok:%' and pg_temp.try(501) like 'no:%');
-- and forward again
set local lock_timeout = '3s';
do $$ declare d text; begin
  select pg_get_constraintdef(oid) into d from pg_constraint where conrelid = 'modreq.questions'::regclass and conname = 'questions_body_check';
  if d like '%20000%' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if d is null or d not like '%500%' then raise exception 'حد نص السؤال مش زي المتوقع'; end if;
end $$;
alter table modreq.questions drop constraint questions_body_check;
alter table modreq.questions add constraint questions_body_check check (length(btrim(body)) between 3 and 20000);
notify pgrst, 'reload schema';
select pg_temp.say(2, 'after: 501 and 2,000 letters pass', pg_temp.try(501) like 'ok:%' and pg_temp.try(2000) like 'ok:%');
select pg_temp.say(3, 'the technical bound: 20,000 pass, 20,001 are refused', pg_temp.try(20000) like 'ok:%' and pg_temp.try(20001) like 'no:%');
select pg_temp.say(4, 'two letters are still refused', pg_temp.try(2) like 'no:%');
do $t$ declare j jsonb; b text; qid uuid; begin
  select id into qid from modreq.questions where admin_id = (select id from lq_ctx) and length(body) = 20000;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from lq_ctx), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (select u from lq_ctx)::text, true);
  j := public.claude_questions();
  select x ->> 'body' into b from jsonb_array_elements(j -> 'open') x where x ->> 'id' = qid::text;
  perform pg_temp.say(5, 'the person reads the whole text, nothing cut', length(b) = 20000, length(b)::text);
  perform public.claude_question_answer(qid, 'نعم', '', null);
  perform pg_temp.say(6, 'and can answer it', (select answer_choice = 'نعم' from modreq.questions where id = qid));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
exception when others then perform pg_temp.say(5, 'reading and answering', false, sqlerrm); end $t$;
select pg_temp.say(7, 'saved questions are the same', (select n = (select count(*) from modreq.questions q where q.admin_id <> (select id from lq_ctx)) and h = (select md5(coalesce(string_agg(md5(q::text), '' order by q.id), '')) from modreq.questions q where q.admin_id <> (select id from lq_ctx)) from lq_was));
select pg_temp.say(8, 'no function changed', not exists (select 1 from lq_defs x full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'claude\_%')) y using (sig) where x.d is distinct from y.d));
select n, chk, ok, detail from lq_out order by n;
rollback;
