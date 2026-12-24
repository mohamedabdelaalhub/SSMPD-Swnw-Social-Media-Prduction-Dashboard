// ci:fast
// «الدفع قبل أو بعد الخدمة» (reception-owed.js): «مبالغ على المرضى» mini card + sheet (✕, search, tabs, «حصّل» only for who can
// collect, «سجّل تواصل» → RPC), after «إنهاء الزيارة»: «تحصيل الفرق» for collectors (+ «الباقي يتأجل» → RPC), the defer window for customer service (✕), «💵 دفع مقدّم»
// (normal «تسجيل تحصيل» prefilled: patient + not-yet-executed services after discount); wiring in the reception screens.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const dom=new JSDOM('<body><div id="host"><section class="rx-section"></section></div></body>',{runScripts:'outside-only',url:'https://x.test/'}),w=dom.window,d=w.document;
 const calls=[],toasts=[],acts=[];let role='reception',due=550;
 const rows=[{id:'o1',patient_id:'p1',patient_name:'سارة تجريبية',file_no:'F1',phone:'01000000000',visit_id:'v1',visit_no:53,remaining:550,amount:550,due_on:'2026-12-01',days:-2,age_days:3,follower_id:'cs1',follower_name:'سارة خدمة',note:'هيحوّل',contacts:1,last_outcome:'no_answer',invoice_ids:['i1','i2']},
  {id:'o2',patient_id:'p2',patient_name:'محمود تجريبي',file_no:'F2',visit_id:'v2',visit_no:54,remaining:350,amount:350,due_on:'2026-12-03',days:0,age_days:1,follower_id:'cs2',follower_name:'منى',contacts:0,invoice_ids:['i3']}];
 w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};
 w.SSMPDAuth={currentAdmin:{role:'reception'}};w.SSMPDRoles={rolesOf:()=>[role]};Object.defineProperty(w.SSMPDAuth,'currentAdmin',{get:()=>({role})});
 w.SSMPDDb={client:{rpc:async(fn,a)=>{calls.push([fn,JSON.parse(JSON.stringify(a))]);if(fn==='clinic_reception_arrival')return {data:require('./helpers/pays-now.cjs')(ctx.data)(a),error:null};const p=a.p_action;
   if(p==='list')return {data:{today:'2026-12-03',rows:a.p_payload.scope==='paid'?[]:rows,counts:{open:2,today:1,late:1,mine:0,total:900}}};
   if(p==='visit_due')return {data:{visit_id:'v1',patient_id:'p1',patient_name:'سارة تجريبية',due,invoice_ids:['i1','i2'],follow_up:null}};
   if(p==='followers')return {data:{rows:[{id:'cs1',name:'سارة خدمة'},{id:'cs2',name:'منى'}]}};
   return {data:{id:'x',ok:true}};}}};
 w.SSMPDReceptionModules={act:(a,id,c)=>{acts.push(JSON.parse(JSON.stringify([a,id,w.SSMPDCollectVisit&&w.SSMPDCollectVisit.pending])));
   if(a==='collect'||a==='collect-invoice'){const m=d.createElement('div');m.className='modal-backdrop rx-modal';m.innerHTML='<section class="modal"><h3 id="rx-title">تسجيل تحصيل</h3><form><label>المريض<select name="patient_id"><option value="">-</option><option value="p1">F1 — سارة</option></select></label><input name="amount"></form></section>';d.body.appendChild(m);}
   return true;}};
 w.SSMPDCollectVisit={pending:null};
 w.eval(fs.readFileSync('assets/js/reception/reception-minicards.js','utf8'));
 w.eval(fs.readFileSync('assets/js/reception/reception-owed.js','utf8'));
 const sleep=ms=>new Promise(r=>setTimeout(r,ms)),tick=()=>new Promise(r=>setTimeout(r,0)),wait=async(n=4)=>{for(let i=0;i<n;i++)await tick();};
 let lastModal=null;
 const ctx={host:d.getElementById('host'),workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'},invoices:[{id:'i1'},{id:'i2'},{id:'i3'}],
   visits:[{id:'v1',visit_no:53,patient_id:'p1',status:'open'},{id:'v9',visit_no:60,patient_id:'p1',status:'open'}],
   orders:[{id:'x1',visit_id:'v1',status:'ordered',price:500,quantity:1,discount:40},{id:'x2',visit_id:'v1',status:'ordered',price:300,quantity:3,discount:0},{id:'x3',visit_id:'v1',status:'completed',price:999,quantity:1,discount:0},{id:'x4',visit_id:'v9',status:'completed',price:100,quantity:1,discount:0}]},
  modal:(title,body,save,onSaved,opts)=>{if(d.querySelector('.rx-modal'))return null;const m=d.createElement('div');m.className='modal-backdrop rx-modal';
   m.innerHTML='<section class="modal" role="dialog"><header><h3 id="rx-title">'+title+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form>'+body+'<footer><button type="submit">'+((opts&&opts.ok)||'حفظ')+'</button><button type="button" data-rx-cancel>'+((opts&&opts.cancel)||'إلغاء')+'</button></footer></form></section>';
   d.body.appendChild(m);m.querySelector('.modal-close').onclick=()=>m.remove();
   lastModal={el:m,title,save:async()=>{const v={};new w.FormData(m.querySelector('form')).forEach((val,k)=>v[k]=val);const r=await save(v);m.remove();onSaved&&onSaved(r);return r;}};return m;}};
 // ── «مبالغ على المرضى» ──
 w.SSMPDOwed.decorate(ctx,'operations');await wait();
 const mini=d.querySelector('[data-mini="owed"]');assert.ok(mini,'mini card');assert.match(mini.textContent,/مبالغ على المرضى/);assert.match(mini.textContent,/1 متأخرة.*1 النهارده.*2 الكل/);
 mini.click();await wait();
 let sheet=d.querySelector('[data-rx-sheet="owed"]');assert.ok(sheet,'sheet opens');const x=sheet.querySelector('[data-rx-sheet-close]');assert.match(x.textContent,/✕/,'✕ visible');
 assert.equal(sheet.querySelectorAll('.ow-row').length,2);assert.match(sheet.querySelector('.ow-total').textContent,/900/);
 assert.match(sheet.querySelector('[data-ow-row="o1"]').textContent,/متأخر 2 أيام/);assert.match(sheet.querySelector('[data-ow-row="o2"]').textContent,/النهارده/);
 assert.match(sheet.querySelector('[data-ow-row="o1"]').textContent,/آخر تواصل: مردّش/);
 assert.match(sheet.querySelector('[data-ow-row="o1"] [data-ow="wa"]').href,/^https:\/\/wa\.me\/201000000000\?text=/);
 // search by typing (Arabic normalised, file no)
 const q=sheet.querySelector('[data-ow-q]');q.value='محمود';q.dispatchEvent(new w.Event('input'));assert.deepEqual([...sheet.querySelectorAll('.ow-row')].map(r=>r.dataset.owRow),['o2']);
 q.value='F1';q.dispatchEvent(new w.Event('input'));assert.deepEqual([...sheet.querySelectorAll('.ow-row')].map(r=>r.dataset.owRow),['o1']);
 q.value='';q.dispatchEvent(new w.Event('input'));
 // tabs → RPC scope
 sheet.querySelector('[data-ow-scope="late"]').click();await wait();assert.equal(calls.filter(c=>c[1].p_action==='list').pop()[1].p_payload.scope,'late');
 sheet=d.querySelector('[data-rx-sheet="owed"]');sheet.querySelector('[data-ow-scope="open"]').click();await wait();sheet=d.querySelector('[data-rx-sheet="owed"]');
 // «حصّل» (reception) → the normal visit «حصّل» with every open invoice
 sheet.querySelector('[data-ow-row="o1"] [data-ow="collect"]').click();
 assert.deepEqual(acts.pop(),['collect-invoice','i1',{fixed:'i1',ids:['i1','i2']}]);assert.equal(d.querySelector('[data-rx-sheet="owed"]'),null,'sheet closed first');d.querySelectorAll('.rx-modal').forEach(x=>x.remove());
 // «سجّل تواصل» → modal with ✕ → RPC contact
 mini.click();await wait();d.querySelector('[data-rx-sheet="owed"] [data-ow-row="o2"] [data-ow="contact"]').click();
 assert.equal(lastModal.title,'سجّل تواصل');assert.ok(lastModal.el.querySelector('.modal-close'),'✕ in the modal');
 lastModal.el.querySelector('[name=promised_on]').value='2026-12-07';lastModal.el.querySelector('[name=note]').value='آخر الأسبوع';
 await lastModal.save();await wait();
 assert.deepEqual(calls.filter(c=>c[1].p_action==='contact').pop()[1].p_payload,{id:'o2',outcome:'promised',note:'آخر الأسبوع',promised_on:'2026-12-07'});
 mini.click();await wait();d.querySelector('[data-rx-sheet="owed"] [data-ow-row="o2"] [data-ow="contact"]').click();
 lastModal.el.querySelector('[name=outcome][value=no_answer]').checked=true;lastModal.el.querySelector('form').dispatchEvent(new w.Event('change'));
 assert.equal(lastModal.el.querySelector('[data-ow-when]').hidden,true);await lastModal.save();
 assert.deepEqual(calls.filter(c=>c[1].p_action==='contact').pop()[1].p_payload,{id:'o2',outcome:'no_answer'});
 // ✕ closes the sheet
 mini.click();await wait();d.querySelector('[data-rx-sheet="owed"] [data-rx-sheet-close]').click();assert.equal(d.querySelector('[data-rx-sheet="owed"]'),null);
 // customer service: no «حصّل», still «سجّل تواصل»
 role='customer_service';mini.click();await wait();sheet=d.querySelector('[data-rx-sheet="owed"]');
 assert.equal(sheet.querySelectorAll('[data-ow="collect"]').length,0,'customer service does not collect');assert.equal(sheet.querySelectorAll('[data-ow="contact"]').length,2);
 sheet.querySelector('[data-rx-sheet-close]').click();
 // ── after «إنهاء الزيارة» ──
 // reception (can collect): «تحصيل الفرق» = the normal visit «حصّل» straight away (owner 2026-12-04), «الباقي يتأجل» inside it
 role='reception';await w.SSMPDOwed.afterClose({c:ctx,workspace:'ws1',appointment_id:'a1'});await sleep(150);
 assert.deepEqual(acts.pop(),['collect-invoice','i1',{fixed:'i1',ids:['i1','i2']}]);
 let m=d.querySelector('.rx-modal');assert.match(m.querySelector('#rx-title').textContent,/تحصيل الفرق/);assert.match(m.querySelector('[data-ow-diff]').textContent,/الفرق بس.*550/);
 m.querySelector('[data-ow-later]').click();await sleep(250);
 assert.equal(lastModal.title,'الباقي على المريض');m=lastModal.el;assert.ok(m.querySelector('.modal-close'),'✕');
 assert.equal(m.querySelectorAll('[data-ow-choice]').length,2);assert.equal(m.querySelector('[name=follower_id]').options.length,3);
 await assert.rejects(()=>lastModal.save(),/مين من خدمة العملاء/);
 m.querySelector('[name=follower_id]').value='cs2';m.querySelector('[name=due_on]').value='2026-12-10';m.querySelector('[name=note]').value='تحويل';
 await lastModal.save();await wait();
 assert.deepEqual(calls.filter(c=>c[1].p_action==='defer').pop()[1].p_payload,{visit_id:'v1',due_on:'2026-12-10',follower_id:'cs2',note:'تحويل'});
 assert.match(toasts.pop()[0],/مبالغ على المرضى/);
 // customer service closing (cannot collect): the window with «الباقي يتأجل» only; ✕ keeps it owed (nothing sent)
 role='customer_service';await w.SSMPDOwed.afterClose({c:ctx,workspace:'ws1',visit_id:'v1'});assert.equal(lastModal.el.querySelectorAll('[data-ow-choice]').length,1);
 const nDefer=calls.filter(c=>c[1].p_action==='defer').length;lastModal.el.querySelector('.modal-close').click();assert.equal(d.querySelector('.rx-modal'),null);
 assert.equal(calls.filter(c=>c[1].p_action==='defer').length,nDefer,'✕ sends nothing');
 // nothing owed / trial workspace → no window
 role='reception';due=0;lastModal=null;await w.SSMPDOwed.afterClose({c:ctx,workspace:'ws1',visit_id:'v1'});assert.equal(lastModal,null);due=550;
 await w.SSMPDOwed.afterClose({c:Object.assign({},ctx,{data:{workspace:{mode:'trial'}}}),workspace:'ws1',visit_id:'v1'});assert.equal(lastModal,null);
 // ── «💵 دفع مقدّم» ──
 assert.equal(w.SSMPDOwed.canPrepay(ctx,ctx.data.visits[0]),true);assert.equal(w.SSMPDOwed.canPrepay(ctx,ctx.data.visits[1]),false,'nothing left to execute');
 assert.equal(w.SSMPDOwed.canPrepay(ctx,Object.assign({},ctx.data.visits[0],{status:'completed'})),false);
 role='customer_service';assert.equal(w.SSMPDOwed.canPrepay(ctx,ctx.data.visits[0]),false,'customer service does not collect');role='reception';

 w.SSMPDOwed.prepay('v1',ctx);await new Promise(r=>setTimeout(r,20));assert.deepEqual(acts.pop().slice(0,2),['collect','']);
 const pm=d.querySelector('.rx-modal');assert.equal(pm.querySelector('[name=patient_id]').value,'p1');assert.equal(pm.querySelector('[name=amount]').value,'1200');
 assert.match(pm.querySelector('#rx-title').textContent,/دفع مقدّم — زيارة 53/);assert.match(pm.querySelector('[data-ow-prepay]').textContent,/مدفوع مقدّم.*يتخصم لوحده/);pm.remove();
 // ── wiring ──
 const look=fs.readFileSync('assets/js/reception/reception-look.js','utf8'),ws=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8'),vs=fs.readFileSync('assets/js/reception/reception-visit-supplies.js','utf8'),
  v2=fs.readFileSync('assets/js/today/today-operations-v2.js','utf8'),t1=fs.readFileSync('assets/js/today/today-operations.js','utf8'),idx=fs.readFileSync('index.html','utf8');
 assert.match(look,/SSMPDOwed\.canPrepay\(c,v\)\?plainBtn\('prepay',e\(v\.id\),'💵 دفع مقدّم'\)/);
 assert.match(ws,/action==='prepay'.*SSMPDOwed\.prepay\(id,context\(\)\)/);assert.match(ws,/SSMPDOwed\.decorate\(context\(\),section\)/);
 assert.equal((vs.match(/[;{]owed\(c,id\)/g)||[]).length,2,'both visit-card close paths');assert.equal((v2.match(/[;{]owedAfter\(c,id\)/g)||[]).length,2,'both today-board finish paths');
 assert.match(t1,/name==='visit_complete'&&!c\.sandbox&&window\.SSMPDOwed/);assert.match(idx,/assets\/js\/reception\/reception-owed\.js\?v=/);
 console.log('pay-before-after-dom: OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
