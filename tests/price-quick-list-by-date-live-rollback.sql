-- Live dry run of 20261223020000_price_quick_list_by_date. Ends in ROLLBACK: nothing is kept. Expected: 3 rows, all ok = true.
-- An empty throwaway center list for 2099 stands for «a list approved ahead of its date».
begin;
create temp table qd_result(n int, step text, ok boolean, note text);
create temp table qd_before as select clinic_prices.quick_center_list() id;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare m text; begin
  if to_regprocedure('clinic_prices.quick_center_list()') is null then raise exception '«تعديل سعر سريع» (20261216100000) لازم يتطبق الأول'; end if;
  select md5(prosrc) into m from pg_proc where oid = 'clinic_prices.quick_center_list()'::regprocedure;
  if m = 'e4b58940a6d9bbc6562ddcf1c91b766b' then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if m <> '75335cd46846ae26c863a36c30a2ad67' then raise exception 'quick_center_list اتغيّرت عن النسخة المتوقعة (md5 %)', m; end if;
end $$;

create or replace function clinic_prices.quick_center_list() returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare n int; l uuid;
begin
  select count(*), min(id::text)::uuid into n, l from clinic_prices.lists
   where list_kind = 'center' and contract_id is null and status = 'active' and deleted_at is null
     and (now() at time zone 'Africa/Cairo')::date between valid_from and valid_to;
  if n <> 1 then raise exception 'لازم قائمة أسعار مركز نشطة وسارية النهارده واحدة بالظبط (لقيت %)', n; end if;
  return l;
end $$;
revoke all on function clinic_prices.quick_center_list() from public, anon, authenticated;
-- <<< body <<<
insert into qd_result select 1, 'same list as before', clinic_prices.quick_center_list() = (select id from qd_before), null;
insert into clinic_prices.lists(name, version, mode, fallback, valid_from, valid_to, status, created_by, reviewed_by, list_kind, issue_year, application_year)
  select 'dry run list 2099', 1, 'fixed', 'base', '2099-01-01', '2099-12-31', 'active', a.id, a.id, 'center', 2099, 2099
    from (select created_by id from clinic_prices.lists where id = (select id from qd_before)) a;
insert into qd_result select 2, 'a list approved for later does not block', clinic_prices.quick_center_list() = (select id from qd_before), null;
insert into qd_result select 3, 'not callable by the API roles', not has_function_privilege('authenticated', 'clinic_prices.quick_center_list()', 'execute')
  and not has_function_privilege('anon', 'clinic_prices.quick_center_list()', 'execute'), null;
select * from qd_result order by n;
rollback;
