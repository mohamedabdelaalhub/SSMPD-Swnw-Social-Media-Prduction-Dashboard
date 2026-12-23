// «سلّمت الفلوس» + «فلوس مستنية استلامك» (owner 2026-12-23, simple-shifts.js): real Chromium at 390px, the real shell + home + reception-drawer +
// peer-handover poll, live workspace, role reception (giver) and general_manager / financial_manager (receivers). The stub answers with the contract of
// clinic_finance_hand_in (20261223120000), which tests/simple-shifts-hand-in-sql.cjs proves on the real SQL.
// SHOTS=<dir> also saves the 390px screenshots.
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const css=['styles','personal-home','role-landing','reception-drawer'].map(c=>'<link rel="stylesheet" href="/assets/css/'+c+'.css">').join('');
const js=['roles','ui-titles','lazy-load','finance/finance-today','role-landing','reception/peer-handover','reception/reception-drawer','reception/reception-shift-reminder','personal-home','app'];
const lazyFile=fs.readdirSync(path.join(root,'assets/js')).find(f=>f.endsWith('.js')&&fs.readFileSync(path.join(root,'assets/js',f),'utf8').includes('w.SSMPDLazy = {'));js[2]=lazyFile.replace(/\.js$/,'');
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css}</head><body><div id="app-root"></div><script>
window.hits=[];window.sent=[];window.ON=false;window.FAIL='';window.SSMPDToast={show(m){hits.push('toast:'+m);},error(){}};window.SSMPDI18n={textHtml:s=>s,t:s=>s,buttonHtml:()=>''};window.SSMPD_CONFIG={centerName:'سونو'};
window.SSMPDAuth={currentAdmin:{id:'rx1',name:'سلمى',role:'reception'}};
const T0=new Date(Date.now()-3*3600e3).toISOString();
window.SRV={book:4750,shift:{id:'s1',opened_at:T0},asked:false,mine:[],incoming:[],colleagues:[{id:'c1',name:'هند'},{id:'c2',name:'يارا'}]};
function handIn(a){const S=SRV,p=a.p||{};if(window.OLD)return {error:{message:'Could not find the function'}};if(a.p_action!=='state'&&a.p_action!=='inbox')sent.push({action:a.p_action,p,token:a.p_token});if(FAIL&&a.p_action!=='state'&&a.p_action!=='inbox'){const m=FAIL;FAIL='';return {error:{message:m}};}
 if(a.p_action==='state')return {data:{enabled:ON,shift:S.shift,receiver:{name:'رامي'},colleagues:S.colleagues,mine:S.mine,on_way:S.on_way,unconfirmed_out:S.unconfirmed_out,unconfirmed_in:S.unconfirmed_in,differs:S.differs,uncounted:S.uncounted,advance:S.advance}};
 if(a.p_action==='take_back'){S.on_way=S.on_way.filter(h=>h.id!==p.id);return {data:{status:'returned',id:p.id}};}
 if(a.p_action==='inbox')return {data:{incoming:S.incoming}};
 if(a.p_action==='send'&&(S.uncounted||[]).some(u=>u.id===p.shift_id)){if(p.amount!==900&&!S.lateAsked){S.lateAsked=true;return {data:{status:'recount'}};}S.uncounted=S.uncounted.filter(u=>u.id!==p.shift_id);const h={id:'h9',shift_id:p.shift_id,status:'waiting',amount:p.amount,sent_at:new Date().toISOString(),due_at:new Date(Date.now()+15*3600e3).toISOString(),to_name:'رامي',can_fix:true};S.mine=[h];return {data:{status:'sent',hand_in:h}};}
 if(a.p_action==='send'){if(p.amount!==S.book&&!S.asked){S.asked=true;return {data:{status:'recount'}};}const h={id:'h1',shift_id:'s1',status:p.amount?'waiting':'nothing',amount:p.amount,sent_at:new Date().toISOString(),due_at:new Date(Date.now()+15*3600e3).toISOString(),to_name:p.to_admin?S.colleagues.find(c=>c.id===p.to_admin).name:'رامي',received_at:null,can_fix:!!p.amount};S.mine=[h];S.shift=null;SHIFT={show:false,state:'hidden',why:'closed'};return {data:{status:'sent',hand_in:h}};}
 if(a.p_action==='fix'){S.mine[0]={...S.mine[0],amount:p.amount};return {data:{status:'fixed',hand_in:S.mine[0]}};}
 if(a.p_action==='receive'){S.incoming=S.incoming.filter(h=>h.id!==p.id);return {data:{status:'received',id:p.id}};}}
window.SHIFT={show:false,state:'open',opened_at:T0};
window.SSMPDDb={unsubscribe(){},subscribeTable:()=>null,receptionWorkspaces:()=>Promise.resolve([{id:'live-ws',mode:'live'}]),client:{channel:()=>({on(){return this},subscribe(){return this}}),rpc:(n,a)=>{
 if(n==='clinic_finance_hand_in')return Promise.resolve(handIn(a));
 if(n==='clinic_finance_peer_handover')return Promise.resolve({data:{incoming:[],outgoing:[]}});if(n==='clinic_finance_my_handover_nudges')return Promise.resolve({data:[]});
 if(n==='clinic_reception_shift_reminder')return Promise.resolve({data:SHIFT});
 if(n==='clinic_reception_workspaces')return Promise.resolve({data:[{id:'live-ws',mode:'live'}]});
 if(n==='clinic_reception_journey_hub_snapshot')return Promise.resolve({data:{appointments:[]}});
 if(n==='personal_home_inbox')return Promise.resolve({data:{notices:[],unread:0,limited:false}});if(n==='personal_home_rating_queue')return Promise.resolve({data:[]});
 return Promise.resolve({data:{generated_at:new Date().toISOString(),tasks:null,content:null,supplies:[]}});}}};
window.SSMPDReception={render:r=>{r.innerHTML='<div id="rx-page"></div>';},openSection:async()=>true,openShiftOpen:async f=>{hits.push('openShiftOpen:'+f);return true;}};
window.SSMPDBookingCash={render:r=>{r.innerHTML='<div id="bc-page"><button type="button" data-fin-action="treasury-end" onclick="hits.push(\\'treasury-end\\')">اقفل</button></div>';}};
</script>${js.map(f=>'<script src="/assets/js/'+f+'.js"></script>').join('')}<script>window.__homeApp&&__homeApp.shell();window.__homeApp&&__homeApp.go('home');</script></body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}
  res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':p.endsWith('.js')?'text/javascript; charset=utf-8':'application/octet-stream');let s=fs.readFileSync(p);if(u==='/assets/js/app.js'){s=s.toString('utf8');s=s.slice(0,s.indexOf('  // ---------- تشغيل ----------'))+'window.__homeApp={shell:renderShell,go:switchTab};})();';}res.end(s);}).listen(0);
const browser=await chromium.launch({executablePath:process.env.PW_CHROMIUM||undefined,args:['--no-sandbox']});
const ctx=await browser.newContext({viewport:{width:390,height:844},deviceScaleFactor:process.env.SHOTS?2:1}),page=await ctx.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
const shot=async n=>{if(process.env.SHOTS){await page.waitForTimeout(350);await page.screenshot({path:path.join(process.env.SHOTS,n+'-390.png')});}};
const reset=async(o={})=>{await page.goto('http://localhost:'+server.address().port);await page.evaluate(o=>{ON=!('on' in o)||o.on;if(o.old)window.OLD=true;if(o.incoming)SRV.incoming=o.incoming;if(o.colleagues)SRV.colleagues=o.colleagues;if(o.srv)Object.assign(SRV,o.srv);if(o.shift)SHIFT=o.shift;if(o.admin)SSMPDAuth.currentAdmin=o.admin;SSMPDRoleLanding.reset();SSMPDReceptionDrawer.reset();__homeApp.shell();__homeApp.go('home');},o);};
const text=s=>page.locator(s).first().innerText(),sent=()=>page.evaluate(()=>sent),noOverflow=async()=>assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no sideways scroll');
// OFF, and a server without the function: today's drawer, and «اقفل ورديتي وسلّم» still opens today's screen
for(const o of [{on:false},{old:true}]){await reset(o);await page.waitForSelector('[data-rd-home] .rd-t');await page.waitForTimeout(300);assert.equal(await page.locator('[data-ss-card]').count(),0);assert.equal(await page.evaluate(()=>!!window.SSMPDSimpleShifts),false,'file not even loaded');
 await page.click('[data-rd-home] [data-rd="end"]');await page.waitForFunction(()=>hits.includes('treasury-end'));assert.equal(await page.locator('[data-ss-send]').count(),0);}
// ON: two taps
await reset();await page.waitForSelector('[data-ss-send-open]');await noOverflow();await page.locator('[data-ss-card]').scrollIntoViewIfNeeded();await shot('1-cashier-home');
await page.click('[data-ss-how-open]');await page.waitForSelector('[data-ss-how]');await page.click('[data-ss-how] [data-ss-x]');assert.equal(await page.locator('[data-ss-how]').count(),0);
await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-send]');assert.equal(await text('[data-ss-to]'),'رامي');
await page.click('[data-ss-send] [data-ss-x]');assert.equal(await page.locator('[data-ss-send]').count(),0,'✕ closes and sends nothing');assert.equal((await sent()).length,0);
await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-send]');await page.click('[data-ss-confirm]');assert.match(await text('[data-ss-send] [data-ss-err]'),/اكتب المبلغ/);
await page.fill('[data-ss-amount]','٤٧٥٠');assert.equal(await page.inputValue('[data-ss-amount]'),'4750','digits become 0-9');assert.equal(await page.locator('[data-ss-send] [data-ss-err]').isVisible(),false,'typing clears the message');await shot('2-cashier-count');await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');
{const s=(await sent()).at(-1);assert.deepEqual(s.p,{shift_id:'s1',amount:4750});assert.match(s.token,/^[0-9a-f-]{36}$/);}
assert.match(await text('.ss-done'),/خلصت، ورديتك اتقفلت[\s\S]*4,750[\s\S]*رامي/);await noOverflow();await shot('3-cashier-done');
// fix from the done screen, then from the home card
await page.click('[data-ss-fix]');await page.fill('[data-ss-amount]','4700');await page.click('[data-ss-fix-go]');await page.waitForFunction(()=>/4,700/.test(document.querySelector('.ss-done')?.innerText||''));
await page.click('[data-ss-send] [data-ss-ok]');await page.waitForSelector('[data-ss-wait]');assert.match(await text('[data-ss-wait]'),/4,700[\s\S]*مستني استلام[\s\S]*رامي/);assert.equal(await page.locator('[data-ss-send-open]').count(),0,'no second send');await shot('4-cashier-after');
await page.click('[data-ss-fix-open]');await page.fill('[data-ss-amount]','4750');await page.click('[data-ss-fix-go]');await page.waitForSelector('.ss-done');await page.click('[data-ss-send] [data-ss-x]');await page.waitForFunction(()=>/4,750/.test(document.querySelector('[data-ss-wait]')?.innerText||''));
// wrong first count: asked once with no figure; a lost connection keeps the token
await reset();await page.waitForSelector('[data-ss-send-open]');await page.click('[data-ss-send-open]');await page.fill('[data-ss-amount]','4000');await page.click('[data-ss-confirm]');await page.waitForFunction(()=>!document.querySelector('[data-ss-err]').hidden);
{const t=await text('[data-ss-send] [data-ss-err]');assert.match(t,/عدّ الكاش تاني/);assert.doesNotMatch(t,/\d/);assert.equal(await page.inputValue('[data-ss-amount]'),'');}await shot('5-cashier-recount');
await page.evaluate(()=>{FAIL='النت قطع';});await page.fill('[data-ss-amount]','4000');await page.click('[data-ss-confirm]');await page.waitForFunction(()=>/النت قطع/.test(document.querySelector('[data-ss-err]').textContent));await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');
{const s=(await sent()).slice(-2);assert.equal(s[0].token,s[1].token,'same token on the retry');}
// by denominations, to a colleague
await reset();await page.waitForSelector('[data-ss-send-open]');await page.click('[data-ss-send-open]');await page.click('[data-ss-den]');await page.fill('[data-ss-n="200"]','23');await page.fill('[data-ss-n="50"]','3');assert.equal(await page.inputValue('[data-ss-amount]'),'4750');
await page.click('[data-ss-other]');await page.click('[data-ss-p="c1"]');assert.equal(await text('[data-ss-to]'),'هند');await page.click('[data-ss-other]');await page.click('[data-ss-p="c2"]');await shot('6-cashier-by-notes');await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');
assert.deepEqual((await sent()).at(-1).p,{shift_id:'s1',amount:4750,counts:{'200':23,'50':3},to_admin:'c2'});
// handovers nobody confirmed (20261223160000): the count screen says what not to count, by name only for what waits for me; closing still works
await reset({srv:{unconfirmed_out:[{amount:500,to_name:'هند'}],unconfirmed_in:['يارا'],differs:['هند']}});await page.waitForSelector('[data-ss-send-open]');assert.match(await text('[data-ss-differs]'),/فرق[\s\S]*هند/);await page.click('[data-ss-send-open]');
{const p=page.locator('[data-ss-notes] p');assert.equal(await p.count(),2);assert.match(await p.nth(0).innerText(),/500[\s\S]*هند[\s\S]*ما تعدّهاش/);assert.doesNotMatch(await p.nth(1).innerText(),/\d/);}await noOverflow();await shot('12-cashier-unconfirmed');
await page.fill('[data-ss-amount]','4750');await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');
// money on its way after the close, even with no shift open: «الفلوس رجعت لي» asks first, shows a refusal, then returns it
await reset({srv:{shift:null,on_way:[{id:'p1',amount:500,to_name:'هند',sent_at:new Date().toISOString()}]}});await page.waitForSelector('[data-ss-way]');assert.match(await text('[data-ss-way]'),/500[\s\S]*في الطريق[\s\S]*هند/);
await page.click('[data-ss-back]');await page.click('[data-ss-back-no]');assert.equal((await sent()).length,0);assert.equal(await page.locator('[data-ss-back-sure]').isVisible(),false);await page.click('[data-ss-back]');await page.locator('[data-ss-way]').scrollIntoViewIfNeeded();await noOverflow();await shot('13-cashier-on-way');
await page.evaluate(()=>{FAIL='الفلوس اتستلمت خلاص';});await page.click('[data-ss-back-go]');await page.waitForFunction(()=>/اتستلمت خلاص/.test(document.querySelector('[data-ss-way] [data-ss-err]').textContent));
await page.click('[data-ss-back-go]');await page.waitForFunction(()=>!document.querySelector('[data-ss-way]'));assert.deepEqual((await sent()).at(-1),{action:'take_back',p:{id:'p1'},token:null});
// a platform day: the share is shown above the count and leaves the drawer BEFORE the hand-in, once, even after a recount or a refusal
await reset();await page.waitForSelector('[data-ss-send-open]');await page.evaluate(()=>{window.order=[];window.SSMPDPlatformShare={banner:(h,id)=>{h.innerHTML='<div class="pcu-banner" data-pcu-banner><b>نسبة المنصات من درجك النهارده: 125 ج.م</b></div>';order.push('banner:'+id);return Promise.resolve({total:125});},hand:id=>{order.push('hand:'+id);return order.filter(x=>x.startsWith('hand')).length===1?Promise.reject(new Error('جرّب تاني')):Promise.resolve({handover:{total:125}});}};});
await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-send] [data-pcu-banner]');await page.fill('[data-ss-amount]','4000');await page.click('[data-ss-confirm]');await page.waitForFunction(()=>/جرّب تاني/.test(document.querySelector('[data-ss-err]').textContent));assert.equal((await sent()).length,0,'nothing is handed in when the share did not leave');
await page.click('[data-ss-confirm]');await page.waitForFunction(()=>/عدّ الكاش تاني/.test(document.querySelector('[data-ss-err]').textContent));await noOverflow();await page.fill('[data-ss-amount]','4000');await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');assert.deepEqual(await page.evaluate(()=>order),['banner:s1','hand:s1','hand:s1']);
// a shift that ended by itself without a count: its own card, no amount shown, counted before today's money, no platform share step
const U=[{id:'u1',opened_at:new Date(Date.now()-22*3600e3).toISOString(),due_at:new Date(Date.now()+3*3600e3).toISOString(),to_name:'رامي'}];
await reset({srv:{uncounted:U}});await page.waitForSelector('[data-ss-late]');assert.match(await text('[data-ss-late]'),/من غير عدّ[\s\S]*رامي/);await page.locator('[data-ss-card]').scrollIntoViewIfNeeded();await noOverflow();await shot('14-cashier-uncounted');
await page.evaluate(()=>{window.pcu=0;window.SSMPDPlatformShare={banner:()=>{pcu++;return Promise.resolve(null);},hand:()=>{pcu++;return Promise.resolve(null);}};});
await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-late-note]');assert.equal(await page.locator('[data-ss-other]').count(),0);await page.click('[data-ss-send] [data-ss-x]');assert.equal(await page.locator('[data-ss-send]').count(),0);
await page.click('[data-ss-late-open]');await page.fill('[data-ss-amount]','880');await page.click('[data-ss-confirm]');await page.waitForFunction(()=>/عدّ الكاش تاني/.test(document.querySelector('[data-ss-err]').textContent));await page.fill('[data-ss-amount]','900');await noOverflow();await shot('15-cashier-late-count');
await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');assert.match(await text('.ss-done'),/فلوس الوردية اتسجّلت[\s\S]*900/);assert.deepEqual((await sent()).at(-1).p,{shift_id:'u1',amount:900});assert.equal(await page.evaluate(()=>pcu),0);
await page.click('[data-ss-send] [data-ss-ok]');await page.waitForFunction(()=>!document.querySelector('[data-ss-late]'));await page.waitForSelector('[data-ss-send-open]');await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-send]');assert.equal(await page.locator('[data-ss-late-note]').count(),0,"today's own count");
// the card shows with no shift open too
// back to OFF with an uncounted shift left: it can still be counted, and the open shift ends the old way
await reset({on:false,srv:{uncounted:U}});await page.waitForSelector('[data-ss-late-open]');assert.equal(await page.locator('[data-ss-send-open]').count(),0);await page.click('[data-rd-home] [data-rd="end"]');await page.waitForFunction(()=>hits.includes('treasury-end'));assert.equal(await page.locator('[data-ss-send]').count(),0);
await reset({srv:{shift:null,uncounted:U}});await page.waitForSelector('[data-ss-late-open]');assert.equal(await page.locator('[data-ss-send-open]').count(),0);
// pre-service cash left on the name at 04:00 (20261223220000): its card, also with no shift open, and the late count says not to count it. In hand on an open shift: no card
await reset({srv:{shift:null,uncounted:U,advance:{amount:250,count:2,carried:250}}});await page.waitForSelector('[data-ss-advance]');assert.match(await text('[data-ss-advance]'),/250[\s\S]*باسمك[\s\S]*تحصيل قبل إجراء الخدمة معايا/);await page.locator('[data-ss-card]').scrollIntoViewIfNeeded();await noOverflow();await shot('29-cashier-advance');
await page.click('[data-ss-late-open]');await page.waitForSelector('[data-ss-advance-note]');assert.match(await text('[data-ss-advance-note]'),/250[\s\S]*ما تعدّهاش/);await noOverflow();await shot('30-cashier-late-count-advance');
await reset({srv:{shift:null,advance:{amount:250,count:2,carried:250}}});await page.waitForSelector('[data-ss-advance]');
await reset({srv:{advance:{amount:250,count:2,carried:0}}});await page.waitForSelector('[data-ss-send-open]');assert.equal(await page.locator('[data-ss-advance]').count(),0);
// in hand on an open shift (20261223233000): the count screen says how much to leave out, the close goes through with the drawer only, then the same card shows
await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-send] [data-ss-advance-note]');assert.match(await text('[data-ss-advance-note]'),/250[\s\S]*ما تعدّهاش[\s\S]*باسمك/);assert.match(await text('[data-ss-counter] .ss-f'),/كاش الدرج/);await page.fill('[data-ss-amount]','4750');await noOverflow();await shot('36-cashier-count-advance');
await page.evaluate(()=>{SRV.advance.carried=250;});await page.click('[data-ss-confirm]');await page.waitForSelector('.ss-done');assert.equal((await sent()).at(-1).p.amount,4750);await page.click('[data-ss-send] [data-ss-ok]');await page.waitForSelector('[data-ss-advance]');await page.locator('[data-ss-card]').scrollIntoViewIfNeeded();await noOverflow();await shot('37-cashier-after-advance');
await reset();await page.waitForSelector('[data-ss-send-open]');await page.click('[data-ss-send-open]');await page.waitForSelector('[data-ss-send]');assert.equal(await page.locator('[data-ss-advance-note]').count(),0);
// 9 colleagues or more: a search box (rule 12)
await reset({colleagues:Array.from({length:9},(_,i)=>({id:'k'+i,name:'زميل '+(i+1)}))});await page.waitForSelector('[data-ss-send-open]');await page.click('[data-ss-send-open]');await page.click('[data-ss-other]');await page.fill('[data-ss-q]','زميل 7');assert.equal(await page.locator('[data-ss-p]:visible').count(),1);
// the tile and the shift reminder open the same sheet
await reset();await page.waitForSelector('[data-ss-send-open]');await page.click('[data-rd-home] [data-rd="end"]');await page.waitForSelector('[data-ss-send]');
await reset({shift:{show:true,state:'close_due',reason:'stale',opened_at:new Date(Date.now()-86400e3).toISOString()}});await page.waitForSelector('[data-ss-send-open]');await page.evaluate(()=>SSMPDShiftReminder.refresh());await page.waitForSelector('[data-shift-fab]');await page.click('[data-shift-fab]');await page.click('[data-shift-open]');await page.waitForSelector('[data-ss-send]');
// the receiver: general manager, then the deputy (financial manager)
const inc=[{id:'h1',from_name:'سلمى',sent_at:new Date(Date.now()-3600e3).toISOString(),due_at:new Date(new Date(Date.now()+864e5).toLocaleDateString('en-CA',{timeZone:'Africa/Cairo'})+'T10:00:00Z').toISOString(),late:false},{id:'h2',from_name:'يارا',sent_at:new Date(Date.now()-30*3600e3).toISOString(),due_at:new Date(Date.now()-3600e3).toISOString(),late:true}];
for(const role of ['general_manager','financial_manager']){
 await reset({admin:{id:'gm1',name:'رامي',role},incoming:inc});await page.evaluate(()=>SSMPDPeerHandover.poll());await page.waitForSelector('[data-ss-inbox]');
 assert.equal(await page.locator('[data-ss-in]').count(),2);{const t=(await text('[data-ss-inbox]'));assert.match(t,/متأخر/);assert.doesNotMatch(t,/ج\.م|4,?750/,'no amount before or after');}await noOverflow();if(role==='general_manager')await shot('7-receiver');
 await page.click('[data-ss-inbox] [data-ss-x]');assert.equal(await page.locator('[data-ss-inbox]').count(),0);assert.equal(await text('[data-ss-pill]'),'2');
 await page.evaluate(()=>SSMPDPeerHandover.poll());await page.waitForTimeout(300);assert.equal(await page.locator('[data-ss-inbox]').count(),0,'does not pop up again');
 await page.click('[data-ss-pill]');await page.waitForSelector('[data-ss-inbox]');await page.click('[data-ss-got]');assert.match(await text('[data-ss-inbox] [data-ss-err]'),/اكتب المبلغ/);
 await page.fill('[data-ss-in="h1"] [data-ss-amount]','4750');await page.evaluate(()=>SSMPDPeerHandover.poll());await page.waitForTimeout(200);assert.equal(await page.inputValue('[data-ss-in="h1"] [data-ss-amount]'),'4750','a poll keeps what was typed');
 await page.click('[data-ss-got]');await page.waitForFunction(()=>document.querySelectorAll('[data-ss-in]').length===1);assert.deepEqual((await sent()).at(-1).p,{id:'h1',amount:4750});
 await page.click('[data-ss-none]');await page.click('[data-ss-none-no]');assert.equal((await sent()).length,1,'«رجوع» records nothing');await page.click('[data-ss-none]');if(role==='general_manager')await shot('8-receiver-nothing');
 await page.evaluate(()=>{FAIL='الخزنة دي مفتوحة دلوقتي باسم هند';});await page.click('[data-ss-none-go]');await page.waitForFunction(()=>/باسم هند/.test(document.querySelector('[data-ss-inbox] [data-ss-err]').textContent));
 await page.click('[data-ss-none-go]');await page.waitForFunction(()=>!document.querySelector('[data-ss-inbox]'));assert.deepEqual((await sent()).at(-1).p,{id:'h2',amount:0});assert.equal(await page.locator('[data-ss-pill]').count(),0);}
assert.deepEqual(errors,[]);console.log('simple-shifts-ui: ok — OFF keeps today\'s flow; two-tap hand-in, recount, notes, colleague, fix, reminder; receiver blind inbox for both roles');
await browser.close();server.close();})().catch(e=>{console.error(e);process.exit(1);});
