// ci:fast
// An accountant, without the review right, sees the claims that came from the desk and nothing that the server would refuse: no «تحصيل», not in a batch, not in the settlement list. A financial manager keeps every button.
// Invented data; the server's own answer to an accountant is proven in tests/desk-claims-entity-dues-sql.cjs.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<body><main></main></body>',{runScripts:'outside-only',url:'https://example.test/',pretendToBeVisual:true}),w=dom.window,doc=w.document;
const run=f=>w.eval(fs.readFileSync(f,'utf8')),tick=async()=>{for(let i=0;i<12;i++)await new Promise(r=>setTimeout(r,0));};
if(!w.crypto||!w.crypto.randomUUID)Object.defineProperty(w,'crypto',{value:require('node:crypto').webcrypto,configurable:true});
if(!w.crypto.randomUUID)w.crypto.randomUUID=()=>require('node:crypto').randomUUID();
const D=new Date().toISOString().slice(0,10),snap=(n,desk)=>({...(desk?{desk_claim:true}:{}),invoice_id:'inv-'+n,reference:(desk?'RX-':'F-')+n,entity_id:'e1',entity_name:'جهة تجربة',patient_name:'مستفيد تجربة',service_name:'كشف تجربة',service_date:D,total:300,patient_total:60,entity_total:240,lines:[],payments:[]});
const ACC={id:'a1',active:true,roles:['accountant'],role:'accountant',module_permissions:[{module_key:'accounting',can_view:true,can_create:true}]},FM={...ACC,id:'a2',roles:['financial_manager'],role:'financial_manager',module_permissions:[{module_key:'accounting',can_view:true,can_create:true,can_update:true}]};
let access={can_create:true,can_view:true,can_review:false,can_terms:false,me:'a1'};const calls=[],took=n=>calls.filter(c=>c[0]===n);
const line=(k,n)=>({claim_id:k,invoice_id:'inv-'+n,reference:'RX-'+n,patient_name:'مستفيد تجربة',service_name:'كشف تجربة',claimed_amount:240,entity_total:240,current_remaining:240});
const batch=(id,by)=>({id,reference:id,entity_name:'جهة تجربة',status:'draft',created_by:by,revision:0,period_from:D,period_to:D,remaining:240,lines:[line('k1',1)],adjustments:[],attachments:[],access});
w.SSMPDAuth={currentAdmin:ACC};w.SSMPDMoney={format:v=>String(v)};w.SSMPDToast={show(){}};
w.SSMPDDb={financeInsuranceAction:async p=>{calls.push(['insurance_action',p]);return 'x';},client:{rpc:async(name,args)=>{calls.push([name,args]);let data;
 if(name==='entity_claims_workspace')data={...access,entities:[{id:'e1',name:'جهة تجربة'}],contracts:[],batches:[],totals:{count:2,patient:120,remaining:480},
  invoices:[1,2].map(n=>({invoice_id:'inv-'+n,claim_id:'k'+n,reference:(n===1?'RX-':'F-')+n,service_date:D,snapshot:snap(n,n===1),remaining:240,batch_id:null,voided:false}))};
 else if(name==='entity_claim_document')data=batch(args.p_id,args.p_id==='MINE'?'a1':'a2');else if(name==='entity_claim_name_mode')data={mode:'both',can_save:false};else if(name==='insurance_open_shifts')data=[];
 else if(name==='insurance_workspace')data={contracts:[{id:'c1',entity_name:'جهة تجربة'}],plans:[],price_lists:[],accounts:[]};
 else if(name==='insurance_claims_workspace')data={claims:[{id:'k1',invoice_id:null,reference:'RX-1',amount:240,collected_amount:0,remaining:240,status:'open'},{id:'k2',invoice_id:'inv-2',reference:'F-2',amount:240,collected_amount:0,remaining:240,status:'open'}]};
 else data='ok';return {data,error:null};}}};
const body=()=>doc.querySelector('.ec-body'),btn=(a,id)=>[...body().querySelectorAll('[data-ec="'+a+'"]')].filter(b=>!id||b.dataset.id===id),press=async(a,id)=>{const b=btn(a,id);assert.equal(b.length,1,'one button '+a);b[0].click();await tick();};
const send=async v=>{const f=body().querySelector('form.ec-panel')||body().querySelector('form');for(const [k,x] of Object.entries(v)){assert(f.elements[k],k);f.elements[k].value=x;}f.reportValidity=()=>true;f.querySelectorAll('[type=checkbox]').forEach(c=>{c.checked=true;});f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await tick();};
const open=async()=>{doc.querySelector('.ec-overlay')?.remove();w.SSMPDEntityClaims.open();await tick();const f=body().querySelector('[data-filters]'),s=f&&f.querySelector('select');if(s){s.value='e1';f.reportValidity=()=>true;f.dispatchEvent(new w.Event('submit',{cancelable:true,bubbles:true}));await tick();}};
// the accounts' insurance tab: «معالجة مطالبة أو تحصيلها»
const settle=rev=>{let m=null;const h={esc:v=>String(v==null?'':v),money:v=>String(v),btn:(a,i,t)=>'<button data-a="'+a+'">'+t+'</button>',table:()=>'',field:(n,t)=>'<label>'+t+'<input name="'+n+'"></label>',select:(n,t,rows)=>'<label>'+t+'<select name="'+n+'">'+rows.map(r=>'<option value="'+r[0]+'">'+r[1]+'</option>').join('')+'</select></label>',
  modal:(t,html,go)=>{doc.querySelector('.fc-modal')?.remove();const r=doc.createElement('div');r.className='fc-modal';r.innerHTML='<form>'+html+'</form>';doc.body.append(r);m={form:r.firstChild,go};}},
  d={can_create:true,can_review:rev,insurance_claims:[{id:'k1',desk_claim_id:'d1',invoice_id:null,reference:'RX-1',due:240},{id:'k2',desk_claim_id:null,invoice_id:'inv-2',reference:'F-2',due:240}],insurance_actions:[]};
 assert(w.SSMPDFinanceControls.panel('insurance',d,h).includes('data-a="insurance-action"'));w.SSMPDFinanceControls.act('insurance-action','',d,h);return {ids:[...m.form.elements.claim.options].map(o=>o.value),go:v=>m.go(v,'t1')};};
const collects=async who=>{w.SSMPDAuth.currentAdmin=who;doc.querySelectorAll('.insurance-modal-backdrop').forEach(n=>n.remove());w.SSMPDInsurance.open();await tick();await tick();return [...doc.querySelectorAll('#ins-claims [data-collect]')];};
(async()=>{
 for(const f of ['assets/js/roles.js','assets/js/swnw-print.js','assets/js/finance/entity-claims-print.js','assets/js/finance/entity-claims.js','assets/js/finance/finance-controls.js','assets/js/finance/insurance-contracts.js'])run(f);
 const note=()=>body().querySelector('[data-ec-view-only]'),pick=()=>[...body().querySelectorAll('[data-choose]')].map(x=>x.disabled);
 await open();assert.equal(btn('invoice').length,2,'both are shown and printed');assert.equal(btn('collect','k1').length,0);assert.equal(btn('collect','k2').length,1,'a finance invoice as before');assert.deepEqual(pick(),[true,false]);assert(note());
 await press('collect','k2');await send({amount:'100',reference:'TR-1'});assert.equal(took('entity_claim_collect')[0][1].p_claim,'k2');
 await open();const c=body().querySelector('[data-choose="k2"]');c.checked=true;c.onchange();await press('prepare');await send({reference:'CLM-1'});assert.deepEqual([...took('entity_claim_batch_command')[0][1].p_payload.claim_ids],['k2']);
 assert.deepEqual(settle(false).ids,['k2']);assert.deepEqual((await collects(ACC)).map(x=>x.dataset.collect),['k2']);
 access={...access,can_review:true,me:'a2'};await open();assert.equal(btn('collect').length,2);assert.deepEqual(pick(),[false,false]);assert.equal(note(),null);assert.deepEqual(settle(true).ids,['k1','k2']);assert.deepEqual((await collects(FM)).map(x=>x.dataset.collect),['k1','k2']);
 console.log('desk-claims-accountant-dom ok');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
