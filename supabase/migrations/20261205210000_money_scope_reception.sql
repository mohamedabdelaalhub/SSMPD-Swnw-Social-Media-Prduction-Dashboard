-- «فصل الأرقام المالية» PR2 — the reception tab for roles outside the money scopes (owner 2026-12-01; matrix + answers 1–7 approved:
-- «موافق على اقتراحات فصل الأرقام»). Needs PR1 (20261201140000: public.money_scope()).
-- money_scope() = 'none' (customer service, nursing, head nursing, sono doctor, doctor assistant, … — no extra finance / reception role):
--   1) public.clinic_reception_snapshot: every money key is removed from the payload (amounts, dues, credits, payments, package
--      balances, costs, fees, revenue …). The screens keep their logic through money-free flags computed on the server first:
--      patients.has_due / has_credit, invoices.unpaid, packages.has_due, items.billable_priced. Customer service keeps the LIST
--      prices (answer 1: «سعر القايمة والعروض»): price / sale_price / unit_price on services, orders, templates, items (and
--      orders.snapshot.price). Percentages (discount, discount_percent) are not amounts and stay. Adds money_hidden: true|false.
--   2) public.clinic_reception_doctor_payout: refused (customer service could read doctors' dues and per-case fees).
--   3) public.clinic_reception_invoice_print, public.clinic_reception_legacy_packages, public.clinic_reception_package_cancel_quote,
--      public.clinic_reception_visit_supplies: money keys removed for 'none'.
--   4) public.clinic_reception_multi_payments: empty for 'none' (was: every cashier's multi-visit receipts).
-- 'all' and 'reception' get exactly what they got before (the reception-specific trims — doctor shares in «حركات اليوم», other
-- cashiers' payments — are PR2b). Each public function keeps its name, arguments and grants; the previous body is kept under
-- clinic_reception.* / clinic_finance.* «…_before_money_scope» (revoked from authenticated), like 20261127150000.
-- Rollback: supabase/rollbacks/20261205210000_money_scope_reception.rollback.sql
-- Live dry-run (rolled back): tests/money-scope-reception-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (20261201140000) أولًا'; end if;
  if to_regprocedure('clinic_reception.snapshot_before_money_scope(uuid,date,date)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)') is null
     or to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_reception_invoice_print(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_multi_payments(jsonb)') is null
     or to_regprocedure('public.clinic_reception_legacy_packages(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_package_cancel_quote(uuid,uuid)') is null
     or to_regprocedure('public.clinic_reception_visit_supplies(uuid,text,jsonb)') is null then
    raise exception 'دالة من دوال الاستقبال مش موجودة — راجع الترتيب';
  end if;
end $$;

-- ---------- helpers ----------
-- a money key: an amount / due / credit / price / cost / fee / revenue / balance … (not a percentage, not a count); a key holding a
-- true/false value (has_due, unpaid, is_paid …) is a flag and is always kept
create function clinic_reception.money_key(k text) returns boolean language sql immutable parallel safe set search_path = pg_catalog as $$
  select k ~ '^(amount|due|paid|price|unit_price|sale_price|cost|unit_cost|highest_cost|fee|doctor_fee|total|subtotal|credit|credited_total|balance|gross|net|funded|refund|refundable|value|allocated_value|expected|difference|opening_book|collected|collected_here|collected_total|applied|contract_price|payable|held|paid_today|claim|shortfall|prorata_refund|conditional_refund|forfeited_discount|consumed_at_package|consumed_at_standard|platform_share|recognized|outstanding|counted|contractual|allowance|markup|paid_before|shift_expense_max)$'
      or k ~ '(_amount|_total|_price|_cost|_fee|_revenue|_coverage|_balance|_refund|_value|_allowance|_due|_credit)$'
$$;
-- remove money keys from an object (and from objects / arrays nested up to p_depth levels); p_keep = keys kept anyway
create function clinic_reception.money_strip(j jsonb, p_keep text[] default '{}', p_depth int default 2) returns jsonb
language sql immutable parallel safe set search_path = pg_catalog, public as $$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key,
        case when p_depth > 0 and jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, p_keep, p_depth - 1) else e.value end)
      from jsonb_each(j) e where not (clinic_reception.money_key(e.key) and jsonb_typeof(e.value) <> 'boolean') or e.key = any(p_keep)), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(
        case when jsonb_typeof(x) in ('object', 'array') then clinic_reception.money_strip(x, p_keep, p_depth) else x end order by n)
      from jsonb_array_elements(j) with ordinality t(x, n)), '[]'::jsonb)
    else j end
$$;
revoke all on function clinic_reception.money_key(text) from public, anon, authenticated;
revoke all on function clinic_reception.money_strip(jsonb, text[], int) from public, anon, authenticated;
-- remove the named keys at every depth (used where a key is an amount in one payload and a percentage in another)
create function clinic_reception.drop_keys(j jsonb, k text[]) returns jsonb language sql immutable parallel safe set search_path = pg_catalog as $$
  select case jsonb_typeof(j)
    when 'object' then coalesce((select jsonb_object_agg(e.key, clinic_reception.drop_keys(e.value, k)) from jsonb_each(j) e where not (e.key = any(k))), '{}'::jsonb)
    when 'array' then coalesce((select jsonb_agg(clinic_reception.drop_keys(x, k) order by n) from jsonb_array_elements(j) with ordinality t(x, n)), '[]'::jsonb)
    else j end
$$;
revoke all on function clinic_reception.drop_keys(jsonb, text[]) from public, anon, authenticated;

-- add a boolean flag to every element of a top-level array: flag = (element ->> src)::numeric > 0
create function clinic_reception.money_flag(j jsonb, p_key text, p_src text, p_flag text) returns jsonb
language sql immutable parallel safe set search_path = pg_catalog as $$
  select case when jsonb_typeof(j -> p_key) = 'array' then jsonb_set(j, array[p_key], coalesce((
      select jsonb_agg(case when jsonb_typeof(x) = 'object'
          then x || jsonb_build_object(p_flag, coalesce(case when jsonb_typeof(x -> p_src) = 'number' then (x ->> p_src)::numeric > 0 end, false))
          else x end order by n)
        from jsonb_array_elements(j -> p_key) with ordinality t(x, n)), '[]'::jsonb))
    else j end
$$;
revoke all on function clinic_reception.money_flag(jsonb, text, text, text) from public, anon, authenticated;

-- ---------- 1) snapshot ----------
alter function public.clinic_reception_snapshot(uuid, date, date) rename to snapshot_before_money_scope;
alter function public.snapshot_before_money_scope(uuid, date, date) set schema clinic_reception;

create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare r jsonb; out jsonb := '{}'::jsonb; e record; keep text[]; list_keep text[];
begin
  r := clinic_reception.snapshot_before_money_scope(p_workspace, p_from, p_to);   -- access check first
  if public.money_scope() <> 'none' or jsonb_typeof(r) <> 'object' then
    return case when jsonb_typeof(r) = 'object' then r || jsonb_build_object('money_hidden', false) else r end;
  end if;
  -- money-free flags the screens need (computed before the amounts go)
  r := clinic_reception.money_flag(r, 'patients', 'due', 'has_due');
  r := clinic_reception.money_flag(r, 'patients', 'credit', 'has_credit');
  r := clinic_reception.money_flag(r, 'invoices', 'due', 'unpaid');
  r := clinic_reception.money_flag(r, 'packages', 'due', 'has_due');
  r := clinic_reception.money_flag(r, 'items', 'sale_price', 'billable_priced');
  -- customer service keeps the list prices (owner answer 1); every other 'none' role gets no price at all
  list_keep := case when public.has_role('customer_service') then array['price', 'sale_price', 'unit_price'] else '{}'::text[] end;
  for e in select key, value from jsonb_each(r) loop
    if clinic_reception.money_key(e.key) and jsonb_typeof(e.value) <> 'boolean' then continue; end if;
    keep := case when e.key in ('services', 'orders', 'templates', 'items') then list_keep else '{}'::text[] end;
    out := out || jsonb_build_object(e.key, case when jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, keep, 8) else e.value end);
  end loop;
  return out || jsonb_build_object('money_hidden', true);
end $$;

-- ---------- 2) doctor payout desk ----------
alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_money_scope;
alter function public.doctor_payout_before_money_scope(text, jsonb, uuid) set schema clinic_finance;
create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.money_scope() = 'none' then
    raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501';
  end if;
  return clinic_finance.doctor_payout_before_money_scope(p_action, p_payload, p_token);
end $$;

-- ---------- 3) invoice print / legacy packages / package cancel quote / visit supplies ----------
alter function public.clinic_reception_invoice_print(uuid, uuid) rename to invoice_print_before_money_scope;
alter function public.invoice_print_before_money_scope(uuid, uuid) set schema clinic_reception;
create function public.clinic_reception_invoice_print(p_workspace uuid, p_visit uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.invoice_print_before_money_scope(p_workspace, p_visit);
  -- «discount» / «insurer» on the printed invoice are amounts (discount pounds, insurer share), not percentages
  if public.money_scope() = 'none' then return clinic_reception.drop_keys(clinic_reception.money_strip(r, '{}', 8), array['discount', 'insurer']) || jsonb_build_object('money_hidden', true); end if;
  return r;
end $$;

alter function public.clinic_reception_legacy_packages(uuid, uuid) rename to legacy_packages_before_money_scope;
alter function public.legacy_packages_before_money_scope(uuid, uuid) set schema clinic_reception;
create function public.clinic_reception_legacy_packages(p_workspace uuid, p_patient uuid default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.legacy_packages_before_money_scope(p_workspace, p_patient);
  if public.money_scope() = 'none' then return clinic_reception.money_strip(r, '{}', 8); end if;
  return r;
end $$;

alter function public.clinic_reception_package_cancel_quote(uuid, uuid) rename to package_cancel_quote_before_money_scope;
alter function public.package_cancel_quote_before_money_scope(uuid, uuid) set schema clinic_reception;
create function public.clinic_reception_package_cancel_quote(p_workspace uuid, p_package uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.package_cancel_quote_before_money_scope(p_workspace, p_package);
  if public.money_scope() = 'none' then return clinic_reception.money_strip(r, '{}', 8); end if;
  return r;
end $$;

alter function public.clinic_reception_visit_supplies(uuid, text, jsonb) rename to visit_supplies_before_money_scope;
alter function public.visit_supplies_before_money_scope(uuid, text, jsonb) set schema clinic_reception;
create function public.clinic_reception_visit_supplies(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.visit_supplies_before_money_scope(p_workspace, p_action, p_payload);
  if public.money_scope() = 'none' then return clinic_reception.money_strip(r, '{}', 8); end if;
  return r;
end $$;

-- ---------- 4) multi-payment receipts ----------
alter function public.clinic_reception_multi_payments(jsonb) rename to multi_payments_before_money_scope;
alter function public.multi_payments_before_money_scope(jsonb) set schema clinic_reception;
create function public.clinic_reception_multi_payments(p jsonb default '{}'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if public.my_admin_id() is not null and public.money_scope() = 'none' then
    return jsonb_build_object('receipts', 0, 'multi', 0, 'multi_visits', 0, 'rows', '[]'::jsonb, 'money_hidden', true);
  end if;
  return clinic_reception.multi_payments_before_money_scope(p);
end $$;

-- ---------- grants: each new public function gets exactly the grants the previous one had; the kept body is closed ----------
do $g$
declare pair text[]; r record;
begin
  foreach pair slice 1 in array array[
    ['clinic_reception.snapshot_before_money_scope(uuid,date,date)', 'public.clinic_reception_snapshot(uuid,date,date)'],
    ['clinic_finance.doctor_payout_before_money_scope(text,jsonb,uuid)', 'public.clinic_reception_doctor_payout(text,jsonb,uuid)'],
    ['clinic_reception.invoice_print_before_money_scope(uuid,uuid)', 'public.clinic_reception_invoice_print(uuid,uuid)'],
    ['clinic_reception.legacy_packages_before_money_scope(uuid,uuid)', 'public.clinic_reception_legacy_packages(uuid,uuid)'],
    ['clinic_reception.package_cancel_quote_before_money_scope(uuid,uuid)', 'public.clinic_reception_package_cancel_quote(uuid,uuid)'],
    ['clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)', 'public.clinic_reception_visit_supplies(uuid,text,jsonb)'],
    ['clinic_reception.multi_payments_before_money_scope(jsonb)', 'public.clinic_reception_multi_payments(jsonb)']] loop
    execute format('revoke all on function %s from public, anon, authenticated', pair[2]);
    for r in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
              where pp.oid = pair[1]::regprocedure and a.grantee <> pp.proowner loop
      execute format('grant %s on function %s to %s', r.privilege_type, pair[2], case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
    end loop;
    execute format('revoke all on function %s from public, anon, authenticated', pair[1]);
  end loop;
end
$g$;

notify pgrst, 'reload schema';
commit;
