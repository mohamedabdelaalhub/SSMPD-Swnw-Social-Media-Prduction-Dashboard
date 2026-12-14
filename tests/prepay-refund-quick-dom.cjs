// ci:fast
// 20261214160000 «تنفيذ من غير تحصيل» (assets/js/reception/reception-unpaid-execute.js) — the wrapper around SSMPDDb.receptionCommand, as a
// RECEPTION user in a LIVE workspace (the server answers are the shapes tests/prepay-refund-quick-sql.cjs proves):
//   execute / execute_many of a covered (or exempt) service → no window, executed at once; the check failing → never blocks;
//   not covered → the window: ✕ / «رجوع» = nothing executed; a short reason refused; «كمّل التنفيذ» → executed ONCE, then the reason is
//   stored (order ids + uncovered + context); a refused execution stores no reason; other commands pass through untouched.
// Plus «رجّع المقدّم» helpers: the visit card offers the button only with credit, in a live workspace, to someone who collects.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{
 const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,d=w.document,errors=[];w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u3',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
 const sent=[],prq=[];let check={live:true,needs_reason:false,due:0,credit_free:0,uncovered:0,orders:[]},checkFails=false,execFails=false;
 w.SSMPDDb={receptionCommand:(ws,a,p,t)=>{sent.push([a,p]);return execFails?Promise.reject(new Error('الخدمة محتاجة عقد')):Promise.resolve({ok:true});},
  client:{rpc:(n,a)=>{assert.equal(n,'clinic_reception_prepay');prq.push(JSON.parse(JSON.stringify({action:a.p_action,payload:a.p_payload})));
   if(a.p_action==='execute_check')return Promise.resolve(checkFails?{data:null,error:{message:'boom'}}:{data:check,error:null});
   if(a.p_action==='unpaid_reason')return Promise.resolve({data:{ok:true,rows:a.p_payload.order_ids.length},error:null});return Promise.resolve({data:null,error:{message:'?'}});}}};
 for(const f of ['reception/reception-unpaid-execute','reception/reception-owed','reception/reception-prepay-refund'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 const D=w.SSMPDDb,tick=()=>new Promise(r=>setTimeout(r,0)),win=()=>d.querySelector('[data-ue]');
 const waitWin=async()=>{for(let i=0;i<50&&!win();i++)await tick();assert.ok(win(),'reason window');};
 // other commands pass through without a check
 await D.receptionCommand('ws','collect',{amount:5},'t');assert.deepEqual(sent.map(x=>x[0]),['collect']);assert.equal(prq.length,0);
 // covered → executed at once, no window
 await D.receptionCommand('ws','execute',{id:'o1'},'t');assert.equal(sent.length,2);assert.equal(win(),null);assert.deepEqual(prq[0],{action:'execute_check',payload:{order_ids:['o1']}});
 // the check fails → never blocks
 checkFails=true;await D.receptionCommand('ws','execute_many',{visit_id:'v',orders:[{id:'o1'},{id:'o2'}]},'t');assert.equal(sent.length,3);assert.equal(win(),null);checkFails=false;
 assert.deepEqual(prq[1].payload,{order_ids:['o1','o2']});
 // not covered → the window
 check={live:true,needs_reason:true,due:450,credit_free:0,uncovered:450,orders:[{id:'o1',name:'كشف',share:200,exempt:null},{id:'o2',name:'جلسة',share:250,exempt:null}]};
 let p=D.receptionCommand('ws','execute_many',{visit_id:'v',orders:[{id:'o1'},{id:'o2'}]},'t');await waitWin();
 const txt=win().textContent;assert.match(txt,/مفيش أي فلوس متحصّلة/);assert.match(txt,/450/);assert.doesNotMatch(txt,/[٠-٩]/);
 assert.ok(win().querySelector('table'),'money table');
 win().querySelector('[data-ue-x]').click();await assert.rejects(p,/ما اتنفذتش/);assert.equal(sent.length,3,'✕ = nothing executed');assert.equal(win(),null);
 p=D.receptionCommand('ws','execute',{id:'o1'},'t');await waitWin();win().querySelector('[data-ue-back]').click();await assert.rejects(p,/ما اتنفذتش/);assert.equal(sent.length,3,'«رجوع» = nothing executed');
 p=D.receptionCommand('ws','execute_many',{visit_id:'v',orders:[{id:'o1'},{id:'o2'}]},'t');await waitWin();
 const f=win().querySelector('form');f.elements.reason.value='لسه';f.dispatchEvent(new w.Event('submit',{cancelable:true}));
 assert.match(win().querySelector('[data-ue-err]').textContent,/5 حروف/);assert.equal(sent.length,3);
 f.elements.reason.value='هيدفع بعد الكشف مع والده';f.dispatchEvent(new w.Event('submit',{cancelable:true}));await p;
 assert.equal(sent.length,4,'executed once');assert.equal(sent[3][0],'execute_many');
 const ur=prq.filter(x=>x.action==='unpaid_reason');assert.equal(ur.length,1);assert.deepEqual(ur[0].payload,{order_ids:['o1','o2'],reason:'هيدفع بعد الكشف مع والده',uncovered:450,context:'execute_many'});
 // a refused execution stores no reason
 execFails=true;p=D.receptionCommand('ws','execute',{id:'o1'},'t');await waitWin();win().querySelector('form').elements.reason.value='هيدفع آخر النهار';
 win().querySelector('form').dispatchEvent(new w.Event('submit',{cancelable:true}));await assert.rejects(p,/عقد/);assert.equal(prq.filter(x=>x.action==='unpaid_reason').length,1);execFails=false;
 // «↩ رجّع المقدّم» offer rule
 const P=w.SSMPDPrepayRefund,live={data:{workspace:{id:'ws',mode:'live'}}},trial={data:{workspace:{id:'ws',mode:'trial'}}};
 assert.equal(P.canOffer(live,{credit:120}),true);assert.equal(P.canOffer(live,{credit:0}),false);assert.equal(P.canOffer(trial,{credit:120}),false);
 w.SSMPDAuth.currentAdmin={id:'u9',role:'customer_service'};w.SSMPDRoles.rolesOf=()=>['customer_service'];assert.equal(P.canOffer(live,{credit:120}),false,'customer service does not collect');
 assert.equal(P._t.receiptState({method:'cash',before_service:true}).join('|'),'green|قبل الخدمة');assert.deepEqual(P._t.receiptState({method:'cash',before_service:false})[1],'بعد الخدمة — بطلب');
 assert.deepEqual(errors,[]);
 console.log('PASS «تنفيذ من غير تحصيل» wrapper (covered / exempt → no window; check error never blocks; ✕ / رجوع = nothing executed; short reason refused; executed once then reason stored; refused execution stores none) + «رجّع المقدّم» offer rule');
})().catch(e=>{console.error(e);process.exit(1);});
