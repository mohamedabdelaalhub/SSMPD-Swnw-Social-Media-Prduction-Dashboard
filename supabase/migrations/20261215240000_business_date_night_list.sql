-- «قيود بتاريخ مختلف» — the night exceptions (owner typed via main chat 9: «صلّح خطأ استثناءات الليل»). Bug of 20261214240000:
-- public.clinic_finance_business_date('list') windows its rows on the Cairo CALENDAR date of e.at, while the window (default: the last
-- 30 days up to today's work day, or the from / to the screen sends) is in WORK days. Between 00:00 and 04:00 Cairo the work day is
-- still the calendar yesterday, so that night's exceptions (calendar today) fell outside the default window and the owner's list hid
-- them. Fix: the row's day is its work day — clinic_reception.business_day(e.at) — the same day the ledgers use.
-- One anchored in-place patch (the anchor exactly once; the old text saved for the exact rollback). Nothing else changes.
-- Rollback: supabase/rollbacks/20261215240000_business_date_night_list.rollback.sql — Live dry-run: tests/business-date-night-list-live-rollback.sql
begin;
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
commit;
