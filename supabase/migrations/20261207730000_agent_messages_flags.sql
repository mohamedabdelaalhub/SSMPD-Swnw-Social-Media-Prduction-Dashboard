-- «رد واحد بس على ماسنجر / إنستجرام» (WhatsApp-agent request via main chat 7, 2026-12-07): the agent reads whether the
-- dashboard's own social auto-replies («agent_messages» in public.social_settings) are on for each page, so it never answers a
-- conversation the dashboard already answers (two replies to one customer).
--   public.clinic_reception_agent_messages_flags() → {"sono": bool, "dr_dina": bool}
--     · from public.social_settings.value where key = 'agent_messages'; a missing row / missing key / non-boolean value = false;
--     · READ ONLY; service_role only (the clinic-reception-agent edge function), revoked from public / anon / authenticated.
-- Nothing removed. Rollback: supabase/rollbacks/20261207730000_agent_messages_flags.rollback.sql
do $$ begin
  if to_regclass('public.social_settings') is null then raise exception 'جدول social_settings مش موجود'; end if;
  if to_regprocedure('public.clinic_reception_agent_messages_flags()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.clinic_reception_agent_messages_flags() returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
    'sono',    coalesce(case when jsonb_typeof(v->'sono') = 'boolean' then (v->>'sono')::boolean end, false),
    'dr_dina', coalesce(case when jsonb_typeof(v->'dr_dina') = 'boolean' then (v->>'dr_dina')::boolean end, false))
  from (select (select s.value from public.social_settings s where s.key = 'agent_messages') v) x
$$;
revoke all on function public.clinic_reception_agent_messages_flags() from public, anon, authenticated;
grant execute on function public.clinic_reception_agent_messages_flags() to service_role;
