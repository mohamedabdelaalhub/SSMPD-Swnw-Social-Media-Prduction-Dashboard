// ci:fast
// Owner bug 2026-12-07 (screenshot, super admin, «حسابات آخر الشهر» December): the cards had NO buttons. Cause: accounts-cards.js
// decorate() runs twice (before and after the audits load); the second run rebuilt the cards from the table whose buttons the first run had
// moved away. Fix: clean() puts every moved button back in its cell first. Here, as the financial manager and as the super admin (the flags
// the server gives each role), on the فيزيتا card: «التفاصيل», «مراجعة الفترة», «طلب سداد» exist after BOTH decorations and open their
// windows (each with ✕); and a platform with nothing remaining says the remaining is 0 until «مراجعة الفترة» is approved.
const fs=require('fs'),assert=require('node:assert/strict'),{JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]}));
const tick=(ms=10)=>new Promise(r=>setTimeout(r,ms));
(async()=>{
 for(const role of ['financial_manager','super_admin']){
  const dom=new JSDOM('<!doctype html><body><main id="fin"></main></body>',{runScripts:'outside-only'}),w=dom.window,d=w.document,calls=[];
  let remaining=300;
  const parties=()=>[{key:'vezeeta',name:'فيزيتا',direction:'payable',platform:true,percent:25,count:6,accrued:1100,settled:0,pending:0,remaining},
   {key:'lab',name:'المعمل',direction:'payable',percent:null,count:2,accrued:160,settled:0,pending:0,remaining:160}];
  const server=(a,p)=>{if(a==='statement')return {month:'2026-12-01',can_rate:role==='super_admin',can_request:true,can_review:true,can_audit:true,main_shift:'msh',parties:parties(),settlements:[]};
   if(a==='audits')return {audits:[],can_review:true};if(a==='lines')return {lines:[],items:null};if(a==='audit_preview'||a==='ours')return {ours:1100};return {};};
  w.SSMPDToast={show:()=>{}};w.crypto.randomUUID=()=>'tok';
  w.SSMPDDb={client:{rpc:async(n,a)=>{calls.push(a.p_action);return {data:server(a.p_action,a.p)};}}};
  w.SSMPDFinanceControls={panel:t=>'prior:'+t};w.SSMPDShiftExpenses={decorate:()=>{}};
  w.eval(fs.readFileSync('assets/js/finance/accounts-cards.js','utf8'));w.eval(fs.readFileSync('assets/js/finance/month-end-accounts.js','utf8'));
  const open=async()=>{d.getElementById('fin').innerHTML=w.SSMPDFinanceControls.panel('month-end',{},{});for(let i=0;i<6;i++)await tick();return d.querySelector('[data-month-end]');};
  let box=await open();
  assert.ok(calls.includes('audits'),'the second decoration ran (after the audits)');
  const card=[...box.querySelectorAll('[data-ac-card]')].find(c=>/فيزيتا/.test(c.textContent));assert.ok(card,role+': فيزيتا card');
  for(const [sel,name] of [['[data-mea-lines="vezeeta"]','التفاصيل'],['[data-mea-audit="vezeeta"]','مراجعة الفترة'],['[data-mea-settle="vezeeta"]','طلب سداد']]){
   const b=card.querySelector(sel);assert.ok(b,role+': «'+name+'» on the فيزيتا card');assert.equal(b.textContent.trim(),name);
   b.click();for(let i=0;i<4;i++)await tick();const m=d.querySelector('.mea-modal');assert.ok(m,role+': «'+name+'» opens its window');
   const x=m.querySelector('[data-mea-x],.modal-close,[aria-label="إغلاق"],[aria-label="قفل"]')||[...m.querySelectorAll('button')].find(z=>/✕|×/.test(z.textContent));assert.ok(x,'✕ in «'+name+'»');x.click();await tick();
   if(d.querySelector('.mea-modal'))d.querySelector('.mea-modal').remove();
  }
  assert.ok(box.querySelector('[data-ac-card] [data-mea-lines="lab"]'),'lab card keeps «التفاصيل»');
  assert.equal(!!box.querySelector('[data-ac-card] [data-mea-rate]'),role==='super_admin','«تعديل» (rate) only where the server allows it');
  // nothing remaining yet on the platform → the card says why
  remaining=0;box=await open();const c0=[...box.querySelectorAll('[data-ac-card]')].find(c=>/فيزيتا/.test(c.textContent));
  assert.match(c0.textContent,/المتبقي صفر لحد ما «مراجعة الفترة» تتعتمد/);assert.match(c0.textContent,/1,100\.00 مستني المراجعة/);
  assert.ok(c0.querySelector('[data-mea-audit="vezeeta"]'),'«مراجعة الفترة» still there');assert.ok(!c0.querySelector('[data-mea-settle="vezeeta"]'),'no «طلب سداد» with nothing remaining');
 }
 console.log('month-end card buttons: ok');
})().catch(e=>{console.error(e);process.exit(1);});
