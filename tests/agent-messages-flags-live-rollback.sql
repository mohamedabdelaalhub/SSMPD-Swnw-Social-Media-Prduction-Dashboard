-- Live dry-run of 20261207730000_agent_messages_flags.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept.
-- Output: ONE table (step, expected, actual, ok).
--   F1 a plain reception account (authenticated) → permission denied
--   F2 anon → permission denied
--   F3 service_role (the clinic-reception-agent edge function) → {"sono": bool, "dr_dina": bool} = the live social_settings row
--      (false / false when there is no 'agent_messages' row)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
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
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare rec_uid uuid; r jsonb; err text; v jsonb; want jsonb;
begin
  select xr_a.user_id into rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  -- F1 plain reception (authenticated)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(rec_uid::text, ''), true);
  set local role authenticated;
  begin r := public.clinic_reception_agent_messages_flags(); err := 'allowed: ' || r::text;
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('F1 plain reception (authenticated)', 'permission denied', err, err ilike '%permission denied%');
  -- F2 anon
  set local role anon;
  begin r := public.clinic_reception_agent_messages_flags(); err := 'allowed: ' || r::text;
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('F2 anon', 'permission denied', err, err ilike '%permission denied%');
  -- F3 service_role → the live value
  select s.value into v from public.social_settings s where s.key = 'agent_messages';
  want := jsonb_build_object('sono', coalesce(case when jsonb_typeof(v->'sono') = 'boolean' then (v->>'sono')::boolean end, false),
                             'dr_dina', coalesce(case when jsonb_typeof(v->'dr_dina') = 'boolean' then (v->>'dr_dina')::boolean end, false));
  set local role service_role;
  begin r := public.clinic_reception_agent_messages_flags(); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('F3 service_role → flags', 'row ' || coalesce(v::text, 'missing') || ' → ' || want::text, coalesce(r::text, err), r = want);
end $t$;
select * from dry;
rollback;
