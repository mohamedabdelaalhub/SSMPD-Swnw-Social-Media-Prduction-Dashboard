-- Two windows said «الباقي 0» / «المتحصّل 0» for a patient whose service is not executed yet: «تسجيل تحصيل» (the review above the amount) and «تفاصيل» of a booking.
-- Before: both added up the invoices only, and the invoice is written at «تنفيذ». So who paid 600 in advance showed «المتحصّل 0», who owes 400 showed «الباقي 0»,
--   and a letter (450 on the entity, 50 on the patient) showed «الباقي 0» and nothing on the entity.
-- Now: the waiting services of an OPEN visit are counted with the numbers the arrival window already asks by (order_share, credit_for_visit, visit_held), in one place:
--   clinic_reception.visit_waiting. «الباقي» = invoices still due + waiting services − what the patient already paid for them; «المتحصّل» = collected on invoices + that advance.
--   «تفاصيل» also lists the entity's part of a waiting service, as it does after the execution.
-- Unchanged: executed services, closed visits, every amount per service, credit, receipts, who may see money. Read only: nothing is written.
-- A booking that has not arrived keeps its window as it is.
-- New helper + clinic_reception_collect_review and clinic_reception_booking_details patched on exact anchors, in the layer that holds the text.
-- Rollback: supabase/rollbacks/20261231730000_waiting_money_in_windows.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.visit_waiting(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.order_external_extra(uuid)') is null then raise exception 'طبّق المبلغ الإضافي للخدمة الخارجية (20261231720000) أولًا'; end if;
end $$;

-- the services of an open visit that are not executed yet: the patient's part, and how much of it his advance already covers
create function clinic_reception.visit_waiting(p_visit uuid, out patient numeric, out advance numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select w.patient, case when w.patient > 0 then least(w.patient, greatest(0, clinic_reception.credit_for_visit(v.workspace_id, v.patient_id, v.id) + clinic_reception.visit_held(v.id))) else 0 end
    from clinic_reception.visits v
    cross join lateral (select coalesce(sum(clinic_reception.order_patient_estimate(o.id)), 0) patient from clinic_reception.orders o
                         where o.visit_id = v.id and o.status = 'ordered' and v.status = 'open') w
   where v.id = p_visit $$;
revoke all on function clinic_reception.visit_waiting(uuid) from public, anon, authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then revoke all on function clinic_reception.visit_waiting(uuid) from service_role; end if; end $$;

do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^(public|ro_inner)\.clinic_reception_collect_review$',
       $a$'amount', coalesce(i.amount,$a$,
       $b$'external_extra', clinic_reception.order_external_extra(o.id), 'amount', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$b$),
      (2, '^(public|ro_inner)\.clinic_reception_collect_review$',
       $a$'paid', coalesce(sum((s->>'paid')::numeric), 0), 'owed', coalesce(sum((s->>'owed')::numeric), 0))$a$,
       $b$'paid', coalesce(sum((s->>'paid')::numeric), 0),
                 -- a waiting service has no invoice yet: what the patient still pays for it (20261231730000)
                 'owed', coalesce(sum((s->>'owed')::numeric), 0)
                         + coalesce((select sum(z.patient - z.advance) from jsonb_array_elements(v_visits) v0 cross join lateral clinic_reception.visit_waiting((v0->>'id')::uuid) z), 0))$b$),
      (3, '^(public|ro_inner)\.clinic_reception_booking_details$',
       $a$v_inv uuid[]; can_book boolean$a$,
       $b$v_inv uuid[]; v_wait numeric := 0; v_adv numeric := 0; can_book boolean$b$),
      (4, '^(public|ro_inner)\.clinic_reception_booking_details$',
       $a$'due', coalesce(i.amount,$a$,
       $b$'external_extra', clinic_reception.order_external_extra(o.id), 'due', clinic_reception.order_external_extra(o.id) + coalesce(i.amount,$b$),
      (5, '^(public|ro_inner)\.clinic_reception_booking_details$',
       $a$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
  end if;$a$,
       $b$(i.payer_amount > 0 or c.id is not null or i.credit_amount > 0);
    -- not executed yet: the entity's part of a waiting service, and what the patient still pays / already paid (20261231730000)
    if v_visit.status = 'open' then
      select v_insurance || coalesce(jsonb_agg(jsonb_build_object('service', coalesce(o.snapshot->>'name', 'خدمة'), 'payer_amount', (h.s->>'payer')::numeric, 'entity', h.s->>'payer_name') order by o.created_at), '[]')
        into v_insurance from clinic_reception.orders o cross join lateral (select clinic_reception.order_share(o.id) s) h
       where o.visit_id = v_visit.id and o.status = 'ordered' and coalesce((h.s->>'payer')::numeric, 0) > 0;
      select z.patient, z.advance into v_wait, v_adv from clinic_reception.visit_waiting(v_visit.id) z;
    end if;
  end if;$b$),
      (6, '^(public|ro_inner)\.clinic_reception_booking_details$',
       $a$'collected', (select coalesce(sum((x->>'collected')::numeric), 0) from$a$,
       $b$'advance', coalesce(v_adv, 0), 'collected', coalesce(v_adv, 0) + (select coalesce(sum((x->>'collected')::numeric), 0) from$b$),
      (7, '^(public|ro_inner)\.clinic_reception_booking_details$',
       $a$'remaining', (select coalesce(sum((x->>'remaining')::numeric), 0) from$a$,
       $b$'remaining', coalesce(v_wait, 0) - coalesce(v_adv, 0) + (select coalesce(sum((x->>'remaining')::numeric), 0) from$b$)) v(k, f, a, b) order by k loop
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
