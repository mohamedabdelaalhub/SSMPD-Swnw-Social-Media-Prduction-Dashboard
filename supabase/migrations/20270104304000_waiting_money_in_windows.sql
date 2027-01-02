-- Two windows said «الباقي 0» / «المتحصّل 0» for a patient whose service is not executed yet: «تسجيل تحصيل» (the review above the amount) and «تفاصيل» of a booking.
-- Before: both added up the invoices only, and the invoice is written at «تنفيذ». So who paid 600 in advance showed «المتحصّل 0», who owes 400 showed «الباقي 0»,
--   and a letter (450 on the entity, 50 on the patient) showed «الباقي 0» and nothing on the entity.
-- Now: the waiting services of the OPEN visits are counted, in one place: clinic_reception.patient_waiting. «الباقي» = invoices still due + waiting services − what the patient already paid
--   for them; «المتحصّل» = collected on invoices + that advance. «تفاصيل» also lists the entity's part of a waiting service, as it does after the execution.
-- EVERY POUND IS COUNTED ONCE. Money taken for a visit covers that visit first; the patient's free credit (and money held for him with no visit) is shared over his open visits, the newest first,
--   and never used twice: 300 + 300 owed with 300 of credit is 300 still owed, not 0.
-- Unchanged: executed services, closed visits, every amount per service, credit, receipts, who may see money. Read only: nothing is written. A booking that has not arrived keeps its window.
-- Needs 20270104303000 (which may stay switched off).
-- Rollback: supabase/rollbacks/20270104304000_waiting_money_in_windows.rollback.sql — live test: tests/desk-fix-waiting-money-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_reception.order_external_extra(uuid)') is null then raise exception 'طبّق المبلغ الإضافي للخدمة الخارجية (20270104303000) أولًا'; end if;
end $$;
-- the services of a patient's open visits that are not executed yet: his part, and how much of it money he already paid covers, every pound once
create function clinic_reception.patient_waiting(p_workspace uuid, p_patient uuid) returns table(visit_id uuid, patient numeric, advance numeric)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v record; free_ numeric; loose numeric; common numeric; own numeric; part numeric;
begin
  select coalesce(sum(y.amount), 0) into loose from clinic_reception.pre_service_holds y where y.workspace_id = p_workspace and y.patient_id = p_patient and y.status = 'pending' and y.visit_id is null and y.appointment_id is null;
  free_ := greatest(0, clinic_reception.credit_free(p_workspace, p_patient) - clinic_reception.credit_kept(p_workspace, p_patient, null));   -- belongs to no visit
  common := free_ + loose;
  for v in select x.id, (select coalesce(sum(clinic_reception.order_patient_estimate(o.id)), 0) from clinic_reception.orders o where o.visit_id = x.id and o.status = 'ordered') need
             from clinic_reception.visits x where x.workspace_id = p_workspace and x.patient_id = p_patient and x.status = 'open' order by x.opened_at desc, x.id loop
    continue when v.need <= 0;
    -- taken for this very visit: its receipts, and what is held for it
    own := greatest(0, clinic_reception.credit_for_visit(p_workspace, p_patient, v.id) - free_) + greatest(0, clinic_reception.visit_held(v.id) - loose);
    part := least(v.need - least(v.need, own), common); common := common - part;
    visit_id := v.id; patient := v.need; advance := least(v.need, own) + part;
    return next;
  end loop;
end $$;
revoke all on function clinic_reception.patient_waiting(uuid, uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.patient_waiting(uuid, uuid) from service_role; end if; end $$;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', array['4a3aeb81aac161381858e97b9edd57b0'], array['53616d452833877650d02064335b4894']),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', array['5a9257023f33c44cf29cedf41827f55c'], array['3fdaba76a5560c59922363469e5b7787'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'amount', coalesce(i.amount,$q$,
     $q$'external_extra', clinic_reception.order_external_extra(o.id), 'amount', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$),
    ('ro_inner.clinic_reception_collect_review(uuid,uuid)', $q$'paid', coalesce(sum((s->>'paid')::numeric), 0), 'owed', coalesce(sum((s->>'owed')::numeric), 0))$q$,
     $q$'paid', coalesce(sum((s->>'paid')::numeric), 0),
                 -- a waiting service has no invoice yet: what the patient still pays for it (20270104304000)
                 'owed', coalesce(sum((s->>'owed')::numeric), 0)
                         + coalesce((select sum(z.patient - z.advance) from clinic_reception.patient_waiting(p_workspace, p_patient) z), 0))$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$v_inv uuid[]; can_book boolean$q$,
     $q$v_inv uuid[]; v_wait numeric := 0; v_adv numeric := 0; can_book boolean$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'due', coalesce(i.amount,$q$,
     $q$'external_extra', clinic_reception.order_external_extra(o.id), 'due', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
  end if;$q$,
     $q$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
    -- not executed yet: the entity's part of a waiting service, and what the patient still pays / already paid (20270104304000)
    if v_visit.status = 'open' then
      select v_insurance || coalesce(jsonb_agg(jsonb_build_object('service', coalesce(o.snapshot->>'name', 'خدمة'), 'payer_amount', (h.s->>'payer')::numeric, 'entity', h.s->>'payer_name') order by o.created_at), '[]')
        into v_insurance from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) s) h
       where o.visit_id = v_visit.id and o.status = 'ordered' and coalesce((h.s->>'payer')::numeric, 0) > 0;
      select z.patient, z.advance into v_wait, v_adv from clinic_reception.patient_waiting(p_workspace, v_visit.patient_id) z where z.visit_id = v_visit.id;
    end if;
  end if;$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'collected', (select coalesce(sum((x->>'collected')::numeric), 0) from$q$,
     $q$'advance', coalesce(v_adv, 0), 'collected', coalesce(v_adv, 0) + (select coalesce(sum((x->>'collected')::numeric), 0) from$q$),
    ('ro_inner.clinic_reception_booking_details(uuid,uuid)', $q$'remaining', (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$,
     $q$'remaining', coalesce(v_wait, 0) - coalesce(v_adv, 0) + (select coalesce(sum((x->>'remaining')::numeric), 0) from$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
