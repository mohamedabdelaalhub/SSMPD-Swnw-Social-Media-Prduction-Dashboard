-- Rollback of 20261228160000_nursing_paid_flag: the "paid" key leaves the nursing day list; the function is again exactly what it was.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text;
  a text := $a$'ticket_no', x.ticket_no, 'triage', x.triage,$a$;
  b text := $b$'ticket_no', x.ticket_no, 'triage', x.triage,
              'paid', (select clinic_reception.visit_to_collect(pv.id) = 0 from clinic_reception.visits pv where pv.appointment_id = x.id and pv.workspace_id = p_workspace),$b$;
begin
  select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f' and (p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%')
     and position(b in p.prosrc) > 0;
  if n <> 1 then raise exception 'علامة التحصيل موجودة في % دالة (المتوقع واحدة)', n; end if;
  d := pg_get_functiondef(f);
  if (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then raise exception 'علامة التحصيل ليست في موضع واحد'; end if;
  execute replace(d, b, a);
end $m$;
-- <<< rollback <<<
commit;
