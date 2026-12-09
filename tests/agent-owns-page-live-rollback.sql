-- Live dry-run of 20261209100000_agent_owns_page.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept
-- (no setting, no log row, no function). Output: ONE table (step, expected, actual, ok). Accounts are shown as codes only.
--   A1 a plain reception account → social_agent_owns('get') refused (GM / super admin only)
--   A2 the same account → 'set' refused, nothing changed
--   A3 anon → permission denied
--   A4 the general manager (or the super admin when there is no GM) → 'get' = the stored switch (false / false after this migration
--      unless a row already existed)
--   A5 GM → set Sono = agent → agent_owns.sono true + 1 log row with GM's name
--   A6 service_role (the clinic-reception-agent edge function) → flags v2: agent_owns.sono true, dashboard_autoreply.sono false
--   A7 super admin → set Sono back = dashboard (other direction) → agent_owns.sono false + 2 log rows, last by SA
--   A8 flags v2 after A7: dashboard_autoreply follows the live autopilot.messages; no top-level sono / dr_dina keys
--   A9 authenticated (GM) cannot call the agent's flags RPC directly
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «مين بيرد على الرسايل؟» — the WhatsApp agent takes over a page's Messenger / Instagram replies (main chat 8, 2026-12-09: the agent will
-- start answering Dr. Dina's page and a customer must never get two replies). Finding (on main 3ded6700): nothing in the dashboard
-- read social_settings 'agent_messages'; the dashboard's automatic replies follow social_settings 'autopilot'.messages (on for BOTH
-- pages unless it is false), and the follow-up reminder (meta-comments/messages.ts sendFlowReminders) has no switch at all.
--   * social_settings 'agent_owns' = {"sono": bool, "dr_dina": bool} — «the agent is the one replying on this page». Default false
--     for both: NO change in behaviour until the owner turns a page over. When true for a page, meta-comments sends no automatic reply
--     and no reminder on that page (it keeps syncing the inbox; staff manual replies work as before) — the edge function change is in
--     the same PR.
--   * public.social_agent_owns(action, payload) — 'get' / 'set' {page, agent_owns, note}: the general manager or the super admin only
--     (anyone else: refused). Every change is logged in public.social_agent_owns_log (who / when / what / note).
--   * public.clinic_reception_agent_messages_flags() — what the agent reads (service_role only, unchanged) — now says exactly one
--     thing per field (version 2): agent_owns per page, and dashboard_autoreply per page (= autopilot.messages AND NOT agent_owns);
--     the old top-level "sono" / "dr_dina" are REMOVED from the answer on purpose («وكيل الواتساب 2», 2026-12-09): the live agent reads
--     them as «the agent answers this page», so with them absent it stays silent (fail closed) until it reads agent_owns.
-- Removed (needs the owner's OK, rule 11): the top-level "sono" / "dr_dina" keys of clinic_reception_agent_messages_flags() — see above.
-- Rollback: supabase/rollbacks/20261209100000_agent_owns_page.rollback.sql
-- Live dry-run (rolled back): tests/agent-owns-page-live-rollback.sql
do $$ begin
  if to_regclass('public.social_settings') is null or to_regprocedure('public.clinic_reception_agent_messages_flags()') is null then
    raise exception 'طبّق 20261207730000 (agent_messages_flags) الأول'; end if;
  if to_regprocedure('public.social_agent_owns(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into public.social_settings(key, value) values ('agent_owns', '{"sono": false, "dr_dina": false}') on conflict (key) do nothing;

create table public.social_agent_owns_log (
  id bigserial primary key,
  page text not null check (page in ('sono', 'dr_dina')),
  agent_owns boolean not null,
  note text check (note is null or length(note) <= 300),
  changed_by uuid not null references public.admins(id),
  changed_at timestamptz not null default now()
);
alter table public.social_agent_owns_log enable row level security;
revoke all on public.social_agent_owns_log from public, anon, authenticated;

-- the stored switch, read defensively: a missing row / key / non-boolean value = false (the dashboard keeps replying)
create function public.social_agent_owns_value() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
    'sono',    coalesce(case when jsonb_typeof(v->'sono') = 'boolean' then (v->>'sono')::boolean end, false),
    'dr_dina', coalesce(case when jsonb_typeof(v->'dr_dina') = 'boolean' then (v->>'dr_dina')::boolean end, false))
  from (select (select s.value from public.social_settings s where s.key = 'agent_owns') v) x
$$;
revoke all on function public.social_agent_owns_value() from public, anon, authenticated;

create function public.social_agent_owns(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); pg text; v boolean; cur jsonb; ap boolean;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  if not (coalesce(public.has_role('general_manager'), false) or coalesce(public.has_role('super_admin'), false)) then
    raise exception 'تغيير «مين بيرد على الرسايل» للمدير العام أو السوبر أدمن بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'set' then
    pg := p->>'page';
    if pg is null or pg not in ('sono', 'dr_dina') then raise exception 'اختار الصفحة'; end if;
    if coalesce(jsonb_typeof(p->'agent_owns'), '') <> 'boolean' then raise exception 'حدد مين هيرد'; end if;
    v := (p->>'agent_owns')::boolean;
    cur := public.social_agent_owns_value();
    if (cur->>pg)::boolean is distinct from v then
      insert into public.social_settings(key, value, updated_at) values ('agent_owns', cur || jsonb_build_object(pg, v), now())
        on conflict (key) do update set value = public.social_agent_owns_value() || jsonb_build_object(pg, v), updated_at = now();
      insert into public.social_agent_owns_log(page, agent_owns, note, changed_by)
        values (pg, v, nullif(left(btrim(coalesce(p->>'note', '')), 300), ''), me);
    end if;
  elsif p_action <> 'get' then
    raise exception 'إجراء غير معروف';
  end if;
  select coalesce((select s.value->>'messages' from public.social_settings s where s.key = 'autopilot'), 'true') <> 'false' into ap;
  cur := public.social_agent_owns_value();
  return jsonb_build_object('agent_owns', cur, 'autopilot_messages', ap,
    'dashboard_autoreply', jsonb_build_object('sono', ap and not (cur->>'sono')::boolean, 'dr_dina', ap and not (cur->>'dr_dina')::boolean),
    'log', coalesce((select jsonb_agg(jsonb_build_object('page', l.page, 'agent_owns', l.agent_owns, 'note', l.note,
                       'by', (select a.name from public.admins a where a.id = l.changed_by), 'at', l.changed_at) order by l.changed_at desc, l.id desc)
                     from (select * from public.social_agent_owns_log order by changed_at desc, id desc limit 20) l), '[]'::jsonb));
end $$;
revoke all on function public.social_agent_owns(text, jsonb) from public, anon;
grant execute on function public.social_agent_owns(text, jsonb) to authenticated;

-- what the agent reads (through the clinic-reception-agent edge function, service_role only): one meaning per field
create or replace function public.clinic_reception_agent_messages_flags() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with o as (select public.social_agent_owns_value() v),
       a as (select coalesce((select s.value->>'messages' from public.social_settings s where s.key = 'autopilot'), 'true') <> 'false' on_)
  select jsonb_build_object(
    'version', 2,
    'agent_owns', o.v,
    'dashboard_autoreply', jsonb_build_object('sono', a.on_ and not (o.v->>'sono')::boolean, 'dr_dina', a.on_ and not (o.v->>'dr_dina')::boolean),
    'changed_at', (select max(l.changed_at) from public.social_agent_owns_log l),
    'changed_by', (select a2.name from public.social_agent_owns_log l join public.admins a2 on a2.id = l.changed_by order by l.changed_at desc, l.id desc limit 1))
  from o, a
$$;
revoke all on function public.clinic_reception_agent_messages_flags() from public, anon, authenticated;
grant execute on function public.clinic_reception_agent_messages_flags() to service_role;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_uid uuid; gm_uid uuid; sa_uid uuid; gm_name text; sa_name text; r jsonb; err text; v0 jsonb; ap boolean; n int;
begin
  select xr_a.user_id into rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  select a.user_id, a.name into sa_uid, sa_name from public.admins a
   where a.active and a.user_id is not null and a.role = 'super_admin' order by a.created_at, a.id limit 1;
  select a.user_id, a.name into gm_uid, gm_name from public.admins a
   where a.active and a.user_id is not null
     and (a.role = 'general_manager' or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'general_manager'))
   order by a.created_at, a.id limit 1;
  if gm_uid is null then gm_uid := sa_uid; gm_name := sa_name; end if;
  select coalesce((select s.value->>'messages' from public.social_settings s where s.key = 'autopilot'), 'true') <> 'false' into ap;
  v0 := public.social_agent_owns_value();

  -- A1 / A2 plain reception
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(rec_uid::text, ''), true);
  set local role authenticated;
  begin r := public.social_agent_owns('get'); err := 'allowed';
  exception when others then err := sqlstate || ' ' || sqlerrm; end;
  reset role;
  insert into dry values ('A1 plain reception get (account ' || left(coalesce(rec_uid::text, 'none'), 8) || ')', '42501 GM / super admin only', err, err like '42501%للمدير العام أو السوبر أدمن بس%');
  set local role authenticated;
  begin r := public.social_agent_owns('set', '{"page":"sono","agent_owns":true}'); err := 'allowed';
  exception when others then err := sqlstate || ' ' || sqlerrm; end;
  reset role;
  insert into dry values ('A2 plain reception set', '42501 + switch unchanged', err || ' | ' || public.social_agent_owns_value()::text,
    err like '42501%' and public.social_agent_owns_value() = v0);
  -- A3 anon
  set local role anon;
  begin r := public.social_agent_owns('get'); err := 'allowed';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('A3 anon', 'permission denied', err, err ilike '%permission denied%');

  -- A4 / A5 general manager
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(gm_uid::text, ''), true);
  set local role authenticated;
  begin r := public.social_agent_owns('get'); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A4 GM get (account ' || left(coalesce(gm_uid::text, 'none'), 8) || ')', 'agent_owns ' || v0::text || ', autopilot_messages ' || ap,
    coalesce(r::text, err), r->'agent_owns' = v0 and (r->>'autopilot_messages')::boolean = ap and jsonb_typeof(r->'log') = 'array');
  set local role authenticated;
  begin r := public.social_agent_owns('set', '{"page":"sono","agent_owns":true,"note":"dry-run"}'); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  select count(*) into n from public.social_agent_owns_log;
  insert into dry values ('A5 GM set sono = agent', 'sono true, dr_dina unchanged, 1 log row by the GM',
    coalesce(r->>'agent_owns', err) || ' log=' || n || ' by_is_gm=' || coalesce((r->'log'->0->>'by') = gm_name, false),
    (r->'agent_owns'->>'sono')::boolean and (r->'agent_owns'->'dr_dina') = (v0->'dr_dina') and n = 1 and (r->'log'->0->>'by') is not distinct from gm_name);
  -- A6 agent flags (service_role)
  set local role service_role;
  begin r := public.clinic_reception_agent_messages_flags(); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A6 service_role flags after A5', 'version 2, agent_owns.sono true, dashboard_autoreply.sono false, NO top-level sono / dr_dina',
    coalesce(r::text, err),
    (r->>'version') = '2' and (r->'agent_owns'->>'sono')::boolean and not (r->'dashboard_autoreply'->>'sono')::boolean and not (r ? 'sono') and not (r ? 'dr_dina')
    and r->'changed_at' is not null and r->>'changed_at' <> '');

  -- A7 super admin → other direction
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(sa_uid::text, ''), true);
  set local role authenticated;
  begin r := public.social_agent_owns('set', '{"page":"sono","agent_owns":false}'); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  select count(*) into n from public.social_agent_owns_log;
  insert into dry values ('A7 SA set sono = dashboard (account ' || left(coalesce(sa_uid::text, 'none'), 8) || ')', 'sono false, 2 log rows, last by SA',
    coalesce(r->>'agent_owns', err) || ' log=' || n || ' by_is_sa=' || coalesce((r->'log'->0->>'by') = sa_name, false),
    not (r->'agent_owns'->>'sono')::boolean and n = 2 and (r->'log'->0->>'by') is not distinct from sa_name);
  -- A8 flags after both directions
  set local role service_role;
  begin r := public.clinic_reception_agent_messages_flags(); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('A8 service_role flags after A7', 'dashboard_autoreply.sono = ' || ap || ', no top-level page keys',
    coalesce(r::text, err),
    (r->'dashboard_autoreply'->>'sono')::boolean = ap
    and (r->'dashboard_autoreply'->>'dr_dina')::boolean = (ap and not coalesce((v0->>'dr_dina')::boolean, false))
    and not (r ? 'sono') and not (r ? 'dr_dina'));
  -- A9 GM cannot call the agent RPC
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(gm_uid::text, ''), true);
  set local role authenticated;
  begin r := public.clinic_reception_agent_messages_flags(); err := 'allowed';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('A9 authenticated → agent flags', 'permission denied', err, err ilike '%permission denied%');
end $t$;
select * from dry;
rollback;
