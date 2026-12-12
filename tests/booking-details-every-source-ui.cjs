// ci:fast
// Covers assets/js/today/today-auto-bookings.js, assets/js/today/today-operations.js (staff list) and assets/js/reception/reception-workspace.js indirectly via the shared helper.
// Owner 2026-12-10 «أي مريض جي من ماسا ولا فيزيتا ولا الموقع ولا من أي داهية أقدر أشوف تفاصيله، مفيهاش خيار وفقوس»: «تفاصيل» on EVERY
// booking row whatever its source, in every reception list that draws bookings. Real Chromium, every index.html stylesheet, the real modules:
//   assets/js/reception/auto-booking-requests.js  («طلبات الحجز الآلية»: واتساب / الموقع mirror rows, احتياطي, ماسنجر/إنستجرام, البوابة)
//   assets/js/reception/reception-fallback.js     (المواعيد ← الحجوزات الاحتياطية + «اتحجز على ماسا مباشرة»)
//   assets/js/reception/render-bookings.js        (حجوزات الوكيل)
//   assets/js/leads/portal-booking-requests.js    (طلبات بوابة المرضى)
//   assets/js/today/today-booking-details.js      (rowLink / openRow)
// A row that became a reception appointment (clinic_reception_booking_actions 'state' → appointment_id) opens the FULL window with the real
// clinic_reception_booking_details answer (PGlite, reception role); a row with no appointment opens the window built from the row with the REAL
// source name and «لسه» for the visit. Every window has ✕ (rule 10); digits 0-9 (rule 8). Signed in as reception.
const fs=require('fs'),os=require('os'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/booking-details-db.cjs');
const ROOT=path.resolve(__dirname,'..'),idx=fs.readFileSync(path.join(ROOT,'index.html'),'utf8'),css=[...idx.matchAll(/href="(assets\/css\/[^"?]+)/g)].map(m=>m[1]);
const MODS=['latin-digits','today/today-booking-details','leads/portal-booking-requests','reception/auto-booking-requests','reception/reception-fallback','reception/render-bookings'];
(async()=>{const S=await boot();await S.apply();const ap=await S.seedPaid(),full=await S.det(3,ap);
 const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo'}).format(new Date());
 const cb=(id,ch,wa,name)=>({id,channel:ch,wa_id:wa,customer_name:name,phone:'01000000002',doctor_name:'د. جلدية تجريبية',specialty_name:'جلدية',appointment_date:day,appointment_time:'18:00',status:'confirmed',booking_reference:'M-'+id.slice(-3),payment_mode:'cash'});
 const DATA={mirror:[cb('c0000000-0000-4000-8000-000000000001','whatsapp','2010','مريض واتساب'),cb('c0000000-0000-4000-8000-000000000002','other','web:7','مريض الموقع')],
  fallback:[{fallback_booking_id:'f1',customer_name:'مريض احتياطي',phone:'01000000003',doctor_name:'د. جلدية تجريبية',department:'جلدية',appointment_date:day,appointment_time:'19:00',needed_service:'كشف',status:'pending',source:'whatsapp'}],
  imports:[{patient_name:'مريض ماسا مباشر',phone:'01000000004',doctor_name:'د. جلدية تجريبية',appointment_date:day,appointment_time:'20:00',needed_service:'كشف'}],
  social:[{booking_request_id:'s1',channel:'instagram',status:'waiting_reception',customer_name:'مريض إنستجرام',phone:'01000000005',doctor:'د. جلدية تجريبية',starts_at:new Date().toISOString(),transcript:[]}],
  portal:[{id:'p1',status:'pending',doctor_name:'د. جلدية تجريبية',specialty_name:'جلدية',requested_date:day,requested_time:'21:00',patients:{full_name:'مريض البوابة',patient_code:'P-2026-1',phone:'01000000006'}}]};
 const browser=await chromium.launch();try{
 for(const width of [1280,390]){
  const p=await browser.newPage({viewport:{width,height:width<500?844:900},timezoneId:'Africa/Cairo'});const errs=[];p.on('pageerror',e=>errs.push(e.message));
  const file=path.join(fs.mkdtempSync(path.join(os.tmpdir(),'bdsrc-')),'page.html');
  fs.writeFileSync(file,'<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><base href="file://'+ROOT+'/">'+css.map(h=>'<link rel="stylesheet" href="'+h+'">').join('')+
   '</head><body class="calm"><div class="rx-shell"><div class="rx-header"></div><div id="host"><div class="rx-actions"></div></div><div id="agent"></div></div></body></html>');
  await p.goto('file://'+file);
  await p.evaluate(({DATA,full,ap})=>{window.__calls=[];const ok=d=>({data:JSON.parse(JSON.stringify(d)),error:null});
   const chain={select(){return chain;},gte(){return chain;},order(){return chain;},limit(){return Promise.resolve(ok(DATA.mirror));},in(){return Promise.resolve(ok([]));},eq(){return chain;}};
   window.SSMPDReception={workspace:()=>'ws-live'};/* the reception shell's open workspace (reception-workspace.js) */
   window.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};window.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:(a,l)=>l.includes('reception')};
   window.SSMPDDb={listCustomerBookings:async()=>JSON.parse(JSON.stringify(DATA.mirror)),client:{from:()=>chain,functions:{invoke:async()=>ok({requests:DATA.portal})},
    rpc:async(n,a)=>{window.__calls.push([n,a]);
     if(n==='clinic_reception_fallback')return ok({bookings:DATA.fallback,alerts:[],masa_imports:DATA.imports});
     if(n==='clinic_reception_social_links')return ok({links:DATA.social});
     if(n==='clinic_reception_booking_actions')return ok({rows:(a.p_payload.ids||[]).map(id=>({id,appointment_id:id===DATA.mirror[0].id?ap:null}))});
     if(n==='clinic_reception_booking_details')return ok(full);
     return ok({});}}};},{DATA,full,ap});
  for(const m of MODS)await p.addScriptTag({path:path.join(ROOT,'assets/js/'+m+'.js')});
  const win='.rx-modal [data-bd-win]';
  const check=async(link,{fullWin,src,label})=>{
   assert(await link.isVisible(),label+': «تفاصيل» visible @'+width);await link.click();
   await p.waitForSelector(win+' [data-bd-sec="booking"]');const t=await p.locator('.rx-modal').innerText();
   assert.match(t,src,label+': the real source name');assert.doesNotMatch(t,/[٠-٩]/,'digits 0-9');
   if(fullWin){assert.match(t,/المكان والمواعيد/,label+': the full window');assert.equal(await p.locator('.rx-modal [data-bd-local-win]').count(),0);}
   else{assert.equal(await p.locator('.rx-modal [data-bd-local-win]').count(),1,label+': row window');assert.match(t,/لسه/);}
   assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no sideways page');
   await p.locator('.rx-modal .modal-close').click();assert.equal(await p.locator('.rx-modal').count(),0,label+': ✕ closes');};
  // «طلبات الحجز الآلية»
  await p.evaluate(()=>SSMPDAutoBookings.decorate({workspace:'ws-live',data:{workspace:{mode:'live'}},host:document.getElementById('host')}));
  await p.waitForSelector('[data-ab-open="whatsapp"]');await p.waitForFunction(()=>SSMPDAutoBookings.state.data);
  await p.locator('[data-ab-open="whatsapp"]').click();
  await check(p.locator('[data-ab-cb] [data-bd-row]').first(),{fullWin:true,src:/فيسبوك/,label:'WhatsApp mirror row that became an appointment'});
  assert(await p.evaluate(()=>__calls.some(c=>c[0]==='clinic_reception_booking_actions'&&c[1].p_action==='state')),'resolved through booking_actions state');
  await check(p.locator('#auto-booking-requests-rx article.ab-row:not([data-ab-cb]) [data-bd-row]').first(),{src:/حجز احتياطي من واتساب/,label:'fallback row'});
  await p.locator('[data-ab-open="website"]').click();
  await check(p.locator('[data-ab-cb] [data-bd-row]').first(),{src:/الموقع \(ماسا\)/,label:'website mirror row, no appointment yet'});
  await p.locator('[data-ab-open="social"]').click();
  await check(p.locator('[data-ab-soc] [data-bd-row]').first(),{src:/إنستجرام/,label:'Instagram conversation booking'});
  await p.locator('[data-ab-open="portal"]').click();await p.waitForSelector('[data-ppbr] [data-bd-row]');
  await check(p.locator('[data-ppbr] [data-bd-row]').first(),{src:/بوابة المرضى/,label:'patient portal request'});
  // «الحجوزات الاحتياطية» + «اتحجز على ماسا مباشرة»
  await p.evaluate(()=>SSMPDReceptionFallback.decorate({workspace:'ws-live',data:{workspace:{mode:'live'}},host:document.getElementById('host')},'appointments'));
  await p.waitForSelector('[data-rx-fallback] [data-bd-row]');
  const fbLinks=p.locator('[data-rx-fallback] [data-bd-row]');assert((await fbLinks.count())>=2,'fallback + Masa import rows');
  await check(fbLinks.first(),{src:/حجز احتياطي/,label:'fallback list row'});
  await p.locator('[data-rx-fallback] details.rx-fb-imports > summary').click();/* the Masa-direct list is a collapsed section by design */
  await check(fbLinks.last(),{src:/ماسا \(اتحجز على ماسا مباشرة\)/,label:'Masa direct import'});
  // «حجوزات الوكيل»
  await p.evaluate(()=>SSMPDRenderBookings.render(document.getElementById('agent')));await p.waitForSelector('#agent tr.booking-row [data-bd-row]');
  await check(p.locator('#agent tr.booking-row [data-bd-row]').first(),{fullWin:true,src:/فيسبوك/,label:'agent mirror row (became an appointment)'});
  await check(p.locator('#agent tr.booking-row [data-bd-row]').nth(1),{src:/وكيل الحجز الآلي — الموقع/,label:'agent mirror row (website, no appointment)'});
  assert.deepEqual(errs,[]);await p.close();}
 }finally{await browser.close();}
 console.log('PASS «تفاصيل» on every source (1280 + 390): WhatsApp / website mirror rows, احتياطي, إنستجرام, بوابة المرضى (طلبات الحجز الآلية), الحجوزات الاحتياطية + ماسا مباشر, حجوزات الوكيل — a row that became an appointment opens the full window (real RPC answer), the rest open the row window with the real source name and «لسه»; ✕ closes each; digits 0-9.');
})().catch(e=>{console.error(e);process.exit(1);});
