// «المفروض انه بيفهم يعني» (owner report 2026-12-08, Mazen's screen 8:25 pm on live): the assistant had a booking ready with
// «⚠ الدكتور مش موجود في الميعاد ده — أقرب ميعاد فاضي …» + the time buttons; Mazen typed «مازن جي من فيزيتا شامل» and got the general
// help text — the open booking was forgotten. Covers assets/js/reception/reception-assistant.js (an open request keeps what is typed
// next) + supabase/functions/reception-assistant/logic.ts (withDraft, «فيزيتا شامل», the prompt rules). Playwright on the real
// reception page (helpers/booking-wizard-harness.cjs): RECEPTION user, LIVE workspace, real server functions (20261207700000 +
// 20261208100000), the REAL logic.ts in the page, applied as index.ts does (withDraft then propose); only the model's field reading is a
// fixed table per sentence. The exact sequence:
//   1) a booking at a time the doctor is not there → the warning + the time buttons + «اختار الميعاد من الزراير — أو اكتب …»
//   2) «مازن جي من فيزيتا شامل» → the SAME booking (sent with its kind), source «فيزيتا», «الخصم: فيزيتا شامل 40% — برسالة فيزيتا»,
//      the time buttons again — never «أقدر أساعدك…», no manual steps
//   3) a follow-up the model cannot place (intent unknown) → still that booking (withDraft), never the general text
//   4) a time button → «الصق رسالة فيزيتا (SMS) هنا» in the input line; a non-Shamel SMS → the screen's words; the right SMS (kept in
//      the page, never sent to the model) → «نفّذ» → booked, source vezeeta + the 40% «فيزيتا شامل» discount with its proof (one tap)
//   5) nothing open → a sentence with no request → the general text (only then)          1280 + 390, shots.
const assert=require('node:assert/strict'),fs=require('fs'),ts=require('typescript'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking,cairoDay}=require('./helpers/booking-wizard-harness.cjs');
const BASE=fs.readFileSync('supabase/migrations/20261207700000_reception_assistant_pending.sql','utf8'),MIGA=fs.readFileSync('supabase/migrations/20261208100000_assistant_cancel_reschedule.sql','utf8');
const LOGIC=ts.transpileModule(fs.readFileSync('supabase/functions/reception-assistant/logic.ts','utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
const SHOTS=process.env.RECEPTION_QA,tomorrow=cairoDay(new Date(Date.now()+86400000));
const GENERAL=/أقدر أساعدك في حجز ميعاد/;
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,capabilities:['view','book','execute'],seed:async({db,cmd,at,snap})=>{await db.exec('reset role');await db.exec("update clinic_reception.patients set phone='01000'||lpad((abs(hashtext(id::text))%1000000)::text,6,'0') where btrim(phone)=''");
   await db.exec("do $$ begin if to_regprocedure('public.has_role(text)') is null then execute $f$create function public.has_role(p text) returns boolean language sql stable as 'select p in (''super_admin'',''general_manager'') and public.my_admin_id()=''61000000-0000-4000-8000-000000000001'''$f$; end if; end $$;");
   await db.exec("do $$ begin if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role; end if; end $$;");await db.exec(BASE);await db.exec(MIGA);
   // «فيزيتا شامل» = the Vezeeta SMS, as live (the same chain as tests/vezeeta-sms-only-ui.cjs)
   const M=f=>db.exec(fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
   await M('20261123130000_visit_discount_all_services');await db.exec("alter table clinic_reception.services add column if not exists pricing_evidence jsonb");
   await M('20261123200000_offer_no_other_discount');
   await db.exec("alter table public.patients add column if not exists phone text; create schema if not exists clinic_people; create table if not exists clinic_people.people(id uuid primary key default gen_random_uuid(),code text not null,full_name text not null,phone text not null default '',status text not null default 'active',end_date date);");
   await M('20261126170000_staff_discount');await M('20261126190000_vezeeta_sms_proof');await M('20261203100000_vezeeta_sms_only');
   const pro=snap.providers[0].id,T=(d,t)=>new Date(Date.parse(at(t))+d*86400000).toISOString();
   await cmd('availability',{provider_id:pro,starts_at:T(1,'09:00'),ends_at:T(1,'21:00')});await cmd('availability',{provider_id:pro,starts_at:T(2,'09:00'),ends_at:T(2,'21:00')});}});   // 9 am – 9 pm: «11 بالليل» is outside → the nearest free times are the next day
 const {page,errors,db,w,snap}=h,P='[data-rxa-panel]';await page.addScriptTag({url:'/assets/js/reception/reception-vezeeta-paste.js'});const _u=0,pat=snap.patients[0],prov=snap.providers[0],svc=snap.services.find(s=>s.department===prov.department);
 const ex=o=>({intent:'book',patient_name:null,patient_phone:null,patient_file:pat.file_no,doctor:prov.name,department:null,service:svc.name,day:tomorrow,time:'23:00',source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,refund_from:null,paid_by_name:null,fee_on:null,reference:null,vezeeta_inclusive:null,...o});
 const REQ='احجز لمريض تجربة 1 كشف مع '+prov.name+' بكرة الساعة 11 بالليل',ADD='مازن جي من فيزيتا شامل',OK='تمام كده',HI='مازن ازيك';
 const EX={[REQ]:ex({}),[REQ+' — '+ADD]:ex({source:'فيزيتا',vezeeta_inclusive:true}),
  [REQ+' — '+ADD+' — '+OK]:ex({intent:'unknown',source:'فيزيتا',vezeeta_inclusive:true}),   // the model could not place «تمام كده»
  [HI]:{intent:'unknown',patient_name:null,patient_phone:null,patient_file:null,doctor:null,department:null,service:null,day:null,time:null,source:null,payment_method:null,amount_said:null,old_day:null,old_time:null,reason:null,error_kind:null,refund_from:null,paid_by_name:null,fee_on:null,reference:null,vezeeta_inclusive:null}};
 await page.evaluate(({LOGIC,EX,w})=>{const m={exports:{}};new Function('module','exports',LOGIC)(m,m.exports);const L=m.exports;
  window.__asked=[];window.__drafts=[];
  const rpc=(n,a)=>window.rxRpc(n,a).then(data=>({data,error:null}),e=>({data:null,error:{message:String(e&&e.message||e)}}));
  window.SSMPDDb=Object.assign(window.SSMPDDb||{},{receptionWorkspaces:async()=>[{id:w,mode:'live'}],client:{rpc,functions:{invoke:async(name,{body})=>{
   window.__asked.push(body.message);window.__drafts.push(body.draft_intent||null);
   // a time button sends «<the request> — يوم YYYY-MM-DD الساعة HH:MM»: the model reads that day + time, the rest stays the request
   const tb=/^(.*) — يوم (\d{4}-\d{2}-\d{2}) الساعة (\d{2}:\d{2})$/.exec(body.message);
   if(tb&&EX[tb[1]])EX[body.message]=Object.assign({},EX[tb[1]],{intent:'book',day:tb[2],time:tb[3]});
   if(!EX[body.message])throw new Error('no reading for: '+body.message);
   const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
   const snap=(await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:new Date(Date.now()+5*864e5).toISOString().slice(0,10)})).data;
   const can=(await rpc('clinic_reception_assistant',{p_workspace:w,p_action:'can',p_payload:{}})).data;
   const ex=L.withDraft(Object.assign({},EX[body.message]),body.draft_intent);   // as index.ts
   return {data:L.propose(ex,snap,{},window.SSMPDAuth.currentAdmin.id,new Date(),can),error:null};}}}});
  const tab=document.createElement('button');tab.className='tab-btn active';tab.setAttribute('data-tab','reception_services');tab.hidden=true;document.body.appendChild(tab);},{LOGIC,EX,w});
 const q=async(sql,v)=>{await db.exec('reset role');return (await db.query(sql,v)).rows;};
 const shot=async n=>{if(SHOTS){await page.evaluate(()=>{const l=document.querySelector('[data-rxa-log]');l.scrollTop=l.scrollHeight;});await page.screenshot({path:SHOTS+'/draft-'+n+'-'+width+'.png'});}};
 const type=async t=>{const n=await page.locator('.rxa-bot').count();await page.fill('[data-rxa-input]',t);await page.press('[data-rxa-input]','Enter');
  await page.waitForFunction(n=>document.querySelectorAll('.rxa-bot').length>n&&!/بجهّز التفاصيل/.test([...document.querySelectorAll('.rxa-bot')].pop().textContent),n,{timeout:15000});};
 const last=()=>page.locator('.rxa-bot').last().textContent();
 await page.waitForTimeout(500);await page.click('[data-rxa-fab]');await page.waitForSelector(P,{state:'visible'});await page.waitForFunction(()=>/مثلاً/.test(document.querySelector('[data-rxa-log]').textContent));
 // 1) the booking at a time the doctor is not there → the warning + the time buttons + the hint
 await type(REQ);let t1=await last();
 assert.match(t1,/مش موجود في الميعاد ده — أقرب ميعاد فاضي/,'1: the warning');
 const alts1=await page.locator('.rxa-bot:last-of-type [data-rxa-alt]').count();assert(alts1>=1,'1: the time buttons');
 assert.match(t1,/اختار الميعاد من الزراير — أو اكتب ميعاد تاني/,'1: the hint to use them');
 await shot('1-time-buttons');
 // 2) the owner's sentence → the SAME booking, source فيزيتا, «فيزيتا شامل» explained, never the general text
 await type(ADD);let t2=await last();
 assert.equal((await page.evaluate(()=>window.__asked)).pop(),REQ+' — '+ADD,'2: sent as the same request');
 assert.equal((await page.evaluate(()=>window.__drafts)).pop(),'book','2: with its kind');
 assert(!GENERAL.test(t2),'2: never the general help text: '+t2);
 assert.match(t2,/المصدر: فيزيتا/,'2: the source is فيزيتا');
 assert.match(t2,/الخصم: فيزيتا شامل \u206640%\u2069/,'2: «شامل» = the 40% «فيزيتا شامل» discount');
 assert(!/تعديل الحجز|ما بيتسجّلش من هنا/.test(t2),'2: no manual steps — the assistant records it (owner: «خليه يعمله»)');
 assert(!/مازن/.test(await page.locator('.rxa-bot:last-of-type ul').textContent()),'2: «مازن» is not the patient');
 assert(await page.locator('.rxa-bot:last-of-type [data-rxa-alt]').count()>=1,'2: the time buttons again');
 await shot('2-vezeeta');
 // 3) a follow-up the model could not place → still that booking
 await type(OK);let t3=await last();
 assert.equal((await page.evaluate(()=>window.__drafts)).pop(),'book');
 assert(!GENERAL.test(t3),'3: never the general text when a request is open');assert.match(t3,/المصدر: فيزيتا/);
 // 4) a time button → the SMS is asked in the input line (nothing booked yet); a wrong SMS → the screen's words; the right one → «نفّذ»
 //    → booked + the «فيزيتا شامل» discount in the same tap (the SMS never goes to the model)
 const n0=+(await q("select count(*) n from clinic_reception.assistant_actions where kind='book'"))[0].n;
 await page.locator('.rxa-bot:last-of-type [data-rxa-alt]').first().click();
 await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-ask-sms]',{timeout:15000});
 assert.equal(await page.getAttribute('[data-rxa-input]','placeholder'),'الصق رسالة فيزيتا (SMS) هنا','4: the SMS is asked in the input line');
 assert.equal(await page.locator('.rxa-bot:last-of-type [data-rxa-do]').count(),0,'4: no «نفّذ» before the SMS');
 assert.equal(+(await q("select count(*) n from clinic_reception.assistant_actions where kind='book'"))[0].n,n0,'4: nothing held before the SMS');
 await shot('3-ask-sms');
 const asked0=(await page.evaluate(()=>window.__asked)).length;
 const ph=(await q('select phone from clinic_reception.patients where id=$1',[pat.id]))[0].phone,dd=tomorrow.split('-').reverse().join('/');
 await page.fill('[data-rxa-input]','Dear Doctor Test Doctor, You received a new booking Test Patient - '+ph+' '+dd+' - Hadayek El-Ahram');await page.press('[data-rxa-input]','Enter');
 await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-sms-err]');
 assert.match(await last(),/الرسالة دي مش «فيزيتا شامل» — رسالة الشامل فيها كلمة Shamel/,'4: a message that is not Shamel → the screen\'s words');
 await page.fill('[data-rxa-input]','Dear Doctor Test Doctor, You received a new Shamel booking Test Patient - '+ph+' '+dd+' - Hadayek El-Ahram');await page.press('[data-rxa-input]','Enter');
 await page.waitForSelector('.rxa-bot:last-of-type [data-rxa-do]',{timeout:15000});
 assert.match(await last(),/الخصم: فيزيتا شامل \u206640%\u2069 — ✓ رسالة فيزيتا/,'4: the SMS is accepted');
 assert.equal((await page.evaluate(()=>window.__asked)).length,asked0,'4: the SMS was NOT sent to the model');
 assert(!(await page.locator('[data-rxa-log] .rxa-me').last().textContent()).includes(ph),'4: the chat shows «رسالة فيزيتا (SMS)», not the patient\'s number');
 await shot('4-sms-ok');
 await page.locator('.rxa-bot:last-of-type [data-rxa-do]').click();
 await page.waitForFunction(()=>[...document.querySelectorAll('.rxa-done:not(.off)')].some(x=>/حجز مؤكد/.test(x.textContent)),null,{timeout:20000});
 const B=(await q("select a.status,a.source,a.patient_id from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id where x.kind='book' order by x.created_at desc limit 1"))[0];
 assert.equal(+(await q("select count(*) n from clinic_reception.assistant_actions where kind='book'"))[0].n,n0+1,'4: one booking');
 assert.deepEqual([B.status,B.source,B.patient_id],['booked','vezeeta',pat.id],'4: booked, source فيزيتا');
 const D=(await q("select a.discount_kind,a.discount_percent,a.discount_proof_text,a.discount_proof_by is not null by_set from clinic_reception.appointments a join clinic_reception.assistant_actions x on x.appointment_id=a.id where x.kind='book' order by x.created_at desc limit 1"))[0];
 assert.deepEqual([D.discount_kind,+D.discount_percent,/Shamel/.test(D.discount_proof_text||''),D.by_set],['vezeeta',40,true,true],'4: the «فيزيتا شامل» 40% discount with the SMS, in the same «نفّذ»');
 await shot('3-booked');
 // 5) nothing open → no request in the sentence → the general text (only now)
 await type(HI);assert.equal((await page.evaluate(()=>window.__drafts)).pop(),null,'5: no request open');assert.match(await last(),GENERAL,'5: the general text when nothing is open');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors.filter(e=>!/ResizeObserver/.test(e)),[]);await page.close();await db.close();}
 console.log('PASS assistant keeps an open request (reception user, live workspace, real server functions + logic.ts, 1280/390): the time buttons + hint; «مازن جي من فيزيتا شامل» → the SAME booking (kind sent), source فيزيتا + «فيزيتا شامل 40%», never the general text, no manual steps; an unplaced follow-up stays the booking; a time button → «الصق رسالة فيزيتا (SMS) هنا» (a non-Shamel SMS → the screen\'s words; the SMS never sent to the model) → «نفّذ» → booked, source vezeeta + the 40% discount with its proof; the general text only with nothing open.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
