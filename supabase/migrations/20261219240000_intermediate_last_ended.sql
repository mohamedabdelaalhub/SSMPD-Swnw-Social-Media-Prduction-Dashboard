-- 20261219240000_intermediate_last_ended — READ-ONLY addition, no behaviour change (owner 2026-12-19, via Main: the screen must say WHY the
-- intermediate treasury is not offered: «أُنهيت ورديتها اليوم — HH:MM» or «لم تُفتح بعد»).
-- public.clinic_finance_intermediate_holder() gains one key: `last_ended_at` = when the intermediate register's last non-main shift ended
-- (null = never). Nothing else changes: same callers, same checks, no write, no money. Anchored patch; the old body is saved in
-- clinic_finance.inter_last_ended_saved. (Split out of the parked #1630 — the holder never receives while absent.)
-- Rollback: supabase/rollbacks/20261219240000_intermediate_last_ended.rollback.sql
-- Live dry-run: tests/intermediate-last-ended-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/intermediate-last-ended-live-rollback.sql) >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.inter_last_ended_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_intermediate_holder()') is null then raise exception 'طبّق اسم صاحبة الخزينة الوسيطة (20261218110000) الأول'; end if;
end $$;

create table clinic_finance.inter_last_ended_saved(name text primary key, def text not null);
alter table clinic_finance.inter_last_ended_saved enable row level security;
revoke all on clinic_finance.inter_last_ended_saved from public, anon, authenticated;
insert into clinic_finance.inter_last_ended_saved values
  ('intermediate_holder', pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure));

do $$
declare d text; n int;
  a constant text := $a$'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main))$a$;
  b constant text := $b$'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main),
                   'last_ended_at', (select max(s.ended_at) from clinic_finance.shifts s where s.register_id = r.id and not s.is_main))$b$;
begin
  d := pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure);
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في clinic_finance_intermediate_holder اتغيّرت (% مرة، md5 %)', n, md5(d); end if;
  execute replace(d, a, b);
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;

-- system-supervisor write wall (#1605): the new table gets the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
