-- Supplier payments and the approval window say the truth, with numbers.
--   1. The request screen read open invoices while the approval reads the supplier's balance. An old payment never linked to its invoice left the invoice open
--      with no balance behind it, so a second payment could be requested and was refused only at approval. Now the REQUEST is refused, with the numbers.
--   2. The approval's refusals (supplier balance, cash) hold the numbers. The checks themselves are unchanged.
--   3. clinic_review_inbox() gains main_shifts: the open shift of the main treasury and what can be spent from it. open_shifts is not changed.
-- Rollback: supabase/rollbacks/20261224150000_supplier_pay_review_window.rollback.sql — live dry-run: tests/supplier-pay-review-window-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regclass('clinic_finance.supplier_review_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach t in array array['clinic_finance.supplier_pay_before_wht(text,jsonb)', 'clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)', 'clinic_finance.post(text,uuid,text,uuid,text,text,numeric)',
      'public.clinic_review_inbox()', 'clinic_finance.supplier_balance(uuid)', 'clinic_finance.cash_limit(uuid)', 'clinic_finance.treasury_balance(uuid)', 'clinic_finance.branch_visible(uuid)', 'clinic_finance.allowed(text)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص %', t; end if;
  end loop;
end $$;
-- >>> body >>>
create table clinic_finance.supplier_review_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_finance.supplier_review_saved_defs enable row level security;
revoke all on clinic_finance.supplier_review_saved_defs from public, anon, authenticated;

create function clinic_finance.money_text(p numeric) returns text language sql immutable set search_path = pg_catalog as $$
  select to_char(round(coalesce(p, 0), 2), 'FM999,999,999,990.00') $$;
revoke all on function clinic_finance.money_text(numeric) from public, anon, authenticated;

-- null = the supplier's balance covers the payment; else the refusal with its numbers. The approval asks with p_with_pending = false (only the
-- balance counts, as before); a NEW request asks with true: what other pending payments of the supplier already hold is not free, the same way
-- supplier_open_lines takes the pending part off each invoice.
create function clinic_finance.supplier_pay_problem(p_supplier uuid, p_amount numeric, p_with_pending boolean) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare bal numeric := coalesce(clinic_finance.supplier_balance(p_supplier), 0); held numeric := 0; nm text;
begin
  if p_with_pending then
    select coalesce(sum(a.amount), 0) into held from clinic_finance.supplier_actions a where a.supplier_id = p_supplier and a.kind = 'supplier_payment' and a.status = 'pending';
  end if;
  if p_amount <= bal - held then return null; end if;
  select s.name into nm from public.inventory_suppliers s where s.id = p_supplier;
  return 'السداد يتجاوز رصيد المورد: رصيد «' || coalesce(nm, 'المورد') || '» عندنا ' || clinic_finance.money_text(bal)
    || case when held > 0 then '، منه ' || clinic_finance.money_text(held) || ' محجوز لطلبات سداد تانية مستنية الاعتماد' else '' end
    || '، والمطلوب ' || clinic_finance.money_text(p_amount) || '، ناقص ' || clinic_finance.money_text(p_amount - (bal - held)) || '.'
    || case when p_with_pending then ' لو فيه فاتورة لسه مفتوحة، غالبًا سدادها القديم مش مربوط بيها: اربطه من «اربط بالفواتير».' else '' end;
end $$;
revoke all on function clinic_finance.supplier_pay_problem(uuid, numeric, boolean) from public, anon, authenticated;

-- the cash refusal with its numbers. Who gets the numbers: finance reviewers (they see every open drawer's figure today), and for the main treasury
-- whoever has the finance view (he sees its balance today). Anybody else, a cashier for one, reads the old sentence.
create function clinic_finance.cash_short_text(p_shift uuid, p_amount numeric) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r clinic_finance.registers%rowtype; av numeric; book numeric; counted_at timestamptz;
begin
  select g.* into r from clinic_finance.registers g join clinic_finance.shifts s on s.register_id = g.id where s.id = p_shift;
  if not (coalesce(clinic_finance.allowed('review'), false) or (r.treasury_kind = 'main' and coalesce(clinic_finance.allowed('view'), false))) then
    return 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا'; end if;
  av := clinic_finance.cash_limit(p_shift); book := clinic_finance.treasury_balance(r.id);
  select s.closed_at into counted_at from clinic_finance.shifts s where s.register_id = r.id and s.closed_at is not null order by s.closed_at desc, s.id desc limit 1;
  return 'الكاش المتاح لا يكفي للصرف: المتاح في «' || coalesce(r.name, 'الخزينة') || '» ' || clinic_finance.money_text(av) || '، والمطلوب ' || clinic_finance.money_text(p_amount)
    || '، ناقص ' || clinic_finance.money_text(p_amount - av) || '.'
    || case when av < book and counted_at is not null then ' الرصيد الدفتري ' || clinic_finance.money_text(book) || '، بس المتاح محسوب من آخر جرد يوم '
         || to_char(counted_at at time zone 'Africa/Cairo', 'DD/MM/YYYY') || '.' else '' end;
end $$;
revoke all on function clinic_finance.cash_short_text(uuid, numeric) from public, anon, authenticated;

-- the open shifts of the main treasuries, for the approval window. That a shift is open: every reader of the inbox. Its figures (available, book, last
-- count): the finance view only, and only for a branch he sees.
create function clinic_finance.inbox_main_shifts() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v boolean := coalesce(clinic_finance.allowed('view'), false);
begin
  return (select coalesce(jsonb_agg(jsonb_build_object('id', s.id) || case when v and clinic_finance.branch_visible(r.branch_id) then
      jsonb_build_object('register', r.name, 'cashier', (select coalesce(nullif(trim(a.name), ''), 'المسؤول') from public.admins a where a.id = s.cashier_id),
        'opened_at', s.opened_at, 'available', round(clinic_finance.cash_limit(s.id), 2), 'book', round(clinic_finance.treasury_balance(r.id), 2),
        'counted_at', (select max(c.closed_at) from clinic_finance.shifts c where c.register_id = r.id)) else '{}'::jsonb end order by s.opened_at), '[]'::jsonb)
    from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.status = 'open' and r.treasury_kind = 'main');
end $$;
revoke all on function clinic_finance.inbox_main_shifts() from public, anon, authenticated;

do $do$
declare r record; d text; n int; fn text;
begin
  for r in select * from (values
    -- 1. the request: refused when the supplier's balance does not cover it (both ways of asking, one amount or chosen invoices, end here)
    ('clinic_finance.supplier_pay_before_wht(text,jsonb)',
     $a$    if m = 'cheque' then
      chq := p->'cheque';$a$,
     $b$    if clinic_finance.supplier_pay_problem(sup, amt, true) is not null then raise exception '%', clinic_finance.supplier_pay_problem(sup, amt, true); end if;
    if m = 'cheque' then
      chq := p->'cheque';$b$),
    -- 2. the approval: the same check as before, the refusal holds numbers
    ('clinic_finance.supplier_command_pre_opening(text,jsonb,uuid)',
     $a$raise exception 'السداد يتجاوز رصيد المورد';$a$,
     $b$raise exception '%',clinic_finance.supplier_pay_problem(r.supplier_id,r.amount,false);$b$),
    -- 3. cash: the same check as before, the refusal holds numbers
    ('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)',
     $a$raise exception 'الكاش المتاح لا يكفي للصرف؛ الخزينة لا تقبل رصيدا سالبا';$a$,
     $b$raise exception '%',clinic_finance.cash_short_text(p_shift,p_amount);$b$),
    -- 4. the inbox: a new key beside open_shifts, which stays as it is
    ('public.clinic_review_inbox()',
     $a$  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;$a$,
     $b$  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin r := r || jsonb_build_object('main_shifts', clinic_finance.inbox_main_shifts()); exception when others then null; end;$b$)) v(f, a, b) loop
    -- behind the read-only wall the body lives in ro_inner; the public wrapper is not touched
    fn := case when to_regprocedure(replace(r.f, 'public.', 'ro_inner.')) is not null then replace(r.f, 'public.', 'ro_inner.') else r.f end;
    d := pg_get_functiondef(fn::regprocedure);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة التعديل في % لقيتها % مرة', fn, n; end if;
    insert into clinic_finance.supplier_review_saved_defs(name, def) values (fn, d);
    execute replace(d, r.a, r.b);
    update clinic_finance.supplier_review_saved_defs set new_md5 = (select md5(p.prosrc) from pg_proc p where p.oid = fn::regprocedure) where name = fn;
  end loop;
end $do$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
