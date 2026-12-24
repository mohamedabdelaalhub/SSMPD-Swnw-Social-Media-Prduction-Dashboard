// What 20261224220000_collect_shares sits on, as it is live: entity kinds, «التحصيل عند الوصول» (base → hidden money) and the exact estimate of
// 2026-12-23. After helpers/entity-kinds-db.cjs prereq(); used by the SQL and the UI test. scope_now = what money_scope() answers.
const {mig}=require('./entity-kinds-db.cjs');
const {approvals,priceRules}=require('./contract-rules-db.cjs');
module.exports=async function(db){
 await db.exec('reset role');await approvals(db);await db.exec(mig('20261222100000_entity_kinds'));await priceRules(db);
 await db.exec(`create table scope_now(v text);insert into scope_now values('all');create or replace function public.money_scope() returns text language sql stable security definer as $$select v from public.scope_now$$;
  create or replace function clinic_reception.credit_free(uuid,uuid) returns numeric language sql stable as $$select 0::numeric$$;create function clinic_reception.follow_up_can_change(p uuid) returns uuid language sql stable as $$select clinic_reception.access(p,'view')$$;
  create or replace function clinic_prices.round_patient(v numeric) returns numeric language sql immutable as $$select round(v,2)$$;`);
 await db.exec('drop function if exists clinic_reception.order_patient_estimate(uuid)');await db.exec(mig('20261205100000_collect_at_arrival'));await db.exec(mig('20261205240000_money_scope_arrival'));
 await db.exec(mig('20261223040000_pulse_price_line_rounding').match(/create or replace function clinic_reception\.order_patient_estimate[\s\S]*?\$\$;/)[0]);
 await db.exec("create or replace function public.clinic_reception_execute_all_info(p_workspace uuid) returns jsonb language sql as $$select '{\"can_execute\":true}'::jsonb$$");
 // the letter's total against the contract price (live since 2026-12-24)
 await db.exec(mig('20261224180000_contract_rules_after_list'));
};
