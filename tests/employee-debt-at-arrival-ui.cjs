// «على حساب الموظف (يتخصم من المرتب)» in «تحصيل عند الوصول» (owner report 2026-12-08 via main chat 7, visit 445: «مفيش اوبشن يتخصم من
// المرتب»). Covers assets/js/hr/employee-debt.js (arrival) + assets/js/reception/arrival-collect.js (the hook, the card) with the
// REAL server functions of 20261126210000 + 20261208150000 (PGlite, tests/helpers/employee-debt-arrival-db.cjs), called AS the
// RECEPTION member (Mazen) in a LIVE workspace; the page's own stylesheets; the modal is the reception modal's markup. Rules 9 / 10:
//   1) an employee's visit (100 − «خصم العاملين 40%» = 60) → «تحصيل عند الوصول» shows «على حساب الموظف (يتخصم من المرتب)» next to
//      «حصّل 60» / «هيدفع بعدين» → the employee block (the employee, once / installments, first month, reason) → no reason → refused
//      → with a reason «ابعت للموافقة» → the server row: pending, on the visit, 60, by Mazen; no payment
//   2) the arrival does not open again; the board card says «على حساب الموظف — … — مستني الموافقة»
//   3) another patient (not an employee) → no such button; ✕ closes every window                              1280 + 390, shots.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),makeDb=require('./helpers/employee-debt-arrival-db.cjs');
const ROOT=path.resolve(__dirname,'..'),SHOTS=process.env.RECEPTION_QA;
const CSS=[...fs.readFileSync(path.join(ROOT,'index.html'),'utf8').matchAll(/<link[^>]+href="([^"]+\.css)[^"]*"/g)].map(m=>m[1].split('?')[0]).filter(f=>!/^https?:/.test(f)&&fs.existsSync(path.join(ROOT,f)));   // the page's stylesheets, in order
(async()=>{const browser=await chromium.launch();try{for(const width of [1280,390]){
 const {db,q,one,as,id}=await makeDb();
 const W=id(),PT=id(),PT2=id(),EMP=id(),AP=id(),V=id(),AP2=id(),V2=id();
 await q("insert into clinic_reception.workspaces values($1,'live')",[W]);
 await q("insert into clinic_people.people(id,full_name,code,finance_subject) values($1,'موظفة تجربة','EMP-000007','emp7')",[EMP]);
 await q("insert into clinic_reception.patients values($1,$3,'موظفة تجربة'),($2,$3,'مريض تجربة')",[PT,PT2,W]);
 await q("insert into clinic_reception.staff_map values($1,$2,'self')",[PT,EMP]);
 for(const [ap,v,no,pt] of [[AP,V,445,PT],[AP2,V2,446,PT2]]){
  await q("insert into clinic_reception.appointments(id,discount_staff_id) values($1,$2)",[ap,pt===PT?EMP:null]);
  await q("insert into clinic_reception.visits(id,appointment_id,visit_no,workspace_id,patient_id,status) values($1,$2,$3,$4,$5,'open')",[v,ap,no,W,pt]);
  await q("insert into clinic_reception.to_collect values($1,60)",[v]);}
 const page=await browser.newPage({viewport:{width,height:width<500?844:900},deviceScaleFactor:SHOTS?2:1,timezoneId:'Africa/Cairo'}),errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 // every call from the page runs AS Mazen (reception)
 await page.exposeFunction('rxRpc',async(name,args)=>{await as('mazen');await db.exec('set role authenticated');
  try{const keys=Object.keys(args),sql='select public.'+name+'('+keys.map((k,i)=>k+'=>$'+(i+1)).join(',')+') r';
   return {data:(await q(sql,keys.map(k=>args[k]))).rows[0].r,error:null};}
  catch(e){return {data:null,error:{message:e.message}};}finally{await db.exec('reset role');}});
 await page.route('https://ed.test/**',r=>{const u=new URL(r.request().url()),f=path.join(ROOT,decodeURIComponent(u.pathname));
  if(u.pathname==='/')return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><main class="calm" style="padding:16px"><div class="journey-card" data-appointment="'+AP+'"><b>موظفة تجربة — زيارة 445</b><span class="journey-badge-waiting">منتظر</span><div class="journey-card-actions"></div></div></main></body></html>'});
  if(fs.existsSync(f))return r.fulfill({path:f});return r.fulfill({status:404,body:''});});
 await page.goto('https://ed.test/');
 for(const f of CSS)await page.addStyleTag({url:'/'+f});
 await page.evaluate(({W})=>{const d=document;
  window.SSMPDAuth={currentAdmin:{id:'mazen',role:'reception',name:'مازن'}};window.SSMPDRoles={rolesOf:()=>['reception']};window.__toasts=[];window.SSMPDToast={show:m=>window.__toasts.push(m)};
  window.SSMPDDb={client:{rpc:(n,a)=>window.rxRpc(n,a)}};
  // the reception modal's markup (reception-workspace.js modal()): header + ✕, form, footer ok / cancel, a status line
  const modal=(title,body,save,onSaved,opts)=>{if(d.querySelector('.rx-modal'))return null;const m=d.createElement('div');m.className='modal-backdrop rx-modal';
   m.innerHTML='<section class="modal" role="dialog" aria-modal="true"><header class="modal-head"><h3 id="rx-title">'+title+'</h3><button type="button" class="modal-close" aria-label="إغلاق">✕</button></header><form class="rx-form">'+body
    +'<p class="rx-status" data-rx-status role="status"></p><footer><button type="submit" class="btn btn-primary">'+((opts&&opts.ok)||'حفظ')+'</button><button type="button" class="btn" data-cancel>'+((opts&&opts.cancel)||'إلغاء')+'</button></footer></form></section>';
   d.body.appendChild(m);m.querySelector('.modal-close').onclick=()=>m.remove();m.querySelector('[data-cancel]').onclick=()=>m.remove();
   m.querySelector('form').onsubmit=async e=>{e.preventDefault();const f=e.target;if(!f.reportValidity())return;const v={};new FormData(f).forEach((x,k)=>{v[k]=x;});
    try{await save(v,crypto.randomUUID());m.remove();if(onSaved)onSaved();}catch(err){m.querySelector('[data-rx-status]').textContent=err.message||String(err);}};
   return m;};
  window.__c={workspace:W,data:{workspace:{id:W,mode:'live'}},modal};},{W});
 for(const f of ['assets/js/latin-digits.js','assets/js/hr/employee-debt.js','assets/js/reception/arrival-collect.js'])if(fs.existsSync(path.join(ROOT,f)))await page.addScriptTag({url:'/'+f});
 const shot=async n=>{if(SHOTS){fs.mkdirSync(SHOTS,{recursive:true});await page.screenshot({path:path.join(SHOTS,'arrival-employee-'+n+'-'+width+'.png')});}};
 const sql=async(s,p)=>{await db.exec('reset role');return (await q(s,p)).rows;};
 // 1) the employee's visit → the option
 await page.evaluate(({V})=>window.SSMPDArrivalCollect.afterArrive({c:window.__c,visit_id:V}),{V});
 await page.waitForSelector('.rx-modal [data-emd-arrival]',{timeout:10000});
 assert.equal(await page.textContent('#rx-title'),'تحصيل عند الوصول');
 assert.equal((await page.textContent('[data-emd-arrival]')).trim(),'على حساب الموظف (يتخصم من المرتب)');
 assert.match(await page.textContent('.rx-modal .ac-acts'),/حصّل 60/,'next to «حصّل 60» and «هيدفع بعدين»');
 assert(await page.isVisible('.rx-modal .modal-close'),'✕ (rule 10)');
 await shot('1-option');
 await page.click('[data-emd-arrival]');
 await page.waitForSelector('.rx-modal [data-emd-plan]');
 assert.equal(await page.textContent('#rx-title'),'على حساب الموظف — يتخصم من المرتب');
 assert.match(await page.textContent('[name=emd_person]'),/EMP-000007/,'the employee, by code');
 assert.equal(await page.inputValue('[name=emd_person]'),EMP,'the discount\'s employee preselected');
 assert.match(await page.textContent('[data-emd-plan]'),/60\.00/,'the amount: 60');
 await page.click('[data-emd-plan] input[value=split]');assert(await page.isVisible('[data-emd-months]'),'installments → months');
 await page.click('[data-emd-plan] input[value=once]');
 await shot('2-block');
 await page.click('.rx-modal footer [type=submit]');
 assert.equal(await page.$eval('[name=emd_reason]',e=>e.validity.valid),false,'no reason → refused');
 assert.equal((await sql('select count(*) n from clinic_finance.employee_debts'))[0].n,0,'nothing sent');
 await page.fill('[name=emd_reason]','كشف الموظفة — يتخصم من المرتب');
 await page.click('.rx-modal footer [type=submit]');
 await page.waitForFunction(()=>!document.querySelector('.rx-modal'),null,{timeout:10000});
 const R=(await sql("select status,amount::numeric a,invoice_id,visit_id,months,requested_by from clinic_finance.employee_debts"))[0];
 const mazen=(await sql("select id from admins where name='mazen'"))[0].id;
 assert.deepEqual([R.status,+R.a,R.invoice_id,R.visit_id,R.months,R.requested_by],['pending',60,null,V,1,mazen],'the server row: pending on the visit, 60, by Mazen');
 assert.equal((await sql('select count(*) n from clinic_reception.payments'))[0].n,0,'no cash into the drawer');
 assert(await page.evaluate(()=>window.__toasts.some(t=>/اتبعت للموافقة — على حساب الموظف/.test(t))),'the toast');
 // 2) the arrival does not open again; the card
 assert.equal(await page.evaluate(({V})=>window.SSMPDArrivalCollect.afterArrive({c:window.__c,visit_id:V}),{V}),null,'not asked again');
 assert.equal(await page.$('.rx-modal'),null);
 await page.evaluate(()=>{window.SSMPDArrivalCollect.state.boardAt=0;window.SSMPDArrivalCollect.decorateBoard(document.querySelector('main'),window.__c);});
 await page.waitForSelector('[data-ac-employee]',{timeout:10000});
 assert.equal((await page.textContent('[data-ac-employee]')).trim(),'على حساب الموظف — موظفة تجربة — مستني الموافقة');
 await shot('3-card');
 // 3) not an employee → no such button; ✕ closes
 await page.evaluate(({V2})=>window.SSMPDArrivalCollect.afterArrive({c:window.__c,visit_id:V2}),{V2});
 await page.waitForSelector('.rx-modal .ac-acts');await page.waitForTimeout(600);
 assert.equal(await page.$('[data-emd-arrival]'),null,'not an employee → no «على حساب الموظف»');
 await page.click('.rx-modal .modal-close');assert.equal(await page.$('.rx-modal'),null,'✕ closes');
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no overflow '+width);
 assert.deepEqual(errors,[]);await page.close();await db.close();}
 console.log('PASS employee debt at arrival UI (reception, live, real server functions, 1280/390): «على حساب الموظف (يتخصم من المرتب)» next to «حصّل 60» / «هيدفع بعدين» → the employee block (EMP-000007 preselected, once / installments) → a reason is required → «ابعت للموافقة» → pending on the visit, 60, by the reception, no payment; not asked again; the card «على حساب الموظف — … — مستني الموافقة»; not an employee → no button; ✕ closes.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
