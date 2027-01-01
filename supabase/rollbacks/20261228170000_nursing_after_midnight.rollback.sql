-- Rollback of 20261228170000_nursing_after_midnight: both queries read the working day only, exactly as they were.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare f regprocedure; n int; d text; r record;
begin
  -- 1 = the list of clinic_reception_nursing('day'), in whichever layer holds it · 2 = clinic_reception_performer('today'). One transaction: both or none.
  for r in select * from (values
      (1, $a$where a2.workspace_id = p_workspace and (a2.starts_at at time zone 'Africa/Cairo')::date = day$a$,
          $b$where a2.workspace_id = p_workspace and ((a2.starts_at at time zone 'Africa/Cairo')::date = day
                       -- after midnight, before the working day changes: also who already arrived on the new date
                       or (nullif(p->>'date', '') is null and (now() at time zone 'Africa/Cairo')::date > day and (a2.starts_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date and a2.status in ('arrived', 'completed')))$b$),
      (2, $a$and (v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()$a$,
          $b$and ((v2.opened_at at time zone 'Africa/Cairo')::date = clinic_reception.today()
             -- after midnight, before the working day changes: also the visits opened since midnight
             or ((now() at time zone 'Africa/Cairo')::date > clinic_reception.today() and (v2.opened_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))$b$)) v(k, a, b) order by k loop
    select count(*), min(p.oid) into n, f from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where s.nspname in ('public', 'clinic_reception') and p.prokind = 'f'
       and case r.k when 1 then p.proname = 'clinic_reception_nursing' or p.proname like 'nursing\_before\_%' else p.proname = 'clinic_reception_performer' or p.proname like 'performer\_before\_%' end
       and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'التعديل رقم % موجود في % دالة (المتوقع واحدة)', r.k, n; end if;
    d := pg_get_functiondef(f);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة)', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;
-- <<< rollback <<<
commit;
