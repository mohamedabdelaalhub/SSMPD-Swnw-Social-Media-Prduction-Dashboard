// ci:fast
// «تطبيق نسبة حالة الدكتور بأثر رجعي» (owner 2026-12-10 option ج, mig 20261210910000). Real browser, real CSS, the real contracts screen
// (harness of contracts-owner-override-dom.cjs), server mocked like the real RPC public.clinic_finance_own_case_retro. Rule 9 / 10 / 12:
//   accountant (create only): the contract's ⋯ menu has the button; the form shows the 1st of the month as the earliest day; typing the
//     rate shows the preview (the paid-out case marked); «حفظ» sends 'request' {contract_id, rate, effective_from, reason}; ✕ closes.
//   financial manager (review): the same button opens the pending request with its cases; «اعتماد» sends 'review' {id, approve, note}.
//   accountant again on a pending request of her own → no review window (a message only).
//   a contract that already has an own-case rate / a fixed contract → no button.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const CSS=[...fs.readFileSync('index.html','utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]).filter(f=>fs.existsSync(f));
const today='2026-12-10';
const mk=(i,key,name,o)=>Object.assign({id:'c'+i,doctor_key:key,doctor_name:name,service_scope:'S'+i,valid_from:'2026-11-09',valid_to:'2027-12-31',rate:60,fee_kind:'percent',base_scope:'service',deduction:'none',basis:'performed',status:'active',reference:'R-'+key,created_by:'maker',created_at:'2026-11-01T10:00:00Z'},o||{});
const all=[mk(1,'EMP-000001','د. نفسية تجريبية'),mk(2,'EMP-000002','د. بنسبة جاهزة',{own_patient_rate:70}),mk(3,'EMP-000003','د. ثابت',{fee_kind:'fixed',rate:0,fixed_amount:100})];
const counts={total:3,by_status:{active:3},doctors:3,doctors_active:3,active_now:3,ending_30:0,today,test_keys:[]};
const ORDERS=[{order_id:'o457',executed_on:'2026-12-03',old_rate:60,new_rate:70,old_fee:600,new_fee:700,diff:100,paid_out:null},{order_id:'o464',executed_on:'2026-12-06',old_rate:60,new_rate:70,old_fee:480,new_fee:560,diff:80,paid_out:'approved'}];
const CANDS=[{order_id:'o457',executed_on:'2026-12-03',visit_no:457,service:'جلسة علاج نفسي',fee:600},{order_id:'o464',executed_on:'2026-12-06',visit_no:464,service:'جلسة علاج نفسي',fee:480}];
async function boot(browser,width,role,pending){const page=await browser.newPage({viewport:{width,height:1000}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://dcv2.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><main id="view-container" style="padding:12px"><div id="root"></div></main></body></html>'}));
 await page.route('**/*.woff2',r=>{const f='assets/fonts/'+path.basename(new URL(r.request().url()).pathname);return fs.existsSync(f)?r.fulfill({path:f,contentType:'font/woff2'}):r.abort();});
 await page.goto('https://dcv2.test/');for(const f of CSS)await page.addStyleTag({content:fs.readFileSync(f,'utf8')});
 const review=role!=='acc',owner=role==='owner';
 await page.addScriptTag({content:`window.calls=[];window.toasts=[];window.SSMPDToast={show(m){toasts.push(m);}};window.SSMPDAuth={currentAdmin:{id:'me',role:${JSON.stringify(owner?'super_admin':review?'financial_manager':'accountant')}}};
  const CANDS=${JSON.stringify(CANDS)},ALL=${JSON.stringify(all)},COUNTS=${JSON.stringify(counts)},ORDERS=${JSON.stringify(ORDERS)},PENDING=${JSON.stringify(pending||null)};
  window.SSMPDDb={financeSnapshot:async()=>({today:'${today}',me:'me',can_create:true,can_review:${review},doctor_contracts:ALL,invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],registers:[],shifts:[],doctor_allocations:[],doctor_payouts:[],doctor_balances:[],stock_catalog:[],people:[]}),
   financeOwnerOverride:async()=>false,financeDoctorContractsAll:async()=>Object.assign({contracts:JSON.parse(JSON.stringify(ALL))},COUNTS),
   financeDoctorAccounts:async()=>({doctors:[]}),financeHrStaff:async()=>({people:[]}),financeContractServices:async()=>[],financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>false,financeLinesEnabled:async()=>true,
   financeDoctorCommand:async(a,p,k)=>{calls.push(['financeDoctorCommand',a,p]);return {};},financeDoctorStatement:async()=>({summary:{},invoices:[]}),
   client:{rpc:async(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a))]);if(n==='clinic_finance_contract_signature_status')return {data:{contracts:{},compliance:{},consents:{}}};
     if(n!=='clinic_finance_own_case_retro')return {data:{}};const p=a.p_payload||{};
     if(a.p_action==='list')return {data:{contract_id:p.contract_id,today:'${today}',min_from:'2026-12-01',can_request:!PENDING,can_review:${review},me:'me',owner_override:${owner},candidates:CANDS,pending:PENDING,history:[]}};
     if(a.p_action==='preview')return p.effective_from<'2026-12-01'?{error:{message:'الأثر الرجعي من أول الشهر ده بس (2026-12-01) — مش أقدم'}}:{data:{orders:ORDERS.map(o=>Object.assign({},o,{marked:(p.own_case_orders||[]).includes(o.order_id)}))}};
     if(a.p_action==='request')return {data:{id:'r1',status:'pending'}};
     if(a.p_action==='review')return {data:{id:p.id,status:p.approve?'approved':'rejected',fees:[ORDERS[0]],paid_out:[ORDERS[1]],total_diff:180}};
     return {data:{}};}}};`});
 for(const f of ['finance/finance-controls','finance/finance-doctors','finance/finance-channels','finance/finance-doctor-payout','finance/finance-doctor-accounts','finance/finance-doctor-dues','contracts/doctor-contracts-ui','finance/finance-contract-signature','contracts/contract-marketing','contracts/doctor-contracts-v2','finance/finance-cash'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>{SSMPDFinanceCash.render(document.getElementById('root'));});await page.waitForTimeout(200);
 await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
 const open=page.locator('[data-dcv2-openall]');if(await open.count())await open.first().click();await page.waitForTimeout(250);
 return {page,errors};}
async function pressRetro(page,id){
 const btn=page.locator('[data-fin-action="doctor-contract-retro"][data-id="'+id+'"]');assert.equal(await btn.count(),1,'one retro button for '+id);
 if(!(await btn.isVisible())){const menu=btn.locator('xpath=ancestor::details[1]');await menu.locator('summary').click();await page.waitForTimeout(80);}
 assert.equal(await btn.isVisible(),true,'the button is visible after opening ⋯');await btn.click();await page.waitForTimeout(250);}
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{
 for(const width of [1280,390]){
  // ---------- accountant files ----------
  {const {page,errors}=await boot(browser,width,'acc');
   assert.equal(await page.locator('[data-fin-action="doctor-contract-retro"][data-id="c2"]').count(),0,'contract with an own rate: no button');
   assert.equal(await page.locator('[data-fin-action="doctor-contract-retro"][data-id="c3"]').count(),0,'fixed contract: no button');
   await pressRetro(page,'c1');
   const m=page.locator('.fc-modal');assert.ok(await m.isVisible(),'window opens');assert.match(await m.locator('h3').innerText(),/تطبيق نسبة حالة الدكتور بأثر رجعي/);
   assert.equal(await m.locator('[name="effective_from"]').inputValue(),'2026-12-01');assert.equal(await m.locator('[name="effective_from"]').getAttribute('min'),'2026-12-01');
   assert.equal(await m.locator('[name="own_case"]').count(),2,'a checkbox per case');
   await m.locator('[name="effective_from"]').fill('2026-12-05');await m.locator('[name="effective_from"]').dispatchEvent('change');
   assert.equal(await m.locator('[data-retro-case="2026-12-03"]').isVisible(),false,'a case before the chosen day hides');
   await m.locator('[name="effective_from"]').fill('2026-12-01');await m.locator('[name="effective_from"]').dispatchEvent('change');
   await m.locator('[name="own_case"][value="o457"]').check();await m.locator('[name="own_case"][value="o464"]').check();
   await m.locator('[name="rate"]').fill('70');await page.waitForSelector('.fc-modal [data-retro-orders]');await page.waitForTimeout(150);
   const pvs=await page.evaluate(()=>calls.filter(c=>c[0]==='clinic_finance_own_case_retro'&&c[1].p_action==='preview').pop());
   assert.deepEqual(pvs[1].p_payload.own_case_orders,['o457','o464'],'preview carries the ticked cases');
   assert.equal(await m.locator('[data-retro-marked]').count(),2,'ticked cases marked in the preview');
   assert.equal(await m.locator('[data-retro-orders] tbody tr').count(),2);assert.equal(await m.locator('[data-retro-paid]').count(),1,'paid-out case marked');
   assert.match(await m.locator('[data-retro-paid]').innerText(),/الفرق يتصرف في الصرف الجاي/);
   await m.locator('[name="reason"]').fill('قرار المالك: 70% بأثر رجعي');await m.locator('[type="submit"]').click();await page.waitForTimeout(250);
   const sent=await page.evaluate(()=>calls.filter(c=>c[0]==='clinic_finance_own_case_retro'&&c[1].p_action==='request').pop());
   assert.ok(sent,'request sent');assert.deepEqual(sent[1].p_payload,{contract_id:'c1',rate:'70',effective_from:'2026-12-01',reason:'قرار المالك: 70% بأثر رجعي',own_case_orders:['o457','o464']});assert.ok(sent[1].p_token,'token');
   // ✕ closes
   await pressRetro(page,'c1');await page.locator('.fc-modal .modal-close').click();assert.equal(await page.locator('.fc-modal').count(),0,'✕ closes');
   assert.deepEqual(errors,[]);await page.close();}
  // ---------- accountant on her own pending request: message, no review ----------
  {const {page,errors}=await boot(browser,width,'acc',{id:'r1',rate:70,effective_from:'2026-12-01',reason:'قرار المالك',requested_by_name:'المحاسبة',mine:true,orders:ORDERS});
   await pressRetro(page,'c1');assert.equal(await page.locator('.fc-modal').count(),0,'no window');
   assert.match((await page.evaluate(()=>toasts)).join(' '),/بانتظار مراجعة حساب آخر/);assert.deepEqual(errors,[]);await page.close();}
  // ---------- the owner approves his own request (existing contracts exception) ----------
  {const {page,errors}=await boot(browser,width,'owner',{id:'r9',rate:70,effective_from:'2026-12-01',reason:'قرار المالك',requested_by_name:'المالك',mine:true,own_case_orders:['o457','o464'],orders:ORDERS.map(o=>Object.assign({},o,{marked:true}))});
   await pressRetro(page,'c1');const m=page.locator('.fc-modal');assert.ok(await m.isVisible(),'owner gets the review window on his own');
   assert.match(await m.locator('[data-owner-override-note]').innerText(),/اعتماد استثنائي/);assert.equal(await m.locator('[data-retro-marked]').count(),2);
   await m.locator('[name="approval"]').selectOption('yes');await m.locator('[name="note"]').fill('عدل نسبتها');await m.locator('[type="submit"]').click();await page.waitForTimeout(250);
   const sent=await page.evaluate(()=>calls.filter(c=>c[0]==='clinic_finance_own_case_retro'&&c[1].p_action==='review').pop());
   assert.deepEqual(sent[1].p_payload,{id:'r9',approve:true,note:'عدل نسبتها'});assert.deepEqual(errors,[]);await page.close();}
  // ---------- financial manager reviews ----------
  {const {page,errors}=await boot(browser,width,'fm',{id:'r1',rate:70,effective_from:'2026-12-01',reason:'قرار المالك',requested_by_name:'المحاسبة',mine:false,orders:ORDERS});
   await pressRetro(page,'c1');const m=page.locator('.fc-modal');assert.ok(await m.isVisible());
   assert.match(await m.locator('[data-retro-pending]').innerText(),/70%.*2026-12-01/);assert.equal(await m.locator('[data-retro-orders] tbody tr').count(),2);
   await m.locator('[name="approval"]').selectOption('yes');await m.locator('[name="note"]').fill('قرار المالك');await m.locator('[type="submit"]').click();await page.waitForTimeout(250);
   const sent=await page.evaluate(()=>calls.filter(c=>c[0]==='clinic_finance_own_case_retro'&&c[1].p_action==='review').pop());
   assert.deepEqual(sent[1].p_payload,{id:'r1',approve:true,note:'قرار المالك'});
   await pressRetro(page,'c1');await page.locator('.fc-modal [data-fc-cancel]').click();assert.equal(await page.locator('.fc-modal').count(),0,'«إلغاء» closes');
   assert.deepEqual(errors,[]);await page.close();}
 }
 console.log('PASS own case rate retro UI (1280 / 390): accountant files from the contract ⋯ menu (earliest day = 1st of the month, preview with the paid-out case marked, request payload), own pending → message only, financial manager reviews with the cases → review payload, ✕ / إلغاء close, no button on own-rate / fixed contracts.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
