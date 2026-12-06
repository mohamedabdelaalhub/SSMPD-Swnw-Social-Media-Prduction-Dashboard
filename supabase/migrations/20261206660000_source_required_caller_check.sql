-- «مصدر الحجز إجباري» — the server check works again (main chat 7, 2026-12-06: «الفحص يبقى على اسم الدالة المنادية»).
-- 20261202210000 / 20261202220000 refuse a manual 'book' / 'walk_in' with no source on the LIVE workspace only when the call comes
-- «straight from the screen», measured as «at most ONE function frame in the call stack». Every later wrapper of
-- public.clinic_reception_command (own_patient 20261202230000, booking_nurse 20261202260000, center_nurse 20261205370000, …) adds a
-- frame, so a screen call now has 3+ frames and the refusal never fires — only the booking screen still asks for a source.
-- Fix: count only frames that are NOT the clinic_reception_command wrapper chain itself (public.clinic_reception_command and
-- clinic_reception.command_before_*): a screen call (or an ad-hoc DO block) has none → refused as designed; a call from another
-- database function (auto booking from Masa / the agent, follow-ups, agent arrivals, the booking-SMS actions) has its caller's frame
-- → allowed as before. The auto-booking system account and the trial workspace stay exempt (unchanged).
-- The ONE function that carries the check (found by its exact text, checked once, definition saved in auto_time_saved_defs) is
-- patched in place; nothing else changes. Rollback: supabase/rollbacks/20261206660000_source_required_caller_check.rollback.sql
-- Live dry-run (rolled back): tests/source-required-caller-check-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare a constant text := $a$ln ~ 'function ' and ln !~ 'inline_code_block') <= 1$a$;
  b constant text := $b$ln ~ 'function ' and ln !~ 'inline_code_block' and ln !~ '(clinic_reception_command|command_before_[a-z_]+)\(') = 0$b$;
  f regprocedure; d text; n int;
begin
  if to_regclass('clinic_reception.auto_time_saved_defs') is null then raise exception 'جدول النسخ المحفوظة غير موجود'; end if;
  if exists (select 1 from clinic_reception.auto_time_saved_defs where name = 'source_required_before_caller_check') then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select count(*) into n from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prosrc like '%' || a || '%';
  if n <> 1 then raise exception 'فحص «مصدر الحجز إجباري» موجود في % دالة بدل واحدة — راجعه قبل التطبيق', n; end if;
  select p.oid::regprocedure into f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prosrc like '%' || a || '%';
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نص الفحص اتغيّر في % (md5 %)', f, md5(d); end if;
  insert into clinic_reception.auto_time_saved_defs values ('source_required_before_caller_check', d);
  execute replace(d, a, b);
  raise notice 'source required: caller check patched in %', f;
end $$;

commit;
