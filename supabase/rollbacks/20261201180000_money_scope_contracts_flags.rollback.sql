-- Rollback of 20261201180000_money_scope_contracts_flags.sql — restores every wrapped function, the SELECT policies and the
-- inventory wrapper exactly as saved in public.money_scope_contracts_saved, then drops the new objects.
begin;

do $$ begin
  if to_regclass('public.money_scope_contracts_saved') is null then raise exception '20261201180000 مش متطبّق'; end if;
end $$;

create function pg_temp.copy_exec(p_from regprocedure, p_to regprocedure) returns void language plpgsql as $$
declare g text;
begin
  execute format('revoke all on function %s from public, anon', p_to);
  for g in select distinct r.rolname from pg_proc p, aclexplode(p.proacl) a join pg_roles r on r.oid = a.grantee
            where p.oid = p_from and a.privilege_type = 'EXECUTE' and r.rolname <> 'anon' loop
    execute format('grant execute on function %s to %I', p_to, g);
  end loop;
end $$;

-- wrapped functions (table / jsonb / flag): drop the wrapper, give the original its name and grants back
do $r$
declare s record; f text;
begin
  for s in select kind, name, def from public.money_scope_contracts_saved where kind in ('table_fn', 'jsonb_fn', 'flag_fn') loop
    f := case when s.kind = 'flag_fn' then split_part(s.name, '(', 1) else s.name end;
    perform pg_temp.copy_exec(format('public.%I(%s)', f, s.def)::regprocedure, format('public.%I(%s)', f || '_before_money_scope', s.def)::regprocedure);
    execute format('drop function public.%I(%s)', f, s.def);
    execute format('alter function public.%I(%s) rename to %I', f || '_before_money_scope', s.def, f);
  end loop;
end $r$;

-- SELECT policies
do $p$
declare s record;
begin
  for s in select name, def from public.money_scope_contracts_saved where kind = 'select_policy' loop
    execute format('alter policy %I on public.%I using (%s)', split_part(s.name, '.', 2), split_part(s.name, '.', 1), s.def);
  end loop;
end $p$;

-- inventory wrapper (20261128140000 body)
do $i$ begin
  execute (select def from public.money_scope_contracts_saved where kind = 'inventory_wrapper' and name = 'inventory_workspace_snapshot');
end $i$;
revoke all on function public.inventory_workspace_snapshot(uuid) from public, anon;
grant execute on function public.inventory_workspace_snapshot(uuid) to authenticated;

drop function public.contracting_hub_rows(text, uuid);
drop function public.money_strip_keys(jsonb, text);
drop table public.money_scope_contracts_saved;
drop function pg_temp.copy_exec(regprocedure, regprocedure);
commit;
