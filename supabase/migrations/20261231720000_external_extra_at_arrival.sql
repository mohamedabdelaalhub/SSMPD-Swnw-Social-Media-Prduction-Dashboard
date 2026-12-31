-- «خدمة خارجية (مبلغ إضافي)» is asked for with the rest at arrival, not discovered after the service is done.
-- Before: the extra written at booking (clinic_reception.appointment_external) entered the patient's amount only when the first service of the visit was executed
--   (trigger apply_external_extra adds it to that invoice). «تحصيل عند الوصول» asked for the price alone, so the patient paid and still owed the extra afterwards.
-- Now: until it is on an invoice, it counts once, with the first waiting service of the visit, in clinic_reception.order_patient_estimate, the ONE place every
--   «how much does the patient pay now» reads (arrival, the collection windows, the board, advance, holds, cancel). Once applied it is on the invoice, as today.
--   The line also says how much of it is the extra (order_share → external_extra), so the window can write it.
-- «إلغاء واسترداد»: the extra goes back with the last waiting service (or with all of them picked together), not with the first of several, and it is kept
--   for the visit while a service that is not picked still waits, so a patient who paid part gets back only what is above it.
-- Unchanged: how the extra is written, the invoice, its entry, the doctor's fee, every visit without an extra.
-- New helper + order_patient_estimate, order_share and cancel_refund_state patched on exact anchors.
-- Rollback: supabase/rollbacks/20261231720000_external_extra_at_arrival.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.order_external_extra(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.appointment_external') is null then raise exception 'المبلغ الإضافي للخدمة الخارجية غير موجود على السيرفر'; end if;
end $$;

-- the extra of the booking that is not on an invoice yet, on the first waiting service of the visit only (0 for every other line)
create function clinic_reception.order_external_extra(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select x.external_extra
      from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
      join clinic_reception.appointment_external x on x.appointment_id = v.appointment_id and x.applied_invoice_id is null
     where o.id = p_order and o.status = 'ordered'
       and o.id = (select f.id from clinic_reception.orders f where f.visit_id = o.visit_id and f.status = 'ordered' order by f.created_at, f.id limit 1)), 0) $$;
revoke all on function clinic_reception.order_external_extra(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.order_external_extra(uuid) from service_role; end if; end $$;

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
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
