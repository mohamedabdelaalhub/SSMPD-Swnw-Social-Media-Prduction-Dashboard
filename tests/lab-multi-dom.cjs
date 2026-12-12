// ci:fast
// «＋ خدمات متعددة» (owner 2026-12-02 «موافق على التحاليل مرة واحدة»): role RECEPTION (Mazen), LIVE workspace, 12 lab tests + 2 others.
// Real reception-workspace.js + reception-services.js + reception-look.js + select-search.js + multi-service-pick.js; sample data only.
//  1) «تفاصيل الزيارة» (open visit) shows «＋ خدمات متعددة» next to «+ إضافة خدمة» (kept) and «إنهاء الزيارة» (kept);
//  2) the window: ✕, search by Arabic name (ة/ه, أ/ا, Arabic digits), English code, «التحاليل» first / «كل الخدمات»;
//  3) tick 11, drop one by its ✕ chip → basket 10 + total; doctor = the lab by default; «أضف الكل (10)»;
//  4) 10 order_add one after the other on the SAME visit (visit_id, service, lab, quantity 1) — a refused line shows its reason and
//     stays in the basket, the rest go on; ✕ → reload + the visit window reopens;
//  5) all good → the window closes by itself + toast; no doctor → message, nothing sent; Esc closes;
//  6) the booking window: «☑ اختر كذا خدمة مرة واحدة» → 10 «خدمة إضافية» rows (walk-in: «نفس الزيارة»), the booking window stays.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{const d=new JSDOM('<main id="root"></main>',{url:'https://r.test/',runScripts:'outside-only'}),w=d.window,errors=[];Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));w.HTMLElement.prototype.scrollIntoView=function(){};w.requestAnimationFrame=f=>setTimeout(f,0);
w.SSMPDAuth={currentAdmin:{id:'mazen',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true,rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
try{w.localStorage.setItem('swnw-reception-guide-v2:mazen:live','done');}catch(e){}
const LAB=[['L01','صورة دم كاملة CBC',150],['L02','سكر صائم',40],['L03','سكر فاطر',40],['L04','وظائف كبد',220],['L05','وظائف كلى',200],['L06','دهون ثلاثية',90],['L07','كوليسترول',80],['L08','غدة درقية TSH',180],['L09','فيتامين د',450],['L10','هيموجلوبين سكري',160],['L11','حمض البوليك',70],['L12','تحليل بول كامل',60]];
const svc=([code,name,price])=>({id:'s-'+code,code,name,department:'التحاليل',price,minutes:10});
const OPENED=new Date().toISOString();
const snap={workspace:{id:'w',mode:'live'},can_manage:false,patients:[{id:'pt',file_no:'F-1',name:'مريضة تجريبية',due:0,credit:0}],
 services:LAB.map(svc).concat([{id:'s-X1',code:'X1',name:'كشف باطنة',department:'الباطنة',price:300,minutes:15},{id:'s-X2',code:'X2',name:'سونار بطن',department:'الأشعة',price:400,minutes:20}]),
 providers:[{id:'dr',name:'د. باطنة',department:'الباطنة'},{id:'lab',name:'معمل التحاليل',department:'التحاليل'}],
 availability:[],appointments:[],visits:[{id:'v1',visit_no:'V-1',patient_id:'pt',status:'open',opened_at:OPENED}],orders:[],invoices:[],packages:[],catalog_unavailable:[],shifts:[],registers:[],consultation_scopes:{},provider_service_scopes:{}};
const cmds=[],toasts=[];let loads=0,refuse='s-L05';
w.SSMPDDb={receptionWorkspaces:async()=>[{id:'w',mode:'live'}],receptionBootstrap:async()=>'w',receptionSnapshot:async()=>{loads++;return JSON.parse(JSON.stringify(snap));},
 receptionCommand:async(ws,a,p)=>{cmds.push([a,JSON.parse(JSON.stringify(p))]);if(a==='order_add'){if(p.service_id===refuse)throw new Error('الخدمة دي متسجلة على نفس الزيارة');const s=snap.services.find(x=>x.id===p.service_id);snap.orders.push({id:'o-'+cmds.length,visit_id:p.visit_id,service_id:p.service_id,provider_id:p.provider_id,quantity:1,price:s.price,status:'ordered',snapshot:{name:s.name,code:s.code}});return {id:'o-'+cmds.length};}return {id:'x'};},
 client:{rpc:async()=>({data:{},error:null})}};
w.SSMPDToast={show:m=>toasts.push(m)};w.alert=m=>errors.push('alert: '+m);
for(const f of ['select-search','reception/multi-service-pick','reception/reception-services','reception/reception-look','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
const q=s=>w.document.querySelector(s),qa=s=>[...w.document.querySelectorAll(s)],sleep=ms=>new Promise(r=>setTimeout(r,ms));
const wait=async(f,why)=>{for(let i=0;i<300;i++){if(f())return;await sleep(10);}throw Error('timeout '+(why||'')+': '+((q('.mp-backdrop')||q('.rx-modal')||w.document.body).textContent.slice(0,300)));};
let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'),'screen');if(q('[data-guide-skip]'))q('[data-guide-skip]').click();
q('[data-rx-section="operations"]').click();await wait(()=>ctx&&ctx.data,'context');
const type=v=>{const i=q('.mp-backdrop [data-mp-search]');i.value=v;i.dispatchEvent(new w.Event('input',{bubbles:true}));};
const shown=()=>qa('.mp-backdrop .mp-it').map(x=>x.querySelector('input').dataset.mpId);
const openVisit=async()=>{ctx.act('visit-detail','v1');await wait(()=>q('.rx-modal [data-rx-action="order_add_multi"]'),'visit window');};
// 1) the button sits next to the kept ones
await openVisit();
const vm=q('.rx-modal');assert.equal(vm.querySelector('[data-rx-action="order_add_multi"]').textContent,'＋ خدمات متعددة');
assert.ok(vm.querySelector('[data-rx-action="order_add"][data-id="v1"]'),'«+ إضافة خدمة» kept');assert.ok(vm.querySelector('[data-rx-action="visit_close"][data-id="v1"]'),'«إنهاء الزيارة» kept');
vm.querySelector('[data-rx-action="order_add_multi"]').click();await wait(()=>q('.mp-backdrop'),'picker');
assert.equal(q('.rx-modal'),null,'the visit window gave its place to the picker');
// 2) the window, ✕, the lab first, search
const mp=q('.mp-backdrop');assert.ok(mp.querySelector('[data-mp-close]'),'✕');assert.match(mp.querySelector('#mp-title').textContent,/إضافة خدمات متعددة للزيارة V-1/);
assert.equal(shown().length,12,'«التحاليل» shows the 12 lab tests');assert.equal(mp.querySelector('[data-mp-dept="lab"]').getAttribute('aria-pressed'),'true');
assert.match(mp.querySelector('[data-mp-count]').textContent,/^12 خدمة/);
type('سكر');assert.deepEqual(shown().sort(),['s-L02','s-L03','s-L10']);
type('صوره');assert.deepEqual(shown(),['s-L01'],'ة/ه');
type('cbc');assert.deepEqual(shown(),['s-L01'],'English');type('l09');assert.deepEqual(shown(),['s-L09'],'code');type('L٠٤');assert.deepEqual(shown(),['s-L04'],'Arabic digits');
type('سونار');assert.deepEqual(shown(),['s-X2'],'a typed search looks in every department');type('مفيش كده');assert.match(mp.querySelector('[data-mp-list]').textContent,/مفيش خدمة بالاسم ده/);
type('');mp.querySelector('[data-mp-dept="all"]').click();assert.equal(shown().length,14,'«كل الخدمات»');assert.deepEqual(shown().slice(0,12).sort(),LAB.map(x=>'s-'+x[0]).sort(),'lab first');
mp.querySelector('[data-mp-dept="lab"]').click();assert.equal(shown().length,12);
// 3) tick 11, drop one with its ✕ chip
const ok=mp.querySelector('[data-mp-ok]');assert.ok(ok.disabled,'nothing picked → disabled');assert.equal(ok.textContent,'أضف الكل (0)');
for(const id of LAB.slice(0,11).map(x=>'s-'+x[0])){const cb=mp.querySelector('[data-mp-id="'+id+'"]');cb.checked=true;cb.dispatchEvent(new w.Event('change',{bubbles:true}));}
assert.equal(mp.querySelector('[data-mp-n]').textContent,'11');
mp.querySelector('[data-mp-drop="s-L11"]').click();assert.equal(mp.querySelector('[data-mp-n]').textContent,'10');assert.equal(mp.querySelector('[data-mp-id="s-L11"]').checked,false,'unticked in the list too');
type('سكر');assert.ok(mp.querySelector('[data-mp-id="s-L02"]').checked,'ticks survive a search');type('');
const total=LAB.slice(0,10).reduce((a,x)=>a+x[2],0);assert.equal(mp.querySelector('[data-mp-total]').textContent,total.toLocaleString('en-US')+' ج.م');
assert.equal(mp.querySelectorAll('[data-mp-chips] .mp-ch').length,10);assert.equal(ok.textContent,'أضف الكل (10)');assert.equal(ok.disabled,false);
assert.equal(mp.querySelector('[data-mp-provider]').value,'lab','the lab by default');
// 4) «أضف الكل (10)»: 10 order_add in order on the same visit; L05 refused with its reason, stays in the basket
ok.click();await wait(()=>mp.querySelectorAll('[data-mp-results] li').length===10,'10 results');
const adds=cmds.filter(c=>c[0]==='order_add').map(c=>c[1]);
assert.deepEqual(adds,LAB.slice(0,10).map(x=>({visit_id:'v1',service_id:'s-'+x[0],provider_id:'lab',quantity:1})));
const res=[...mp.querySelectorAll('[data-mp-results] li')];assert.equal(res.filter(x=>x.classList.contains('is-ok')).length,9);
assert.match(mp.querySelector('[data-mp-results] .is-bad').textContent,/وظائف كلى — الخدمة دي متسجلة على نفس الزيارة/);
assert.ok(q('.mp-backdrop'),'stays open with a refused line');assert.equal(mp.querySelector('[data-mp-n]').textContent,'1');assert.equal(ok.textContent,'أضف الكل (1)');
const l0=loads;mp.querySelector('[data-mp-close]').click();assert.equal(q('.mp-backdrop'),null,'✕ closes');
await wait(()=>loads>l0&&q('.rx-modal [data-rx-action="order_add_multi"]'),'reload + the visit window reopens');
assert.equal(snap.orders.length,9);assert.ok(/وظائف كبد/.test(q('.rx-modal').textContent),'the added tests show in the visit');
// 5) all good → closes by itself + toast; no doctor → message, nothing sent; Esc closes
refuse=null;q('.rx-modal [data-rx-action="order_add_multi"]').click();await wait(()=>q('.mp-backdrop'),'picker 2');
let m2=q('.mp-backdrop');for(const id of ['s-L11','s-L12']){const cb=m2.querySelector('[data-mp-id="'+id+'"]');cb.checked=true;cb.dispatchEvent(new w.Event('change',{bubbles:true}));}
m2.querySelector('[data-mp-provider]').value='';const before=cmds.length;m2.querySelector('[data-mp-ok]').click();await sleep(20);
assert.equal(cmds.length,before,'no doctor → nothing sent');assert.match(m2.querySelector('[data-mp-results]').textContent,/اختار الطبيب أو الجهة المنفذة الأول/);
m2.querySelector('[data-mp-provider]').value='lab';m2.querySelector('[data-mp-ok]').click();await wait(()=>!q('.mp-backdrop'),'closes by itself');
assert.deepEqual(cmds.slice(before).map(c=>c[1].service_id),['s-L11','s-L12']);assert.ok(toasts.includes('اتضاف 2 على الزيارة'));
await wait(()=>q('.rx-modal [data-rx-action="order_add_multi"]'),'visit reopened');
q('.rx-modal [data-rx-action="order_add_multi"]').click();await wait(()=>q('.mp-backdrop'),'picker 3');
q('.mp-backdrop').dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));assert.equal(q('.mp-backdrop'),null,'Esc closes');
q('.mp-backdrop')||0;const cancelOpen=()=>{ctx.act('order_add_multi','v1');};cancelOpen();await wait(()=>q('.mp-backdrop'),'picker 4');q('.mp-backdrop [data-mp-cancel]').click();assert.equal(q('.mp-backdrop'),null,'«إلغاء» closes');
// 6) the booking window (walk-in): 10 picks → 10 «خدمة إضافية» rows, the booking window stays
if(q('.rx-modal'))q('.rx-modal .modal-close').click();
q('[data-rx-action="back"]')&&q('[data-rx-action="back"]').click();await sleep(30);q('[data-rx-section="appointments"]').click();await wait(()=>q('[data-rx-action="book"]'),'appointments');
q('[data-rx-action="book"]').click();await wait(()=>q('.rx-modal [data-mp-booking]'),'booking picker button');
const set=(n,v)=>{const e=q('.rx-modal [name="'+n+'"]');e.value=v;e.dispatchEvent(new w.Event('change',{bubbles:true}));};
set('patient_id','pt');set('service_id','s-L01');set('provider_id','lab');const wi=q('.rx-modal [name=walk_in]');wi.checked=true;wi.dispatchEvent(new w.Event('change'));
assert.equal(q('.rx-modal [data-mp-booking]').textContent,'☑ اختر كذا خدمة مرة واحدة');assert.ok(q('.rx-modal [data-rx-add-extra]'),'«+ إضافة خدمة» kept');
q('.rx-modal [data-mp-booking]').click();await wait(()=>q('.mp-backdrop'),'booking picker');const m3=q('.mp-backdrop');assert.ok(m3.querySelector('[data-mp-close]'));assert.equal(m3.querySelector('[data-mp-provider]'),null,'no doctor box in booking (each row has its own)');
const picks=LAB.slice(1,11).map(x=>'s-'+x[0]);for(const id of picks){const cb=m3.querySelector('[data-mp-id="'+id+'"]');cb.checked=true;cb.dispatchEvent(new w.Event('change',{bubbles:true}));}
assert.equal(m3.querySelector('[data-mp-ok]').textContent,'ضيفهم للحجز (10)');m3.querySelector('[data-mp-ok]').click();await wait(()=>!q('.mp-backdrop'),'closed');
const rows=qa('.rx-modal [data-rx-extra]');assert.equal(rows.length,10);assert.deepEqual(rows.map(r=>r.querySelector('[data-x-service]').value),picks);
await sleep(20);rows.forEach(r=>assert.match(r.querySelector('[data-x-note]').textContent,/نفس الزيارة/));assert.ok(q('.rx-modal'),'the booking window stays');
assert.equal(cmds.filter(c=>c[0]==='walk_in'||c[0]==='book').length,0,'nothing booked before «حفظ»');
assert.deepEqual(errors,[]);console.log('PASS lab multi-pick (reception, live): button next to the kept ones, ✕/Esc/إلغاء, Arabic/English/code/Arabic-digit search, lab first, basket 10 + total + ✕ chips, lab doctor default, 10 order_add on the same visit with a refused line reported and kept, reload + visit reopens, no-doctor message, booking window gets 10 extra rows');
})().catch(e=>{console.error(e);process.exit(1);});
