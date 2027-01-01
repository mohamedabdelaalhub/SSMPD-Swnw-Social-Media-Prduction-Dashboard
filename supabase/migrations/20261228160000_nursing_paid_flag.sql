-- «تم التحصيل» / «مبالغ غير محصّلة» on the nursing day screen (Dr. Dina 2026-12-28, request 67): yes or no, never an amount.
-- clinic_reception_nursing('day') gains one key per appointment: "paid" = nothing is left to collect on its visit
-- (clinic_reception.visit_to_collect = 0, the same test as «عيادتي اليوم» of the doctor); null when the patient has no visit yet.
-- Who may read the list and which patients are in it: unchanged. The function that builds the list is patched in place (one anchor,
-- refused when it is not found exactly once), so its owner, its rights and every wrapper above it stay as they are.
-- Rollback: supabase/rollbacks/20261228160000_nursing_paid_flag.rollback.sql · Live dry-run: tests/nursing-paid-flag-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text;
  a text := $a$'ticket_no', x.ticket_no, 'triage', x.triage,$a$;
  b text := $b$'ticket_no', x.ticket_no, 'triage', x.triage,
              'paid', (select clinic_reception.visit_to_collect(pv.id) = 0 from clinic_reception.visits pv where pv.appointment_id = x.id and pv.workspace_id = p_workspace),$b$;
begin
  if to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null then raise exception 'visit_to_collect غير موجودة'; end if;
  -- the per-patient list sits in one of the layers under clinic_reception_nursing: exactly one of them may hold it, once
  select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f' and (p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%')
     and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'قائمة مرضى التمريض موجودة في % دالة (المتوقع واحدة)', n; end if;
  d := pg_get_functiondef(f);
  if position('clinic_reception.visit_to_collect(pv.id)' in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'موضع التعديل موجود % مرة (المتوقع مرة واحدة)', n; end if;
  execute replace(d, a, b);
end $m$;
-- <<< body <<<
commit;
