-- 20261220050000 — «طلب سداد مورد»: one amount on account + withholding tax «الخصم من المنبع» + the printed notice
-- «إشعار خصم وتحصيل تحت حساب الضريبة». Owner 2026-12-20 «موافق ابنيها» on the mockups (asked by the financial manager in the finance
-- group); relayed by Main 10.
--   A) public.clinic_finance_supplier_pay('request', {mode:'amount', amount, …}): the server allocates ONE amount over the supplier's open
--      lines OLDEST FIRST — the payable opening balance «رصيد افتتاحي» first, then invoices by date — each fully settled before the next, the
--      last one may be partial; an amount above everything still open is refused. The allocation rows are ordinary invoice links
--      (clinic_finance.supplier_payment_invoices), so «every supplier payment names its invoices» still holds. 'allocate' previews it
--      (read-only). Choosing invoices by hand (today's request) is unchanged.
--   B) wht {kind:'supplies'|'services', base, tax_no} on a request (cash / bank / instapay — not a cheque): rate 1% supplies / 3% services,
--      on a base ≤ the paid amount (default the paid amount), tax registration number required (9 digits, saved on the supplier).
--      The invoices are settled by the FULL amount (supplier balance drops by all of it); at approval the cash / bank line is the amount
--      minus the withholding and the withholding goes to 2141 «ضرائب مستقطعة مستحقة» (the chart's existing withholding liability, already
--      payable through «سداد ضرائب/تأمينات»): Dr 2111 full = Cr cash/bank net + Cr 2141 withheld (second entry 'supplier_wht').
--      The withholding is split over the invoice lines pro-rata (largest remainder, 2 dp, total = sum of lines).
--   C) The notice number WHT-YYYY-NNNNNN is issued at approval (never on a pending / rejected request). 'notice' returns everything the
--      printed notice needs; 'notices' lists a supplier's notices for re-printing.
-- How: rename-wrapper of public.clinic_finance_supplier_pay (old body → clinic_finance.supplier_pay_before_wht, still answers every other
-- action and builds the request itself); ANCHORED patch of the approval posting line in the supplier command chain (refused unless found
-- exactly once); two new tables; a supplier column. Saved defs for an exact rollback.
-- Rollback: supabase/rollbacks/20261220050000_supplier_pay_amount_wht.rollback.sql (refuses once a withholding exists).
-- Live dry-run: tests/supplier-pay-amount-wht-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.supplier_wht') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_supplier_pay(text,jsonb)') is null or to_regprocedure('clinic_finance.supplier_opening_open(uuid)') is null then
    raise exception 'طبّق سداد المورد بالفواتير والرصيد الافتتاحي (20261216420000 / 20261217020000) الأول'; end if;
  if not exists (select 1 from clinic_finance.accounts where code = '2141') then raise exception 'حساب 2141 «ضرائب مستقطعة مستحقة» غير موجود'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'inventory_suppliers' and column_name = 'tax_registration_no') then
    raise exception 'عمود الرقم الضريبي للمورد موجود قبل كده — راجع قبل التطبيق'; end if;
end $$;
-- >>> body >>>
create table clinic_finance.supplier_wht_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.supplier_wht_saved_defs enable row level security;
revoke all on clinic_finance.supplier_wht_saved_defs from public, anon, authenticated;

alter table public.inventory_suppliers add column tax_registration_no text not null default '';

create table clinic_finance.supplier_wht(
  action_id uuid primary key references clinic_finance.supplier_actions(id),
  supplier_id uuid not null references public.inventory_suppliers(id),
  kind text not null check (kind in ('supplies', 'services')),
  rate numeric(5,2) not null check (rate in (1, 3)),
  paid numeric(14,2) not null check (paid > 0),
  base numeric(14,2) not null check (base > 0 and base <= paid),
  amount numeric(14,2) not null check (amount > 0 and amount < paid),
  supplier_tax_no text not null check (supplier_tax_no ~ '^[0-9]{3}-[0-9]{3}-[0-9]{3}$'),
  notice_year int, notice_seq int, notice_no text unique, issued_at timestamptz, issued_by uuid references public.admins(id),
  created_by uuid not null references public.admins(id),
  created_at timestamptz not null default now(),
  unique (notice_year, notice_seq),
  check ((notice_no is null) = (issued_at is null)));
alter table clinic_finance.supplier_wht enable row level security;
revoke all on clinic_finance.supplier_wht from public, anon, authenticated;

create table clinic_finance.supplier_wht_lines(
  id uuid primary key default gen_random_uuid(),
  action_id uuid not null references clinic_finance.supplier_wht(action_id),
  receipt_id uuid references clinic_finance.supplier_receipts(id),
  opening_id uuid references clinic_finance.supplier_actions(id),
  paid numeric(14,2) not null check (paid > 0),
  base numeric(14,2) not null check (base >= 0),
  amount numeric(14,2) not null check (amount >= 0),
  check (num_nonnulls(receipt_id, opening_id) = 1));
create index supplier_wht_lines_action on clinic_finance.supplier_wht_lines(action_id);
alter table clinic_finance.supplier_wht_lines enable row level security;
revoke all on clinic_finance.supplier_wht_lines from public, anon, authenticated;

-- a total split over weights in whole piastres (largest remainder): the parts always add up to the total
create function clinic_finance.split_cents(p_total numeric, p_weights numeric[]) returns numeric[]
language plpgsql immutable set search_path = pg_catalog, public as $$
declare n int := coalesce(array_length(p_weights, 1), 0); tw numeric := 0; tc bigint := round(p_total * 100); res bigint[]; fr numeric[]; i int; lft bigint;
  outv numeric[] := '{}';
begin
  for i in 1 .. n loop tw := tw + p_weights[i]; end loop;
  if n = 0 or tw <= 0 then return outv; end if;
  res := array_fill(0::bigint, array[n]); fr := array_fill(0::numeric, array[n]);
  for i in 1 .. n loop res[i] := floor(tc * p_weights[i] / tw); fr[i] := tc * p_weights[i] / tw - res[i]; end loop;
  lft := tc; for i in 1 .. n loop lft := lft - res[i]; end loop;
  for i in select u.ord::int from unnest(fr) with ordinality u(f, ord) order by u.f desc, u.ord limit greatest(lft, 0) loop res[i] := res[i] + 1; end loop;
  for i in 1 .. n loop outv := outv || round(res[i] / 100.0, 2); end loop;
  return outv;
end $$;
revoke all on function clinic_finance.split_cents(numeric, numeric[]) from public, anon, authenticated;

-- the supplier's open lines, oldest first: payable opening balance(s) first, then invoices by date
create function clinic_finance.supplier_open_lines(p_supplier uuid) returns table(id uuid, kind text, reference text, day date, open numeric, ord bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  select q.id, q.kind, q.reference, q.day, q.open, row_number() over (order by q.grp, q.day, q.at, q.no, q.id)
    from (
      select o.id, 'opening'::text as kind, 'رصيد افتتاحي (حتى ' || to_char((o.payload->>'as_of')::date, 'DD/MM/YYYY') || ')' as reference,
             (o.payload->>'as_of')::date as day, clinic_finance.supplier_opening_open(o.id) as open, 0 as grp, o.created_at as at, ''::text as no
        from clinic_finance.supplier_actions o
       where o.supplier_id = p_supplier and o.kind = 'supplier_opening' and o.status = 'approved' and o.payload->>'direction' = 'payable'
      union all
      select i.id, 'invoice', i.reference, coalesce(i.invoice_date, (i.received_at at time zone 'Africa/Cairo')::date), i.remaining - i.reserved, 1, i.received_at, i.no
        from clinic_finance.supplier_invoice_rows() i where i.supplier_id = p_supplier) q
   where q.open > 0
$$;
revoke all on function clinic_finance.supplier_open_lines(uuid) from public, anon, authenticated;

-- one amount over the open lines, oldest first
create function clinic_finance.supplier_allocate(p_supplier uuid, p_amount numeric) returns table(id uuid, kind text, reference text, day date,
  open numeric, take numeric, after numeric, ord bigint)
language sql stable security definer set search_path = pg_catalog, public as $$
  select l.id, l.kind, l.reference, l.day, l.open, t.take, l.open - t.take, l.ord
    from (select x.*, sum(x.open) over (order by x.ord rows unbounded preceding) as cum from clinic_finance.supplier_open_lines(p_supplier) x) l
    cross join lateral (select least(l.open, greatest(p_amount - (l.cum - l.open), 0)) as take) t
   where t.take > 0
$$;
revoke all on function clinic_finance.supplier_allocate(uuid, numeric) from public, anon, authenticated;

create function clinic_finance.supplier_wht_amount(p_action uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select amount from clinic_finance.supplier_wht where action_id = p_action), 0)
$$;
revoke all on function clinic_finance.supplier_wht_amount(uuid) from public, anon, authenticated;

-- at approval: the withholding entry + the notice number
create function clinic_finance.supplier_wht_post(p_action uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_finance.supplier_wht%rowtype; yr int := extract(year from now() at time zone 'Africa/Cairo')::int; n int; sname text;
begin
  select * into x from clinic_finance.supplier_wht where action_id = p_action for update;
  if not found or x.notice_no is not null then return; end if;
  select name into sname from public.inventory_suppliers where id = x.supplier_id;
  perform clinic_finance.post('supplier_wht', p_action, 'خصم من المنبع ' || to_char(x.rate, 'FM90') || '% — ' || coalesce(sname, ''), null, '2111', '2141', x.amount);
  perform pg_advisory_xact_lock(hashtextextended('supplier-wht-notice:' || yr, 0));
  select coalesce(max(notice_seq), 0) + 1 into n from clinic_finance.supplier_wht where notice_year = yr;
  update clinic_finance.supplier_wht set notice_year = yr, notice_seq = n, notice_no = 'WHT-' || yr || '-' || lpad(n::text, 6, '0'),
         issued_at = now(), issued_by = public.my_admin_id() where action_id = p_action;
end $$;
revoke all on function clinic_finance.supplier_wht_post(uuid) from public, anon, authenticated;

-- the approval posting: cash / bank = amount − withholding, then the withholding entry (anchored; exactly one place in the chain)
do $patch$
declare a text := $a$perform clinic_finance.post('supplier_payment',r.id,'سداد مورد — '||r.reference,r.shift_id,'2111',case when r.method='cash' then '1111' when r.method='cheque' then '2113' else '1112' end,r.amount);$a$;
  b text := $b$perform clinic_finance.post('supplier_payment',r.id,'سداد مورد — '||r.reference,r.shift_id,'2111',case when r.method='cash' then '1111' when r.method='cheque' then '2113' else '1112' end,r.amount-clinic_finance.supplier_wht_amount(r.id));perform clinic_finance.supplier_wht_post(r.id);$b$;
  s text; d text; n int; total int := 0; hit text;
begin
  foreach s in array array['clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 'public.clinic_finance_supplier_command(text,jsonb,uuid)'] loop
    if to_regprocedure(s) is null then continue; end if;
    d := pg_get_functiondef(s::regprocedure);
    n := (length(d) - length(replace(d, a, ''))) / length(a);
    if n > 0 then total := total + n; hit := s; end if;
  end loop;
  if total <> 1 then raise exception 'نقطة الربط في قيد اعتماد سداد المورد اتغيّرت (لقيتها % مرة)', total; end if;
  d := pg_get_functiondef(hit::regprocedure);
  insert into clinic_finance.supplier_wht_saved_defs values (hit, d), ('public.clinic_finance_supplier_pay(text,jsonb)', '(renamed to clinic_finance.supplier_pay_before_wht)');
  execute replace(d, a, b);
end $patch$;

-- the wrapper
alter function public.clinic_finance_supplier_pay(text, jsonb) set schema clinic_finance;
alter function clinic_finance.clinic_finance_supplier_pay(text, jsonb) rename to supplier_pay_before_wht;
revoke all on function clinic_finance.supplier_pay_before_wht(text, jsonb) from public, anon, authenticated;

create function public.clinic_finance_supplier_pay(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- supplier_pay_amount_wht wrapper
declare me uuid; sup uuid; amt numeric; tot numeric; tok uuid; r jsonb; inv jsonb; wh jsonb; kind text; rate numeric; base numeric; taxno text;
  whamt numeric; ids uuid[]; paids numeric[]; bases numeric[]; whs numeric[]; i int; v uuid; m text;
  ra clinic_finance.supplier_actions%rowtype; x clinic_finance.supplier_wht%rowtype;
begin
  p := coalesce(p, '{}');

  if p_action = 'context' then
    r := clinic_finance.supplier_pay_before_wht(p_action, p);
    sup := nullif(p->>'supplier_id', '')::uuid;
    r := jsonb_set(r, '{suppliers}', (select coalesce(jsonb_agg(e || jsonb_build_object('tax_no', coalesce(s.tax_registration_no, ''))), '[]')
                                         from jsonb_array_elements(coalesce(r->'suppliers', '[]')) e left join public.inventory_suppliers s on s.id = (e->>'id')::uuid));
    return r || jsonb_build_object('open_total', (select coalesce(sum(l.open), 0) from clinic_finance.supplier_open_lines(sup) l),
      'notices', (select coalesce(jsonb_agg(jsonb_build_object('id', w.action_id, 'notice_no', w.notice_no, 'issued_at', w.issued_at, 'amount', w.amount,
                    'rate', w.rate, 'paid', w.paid) order by w.issued_at desc), '[]') from clinic_finance.supplier_wht w where w.supplier_id = sup and w.notice_no is not null));

  elsif p_action = 'allocate' then
    me := clinic_finance.require_access('view');
    sup := nullif(p->>'supplier_id', '')::uuid;
    begin amt := nullif(p->>'amount', '')::numeric; exception when others then amt := null; end;
    select coalesce(sum(l.open), 0) into tot from clinic_finance.supplier_open_lines(sup) l;
    return jsonb_build_object('open_total', tot, 'amount', amt, 'over', coalesce(amt > tot, false),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'reference', a.reference, 'day', a.day, 'open', a.open,
                  'take', a.take, 'after', a.after) order by a.ord), '[]') from clinic_finance.supplier_allocate(sup, coalesce(amt, 0)) a));

  elsif p_action = 'notices' then
    me := clinic_finance.require_access('view');
    sup := nullif(p->>'supplier_id', '')::uuid;
    return jsonb_build_object('notices', (select coalesce(jsonb_agg(jsonb_build_object('id', w.action_id, 'notice_no', w.notice_no, 'issued_at', w.issued_at,
             'amount', w.amount, 'rate', w.rate, 'paid', w.paid) order by w.issued_at desc), '[]')
             from clinic_finance.supplier_wht w where w.supplier_id = sup and w.notice_no is not null));

  elsif p_action = 'notice' then
    me := clinic_finance.require_access('view');
    select * into x from clinic_finance.supplier_wht where action_id = nullif(p->>'id', '')::uuid;
    if not found or x.notice_no is null then raise exception 'إشعار الخصم بيطلع بعد اعتماد السداد'; end if;
    return jsonb_build_object('notice_no', x.notice_no, 'issued_at', x.issued_at, 'year', extract(year from x.issued_at at time zone 'Africa/Cairo')::int,
      'quarter', extract(quarter from x.issued_at at time zone 'Africa/Cairo')::int, 'kind', x.kind, 'rate', x.rate, 'paid', x.paid, 'base', x.base,
      'amount', x.amount, 'net', x.paid - x.amount,
      'request_no', (select a.no from clinic_finance.supplier_action_rows() a where a.id = x.action_id),
      'payer', jsonb_build_object('name', 'شركة دار النقاهة الطبية', 'tax_no', '758-688-423'),
      'supplier', (select jsonb_build_object('name', s.name, 'tax_no', x.supplier_tax_no) from public.inventory_suppliers s where s.id = x.supplier_id),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('reference', coalesce(rc.reference, 'رصيد افتتاحي'),
                  'day', coalesce(rc.invoice_date, (rc.created_at at time zone 'Africa/Cairo')::date, (op.payload->>'as_of')::date),
                  'paid', l.paid, 'base', l.base, 'rate', x.rate, 'amount', l.amount)
                  order by coalesce(rc.invoice_date, (op.payload->>'as_of')::date), rc.reference), '[]')
                  from clinic_finance.supplier_wht_lines l left join clinic_finance.supplier_receipts rc on rc.id = l.receipt_id
                  left join clinic_finance.supplier_actions op on op.id = l.opening_id where l.action_id = x.action_id));

  elsif p_action = 'request' and (coalesce(p->>'mode', '') = 'amount' or jsonb_typeof(p->'wht') = 'object') then
    me := clinic_finance.require_access('create');
    tok := nullif(p->>'token', '')::uuid;
    if tok is null then raise exception 'طلب غير صالح'; end if;
    select * into ra from clinic_finance.supplier_actions where created_by = me and token = tok;
    if found then return jsonb_build_object('id', ra.id, 'amount', ra.amount, 'repeat', true, 'wht', clinic_finance.supplier_wht_amount(ra.id)); end if;
    sup := nullif(p->>'supplier_id', '')::uuid; m := coalesce(p->>'method', '');
    if not exists (select 1 from public.inventory_suppliers where id = sup and active) then raise exception 'اختار المورد'; end if;
    perform pg_advisory_xact_lock(hashtextextended('supplier-pay-supplier:' || sup, 0));
    if coalesce(p->>'mode', '') = 'amount' then
      begin amt := nullif(p->>'amount', '')::numeric; exception when others then amt := null; end;
      if amt is null or amt <= 0 or amt::text in ('NaN', 'Infinity', '-Infinity') or amt <> round(amt, 2) then raise exception 'اكتب المبلغ'; end if;
      select coalesce(sum(l.open), 0) into tot from clinic_finance.supplier_open_lines(sup) l;
      if amt > tot then raise exception 'المبلغ (% جنيه) أكبر من الباقي كله للمورد (% جنيه)', to_char(amt, 'FM999999990.00'), to_char(tot, 'FM999999990.00'); end if;
      select jsonb_agg(jsonb_build_object('id', a.id, 'amount', a.take) order by a.ord) into inv from clinic_finance.supplier_allocate(sup, amt) a;
      p := (p - 'mode' - 'amount') || jsonb_build_object('invoices', inv);
    end if;
    wh := case when jsonb_typeof(p->'wht') = 'object' then p->'wht' end;
    p := p - 'wht';
    if wh is not null then
      if m = 'cheque' then raise exception 'الخصم من المنبع مع الشيك مش متاح لسه — اختار تحويل بنكي أو نقدي أو إنستاباي'; end if;
      kind := wh->>'kind';
      if kind not in ('supplies', 'services') then raise exception 'اختار نوع التعامل (توريدات 1%% / خدمات 3%%)'; end if;
      rate := case kind when 'supplies' then 1 else 3 end;
      select coalesce(sum((e->>'amount')::numeric), 0) into amt from jsonb_array_elements(coalesce(p->'invoices', '[]')) e;
      begin base := coalesce(nullif(wh->>'base', '')::numeric, amt); exception when others then base := null; end;
      if base is null or base <= 0 or base <> round(base, 2) or base > amt then raise exception 'المبلغ اللي بيتحسب عليه الخصم لازم يكون أكبر من صفر ومش أكبر من المسدد (% جنيه)', to_char(amt, 'FM999999990.00'); end if;
      taxno := regexp_replace(coalesce(wh->>'tax_no', ''), '[^0-9]', '', 'g');
      if length(taxno) <> 9 then raise exception 'اكتب الرقم الضريبي للمورد (9 أرقام)'; end if;
      taxno := substr(taxno, 1, 3) || '-' || substr(taxno, 4, 3) || '-' || substr(taxno, 7, 3);
      whamt := round(base * rate / 100, 2);
      if whamt <= 0 then raise exception 'قيمة الخصم أقل من قرش — راجع المبلغ'; end if;
    end if;
    r := clinic_finance.supplier_pay_before_wht('request', p);
    v := (r->>'id')::uuid;
    if wh is not null then
      update public.inventory_suppliers set tax_registration_no = taxno where id = sup and tax_registration_no is distinct from taxno;
      insert into clinic_finance.supplier_wht(action_id, supplier_id, kind, rate, paid, base, amount, supplier_tax_no, created_by)
        values (v, sup, kind, rate, amt, base, whamt, taxno, me);
      select array_agg((e->>'id')::uuid order by o), array_agg((e->>'amount')::numeric order by o) into ids, paids
        from jsonb_array_elements(p->'invoices') with ordinality t(e, o);
      bases := clinic_finance.split_cents(base, paids); whs := clinic_finance.split_cents(whamt, paids);
      for i in 1 .. array_length(ids, 1) loop
        insert into clinic_finance.supplier_wht_lines(action_id, receipt_id, opening_id, paid, base, amount)
          select v, rc.id, case when rc.id is null then ids[i] end, paids[i], bases[i], whs[i]
            from (select ids[i] k) z left join clinic_finance.supplier_receipts rc on rc.id = z.k;
      end loop;
      insert into clinic_finance.audit(actor, action, entity_id, detail)
        values (me, 'supplier_wht_request', v, jsonb_build_object('kind', kind, 'rate', rate, 'base', base, 'amount', whamt));
    end if;
    return r || jsonb_build_object('wht', coalesce(whamt, 0), 'net', amt - coalesce(whamt, 0), 'invoices', p->'invoices');
  end if;

  return clinic_finance.supplier_pay_before_wht(p_action, p);
end $$;
revoke all on function public.clinic_finance_supplier_pay(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_supplier_pay(text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
commit;
