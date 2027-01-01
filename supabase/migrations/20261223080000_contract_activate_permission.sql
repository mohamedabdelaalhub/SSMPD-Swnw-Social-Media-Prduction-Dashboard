-- «تفعيل العقود» as a per-person permission (owner 2026-12-23): one switch on the employee page, given and taken by the super admin.
--   * admins.can_activate_contracts (default off). Nobody can switch it on for themselves: guard_admin_changes() already refuses any
--     can_* change by a non super admin.
--   * can_activate_contracts() = can_approve_contracts() (super admin / financial manager, unchanged) OR the switch.
--   * Used in two places only: the activation button (contracting_contract_activate) and the direct «تم التعاقد» status guard.
--     Everything else that asks can_approve_contracts() is untouched: price-list approval, price-link approval, price rules, the inbox.
--   * With the switch only, a contract with an unapproved price list is activated and the list keeps waiting («needs_approval»);
--     the super admin / financial manager path keeps its all-or-nothing behaviour.
-- Rollback: supabase/rollbacks/20261223080000_contract_activate_permission.rollback.sql — live dry-run: tests/contract-activate-permission-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.can_activate_contracts()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.can_approve_contracts()') is null or to_regprocedure('public.guard_admin_changes()') is null
     or to_regprocedure('public.guard_contract_activation_role()') is null then raise exception 'ملفات تفعيل العقود / حماية الصلاحيات غير مطبّقة'; end if;
end $$;
-- >>> body >>>
alter table public.admins add column can_activate_contracts boolean not null default false;

-- activation only; can_approve_contracts() keeps its two roles, so lists, price links and price rules stay as they are
create function public.can_activate_contracts() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.can_approve_contracts()
      or coalesce((select a.active and a.can_activate_contracts from public.admins a where a.id = public.my_admin_id()), false)
$$;
revoke all on function public.can_activate_contracts() from public, anon;
grant execute on function public.can_activate_contracts() to authenticated;

create table public.contract_activation_saved_defs(sig text primary key, def text not null);
alter table public.contract_activation_saved_defs enable row level security;
revoke all on public.contract_activation_saved_defs from public, anon, authenticated;

do $mig$
declare r record; fn regprocedure; d text; n int;
begin
  for r in select * from (values
    (1, 'guard_contract_activation_role()', $q$and not public.can_approve_contracts() then$q$, $q$and not public.can_activate_contracts() then$q$),
    (2, 'guard_contract_activation_role()', $q$'تفعيل العقد للسوبر أدمن أو المدير المالي فقط'$q$, $q$'تفعيل العقد للسوبر أدمن أو المدير المالي أو صاحب صلاحية «تفعيل العقود» فقط'$q$),
    (3, 'contracting_contract_activate(uuid)', $q$if not public.can_approve_contracts() then raise exception 'تفعيل العقد للسوبر أدمن أو المدير المالي فقط'$q$,
        $q$if not public.can_activate_contracts() then raise exception 'تفعيل العقد للسوبر أدمن أو المدير المالي أو صاحب صلاحية «تفعيل العقود» فقط'$q$),
    (4, 'contracting_contract_activate(uuid)', $q$ if c.price_list_id is not null then
$q$, $q$ if c.price_list_id is not null and not public.can_approve_contracts() then
  -- 20261223080000: activation permission only — the price list and its link still wait for the financial manager / super admin
  list_state:=case when c.price_list_link_status='active' and exists(select 1 from clinic_prices.lists where id=c.price_list_id and status='active' and deleted_at is null) then 'active' else 'needs_approval' end;
 elsif c.price_list_id is not null then
$q$)) x(seq, f, a, b) order by seq loop
    fn := coalesce(to_regprocedure('ro_inner.' || r.f), to_regprocedure('public.' || r.f));
    if fn is null then raise exception 'الدالة % مش موجودة', r.f; end if;
    d := pg_get_functiondef(fn);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 then raise exception 'نقطة الربط % في % موجودة % مرة', r.seq, fn, n; end if;
    insert into public.contract_activation_saved_defs values (fn::text, d) on conflict (sig) do nothing;
    execute replace(d, r.a, r.b);
  end loop;
end $mig$;
notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
