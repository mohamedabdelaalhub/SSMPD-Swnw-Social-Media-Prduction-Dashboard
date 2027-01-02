-- «خدمة خارجية (مبلغ إضافي)» can be asked for with the rest at arrival, not discovered after the service is done. OFF until the financial manager answers:
--   clinic_reception.external_extra_at_arrival_on() is false = exactly as today. What follows describes it switched on.
-- Before: the extra written at booking (clinic_reception.appointment_external) entered the patient's amount only when the first service of the visit was executed
--   (trigger apply_external_extra adds it to that invoice). «تحصيل عند الوصول» asked for the price alone, so the patient paid and still owed the extra afterwards.
-- Now: until it is on an invoice, it counts once, with the first waiting service of the visit, in clinic_reception.order_patient_estimate, the ONE place every
--   «how much does the patient pay now» reads (arrival, the collection windows, the board, advance, holds, cancel). Once applied it is on the invoice, as today.
--   The line also says how much of it is the extra (order_share → external_extra), so the window can write it.
-- «إلغاء واسترداد»: the extra goes back with the last waiting service (or with all of them picked together), not with the first of several, and it is kept
--   for the visit while a service that is not picked still waits, so a patient who paid part gets back only what is above it.
-- Unchanged: how the extra is written, the invoice, its entry, the doctor's fee, every visit without an extra.
-- New helper + order_patient_estimate, order_share and cancel_refund_state patched on exact anchors.
-- Rollback: supabase/rollbacks/20270104303000_external_extra_at_arrival.rollback.sql — live test: tests/desk-fix-external-extra-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: the extra of an outside service is asked for after the service is done
create function clinic_reception.external_extra_at_arrival_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_reception.external_extra_at_arrival_on() from public, anon, authenticated;
do $$ begin
  if to_regclass('clinic_reception.appointment_external') is null then raise exception 'المبلغ الإضافي للخدمة الخارجية غير موجود على السيرفر'; end if;
end $$;
-- the extra of the booking that is not on an invoice yet, on the first waiting service of the visit only (0 for every other line)
create function clinic_reception.order_external_extra(p_order uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select x.external_extra
      from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id
      join clinic_reception.appointment_external x on x.appointment_id = v.appointment_id and x.applied_invoice_id is null
     where clinic_reception.external_extra_at_arrival_on() and o.id = p_order and o.status = 'ordered'
       and o.id = (select f.id from clinic_reception.orders f where f.visit_id = o.visit_id and f.status = 'ordered' order by f.created_at, f.id limit 1)), 0) $$;
revoke all on function clinic_reception.order_external_extra(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.order_external_extra(uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.order_patient_estimate(uuid)', array['d307c3aeade2f69c8f93a67b8cdf3d7f'], array['4cb8a93c319516ed2cfa57e1559c554d']),
    ('clinic_reception.order_share(uuid)', array['b78b24ff9e33446c701e532bb3236cca'], array['6fbe8bf6118846c84c400ae36448b816']),
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', array['5449196c9a11e5c998fc0f7ce444fae2'], array['e2df9fdf1398f1ffdbe9f572c8026902'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.order_patient_estimate(uuid)', $q$select case when o.status <> 'ordered' or o.entitlement_id is not null then 0$q$,
     $q$select clinic_reception.order_external_extra(o.id) + case when o.status <> 'ordered' or o.entitlement_id is not null then 0$q$),
    ('clinic_reception.order_share(uuid)', $q$'package', o.entitlement_id is not null)$q$,
     $q$'package', o.entitlement_id is not null)
      || case when clinic_reception.order_external_extra(o.id) > 0 then jsonb_build_object('external_extra', clinic_reception.order_external_extra(o.id)) else '{}'::jsonb end$q$),
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', $q$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);$q$,
     $q$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);
      -- the extra goes back with the last waiting service: while one that is not picked still waits it is kept for the rest of the visit (20270104303000)
      if clinic_reception.order_external_extra(o.id) > 0
         and exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and oth.id <> o.id)
         and (p_orders is null or exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and not oth.id = any(p_orders))) then
        share := share - clinic_reception.order_external_extra(o.id); rest := rest + clinic_reception.order_external_extra(o.id); end if;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
