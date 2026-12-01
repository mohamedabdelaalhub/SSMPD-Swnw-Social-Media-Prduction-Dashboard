-- «فصل الأرقام المالية» PR2b — reception itself (owner answer 2, 2026-12-01: «الاستقبال بيشوف مبلغ الصرف الحالي للدكتور اللي قدامه بس،
-- ويتشال منه doctor_fee/platform_share/العمولات في حركات اليوم والتصدير»). Needs PR2 (20261201150000).
--   1) public.clinic_finance_day_movements («تحصيلاتي بالتفصيل» / «حركات اليوم»): for money_scope() <> 'all' (reception and any
--      other cashier) the doctor share per service (services[].doctor_fee) and the platform share / referral commission
--      (channels[].platform_share) are not sent; shares_hidden = true. The doctor payouts paid from the caller's own drawer stay.
--   2) public.clinic_reception_doctor_payout: on the doctors BOARD, reception no longer gets every doctor's payable / held /
--      paid today / pending or approved gross (the state stays, so the pills are unchanged). The detail of the doctor in front
--      of it (what it pays now), request, handover and receipt are unchanged.
--   3) public.clinic_reception_snapshot: reception no longer gets orders.net_revenue (the centre's revenue per order); doctor_fee
--      and cost were already removed for non-managers by the base snapshot.
-- 'all' (super / GM / financial manager / accountant, extra roles count) is unchanged everywhere.
-- Rollback: supabase/rollbacks/20261201160000_money_scope_reception_shares.rollback.sql
-- Live dry-run (rolled back): tests/money-scope-reception-shares-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.snapshot_before_money_scope(uuid,date,date)') is null then raise exception 'طبّق فصل الأرقام PR2 (20261201150000) أولًا'; end if;
  if to_regprocedure('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- 1) day movements ----------
alter function public.clinic_finance_day_movements(uuid, date, date, uuid) rename to day_movements_before_money_scope;
alter function public.day_movements_before_money_scope(uuid, date, date, uuid) set schema clinic_finance;
create function public.clinic_finance_day_movements(p_shift uuid default null, p_from date default null, p_to date default null, p_cashier uuid default null)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_finance.day_movements_before_money_scope(p_shift, p_from, p_to, p_cashier);
  if public.money_scope() = 'all' or jsonb_typeof(r) <> 'object' then return r; end if;
  if jsonb_typeof(r -> 'visits') = 'array' then
    r := jsonb_set(r, '{visits}', coalesce((select jsonb_agg(case when jsonb_typeof(v -> 'services') = 'array'
             then jsonb_set(v, '{services}', coalesce((select jsonb_agg(s - 'doctor_fee' order by m) from jsonb_array_elements(v -> 'services') with ordinality u(s, m)), '[]'::jsonb))
             else v end order by n)
           from jsonb_array_elements(r -> 'visits') with ordinality t(v, n)), '[]'::jsonb));
  end if;
  if jsonb_typeof(r -> 'channels') = 'object' then
    r := jsonb_set(r, '{channels}', coalesce((select jsonb_object_agg(k, case when jsonb_typeof(x) = 'object' then x - 'platform_share' else x end)
           from jsonb_each(r -> 'channels') e(k, x)), '{}'::jsonb));
  end if;
  return r || jsonb_build_object('shares_hidden', true);
end $$;

-- ---------- 2) doctor payout board ----------
create or replace function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare out jsonb;
begin
  if public.money_scope() = 'none' then
    raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501';
  end if;
  out := clinic_finance.doctor_payout_before_money_scope(p_action, p_payload, p_token);
  -- PR2b (answer 2): reception sees the payout of the doctor in front of it (detail / request / handover) but not every
  -- doctor's dues on the board: payable / held / paid today and the pending / approved gross leave the board rows
  if p_action = 'board' and public.money_scope() = 'reception' and jsonb_typeof(out -> 'doctors') = 'array' then
    out := jsonb_set(out, '{doctors}', coalesce((select jsonb_agg((x - 'payable' - 'held' - 'paid_today')
             || case when jsonb_typeof(x -> 'pending') = 'object' then jsonb_build_object('pending', (x -> 'pending') - 'gross') else '{}'::jsonb end
             || case when jsonb_typeof(x -> 'approved') = 'object' then jsonb_build_object('approved', (x -> 'approved') - 'gross') else '{}'::jsonb end order by n)
           from jsonb_array_elements(out -> 'doctors') with ordinality t(x, n)), '[]'::jsonb)) || jsonb_build_object('amounts_hidden', true);
  end if;
  return out;
end $$;

-- ---------- 3) snapshot: no net revenue for reception ----------
create or replace function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql volatile security definer set search_path = pg_catalog, public as $$
declare r jsonb; out jsonb := '{}'::jsonb; e record; keep text[]; list_keep text[];
begin
  r := clinic_reception.snapshot_before_money_scope(p_workspace, p_from, p_to);   -- access check first
  if jsonb_typeof(r) = 'object' and public.money_scope() = 'reception' and jsonb_typeof(r -> 'orders') = 'array' then
    -- PR2b: reception does not get the centre's net revenue per order (answer 2: no centre revenue / doctor dues for reception)
    r := jsonb_set(r, '{orders}', coalesce((select jsonb_agg(x - 'net_revenue' - 'doctor_fee' - 'cost' order by n)
                                               from jsonb_array_elements(r -> 'orders') with ordinality t(x, n)), '[]'::jsonb));
  end if;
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
    out := out || jsonb_build_object(e.key, case when jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, keep, 2) else e.value end);
  end loop;
  return out || jsonb_build_object('money_hidden', true);
end $$;

-- ---------- grants: the new day-movements function gets the grants of the previous one; the kept body is closed ----------
do $g$
declare r record;
begin
  execute 'revoke all on function public.clinic_finance_day_movements(uuid,date,date,uuid) from public, anon, authenticated';
  for r in select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
            where pp.oid = 'clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)'::regprocedure and a.grantee <> pp.proowner loop
    execute format('grant %s on function public.clinic_finance_day_movements(uuid,date,date,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
  execute 'revoke all on function clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid) from public, anon, authenticated';
end
$g$;

notify pgrst, 'reload schema';
commit;
