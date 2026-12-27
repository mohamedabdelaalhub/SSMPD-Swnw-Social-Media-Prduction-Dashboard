-- Rollback of 20261223310000_doctor_contract_pair_rule: the old message and the old gate come back exactly; the switch goes with it.
begin;
set local lock_timeout = '3s';
do $do$ declare r record; begin
  if to_regclass('clinic_reception.pair_rule_saved_defs') is null then raise exception 'الملف ده مش متطبق'; end if;
  for r in select * from clinic_reception.pair_rule_saved_defs loop
    if (select md5(prosrc) from pg_proc where oid = r.name::regprocedure) is distinct from r.new_md5 then raise exception '% اتغيّرت بعد التطبيق — راجع الفرق الأول', r.name; end if;
    execute r.def;
  end loop;
end $do$;
drop trigger pair_order_gate_ins on clinic_reception.orders;
drop trigger pair_order_gate_upd on clinic_reception.orders;
drop function clinic_reception.pair_order_gate();
drop function clinic_reception.scope_refusal(uuid, text, text, text);
alter function clinic_reception.scope_refusal_before_contract(uuid, text, text, text) rename to scope_refusal;
drop function clinic_reception.provider_serves_code(uuid, text, text, date);
alter function clinic_reception.provider_serves_code_before_contract(uuid, text, text, date) rename to provider_serves_code;
drop function clinic_reception.pair_refused(uuid, text, date);
drop function clinic_reception.pair_contract_message(uuid, text, date, text, boolean);
drop function clinic_reception.pair_right_services(uuid, text, date);
drop function clinic_reception.pair_contract_problem(uuid, text, date);
drop table clinic_reception.pair_rule_saved_defs;
alter table clinic_reception.settings drop column doctor_contract_rule;
commit;
