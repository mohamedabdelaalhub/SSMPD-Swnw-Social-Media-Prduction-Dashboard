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
