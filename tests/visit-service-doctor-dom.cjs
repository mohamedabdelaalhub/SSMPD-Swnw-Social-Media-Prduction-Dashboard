// ci:fast
// «الخدمة والدكتور مع بعض» (owner 2026-12-12 «نفّذ», visit 498: «الأشعة مربوطة بدكتور محمد رشاد باي ديفولت» + «الخدمة اللي في الشريحة
// الأولى بتكون اختفت»). The real reception screen (every reception script of index.html, in order), a LIVE workspace, as RECEPTION:
//  * «حجز موعد» (reception-workspace.js): choosing the القسم «الاشعة» before a service picks NO doctor by itself; choosing «أشعة أسنان»
//    lists the dentists who do it; changing the القسم afterwards KEEPS the service (and its doctors); the doctor card the user clicks is sent.
//  * «إضافة خدمة للزيارة» (reception-services.js + reception-visit-doctors.js): once «أشعة أسنان» is chosen only the doctors who do it are listed
//    and the visit's own doctor is chosen; «حفظ» sends clinic_reception_command order_add with that doctor. ✕ closes both windows.
// Sample data only.
const ROOT=require('path').join(__dirname,'..');process.chdir(ROOT);
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const services=[
 {id:'s1',code:'0000001',name:'كشف أسنان',department:'الاسنان',price:250,minutes:20},
 {id:'s3',code:'0000003',name:'حشو عصب',department:'الاسنان',price:500,minutes:30},
 {id:'s5',code:'0000005',name:'أشعة أسنان',department:'الاشعة',price:300,minutes:15},
 {id:'s6',code:'0000006',name:'سونار',department:'الاشعة',price:400,minutes:20}];
const providers=[{id:'pr',name:'د. أشعة',department:'الاشعة'},{id:'pd1',name:'د. نور',department:'الاسنان'},{id:'pd2',name:'د. هبة',department:'الاسنان'}];
const now=Date.now();
const avail=providers.map(p=>({provider_id:p.id,starts_at:new Date(now-3600e3).toISOString(),ends_at:new Date(now+8*3600e3).toISOString()}));
const snap={workspace:{id:'w',mode:'live'},patients:[{id:'pt',file_no:'1',name:'مريض تجريبي'}],services,providers,availability:avail,appointments:[],
 visits:[{id:'v1',visit_no:498,patient_id:'pt',status:'open',opened_at:new Date(now-1800e3).toISOString()}],
 orders:[{id:'o1',visit_id:'v1',service_id:'s1',provider_id:'pd1',status:'ordered',price:250,quantity:1,discount:0,snapshot:{name:'كشف أسنان'}}],
 invoices:[],payments:[],packages:[],can_manage:false,
 provider_service_scopes:{pd1:['0000005'],pd2:['0000005']},provider_departments:{},basic_service_ids:[],service_later:[]};
const html=fs.readFileSync('index.html','utf8');
const js=[...html.matchAll(/src="(assets\/js\/[^"?]+)/g)].map(m=>m[1]).filter(f=>/\/reception\/|patients\/doctor-grades\.js|latin-digits\.js|\/select-search\.js$/.test(f));
if(!js.includes('assets/js/reception/reception-visit-doctors.js'))js.push('assets/js/reception/reception-visit-doctors.js'); // index.html is generated after merge
const d=new JSDOM('<main id="root"></main>',{url:'https://reception.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=d.window,errors=[],cmds=[];
Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.confirm=()=>true;w.alert=m=>errors.push('alert '+m);
w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.includes('reception')};
w.SSMPDDb={client:{rpc:async()=>({data:null,error:{message:'n/a'}})},receptionWorkspaces:async()=>[{id:'w',mode:'live'}],receptionBootstrap:async()=>'w',receptionSnapshot:async()=>JSON.parse(JSON.stringify(snap)),receptionCommand:async(ws,a,p)=>{cmds.push([ws,a,p]);return {id:'x'};}};
for(const f of js){try{w.eval(fs.readFileSync(f,'utf8'));}catch(e){errors.push('load '+f+': '+e.message);}}
const q=s=>w.document.querySelector(s),qa=s=>[...w.document.querySelectorAll(s)],wait=async(fn,what)=>{for(let n=0;n<300;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('timeout '+(what||''));};
const tick=()=>new Promise(r=>setTimeout(r,50));
w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'),'sections');if(q('[data-guide-skip]'))q('[data-guide-skip]').click();

// ---------- «حجز موعد» ----------
q('[data-rx-section="appointments"]').click();await tick();
(q('[data-rx-action="book"]')||q('.rx-tl-book')).click();await tick();
const chooser=q('[data-nb-chooser] [data-nb-pick="book"]');if(chooser){chooser.click();await tick();}
await wait(()=>q('.rx-modal form [name=provider_id]'),'booking window');await tick();
const f=q('.rx-modal form'),prov=()=>f.elements.provider_id.value,provs=()=>[...f.elements.provider_id.options].filter(o=>o.value).map(o=>o.value).sort();
const type=(s,v)=>{const e=q(s);e.focus();e.value=v;e.dispatchEvent(new w.Event('input',{bubbles:true}));};
const pickSvc=async t=>{type('#rx-svc-q',t);await tick();q('#rx-svc-list [data-i="0"]').dispatchEvent(new w.MouseEvent('mousedown',{bubbles:true,cancelable:true}));await tick();};
const setDept=async v=>{const ds=q('[data-rx-dept]');ds.value=v;ds.dispatchEvent(new w.Event('change',{bubbles:true}));await tick();};
await setDept('الاشعة');
assert.deepEqual(provs(),['pr'],'only the radiology doctor before a service');
assert.equal(prov(),'','no doctor picked by itself before a service (was: the only doctor of «الاشعة»)');
await pickSvc('أشعة أسنان');assert.equal(f.elements.service_id.value,'s5');
assert.deepEqual(provs(),['pd1','pd2','pr'],'«أشعة أسنان» lists the dentists who do it');
assert.equal(prov(),'','still nothing picked: the doctor is chosen by the user');
const card=q('[data-bw-doc="pd2"]')||null;if(card)card.click();else{f.elements.provider_id.value='pd2';f.elements.provider_id.dispatchEvent(new w.Event('change',{bubbles:true}));}await tick();
assert.equal(prov(),'pd2','the clicked doctor');
await setDept('الاسنان');
assert.equal(f.elements.service_id.value,'s5','changing the القسم keeps the chosen service');
assert(q('#rx-svc-q').value.includes('أشعة أسنان'),'its name stays in the box');
assert.equal(prov(),'pd2','and the chosen doctor');
await setDept('الاشعة');await pickSvc('سونار');assert.equal(f.elements.service_id.value,'s6');assert.deepEqual(provs(),['pr']);assert.equal(prov(),'pr','one doctor for the service: picked');
await setDept('الاسنان');assert.equal(f.elements.service_id.value,'s6','still kept');assert.deepEqual(provs(),['pr'],'its own doctor, not the القسم\'s');
await pickSvc('حشو');assert.equal(f.elements.service_id.value,'s3');assert.deepEqual(provs(),['pd1','pd2']);assert.equal(prov(),'','an auto-picked doctor is re-checked when the service changes');
assert(!fs.readFileSync('assets/js/reception/reception-workspace.js','utf8').includes('هتتحجز ورا'),'«بعد» wording, not «ورا»');
q('.rx-modal .modal-close').click();await tick();assert.equal(q('.rx-modal'),null,'✕ closes the booking window');

// ---------- «إضافة خدمة للزيارة» ----------
if(q('[data-rx-action="back"]')&&!q('[data-rx-section="visits"]'))q('[data-rx-action="back"]').click();
await wait(()=>q('[data-rx-section="visits"]'),'visits tab');q('[data-rx-section="visits"]').click();
await wait(()=>q('[data-rx-action="visit-detail"][data-id="v1"]'),'visit row');q('[data-rx-action="visit-detail"][data-id="v1"]').click();
await wait(()=>q('[data-rx-action="order_add"][data-id="v1"]'),'order_add button');q('[data-rx-action="order_add"][data-id="v1"]').click();
await wait(()=>q('.rx-modal [name="service_id"]')&&q('.rx-modal [data-vad]'),'order_add form');
const m=q('.rx-modal form'),docs=()=>[...m.elements.provider_id.options].filter(o=>o.value).map(o=>o.value).sort();
assert.equal(m.elements.provider_id.value,'','no doctor before the service');
assert(q('.rx-modal [data-vad-hint]').textContent.includes('اختار الخدمة الأول'));
m.elements.service_id.value='s5';m.elements.service_id.dispatchEvent(new w.Event('change',{bubbles:true}));await tick();
assert.deepEqual(docs(),['pd1','pd2','pr'],'only the doctors who do «أشعة أسنان»');
assert.equal(m.elements.provider_id.value,'pd1','the visit\'s own doctor is chosen');
m.elements.service_id.value='s6';m.elements.service_id.dispatchEvent(new w.Event('change',{bubbles:true}));await tick();
assert.deepEqual(docs(),['pr'],'سونار: its doctor only');assert.equal(m.elements.provider_id.value,'pr');
m.elements.service_id.value='s5';m.elements.service_id.dispatchEvent(new w.Event('change',{bubbles:true}));await tick();
m.elements.provider_id.value='pd2';m.elements.provider_id.dispatchEvent(new w.Event('change',{bubbles:true}));
m.querySelector('[type=submit]').click();await wait(()=>cmds.some(c=>c[1]==='order_add'),'order_add sent');
const sent=cmds.find(c=>c[1]==='order_add');assert.equal(sent[0],'w');assert.equal(sent[2].visit_id,'v1');assert.equal(sent[2].service_id,'s5');assert.equal(sent[2].provider_id,'pd2');
if(q('.rx-modal')){q('.rx-modal .modal-close').click();await tick();}assert.equal(q('.rx-modal [data-vad]'),null,'✕ / save closes the window');
assert.equal(errors.length,0,errors.join(' | '));
console.log('PASS service + doctor together: booking keeps the service on a القسم change, no doctor before a service, X-ray → dentists; «إضافة خدمة للزيارة» lists only the doctors who do the service, visit doctor first, order_add sent (reception, live)');
process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
