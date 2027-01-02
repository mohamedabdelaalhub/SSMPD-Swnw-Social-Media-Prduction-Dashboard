-- Exact way back of 20270104304000_waiting_money_in_windows.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', array['3fdaba76a5560c59922363469e5b7787'], array['5a9257023f33c44cf29cedf41827f55c']),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', array['53616d452833877650d02064335b4894'], array['4a3aeb81aac161381858e97b9edd57b0'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'remaining', coalesce(v_wait, 0) - coalesce(v_adv, 0) + (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$,
     $q$'remaining', (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'advance', coalesce(v_adv, 0), 'collected', coalesce(v_adv, 0) + (select coalesce(sum((x->>'collected')::numeric), 0) from$q$,
     $q$'collected', (select coalesce(sum((x->>'collected')::numeric), 0) from$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
    -- not executed yet: the entity's part of a waiting service, and what the patient still pays / already paid (20270104304000)
    if v_visit.status = 'open' then
      select v_insurance || coalesce(jsonb_agg(jsonb_build_object('service', coalesce(o.snapshot->>'name', 'خدمة'), 'payer_amount', (h.s->>'payer')::numeric, 'entity', h.s->>'payer_name') order by o.created_at), '[]')
        into v_insurance from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) s) h
       where o.visit_id = v_visit.id and o.status = 'ordered' and coalesce((h.s->>'payer')::numeric, 0) > 0;
      select z.patient, z.advance into v_wait, v_adv from clinic_reception.patient_waiting(p_workspace, v_visit.patient_id) z where z.visit_id = v_visit.id;
    end if;
  end if;$q$,
     $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
  end if;$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'external_extra', clinic_reception.order_external_extra(o.id), 'due', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$,
     $q$'due', coalesce(i.amount,$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$v_inv uuid[]; v_wait numeric := 0; v_adv numeric := 0; can_book boolean$q$,
     $q$v_inv uuid[]; can_book boolean$q$),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'paid', coalesce(sum((s->>'paid')::numeric), 0),
                 -- a waiting service has no invoice yet: what the patient still pays for it (20270104304000)
                 'owed', coalesce(sum((s->>'owed')::numeric), 0)
                         + coalesce((select sum(z.patient - z.advance) from clinic_reception.patient_waiting(p_workspace, p_patient) z), 0))$q$,
     $q$'paid', coalesce(sum((s->>'paid')::numeric), 0), 'owed', coalesce(sum((s->>'owed')::numeric), 0))$q$),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'external_extra', clinic_reception.order_external_extra(o.id), 'amount', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$,
     $q$'amount', coalesce(i.amount,$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_reception.patient_waiting(uuid, uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
