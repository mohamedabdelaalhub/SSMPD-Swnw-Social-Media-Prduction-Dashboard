// 20261215160000 — «تنازل الطبيب» rule (a) STACKING on the REAL reception screen (helpers/booking-wizard-harness.cjs: every index.html
// reception script / stylesheet, PGlite, LIVE workspace), real server functions (the live fee_rate, 20261214170000, 20261214220000, the offer
// guard 20261123200000, 20261215150000 and this migration). Rule 9, as the real roles: on a line that already has a normal 10% discount
// reception sees «تنازل الطبيب» (and no «خصم استثنائي» — مفيش خصمين), sends it → pending on the server; the doctor «أكّد التنازل» from his
// own account → the line discount = 10 + the doctor's share (40% of the LINE price, server read back), fee rate 0; ✕ closes.
// SHOTS=dir writes 1440 / 1024 / 390.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const prereqs=require('./helpers/line-relief-prereqs.cjs');
const SHOTS=process.env.SHOTS||'';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
  const O={};let C=null;
  const seed=async({db,as,id,cmd,snap,at})=>{await db.exec('reset role');await prereqs(db);
   await db.exec(fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8'));
   if(!(await db.query("select to_regprocedure('clinic_reception.offer_order_discount_zero()') p")).rows[0].p){
    const t=fs.readFileSync('supabase/migrations/20261123200000_offer_no_other_discount.sql','utf8'),i=t.indexOf('create function clinic_reception.offer_order_discount_zero()'),j=t.indexOf('for each row execute function clinic_reception.offer_order_discount_zero();',i);
    await db.exec(t.slice(i,j)+'for each row execute function clinic_reception.offer_order_discount_zero();');}
   await db.exec(`create function public.clinic_reception_doctor_payout(p_action text,p_payload jsonb,p_token uuid default null) returns jsonb language sql security definer set search_path=pg_catalog,public as $f$ select '{}'::jsonb $f$;
    grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;
    create function clinic_finance.doctor_dues(p_doctor text,p_from date,p_to date) returns jsonb language sql stable as $f$ select '{}'::jsonb $f$;`);
   await db.exec(fs.readFileSync('supabase/migrations/20261214220000_doctor_waiver_followup.sql','utf8'));
   await db.exec(fs.readFileSync('supabase/migrations/20261215150000_doctor_waiver_rules_a.sql','utf8'));
   await db.exec(fs.readFileSync('supabase/migrations/20261215160000_doctor_waiver_stacking.sql','utf8'));
   await db.query("insert into admins(id,role,active,name) values($1,'sono_doctor',true,'د. منى')",[id(6)]);
   const pro=snap.providers[0];await db.query("update clinic_reception.providers set doctor_key='EMP-DOC' where id=$1",[pro.id]);await db.query("insert into clinic_people.people(admin_id,doctor_key) values($1,'EMP-DOC')",[id(6)]);
   C=(await db.query("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status) values('EMP-DOC','د. منى','OFRS','2020-01-01','2030-12-31',40,'active') returning id")).rows[0].id;
   await as(1);await cmd('service',{code:'OFRS',name:'جلسة متابعة',department:pro.department,price:1000,minutes:15,bom:[]});
   const ag=(await cmd('agreement',{provider_id:pro.id,service_code:'OFRS',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-O'})).id;
   await db.exec('reset role');await db.query("update clinic_reception.doctor_agreements set finance_contract_id=$1,status='active' where id=$2",[C,ag]);
   const S=(await db.query("select id from clinic_reception.services where code='OFRS'")).rows[0].id;const pats=snap.patients.map(p=>p.id);
   for(const [i,k,payer] of [[0,'o1',false]]){await as(1);
    const b=(await cmd('book',{patient_id:pats[i%pats.length],provider_id:pro.id,service_id:S,starts_at:at(String(1+i).padStart(2,'0')+':10'),payer_kind:'cash',source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
    if(payer){await db.exec('reset role');await db.query("update clinic_reception.appointments set payer_kind='contract' where id=$1",[b]);await as(1);}
    const v=(await cmd('arrive',{id:b})).id;await db.exec('reset role');O[k]=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v])).rows[0].id;
    await db.query('update clinic_reception.orders set discount=10 where id=$1',[O[k]]);}   // a normal (centre) discount already on the line
   await as(1);};
  const h=await openBooking(browser,{role:'reception',width,height,dpr:1,seed});const {page,errors}=h,M='[data-lr]';
  if(!(await page.evaluate(()=>!!window.SSMPDLineRelief)))await page.addScriptTag({url:'/assets/js/reception/reception-line-relief.js'});
  const who=async(n,role)=>{await h.as(n);await page.evaluate(([id,role])=>{window.SSMPDAuth.currentAdmin={id,role,name:'x'};window.SSMPDRoles.hasRole=(a,r)=>r===role;window.SSMPDRoles.hasAnyRole=(a,l)=>l.indexOf(role)>=0;window.SSMPDRoles.rolesOf=()=>[role];},[h.id(n),role]);};
  const db=async(q,v)=>{await h.db.exec('reset role');return (await h.db.query(q,v)).rows;};
  const rel=async(o,k)=>(await db("select * from clinic_reception.line_reliefs where order_id=$1 and kind=$2 order by created_at desc limit 1",[o,k]))[0];
  const open=async tab=>{await page.evaluate(t=>window.SSMPDLineRelief.open(t),tab);await page.waitForSelector(M+' [data-lr-tab]');};
  // ================= reception: the line with a normal discount =================
  await who(3,'reception');await open('lines');const l1=page.locator(M+' [data-lr-line="'+O.o1+'"]');await l1.waitFor();
  assert.equal(await l1.locator('[data-lr-disc]').count(),0,'another discount: no «خصم استثنائي» (مفيش خصمين)');assert.equal(await l1.locator('[data-lr-waive]').count(),1,'another discount: «تنازل الطبيب» shown (rule a)');
  assert.doesNotMatch(await l1.textContent(),/خصم تاني/,'no refusal text next to a working button');
  if(SHOTS){await page.screenshot({path:SHOTS+'/stacked-line-'+width+'.png'});}
  await l1.locator('[data-lr-waive]').click();await page.waitForSelector(M+' [data-lr-form="waiver"]');
  await page.fill(M+' [data-lr-form="waiver"] input[name=reason]','الدكتور متنازل لصالح المريض');await page.locator(M+' [data-lr-send]').click();
  await page.waitForFunction(o=>!document.querySelector('[data-lr] [data-lr-waive="'+o+'"]'),O.o1);
  let r=await rel(O.o1,'waiver');assert.equal(r.status,'pending');
  await page.locator(M+' [data-lr-close]').click();assert.equal(await page.locator(M).count(),0,'✕ closes');
  // ================= the doctor confirms from his own account =================
  await who(6,'sono_doctor');await open('pending');await page.locator(M+' [data-lr-tab="pending"]').click();await page.waitForSelector(M+' [data-lr-ok="'+r.id+'"]');
  assert.match(await page.locator(M+' [data-lr-ok="'+r.id+'"]').textContent(),/أكّد التنازل/);
  await page.locator(M+' [data-lr-ok="'+r.id+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-ok="'+i+'"]'),r.id);
  r=await rel(O.o1,'waiver');assert.equal(r.status,'approved');assert.equal(r.confirm_mode,'doctor');assert.equal(+r.percent,40);assert.equal(+r.amount,400,'share on the line price 1000, not on the net after the other discount');
  assert.equal(+(await db('select discount from clinic_reception.orders where id=$1',[O.o1]))[0].discount,50,'10 (centre) + 40 (doctor)');
  assert.equal(+(await db('select clinic_reception.fee_rate($1,$2,40) r',[O.o1,C]))[0].r,0,'fee 0 after the doctor confirms');
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
  await page.locator(M+' [data-lr-close]').click();assert.equal(await page.locator(M).count(),0,'✕ closes');
  assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[],'no page errors');await page.close();}
 console.log('PASS «تنازل الطبيب» stacking (live, in-shell, real roles): a line with a normal 10% discount shows «تنازل الطبيب» only → reception sends → the doctor «أكّد التنازل» → discount 10 + 40 = 50 (share 400 on the line price), fee 0; ✕ closes; no overflow');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
