-- Rollback of 20261231730000_waiting_money_in_windows: both windows count the invoices only again, and the helper goes. No data to undo.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';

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
       $b$'remaining', coalesce(v_wait, 0) - coalesce(v_adv, 0) + (select coalesce(sum((x->>'remaining')::numeric), 0) from$b$)) v(k, f, a, b) order by k desc loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.b in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.b, ''))) / length(r.b);
    if n <> 1 or (position(r.a in r.b) = 0 and position(r.a in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.b, r.a);
  end loop;
end $m$;

drop function clinic_reception.visit_waiting(uuid);
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
