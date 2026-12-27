-- «فاتورة مورد» paid from a drawer now names the invoice(s) it settles. Until today «اتصرف» recorded a supplier payment with no invoice, so the paid invoice
-- stayed open in «طلب سداد مورد» and could be asked for and paid a second time.
--   * request: the desk may name the invoice(s); not required, because the invoice is often not recorded yet.
--   * approval: the accountant names them (or keeps the desk's choice). An approval without an invoice is refused (hint choose_invoice). The parts add up to the
--     amount, each within what is left on its invoice. The opening balance counts as an invoice, as in «طلب سداد مورد».
--   * while the request waits or is approved, its parts are held: «طلب سداد مورد» shows them as reserved and cannot ask for them again.
--   * «اتصرف» links the payment to the same invoices. Paying less than approved links less (the last invoices first give way). No entry or balance changes.
--   * actions 'supplier_lines' (the open invoices of one supplier) and 'unlinked' (drawer payments that name no invoice; the existing «اربط بالفواتير» links them).
-- A request approved before this file is paid as before and appears in 'unlinked'.
-- Rollback: supabase/rollbacks/20261224390000_drawer_supplier_invoice.rollback.sql — live dry-run: tests/drawer-supplier-invoice-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.drawer_request_invoices') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['public.clinic_finance_drawer_request(text,jsonb)', 'clinic_finance.drawer_request_before_pay_less(text,jsonb)', 'clinic_finance.drawer_row_merge(jsonb)',
      'clinic_finance.supplier_invoice_rows()', 'clinic_finance.supplier_open_lines(uuid)', 'clinic_finance.supplier_opening_open(uuid)', 'clinic_finance.supplier_opening_reserved(uuid)',
      'clinic_finance.supplier_opening_of(uuid)', 'clinic_finance.supplier_invoice_open(uuid)', 'clinic_finance.require_access(text)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
end $$;

create table clinic_finance.drawer_invoice_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.drawer_invoice_saved_defs enable row level security;
revoke all on clinic_finance.drawer_invoice_saved_defs from public, anon, authenticated;

create table clinic_finance.drawer_request_invoices(
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references clinic_finance.drawer_requests(id),
  receipt_id uuid references clinic_finance.supplier_receipts(id),
  opening_id uuid references clinic_finance.supplier_actions(id),
  ord int not null,
  amount numeric(14,2) not null check (amount > 0),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  check (num_nonnulls(receipt_id, opening_id) = 1),
  unique (request_id, receipt_id), unique (request_id, opening_id));
create index drawer_request_invoices_receipt on clinic_finance.drawer_request_invoices(receipt_id);
create index drawer_request_invoices_opening on clinic_finance.drawer_request_invoices(opening_id);
alter table clinic_finance.drawer_request_invoices enable row level security;
revoke all on clinic_finance.drawer_request_invoices from public, anon, authenticated;

-- what drawer requests still waiting to be paid hold of one invoice (or of the opening balance)
create function clinic_finance.drawer_invoice_reserved(p_target uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(i.amount), 0) from clinic_finance.drawer_request_invoices i join clinic_finance.drawer_requests q on q.id = i.request_id
   where (i.receipt_id = p_target or i.opening_id = p_target) and q.status in ('pending', 'first_ok', 'approved')
$$;
revoke all on function clinic_finance.drawer_invoice_reserved(uuid) from public, anon, authenticated;

do $do$
declare r record; d text; n int;
begin
  for r in select * from (values
    ('clinic_finance.supplier_invoice_rows()', $a$coalesce(pay.reserved, 0)$a$, $b$coalesce(pay.reserved, 0) + clinic_finance.drawer_invoice_reserved(rc.id)$b$),
    ('clinic_finance.supplier_opening_reserved(uuid)', $a$select coalesce(sum(a.amount), 0) from$a$, $b$select clinic_finance.drawer_invoice_reserved(p_id) + coalesce(sum(a.amount), 0) from$b$),
    ('clinic_finance.supplier_opening_open(uuid)', $a$select o.amount - coalesce((select$a$, $b$select o.amount - clinic_finance.drawer_invoice_reserved(p_id) - coalesce((select$b$)) v(fn, a, b) loop
    d := pg_get_functiondef(r.fn::regprocedure);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة', r.fn, n; end if;
    insert into clinic_finance.drawer_invoice_saved_defs(name, def) values (r.fn, d);
    execute replace(d, r.a, r.b);
    update clinic_finance.drawer_invoice_saved_defs set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = r.fn::regprocedure) where name = r.fn;
  end loop;
end $do$;

-- the invoices of one request, replaced as a whole. The parts must add up to the request and fit what is left on every invoice.
create function clinic_finance.drawer_set_invoices(p_request uuid, p_invoices jsonb, p_by uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare q clinic_finance.drawer_requests%rowtype; e jsonb; o int := 0; target uuid; part numeric; tot numeric := 0; rc uuid; left_ numeric;
begin
  select * into q from clinic_finance.drawer_requests where id = p_request;
  if jsonb_typeof(p_invoices) is distinct from 'array' or jsonb_array_length(p_invoices) = 0 then
    raise exception 'اختار الفاتورة اللي المبلغ ده بيسددها' using hint = 'choose_invoice'; end if;
  if (select count(distinct x->>'id') from jsonb_array_elements(p_invoices) x) <> jsonb_array_length(p_invoices) then raise exception 'الفاتورة متكررة'; end if;
  delete from clinic_finance.drawer_request_invoices where request_id = q.id;
  for e in select x from jsonb_array_elements(p_invoices) x loop
    o := o + 1;
    begin target := (e->>'id')::uuid; part := (e->>'amount')::numeric; exception when others then raise exception 'راجع المبلغ من كل فاتورة'; end;
    if part is null or part <= 0 or part::text in ('NaN', 'Infinity', '-Infinity') or part <> round(part, 2) then raise exception 'راجع المبلغ من كل فاتورة'; end if;
    rc := (select z.id from clinic_finance.supplier_receipts z where z.id = target and z.supplier_id = q.supplier_id);
    if rc is null and clinic_finance.supplier_opening_of(target) is distinct from q.supplier_id then raise exception 'الفاتورة مش للمورد ده'; end if;
    left_ := case when rc is not null then clinic_finance.supplier_invoice_open(target) else clinic_finance.supplier_opening_open(target) end;
    if part > coalesce(left_, 0) then
      raise exception 'المبلغ أكبر من الباقي على الفاتورة % (% جنيه)', coalesce((select z.reference from clinic_finance.supplier_receipts z where z.id = rc), 'رصيد افتتاحي'),
        to_char(greatest(coalesce(left_, 0), 0), 'FM999999990.00') using hint = 'choose_invoice'; end if;
    insert into clinic_finance.drawer_request_invoices(request_id, receipt_id, opening_id, ord, amount, created_by)
      values (q.id, rc, case when rc is null then target end, o, part, p_by);
    tot := tot + part;
  end loop;
  if tot <> q.amount then
    raise exception 'مجموع الفواتير (% جنيه) لازم يساوي مبلغ الطلب (% جنيه)', to_char(tot, 'FM999999990.00'), to_char(q.amount, 'FM999999990.00') using hint = 'choose_invoice'; end if;
end $$;
revoke all on function clinic_finance.drawer_set_invoices(uuid, jsonb, uuid) from public, anon, authenticated;

-- every row the screens read (status, inbox, list, and the answer of each action) carries its invoices
alter function clinic_finance.drawer_row_merge(jsonb) rename to drawer_row_merge_before_invoices;
create function clinic_finance.drawer_row_merge(j jsonb) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.drawer_row_merge_before_invoices(j) || case when jsonb_typeof(j) = 'object' and j->>'kind' = 'supplier' and nullif(j->>'id', '') is not null
    then jsonb_build_object('invoices', (select coalesce(jsonb_agg(jsonb_build_object('id', coalesce(i.receipt_id, i.opening_id), 'kind', case when i.opening_id is null then 'invoice' else 'opening' end,
           'reference', coalesce(z.reference, 'رصيد افتتاحي'), 'amount', i.amount) order by i.ord), '[]'::jsonb)
           from clinic_finance.drawer_request_invoices i left join clinic_finance.supplier_receipts z on z.id = i.receipt_id where i.request_id = (j->>'id')::uuid))
    else '{}'::jsonb end
$$;
revoke all on function clinic_finance.drawer_row_merge(jsonb) from public, anon, authenticated;

alter function public.clinic_finance_drawer_request(text, jsonb) rename to drawer_request_before_invoices;
alter function public.drawer_request_before_invoices(text, jsonb) set schema clinic_finance;
revoke all on function clinic_finance.drawer_request_before_invoices(text, jsonb) from public, anon, authenticated;

create function public.clinic_finance_drawer_request(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); q clinic_finance.drawer_requests%rowtype; sup uuid; res jsonb; rest numeric; part numeric; i record; named boolean;
begin
  p := coalesce(p, '{}'::jsonb);

  if p_action = 'supplier_lines' then
    if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
    if not (public.has_role('accountant') or public.has_role('financial_manager') or clinic_finance.allowed('view')
            or exists (select 1 from clinic_finance.shifts s where s.cashier_id = me and s.status = 'open' and s.ended_at is null and not s.is_main)) then
      raise exception 'الفواتير دي للحسابات أو لموظف ورديته مفتوحة' using errcode = '42501'; end if;
    begin sup := (p->>'supplier_id')::uuid; exception when others then sup := null; end;
    if sup is null then raise exception 'اختار المورد'; end if;
    -- what the request itself already holds is free for that same request
    return jsonb_build_object('lines', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'reference', l.reference, 'day', l.day, 'open', l.open + l.own) order by l.day, l.reference), '[]'::jsonb)
      from (select z.id, z.kind, z.reference, z.day, z.open, coalesce((select sum(h.amount) from clinic_finance.drawer_request_invoices h join clinic_finance.drawer_requests hq on hq.id = h.request_id
                      where hq.id::text = p->>'request_id' and hq.status in ('pending', 'first_ok', 'approved') and z.id in (h.receipt_id, h.opening_id)), 0) own
              from (select v.id, 'invoice'::text kind, v.reference, coalesce(v.invoice_date, (v.received_at at time zone 'Africa/Cairo')::date) as day, v.remaining - v.reserved as open
                      from clinic_finance.supplier_invoice_rows() v where v.supplier_id = sup
                    union all
                    select a.id, 'opening', 'رصيد افتتاحي', (a.payload->>'as_of')::date, clinic_finance.supplier_opening_open(a.id)
                      from clinic_finance.supplier_actions a where clinic_finance.supplier_opening_of(a.id) = sup) z) l
     where l.open + l.own > 0));

  elsif p_action = 'unlinked' then
    perform clinic_finance.require_access('view');
    return jsonb_build_object('can_link', clinic_finance.allowed('create'), 'items', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'request_id', d.id, 'supplier_id', d.supplier_id,
        'supplier', s.name, 'amount', a.amount, 'at', d.paid_at, 'reference', a.reference, 'reason', d.reason, 'evidence', d.evidence, 'by', w.name) order by d.paid_at desc), '[]'::jsonb)
      from clinic_finance.drawer_requests d join clinic_finance.supplier_actions a on a.id = d.linked_id join public.inventory_suppliers s on s.id = d.supplier_id
      left join public.admins w on w.id = d.requested_by
     where d.kind = 'supplier' and d.status = 'paid' and a.status = 'approved' and not exists (select 1 from clinic_finance.supplier_payment_invoices k where k.action_id = a.id)));
  end if;

  if p_action not in ('request', 'review', 'pay') then return clinic_finance.drawer_request_before_invoices(p_action, p); end if;

  -- the same lock «طلب سداد مورد» takes, and in the same order (supplier first, then the day)
  if p_action = 'request' then
    begin sup := case when p->>'kind' = 'supplier' then (p->>'supplier_id')::uuid end; exception when others then sup := null; end;
  else
    select d.supplier_id into sup from clinic_finance.drawer_requests d where d.id::text = p->>'id';
  end if;
  if sup is null then return clinic_finance.drawer_request_before_invoices(p_action, p - 'invoices'); end if;
  perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || sup, 0));
  named := jsonb_typeof(p->'invoices') = 'array' and jsonb_array_length(p->'invoices') > 0;

  res := clinic_finance.drawer_request_before_invoices(p_action, p - 'invoices');   -- who may, the amount, the photo, the balance: unchanged
  select * into q from clinic_finance.drawer_requests where id = (res->>'id')::uuid;

  if p_action = 'request' then
    if named and q.status = 'pending' and not exists (select 1 from clinic_finance.drawer_request_invoices x where x.request_id = q.id) then
      perform clinic_finance.drawer_set_invoices(q.id, p->'invoices', me); end if;

  elsif p_action = 'review' then
    if q.status = 'approved' then
      if named then perform clinic_finance.drawer_set_invoices(q.id, p->'invoices', me);
      elsif not exists (select 1 from clinic_finance.drawer_request_invoices x where x.request_id = q.id) then perform clinic_finance.drawer_set_invoices(q.id, null, me);
      end if;
    end if;

  elsif q.status = 'paid' and q.linked_id is not null and not exists (select 1 from clinic_finance.supplier_payment_invoices k where k.action_id = q.linked_id) then
    rest := q.amount;
    for i in select x.* from clinic_finance.drawer_request_invoices x where x.request_id = q.id order by x.ord loop
      exit when rest <= 0;
      part := least(i.amount, rest); rest := rest - part;
      insert into clinic_finance.supplier_payment_invoices(action_id, receipt_id, opening_id, amount, created_by) values (q.linked_id, i.receipt_id, i.opening_id, part, me);
      if coalesce(case when i.receipt_id is not null then clinic_finance.supplier_invoice_open(i.receipt_id) else clinic_finance.supplier_opening_open(i.opening_id) end, -1) < 0 then
        raise exception 'الباقي على الفاتورة بقى أقل من المبلغ. الغي الطلب ده واطلب من جديد'; end if;
    end loop;
  end if;
  return clinic_finance.drawer_row_merge(res);
end $$;
revoke all on function public.clinic_finance_drawer_request(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_drawer_request(text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
