// Owner 2026-11-21 «اعمل زرار «تحصيل» على كارت المريض اللي حضر» — CHANGED 2026-12-04 «خلّي زرار التحصيل ياخد الفلوس بس من غير تنفيذ»:
// the button never executes a service any more. Executed invoices still due → the normal «تسجيل تحصيل» on the invoice; services not
// executed yet → «تسجيل تحصيل» for the patient (credit, used by itself at «تنفيذ»). (With arrival-collect.js loaded the server decides —
// tests/collect-at-arrival-dom.cjs; this is the fallback without it.)
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const w=new JSDOM('',{runScripts:'outside-only'}).window;let toasts=[],acts=[];
w.SSMPDToast={show:(m,k)=>toasts.push([k,m])};w.SSMPDReceptionModules={act:(a,id)=>{acts.push([a,id]);return true;}};
w.eval(fs.readFileSync('assets/js/reception/reception-arrived-collect.js','utf8'));
const run=w.SSMPDArrivedCollect.run;
function world(orders,invoices){const data={workspace:{mode:'live'},visits:[{id:'v1',appointment_id:'a1'}],orders,invoices};const calls=[];
 const ctx=()=>({data,command:async(a,p)=>{calls.push([a,p]);},load:async()=>{}});return {ctx,calls};}
(async()=>{
 // pending service → NOT executed; the collect form opens for the patient (credit)
 let W=world([{id:'o1',visit_id:'v1',status:'ordered',provider_id:'d1',price:600,snapshot:{name:'جلسة ديرما بن'}}],[]);
 assert.equal(await run('a1',W.ctx,()=>{throw Error('should not ask');}),'credit');assert.equal(W.calls.length,0,'nothing executed');assert.deepEqual(acts.pop(),['collect','']);
 // already executed + invoice due → straight to collect on it
 W=world([{id:'o1',visit_id:'v1',status:'completed'}],[{id:'i1',visit_id:'v1',due:300}]);
 assert.equal(await run('a1',W.ctx),'collect');assert.deepEqual(acts.pop(),['collect-invoice','i1']);
 // fully paid
 W=world([{id:'o1',visit_id:'v1',status:'completed'}],[{id:'i1',visit_id:'v1',due:0}]);assert.equal(await run('a1',W.ctx),'paid');assert.match(toasts.pop()[1],/مسدّدة بالكامل/);
 // no visit yet
 W=world([],[]);assert.equal(await run('zz',W.ctx),'no_visit');
 const src=fs.readFileSync('assets/js/reception/reception-workspace.js','utf8');
 assert(/\(a\.status==='arrived'\|\|a\.status==='completed'\)&&window\.SSMPDArrivedCollect\?btn\('arrived-collect',a\.id,'تحصيل'\)/.test(src),'button on arrived cards');
 assert(/if\(action==='arrived-collect'\)\{if\(fx\('SSMPDArrivedCollect','run'\)\)window\.SSMPDArrivedCollect\.run\(id,context\);return;\}/.test(src),'arrived-collect handler (guarded: module + run must exist)');
 assert(!/command\('execute'/.test(fs.readFileSync('assets/js/reception/reception-arrived-collect.js','utf8')),'no execute in the button');
 console.log('PASS «تحصيل» on the arrived card: money only (no «تنفيذ»): credit for not-executed services, the invoice when executed');
})().catch(e=>{console.error(e);process.exit(1);});
