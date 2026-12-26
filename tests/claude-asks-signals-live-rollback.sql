-- LIVE dry-run of 20261224310000_claude_asks_live — ONE transaction ending in ROLLBACK: nobody is asked anything and no signal leaves (realtime sends only what is
-- committed). As postgres, after 20261224290000 is applied. THROWAWAY staff only (@invalid.test), invented questions; no real question is read or printed.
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
  if to_regclass('modreq.questions') is null or to_regprocedure('modreq.ask_owner()') is null then raise exception 'طبّق 20261224290000 الأول'; end if;
  if to_regclass('public.claude_ask_signals') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.claude_ask_signals(
  recipient_admin_id uuid primary key references public.admins(id) on delete cascade,
  n bigint not null default 1,
  at timestamptz not null default now());
alter table public.claude_ask_signals enable row level security;
revoke all on public.claude_ask_signals from public, anon, authenticated, service_role;
grant select on public.claude_ask_signals to authenticated;
create policy claude_ask_signals_own on public.claude_ask_signals for select to authenticated using (recipient_admin_id = public.my_admin_id());

create function modreq.ask_signal() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into public.claude_ask_signals as s (recipient_admin_id)
    select a.id from public.admins a where a.active and (a.id = new.admin_id or a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles r where r.admin_id = a.id and r.role = 'super_admin')) order by a.id
    on conflict (recipient_admin_id) do update set n = s.n + 1, at = now();
  return null;
exception when others then return null;
end $$;
revoke all on function modreq.ask_signal() from public, anon, authenticated, service_role;
create trigger ask_signal after insert or update of status, answered_at on modreq.questions for each row execute function modreq.ask_signal();

create function public.claude_questions_pulse() returns bigint language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select s.n from public.claude_ask_signals s where s.recipient_admin_id = public.my_admin_id()), 0) $$;
revoke all on function public.claude_questions_pulse() from public, anon, service_role;
grant execute on function public.claude_questions_pulse() to authenticated;

-- the same list + the counter it belongs to, so nothing that came in between is missed (same rights: the function is replaced, not dropped)
-- grant-decision: public.claude_questions
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(), 'pulse', public.claude_questions_pulse(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;

do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then execute 'alter publication supabase_realtime add table public.claude_ask_signals'; end if;
end $$;
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
do $do$ declare a bigint; id_ text; v jsonb; n0 bigint; t0 timestamptz; begin
  perform pg_temp.say(1, 'before any question: the counter is 0', pg_temp.rpc('ana', 'select to_jsonb(public.claude_questions_pulse())')::text = '0' and pg_temp.rpc('ana', 'select public.claude_questions()')->>'pulse' = '0');
  t0 := clock_timestamp(); a := modreq.ask(pg_temp.g('ana')::uuid, 'سؤال تجربة أول؟', '', array['أيوه', 'لأ']); select id::text into id_ from modreq.questions where number = a;
  perform pg_temp.say(2, 'a question: its employee and the super admin are told, nobody else', pg_temp.rpc('ana', 'select to_jsonb(public.claude_questions_pulse())')::text = '1' and pg_temp.rpc('own', 'select to_jsonb(public.claude_questions_pulse())')::text = '1'
    and (select bool_and(pg_temp.rpc(k, 'select to_jsonb(public.claude_questions_pulse())')::text = '0') from unnest(array['ben', 'gm', 'sup']) k), round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms');
  perform pg_temp.say(2, 'the row that travels: a person, a counter and a time — nothing else; each person reads only the own row, and writes none',
    (select string_agg(attname, ',' order by attnum) from pg_attribute where attrelid = 'public.claude_ask_signals'::regclass and attnum > 0 and not attisdropped) = 'recipient_admin_id,n,at'
    and pg_temp.rpc('ana', 'select jsonb_agg(recipient_admin_id) from public.claude_ask_signals') = jsonb_build_array(pg_temp.g('ana')) and pg_temp.rpc('ben', 'select to_jsonb(count(*)) from public.claude_ask_signals')::text = '0'
    and pg_temp.rpc('ana', 'with x as (update public.claude_ask_signals set n = 9 returning 1) select to_jsonb(count(*)) from x')->>'code' = '42501');
  perform pg_temp.rpc('ana', 'select to_jsonb(1) from (select public.claude_questions_seen()) x');
  perform pg_temp.say(3, '«seen» tells nobody', pg_temp.rpc('own', 'select to_jsonb(public.claude_questions_pulse())')::text = '1');
  v := pg_temp.ans('ana', id_, 'أيوه'); perform pg_temp.ans('ana', id_, 'أيوه');
  perform pg_temp.say(3, 'an answer tells the owner once, a repeated press nothing', v->>'status' = 'answered' and pg_temp.rpc('own', 'select to_jsonb(public.claude_questions_pulse())')::text = '2', v->>'error');
  perform pg_temp.ans('ana', id_, 'لأ'); perform modreq.ask_close(a); v := pg_temp.rpc('ana', 'select public.claude_questions()');
  perform pg_temp.say(3, 'a correction and the closing are told too; the list carries the same counter', pg_temp.rpc('own', 'select to_jsonb(public.claude_questions_pulse())')::text = '4' and v->>'pulse' = '4', v->>'pulse');
  alter table public.claude_ask_signals rename to claude_ask_signals_off; n0 := modreq.ask(pg_temp.g('ben')::uuid, 'سؤال تجربة من غير إشارة؟'); alter table public.claude_ask_signals_off rename to claude_ask_signals;
  perform pg_temp.say(4, 'a broken signal never stops a question', n0 > a and exists (select 1 from modreq.questions where number = n0));
  perform pg_temp.say(5, 'RLS and the read-only wall are on; published to realtime with inserts and updates', (select relrowsecurity from pg_class where oid = 'public.claude_ask_signals'::regclass) and exists (select 1 from pg_trigger where tgrelid = 'public.claude_ask_signals'::regclass and tgname = '_ro_wall')
    and (not exists (select 1 from pg_publication where pubname = 'supabase_realtime') or (select p.pubinsert and p.pubupdate and exists (select 1 from pg_publication_tables t where t.pubname = p.pubname and t.schemaname = 'public' and t.tablename = 'claude_ask_signals') from pg_publication p where p.pubname = 'supabase_realtime')));
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regclass('public.claude_ask_signals') is null then raise exception 'الملف مش مطبق'; end if; end $$;
create or replace function public.claude_questions() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('me', me, 'is_owner', modreq.ask_owner(),
    'open', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.created_at, q.number) from modreq.questions q where q.admin_id = me and q.status = 'new'), '[]'::jsonb),
    'answered', coalesce((select jsonb_agg(modreq.ask_json(q) order by q.answered_at desc) from (select * from modreq.questions x where x.admin_id = me and x.answered_at is not null order by x.answered_at desc limit 10) q), '[]'::jsonb));
end $$;
drop trigger ask_signal on modreq.questions;
drop function modreq.ask_signal();
drop function public.claude_questions_pulse();
drop table public.claude_ask_signals;
notify pgrst, 'reload schema';
-- <<< rollback <<<
do $do$ begin
  perform pg_temp.say(9, 'the rollback file puts everything back: same functions, same rights, the questions stay', to_regclass('public.claude_ask_signals') is null and (select count(*) from modreq.questions where admin_id in (pg_temp.g('ana')::uuid, pg_temp.g('ben')::uuid)) = 2 and not exists (select 1 from pg_trigger where tgname = 'ask_signal')
    and not exists (select 1 from ca_defs b full join (select p.oid::regprocedure::text sig, md5(pg_get_functiondef(p.oid)) d, (select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x) a from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('modreq', 'public') and p.prokind = 'f') c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
end $do$;
select n, chk, ok, detail from ca_out order by n, chk;
rollback;
