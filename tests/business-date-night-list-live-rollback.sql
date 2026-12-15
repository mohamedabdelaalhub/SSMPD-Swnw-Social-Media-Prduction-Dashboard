-- Live dry-run of 20261215240000_business_date_night_list — ONE transaction ending in ROLLBACK (nothing kept).
-- People: a THROWAWAY financial manager (new auth user + admin inside this transaction). Rows: four throwaway exception rows with a
-- unique source tag, on a far-past work day (2020-01-10) so no real row mixes in — one at 05:00 Cairo and one at 02:00 Cairo the next
-- calendar morning (same work day), one at 05:00 the next day (next work day) — plus one at now() for the default window. The owner list
-- is called through the real RPC as that FM, before and after the body. Output: one table + «999 all checks».
begin;
set local statement_timeout = '60s';
create temp table bn_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table bn_ctx(k text primary key, v text) on commit drop;
create function pg_temp.bn_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
-- the tagged rows the list returns, as text (sorted), or the error
create function pg_temp.bn_list(p jsonb, tag text) returns text language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_finance_business_date('list', p);
  perform set_config('role', 'postgres', true);
  return coalesce((select string_agg(x->>'source', ',' order by x->>'source') from jsonb_array_elements(r->'rows') x where x->>'source' like tag || '%'), '');
exception when others then perform set_config('role', 'postgres', true); return 'ERR ' || left(sqlerrm, 150); end $f$;
do $pre$
declare fm uuid; fm_u uuid := gen_random_uuid(); tag text := 'zz-night-' || left(gen_random_uuid()::text, 6); err text;
begin
  begin
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (fm_u, 'authenticated', 'authenticated', 'bdn-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (fm_u, 'bdn-fm-dryrun-' || left(fm_u::text, 8) || '@invalid.test', 'تجربة مدير مالي (rollback)', 'financial_manager', true) returning id into fm;
    insert into clinic_finance.business_date_exceptions(entry_id, ledger, source, wanted_day, used_day, reason, at)
      values (gen_random_uuid(), 'finance', tag || '-a-d-0500', '2020-01-20', '2020-01-10', 'future', timestamptz '2020-01-10 05:00:00+02'),
             (gen_random_uuid(), 'finance', tag || '-b-d-night-0200', '2020-01-20', '2020-01-10', 'future', timestamptz '2020-01-11 02:00:00+02'),
             (gen_random_uuid(), 'finance', tag || '-c-next-0500', '2020-01-20', '2020-01-11', 'future', timestamptz '2020-01-11 05:00:00+02'),
             (gen_random_uuid(), 'finance', tag || '-d-now', '2020-01-20', '2020-01-10', 'future', now());
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into bn_res(chk, ok, detail) values ('00 fixture: throwaway FM + 4 tagged exception rows', err is null and fm is not null, coalesce(err, tag));
  insert into bn_ctx values ('fm_u', fm_u::text), ('tag', tag);
  insert into bn_res(chk, ok, detail) values ('01 the cutoff: 02:00 Cairo is still the previous work day',
    clinic_reception.business_day(timestamptz '2020-01-11 02:00:00+02') = date '2020-01-10', clinic_reception.business_day(timestamptz '2020-01-11 02:00:00+02')::text);
  perform pg_temp.bn_as(fm_u);
  insert into bn_ctx values ('before_d', pg_temp.bn_list('{"from":"2020-01-10","to":"2020-01-10"}', tag)), ('before_n', pg_temp.bn_list('{"from":"2020-01-11","to":"2020-01-11"}', tag));
  insert into bn_res(chk, ok, detail) values ('02 before: the work day 2020-01-10 misses its 02:00 row (calendar window)',
    (select v from bn_ctx where k = 'before_d') = tag || '-a-d-0500', (select v from bn_ctx where k = 'before_d'));
end $pre$;

-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.business_date_night_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_business_date(text,jsonb)') is null or to_regprocedure('clinic_reception.business_day(timestamptz)') is null then
    raise exception 'طبّق 20261214240000 (يوم الشغل) الأول'; end if;
end $$;

create table clinic_finance.business_date_night_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.business_date_night_saved_defs enable row level security;
revoke all on clinic_finance.business_date_night_saved_defs from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('public.clinic_finance_business_date(text,jsonb)'::regprocedure); n int;
  a text := $a$where (e.at at time zone 'Africa/Cairo')::date between f and t$a$;
  b text := $b$where clinic_reception.business_day(e.at) between f and t$b$;
begin
  insert into clinic_finance.business_date_night_saved_defs(name, def) values ('public.clinic_finance_business_date(text,jsonb)', d);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'clinic_finance_business_date: السطر المتوقع موجود % مرة (لازم مرة واحدة) (md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function public.clinic_finance_business_date(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_business_date(text, jsonb) to authenticated;

notify pgrst, 'reload schema';
-- <<< body <<<

do $post$
declare fm_u uuid := (select v::uuid from bn_ctx where k = 'fm_u'); tag text := (select v from bn_ctx where k = 'tag'); d text; n text; df text;
begin
  if fm_u is null then return; end if;
  perform pg_temp.bn_as(fm_u);
  d := pg_temp.bn_list('{"from":"2020-01-10","to":"2020-01-10"}', tag);
  n := pg_temp.bn_list('{"from":"2020-01-11","to":"2020-01-11"}', tag);
  df := pg_temp.bn_list('{}', tag);
  insert into bn_res(chk, ok, detail) values ('03 after: work day 2020-01-10 = the 05:00 row + the next 02:00 row', d = tag || '-a-d-0500,' || tag || '-b-d-night-0200', d);
  insert into bn_res(chk, ok, detail) values ('04 after: work day 2020-01-11 = only its own 05:00 row', n = tag || '-c-next-0500', n);
  insert into bn_res(chk, ok, detail) values ('05 after: a row made now is in the default window (any hour)', df like '%' || tag || '-d-now%', df);
  insert into bn_res(chk, ok, detail) values ('06 only the window line changed (the saved text minus the anchor = the new text minus its replacement)',
    replace((select def from clinic_finance.business_date_night_saved_defs), $a$where (e.at at time zone 'Africa/Cairo')::date between f and t$a$, '#')
      = replace(pg_get_functiondef('public.clinic_finance_business_date(text,jsonb)'::regprocedure), $b$where clinic_reception.business_day(e.at) between f and t$b$, '#'), 'diff');
  insert into bn_res(chk, ok, detail) values ('07 grants unchanged: authenticated can execute', has_function_privilege('authenticated', 'public.clinic_finance_business_date(text,jsonb)', 'execute')
    and not has_function_privilege('anon', 'public.clinic_finance_business_date(text,jsonb)', 'execute'), 'grants');
exception when others then insert into bn_res(chk, ok, detail) values ('xx unexpected', false, left(sqlstate || ' ' || sqlerrm, 200));
end $post$;

insert into bn_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 8, count(*) || ' rows' from bn_res;
select n, chk, ok, detail from bn_res order by n;
rollback;
