-- Simple shifts, step 13: every count of the main safe waits for a second person, matching or not, as before the simple shifts.
-- 20261223190000 let a count that matched exactly close as reviewed by itself while the switch was ON. That branch goes; nothing else changes:
--   * the count, the recount, the difference case and the review («الخزائن والورديات», public.clinic_finance_review_shift: never the counter) are as they are.
--   * the branch safe still needs a second person only for a difference.
-- With the switch OFF the main count already behaves like this, so on a system that never turned it ON nothing changes.
-- Counts already closed as reviewed are not reopened. No amount, entry or setting is touched. Independent of 20261226010000.
-- Rollback: supabase/rollbacks/20261226020000_main_count_second_person.rollback.sql — live dry-run: tests/main-count-second-person-live-rollback.sql
begin;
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
commit;
