-- READ-ONLY probe (staff report 2026-12-19, via Main): «حساب الطبيب» → «اصرف حالات يوم فات» shows RX-424 (38.70) and RX-425 (250) on
-- «الأحد 13 ديسمبر» (Mariam's / Zeina's shift); the employee says the case was recorded on 10 Dec from Manar's drawer.
-- Source of that screen: public.clinic_reception_doctor_payout('detail') → clinic_finance.workday_case(invoice_id) (20261207740000):
--   «RX-…»  = 'RX-' || clinic_reception.invoices.invoice_no ; the date shown = clinic_reception.invoices.created_at ;
--   shift   = clinic_finance.workday_rx_shift(workspace, invoices.created_at, orders.executed_by): the reception shift open at the
--             INVOICE's created_at (executor's first, then main, then latest), else the shift of the first payment on it ;
--   work_day = clinic_reception.business_day(that shift's opened_at).  So the screen follows the INVOICE's time, not the visit's.
-- This file changes nothing (one transaction, temp objects only, ends in ROLLBACK). Output: id prefixes, times (Cairo), registers,
-- kinds/statuses/amounts — no patient names, phones or free-text notes.
begin;
set local statement_timeout = '60s';
create temp table pr(n serial, part text, ref text, detail text) on commit drop;
create function pg_temp.cai(t timestamptz) returns text language sql immutable as $$ select to_char(t at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') $$;
create function pg_temp.pick(j jsonb) returns text language sql stable as $$
  select coalesce(string_agg(k || '=' || case
      when v ~ '^[0-9a-f]{8}-[0-9a-f]{4}-' then left(v, 8)
      when v ~ '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}' then pg_temp.cai(v::timestamptz)
      else left(v, 40) end, ' · ' order by k), '')
    from (select key k, j->>key v from jsonb_object_keys(j) key) x
   where v is not null and k !~* '(name|phone|note|reason|text|comment|patient|national|address|payload|snapshot|description|email|file_no)'
     and k ~* '(_at$|_by$|_id$|^id$|status|kind|amount|fee|price|qty|quantity|day|date|action|source|method|number|_no$|is_|executed|state|shift)' $$;

do $$
declare inv record; r record; t text; ids text[];
begin
  for inv in select i.* from clinic_reception.invoices i where (to_jsonb(i)->>'invoice_no') in ('424','425') order by (to_jsonb(i)->>'invoice_no'), i.created_at loop
    t := 'RX-' || (to_jsonb(inv)->>'invoice_no');
    insert into pr(part, ref, detail) values ('1 invoice', t, pg_temp.pick(to_jsonb(inv)) || ' · service=' || coalesce(left((select coalesce(o.snapshot->>'name', '') from clinic_reception.orders o where o.id = inv.order_id), 60), left(to_jsonb(inv)->>'description', 60), '-')
      || ' · business_day(created_at)=' || clinic_reception.business_day(inv.created_at));
    if inv.order_id is not null then
      insert into pr(part, ref, detail) select '2 order', t, pg_temp.pick(to_jsonb(o)) from clinic_reception.orders o where o.id = inv.order_id; end if;
    if inv.visit_id is not null then
      insert into pr(part, ref, detail) select '3 visit', t, pg_temp.pick(to_jsonb(v)) || ' · business_day(visit created_at)=' || clinic_reception.business_day(v.created_at)
        from clinic_reception.visits v where v.id = inv.visit_id;
      -- the other invoices of the same visit (when was the visit's money made)
      insert into pr(part, ref, detail) select '3b same-visit invoice', t, 'RX-' || (to_jsonb(x)->>'invoice_no') || ' · ' || pg_temp.cai(x.created_at) || ' · ' || x.amount
        from clinic_reception.invoices x where x.visit_id = inv.visit_id and x.id <> inv.id order by x.created_at;
    end if;
    insert into pr(part, ref, detail) values ('4 screen (workday_case)', t,
      (select 'shift=' || coalesce(left(w->>'shift_id', 8), '-') || ' · register=' || coalesce(w->>'shift_name', '-') || ' · work_day=' || coalesce(w->>'work_day', '-')
              || ' · after_midnight=' || coalesce(w->>'after_midnight', '-') from (select clinic_finance.workday_case(inv.id) w) z));
    insert into pr(part, ref, detail) select '5 reception shift open at invoice time', t,
        left(s.id::text, 8) || ' · ' || coalesce(rg.name, '-') || ' · cashier ' || left(s.cashier_id::text, 8) || ' · main=' || coalesce(s.is_main::text, '-')
        || ' · opened ' || pg_temp.cai(s.opened_at) || ' · closed ' || coalesce(pg_temp.cai(s.closed_at), 'open') || ' · work_day ' || clinic_reception.business_day(s.opened_at)
      from clinic_reception.shifts s left join clinic_reception.registers rg on rg.id = s.register_id
     where s.workspace_id = inv.workspace_id and s.opened_at <= inv.created_at and coalesce(s.closed_at, s.opened_at + interval '20 hours') >= inv.created_at
     order by s.opened_at;
    insert into pr(part, ref, detail) select '6 payment', t,
        'payment ' || left(p.id::text, 8) || ' · ' || p.method || ' · paid ' || p.amount || ' · allocated ' || l.amount || ' (' || l.source || ') · at ' || pg_temp.cai(p.created_at)
        || ' · by ' || left(p.created_by::text, 8) || ' · shift ' || coalesce(left(p.shift_id::text, 8), '-') || ' · ' || coalesce(rg.name, '-')
        || ' · shift opened ' || coalesce(pg_temp.cai(s.opened_at), '-') || ' · cashier ' || coalesce(left(s.cashier_id::text, 8), '-')
      from clinic_reception.allocations l left join clinic_reception.payments p on p.id = l.payment_id
      left join clinic_reception.shifts s on s.id = p.shift_id left join clinic_reception.registers rg on rg.id = s.register_id
     where l.invoice_id = inv.id order by l.created_at;
    -- any correction / swap / late add / move that names this invoice, its order or its visit
    ids := array_remove(array[inv.id::text, inv.order_id::text, inv.visit_id::text], null);
    foreach t in array array['late_adds','service_swaps','visit_edit_lines','cross_shift_collects','source_fixes','fee_reroutes','arrival_voids','requests',
                             'line_reliefs','order_done','split_receipts','multi_receipts','approval_cases','transfers','refund_settlements'] loop
      if to_regclass('clinic_reception.' || t) is null then continue; end if;
      for r in execute format('select to_jsonb(x) j from clinic_reception.%I x where to_jsonb(x)::text like any($1)', t)
               using (select array_agg('%' || v || '%') from unnest(ids) v) loop
        insert into pr(part, ref, detail) values ('7 ' || t, 'RX-' || (to_jsonb(inv)->>'invoice_no'), pg_temp.pick(r.j)
          || coalesce(' · payload.kind=' || (r.j->'payload'->>'kind'), '') || coalesce(' · type=' || (r.j->>'type'), ''));
      end loop;
    end loop;
    insert into pr(part, ref, detail) select '8 reception audit', 'RX-' || (to_jsonb(inv)->>'invoice_no'), a.action || ' · ' || pg_temp.cai(a.created_at) || ' · actor ' || left(a.actor_id::text, 8) || ' · entity ' || left(a.entity_id::text, 8)
      from clinic_reception.audit a where a.entity_id::text = any(ids) order by a.created_at;
    insert into pr(part, ref, detail) select '9 finance audit', 'RX-' || (to_jsonb(inv)->>'invoice_no'), a.action || ' · ' || pg_temp.cai(a.created_at) || ' · actor ' || left(a.actor::text, 8) || ' · entity ' || left(a.entity_id::text, 8)
      from clinic_finance.audit a where a.entity_id::text = any(ids) order by a.created_at;
    insert into pr(part, ref, detail) select '10 finance entries', 'RX-' || (to_jsonb(inv)->>'invoice_no'), pg_temp.pick(to_jsonb(e))
      from clinic_finance.entries e where e.source_id::text = any(ids) order by e.created_at;
  end loop;
  if not exists (select 1 from pr) then insert into pr(part, ref, detail) values ('0', '-', 'no clinic_reception.invoices with invoice_no 424 / 425'); end if;
end $$;

-- the doctor-dues payout state of those invoices (paid / requested / not yet): doctor_payout_invoices + its doctor_payouts row
do $$ begin
  if to_regclass('clinic_finance.doctor_payout_invoices') is not null then
    insert into pr(part, ref, detail) select '11 payout line', 'RX-' || (to_jsonb(i)->>'invoice_no'),
           pg_temp.pick(to_jsonb(x)) || ' || payout: ' || coalesce(pg_temp.pick(to_jsonb(dp)), 'none')
      from clinic_finance.doctor_payout_invoices x
      join clinic_reception.invoices i on i.id::text = to_jsonb(x)->>'invoice_id'
      left join clinic_finance.doctor_payouts dp on dp.id::text = to_jsonb(x)->>'payout_id'
     where (to_jsonb(i)->>'invoice_no') in ('424','425');
  end if;
end $$;

select part, ref, detail from pr order by ref, n;
rollback;
