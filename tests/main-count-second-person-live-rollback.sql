-- LIVE DRY-RUN of 20261224010000_main_count_second_person.sql — everything ROLLS BACK. PASS/FAIL only.
-- Run the WHOLE file as postgres. 20261223190000 must already be live. It counts nothing and signs in as nobody: a count needs a real holder's session on real
-- money, so the behaviour is proved in tests/main-count-second-person-sql.cjs on the real functions.
begin;
set local lock_timeout = '5s';
create temp table t_res(step text, ok boolean, detail text) on commit drop;
create temp table t_before on commit drop as select id, status from clinic_finance.shifts where is_main;
-- >>> body 20261224010000 >>>
set local lock_timeout = '5s';

do $$ declare b text; begin
  if to_regclass('clinic_finance.main_second_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.main_count_before_weekly(jsonb,text,uuid)') is null then raise exception 'طبّق ملف عدّ الخزن الأسبوعي (20261223190000) الأول'; end if;
  select prosrc into b from pg_proc where oid = 'public.clinic_finance_main_count(jsonb,text,uuid)'::regprocedure;
  if b not like '%main_count_before_weekly%' or b not like '%مطابق بالظبط، مش محتاج مراجعة%' then raise exception 'دالة جرد الخزينة الرئيسية اتغيّرت (md5 %)، مفيش حاجة اتطبقت', md5(b); end if;
end $$;

create table clinic_finance.main_second_saved_defs (sig text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.main_second_saved_defs enable row level security;
revoke all on clinic_finance.main_second_saved_defs from public, anon, authenticated;
insert into clinic_finance.main_second_saved_defs(sig, def)
  values ('public.clinic_finance_main_count(jsonb,text,uuid)', pg_get_functiondef('public.clinic_finance_main_count(jsonb,text,uuid)'::regprocedure));

create or replace function public.clinic_finance_main_count(p_counts jsonb, p_note text, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  return clinic_finance.main_count_before_weekly(p_counts, p_note, p_token);
end $$;
revoke all on function public.clinic_finance_main_count(jsonb, text, uuid) from public, anon;
grant execute on function public.clinic_finance_main_count(jsonb, text, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body 20261224010000 <<<
insert into t_res select '01 the main count no longer reviews itself', prosrc like '%main_count_before_weekly%' and prosrc not like '%reviewed%', md5(prosrc)
  from pg_proc where oid = 'public.clinic_finance_main_count(jsonb,text,uuid)'::regprocedure;
insert into t_res select '02 same grants', has_function_privilege('authenticated', 'public.clinic_finance_main_count(jsonb,text,uuid)', 'execute')
  and not has_function_privilege('anon', 'public.clinic_finance_main_count(jsonb,text,uuid)', 'execute')
  and not has_function_privilege('authenticated', 'clinic_finance.main_count_before_weekly(jsonb,text,uuid)', 'execute')
  and not has_table_privilege('authenticated', 'clinic_finance.main_second_saved_defs', 'select'), '';
insert into t_res select '03 the old body is saved for the rollback', count(*) = 1 and bool_and(def like '%main_count_before_weekly%'), count(*)::text from clinic_finance.main_second_saved_defs;
insert into t_res select '04 no main shift changed', not exists (select 1 from t_before b full join (select id, status from clinic_finance.shifts where is_main) s using (id) where b.status is distinct from s.status), '';
select step, case when ok then 'PASS' else 'FAIL' end result, detail from t_res order by ok, step;
rollback;
