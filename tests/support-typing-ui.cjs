// The typing sign (owner 2026-12-29) on the REAL page at 1280 and 390 with the REAL database functions (helpers/questions-db.cjs): only when support signals it, only on my own item, two states,
// renewed, gone with the reply / by its own time with the network cut, nothing asked while the window is closed or the page hidden, writing goes on under it, heard once, still with reduced motion.
// «It arrived, you may close» after sending. 5 seconds are 0.25 here. SHOTS=<dir> writes PNGs.
const assert=require('node:assert/strict'),path=require('path'),{chromium}=require('./helpers/page-playwright.cjs'),{openRealHome}=require('./helpers/real-home.cjs'),{open,mig,U}=require('./helpers/questions-db.cjs');
const SHOTS=process.env.SHOTS,wait=t=>new Promise(r=>setTimeout(r,t));
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{await Promise.all([1280,390].map(async width=>{const D=await open(),{q,one}=D;
 for(const m of ['20261226120000_questions_decisions','20261226130000_item_people','20261229600000_support_typing'])await D.db.exec(mig(m));
 for(const [n,r] of [[1,'reception'],[2,'super_admin'],[4,'reception']])await q('insert into public.admins(id,user_id,email,name,role) values($1,$1,$2,$3,$4)',[U(n),n+'@invalid.test','تجربة '+n,r]);await one('select modreq.set_decider($1)',[U(2)]);
 const submit=async(n,b)=>{const r=await D.as(n,'select public.modification_request_submit($1)',[{body:b}]);return[r.number,r.id];},ask=async(n,b)=>{const k=await one('select modreq.ask($1,$2)',[U(n),b]);return[k,await one('select id from modreq.questions where number=$1',[k])];};
 const [r1,id1]=await submit(1,'طلب تجربة أول للعلامة'),[r2,id2]=await submit(1,'طلب تجربة ثانٍ للعلامة'),[r4]=await submit(4,'طلب تجربة لموظف آخر'),[q1,qid]=await ask(1,'سؤال تجربة للعلامة؟');
 const calls=[];let old=false,cut=false;const sql=D.serve(1,/^(claude_|modification_request_|support_typing)/),serve=async(f,a)=>{calls.push(f);if(f==='support_typing_now'){if(old)return{data:null,error:{code:'PGRST202',message:'Could not find the function'}};if(cut)return{data:null,error:{message:'Failed to fetch'}};}return sql(f,a);};
 const n=()=>calls.filter(f=>f==='support_typing_now').length,sign=(kind,k,s=120,state='typing')=>one('select modreq.support_typing($1,$2,$3,$4)',[kind,k,s,state]);
 const h=await openRealHome(browser,{width,role:'reception',name:'موظف تجربة',approvals:0,notif:'0',scale:1,serve}),p=h.page;
 const quick=()=>p.evaluate(()=>{const sT=window.setTimeout;window.setTimeout=(f,t,...a)=>sT(f,t>2000&&t<=20000&&/support-typing/.test(new Error().stack)?t/20:t,...a);window.__hide=v=>{Object.defineProperty(document,'hidden',{configurable:true,get:()=>v});document.dispatchEvent(new Event('visibilitychange'));};});await quick();
 const itk=id=>p.locator(`[data-itk="request:${id}"]`),s=l=>l.locator('[data-sup-type]'),shot=async k=>{if(SHOTS)await p.screenshot({path:path.join(SHOTS,k+'-'+width+'.png')});};
 // closed: nothing is asked, also while support works
 await sign('request',r1);await wait(900);assert.equal(n(),0);
 // open: my request has it, the other one not, and nobody else's is sent
 await p.evaluate(()=>{SSMPDModRequest.open('mine');});await s(itk(id1)).waitFor();assert.equal(await p.locator('[data-sup-type]').count(),1);assert.match(await s(itk(id1)).innerText(),/^الدعم الفني يكتب الآن$/);assert.equal(await s(itk(id1)).locator('i b').count(),3);await sign('request',r4);await wait(400);assert.equal(await p.locator('[data-sup-type]').count(),1);await shot('typing');
 // one at a time, near the pace; the voice changes only with the state
 await p.evaluate(()=>{window.__heard=[];new MutationObserver(()=>__heard.push(document.querySelector('.sup-voice').textContent)).observe(document.querySelector('.sup-voice'),{childList:true,characterData:true,subtree:true});});
 const c0=n(),t0=Date.now();await wait(1500);const got=n()-c0,most=(Date.now()-t0)/250+1;assert(got>=2&&got<=most,'asked '+got);assert.deepEqual(await p.evaluate(()=>__heard),[]);assert.equal(await p.locator('.sup-voice').getAttribute('aria-live'),'polite');
 // writing goes on while it changes, twice
 const box=itk(id1).locator('[data-i-com]');await box.click();await p.keyboard.type('كلام ');await sign('request',r1,120,'review');await p.locator('[data-sup-type=review]').waitFor();await p.keyboard.type('مستمر');assert.equal(await box.inputValue(),'كلام مستمر');assert.match(await s(itk(id1)).innerText(),/تتم مراجعة رسالتك/);assert.deepEqual(await p.evaluate(()=>__heard),['تتم مراجعة رسالتك']);
 // sent: it arrived, he may close; the sign stays, in its place
 await itk(id1).locator('[data-i-send]').click();await itk(id1).locator('[data-sup-told]').waitFor();assert.match(await itk(id1).innerText(),/وصلت رسالتك\. يمكنك إغلاق الشاشة، وسيظهر الرد في الإشعارات\./);assert.equal(await p.locator('[data-sup-told]').count(),1);assert.equal(await s(itk(id1)).count(),1);assert(await itk(id1).evaluate(x=>{const [a,b,m]=['[data-sup-type]','.itk-f','.itk-m'].map(k=>x.querySelector(k).getBoundingClientRect());return m.bottom<=a.top+1&&a.bottom<=b.top+1;}));
 // the reply: the sign goes
 await one('select modreq.request_reply($1,$2)',[r1,'رد تجربة']);await s(itk(id1)).waitFor({state:'detached'});await itk(id1).locator('[data-sup-told]').waitFor({state:'detached'});
 // hidden page: nothing; back: at once
 await p.evaluate(()=>__hide(true));await wait(400);const c1=n();await wait(700);assert.equal(n(),c1);await sign('request',r2);await p.evaluate(()=>__hide(false));await s(itk(id2)).waitFor({timeout:2000});
 // the network is cut: it goes by its own time, never stuck
 await sign('request',r2,2);await wait(600);cut=true;await s(itk(id2)).waitFor({state:'detached',timeout:3500});cut=false;assert.equal(await p.locator('.sup-voice').innerText(),'');
 // closed again: nothing more
 await p.evaluate(()=>SSMPDModRequest.close());await wait(400);const c2=n();await wait(700);assert.equal(n(),c2);
 // a question: the same sign and line
 await p.evaluate(()=>{SSMPDModRequest.ask('mine');});const a=p.locator(`[data-ask-q="${qid}"]`);await a.locator('textarea').fill('هل المقصود الكل؟');await a.locator('[data-ask-clarify]').click();await a.locator('[data-sup-told]').waitFor();await sign('question',q1);await s(a).waitFor();
 assert.notEqual(await s(a).locator('b').first().evaluate(x=>x.ownerDocument.defaultView.getComputedStyle(x).display),'none');await shot('question');await one('select modreq.ask_reply($1,$2)',[q1,'رد تجربة']);await s(a).waitFor({state:'detached'});
 // an answer: received, and he may close; support reads it
 await a.locator('textarea').fill('رد كامل');await a.locator('[data-ask-send]').click();await a.locator('[data-ask-sent] [data-sup-told]').waitFor();await sign('question',q1,120,'review');await s(a).waitFor();await p.evaluate(()=>SSMPDAsk.close());
 // reduced motion: the dots stand still
 const css=require('fs').readFileSync(path.join(__dirname,'../assets/css/support-typing.css'),'utf8'),m=await h.ctx.newPage();await m.setContent('<style>'+css+'</style><p class="sup-type"><i><b></b></i></p>');const anim=()=>m.locator('b').evaluate(x=>getComputedStyle(x).animationName);assert.equal(await anim(),'sup-dot');await m.emulateMedia({reducedMotion:'reduce'});assert.equal(await anim(),'none');await m.close();
 // a server without it: asked once, the windows work as before
 old=true;await p.reload();await p.waitForSelector('#view-container');await wait(1200);await quick();const c3=n();await p.evaluate(()=>{SSMPDModRequest.open('mine');});await itk(id1).locator('[data-i-com]').waitFor();await wait(1200);assert.equal(n(),c3+1);assert.equal(await p.locator('[data-sup-type]').count(),0);
 assert.deepEqual(h.errors.filter(e=>/typing|ask|SSMPDMod|talk/i.test(e)),[]);assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1));await h.ctx.close();}));
 console.log('PASS support typing UI: 1280 + 390, own item, two states, renewed, reply, time ended, closed and hidden ask nothing, writing, voice, reduced motion, older server.');
}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
