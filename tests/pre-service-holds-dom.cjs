// ci:fast
// 20261214180000 «تنفيذ من غير تحصيل» (assets/js/reception/reception-unpaid-execute.js) — the wrapper around SSMPDDb.receptionCommand, as a
// RECEPTION user in a LIVE workspace (the server answers are the shapes tests/pre-service-holds-sql.cjs proves):
//   execute / execute_many of a covered (or exempt) service → no window, executed at once; the check failing → never blocks;
//   not covered → the window: ✕ / «رجوع» = nothing executed; a short reason refused; «كمّل التنفيذ» → executed ONCE, then the reason is
//   stored (order ids + uncovered + context); a refused execution stores no reason; other commands pass through untouched.
// Plus «كاش قبل الخدمة»: the visit card offers it only on an OPEN visit, in a live workspace, to someone who collects; after «إنهاء الزيارة»
// the close hook converts first (convert {visit_id} found from the appointment), then the old «الباقي على المريض» runs; the shift close
// window gets «فلوس قبل الخدمة في إيدك» when the server says she holds cash.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{
 const dom=new JSDOM('<main id="root"></main>',{url:'https://reception.test',runScripts:'outside-only'}),w=dom.window,d=w.document,errors=[];w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u3',role:'reception'}};w.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.indexOf('reception')>=0};
 const sent=[],prq=[];let check={live:true,needs_reason:false,due:0,credit_free:0,uncovered:0,orders:[]},checkFails=false,execFails=false;
 w.SSMPDDb={receptionCommand:(ws,a,p,t)=>{sent.push([a,p]);return execFails?Promise.reject(new Error('الخدمة محتاجة عقد')):Promise.resolve({ok:true});},
  client:{rpc:(n,a)=>{assert.equal(n,'clinic_reception_holds');prq.push(JSON.parse(JSON.stringify({action:a.p_action,payload:a.p_payload})));
   if(a.p_action==='execute_check')return Promise.resolve(checkFails?{data:null,error:{message:'boom'}}:{data:check,error:null});
   if(a.p_action==='convert')return Promise.resolve({data:{converted:120,rest:30,waiting:[{holder_id:'u7',holder_name:'منى',amount:40}]},error:null});
   if(a.p_action==='access')return Promise.resolve({data:{live:true,take:true,aging:false,mine:150,mine_count:2,incoming:0},error:null});
   if(a.p_action==='unpaid_reason')return Promise.resolve({data:{ok:true,rows:a.p_payload.order_ids.length},error:null});return Promise.resolve({data:null,error:{message:'?'}});}}};
 for(const f of ['reception/reception-unpaid-execute','reception/reception-owed','reception/reception-pre-service-holds'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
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
 // «💵 كاش قبل الخدمة» offer rule
 const P=w.SSMPDPreServiceHolds,live={data:{workspace:{id:'ws',mode:'live'}}},trial={data:{workspace:{id:'ws',mode:'trial'}}};
 assert.equal(P.canOffer(live,{status:'open'}),true);assert.equal(P.canOffer(live,{status:'completed'}),false);assert.equal(P.canOffer(trial,{status:'open'}),false);
 // after «إنهاء الزيارة»: convert first (visit found from the appointment), toasts, then the old afterClose
 const toasts=[];w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};let oldRan=0;
 const O=w.SSMPDOwed;O.__phWrapped=false;const prev=O.afterClose;O.afterClose=function(){oldRan++;return Promise.resolve(null);};P.hookClose();
 const ctx={workspace:'ws',data:{workspace:{id:'ws',mode:'live'},visits:[{id:'v1',appointment_id:'a1',status:'completed',patient_id:'p1'}]},load:()=>Promise.resolve()};
 await O.afterClose({c:ctx,workspace:'ws',appointment_id:'a1'});
 const cv=prq.filter(x=>x.action==='convert');assert.equal(cv.length,1);assert.deepEqual(cv[0].payload,{visit_id:'v1'});assert.equal(oldRan,1,'the old afterClose still runs');
 assert.match(toasts[0][0],/اتحوّل لإيصال 120/);assert.match(toasts[0][0],/30/);assert.match(toasts[1][0],/مع منى/);
 // the shift close window line
 P.decorate(ctx);const box=d.createElement('div');box.className='rx-modal';box.innerHTML='<h3 id="rx-title">إغلاق الوردية وعد النقدية الفعلية</h3><form><label>الكاش المعدود فعليًا<input name="counted"></label></form>';d.body.appendChild(box);
 for(let i=0;i<50&&!box.querySelector('[data-ph-close-line]');i++)await tick();
 assert.match(box.querySelector('[data-ph-close-line]').textContent,/فلوس قبل الخدمة في إيدك: 150/);
 const other=d.createElement('div');other.className='rx-modal';other.innerHTML='<h3 id="rx-title">حجز موعد</h3><form></form>';d.body.appendChild(other);for(let i=0;i<10;i++)await tick();assert.equal(other.querySelector('[data-ph-close-line]'),null,'only shift close / count windows');
 const simple=d.createElement('div');simple.setAttribute('data-ss-send','');simple.innerHTML='<section role="dialog"><h2>عدّ الكاش اللي معاك</h2><form></form></section>';d.body.appendChild(simple);for(let i=0;i<10;i++)await tick();assert.equal(simple.querySelector('[data-ph-close-line]'),null,'«سلّمت الفلوس» has its own line (20261223233000)');
 assert.deepEqual(errors,[]);
 console.log('PASS «تنفيذ من غير تحصيل» wrapper (covered / exempt → no window; check error never blocks; ✕ / رجوع = nothing executed; short reason refused; executed once then reason stored; refused execution stores none) + «كاش قبل الخدمة» offer rule, close hook (convert then the old window), shift-close line');
})().catch(e=>{console.error(e);process.exit(1);});
