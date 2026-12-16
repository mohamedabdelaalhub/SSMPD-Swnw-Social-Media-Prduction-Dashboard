// ci:fast
// Owner 2026-12-15 (phone, «خدمات العيادات الخارجية» → «استهلاك أمس»): tapping a patient opened the details UNDER the whole list, so on a
// phone nothing seemed to happen. «أي اسم أدوس عليه وليه تفاصيل … يفتح بوب أب بالتفاصيل جاهزة، وفيه حفظ وإلغاء دايماً».
// assets/js/reception/reception-visit-usage.js + assets/css/reception-visit-usage.css: the visit opens in a pop-up (bottom sheet ≤860px) over the
// list — ✕ on top, «حفظ» + «إلغاء» at the bottom, Esc / tap outside also close; focus moves into it; the list keeps its scroll after it closes.
// Signed in as reception (can_save) and as a view-only member (no «حفظ», «إغلاق» only). 390 + 1280. SHOTS=<folder> writes 390px screenshots.
// 2026-12-15 (2): owner «محتاجة باكجراوند تفصلها عن اللي وراها» — dark blurred scrim above the visit sheet, «شرح النموذج» inside the blue head, scroll behind locked.
const {chromium}=require('./helpers/page-playwright.cjs'),assert=require('node:assert/strict'),path=require('path');
const root=path.resolve(__dirname,'..'),out=process.env.SHOTS||'';
const L={dental:'d0000000-0000-4000-8000-000000000002',sub:'s0000000-0000-4000-8000-000000000003'};
const rows=[];for(let i=1;i<=14;i++)rows.push({visit_id:'v'+i,visit_no:1040+i,time:(8+i)+':15',patient:'مريض تجريبي '+i,file_no:'P-2026-0001'+String(i).padStart(2,'0'),done:false,
 orders:[{order_id:'o'+i,service:'تعليق محلول وريدي',department:'التمريض',usage_status:null,lines:[],bom_cost:0},{order_id:'d'+i,service:'حشو عصب',department:'أسنان',usage_status:null,lines:[],bom_cost:0}]});
const list={day:'2026-12-13',can_save:true,can_see_cost:false,counts:{all:14,done:0,missing:14},
 locations:[{id:L.dental,name:'رئيسي أسنان',main:true},{id:L.sub,name:'فرعي مستلزمات تمريض',main:false}],
 items:[{id:'i1',name:'كانيولا',unit:'قطعة',cost:null,stock:{[L.sub]:400}},{id:'i2',name:'جلافز M',unit:'قطعة',cost:null,stock:{[L.sub]:900}}],rows};
(async()=>{const b=await chromium.launch({args:['--no-sandbox']});try{
 for(const [width,canSave] of [[390,true],[1280,true],[390,false]]){const p=await b.newPage({viewport:{width,height:width<500?844:900},deviceScaleFactor:out&&width<500?2:1});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  await p.setContent('<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main id="host"><section class="rx-section">الاستقبال</section></main></body></html>');
  for(const f of ['assets/css/styles.css','assets/css/reception-minicards.css','assets/css/reception-visit-usage.css','assets/css/inventory-look.css','assets/css/mobile-layers.css','assets/css/dashboard-help.css'])await p.addStyleTag({path:path.join(root,f)});
  await p.evaluate(([list,canSave])=>{window.__calls=[];window.SSMPDAuth={currentAdmin:{id:'r1',role:'reception'}};window.SSMPDToast={show:(m,k)=>window.__calls.push(['toast',m,k])};window.SSMPDMoney={format:n=>Number(n||0).toLocaleString('en-US')};
   window.SSMPDDb={client:{rpc:(n,a)=>{window.__calls.push([n,JSON.parse(JSON.stringify(a))]);
    if(n==='clinic_reception_visit_usage')return Promise.resolve({data:a.p_action==='list'?Object.assign({},list,{can_save:canSave}):{status:'recorded'}});return Promise.resolve({data:null});}}};},[list,canSave]);
  for(const f of ['assets/js/latin-digits.js','assets/js/reception/reception-minicards.js','assets/js/reception/reception-visit-usage.js','assets/js/modal-layers.js','assets/js/dashboard-help.js'])await p.addScriptTag({path:path.join(root,f)});
  await p.evaluate(()=>window.SSMPDDashboardHelp.mount({tab:()=>'reception_services',tabs:()=>['reception_services'],navigate:()=>{}}));
  await p.evaluate(()=>window.SSMPDVisitUsage.decorate({host:document.getElementById('host'),data:{workspace:{id:'w1',mode:'live'}}},'operations'));
  await p.waitForSelector('[data-mini="rvu"] .nums');await p.click('[data-mini="rvu"]');await p.waitForSelector('[data-rvu-sheet]');
  assert.equal(await p.locator('[data-rvu-sheet] [data-rvu-order]').count(),0,'no details under the list any more');
  // scroll down the list, tap a patient near the bottom
  const target=p.locator('[data-rvu-visit="v12"]');await target.scrollIntoViewIfNeeded();
  const before=await p.evaluate(()=>[...document.querySelectorAll('[data-rx-sheet="rvu"] .rx-sheet,[data-rx-sheet="rvu"] .rx-sheet-body,[data-rx-sheet="rvu"] .rvu-list')].map(x=>x.scrollTop));
  if(out&&width<500&&canSave)await p.screenshot({path:path.join(out,'usage-list-390.png')});
  await target.click();await p.waitForSelector('[data-rvu-pop] .rvu-detail .rvu-svc');
  const box=await p.locator('[data-rvu-pop] .rvu-pop').boundingBox(),vh=width<500?844:900;
  assert(box.y>=0&&box.y<vh*0.5&&box.y+box.height<=vh+1,`pop-up on screen, not below the list @${width} (${Math.round(box.y)})`);
  assert(box.x>=-1&&box.x+box.width<=width+1,'pop-up inside the screen width');
  assert.match(await p.locator('#rvu-pop-t').innerText(),/مريض تجريبي 12 · ملف P-2026-000112/,'the tapped patient, pre-filled');
  assert(await p.evaluate(()=>!!document.activeElement.closest('[data-rvu-pop]')),'focus moved into the pop-up');
  assert(await p.locator('[data-rvu-pop-x]').isVisible(),'✕ (rule 10)');
  // owner 2026-12-15 «محتاجة باكجراوند تفصلها عن اللي وراها»: a dark scrim above the visit sheet, the blue head fully on the card, «شرح النموذج» inside the head
  await p.waitForSelector('[data-rvu-pop] .rvu-pop-h [data-dashboard-help]');
  const sep=await p.evaluate(()=>{const back=document.querySelector('[data-rvu-pop]'),pop=back.firstElementChild,h=pop.querySelector('.rvu-pop-h'),sheet=document.querySelector('.rx-sheet-back'),bg=getComputedStyle(back).backgroundColor.match(/[\d.]+/g).map(Number);
   return {alpha:bg[3],z:+getComputedStyle(back).zIndex,sheetZ:+getComputedStyle(sheet).zIndex,headGap:Math.round(h.getBoundingClientRect().top-pop.getBoundingClientRect().top),chips:pop.querySelectorAll('[data-dashboard-help]').length,
    chipInHead:!!h.querySelector('[data-dashboard-help]'),locked:document.documentElement.classList.contains('rvu-pop-open'),popBg:getComputedStyle(pop).backgroundColor,
    topAt:document.elementFromPoint(innerWidth/2,Math.max(2,pop.getBoundingClientRect().top-6))===back};});
  assert(sep.alpha>=0.6,'dark scrim behind the pop-up ('+sep.alpha+')');assert(sep.z>sep.sheetZ,'scrim above the visit sheet');assert(sep.topAt,'above the card you only see the scrim');
  assert.equal(sep.headGap,0,'the blue head starts at the top of the card (nothing pushes it out)');assert.equal(sep.chips,1);assert(sep.chipInHead,'«شرح النموذج» inside the head next to ✕');
  assert.equal(sep.popBg,'rgb(247, 248, 252)','opaque card');assert(sep.locked,'the page behind does not scroll');
  if(out&&canSave)await p.screenshot({path:path.join(out,'usage-popup-backdrop-'+width+'.png')});
  assert.equal(await p.evaluate(()=>typeof document.querySelector('[data-rvu-pop] .rvu-pop-h [data-dashboard-help]').onclick),'function','moved chip keeps its own «شرح النموذج» click');
  assert.doesNotMatch(await p.locator('[data-rvu-pop]').innerText(),/[٠-٩]/,'digits 0-9');
  if(canSave){
   const save=p.locator('[data-rvu-pop-save]'),cancel=p.locator('[data-rvu-pop-cancel]');
   assert.equal(await cancel.innerText(),'إلغاء');assert(await save.isDisabled(),'«حفظ» waits for a line');
   const o=p.locator('[data-rvu-pop] [data-rvu-order="o12"]');assert.equal(await o.locator('[data-rvu-loc]').inputValue(),L.sub,'nursing → nursing sub (unchanged rule)');
   await o.locator('[data-rvu-item]').selectOption('i1');await o.locator('[data-rvu-newq]').fill('1');await o.locator('[data-rvu-addline]').click();
   assert(!(await save.isDisabled()),'«حفظ» enabled with a line');
   if(out&&width<500)await p.screenshot({path:path.join(out,'usage-popup-390.png')});
   // «إلغاء» drops the unsaved line and closes; the list keeps its place
   await cancel.click();assert.equal(await p.locator('[data-rvu-pop]').count(),0,'«إلغاء» closes');
   const after=await p.evaluate(()=>[...document.querySelectorAll('[data-rx-sheet="rvu"] .rx-sheet,[data-rx-sheet="rvu"] .rx-sheet-body,[data-rx-sheet="rvu"] .rvu-list')].map(x=>x.scrollTop));
   assert.deepEqual(after,before,'the list kept its scroll');
   await target.click();await p.waitForSelector('[data-rvu-pop] [data-rvu-order="o12"]');assert.equal(await p.locator('[data-rvu-pop] [data-rvu-line]').count(),0,'«إلغاء» dropped the line');
   // add lines on both services → «حفظ» saves both (same 'save' RPC as before) and closes
   const o2=p.locator('[data-rvu-pop] [data-rvu-order="o12"]');await o2.locator('[data-rvu-item]').selectOption('i1');await o2.locator('[data-rvu-newq]').fill('2');await o2.locator('[data-rvu-addline]').click();
   const dn=p.locator('[data-rvu-pop] [data-rvu-order="d12"]');await dn.locator('[data-rvu-item]').selectOption('i2');await dn.locator('[data-rvu-loc]').selectOption(L.sub);await dn.locator('[data-rvu-newq]').fill('3');await dn.locator('[data-rvu-addline]').click();
   await p.locator('[data-rvu-pop-save]').click();await p.waitForFunction(()=>!document.querySelector('[data-rvu-pop]'));
   const saves=(await p.evaluate(()=>window.__calls)).filter(c=>c[0]==='clinic_reception_visit_usage'&&c[1].p_action==='save').map(c=>c[1].p_payload);
   assert.deepEqual(saves.map(x=>[x.visit_id,x.order_id,x.none,x.lines]),[['v12','o12',false,[{item_id:'i1',location_id:L.sub,quantity:2}]],['v12','d12',false,[{item_id:'i2',location_id:L.sub,quantity:3}]]],'«حفظ» = the existing save, per service');
   // the per-service buttons are still inside (rule 11): «مفيش مستلزمات» from the pop-up
   await target.click();await p.waitForSelector('[data-rvu-pop] [data-rvu-none]');await p.locator('[data-rvu-pop] [data-rvu-order="o12"] [data-rvu-none]').click();await p.waitForTimeout(80);
   assert((await p.evaluate(()=>window.__calls)).some(c=>c[0]==='clinic_reception_visit_usage'&&c[1].p_action==='save'&&c[1].p_payload.none===true),'«مفيش مستلزمات» still works');
   // Esc and tap outside close too
   if(await p.locator('[data-rvu-pop]').count()===0)await target.click();await p.waitForSelector('[data-rvu-pop]');await p.keyboard.press('Escape');assert.equal(await p.locator('[data-rvu-pop]').count(),0,'Esc closes');
   assert.equal(await p.locator('[data-rx-sheet="rvu"]').count(),1,'Esc closes only the pop-up, the list stays');
   await target.click();await p.waitForSelector('[data-rvu-pop]');await p.mouse.click(5,5);assert.equal(await p.locator('[data-rvu-pop]').count(),0,'tap outside closes');
   await target.click();await p.waitForSelector('[data-rvu-pop]');await p.locator('[data-rvu-pop-x]').click();assert.equal(await p.locator('[data-rvu-pop]').count(),0,'✕ closes');
  }else{
   assert.equal(await p.locator('[data-rvu-pop-save]').count(),0,'view-only: no «حفظ» (the server refuses it)');
   assert.equal(await p.locator('[data-rvu-pop-cancel]').innerText(),'إغلاق');assert.match(await p.locator('[data-rvu-pop]').innerText(),/تشوف بس/);
   if(out)await p.screenshot({path:path.join(out,'usage-popup-viewonly-390.png')});
   await p.locator('[data-rvu-pop-cancel]').click();assert.equal(await p.locator('[data-rvu-pop]').count(),0);}
  assert(await p.evaluate(()=>document.documentElement.scrollWidth<=document.documentElement.clientWidth),'no sideways page @'+width);
  if(!await p.locator('[data-rvu-pop]').count())assert(!await p.evaluate(()=>document.documentElement.classList.contains('rvu-pop-open')),'scroll unlocked after the pop-up closes');
  assert.deepEqual(errs,[]);await p.close();}
 }finally{await b.close();}
 console.log('PASS «استهلاك أمس» pop-up (390 + 1280): tapping a patient opens its details in a pop-up on screen (not under the list), pre-filled, focus inside, ✕ / «إلغاء» / Esc / outside close, «إلغاء» drops unsaved lines, «حفظ» saves every service with lines through the same RPC and closes, the list keeps its scroll; view-only: «إغلاق» only.');
})().catch(e=>{console.error(e);process.exit(1);});
