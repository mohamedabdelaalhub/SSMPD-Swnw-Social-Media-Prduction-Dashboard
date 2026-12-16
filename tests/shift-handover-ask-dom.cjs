// ci:fast
// «اطلب تسليم الوردية» UI (reception-shift-guard.js, owner 2026-12-12, mig 20261212700000), real roles in live mode, sample data only:
//  - financial manager: «اطلب تسليم الوردية» on the stale and after-end rows only (not «مفتحتش وردية») → clinic_reception_handover_ask
//    {p_admin} → toast «اتبعت لـ… طلب تسليم الوردية», «طلب التسليم اتبعت HH:MM · لسه ما اتشافش», button «فكّره تاني (بعد 15 دقيقة)» disabled;
//    an ask older than 15 minutes → «فكّره تاني» enabled; a seen ask → «اتشاف HH:MM · لسه ما اتسلّمش»; a server refusal → toast + enabled;
//  - reception employee: the orange card «مطلوب منك تسلّم ورديتك» on the reception screen and the live today board (not the trial copy)
//    with who asked, the register and the expected cash; shown → clinic_reception_handover_ask_open once + bell refresh; «سلّم الوردية»
//    → the existing «تسليم» choice; the card goes once the shift is handed over;
//  - the bell: openAsk(id) → a window with ✕ (Esc / «بعدين» close it), «سلّم الوردية»; a closed shift says so; app.js routes 'ho_ask'.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const src=fs.readFileSync('assets/js/reception/reception-shift-guard.js','utf8');
const tick=(n=20)=>new Promise(r=>setTimeout(r,n));
const ID='11111111-2222-4333-8444-555555555555';
async function run(role,guard,watch,opts={}){
 const dom=new JSDOM('<!doctype html><html><body><div class="rx-shell"><header class="rx-header"><h2>خدمات العيادات الخارجية</h2></header></div><div data-journey-root><div class="journey-top"></div></div><div data-journey-root data-journey-mode="trial"><div class="journey-top"></div></div></body></html>',{runScripts:'outside-only',pretendToBeVisual:true});
 const w=dom.window,calls=[],toasts=[],opened=[];let g=guard;
 w.SSMPDAuth={currentAdmin:{id:'me1',role,name:'المدير التجريبي'}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:(m,k)=>toasts.push([m,k])};
 w.SSMPDPeerHandover={openSend:()=>opened.push('send'),openChoice:()=>{opened.push('choice');return Promise.resolve();}};
 w.SSMPDPersonalHome={refreshNotifications:f=>opened.push('bell:'+f)};
 const client={rpc:(n,a)=>{calls.push([n,a]);
   if(n==='clinic_reception_shift_guard')return Promise.resolve({data:g,error:null});
   if(n==='clinic_reception_shift_watch')return Promise.resolve({data:watch,error:null});
   if(n==='clinic_reception_handover_ask')return Promise.resolve(opts.askError?{data:null,error:{message:opts.askError}}:{data:{id:'k9',asked_at:new Date().toISOString(),name:'x'},error:null});
   if(n==='clinic_reception_handover_ask_open')return Promise.resolve({data:opts.open||{id:a.p_id,open:true,by:'مدير تجريبي',register:'خزينة الاستقبال 1',expected:1250.5,asked_at:new Date().toISOString()},error:null});
   return Promise.resolve({data:{ok:1},error:null});}};
 w.SSMPDDb={client};w.eval(src);for(let i=0;i<20&&!w.SSMPDDb.client.__rsgWrapped;i++)await tick();await tick(40);
 return {w,d:w.document,calls,toasts,opened,client:w.SSMPDDb.client,set:v=>{g=v;}};
}
const ago=m=>new Date(Date.now()-m*60000).toISOString();
(async()=>{
 // app.js routes the bell notice type to openAsk; the bell icon knows the type
 assert.match(fs.readFileSync('assets/js/app.js','utf8'),/type==='ho_ask'\)\{if\(window\.SSMPDShiftGuard&&window\.SSMPDShiftGuard\.openAsk\)window\.SSMPDShiftGuard\.openAsk\(id\)/);
 assert.match(fs.readFileSync('assets/js/personal-home.js','utf8'),/n\.type==='ho_ask'/);
 // manager: the button on stale / after-end rows only
 const items=[{kind:'missing',admin_id:'r1',name:'منار تجريبية',exp_start:ago(80)},{kind:'stale',admin_id:'r2',name:'مازن تجريبي',opened_at:ago(40*60),expected:1500,register:'خزينة الاستقبال 1',ask:null},
  {kind:'after_end',admin_id:'r3',name:'مريم تجريبية',exp_end:ago(90),expected:850,register:'خزينة الاستقبال 2',ask:null}];
 const m=await run('financial_manager',null,{visible:true,items});
 const wl=m.d.querySelector('[data-journey-root]:not([data-journey-mode]) [data-rsg-watch]');assert(wl,'watch list on the live today board');
 const rows=[...wl.querySelectorAll('.rsg-al')];assert.equal(rows.length,3);
 assert(!rows[0].querySelector('[data-rsg-ask-btn]'),'no button on «مفتحتش وردية»');
 const b2=rows[1].querySelector('[data-rsg-ask-btn]'),b3=rows[2].querySelector('[data-rsg-ask-btn]');
 assert.equal(b2.textContent,'اطلب تسليم الوردية');assert.equal(b3.textContent,'اطلب تسليم الوردية');assert(!b2.disabled);
 assert.equal(m.d.querySelectorAll('[data-rsg-ask-btn]').length,4,'2 rows × reception screen + live today board');
 b2.click();await tick(60);
 assert(m.calls.some(c=>c[0]==='clinic_reception_handover_ask'&&c[1].p_admin==='r2'),'ask sent for the stale row');
 assert.deepEqual(m.toasts.pop(),['اتبعت لـمازن تجريبي طلب تسليم الوردية','success']);
 let r2=m.d.querySelector('[data-journey-root]:not([data-journey-mode]) .rsg-al:nth-of-type(2)')||[...m.d.querySelectorAll('[data-journey-root]:not([data-journey-mode]) .rsg-al')][1];
 assert.match(r2.querySelector('[data-rsg-asked]').textContent,/^طلب التسليم اتبعت \d\d:\d\d [صم] · لسه ما اتشافش$/);
 let nb=r2.querySelector('[data-rsg-ask-btn]');assert(nb.disabled,'disabled for 15 minutes');assert.equal(nb.textContent,'فكّره تاني (بعد 15 دقيقة)');
 assert(!/[٠-٩]/.test(r2.textContent),'English digits');
 assert.equal([...m.d.querySelectorAll('[data-journey-root]:not([data-journey-mode]) .rsg-al')][2].querySelector('[data-rsg-ask-btn]').textContent,'اطلب تسليم الوردية','other rows untouched');
 m.w.close();
 // older ask (> 15 min) seen by the employee: «فكّره تاني» enabled
 const m2=await run('general_manager',null,{visible:true,items:[{kind:'stale',admin_id:'r2',name:'مازن تجريبي',opened_at:ago(40*60),expected:1500,ask:{id:'k1',asked_at:ago(20),seen_at:ago(18),by:'المدير'}}]});
 const a2=m2.d.querySelector('[data-rsg-asked]');assert.match(a2.textContent,/^طلب التسليم اتبعت \d\d:\d\d [صم] · اتشاف \d\d:\d\d [صم] · لسه ما اتسلّمش$/);
 const nb2=m2.d.querySelector('[data-rsg-ask-btn]');assert(!nb2.disabled);assert.equal(nb2.textContent,'فكّره تاني');m2.w.close();
 // server refusal: toast, button back
 const m3=await run('super_admin',null,{visible:true,items:[Object.assign({},items[1],{ask:null})]},{askError:'مفيش وردية مفتوحة باسم مازن تجريبي دلوقتي — غالبًا اتسلّمت خلاص'});
 const b33=m3.d.querySelector('[data-rsg-ask-btn]');b33.click();await tick(60);
 assert.deepEqual(m3.toasts.pop(),['مفيش وردية مفتوحة باسم مازن تجريبي دلوقتي — غالبًا اتسلّمت خلاص','error']);
 assert(m3.d.querySelector('[data-rsg-ask-btn]'),'list still there');m3.w.close();
 // reception employee: the orange card
 const ask={id:ID,asked_at:ago(5),seen_at:null,by:'مدير تجريبي',register:'خزينة الاستقبال 1',expected:1250.5};
 const e=await run('reception',{locked:false,reason:'open',ask});
 const cards=[...e.d.querySelectorAll('[data-rsg-ask-card]')];assert.equal(cards.length,2,'reception screen + live today board, not the trial copy');
 assert.equal(cards[0].previousElementSibling.className,'rx-header');
 assert.equal(cards[0].querySelector('h4').textContent,'مطلوب منك تسلّم ورديتك');
 assert.match(cards[0].textContent,/مدير تجريبي طلب تسليم وردية «خزينة الاستقبال 1» الساعة \d\d:\d\d [صم]\. المتوقع في الدرج 1,250\.50 ج\.م\./);
 assert.match(cards[0].textContent,/الطلب نفسه مش بيوقف شغلك/);assert(!/[٠-٩]/.test(cards[0].textContent));
 await tick(40);
 assert.equal(e.calls.filter(c=>c[0]==='clinic_reception_handover_ask_open').length,1,'marked seen once');
 assert.equal(e.calls.find(c=>c[0]==='clinic_reception_handover_ask_open')[1].p_id,ID);
 assert(e.opened.includes('bell:true'),'bell refreshed');
 e.w.SSMPDShiftGuard._paint();await tick();assert.equal(e.calls.filter(c=>c[0]==='clinic_reception_handover_ask_open').length,1,'not again on repaint');
 const bk=await e.client.rpc('clinic_reception_command',{p_action:'book'});assert.equal(bk.data.ok,1,'the ask never stops work');
 cards[0].querySelector('[data-rsg-ask-go]').click();assert.equal(e.opened.pop(),'choice','«سلّم الوردية» → the existing «تسليم» choice');
 // handed over → the card goes
 e.set({locked:false,reason:'open'});await e.client.rpc('clinic_finance_peer_handover',{p_action:'send'});await tick(80);
 assert(!e.d.querySelector('[data-rsg-ask-card]'),'card gone once the shift is handed over');
 // the bell notice → the window (✕ / Esc / «بعدين»)
 await e.w.SSMPDShiftGuard.openAsk(ID);let mo=e.d.querySelector('[data-rsg-ask-modal]');assert(mo);
 assert(mo.querySelector('[data-rsg-mx]'),'✕');assert.match(mo.textContent,/مطلوب منك تسلّم ورديتك/);assert.match(mo.textContent,/1,250\.50 ج\.م/);
 mo.querySelector('[data-rsg-mgo]').click();assert(!e.d.querySelector('[data-rsg-ask-modal]'));assert.equal(e.opened.pop(),'choice');
 await e.w.SSMPDShiftGuard.openAsk(ID);e.d.dispatchEvent(new e.w.KeyboardEvent('keydown',{key:'Escape'}));assert(!e.d.querySelector('[data-rsg-ask-modal]'),'Esc closes');
 await e.w.SSMPDShiftGuard.openAsk(ID);e.d.querySelector('[data-rsg-mx]').click();assert(!e.d.querySelector('[data-rsg-ask-modal]'),'✕ closes');
 await e.w.SSMPDShiftGuard.openAsk('not-an-id');assert(!e.d.querySelector('[data-rsg-ask-modal]'));
 e.w.close();
 const c=await run('reception',{locked:false,reason:'open'},null,{open:{id:ID,open:false,by:'مدير تجريبي',register:'خزينة الاستقبال 1',expected:0,asked_at:ago(60)}});
 assert(!c.d.querySelector('[data-rsg-ask-card]'),'no ask → no card');
 await c.w.SSMPDShiftGuard.openAsk(ID);const cm=c.d.querySelector('[data-rsg-ask-modal]');assert.match(cm.textContent,/الوردية دي اتقفلت خلاص/);assert(!cm.querySelector('[data-rsg-mgo]'));
 cm.querySelector('[data-rsg-mok]').click();assert(!c.d.querySelector('[data-rsg-ask-modal]'));c.w.close();
 console.log('PASS handover ask UI: manager button on stale / after-end rows (live today board + reception), sent toast, «اتبعت / اتشاف» line, 15-minute wait, refusal; employee orange card (live, not trial), seen once + bell, «سلّم الوردية» → «تسليم», gone after handover; bell window with ✕ / Esc / closed-shift text.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
