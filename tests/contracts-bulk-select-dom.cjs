// «عقود الأطباء والموظفين» — pick people + one action for all (owner 2026-12-04 «موافق على شكل شاشة عقود الأطباء والموظفين», mockup
// docs/ui-references/mockups/20261204/contracts-bulk.html). Real browser, real CSS, LIVE mode with a mocked server, 1280 + 390. Rule 9 —
// every button pressed as the role that uses it:
//   general manager (reviewer): opens on «مستني اعتمادي», «اختيار الكل» → «اعتماد المحدد (207)» → «تأكيد الاعتماد» = contract_review_batch
//     in 2 calls (200 + 7); «رجوع»/✕ close; «رفض المحدد» needs a reason (approve:false); his own 3 stay out («مستني المراجعة» + the maker line);
//     «مش موقّع» → «إرسال المحدد للتوقيع» = one signature 'send' per doctor + reference; «✕ إلغاء» clears.
//   another super admin as maker (no owner exception): his own pending never get a checkbox.
//   owner (exception on): his own rows are selectable; the confirm shows «اعتماد استثنائي — إنت اللي سجّلت العقود دي».
//   reception: no checkbox, no «اختيار الكل», no action bar.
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
for(let i=0;i<205;i++){const n=101+(i%5);all.push(mk(1000+i,'EMP-000'+n,'ممرض '+n,{status:'pending',created_by:'other',service_scope:'قسم:طوارئ '+i}));}
all.push(mk(901,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'اتفاق أ/ لينا'}));all.push(mk(902,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'كشف منزلي'}));
for(const c of all)if(c.doctor_key==='EMP-000010')c.doctor_name='أ/ لينا الحسيني';
const soonKey='EMP-000011';for(const c of all)if(c.doctor_key===soonKey){c.doctor_name='احمد علاء الدين';c.valid_to='2026-12-12';}
const counts={total:all.length,by_status:{active:541,rejected:1,pending:210},doctors:50,doctors_active:49,active_now:540,ending_30:all.filter(c=>c.doctor_key===soonKey).length,today,test_keys:['EMP-000059']};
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
 await page.addScriptTag({content:`window.calls=[];window.SSMPDToast={show(){}};window.SSMPDAuth={currentAdmin:{id:'me',role:${JSON.stringify({owner:{r:'super_admin',c:true,v:true,o:true},gm:{r:'general_manager',c:true,v:true,o:false},maker:{r:'super_admin',c:true,v:true,o:false},reception:{r:'reception',c:false,v:false,o:false}}[role].r)}}};
  const ALL=${JSON.stringify(all)},COUNTS=${JSON.stringify(counts)},SIG=${JSON.stringify(sig)},HR=${JSON.stringify(HR)},ACC=${JSON.stringify(ACC)};
  window.SSMPDDb={financeSnapshot:async()=>({today:'${today}',me:'me',can_create:${{owner:{r:'super_admin',c:true,v:true,o:true},gm:{r:'general_manager',c:true,v:true,o:false},maker:{r:'super_admin',c:true,v:true,o:false},reception:{r:'reception',c:false,v:false,o:false}}[role].c},can_review:${{owner:{r:'super_admin',c:true,v:true,o:true},gm:{r:'general_manager',c:true,v:true,o:false},maker:{r:'super_admin',c:true,v:true,o:false},reception:{r:'reception',c:false,v:false,o:false}}[role].v},doctor_contracts:ALL.slice(-500),invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],registers:[],shifts:[],doctor_allocations:[],doctor_payouts:[],doctor_balances:[],stock_catalog:[],people:[]}),
   financeOwnerOverride:async()=>{calls.push(['owner_override']);return ${{owner:{r:'super_admin',c:true,v:true,o:true},gm:{r:'general_manager',c:true,v:true,o:false},maker:{r:'super_admin',c:true,v:true,o:false},reception:{r:'reception',c:false,v:false,o:false}}[role].o};},financeDoctorContractsAll:async()=>{calls.push(['all']);return Object.assign({contracts:JSON.parse(JSON.stringify(ALL))},COUNTS);},
   financeDoctorAccounts:async()=>ACC,financeHrStaff:async()=>HR,financeContractServices:async()=>ALL.map(c=>({code:c.service_scope,name:'خدمة '+c.service_scope.replace('S','رقم ')})),financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>false,financeLinesEnabled:async()=>true,
   financeDoctorCommand:async(a,p,k)=>{calls.push(['financeDoctorCommand',a,p]);return {};},financeDoctorStatement:async()=>({summary:{},invoices:[]}),
   client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_finance_contract_signature_status')return {data:SIG};return {data:{}};}}};`});
 // index.html order
 for(const f of ['finance/finance-controls','finance/finance-doctors','finance/finance-channels','finance/finance-doctor-payout','finance/finance-doctor-accounts','finance/finance-doctor-dues','contracts/doctor-contracts-ui','finance/finance-contract-signature','contracts/contract-marketing','contracts/doctor-contracts-v2','finance/finance-cash'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>{SSMPDFinanceCash.render(document.getElementById('root'));});await page.waitForTimeout(200);return {page,errors};}
const vis=async(page,sel)=>page.locator(sel).evaluateAll(n=>n.filter(x=>x.offsetParent!==null).length);
const lastCall=(page,a)=>page.evaluate(a=>calls.filter(c=>c[0]==='financeDoctorCommand'&&c[1]===a),a);
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{
 for(const width of [1280,390]){
  // ---------- general manager ----------
  {const {page,errors}=await boot(browser,width,'gm');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   assert.equal(await page.locator('[data-dcv2-filter="review"]').getAttribute('aria-pressed'),'true','opens on «مستني اعتمادي»');
   assert.match(await page.locator('[data-dcv2-filter="review"]').innerText(),/207/);assert.match(await page.locator('[data-dcv2-filter="awaiting"]').innerText(),/3/);
   assert.equal(await page.locator('[data-dcv2-bar]').count(),0,'no bar before picking');
   await page.locator('[data-dcv2-selall]').check();await page.waitForTimeout(150);
   assert.match(await page.locator('[data-dcv2-selcount]').innerText(),/متحدد 207 عقد · 6 أشخاص/);
   if(process.env.BULK_SHOTS&&width===390)await page.screenshot({path:process.env.BULK_SHOTS+'/bulk-gm-selected.png',fullPage:false});
   assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=document.documentElement.clientWidth+1),'no sideways scroll');
   assert.ok(await page.locator('[data-dcv2-bar] .btn').evaluateAll(n=>n.every(x=>x.scrollWidth<=x.clientWidth+1&&x.getBoundingClientRect().right<=innerWidth+1&&x.getBoundingClientRect().left>=-1)),'bar buttons not clipped');
   const ap=page.locator('[data-dcv2-bulk="approve"]');assert.equal(await ap.innerText(),'اعتماد المحدد (207)');assert.ok(await ap.isVisible(),'bar visible');
   await ap.click();await page.waitForTimeout(150);let modal=page.locator('.fc-modal');
   assert.match(await modal.locator('#fc-modal-title').innerText(),/اعتماد 207 عقد/);assert.equal(await modal.locator('[name="note"]').inputValue(),'موافق');
   assert.equal(await modal.locator('[data-owner-override-note]').count(),0);assert.match(await modal.innerText(),/مش داخلة هنا/);assert.match(await modal.innerText(),/2 دفعات/);
   if(process.env.BULK_SHOTS&&width===390)await page.screenshot({path:process.env.BULK_SHOTS+'/bulk-gm-confirm.png'});
   assert.equal(await modal.locator('[type="submit"]').innerText(),'تأكيد الاعتماد');assert.equal(await modal.locator('[data-fc-cancel]').innerText(),'رجوع');
   await modal.locator('[data-fc-cancel]').click();await page.waitForTimeout(100);assert.equal(await page.locator('.fc-modal').count(),0,'«رجوع» closes');
   await ap.click();await page.waitForTimeout(150);await page.locator('.fc-modal .modal-close').click();await page.waitForTimeout(100);assert.equal(await page.locator('.fc-modal').count(),0,'✕ closes');
   await ap.click();await page.waitForTimeout(150);await page.locator('.fc-modal [type="submit"]').click();await page.waitForTimeout(400);
   let b=await lastCall(page,'contract_review_batch');assert.equal(b.length,2,'two calls');assert.equal(b[0][2].ids.length,200);assert.equal(b[1][2].ids.length,7);
   assert.ok(b.every(c=>c[2].approve===true&&c[2].note==='موافق'));const ids=new Set(b.flatMap(c=>c[2].ids));assert.equal(ids.size,207);assert.ok(!['c903','c904','c905'].some(i=>ids.has(i)),'own excluded');
   assert.equal(await page.locator('[data-dcv2-sel]:checked').count(),0,'selection cleared after save');
   // reject one person, reason required
   await page.locator('[data-dcv2-sel="EMP-000010"]').check();await page.waitForTimeout(120);await page.locator('[data-dcv2-bulk="reject"]').click();await page.waitForTimeout(150);modal=page.locator('.fc-modal');
   assert.equal(await modal.locator('[name="note"]').inputValue(),'');await modal.locator('[type="submit"]').click();await page.waitForTimeout(150);assert.equal(await page.locator('.fc-modal').count(),1,'reason required');
   await modal.locator('[name="note"]').fill('النسبة غلط');await modal.locator('[type="submit"]').click();await page.waitForTimeout(250);
   b=await lastCall(page,'contract_review_batch');assert.deepEqual(b.pop()[2],{ids:['c901','c902'],approve:false,note:'النسبة غلط'});
   // his own: «مستني المراجعة» + the maker line, never a checkbox
   await page.locator('[data-dcv2-filter="awaiting"]').click();await page.waitForTimeout(150);
   assert.ok(await page.locator('[data-dcv2-doc="EMP-000020"] [data-dcv2-maker-line]').count());assert.equal(await page.locator('[data-dcv2-doc="EMP-000020"] [data-dcv2-sel]').count(),0);
   // send for signature (unsigned people) + «✕ إلغاء»
   await page.locator('[data-dcv2-filter="unsigned"]').click();await page.waitForTimeout(150);
   await page.locator('[data-dcv2-selall]').check();await page.waitForTimeout(120);await page.locator('[data-dcv2-bulk="clear"]').click();await page.waitForTimeout(120);
   assert.equal(await page.locator('[data-dcv2-sel]:checked').count(),0,'«✕ إلغاء» clears');assert.equal(await page.locator('[data-dcv2-bar]').count(),0);
   await page.locator('[data-dcv2-selall]').check();await page.waitForTimeout(120);const sb=page.locator('[data-dcv2-bulk="send"]');assert.match(await sb.innerText(),/إرسال المحدد للتوقيع \(2\)/);
   await sb.click();await page.waitForTimeout(150);modal=page.locator('.fc-modal');assert.ok(await modal.locator('.modal-close').isVisible());await modal.locator('[type="submit"]').click();await page.waitForTimeout(300);
   const sends=await page.evaluate(()=>calls.filter(c=>c[0]==='clinic_finance_contract_signature_command'&&c[1].p_action==='send').map(c=>c[1].p_payload.doctor_key).sort());assert.deepEqual(sends,['EMP-000012','EMP-000013']);
   assert.deepEqual(errors,[]);await page.close();}
  // ---------- another super admin (maker, no exception) ----------
  {const {page,errors}=await boot(browser,width,'maker');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   assert.equal(await page.locator('[data-dcv2-sel="EMP-000020"],[data-dcv2-sel="EMP-000021"]').count(),0,'own never selectable');
   await page.locator('[data-dcv2-selall]').check();await page.waitForTimeout(120);await page.locator('[data-dcv2-bulk="approve"]').click();await page.waitForTimeout(150);
   assert.equal(await page.locator('.fc-modal [data-owner-override-note]').count(),0);await page.locator('.fc-modal .modal-close').click();
   assert.deepEqual(errors,[]);await page.close();}
  // ---------- owner (exception on) ----------
  {const {page,errors}=await boot(browser,width,'owner');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   assert.match(await page.locator('[data-dcv2-filter="review"]').innerText(),/210/);assert.equal(await page.locator('[data-dcv2-filter="awaiting"]').count(),0);
   await page.locator('[data-dcv2-sel="EMP-000020"]').check();await page.waitForTimeout(120);await page.locator('[data-dcv2-bulk="approve"]').click();await page.waitForTimeout(150);
   const modal=page.locator('.fc-modal');assert.match(await modal.locator('[data-owner-override-note]').innerText(),/اعتماد استثنائي — إنت اللي سجّلت العقود دي/);assert.match(await modal.innerText(),/\(2 من 2\)/);
   await modal.locator('[type="submit"]').click();await page.waitForTimeout(250);const b=await lastCall(page,'contract_review_batch');assert.deepEqual(b.pop()[2].ids.slice().sort(),['c903','c904']);
   // the card's main button says what it does and preselects «اعتماد»
   const go=page.locator('[data-dcv2-doc="EMP-000010"] .dcv2-act > [data-dcv2-yes]');assert.equal(await go.innerText(),'اعتماد الـ2 عقود');await go.click();await page.waitForTimeout(150);
   assert.equal(await page.locator('.fc-modal [name="approval"]').inputValue(),'yes');assert.equal(await page.locator('.fc-modal [name="note"]').inputValue(),'موافق');await page.locator('.fc-modal .modal-close').click();
   assert.deepEqual(errors,[]);await page.close();}
  // ---------- reception ----------
  {const {page,errors}=await boot(browser,width,'reception');await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
   assert.equal(await page.locator('[data-dcv2-sel],[data-dcv2-selall],[data-dcv2-bar],[data-dcv2-filter="review"]').count(),0,'reception: nothing to pick');
   assert.deepEqual(errors,[]);await page.close();}
 }
 console.log('PASS contracts bulk select: GM select-all → approve 207 in 2 calls, reject needs reason, own excluded, send per doctor, clear; maker own never selectable; owner own with the exception line; reception none; 1280 + 390');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
