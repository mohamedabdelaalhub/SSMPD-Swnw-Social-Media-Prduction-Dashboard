// ci:fast
// Owner 2026-12-18 (variant A, mockup docs/ui-references/mockups/execute-before-collect.html): the reception card «تحصيل» on a visit whose
// services still wait opens «توجد (N) خدمة لم تُنفَّذ بعد — نفِّذها أولاً» first. Role reception, live workspace, sample data only.
// Every button is pressed: «رجوع», ✕, Esc and a click outside send nothing and open no collect; «✓ نفّذ وحصّل» opens the SAME «تنفيذ»
// window as «إنهاء الزيارة» (#1167), and only after it executed the normal «حصّل» of the visit opens. Untouched (no prompt): an executed
// visit, a fully paid one, and the advance paths — «دفع مقدّم» (SSMPDOwed.prepay), the «وصل» window and «كاش قبل الخدمة» never call run().
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<!doctype html><body></body>',{runScripts:'outside-only'}),w=dom.window,d=w.document;
const tick=(ms=10)=>new Promise(r=>setTimeout(r,ms));
let toasts=[],acts=[],collected=[];
w.SSMPDToast={show:(m,k)=>toasts.push([k,m])};
w.SSMPDAuth={currentAdmin:{id:'r1',role:'reception'}};
w.SSMPDArrivalCollect={collectVisit:(c,visitId)=>{collected.push(visitId);return 'collect';}};
// «تنفيذ» window stand-in: opens an .rx-modal; «نفّذ» sends the command and closes it; «إلغاء» just closes it
w.SSMPDReceptionModules={act:(a,id,c)=>{acts.push([a,id]);if(a!=='execute')return true;const m=d.createElement('div');m.className='rx-modal';
 m.innerHTML='<button data-go>نفّذ</button><button data-no>إلغاء</button>';d.body.appendChild(m);
 m.querySelector('[data-go]').onclick=()=>Promise.resolve(c.command('execute',{id},'k1')).then(()=>m.remove());m.querySelector('[data-no]').onclick=()=>m.remove();return true;}};
for(const f of ['reception-empty-visit','reception-arrived-collect'])w.eval(fs.readFileSync('assets/js/reception/'+f+'.js','utf8'));
const run=w.SSMPDArrivedCollect.run;
function world(status){const data={workspace:{mode:'live'},visits:[{id:'v1',appointment_id:'a1'}],orders:[{id:'o1',visit_id:'v1',status,snapshot:{name:'حقنة عضل'}}],invoices:[]};
 const calls=[];const ctx={data,command:async(a,p)=>{calls.push([a,p]);if(a==='execute'){data.orders[0].status='completed';data.invoices=[{id:'i1',visit_id:'v1',due:50}];}},load:async()=>{calls.push(['load']);}};
 return {get:()=>ctx,calls,data};}
const dlg=()=>d.querySelector('[data-empty-visit="collect"]');
(async()=>{
 // 1) waiting service: the window, formal text, ✕ present (rule 10)
 for(const how of ['back','x','esc','outside']){
  const W=world('ordered');collected=[];acts=[];const p=run('a1',W.get);await tick();
  const box=dlg();assert(box,'window opens');assert.match(box.textContent,/توجد \(1\) خدمة لم تُنفَّذ بعد — نفِّذها أولاً/);assert.match(box.textContent,/حقنة عضل/);
  assert(box.querySelector('[data-emv-x]'),'✕');assert(!box.querySelector('[data-emv-skip]'),'no «اقفل من غير تنفيذ» here');
  if(how==='back')box.querySelector('[data-emv-back]').click();else if(how==='x')box.querySelector('[data-emv-x]').click();
  else if(how==='esc')d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape'}));else box.dispatchEvent(new w.MouseEvent('click',{bubbles:true}));
  assert.equal(await p,'back',how);assert.equal(dlg(),null);assert.deepEqual(W.calls,[],how+': nothing sent');assert.deepEqual(collected,[],how+': no collect');assert.deepEqual(acts,[]);}
 // 2) «✓ نفّذ وحصّل» → the «تنفيذ» window; cancelled there → no collect
 {const W=world('ordered');collected=[];acts=[];const p=run('a1',W.get);await tick();dlg().querySelector('[data-emv-exec]').click();await tick(150);
  assert.deepEqual(acts,[['execute','o1']]);d.querySelector('.rx-modal [data-no]').click();assert.equal(await p,'not_executed');assert.deepEqual(W.calls,[]);assert.deepEqual(collected,[]);}
 // 3) «✓ نفّذ وحصّل» → executed → reload → the normal visit «حصّل»
 {const W=world('ordered');collected=[];acts=[];const p=run('a1',W.get);await tick();dlg().querySelector('[data-emv-exec]').click();await tick(150);
  d.querySelector('.rx-modal [data-go]').click();assert.equal(await p,'collect');
  assert.deepEqual(W.calls.map(c=>c[0]),['execute','load']);assert.deepEqual(collected,['v1'],'collect opens after execution');}
 // 4) nothing waiting → straight to «حصّل», no window
 {const W=world('completed');collected=[];const r=await run('a1',W.get);assert.equal(r,'collect');assert.equal(dlg(),null);assert.deepEqual(collected,['v1']);}
 // 5) the advance paths do not go through this button (unchanged files, no call to run / askCollect)
 for(const f of ['assets/js/reception/arrival-collect.js','assets/js/reception/reception-owed.js','assets/js/reception/reception-got-money.js']){
  const src=fs.readFileSync(f,'utf8');assert(!/SSMPDArrivedCollect\.run|askCollect/.test(src),f+' does not use the prompt');}
 assert.equal(fs.readFileSync('assets/js/reception/reception-empty-visit.js','utf8').match(/data-emv-skip/g).length,2,'«إنهاء الزيارة» window keeps «اقفل من غير تنفيذ»');
 console.log('PASS «تحصيل» with waiting services → «نفِّذها أولاً» (رجوع / ✕ / Esc / outside = nothing; «✓ نفّذ وحصّل» = «تنفيذ» window then «حصّل»); executed visit and advance paths untouched');
})().catch(e=>{console.error(e);process.exit(1);});
