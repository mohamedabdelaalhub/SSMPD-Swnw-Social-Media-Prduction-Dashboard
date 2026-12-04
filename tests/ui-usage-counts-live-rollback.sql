-- Live dry-run of 20261205280000_ui_usage_counts.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- The migration body is copied here verbatim (tests/ui-usage-counts-sql.cjs checks it). Then, as the real roles on the live server:
--   1) an active super_admin (the owner's role) gets the counts for the reception card / nursing keys (a jsonb object);
--   2) reception (Mazen, admin f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb) is refused with 42501, so the client never shows counts to him;
--   3) a nursing user (if one exists) is refused the same way.
-- Run: psql -v ON_ERROR_STOP=1 -f tests/ui-usage-counts-live-rollback.sql
begin;
set local lock_timeout = '5s';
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


create temp table uc_result(step text, ok boolean, detail text) on commit drop;
grant all on uc_result to authenticated;
do $$ declare sa uuid; rc uuid; nu uuid; r jsonb; keys text[] := array['rxAction:confirm','rxAction:reschedule','rxAction:edit-patient','rxAction:arrived-collect','nhAction:visit','nhAction:vitals'];
begin
  select coalesce(user_id, id) into sa from public.admins where active and role = 'super_admin' order by id limit 1;
  select coalesce(user_id, id) into rc from public.admins where id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb' or user_id = 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb' limit 1;
  select coalesce(user_id, id) into nu from public.admins where active and role in ('nursing','head_nursing') limit 1;
  if sa is null or rc is null then raise exception 'super_admin / reception user missing'; end if;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', sa, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sa::text, true);
  execute 'set local role authenticated';
  r := public.ui_usage_counts(keys, 30);
  execute 'reset role';
  insert into uc_result values ('1 super_admin gets counts', jsonb_typeof(r) = 'object', r::text);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', rc, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rc::text, true);
  begin
    execute 'set local role authenticated';
    r := public.ui_usage_counts(keys, 30);
    execute 'reset role';
    insert into uc_result values ('2 reception refused', false, 'NOT refused: ' || r::text);
  exception when insufficient_privilege then execute 'reset role'; insert into uc_result values ('2 reception refused', true, sqlerrm);
  end;

  if nu is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', nu, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', nu::text, true);
    begin
      execute 'set local role authenticated';
      r := public.ui_usage_counts(keys, 30);
      execute 'reset role';
      insert into uc_result values ('3 nursing refused', false, 'NOT refused: ' || r::text);
    exception when insufficient_privilege then execute 'reset role'; insert into uc_result values ('3 nursing refused', true, sqlerrm);
    end;
  else insert into uc_result values ('3 nursing refused', true, 'no nursing user — skipped'); end if;

  begin
    execute 'set local role anon';
    r := public.ui_usage_counts(keys, 30);
    execute 'reset role';
    insert into uc_result values ('4 anon cannot execute', false, 'NOT refused');
  exception when insufficient_privilege then execute 'reset role'; insert into uc_result values ('4 anon cannot execute', true, sqlerrm);
  end;
end $$;
select step, ok, detail from uc_result order by step;
do $$ begin if exists (select 1 from uc_result where not ok) then raise exception 'ui_usage_counts live check failed'; end if; end $$;
rollback;
