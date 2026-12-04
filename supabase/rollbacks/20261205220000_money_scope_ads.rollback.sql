-- Rollback of 20261205220000_money_scope_ads: drops the money-role SELECT policies and the split write policies, recreates the
-- original policies exactly as saved in public.money_scope_ads_saved, gives the views back the SELECT grants they had, restores
-- ads_*limits_status, puts the page manager's ad_funnel / patient_sources report grants back, drops ads_safe_rows + helpers.
-- Deploy the previous db.js / screens and the previous ads-expenses-proxy with it.
begin;
do $rb$
declare s record; t text; p record;
begin
  foreach t in array array['ad_campaigns', 'meta_ad_performance_lifetime', 'media_buyer_plans', 'media_buyer_actions'] loop
    if to_regclass('public.' || t) is null then continue; end if;
    execute format('drop policy if exists %I on public.%I', 'money roles read ' || t, t);
    for p in select name from public.money_scope_ads_saved where kind = 'policy' and tbl = t and cmd = '*' loop
      execute format('drop policy if exists %I on public.%I', left(p.name || ' insert', 63), t);
      execute format('drop policy if exists %I on public.%I', left(p.name || ' update', 63), t);
      execute format('drop policy if exists %I on public.%I', left(p.name || ' delete', 63), t);
    end loop;
  end loop;
  for s in select * from public.money_scope_ads_saved where kind = 'policy' loop
    execute format('create policy %I on public.%I for %s to %s using (%s)%s', s.name, s.tbl, case s.cmd when 'r' then 'select' else 'all' end, s.roles, s.qual,
                   case when s.chk is not null then format(' with check (%s)', s.chk) else '' end);
  end loop;
  for s in select * from public.money_scope_ads_saved where kind = 'view_select' and coalesce(roles, '') <> '' loop
    execute format('grant select on public.%I to %s', s.tbl, s.roles);
  end loop;
end
$rb$;
do $clip$ begin
  if to_regprocedure('public.ai_clip_overview_before_money_scope(uuid)') is not null then
    execute 'drop function public.ai_clip_overview(uuid)';
    execute 'alter function public.ai_clip_overview_before_money_scope(uuid) rename to ai_clip_overview';
    execute 'revoke all on function public.ai_clip_overview(uuid) from public, anon';
    execute 'grant execute on function public.ai_clip_overview(uuid) to authenticated';
  end if;
end $clip$;
drop function public.ads_actual_limits_status();
drop function public.ads_limits_status();
alter function public.ads_actual_limits_status_before_money_scope() rename to ads_actual_limits_status;
alter function public.ads_limits_status_before_money_scope() rename to ads_limits_status;
revoke all on function public.ads_actual_limits_status() from public, anon;
revoke all on function public.ads_limits_status() from public, anon;
grant execute on function public.ads_actual_limits_status() to authenticated, service_role;
grant execute on function public.ads_limits_status() to authenticated, service_role;
insert into public.report_access select * from public.money_scope_ads_removed_report_access on conflict do nothing;
drop table public.money_scope_ads_removed_report_access;
drop table public.money_scope_ads_saved;
drop function public.ads_safe_rows(text, jsonb);
drop function public.ad_campaigns_clear();
drop function public.ads_money_strip(jsonb, int);
drop function public.ads_money_key(text);
drop function public.ads_num(jsonb);
notify pgrst, 'reload schema';
commit;
