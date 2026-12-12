// One name per person on «عقود الأطباء والموظفين» = the HR name (owner 2026-12-04 «موافق نوحد الأسماء»). Real browser, LIVE mode with a mocked
// server (harness from doctor-contracts-v2-ui.cjs), owner + accountant, 1280 + 390: the card shows HR's name even when contracts carry
// other spellings, there is ONE card per code, and every old spelling still finds it in the search box.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.DCV2_SHOTS||'';
// every stylesheet index.html loads, in its order (what the live page really has)
const CSS=[...fs.readFileSync('index.html','utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]).filter(f=>fs.existsSync(f));
const today='2026-11-30';
const mk=(i,key,name,o)=>Object.assign({id:'c'+i,doctor_key:key,doctor_name:name,service_scope:'S'+i,valid_from:'2026-01-01',valid_to:'2027-06-30',rate:20+(i%4)*10,fee_kind:'percent',base_scope:'service',deduction:'none',basis:'performed',status:'active',reference:'R-'+key,created_by:'maker',created_at:new Date(Date.UTC(2026,0,1)+i*36e5).toISOString()},o||{});
const all=[];for(let i=0;i<540;i++){const n=1+(i%49);all.push(mk(i,'EMP-'+String(n).padStart(6,'0'),'د. طبيب '+n));}
all.push(mk(900,'EMP-000050','د. مرفوض',{status:'rejected'}));
all.push(mk(901,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'اتفاق أ/ لينا'}));all.push(mk(902,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'كشف منزلي'}));
for(const c of all)if(c.doctor_key==='EMP-000010')c.doctor_name='أ/ لينا الحسيني';all.filter(c=>c.doctor_key==='EMP-000010')[0].doctor_name='أ. لينا حسيني القديمة';
const soonKey='EMP-000011';for(const c of all)if(c.doctor_key===soonKey){c.doctor_name='احمد علاء الدين';c.valid_to='2026-12-12';}
const counts={total:all.length,by_status:{active:540,rejected:1,pending:2},doctors:50,doctors_active:49,active_now:540,ending_30:all.filter(c=>c.doctor_key===soonKey).length,today,test_keys:['EMP-000059']};
const sig={contracts:{},compliance:{},consents:{}};for(const c of all)if(c.status==='active'&&!['EMP-000012','EMP-000013'].includes(c.doctor_key))sig.contracts[c.id]={state:'accepted',at:'2026-11-01',acceptance_id:'acc-'+c.id};
const HR={people:[{person_id:'p71',full_name:'د. رانيا فؤاد',contract_key:'EMP-000071',department:'جلدية',job_title:'أخصائي',kind:'doctor',status:'active',needs_contract:true},
 {person_id:'p72',full_name:'د. مصطفى عادل',contract_key:'EMP-000072',department:'عظام',job_title:'',kind:'doctor',status:'active',needs_contract:true},
 {person_id:'p59',full_name:'اختبار - طبيب تجربة',contract_key:'EMP-000059',department:'',kind:'doctor',status:'active',needs_contract:true},
 {person_id:'p10',full_name:'أ. لينا الحسيني (HR)',contract_key:'EMP-000010',department:'علاج طبيعي',kind:'doctor',status:'active',needs_contract:false}]};
const ACC={doctors:[{doctor_key:'EMP-000001',doctor_name:'د. طبيب 1 باسم طويل جداً علشان نختبر الجدول',has_active_contract:true,payable_now:5000,waiting:300,waiting_invoices:2,paid_out:100,pending_payouts:0},{doctor_key:'EMP-000059',doctor_name:'اختبار - طبيب تجربة',has_active_contract:true,payable_now:10,waiting:0,paid_out:0}]};
async function boot(browser,width,role){const page=await browser.newPage({viewport:{width,height:1000}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://dcv2.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><style>@media (min-width:900px){.acs{display:grid;grid-template-columns:240px minmax(0,1fr)}.acs-rail{background:#eef1f7;min-height:200px}}@media (max-width:899px){.acs-rail{display:none}}</style><main id="view-container" style="padding:12px"><div class="acs"><nav class="acs-rail" aria-hidden="true"></nav><div class="acs-main"><div id="root"></div></div></div></main></body></html>'}));
 await page.route('**/*.woff2',r=>{const f='assets/fonts/'+path.basename(new URL(r.request().url()).pathname);return fs.existsSync(f)?r.fulfill({path:f,contentType:'font/woff2'}):r.abort();});
 await page.goto('https://dcv2.test/');for(const f of CSS)await page.addStyleTag({content:fs.readFileSync(f,'utf8')});
 await page.addScriptTag({content:`window.calls=[];window.SSMPDToast={show(){}};window.SSMPDAuth={currentAdmin:{id:'me',role:${JSON.stringify(role==='owner'?'super_admin':'accountant')}}};
  const ALL=${JSON.stringify(all)},COUNTS=${JSON.stringify(counts)},SIG=${JSON.stringify(sig)},HR=${JSON.stringify(HR)},ACC=${JSON.stringify(ACC)};
  window.SSMPDDb={financeSnapshot:async()=>({today:'${today}',me:'me',can_create:true,can_review:${role==='owner'},doctor_contracts:ALL.slice(-500),invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],registers:[],shifts:[],doctor_allocations:[],doctor_payouts:[],doctor_balances:[],stock_catalog:[],people:[]}),
   financeDoctorContractsAll:async()=>{calls.push(['all']);return Object.assign({contracts:JSON.parse(JSON.stringify(ALL))},COUNTS);},
   financeDoctorAccounts:async()=>ACC,financeHrStaff:async()=>HR,financeContractServices:async()=>ALL.map(c=>({code:c.service_scope,name:'خدمة '+c.service_scope.replace('S','رقم ')})),financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>false,financeLinesEnabled:async()=>true,
   financeDoctorCommand:async(a,p,k)=>{calls.push(['financeDoctorCommand',a,p]);return {};},financeDoctorStatement:async()=>({summary:{},invoices:[]}),
   client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_finance_contract_signature_status')return {data:SIG};return {data:{}};}}};`});
 // index.html order
 for(const f of ['finance/finance-controls','finance/finance-doctors','finance/finance-channels','finance/finance-doctor-payout','finance/finance-doctor-accounts','finance/finance-doctor-dues','contracts/doctor-contracts-ui','finance/finance-contract-signature','contracts/contract-marketing','contracts/doctor-contracts-v2','finance/finance-cash'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>{SSMPDFinanceCash.render(document.getElementById('root'));});await page.waitForTimeout(200);return {page,errors};}
const vis=async(page,sel)=>page.locator(sel).evaluateAll(n=>n.filter(x=>x.offsetParent!==null).length);
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{
 for(const width of [1280,390])for(const role of ['owner','accountant']){
  const {page,errors}=await boot(browser,width,role);await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
  await page.locator('[data-dcv2-filter="all"]').click();await page.waitForTimeout(150);
  const q=page.locator('[data-dcv2-q]');
  for(const t of ['أ. لينا الحسيني (HR)','حسيني القديمة','EMP-000010']){await q.fill(t);await page.waitForTimeout(150);
   const cards=page.locator('[data-dcv2-doc="EMP-000010"]');assert.equal(await cards.count(),1,'one card for '+t);
   assert.equal((await cards.locator('.dcv2-who b').innerText()).trim(),'أ. لينا الحسيني (HR)','HR name shown ('+t+')');}
  assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS contract names: HR name on the card, one card per code, old spellings still searchable (owner + accountant, 1280 + 390)');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
