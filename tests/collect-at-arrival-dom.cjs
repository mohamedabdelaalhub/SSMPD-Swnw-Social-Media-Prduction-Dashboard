// ci:fast
// «التحصيل عند الوصول» (arrival-collect.js): after «وصل» the window opens (reception only, live, something to collect) → «حصّل X» =
// normal «تسجيل تحصيل» as credit (no «تنفيذ»); «هيدفع بعدين» needs a reason (mandatory) → RPC; ✕ sends nothing; today-board cards
// «⚠ مستني تحصيل» (حصّل / اكتب السبب) and «مدفعش عند الوصول — السبب»; the old card «تحصيل» = money only; ONE combined receipt offer
// after the last «حصّل»; wiring in reception-workspace / today board / index.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const dom=new JSDOM('<body><div id="board" data-journey-root></div></body>',{runScripts:'outside-only',url:'https://x.test/'}),w=dom.window,d=w.document;
 const calls=[],acts=[],toasts=[],prints=[];let role='reception',toCollect=300,invoiceIds=[],paid=0;
 const info=()=>({visit_id:'v1',appointment_id:'a1',patient_id:'p1',patient_name:'سارة تجريبية',file_no:'F1',visit_no:53,to_collect:toCollect,paid,credit:0,invoice_ids:invoiceIds,
  lines:[{name:'كشف باطنة',discount:40,patient:300,covered:false}]});
 w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};w.SSMPDAuth={};Object.defineProperty(w.SSMPDAuth,'currentAdmin',{get:()=>({role})});w.SSMPDRoles={rolesOf:()=>[role]};
 w.SSMPDDb={client:{rpc:async(fn,a)=>{calls.push([fn,a.p_action,JSON.parse(JSON.stringify(a.p_payload))]);
   if(a.p_action==='due')return {data:info()};
   if(a.p_action==='board')return {data:{rows:[{appointment_id:'a1',visit_id:'v1',state:'waiting'},{appointment_id:'a2',visit_id:'v2',state:'pay_later',reason_code:'insurance_pending'},{appointment_id:'a3',visit_id:'v3',state:'paid'}]}};
   return {data:{ok:true}};}}};
 w.SSMPDReceptionModules={act:(a,id)=>{acts.push(JSON.parse(JSON.stringify([a,id,w.SSMPDCollectVisit&&w.SSMPDCollectVisit.pending])));
  if(a==='collect'){const m=d.createElement('div');m.className='modal-backdrop rx-modal';m.innerHTML='<section class="modal"><h3 id="rx-title">تسجيل تحصيل</h3><button type="button" class="modal-close">×</button><form><select name="patient_id"><option value="">-</option><option value="p1">F1</option></select><input name="amount"></form></section>';d.body.appendChild(m);}
  return true;}};
 w.SSMPDCollectVisit={pending:null};w.SSMPDPatientInvoicePrint={print:async(ws,v)=>{prints.push([ws,v]);}};
 w.eval(fs.readFileSync('assets/js/reception/arrival-collect.js','utf8'));
 w.eval(fs.readFileSync('assets/js/reception/reception-arrived-collect.js','utf8'));
 const AC=w.SSMPDArrivalCollect,sleep=ms=>new Promise(r=>setTimeout(r,ms));let last=null;
 const ctx={workspace:'ws1',data:{workspace:{id:'ws1',mode:'live'},invoices:[{id:'i1'},{id:'i2'}],visits:[{id:'v1',appointment_id:'a1'}],orders:[{id:'o1',visit_id:'v1',status:'ordered'}]},
  modal:(title,body,save,onSaved,opts)=>{if(d.querySelector('.rx-modal'))return null;const m=d.createElement('div');m.className='modal-backdrop rx-modal';
   m.innerHTML='<section class="modal" role="dialog"><header><h3 id="rx-title">'+title+'</h3><button type="button" class="modal-close" aria-label="إغلاق">×</button></header><form>'+body+'<footer><button type="submit">'+((opts&&opts.ok)||'حفظ')+'</button><button type="button" data-rx-cancel>'+((opts&&opts.cancel)||'إلغاء')+'</button></footer></form></section>';
   d.body.appendChild(m);m.querySelector('.modal-close').onclick=()=>m.remove();
   last={el:m,title,save:async()=>{const v={};new w.FormData(m.querySelector('form')).forEach((x,k)=>v[k]=x);const r=await save(v);m.remove();onSaved&&onSaved(r);return r;}};return m;}};
 const clear=()=>d.querySelectorAll('.rx-modal').forEach(x=>x.remove());
 // 1) after «وصل» (reception workspace command hook) → «تحصيل عند الوصول»
 AC.onCommand('arrive',{id:'a1'},ctx);await sleep(150);
 assert.equal(last.title,'تحصيل عند الوصول');let m=last.el;assert.ok(m.querySelector('.modal-close'),'✕');
 assert.match(m.textContent,/كشف باطنة/);assert.match(m.textContent,/المطلوب دلوقتي300/);
 assert.equal(m.querySelector('[data-ac-reason]').hidden,true);assert.equal(m.querySelector('footer [type=submit]').hidden,true,'no «كمّل» before «هيدفع بعدين»');
 // «حصّل 300» → normal «تسجيل تحصيل» for the patient as credit, nothing executed
 m.querySelector('[data-ac="collect"]').click();await sleep(150);
 assert.deepEqual(acts.pop().slice(0,2),['collect','']);let f=d.querySelector('.rx-modal form');
 assert.equal(f.elements.patient_id.value,'p1');assert.equal(f.elements.amount.value,'300');assert.match(d.querySelector('.rx-modal [data-ac-credit]').textContent,/مدفوع مقدّم.*مفيش خدمة بتتنفذ/);
 assert.equal(calls.filter(c=>c[1]==='execute').length,0);clear();
 // «هيدفع بعدين» → reason mandatory
 await AC.afterArrive({c:ctx,appointment_id:'a1'});m=last.el;m.querySelector('[data-ac="later"]').click();
 assert.equal(m.querySelector('[data-ac-reason]').hidden,false);assert.equal(m.querySelector('footer [type=submit]').hidden,false);
 await assert.rejects(()=>last.save(),/اختار سبب/);
 m.querySelector('[name=reason_code][value=other]').checked=true;await assert.rejects(()=>last.save(),/اكتب السبب/);
 m.querySelector('[name=reason_text]').value='هيحوّل من موبايل ابنه';await last.save();
 assert.deepEqual(calls.filter(c=>c[1]==='pay_later').pop()[2],{visit_id:'v1',reason_code:'other',reason_text:'هيحوّل من موبايل ابنه'});
 await AC.afterArrive({c:ctx,appointment_id:'a1'});last.el.querySelector('[name=reason_code][value=after_consult]').checked=true;await last.save();
 assert.deepEqual(calls.filter(c=>c[1]==='pay_later').pop()[2],{visit_id:'v1',reason_code:'after_consult'});
 // ✕ → nothing recorded
 const nPL=calls.filter(c=>c[1]==='pay_later').length;await AC.afterArrive({c:ctx,appointment_id:'a1'});last.el.querySelector('.modal-close').click();
 assert.equal(d.querySelector('.rx-modal'),null);assert.equal(calls.filter(c=>c[1]==='pay_later').length,nPL);
 // not for customer service, not when nothing to collect, not in a trial workspace
 last=null;role='customer_service';await AC.afterArrive({c:ctx,appointment_id:'a1'});assert.equal(last,null);role='reception';
 toCollect=0;await AC.afterArrive({c:ctx,appointment_id:'a1'});assert.equal(last,null);toCollect=300;
 await AC.afterArrive({c:Object.assign({},ctx,{data:{workspace:{mode:'trial'}}}),appointment_id:'a1'});assert.equal(last,null);
 // 2) today board cards
 const board=d.getElementById('board');board.innerHTML=['a1','a2','a3','a4'].map((id,i)=>'<article class="journey-card" data-appointment="'+id+'"><span class="journey-badge-'+(i<3?'waiting':'expected')+'"></span><div class="journey-card-actions"></div></article>').join('');
 AC.decorateBoard(board,ctx);await sleep(30);
 assert.match(board.querySelector('[data-appointment="a1"] [data-ac-card]').textContent,/⚠ مستني تحصيل — لسه محدش كتب سبب.*حصّل.*اكتب السبب/);
 assert.match(board.querySelector('[data-appointment="a2"] [data-ac-card]').textContent,/مدفعش عند الوصول — مستني موافقة التأمين/);
 assert.equal(board.querySelector('[data-appointment="a3"] [data-ac-card]'),null,'paid');assert.equal(board.querySelector('[data-appointment="a4"] [data-ac-card]'),null,'not arrived');
 AC.decorateBoard(board,ctx);assert.equal(board.querySelectorAll('[data-ac-card]').length,2,'no duplicates');
 board.querySelector('[data-appointment="a1"] [data-ac-board="reason"]').click();await sleep(30);
 assert.equal(last.title,'اكتب سبب «هيدفع بعدين»');assert.equal(last.el.querySelector('[data-ac="collect"]'),null);assert.equal(last.el.querySelector('[data-ac-reason]').hidden,false);clear();
 invoiceIds=['i1','i2'];board.querySelector('[data-appointment="a1"] [data-ac-board="collect"]').click();await sleep(30);
 assert.deepEqual(acts.pop(),['collect-invoice','i1',{fixed:'i1',ids:['i1','i2']}],'executed invoices → normal visit «حصّل»');invoiceIds=[];
 role='customer_service';board.innerHTML=board.innerHTML.replace(/<div class="ac-card"[\s\S]*?<\/div>/g,'');AC.state.boardAt=0;AC.decorateBoard(board,ctx);await sleep(30);assert.equal(board.querySelectorAll('[data-ac-card]').length,0,'customer service: no card buttons');role='reception';
 // 3) the old «تحصيل» on the arrived card: money only — no «تنفيذ»
 const r=await w.SSMPDArrivedCollect.run('a1',()=>Object.assign({command:async a=>{calls.push(['cmd',a]);}},ctx));
 assert.equal(r,'credit');assert.equal(calls.filter(c=>c[0]==='cmd').length,0,'nothing executed');assert.deepEqual(acts.pop().slice(0,2),['collect','']);clear();
 toCollect=0;assert.equal(await w.SSMPDArrivedCollect.run('a1',()=>ctx),'paid');assert.match(toasts.pop()[0],/مسدّدة بالكامل/);toCollect=300;
 // 4) ONE combined receipt after the last «حصّل»
 AC.expectPrint('ws1','v1','p1');AC.onCommand('collect',{patient_id:'p9'},ctx);await sleep(30);assert.equal(d.querySelector('[data-ac-print]'),null,'another patient');
 AC.onCommand('collect_multi',{patient_id:'p1'},ctx);await sleep(30);assert.equal(d.querySelector('[data-ac-print]'),null,'still something left');
 toCollect=0;paid=800;AC.onCommand('collect_multi',{patient_id:'p1'},ctx);await sleep(150);
 m=d.querySelector('[data-ac-print]');assert.ok(m,'print offer');assert.equal(last.title,'الزيارة مسدّدة ✓');assert.ok(m.querySelector('.modal-close'),'✕');
 await last.save();assert.deepEqual(prints.pop(),['ws1','v1']);
 // the ONE visit paper shows the arrival money (credit) with its own receipt and the difference
 {const W2=new JSDOM('',{runScripts:'outside-only'}).window;W2.eval(fs.readFileSync('assets/js/reception/patient-invoice-print.js','utf8'));
  const html=W2.SSMPDPatientInvoicePrint.documentHtml({invoice_no:'INV-2026-000053',service_date:'2026-12-04',patient:{name:'سارة تجريبية',file_no:'F1',phone:'01000000000'},
   lines:[{no:1,service:'كشف باطنة',doctor:'د. تجريبي',department:'الباطنة',price:500,discount:200,net:300,insurer:0},{no:2,service:'جلسة',doctor:'د. تجريبي',department:'الباطنة',price:300,discount:0,net:300,insurer:0}],
   payments:[{receipt_no:'RC-2026-000141',method:'cash',reference:null,amount:300,kind:'credit',note:'دفعة عند الوصول (مدفوع مقدّم)'},{receipt_no:'RC-2026-000188',method:'pos',reference:'778899',amount:300},{receipt_no:null,method:'credit',amount:50,kind:'credit',note:'من رصيد سابق للمريض'}],
   totals:{net:600,insurer:0,paid:650,due:0},printed_by:'زينة',printed_at:'2026-12-04T12:40:00Z'});
  assert.match(html,/RC-2026-000141[\s\S]*دفعة عند الوصول \(مدفوع مقدّم\)[\s\S]*RC-2026-000188/,'arrival + difference on one paper');
  assert.match(html,/رصيد سابق[\s\S]*من رصيد سابق للمريض/);assert.ok(!/[٠-٩]/.test(html.replace(/<style[\s\S]*?<\/style>/g,'')),'English digits');}
 // wiring
 const src=f=>fs.readFileSync(f,'utf8');
 assert.match(src('assets/js/reception/reception-workspace.js'),/SSMPDArrivalCollect\.onCommand\(action,payload,context\(\)\)/);
 assert.match(src('assets/js/today/today-operations.js'),/name==='arrive'&&!c\.sandbox&&window\.SSMPDArrivalCollect/);
 assert.equal((src('assets/js/today/today-operations.js').match(/SSMPDArrivalCollect\.afterArrive\(\{c:c,workspace:c\.workspace,appointment_id:id\}\)/g)||[]).length,2,'«وصل — اختار الخدمة الأول» paths');
 assert.match(src('assets/js/today/today-operations-v2.js'),/SSMPDArrivalCollect\.decorateBoard\(r,lastContext\)/);
 assert.match(src('assets/js/reception/reception-owed.js'),/diffCollect\(c,ws,v\)/);
 assert.match(src('index.html'),/assets\/js\/reception\/arrival-collect\.js\?v=/);
 console.log('collect-at-arrival-dom: OK');
})().catch(e=>{console.error(e);process.exitCode=1;});
