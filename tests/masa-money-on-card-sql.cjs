// ci:fast
// 20261215520000 «من ماسا» — public.clinic_reception_masa_money on PGlite with the REAL clinic_finance.masa_* tables (from
// 20261120170000) and small stand-ins for the reception side. Synthetic data only. Checks: an invoice (price / discount / net / paid) +
// its cash receipt come out on the dashboard appointment the Masa booking became; a receipt WITHOUT an invoice on a skipped (day-only)
// Masa booking comes out with no appointment and the paid amount / method; a receipt with no booking id at all still shows; deleted
// receipts are left out; money_scope 'none' gets the same items with no amounts; a non-live workspace gets an empty list; access is
// checked; a period over 62 days is refused; double apply refused; the rollback drops the function.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261215520000_masa_money_on_card.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215520000_masa_money_on_card.rollback.sql','utf8');
{const L=fs.readFileSync('tests/masa-money-on-card-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const PAY=fs.readFileSync('supabase/migrations/20261120170000_masa_payments.sql','utf8');
const tbl=n=>{const i=PAY.indexOf('create table clinic_finance.'+n+'(');assert(i>=0,n);let d=0,j=i;for(;j<PAY.length;j++){if(PAY[j]==='(')d++;else if(PAY[j]===')'){d--;if(d===0)break;}}return PAY.slice(i,j+1)+';';};
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const LIVE='11111111-1111-4111-8111-111111111111',TRIAL='22222222-2222-4222-8222-222222222222',AP='33333333-3333-4333-8333-333333333333',AQ='33333333-3333-4333-8333-333333333334',AX='33333333-3333-4333-8333-333333333335',AY='33333333-3333-4333-8333-333333333336',PA='55555555-5555-4555-8555-555555555551',PB='55555555-5555-4555-8555-555555555552',ARCH='66666666-6666-4666-8666-666666666661',PR='44444444-4444-4444-8444-444444444444';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create function public.money_scope() returns text language sql stable as $$select coalesce(nullif(current_setting('test.money',true),''),'all')$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${LIVE}','live'),('${TRIAL}','trial');
  create function clinic_reception.access(p_ws uuid,p_action text) returns uuid language plpgsql as $$begin if current_setting('test.deny',true)='1' then raise exception 'غير مصرح' using errcode='42501'; end if; return gen_random_uuid(); end $$;
  create table clinic_reception.providers(id uuid primary key,name text);insert into clinic_reception.providers values('${PR}','د. تجربة أعصاب');
  create table clinic_reception.masa_doctor_links(masa_doctor_id int primary key,provider_id uuid,masa_name text);insert into clinic_reception.masa_doctor_links values(1001,'${PR}','دكتور ماسا'),(1002,null,'دكتور ماسا 2');
  create table clinic_reception.masa_bookings(official_booking_id text primary key,masa_doctor_id int);insert into clinic_reception.masa_bookings values('B2',1002);
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid);
  insert into clinic_reception.patients values('${PA}','${LIVE}',null),('${PB}','${LIVE}','${ARCH}');
  create table clinic_reception.appointments(id uuid primary key,workspace_id uuid,patient_id uuid,provider_id uuid,starts_at timestamptz,status text);
  insert into clinic_reception.appointments values('${AP}','${LIVE}','${PA}','${PR}','2026-12-14 18:00+02','arrived'),
   ('${AQ}','${LIVE}','${PB}','${PR}','2026-12-14 19:00+02','completed'),('${AX}','${LIVE}','${PB}','${PR}','2026-12-14 20:00+02','cancelled'),
   ('${AY}','${LIVE}','${PB}','${PR}','2026-12-15 10:00+02','booked');
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text,official_booking_id text,appointment_id uuid,state text,reason text,day date,day_only boolean,
   reception_patient_id uuid,public_patient_id uuid,candidate_patient_id uuid,updated_at timestamptz default now());
  insert into clinic_reception.external_bookings(source,official_booking_id,appointment_id,state,day,day_only,reception_patient_id) values('masa','B1','${AP}','booked','2026-12-14',false,'${PA}');
  insert into clinic_reception.external_bookings(source,official_booking_id,appointment_id,state,reason,day,day_only,public_patient_id) values('masa','B2',null,'skipped','محجوزله على السيستم','2026-12-14',true,'${ARCH}');`);
 for(const t of ['masa_payment_types','masa_invoices','masa_receipts','masa_receipt_lines'])await db.exec(tbl(t));
 await db.exec(`insert into clinic_finance.masa_payment_types(id,name,is_cash,method) values(147,'نقدي',true,'cash'),(148,'فيزا',false,'card');
  insert into clinic_finance.masa_invoices(masa_invoice_id,invoice_no,invoice_at,day,official_booking_id,masa_doctor_id,required_amount,discount,net_amount,paid_amount,remaining_amount,is_paid,masa_patient_id,patient_name)
   values('I1','9001','2026-12-14 10:00+02','2026-12-14','B1',1001,1000,300,700,700,0,true,'90001','مريض تجريبي أ');
  insert into clinic_finance.masa_receipts(masa_receipt_id,receipt_no,paid_at,day,official_booking_id,masa_invoice_id,masa_patient_id,patient_name) values
   ('R1','5001','2026-12-14 10:05+02','2026-12-14','B1','I1','90001','مريض تجريبي أ'),
   ('R2','5002','2026-12-14 11:00+02','2026-12-14','B2',null,'90002','مريض تجريبي ب'),
   ('R3','5003','2026-12-14 12:00+02','2026-12-14',null,null,'90003','مريض تجريبي ج'),
   ('R4','5004','2026-12-14 12:30+02','2026-12-14','B9',null,'90004','مريض تجريبي د');
  update clinic_finance.masa_receipts set is_deleted=true where masa_receipt_id='R4';
  insert into clinic_finance.masa_receipt_lines(masa_receipt_id,payment_type_id,amount) values('R1',147,700),('R2',147,500),('R2',148,200),('R3',148,350),('R4',147,999);`);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 const get=async(w,f='2026-12-14',t='2026-12-14')=>(await one('select public.clinic_reception_masa_money($1,$2,$3) r',[w,f,t])).r;
 let r=await get(LIVE);assert.equal(r.money_hidden,false);
 const by=k=>r.items.find(x=>x.official_booking_id===k);
 const a=by('B1');assert.equal(a.appointment_id,AP);assert.deepEqual([a.invoice.price,a.invoice.discount,a.invoice.net,a.invoice.paid],[1000,300,700,700]);
 assert.equal(a.doctor,'د. تجربة أعصاب');assert.equal(a.paid_total,700);assert.equal(a.receipts[0].receipt_no,'5001');assert.equal(a.receipts[0].lines[0].method,'cash');
 const b=by('B2');assert.equal(b.appointment_id,undefined,'skipped booking: no appointment');assert.equal(b.invoice,undefined,'receipt only');
 assert.equal(b.booking.state,'skipped');assert.deepEqual(b.same_day.map(x=>x.appointment_id),[AQ],'same patient that day: the one live appointment (cancelled and other days left out)');
 assert.equal(a.same_day,undefined,'booked item: no same_day');assert.equal(b.paid_total,700);assert.deepEqual(b.receipts[0].lines.map(l=>l.method),['cash','card']);assert.equal(b.doctor,'دكتور ماسا 2');
 const c=r.items.find(x=>!x.official_booking_id);assert(c,'receipt without booking id');assert.equal(c.paid_total,350);assert.equal(c.receipts[0].receipt_no,'5003');
 assert(!r.items.some(x=>x.official_booking_id==='B9'),'deleted receipt left out');assert.equal(r.items.length,3);
 // money hidden
 await q("select set_config('test.money','none',false)");r=await get(LIVE);assert.equal(r.money_hidden,true);
 assert.equal(JSON.stringify(r).match(/"(price|discount|net|paid|remaining|paid_total|amount)":/g),null,'no amounts at all');assert.equal(r.items.length,3);
 await q("select set_config('test.money','',false)");
 // non-live, access, period
 assert.deepEqual((await get(TRIAL)).items,[]);
 await q("select set_config('test.deny','1',false)");await assert.rejects(()=>get(LIVE),/غير مصرح/);await q("select set_config('test.deny','',false)");
 await assert.rejects(()=>get(LIVE,'2026-01-01','2026-12-14'),/فترة/);
 assert.equal((await get(LIVE,'2026-12-15','2026-12-15')).items.length,0,'other day: nothing');
 await db.exec(RB);assert.equal((await one("select to_regprocedure('public.clinic_reception_masa_money(uuid,date,date)') r")).r,null);assert.equal((await one("select to_regprocedure('clinic_reception.masa_money_same_day(uuid,text,text,date)') r")).r,null);
 console.log('PASS «من ماسا»: invoice + receipt on the appointment; receipt-only skipped booking with no appointment; receipt without booking; deleted left out; money hidden = no amounts; non-live empty; access; period; rollback');
})().catch(e=>{console.error(e);process.exit(1);});
