// «عقود الأطباء والموظفين» new look (owner «موافق على تصور العقود، واخفي خانة الفترة» 2026-11-30, mockup docs/ui-references/mockups/20261130/contracts.html,
// help 414) + «حساب الأطباء» pointer / overflow. Real browser, real CSS, the accounting workspace (.acs), LIVE mode with a mocked server,
// as the owner (create + review) and an accountant (create only), 1280 and 390 (+1000 for «حساب الأطباء»). Every button is pressed.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const SHOTS=process.env.DCV2_SHOTS||'';
// every stylesheet index.html loads, in its order (what the live page really has)
const CSS=[...fs.readFileSync('index.html','utf8').matchAll(/<link rel="stylesheet" href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]).filter(f=>fs.existsSync(f));
const today='2026-11-30';
const mk=(i,key,name,o)=>Object.assign({id:'c'+i,doctor_key:key,doctor_name:name,service_scope:'S'+i,valid_from:'2026-01-01',valid_to:'2027-06-30',rate:20+(i%4)*10,fee_kind:'percent',base_scope:'service',deduction:'none',basis:'performed',status:'active',reference:'R-'+key,created_by:'maker',created_at:new Date(Date.UTC(2026,0,1)+i*36e5).toISOString()},o||{});
const all=[];for(let i=0;i<540;i++){const n=1+(i%49);all.push(mk(i,'EMP-'+String(n).padStart(6,'0'),'د. طبيب '+n));}
all.push(mk(900,'EMP-000050','د. مرفوض',{status:'rejected'}));
all.push(mk(901,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'اتفاق أ/ لينا'}));all.push(mk(902,'EMP-000010','أ/ لينا الحسيني',{status:'pending',created_by:'other',service_scope:'كشف منزلي'}));
for(const c of all)if(c.doctor_key==='EMP-000010')c.doctor_name='أ/ لينا الحسيني';
const soonKey='EMP-000011';for(const c of all)if(c.doctor_key===soonKey){c.doctor_name='احمد علاء الدين';c.valid_to='2026-12-12';}
const counts={total:all.length,by_status:{active:540,rejected:1,pending:2},doctors:50,doctors_active:49,active_now:540,ending_30:all.filter(c=>c.doctor_key===soonKey).length,today,test_keys:['EMP-000059']};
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
  const {page,errors}=await boot(browser,width,role);
  await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(500);
  assert.ok(await page.evaluate(()=>calls.some(c=>c[0]==='all')),'full list requested on the doctors tab');
  // period hidden here only
  assert.equal(await vis(page,'.fc-filters input[name="from"]'),0,'«من» hidden on «عقود الأطباء والموظفين»');
  // ONE header: «عقود الأطباء والموظفين»; no period, «عرض الفترة», «آخر إقفال», pager or channel lists here
  assert.equal((await page.locator('[data-fc-heading]').innerText()).trim(),'عقود الأطباء والموظفين');
  for(const t of ['عرض الفترة','آخر إقفال','القنوات والمنصات','السابق','ده كل اللي في الفترة'])assert.equal(await page.getByText(t,{exact:false}).evaluateAll(n=>n.filter(x=>x.offsetParent!==null).length),0,t+' not shown on «عقود الأطباء والموظفين»');
  assert.ok(await page.locator('[data-fc-reload]').isVisible(),'«تحديث» stays (icon)');
  // the bulk review line and its button never overlap
  if(role==='owner'){const ov=await page.locator('.dcv2 .dcu-bulk').evaluate(b=>{const a=b.querySelector('span').getBoundingClientRect(),c=b.querySelector('.btn').getBoundingClientRect();return !(a.right<=c.left||c.right<=a.left||a.bottom<=c.top||c.bottom<=a.top);});assert.equal(ov,false,'bulk text and button overlap');}
  // service names, not codes
  await page.waitForTimeout(150);
  // KPIs from the server (+HR / signatures)
  const k=await page.locator('[data-dcv2-kpi] b').allInnerTexts();assert.deepEqual(k,['49','540','2','2',String(counts.ending_30)],'5 numbers');
  // test doctor hidden everywhere
  assert.equal(await page.locator('[data-dcv2-doc="EMP-000059"]').count(),0,'test doctor hidden');
  // default filter «محتاجين حاجة منك»: HR doctors first (orange), then pending / unsigned / ending
  // owner 2026-12-04 (mockup 20261204/contracts-bulk.html): a reviewer with contracts waiting opens on «مستني اعتمادي»; one tap back to «محتاجين حاجة منك»
  if(role==='owner'){assert.equal(await page.locator('[data-dcv2-filter="review"]').getAttribute('aria-pressed'),'true','reviewer opens on «مستني اعتمادي»');
   assert.deepEqual(await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc)),['EMP-000010'],'only the doctor waiting for me');
   await page.locator('[data-dcv2-filter="attn"]').click();await page.waitForTimeout(150);}
  else assert.equal(await page.locator('[data-dcv2-filter="review"]').count(),0,'no «مستني اعتمادي» without review');
  assert.equal(await page.locator('[data-dcv2-filter="attn"]').getAttribute('aria-pressed'),'true');
  const order=await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc));
  assert.deepEqual(order.slice(0,2).sort(),['EMP-000071','EMP-000072'],'no-contract doctors first');assert.ok(order.includes('EMP-000010')&&order.includes('EMP-000012')&&order.includes(soonKeyName()));
  function soonKeyName(){return 'EMP-000011';}
  // next-step buttons by state
  const step=async key=>(await page.locator('[data-dcv2-doc="'+key+'"] .dcv2-act > [data-fin-action]').first().innerText()).trim();
  assert.equal(await step('EMP-000071'),'＋ إضافة عقد');assert.match(await step('EMP-000012'),/^إرسال \d+ للتوقيع$/);assert.equal(await step('EMP-000011'),'تجديد');
  if(role==='owner')assert.equal(await step('EMP-000010'),'اعتماد الـ2 عقود');
  // chips + counts; «من غير عقد» shows only the two HR doctors
  await page.locator('[data-dcv2-filter="nocontract"]').click();await page.waitForTimeout(80);
  assert.deepEqual((await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc))).sort(),['EMP-000071','EMP-000072']);
  await page.locator('[data-dcv2-kpi="soon"]').click();await page.waitForTimeout(80);assert.deepEqual(await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc)),['EMP-000011']);
  await page.locator('[data-dcv2-filter="all"]').click();await page.waitForTimeout(80);
  assert.match(await page.locator('[data-dcv2-filter="all"]').innerText(),/الكل\s*52/,'49 with contracts + 1 rejected-only + 2 HR (test doctor hidden)');
  // all doctors reachable: «اعرض … كمان» pages through
  assert.equal(await page.locator('[data-dcv2-doc]').count(),50);await page.locator('[data-dcv2-page]').click();await page.waitForTimeout(80);assert.equal(await page.locator('[data-dcv2-doc]').count(),52);
  // type-to-search (Arabic-normalised) + department picker
  await page.locator('[data-dcv2-q]').fill('احمد علاء');await page.waitForTimeout(80);assert.deepEqual(await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc)),['EMP-000011']);
  await page.locator('[data-dcv2-q]').fill('');await page.waitForTimeout(80);await page.locator('[data-dcv2-dept]').selectOption('جلدية');await page.waitForTimeout(80);
  assert.deepEqual(await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc)),['EMP-000071']);await page.locator('[data-dcv2-dept]').selectOption('');await page.waitForTimeout(80);
  // open a doctor → contracts table; ✕-less row closes by tapping again / Enter; «السجل القديم»
  await page.locator('[data-dcv2-doc="EMP-000012"] .dcv2-who').click();await page.waitForTimeout(80);
  const det=page.locator('[data-dcv2-det="EMP-000012"]');assert.ok(await det.isVisible());assert.deepEqual(await det.locator('th').allInnerTexts(),['الخدمة / القسم','النسبة','من','إلى','التوقيع','الأوامر']);
  assert.ok((await det.locator('tbody tr').count())>=1);assert.match(await det.locator('tbody tr').first().innerText(),/خدمة رقم/,'service name shown, not only the code');assert.match(await det.locator('.dcv2-pill.r').first().innerText(),/مش موقّع/);
  // per-contract «إرسال للتوقيع» → the existing signature modal → RPC
  await det.locator('[data-fin-action="contract-signature-send"]').first().click();await page.waitForTimeout(80);
  let modal=page.locator('.fc-modal');assert.ok(await modal.isVisible(),'send modal');assert.ok(await modal.locator('.modal-close').isVisible(),'modal ✕');
  await modal.locator('[type="submit"]').click();await page.waitForTimeout(150);assert.ok(await page.evaluate(()=>calls.some(c=>c[0]==='clinic_finance_contract_signature_command'&&c[1].p_action==='send')),'signature send RPC');
  // «＋ عقد جديد لـ…» → the existing contract form prefilled
  await page.locator('[data-dcv2-det="EMP-000012"] [data-fin-action="dcv2-new-for"]').click();await page.waitForTimeout(300);modal=page.locator('.fc-modal');
  assert.equal(await modal.locator('[name="doctor_key"]').inputValue(),'EMP-000012');assert.equal(await modal.locator('[name="doctor_name"]').inputValue(),'د. طبيب 12');await modal.locator('.modal-close').click();
  // row toggle closes
  await page.locator('[data-dcv2-doc="EMP-000012"] [data-dcv2-toggle]').focus();await page.keyboard.press('Enter');await page.waitForTimeout(80);assert.equal(await page.locator('[data-dcv2-det="EMP-000012"]').count(),0,'Enter closes');
  // HR doctor: «＋ إضافة عقد» opens the form with the HR person
  await page.locator('[data-dcv2-doc="EMP-000071"] .dcv2-act > [data-fin-action="doctor-contract-for"]').click();await page.waitForTimeout(150);modal=page.locator('.fc-modal');assert.ok(await modal.isVisible());
  assert.equal(await modal.locator('[name="doctor_key"]').inputValue(),'EMP-000071','HR code filled');await modal.locator('.modal-close').click();
  // «⋯» menu: every doctor command still there
  await page.locator('[data-dcv2-doc="EMP-000012"] .dcv2-act .dcv2-more > summary').click();await page.waitForTimeout(50);
  const menu=await page.locator('[data-dcv2-doc="EMP-000012"] .dcv2-act .dcv2-menu [data-fin-action]').evaluateAll(n=>n.map(x=>x.dataset.finAction));
  for(const a of ['doctor-statement','contract-marketing','contract-signature-send','dcv2-new-for'])assert.ok(menu.includes(a),'⋯ has '+a);
  await page.keyboard.press('Escape');
  // «كشف الحساب» from the menu opens the statement
  await page.locator('[data-dcv2-doc="EMP-000012"] .dcv2-act .dcv2-more > summary').click();await page.locator('[data-dcv2-doc="EMP-000012"] .dcv2-menu [data-fin-action="doctor-statement"]').click();await page.waitForTimeout(120);
  modal=page.locator('.fc-modal');assert.match(await modal.innerText(),/حساب الدكتور/);await modal.locator('.modal-close').click();
  // owner: «مراجعة 2 عقود» → review-all modal → financeDoctorCommand
  if(role==='owner'){await page.locator('[data-dcv2-doc="EMP-000010"] .dcv2-act > [data-fin-action]').first().click();await page.waitForTimeout(120);modal=page.locator('.fc-modal');assert.ok(await modal.isVisible(),'review-all modal');await modal.locator('.modal-close').click();}
  else assert.equal(await page.locator('[data-dcv2-doc="EMP-000010"] .dcv2-act > [data-fin-action="doctor-contracts-review-all"]').count(),0,'accountant: no review button');
  // «تجديد» opens the revise form
  await page.locator('[data-dcv2-doc="EMP-000011"] .dcv2-act > [data-fin-action="doctor-contract-revise"]').click();await page.waitForTimeout(120);modal=page.locator('.fc-modal');assert.ok(await modal.isVisible(),'revise modal');await modal.locator('.modal-close').click();
  // «فتح الكل» / «قفل الكل» (kept from the old look)
  await page.locator('[data-dcv2-openall]').click();await page.waitForTimeout(150);assert.ok((await page.locator('[data-dcv2-det]').count())>=2,'open all');assert.equal(await page.locator('[data-dcv2-openall]').innerText(),'قفل الكل');
  await page.locator('[data-dcv2-openall]').click();await page.waitForTimeout(100);assert.equal(await page.locator('[data-dcv2-det]').count(),0,'close all');
  // «؟» explains, ✕ closes
  await page.locator('.dcv2-how > summary').click();assert.ok(await page.locator('.dcv2-howp').isVisible());await page.locator('[data-dcv2-howx]').click();assert.equal(await page.locator('.dcv2-howp').isVisible(),false);
  // top buttons
  await page.locator('.dcv2-actions [data-fin-action="doctor-contract"]').click();await page.waitForTimeout(100);modal=page.locator('.fc-modal');assert.ok(await modal.isVisible(),'add contract modal');await modal.locator('.modal-close').click();
  await page.locator('.dcv2-actions [data-fin-action="open-disbursement"]').click();await page.waitForTimeout(100);modal=page.locator('.fc-modal');assert.ok(await modal.isVisible(),'payout request modal');await modal.locator('.modal-close').click();
  if(await page.locator('[data-dcv2]').count()===0){await page.evaluate(()=>SSMPDFinanceCash.navigate('doctors'));await page.waitForTimeout(300);}
  // no horizontal overflow
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth-document.documentElement.clientWidth),0,'no page overflow');
  if(SHOTS){await page.locator('[data-dcv2-filter="attn"]').click();await page.waitForTimeout(80);await page.locator('[data-dcv2-doc="EMP-000012"] .dcv2-who').click();await page.waitForTimeout(80);await page.screenshot({path:SHOTS+'/contracts-'+role+'-'+width+'.png',fullPage:true});}
  // «حساب الأطباء»: pointer names the HR doctors and opens «من غير عقد»; test doctor hidden; table inside its card
  for(const w2 of width===1280?[1000,1280]:[390]){await page.setViewportSize({width:w2,height:1000});
   await page.evaluate(()=>SSMPDFinanceCash.navigate('doctor-accounts'));await page.waitForTimeout(400);
   // the period lists moved here (channels, balances / invoice fees / settlements) with the period form
   assert.ok(await page.getByText('القنوات والمنصات',{exact:false}).first().isVisible(),'channels section on «حساب الأطباء»');assert.ok(await page.locator('[data-da-period]').isVisible(),'period lists on «حساب الأطباء»');
   const ptr=page.locator('[data-da-pointer]');assert.match(await ptr.innerText(),/د\. رانيا فؤاد، د\. مصطفى عادل/);assert.doesNotMatch(await ptr.innerText(),/اختبار/);
   assert.equal(await page.locator('.fc-da-table').evaluate(n=>n.innerText.includes('اختبار - طبيب تجربة')),false,'test doctor hidden in accounts');
   const over=await page.locator('.fc-da-table').evaluate(t=>{const box=t.querySelector('.fc-table')||t,c=box.getBoundingClientRect(),scroll=getComputedStyle(box).overflowX==='auto'&&box.scrollWidth>box.clientWidth+1;
     return {scroll,out:[...t.querySelectorAll('button,summary')].filter(b=>!(b.closest('.fc-da-more')&&b.tagName!=='SUMMARY')).filter(b=>{const r=b.getBoundingClientRect();return r.width&&(r.left<c.left-1||r.right>c.right+1);}).length,ov:getComputedStyle(box).overflowX};});
   if(await page.locator('.fc-da-table .fc-table').count())assert.equal(over.ov,'auto','the accounts table scrolls inside its card when it has to');
   assert.ok(over.out===0||over.scroll,'«كشف الحساب» and the next button never spill out of the card at '+w2+' (inside it, or reachable by the card\'s own scroll)');
   if(w2===1000)assert.equal(over.out,0,'at 1000px every button fits without scrolling');
   assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth-document.documentElement.clientWidth),0,'no page overflow at '+w2);
   if(SHOTS&&w2!==1280)await page.screenshot({path:SHOTS+'/accounts-'+role+'-'+w2+'.png',fullPage:true});}
  await page.locator('[data-da-nocontract]').click();await page.waitForTimeout(400);
  assert.equal(await page.locator('[data-dcv2-filter="nocontract"]').getAttribute('aria-pressed'),'true','pointer opens «من غير عقد»');
  assert.deepEqual((await page.locator('[data-dcv2-doc]').evaluateAll(n=>n.map(x=>x.dataset.dcv2Doc))).sort(),['EMP-000071','EMP-000072']);
  assert.equal(await vis(page,'.fc-filters input[name="from"]'),0);
  await page.evaluate(()=>SSMPDFinanceCash.navigate('doctor-accounts'));await page.waitForTimeout(300);assert.ok(await vis(page,'.fc-filters input[name="from"]')>0||await page.locator('[data-da-period-btn]').isVisible(),'period back on «حساب الأطباء» (fields, or the period button of its new look)');
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS doctor contracts v2 1280/390 owner+accountant: 5 server numbers, period hidden here only, test doctor hidden, HR doctors first + «＋ إضافة عقد», next-step per state (review / send N / renew / statement), filters + counts, paging to every doctor, search + dept, contracts table + per-contract send (RPC) + prefilled new contract, ⋯ keeps every command, «؟» ✕, top buttons; «حساب الأطباء» pointer names + opens «من غير عقد», no overflow at 1000/390.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
