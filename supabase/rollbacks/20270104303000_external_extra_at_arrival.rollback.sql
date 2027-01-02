-- Exact way back of 20270104303000_external_extra_at_arrival.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.patient_waiting(uuid,uuid)') is not null then raise exception 'ارجع عن 20270104304000 أولًا'; end if;
end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', array['e2df9fdf1398f1ffdbe9f572c8026902'], array['5449196c9a11e5c998fc0f7ce444fae2']),
    ('clinic_reception.order_share(uuid)', array['6fbe8bf6118846c84c400ae36448b816'], array['b78b24ff9e33446c701e532bb3236cca']),
    ('clinic_reception.order_patient_estimate(uuid)', array['4cb8a93c319516ed2cfa57e1559c554d'], array['d307c3aeade2f69c8f93a67b8cdf3d7f'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', $q$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);
      -- the extra goes back with the last waiting service: while one that is not picked still waits it is kept for the rest of the visit (20270104303000)
      if clinic_reception.order_external_extra(o.id) > 0
         and exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and oth.id <> o.id)
         and (p_orders is null or exists (select 1 from clinic_reception.orders oth where oth.visit_id = o.visit_id and oth.status = 'ordered' and not oth.id = any(p_orders))) then
        share := share - clinic_reception.order_external_extra(o.id); rest := rest + clinic_reception.order_external_extra(o.id); end if;$q$,
     $q$share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);$q$),
    ('clinic_reception.order_share(uuid)', $q$'package', o.entitlement_id is not null)
      || case when clinic_reception.order_external_extra(o.id) > 0 then jsonb_build_object('external_extra', clinic_reception.order_external_extra(o.id)) else '{}'::jsonb end$q$,
     $q$'package', o.entitlement_id is not null)$q$),
    ('clinic_reception.order_patient_estimate(uuid)', $q$select clinic_reception.order_external_extra(o.id) + case when o.status <> 'ordered' or o.entitlement_id is not null then 0$q$,
     $q$select case when o.status <> 'ordered' or o.entitlement_id is not null then 0$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.order_external_extra(uuid);
drop function clinic_reception.external_extra_at_arrival_on();
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
