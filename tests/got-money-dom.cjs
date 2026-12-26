// ci:fast
// «💰 استلمت فلوس» + «خدمات مفتوحة عندك» (owner 2026-12-17, mockup #1542). Real reception scripts (lazy-load, controls, services,
// workspace, look, owed, got-money, peer-handover), live workspace, reception role, synthetic data. Clicks every new button:
// the visit button (advance → «دفع مقدّم» form on the presser's shift; due invoice → the visit's «حصّل»), «مدفوعة ✓», the handover
// list («الفلوس معايا» / «ماتدفعتش لسه» / ✕ / «كمّل التسليم» soft and with the hard flag), and the hook in «سلّم».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict'),{webcrypto}=require('crypto');
(async()=>{
const now=Date.now(),iso=t=>new Date(t).toISOString();
const base=()=>({workspace:{id:'w',mode:'live'},can_manage:false,
 patients:[{id:'pA',file_no:'1042',name:'مريض أ',credit:0,due:0},{id:'pB',file_no:'2210',name:'مريض ب',credit:600,due:0},{id:'pC',file_no:'3118',name:'مريض ج',credit:0,due:250}],
 services:[{id:'s1',code:'L1',name:'جلسة ليزر',department:'الجلدية',price:450,minutes:20}],providers:[{id:'dr',name:'د.جلدية',department:'الجلدية'}],
 appointments:[{id:'a1',patient_id:'pA',status:'arrived',starts_at:iso(now-3600e3),ends_at:iso(now-1800e3)},{id:'a2',patient_id:'pB',status:'arrived',starts_at:iso(now-3600e3),ends_at:iso(now-1800e3)},{id:'a3',patient_id:'pC',status:'arrived',starts_at:iso(now-3600e3),ends_at:iso(now-1800e3)}],
 visits:[{id:'vA',appointment_id:'a1',patient_id:'pA',status:'open',visit_no:1,opened_by:'me',opened_at:iso(now-3000e3)},
         {id:'vB',appointment_id:'a2',patient_id:'pB',status:'open',visit_no:2,opened_by:'me',opened_at:iso(now-2900e3)},
         {id:'vC',appointment_id:'a3',patient_id:'pC',status:'completed',visit_no:3,opened_by:'me',opened_at:iso(now-2800e3)}],
 orders:[{id:'oA',visit_id:'vA',service_id:'s1',status:'ordered',price:450,quantity:1,discount:0,snapshot:{name:'جلسة ليزر'}},
         {id:'oB',visit_id:'vB',service_id:'s1',status:'ordered',price:600,quantity:1,discount:0,snapshot:{name:'كشف'}},
         {id:'oC',visit_id:'vC',service_id:'s1',status:'completed',price:250,quantity:1,discount:0,snapshot:{name:'كشف أطفال'}}],
 invoices:[{id:'iC',visit_id:'vC',patient_id:'pC',kind:'service',amount:250,due:250,description:'كشف أطفال'}],
 payments:[{id:'payB',patient_id:'pB',amount:600,method:'cash',created_by:'me',created_at:iso(now-2000e3)}],
 shifts:[{id:'sh',status:'open',cashier_id:'me',opened_at:iso(now-4*3600e3),register_id:'r'}],registers:[{id:'r',name:'خزينة الاستقبال',direction:'both'}],
 people:[{id:'me',name:'موظفة الليل'}],actors:[{id:'me',name:'موظفة الليل'}],items:[],locations:[],templates:[],packages:[],requests:[],entities:[],suppliers:[],purchases:[],agreements:[]});
const t0={fail:false},settle=()=>new Promise(r=>setTimeout(r,30));
async function boot(extra){const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test/',runScripts:'outside-only'}),w=dom.window,errors=[];
 Object.defineProperty(w,'crypto',{value:webcrypto});w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={canSeeTab:()=>true};const sent=[];const s=Object.assign(base(),extra||{});
 w.SSMPDDb={receptionBootstrap:async()=>'w',receptionSnapshot:async()=>JSON.parse(JSON.stringify(s)),receptionCommand:async(ws,a,p)=>{sent.push({a,p});return {id:'new'};},client:{rpc:async(n,a)=>n==='clinic_reception_arrival'&&!t0.fail?{data:require('./helpers/pays-now.cjs')(s)(a),error:null}:{data:null,error:{message:'x'}}}};
 for(const f of ['lazy-load','reception/reception-owed','reception/reception-got-money','reception/reception-controls','reception/reception-services','reception/reception-look','reception/reception-workspace'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 let ctx=null;const P=w.SSMPDReceptionModules.panel;w.SSMPDReceptionModules.panel=(sec,c)=>{ctx=c;return P(sec,c);};
 const q=x=>w.document.querySelector(x),wait=async fn=>{for(let n=0;n<200;n++){if(fn())return;await new Promise(r=>setTimeout(r,10));}throw Error('wait: '+w.document.body.textContent.slice(0,200));};
 w.SSMPDReception.render(q('#root'));await wait(()=>q('[data-rx-section]'));const sk=q('[data-guide-skip]');if(sk)sk.click();
 const sec=q('[data-rx-section="operations"]');if(sec)sec.click();await wait(()=>ctx&&ctx.data&&ctx.data.orders);
 return {w,q,wait,errors,sent,s,ctx:()=>ctx};}
const openVisit=async(t,id)=>{t.ctx().act('visit-detail',id);await t.wait(()=>t.q('.rx-modal'));await settle();};

// 1) open visit, service not executed, no credit → «💰 استلمت فلوس» → the «دفع مقدّم» collect form, amount 450, shift note
let t=await boot();
await openVisit(t,'vA');
let btn=t.q('[data-rx-action="got_money"][data-id="vA"]');assert(btn,'button on the open visit');btn.click();
await t.wait(()=>t.q('.rx-modal form [data-gm-note]'));
assert.equal(t.q('.rx-modal form').elements.amount.value,'450');assert(t.q('[data-gm-note]').textContent.includes('ورديتك إنت'));
assert(t.q('.rx-modal #rx-title').textContent.includes('استلمت فلوس'));
assert.deepEqual(t.errors,[]);

// 2) credit already covers the waiting service → «مدفوعة ✓ — استلمها …», no button
t=await boot();await openVisit(t,'vB');
assert(!t.q('[data-rx-action="got_money"][data-id="vB"]'),'no button when covered');
assert(t.q('[data-gm-paid]')&&t.q('[data-gm-paid]').textContent.includes('مدفوعة ✓'),'paid badge');assert(t.q('[data-gm-paid]').textContent.includes('موظفة الليل'));

// 3) closed visit with a due invoice → the button opens the visit's «حصّل» (collect-invoice) with the note
t=await boot();await openVisit(t,'vC');
btn=t.q('[data-rx-action="got_money"][data-id="vC"]');assert(btn,'button on a closed visit that still owes');btn.click();
await t.wait(()=>t.q('.rx-modal form [data-gm-note]'));assert.equal(Number(t.q('.rx-modal form').elements.amount.value),250);

// 4) «خدمات مفتوحة عندك»: vA (450) and vC (250) listed, vB (covered) not; ✕ closes without going on
t=await boot();let went=0;const ctx=()=>t.ctx();
t.w.SSMPDGotMoney.beforeHandover(()=>went++,ctx());await settle();
let rows=[...t.w.document.querySelectorAll('[data-gm-row]')].map(r=>r.getAttribute('data-gm-row'));assert.deepEqual(rows.sort(),['vA','vC']);
assert(t.q('[data-gm-close]'),'✕ (rule 10)');t.q('[data-gm-close]').click();assert(!t.q('[data-gm-open]'));assert.equal(went,0);
// soft: «ماتدفعتش لسه» on one, then «كمّل التسليم» goes on even with one unanswered
t.w.SSMPDGotMoney.beforeHandover(()=>went++,ctx());t.q('[data-gm-not="vC"]').click();
assert(t.q('[data-gm-row="vC"] .gm-ans').textContent.includes('ماتدفعتش لسه'));assert(t.q('[data-gm-left]').textContent.includes('لسه 1'));
assert.equal(t.q('[data-gm-go]').disabled,false);t.q('[data-gm-go]').click();assert.equal(went,1);
// «الفلوس معايا» → closes the list and opens the collect for that visit
t.w.SSMPDGotMoney.beforeHandover(()=>went++,ctx());t.q('[data-gm-have="vA"]').click();assert(!t.q('[data-gm-open]'));
await t.wait(()=>t.q('.rx-modal form [data-gm-note]'));
// hard flag: «كمّل التسليم» disabled until every row has an answer
const hard=()=>{const c=t.ctx();c.data.open_services_block=true;return c;};
const mc=t.q('.rx-modal [data-rx-cancel]')||t.q('.rx-modal .rx-close');if(mc)mc.click();
t.w.SSMPDGotMoney.beforeHandover(()=>went++,hard());assert.equal(t.q('[data-gm-go]').disabled,true);t.ctx().data.open_services_block=false;
t.q('[data-gm-not="vA"]').click();t.q('[data-gm-not="vC"]').click();assert.equal(t.q('[data-gm-go]').disabled,false);t.q('[data-gm-go]').click();assert.equal(went,2);
// nothing open → goes straight on
const empty=Object.assign(Object.create(t.ctx()),{data:Object.assign({},t.ctx().data,{visits:[]})});t.w.SSMPDGotMoney.beforeHandover(()=>went++,empty);assert.equal(went,3);assert(!t.q('[data-gm-open]'));

// 5) «سلّم» (peer-handover openSend) runs the list first
t=await boot();let order=[];t.w.SSMPDReception.ctx=ctx;t.w.SSMPDLazy={script:()=>Promise.resolve()};
t.w.SSMPDGotMoney.beforeHandover=(next)=>{order.push('list');next();};
t.w.eval(fs.readFileSync('assets/js/reception/peer-handover.js','utf8'));
t.w.SSMPDDb.client.rpc=async(n)=>{order.push(n);return {data:{},error:null};};
await t.w.SSMPDPeerHandover.openSend({}).catch(()=>{});
assert.equal(order[0],'list','the open-services list comes before the handover window');
// 6) the amount did not load: never «مدفوعة ✓», the handover list still asks, and the button says so instead of opening a window with a guess
t0.fail=true;t=await boot();await openVisit(t,'vB');assert(!t.q('[data-gm-paid]'),'not «مدفوعة» while unknown');btn=t.q('[data-rx-action="got_money"][data-id="vB"]');assert(btn);
const said=[];t.w.SSMPDToast={show:m=>said.push(m)};btn.click();await settle();assert.match(said.join(),/المبلغ ما اتحمّلش/);assert(!t.q('.rx-modal [name=amount]'),'no window with a guess');
t.w.SSMPDGotMoney.beforeHandover(()=>went++,t.ctx());await settle();assert.equal(t.w.document.querySelectorAll('[data-gm-row]').length,3);assert.match(t.q('[data-gm-row="vA"]').textContent,/المبلغ ما اتحمّلش/);assert.doesNotMatch(t.q('[data-gm-open]').textContent,/450/);t0.fail=false;
console.log('PASS got-money DOM: button on open/closed visits → collect on own shift, «مدفوعة ✓», handover list soft/hard, ✕, hook in «سلّم».');
process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
