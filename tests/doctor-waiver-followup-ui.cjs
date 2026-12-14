// 20261214220000 — follow-up of «تنازل الطبيب» on the REAL reception screen (helpers/booking-wizard-harness.cjs: every index.html reception
// script / stylesheet, PGlite, LIVE workspace), real server functions (the live fee_rate, 20261214170000 and this migration). The desk
// «حساب الطبيب» base (finance, not in this harness) is a stand-in with the live signature, WRAPPED by the real migration.
// Rule 9, as the real roles: accountant «ابعت للموافقة» (term) → general manager «موافقة» → the open line of that doctor + service has the
// patient discount (server read back) and shows «تنازل دائم في العقد»; reception sees no «تنازل الطبيب» on it; reception opens the desk
// «حساب الطبيب» → «اتنازل عن أتعابه (1 حالة)» opens: fee 0, what the patient got, how, who; ✕ closes the desk and the window.
// SHOTS=dir writes 1440 / 1024 / 390 (+ static copies for docs/ui-references/tools/layout-check.cjs).
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const prereqs=require('./helpers/line-relief-prereqs.cjs');
const SHOTS=process.env.SHOTS||'';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
  const O={};let C=null;
  const seed=async({db,as,id,cmd,snap,at})=>{await db.exec('reset role');await prereqs(db);
   await db.exec(fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8'));
   await db.exec(`create function public.clinic_reception_doctor_payout(p_action text,p_payload jsonb,p_token uuid default null) returns jsonb language sql security definer set search_path=pg_catalog,public as $f$
     select jsonb_build_object('name','د. منى','state','nothing','paid_today',0,'payouts','[]'::jsonb,'invoices','[]'::jsonb,'held',0,'payable',0) $f$;
    grant execute on function public.clinic_reception_doctor_payout(text,jsonb,uuid) to authenticated;
    create schema if not exists clinic_finance;create function clinic_finance.doctor_dues(p_doctor text,p_from date,p_to date) returns jsonb language sql stable as $f$ select '{}'::jsonb $f$;`);
   await db.exec(fs.readFileSync('supabase/migrations/20261214220000_doctor_waiver_followup.sql','utf8'));
   await db.query("insert into admins(id,role,active,name) values($1,'general_manager',true,'شروق (مدير عام)'),($2,'accountant',true,'محاسب')",[id(4),id(7)]);
   const pro=snap.providers[0];await db.query("update clinic_reception.providers set doctor_key='EMP-DOC' where id=$1",[pro.id]);
   C=(await db.query("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status) values('EMP-DOC','د. منى','SESS','2020-01-01','2030-12-31',40,'active') returning id")).rows[0].id;
   await as(1);await cmd('service',{code:'SESS',name:'جلسة متابعة',department:pro.department,price:800,minutes:15,bom:[]});
   const ag=(await cmd('agreement',{provider_id:pro.id,service_code:'SESS',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-S'})).id;
   await db.exec('reset role');await db.query("update clinic_reception.doctor_agreements set finance_contract_id=$1,status='active' where id=$2",[C,ag]);
   const S=(await db.query("select id from clinic_reception.services where code='SESS'")).rows[0].id;await as(1);
   const b=(await cmd('book',{patient_id:snap.patients[0].id,provider_id:pro.id,service_id:S,starts_at:at('01:10'),payer_kind:'cash',source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
   const v=(await cmd('arrive',{id:b})).id;await db.exec('reset role');O.o1=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v])).rows[0].id;await as(1);};
  const h=await openBooking(browser,{role:'reception',width,height,dpr:1,seed});const {page,errors}=h,M='[data-lr]';
  if(!(await page.evaluate(()=>!!window.SSMPDLineRelief)))await page.addScriptTag({url:'/assets/js/reception/reception-line-relief.js'});
  const who=async(n,role)=>{await h.as(n);await page.evaluate(([id,role])=>{window.SSMPDAuth.currentAdmin={id,role,name:'x'};window.SSMPDRoles.hasRole=(a,r)=>r===role;window.SSMPDRoles.hasAnyRole=(a,l)=>l.indexOf(role)>=0;window.SSMPDRoles.rolesOf=()=>[role];},[h.id(n),role]);};
  const db=async(q,v)=>{await h.db.exec('reset role');return (await h.db.query(q,v)).rows;};
  const open=async tab=>{await page.evaluate(t=>window.SSMPDLineRelief.open(t),tab);await page.waitForSelector(M+' [data-lr-tab]');};
  // accountant requests the permanent waiver (the note says it goes to the patient)
  await who(7,'accountant');await open('terms');await page.locator(M+' [data-lr-tab="terms"]').click();await page.waitForSelector(M+' [data-lr-tform]');
  assert.match(await page.locator(M+' [data-lr-tform] .lr-note').textContent(),/لصالح المريض/);
  await page.selectOption(M+' [data-lr-tform] select[name=contract_id]',C);await page.selectOption(M+' [data-lr-tform] select[name=service_code]','SESS');
  await page.fill(M+' [data-lr-tform] input[name=reason]','الدكتور متنازل عن الجلسات لصالح المريض');await page.locator(M+' [data-lr-tsend]').click();
  await page.waitForFunction(()=>[...document.querySelectorAll('[data-lr] .lr-line')].some(l=>/جلسة متابعة/.test(l.textContent)));
  const T=(await db("select id,status from clinic_finance.doctor_fee_waiver_terms order by created_at desc limit 1"))[0];assert.equal(T.status,'pending');
  assert.equal((await db("select count(*)::int n from clinic_reception.line_reliefs where order_id=$1",[O.o1]))[0].n,0,'nothing before the approval');
  await page.locator(M+' [data-lr-close]').click();
  // general manager approves → the open line gets the patient discount
  await who(4,'general_manager');await open('pending');await page.locator(M+' [data-lr-tab="pending"]').click();await page.waitForSelector(M+' [data-lr-tok="'+T.id+'"]');
  await page.locator(M+' [data-lr-tok="'+T.id+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-tok="'+i+'"]'),T.id);
  const rel=(await db("select * from clinic_reception.line_reliefs where order_id=$1",[O.o1]))[0];assert.equal(rel.confirm_mode,'term');assert.equal(+rel.percent,40);assert.equal(+rel.amount,320);
  assert.equal(+(await db('select discount from clinic_reception.orders where id=$1',[O.o1]))[0].discount,40);
  await page.locator(M+' [data-lr-close]').click();
  // reception: the line shows it, no «تنازل الطبيب» button on it
  await who(3,'reception');await open('lines');const ln=page.locator(M+' [data-lr-line="'+O.o1+'"]');await ln.waitFor();
  assert.match(await ln.textContent(),/تنازل الطبيب 40٪ \(تنازل دائم في العقد\) — اتطبّق/);assert.equal(await ln.locator('[data-lr-waive]').count(),0);
  if(SHOTS){await page.screenshot({path:SHOTS+'/term-line-'+width+'.png'});}
  await page.locator(M+' [data-lr-close]').click();assert.equal(await page.locator(M).count(),0,'✕ closes');
  // reception: the desk «حساب الطبيب» lists it
  await page.evaluate(([w,p,d])=>window.SSMPDDoctorPayout.open(w,p,d),[h.w,h.provider,h.today]);
  const box=page.locator('[data-dp-waived]');await box.waitFor();assert.match(await box.locator('summary').textContent(),/اتنازل عن أتعابه \(1 حالة\)/);
  await box.locator('summary').click();const it=page.locator('[data-dp-waived-case="'+O.o1+'"]');await it.waitFor({state:'visible'});
  const tx=await it.innerText();for(const want of ['اتنازل عن أتعابه','أتعاب الدكتور 0','المريض أخد 320','تنازل دائم في عقد الدكتور','شروق (مدير عام)','لسه ما اتنفذتش'])assert(tx.includes(want),'desk shows '+want+'\n'+tx);
  assert.doesNotMatch(tx,/[٠-٩]/,'digits 0-9');assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
  const calls=h.calls.filter(c=>c.n==='clinic_reception_doctor_payout');assert(calls.some(c=>c.a.p_action==='detail'),'the real wrapper answered «detail»');
  if(SHOTS){await it.scrollIntoViewIfNeeded();await page.screenshot({path:SHOTS+'/desk-waived-'+width+'.png'});fs.writeFileSync(SHOTS+'/desk-waived-'+width+'.html',await snapshotHtml(page));}
  await page.locator('.dp-modal .dp-x').first().click();await page.waitForFunction(()=>!document.querySelector('.dp-modal'));
  assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[],'no page errors');await page.close();}
 console.log('PASS «تنازل الطبيب» follow-up (live, in-shell, real roles): accountant requests the permanent waiver (note: for the patient), GM approves → the open line gets the doctor share as the patient discount (40% = 320), reception sees «تنازل دائم في العقد» and no second waiver button, the desk «حساب الطبيب» lists «اتنازل عن أتعابه» (fee 0, patient got 320, how / who), ✕ closes; digits 0-9; no overflow');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
async function snapshotHtml(page){return page.evaluate(async()=>{let css='';for(const s of document.styleSheets){try{css+=[...s.cssRules].map(r=>r.cssText).join('\n');}catch(_){}}
 const c=document.documentElement.cloneNode(true);c.querySelectorAll('script,link[rel=stylesheet],style').forEach(e=>e.remove());const st=document.createElement('style');st.textContent=css;c.querySelector('head').appendChild(st);
 return '<!doctype html>'+c.outerHTML;});}
