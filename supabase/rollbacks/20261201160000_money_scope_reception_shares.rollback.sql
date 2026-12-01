-- Rollback of 20261201160000_money_scope_reception_shares: puts the PR2 (20261201150000) versions of clinic_reception_doctor_payout
-- and clinic_reception_snapshot back (create or replace: grants kept), drops the day-movements wrapper and restores the previous
-- body under its public name with the grants the wrapper carried. Read-only feature: no data to restore.
begin;
create temp table rb_acl on commit drop as
select a.grantee, a.privilege_type from pg_proc pp, aclexplode(coalesce(pp.proacl, acldefault('f', pp.proowner))) a
 where pp.oid = 'public.clinic_finance_day_movements(uuid,date,date,uuid)'::regprocedure and a.grantee <> pp.proowner;
drop function public.clinic_finance_day_movements(uuid, date, date, uuid);
alter function clinic_finance.day_movements_before_money_scope(uuid, date, date, uuid) set schema public;
alter function public.day_movements_before_money_scope(uuid, date, date, uuid) rename to clinic_finance_day_movements;
do $g$ declare r record; begin
  execute 'revoke all on function public.clinic_finance_day_movements(uuid,date,date,uuid) from public, anon, authenticated';
  for r in select * from rb_acl loop
    execute format('grant %s on function public.clinic_finance_day_movements(uuid,date,date,uuid) to %s', r.privilege_type,
                   case when r.grantee = 0 then 'public' else quote_ident(pg_get_userbyid(r.grantee)) end);
  end loop;
end $g$;

create or replace function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if public.money_scope() = 'none' then
    raise exception 'حساب الطبيب متاح للاستقبال والحسابات بس' using errcode = '42501';
  end if;
  return clinic_finance.doctor_payout_before_money_scope(p_action, p_payload, p_token);
end $$;

create or replace function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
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
    out := out || jsonb_build_object(e.key, case when jsonb_typeof(e.value) in ('object', 'array') then clinic_reception.money_strip(e.value, keep, 2) else e.value end);
  end loop;
  return out || jsonb_build_object('money_hidden', true);
end $$;

notify pgrst, 'reload schema';
commit;
