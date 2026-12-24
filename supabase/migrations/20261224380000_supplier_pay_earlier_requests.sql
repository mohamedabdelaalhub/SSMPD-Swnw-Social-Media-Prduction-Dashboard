-- «طلب سداد مورد» shows, as soon as the supplier is chosen, what the employee could not see before: that an invoice was already asked for (waiting, or
-- refused and why), what waiting payments hold of the supplier's balance, and how an old unlinked payment was paid.
-- Read only: clinic_finance_supplier_pay('context') gains the keys held and requests, and method on each unlinked payment. No check, amount or posting changes.
-- Rollback: supabase/rollbacks/20261224380000_supplier_pay_earlier_requests.rollback.sql — live dry-run: tests/supplier-pay-earlier-requests-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.supplier_earlier_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['clinic_finance.supplier_pay_before_wht(text,jsonb)', 'clinic_finance.supplier_pay_problem(uuid,numeric,boolean)', 'clinic_finance.allowed(text)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
end $$;
-- >>> body >>>
create table clinic_finance.supplier_earlier_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_earlier_saved_defs enable row level security;
revoke all on clinic_finance.supplier_earlier_saved_defs from public, anon, authenticated;

-- the payment requests that named an invoice (or the opening balance) of this supplier: every one still waiting, and the last refused one when no
-- payment was approved on that invoice after it. The invoice itself may be missing from 'invoices' (all of it held by a waiting request).
create function clinic_finance.supplier_pay_requests(p_supplier uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  with t as (
    select coalesce(a.receipt_id, a.opening_id) inv, a.receipt_id, a.opening_id, a.amount, x.status, x.created_at, x.review_note,
           row_number() over (partition by coalesce(a.receipt_id, a.opening_id), x.status = 'pending' order by x.created_at desc, x.id) n
      from clinic_finance.supplier_payment_invoices a join clinic_finance.supplier_actions x on x.id = a.action_id
     where x.supplier_id = p_supplier and x.kind = 'supplier_payment')
  select coalesce(jsonb_agg(jsonb_build_object('invoice_id', t.inv, 'kind', case when t.opening_id is null then 'invoice' else 'opening' end,
           'reference', coalesce(r.reference, 'رصيد افتتاحي'), 'status', t.status, 'at', t.created_at, 'amount', t.amount,
           'reason', case when t.status = 'rejected' then nullif(btrim(coalesce(t.review_note, '')), '') end) order by t.created_at, t.inv), '[]'::jsonb)
    from t left join clinic_finance.supplier_receipts r on r.id = t.receipt_id
   where t.status = 'pending' or (t.status = 'rejected' and t.n = 1)
$$;
revoke all on function clinic_finance.supplier_pay_requests(uuid) from public, anon, authenticated;

do $do$
declare fn constant text := 'clinic_finance.supplier_pay_before_wht(text,jsonb)'; r record; d text; n int;
begin
  d := pg_get_functiondef(fn::regprocedure);
  insert into clinic_finance.supplier_earlier_saved_defs(name, def) values (fn, d);
  for r in select * from (values
    -- how an old payment was paid
    (1, $a$'at', coalesce(a.reviewed_at, a.created_at), 'label', a.reference) u$a$, $b$'at', coalesce(a.reviewed_at, a.created_at), 'label', a.reference, 'method', a.method) u$b$),
    -- what other waiting payments hold of the balance (the same sum the request is refused on), and the earlier requests
    (2, $a$'can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'));$a$,
        $b$'held', (select coalesce(sum(h.amount), 0) from clinic_finance.supplier_actions h where h.supplier_id = sup and h.kind = 'supplier_payment' and h.status = 'pending'),
      'requests', clinic_finance.supplier_pay_requests(sup),
      'can_create', clinic_finance.allowed('create'), 'can_review', clinic_finance.allowed('review'));$b$)) v(i, a, b) order by i loop
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', r.i, fn, n; end if;
    d := replace(d, r.a, r.b);
  end loop;
  execute d;
  update clinic_finance.supplier_earlier_saved_defs set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = fn::regprocedure) where name = fn;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
