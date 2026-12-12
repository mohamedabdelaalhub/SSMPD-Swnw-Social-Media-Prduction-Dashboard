// Leads batch 2 (help 382): «الحجوزات الفعلية / أرشيف الليدز / تحويلات الأطباء / عملاء ناقصين بيانات / رفع ملف إكسيل» + the module tab bar as cards. The REAL render-leads.js + accounts-cards.js in jsdom, as reception, customer_service (+ archive grant) and general_manager.
// Same phones as the original tables (nothing added), tab visibility per role unchanged, «فتح» / «استكمال بيانات» still reach their handlers, and the bulk upload runs against a STUB (no live write).
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('node:fs'),assert=require('node:assert/strict');
const tick=(n=40)=>new Promise(r=>setTimeout(r,n));
const L=[{id:'l1',customer_name:'منى أحمد',phone_raw:'01012345678',source:'whatsapp',current_status:'booked',booking_reference:'BK-1',booking_date:'2026-11-28',booked_by:'e1',received_by:'e1',created_at:new Date().toISOString()},{id:'l2',customer_name:'كريم سامي',phone_raw:'01123456789',source:'doctor_referral',current_status:'in_progress',created_at:new Date().toISOString()},{id:'l3',customer_name:'—',phone_raw:'01234567890',source:'whatsapp',current_status:'missing_data',created_at:new Date().toISOString()}];
async function boot(role,extra){const dom=new JSDOM('<main id="c"></main>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,errors=[],calls=[],writes=[];
 w.addEventListener('error',e=>errors.push(e.message));w.SSMPDToast={show(){}};w.SSMPDAuth={currentAdmin:Object.assign({id:'u1',role,roles:[role],active:true},extra||{})};w.eval(fs.readFileSync('assets/js/roles.js','utf8'));
 const q={select(){return q},eq(){return q},order(){return q},limit(){return q},single(){return q},maybeSingle(){return q},in(){return q},then(a,b){return Promise.resolve({data:L[0],error:null}).then(a,b);}};
 const db={listEmployees:async()=>({employees:[{id:'e1',name:'مازن أحمد'}]}),listLeads:async f=>{calls.push(['listLeads',f]);const l=f&&f.status==='missing_data'?[L[2]]:(f&&f.source==='doctor_referral'?[L[1]]:(f&&f.status==='booked'?[L[0]]:L));return {leads:l,total:l.length};},
  listLeadArchive:async()=>({leads:L,total:3}),getLeadRegistrationStats:async()=>({total:3,employees:[{employee_id:'e1',employee_name:'مازن أحمد',active:true,count:3,percentage:100}],registrars:[{id:'e1',name:'مازن أحمد'}]}),getLeadsStats:async()=>({open:1}),getAppSettings:async()=>({}),
  completeMissingDataLead:async(...a)=>{writes.push(['complete',a]);return {};},bulkCreateLeads:async rows=>{writes.push(['bulk',rows]);return {created_count:2,missing_data_count:1,skipped:[{row:4,reason:'رقم مكرر'}]};},logUsageActivity:async()=>({}),client:{from(){return q;}}};
 w.SSMPDDb=new Proxy(db,{get:(t,k)=>k in t?t[k]:async()=>({})});
 w.XLSX={read:()=>({SheetNames:['s'],Sheets:{s:{}}}),utils:{sheet_to_json:()=>[{'اسم العميل':'منى','رقم الهاتف':'01011112222','المصدر':'واتساب'},{'اسم العميل':'كريم','رقم الهاتف':'01022223333','المصدر':'ماسنجر'}]}};
 w.eval(fs.readFileSync('assets/js/finance/accounts-cards.js','utf8'));w.eval(fs.readFileSync('assets/js/leads/render-leads.js','utf8'));
 const c=w.document.querySelector('#c');w.SSMPDRenderLeads.render(c);await tick();return {w,c,errors,calls,writes};}
const phones=s=>(s.match(/01\d{9}/g)||[]),uniq=a=>[...new Set(a)].sort();
(async()=>{
 // manager: booked / archive / referrals / missing / bulk
 {const {w,c,errors,writes}=await boot('general_manager');const go=async k=>{c.querySelector('[data-sub="'+k+'"]').click();await tick(60);};
  assert.ok(c.querySelector('.tabs.ac-wraptabs'),'module tab bar wraps');assert.equal(c.querySelectorAll('[data-sub]').length,9,'all 9 tabs for the manager, unchanged');
  for(const [k,sel] of [['booked','[data-open]'],['archive','[data-open]'],['referrals','[data-open]'],['missing_data','[data-complete]']]){await go(k);
   assert.ok(c.querySelectorAll('[data-ac-card]').length>=1,k+': cards');assert.ok(c.querySelectorAll('table [data-ac-hid],[data-ac-hid] table').length+c.querySelectorAll('table').length>=1,k+': original table kept');
   assert.ok(c.querySelectorAll('.ac-cards '+sel).length>=1,k+': real buttons moved into the cards');
   const t=c.querySelector('table'),cards=[...c.querySelectorAll('[data-ac-card]')].map(x=>x.textContent).join(' ');assert.deepEqual(uniq(phones(cards)),uniq(phones(t.textContent)),k+': cards show exactly the phones the table shows');}
  // archive keeps its own tiles popup + export; missing: complete modal opens from the card
  await go('archive');assert.ok(c.querySelector('#ar-export-xlsx'),'archive export untouched');assert.ok(c.querySelector('#ar-registration-stats'),'archive registration tiles untouched');
  await go('missing_data');c.querySelector('.ac-cards [data-complete="l3"]').click();await tick();assert.ok(w.document.querySelector('.modal-backdrop'),'«استكمال بيانات» opens the same modal from the card');
  // bulk: against the STUB only
  w.document.querySelector('.modal-backdrop')&&w.document.querySelector('.modal-backdrop').remove();await go('bulk');assert.ok(c.querySelector('.ac-drop #bk-file'),'file input kept inside the drop zone');
  const f=c.querySelector('#bk-file');Object.defineProperty(f,'files',{value:[new w.File([new Uint8Array(4)],'leads.xlsx')]});f.onchange({target:f});await tick(120);assert.ok(c.querySelector('#bk-submit'),'preview + «رفع الكل»');assert.match(c.querySelector('#bk-submit').textContent,/رفع الكل \(2 ليد\)/);
  assert.equal(writes.filter(x=>x[0]==='bulk').length,0,'nothing is sent before the click');c.querySelector('#bk-submit').onclick();await tick(80);assert.equal(writes.filter(x=>x[0]==='bulk').length,1,'one call to the STUB');assert.equal(writes.find(x=>x[0]==='bulk')[1].length,2);
  assert.match(c.querySelector('#bk-result').textContent,/تم إنشاء/);assert.equal(c.querySelectorAll('#bk-result .ac-tile').length,3,'result tiles');assert.ok(c.querySelectorAll('#bk-result [data-ac-card]').length===1,'skipped row card');
  assert.deepEqual(errors,[],'manager: no errors');}
 // reception: tabs unchanged (no archive/booked/referrals/dashboard), missing + bulk work
 {const {c,errors}=await boot('reception');const tabs=[...c.querySelectorAll('[data-sub]')].map(b=>b.dataset.sub);assert.ok(tabs.includes('missing_data')&&tabs.includes('bulk')&&tabs.includes('reception'));for(const k of ['archive','booked','referrals','dashboard'])assert.ok(!tabs.includes(k),'reception has no '+k+' tab');
  c.querySelector('[data-sub="missing_data"]').click();await tick(60);assert.ok(c.querySelectorAll('[data-ac-card]').length>=1,'reception: missing-data cards');assert.deepEqual(errors,[]);}
 // customer_service: missing_data tab; with the archive grant: archive/booked/referrals
 {const {c,errors}=await boot('customer_service');const tabs=[...c.querySelectorAll('[data-sub]')].map(b=>b.dataset.sub);assert.ok(tabs.includes('missing_data'));assert.ok(!tabs.includes('bulk'),'cs has no bulk tab');assert.ok(!tabs.includes('archive'),'cs without the grant has no archive tab');assert.deepEqual(errors,[]);}
 {const {c,errors}=await boot('customer_service',{has_leads_archive_access:true});const tabs=[...c.querySelectorAll('[data-sub]')].map(b=>b.dataset.sub);assert.ok(tabs.includes('archive'),'the grant shows archive');c.querySelector('[data-sub="archive"]').click();await tick(60);assert.ok(c.querySelectorAll('[data-ac-card]').length>=1);assert.deepEqual(errors,[]);}
 console.log('PASS leads cards batch 2: manager / reception / customer_service (+grant) — same phones, same tabs, real buttons, bulk upload on a stub.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
