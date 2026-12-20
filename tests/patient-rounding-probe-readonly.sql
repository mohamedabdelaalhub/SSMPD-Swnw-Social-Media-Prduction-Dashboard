-- READ-ONLY probe (begin … read only … rollback, nothing written) for the owner rule 2026-12-20 «وديما بلاش القروش … بالزيادة مش
-- بالنقصان»: where a patient-facing amount carries piasters today and how many live rows a whole-pound round-UP would touch.
-- Live reception workspaces only. Counts and amounts only: no patient, staff or item names; ids cut to 8 characters.
-- "pt" = piasters, i.e. value <> ceil(value). "add" = what rounding up would add (sum of ceil(v) - v).
begin;
set transaction read only;
set local statement_timeout = '60s';
with live as (select id from clinic_reception.workspaces where mode = 'live'),
o as (select ord.*, round(ord.price * ord.quantity * (1 - ord.discount / 100), 2) net
        from clinic_reception.orders ord join live on live.id = ord.workspace_id
       where ord.status <> 'cancelled' and ord.created_at >= '2026-12-01'),
inv as (select i.* from clinic_reception.invoices i join live on live.id = i.workspace_id where i.created_at >= '2026-12-01')
select 'r1 reception item sale prices' part, null::text k,
  jsonb_build_object('items', count(*), 'pt', count(*) filter (where rx.sale_price <> ceil(rx.sale_price)),
    'pt_billable', count(*) filter (where rx.sale_price <> ceil(rx.sale_price) and rx.patient_billable),
    'add_avg', round(avg(ceil(rx.sale_price) - rx.sale_price) filter (where rx.sale_price <> ceil(rx.sale_price)), 2)) v
  from clinic_reception.items rx join live on live.id = rx.workspace_id
union all
select 'r2 inventory prices (active)', null,
  jsonb_build_object('items', count(*), 'current_pt', count(*) filter (where i.current_sale_price <> ceil(i.current_sale_price)),
    'fixed_pt', count(*) filter (where (to_jsonb(i)->>'fixed_sale_price')::numeric <> ceil((to_jsonb(i)->>'fixed_sale_price')::numeric)),
    'ceiling_set', count(*) filter (where to_jsonb(i)->>'max_sale_price' is not null),
    'ceiling_pt', count(*) filter (where (to_jsonb(i)->>'max_sale_price')::numeric <> ceil((to_jsonb(i)->>'max_sale_price')::numeric)))
  from public.inventory_items i where i.active
union all
select 'r3 December orders (service lines)', null,
  jsonb_build_object('orders', count(*), 'net_pt', count(*) filter (where net <> ceil(net)),
    'price_pt', count(*) filter (where price <> ceil(price)), 'with_discount', count(*) filter (where discount > 0),
    'discount_and_pt', count(*) filter (where discount > 0 and net <> ceil(net)), 'add', coalesce(sum(ceil(net) - net), 0))
  from o
union all
select 'r3b … net with piasters by discount %', discount::text,
  jsonb_build_object('orders', count(*), 'add', sum(ceil(net) - net))
  from o where net <> ceil(net) group by discount
union all
select 'r4 active price lists: items with piasters', left(l.id::text, 8),
  jsonb_build_object('status', l.status, 'contract', l.contract_id is not null, 'items', count(it.*),
    'fixed_pt', count(*) filter (where it.fixed_price <> ceil(it.fixed_price)),
    'disc_pct', count(*) filter (where it.discount_percent > 0), 'disc_amt_pt', count(*) filter (where it.discount_amount <> ceil(it.discount_amount)))
  from clinic_prices.lists l left join clinic_prices.items it on it.list_id = l.id
 where l.status = 'active' or l.id::text like 'a1502b18%' group by l.id, l.status, l.contract_id
union all
select 'r5 December invoices (stay untouched — info)', null,
  jsonb_build_object('invoices', count(*), 'amount_pt', count(*) filter (where amount <> ceil(amount)),
    'patient_share_pt', count(*) filter (where amount - payer_amount <> ceil(amount - payer_amount)),
    'with_payer', count(*) filter (where payer_amount > 0), 'add_if_rounded', coalesce(sum(ceil(amount - payer_amount) - (amount - payer_amount)), 0))
  from inv
order by 1, 2;
rollback;
