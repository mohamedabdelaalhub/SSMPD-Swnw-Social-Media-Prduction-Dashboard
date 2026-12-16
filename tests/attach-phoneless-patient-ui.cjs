// «ملف أرشيف من غير تليفون» في شاشة الحجز (2026-12-08, main chat 7 — the live dry-run of #1282 hit «null value in column "phone"»).
// Covers mig 20261208140000, assets/js/reception/reception-patient-search.js, assets/js/db.js (receptionCommand), assets/js/patients/patient-actions.js.
// The reception bridge with the REAL patient_attach + the real archive search (search_patients_basic / clinic_reception_directory) and the
// REAL db.js in the page (its client answers through the same server functions), on a LIVE workspace, as a RECEPTION member:
//   SQL: patient_attach on a phoneless archive file without a mobile → «رقم موبايل المريض مطلوب» (hint phone_required), nothing attached;
//        with a mobile → the reception's copy has it, the ARCHIVE file is untouched, the audit says phone_from reception; the same token
//        again → the same answer; a file WITH a phone → the original attach (the payload phone ignored).
//   UI (1280 + 390): «حجز موعد» → archive search → «اختيار نفس الملف» on the phoneless file → the mobile box appears right under the results, in the same step
//        («الملف ده مالوش تليفون …») → a bad number is refused → ✕ «رجوع» closes it → again → the mobile + «كمّل» → the file is chosen
//        and attached with that mobile (reception copy), archive untouched.
const assert=require('node:assert/strict'),fs=require('fs'),{chromium}=require('./helpers/page-playwright.cjs'),scenario=require('./reception-canonical.cjs');
const MIG=fs.readFileSync('supabase/migrations/20261208140000_attach_phoneless_patient.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261208140000_attach_phoneless_patient.rollback.sql','utf8');
const SHOTS=process.env.RECEPTION_QA;
(async()=>{const fixture=await scenario(true),{b,live}=fixture,{call,db,id,owner,key}=b;
 const source=fs.readFileSync('supabase/migrations/202610130002_financial_roles_permissions.sql','utf8');await db.exec('reset role');
 await db.exec(source.slice(source.indexOf('create or replace function public.is_controlled_finance()'),source.indexOf('create or replace function public.finance_module_allowed')));
 await db.exec(source.slice(source.indexOf('create or replace function public.search_patients_basic'),source.indexOf('drop policy if exists "finance restrict select" on public.task_projects')));
 // 20261208130000 (#1282) first — its keep_reception_phone trigger is this file's precondition
 await assert.rejects(()=>db.exec(MIG),/طبّق 20261208130000 الأول/);await db.exec('rollback').catch(()=>{});
 {const m=fs.readFileSync('supabase/migrations/20261208130000_assistant_patient_lookup.sql','utf8');await db.exec(m.slice(m.indexOf('-- an empty phone never replaces'),m.indexOf('-- the mobile the member typed for a file')));}
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 // a RECEPTION member with archive access (as the live reception accounts)
 await b.as(1);await call('clinic_reception_command',[live,'member',{admin_id:id(3),capabilities:['view','book']},key()]);
 await db.exec('reset role');await db.query("update admins set role='reception' where id=$1",[id(3)]);
 const cols=(await db.query("select column_name from information_schema.columns where table_schema='public' and table_name='admins'")).rows.map(r=>r.column_name);
 if(cols.includes('has_archive_access'))await db.query('update admins set has_archive_access=true where id=$1',[id(3)]);
 const noPhone=(await owner("insert into patients(patient_code,full_name,phone) values('P-NOPH','مريض بدون تليفون',null) returning id"))[0].id;
 const withPhone=(await owner("insert into patients(patient_code,full_name,phone) values('P-WPH','مريض عنده تليفون','01055500011') returning id"))[0].id;
 const attach=(p,k=key())=>call('clinic_reception_command',[live,'patient_attach',p,k]);
 await b.as(3);
 // ── SQL as the reception member
 await assert.rejects(()=>attach({patient_id:noPhone}),/رقم موبايل المريض مطلوب — الملف ده مالوش تليفون/);
 assert.equal((await owner('select count(*)::int n from clinic_reception.patients where workspace_id=$1 and patient_id=$2',[live,noPhone]))[0].n,0,'nothing attached without a mobile');
 await assert.rejects(()=>attach({patient_id:noPhone,phone:'123'}),/رقم موبايل المريض مطلوب/);
 const k1=key(),a1=await attach({patient_id:noPhone,phone:'٠١٠٩٩٩٩٩٩٩٠'},k1);
 let R=await owner('select phone from clinic_reception.patients where id=$1',[a1.id]);assert.equal(R[0].phone,'01099999990','the reception copy has the mobile');
 assert.equal((await owner('select phone from patients where id=$1',[noPhone]))[0].phone,null,'the archive file is untouched');
 assert.equal((await owner("select count(*)::int n from clinic_reception.audit where action='patient_attach' and entity_id=$1 and detail->>'phone_from'='reception'",[a1.id]))[0].n,1,'audit');
 await b.as(3);assert.deepEqual(await attach({patient_id:noPhone,phone:'٠١٠٩٩٩٩٩٩٩٠'},k1),a1,'same token → same answer');await assert.rejects(()=>attach({patient_id:noPhone,phone:'01011111112'},k1),/مفتاح إعادة المحاولة مرتبط بطلب آخر/);
 const a2=await attach({patient_id:withPhone,phone:'01011111111'});
 assert.equal((await owner('select phone from clinic_reception.patients where id=$1',[a2.id]))[0].phone,'01055500011','a file with a phone: the original attach, the payload phone ignored');
 await owner('delete from clinic_reception.patients where workspace_id=$1 and patient_id=$2',[live,noPhone]);   // the UI picks it fresh
 // ── UI: the booking screen, REAL db.js
 const browser=await chromium.launch({args:['--no-sandbox']});try{for(const width of [1280,390]){
  const page=await browser.newPage({viewport:{width,height:950},deviceScaleFactor:SHOTS?2:1}),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await b.as(3);await page.exposeFunction('rxCall',call);
  await page.route('https://search.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><main id="root"></main></html>'}));
  await page.goto('https://search.test/');for(const f of ['styles','finance-cash','reception-workspace'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
  // the real db.js: its client sends every rpc to the same server functions
  await page.addScriptTag({content:`window.SSMPD_CONFIG={supabase:{url:'https://x.test',anonKey:'x'}};window.SSMPDAuth={currentAdmin:{id:'${id(3)}',role:'reception'}};window.SSMPDRoles={canSeeTab:()=>true};window.__rpc=[];
   const sub={data:{subscription:{unsubscribe(){}}}},ch={on(){return ch;},subscribe(){return ch;}};
   window.supabase={createClient:()=>({rpc:(n,a)=>{window.__rpc.push([n,JSON.parse(JSON.stringify(a||{}))]);return rxCall(n,Object.values(a||{})).then(d=>({data:d,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));},
    auth:{onAuthStateChange:()=>sub,getSession:async()=>({data:{session:null}}),getUser:async()=>({data:{user:null}})},channel:()=>ch,removeChannel(){},from:()=>({select(){return this;},eq(){return this;},then:r=>r({data:[],error:null})}),functions:{invoke:async()=>({data:null,error:null})},storage:{from:()=>({})}})};`});
  await page.addScriptTag({content:fs.readFileSync('assets/js/db.js','utf8')});
  for(const f of ['reception/reception-patient-search','reception/reception-workspace'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
  await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-guide-skip]');await page.locator('[data-guide-skip]').click();
  await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').click();
  await page.locator('[data-archive-search]').fill('P-NOPH');await page.waitForSelector('[data-archive-pick]',{timeout:8000}).catch(async e=>{throw Error(e.message+' '+await page.locator('body').innerText());});
  assert((await page.locator('[data-archive-results]').innerText()).includes('بدون تليفون'));
  await page.locator('[data-archive-pick]').first().click();await page.waitForSelector('[data-archive-phone]');
  const row=page.locator('[data-archive-phone]');assert.match(await row.innerText(),/مريض بدون تليفون — رقم الملف P-NOPH[\s\S]*الملف ده مالوش تليفون — اكتب رقم موبايل المريض/);
  assert.equal(await page.locator('.rx-modal [name="patient_id"]').inputValue(),'','nothing chosen before the mobile');
  await page.fill('[data-archive-phone-input]','0123');await page.click('[data-archive-phone-go]');await page.waitForFunction(()=>!document.querySelector('.rx-archive-phone-err').hidden);
  assert.match(await page.locator('.rx-archive-phone-err').innerText(),/اكتب رقم موبايل صحيح/);
  await page.click('[data-archive-phone-back]');assert.equal(await page.locator('[data-archive-phone]').count(),0,'✕ رجوع closes the box');
  await page.locator('[data-archive-pick]').first().click();await page.locator('[data-archive-search]').fill('P-NOP');assert.equal(await page.locator('[data-archive-phone]').count(),0,'a new search closes the box');
  await page.locator('[data-archive-search]').fill('P-NOPH');await page.waitForSelector('[data-archive-pick]',{timeout:8000});
  await page.locator('[data-archive-pick]').first().click();await page.fill('[data-archive-phone-input]','01099999990');
  if(SHOTS){await page.locator('[data-archive-phone]').scrollIntoViewIfNeeded();await page.screenshot({path:SHOTS+'/attach-phone-ask-'+width+'.png'});}
  await page.click('[data-archive-phone-go]');await page.waitForFunction(()=>document.querySelector('[data-archive-status]').textContent.includes('تم اختيار'),null,{timeout:8000});
  const selected=await page.locator('.rx-modal [name="patient_id"]').inputValue();assert(selected,'the file is chosen');
  const C=(await owner('select patient_id,phone from clinic_reception.patients where id=$1',[selected]))[0];assert.deepEqual([C.patient_id,C.phone],[noPhone,'01099999990'],'attached with the typed mobile (reception copy)');
  assert.equal((await owner('select phone from patients where id=$1',[noPhone]))[0].phone,null,'archive untouched');
  const sent=await page.evaluate(()=>window.__rpc.filter(x=>x[0]==='clinic_reception_command'&&x[1].p_action==='patient_attach').map(x=>x[1].p_payload));
  assert.deepEqual(sent.at(-1),{patient_id:noPhone,phone:'01099999990'},'db.js sends the mobile with patient_attach');
  if(SHOTS)await page.screenshot({path:SHOTS+'/attach-phone-chosen-'+width+'.png'});
  assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
  assert.deepEqual(errors,[]);await page.close();
  await owner('delete from clinic_reception.patients where workspace_id=$1 and patient_id=$2',[live,noPhone]);}
 }finally{await browser.close();}
 // rollback: back to the original attach (the NOT NULL error again, as before)
 await db.exec('reset role');await db.exec(RB);await b.as(3);await assert.rejects(()=>attach({patient_id:noPhone,phone:'01099999990'}),/phone|null value/);
 await fixture.close?.();console.log('PASS phoneless archive file (reception member, live workspace, real patient_attach + archive search + db.js, 1280/390): no mobile → phone_required, nothing attached; the mobile → reception copy only, archive untouched, audit, idempotent per token; a file with a phone = the original attach; the booking screen asks the mobile in the same row (bad number refused, ✕ رجوع), then chooses + attaches; rollback restores the original.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
