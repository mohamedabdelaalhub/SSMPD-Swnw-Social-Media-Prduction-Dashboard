// Real public.clinic_reception_booking_details (20261210700000) on PGlite with a small sample: one booked appointment (WhatsApp, an active
// 40% agreement) and one executed + paid appointment (stored doctor_fee 144 / net_revenue 360, cash 200 + InstaPay 100). Used by
// tests/reception-booking-details-sql.cjs and tests/today-booking-details-ui.cjs (so the UI test shows the server's real answers).
// Accounts: 1 super_admin, 3 reception, 5 general_manager, 6 customer_service, 7 accountant (members with view/book/collect), 9 nursing (view only).
const fs=require('fs'),boot=require('./reception.cjs');
const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(x=>x.endsWith(n)),'utf8');
module.exports=async function(){const {db,id,as,rpc}=await boot(['reception_services_packages','reception_contracts_controls']);
 const q=async(s,p=[])=>{await db.exec('reset role');return (await db.query(s,p)).rows;},ex=async s=>{await db.exec('reset role');await db.exec(s);};
 await q(`insert into admins values($1,'general_manager',true),($2,'customer_service',true),($3,'accountant',true)`,[id(5),id(6),id(7)]);
 await q(`create or replace function public.money_scope() returns text language sql stable security definer set search_path=pg_catalog,public as $$
   select case when public.my_admin_id() is null then 'none' when public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant') then 'all'
   when public.has_role('reception') then 'reception' else 'none' end $$`);
 await q(`alter table clinic_reception.payments add column if not exists receipt_no text`);
 const ws=(await q(`insert into clinic_reception.workspaces(name,mode,owner_id) values('trial','trial',$1) returning id`,[id(1)]))[0].id;
 for(const n of [3,5,6,7])await q(`insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,'{view,book,collect}')`,[ws,id(n)]);
 /* 9 = nursing, a board member that may only VIEW (no 'book'): «تعديل» must not show for it */
 await q(`insert into admins values($1,'nursing',true)`,[id(9)]);await q(`insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,'{view}')`,[ws,id(9)]);
 const pt=(await q(`insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F-1','مريض تجريبي','01000000001',$2) returning id`,[ws,id(1)]))[0].id;
 const pr=(await q(`insert into clinic_reception.providers(workspace_id,name,doctor_key,department,branch) values($1,'د. تجريبي','DOC-1','جلدية','حدائق الأهرام') returning id`,[ws]))[0].id;
 const sv=(await q(`insert into clinic_reception.services(workspace_id,code,name,department,price,minutes) values($1,'CONSULT','كشف','جلدية',400,15) returning id`,[ws]))[0].id;
 const ag=(await q(`insert into clinic_reception.doctor_agreements(workspace_id,provider_id,service_code,rate,valid_from,valid_to,reference,status,created_by) values($1,$2,'CONSULT',40,current_date-30,current_date+30,'R-1','active',$3) returning id`,[ws,pr,id(1)]))[0].id;
 const book=async src=>(await q(`insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,source,created_by) values($1,$2,$3,$4,now(),now()+interval '15 min',$5,$6) returning id`,[ws,pt,pr,sv,src,id(3)]))[0].id;
 const M=mig('_reception_booking_details.sql');
 const apply=()=>ex(M);
 async function seedPaid(){const a2=await book('facebook');
  const vi=(await q(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_by) values($1,$2,$3,$4) returning id`,[ws,a2,pt,id(3)]))[0].id;
  const od=(await q(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,quantity,price,discount,snapshot,status,created_by,agreement_id,doctor_fee,net_revenue) values($1,$2,$3,$4,1,400,10,'{"name":"كشف","code":"CONSULT"}','completed',$5,$6,144,360) returning id`,[ws,vi,sv,pr,id(3),ag]))[0].id;
  const iv=(await q(`insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,kind,amount,description) values($1,$2,$3,$4,'service',360,'كشف') returning id`,[ws,pt,vi,od]))[0].id;
  for(const [m,amt,r] of [['cash',200,'RC-1'],['instapay',100,'RC-2']]){const pay=(await q(`insert into clinic_reception.payments(workspace_id,patient_id,method,amount,created_by,receipt_no,reference) values($1,$2,$3,$4,$5,$6,$7) returning id`,[ws,pt,m,amt,id(3),r,'REF-'+r]))[0].id;
   await q(`insert into clinic_reception.allocations(workspace_id,invoice_id,payment_id,source,amount) values($1,$2,$3,'payment',$4)`,[ws,iv,pay,amt]);}
  return a2;}
 const det=async(who,ap)=>{await as(who);return rpc('clinic_reception_booking_details',{p_workspace:ws,p_appointment:ap});};
 return {db,id,as,q,ex,ws,ag,book,seedPaid,apply,M,det};};
