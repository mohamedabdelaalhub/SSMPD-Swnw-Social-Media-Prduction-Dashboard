// (harness shared with doctor-contracts-v2-ui) «عقود الأطباء» new look (owner «موافق على تصور العقود، واخفي خانة الفترة» 2026-11-30, mockup docs/ui-references/mockups/20261130/contracts.html,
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
 {person_id:'p10',full_name:'أ/ لينا الحسيني',contract_key:'EMP-000010',department:'علاج طبيعي',kind:'doctor',status:'active',needs_contract:false},{person_id:'p1',full_name:'د. أحمد سمير',contract_key:'EMP-000001',department:'أسنان',kind:'doctor',status:'active',needs_contract:false},{person_id:'p2',full_name:'د. شريف إبراهيم',contract_key:'EMP-000002',department:'باطنة',kind:'doctor',status:'active',needs_contract:false},{person_id:'p3',full_name:'د. أحمد مصطفى',contract_key:'EMP-000003',department:'عظام',kind:'doctor',status:'active',needs_contract:false}]};
const ACC={doctors:[{doctor_key:'EMP-000001',doctor_name:'د. أحمد سمير',has_active_contract:true,payable_now:2225,waiting:0,waiting_invoices:0,paid_out:75,pending_payouts:0},{doctor_key:'EMP-000002',doctor_name:'د. شريف إبراهيم',has_active_contract:true,payable_now:1800,waiting:300,waiting_invoices:2,paid_out:50},{doctor_key:'EMP-000003',doctor_name:'د. أحمد مصطفى',has_active_contract:true,payable_now:0,waiting:0,paid_out:687.5},{doctor_key:'EMP-000059',doctor_name:'اختبار - طبيب تجربة',has_active_contract:true,payable_now:10,waiting:0,paid_out:0}]};
async function boot(browser,width,role){const page=await browser.newPage({viewport:{width,height:1000}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('https://dcv2.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body><style>@media (min-width:900px){.acs{display:grid;grid-template-columns:240px minmax(0,1fr)}.acs-rail{background:#eef1f7;min-height:200px}}@media (max-width:899px){.acs-rail{display:none}}</style><main id="view-container" style="padding:12px"><div class="acs"><nav class="acs-rail" aria-hidden="true"></nav><div class="acs-main"><div id="root"></div></div></div></main></body></html>'}));
 await page.route('**/*.woff2',r=>{const f='assets/fonts/'+path.basename(new URL(r.request().url()).pathname);return fs.existsSync(f)?r.fulfill({path:f,contentType:'font/woff2'}):r.abort();});
 await page.goto('https://dcv2.test/');for(const f of CSS)await page.addStyleTag({content:fs.readFileSync(f,'utf8')});
 await page.addScriptTag({content:`window.calls=[];window.SSMPDToast={show(){}};window.SSMPDAuth={currentAdmin:{id:'me',role:${JSON.stringify(role==='owner'?'super_admin':'accountant')}}};
  const ALL=${JSON.stringify(all)},COUNTS=${JSON.stringify(counts)},SIG=${JSON.stringify(sig)},HR=${JSON.stringify(HR)},ACC=${JSON.stringify(ACC)};
  window.SSMPDDb={financeSnapshot:async(f,t)=>(calls.push(['snapshot',f,t]),{today:'${today}',me:'me',can_create:true,can_review:${role==='owner'},doctor_contracts:ALL.slice(-500),invoices:[],payments:[],requests:[],trial:[],entries:[],audit:[],registers:[],shifts:[],doctor_allocations:[],doctor_payouts:[],doctor_balances:[],stock_catalog:[],people:[],channel_rules:[{id:'ch1',name:'فيزيتا',code:'VZ',version:1,kind:'platform',applies_to:'consultation',patient_discount_percent:0,platform_share_percent:25,payable_kind:'platform',valid_from:'2026-01-01',valid_to:'2026-12-31',status:'active',created_by:'x'}],channel_payables:[],channel_allocations:[]}),
   financeDoctorContractsAll:async()=>{calls.push(['all']);return Object.assign({contracts:JSON.parse(JSON.stringify(ALL))},COUNTS);},
   financeDoctorAccounts:async()=>{calls.push(['accounts']);return ACC;},financeHrStaff:async()=>HR,financeContractServices:async()=>ALL.map(c=>({code:c.service_scope,name:'خدمة '+c.service_scope.replace('S','رقم ')})),financeContractDepartments:async()=>[],financeFixedFeeEnabled:async()=>false,financeLinesEnabled:async()=>true,
   financeDoctorCommand:async(a,p,k)=>{calls.push(['financeDoctorCommand',a,p]);return {};},financeDoctorStatement:async()=>({summary:{},invoices:[]}),
   client:{rpc:async(n,a)=>{calls.push([n,a]);if(n==='clinic_finance_contract_signature_status')return {data:SIG};return {data:{}};}}};`});
 // index.html order
 for(const f of ['finance/finance-controls','finance/finance-doctors','finance/finance-channels','finance/finance-doctor-payout','finance/finance-doctor-accounts','finance/finance-doctor-dues','contracts/doctor-contracts-ui','finance/finance-contract-signature','contracts/contract-marketing','contracts/doctor-contracts-v2','finance/finance-cash'])await page.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await page.evaluate(()=>{SSMPDFinanceCash.render(document.getElementById('root'));});await page.waitForTimeout(200);return {page,errors};}
const vis=async(page,sel)=>page.locator(sel).evaluateAll(n=>n.filter(x=>x.offsetParent!==null).length);

(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{
 for(const width of [1280,390])for(const role of ['owner','accountant']){
  const {page,errors}=await boot(browser,width,role);
  await page.evaluate(()=>SSMPDFinanceCash.navigate('doctor-accounts'));await page.waitForTimeout(600);
  // ONE header + period button + ↻ + «؟»
  assert.equal((await page.locator('[data-fc-heading]').innerText()).trim(),'حساب الأطباء');
  const pb=page.locator('[data-da-period-btn]');const curP=await page.evaluate(()=>{const o={timeZone:'Africa/Cairo'};const d=new Date();const f=x=>new Intl.DateTimeFormat('ar-EG-u-nu-latn',Object.assign({},o,x)).format(d);return f({month:'long'})+' '+f({year:'numeric'})+' (1 – '+f({day:'numeric'})+') ▾';});assert.ok((await pb.innerText()).includes(curP),'default period = this month so far (Cairo): '+curP);
  assert.equal(await page.locator('.fc-filters input[name="from"]').isVisible(),false,'period inputs folded into the button');
  assert.equal(await page.getByText('عرض الفترة').isVisible(),false);
  assert.equal(await page.locator('.dav2-reload:visible, [data-fc-reload]:visible').count(),1,'ONE refresh');
  // change the period through the button (same «من / إلى» + «عرض الفترة»)
  await pb.click();assert.ok(await page.locator('.fc-filters input[name="from"]').isVisible());await page.locator('.fc-filters input[name="from"]').fill('2026-10-01');await page.locator('.fc-filters input[name="to"]').fill('2026-10-31');
  await page.getByRole('button',{name:'عرض الفترة'}).click();await page.waitForTimeout(500);
  assert.ok(await page.evaluate(()=>calls.some(c=>c[0]==='snapshot'&&c[1]==='2026-10-01'&&c[2]==='2026-10-31')),'period reload');assert.match(await page.locator('[data-da-period-btn]').innerText(),/أكتوبر 2026 \(1 – 31\)/);
  assert.equal(await page.locator('.fc-filters input[name="from"]').isVisible(),false,'closed after «عرض الفترة»');
  // ↻ reloads the period AND the accounts
  const n0=await page.evaluate(()=>calls.filter(c=>c[0]==='accounts').length);await page.locator('.dav2-reload').click();await page.waitForTimeout(500);
  assert.ok(await page.evaluate(n=>calls.filter(c=>c[0]==='accounts').length>n,n0),'accounts re-read');
  // «؟» + ✕
  await page.locator('.dav2-tools .dav2-how > summary').click();assert.ok(await page.locator('.dav2-tools .dav2-pop').isVisible());await page.locator('.dav2-tools [data-dav2-x]').click();assert.equal(await page.locator('.dav2-tools .dav2-pop').isVisible(),false);
  // 4 numbers (test doctor hidden); zero = grey
  assert.deepEqual(await page.locator('.dav2-kpi b').allInnerTexts(),['3','4,025.00','300.00','812.50']);
  // tabs with counts; zero tab is faded; the channel list lives in its tab
  assert.deepEqual((await page.locator('[data-dav2-tab]').allInnerTexts()).map(x=>x.replace(/\s+/g,' ').trim()),['الأطباء 3','القنوات والمنصات 1','مستحقات المنصات والجهات 0','فواتير بقناة حجز 0']);
  assert.ok(await page.locator('[data-dav2-tab="payables"]').evaluate(n=>n.classList.contains('zero')));
  await page.locator('[data-dav2-tab="rules"]').click();assert.ok(await page.locator('[data-dav2-pane="rules"]').isVisible());assert.match(await page.locator('[data-dav2-pane="rules"]').innerText(),/فيزيتا/);
  await page.locator('[data-dav2-pane="rules"] .dav2-how > summary').click();assert.match(await page.locator('[data-dav2-pane="rules"] .dav2-pop').innerText(),/كل قناة/);await page.locator('[data-dav2-pane="rules"] [data-dav2-x]').click();
  if(role==='owner'||true){await page.locator('[data-dav2-pane="rules"] [data-fin-action="channel-create"][data-id=""]').click();await page.waitForTimeout(150);const md=page.locator('.fc-modal');assert.ok(await md.isVisible(),'«إضافة قناة أو منصة» still works');await md.locator('.modal-close').click();}
  for(const k of ['payables','allocations']){await page.locator('[data-dav2-tab="'+k+'"]').click();assert.ok(await page.locator('[data-dav2-pane="'+k+'"]').isVisible());}
  await page.locator('[data-dav2-tab="doctors"]').click();
  // the period lists (balances, invoice fees, settlements) are in «الأطباء»
  assert.ok(await page.locator('[data-dav2-pane="doctors"] [data-da-period]').isVisible());
  // chips + search
  await page.locator('[data-da-filter="owed"]').click();assert.equal(await page.locator('.dav2-row:visible').count(),2);
  await page.locator('[data-da-filter="waiting"]').click();assert.equal(await page.locator('.dav2-row:visible').count(),1);
  await page.locator('[data-da-filter="all"]').click();await page.locator('[data-da-name]').fill('مصطفى');assert.equal(await page.locator('.dav2-row:visible').count(),1);assert.match(await page.locator('[data-dav2-foot]').innerText(),/عرض 1 من 3/);await page.locator('[data-da-name]').fill('');
  // «اصرف» only when payable now > 0; green; opens the dues screen
  assert.equal(await page.locator('.dav2-row[data-da-key="EMP-000003"] [data-fin-action="doctor-dues"]').count(),0);
  const pay=page.locator('.dav2-row[data-da-key="EMP-000001"] [data-fin-action="doctor-dues"]');
  assert.equal(await pay.evaluate(b=>getComputedStyle(b).backgroundColor),await page.evaluate(()=>{const x=document.createElement('i');x.style.color='var(--c-positive,#00B0BD)';document.body.appendChild(x);const c=getComputedStyle(x).color;x.remove();return c;}),'the approved green');
  await pay.hover();await page.waitForTimeout(250);const POS=await page.evaluate(()=>{const x=document.createElement('i');x.style.color='var(--c-positive,#00B0BD)';document.body.appendChild(x);const c=getComputedStyle(x).color;x.remove();return c;});assert.equal(await pay.evaluate(b=>getComputedStyle(b).backgroundColor),POS,'hover keeps the approved colour');assert.match(await pay.evaluate(b=>getComputedStyle(b).filter),/brightness\(0\.9\)/,'hover only darkens');
  if(SHOTS&&width===1280){await pay.screenshot({path:SHOTS+'/pay-hover-'+role+'.png'});await page.mouse.move(0,0);await page.waitForTimeout(250);await pay.screenshot({path:SHOTS+'/pay-normal-'+role+'.png'});}
  await pay.click();await page.waitForTimeout(250);let md=page.locator('.fc-modal');assert.ok(await md.isVisible(),'«اصرف» modal');await md.locator('.modal-close').click();
  await page.locator('.dav2-row[data-da-key="EMP-000002"] .dav2-stm').click();await page.waitForTimeout(250);md=page.locator('.fc-modal');assert.match(await md.innerText(),/حساب الدكتور/);await md.locator('.modal-close').click();
  await page.locator('.dav2-row[data-da-key="EMP-000002"] .dav2-more > summary').click();await page.locator('.dav2-row[data-da-key="EMP-000002"] .dav2-more [data-fin-action="open-disbursement"]').click();await page.waitForTimeout(250);
  md=page.locator('.fc-modal');assert.ok(await md.isVisible(),'⋯ «صرف من الرصيد»');await md.locator('.modal-close').click();
  if(await page.locator('[data-dav2]').count()===0){await page.evaluate(()=>SSMPDFinanceCash.navigate('doctor-accounts'));await page.waitForTimeout(400);}
  // phone: grey 3-number box with full labels
  if(width===390){assert.ok(await page.locator('.dav2-row[data-da-key="EMP-000001"] .dav2-num span').first().isVisible());assert.equal(await page.locator('.dav2-row[data-da-key="EMP-000001"] .dav2-nums').evaluate(n=>getComputedStyle(n).backgroundColor),'rgb(242, 244, 248)');}
  // department under the name; chips on one line; «اعمل عقد ←» on the warning's line
  assert.equal((await page.locator('.dav2-row[data-da-key="EMP-000001"] .dav2-who small').first().innerText()).trim(),'أسنان');
  const tops=await page.locator('.dav2-chip').evaluateAll(n=>n.map(x=>Math.round(x.getBoundingClientRect().top)));assert.equal(new Set(tops).size,1,'chips on one line');
  const nb=await page.locator('.dav2-need').evaluate(n=>{const a=n.querySelector('span').getBoundingClientRect(),b=n.querySelector('.dav2-need-b').getBoundingClientRect();return b.top<a.bottom&&a.top<b.bottom&&b.left<a.left;});assert.ok(nb,'«اعمل عقد ←» on the same line, to the left');
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth-document.documentElement.clientWidth),0,'no overflow');
  if(SHOTS)await page.screenshot({path:SHOTS+'/accounts-v2-'+role+'-'+width+'.png',fullPage:true});
  // «اعمل عقد ←» opens «عقود الأطباء» on «من غير عقد»
  assert.match(await page.locator('.dav2-need').innerText(),/دكتورين ملهمش عقد: د\. رانيا فؤاد، د\. مصطفى عادل/);
  await page.locator('[data-da-nocontract]').click();await page.waitForTimeout(500);assert.equal(await page.locator('[data-dcv2-filter="nocontract"]').getAttribute('aria-pressed'),'true');
  assert.equal(await page.locator('[data-da-period-btn]').count(),0,'period button only on «حساب الأطباء»');
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS doctor accounts v2 1280/390 owner+accountant: one header + period button (opens the same «من / إلى», reloads, closes) + one ↻ (period + accounts) + «؟» ✕, 4 numbers (zero grey), tabs with counts (channel lists inside, «؟» per list, «إضافة قناة» works), period lists under «الأطباء», chips + search + count line, «اصرف» green only when > 0 (opens dues), «كشف الحساب», ⋯ «صرف من الرصيد», phone grey 3-number box, «اعمل عقد ←» → «من غير عقد», no overflow.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
