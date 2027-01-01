-- LIVE dry-run of 20261229600000_support_typing. ONE transaction ending in ROLLBACK, run as postgres AFTER 20261226130000 and BEFORE this migration: nothing is kept, nobody is asked or told anything.
-- THROWAWAY accounts (@invalid.test) and invented texts only; no real question or request is read out. Output: ONE table, FAILURES FIRST. Expect 14 rows, all PASS.
-- tests/support-typing-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint typing_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table dry(n int generated always as identity, step text, ok boolean, actual text) on commit drop;
create temp table who(k text primary key, id uuid, u uuid) on commit drop;
create function pg_temp.now_defs() returns table(sig text, d text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where p.prokind = 'f' and (s.nspname = 'modreq' or s.nspname = 'public' and (p.proname like 'claude\_%' or p.proname like 'modification\_request%' or p.proname like 'support\_typing%'))
  union all select 'trigger ' || t.tgrelid::regclass || ' ' || t.tgname, md5(pg_get_triggerdef(t.oid)) from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_namespace s on s.oid = c.relnamespace where s.nspname = 'modreq' and not t.tgisinternal $f$;
create temp table defs on commit drop as select * from pg_temp.now_defs();
create function pg_temp.g(p_k text) returns uuid language sql as $f$ select id from who where k = p_k $f$;
create function pg_temp.say(what text, good boolean, more text default null) returns void language sql as $f$ insert into dry(step, ok, actual) values (what, coalesce(good, false), left(more, 300)) $f$;
create function pg_temp.rpc(p_who text, p_sql text) returns text language plpgsql as $f$
declare v text; home text := current_user; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from who where k = p_who), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', coalesce((select u::text from who where k = p_who), ''), true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then v := 'E: ' || sqlerrm; end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.err(p_sql text) returns text language plpgsql as $f$ declare v text; begin execute p_sql into v; return v; exception when others then return 'E: ' || sqlerrm; end $f$;
do $pre$ declare k text; v_u uuid; v_i uuid; begin
  foreach k in array array['ana:reception', 'ben:reception', 'own:super_admin'] loop
    v_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (v_u, 'authenticated', 'authenticated', 'st-' || left(v_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (v_u, 'st-' || left(v_u::text, 8) || '@invalid.test', 'تجربة ' || split_part(k, ':', 1), split_part(k, ':', 2), true) returning id into v_i;
    insert into who values (split_part(k, ':', 1), v_i, v_u);
  end loop;
end $pre$;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('modreq.request_reply(bigint,text)') is null then raise exception 'طبّق 20261226130000 الأول'; end if;
  if to_regclass('modreq.typing') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table modreq.typing(
  id bigint generated always as identity primary key,
  question_id uuid unique references modreq.questions(id) on delete cascade,
  request_id uuid unique references modreq.requests(id) on delete cascade,
  state text not null default 'typing' check (state in ('typing', 'review')),
  until timestamptz not null,
  check (num_nonnulls(question_id, request_id) = 1));
alter table modreq.typing enable row level security;
revoke all on modreq.typing from public, anon, authenticated, service_role;

create function modreq.support_typing(p_kind text, p_number bigint, p_seconds int default 120, p_state text default 'typing') returns timestamptz language plpgsql security definer set search_path = pg_catalog, public as $$
declare q uuid; r uuid; s int := coalesce(p_seconds, 120); e timestamptz;
begin
  if p_kind = 'question' then select x.id into q from modreq.questions x where x.number = p_number and not x.search_only;
  elsif p_kind = 'request' then select x.id into r from modreq.requests x where x.number = p_number;
  else raise exception 'النوع question أو request بس'; end if;
  if q is null and r is null then raise exception 'الرقم % مش موجود', p_number; end if;
  if s < 0 or s > 600 then raise exception 'المدة من 0 لـ 600 ثانية'; end if;
  if coalesce(p_state, '') not in ('typing', 'review') then raise exception 'الحالة typing أو review بس'; end if;
  delete from modreq.typing t where t.until <= now() or s = 0 and (t.question_id = q or t.request_id = r);
  if s = 0 then return null; end if;
  e := now() + make_interval(secs => s);
  if q is not null then insert into modreq.typing(question_id, state, until) values (q, p_state, e) on conflict (question_id) do update set state = excluded.state, until = excluded.until;
  else insert into modreq.typing(request_id, state, until) values (r, p_state, e) on conflict (request_id) do update set state = excluded.state, until = excluded.until; end if;
  return e;
end $$;

-- an answer or a status arrived: the sign goes. It never stops the answer itself.
create function modreq.typing_over() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_table_name = 'messages' then delete from modreq.typing t where t.question_id = new.question_id or t.request_id = new.request_id;
  elsif tg_table_name = 'requests' then delete from modreq.typing t where t.request_id = new.id;
  else delete from modreq.typing t where t.question_id = new.id and public.my_admin_id() is distinct from new.admin_id; end if;
  return null;
exception when others then return null;
end $$;
create trigger typing_over after insert on modreq.messages for each row when (new.admin_id is null) execute function modreq.typing_over();
create trigger typing_over after update of status on modreq.requests for each row when (new.status is distinct from old.status) execute function modreq.typing_over();
create trigger typing_over after update of status on modreq.questions for each row when (new.status is distinct from old.status) execute function modreq.typing_over();

create function public.support_typing_now() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('items', coalesce((select jsonb_agg(jsonb_build_object('type', case when t.request_id is null then 'question' else 'request' end, 'id', coalesce(t.request_id, t.question_id), 'state', t.state, 'left', ceil(extract(epoch from t.until - now()))::int) order by t.id)
    from modreq.typing t left join modreq.questions q on q.id = t.question_id left join modreq.requests r on r.id = t.request_id
    where t.until > now() and (q.admin_id = me and not q.search_only or r.created_by = me)), '[]'::jsonb));
end $$;

-- grant-decision: modreq.support_typing
-- grant-decision: modreq.typing_over
-- grant-decision: public.support_typing_now
revoke all on function modreq.support_typing(text, bigint, int, text), modreq.typing_over() from public, anon, authenticated, service_role;
revoke all on function public.support_typing_now() from public, anon, service_role;
grant execute on function public.support_typing_now() to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.sees(p_who text) returns text language sql as $f$ select coalesce((select string_agg(x ->> 'type' || ':' || (x ->> 'state') || ':' || (x ->> 'left'), ' ' order by x ->> 'type') from jsonb_array_elements(pg_temp.rpc(p_who, 'select public.support_typing_now()')::jsonb -> 'items') x), '-') $f$;
do $do$ declare q bigint; q_id uuid; r bigint; r_id uuid; j jsonb; v text; begin
  q := modreq.ask(pg_temp.g('ana'), 'سؤال تجربة لعلامة الكتابة؟'); select id into q_id from modreq.questions where number = q;
  j := pg_temp.rpc('ana', $x$select public.modification_request_submit('{"body":"طلب تجربة لعلامة الكتابة"}')$x$)::jsonb; r := (j ->> 'number')::bigint; r_id := (j ->> 'id')::uuid;
  perform pg_temp.say('nothing was signalled: nothing is shown', pg_temp.sees('ana') = '-', pg_temp.sees('ana'));
  perform modreq.support_typing('question', q); perform modreq.support_typing('request', r, 300, 'review');
  perform pg_temp.say('the person sees both, with the state and the seconds left (120 when not given)', pg_temp.sees('ana') = 'question:typing:120 request:review:300', pg_temp.sees('ana'));
  perform pg_temp.say('nobody else sees them, the owner included', pg_temp.sees('ben') = '-' and pg_temp.sees('own') = '-', pg_temp.sees('own'));
  v := concat_ws(' | ', pg_temp.rpc('own', format('select modreq.support_typing(%L, %s)', 'question', q)), pg_temp.rpc('ana', 'select count(*) from modreq.typing')); perform pg_temp.say('no account can set a sign or read the table', v like 'E: %| E: %', v);
  perform pg_temp.say('signed out: refused', pg_temp.rpc('nobody', 'select public.support_typing_now()') like 'E: %');
  perform modreq.support_typing('question', q, 200, 'review'); perform pg_temp.say('called again: renewed, one row', pg_temp.sees('ana') like 'question:review:200 %' and (select count(*) from modreq.typing where question_id = q_id) = 1, pg_temp.sees('ana'));
  perform modreq.support_typing('question', q, 0); perform pg_temp.say('0 seconds: off now, the other one stays', pg_temp.sees('ana') = 'request:review:300', pg_temp.sees('ana'));
  perform pg_temp.rpc('ana', format('select public.modification_request_comment(%L, gen_random_uuid(), %L)', r_id, 'تعليق تجربة')); perform pg_temp.say('her own comment does not clear it', pg_temp.sees('ana') = 'request:review:300', pg_temp.sees('ana'));
  perform modreq.request_reply(r, 'رد تجربة'); perform pg_temp.say('the reply clears it', pg_temp.sees('ana') = '-' and exists (select 1 from modreq.messages where request_id = r_id and kind = 'reply'), pg_temp.sees('ana'));
  perform modreq.support_typing('request', r); update modreq.requests set status = 'in_progress' where id = r_id; perform pg_temp.say('a new status clears it', pg_temp.sees('ana') = '-', pg_temp.sees('ana'));
  perform modreq.support_typing('question', q); perform modreq.ask_reply(q, 'رد تجربة تحت السؤال'); perform pg_temp.say('a reply under a question clears it', pg_temp.sees('ana') = '-', pg_temp.sees('ana'));
  perform modreq.support_typing('question', q); update modreq.typing set until = now() where question_id = q_id; perform pg_temp.say('its time ended: gone without anybody doing anything', pg_temp.sees('ana') = '-', pg_temp.sees('ana'));
  v := concat_ws(' | ', pg_temp.err('select modreq.support_typing(''kaza'', 1)'), pg_temp.err('select modreq.support_typing(''question'', -1)'), pg_temp.err(format('select modreq.support_typing(''question'', %s, 601)', q)), pg_temp.err(format('select modreq.support_typing(''question'', %s, 60, ''kaza'')', q)));
  perform pg_temp.say('a wrong kind, number, time or state is refused', v like 'E: %| E: %| E: %| E: %', v);
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('modreq.typing') is null then raise exception 'الملف مش مطبق'; end if; end $$;
drop trigger typing_over on modreq.messages;
drop trigger typing_over on modreq.requests;
drop trigger typing_over on modreq.questions;
drop function public.support_typing_now(), modreq.typing_over(), modreq.support_typing(text, bigint, int, text);
drop table modreq.typing;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $end$ begin
  perform pg_temp.say('the rollback file puts every function, right and trigger back', to_regclass('modreq.typing') is null and not exists (select 1 from defs a full join pg_temp.now_defs() b using (sig) where a.d is distinct from b.d));
end $end$;
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok, n;
rollback;
