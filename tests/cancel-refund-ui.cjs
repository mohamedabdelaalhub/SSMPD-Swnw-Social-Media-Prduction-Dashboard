// ci:fast
// «إلغاء واسترداد» (owner 2026-12-21 «موافق على التصورين، ابدأ البناء», mig 20261222110000): the REAL reception screen and the REAL
// «تشغيل اليوم» board in Chromium, signed in as RECEPTION in a LIVE workspace, 1440 and 390. The new RPC is answered by a small stand-in
// with the same shapes the server returns (the server itself: tests/cancel-refund-sql.cjs and tests/cancel-refund-live-rollback.sql).
//   • the button shows only on an arrived visit the server allows; never when the server says no or the function is not there;
//   • every button is clicked: services, «اختار كل اللي ما اتعملش», the money ways, reasons, the red button, «رجوع», ✕, «إزاي؟»,
//     «اكتب رقم العملية», «إلغاء عملية» / «رد عملية», «تم، الفلوس رجعت», «خلّيها رصيد بدل كده»;
//   • Visa: nothing is marked paid before the new number; performed: «ابعت الطلب», status on the card; the refused reason shows;
//   • rule 10 (✕), rule 8 (0-9 digits), nothing sideways, the long text only behind the link.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.SHOTS||'';if(SHOTS)fs.mkdirSync(SHOTS,{recursive:true});
const BOARD=['today-operations','today-operations-consistency','today-operations-display','today-operations-unified','today-operations-finalize','today-operations-queue'];
function fake(arg){
 const S=window.__cr={calls:[],items:[],allowed:true,missing:false,ap:arg.ap,visit:arg.visit,no:arg.no,services:[],ways:[],pay:'pos',fail:null};
 const svc=(id,name,state,amount,paid,why,pk)=>({order_id:id,invoice_id:null,name,state,why:why||null,amount,paid,package:!!pk});
 S.svc=svc;
 S.quote=ids=>{const L=S.services.filter(s=>ids.includes(s.order_id)),perf=L.some(s=>s.state==='performed'),amount=L.reduce((a,s)=>a+s.paid,0);
  return {ok:true,why:null,performed:perf,direct:!!S.direct&&perf&&!amount,payer_amount:S.direct||0,amount,options:amount?[{settle:'credit',ok:true,why:null}].concat(S.ways):[],closes_visit:true,other_money:false,keeps_for_rest:0,hold_return:0,hold_stays:0};};
 const base=window.SSMPDDb.client.rpc;
 window.SSMPDDb.client.rpc=(n,a)=>{
  if(n==='clinic_reception_journey_hub_snapshot')return Promise.resolve({data:arg.snap,error:null});
  if(n!=='clinic_reception_cancel_refund')return base(n,a);
  a=JSON.parse(JSON.stringify(a));S.calls.push(a);const p=a.p_payload,ok=d=>Promise.resolve({data:JSON.parse(JSON.stringify(d)),error:null}),no=(m,h)=>Promise.resolve({data:null,error:{message:m,hint:h}});
  if(S.missing)return no('Could not find the function');
  if(a.p_action==='board')return ok({can:S.allowed,rows:S.allowed?p.appointment_ids.filter(x=>x===S.ap||x===S.no).map(x=>({appointment_id:x,visit_id:S.visit,can:x===S.ap,items:x===S.ap?S.items:[]})):[]});
  if(a.p_action==='context')return ok({visit_id:S.visit,appointment_id:S.ap,patient_id:'p',visit_status:'open',services:S.services,credit:0,shift_id:'s',hold:0,hold_mine:0,quote:p.order_ids&&p.order_ids.length?S.quote(p.order_ids):null});
  if(a.p_action==='submit'){if(S.fail){const f=S.fail;S.fail=null;return no(f[0],f[1]);}const q=S.quote(p.order_ids),r={id:'cr-'+(S.items.length+1),visit_id:S.visit,appointment_id:S.ap,performed:q.performed,settle:p.settle,amount:q.amount,reason_code:p.reason_code,at:arg.at,done_at:null,note:null,over_cap:false,pay_day:arg.at,hold_returned:0,visit_closed:true,
    services:S.services.filter(s=>p.order_ids.includes(s.order_id)).map(s=>s.name).join('، ')};
   r.direct=q.direct;r.status=q.performed&&!q.direct?'waiting_approval':q.amount>0&&!['credit','cash'].includes(p.settle)?'awaiting_machine':'done';if(r.status==='done')r.done_at=arg.at;S.items=[r].concat(S.items);return ok(r);}
  const x=S.items.find(i=>i.id===p.id);if(a.p_action==='take'){if(S.fail){const f=S.fail;S.fail=null;return no(f[0],f[1]);}delete x.can_take;x.payer='زميل تجربة';x.payer_me=true;return ok(x);}x.status=a.p_action==='finish'?'done':'kept_credit';x.done_at=arg.at;return ok(x);};
}
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{for(const width of [1440,390]){
 let ap,visit,no;
 const T=await openBooking(browser,{width,height:950,dpr:SHOTS?2:1,seed:async({db,cmd,as,id,at,snap,today})=>{
  const service=snap.services.find(s=>s.code==='CONSULT').id,provider=snap.providers[0].id,[p1,p2]=snap.patients.map(p=>p.id);
  await db.exec('reset role');await db.query("update clinic_reception.patients set name='مريض تجربة' where id=$1",[p1]);await db.query("update clinic_reception.patients set name='مريض تجربة 2' where id=$1",[p2]);await as(1);
  ap=(await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at('20:00')})).id;no=(await cmd('book',{patient_id:p2,provider_id:provider,service_id:service,starts_at:at('20:30')})).id;
  await as(3);visit=(await cmd('arrive',{id:ap})).id;await cmd('arrive',{id:no});}});
 const {page,errors,today,at}=T;
 for(const f of ['lazy-load.js','money.js'])if(fs.existsSync('assets/js/'+f))await page.addScriptTag({url:'/assets/js/'+f});
 const card=(id,q)=>({id,patient_id:'p',patient_name:'مريض تجربة',file_no:'F-1',provider_id:'d1',provider_name:'د. تجربة',department:'جلدية',service_name:'كشف',starts_at:at('20:00'),queue_status:q,priority:0,wait_minutes:5,can_view_finance:true,patient_due:0,patient_payable_total:300,patient_paid:0,due_invoices:[],visit_id:id===ap?visit:null});
 await page.evaluate(fake,{ap,visit,no,at:at('12:30'),snap:{day:today,settings:{},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[card(ap,'waiting'),card(no,'expected')]}});
 await page.evaluate(()=>{window.__toasts=[];window.SSMPDToast={show:(m,k)=>window.__toasts.push([m,k])};});
 await page.addStyleTag({content:'.rxa-fab{display:none!important}'}); // the floating assistant (not under test) lies on the last evening rows
 await page.addScriptTag({url:'/assets/js/dashboard-help.js'});await page.evaluate(()=>{window.__help=[];const H=window.SSMPDDashboardHelp;window.SSMPDDashboardHelp={open:id=>{window.__help.push(id);}};});
 const set=(services,ways)=>page.evaluate(([s,w])=>{const S=window.__cr;S.items=[];S.services=s.map(x=>S.svc(...x));S.ways=w;S.calls=[];},[services,ways||[]]);
 const calls=a=>page.evaluate(a=>window.__cr.calls.filter(c=>c.p_action===a),a),toast=async()=>(await page.evaluate(()=>window.__toasts.at(-1)||[]))[0];
 const show=async()=>{await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section],.rx-tl-week');const skip=page.locator('[data-guide-skip]');if(await skip.count())await skip.click();if(!(await page.locator('.rx-tl-week').count()))await page.locator('[data-rx-section="appointments"]').click();await page.waitForSelector('.rx-tl-week');
  const c=page.locator(`[data-tl-card="${ap}"]`);if(await c.isHidden())await page.locator(`[data-tl-open="${ap}"]`).click();await c.waitFor();return c;};
 const sheet=page.locator('[data-cr-sheet]'),go=sheet.locator('[data-cr-go]'),line=sheet.locator('[data-cr-line]');
 const fits=async w=>{const o=await page.evaluate(()=>{const W=document.documentElement.clientWidth,m=document.querySelector('.cxr-modal');return {doc:document.documentElement.scrollWidth-W,bad:[...document.querySelectorAll('.cxr-modal *,.rx-cr-status *,.rx-cr-btn')].filter(e=>e.getClientRects().length&&(e.getBoundingClientRect().left<-1||e.getBoundingClientRect().right>W+1||(m&&m.contains(e)&&e.scrollWidth>e.clientWidth+2&&getComputedStyle(e).display!=='inline'&&e.tagName!=='INPUT'))).map(e=>e.className+':'+e.textContent.slice(0,30)),small:m?[...m.querySelectorAll('button')].filter(e=>e.getClientRects().length&&e.getBoundingClientRect().height<39.5).map(e=>e.textContent):[]};});
  assert(o.doc<=1&&!o.bad.length,w+' '+width+': '+JSON.stringify(o));assert.deepEqual(o.small,[],w+': touch size');};
 const shot=async n=>{if(SHOTS){await page.evaluate(()=>document.activeElement&&document.activeElement.blur());const sc=page.locator(`[data-tl-card="${ap}"]`).first();if(!(await sheet.count())&&await sc.isVisible()&&!n.startsWith('8'))await sc.evaluate(e=>e.scrollIntoView({block:'center'}));await page.waitForTimeout(350);await page.screenshot({path:path.join(SHOTS,n+'-'+width+'.png')});}};
 const digits=async()=>assert(!/[٠-٩]/.test(await sheet.innerText()),'digits 0-9');

 /* 1. server says no / function not there → no button */
 await page.evaluate(()=>{window.__cr.allowed=false;});let c=await show();await page.waitForFunction(()=>window.__cr.calls.length>0);await page.waitForTimeout(100);assert.equal(await c.locator('[data-cr-open]').isVisible(),false,'not allowed: hidden');
 await page.evaluate(()=>{window.__cr.allowed=true;window.__cr.missing=true;});c=await show();await page.waitForTimeout(150);assert.equal(await c.locator('[data-cr-open]').isVisible(),false,'migration not applied: hidden');
 await page.evaluate(()=>{window.__cr.missing=false;});
 const btn=()=>page.locator(`[data-tl-card="${ap}"] [data-cr-open]`);
 const fresh=async()=>{await page.evaluate(()=>SSMPDCancelRefund.scan(document,true));await btn().waitFor();};

 /* 2. nothing paid: one question, cancelled now */
 await set([['o1','كشف جلدية','free',300,0]]);await fresh();assert.equal(await page.locator(`[data-tl-card="${no}"] [data-cr-open]`).isVisible(),false,'the other card: the server said no');
 await fits('card');await shot('1-card');await btn().click();await line.waitFor();
 assert.match(await sheet.locator('h2').innerText(),/^إلغاء واسترداد — مريض تجربة$/);assert.equal(await sheet.locator('[data-cr-way]').count(),0,'nothing paid → no money question');assert.match(await line.innerText(),/^هتتلغي دلوقتي\.$/);
 assert.equal(await go.isDisabled(),true,'a reason is required');await digits();
 await sheet.locator('header [data-cr-close]').click();assert.equal(await sheet.count(),0,'✕ closes');
 await btn().click();await line.waitFor();await sheet.locator('footer [data-cr-close]').click();assert.equal(await sheet.count(),0,'«رجوع» closes');
 await btn().click();await line.waitFor();await page.keyboard.press('Escape');assert.equal(await sheet.count(),0,'Esc closes');
 await btn().click();await line.waitFor();await sheet.locator('[data-cr-help="cancel-refund"]').click();assert.deepEqual(await page.evaluate(()=>window.__help),['cancel-refund'],'«إزاي؟» opens the article');
 await sheet.locator('[data-cr-reason="other"]').click();assert.equal(await go.isDisabled(),true);await sheet.locator('[data-cr-text]').fill('سبب تجربة');assert.equal(await go.isDisabled(),false);
 await fits('nothing paid');await go.click();await sheet.waitFor({state:'detached'});let s=(await calls('submit')).at(-1);assert.deepEqual([s.p_payload.settle,s.p_payload.reason_code,s.p_payload.reason_text,s.p_payload.order_ids],['none','other','سبب تجربة',['o1']]);assert.match(s.p_token,/^[0-9a-f-]{36}$/);

 /* 2b. package sessions: a used one cannot be chosen, an unused one is a plain cancel that asks nothing about money */
 await set([['k1','جلسة ليزر','free',0,0,null,true],['k2','جلسة ليزر قديمة','blocked',0,0,'دي جلسة من باكج — كلّم الحسابات',true]]);await fresh();await btn().click();await sheet.locator('[data-cr-svc="k2"]').waitFor();
 assert.equal(await sheet.locator('[data-cr-svc="k2"]').isDisabled(),true);assert.match(await sheet.locator('[data-cr-svc="k2"]').innerText(),/دي جلسة من باكج — كلّم الحسابات/);
 if(await sheet.locator('[data-cr-svc="k1"]').getAttribute('aria-checked')!=='true')await sheet.locator('[data-cr-svc="k1"]').click();await line.waitFor();assert.equal(await line.innerText(),'هتتلغي دلوقتي، والجلسة تفضل في الباكج.');assert.equal(await sheet.locator('[data-cr-way]').count(),0);
 await sheet.locator('[data-cr-reason="changed_mind"]').click();await fits('package');await digits();await shot('9-package');await go.click();await sheet.waitFor({state:'detached'});{const k=(await calls('submit')).at(-1).p_payload;assert.deepEqual([k.settle,k.order_ids],['none',['k1']]);}

 /* 2c. a used session that can go back to its package (owner 2026-12-22): one approval, no money question; paid extras stay his credit */
 await set([['k3','جلسة ليزر','performed',0,0,null,true]]);await fresh();await btn().click();await sheet.locator('[data-cr-svc="k3"]').waitFor();if(await sheet.locator('[data-cr-svc="k3"]').getAttribute('aria-checked')!=='true')await sheet.locator('[data-cr-svc="k3"]').click();
 await line.waitFor();assert.equal(await line.innerText(),'هيتبعت طلب واحد للمدير المالي: إلغاء الخدمة، والجلسة ترجع للباكج.');assert.equal(await sheet.locator('[data-cr-way]').count(),0);assert.equal((await go.innerText()).trim(),'ابعت الطلب');
 await sheet.locator('[data-cr-reason="wrong_service"]').click();await fits('package session return');await digits();await shot('10-package-return');await go.click();await sheet.waitFor({state:'detached'});{const k=(await calls('submit')).at(-1).p_payload;assert.deepEqual([k.settle,k.order_ids],['none',['k3']]);}

 /* 3. two unperformed + one with the doctor; cash; a refusal keeps the sheet; the same token on retry */
 await set([['o1','كشف جلدية','free',300,300],['o2','جلسة ليزر','free',250,250],['o3','متابعة','started',100,0,'كمّل الخدمة، أو خلي الدكتور يرجّع المريض الأول']],[{settle:'cash',ok:true,why:null}]);await fresh();await btn().click();await sheet.locator('[data-cr-svc]').first().waitFor();
 assert.equal(await sheet.locator('[data-cr-svc="o3"]').isDisabled(),true);assert.match(await sheet.locator('[data-cr-svc="o3"]').innerText(),/خلي الدكتور/);
 await sheet.locator('[data-cr-all]').click();await sheet.locator('[data-cr-way="cash"]').waitFor();assert.equal(await sheet.locator('[data-cr-svc][aria-checked="true"]').count(),2);await sheet.locator('[data-cr-all]').click();assert.equal(await sheet.locator('[data-cr-svc][aria-checked="true"]').count(),0);
 await sheet.locator('[data-cr-svc="o1"]').click();await sheet.locator('[data-cr-way="cash"]').click();assert.match(await line.innerText(),/300.*كاش من درجك/);await sheet.locator('[data-cr-reason="changed_mind"]').click();assert.equal(await go.innerText(),'الغي ورجّع الفلوس');
 await fits('cash');await digits();await shot('2-cash');await page.evaluate(()=>{window.__cr.fail=['الدرج مش كفاية','settle'];});await go.click();await sheet.locator('[data-cr-err]').filter({hasText:'الدرج مش كفاية'}).waitFor();await go.click();await sheet.waitFor({state:'detached'});
 const sub=await calls('submit');assert.equal(sub.length,2);assert.equal(sub[0].p_token,sub[1].p_token,'retry = same token');assert.equal(sub[1].p_payload.expect_amount,300);assert.match(await toast(),/رجّع الكاش/);
 await page.locator(`[data-tl-card="${ap}"] [data-cr-item="done"]`).filter({hasText:'رجع للمريض 300'}).waitFor();

 /* 4. Visa: cancelled now, then the machine's new number; closing keeps «اكتب رقم العملية» on the card */
 await set([['o1','كشف جلدية','free',300,300]],[{settle:'cash',ok:false,why:'المبلغ مدفوع فيزا'},{settle:'pos',ok:true,why:null}]);await fresh();await btn().click();await sheet.locator('[data-cr-way="pos"]').click();assert.equal(await sheet.locator('[data-cr-way="cash"]').isDisabled(),true);
 await sheet.locator('[data-cr-help="cancel-refund-card-machine"]').click();assert.equal((await page.evaluate(()=>window.__help)).at(-1),'cancel-refund-card-machine');await sheet.locator('[data-cr-reason="doctor_excused"]').click();await fits('visa');await shot('3-visa');await go.click();
 const done=sheet.locator('[data-cr-done]');await done.waitFor();assert.equal((await calls('finish')).length,0,'nothing marked as paid yet');assert.equal(await done.isDisabled(),true);
 await sheet.locator('header [data-cr-close]').click();const fin=page.locator(`[data-tl-card="${ap}"] [data-cr-finish]`);await fin.waitFor();await fits('awaiting');await shot('4-awaiting-card');await fin.click();
 await sheet.locator('[data-cr-ref]').fill('55012345');assert.equal(await done.isDisabled(),true,'void or refund must be chosen');assert.match(await sheet.locator('[data-cr-op="void"]').innerText(),/إلغاء عملية/);assert.match(await sheet.locator('[data-cr-op="refund"]').innerText(),/رد عملية/);
 await sheet.locator('[data-cr-op="refund"]').click();await sheet.locator('[data-cr-op="void"]').click();assert.equal(await sheet.locator('[data-cr-ref]').inputValue(),'55012345','the number is kept');await fits('machine');await digits();await shot('5-machine');await done.click();await sheet.waitFor({state:'detached'});
 let f=(await calls('finish')).at(-1);assert.deepEqual(f.p_payload,{id:'cr-1',op:'void',reference:'55012345'});
 /* InstaPay: no machine question; «خلّيها رصيد بدل كده» */
 await set([['o1','كشف جلدية','free',300,300]],[{settle:'instapay',ok:true,why:null}]);await fresh();await btn().click();await sheet.locator('[data-cr-way="instapay"]').click();await sheet.locator('[data-cr-reason="wrong_service"]').click();await go.click();await done.waitFor();assert.equal(await sheet.locator('[data-cr-op]').count(),0);
 await sheet.locator('[data-cr-keep]').click();await sheet.locator('[data-cr-why]').fill('المريض طلب');await done.click();await sheet.waitFor({state:'detached'});assert.deepEqual((await calls('keep_credit')).at(-1).p_payload,{id:'cr-1',reason:'المريض طلب'});

 /* 5. performed: alone, one request, the status on the card; the refused reason */
 await set([['o1','كشف جلدية','performed',300,300],['o2','جلسة ليزر','free',250,0]],[{settle:'cash',ok:true,why:null}]);await fresh();await btn().click();await sheet.locator('[data-cr-svc="o2"]').click();await sheet.locator('[data-cr-svc="o1"]').click();assert.equal(await sheet.locator('[data-cr-svc="o2"]').getAttribute('aria-checked'),'false','a performed service goes alone');
 await sheet.locator('[data-cr-way="credit"]').click();assert.match(await line.innerText(),/رصيد للمريض/);await sheet.locator('[data-cr-way="cash"]').click();await sheet.locator('[data-cr-reason="changed_mind"]').click();assert.match(await line.innerText(),/طلب واحد للمدير المالي.*ما تدفعش/);assert.equal(await go.innerText(),'ابعت الطلب');await fits('performed');await shot('6-performed');await go.click();await sheet.waitFor({state:'detached'});
 await page.locator(`[data-tl-card="${ap}"] [data-cr-item="waiting_approval"]`).waitFor();await shot('7-waiting-card');
 /* 5b. «هدفعها من درجي» (mig 20261223230000): only when the server says so; two taps on the same line; «رجوع»; a refusal is shown; then who pays */
 {const row=page.locator(`[data-tl-card="${ap}"] [data-cr-item="waiting_approval"]`);assert.equal(await row.locator('[data-cr-take]').count(),0,'no can_take: no button');
  await page.evaluate(()=>{window.__cr.items[0].can_take=true;});await fresh();const tk=row.locator('[data-cr-take]'),yes=row.locator('[data-cr-take-yes]');await tk.waitFor();assert.equal(await tk.innerText(),'هدفعها من درجي');await fits('take');await shot('11-take');
  await tk.click();await yes.waitFor();assert.equal((await calls('take')).length,0,'one tap sends nothing');assert.match(await row.innerText(),/هتدفعها إنت؟[\s\S]*300.*هتطلع من درجك بعد الاعتماد\. ما تدفعش دلوقتي/);assert(!/[٠-٩]/.test(await row.innerText()));await fits('take confirm');
  for(const b of await row.locator('button').all())assert((await b.boundingBox()).height>=39.5,'touch size');await shot('12-take-confirm');
  await row.locator('[data-cr-take-no]').click();await tk.waitFor();assert.equal(await yes.count(),0,'«رجوع»');
  await page.evaluate(()=>{window.__cr.fail=['الكاش اللي في درجك مش مكفّي','cash'];});await tk.click();await yes.click();await page.waitForFunction(()=>/مش مكفّي/.test((window.__toasts.at(-1)||[])[0]));await tk.waitFor();
  await tk.click();await yes.click();await row.locator('[data-cr-payer]').waitFor();assert.match(await row.innerText(),/هتتدفع من درجك\. ما تدفعش قبل الاعتماد/);assert.equal(await row.locator('button').count(),0);assert.deepEqual((await calls('take')).at(-1).p_payload,{id:'cr-1'});assert.match(await toast(),/بقت على درجك/);await fits('taken');await shot('13-taken');
  await page.evaluate(()=>{window.__cr.items[0].payer_me=false;});await fresh();await row.locator('[data-cr-payer]').filter({hasText:'هيدفعها زميل تجربة من درجه بعد الاعتماد.'}).waitFor();await shot('14-colleague');}
 await page.evaluate(()=>{const x=window.__cr.items[0];x.status='rejected';x.note='الخدمة اتعملت فعلاً';});await fresh();assert.match(await page.locator(`[data-tl-card="${ap}"] [data-cr-item="rejected"]`).innerText(),/المدير المالي رفض[\s\S]*الخدمة اتعملت فعلاً/);

 /* 5c. performed, nothing collected (mig 20261224160000): cancelled now, the written reason is required, no request is sent */
 await set([['o1','كشف جلدية','performed',60,0]]);await page.evaluate(()=>{window.__cr.direct=240;});await fresh();await btn().click();await line.waitFor();
 assert.match(await line.innerText(),/من غير اعتماد، وأتعاب الدكتور و240.*اللي على الجهة يتلغوا معاها\. المدير المالي هيراجعها بعدين/);assert.equal(await go.innerText(),'الغي الخدمة');assert.equal(await sheet.locator('[data-cr-way]').count(),0,'no money question');
 await sheet.locator('[data-cr-reason="wrong_service"]').click();assert.equal(await go.isDisabled(),true,'the written reason is required');await sheet.locator('[data-cr-text]').fill('غلط');assert.equal(await go.isDisabled(),true,'too short');
 await sheet.locator('[data-cr-text]').fill('سجّلت خدمة غلط');assert.equal(await go.isDisabled(),false);await fits('direct');await digits();await shot('15-direct');
 await sheet.locator('header [data-cr-close]').click();assert.equal((await calls('submit')).length,0,'✕ sends nothing');await btn().click();await sheet.locator('[data-cr-reason="wrong_service"]').click();await sheet.locator('[data-cr-text]').fill('سجّلت خدمة غلط');
 await go.click();await sheet.waitFor({state:'detached'});{const k=(await calls('submit')).at(-1).p_payload;assert.deepEqual([k.settle,k.reason_code,k.reason_text],['none','wrong_service','سجّلت خدمة غلط']);}assert.equal(await toast(),'اتلغت');
 assert.doesNotMatch(await page.locator(`[data-tl-card="${ap}"] [data-cr-item="done"]`).innerText(),/المدير المالي اعتمد/);await page.evaluate(()=>{window.__cr.direct=null;});

 /* 6. the same button on the «تشغيل اليوم» card */
 for(const n of BOARD)await page.addScriptTag({url:'/assets/js/today/'+n+'.js'});
 await set([['o1','كشف جلدية','free',300,0]]);
 await page.evaluate(()=>{const c=SSMPDReception.ctx(),h=document.createElement('div');h.id='board';document.querySelector('#root').prepend(h);h.innerHTML=SSMPDReceptionModules.panel('journey',Object.assign({},c,{host:h}));});
 const bc=page.locator(`#board [data-appointment="${ap}"]`);await bc.waitFor({timeout:15000});await bc.locator('[data-journey-open]').click();await page.locator(`#board [data-cr-open="${ap}"]`).waitFor();await fits('board card');await shot('8-board-card');await page.locator(`#board [data-cr-open="${ap}"]`).click();await line.waitFor();await sheet.locator('header [data-cr-close]').click();
 assert.equal(await page.locator(`#board [data-cr-open="${no}"]`).count(),0,'a booked card has no button');
 assert.deepEqual(errors.filter(e=>!/^load /.test(e)),[]);await page.close();console.log('cancel-refund-ui '+width+' OK');
}}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
