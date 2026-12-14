-- Speed, round 3: reception screen data (owner 2026-12-14 «دوّر على الاستقبال», then «جهّز التصليح»). Live read-only profile 2026-12-14
-- (rolled back, per-function timing): of the ≈ 2.4 s a reception member's opening takes, ≈ 0.7 s is the archive-access check
-- (public.has_archive_access / public.has_archive_review_access → public.has_role): 874 calls each, one pair per patient, though round 2
-- (20261214970000) meant it to run once per read. The planner pulls round 2's one-row subquery `(select … ok) acc` up into the query and
-- runs it again for every patient. `offset 0` keeps it a separate step, so it runs once per read.
-- Same result, same permissions: the same list, order and archive link (or none) for each patient; only how often the check runs changes.
-- Exact anchored patch (anchor found once; previous body saved).
-- Rollback: supabase/rollbacks/20261214980000_reception_archive_check_once.rollback.sql — live dry-run: tests/reception-archive-once-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.speed3_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.bridge_snapshot(uuid,date,date)') is null then raise exception 'bridge_snapshot مش موجودة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.speed3_saved_defs (name text primary key, oid regprocedure not null, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.speed3_saved_defs enable row level security;
revoke all on clinic_reception.speed3_saved_defs from public, anon, authenticated;

do $$
declare d text := pg_get_functiondef('clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure); n int;
  a text := 'from (select public.has_archive_access() or public.has_archive_review_access() ok) acc';
  b text := 'from (select public.has_archive_access() or public.has_archive_review_access() ok offset 0) acc';
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة التعديل archive_check_once اتغيرت — لقيتها % مرة', n; end if;
  insert into clinic_reception.speed3_saved_defs(name, oid, def) values ('archive_check_once', 'clinic_reception.bridge_snapshot(uuid,date,date)'::regprocedure, d);
  execute replace(d, a, b);
end $$;
commit;
