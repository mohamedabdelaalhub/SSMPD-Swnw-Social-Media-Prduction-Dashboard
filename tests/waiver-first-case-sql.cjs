// ci:fast
// 20261231710000: the doctor's fee waiver counts from the FIRST case of a new or renewed contract, before the execution has copied the contract.
const assert=require('node:assert/strict'),{make,def,mig,rollback,id,WS}=require('./helpers/desk-money-db.cjs'),N='waiver_first_case';
(async()=>{const R='clinic_reception.',{rows,val,fns,file}=await make(`
 create table ${R}providers(id uuid primary key,workspace_id uuid,doctor_key text);
 create table ${R}services(workspace_id uuid,code text,department text,active boolean,version int);
 create table ${R}orders(id uuid primary key,workspace_id uuid,provider_id uuid,price numeric,quantity numeric,snapshot jsonb);
 create table ${R}line_reliefs(order_id uuid,kind text,status text,percent numeric);
 create table ${R}doctor_agreements(id uuid default gen_random_uuid(),workspace_id uuid,provider_id uuid,service_code text,rate numeric,deduct_material_cost boolean,valid_from date,valid_to date,reference text,status text,finance_contract_id uuid);
 create table clinic_finance.doctor_contracts(id uuid primary key,doctor_key text,service_scope text,valid_from date,valid_to date,rate numeric,basis text default 'performed',base_scope text default 'service',deduction text default 'none',reference text,status text default 'active');
 create table clinic_finance.doctor_fee_waiver_terms(id uuid default gen_random_uuid(),contract_id uuid,service_code text,status text,valid_from date,ended_on date);
 create function ${R}line_relief_payer(uuid) returns boolean language sql stable as $$select $1='${id(33)}'::uuid$$;
 create function ${R}line_relief_supplies(uuid) returns numeric language sql stable as $$select 100::numeric$$;
 create function ${R}platform_cut(uuid,numeric) returns numeric language sql stable as $$select 0::numeric$$; create function ${R}referral_cut(uuid) returns numeric language sql stable as $$select 0::numeric$$;
 create function ${R}fee_rate(uuid,uuid,numeric) returns numeric language sql stable as $$select $3$$; create function ${R}fee_rate_base(uuid,uuid,numeric) returns numeric language sql stable as $$select $3$$;
 ${def('clinic_finance.doctor_contract_for_service',R+'pair_contract_problem',R+'line_relief_share',R+'line_relief_term_share')}
 insert into ${R}providers values('${id(11)}','${WS}','DOC-1'),('${id(12)}','${WS}',null),('${id(13)}','${WS}','DOC-3');
 insert into ${R}services values('${WS}','A','قسم','t',1),('${WS}','B','قسم','t',1),('${WS}','C','قسم','t',1);
 -- DOC-1: A renewed today (the copy still holds the old rate), B new and deducting the supplies, C covered by two contracts · 12: a unit with no doctor · DOC-3: no contract
 insert into clinic_finance.doctor_contracts(id,doctor_key,service_scope,valid_from,valid_to,rate,deduction) values('${id(20)}','DOC-1','A',current_date-400,${R}today()-1,30,'none'),('${id(21)}','DOC-1','A',${R}today(),current_date+400,40,'none'),
  ('${id(22)}','DOC-1','B',${R}today(),current_date+400,50,'cost'),('${id(23)}','DOC-1','C',current_date-9,current_date+400,10,'none'),('${id(24)}','DOC-1','C',current_date-9,current_date+400,20,'none');
 insert into ${R}doctor_agreements(workspace_id,provider_id,service_code,rate,deduct_material_cost,valid_from,valid_to,status,finance_contract_id) values('${WS}','${id(11)}','A',30,false,current_date-400,${R}today()-1,'active','${id(20)}'),('${WS}','${id(12)}','A',0,false,current_date-9,current_date+9,'active',null);
 insert into clinic_finance.doctor_fee_waiver_terms(contract_id,service_code,status,valid_from) values('${id(21)}','A','active',${R}today());
 insert into ${R}orders values('${id(31)}','${WS}','${id(11)}',1000,1,'{"code":"A"}'),('${id(32)}','${WS}','${id(11)}',1000,1,'{"code":"B"}'),('${id(33)}','${WS}','${id(11)}',1000,1,'{"code":"A"}'),
  ('${id(34)}','${WS}','${id(11)}',1000,1,'{"code":"C"}'),('${id(35)}','${WS}','${id(12)}',1000,1,'{"code":"A"}'),('${id(36)}','${WS}','${id(13)}',1000,1,'{"code":"A"}');`);
 const share=async(o,c=0)=>+(await val(`select ${R}line_relief_share($1,$2)`,[id(o),c])).share,term=o=>val(`select ${R}line_relief_term_share($1)`,[id(o)]);
 assert.deepEqual([await share(31),await share(32),await term(31)],[0,0,null],'the fault: nothing to waive before the first execution');
 const f0=await fns();await file(mig(N));await assert.rejects(()=>file(mig(N)),/من قبل/);
 assert.equal(await share(31),400,'the renewed contract, not the old rate');assert.equal(await share(31,10),360,'after 10% from the centre');assert.equal(await share(32),450,'(1000 − 100 supplies) × 50%');
 const t=await term(31);assert.deepEqual([+t.share,+t.percent],[400,40]);assert.equal(await term(33),null,'on a payer: nothing');assert.equal(await term(32),null,'no standing waiver on this one');
 assert.deepEqual([await share(34),await share(35),await share(36)],[0,0,0],'two contracts, a unit without a doctor, no contract: as before');
 assert.equal(+(await val(`select count(*) from ${R}doctor_agreements`)),2,'nothing is written');
 // the sandbox and a doctor whose contract is only in the copy: the copy, as before
 await file(`update ${R}workspaces set mode='sandbox';update ${R}doctor_agreements set valid_to=current_date+9 where rate=30`);assert.equal(await share(31),300);await file(`update ${R}workspaces set mode='live'`);
 for(const who of ['anon','authenticated','service_role'])assert.equal(await val(`select has_function_privilege('${who}','${R}line_relief_agreement(uuid)','execute')`),false,who);
 await file(rollback(N));assert.deepEqual(await fns(),f0,'the exact old text');
 console.log('PASS the waiver counts from the first case of a contract');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
