-- «فاتورة مورد مباشرة»: one item with two lots (two expiry dates) on one invoice.
-- Before: an item could be written once, and the rest under the same invoice number was refused, so people typed one date for everything. Now the same item may come again with another lot number
-- or expiry; only the same item with the same lot and date is refused. Each lot goes into the stock with its own date. The price of the item must be the same in its lines (the
-- receiving step compares it with the invoice's own request).
-- Rollback: supabase/rollbacks/20261231620000_two_lots_one_invoice.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', $q$  if (select count(distinct x->>'item_id') from jsonb_array_elements(p_payload->'lines') x) <> jsonb_array_length(p_payload->'lines') then
    raise exception 'الصنف متكرر في الفاتورة؛ اجمع كميته في سطر واحد';$q$,
     $q$  if (select count(distinct (x->>'item_id', lower(trim(coalesce(x->>'lot_number', ''))), coalesce(x->>'expiry_date', ''), coalesce(x->>'production_date', ''))) from jsonb_array_elements(p_payload->'lines') x) <> jsonb_array_length(p_payload->'lines') then
    raise exception 'الصنف متكرر بنفس التشغيلة في الفاتورة؛ اجمع كميته في سطر واحد';$q$),
    ('clinic_finance.inventory_direct_invoice_before_pharmacy(text,jsonb)', $q$  -- An approved purchase request for exactly this invoice$q$,
     $q$  -- two lots of one item: one request line with the whole quantity, two receipt lines
  if exists (select 1 from jsonb_array_elements(reqlines) x group by x->>'item_id' having count(distinct (x->>'unit_cost')::numeric) > 1) then
    raise exception 'نفس الصنف مكتوب بسعرين في الفاتورة؛ لازم سعر العبوة يبقى واحد في كل سطوره'; end if;
  select jsonb_agg(g.one || jsonb_build_object('quantity', g.q) order by g.first_) into reqlines
    from (select (array_agg(x.v order by x.n))[1] one, sum((x.v->>'quantity')::numeric) q, min(x.n) first_ from jsonb_array_elements(reqlines) with ordinality x(v, n) group by x.v->>'item_id') g;

  -- An approved purchase request for exactly this invoice$q$),
    ('public.inventory_direct_invoice(text,jsonb)', $q$(x->>'pc')::numeric, (x->>'up')::numeric, me);$q$,
     $q$(x->>'pc')::numeric, (x->>'up')::numeric, me)
      on conflict (receipt_id, item_id) do update set packs = clinic_finance.pharmacy_invoice_lines.packs + excluded.packs;   -- a second lot of the same item$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
