// ci:fast
// «🏠 مواصلات زيارة منزلية» (mig 20261215900000) — the screens, as the REAL RECEPTION role in a live workspace (rule 9), mocked RPC
// (the server rules are in tests/home-visit-transport-sql.cjs + the live dry-run):
//   · «صرف من مصروفات الوردية» → the new item: the receipt photo disappears, the home-visit picker appears (filled from 'home_visits',
//     searchable — rule 12), the note says «تكلفة على الزيارة»; no visit / short reason refused; the spend carries visit_id, no photo;
//     other items unchanged (photo still required for «توصيل ومواصلات»).
//   · the appointment card: «🏠 مواصلات … — تكلفة على المركز، مش على المريض» + net after it; no amounts without money scope.
//   · the finance review list: «🏠 الزيارة: <patient> — <file> · من غير إيصال».
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require('./helpers/page-jsdom.cjs');
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||10));
const HV=[{visit_id:'v1',appointment_id:'a1',patient:'مريض تجربة',file_no:'F-1042',services:'تركيب محلول',nurse:'سارة',status:'open'},
  {visit_id:'v2',appointment_id:'a2',patient:'مريض تاني',file_no:'F-0877',services:'كشف منزلي',nurse:'كريم',status:'open'}];
(async()=>{
 /* 1) the spend form */
 {const dom=new JSDOM('<!doctype html><body><div id="host"><div class="rx-actions"></div></div></body>',{runScripts:'outside-only'});
  const w=dom.window,d=w.document,calls=[];let saveFn=null;w.SSMPDToast={show:()=>{}};
  const items=[{key:'delivery',label:'توصيل ومواصلات'},{key:'tips',label:'إكراميات',no_receipt:true},{key:'home_transport',label:'🏠 مواصلات زيارة منزلية',no_receipt:true,needs_visit:true},{key:'other',label:'بند تاني'}];
  w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a))]);if(a.p_action==='status')return {data:{open:true,shift_id:'sh1',register:'درج مازن',allowance:500,max:200,spent:0,cash:2000,items,expenses:[]}};
     if(a.p_action==='home_visits')return {data:HV};return {data:{id:'q1',amount:a.p.amount}};},auth:{getUser:async()=>({data:{user:{id:'uid'}}})},storage:{from:()=>({upload:async p=>({data:{path:p}})})}}};
  w.SSMPDSelectSearch={scan:()=>{w.__scanned=(w.__scanned||0)+1;}};
  w.eval(fs.readFileSync('assets/js/reception/reception-shift-expenses.js','utf8'));
  const ctx={host:d.getElementById('host'),data:{workspace:{mode:'live'}},field:(n,t,type,v,extra)=>'<label>'+t+'<input name="'+n+'" type="'+(type||'text')+'" '+(extra||'')+'></label>',
   modal:(t,body,save)=>{const r=d.createElement('div');r.className='rx-modal';r.innerHTML='<h3>'+t+'</h3><button type="button" data-x aria-label="قفل">✕</button><form class="rx-form">'+body+'</form>';d.body.appendChild(r);saveFn=save;r.querySelector('[data-x]').onclick=()=>r.remove();return r;}};
  w.SSMPDShiftExpenses.decorate(ctx,'operations');await tick();
  d.querySelector('[data-rse-spend]').click();const m=d.querySelector('.rx-modal'),f=m.querySelector('form');
  const vb=f.querySelector('[data-rse-visit]');assert.ok(vb&&vb.hidden,'no visit picker for other items');
  f.querySelector('input[name=item][value=home_transport]').checked=true;f.dispatchEvent(new w.Event('change',{bubbles:true}));await tick(20);
  assert.equal(vb.hidden,false,'picker shown');assert.equal(f.querySelector('[data-rse-up]').hidden,true,'no receipt photo');assert.equal(f.querySelector('[data-rse-hvnote]').hidden,false);
  assert.equal(f.querySelector('[data-rse-noreceipt]').hidden,true,'not the tips note');assert.match(f.querySelector('[data-rse-hvnote]').textContent,/تكلفة على الزيارة/);
  assert.ok(calls.some(c=>c[1].p_action==='home_visits'),'list loaded');const sel=vb.querySelector('select');assert.equal(sel.getAttribute('data-searchable'),'','searchable (rule 12)');assert.ok(w.__scanned>0);
  assert.deepEqual([...sel.options].map(o=>o.value),['','v1','v2']);assert.match(sel.options[1].textContent,/مريض تجربة — F-1042 · تركيب محلول · سارة/);
  await assert.rejects(()=>saveFn({item:'home_transport',amount:'60',reason:'توكتوك رايح وجاي'},'k1'),/اختار الزيارة المنزلية/);
  await assert.rejects(()=>saveFn({item:'home_transport',amount:'60',visit_id:'v1',reason:'تك'},'k2'),/المشوار/);
  await saveFn({item:'home_transport',amount:'60',visit_id:'v1',reason:'توكتوك رايح وجاي للممرضة سارة'},'k3');
  const sp=calls.find(c=>c[1].p_action==='spend')[1].p;assert.deepEqual([sp.item,sp.amount,sp.visit_id,sp.receipt_path,sp.shift_id],['home_transport',60,'v1','','sh1']);
  // another item: picker hidden again, the photo back
  f.querySelector('input[name=item][value=delivery]').checked=true;f.dispatchEvent(new w.Event('change',{bubbles:true}));
  assert.equal(vb.hidden,true);assert.equal(f.querySelector('[data-rse-up]').hidden,false);
  await saveFn({item:'delivery',amount:'30',reason:'توصيل ورق',receipt:{name:'r.jpg',size:10,type:'image/jpeg'}},'k4');assert.equal(calls.filter(c=>c[1].p_action==='spend')[1][1].p.visit_id,undefined);
  m.querySelector('[data-x]').click();assert.equal(d.querySelector('.rx-modal'),null,'✕ closes (rule 10)');}
 /* 2) the card line */
 for(const hidden of [false,true]){const dom=new JSDOM('<!doctype html><body><article data-tl-card="a1"><h4>مريض تجربة</h4><footer></footer></article><article data-tl-card="a9"><footer></footer></article></body>',{runScripts:'outside-only',pretendToBeVisual:true});
  const w=dom.window,d=w.document,calls=[];w.SSMPDReception={ctx:()=>({workspace:'ws1',from:'2026-12-15',to:'2026-12-15'})};w.SSMPDMoney={format:v=>String(Number(v))};
  w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push([n,a]);return {data:{money_hidden:hidden,items:[{appointment_id:'a1',visit_id:'v1',at:'2026-12-15T09:18:00Z',by:'مازن',amount:hidden?null:60,visit_total:hidden?null:200,status:'approved'}]}};}}};
  w.eval(fs.readFileSync('assets/js/reception/reception-home-transport.js','utf8'));await w.SSMPDHomeTransport.refresh();
  const p=d.querySelector('[data-tl-card="a1"] [data-home-transport]');assert.ok(p,'line on the card');assert.equal(calls[0][0],'clinic_reception_home_transport');
  assert.match(p.textContent,/🏠 مواصلات: .*من درج مازن .*تكلفة على المركز، مش على المريض/);
  if(hidden)assert.doesNotMatch(p.textContent,/60|صافي/,'no amounts without money scope');else assert.match(p.textContent,/^🏠 مواصلات: 60 من درج مازن .* · صافي الزيارة بعد المواصلات 140 \(قبل الأتعاب\)$/);
  assert.equal(d.querySelector('[data-tl-card="a9"] [data-home-transport]'),null);assert.ok(!/[٠-٩]/.test(p.textContent),'English digits');}
 /* 3) the finance review list */
 {const dom=new JSDOM('<!doctype html><body></body>',{runScripts:'outside-only'});const w=dom.window;w.SSMPDToast={show:()=>{}};w.SSMPDDb={client:{rpc:async()=>({data:{}})}};
  w.eval(fs.readFileSync('assets/js/reception/reception-shift-expenses.js','utf8'));
  const h=w.SSMPDShiftExpenses._t.panelHtml({can_review:true,items:[],registers:[],expenses:[{id:'q1',at:'2026-12-15T09:18:00Z',amount:60,item:'🏠 مواصلات زيارة منزلية',reason:'🏠 مواصلات زيارة منزلية — توكتوك — زيارة مريض تجربة (F-1042)',receipt:'no-receipt',by:'مازن',register:'درج',post_review:'pending',visit:{appointment_id:'a1',patient:'مريض تجربة',file_no:'F-1042'}},
    {id:'q2',at:'2026-12-15T09:00:00Z',amount:20,item:'إكراميات',reason:'إكراميات — عامل',receipt:'no-receipt',by:'مازن',register:'درج',post_review:'pending'}]});
  const box=w.document.createElement('div');box.innerHTML=h;const hv=box.querySelectorAll('[data-rse-hv]');assert.equal(hv.length,1,'only the linked one');assert.match(hv[0].textContent,/🏠 الزيارة: مريض تجربة — F-1042 · من غير إيصال/);}
 console.log('PASS home-visit transport screens (reception, live): item → no photo + required searchable home-visit picker + note; guards; spend payload with visit_id; other items unchanged; ✕; card line + net, hidden without money scope; finance list shows the visit');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
