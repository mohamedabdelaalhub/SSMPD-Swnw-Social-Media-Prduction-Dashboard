// ci:fast
// Orthodontic installment plan (owner 2026-12-16, mig 20261216570000) — real reception-controls / -services / -workspace /
// -ortho-plan, live workspace, synthetic data. Clicks: sale form deposit + lab cost, «التقويم خلص بدري» (manager only),
// the lab-cost line on the plan card, and the soft guard when executing a visit that is not prepaid.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
const svc={id:'ort',code:'ORT1',name:'تقويم ثابت',department:'الاسنان',price:10000,minutes:30,bom:[]};
const lines=[1,2,3,4].map(n=>({id:'e'+n,visit_no:n,quantity:1,used:n===1?1:0,recognized:n===1?2500:0,allocated_value:2500,snapshot:{name:'تقويم ثابت',code:'ORT1'}}));
const pkg={id:'pk',patient_id:'pt',template_id:'tp',name:'خطة تقويم',status:'active',payment_schedule:'visit',contract_price:10000,visits:4,funded:2500,recognized:2500,
 paid:1000,due:1500,lab_cost:3000,terms:'تقويم',expires_on:'2030-01-01',lines,installments:[]};
const base={workspace:{id:'w',mode:'live'},patients:[{id:'pt',file_no:'1',name:'مريض تجربة',credit:0,due:1500}],services:[svc],
 providers:[{id:'dr',name:'د.تقويم',department:'الاسنان',active:true}],templates:[{id:'tp',code:'ORTHO',name:'خطة تقويم',price:10000,visits:1,validity_days:730,orthodontic:true,active:true}],
 appointments:[],visits:[{id:'v2',patient_id:'pt',status:'open'}],orders:[{id:'o2',visit_id:'v2',entitlement_id:'e2',status:'ordered',price:2500,quantity:1,discount:0,provider_id:'dr',snapshot:{name:'تقويم ثابت',code:'ORT1',department:'الاسنان',bom:[]}}],
 packages:[pkg],invoices:[],items:[],locations:[],suppliers:[],purchases:[],agreements:[],entities:[],shifts:[],registers:[],
 plan_amendments_enabled:true,ortho_finish_enabled:true,ortho_lab_taken:{pk:2500},attended_package_visits:{}};
const boot=async(role,manage)=>{const d=new JSDOM('<main id="root"></main>',{url:'https://reception.test/',runScripts:'outside-only'}),w=d.window,errors=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'me',role}};w.SSMPDRoles={canSeeTab:()=>true};const sent=[];
 const s=JSON.parse(JSON.stringify(base));s.can_manage=manage;
 w.SSMPDDb={receptionBootstrap:async()=>'w',receptionSnapshot:async()=>JSON.parse(JSON.stringify(s)),receptionCommand:async(ws,a,p)=>{sent.push({a,p});return {id:'new'};},client:{rpc:async()=>({data:null,error:{message:'x'}})}};
 for(const f of ['reception/reception-controls','reception/reception-services','reception/reception-workspace','reception/reception-ortho-plan'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const q=x=>w.document.querySelector(x),wait=async fn=>{for(let n=0;n<200;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('Wait failed: '+w.document.body.textContent.slice(0,300));};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));const skip=q('[data-guide-skip]');if(skip)skip.click();
 return {w,q,wait,errors,sent};};
const act=(t,a,id)=>{const b=t.q('[data-rx-action="'+a+'"]'+(id?'[data-id="'+id+'"]':''));assert(b,'missing button '+a);b.click();};
const set=(t,n,v)=>{const el=t.q('.rx-modal [name="'+n+'"]');assert(el,'missing field '+n);el.value=v;el.dispatchEvent(new t.w.Event('input',{bubbles:true}));el.dispatchEvent(new t.w.Event('change',{bubbles:true}));};
const submit=async t=>{const f=t.q('.rx-modal form');assert(f,'no form');f.dispatchEvent(new t.w.Event('submit',{bubbles:true,cancelable:true}));await new Promise(r=>setTimeout(r,30));};

// manager: plan card shows the lab line + «التقويم خلص بدري»
let t=await boot('super_admin',true);
t.q('[data-rx-section="packages"]').click();act(t,'package-detail','pk');
assert(t.q('[data-rx-ortho-lab]'),'lab line');assert(t.q('[data-rx-ortho-lab]').textContent.includes('3,000')||t.q('[data-rx-ortho-lab]').textContent.includes('3000'));
assert(t.q('[data-rx-ortho-lab]').textContent.includes('باقي'));
act(t,'ortho-finish','pk');
assert(t.q('.rx-modal').textContent.includes('هتتجمع في زيارة 2'),'merge preview');
assert(t.q('.rx-modal [data-rx-cancel]')||t.q('.rx-modal [data-rx-close]')||t.q('.rx-modal [aria-label]'),'close / ✕ (rule 10)');
set(t,'provider_id','dr');set(t,'reason','الدكتور أكد إن التقويم خلص بدري');await submit(t);
assert.deepEqual(JSON.parse(JSON.stringify(t.sent.at(-1))),{a:'ortho_finish_early',p:{package_id:'pk',provider_id:'dr',reason:'الدكتور أكد إن التقويم خلص بدري'}});
assert.deepEqual(t.errors,[]);

// manager: sale form — deposit pre-filled 25%, typed 1000, lab cost 3000 → sent in orthodontic_terms, first line = 1000
t=await boot('super_admin',true);
t.q('[data-rx-section="packages"]').click();act(t,'package_sell');set(t,'patient_id','pt');set(t,'template_id','tp');
t.q('[data-rx-orthodontic]').click();
const start=t.q('[data-rx-start]');start.value=day;start.dispatchEvent(new t.w.Event('change',{bubbles:true}));
assert.equal(t.q('.rx-modal [name="ortho_deposit"]').value,'2500.00','default suggestion 25%');
set(t,'ortho_visits','4');set(t,'ortho_deposit','1000');set(t,'ortho_lab_cost','3000');
t.q('[data-rx-start]').closest('fieldset').querySelector('button').click();
const amounts=Array.from(t.w.document.querySelectorAll('[data-field="amount"]'),el=>el.value);
assert.deepEqual(amounts,['1000.00','2250.00','2250.00','2250.00','2250.00']);
await submit(t);
const sale=t.sent.find(x=>x.a==='package_sell');assert(sale,'sale sent');
assert.equal(sale.p.orthodontic_terms.deposit,'1000');assert.equal(sale.p.orthodontic_terms.lab_cost,'3000');
assert.deepEqual(t.errors,[]);

// reception (no manage): no «التقويم خلص بدري» button (server refuses it)
t=await boot('reception',false);
t.q('[data-rx-section="packages"]').click();act(t,'package-detail','pk');
assert(!t.q('[data-rx-action="ortho-finish"]'),'hidden without manage');

// soft guard: executing visit 2 (2500) with 0 prepaid left → warning + required confirmation
t=await boot('super_admin',true);
const r=t.q('#root');t.w.SSMPDOrthoPlan.execute(r,{data:JSON.parse(JSON.stringify({...base,can_manage:true})),money:x=>String(x)},base.orders[0]);
const box=t.q('[data-rx-ortho-unfunded]');assert(box,'warning shown');assert(box.textContent.includes('2500'));
assert(box.querySelector('[name="ortho_unfunded_ok"]').required,'confirmation required');
console.log('PASS ortho plan DOM: deposit + lab cost sent, early finish (manager only), lab line, unfunded soft guard.');
process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
