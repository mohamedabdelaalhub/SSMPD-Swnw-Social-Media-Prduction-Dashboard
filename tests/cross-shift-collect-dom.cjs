// ci:fast
// «الفلوس اتسلمت في وردية حد تاني» UI (owner 2026-12-17, mockup #1542 screens 5–7). Real reception scripts, live workspace, reception
// role, server mocked at the RPC boundary (clinic_reception_cross_shift). Clicks: the visit button → shift list (search) → pick →
// amount → «سجّل» (request payload) and ✕; the inbox «أيوه استلمتها» / «لأ» (reason) for the shift owner; «سوّيها» / «ارفض» for the
// accounts; the visit badge «مستنية تأكيد وردية …».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const now=Date.now(),iso=t=>new Date(t).toISOString();
const snap=()=>({workspace:{id:'w',mode:'live'},can_manage:false,
 patients:[{id:'pA',file_no:'1042',name:'مريض أ',credit:0,due:0}],services:[{id:'s1',code:'L1',name:'جلسة ليزر',department:'الجلدية',price:450,minutes:20}],providers:[{id:'dr',name:'د.جلدية',department:'الجلدية'}],
 appointments:[{id:'a1',patient_id:'pA',status:'arrived',starts_at:iso(now-3600e3),ends_at:iso(now-1800e3)}],
 visits:[{id:'vA',appointment_id:'a1',patient_id:'pA',status:'completed',visit_no:1,opened_by:'me',opened_at:iso(now-3000e3)}],
 orders:[{id:'oA',visit_id:'vA',service_id:'s1',status:'completed',price:450,quantity:1,discount:0,snapshot:{name:'جلسة ليزر'}}],
 invoices:[{id:'iA',visit_id:'vA',patient_id:'pA',kind:'service',amount:450,due:450,description:'جلسة ليزر'}],payments:[],
 shifts:[],registers:[],people:[{id:'me',name:'موظفة الصبح'}],actors:[],items:[],locations:[],templates:[],packages:[],requests:[],entities:[],suppliers:[],purchases:[],agreements:[]});
async function boot(listResp){const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test/',runScripts:'outside-only'}),w=dom.window,errors=[],calls=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true};
 const shifts=[{id:'shN',cashier_id:'n',cashier:'موظفة الليل',status:'open',opened_at:iso(now-10*3600e3)},{id:'shE',cashier_id:'e',cashier:'موظفة المسا',status:'submitted',opened_at:iso(now-20*3600e3),closed_at:iso(now-12*3600e3)}];
 w.SSMPDDb={receptionBootstrap:async()=>'w',receptionSnapshot:async()=>snap(),receptionCommand:async()=>({id:'x'}),
  client:{rpc:async(n,a)=>{if(n!=='clinic_reception_cross_shift')return {data:null,error:{message:'x'}};calls.push(a);
   if(a.p_action==='shifts')return {data:shifts,error:null};if(a.p_action==='list')return {data:listResp,error:null};if(a.p_action==='decide'&&a.p_payload.approve&&!a.p_payload.mode&&a.p_payload.id==='r3b')return {data:null,error:{message:'التسوية الأوتوماتيك مش ممكنة: no case — اختار b1 أو b2 أو ارفض'}};return {data:{id:'r1',status:'pending'},error:null};}}};
 for(const f of ['lazy-load','reception/reception-owed','reception/reception-got-money','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=x=>w.document.querySelector(x),wait=async fn=>{for(let n=0;n<200;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('wait: '+fn.toString().slice(0,80)+' | '+errors.join(';'));};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));const sk=q('[data-guide-skip]');if(sk)sk.click();
 const sec=q('[data-rx-section="operations"]');if(sec)sec.click();await wait(()=>ctx&&ctx.data&&ctx.data.orders);
 return {w,q,wait,errors,calls,ctx:()=>ctx};}
const tick=()=>new Promise(r=>setTimeout(r,30));

// screens 5–6: the visit button → list → search → pick the night shift → amount → «سجّل»
let t=await boot({for_me:[],mine:[],visits:{},queue:[]});
t.ctx().act('visit-detail','vA');await t.wait(()=>t.q('.rx-modal'));
let b=t.q('[data-rx-action="got_money_other"][data-id="vA"]');assert(b,'«الفلوس اتسلمت في وردية حد تاني» on a visit that owes');b.click();
await t.wait(()=>t.q('[data-gm-shift]'));assert.equal(t.w.document.querySelectorAll('[data-gm-shift]').length,2);
const qi=t.q('[data-gm-q]');qi.value='الليل';qi.dispatchEvent(new t.w.Event('input',{bubbles:true}));assert.equal(t.w.document.querySelectorAll('[data-gm-shift]').length,1,'search (rule 12)');
t.q('[data-gm-shift="shN"]').click();await t.wait(()=>t.q('[data-gm-send]'));
assert.equal(t.q('[data-gm-amt]').value,'450');assert(t.q('[data-gm-other]').textContent.includes('مش على ورديتك'));
t.q('[data-gm-send]').click();await tick();
const req=t.calls.find(c=>c.p_action==='request');assert(req,'request sent');assert.deepEqual(JSON.parse(JSON.stringify(req.p_payload)),{visit_id:'vA',shift_id:'shN',amount:450,method:'cash'});
assert(!t.q('[data-gm-other]'),'closed after sending');
// ✕ on the picker
t.w.SSMPDGotMoney.other('vA',t.ctx());await t.wait(()=>t.q('[data-gm-other] [data-gm-close]'));t.q('[data-gm-other] [data-gm-close]').click();assert(!t.q('[data-gm-other]'),'✕ (rule 10)');

// screen 7: the night cashier's inbox — «أيوه استلمتها» / «لأ» (reason); the accounts' «سوّيها» / «ارفض»
const L={for_me:[{id:'r1',amount:450,file_no:'1042',presser:'موظفة الصبح',created_at:iso(now-600e3)},{id:'r2',amount:200,file_no:'2210',presser:'موظفة الصبح',created_at:iso(now-500e3)}],
 mine:[],visits:{vA:{status:'pending',cashier:'موظفة الليل',amount:450}},queue:[{id:'r3',amount:300,status:'confirmed_closed',cashier:'موظفة المسا',presser:'موظفة الصبح'},{id:'r4',amount:100,status:'pending',cashier:'موظفة المسا',presser:'موظفة الصبح'}]};
t=await boot(L);t.w.SSMPDGotMoney.decorate(t.ctx(),'operations');await t.wait(()=>t.q('[data-gm-inbox]'));
t.q('[data-gm-yes="r1"]').click();await tick();assert(t.calls.some(c=>c.p_action==='confirm'&&c.p_payload.id==='r1'));
t.q('[data-gm-no="r2"]').click();await t.wait(()=>t.q('[data-gm-reason]'));t.q('[data-gm-why-ok]').click();assert(t.q('[data-gm-reason]'),'reason required');
t.q('[data-gm-why]').value='مستلمتش حاجة';t.q('[data-gm-why-ok]').click();await tick();assert(t.calls.some(c=>c.p_action==='deny'&&c.p_payload.reason==='مستلمتش حاجة'));
t.q('[data-gm-ok="r3"]').click();await tick();assert(t.calls.some(c=>c.p_action==='decide'&&c.p_payload.id==='r3'&&c.p_payload.approve===true));
t.q('[data-gm-ref="r4"]').click();await t.wait(()=>t.q('[data-gm-reason]'));t.q('[data-gm-why]').value='مفيش إثبات';t.q('[data-gm-why-ok]').click();await tick();
assert(t.calls.some(c=>c.p_action==='decide'&&c.p_payload.id==='r4'&&c.p_payload.approve===false&&c.p_payload.note==='مفيش إثبات'));
// auto settlement impossible → the accountant picks b1 / b2
t.w.document.querySelector('[data-gm-ok="r3"]').setAttribute('data-gm-ok','r3b');t.q('[data-gm-ok="r3b"]').click();await t.wait(()=>t.q('[data-gm-modes]'));
assert(t.q('[data-gm-modes] [data-gm-close]'),'✕');t.q('[data-gm-mode="b1"]').click();await tick();
assert(t.calls.some(c=>c.p_action==='decide'&&c.p_payload.id==='r3b'&&c.p_payload.mode==='b1'));
// the reason window has ✕
t.q('[data-gm-no="r2"]').click();await t.wait(()=>t.q('[data-gm-reason] [data-gm-close]'));t.q('[data-gm-reason] [data-gm-close]').click();assert(!t.q('[data-gm-reason]'));
// the visit badge
t.ctx().act('visit-detail','vA');await t.wait(()=>t.q('[data-gm-paid]'));assert(t.q('[data-gm-paid]').textContent.includes('مستنية تأكيد وردية موظفة الليل'));
assert(!t.q('[data-rx-action="got_money_other"][data-id="vA"]'),'no second request while one waits');
console.log('PASS cross-shift collect DOM: list + search + pick + amount → request; ✕; inbox yes / no (reason) / accounts settle / refuse; badge.');
process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
