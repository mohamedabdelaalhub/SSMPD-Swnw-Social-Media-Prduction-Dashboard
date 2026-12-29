-- LIVE dry-run of 20261229710000_support_by_branch. ONE transaction ending in ROLLBACK, run as postgres AFTER 20261229600000 and BEFORE this migration: nothing is kept, nobody is asked or told anything.
-- THROWAWAY accounts (@invalid.test), a throwaway branch and invented texts; no real question, request or account is read out. Output: ONE table, FAILURES FIRST. Expect 22 rows, all PASS;
-- the rows starting with «count» carry numbers only. tests/support-by-branch-sql.cjs runs this file on PGlite and fails if the two bodies differ from the migration and the rollback.
begin;
savepoint branch_guard;   -- fails outside an explicit transaction: then nothing below runs and nothing is kept
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table dry(n serial, step text, ok boolean, actual text) on commit drop;
create temp table who(k text primary key, id uuid, u uuid) on commit drop;
create temp table br(k text primary key, id uuid) on commit drop;
create function pg_temp.now_defs() returns table(sig text, d text, a text) language sql as $f$
  select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), '') || ' ' || p.proowner::regrole || ' ' || p.prosecdef || ' ' || coalesce(p.proconfig::text, '')
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or s.nspname = 'public' and (p.proname like 'claude\_%' or p.proname like 'modification\_%' or p.proname like 'personal\_home%' or p.proname like 'support\_%' or p.proname like '%branch%')) $f$;
create temp table defs on commit drop as select * from pg_temp.now_defs();
create temp table rows_before on commit drop as select 'q' t, id, md5(q::text) h from modreq.questions q union all select 'r', id, md5(r::text) from modreq.requests r;
create temp table no_branch on commit drop as select id from modreq.requests where branch_id is null;
create function pg_temp.g(p_k text) returns uuid language sql as $f$ select id from who where k = p_k $f$;
create function pg_temp.b(p_k text) returns uuid language sql as $f$ select id from br where k = p_k $f$;
create function pg_temp.say(what text, good boolean, more text default null) returns void language sql as $f$ insert into dry(step, ok, actual) values (what, coalesce(good, false), left(more, 200)) $f$;
create function pg_temp.rpc(p_who text, p_sql text) returns text language plpgsql as $f$
declare v text; home text := current_user; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from who where k = p_who), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', coalesce((select u::text from who where k = p_who), ''), true);
  perform set_config('ssmpd.ro', '', true); perform set_config('role', 'authenticated', true);
  begin execute p_sql into v; exception when others then v := 'E: ' || sqlerrm; end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.pick(p_who text, p_b text) returns void language plpgsql as $f$ begin if pg_temp.rpc(p_who, format('select public.set_active_branch(%L)', pg_temp.b(p_b))) like 'E: %' then raise exception 'pick'; end if; end $f$;
-- how many of MY throwaway rows a list shows, by the letter their text starts with
create function pg_temp.seen(p_who text, p_fn text, p_list text) returns text language sql as $f$
  select coalesce(string_agg(l || c, ' ' order by l), '') from (select left(x ->> 'body', 1) l, count(*) c from jsonb_array_elements(pg_temp.rpc(p_who, 'select ' || p_fn)::jsonb -> p_list) x where x ->> 'body' like '_ تجربة فرع%' group by 1) z $f$;
do $pre$ declare who_is text; v_u uuid; v_i uuid; b uuid; d uuid := public.default_branch_id(); begin
  insert into br select 'A', d;
  insert into br select 'B', l.id from clinic_finance.branch_list l where l.active and l.id <> d order by l.sort limit 1;
  insert into public.inventory_branches(name) values ('فرع تجربة ' || left(gen_random_uuid()::text, 8)) returning id into b; insert into br values ('C', b);
  -- the entity of an existing branch, when branch_settings asks for one
  if exists (select 1 from pg_attribute where attrelid = 'public.branch_settings'::regclass and attname = 'entity_id' and not attisdropped) then
    execute 'insert into public.branch_settings(branch_id, sort, entity_id) select $1, 95, s.entity_id from public.branch_settings s where s.branch_id = $2' using b, d;
  else insert into public.branch_settings(branch_id, sort) values (b, 95); end if;
  foreach who_is in array array['none:reception:', 'bee:reception:B', 'two:reception:AB', 'cee:reception:C', 'man:general_manager:B', 'own:super_admin:'] loop
    v_u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (v_u, 'authenticated', 'authenticated', 'sb-' || left(v_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (v_u, 'sb-' || left(v_u::text, 8) || '@invalid.test', 'تجربة ' || split_part(who_is, ':', 1), split_part(who_is, ':', 2), true) returning id into v_i;
    insert into who values (split_part(who_is, ':', 1), v_i, v_u);
    delete from public.admin_branches where admin_id = v_i;
    insert into public.admin_branches(admin_id, branch_id) select v_i, x.id from br x where position(x.k in split_part(who_is, ':', 3)) > 0;
  end loop;
end $pre$;
-- before the file: an open question for somebody who works in the second branch only, and one that names a request sent from it
do $old$ declare r jsonb; begin
  perform pg_temp.pick('two', 'B');
  r := pg_temp.rpc('two', $q$select public.modification_request_submit('{"body":"B تجربة فرع: طلب قديم"}')$q$)::jsonb;
  perform modreq.ask(pg_temp.g('two'), 'B تجربة فرع: بخصوص طلبك رقم ' || (r ->> 'number')); perform modreq.ask(pg_temp.g('two'), 'A تجربة فرع: سؤال قديم'); perform modreq.ask(pg_temp.g('bee'), 'B تجربة فرع: سؤال قديم');
end $old$;
-- >>> body >>>
set local lock_timeout = '3s';
do $$ begin
  if to_regprocedure('modreq.branches_here()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('modreq.push_window(boolean,timestamptz)') is null or to_regprocedure('modreq.can_read_all()') is null then raise exception 'ملفات الأسئلة والطلبات السابقة الأول'; end if;
  if to_regprocedure('public.support_typing_now()') is null then raise exception 'طبّق 20261229600000 الأول'; end if;
  if to_regclass('public.inventory_branches') is null or to_regclass('public.branch_settings') is null or to_regprocedure('public.branch_read_ids()') is null or to_regprocedure('public.my_branch_ids()') is null or to_regprocedure('public.sees_all_branches()') is null
     or to_regprocedure('public.can_see_branch(uuid)') is null or to_regprocedure('public.write_branch_id()') is null or public.default_branch_id() is null then raise exception 'مكونات الفروع غير مكتملة'; end if;
end $$;

alter table modreq.questions add column branch_id uuid references public.inventory_branches(id);

create function modreq.branch_name(p_branch uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select b.name from public.inventory_branches b where b.id = p_branch $$;

create function modreq.branch_names(p_branches uuid[]) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select string_agg(b.name, '، ' order by s.sort, b.name) from public.inventory_branches b left join public.branch_settings s on s.branch_id = b.id where b.id = any(p_branches) $$;

-- null = every branch
create function modreq.in_here(p_branch uuid, p_here uuid[]) returns boolean language sql immutable as $$ select p_here is null or p_branch = any(p_here) $$;

-- the picked branch, or every branch the person may see when none is picked. The phone reminder of a person is not limited to the picked one (modreq.push_reminders).
create function modreq.branches_here() returns uuid[] language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if current_setting('modreq.every_branch', true) = 'on' then return case when public.sees_all_branches() then null else public.my_branch_ids() end; end if;
  return public.branch_read_ids();
end $$;

-- may the signed-in person see this branch, whichever is picked now
create function modreq.branch_ok(p_branch uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.sees_all_branches() or public.can_see_branch(p_branch) $$;

-- the branches of somebody else, by the same functions as if they were signed in (as modreq.push_reminders does). null = every branch, {} = no active account
create function modreq.branches_of(p_admin uuid) returns uuid[] language plpgsql security definer set search_path = pg_catalog, public as $$
declare u text; r uuid[] := '{}'; was_sub text := coalesce(current_setting('request.jwt.claim.sub', true), ''); was_all text := coalesce(current_setting('request.jwt.claims', true), '');
begin
  select a.user_id::text into u from public.admins a where a.id = p_admin and a.active; if u is null then return r; end if;
  perform set_config('request.jwt.claim.sub', u, true); perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  if public.my_admin_id() = p_admin then r := case when public.sees_all_branches() then null else public.my_branch_ids() end; end if;
  perform set_config('request.jwt.claim.sub', was_sub, true); perform set_config('request.jwt.claims', was_all, true);
  return r;
end $$;

create function modreq.item_branch(p_question uuid, p_request uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select q.branch_id from modreq.questions q where q.id = p_question), (select r.branch_id from modreq.requests r where r.id = p_request)) $$;

-- a stored file that belongs to something in a branch the person may not see is closed; one that is not attached yet is not judged here
create function modreq.file_ok(p_name text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select not exists (select 1 from modreq.files f where f.path = p_name and not modreq.branch_ok(modreq.item_branch(f.question_id, f.request_id)))
    and not exists (select 1 from modreq.requests r where r.image_path = p_name and not modreq.branch_ok(r.branch_id))
    and not exists (select 1 from modreq.question_answers a where a.photo_path = p_name and not modreq.branch_ok(modreq.item_branch(a.question_id, null))) $$;

-- the branch of a question when nobody said one: the question it follows, else the request of the same person that its words name by number, else the main branch.
-- A person who does not work in that branch gets the first branch they do work in, so a question is never written where they cannot see it.
create function modreq.question_branch(p_admin uuid, p_body text, p_about uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare b uuid; d uuid := public.default_branch_id(); brs uuid[] := modreq.branches_of(p_admin);
begin
  b := coalesce((select q.branch_id from modreq.questions q where q.id = p_about),
    (select r.branch_id from modreq.requests r where r.created_by = p_admin and r.number = (regexp_match(translate(p_body, '٠١٢٣٤٥٦٧٨٩', '0123456789'), 'طلب[^0-9\n]{0,25}(?:رقم|#)\s*#?([0-9]{1,9})'))[1]::bigint));
  if b is not null and (brs = '{}' or modreq.in_here(b, brs)) then return b; end if;
  return case when brs = '{}' or modreq.in_here(d, brs) then d else brs[1] end;
end $$;

-- what modreq.ask was told, checked
create function modreq.ask_branch(p_admin uuid, p_body text, p_about uuid, p_branch uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_branch is null then return modreq.question_branch(p_admin, p_body, p_about); end if;
  if not exists (select 1 from public.inventory_branches b where b.id = p_branch and b.active) then raise exception 'الفرع غير موجود'; end if;
  if not modreq.in_here(p_branch, modreq.branches_of(p_admin)) then raise exception 'هذا الشخص ليس من هذا الفرع'; end if;
  if p_about is not null and p_branch is distinct from modreq.item_branch(p_about, null) then raise exception 'السؤال السابق في فرع آخر'; end if;
  return p_branch;
end $$;

-- a question written by any other way (a follow-up made by a decision, an import) gets its branch too
create function modreq.question_branch_fill() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin new.branch_id := coalesce(new.branch_id, modreq.question_branch(new.admin_id, new.body, new.about_id)); return new; end $$;

-- when the person last looked at the support window of a kind in a branch. question = «أسئلة الدعم الفني» (also what they were added to), request = «طلب تعديل»
create table modreq.looked(
  admin_id uuid not null references public.admins(id) on delete cascade,
  branch_id uuid not null references public.inventory_branches(id) on delete cascade,
  kind text not null check (kind in ('question', 'request')),
  at timestamptz not null,
  primary key (admin_id, branch_id, kind));
alter table modreq.looked enable row level security;
revoke all on modreq.looked from public, anon, authenticated, service_role;
do $$ begin
  if to_regprocedure('public.branch_rule_set(text,text,text)') is not null then perform public.branch_rule_set('modreq.looked', 'branch'); end if;
  if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if;
  -- what arrived before this file is not counted as new
  execute format('create function modreq.replies_since() returns timestamptz language sql immutable as $f$ select %L::timestamptz $f$', now());
end $$;

-- what somebody else wrote or changed since then: my requests (a reply, a comment, another status), my finished questions, and what I was added to or wrote under. The same people as the
-- bell's lines (modreq.ask_inbox_merge). An open question is not here: it is counted as open. The owner's own board shows every branch, so comments under other people's questions are left to it.
create function modreq.new_replies(p_me uuid) returns table(branch_id uuid, kind text, id uuid) language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare own boolean := modreq.is_decider() is true; boss boolean := modreq.mgr(); since timestamptz := modreq.replies_since();
begin
  return query select distinct x.b, x.k, x.i from (
      select r.branch_id b, case when r.created_by = p_me or own or boss then 'request' else 'question' end k, r.id i, m.at
        from modreq.messages m join modreq.requests r on r.id = m.request_id cross join lateral (select exists (select 1 from modreq.messages y where y.request_id = r.id and y.admin_id = p_me and y.id < m.id) did) w
        where m.at > since and m.admin_id is distinct from p_me and (r.created_by = p_me or (m.kind <> 'reply' or w.did) and (own or modreq.on_item(null, r.id) or boss and w.did))
      union all select r.branch_id, 'request', r.id, r.status_at from modreq.requests r where r.created_by = p_me and r.status_at > since and r.status_by is distinct from p_me
      union all select q.branch_id, 'question', q.id, m.at
        from modreq.messages m join modreq.questions q on q.id = m.question_id
        where m.at > since and m.admin_id is distinct from p_me and not q.search_only and (q.admin_id = p_me and q.status <> 'new' or q.admin_id <> p_me and not own and modreq.on_item(q.id, null)
          and (m.kind <> 'reply' or exists (select 1 from modreq.messages y where y.question_id = q.id and y.admin_id = p_me and y.id < m.id)))) x
    where x.at > coalesce((select l.at from modreq.looked l where l.admin_id = p_me and l.branch_id = x.b and l.kind = x.k), '-infinity');
end $$;

-- the window was opened: what it showed (p_at = the server's time in its list) is not new any more, in the picked branch only
create function public.support_replies_seen(p_kind text, p_at timestamptz) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_kind is null or p_kind not in ('question', 'request') or p_at is null then raise exception 'الطلب غير مفهوم'; end if;
  if public.ro_is_sup_user() then return; end if;   -- a read-only account writes nothing
  insert into modreq.looked as l (admin_id, branch_id, kind, at) select me, b.id, p_kind, least(p_at, now()) from public.inventory_branches b where modreq.in_here(b.id, here) and (public.sees_all_branches() or b.id = any(public.my_branch_ids()))
    on conflict (admin_id, branch_id, kind) do update set at = greatest(l.at, excluded.at);
end $$;

-- another status of a request reaches an open dashboard at once, like a reply does
create function modreq.status_signal() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin perform modreq.signal(array[new.created_by]); return null; end $$;

-- what waits for me in a branch that is not on the screen now: how many and where, never the words. branch_id null = it opens with «كل الفروع» only.
-- n = my open questions (or, for the requests window, my requests that wait for confirmation); replies = other questions and requests with something new; go = the window that shows them
create function modreq.elsewhere(p_kind text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here(); mine uuid[] := public.my_branch_ids(); every boolean := public.sees_all_branches();
begin
  if me is null or here is null then return '[]'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('branch_id', case when g.b = any(mine) then g.b end, 'name', modreq.branch_name(g.b), 'n', g.n, 'ids', g.ids, 'replies', g.replies, 'go', g.go) order by array_position(mine, g.b), g.b) from (
    select x.b, count(*) filter (where x.k is null) n, coalesce(jsonb_agg(x.id) filter (where x.k is null), '[]') ids, count(*) filter (where x.k is not null) replies, case when bool_or(x.k = 'request') then 'request' else 'question' end go from (
        with w as (select q.branch_id b, q.id from modreq.questions q where p_kind = 'question' and q.admin_id = me and q.status = 'new' and not q.search_only
          union all select r.branch_id, r.id from modreq.requests r where p_kind = 'request' and r.created_by = me and r.status = 'done' and modreq.followup_json(r) ->> 'state' = 'ask')
        select w.b, w.id, null::text k from w
        union all select n.branch_id, n.id, n.kind from modreq.new_replies(me) n where (p_kind = 'question' or n.kind = 'request') and not exists (select 1 from w where w.id = n.id)) x
      where not (x.b = any(here)) and (every or x.b = any(mine)) group by x.b) g), '[]');
end $$;

revoke all on function modreq.branch_name(uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.branch_names(uuid[]) from public, anon, authenticated, service_role;
revoke all on function modreq.in_here(uuid, uuid[]) from public, anon, authenticated, service_role;
revoke all on function modreq.branches_here() from public, anon, authenticated, service_role;
revoke all on function modreq.branch_ok(uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.branches_of(uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.item_branch(uuid, uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.file_ok(text) from public, anon, authenticated, service_role;
revoke all on function modreq.question_branch(uuid, text, uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.ask_branch(uuid, text, uuid, uuid) from public, anon, authenticated, service_role;
revoke all on function modreq.question_branch_fill() from public, anon, authenticated, service_role;
revoke all on function modreq.new_replies(uuid) from public, anon, authenticated, service_role;
revoke all on function public.support_replies_seen(text, timestamptz) from public, anon, authenticated, service_role;
revoke all on function modreq.status_signal() from public, anon, authenticated, service_role;
revoke all on function modreq.elsewhere(text) from public, anon, authenticated, service_role;
revoke all on function modreq.replies_since() from public, anon, authenticated, service_role;
grant execute on function public.support_replies_seen(text, timestamptz) to authenticated;

-- ---------- the rows of today ----------
-- requests: the recorded branch stays. One sent while «كل الفروع» was picked has none: the main branch (its empty branch_name marks it for the rollback)
update modreq.requests set branch_id = public.default_branch_id() where branch_id is null;
alter table modreq.requests alter column branch_id set default public.default_branch_id(), alter column branch_id set not null;
-- questions: in the order they were asked, so a follow-up finds the branch of the one before it
do $$ declare r record; begin
  for r in select q.id, q.admin_id, q.body, q.about_id from modreq.questions q order by q.number loop
    update modreq.questions set branch_id = modreq.question_branch(r.admin_id, r.body, r.about_id) where id = r.id;
  end loop;
end $$;
alter table modreq.questions alter column branch_id set not null;
create trigger a_branch before insert on modreq.questions for each row execute function modreq.question_branch_fill();
create trigger status_signal after update of status on modreq.requests for each row when (new.status is distinct from old.status) execute function modreq.status_signal();
create index questions_branch on modreq.questions(branch_id, status);
create index requests_branch on modreq.requests(branch_id, created_at desc);

-- ---------- the functions of today: each is taken as it is now and only the parts below change ----------
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_json(modreq.questions)', 'modreq.ask_json(modreq.questions)', '20157e16875857512f6435e1fc28a0fb', '67ab97ee13c7e1f2e02dcf596b04e741',
      array[$t$jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why'$t$],
      array[$t$jsonb_build_object('branch', modreq.branch_name(q.branch_id), 'id', q.id, 'number', q.number, 'body', q.body, 'why'$t$]),
    ('modreq.q_line(modreq.questions)', 'modreq.q_line(modreq.questions)', '2ea2aa2257378eb24996b286e632f2d7', '78a97cd933c27d327f4296a033a7d51f',
      array[$t$jsonb_build_object('id', q.id, 'number', q.number, 'who'$t$],
      array[$t$jsonb_build_object('branch', modreq.branch_name(q.branch_id), 'id', q.id, 'number', q.number, 'who'$t$]),
    ('modreq.row_json(modreq.requests,boolean)', 'modreq.row_json(modreq.requests,boolean)', '915cd5ae95085d246657f95ce43d79d1', '5bf092684d581de23163913b82c18f04',
      array[$t$'branch_name', r.branch_name$t$],
      array[$t$'branch_name', coalesce(nullif(r.branch_name, ''), modreq.branch_name(r.branch_id))$t$]),
    ('modreq.shared_items(uuid)', 'modreq.shared_items(uuid)', 'd4b74433dc71a4e4355890db5400e0a8', '77f915a2a3fe46e3d217854862787194',
      array[$t$'type', 'question',$t$,
        $t$'type', 'request',$t$,
        $t$where i.admin_id = p_me and i.removed_at is null order$t$],
      array[$t$'type', 'question', 'branch', modreq.branch_name(q.branch_id),$t$,
        $t$'type', 'request', 'branch', modreq.branch_name(r.branch_id),$t$,
        $t$where i.admin_id = p_me and i.removed_at is null and modreq.in_here(modreq.item_branch(i.question_id, i.request_id), (select modreq.branches_here())) order$t$]),
    ('modreq.on_item(uuid,uuid)', 'modreq.on_item(uuid,uuid)', '1149ea9758bd986e9e50493844e851ea', '30bb292b0302eb7a3af483353307bcac',
      array[$t$(p.question_id = p_question or p.request_id = p_request))$t$],
      array[$t$(p.question_id = p_question or p.request_id = p_request) and modreq.branch_ok(modreq.item_branch(p_question, p_request)))$t$]),
    ('public.claude_questions()', 'public.claude_questions()', '284975b8c845ed25e15c8ccea028dc10', '03e7f832ea622a5ba94217d77fe96db6',
      array[$t$declare me uuid := public.my_admin_id();$t$,
        $t$'shared', modreq.shared_items(me),$t$,
        $t$q.status = 'new' and not q.search_only)$t$,
        $t$x.status <> 'new' and not x.search_only order$t$],
      array[$t$declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();$t$,
        $t$'shared', modreq.shared_items(me), 'many', here is null or cardinality(here) > 1, 'elsewhere', modreq.elsewhere('question'), 'at', now(),$t$,
        $t$q.status = 'new' and not q.search_only and modreq.in_here(q.branch_id, here))$t$,
        $t$x.status <> 'new' and not x.search_only and modreq.in_here(x.branch_id, here) order$t$]),
    ('public.claude_questions_all()', 'public.claude_questions_all()', '2eb8ddc08f612318c8f5fcabb5de1591', 'a195481a23e9e59e9e0e112faf52fee4',
      array[$t$AS $function$
begin$t$,
        $t$jsonb_build_object('waiting', (select count(*) from modreq.questions where status = 'new'),$t$,
        $t$where not x.search_only order$t$],
      array[$t$AS $function$
declare here uuid[] := modreq.branches_here();
begin$t$,
        $t$jsonb_build_object('many', here is null or cardinality(here) > 1, 'waiting', (select count(*) from modreq.questions w where w.status = 'new' and modreq.in_here(w.branch_id, here)),$t$,
        $t$where not x.search_only and modreq.in_here(x.branch_id, here) order$t$]),
    ('public.claude_questions_seen()', 'public.claude_questions_seen()', '8882a314a060410a7efb9810a3552ac0', 'ed8e43befae98072e0f71abfd50016ac',
      array[$t$and status = 'new' and seen_at is null;$t$],
      array[$t$and status = 'new' and seen_at is null and modreq.in_here(branch_id, (select modreq.branches_here()));$t$]),
    ('public.claude_question_comment(uuid,uuid,text,text,text,jsonb)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)', 'ae91c618147a09e6313c39861d37f0a0', '3d236ffb9c85fdc1589be1c3e7659fb7',
      array[$t$where id = p_id and admin_id = me for update;$t$],
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$]),
    ('public.claude_question_done(uuid)', 'public.claude_question_done(uuid)', '3aeab82992a4930e698f86f2dd9c30fc', '6d2f49f883693287d5ae14e748bf8d06',
      array[$t$where id = p_id and admin_id = me for update;$t$],
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$]),
    ('public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_answer(uuid,text,text,text)', '233835f234304fc915cff05211aaacdf', 'a29337842fe859e7fcde5600410e3292',
      array[$t$where id = p_id and admin_id = me for update;$t$],
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$]),
    ('public.claude_question_answer_files(uuid,text,text,text,jsonb)', 'public.claude_question_answer_files(uuid,text,text,text,jsonb)', '0c048a0ece2305ad45c126766d7d6cdf', 'f5070a48a1a633978e449f3ce935969f',
      array[$t$admin_id = public.my_admin_id() for update;$t$],
      array[$t$admin_id = public.my_admin_id() and modreq.branch_ok(branch_id) for update;$t$]),
    ('public.claude_question_message(uuid,uuid,text,text)', 'public.claude_question_message(uuid,uuid,text,text)', '4686cfe8ad4c91d0b342315c4d434079', '3eff43b0f66a4ec782bab3a78ce13003',
      array[$t$where x.id = p_id and not x.search_only and ($t$],
      array[$t$where x.id = p_id and not x.search_only and modreq.branch_ok(x.branch_id) and ($t$]),
    ('public.claude_question_docs(boolean)', 'public.claude_question_docs(boolean)', '89838a0c1eb4022387c77aa9ba74290c', '1cef3b1ee9740b55dd895013795ab703',
      array[$t$where every or q.admin_id = me)$t$],
      array[$t$where (every or q.admin_id = me) and modreq.in_here(q.branch_id, (select modreq.branches_here())))$t$]),
    ('public.claude_question_doc_allowed(text)', 'public.claude_question_doc_allowed(text)', 'a199388dc5948b8f0e2cb2864f767873', 'a63f0e86b634e73860a913d3becedaca',
      array[$t$where d.path = p_name and ($t$],
      array[$t$where d.path = p_name and modreq.branch_ok(q.branch_id) and ($t$]),
    ('public.claude_question_picture_allowed(text)', 'public.claude_question_picture_allowed(text)', '541a8218caeb343a4e4e8c457d73802e', 'f4795d3f0a48a5c22355e66ea441a9e6',
      array[$t$where p_name = any(q.pictures) and ($t$],
      array[$t$where p_name = any(q.pictures) and modreq.branch_ok(q.branch_id) and ($t$]),
    ('public.claude_question_file_allowed(text,boolean)', 'public.claude_question_file_allowed(text,boolean)', '43d24d14a06d43ea24c8511caf7f9a4d', 'ef725e0e5f6b2f9d8b1c26f9adf10962',
      array[$t$not p_write and modreq.is_decider() end $t$],
      array[$t$not p_write and modreq.is_decider() end and modreq.file_ok(p_name) $t$]),
    ('public.claude_shared_file_allowed(text,text)', 'public.claude_shared_file_allowed(text,text)', '479166b67dfa24af082a71e488efacfa', 'abca2c23bb4722aa37aaca15bedc4e0d',
      array[$t$and p.removed_at is null and case$t$],
      array[$t$and p.removed_at is null and modreq.branch_ok(modreq.item_branch(p.question_id, p.request_id)) and case$t$]),
    ('public.claude_person_set(text,uuid,uuid,boolean)', 'public.claude_person_set(text,uuid,uuid,boolean)', '08995b0e7d9c9b905ec1123ba22e3954', '8a4f015bf6b2c70632e647c5754fb451',
      array[$t$then raise exception 'الحساب ده موقوف'; end if;$t$],
      array[$t$then raise exception 'الحساب ده موقوف'; end if;
    if not modreq.in_here(modreq.item_branch(q, r), modreq.branches_of(p_admin)) then raise exception 'هذا الشخص ليس من فرع هذا الموضوع'; end if;$t$]),
    ('public.modification_request_files(boolean)', 'public.modification_request_files(boolean)', 'bf08ce1af2439d05f8cdbfff3eb5e78e', '46e0a4b6a07ac400d487fd3a59f58b50',
      array[$t$else x.path like me || '/%' end order$t$],
      array[$t$else x.path like me || '/%' end and modreq.in_here(modreq.item_branch(x.question_id, x.request_id), (select modreq.branches_here())) order$t$]),
    ('public.modification_request_attachment_allowed(text,boolean)', 'public.modification_request_attachment_allowed(text,boolean)', '2dfeb3b518e9b1c5f86dfc8ca743ec34', 'bedc0a9583ca0200f86bc6ace1ae3992',
      array[$t$else modreq.is_decider() end) end $t$],
      array[$t$else modreq.is_decider() end) end and modreq.file_ok(p_name) $t$]),
    ('public.modification_request_file_allowed(text,boolean)', 'public.modification_request_file_allowed(text,boolean)', '5f11c5ddba73e210a1af905295a6a987', '3690d1c84ba73f0afad6ecddcdb43c96',
      array[$t$(not p_write and modreq.can_read_all()))$t$],
      array[$t$(not p_write and modreq.can_read_all())) and modreq.file_ok(p_name)$t$]),
    ('public.modification_request_comment(uuid,uuid,text)', 'public.modification_request_comment(uuid,uuid,text)', '380244b3c90cb4e7411bed800ff37d8c', 'b24d361340e85da33b16179df386cef5',
      array[$t$perform 1 from modreq.requests r where r.id = p_id and ($t$],
      array[$t$perform 1 from modreq.requests r where r.id = p_id and modreq.branch_ok(r.branch_id) and ($t$]),
    ('public.modification_request_followup_answer(uuid,text,text,timestamp with time zone)', 'public.modification_request_followup_answer(uuid,text,text,timestamp with time zone)', '14489e62db88f6dc58ce44e8feba38e0', '8165fc4f572e6e55f1c3b3d0ed24d074',
      array[$t$raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;$t$],
      array[$t$raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;
  if not modreq.branch_ok(r.branch_id) then raise exception 'هذا الطلب في فرع غير متاح لك' using errcode = '42501'; end if;$t$]),
    ('public.modification_request_followups(boolean)', 'public.modification_request_followups(boolean)', '1a3695dd6e62c27320780d4648cd04a9', '5df1a99700f351378cc2ffe9d8327aa4',
      array[$t$allowed boolean := modreq.mgr();$t$,
        $t$where everyone or created_by = me order$t$,
        $t$return jsonb_build_object('items', items,$t$],
      array[$t$allowed boolean := modreq.mgr(); here uuid[] := modreq.branches_here();$t$,
        $t$where (everyone or created_by = me) and modreq.in_here(branch_id, here) order$t$,
        $t$return jsonb_build_object('elsewhere', case when everyone then '[]'::jsonb else modreq.elsewhere('request') end, 'items', items,$t$]),
    ('public.modification_request_list(text)', 'public.modification_request_list(text)', '48b4b3af443b3d6f8e334ae4f7409349', '2078d65d3a7773e0b5188cad3bc768f4',
      array[$t$AS $function$
begin$t$,
        $t$return jsonb_build_object(
    'counts'$t$,
        $t$from modreq.requests),$t$,
        $t$where p_status is null or status = p_status order$t$],
      array[$t$AS $function$
declare here uuid[] := modreq.branches_here();
begin$t$,
        $t$return jsonb_build_object('many', here is null or cardinality(here) > 1,
    'counts'$t$,
        $t$from modreq.requests where modreq.in_here(branch_id, here)),$t$,
        $t$where (p_status is null or status = p_status) and modreq.in_here(branch_id, here) order$t$]),
    ('public.modification_request_mine()', 'public.modification_request_mine()', '28c91d7dc2fed3e7231cf0f8972bea7b', '8775b2b9ddf748a9982d6bd8ba721883',
      array[$t$declare me uuid := public.my_admin_id();$t$,
        $t$return jsonb_build_object('is_manager'$t$,
        $t$where created_by = me order$t$],
      array[$t$declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();$t$,
        $t$return jsonb_build_object('at', now(), 'many', here is null or cardinality(here) > 1, 'branch', modreq.branch_name(public.write_branch_id()), 'is_manager'$t$,
        $t$where created_by = me and modreq.in_here(branch_id, here) order$t$]),
    ('public.modification_request_talks(boolean)', 'public.modification_request_talks(boolean)', '826d6dc1ea8431471fca6028abf9aa43', '8f9963cfa53bf2ca1e9ec7bbbec0518c',
      array[$t$where every or x.created_by = me order$t$],
      array[$t$where (every or x.created_by = me) and modreq.in_here(x.branch_id, (select modreq.branches_here())) order$t$]),
    ('public.modification_request_notify_allowed(uuid)', 'public.modification_request_notify_allowed(uuid)', '60692c0a03bd5fecf7d8ba5529c033ea', 'fa921b0c449358e3caaf27f3d4508462',
      array[$t$if not found then return false;$t$],
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then return false;$t$]),
    ('public.modification_request_requeue(uuid)', 'public.modification_request_requeue(uuid)', 'ef49f9000e4799ca94df07f39c9b5cb1', '990bacd285727a58a5cc49013c754bbe',
      array[$t$if not found then raise exception 'الطلب مش موجود'$t$],
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then raise exception 'الطلب مش موجود'$t$]),
    ('public.modification_request_set_status(uuid,text,text)', 'public.modification_request_set_status(uuid,text,text)', '171683f0aaccfb778ec99ed80ff07c8e', '13a31009e389df6838cd3f14e3519760',
      array[$t$if not found then raise exception 'الطلب مش موجود'$t$],
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then raise exception 'الطلب مش موجود'$t$]),
    ('public.modification_request_submit(jsonb)', 'public.modification_request_submit(jsonb)', '2dbdec6ca7a05578fa2d1e05ee505bec', '50801a65086dcaef1f730268ea4b4332',
      array[$t$if to_regprocedure('public.active_branch_id()') is not null$t$,
        $t$execute 'select public.active_branch_id()' into bid;$t$],
      array[$t$if to_regprocedure('public.write_branch_id()') is not null$t$,
        $t$execute 'select public.write_branch_id()' into bid;$t$]),
    ('modreq.ask_inbox_merge(jsonb)', 'modreq.ask_inbox_merge(jsonb)', 'ca1899658af9f65425fdf6fe1c56da63', '09e3e09e5475c9294d5df304e389b868',
      array[$t$nine timestamptz; w int := 0;$t$,
        $t$own := modreq.is_decider() is true;$t$,
        $t$where not own and q.admin_id = me$t$,
        $t$where (own or q.admin_id = me) and q.thread_at$t$,
        $t$r.created_by = me mine, m.request_id
$t$,
        $t$where (z.added or z.request_id$t$,
        $t$where p.admin_id = me and p.removed_at is null and p.added_at$t$],
      array[$t$nine timestamptz; w int := 0; here uuid[];$t$,
        $t$own := modreq.is_decider() is true; here := modreq.branches_here();$t$,
        $t$where not own and q.admin_id = me and modreq.in_here(q.branch_id, here)$t$,
        $t$where (own or q.admin_id = me) and modreq.in_here(q.branch_id, here) and q.thread_at$t$,
        $t$r.created_by = me mine, m.request_id, coalesce(r.branch_id, q.branch_id) branch_id
$t$,
        $t$where modreq.in_here(z.branch_id, here) and (z.added or z.request_id$t$,
        $t$where p.admin_id = me and p.removed_at is null and modreq.in_here(modreq.item_branch(p.question_id, p.request_id), here) and p.added_at$t$]),
    ('public.support_typing_now()', 'public.support_typing_now()', '054cf3ab108b2ceceece0e6afdf946ff', 'bad137948acc73d377da92cf0339129e',
      array[$t$where t.until > now() and ($t$],
      array[$t$where t.until > now() and modreq.in_here(coalesce(q.branch_id, r.branch_id), (select modreq.branches_here())) and ($t$]),
    ('modreq.push_reminders(uuid)', 'modreq.push_reminders(uuid)', '03db95e542d8e1dca067951625024e28', 'f6955b5344e7ae87d1db7f5749dad90e',
      array[$t$then j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); end if;$t$],
      array[$t$then perform set_config('modreq.every_branch', 'on', true); j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); perform set_config('modreq.every_branch', '', true); end if;$t$]),
    ('modreq.push_due()', 'modreq.push_due()', 'bb08676794436aaa06ccd09684792433', '4bcf963bda8ef03c875a679f6400278b',
      array[$t$r jsonb := '[]'; mine jsonb;$t$,
        $t$mine := '[]'; seen :=$t$,
        $t$and modreq.push_waits(q) and a.at$t$,
        $t$select count(*) into n from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q);$t$,
        $t$select count(*) into n from modreq.questions q where q.finished_at$t$,
        $t$'d', qs is null)$t$],
      array[$t$r jsonb := '[]'; mine jsonb; brs uuid[]; br text;$t$,
        $t$mine := '[]'; brs := modreq.branches_of(p.admin_id); seen :=$t$,
        $t$and modreq.push_waits(q) and modreq.in_here(q.branch_id, brs) and a.at$t$,
        $t$select count(*), modreq.branch_names(array_agg(q.branch_id)) into n, br from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q) and modreq.in_here(q.branch_id, brs);$t$,
        $t$select count(*), modreq.branch_names(array_agg(q.branch_id)) into n, br from modreq.questions q where q.finished_at$t$,
        $t$'d', qs is null, 'b', br)$t$]),
    ('modreq.ask(uuid,text,text,text[],boolean,text[],bigint)', 'modreq.ask(uuid,text,text,text[],boolean,text[],bigint,uuid)', '6aba156eed1b21752b0e91b2176259b7', '9872532befb3719fad6d58ec2081ab43',
      array[$t$p_about bigint DEFAULT NULL::bigint)$t$,
        $t$ab uuid; pics$t$,
        $t$  perform pg_advisory_xact_lock($t$,
        $t$x.body = btrim(p_body);$t$,
        $t$remind_at, pictures, about_id)$t$,
        $t$pics, ab) returning$t$],
      array[$t$p_about bigint DEFAULT NULL::bigint, p_branch uuid DEFAULT NULL::uuid)$t$,
        $t$ab uuid; br uuid; pics$t$,
        $t$  br := modreq.ask_branch(p_admin, p_body, ab, p_branch);
  perform pg_advisory_xact_lock($t$,
        $t$x.body = btrim(p_body) and x.branch_id = br;$t$,
        $t$remind_at, pictures, about_id, branch_id)$t$,
        $t$pics, ab, br) returning$t$]),
    ('modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint)', 'modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint,uuid)', '0e83b1f22bf9865689393df0a2a487c2', '170579e8c158253b289d3a35061069bb',
      array[$t$p_about bigint DEFAULT NULL::bigint)$t$,
        $t$old boolean;$t$,
        $t$  perform pg_advisory_xact_lock($t$,
        $t$and q.body = btrim(p_body);$t$,
        $t$true, p_pictures, p_about);$t$],
      array[$t$p_about bigint DEFAULT NULL::bigint, p_branch uuid DEFAULT NULL::uuid)$t$,
        $t$old boolean; br uuid;$t$,
        $t$  br := modreq.ask_branch(p_admin, p_body, (select a.id from modreq.questions a where a.number = p_about), p_branch);
  perform pg_advisory_xact_lock($t$,
        $t$and q.body = btrim(p_body) and q.branch_id = br;$t$,
        $t$true, p_pictures, p_about, br);$t$])) v(sig, after, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجزء رقم % في % مش موجود مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    if r.after <> r.sig then execute 'drop function ' || r.sig; end if;   -- one parameter more: two versions of one name would make a call ambiguous
    execute d;
    if r.after <> r.sig then execute format('revoke all on function %s from public, anon, authenticated, service_role', r.after); end if;
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.after)) is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع', r.after; end if;
  end loop;
end $p$;

notify pgrst, 'reload schema';
-- <<< body <<<
do $do$ declare n bigint; q uuid; q2 uuid; s text; t text; v jsonb; r jsonb; c bigint; begin
  perform pg_temp.say('no function outside the file changed, and every one keeps its owner and rights', not exists (select 1 from defs b join pg_temp.now_defs() c using (sig) where b.a <> c.a) and not exists (select 1 from defs b join pg_temp.now_defs() c using (sig) where b.d <> c.d and b.sig ~ 'branch|decision|push_save|push_hours'));
  select count(*), count(*) filter (where branch_id = pg_temp.b('A')) into c, n from modreq.questions where body not like '_ تجربة فرع%'; perform pg_temp.say('count: questions of today, of them in the main branch', true, c || ' / ' || n);
  select count(*), count(*) filter (where branch_id = pg_temp.b('A')) into c, n from modreq.requests where body not like '_ تجربة فرع%'; perform pg_temp.say('count: requests of today, of them in the main branch', true, c || ' / ' || n);
  select count(*) into c from modreq.questions x where x.status = 'new' and modreq.branches_of(x.admin_id) <> '{}' and not modreq.in_here(x.branch_id, modreq.branches_of(x.admin_id)); perform pg_temp.say('count: open questions their person cannot see', c = 0, c::text);
  select string_agg(left(x.body, 1) || ':' || (select k from br where id = x.branch_id), ' ' order by x.number) into s from modreq.questions x where x.body like '_ تجربة فرع%'; perform pg_temp.say('the rows of before: the named request, the main branch, the person''s only branch', s = 'B:B A:A B:B', s);
  -- new ones
  n := modreq.ask(pg_temp.g('two'), 'B تجربة فرع: جديد', p_branch => pg_temp.b('B')); select id into q from modreq.questions where number = n; n := modreq.ask(pg_temp.g('none'), 'A تجربة فرع: جديد'); select id into q2 from modreq.questions where number = n; perform modreq.ask(pg_temp.g('cee'), 'C تجربة فرع: جديد');
  perform pg_temp.say('without a branch: the main one, or the person''s own', (select string_agg((select k from br where id = x.branch_id), ' ' order by x.number) from modreq.questions x where x.body like '_ تجربة فرع: جديد') = 'B A C');
  begin perform modreq.ask(pg_temp.g('none'), 'B تجربة فرع: مرفوض', p_branch => pg_temp.b('B')); s := 'accepted'; exception when others then s := sqlerrm; end; perform pg_temp.say('a branch the person does not work in is refused', s = 'هذا الشخص ليس من هذا الفرع', s);
  -- one person of two branches
  perform pg_temp.pick('two', 'A'); s := pg_temp.seen('two', 'public.claude_questions()', 'open'); v := pg_temp.rpc('two', 'select public.claude_questions()')::jsonb; perform pg_temp.say('two branches, the first picked: its questions only', s = 'A1' and v ->> 'many' = 'false', s);
  perform pg_temp.say('and the quiet line: how many and where, no words', jsonb_array_length(v -> 'elsewhere') = 1 and v -> 'elsewhere' -> 0 ->> 'n' = '2' and v -> 'elsewhere' -> 0 ->> 'branch_id' = pg_temp.b('B')::text and (v ->> 'elsewhere') not like '%تجربة فرع:%');
  s := pg_temp.rpc('two', format('select public.claude_question_comment(%L, gen_random_uuid(), null, ''رد تجربة'')', q)); perform pg_temp.say('an answer written before the switch is still accepted', s not like 'E: %');
  perform pg_temp.pick('two', 'B'); s := pg_temp.seen('two', 'public.claude_questions()', 'open'); t := pg_temp.seen('two', 'public.modification_request_mine()', 'items'); perform pg_temp.say('the other picked', s = 'B2' and t = 'B1', s || ' / ' || t);
  -- a reply and another status under a request of the branch that is not picked (everything here has one clock time, so «since» is moved back; the function goes with the rollback)
  perform pg_temp.pick('two', 'A'); select number into n from modreq.requests where body like 'B تجربة فرع%'; perform modreq.request_reply(n, 'رد تجربة'); create or replace function modreq.replies_since() returns timestamptz language sql stable as $f$ select now() - interval '1 second' $f$;
  v := pg_temp.rpc('two', 'select public.claude_questions()')::jsonb -> 'elsewhere'; perform pg_temp.say('a new reply under a request: counted in the line', jsonb_array_length(v) = 1 and v -> 0 ->> 'replies' = '1' and v -> 0 ->> 'n' = '2' and v -> 0 ->> 'go' = 'request' and v::text not like '%رد تجربة%', (v -> 0 ->> 'n') || ' / ' || (v -> 0 ->> 'replies'));
  perform pg_temp.pick('two', 'B'); perform pg_temp.rpc('two', 'select public.support_replies_seen(''request'', now())'); perform pg_temp.pick('two', 'A');
  v := pg_temp.rpc('two', 'select public.claude_questions()')::jsonb -> 'elsewhere'; perform pg_temp.say('seen in its branch: not counted any more', v -> 0 ->> 'replies' = '0', v -> 0 ->> 'replies'); perform pg_temp.pick('two', 'B');
  -- somebody who may not see the branch
  update public.admin_branches set branch_id = pg_temp.b('C') where admin_id = pg_temp.g('bee'); s := pg_temp.seen('bee', 'public.claude_questions()', 'open'); v := pg_temp.rpc('bee', 'select public.claude_questions()')::jsonb; perform pg_temp.say('moved to another branch: nothing of the old one, and no line', s = '' and v -> 'elsewhere' = '[]', s);
  select id into q2 from modreq.questions where admin_id = pg_temp.g('bee'); s := pg_temp.rpc('bee', format('select public.claude_question_comment(%L, gen_random_uuid(), null, ''رد تجربة'')', q2)); perform pg_temp.say('and answering it is refused', s = 'E: السؤال ده مش موجود', s);
  -- requests
  r := pg_temp.rpc('none', $q$select public.modification_request_submit('{"body":"A تجربة فرع: طلب من غير فرع"}')$q$)::jsonb; perform pg_temp.rpc('cee', $q$select public.modification_request_submit('{"body":"C تجربة فرع: طلب الفرع التالت"}')$q$);
  s := pg_temp.seen('man', 'public.modification_request_list(null)', 'items'); perform pg_temp.say('a manager of the second branch: its requests only', s = 'B1', s);
  s := pg_temp.rpc('man', format('select public.modification_request_set_status(%L, ''done'', '''')', r ->> 'id')); perform pg_temp.say('and no status in another branch', s = 'E: الطلب مش موجود', s);
  s := pg_temp.seen('own', 'public.modification_request_list(null)', 'items'); v := pg_temp.rpc('own', 'select public.modification_request_list(null)')::jsonb; perform pg_temp.say('«كل الفروع»: all, each with the name of its branch', s = 'A1 B1 C1' and v ->> 'many' = 'true' and not exists (select 1 from jsonb_array_elements(v -> 'items') x where coalesce(x ->> 'branch_name', '') = ''), s);
  perform pg_temp.pick('own', 'C'); s := pg_temp.seen('own', 'public.modification_request_list(null)', 'items'); v := pg_temp.rpc('own', 'select public.modification_request_list(null)')::jsonb; perform pg_temp.say('one picked: its rows and its number', s = 'C1' and v -> 'counts' ->> 'all' = '1', s);
  s := pg_temp.rpc('none', 'select modreq.elsewhere(''question'')'); perform pg_temp.say('the helpers are not callable from the app', s like 'E: permission denied%', s);
end $do$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $p$ declare r record; d text; h text; i int; begin
  for r in select * from (values
    ('modreq.ask_json(modreq.questions)', 'modreq.ask_json(modreq.questions)', '67ab97ee13c7e1f2e02dcf596b04e741', '20157e16875857512f6435e1fc28a0fb',
      array[$t$jsonb_build_object('branch', modreq.branch_name(q.branch_id), 'id', q.id, 'number', q.number, 'body', q.body, 'why'$t$],
      array[$t$jsonb_build_object('id', q.id, 'number', q.number, 'body', q.body, 'why'$t$]),
    ('modreq.q_line(modreq.questions)', 'modreq.q_line(modreq.questions)', '78a97cd933c27d327f4296a033a7d51f', '2ea2aa2257378eb24996b286e632f2d7',
      array[$t$jsonb_build_object('branch', modreq.branch_name(q.branch_id), 'id', q.id, 'number', q.number, 'who'$t$],
      array[$t$jsonb_build_object('id', q.id, 'number', q.number, 'who'$t$]),
    ('modreq.row_json(modreq.requests,boolean)', 'modreq.row_json(modreq.requests,boolean)', '5bf092684d581de23163913b82c18f04', '915cd5ae95085d246657f95ce43d79d1',
      array[$t$'branch_name', coalesce(nullif(r.branch_name, ''), modreq.branch_name(r.branch_id))$t$],
      array[$t$'branch_name', r.branch_name$t$]),
    ('modreq.shared_items(uuid)', 'modreq.shared_items(uuid)', '77f915a2a3fe46e3d217854862787194', 'd4b74433dc71a4e4355890db5400e0a8',
      array[$t$where i.admin_id = p_me and i.removed_at is null and modreq.in_here(modreq.item_branch(i.question_id, i.request_id), (select modreq.branches_here())) order$t$,
        $t$'type', 'request', 'branch', modreq.branch_name(r.branch_id),$t$,
        $t$'type', 'question', 'branch', modreq.branch_name(q.branch_id),$t$],
      array[$t$where i.admin_id = p_me and i.removed_at is null order$t$,
        $t$'type', 'request',$t$,
        $t$'type', 'question',$t$]),
    ('modreq.on_item(uuid,uuid)', 'modreq.on_item(uuid,uuid)', '30bb292b0302eb7a3af483353307bcac', '1149ea9758bd986e9e50493844e851ea',
      array[$t$(p.question_id = p_question or p.request_id = p_request) and modreq.branch_ok(modreq.item_branch(p_question, p_request)))$t$],
      array[$t$(p.question_id = p_question or p.request_id = p_request))$t$]),
    ('public.claude_questions()', 'public.claude_questions()', '03e7f832ea622a5ba94217d77fe96db6', '284975b8c845ed25e15c8ccea028dc10',
      array[$t$x.status <> 'new' and not x.search_only and modreq.in_here(x.branch_id, here) order$t$,
        $t$q.status = 'new' and not q.search_only and modreq.in_here(q.branch_id, here))$t$,
        $t$'shared', modreq.shared_items(me), 'many', here is null or cardinality(here) > 1, 'elsewhere', modreq.elsewhere('question'), 'at', now(),$t$,
        $t$declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();$t$],
      array[$t$x.status <> 'new' and not x.search_only order$t$,
        $t$q.status = 'new' and not q.search_only)$t$,
        $t$'shared', modreq.shared_items(me),$t$,
        $t$declare me uuid := public.my_admin_id();$t$]),
    ('public.claude_questions_all()', 'public.claude_questions_all()', 'a195481a23e9e59e9e0e112faf52fee4', '2eb8ddc08f612318c8f5fcabb5de1591',
      array[$t$where not x.search_only and modreq.in_here(x.branch_id, here) order$t$,
        $t$jsonb_build_object('many', here is null or cardinality(here) > 1, 'waiting', (select count(*) from modreq.questions w where w.status = 'new' and modreq.in_here(w.branch_id, here)),$t$,
        $t$AS $function$
declare here uuid[] := modreq.branches_here();
begin$t$],
      array[$t$where not x.search_only order$t$,
        $t$jsonb_build_object('waiting', (select count(*) from modreq.questions where status = 'new'),$t$,
        $t$AS $function$
begin$t$]),
    ('public.claude_questions_seen()', 'public.claude_questions_seen()', 'ed8e43befae98072e0f71abfd50016ac', '8882a314a060410a7efb9810a3552ac0',
      array[$t$and status = 'new' and seen_at is null and modreq.in_here(branch_id, (select modreq.branches_here()));$t$],
      array[$t$and status = 'new' and seen_at is null;$t$]),
    ('public.claude_question_comment(uuid,uuid,text,text,text,jsonb)', 'public.claude_question_comment(uuid,uuid,text,text,text,jsonb)', '3d236ffb9c85fdc1589be1c3e7659fb7', 'ae91c618147a09e6313c39861d37f0a0',
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$where id = p_id and admin_id = me for update;$t$]),
    ('public.claude_question_done(uuid)', 'public.claude_question_done(uuid)', '6d2f49f883693287d5ae14e748bf8d06', '3aeab82992a4930e698f86f2dd9c30fc',
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$where id = p_id and admin_id = me for update;$t$]),
    ('public.claude_question_answer(uuid,text,text,text)', 'public.claude_question_answer(uuid,text,text,text)', 'a29337842fe859e7fcde5600410e3292', '233835f234304fc915cff05211aaacdf',
      array[$t$where id = p_id and admin_id = me and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$where id = p_id and admin_id = me for update;$t$]),
    ('public.claude_question_answer_files(uuid,text,text,text,jsonb)', 'public.claude_question_answer_files(uuid,text,text,text,jsonb)', 'f5070a48a1a633978e449f3ce935969f', '0c048a0ece2305ad45c126766d7d6cdf',
      array[$t$admin_id = public.my_admin_id() and modreq.branch_ok(branch_id) for update;$t$],
      array[$t$admin_id = public.my_admin_id() for update;$t$]),
    ('public.claude_question_message(uuid,uuid,text,text)', 'public.claude_question_message(uuid,uuid,text,text)', '3eff43b0f66a4ec782bab3a78ce13003', '4686cfe8ad4c91d0b342315c4d434079',
      array[$t$where x.id = p_id and not x.search_only and modreq.branch_ok(x.branch_id) and ($t$],
      array[$t$where x.id = p_id and not x.search_only and ($t$]),
    ('public.claude_question_docs(boolean)', 'public.claude_question_docs(boolean)', '1cef3b1ee9740b55dd895013795ab703', '89838a0c1eb4022387c77aa9ba74290c',
      array[$t$where (every or q.admin_id = me) and modreq.in_here(q.branch_id, (select modreq.branches_here())))$t$],
      array[$t$where every or q.admin_id = me)$t$]),
    ('public.claude_question_doc_allowed(text)', 'public.claude_question_doc_allowed(text)', 'a63f0e86b634e73860a913d3becedaca', 'a199388dc5948b8f0e2cb2864f767873',
      array[$t$where d.path = p_name and modreq.branch_ok(q.branch_id) and ($t$],
      array[$t$where d.path = p_name and ($t$]),
    ('public.claude_question_picture_allowed(text)', 'public.claude_question_picture_allowed(text)', 'f4795d3f0a48a5c22355e66ea441a9e6', '541a8218caeb343a4e4e8c457d73802e',
      array[$t$where p_name = any(q.pictures) and modreq.branch_ok(q.branch_id) and ($t$],
      array[$t$where p_name = any(q.pictures) and ($t$]),
    ('public.claude_question_file_allowed(text,boolean)', 'public.claude_question_file_allowed(text,boolean)', 'ef725e0e5f6b2f9d8b1c26f9adf10962', '43d24d14a06d43ea24c8511caf7f9a4d',
      array[$t$not p_write and modreq.is_decider() end and modreq.file_ok(p_name) $t$],
      array[$t$not p_write and modreq.is_decider() end $t$]),
    ('public.claude_shared_file_allowed(text,text)', 'public.claude_shared_file_allowed(text,text)', 'abca2c23bb4722aa37aaca15bedc4e0d', '479166b67dfa24af082a71e488efacfa',
      array[$t$and p.removed_at is null and modreq.branch_ok(modreq.item_branch(p.question_id, p.request_id)) and case$t$],
      array[$t$and p.removed_at is null and case$t$]),
    ('public.claude_person_set(text,uuid,uuid,boolean)', 'public.claude_person_set(text,uuid,uuid,boolean)', '8a4f015bf6b2c70632e647c5754fb451', '08995b0e7d9c9b905ec1123ba22e3954',
      array[$t$then raise exception 'الحساب ده موقوف'; end if;
    if not modreq.in_here(modreq.item_branch(q, r), modreq.branches_of(p_admin)) then raise exception 'هذا الشخص ليس من فرع هذا الموضوع'; end if;$t$],
      array[$t$then raise exception 'الحساب ده موقوف'; end if;$t$]),
    ('public.modification_request_files(boolean)', 'public.modification_request_files(boolean)', '46e0a4b6a07ac400d487fd3a59f58b50', 'bf08ce1af2439d05f8cdbfff3eb5e78e',
      array[$t$else x.path like me || '/%' end and modreq.in_here(modreq.item_branch(x.question_id, x.request_id), (select modreq.branches_here())) order$t$],
      array[$t$else x.path like me || '/%' end order$t$]),
    ('public.modification_request_attachment_allowed(text,boolean)', 'public.modification_request_attachment_allowed(text,boolean)', 'bedc0a9583ca0200f86bc6ace1ae3992', '2dfeb3b518e9b1c5f86dfc8ca743ec34',
      array[$t$else modreq.is_decider() end) end and modreq.file_ok(p_name) $t$],
      array[$t$else modreq.is_decider() end) end $t$]),
    ('public.modification_request_file_allowed(text,boolean)', 'public.modification_request_file_allowed(text,boolean)', '3690d1c84ba73f0afad6ecddcdb43c96', '5f11c5ddba73e210a1af905295a6a987',
      array[$t$(not p_write and modreq.can_read_all())) and modreq.file_ok(p_name)$t$],
      array[$t$(not p_write and modreq.can_read_all()))$t$]),
    ('public.modification_request_comment(uuid,uuid,text)', 'public.modification_request_comment(uuid,uuid,text)', 'b24d361340e85da33b16179df386cef5', '380244b3c90cb4e7411bed800ff37d8c',
      array[$t$perform 1 from modreq.requests r where r.id = p_id and modreq.branch_ok(r.branch_id) and ($t$],
      array[$t$perform 1 from modreq.requests r where r.id = p_id and ($t$]),
    ('public.modification_request_followup_answer(uuid,text,text,timestamp with time zone)', 'public.modification_request_followup_answer(uuid,text,text,timestamp with time zone)', '8165fc4f572e6e55f1c3b3d0ed24d074', '14489e62db88f6dc58ce44e8feba38e0',
      array[$t$raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;
  if not modreq.branch_ok(r.branch_id) then raise exception 'هذا الطلب في فرع غير متاح لك' using errcode = '42501'; end if;$t$],
      array[$t$raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;$t$]),
    ('public.modification_request_followups(boolean)', 'public.modification_request_followups(boolean)', '5df1a99700f351378cc2ffe9d8327aa4', '1a3695dd6e62c27320780d4648cd04a9',
      array[$t$return jsonb_build_object('elsewhere', case when everyone then '[]'::jsonb else modreq.elsewhere('request') end, 'items', items,$t$,
        $t$where (everyone or created_by = me) and modreq.in_here(branch_id, here) order$t$,
        $t$allowed boolean := modreq.mgr(); here uuid[] := modreq.branches_here();$t$],
      array[$t$return jsonb_build_object('items', items,$t$,
        $t$where everyone or created_by = me order$t$,
        $t$allowed boolean := modreq.mgr();$t$]),
    ('public.modification_request_list(text)', 'public.modification_request_list(text)', '2078d65d3a7773e0b5188cad3bc768f4', '48b4b3af443b3d6f8e334ae4f7409349',
      array[$t$where (p_status is null or status = p_status) and modreq.in_here(branch_id, here) order$t$,
        $t$from modreq.requests where modreq.in_here(branch_id, here)),$t$,
        $t$return jsonb_build_object('many', here is null or cardinality(here) > 1,
    'counts'$t$,
        $t$AS $function$
declare here uuid[] := modreq.branches_here();
begin$t$],
      array[$t$where p_status is null or status = p_status order$t$,
        $t$from modreq.requests),$t$,
        $t$return jsonb_build_object(
    'counts'$t$,
        $t$AS $function$
begin$t$]),
    ('public.modification_request_mine()', 'public.modification_request_mine()', '8775b2b9ddf748a9982d6bd8ba721883', '28c91d7dc2fed3e7231cf0f8972bea7b',
      array[$t$where created_by = me and modreq.in_here(branch_id, here) order$t$,
        $t$return jsonb_build_object('at', now(), 'many', here is null or cardinality(here) > 1, 'branch', modreq.branch_name(public.write_branch_id()), 'is_manager'$t$,
        $t$declare me uuid := public.my_admin_id(); here uuid[] := modreq.branches_here();$t$],
      array[$t$where created_by = me order$t$,
        $t$return jsonb_build_object('is_manager'$t$,
        $t$declare me uuid := public.my_admin_id();$t$]),
    ('public.modification_request_talks(boolean)', 'public.modification_request_talks(boolean)', '8f9963cfa53bf2ca1e9ec7bbbec0518c', '826d6dc1ea8431471fca6028abf9aa43',
      array[$t$where (every or x.created_by = me) and modreq.in_here(x.branch_id, (select modreq.branches_here())) order$t$],
      array[$t$where every or x.created_by = me order$t$]),
    ('public.modification_request_notify_allowed(uuid)', 'public.modification_request_notify_allowed(uuid)', 'fa921b0c449358e3caaf27f3d4508462', '60692c0a03bd5fecf7d8ba5529c033ea',
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then return false;$t$],
      array[$t$if not found then return false;$t$]),
    ('public.modification_request_requeue(uuid)', 'public.modification_request_requeue(uuid)', '990bacd285727a58a5cc49013c754bbe', 'ef49f9000e4799ca94df07f39c9b5cb1',
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then raise exception 'الطلب مش موجود'$t$],
      array[$t$if not found then raise exception 'الطلب مش موجود'$t$]),
    ('public.modification_request_set_status(uuid,text,text)', 'public.modification_request_set_status(uuid,text,text)', '13a31009e389df6838cd3f14e3519760', '171683f0aaccfb778ec99ed80ff07c8e',
      array[$t$if not found or not modreq.branch_ok(r.branch_id) then raise exception 'الطلب مش موجود'$t$],
      array[$t$if not found then raise exception 'الطلب مش موجود'$t$]),
    ('public.modification_request_submit(jsonb)', 'public.modification_request_submit(jsonb)', '50801a65086dcaef1f730268ea4b4332', '2dbdec6ca7a05578fa2d1e05ee505bec',
      array[$t$execute 'select public.write_branch_id()' into bid;$t$,
        $t$if to_regprocedure('public.write_branch_id()') is not null$t$],
      array[$t$execute 'select public.active_branch_id()' into bid;$t$,
        $t$if to_regprocedure('public.active_branch_id()') is not null$t$]),
    ('modreq.ask_inbox_merge(jsonb)', 'modreq.ask_inbox_merge(jsonb)', '09e3e09e5475c9294d5df304e389b868', 'ca1899658af9f65425fdf6fe1c56da63',
      array[$t$where p.admin_id = me and p.removed_at is null and modreq.in_here(modreq.item_branch(p.question_id, p.request_id), here) and p.added_at$t$,
        $t$where modreq.in_here(z.branch_id, here) and (z.added or z.request_id$t$,
        $t$r.created_by = me mine, m.request_id, coalesce(r.branch_id, q.branch_id) branch_id
$t$,
        $t$where (own or q.admin_id = me) and modreq.in_here(q.branch_id, here) and q.thread_at$t$,
        $t$where not own and q.admin_id = me and modreq.in_here(q.branch_id, here)$t$,
        $t$own := modreq.is_decider() is true; here := modreq.branches_here();$t$,
        $t$nine timestamptz; w int := 0; here uuid[];$t$],
      array[$t$where p.admin_id = me and p.removed_at is null and p.added_at$t$,
        $t$where (z.added or z.request_id$t$,
        $t$r.created_by = me mine, m.request_id
$t$,
        $t$where (own or q.admin_id = me) and q.thread_at$t$,
        $t$where not own and q.admin_id = me$t$,
        $t$own := modreq.is_decider() is true;$t$,
        $t$nine timestamptz; w int := 0;$t$]),
    ('public.support_typing_now()', 'public.support_typing_now()', 'bad137948acc73d377da92cf0339129e', '054cf3ab108b2ceceece0e6afdf946ff',
      array[$t$where t.until > now() and modreq.in_here(coalesce(q.branch_id, r.branch_id), (select modreq.branches_here())) and ($t$],
      array[$t$where t.until > now() and ($t$]),
    ('modreq.push_reminders(uuid)', 'modreq.push_reminders(uuid)', 'f6955b5344e7ae87d1db7f5749dad90e', '03db95e542d8e1dca067951625024e28',
      array[$t$then perform set_config('modreq.every_branch', 'on', true); j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); perform set_config('modreq.every_branch', '', true); end if;$t$],
      array[$t$then j := modreq.ask_inbox_merge('{"notices":[],"unread":0}'); end if;$t$]),
    ('modreq.push_due()', 'modreq.push_due()', '4bcf963bda8ef03c875a679f6400278b', 'bb08676794436aaa06ccd09684792433',
      array[$t$'d', qs is null, 'b', br)$t$,
        $t$select count(*), modreq.branch_names(array_agg(q.branch_id)) into n, br from modreq.questions q where q.finished_at$t$,
        $t$select count(*), modreq.branch_names(array_agg(q.branch_id)) into n, br from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q) and modreq.in_here(q.branch_id, brs);$t$,
        $t$and modreq.push_waits(q) and modreq.in_here(q.branch_id, brs) and a.at$t$,
        $t$mine := '[]'; brs := modreq.branches_of(p.admin_id); seen :=$t$,
        $t$r jsonb := '[]'; mine jsonb; brs uuid[]; br text;$t$],
      array[$t$'d', qs is null)$t$,
        $t$select count(*) into n from modreq.questions q where q.finished_at$t$,
        $t$select count(*) into n from modreq.questions q where q.admin_id = p.admin_id and modreq.push_waits(q);$t$,
        $t$and modreq.push_waits(q) and a.at$t$,
        $t$mine := '[]'; seen :=$t$,
        $t$r jsonb := '[]'; mine jsonb;$t$]),
    ('modreq.ask(uuid,text,text,text[],boolean,text[],bigint,uuid)', 'modreq.ask(uuid,text,text,text[],boolean,text[],bigint)', '9872532befb3719fad6d58ec2081ab43', '6aba156eed1b21752b0e91b2176259b7',
      array[$t$pics, ab, br) returning$t$,
        $t$remind_at, pictures, about_id, branch_id)$t$,
        $t$x.body = btrim(p_body) and x.branch_id = br;$t$,
        $t$  br := modreq.ask_branch(p_admin, p_body, ab, p_branch);
  perform pg_advisory_xact_lock($t$,
        $t$ab uuid; br uuid; pics$t$,
        $t$p_about bigint DEFAULT NULL::bigint, p_branch uuid DEFAULT NULL::uuid)$t$],
      array[$t$pics, ab) returning$t$,
        $t$remind_at, pictures, about_id)$t$,
        $t$x.body = btrim(p_body);$t$,
        $t$  perform pg_advisory_xact_lock($t$,
        $t$ab uuid; pics$t$,
        $t$p_about bigint DEFAULT NULL::bigint)$t$]),
    ('modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint,uuid)', 'modreq.ask_files(uuid,text,jsonb,text,text[],boolean,text[],bigint)', '170579e8c158253b289d3a35061069bb', '0e83b1f22bf9865689393df0a2a487c2',
      array[$t$true, p_pictures, p_about, br);$t$,
        $t$and q.body = btrim(p_body) and q.branch_id = br;$t$,
        $t$  br := modreq.ask_branch(p_admin, p_body, (select a.id from modreq.questions a where a.number = p_about), p_branch);
  perform pg_advisory_xact_lock($t$,
        $t$old boolean; br uuid;$t$,
        $t$p_about bigint DEFAULT NULL::bigint, p_branch uuid DEFAULT NULL::uuid)$t$],
      array[$t$true, p_pictures, p_about);$t$,
        $t$and q.body = btrim(p_body);$t$,
        $t$  perform pg_advisory_xact_lock($t$,
        $t$old boolean;$t$,
        $t$p_about bigint DEFAULT NULL::bigint)$t$])) v(sig, after, was, became, old, new) loop
    select md5(p.prosrc) into h from pg_proc p where p.oid = to_regprocedure(r.sig);
    if h is distinct from r.was then raise exception 'الملف مش مطبق، أو الدالة % مش زي المتوقع (md5 %)', r.sig, h; end if;
    d := pg_get_functiondef(r.sig::regprocedure);
    for i in 1 .. array_length(r.old, 1) loop
      if length(d) - length(replace(d, r.old[i], '')) <> length(r.old[i]) then raise exception 'الجزء رقم % في % مش موجود مرة واحدة', i, r.sig; end if;
      d := replace(d, r.old[i], r.new[i]);
    end loop;
    if r.after <> r.sig then execute 'drop function ' || r.sig; end if;   -- one parameter less: two versions of one name would make a call ambiguous
    execute d;
    if r.after <> r.sig then execute format('revoke all on function %s from public, anon, authenticated, service_role', r.after); end if;
    if (select md5(p.prosrc) from pg_proc p where p.oid = to_regprocedure(r.after)) is distinct from r.became then raise exception 'الدالة % بعد التعديل مش زي المتوقع', r.after; end if;
  end loop;
end $p$;
drop index modreq.requests_branch, modreq.questions_branch;
drop trigger a_branch on modreq.questions;
drop trigger status_signal on modreq.requests;
alter table modreq.questions drop column branch_id;
alter table modreq.requests alter column branch_id drop not null, alter column branch_id drop default;
update modreq.requests set branch_id = null where branch_name = '';
drop function modreq.branch_name(uuid), modreq.branch_names(uuid[]), modreq.in_here(uuid, uuid[]), modreq.branches_here(), modreq.branch_ok(uuid), modreq.branches_of(uuid), modreq.item_branch(uuid, uuid), modreq.file_ok(text), modreq.question_branch(uuid, text, uuid), modreq.ask_branch(uuid, text, uuid, uuid), modreq.question_branch_fill(), modreq.new_replies(uuid), public.support_replies_seen(text, timestamptz), modreq.status_signal(), modreq.elsewhere(text), modreq.replies_since();
drop table modreq.looked;
do $$ begin if to_regclass('public.branch_rules') is not null then delete from public.branch_rules where table_name = 'modreq.looked'; end if; end $$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
select pg_temp.say('after the rollback file: every function as before, with the same rights', not exists (select 1 from defs b full join pg_temp.now_defs() c using (sig) where b.d is distinct from c.d or b.a is distinct from c.a));
select pg_temp.say('and every row of today, letter by letter; a request without a branch has none again', not exists (select 1 from rows_before b where b.h is distinct from (case b.t when 'q' then (select md5(q::text) from modreq.questions q where q.id = b.id) else (select md5(r::text) from modreq.requests r where r.id = b.id) end))
  and (select count(*) from no_branch) = (select count(*) from modreq.requests r where r.branch_id is null));
select case when ok then 'PASS' else 'FAIL' end result, step, actual from dry order by ok, n;
rollback;
