// «طريقة الدفع» with entity kinds (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»), on the real booking wizard and the real server functions
// (PGlite) in a LIVE workspace, signed in as a RECEPTION member (rule 9), at 1440 and 390. Clicked: the 4 choices + باكج, the entity search
// (rule 12, also by its other name), the card chips, the 3 ways, «إزاي؟», «مش في القايمة؟» / «الموافقة لسه ما وصلتش» and back, «سجّل الحجز»,
// «استكمل لاحقاً» + «كمّل», ⋯ «طريقة الدفع / الخصم» on a booked and an arrived card.
// SHOTS=<dir> writes screenshots.
const fs=require('fs'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs'),{prereq,mig}=require('./helpers/entity-kinds-db.cjs');
const SHOTS=process.env.SHOTS;
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 for(const width of [1440,390]){const mobile=width<500,X={};
  const seed=async({db,cmd,snap,today})=>{
   X.cons=snap.services.find(s=>s.code==='CONSULT').id;X.provider=snap.providers[0].id;[X.p1,X.p2]=snap.patients.map(p=>p.id);
   const LAB=(await cmd('service',{code:'LAB',name:'تحليل تجربة',department:'التحاليل',price:300,minutes:15,bom:[]})).id;await cmd('service',{code:'SES',name:'جلسة تجربة',department:'الجلدية والتجميل',price:800,minutes:15,bom:[]});
   await prereq(db,{payerKind:false,LAB});await db.exec(mig('20261222100000_entity_kinds'));
   await db.query("update clinic_reception.services set price=500,name='كشف تجربة' where id=$1",[X.cons]);
   const addD=n=>new Date(Date.parse(today)+n*86400000).toISOString().slice(0,10),one=async(q,a)=>(await db.query(q,a)).rows[0].id;
   X.until=addD(40);
   const ent=(n,t,k,al=[],m=null)=>one("insert into public.contracting_entities(name,entity_type,category,entity_kind,entity_aliases,reception_default_mode) values($1,$2,'cash',$3,$4,$5) returning id",[n,t,k,al,m]);
   const term=(e,sc,p)=>db.query("insert into clinic_reception.entity_discount_terms(entity_id,scope,percent,valid_from,status) values($1,$2,$3,$4,'active')",[e,sc,p,addD(-5)]);
   X.club=await ent('نادي تجربة','club','direct_discount');await term(X.club,'all',30);
   X.nur=await ent('حضانة تجربة','nursery','direct_discount',['بيبي تجربة']);await term(X.nur,'all',40);
   for(let i=1;i<=9;i++)await term(await ent('نقابة تجربة '+i,'union','direct_discount'),'all',30);
   X.off=await ent('حضانة واقفة تجربة','nursery','direct_discount');
   X.card=await ent('كارت تجربة','other','discount_card');await term(X.card,'all',25);X.card2=await ent('كارت تاني تجربة','other','discount_card');await term(X.card2,'all',20);
   X.amis=await ent('نقابة لائحة تجربة','union','contracted',[],'entity_cash');await term(X.amis,'consultation',50);await term(X.amis,'other',30);
   X.ins=await ent('شركة تأمين تجربة','other','contracted');
   for(const e of [X.amis,X.ins])await db.query("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2)",[e,addD(-5)]);
  };
  const h=await openBooking(browser,{width,height:mobile?844:1000,dpr:SHOTS?2:1,seed}),{page,errors,rpc,w,today,cmd,db,as,calls}=h;
  await page.addScriptTag({url:'/assets/js/lazy-load.js'});
  // late in the evening the booked slot is the last row of the page and the floating assistant button (not under test) lies on it
  await page.addStyleTag({content:'.rxa-fab{display:none!important}'});
  await page.evaluate(()=>{window.__help=[];window.SSMPDDashboardHelp={open:i=>window.__help.push(i)};});
  const M='.rx-modal',$=s=>page.locator(M+' '+s),shot=async n=>{if(SHOTS)await $('[data-rpk]').screenshot({path:SHOTS+'/'+n+'-'+width+'.png'});};
  const S=()=>rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});
  const kind=t=>$(`[data-rpk] label.rpk-opt`).filter({hasText:t}).first(),next=()=>$('[data-bw-next]').click();
  const sumText=async()=>(await $('[data-rpk-xsum]').textContent()).replace(/\s+/g,' ');
  const noOverflow=async()=>{const o=await page.evaluate(()=>{const b=document.querySelector('.rx-modal [data-rpk]');return {w:b.scrollWidth-b.clientWidth,bad:[...b.querySelectorAll('button,input:not([type=radio]):not([type=hidden]),select,label.rpk-opt')].filter(e=>e.offsetParent&&!e.closest('.rpk-x-sr')).map(e=>e.getBoundingClientRect()).filter(r=>r.width&&(r.left<0||r.right>innerWidth+1)).length};});assert(o.w<=1&&!o.bad,'layout '+width+' '+JSON.stringify(o));};
  const pickEntity=async(q,idv)=>{const s=$('[data-x-e]');const box=$('.rpk-x [data-ss-q]').first();await box.waitFor();await box.fill(q);await page.waitForFunction(([m,v])=>{const s=document.querySelector(m+' [data-x-e]');return [...s.options].some(o=>o.value===v);},[M,idv]);await s.selectOption(idv);};
  const openStep2=async()=>{await page.locator('[data-rx-section="appointments"]').click();const b=page.locator('[data-rx-action="book"]').first();await b.waitFor();await b.click();await page.waitForSelector(M+' [data-bw]');
   await $('select[name=patient_id]').evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},X.p1);await $('[data-rx-src-pick="phone"]').click();await next();await $('[data-rpk] .rpk-seg4').waitFor();};
  const save=async()=>{await $('button[type=submit]').click();await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log(await page.evaluate(m=>{const f=document.querySelector(m+' form');return [...document.querySelectorAll(m+' [role=status],'+m+' [role=alert]')].map(x=>x.textContent).join('|')+' BAD '+[...f.elements].filter(x=>x.willValidate&&!x.checkValidity()).map(x=>x.name+':'+x.validationMessage).join(',');},M),errors,JSON.stringify(calls.slice(-3)));throw e;});};
  // ---------- the choices
  await openStep2();
  const tiles=(await $('[data-rpk] > .rpk-seg .rpk-opt').allTextContents()).map(t=>t.replace(/\s+/g,' '));
  assert.equal(tiles.length,5);assert.match(tiles[0],/كاش/);assert.match(tiles[1],/جهة تعاقد/);assert.match(tiles[2],/خصم مباشر/);assert.match(tiles[3],/كارت خصم/);assert.match(tiles[4],/باكج/);
  await noOverflow();
  // the older panels stay one tap away, and back
  await kind('خصم مباشر').click();assert.equal(await $('[data-x-e]').isVisible(),true);assert.equal(await $('[data-rpk-union]').isVisible(),false);
  await $('[data-x-old]').click();assert.equal(await $('[data-rpk-union]').isVisible(),true,'«مش في القايمة؟» → the older union panel');assert.equal(await $('[data-x-e]').isVisible(),false);await $('[data-x-old]').click();
  assert.equal(await $('[data-rpk-union]').isVisible(),false);
  await kind('جهة تعاقد').click();await $('[data-x-old]').click();assert.equal(await $('[data-rpk-pend]').isVisible(),true,'«الموافقة لسه ما وصلتش» kept');await $('[data-x-old]').click();
  // package tile still works, and a choice leaves it
  await $('[data-bw-pkg]').click();assert.equal(await $('select[name=package_id]').isVisible(),true);await kind('خصم مباشر').click();assert.equal(await $('[data-x-e]').isVisible(),true);
  // no explanation on the screen; «إزاي؟» opens the article of the choice
  assert.equal(await $('[data-rpk-x] p:visible').count(),0,'no paragraphs');await $('[data-x-how]').click();assert.deepEqual(await page.evaluate(()=>window.__help),['reception-direct-discount']);
  // ---------- direct: typed search by the entity's other name; no save without the card number
  await pickEntity('بيبي',X.nur);assert.match(await $('[data-x-e] option:checked').textContent(),/حضانة تجربة — 40٪ · حضانة/);
  await next();assert.equal(await $('[data-bw-pane="2"]').isVisible(),true,'card number required');
  await $('input[name=payer_member_no]').fill('C-55120');await $('input[name=payer_member_until]').fill(X.until);await $('input[name=payer_note]').fill('ابن العضو');
  // «استكمل لاحقاً» then «كمّل» brings it all back
  await $('[data-bw-later]').click();await page.waitForSelector(M,{state:'detached'});await page.locator('[data-bw-draft-go]').first().click();await page.waitForSelector(M+' [data-bw]');
  await page.waitForFunction(([m,v])=>{const s=document.querySelector(m+' [data-x-e]');return s&&s.value===v;},[M,X.nur],{timeout:8000});assert.equal(await $('input[name=payer_member_no]').inputValue(),'C-55120');
  if(!(await $('[data-bw-pane="2"]').isVisible()))await $('[data-bw-go="2"]').click();
  await next();await $('[data-bw-pane="3"]').waitFor();
  // step 3: the service, then the price on step 2 and in the review
  await $('select[name=service_id]').evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},X.cons);
  await page.waitForFunction(m=>!document.querySelector(m+' [data-rpk-xsum]').hidden,M);assert.match(await sumText(),/السعر500 ج\.مخصم 40٪ — حضانة تجربة− 200 ج\.مالمريض يدفع300 ج\.م/);
  const doc=$(`select[name=provider_id]`);await doc.evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},X.provider);
  await page.waitForFunction(m=>{const s=document.querySelector(m+' select[name=starts_at]');return s&&[...s.options].some(o=>o.value&&o.value!=='__custom__'&&!o.disabled);},M);
  await $('select[name=starts_at]').evaluate(s=>{s.value=[...s.options].filter(o=>o.value&&o.value!=='__custom__'&&!o.disabled).pop().value;s.dispatchEvent(new Event('change',{bubbles:true}));});
  await $('[data-bw-go="2"]').click();await shot('direct');await noOverflow();
  // ---------- card: chips instead of a list
  await kind('كارت خصم').click();assert.equal(await $('[data-x-chips] button').count(),2);await $('[data-x-pick="'+X.card+'"]').click();assert.match(await sumText(),/خصم 25٪ — كارت تجربة− 125 ج\.مالمريض يدفع375/);await $('input[name=payer_member_no]').fill('MC-1');await shot('card');await noOverflow();
  // ---------- contracted: AMIS opens on «كاش بخصم الجهة» 50 %, the coupon is for a consultation, the letter splits
  await kind('جهة تعاقد').click();await $('[data-x-pick="'+X.amis+'"]').click();assert.equal(await $('input[name=payer_mode][value=entity_cash]').isChecked(),true);assert.match(await sumText(),/خصم 50٪.*المريض يدفع250/);await $('input[name=payer_member_no]').fill('AM-1');await shot('entity-cash');
  await $('[data-x-pick="'+X.ins+'"]').click();assert.equal(await $('input[name=payer_mode][value=entity_cash]').isDisabled(),true,'no percent → the way is closed with its reason');
  await $('label.rpk-opt:has(input[value=letter])').click();
  assert.equal(await $('[data-x-claiml]').textContent(),'تحمل الجهة');assert.equal(await $('[data-x-claimh]').isVisible(),true);assert.match(await $('[data-x-claimh]').textContent(),/ورقة الجواب: «ما يتحمله المشروع»/);
  await $('input[name=payer_doc_no]').fill('AP-3115');await $('input[name=payer_valid_until]').fill(X.until);await $('input[name=payer_total]').fill('360');await $('input[name=payer_claim]').fill('400');
  assert.match(await $('[data-x-err]').textContent(),/تحمل الجهة أكبر من إجمالي الجواب/);await $('input[name=payer_claim]').fill('180');assert.match(await sumText(),/إجمالي الجواب360 ج\.معلى شركة تأمين تجربة180 ج\.مالمريض يدفع180/);await shot('letter');await noOverflow();
  await $('label.rpk-opt:has(input[value=coupon])').click();assert.equal(await $('[data-x-claiml]').textContent(),'قيمة الكوبون');assert.equal(await $('[data-x-claimh]').isVisible(),false,'the letter hint is not for a coupon');await $('input[name=payer_claim]').fill('10');assert.match(await sumText(),/الكشف500 ج\.معلى شركة تأمين تجربة10 ج\.مالمريض يدفع490/);await shot('coupon');
  await $('label.rpk-opt:has(input[value=letter])').click();await $('input[name=payer_claim]').fill('180');
  // save the letter booking through the review
  await next();await next();await $('[data-bw-pane="4"]').waitFor();const rv=(await $('[data-bw-review]').textContent()).replace(/\s+/g,' ');assert.match(rv,/جهة تعاقد/);assert.match(rv,/بجواب موافقة/);assert.match(rv,/AP-3115/);assert.match(rv,/تحمل الجهة ?180/,'the review uses the same name, without the hint');assert.match(rv,/المريض يدفع180/);
  await $('button[type=submit]').click();await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log(await $('').textContent().catch(()=>''),errors);throw e;});
  let s=await S(),a=s.appointments.find(x=>x.patient_id===X.p1&&x.payer_mode);assert.deepEqual([a.payer_kind,a.payer_mode,a.payer_entity_name,+a.payer_price,+a.payer_claim,a.payer_doc_until],['contract','letter','شركة تأمين تجربة',360,180,X.until]);
  // ---------- booked card ⋯ → opens on the letter → changed to the club
  const more=async i=>{const c=page.locator(`[data-tl-card="${i}"]`);if(await c.isHidden())await page.locator(`[data-tl-open="${i}"]`).click();await c.waitFor();const d=c.locator('details.rx-tl-more');if(!(await d.evaluate(x=>x.open)))await c.locator('.rx-tl-more summary').click();return c;};
  await (await more(a.id)).locator('[data-rx-action="booking-discount"]').click();await page.waitForFunction(m=>{const x=document.querySelector(m+' input[name=payer_total]');return x&&x.value==='360'&&!x.disabled;},M);
  assert.equal(await $('input[name=payer_claim]').inputValue(),'180');assert.equal(await $('input[name=payer_valid_until]').inputValue(),X.until);assert.equal(await $('[data-x-e]').inputValue(),X.ins);
  await kind('خصم مباشر').click();await pickEntity('نادي',X.club);await $('input[name=payer_member_no]').fill('K-1');assert.match(await sumText(),/المريض يدفع350/);await noOverflow();await shot('modal');
  await save();s=await S();a=s.appointments.find(x=>x.id===a.id);assert.deepEqual([a.payer_mode,a.discount_kind,+a.discount_percent,a.discount_org_name],['direct','entity',30,'نادي تجربة']);
  // ---------- an entity without an active percent: the reason, and no save
  await (await more(a.id)).locator('[data-rx-action="booking-discount"]').click();await page.waitForFunction(([m,v])=>{const x=document.querySelector(m+' [data-x-e]');return x&&x.value===v;},[M,X.club]);await pickEntity('واقفة',X.off);
  assert.match(await $('[data-x-err]').textContent(),/خصم حضانة واقفة تجربة مش متفعّل — كلّم الحسابات/);assert.equal(await $('[data-x-e]').evaluate(e=>e.checkValidity()),false);await $('.modal-close, [data-rx-cancel]').first().click();
  // ---------- arrived card ⋯ → the entity cash (50 %) before collecting
  const b2=(await cmd('book',{patient_id:X.p2,provider_id:X.provider,service_id:X.cons,starts_at:h.at('23:00'),payer_kind:'cash',same_day_ok:true})).id;await cmd('arrive',{id:b2});await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));
  await page.waitForSelector(`[data-tl-open="${b2}"]`,{state:'attached'});await (await more(b2)).locator('[data-rx-action="visit-discount"]').click();await $('[data-rpk] .rpk-seg4').waitFor();
  await kind('جهة تعاقد').click();await $('[data-x-pick="'+X.amis+'"]').click();await $('input[name=payer_member_no]').fill('AM-2');assert.match(await sumText(),/المريض يدفع250/);await save();
  s=await S();const v=s.visits.find(x=>x.appointment_id===b2),o=s.orders.find(x=>x.visit_id===v.id);assert.equal(+o.discount,50);
  const sent=calls.filter(c=>c.n==='clinic_reception_command'&&c.a.p_payload.payer_mode).map(c=>[c.a.p_action,c.a.p_payload.payer_mode]);assert.deepEqual(sent,[['book','letter'],['set_payer','direct'],['order_payer','entity_cash']]);
  assert(calls.filter(c=>c.a.p_payload).every(c=>!('payer_percent' in c.a.p_payload)));
  assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS entity payer UI (reception, live, 1440 + 390): 4 choices + package, search by another name, chips, 3 ways, refusals, draft and back, book / set_payer / order_payer, older panels one tap away');
}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
