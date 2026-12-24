// ci:fast
// 20261224240000 on the screen: a desk claim in «فواتير ومطالبات الجهات» — «عرض وطباعة» opens the approved «فاتورة مطالبة», «تحصيل الجهة» sends the
// finance claim, a voided one offers nothing; the desk's request form stops offering claim types for a claim that is in the accounts. Invented data.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<body><button id="o">x</button><main></main></body>',{runScripts:'outside-only',url:'https://example.test/',pretendToBeVisual:true}),w=dom.window,doc=w.document;
const run=f=>w.eval(fs.readFileSync(f,'utf8')),tick=async()=>{for(let i=0;i<12;i++)await new Promise(r=>setTimeout(r,0));};
if(!w.crypto||!w.crypto.randomUUID)Object.defineProperty(w,'crypto',{value:require('node:crypto').webcrypto,configurable:true});
if(!w.crypto.randomUUID)w.crypto.randomUUID=()=>require('node:crypto').randomUUID();
const D=new Date().toISOString().slice(0,10),snap=(n,x)=>({desk_claim:true,invoice_id:'inv-'+n,reference:'RX-'+n,entity_id:'e1',entity_name:'جهة تجربة',patient_name:'مستفيد <b>تجربة</b>',medical_record_no:'MR-1',member_reference:'CARD-1',
 authorization_ref:'AUTH-7',doctor_name:'طبيب تجربة',specialty:'باطنة',service_category:'عيادات',service_name:'كشف تجربة',entity_service_name:'Trial visit',entity_service_code:'TV-1',service_date:D,total:300,patient_total:60,entity_total:240,
 lines:[{kind:'service',name:'كشف تجربة',quantity:1,unit:'خدمة',gross:320,discount:20,net:300,patient:60,entity:240}],payments:[{receipt_no:'R-9',method:'cash',reference:null,amount:60}],...x});
const access={can_create:true,can_view:true,can_review:true,can_terms:false,me:'a1'},calls=[];
w.SSMPDAuth={currentAdmin:{id:'a1'}};w.SSMPDDb={client:{rpc:async(name,args)=>{calls.push([name,args]);let data;
 if(name==='entity_claims_workspace')data={...access,entities:[{id:'e1',name:'جهة تجربة'}],contracts:[],batches:[],totals:{count:2,patient:60,remaining:240},
  invoices:[{invoice_id:'inv-1',claim_id:'k1',reference:'RX-1',service_date:D,snapshot:snap(1),remaining:240,batch_id:null,voided:false},{invoice_id:'inv-2',claim_id:null,reference:'RX-2',service_date:D,snapshot:snap(2),remaining:0,batch_id:null,voided:true}]};
 else if(name==='entity_claim_document')data={...snap(1),claim_id:'k1',access};else if(name==='entity_claim_name_mode')data={mode:'both',can_save:false};
 else if(name==='insurance_open_shifts')data=[];else if(name==='entity_claim_collect')data='r1';else throw Error('unexpected '+name);return {data,error:null};}}};
(async()=>{
 for(const f of ['assets/js/swnw-print.js','assets/js/reception/service-invoice-print.js','assets/js/finance/entity-claims-print.js','assets/js/finance/entity-claims.js'])run(f);
 w.SSMPDEntityClaims.open();await tick();
 const box=()=>doc.querySelector('.ec-body'),btn=(a,id)=>[...box().querySelectorAll('[data-ec="'+a+'"]')].filter(b=>!id||b.dataset.id===id);
 assert.equal(btn('invoice').length,2);assert.equal(btn('collect').length,1,'the voided one cannot be collected');assert.equal(btn('collect')[0].dataset.id,'k1');
 const pick=[...box().querySelectorAll('[data-choose]')];assert.deepEqual([...pick].map(x=>x.disabled),[false,true],'only the live claim can go in a batch');
 // «عرض وطباعة» → the approved layout, with the approval number and the patient's receipt
 btn('invoice','inv-1')[0].click();await tick();const h=()=>doc.querySelector('iframe.ec-preview').srcdoc;
 assert.deepEqual({...calls.find(c=>c[0]==='entity_claim_document')[1]},{p_kind:'invoice',p_id:'inv-1'});
 for(const t of ['فاتورة مطالبة — عيادات','RX-1','AUTH-7','CARD-1','R-9','المطلوب من الجهة','Trial visit — كشف تجربة (TV-1)','طبيب تجربة'])assert(h().includes(t),t);
 assert(!h().includes('<b>تجربة</b>')&&h().includes('&lt;b&gt;'),'names are escaped');assert(!/[٠-٩]/.test(h()),'English digits');
 btn('name-mode','center')[0].click();assert(!h().includes('Trial visit'));
 // a claim billed from the accounts keeps its own document
 assert(w.SSMPDEntityDocuments.html('invoice',{...snap(3),desk_claim:undefined}).includes('فاتورة خدمة'));
 btn('back')[0].click();await tick();
 // «تحصيل الجهة»
 btn('collect','k1')[0].click();await tick();const f=box().querySelector('form');assert.equal(f.elements.amount.value,'240');f.elements.reference.value='TR-1';f.reportValidity=()=>true;f.dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();
 const col=calls.find(c=>c[0]==='entity_claim_collect')[1];assert.equal(col.p_claim,'k1');assert.equal(col.p_amount,240);assert(col.p_token);
 doc.querySelector('.ec-head button').click();assert.equal(doc.querySelector('.ec-overlay'),null,'✕ closes');
 // the desk's request form
 run('assets/js/reception/reception-controls.js');const esc=v=>String(v==null?'':v);
 const form=claims=>{doc.querySelectorAll('.rx-modal').forEach(n=>n.remove());const c={esc,money:v=>String(v),btn:()=>'',stamp:v=>v,field:(n,t,ty,v)=>'<label>'+t+'<input name="'+n+'" value="'+esc(v)+'"></label>',select:(n,t,rows)=>'<label>'+t+'<select name="'+n+'"><option value="">اختر</option>'+rows.map(r=>'<option value="'+r[0]+'">'+r[1]+'</option>').join('')+'</select></label>',lookup:(l,i)=>i,
   modal:(t,b)=>{const r=doc.createElement('form');r.className='rx-modal';r.innerHTML=b;doc.body.append(r);return r;},command:async()=>({}),data:{workspace:{mode:'live'},patients:[],shifts:[],locations:[],payments:[],invoices:[],orders:[],requests:[],can_review:true,claims}};
  w.SSMPDReceptionControls.act('request','',c);const r=doc.querySelector('.rx-modal'),k=r.querySelector('[name="kind"]');return {kinds:[...k.options].map(o=>o.value).filter(v=>v.startsWith('claim_')),subjects(){k.value='claim_payment';k.onchange();return [...r.querySelector('[name="subject_id"]').options].map(o=>o.value).filter(Boolean);}};};
 const L={id:'c1',status:'ready',authorization_ref:'A1',snapshot:{finance_claim_id:'k1'}},U={id:'c2',status:'ready',authorization_ref:'A2',snapshot:{}},O={id:'c3',status:'settled',authorization_ref:'A3',snapshot:{}};
 assert.equal(form([L]).kinds.length,0,'all in the accounts: the types go');assert.equal(form([L,O]).kinds.length,0,'only a finished one is left');
 const m=form([L,U]);assert.equal(m.kinds.length,5);assert.deepEqual(m.subjects(),['c2'],'only the one still on the desk path');assert.equal(form([U]).kinds.length,5);assert.equal(form([]).kinds.length,5,'nothing linked: as before');
 console.log('desk-claims-entity-dues-dom ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
