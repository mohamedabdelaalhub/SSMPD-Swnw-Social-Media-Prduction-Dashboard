-- Click counts under the usage-ranked buttons (owner 2026-12-04 «عدد الضغطات يظهر لي وللسوبر ادمن، ماشي موافق»).
-- Read-only: public.ui_usage_counts(p_elements text[], p_days int) returns {element: hits} summed over every role and area
-- for the last p_days days (1..90, default 30) from public.ui_usage_daily (the role heatmap, 20261113230000).
-- Only super_admin (the owner's role) may call it; every other role gets 42501, so nothing is shown to them.
-- No patient data: the table only holds page/button keys and daily counts. Nothing is written.
-- Rollback: supabase/rollbacks/20261205280000_ui_usage_counts.rollback.sql
begin;
do $$ begin
  if to_regclass('public.ui_usage_daily') is null then raise exception 'طبّق 20261113230000 (الهيت ماب) الأول'; end if;
  if to_regprocedure('public.is_super()') is null then raise exception 'is_super() غير موجودة'; end if;
  if to_regprocedure('public.ui_usage_counts(text[],integer)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.ui_usage_counts(p_elements text[], p_days integer default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $$
declare d integer := least(greatest(coalesce(p_days, 30), 1), 90); out jsonb;
begin
  if not public.is_super() then
    raise exception 'عدد الضغطات للمالك والسوبر أدمن بس' using errcode = '42501';
  end if;
  if p_elements is null or cardinality(p_elements) = 0 then return '{}'::jsonb; end if;
  if cardinality(p_elements) > 200 then raise exception 'too many elements' using errcode = '22023'; end if;
  select coalesce(jsonb_object_agg(element, total), '{}'::jsonb) into out
  from (
    select u.element, sum(u.hits)::bigint as total
    from public.ui_usage_daily u
    where u.element = any(p_elements)
      and length(u.element) <= 80
      and u.day > (now() at time zone 'Africa/Cairo')::date - d
    group by u.element
  ) s;
  return out;
end $$;
revoke all on function public.ui_usage_counts(text[], integer) from public, anon;
grant execute on function public.ui_usage_counts(text[], integer) to authenticated;

notify pgrst, 'reload schema';
commit;
