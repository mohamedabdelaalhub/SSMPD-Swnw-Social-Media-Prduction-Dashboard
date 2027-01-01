// ci:fast
// 20261218120000 (owner bug 2026-12-18, Mazen): after handing the shift over the home safe says «سلّمت ورديتك — مستنية استلام …» and never «اقفل ورديتك» / «تسليم».
// Owner 2026-11-17 «افتح وردية اليوم»: popup every 5 min until the shift is open; «بعدين» shrinks it into a floating safe
// (orange closed/opening → green open → yellow closing), gone when hidden.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('node:fs'),assert=require('node:assert/strict');
const tick=ms=>new Promise(r=>setTimeout(r,ms||30));
const run=async(role,answer)=>{
 const dom=new JSDOM('<nav><button data-goto="reception_services"></button></nav><div class="ssmpd-aa-launch" style="position:fixed;left:16px;bottom:72px;width:44px;height:44px"></div>',{url:'https://board.test/',runScripts:'outside-only',pretendToBeVisual:true}),w=dom.window,errors=[],calls=[],opened=[];
 w.addEventListener('error',e=>errors.push(e.message));
 w.SSMPDAuth={currentAdmin:{id:'u-'+role,role}};
 const t={w,errors,calls,opened,answer};
 w.SSMPDDb={client:{rpc:async n=>{calls.push(n);return {data:t.answer,error:null};}}};
 w.SSMPDReception={openShiftOpen:async f=>{opened.push(f);return true;}};
 w.eval(fs.readFileSync('assets/js/reception/reception-shift-reminder.js','utf8'));
 w.SSMPDShiftReminder.refresh();await tick();
 t.box=()=>w.document.querySelector('[data-shift-reminder]');t.fab=()=>w.document.querySelector('[data-shift-fab]');
 t.set=async a=>{t.answer=a;w.SSMPDShiftReminder.refresh();await tick();};
 return t;
};
(async()=>{
 // «اللي سلّم ما يتسألش تاني» (20261218120000): handed over, receiver not confirmed yet → quiet safe, no «اقفل ورديتك», no «تسليم»
 const t=await run('reception',{show:false,state:'handed',receiver:'مريم (الحسابات)',amount:5710,at:new Date().toISOString()});
 t.w.SSMPDPeerHandover={openSend:()=>{t.peer=(t.peer||0)+1;}};
 assert.equal(t.box(),null,'no popup by itself');const f=t.fab();assert(f,'a quiet floating safe');assert.match(f.className,/is-handed/);
 assert.match(f.getAttribute('aria-label'),/سلّمت ورديتك — مستنية استلام مريم \(الحسابات\)/);
 f.click();await tick();const b=t.box();assert(b,'click opens the note');assert.equal(b.querySelector('h2').textContent,'سلّمت ورديتك');
 assert.match(b.textContent,/مستنية استلام مريم \(الحسابات\)/);assert.doesNotMatch(b.textContent,/اقفل/);assert.equal(b.querySelector('[data-shift-peer]'),null,'never «تسليم»');
 b.querySelector('[data-shift-open]').click();await tick();assert.equal(t.box(),null,'«تمام» closes');assert.equal(t.peer||0,0);
 t.fab().click();await tick();t.box().querySelector('[data-shift-x]').click();await tick();assert.equal(t.box(),null,'✕ closes');
 // received → nothing; a due shift still asks and keeps «تسليم» + ✕
 await t.set({show:false,state:'hidden',why:'handed'});assert.equal(t.fab(),null);assert.equal(t.box(),null);
 await t.set({show:false,state:'close_due',reason:'punched_out',opened_at:new Date().toISOString()});t.fab().click();await tick();
 assert(t.box().querySelector('[data-shift-peer]'),'a really open shift keeps «تسليم»');assert(t.box().querySelector('[data-shift-x]'),'✕ there too');
 assert.deepEqual(t.errors,[]);
 console.log('PASS shift reminder after handover (reception): «سلّمت ورديتك — مستنية استلام …» quiet safe, no «اقفل» / «تسليم», «تمام» + ✕ close; received → nothing; an open due shift unchanged');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
