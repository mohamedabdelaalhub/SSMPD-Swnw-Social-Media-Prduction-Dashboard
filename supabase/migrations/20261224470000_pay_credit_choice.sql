-- 20261224470000_pay_credit_choice — a maintenance invoice, or a device bought on credit, can be paid from the drawer (owner 2026-12-25 «وجهّز مسودة تخلّي
-- فاتورة الصيانة أو الجهاز بالأجل تتسدد من الدرج»). Pictures: docs/ui-references/mockups/2026-12-25-maintenance-from-drawer/screens.png
-- Such an invoice is recorded in «مصروف أو أصل ثابت» with «آجل على المورد» and approved by a second person: Dr 1211 or the expense / Cr 2111, and the amount goes on
-- the supplier's account. It was in the balance but in no list of open invoices, so since 20261224390000 no drawer payment could name it, nor «طلب سداد مورد».
--   * it becomes a third kind of open line next to the received invoice and the opening balance: left = cost − paid − held. One figure for every reader.
--   * a payment names it through choice_id; the entry of the payment is unchanged (Dr 2111 / Cr cash or bank): no new expense, no second asset.
--   * nothing else moves: who may ask, approve and pay, the limits, the photo, the balance check, the locks.
-- Anchored patches; the old bodies are kept in clinic_finance.credit_choice_saved_defs. Needs 20261224390000.
-- Rollback: supabase/rollbacks/20261224470000_pay_credit_choice.rollback.sql (refused once a payment or a request names such an invoice).
-- Live dry-run: tests/pay-credit-choice-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.credit_choice_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.asset_classifications') is null or to_regclass('clinic_finance.drawer_request_invoices') is null or to_regclass('clinic_finance.supplier_wht_lines') is null then
    raise exception 'طبّق 20261224390000 الأول'; end if;
end $$;
create table clinic_finance.credit_choice_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.credit_choice_saved_defs enable row level security;
revoke all on clinic_finance.credit_choice_saved_defs from public, anon, authenticated;

-- 1. a payment, a drawer request and a withholding line may name it: exactly one of the three targets
do $$ declare t text; c record; begin
  foreach t in array array['supplier_payment_invoices', 'supplier_wht_lines', 'drawer_request_invoices'] loop
    select x.conname into strict c from pg_constraint x where x.conrelid = ('clinic_finance.' || t)::regclass and x.contype = 'c' and pg_get_constraintdef(x.oid) like '%num_nonnulls(receipt_id, opening_id)%';
    execute format('alter table clinic_finance.%I add column choice_id uuid references clinic_finance.asset_classifications(id)', t);
    execute format('alter table clinic_finance.%I drop constraint %I', t, c.conname);
    execute format('alter table clinic_finance.%I add constraint %I check (num_nonnulls(receipt_id, opening_id, choice_id) = 1)', t, c.conname);
  end loop;
end $$;
create unique index supplier_payment_invoices_action_choice on clinic_finance.supplier_payment_invoices(action_id, choice_id) where choice_id is not null;
create unique index supplier_payment_invoices_event_choice on clinic_finance.supplier_payment_invoices(event_id, choice_id) where choice_id is not null;
create index supplier_payment_invoices_choice on clinic_finance.supplier_payment_invoices(choice_id) where choice_id is not null;
create unique index drawer_request_invoices_request_choice on clinic_finance.drawer_request_invoices(request_id, choice_id) where choice_id is not null;
create index drawer_request_invoices_choice on clinic_finance.drawer_request_invoices(choice_id) where choice_id is not null;

-- 2. what is left on it
create function clinic_finance.supplier_credit_rows() returns table(id uuid, supplier_id uuid, kind text, title text, reference text, label text, day date, at timestamptz, total numeric, paid numeric, reserved numeric, open numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select c.id, c.supplier_id, c.choice, c.name, c.supplier_ref, c.name || ' — فاتورة ' || c.supplier_ref, (coalesce(c.reviewed_at, c.created_at) at time zone 'Africa/Cairo')::date,
         coalesce(c.reviewed_at, c.created_at), c.cost, z.paid, z.reserved, c.cost - z.paid - z.reserved
    from clinic_finance.asset_classifications c
    cross join lateral (
      select coalesce(sum(a.amount) filter (where a.event_id is not null or (x.status = 'approved' and coalesce(q.status, 'open') <> 'bounced')), 0) paid,
             coalesce(sum(a.amount) filter (where x.status = 'pending'), 0) + clinic_finance.drawer_invoice_reserved(c.id) reserved
        from clinic_finance.supplier_payment_invoices a left join clinic_finance.supplier_actions x on x.id = a.action_id
        left join clinic_finance.supplier_cheques q on q.action_id = a.action_id where a.choice_id = c.id) z
   where c.funding = 'supplier' and c.status = 'approved'
$$;
revoke all on function clinic_finance.supplier_credit_rows() from public, anon, authenticated;
create function clinic_finance.supplier_credit_of(p_id uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select c.supplier_id from clinic_finance.asset_classifications c where c.id = p_id and c.funding = 'supplier' and c.status = 'approved'
$$;
revoke all on function clinic_finance.supplier_credit_of(uuid) from public, anon, authenticated;
create function clinic_finance.supplier_credit_open(p_id uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select r.open from clinic_finance.supplier_credit_rows() r where r.id = p_id
$$;
revoke all on function clinic_finance.supplier_credit_open(uuid) from public, anon, authenticated;
create function clinic_finance.supplier_credit_label(p_id uuid) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select c.name || ' — فاتورة ' || c.supplier_ref from clinic_finance.asset_classifications c where c.id = p_id
$$;
revoke all on function clinic_finance.supplier_credit_label(uuid) from public, anon, authenticated;

-- 3. every reader and writer of the other two kinds learns the third one (n = how many times the anchor must be there)
do $do$
declare f record; r record; d text; n int; o oid;
begin
  create temp table credit_choice_patch(ord serial, fn text, n int, a text, b text) on commit drop;
  insert into credit_choice_patch(fn, n, a, b) values
    ('clinic_finance.drawer_invoice_reserved(uuid)', 1, $a$i.opening_id = p_target)$a$, $b$i.opening_id = p_target or i.choice_id = p_target)$b$),
    ('clinic_finance.supplier_open_lines(uuid)', 1, $a$from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier) q$a$, $b$from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier
      union all
      select k.id, k.kind, k.label, k.day, k.open, 1, k.at, '' from clinic_finance.supplier_credit_rows() k where k.supplier_id = p_supplier) q$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$coalesce(r.reference, 'رصيد افتتاحي'), '، ' order by coalesce(r.invoice_date, (op.payload->>'as_of')::date), r.reference)$a$, $b$coalesce(r.reference, clinic_finance.supplier_credit_label(ch.id), 'رصيد افتتاحي'), '، ' order by coalesce(r.invoice_date, (op.payload->>'as_of')::date), r.reference)$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$left join clinic_finance.supplier_actions op on op.id = a.opening_id
$a$, $b$left join clinic_finance.supplier_actions op on op.id = a.opening_id left join clinic_finance.asset_classifications ch on ch.id = a.choice_id
$b$),
    ('clinic_finance.supplier_statement_rows(uuid)', 1, $a$where coalesce(r.supplier_id, op.supplier_id) = p_supplier$a$, $b$where coalesce(r.supplier_id, op.supplier_id, ch.supplier_id) = p_supplier$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$coalesce(a.receipt_id, a.opening_id) inv, a.receipt_id, a.opening_id,$a$, $b$coalesce(a.receipt_id, a.opening_id, a.choice_id) inv, a.receipt_id, a.opening_id, a.choice_id,$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$partition by coalesce(a.receipt_id, a.opening_id),$a$, $b$partition by coalesce(a.receipt_id, a.opening_id, a.choice_id),$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$case when t.opening_id is null then 'invoice' else 'opening' end$a$, $b$case when t.choice_id is not null then 'credit' when t.opening_id is null then 'invoice' else 'opening' end$b$),
    ('clinic_finance.supplier_pay_requests(uuid)', 1, $a$coalesce(r.reference, 'رصيد افتتاحي')$a$, $b$coalesce(r.reference, clinic_finance.supplier_credit_label(t.choice_id), 'رصيد افتتاحي')$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$                        and clinic_finance.supplier_opening_open(o.id) > 0),$a$, $b$                        and clinic_finance.supplier_opening_open(o.id) > 0)
                   || (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'no', null, 'kind', k.kind, 'reference', k.label, 'invoice_date', k.day, 'total', k.total, 'returns', 0,
                         'paid', k.paid, 'reserved', k.reserved, 'open', k.open) order by k.day, k.label), '[]') from clinic_finance.supplier_credit_rows() k where k.supplier_id = sup and k.open > 0),$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 2, $a$      elsif clinic_finance.supplier_opening_of(rid) = sup then cap := clinic_finance.supplier_opening_open(rid);$a$, $b$      elsif clinic_finance.supplier_opening_of(rid) = sup then cap := clinic_finance.supplier_opening_open(rid);
      elsif clinic_finance.supplier_credit_of(rid) = sup then cap := clinic_finance.supplier_credit_open(rid);$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$coalesce((select reference from clinic_finance.supplier_receipts where id = rid), 'رصيد افتتاحي')$a$, $b$coalesce((select reference from clinic_finance.supplier_receipts where id = rid), clinic_finance.supplier_credit_label(rid), 'رصيد افتتاحي')$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, amount, created_by)
      select v, r.id, case when r.id is null then (e->>'id')::uuid end,$a$, $b$insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, choice_id, amount, created_by)
      select v, r.id, case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is null then (e->>'id')::uuid end,
             case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is not null then (e->>'id')::uuid end,$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$supplier_payment_invoices(action_id, event_id, receipt_id, opening_id, amount, created_by)$a$, $b$supplier_payment_invoices(action_id, event_id, receipt_id, opening_id, choice_id, amount, created_by)$b$),
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)', 1, $a$then ev.id end, r.id, case when r.id is null then (e->>'id')::uuid end,$a$, $b$then ev.id end, r.id,
             case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is null then (e->>'id')::uuid end,
             case when r.id is null and clinic_finance.supplier_credit_of((e->>'id')::uuid) is not null then (e->>'id')::uuid end,$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$insert into clinic_finance.supplier_wht_lines(action_id, receipt_id, opening_id, paid, base, amount)$a$, $b$insert into clinic_finance.supplier_wht_lines(action_id, receipt_id, opening_id, choice_id, paid, base, amount)$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$select v, rc.id, case when rc.id is null then ids[i] end, paids[i]$a$, $b$select v, rc.id, case when rc.id is null and clinic_finance.supplier_credit_of(ids[i]) is null then ids[i] end,
                 case when rc.id is null and clinic_finance.supplier_credit_of(ids[i]) is not null then ids[i] end, paids[i]$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$jsonb_build_object('reference', coalesce(rc.reference, 'رصيد افتتاحي'),$a$, $b$jsonb_build_object('reference', coalesce(rc.reference, clinic_finance.supplier_credit_label(l.choice_id), 'رصيد افتتاحي'),$b$),
    ('public.clinic_finance_supplier_pay(text,jsonb)', 1, $a$(rc.created_at at time zone 'Africa/Cairo')::date, (op.payload->>'as_of')::date),$a$, $b$(rc.created_at at time zone 'Africa/Cairo')::date, (op.payload->>'as_of')::date, (select k.day from clinic_finance.supplier_credit_rows() k where k.id = l.choice_id)),$b$),
    ('public.clinic_finance_supplier_invoices(text,jsonb)', 1, $a$                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions o on o.id = a.opening_id where a.action_id = act.id),$a$, $b$                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions o on o.id = a.opening_id where a.action_id = act.id)
               || (select coalesce(jsonb_agg(jsonb_build_object('kind', k.kind, 'reference', k.label, 'total', k.total, 'this', a.amount) order by k.day, k.label), '[]')
                     from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_credit_rows() k on k.id = a.choice_id where a.action_id = act.id),$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$left_ numeric;
$a$, $b$left_ numeric; cr boolean;
$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$    if rc is null and clinic_finance.supplier_opening_of(target) is distinct from q.supplier_id then$a$, $b$    cr := rc is null and coalesce(clinic_finance.supplier_credit_of(target) = q.supplier_id, false);   -- a device or a maintenance invoice on credit
    if rc is null and not cr and clinic_finance.supplier_opening_of(target) is distinct from q.supplier_id then$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$then clinic_finance.supplier_invoice_open(target) else$a$, $b$then clinic_finance.supplier_invoice_open(target) when cr then clinic_finance.supplier_credit_open(target) else$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$where z.id = rc), 'رصيد افتتاحي')$a$, $b$where z.id = rc), case when cr then clinic_finance.supplier_credit_label(target) end, 'رصيد افتتاحي')$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$(request_id, receipt_id, opening_id, ord,$a$, $b$(request_id, receipt_id, opening_id, choice_id, ord,$b$),
    ('clinic_finance.drawer_set_invoices(uuid,jsonb,uuid)', 1, $a$case when rc is null then target end,$a$, $b$case when rc is null and not cr then target end, case when cr then target end,$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$coalesce(i.receipt_id, i.opening_id), 'kind', case when i.opening_id$a$, $b$coalesce(i.receipt_id, i.opening_id, i.choice_id), 'title', ch.name, 'kind', case when ch.id is not null then ch.choice when i.opening_id$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$coalesce(z.reference, 'رصيد افتتاحي')$a$, $b$coalesce(z.reference, ch.supplier_ref, 'رصيد افتتاحي')$b$),
    ('clinic_finance.drawer_row_merge(jsonb)', 1, $a$on z.id = i.receipt_id where$a$, $b$on z.id = i.receipt_id left join clinic_finance.asset_classifications ch on ch.id = i.choice_id where$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$'reference', l.reference, 'day', l.day,$a$, $b$'reference', l.reference, 'title', l.title, 'day', l.day,$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$select z.id, z.kind, z.reference, z.day,$a$, $b$select z.id, z.kind, z.title, z.reference, z.day,$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$z.id in (h.receipt_id, h.opening_id)$a$, $b$z.id in (h.receipt_id, h.opening_id, h.choice_id)$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$'invoice'::text kind, v.reference,$a$, $b$'invoice'::text kind, null::text title, v.reference,$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$select a.id, 'opening', 'رصيد افتتاحي',$a$, $b$select a.id, 'opening', null, 'رصيد افتتاحي',$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$where clinic_finance.supplier_opening_of(a.id) = sup) z)$a$, $b$where clinic_finance.supplier_opening_of(a.id) = sup
                    union all
                    select k.id, k.kind, k.title, k.reference, k.day, k.open from clinic_finance.supplier_credit_rows() k where k.supplier_id = sup) z)$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$(action_id, receipt_id, opening_id, amount, created_by) values (q.linked_id, i.receipt_id, i.opening_id, part, me)$a$, $b$(action_id, receipt_id, opening_id, choice_id, amount, created_by) values (q.linked_id, i.receipt_id, i.opening_id, i.choice_id, part, me)$b$),
    ('public.clinic_finance_drawer_request(text,jsonb)', 1, $a$then clinic_finance.supplier_invoice_open(i.receipt_id) else$a$, $b$then clinic_finance.supplier_invoice_open(i.receipt_id) when i.choice_id is not null then clinic_finance.supplier_credit_open(i.choice_id) else$b$),
    ('clinic_finance.drawer_request_before_pay_less(text,jsonb)', 1, $a$سجّل فاتورة المورد بأصنافها في المخزن الأول (المستحق %)$a$, $b$سجّل الفاتورة الأول: الأصناف في المخزن، والصيانة أو الجهاز من «مصروف أو أصل ثابت» (المستحق %)$b$);
  for f in select distinct p.fn from credit_choice_patch p loop
    o := to_regprocedure(f.fn); if o is null then raise exception 'ناقص %', f.fn; end if;
    d := pg_get_functiondef(o); insert into clinic_finance.credit_choice_saved_defs(name, def) values (f.fn, d);
    for r in select * from credit_choice_patch p where p.fn = f.fn order by p.ord loop
      n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
      if n <> r.n then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.ord, f.fn, n; end if;
      d := replace(d, r.a, r.b);
    end loop;
    execute d;
    update clinic_finance.credit_choice_saved_defs s set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = o) where s.name = f.fn;
  end loop;
  drop table credit_choice_patch;
end $do$;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
