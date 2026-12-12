// «الدفع قبل أو بعد الخدمة» in a real browser (Chromium) at 1280 and 390: the «مبالغ على المرضى» sheet (✕ visible and closes,
// search by typing, «حصّل» for reception only), «الباقي على المريض» (✕, both choices, follower list) and «سجّل تواصل» — no
// horizontal overflow, English digits. SHOT=<dir> saves screenshots.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [width,role] of [[1280,'reception'],[390,'reception'],[390,'customer_service']]){
  const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('https://owed.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><div id="host"><section class="rx-section"></section></div></body></html>'}));
  await page.goto('https://owed.test/');
  for(const f of ['styles','reception-workspace','reception-minicards','reception-follow-ups'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
  await page.addScriptTag({content:`window.__role=${JSON.stringify(role)};window.SSMPDAuth={get currentAdmin(){return {role:window.__role};}};window.SSMPDRoles={rolesOf:()=>[window.__role]};window.__calls=[];
   const rows=[{id:'o1',patient_name:'سارة محمد عبد الرحمن تجريبية',file_no:'P-2026-000214',phone:'01000000000',visit_id:'v1',visit_no:53,remaining:1000,days:-5,age_days:12,follower_name:'سارة خدمة العملاء',note:'هيحوّل إنستا باي آخر الأسبوع',contacts:2,last_outcome:'no_answer',invoice_ids:['i1']},
    {id:'o2',patient_name:'محمود تجريبي',file_no:'P-2026-000187',visit_id:'v2',visit_no:54,remaining:350,days:0,age_days:1,follower_name:'منى',contacts:0,invoice_ids:['i2']}];
   window.SSMPDDb={client:{rpc:async(n,a)=>{window.__calls.push(a.p_action);const p=a.p_action;
    if(p==='list')return {data:{rows,counts:{open:2,today:1,late:1,mine:0,total:1350}}};
    if(p==='visit_due')return {data:{visit_id:'v1',patient_name:'سارة تجريبية',due:1000,invoice_ids:['i1']}};
    if(p==='followers')return {data:{rows:[{id:'cs1',name:'سارة خدمة العملاء'},{id:'cs2',name:'منى'}]}};return {data:{ok:true}};}}};
   window.__ctx={host:document.getElementById('host'),workspace:'ws',data:{workspace:{id:'ws',mode:'live'},invoices:[{id:'i1'},{id:'i2'}]},
    modal:(title,body,save,onSaved,opts)=>{if(document.querySelector('.rx-modal'))return null;const m=document.createElement('div');m.className='modal-backdrop rx-modal';
     m.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3 id="rx-title">'+title+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form">'+body+'<p role="status" data-rx-status></p><footer><button class="btn btn-primary" type="submit">'+((opts&&opts.ok)||'حفظ')+'</button><button class="btn" type="button" data-rx-cancel>'+((opts&&opts.cancel)||'إلغاء')+'</button></footer></form></section>';
     document.body.appendChild(m);m.querySelector('.modal-close').onclick=()=>m.remove();m.querySelector('[data-rx-cancel]').onclick=()=>m.remove();
     m.querySelector('form').onsubmit=async e=>{e.preventDefault();const v={};new FormData(e.target).forEach((x,k)=>v[k]=x);try{const r=await save(v);m.remove();onSaved&&onSaved(r);}catch(err){m.querySelector('[data-rx-status]').textContent=err.message;}};return m;}};
   window.SSMPDReceptionModules={act:(a,id)=>{window.__calls.push(a+':'+id);if(a==='collect-invoice'){const m=document.createElement('div');m.className='modal-backdrop rx-modal';m.innerHTML='<section class="modal" role="dialog"><header class="modal-head"><h3 id="rx-title">تسجيل تحصيل</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form class="rx-form"><label>المبلغ<input name="amount" value="1000"></label></form></section>';document.body.appendChild(m);m.querySelector('.modal-close').onclick=()=>m.remove();}return true;}};`});
  for(const f of ['reception/reception-minicards','reception/reception-owed'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
  const noOverflow=async why=>{const o=await page.evaluate(()=>document.documentElement.scrollWidth-document.documentElement.clientWidth);assert.ok(o<=0,why+': horizontal overflow '+o+'px');};
  const digits=async sel=>{const t=await page.locator(sel).first().textContent();assert.ok(!/[٠-٩]/.test(t),'English digits only: '+t);};
  await page.evaluate(()=>SSMPDOwed.decorate(window.__ctx,'operations'));await page.waitForSelector('[data-mini="owed"] .nums b');
  await page.click('[data-mini="owed"]');await page.waitForSelector('[data-rx-sheet="owed"] .ow-row');
  await noOverflow('sheet '+width);await digits('[data-rx-sheet="owed"] .ow-list');
  const x=page.locator('[data-rx-sheet="owed"] [data-rx-sheet-close]');assert.ok(await x.isVisible(),'✕ visible');
  assert.equal(await page.locator('[data-rx-sheet="owed"] [data-ow="collect"]').count(),role==='reception'?2:0,'«حصّل» only for reception');
  await page.fill('[data-rx-sheet="owed"] [data-ow-q]','محمود');assert.equal(await page.locator('[data-rx-sheet="owed"] .ow-row').count(),1,'search by typing');
  await page.fill('[data-rx-sheet="owed"] [data-ow-q]','');
  if(process.env.SHOT)await page.screenshot({path:process.env.SHOT+`/owed-sheet-${width}-${role}.png`});
  await x.click();assert.equal(await page.locator('[data-rx-sheet="owed"]').count(),0,'✕ closes');
  // «سجّل تواصل»
  await page.click('[data-mini="owed"]');await page.click('[data-rx-sheet="owed"] [data-ow-row="o1"] [data-ow="contact"]');await page.waitForSelector('.rx-modal [name="outcome"]');
  await noOverflow('contact '+width);assert.ok(await page.locator('.rx-modal .modal-close').isVisible());
  await page.click('.rx-modal [type="submit"]');await page.waitForSelector('.rx-modal',{state:'detached'});
  assert.ok((await page.evaluate(()=>window.__calls)).includes('contact'));
  // «الباقي على المريض»
  await page.evaluate(()=>SSMPDOwed.afterClose({c:window.__ctx,workspace:'ws',visit_id:'v1'}));
  if(role==='reception'){await page.waitForSelector('.rx-modal [data-ow-diff]');await noOverflow('تحصيل الفرق '+width);assert.match(await page.locator('.rx-modal #rx-title').textContent(),/تحصيل الفرق/);
   if(process.env.SHOT)await page.screenshot({path:process.env.SHOT+`/diff-collect-${width}.png`});await page.click('.rx-modal [data-ow-later]');}
  await page.waitForSelector('.rx-modal [data-ow-defer]');
  await noOverflow('owed window '+width);assert.ok(await page.locator('.rx-modal .modal-close').isVisible(),'✕ visible');
  assert.equal(await page.locator('.rx-modal [data-ow-choice]').count(),role==='reception'?2:1);
  if(process.env.SHOT)await page.screenshot({path:process.env.SHOT+`/owed-after-close-${width}-${role}.png`});
  await page.click('.rx-modal [type="submit"]');assert.match(await page.locator('.rx-modal [data-rx-status]').textContent(),/خدمة العملاء/,'follower required');
  await page.selectOption('.rx-modal [name="follower_id"]','cs1');await page.click('.rx-modal [type="submit"]');await page.waitForSelector('.rx-modal',{state:'detached'});
  assert.ok((await page.evaluate(()=>window.__calls)).includes('defer'));
  await page.evaluate(()=>SSMPDOwed.afterClose({c:window.__ctx,workspace:'ws',visit_id:'v1'}));await page.waitForSelector('.rx-modal');await page.waitForTimeout(150);await page.click('.rx-modal .modal-close');
  assert.equal(await page.locator('.rx-modal').count(),0,'✕ closes');
  assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS pay before/after UI (Chromium 1280 / 390, reception + customer service): sheet ✕ / search / «حصّل» gating, «سجّل تواصل», «الباقي على المريض» — no overflow, English digits.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
