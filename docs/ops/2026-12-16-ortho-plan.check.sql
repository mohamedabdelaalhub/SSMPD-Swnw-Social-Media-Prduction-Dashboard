-- READ-ONLY. Ortho installment plan (owner 2026-12-16): live facts before building. No writes; ends in ROLLBACK.
-- Prints no patient names / phones — counts, ids, codes and function fingerprints only.
begin read only;
-- 01 ortho-flagged templates and their single service line
select t.id, t.workspace_id, t.code, t.name, t.version, t.price, t.visits, t.validity_days, t.active,
       to_jsonb(t)->>'orthodontic' ortho, to_jsonb(t)->>'min_first_percent' min_first, to_jsonb(t)->>'variable_visits' var_visits,
       (select jsonb_agg(jsonb_build_object('visit_no',l.visit_no,'code',l.service_snapshot->>'code','qty',l.quantity))
          from clinic_reception.template_lines l where l.template_id=t.id) lines
  from clinic_reception.package_templates t
 where to_jsonb(t)->>'orthodontic'='true' or exists(select 1 from clinic_reception.template_lines l where l.template_id=t.id
       and l.service_snapshot->>'code' in ('0000080','0000131','0000132','0000133','0000134','0000138','0001394'))
 order by t.code;
-- 02 packages sold with an orthodontic schedule (counts only)
select payment_schedule, status, count(*), sum(contract_price) price, sum(funded) funded, sum(recognized) recognized
  from clinic_reception.packages where payment_schedule is not null group by 1,2 order by 1,2;
-- 03 doctor agreements on ortho codes (rate, deduct_material_cost, linked finance contract)
select a.service_code, a.rate, a.deduct_material_cost, a.status, a.valid_from, a.valid_to, a.finance_contract_id is not null has_fin
  from clinic_reception.doctor_agreements a
 where a.service_code in ('0000080','0000131','0000132','0000133','0000134','0000138','0001394') order by 1,4;
-- 04 the live doctor-fee line inside service_operation 'execute' (exact text + function md5)
select md5(d) fn_md5, length(d) len,
       substring(d from position('fee:=round(' in d) for 400) fee_line,
       (length(d)-length(replace(d,'fee:=round(','')))/length('fee:=round(') fee_lines
  from (select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d) z;
-- 05 the ortho sale checks still in service_operation (deposit = price/4 rule)
select position('round(tp.price/4,2)' in d) > 0 deposit_quarter_rule,
       position('orthodontic_terms' in d) > 0 has_ortho_terms
  from (select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d) z;
-- 06 dental external cost (finance bill path) present?
select to_regclass('clinic_finance.doctor_allocation_lines') is not null lines_tbl,
       exists(select 1 from information_schema.columns where table_schema='clinic_finance' and table_name='doctor_allocation_lines' and column_name='external_cost') ext_cost_col,
       exists(select 1 from information_schema.columns where table_schema='clinic_finance' and table_name='doctor_allocation_lines' and column_name='external_mode') ext_mode_col;
-- 07 wrappers in the chain touching packages / collect / execute (names only)
select n.nspname||'.'||p.proname fn, md5(pg_get_functiondef(p.oid)) m
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname in ('public','clinic_reception')
   and (p.proname ilike '%package%' or p.proname ilike '%amend_plan%' or p.proname ilike '%plan_schedule%'
        or p.proname in ('clinic_reception_command','service_operation','collect_operation','referral_cut_final','platform_cut','fee_rate'))
 order by 1;
-- 08 is there any existing 'ortho' / 'lab_cost' column on packages?
select column_name, data_type from information_schema.columns
 where table_schema='clinic_reception' and table_name='packages' order by ordinal_position;
rollback;
