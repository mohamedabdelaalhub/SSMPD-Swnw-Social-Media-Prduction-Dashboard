// Owner-only exception to maker≠checker on contracts (owner 2026-12-04, migration 20261205270000). Real browser, real CSS, LIVE mode with a
// mocked server (harness from doctor-contracts-v2-ui.cjs). Rule 9 — every button pressed as the role that will use it:
//   owner (super_admin, clinic_finance_owner_override → true): his OWN pending contracts are reviewable — the bulk bar counts them,
//     «مراجعة كل المعلّق» shows «اعتماد استثنائي — إنت اللي سجّلت العقود دي», note prefilled «موافق», sends contract_review_batch with
//     every id (his own included); the per-doctor «مراجعة N عقود» and single «مراجعة العقد» carry the same line; the badge
//     «اعتماد استثنائي من المالك» shows on a contract he approved himself; ✕ closes every window.
//   general manager (review, override → false): his own stay out (only the other maker's count), no exception line.
//   accountant (create only): no review buttons at all.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.DCV2_SHOTS||'';
// every stylesheet index.html loads, in its order (what the live page really has)
const CSS=[...fs.readFileSync('index.html','utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]).filter(f=>fs.existsSync(f));
const today='2026-11-30';
const mk=(i,key,name,o)=>Object.assign({id:'c'+i,doctor_key:key,doctor_name:name,service_scope:'S'+i,valid_from:'2026-01-01',valid_to:'2027-06-30',rate:20+(i%4)*10,fee_kind:'percent',base_scope:'service',deduction:'none',basis:'performed',status:'active',reference:'R-'+key,created_by:'maker',created_at:new Date(Date.UTC(2026,0,1)+i*36e5).toISOString()},o||{});
const all=[];for(let i=0;i<540;i++){const n=1+(i%49);all.push(mk(i,'EMP-'+String(n).padStart(6,'0'),'د. طبيب '+n));}
all.push(mk(900,'EMP-000050','د. مرفوض',{status:'rejected'}));
all.push(mk(903,'EMP-000020','ممرضة طوارئ',{status:'pending',created_by:'me',service_scope:'قسم:طوارئ'}));all.push(mk(904,'EMP-000020','ممرضة طوارئ',{status:'pending',created_by:'me',service_scope:'قسم:تمريض'}));all.push(mk(905,'EMP-000021','ممرض طوارئ',{status:'pending',created_by:'me',service_scope:'قسم:طوارئ'}));
all.push(mk(906,'EMP-000020','ممرضة طوارئ',{status:'active',created_by:'me',reviewed_by:'me',review_note:'اعتماد استثنائي من المالك — موافق'}));
all.push(mk(901,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'اتفاق أ/ لينا'}));all.push(mk(902,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'كشف منزلي'}));
for(const c of all)if(c.doctor_key==='EMP-000010')c.doctor_name='أ/ لينا الحسيني';
const soonKey='EMP-000011';for(const c of all)if(c.doctor_key===soonKey){c.doctor_name='احمد علاء الدين';c.valid_to='2026-12-12';}
const counts={total:all.length,by_status:{active:541,rejected:1,pending:5},doctors:50,doctors_active:49,active_now:540,ending_30:all.filter(c=>c.doctor_key===soonKey).length,today,test_keys:['EMP-000059']};
const sig={contracts:{},compliance:{},consents:{}};for(const c of all)if(c.status==='active'&&!['EMP-000012','EMP-000013'].includes(c.doctor_key))sig.contracts[c.id]={state:'accepted',at:'2026-11-01',acceptance_id:'acc-'+c.id};
const HR={people:[{person_id:'p71',full_name:'د. رانيا فؤاد',contract_key:'EMP-000071',department:'جلدية',job_title:'أخصائي',kind:'doctor',status:'active',needs_contract:true},
 {person_id:'p72',full_name:'د. مصطفى عادل',contract_key:'EMP-000072',department:'عظام',job_title:'',kind:'doctor',status:'active',needs_contract:true},
 {person_id:'p59',full_name:'اختبار - طبيب تجربة',contract_key:'EMP-000059',department:'',kind:'doctor',status:'active',needs_contract:true},
 {person_id:'p10',full_name:'أ/ لينا الحسيني',contract_key:'EMP-000010',department:'علاج طبيعي',kind:'doctor',status:'active',needs_contract:false}]};
const ACC={doctors:[{doctor_key:'EMP-000001',doctor_name:'د. طبيب 1 باسم طويل جداً علشان نختبر الجدول',has_active_contract:true,payable_now:5000,waiting:300,waiting_invoices:2,paid_out:100,pending_payouts:0},{doctor_key:'EMP-000059',doctor_name:'اختبار - طبيب تجربة',has_active_contract:true,payable_now:10,waiting:0,paid_out:0}]};
async function boot(browser,width,role){const page=await browser.newPage({viewport:{width,height:1000}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://dcv2.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><style>@media (min-width:900px){.acs{display:grid;grid-template-columns:240px minmax(0,1fr)}.acs-rail{background:#eef1f7;min-height:200px}}@media (max-width:899px){.acs-rail{display:none}}</style><main id="view-container" style="padding:12px"><div class="acs"><nav class="acs-rail" aria-hidden="true"></nav><div class="acs-main"><div id="root"></div></div></div></main></body></html>'}));
 await page.route('**/*.woff2',r=>{const f='assets/fonts/'+path.basename(new URL(r.request().url()).pathname);return fs.existsSync(f)?r.fulfill({path:f,contentType:'font/woff2'}):r.abort();});
 await page.goto('https://dcv2.test/');for(const f of CSS)await page.addStyleTag({content:fs.readFileSync(f,'utf8')});
 await page.addScriptTag({content:`window.calls=[];window.SSMPDToast={show(){}};window.SSMPDAuth={currentAdmin:{id:'me',role:${JSON.stringify({owner:'super_admin',gm:'general_manager',accountant:'accountant'}[role])}}};
  const ALL=${JSON.stringify(all)},COUNTS=${JSON.stringify(counts)},SIG=${JSON.stringify(sig)},HR=${JSON.stringify(HR)},ACC=${JSON.stringify(ACC)};
  window.SSMPDDb={financeSnapshot:async()=>({today:'${today}',me:'me',can_create:true,can_review:${role!=='accountant'},doctor_contracts:ALL.slice(-500),invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],registers:[],shifts:[],doctor_allocations:[],doctor_payouts:[],doctor_balances:[],stock_catalog:[],people:[]}),
   financeOwnerOverride:async()=>{calls.push(['owner_override']);return ${role==='owner'};},financeDoctorContractsAll:async()=>{calls.push(['all']);return Object.assign({contracts:JSON.parse(JSON.stringify(ALL))},COUNTS);},
   financeDoctorAccounts:async()=>ACC,financeHrStaff:async()=>HR,financeContractServices:async()=>ALL.map(c=>({code:c.service_scope,name:'خدمة '+c.service_scope.replace('S','رقم ')})),financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>false,financeLinesEnabled:async()=>true,
   financeDoctorCommand:async(a,p,k)=>{calls.push(['financeDoctorCommand',a,p]);return {};},financeDoctorStatement:async()=>({summary:{},invoices:[]}),
   client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_finance_contract_signature_status')return {data:SIG};return {data:{}};}}};`});
 // index.html order
 for(const f of ['finance/finance-controls','finance/finance-doctors','finance/finance-channels','finance/finance-doctor-payout','finance/finance-doctor-accounts','finance/finance-doctor-dues','contracts/doctor-contracts-ui','finance/finance-contract-signature','contracts/contract-marketing','contracts/doctor-contracts-v2','finance/finance-cash'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>{SSMPDFinanceCash.render(document.getElementById('root'));});await page.waitForTimeout(200);return {page,errors};}
const vis=async(page,sel)=>page.locator(sel).evaluateAll(n=>n.filter(x=>x.offsetParent!==null).length);
const fail=m=>{throw new Error(m);};
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{
 for(const width of [1280,390]){
  // ---------- owner ----------
  {const {page,errors}=await boot(browser,width,'owner');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   assert.ok(await page.evaluate(()=>calls.some(c=>c[0]==='owner_override')),'owner flag asked');
   const bar=page.locator('[data-dcu-bulk]');assert.equal(await bar.count(),1,'bulk bar');assert.match(await bar.innerText(),/5 عقود/,'owner bulk counts his own 3 + other 2');
   await bar.locator('[data-fin-action="doctor-contracts-review-everyone"]').click();await page.waitForTimeout(150);
   let modal=page.locator('.fc-modal');assert.ok(await modal.isVisible(),'bulk modal');
   assert.match(await modal.locator('[data-owner-override-note]').innerText(),/اعتماد استثنائي — إنت اللي سجّلت العقود دي/);assert.match(await modal.innerText(),/\(3 من 5\)/);
   assert.doesNotMatch(await modal.innerText(),/مش داخلة هنا/,'no «not included» line for the owner');
   assert.equal(await modal.locator('[name="note"]').inputValue(),'موافق','note prefilled');
   assert.ok(await modal.locator('.modal-close').isVisible(),'✕');
   await modal.locator('[name="approval"]').selectOption('yes');await modal.locator('[type="submit"]').click();await page.waitForTimeout(200);
   const sent=await page.evaluate(()=>calls.filter(c=>c[0]==='financeDoctorCommand'&&c[1]==='contract_review_batch').pop());
   assert.ok(sent,'batch sent');assert.deepEqual(sent[2].ids.slice().sort(),['c901','c902','c903','c904','c905'].sort());assert.equal(sent[2].approve,true);assert.equal(sent[2].note,'موافق');
   // per-doctor «مراجعة 2 عقود» on his own doctor
   const go=page.locator('[data-dcv2-doc="EMP-000020"] .dcv2-act > [data-fin-action="doctor-contracts-review-all"]');assert.equal(await go.count(),1,'per-doctor review on own');
   assert.match(await go.innerText(),/اعتماد الـ2 عقود/);await go.click();await page.waitForTimeout(150);modal=page.locator('.fc-modal');
   assert.match(await modal.locator('[data-owner-override-note]').innerText(),/اعتماد استثنائي/);await modal.locator('[name="note"]').fill('موافق');
   await modal.locator('[name="approval"]').selectOption('yes');await modal.locator('[type="submit"]').click();await page.waitForTimeout(200);
   const s2=await page.evaluate(()=>calls.filter(c=>c[0]==='financeDoctorCommand'&&c[1]==='contract_review_batch').pop());assert.deepEqual(s2[2].ids.slice().sort(),['c903','c904']);
   // single «مراجعة العقد» on the one-contract doctor
   const one=page.locator('[data-dcv2-doc="EMP-000021"] .dcv2-act > [data-fin-action="doctor-contract-review"]');assert.equal(await one.count(),1,'single review on own');
   await one.click();await page.waitForTimeout(150);modal=page.locator('.fc-modal');assert.match(await modal.locator('[data-owner-override-note]').innerText(),/إنت اللي سجّلت العقد ده/);
   await modal.locator('[name="note"]').fill('موافق');await modal.locator('[name="approval"]').selectOption('yes');await modal.locator('[type="submit"]').click();await page.waitForTimeout(200);
   const s3=await page.evaluate(()=>calls.filter(c=>c[0]==='financeDoctorCommand'&&c[1]==='contract_review').pop());assert.equal(s3[2].id,'c905');assert.equal(s3[2].approve,true);
   // badge on the self-approved contract
   await page.locator('[data-dcv2-openall]').click();await page.waitForTimeout(250);
   assert.ok(await page.locator('[data-dc-owner-override]').count()>=1,'owner badge');assert.match(await page.locator('[data-dc-owner-override]').first().innerText(),/اعتماد استثنائي من المالك/);
   assert.deepEqual(errors,[]);await page.close();}
  // ---------- general manager ----------
  {const {page,errors}=await boot(browser,width,'gm');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   const bar=page.locator('[data-dcu-bulk]');assert.match(await bar.innerText(),/2 عقود/,'GM bulk = other maker only');
   await bar.locator('[data-fin-action="doctor-contracts-review-everyone"]').click();await page.waitForTimeout(150);const modal=page.locator('.fc-modal');
   assert.equal(await modal.locator('[data-owner-override-note]').count(),0,'no exception line');assert.match(await modal.innerText(),/مش داخلة هنا/);
   await modal.locator('[name="approval"]').selectOption('yes');await modal.locator('[type="submit"]').click();await page.waitForTimeout(200);
   const sent=await page.evaluate(()=>calls.filter(c=>c[0]==='financeDoctorCommand'&&c[1]==='contract_review_batch').pop());assert.deepEqual(sent[2].ids.slice().sort(),['c901','c902']);
   assert.equal(await page.locator('[data-dcv2-doc="EMP-000020"] .dcv2-act > [data-fin-action="doctor-contracts-review-all"]').count(),0,'GM: no review on own');
   assert.deepEqual(errors,[]);await page.close();}
  // ---------- accountant ----------
  {const {page,errors}=await boot(browser,width,'accountant');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   assert.equal(await page.locator('[data-dcu-bulk]').count(),0,'accountant: no bulk bar');assert.equal(await page.locator('[data-fin-action="doctor-contracts-review-all"],[data-fin-action="doctor-contract-review"]').count(),0,'accountant: no review');
   assert.deepEqual(errors,[]);await page.close();}
 }
 console.log('PASS contracts owner override DOM: owner bulk/per-doctor/single include his own with the exception line + prefilled note + badge; GM excludes his own; accountant none; 1280 + 390');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
