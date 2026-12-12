// Leads «الاستقبال / خدمة العملاء / تقييمات العملاء / داشبورد الإدارة» as cards (help 381): the REAL render-leads.js + accounts-cards.js in jsdom, as reception, customer_service and general_manager.
// Phones: the set of phone numbers shown in the cards is exactly the set the original tables already show (nothing added, nothing new anywhere else). Buttons (فتح / حفظ الليد) still reach their handlers.
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('node:fs'),assert=require('node:assert/strict');
const tick=()=>new Promise(r=>setTimeout(r,40));
const LEADS=[{id:'l1',customer_name:'منى أحمد',phone_raw:'01012345678',source:'whatsapp',current_status:'in_progress',created_at:new Date().toISOString(),next_follow_up_date:'2026-11-30'},{id:'l2',customer_name:'كريم سامي',phone_raw:'01123456789',source:'messenger',current_status:'new',created_at:new Date().toISOString()},{id:'l3',customer_name:'هبة علي',phone_raw:'01234567890',source:'facebook_form',current_status:'booked',created_at:new Date().toISOString()}];
async function boot(role){const dom=new JSDOM('<main id="c"></main>',{url:'https://x.test/',runScripts:'outside-only'}),w=dom.window,errors=[],calls=[];
 w.addEventListener('error',e=>errors.push(e.message));w.SSMPDToast={show(){}};w.SSMPDAuth={currentAdmin:{id:'u1',role,roles:[role],active:true}};w.eval(fs.readFileSync('assets/js/roles.js','utf8'));
 const db={listEmployees:async()=>({employees:[]}),listLeads:async()=>({leads:LEADS.slice(),total:3}),getLeadsStats:async()=>({open:142,closed:87,booked:58,total_income:96400,by_status:[{status:'in_progress',count:62},{status:'new',count:38}],by_acquisition_type:[],income_by_employee:[{employee_id:'e1',employee_name:'مازن أحمد',invoices:21,income:34200}],income_by_department:[{department:'علاج طبيعي',income:41000}]}),getAppSettings:async()=>({}),
  listAllExperienceRatings:async()=>[{id:'r1',patient_name:'منى أحمد',phone:'01012345678',visit_date:new Date().toISOString().slice(0,10),created_at:new Date().toISOString(),q1:5,q2:4,q3:5,notes:'ممتاز'}],getLead:async id=>{calls.push(['getLead',id]);return {lead:LEADS[0],attempts:[]};},client:{from(tbl){calls.push(['from',tbl]);const q={select(){return q},eq(){return q},order(){return q},limit(){return q},single(){return q},maybeSingle(){return q},in(){return q},then(res,rej){return Promise.resolve({data:LEADS[0],error:null}).then(res,rej);}};return q;}},createLead:async p=>{calls.push(['createLead',p]);return {lead:{}};}};
 w.SSMPDDb=new Proxy(db,{get:(t,k)=>k in t?t[k]:async()=>({})});w.SSMPDRenderPatients={experienceRatingAvg:()=>4.7,openExperienceRatingFormModal(){}};
 w.eval(fs.readFileSync('assets/js/finance/accounts-cards.js','utf8'));w.eval(fs.readFileSync('assets/js/leads/leads-dashboard-look.js','utf8'));w.eval(fs.readFileSync('assets/js/leads/render-leads.js','utf8'));
 const c=w.document.querySelector('#c');w.SSMPDRenderLeads.render(c);await tick();return {w,c,errors,calls};}
const phones=s=>(s.match(/01\d{9}/g)||[]);
(async()=>{
 // reception role: «الاستقبال» recent leads
 for(const role of ['reception','general_manager','customer_service']){
  const {w,c,errors}=await boot(role);
  if(!c.querySelector('[data-sub="reception"]'))continue;
  c.querySelector('[data-sub="reception"]').click();await tick();
  assert.equal(c.querySelectorAll('#nl-recent [data-ac-card]').length,3,role+': a card per recent lead');assert.ok(c.querySelector('#nl-save'),role+': «حفظ الليد» untouched');assert.ok(c.querySelector('#nl-recent table'),role+': original table kept');
  const t=c.querySelector('#nl-recent table'),orig=phones(t.textContent),cardsText=[...c.querySelectorAll('#nl-recent [data-ac-card]')].map(x=>x.textContent).join(' ');
  assert.deepEqual([...new Set(phones(cardsText))].sort(),[...new Set(orig)].sort(),role+': cards show exactly the phones the table shows');
  assert.ok(c.querySelector('#nl-recent .ac-sum')&&/قيد المتابعة/.test(c.querySelector('#nl-recent .ac-sum').textContent),role+': tiles');
  const s=c.querySelector('#nl-recent [data-ac-search]');s.value='كريم';s.oninput();assert.deepEqual([...c.querySelectorAll('#nl-recent [data-ac-card]')].map(x=>x.hidden),[true,false,true],role+': search');
  assert.deepEqual(errors,[],role+': no errors');
 }
 // customer service + manager: «خدمة العملاء»
 for(const role of ['customer_service','general_manager']){
  const {w,c,calls,errors}=await boot(role);
  if(role==='general_manager'){c.querySelector('[data-sub="cs"]').click();await tick();}
  assert.equal(c.querySelector('.tab-btn.active').dataset.sub,'cs');
  assert.equal(c.querySelectorAll('[data-ac-card]').length,3,role+': cs cards');assert.ok(c.querySelector('#cs-search'),role+': the screen search stays (no duplicate search added)');assert.equal(c.querySelectorAll('[data-ac-search]').length,0);
  assert.equal(c.querySelectorAll('.ac-cards [data-open]').length,3,role+': «فتح» buttons moved into the cards');c.querySelector('.ac-cards [data-open="l1"]').click();await tick();assert.ok(w.document.querySelector('.modal-backdrop'),role+': «فتح» from the card opens the lead modal');
  const orig=phones(c.querySelector('table').textContent);assert.deepEqual([...new Set(phones([...c.querySelectorAll('[data-ac-card]')].map(x=>x.textContent).join(' ')))].sort(),[...new Set(orig)].sort(),role+': same phones');
  assert.deepEqual(errors,[],role+': no errors');
 }
 // manager: ratings + dashboard
 {const {w,c,errors}=await boot('general_manager');
  c.querySelector('[data-sub="experience_ratings"]').click();await tick();assert.ok(c.querySelectorAll('[data-ac-card]').length>=1,'ratings cards');assert.ok(c.querySelector('#er-export-xlsx')&&c.querySelector('#er-filter-apply'),'ratings controls untouched');
  c.querySelector('[data-sub="dashboard"]').click();await tick();await tick();assert.ok(c.querySelector('#ld-export-xlsx'),'dashboard export untouched');assert.ok(c.querySelectorAll('#ld-dash-body [data-ldl-status-row]').length>=2,'dashboard status rows (new look 2026-12-02)');
  assert.equal(phones(c.querySelector('#ld-dash-body').textContent).length,0,'dashboard shows no phone');assert.deepEqual(errors,[],'manager: no errors');}
 // roles that must not see the tabs still don't
 {const {c}=await boot('reception');assert.equal(c.querySelector('[data-sub="dashboard"]'),null,'reception has no dashboard tab');}
 assert.match(fs.readFileSync('assets/js/leads/render-leads.js','utf8'),/decorate\(view, 'leads-cs'\)/);
 console.log('PASS leads cards: reception / customer_service / manager — same phones, same buttons, tiles + search.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
