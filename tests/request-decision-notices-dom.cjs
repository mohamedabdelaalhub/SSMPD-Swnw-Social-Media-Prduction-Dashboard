// ci:fast
// «إشعار بقرار الطلب» (owner 2026-12-05) — rules 9 / 10, as the RECEPTION role (the requester) with the REAL bell (personal-home.js):
//  - the 🔔 panel shows «طلبك (…) اترفض من …: السبب» with ⛔ (✅ for an approved one), unread dot;
//  - clicking it → personal_home_read + app.js route 'rq_decision' → SSMPDRequestDecisions.open(id) → clinic_reception_decision_notice →
//    the window: kind / subject / who / when / reason; «افتح الحجز» → SSMPDReception.openAppointment(appointment, day);
//    ✕ / «تمام» / Esc close it;
//  - live: a realtime INSERT on request_decision_notices for this user refreshes the bell (new toast).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict');
const wait=(ms=30)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 // app.js routes the bell click of this type to the window
 const app=fs.readFileSync('assets/js/app.js','utf8');
 assert.match(app,/if\(type==='rq_decision'\)\{if\(window\.SSMPDRequestDecisions\)window\.SSMPDRequestDecisions\.open\(id\);return;\}/);
 assert.match(fs.readFileSync('index.html','utf8'),/<script src="assets\/js\/reception\/reception-decision-notices\.js\?v=[^"]+"><\/script>/);
 const dom=new JSDOM('<body><button id="notif-bell-btn" hidden></button><div id="notif-panel" hidden></div></body>',{url:'https://x.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,d=w.document;
 const calls=[],toasts=[],opened=[],errors=[];let handler=null;w.addEventListener('error',e=>errors.push(e.message));
 const N1='a1111111-1111-4111-8111-111111111111',N2='b2222222-2222-4222-8222-222222222222';
 let notices=[{key:'rqd:'+N1,type:'rq_decision',id:N1,at:new Date(Date.now()-60000).toISOString(),read:false,native_read:false,message:'طلبك (استرداد فلوس — فاتورة RX-12 — 90.00 ج — مريض تجريبي · P-2026-000001) اترفض من مدير تجريبي — 20:15: مفيش إيصال'}];
 w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};w.SSMPDAuth={currentAdmin:{id:'u3',name:'موظفة استقبال',role:'reception'}};
 w.SSMPDReception={openAppointment:(id,day)=>{opened.push([id,day]);return Promise.resolve(true);}};
 w.SSMPDDb={unsubscribe(){},client:{channel:(name)=>({on(ev,f,cb){if(f.table==='request_decision_notices'){assert.equal(f.filter,'recipient_admin_id=eq.u3');assert.equal(f.event,'INSERT');handler=cb;}return this;},subscribe(){return this;}}),
  rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);
   if(n==='personal_home_inbox')return {data:{notices:JSON.parse(JSON.stringify(notices)),unread:notices.filter(x=>!x.read).length,limited:false},error:null};
   if(n==='personal_home_read'){notices.forEach(x=>{if(a.p_keys.includes(x.key))x.read=true;});return {data:null,error:null};}
   if(n==='clinic_reception_decision_notice')return {data:{id:a.p_id,decision:a.p_id===N1?'rejected':'approved',kind:a.p_id===N1?'استرداد فلوس':'مصروف',subject:'فاتورة RX-12 — مريض تجريبي · P-2026-000001',by:'مدير تجريبي',at:new Date().toISOString(),note:a.p_id===N1?'مفيش إيصال':null,appointment_id:'ap-1',day:'2026-12-05',visit_id:'v-1'},error:null};
   return {data:null,error:{message:'unexpected '+n}};}}};
 for(const f of ['personal-home','reception/reception-decision-notices'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
 // the same route app.js uses
 const route=(type,id)=>{if(type==='rq_decision'){if(w.SSMPDRequestDecisions)w.SSMPDRequestDecisions.open(id);}};
 w.SSMPDPersonalHome.mountNotifications(w.SSMPDAuth.currentAdmin,{open:route});await wait(80);
 const bell=d.getElementById('notif-bell-btn'),panel=d.getElementById('notif-panel');
 bell.click();await wait(80);assert.equal(panel.hidden,false);
 const row=panel.querySelector('[data-home-notice="rqd:'+N1+'"]');assert.ok(row,'notice in the bell');
 assert.match(row.textContent,/طلبك \(استرداد فلوس — فاتورة RX-12 — 90\.00 ج — مريض تجريبي · P-2026-000001\) اترفض من مدير تجريبي — 20:15: مفيش إيصال/);
 assert.equal(row.querySelector('.ph-ic').textContent,'⛔');assert.ok(row.querySelector('.ph-dot'),'unread');
 // click → read + the window
 row.click();await wait(100);
 assert.ok(calls.some(c=>c[0]==='personal_home_read'&&c[1].p_keys[0]==='rqd:'+N1),'marked read');
 assert.ok(calls.some(c=>c[0]==='clinic_reception_decision_notice'&&c[1].p_id===N1));
 let win=d.querySelector('[data-rqd]');assert.ok(win,'decision window');
 assert.equal(win.querySelector('#rqd-title').textContent,'⛔ طلبك اترفض');assert.equal(win.querySelector('[data-rqd-kind]').textContent,'استرداد فلوس');
 assert.match(win.querySelector('[data-rqd-note]').textContent,/السبب: مفيش إيصال/);assert.equal(win.querySelector('[data-rqd-by]').textContent,'مدير تجريبي');
 assert.ok(win.querySelector('[data-rqd-x]'),'✕ (rule 10)');
 win.querySelector('[data-rqd-x]').click();await wait(20);assert.equal(d.querySelector('[data-rqd]'),null,'✕ closes');
 // «افتح الحجز»
 await w.SSMPDRequestDecisions.open(N1);win=d.querySelector('[data-rqd]');win.querySelector('[data-rqd-open]').click();await wait(30);
 assert.deepEqual(opened,[['ap-1','2026-12-05']]);assert.equal(d.querySelector('[data-rqd]'),null);
 // Esc / «تمام»
 await w.SSMPDRequestDecisions.open(N1);d.dispatchEvent(new w.KeyboardEvent('keydown',{key:'Escape',bubbles:true}));await wait(20);assert.equal(d.querySelector('[data-rqd]'),null,'Esc');
 await w.SSMPDRequestDecisions.open(N1);d.querySelector('[data-rqd-ok]').click();await wait(20);assert.equal(d.querySelector('[data-rqd]'),null,'تمام');
 // live: a new approved decision arrives → the bell refreshes and toasts it
 w.SSMPDRequestDecisions.wire();assert.equal(typeof handler,'function','realtime subscribed for this user');
 notices=[{key:'rqd:'+N2,type:'rq_decision',id:N2,at:new Date().toISOString(),read:false,native_read:false,message:'طلبك (مصروف — 150.00 ج) اتقبل من مدير تجريبي — 20:20'}].concat(notices);
 const before=calls.filter(c=>c[0]==='personal_home_inbox').length;handler({new:{id:N2}});await wait(120);
 assert.ok(calls.filter(c=>c[0]==='personal_home_inbox').length>before,'bell refreshed');
 assert.ok(toasts.some(t=>/اتقبل من مدير تجريبي/.test(t[0])),'toast for the new notice: '+JSON.stringify(toasts));
 bell.click();await wait(30);if(panel.hidden){bell.click();await wait(60);}
 const r2=panel.querySelector('[data-home-notice="rqd:'+N2+'"]');assert.ok(r2);assert.equal(r2.querySelector('.ph-ic').textContent,'✅');
 r2.click();await wait(80);assert.equal(d.querySelector('#rqd-title').textContent,'✅ طلبك اتقبل');assert.equal(d.querySelector('[data-rqd-note]'),null);
 d.querySelector('[data-rqd-x]').click();
 w.SSMPDRequestDecisions._stop();w.SSMPDPersonalHome.stop();
 assert.deepEqual(errors,[]);
 console.log('PASS request-decision notices (reception): bell row «… اترفض من …: السبب» ⛔ / ✅ → click marks read + opens the window (kind, who, when, reason); «افتح الحجز» → openAppointment; ✕ / Esc / «تمام» close; realtime INSERT refreshes the bell with a toast.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
