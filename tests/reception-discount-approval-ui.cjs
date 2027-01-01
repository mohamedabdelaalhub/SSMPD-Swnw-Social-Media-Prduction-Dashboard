// 20261228140000 — reception discount of 31–50 % asked from the booking (owner 2026-12-29). A real browser on the real «حجز موعد» with every reception file, the
// real server functions on PGlite (the whole discount chain + this migration), a live space; every button pressed AS ITS ROLE, the result read from the database:
//   reception — «خصم خاص» 40 % → what is saved now and what the approval changes, a short reason and 55 % stopped, the review step, «سجّل الحجز» → booked with no
//     discount + one request; «طريقة الدفع / الخصم» of that booking shows the request, no second discount, «سحب الطلب»; 30 % stays as it was;
//   the direct manager (a reception account, no other role) — the orange bar → one line with service, both prices, percent, reason and who asked → «اعتماد»;
//   the financial manager — «رفض» needs a reason; reception — sees «تمت الموافقة», the arrival takes the discount off the line.
// No sideways scroll at 390, Latin digits. SHOTS=dir writes the pictures. Invented people and figures only.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs'),{prereq}=require('./helpers/discount-approval-db.cjs');
const SHOTS=process.env.SHOTS||'',MIG=fs.readFileSync('supabase/migrations/20261228140000_reception_discount_approval.sql','utf8');
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const width of [1280,390]){
  const seed=async({db,as,id,cmd,snap,w})=>{await as(1);const dept=snap.providers[0].department,S={};
   for(const [c,n,p] of [['KSHF','كشف تجريبي',1000],['LABX','تحليل تجريبي',300],['OFFR','جلسة بسعر عرض',600]])S[c]=(await cmd('service',{code:c,name:n,department:dept,price:p,minutes:15,bom:[]})).id;
   await prereq(db,{LAB:S.LABX,OFF:S.OFFR});await db.exec('reset role');
   await db.query("insert into admins(id,role,name) values($1,'reception','المدير المباشر'),($2,'financial_manager','المدير المالي')",[id(4),id(5)]);
   await db.query("insert into clinic_people.people(id,code,full_name,admin_id) values($1,'E1','المدير المباشر',$2)",[id(91),id(4)]);await db.query("insert into clinic_people.people(code,full_name,admin_id,manager_id) values('E2','موظف الاستقبال',$1,$2)",[id(3),id(91)]);
   await db.query("update clinic_reception.patients set name='مريض تجريبي '||right(file_no,1)");await db.exec(MIG);
   await db.exec("create or replace function public.clinic_reception_home_visit_notes(p_workspace uuid) returns jsonb language sql as $$select '{}'::jsonb$$");await as(1);};
  const h=await openBooking(browser,{width,height:width<500?844:900,dpr:SHOTS?2:1,seed}),{page,errors,db,as,id}=h,M='.rx-modal';
  const shot=async n=>{if(SHOTS)await page.screenshot({path:SHOTS+'/'+n+'-'+width+'.png'});};
  const q=async(s,v)=>{await db.exec('reset role');const r=(await db.query(s,v)).rows;await as(cur);return r;};let cur=3;
  const flat=async()=>assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1&&![...document.querySelectorAll('.rx-modal,.rx-modal .modal,[data-rbd],[data-rbd-live]')].some(e=>e.scrollWidth>e.clientWidth+1)),'no sideways scroll');
  const settle=()=>page.waitForTimeout(250);
  // ---------- the ask
  await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw]`);
  const pq=page.locator(`${M} label:has(select[name=patient_id]) input[role=combobox]`);await pq.click();await pq.fill('تجريبي');await page.locator(`${M} label:has(select[name=patient_id]) li[role=option]`).first().click();
  await page.locator(`${M} [data-rx-src-pick="phone"]`).click();const next=()=>page.locator(`${M} [data-bw-next]`).click();await next();
  await page.locator(`${M} label.rpk-opt:has(input[value="cash"])`).click();await next();
  const pickSvc=async t=>{const sq=page.locator(`${M} #rx-svc-q`);await sq.click();await sq.fill(t);await page.locator(`${M} #rx-svc-list [role=option]`).first().click();};await pickSvc('كشف تجريبي');
  await page.locator(`${M} [data-bw-doc]`).first().click();await page.locator(`${M} [data-bw-prev]`).click();
  await page.locator(`${M} [data-bw-disc-v="special"]`).click();const pct=page.locator(`${M} input[name=discount_percent]`),why=page.locator(`${M} input[name=discount_reason]`),ask=page.locator(`${M} [data-rbd-ask]`);
  await pct.fill('30');assert.equal(await ask.isVisible(),false);assert.match(await page.locator(`${M} [data-rbd-sum]`).textContent(),/المريض يدفع.*700/,'30 % as it was');
  await pct.fill('55');assert.match(await page.locator(`${M} [data-rbd-warn]`).textContent(),/أقصى نسبة يمكن طلبها من الحجز 50%/);assert.equal(await ask.isVisible(),false);await next();assert.equal(await page.locator(`${M} [data-bw-pane="2"]`).isVisible(),true,'55 % stops');
  await pct.fill('40');await why.fill('لا');await next();assert.equal(await page.locator(`${M} [data-bw-pane="2"]`).isVisible(),true,'a short reason stops');
  await why.fill('حالة إنسانية');const text=(await ask.textContent()).replace(/\s+/g,' ');assert.match(text,/يحتاج إلى موافقة.*بالسعر الأصلي 1,000 ج.م.*طلب خصم 40%.*يدفع المريض 600 ج.م/);assert.equal(await page.locator(`${M} [data-rbd-sum]`).isVisible(),false,'the reduced price is never shown as decided');
  await ask.scrollIntoViewIfNeeded();await settle();await flat();await shot('1-ask');
  await next();await page.waitForFunction(()=>[...document.querySelectorAll('.rx-modal select[name=starts_at] option')].some(o=>o.value&&o.value!=='__custom__'));
  await page.locator(`${M} select[name=starts_at]`).evaluate(x=>{x.value=[...x.options].find(o=>o.value&&o.value!=='__custom__').value;x.dispatchEvent(new Event('change',{bubbles:true}));});
  await next();assert.match((await page.locator(`${M} [data-bw-review]`).textContent()).replace(/\s+/g,' '),/يُحفظ الحجز الآن بالسعر الأصلي 1,000/);await settle();await flat();await page.locator(`${M} [data-bw-review] .bw-money`).scrollIntoViewIfNeeded();await shot('2-review');
  await page.locator(`${M} button[type=submit]`).click();await page.waitForSelector(M,{state:'detached',timeout:10000}).catch(async e=>{console.log((await page.locator(M).textContent()).slice(-500),errors);throw e;});
  let ap=(await q("select a.*,s.code from clinic_reception.appointments a join clinic_reception.services s on s.id=a.service_id order by a.created_at desc limit 1"))[0],rel=(await q('select * from clinic_reception.line_reliefs where appointment_id=$1',[ap.id]));
  assert.deepEqual([ap.code,ap.status,ap.discount_kind,rel.length,rel[0].status,+rel[0].percent,rel[0].reason],['KSHF','booked',null,1,'pending',40,'حالة إنسانية']);
  // ---------- the booking's own window
  const openPay=async()=>{await page.evaluate(()=>{document.querySelectorAll('.rx-modal').forEach(x=>x.remove());return window.SSMPDReception.render(document.querySelector('#root'));});await settle();const sk=page.locator('[data-guide-skip]');if(await sk.count()&&await sk.first().isVisible())await sk.first().click();
   const sec=page.locator('[data-rx-section="appointments"]');if(await sec.count()&&await sec.isVisible())await sec.click();const card=page.locator(`[data-tl-card="${ap.id}"]`);await page.locator(`[data-tl-open="${ap.id}"]`).waitFor();if(await card.isHidden())await page.locator(`[data-tl-open="${ap.id}"]`).click();await card.waitFor();
   if(!(await card.locator('details.rx-tl-more').evaluate(d=>d.open)))await card.locator('.rx-tl-more summary').click();await card.locator('button',{hasText:'طريقة الدفع / الخصم'}).click();await page.waitForSelector(`${M} [data-rbd-live]:not([hidden])`);};
  await openPay();let live=(await page.locator(`${M} [data-rbd-live]`).textContent()).replace(/\s+/g,' ');assert.match(live,/طلب خصم 40%.*في انتظار الموافقة.*قبل الخصم 1,000.*بعد الخصم 600.*حالة إنسانية/);assert.equal(await page.locator(`${M} [data-rbd]`).isVisible(),false,'no second discount beside it');await settle();await flat();await shot('3-waiting');
  // ---------- the approver
  const who=async(n,role,name)=>{cur=n;await as(n);await page.evaluate(([i,role,name])=>{if(window.SSMPDApprovalsBanner)window.SSMPDApprovalsBanner.close();document.querySelectorAll('.rx-modal').forEach(x=>x.remove());window.SSMPDAuth.currentAdmin={id:i,role,name};window.SSMPDRoles.rolesOf=()=>[role];window.SSMPDRoles.hasRole=(a,r)=>r===role;window.SSMPDRoles.hasAnyRole=(a,l)=>l.indexOf(role)>=0;},[id(n),role,name]);};
  await who(4,'reception','المدير المباشر');await page.evaluate(()=>{if(!document.getElementById('tabs-bar')){const t=document.createElement('div');t.id='tabs-bar';document.body.prepend(t);}});
  // the server answers this account narrowly (it holds no finance role): a direct manager
  await db.exec('reset role');await db.exec("alter function clinic_finance.review_inbox_before_desk_discount() rename to t_full;create function clinic_finance.review_inbox_before_desk_discount() returns jsonb language sql stable security definer as $$select case when public.has_role('reception') then jsonb_build_object('visible',true,'narrow',true,'requests','[]'::jsonb,'shifts','[]'::jsonb,'handovers','[]'::jsonb,'open_shifts','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0)) else clinic_finance.t_full() end$$");await as(4);
  await page.evaluate(()=>{const o=window.SSMPDDb.client.rpc;window.SSMPDDb.client.rpc=(n,a)=>n==='clinic_review_inbox'?window.rxRpc('clinic_reception_t_inbox',{}).then(d=>({data:d,error:null}),e=>({data:null,error:{message:e.message}})):o(n,a);});
  await db.exec('reset role');await db.exec("create function public.clinic_reception_t_inbox() returns jsonb language sql stable as $$select public.clinic_review_inbox()$$;grant execute on function public.clinic_reception_t_inbox() to authenticated");await as(4);
  await page.addScriptTag({url:'/assets/js/today/today-review-inbox.js'});await page.addScriptTag({url:'/assets/js/approvals-banner.js'});
  await page.waitForSelector('[data-apb-open]',{timeout:15000});await page.locator('[data-apb-open]').click();const row=page.locator(`[data-apb-modal] [data-tri-item="line_relief:${rel[0].id}"]`);await row.waitFor();
  const line=(await row.textContent()).replace(/\s+/g,' ');assert.match(line,/خصم استثنائي 40%.*كشف تجريبي.*قبل الخصم 1,000، بعده 600.*حجز يوم.*«حالة إنسانية».*نهى \(استقبال\)/);await settle();await shot('4-approver');
  assert(await page.evaluate(()=>[...document.querySelectorAll('[data-apb-modal] *')].every(e=>e.getBoundingClientRect().right<=innerWidth+1&&e.getBoundingClientRect().left>=-1)),'the approver card fits');
  await row.locator('[data-tri-do="approve"]').click();await page.waitForSelector('[data-tri-form]');await page.locator('[data-tri-form] [name=note]').fill('موافق');await shot('5-approve');await page.locator('[data-tri-form] button[type=submit]').click();
  await page.waitForFunction(k=>!document.querySelector('[data-apb-modal] [data-tri-item="'+k+'"]'),'line_relief:'+rel[0].id);
  rel=await q('select * from clinic_reception.line_reliefs where appointment_id=$1',[ap.id]);assert.equal(rel[0].status,'approved');assert.equal(rel[0].decided_by,id(4));
  // ---------- the result
  await who(3,'reception','نهى (استقبال)');await openPay();live=(await page.locator(`${M} [data-rbd-live]`).textContent()).replace(/\s+/g,' ');assert.match(live,/تمت الموافقة.*القرار: المدير المباشر.*يُطبَّق الخصم تلقائيًا عند تسجيل وصول المريض/);await settle();await flat();await shot('6-result');
  // withdraw, ask again (from the booking's window), the financial manager refuses with a reason
  await page.locator(`${M} [data-rbd-withdraw]`).click();await page.waitForSelector(`${M} [data-rbd]:not(.is-held)`);assert.equal(await page.locator(`${M} [data-rbd-live]`).isVisible(),false);
  if(!(await page.locator(`${M} [data-rbd-on]`).isChecked()))await page.locator(`${M} [data-rbd-on]`).check();await page.locator(`${M} label.rbd-chip:has(input[name="discount_kind"][value="special"])`).click();await pct.fill('50');await why.fill('طلب ثانٍ للتجربة');await page.locator(`${M} button.btn-primary`).last().click();
  for(let i=0;i<40&&(await q("select 1 from clinic_reception.line_reliefs where appointment_id=$1 and status='pending'",[ap.id])).length===0;i++)await page.waitForTimeout(100);
  const r2=(await q("select * from clinic_reception.line_reliefs where appointment_id=$1 and status='pending'",[ap.id]))[0];assert.equal(+r2.percent,50);
  await who(5,'financial_manager','المدير المالي');await page.waitForFunction(k=>{window.SSMPDReviewInbox.load(true);return window.SSMPDReviewInbox.requests().some(x=>x.id===k);},r2.id,{polling:400});await page.waitForSelector('[data-apb-open]');await page.locator('[data-apb-open]').click();const row2=page.locator(`[data-apb-modal] [data-tri-item="line_relief:${r2.id}"]`);await row2.waitFor();
  await row2.locator('[data-tri-do="reject"]').click();await page.waitForSelector('[data-tri-form]');await page.locator('[data-tri-form] button[type=submit]').click();await settle();assert.equal((await q('select status from clinic_reception.line_reliefs where id=$1',[r2.id]))[0].status,'pending','«رفض» needs a reason');
  await page.locator('[data-tri-form] [name=note]').fill('النسبة مرتفعة');await page.locator('[data-tri-form] button[type=submit]').click();await page.waitForFunction(k=>!document.querySelector('[data-apb-modal] [data-tri-item="'+k+'"]'),'line_relief:'+r2.id);
  await who(3,'reception','نهى (استقبال)');await openPay();live=(await page.locator(`${M} [data-rbd-live]`).textContent()).replace(/\s+/g,' ');assert.match(live,/طلب خصم 50%.*لم تتم الموافقة.*النسبة مرتفعة/);assert.equal(await page.locator(`${M} [data-rbd]`).isVisible(),true,'a refused request leaves the discount open');await settle();await shot('7-refused');
  assert.equal((await q("select count(*)::int n from public.request_decision_notices where recipient_admin_id=$1",[id(3)]))[0].n,2,'the asker is told twice');
  assert(!/[٠-٩]/.test(live));assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS reception discount approval (UI)');}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
