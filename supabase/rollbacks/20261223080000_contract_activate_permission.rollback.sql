-- Exact rollback of 20261223080000: the two saved bodies come back, the switch goes away (contracts already activated stay activated).
begin;
set local lock_timeout = '5s';
do $$ declare d text; begin
  if to_regclass('public.contract_activation_saved_defs') is null then raise exception 'الملف مش مطبّق'; end if;
  for d in select def from public.contract_activation_saved_defs loop execute d; end loop;
end $$;
drop table public.contract_activation_saved_defs;
drop function public.can_activate_contracts();
alter table public.admins drop column can_activate_contracts;
notify pgrst, 'reload schema';
commit;
