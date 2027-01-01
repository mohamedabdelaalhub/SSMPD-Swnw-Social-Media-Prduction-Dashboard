-- LIVE dry-run of 20261223080000 (ends in ROLLBACK). Throwaway accounts and a throwaway entity only. One result row per check.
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
create temp table cap(k text primary key, v text);
create temp table ids as select gen_random_uuid() uu, gen_random_uuid() uo, gen_random_uuid() us, null::uuid au, null::uuid ao, null::uuid asu, null::uuid ent, null::uuid c1, null::uuid c2, null::uuid l;
grant all on cap, ids to authenticated;
insert into auth.users(id, email) select uu, 'cap-dr@invalid.test' from ids union all select uo, 'cap-other@invalid.test' from ids union all select us, 'cap-super@invalid.test' from ids;
with x as (insert into public.admins(user_id, email, name, role, active, can_activate_contracts) select uu, 'cap-dr@invalid.test', 'تجربة صلاحية', 'contract_manager', true, true from ids returning id) update ids set au = x.id from x;
with x as (insert into public.admins(user_id, email, name, role, active) select uo, 'cap-other@invalid.test', 'تجربة بدون', 'contract_manager', true from ids returning id) update ids set ao = x.id from x;
with x as (insert into public.admins(user_id, email, name, role, active) select us, 'cap-super@invalid.test', 'تجربة سوبر', 'super_admin', true from ids returning id) update ids set asu = x.id from x;
with x as (insert into public.contracting_entities(name, category) values ('جهة تجربة صلاحية', 'insurance') returning id) update ids set ent = x.id from x;
with x as (insert into public.contracting_entity_contracts(entity_id, status, start_date, end_date) select ent, 'negotiating', date '2026-01-01', date '2099-12-31' from ids returning id) update ids set c1 = x.id from x;
with x as (insert into public.contracting_entity_contracts(entity_id, status, start_date, end_date) select ent, 'negotiating', date '2026-01-01', date '2099-12-31' from ids returning id) update ids set c2 = x.id from x;
with x as (insert into clinic_prices.lists(name, version, mode, fallback, valid_from, valid_to, status, created_by, list_kind) select 'لائحة تجربة صلاحية', 1, 'fixed', 'block', date '2026-01-01', date '2099-12-31', 'pending', asu, 'reference' from ids returning id) update ids set l = x.id from x;
update public.contracting_entity_contracts set price_list_id = (select l from ids) where id = (select c1 from ids);
create function pg_temp.t(k text, q text) returns void language plpgsql as $f$ declare r text; begin execute q into r; insert into cap values (k, 'OK ' || coalesce(r, ''));
  exception when others then insert into cap values (k, 'REFUSED ' || sqlerrm); end $f$;
grant execute on function pg_temp.t(text, text) to authenticated;
select set_config('request.jwt.claims', json_build_object('sub', uo, 'role', 'authenticated')::text, true) is not null from ids;
set local role authenticated;
select pg_temp.t('01', 'select public.contracting_contract_activate((select c1 from ids))::text');
select pg_temp.t('02', 'update public.contracting_entity_contracts set status = ''active'' where id = (select c1 from ids) returning status');
select pg_temp.t('03', 'update public.admins set can_activate_contracts = true where id = (select ao from ids) returning can_activate_contracts::text');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', uu, 'role', 'authenticated')::text, true) is not null from ids;
set local role authenticated;
select pg_temp.t('04', 'select public.contracting_contract_activate((select c1 from ids))->>''price_list''');
select pg_temp.t('05', 'select public.contracting_contract_activate((select c2 from ids))->>''price_list''');
select pg_temp.t('06', 'select public.price_lists_command(''review'', jsonb_build_object(''id'', (select l from ids), ''decision'', ''active'', ''review_note'', ''تجربة اعتماد''))::text');
select pg_temp.t('07', 'select public.price_contract_list_command(''approve'', jsonb_build_object(''contract_id'', (select c1 from ids), ''revision'', 1))::text');
select pg_temp.t('08', 'select public.can_approve_contracts()::text');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', us, 'role', 'authenticated')::text, true) is not null from ids;
set local role authenticated;
select pg_temp.t('09', 'update public.admins set can_activate_contracts = false where id = (select au from ids) returning can_activate_contracts::text');
select pg_temp.t('10', 'update public.admins set can_activate_contracts = true where id = (select ao from ids) returning can_activate_contracts::text');
reset role;
select set_config('request.jwt.claims', json_build_object('sub', uu, 'role', 'authenticated')::text, true) is not null from ids;
set local role authenticated;
select pg_temp.t('11', 'select public.contracting_contract_activate((select c2 from ids))::text');
reset role;
select x.label, (select v from cap where k = x.k) ~ x.want ok, (select v from cap where k = x.k) detail from (values
 ('01','01 without the permission: the button is refused','^REFUSED.*تفعيل العقود'), ('02','02 without it: «تم التعاقد» in the form is refused','^REFUSED.*تفعيل العقود'),
 ('03','03 nobody can switch it on for themselves','^(REFUSED|OK $)'), ('04','04 with it: contract active, price list still waiting','^OK needs_approval$'),
 ('05','05 with it: contract without a list active','^OK not_linked$'), ('06','06 with it: approving a price list is refused','^REFUSED'),
 ('07','07 with it: approving a price link is refused','^REFUSED'), ('08','08 with it: can_approve_contracts() stays false','^OK false$'),
 ('09','09 super admin takes it away','^OK false$'), ('10','10 super admin gives it','^OK true$'), ('11','11 after it is taken: refused','^REFUSED.*تفعيل العقود')) x(k, label, want)
union all select '12 the contract is active, the list and its link are unchanged', (select c.status = 'active' and c.price_list_link_status = 'pending' and l.status = 'pending'
   from public.contracting_entity_contracts c join clinic_prices.lists l on l.id = c.price_list_id where c.id = (select c1 from ids)), null
union all select '13 nobody real has it before the owner gives it', (select count(*) = 0 from public.admins a where a.can_activate_contracts and a.email not like '%@invalid.test'), null
order by 1;
rollback;
