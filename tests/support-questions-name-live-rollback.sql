-- LIVE dry-run of 20261227200000_support_questions_name. ONE transaction ending in ROLLBACK, run as postgres AFTER 20261226130000 and BEFORE this migration: nothing is kept, nobody is asked or told anything.
-- THROWAWAY accounts (@invalid.test) and invented texts only; no real question or account is read out. Output: ONE table, FAILURES FIRST. Expect 9 rows, all PASS.
-- tests/support-questions-name-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint name_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table dry(step text, ok boolean, actual text) on commit drop;
create temp table who(k text primary key, id uuid, u uuid) on commit drop;
create function pg_temp.now_defs() returns table(sig text, d text, a text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') || ' ' || p.proowner::regrole || ' ' || p.prosecdef || ' ' || coalesce(p.proconfig::text, '')
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or s.nspname = 'public' and (p.proname like 'claude\_%' or p.proname like 'personal\_home%')) $f$;
create temp table defs on commit drop as select * from pg_temp.now_defs();
create function pg_temp.g(p_k text) returns uuid language sql as $f$ select id from who where k = p_k $f$;
create function pg_temp.say(what text, good boolean, more text default null) returns void language sql as $f$ insert into dry values (what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.rpc(p_who text, p_sql text) returns text language plpgsql as $f$
declare v text; home text := current_user; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from who where k = p_who), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', coalesce((select u::text from who where k = p_who), ''), true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then v := 'E: ' || sqlerrm; end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- the bell's lines about one question
create function pg_temp.bell(p_who text, p_q uuid) returns text language sql as $f$ select string_agg(x ->> 'message', ' | ') from jsonb_array_elements(pg_temp.rpc(p_who, 'select public.personal_home_inbox()')::jsonb -> 'notices') x where x ->> 'id' = p_q::text $f$;
do $pre$ declare k text; v_u uuid; v_i uuid; begin
  foreach k in array array['ana:reception', 'own:super_admin'] loop
    v_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (v_u, 'authenticated', 'authenticated', 'sn-' || left(v_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (v_u, 'sn-' || left(v_u::text, 8) || '@invalid.test', 'تجربة ' || split_part(k, ':', 1), split_part(k, ':', 2), true) returning id into v_i;
    insert into who values (split_part(k, ':', 1), v_i, v_u);
  end loop;
  perform modreq.set_decider(pg_temp.g('own'));   -- undone with the rest
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_inbox_merge(jsonb)', '1d5d90e958edcfa4451cdd42539cd8dd', 'ca1899658af9f65425fdf6fe1c56da63',
      array['تذكير: كلود مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «كلود بيسألك»', 'كلود رد عليك تحت السؤال رقم '],
      array['تذكير: الدعم الفني مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «أسئلة الدعم الفني»', 'الدعم الفني رد عليك تحت السؤال رقم ']),
    ('modreq.plan(bigint,bigint,boolean,text,text)', '534944ede846548e14430ae29774cd78', '18d1efd8410b30ccbc5ef3ae5cb863aa',
      array['اكتب كلود هيعمل إيه'],
      array['اكتب الدعم الفني هيعمل إيه']),
    ('public.claude_decision_undo(uuid)', '21bb96df5db132f5dbca47c18a5a77ff', 'df57e55e024c9daad2c9ae8fb0ac904e',
      array['كلود بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'],
      array['الدعم الفني بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'])) v(sig, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h = r.became then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if h is distinct from r.was then raise exception 'الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجملة رقم % في % مش موجودة مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    execute d;
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.sig::regprocedure) is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع', r.sig; end if;
  end loop;
end $p$;

notify pgrst, 'reload schema';
-- <<< body <<<
do $do$ declare n bigint; q uuid; q2 uuid; s text; k bigint; v jsonb;
begin
  perform pg_temp.say('three functions changed and no other, with the same rights, owner and settings', (select count(*) = 3 and bool_and(b.a = c.a) and string_agg(split_part(replace(b.sig, 'public.', ''), '(', 1), ' ' order by split_part(replace(b.sig, 'public.', ''), '(', 1)) = 'claude_decision_undo modreq.ask_inbox_merge modreq.plan' from defs b join pg_temp.now_defs() c using (sig) where b.d <> c.d)
    and not exists (select 1 from defs b full join pg_temp.now_defs() c using (sig) where b.sig is null or c.sig is null or b.a <> c.a));
  perform pg_temp.say('no function of the questions says the old name', not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or s.nspname = 'public' and p.proname like 'claude\_%question%' or p.proname like 'claude\_decision%') and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') like '%كلود%'));
  n := modreq.ask(pg_temp.g('ana'), 'سؤال تجربة'); update modreq.questions set remind_at = now() - interval '1 minute' where number = n returning id into q;
  s := pg_temp.bell('ana', q); perform pg_temp.say('the reminder in the bell', s = 'تذكير: الدعم الفني مستني ردك على سؤال', s);
  perform pg_temp.rpc('ana', format('select public.claude_question_message(%L, gen_random_uuid(), ''ask'', ''استفسار تجربة'')', q)); perform modreq.ask_reply(n, 'توضيح تجربة');
  s := pg_temp.bell('ana', q); perform pg_temp.say('a reply under the question', s like '%الدعم الفني رد عليك تحت السؤال رقم ' || n || '%' and s not like '%كلود%', s);
  perform pg_temp.rpc('ana', format('select public.claude_question_comment(%L, gen_random_uuid(), null, ''رد تجربة'')', q)); perform pg_temp.rpc('ana', format('select public.claude_question_done(%L)', q));
  select last_answer_id into k from modreq.questions where id = q;
  begin perform modreq.plan(n, k, true, ''); s := 'accepted'; exception when others then s := sqlerrm; end;
  perform pg_temp.say('a plan without its text is still refused, in the new words', s = 'اكتب الدعم الفني هيعمل إيه', s);
  perform modreq.plan(n, k, true, 'تنفيذ تجربة'); v := pg_temp.rpc('own', format('select public.claude_decision_get(%L)', q))::jsonb;
  perform pg_temp.rpc('own', format('select public.claude_decision_set(%L, ''approve'', %s, %L)', q, v ->> 'answer_id', v ->> 'hash')); perform modreq.begin_work(n);
  s := pg_temp.rpc('own', format('select public.claude_decision_undo(%L)', q)); perform pg_temp.say('taking an approval back after the work began is still refused, in the new words', s = 'E: الدعم الفني بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.', s);
  n := modreq.ask(pg_temp.g('ana'), 'سؤال تجربة تاني'); select id into q2 from modreq.questions where number = n;
  perform pg_temp.rpc('ana', format('select public.claude_question_comment(%L, gen_random_uuid(), null, ''رد تجربة'')', q2)); perform pg_temp.rpc('ana', format('select public.claude_question_done(%L)', q2));
  v := pg_temp.rpc('own', format('select public.claude_decision_get(%L)', q2))::jsonb;
  if v ->> 'state' = 'review' then perform modreq.plan(n, (select last_answer_id from modreq.questions where id = q2), true, 'تنفيذ تجربة'); v := pg_temp.rpc('own', format('select public.claude_decision_get(%L)', q2))::jsonb; end if;
  perform pg_temp.rpc('own', format('select public.claude_decision_set(%L, ''ask'', %s, %L, ''سؤال تاني تجربة'')', q2, v ->> 'answer_id', v ->> 'hash'));
  s := pg_temp.bell('ana', q2); perform pg_temp.say('the owner''s second question', s like '%فيه سؤال تاني تحت ردك في «أسئلة الدعم الفني»%' and s not like '%كلود%', s);
  s := pg_temp.rpc('ana', format('select public.claude_decision_undo(%L)', q)); perform pg_temp.say('an employee is still refused', s like 'E: %' and s not like '%بدأ التنفيذ%', s);
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_inbox_merge(jsonb)', 'ca1899658af9f65425fdf6fe1c56da63', '1d5d90e958edcfa4451cdd42539cd8dd',
      array['تذكير: الدعم الفني مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «أسئلة الدعم الفني»', 'الدعم الفني رد عليك تحت السؤال رقم '],
      array['تذكير: كلود مستني ردك على سؤال', 'فيه سؤال تاني تحت ردك في «كلود بيسألك»', 'كلود رد عليك تحت السؤال رقم ']),
    ('modreq.plan(bigint,bigint,boolean,text,text)', '18d1efd8410b30ccbc5ef3ae5cb863aa', '534944ede846548e14430ae29774cd78',
      array['اكتب الدعم الفني هيعمل إيه'],
      array['اكتب كلود هيعمل إيه']),
    ('public.claude_decision_undo(uuid)', 'df57e55e024c9daad2c9ae8fb0ac904e', '21bb96df5db132f5dbca47c18a5a77ff',
      array['الدعم الفني بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'],
      array['كلود بدأ التنفيذ. لو عايز تغيّر، اكتبله في الشات.'])) v(sig, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الملف مش مطبق، أو الدالة % اتغيّرت بعده (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجملة رقم % في % مش موجودة مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    execute d;
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.sig::regprocedure) is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع', r.sig; end if;
  end loop;
end $p$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into dry select 'after the rollback file: every function as before, with the same rights', not exists (select 1 from defs b full join pg_temp.now_defs() c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a), null;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok, step;
rollback;
