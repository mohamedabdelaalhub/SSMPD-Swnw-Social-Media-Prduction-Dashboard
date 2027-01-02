// ci:fast
// 20270104303000: «خدمة خارجية (مبلغ إضافي)» counts once in what the patient is asked for, with the first waiting service, until it is on an invoice. The setting is off as released.
const assert=require('node:assert/strict'),{make,on,def,mig,rollback,id,WS}=require('./helpers/desk-money-db.cjs'),N='external_extra_at_arrival';
(async()=>{const R='clinic_reception.',{rows,val,fns,file}=await make(`create schema clinic_prices;
 create function clinic_prices.round_patient(numeric) returns numeric language sql immutable as $$select ceil($1)$$;
 create table ${R}visits(id uuid primary key,workspace_id uuid,appointment_id uuid);
 create table ${R}orders(id uuid primary key,visit_id uuid,entitlement_id uuid,price numeric,quantity numeric default 1,discount numeric default 0,status text default 'ordered',created_at timestamptz);
 create table ${R}order_quotes(order_id uuid,snapshot jsonb); create table ${R}invoices(order_id uuid,amount numeric,payer_amount numeric,created_at timestamptz default now());
 create table ${R}appointment_external(appointment_id uuid primary key,external_extra numeric,applied_invoice_id uuid);
 set check_function_bodies=off; ${def(R+'order_patient_estimate',R+'order_share',R+'cancel_refund_state')}
 insert into ${R}visits select ('00000000-0000-4000-8000-0000000000'||n)::uuid,'${WS}',('00000000-0000-4000-8000-0000000001'||n)::uuid from generate_series(11,15) n;
 insert into ${R}appointment_external values('${id(111)}',150),('${id(113)}',150),('${id(114)}',150);
 -- 11: two services · 12: no extra · 13: 90% on an entity · 14: a package session
 insert into ${R}orders(id,visit_id,price,discount,entitlement_id,created_at) values('${id(21)}','${id(11)}',1000,10,null,now()-interval '2 min'),('${id(22)}','${id(11)}',400,0,null,now()),('${id(23)}','${id(12)}',1000,0,null,now()),
  ('${id(24)}','${id(13)}',500,0,null,now()),('${id(25)}','${id(14)}',300,0,'${id(99)}',now());
 insert into ${R}order_quotes values('${id(24)}','{"coverage":90}');`);
 const est=async()=>Object.fromEntries((await rows(`select id,${R}order_patient_estimate(id) e from ${R}orders order by id`)).map(r=>[+r.id.slice(-2),+r.e])),share=o=>val(`select ${R}order_share($1)`,[id(o)]);
 assert.deepEqual(await est(),{21:900,22:400,23:1000,24:50,25:0},'the fault: the extra is nowhere');const f0=await fns();
 await file(mig(N));await assert.rejects(()=>file(mig(N)));
 assert.deepEqual(await est(),{21:900,22:400,23:1000,24:50,25:0},'the setting is off: as today');await file(on('external_extra_at_arrival_on'));
 assert.deepEqual(await est(),{21:1050,22:400,23:1000,24:200,25:150},'once a visit, on its first waiting service, all on the patient');
 const s=await share(21);assert.deepEqual([+s.patient,+s.external_extra],[1050,150]);assert.equal('external_extra' in await share(22),false);assert.equal('external_extra' in await share(23),false);assert.deepEqual([+(await share(24)).patient,+(await share(24)).payer],[200,450]);
 // the first service cancelled: the extra moves to the one that waits; applied to an invoice: gone from the estimate
 await file(`update ${R}orders set status='cancelled' where id='${id(21)}'`);assert.deepEqual([(await est())[21],(await est())[22]],[0,550]);
 await file(`update ${R}orders set status='completed' where id='${id(22)}';insert into ${R}invoices(order_id,amount,payer_amount) values('${id(22)}',550,0);update ${R}appointment_external set applied_invoice_id='${id(77)}' where appointment_id='${id(111)}'`);
 assert.equal((await est())[22],0);assert.equal(+(await share(22)).patient,550,'on the invoice');assert.equal('external_extra' in await share(22),false);
 // «إلغاء واسترداد», two waiting services (1000 + the extra 150, and 400): both picked = all of it back; one picked = the extra stays with the one that waits, also when he paid only part
 await file(`alter table ${R}workspaces add owner_id uuid;alter table ${R}visits add patient_id uuid,add status text default 'open';alter table ${R}orders add service_id uuid,add snapshot jsonb;
  alter table ${R}invoices add id uuid,add visit_id uuid,add kind text;create table ${R}shifts(id uuid,workspace_id uuid,cashier_id uuid,status text,finance_shift_id uuid,opened_at timestamptz);
  create table clinic_finance.shifts(id uuid,status text,ended_at timestamptz);create table ${R}services(id uuid,name text);create table public.admins(id uuid,name text);create table ${R}claims(invoice_id uuid);
  create table ${R}pre_service_holds(workspace_id uuid,visit_id uuid,appointment_id uuid,holder_id uuid,amount numeric,status text);create table paid(n numeric);insert into paid values(1550);
  create function ${R}credit_for_visit(uuid,uuid,uuid) returns numeric language sql as 'select n from public.paid';create function ${R}visit_money(uuid) returns numeric language sql as 'select n from public.paid';
  create function ${R}due(uuid) returns numeric language sql as 'select 0::numeric';create function ${R}void_direct_ok(uuid,uuid) returns boolean language sql as 'select false';create function ${R}cancel_refund_receipts(uuid,uuid,uuid,uuid) returns table(method text,left_amount numeric,own boolean) language sql as 'select null::text,0::numeric,false where false';
  insert into ${R}visits(id,workspace_id,appointment_id) values('${id(16)}','${WS}','${id(116)}');insert into ${R}appointment_external values('${id(116)}',150);
  insert into ${R}orders(id,visit_id,price,created_at) values('${id(26)}','${id(16)}',1000,now()-interval '2 min'),('${id(27)}','${id(16)}',400,now())`);
 const back=async(paid,...o)=>{await file('update paid set n='+paid);return +(await val(`select ${R}cancel_refund_state('${WS}','${id(16)}',null,$1::uuid[])`,['{'+o.map(id)+'}'])).quote.amount;};
 assert.deepEqual([await back(1550,26,27),await back(1550,26),await back(1550,27),await back(1450,26),await back(1450,27)],[1550,1000,400,900,300],'what goes back');
 for(const who of ['anon','authenticated','service_role'])assert.equal(await val(`select has_function_privilege('${who}','${R}order_external_extra(uuid)','execute')`),false,who);
 await file(rollback(N));assert.deepEqual((await fns()).filter(x=>f0.some(y=>y.f===x.f)),f0,'the exact old text');assert.equal((await fns()).some(x=>/external_extra/.test(x.f)),false);
 console.log('PASS the extra of an outside service is asked for once, at arrival');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
