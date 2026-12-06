// ci:fast
// «أرشيف ماسا» hides Masa amounts from roles outside money_scope (owner 2026-12-01 «فصل الأرقام المالية»; reports audit fix 4, 2026-12-06).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0],id=()=>randomUUID();
 const rec=id(),cs=id(),fin=id(),des=id(),mgr=id();const as=async u=>db.exec(`select set_config('test.user','${u}',false)`);
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_finance;create schema clinic_reception;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.user',true),'')::uuid$$;
  create function public.my_role() returns text language sql stable as $$select role from public.admins where id=public.my_admin_id()$$;
  create function public.is_super() returns boolean language sql stable as $$select coalesce(public.my_role()='super_admin',false)$$;
  create function clinic_finance.allowed(a text) returns boolean language sql stable as $$select coalesce(public.my_role()='accountant',false)$$;
  create table public.patients(id uuid primary key default gen_random_uuid(),patient_code text,full_name text,phone_normalized text);
  create table clinic_reception.providers(id uuid primary key,name text);
  create table clinic_reception.masa_doctor_links(masa_doctor_id int primary key,provider_id uuid,masa_name text);
  create table clinic_reception.masa_bookings(official_booking_id text primary key,masa_doctor_id int,patient_name text,phone text);
  create function public.clinic_reception_fallback_api(p_op text,p_payload jsonb) returns jsonb language sql as $$select jsonb_build_object('ok',true,'op',p_op)$$;`);
 await q("insert into public.admins values($1,'استقبال','reception'),($2,'خدمة','customer_service'),($3,'محاسب','accountant'),($4,'مصمم','designer'),($5,'مدير','general_manager')",[rec,cs,fin,des,mgr]);
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(x=>x.includes(n)),'utf8');
 await db.exec(mig('_masa_payments.sql'));await db.exec(mig('_masa_archive_import.sql'));
 const M=mig('_masa_archive_lookup.sql');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const api=(op,p)=>one("select public.clinic_reception_fallback_api($1,$2) r",[op,p]).then(x=>x.r);
 await api('masa_patients_import',{source:'old',items:[
  {masa_patient_id:'10',name:'أحمد محمود',phone:'0100 000 0001',birth_date:'1990-05-05',insurance_name:'تأمين'},
  {masa_patient_id:'11',name:'منى محمود',phone:'01000000001'},
  {masa_patient_id:'12',name:'سارة علي',phone:'01000000002',phone2:'01000000003'}]});
 await api('masa_patients_import',{source:'current',items:[{masa_patient_id:'10',name:'خالد حسن',phone:'01000000009'}]});
 await api('masa_archive_import',{source:'old',items:[
  {official_booking_id:'old:1',appointment_date:'2025-01-02',appointment_time:'00:00',status:'active',booking_state_id:2,patient_name:'احمد محمود',phone:'01000000001',masa_doctor_id:5},
  {official_booking_id:'old:2',appointment_date:'2025-03-02',appointment_time:'10:00',status:'cancelled',booking_state_id:4,patient_name:'منى محمود',phone:'01000000001'},
  {official_booking_id:'old:3',appointment_date:'2025-04-02',status:'active',booking_state_id:7,patient_name:'احمد محمود',phone:'+201000000001'}]});
 await api('masa_payments_import',{date:'2025-01-02',payment_types:[{id:147,name:'نقدي',is_cash:true}],
  invoices:[{masa_invoice_id:'old:77',invoice_at:'2025-01-02T10:00:00',net_amount:500,paid_amount:500,is_paid:true,patient:{masa_patient_id:'10',name:'أحمد محمود'}},
            {masa_invoice_id:'77',invoice_at:'2026-01-02T10:00:00',net_amount:900,patient:{masa_patient_id:'10',name:'خالد حسن'}}],
  receipts:[{masa_receipt_id:'old:9',paid_at:'2025-01-02T10:05:00',lines:[{payment_type_id:147,amount:500}],patient:{masa_patient_id:'10'}}]});
 await q("insert into public.patients(patient_code,full_name,phone_normalized) values('P-2026-000001','احمد محمود','01000000001')");
 const call=(p)=>one("select public.masa_archive_lookup($1) r",[p]).then(x=>x.r);
 // money_scope stub (the real one: 20261201140000): all = super/GM/FM/accountant, reception, none = everyone else
 await db.exec(`create function public.money_scope() returns text language sql stable as $$select case when public.my_role() in ('super_admin','general_manager','financial_manager','accountant') then 'all' when public.my_role()='reception' then 'reception' else 'none' end$$;`);
 const W=fs.readFileSync('supabase/migrations/20261206213100_masa_archive_money_scope.sql','utf8');
 await db.exec(W);await assert.rejects(()=>db.exec(W),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // customer service: amounts stripped, flags kept, money_hidden set; search untouched; still logged
 await as(cs);
 assert.equal((await call({action:'search',q:'0100 000 0001'})).ok,true);
 let r=await call({action:'open',source:'old',masa_patient_id:'10'});
 assert.equal(r.money_hidden,true);assert.equal(r.invoices.length,1);assert.equal(r.invoices[0].id,'old:77');
 for(const k of ['net','discount','paid','remaining'])assert.equal(k in r.invoices[0],false,'invoice '+k+' hidden');
 assert.equal(r.invoices[0].has_remaining,false);assert.equal(r.invoices[0].is_paid,true);
 assert.equal(r.receipts.length,1);assert.equal('amount' in r.receipts[0],false);assert.equal(r.receipts[0].methods,'نقدي');
 assert.equal(r.bookings.length,2,'bookings untouched');
 r=await call({action:'open',source:'current',masa_patient_id:'10'});assert.equal('remaining' in r.invoices[0],false);
 await q("update clinic_finance.masa_invoices set remaining_amount=400 where masa_invoice_id='77'");
 r=await call({action:'open',source:'current',masa_patient_id:'10'});assert.equal(r.invoices[0].has_remaining,true,'remaining 400 → has_remaining, amount hidden');assert.equal('remaining' in r.invoices[0],false);
 assert.equal((await call({action:'open',source:'old',masa_patient_id:'999'})).error,'not_found');
 assert.equal((await one("select count(*)::int n from clinic_reception.masa_archive_lookup_log where admin_id=$1",[cs])).n,4,'search + 3 opens logged by the kept body (not-found is not)');
 // reception, accountant, GM: unchanged
 for(const u of [rec,fin,mgr]){await as(u);r=await call({action:'open',source:'old',masa_patient_id:'10'});
  assert.equal(r.money_hidden,undefined);assert.equal(Number(r.invoices[0].net),500);assert.equal(Number(r.receipts[0].amount),500);}
 // role gate kept
 await as(des);await assert.rejects(()=>call({action:'open',source:'old',masa_patient_id:'10'}),/أرشيف ماسا لموظفي/);
 await assert.rejects(()=>db.exec("set role authenticated;select public.masa_archive_lookup_before_money_scope('{}'::jsonb)"),/permission denied/);await db.exec('reset role');
 // rollback restores amounts for everyone
 await db.exec(fs.readFileSync('supabase/rollbacks/20261206213100_masa_archive_money_scope.rollback.sql','utf8'));
 await as(cs);r=await call({action:'open',source:'old',masa_patient_id:'10'});assert.equal(Number(r.invoices[0].net),500);
 // The live-rollback test carries the whole migration body verbatim and ends in ROLLBACK (never commits).
 {const L=fs.readFileSync('tests/masa-archive-money-scope-live-rollback.sql','utf8');const body=W.slice(W.indexOf('\nbegin;\n')+1,W.lastIndexOf('\ncommit;')+1);
  assert.ok(body.length>500&&L.includes(body),'live file has the migration body verbatim');assert.ok(/\nrollback;\n$/.test(L));assert.ok(!/^commit;/m.test(L));}
 console.log('masa archive money scope ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1)});
