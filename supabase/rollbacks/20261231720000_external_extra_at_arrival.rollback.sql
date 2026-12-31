-- Rollback of 20261231720000_external_extra_at_arrival: the extra is again asked for only after the first execution, and the helper goes. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^clinic_reception\.order_patient_estimate$',
       $a$select case when o.status <> 'ordered' or o.entitlement_id is not null then 0$a$,
       $b$select clinic_reception.order_external_extra(o.id) + case when o.status <> 'ordered' or o.entitlement_id is not null then 0$b$),
      (2, '^clinic_reception\.order_share$',
       $a$'package', o.entitlement_id is not null)$a$,
       $b$'package', o.entitlement_id is not null)
      || case when clinic_reception.order_external_extra(o.id) > 0 then jsonb_build_object('external_extra', clinic_reception.order_external_extra(o.id)) else '{}'::jsonb end$b$),
      (3, '^clinic_reception\.cancel_refund_state',
       $a$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);$a$,
       $b$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);
      -- the extra goes back with the last waiting service: while one that is not picked still waits it is kept for the rest of the visit (20261231720000)
      if clinic_reception.order_external_extra(o.id) > 0
         and exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and oth.id <> o.id)
         and (p_orders is null or exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and not oth.id = any(p_orders))) then
        share := share - clinic_reception.order_external_extra(o.id); rest := rest + clinic_reception.order_external_extra(o.id); end if;$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function clinic_reception.order_external_extra(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
