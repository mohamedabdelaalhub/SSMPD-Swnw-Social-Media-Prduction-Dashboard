// 20261214170000 «خصم استثنائي + تنازل الطبيب» — assets/js/reception/reception-line-relief.js on the REAL reception screen (every index.html
// reception script / stylesheet, helpers/booking-wizard-harness.cjs), real server functions on PGlite (the migration + the live fee_rate),
// LIVE workspace. Rule 9: every new button is clicked AS THE REAL ROLE and the server result is read back:
//   reception  — «إجراءات سريعة» → «خصم استثنائي أو تنازل طبيب», search, «خصم استثنائي» (45% / 60% / 40%), «تنازل الطبيب» (×2), «رجوع»,
//                «اسحب الطلب»; no «تنازل دائم في العقد» / «كشف التنازلات» tabs; no buttons on a blocked line (its reason shown);
//   financial manager — «موافقة» on ≤ 50% (and NO «موافقة» on the > 50% one);
//   super admin — «موافقة» on > 50%; «سجّل تأكيد الدكتور» (refused without a reference, then with one);
//   doctor (his own linked account) — the strip «مستني قرارك» → «افتح» → «أكّد التنازل»;
//   general manager — «رفض» (refused without a reason, then with one); term «موافقة» / «رفض» / «إنهاء التنازل»;
//   accountant — term «ابعت للموافقة» ×3, «اسحب الطلب»; financial manager «كشف التنازلات» → «اعرض» (fee 0 + flag).
// The invoice print shows the two discount parts. ✕ and Esc close; the strip ✕ hides. No horizontal overflow; digits 0-9.
// SHOTS=dir writes in-shell screenshots at 1440 / 1024 / 390 (+ a static copy of the page for docs/ui-references/tools/layout-check.cjs).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const prereqs=require('./helpers/line-relief-prereqs.cjs');
const SHOTS=process.env.SHOTS||'';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const [width,height] of (SHOTS?[[1440,900],[1024,800],[390,844]]:[[1280,900],[390,844]])){
  const O={};let C=null;
  const seed=async({db,as,id,cmd,snap,at})=>{await db.exec('reset role');await prereqs(db);
   await db.exec(fs.readFileSync('supabase/migrations/20261214170000_exceptional_discount_doctor_waiver.sql','utf8'));
   await db.query("insert into admins(id,role,active,name) values($1,'general_manager',true,'شروق (مدير عام)'),($2,'financial_manager',true,'محمود (مدير مالي)'),($3,'sono_doctor',true,'د. منى'),($4,'accountant',true,'محاسب')",[id(4),id(5),id(6),id(7)]);
   const pro=snap.providers[0];await db.query("update clinic_reception.providers set doctor_key='EMP-DOC' where id=$1",[pro.id]);await db.query("insert into clinic_people.people(admin_id,doctor_key) values($1,'EMP-DOC')",[id(6)]);
   C=(await db.query("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,service_scope,valid_from,valid_to,rate,status) values('EMP-DOC','د. منى','KSHF','2020-01-01','2030-12-31',40,'active') returning id")).rows[0].id;
   await as(1);await cmd('service',{code:'KSHF',name:'كشف استشاري',department:pro.department,price:1000,minutes:15,bom:[]});await cmd('service',{code:'SESS',name:'جلسة متابعة',department:pro.department,price:800,minutes:15,bom:[]});
   const ag=(await cmd('agreement',{provider_id:pro.id,service_code:'KSHF',rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-W'})).id;await cmd('agreement_review',{id:ag,approve:true}).catch(async()=>{await db.exec('reset role');await db.query("update clinic_reception.doctor_agreements set status='active' where id=$1",[ag]);await as(1);});
   await db.exec('reset role');await db.query("update clinic_reception.doctor_agreements set finance_contract_id=$1,status='active' where id=$2",[C,ag]);await as(1);
   const s=await (async()=>{await db.exec('reset role');return (await db.query("select id,code from clinic_reception.services where code in ('KSHF','SESS')")).rows;})();await as(1);const K=s.find(x=>x.code==='KSHF').id;
   const pats=snap.patients.map(p=>p.id);
   for(const [i,k] of [[0,'o1'],[1,'o2'],[2,'o3'],[3,'o4']]){const b=(await cmd('book',{patient_id:pats[i%pats.length],provider_id:pro.id,service_id:K,starts_at:at(String(1+i).padStart(2,'0')+':10'),payer_kind:'cash',source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
    const v=(await cmd('arrive',{id:b})).id;await db.exec('reset role');O[k]=(await db.query('select id from clinic_reception.orders where visit_id=$1',[v])).rows[0].id;O['v'+k]=v;await as(1);}
   // o4 = a line with another (normal) discount → blocked with its reason
   await db.exec('reset role');await db.query("update clinic_reception.orders set discount=10 where id=$1",[O.o4]);await as(1);};
  const h=await openBooking(browser,{role:'reception',width,height,dpr:1,seed});const {page,errors}=h,M='[data-lr]';
  if(!(await page.evaluate(()=>!!window.SSMPDLineRelief)))await page.addScriptTag({url:'/assets/js/reception/reception-line-relief.js'});
  const who=async(n,role)=>{await h.as(n);await page.evaluate(([id,role])=>{window.SSMPDAuth.currentAdmin={id,role,name:'x'};window.SSMPDRoles.hasRole=(a,r)=>r===role;window.SSMPDRoles.hasAnyRole=(a,l)=>l.indexOf(role)>=0;window.SSMPDRoles.rolesOf=()=>[role];},[h.id(n),role]);};
  const toasts=async()=>page.evaluate(()=>window.__lrToasts||[]);
  await page.evaluate(()=>{window.__lrToasts=[];const o=window.SSMPDToast;window.SSMPDToast={show:(m,k)=>{window.__lrToasts.push([m,k]);if(o&&o.show)try{o.show(m,k);}catch(_){}}};});
  const lastToast=async()=>{const t=await toasts();return t.length?t[t.length-1][0]:'';};
  const db=async(q,v)=>{await h.db.exec('reset role');const r=(await h.db.query(q,v)).rows;return r;};
  const rel=async(o,k)=>(await db("select * from clinic_reception.line_reliefs where order_id=$1 and kind=$2 order by created_at desc limit 1",[o,k]))[0];
  const reopen=async(tab)=>{await page.evaluate(t=>window.SSMPDLineRelief.open(t),tab);await page.waitForSelector(M+' [data-lr-body] '+(tab==='pending'?'.lr-list, '+M+' .lr-muted':'[data-lr-q], '+M+' .lr-form, '+M+' .lr-muted'));};
  const waitTxt=async(sel,re)=>page.waitForFunction(([s,r])=>{const e=document.querySelector(s);return e&&new RegExp(r).test(e.textContent);},[sel,re.source]);
  // ================= reception =================
  await page.evaluate(()=>window.SSMPDReceptionDrawer.want());const go=page.locator('[data-rd-go="relief"]');assert.match(await go.textContent(),/خصم استثنائي أو تنازل طبيب/);await go.click();
  await page.waitForSelector(M+' [data-lr-q]');assert.equal(await page.locator(M+' [data-lr-close]').count(),1,'✕ present');
  assert.deepEqual(await page.locator(M+' [data-lr-tab]').evaluateAll(b=>b.map(x=>x.getAttribute('data-lr-tab'))),['lines','pending'],'reception: no terms / statement tabs');
  assert.equal(await page.locator(M+' [data-lr-line]').count(),4,'every open-visit line listed');
  // the blocked line: no buttons, its reason
  const l4=page.locator(M+' [data-lr-line="'+O.o4+'"]');assert.equal(await l4.locator('[data-lr-disc],[data-lr-waive]').count(),0);assert.match(await l4.textContent(),/خصم تاني/);
  for(const k of ['o1','o2','o3']){assert.equal(await page.locator(M+' [data-lr-disc="'+O[k]+'"]').count(),1,'permanent «خصم استثنائي» on '+k);assert.equal(await page.locator(M+' [data-lr-waive="'+O[k]+'"]').count(),1,'permanent «تنازل الطبيب» on '+k);}
  assert.doesNotMatch(await page.locator(M).textContent(),/نصيب الدكتور تقريباً/,'reception: no doctor share');
  // search (rule 12) — type part of the service / a file number
  const fileNo=await page.locator(M+' [data-lr-line="'+O.o2+'"] .lr-ltr').first().textContent();
  await page.fill(M+' [data-lr-q]',fileNo.trim());assert.equal(await page.locator(M+' [data-lr-line]:not([hidden])').count()>=1,true);assert.equal(await page.locator(M+' [data-lr-line="'+O.o2+'"]').isVisible(),true);
  await page.fill(M+' [data-lr-q]','لا يوجد كده');assert.equal(await page.locator(M+' [data-lr-line]:not([hidden])').count(),0);await page.fill(M+' [data-lr-q]','');
  // «خصم استثنائي» 45% on o1
  await page.locator(M+' [data-lr-disc="'+O.o1+'"]').click();await page.waitForSelector(M+' [data-lr-form="discount"]');
  await page.locator(M+' [data-lr-back]').click();assert.equal(await page.locator(M+' [data-lr-form]').count(),0,'«رجوع» closes the form');
  await page.locator(M+' [data-lr-disc="'+O.o1+'"]').click();await page.fill(M+' [data-lr-form] input[name=percent]','45');await page.fill(M+' [data-lr-form] input[name=reason]','حالة إنسانية — قريب موظف');
  assert.match(await page.locator(M+' [data-lr-sum]').textContent(),/450.*550.*المدير العام أو المالي/);
  if(SHOTS){await page.screenshot({path:SHOTS+'/lines-form-'+width+'.png'});fs.writeFileSync(SHOTS+'/lines-form-'+width+'.html',await snapshotHtml(page));}
  await page.locator(M+' [data-lr-send]').click();await page.waitForSelector(M+' [data-lr-line="'+O.o1+'"] .lr-chip');
  let r=await rel(O.o1,'discount');assert.equal(r.status,'pending');assert.equal(+r.percent,45);assert.equal(r.band,'manager');
  assert.equal(await page.locator(M+' [data-lr-disc="'+O.o1+'"]').count(),0,'no second request button');
  // «تنازل الطبيب» on o1 and o2
  for(const k of ['o1','o2']){await page.locator(M+' [data-lr-waive="'+O[k]+'"]').click();await page.fill(M+' [data-lr-form="waiver"] input[name=reason]','الدكتور متنازل — قريبه');await page.locator(M+' [data-lr-send]').click();
   await page.waitForFunction(o=>!document.querySelector('[data-lr] [data-lr-waive="'+o+'"]'),O[k]);assert.equal((await rel(O[k],'waiver')).status,'pending');}
  // 60% on o2 (super admin band), 40% on o3 (to be rejected), 35% on o3? no — o3 gets one request, then a withdrawn one on … o3 after reject
  for(const [k,p] of [['o2','60'],['o3','40']]){await page.locator(M+' [data-lr-disc="'+O[k]+'"]').click();await page.fill(M+' [data-lr-form] input[name=percent]',p);await page.fill(M+' [data-lr-form] input[name=reason]','طلب خصم استثنائي تجربة');
   await page.locator(M+' [data-lr-send]').click();await page.waitForFunction(o=>!document.querySelector('[data-lr] [data-lr-disc="'+o+'"]'),O[k]);}
  assert.equal((await rel(O.o2,'discount')).band,'owner');
  // reception «مستني قرار»: own requests with «اسحب الطلب», no decision buttons
  await page.locator(M+' [data-lr-tab="pending"]').click();await page.waitForSelector(M+' [data-lr-cancel]');assert.equal(await page.locator(M+' [data-lr-ok],'+M+' [data-lr-no]').count(),0,'reception decides nothing');
  // ================= financial manager =================
  await who(5,'financial_manager');await reopen('pending');
  const d1=(await rel(O.o1,'discount')).id,d2=(await rel(O.o2,'discount')).id,d3=(await rel(O.o3,'discount')).id;
  assert.equal(await page.locator(M+' [data-lr-ok="'+d1+'"]').count(),1);assert.equal(await page.locator(M+' [data-lr-ok="'+d2+'"]').count(),0,'FM: no «موافقة» above 50%');
  await page.locator(M+' [data-lr-ok="'+d1+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-ok="'+i+'"]'),d1);
  assert.equal((await rel(O.o1,'discount')).status,'approved');assert.equal(+(await db('select discount from clinic_reception.orders where id=$1',[O.o1]))[0].discount,45);
  // ================= super admin =================
  await who(1,'super_admin');await reopen('pending');
  await page.locator(M+' [data-lr-ok="'+d2+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-ok="'+i+'"]'),d2);assert.equal((await rel(O.o2,'discount')).status,'approved');
  const w2=(await rel(O.o2,'waiver')).id;assert.equal(await page.locator(M+' [data-lr-ref="'+w2+'"]').count(),1,'SA: reference box on a waiver');
  if(SHOTS){await page.screenshot({path:SHOTS+'/pending-'+width+'.png'});fs.writeFileSync(SHOTS+'/pending-'+width+'.html',await snapshotHtml(page));}
  await page.locator(M+' [data-lr-ok="'+w2+'"]').click();assert.match(await lastToast(),/مرجع تأكيد الدكتور/);assert.equal((await rel(O.o2,'waiver')).status,'pending','refused without a reference');
  await page.fill(M+' [data-lr-ref="'+w2+'"]','مكالمة مع الدكتور 10:30');await page.locator(M+' [data-lr-ok="'+w2+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-ok="'+i+'"]'),w2);
  r=await rel(O.o2,'waiver');assert.equal(r.status,'approved');assert.equal(r.confirm_mode,'recorded');assert.equal(+r.percent,16,'o2: 40% of the 40% net');
  // ================= the doctor (his own account) =================
  await who(6,'sono_doctor');await page.evaluate(()=>window.SSMPDLineRelief.close());await page.evaluate(()=>window.SSMPDLineRelief.refresh());
  await page.waitForSelector('[data-lr-strip]');assert.match(await page.locator('[data-lr-strip]').textContent(),/1.*مستني قرارك/);
  await page.locator('[data-lr-strip-open]').click();await page.waitForSelector(M+' [data-lr-ok]');
  const w1=(await rel(O.o1,'waiver')).id;assert.match(await page.locator(M+' [data-lr-ok="'+w1+'"]').textContent(),/أكّد التنازل/);
  await page.locator(M+' [data-lr-ok="'+w1+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-ok="'+i+'"]'),w1);
  r=await rel(O.o1,'waiver');assert.equal(r.status,'approved');assert.equal(r.confirm_mode,'doctor');assert.equal(+(await db('select discount from clinic_reception.orders where id=$1',[O.o1]))[0].discount,67);
  assert.equal(+(await db('select clinic_reception.fee_rate($1,$2,40) r',[O.o1,C]))[0].r,0,'fee 0 after the doctor confirms');
  await page.locator(M+' [data-lr-close]').click();assert.equal(await page.locator(M).count(),0,'✕ closes');
  await page.evaluate(()=>window.SSMPDLineRelief.refresh());await page.waitForFunction(()=>!document.querySelector('[data-lr-strip]'));
  // ================= general manager: reject (reason required) =================
  await who(4,'general_manager');await reopen('pending');
  await page.locator(M+' [data-lr-no="'+d3+'"]').click();assert.match(await lastToast(),/سبب الرفض/);assert.equal((await rel(O.o3,'discount')).status,'pending');
  await page.fill(M+' [data-lr-note="'+d3+'"]','مش مقنع');await page.locator(M+' [data-lr-no="'+d3+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-no="'+i+'"]'),d3);
  assert.equal((await rel(O.o3,'discount')).status,'rejected');
  // ================= reception: withdraw =================
  await who(3,'reception');await reopen('lines');await page.locator(M+' [data-lr-disc="'+O.o3+'"]').click();await page.fill(M+' [data-lr-form] input[name=percent]','35');await page.fill(M+' [data-lr-form] input[name=reason]','طلب هيتسحب تجربة');
  await page.locator(M+' [data-lr-send]').click();await page.waitForFunction(o=>!document.querySelector('[data-lr] [data-lr-disc="'+o+'"]'),O.o3);
  const d4=(await rel(O.o3,'discount')).id;await page.locator(M+' [data-lr-tab="pending"]').click();await page.waitForSelector(M+' [data-lr-cancel="'+d4+'"]');
  await page.locator(M+' [data-lr-cancel="'+d4+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-cancel="'+i+'"]'),d4);assert.equal((await rel(O.o3,'discount')).status,'cancelled');
  await page.keyboard.press('Escape');assert.equal(await page.locator(M).count(),0,'Esc closes');
  // ================= accountant: terms =================
  await who(7,'accountant');await reopen('terms');await page.locator(M+' [data-lr-tab="terms"]').click();await page.waitForSelector(M+' [data-lr-tform]');
  assert.equal(await page.locator(M+' [data-lr-tend]').count(),0,'accountant cannot end');
  for(const code of ['SESS','KSHF']){await page.selectOption(M+' [data-lr-tform] select[name=contract_id]',C);await page.selectOption(M+' [data-lr-tform] select[name=service_code]',code);
   await page.fill(M+' [data-lr-tform] input[name=reason]','الدكتور شريك — الخدمة دي من غير أتعاب');await page.locator(M+' [data-lr-tsend]').click();
   await page.waitForFunction(c=>[...document.querySelectorAll('[data-lr] .lr-line')].some(l=>l.textContent.indexOf(c)>=0),code==='SESS'?'جلسة متابعة':'كشف استشاري');}
  const T=async code=>(await db("select * from clinic_finance.doctor_fee_waiver_terms where service_code=$1 order by created_at desc limit 1",[code]))[0];
  assert.equal((await T('SESS')).status,'pending');
  await page.locator(M+' [data-lr-tab="pending"]').click();const tK=(await T('KSHF')).id;await page.waitForSelector(M+' [data-lr-tcancel="'+tK+'"]');assert.equal(await page.locator(M+' [data-lr-tok]').count(),0,'accountant approves nothing');
  await page.locator(M+' [data-lr-tcancel="'+tK+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-tcancel="'+i+'"]'),tK);assert.equal((await T('KSHF')).status,'cancelled');
  await page.locator(M+' [data-lr-tab="terms"]').click();await page.waitForSelector(M+' [data-lr-tform]');await page.selectOption(M+' [data-lr-tform] select[name=contract_id]',C);await page.selectOption(M+' [data-lr-tform] select[name=service_code]','KSHF');
  await page.fill(M+' [data-lr-tform] input[name=reason]','طلب هيترفض تجربة');await page.locator(M+' [data-lr-tsend]').click();await page.waitForFunction(()=>document.querySelectorAll('[data-lr] .lr-line').length>=3);
  // ================= general manager: approve / reject / end =================
  await who(4,'general_manager');await reopen('pending');const tS=(await T('SESS')).id,tK2=(await T('KSHF')).id;
  await page.locator(M+' [data-lr-tok="'+tS+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-tok="'+i+'"]'),tS);assert.equal((await T('SESS')).status,'active');
  await page.locator(M+' [data-lr-tno="'+tK2+'"]').click();assert.match(await lastToast(),/سبب الرفض/);await page.fill(M+' [data-lr-tnote="'+tK2+'"]','مش متفق عليه');await page.locator(M+' [data-lr-tno="'+tK2+'"]').click();
  await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-tno="'+i+'"]'),tK2);assert.equal((await T('KSHF')).status,'rejected');
  await page.locator(M+' [data-lr-tab="terms"]').click();await page.waitForSelector(M+' [data-lr-tend="'+tS+'"]');await page.locator(M+' [data-lr-tend="'+tS+'"]').click();assert.match(await lastToast(),/سبب الإنهاء/);
  await page.fill(M+' [data-lr-enote="'+tS+'"]','العقد اتغير');await page.locator(M+' [data-lr-tend="'+tS+'"]').click();await page.waitForFunction(i=>!document.querySelector('[data-lr] [data-lr-tend="'+i+'"]'),tS);assert.equal((await T('SESS')).status,'ended');
  await page.locator(M+' [data-lr-close]').click();
  // ================= financial manager: «كشف التنازلات» =================
  await who(5,'financial_manager');await reopen('lines');await page.locator(M+' [data-lr-tab="waived"]').click();await page.waitForSelector(M+' [data-lr-wform]');await page.locator(M+' [data-lr-wgo]').click();
  await page.waitForSelector(M+' .lr-t tbody tr');const tb=await page.locator(M+' .lr-t').textContent();assert.match(tb,/تنازل عن أتعاب الخدمة دي/);assert.equal(await page.locator(M+' .lr-t tbody tr').count(),2);
  assert.doesNotMatch(await page.locator(M).textContent(),/[٠-٩]/,'digits 0-9');
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth>window.innerWidth),false,'no horizontal overflow');
  if(SHOTS){await page.screenshot({path:SHOTS+'/statement-'+width+'.png'});fs.writeFileSync(SHOTS+'/statement-'+width+'.html',await snapshotHtml(page));}
  await page.locator(M+' [data-lr-close]').click();assert.equal(await page.locator(M).count(),0);
  // ================= the invoice shows the two parts =================
  const inv=await page.evaluate(()=>window.SSMPDPatientInvoicePrint.documentHtml({invoice_no:'INV-1',patient:{name:'مريض',file_no:'F1',phone:''},service_date:new Date().toISOString(),lines:[{no:1,service:'كشف',doctor:'د. منى',price:1000,discount:670,net:330}],totals:{net:330,paid:330,due:0},payments:[],printed_at:new Date().toISOString(),printed_by:'x',relief:{centre:450,waiver:220}}));
  assert.match(inv,/منه: خصم استثنائي من المركز/);assert.match(inv,/منه: تنازل الطبيب عن أتعابه/);assert.match(inv,/450/);assert.match(inv,/220/);
  await who(3,'reception');const vs=await page.evaluate(v=>window.SSMPDDb.client.rpc('clinic_reception_line_relief',{p_workspace:window.SSMPDReception.workspace(),p_action:'visit_split',p_payload:{visit_id:v},p_token:null}),O.vo1);
  assert.equal(+vs.data.centre,450);assert.equal(+vs.data.waiver,220);
  // the strip ✕ hides it
  await who(1,'super_admin');await reopen('lines');await page.locator(M+' [data-lr-disc="'+O.o3+'"]').count();await page.locator(M+' [data-lr-close]').click();
  await who(3,'reception');await page.evaluate(()=>window.SSMPDLineRelief.open('lines'));await page.waitForSelector(M+' [data-lr-disc="'+O.o3+'"]');await page.locator(M+' [data-lr-disc="'+O.o3+'"]').click();
  await page.fill(M+' [data-lr-form] input[name=percent]','70');await page.fill(M+' [data-lr-form] input[name=reason]','فوق خمسين للسوبر أدمن');await page.locator(M+' [data-lr-send]').click();await page.waitForFunction(o=>!document.querySelector('[data-lr] [data-lr-disc="'+o+'"]'),O.o3);await page.locator(M+' [data-lr-close]').click();
  await who(1,'super_admin');await page.evaluate(()=>window.SSMPDLineRelief.refresh());await page.waitForSelector('[data-lr-strip]');
  if(SHOTS){await page.screenshot({path:SHOTS+'/strip-'+width+'.png'});}
  await page.locator('[data-lr-strip-x]').click();assert.equal(await page.locator('[data-lr-strip]').count(),0,'strip ✕ hides');
  assert.deepEqual(errors,[],'no page errors');await page.close();}
 console.log('PASS «خصم استثنائي + تنازل الطبيب» (live, in-shell, real roles): reception requests (permanent buttons, search, رجوع, withdraw), FM approves ≤50 (no button >50), SA approves >50 + records the doctor confirmation (reference required), the doctor confirms from the strip, GM rejects (reason) + term approve / reject / end, accountant term requests + withdraw, FM statement (fee 0 + flag), invoice split, ✕ / Esc / strip ✕, no overflow, digits 0-9');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
// a static copy of the page (styles inlined) for docs/ui-references/tools/layout-check.cjs
async function snapshotHtml(page){return page.evaluate(async()=>{let css='';for(const s of document.styleSheets){try{css+=[...s.cssRules].map(r=>r.cssText).join('\n');}catch(_){}}
 const c=document.documentElement.cloneNode(true);c.querySelectorAll('script,link[rel=stylesheet],style').forEach(e=>e.remove());const st=document.createElement('style');st.textContent=css;c.querySelector('head').appendChild(st);
 return '<!doctype html>'+c.outerHTML.replace(/url\((["']?)\/assets\//g,'url($1'+location.origin+'/assets/');});}
