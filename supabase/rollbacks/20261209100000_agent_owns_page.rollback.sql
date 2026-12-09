-- Rollback of 20261209100000_agent_owns_page.sql: the agent's flags function goes back to its previous body (20261207730000), the
-- owner's switch functions go. The change log (public.social_agent_owns_log) and the 'agent_owns' setting row are KEPT (history; the
-- previous code ignores them). Revert the meta-comments edge function too (the same PR) — otherwise it keeps honouring 'agent_owns'.
begin;
create or replace function public.clinic_reception_agent_messages_flags() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
    'sono',    coalesce(case when jsonb_typeof(v->'sono') = 'boolean' then (v->>'sono')::boolean end, false),
    'dr_dina', coalesce(case when jsonb_typeof(v->'dr_dina') = 'boolean' then (v->>'dr_dina')::boolean end, false))
  from (select (select s.value from public.social_settings s where s.key = 'agent_messages') v) x
$$;
revoke all on function public.clinic_reception_agent_messages_flags() from public, anon, authenticated;
grant execute on function public.clinic_reception_agent_messages_flags() to service_role;
drop function if exists public.social_agent_owns(text, jsonb);
drop function if exists public.social_agent_owns_value();
commit;
