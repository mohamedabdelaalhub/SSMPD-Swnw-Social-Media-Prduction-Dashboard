// ci:fast
// «عهدة درج الاستقبال» accounting tab in Swnw Calm (owner 2026-12-13): same data and buttons, new look — calm root, white tiles with «ج.م»,
// the pending refill card with the only primary button, movements card (period + CSV + table), setup card; every button still wired
// (approve / reject / تمام / رفض / الإيصال / عرض / CSV / حفظ / طلب تعويض + its ✕).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const base={float:{target:5000,max:500,holder_name:'دعاء'},balance:3120,spent:1880,me:'me',can_approve:true,can_review:true,can_setup:true,from:'2026-12-01',to:'2026-12-13',
 last_count:{kind:'count',amount:3120,expected:3120,status:'received',receiver_name:'منار',created_at:'2026-12-12T10:00:00Z'},
 moves:[{id:'p1',kind:'refill',status:'pending',amount:1880,source:'main',created_by:'x',created_name:'دعاء',created_at:'2026-12-13T08:00:00Z'},
  {id:'s1',kind:'spend',post_review:'pending',amount:350,item_label:'نظافة',reason:'منظفات',created_by:'x',created_name:'دعاء',created_at:'2026-12-12T08:00:00Z',receipt_path:'r/1.jpg'}],shifts:[],accounts:[]};
function env(st){const w=new JSDOM('<div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[];
 w.SSMPDDb={client:{rpc:(fn,a)=>{calls.push(a.p_action);return Promise.resolve({data:a.p_action==='finance'?st:{amount:1880}});},storage:{from:()=>({createSignedUrl:async()=>({data:{signedUrl:'https://x/r'}})})}}};
 w.SSMPDToast={show(){}};w.prompt=()=>'سبب واضح';w.confirm=()=>true;w.open=()=>{calls.push('open');};w.URL.createObjectURL=()=>'blob:x';
 w.SSMPDMoney={format:n=>Number(n||0).toLocaleString('en-US')};w.SSMPDFinanceControls={panel:()=>'',act(){},due(){},ledger(){}};
 w.eval(fs.readFileSync('assets/js/finance/finance-drawer-float.js','utf8'));return {w,d,calls};}
(async()=>{
 let {w,d,calls}=env(base);const box=d.getElementById('host');await w.SSMPDFinanceDrawerFloat.load(box);
 const root=box.querySelector('[data-dfl-ready]');assert.ok(root.classList.contains('calm'),'calm root');
 assert.equal(box.querySelectorAll('.dfl-hk .dfl-s').length,4);const hero=box.querySelector('.dfl-hk');assert.ok(hero,'hero block (owner 2026-12-13)');assert.equal(hero.querySelector('.hk-n b').textContent,'3,120','hero = cash in the float');assert.match(hero.querySelector('.hk-chip').textContent,/62%\s*من العهدة الثابتة/,'share of the fixed float');assert.equal(hero.querySelectorAll('.hk-s').length,4,'4 supporting numbers');assert.match(hero.textContent,/اتصرف من العهدة في الفترة\s*350/,'spent in the period');assert.match(box.querySelector('.dfl-hk .dfl-s').textContent,/5,000\s*ج\.م/,'tile shows ج.م');
 assert.equal(box.querySelectorAll('.calm-btn.primary').length,1,'one primary button');assert.ok(box.querySelector('.calm-btn.primary[data-dfl-approve]'),'primary = اعتماد التعويض');
 assert.ok(box.querySelector('.dfl-card.dfl-moves [data-dfl-period]')&&box.querySelector('.dfl-card.dfl-moves table'),'period + table in one card');
 assert.match(box.querySelector('.dfl-card-h h4').textContent,/الحركات\s*2/);assert.ok(box.querySelector('.dfl-card.dfl-setup'),'setup card');
 box.querySelector('[data-dfl-approve]').click();await tick();assert.ok(calls.includes('refill_decide'),'approve → refill_decide');
 calls.length=0;await w.SSMPDFinanceDrawerFloat.load(box);box.querySelector('[data-dfl-reject]').click();await tick();assert.ok(calls.includes('refill_decide'),'reject → refill_decide');
 calls.length=0;await w.SSMPDFinanceDrawerFloat.load(box);box.querySelector('[data-dfl-ok]').click();await tick();assert.ok(calls.includes('review'),'تمام → review');
 calls.length=0;await w.SSMPDFinanceDrawerFloat.load(box);box.querySelector('[data-dfl-bad]').click();await tick();assert.ok(calls.includes('review'),'رفض → review');
 calls.length=0;await w.SSMPDFinanceDrawerFloat.load(box);box.querySelector('[data-dfl-receipt]').click();await tick();assert.ok(calls.includes('open'),'الإيصال opens');
 calls.length=0;box.querySelector('[data-dfl-period]').dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();assert.ok(calls.includes('finance'),'عرض reloads the period');
 await w.SSMPDFinanceDrawerFloat.load(box);box.querySelector('[data-dfl-csv]').click();
 calls.length=0;box.querySelector('[data-dfl-setup]').dispatchEvent(new w.Event('submit',{cancelable:true}));await tick();assert.ok(calls.includes('setup'),'حفظ → setup');
 // no pending refill → «طلب تعويض» is the primary button; its window has ✕ and the calm look
 ({w,d,calls}=env(Object.assign({},base,{moves:base.moves.slice(1)})));const b2=d.getElementById('host');await w.SSMPDFinanceDrawerFloat.load(b2);
 const rf=b2.querySelector('.calm-btn.primary[data-dfl-refill]');assert.ok(rf,'«طلب تعويض» primary');rf.click();const m=d.querySelector('.dfl-modal.calm');assert.ok(m,'calm window');
 assert.ok(m.querySelector('.calm-btn.primary[type=submit]'),'confirm');m.querySelector('.modal-close[data-dfl-close]').click();assert.ok(!d.querySelector('.dfl-modal'),'✕ closes');
 console.log('drawer-float-calm-dom: ok');})().catch(e=>{console.error(e);process.exit(1);});
