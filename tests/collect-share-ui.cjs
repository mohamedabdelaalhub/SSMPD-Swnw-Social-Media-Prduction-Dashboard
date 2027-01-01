// «على المريض» / «على الجهة» on the collect screen (owner 2026-12-24 «ابني التلاتة», picture 2) — the real reception screen and the real server
// functions (PGlite, LIVE workspace) in Chromium at 390 and 1280. RECEPTION with a drawer, then the OWNER without one. Every button pressed:
// the visit card buttons, ✕, كاش / فيزا / إنستا باي, «تفاصيل أكتر», «حصّل X», «نفّذ», «تمام», «أيوه، ليها جواب» / «لأ، على المريض», the photo, «ضيف الخدمة».
// SHOTS=<dir> writes screenshots.
const fs=require('fs'),assert=require('node:assert/strict'),{randomUUID}=require('crypto'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs'),{prereq,mig}=require('./helpers/entity-kinds-db.cjs'),base=require('./helpers/collect-share-db.cjs');
const SHOTS=process.env.SHOTS;if(SHOTS)fs.mkdirSync(SHOTS,{recursive:true});
(async()=>{const browser=await chromium.launch({args:['--no-sandbox']});try{for(const [role,width] of [['reception',390],['super_admin',1280]]){
 const X={v:{}},owner=role!=='reception';
 const h=await openBooking(browser,{role,width,height:width<500?844:900,dpr:SHOTS?2:1,seed:async({db,rpc,as,id,cmd,w,today,snap})=>{
  const addD=n=>new Date(Date.parse(today)+n*864e5).toISOString().slice(0,10);X.until=addD(20);X.provider=snap.providers[0].id;;
  await db.exec('reset role');await db.exec("update clinic_reception.providers set department='الجلدية والتجميل'");await as(1);
  const svc=async(code,name,price)=>(await cmd('service',{code,name,department:'الجلدية والتجميل',price,minutes:15,bom:[]})).id;X.ses=await svc('SES','جلسة تجربة',300);X.con=await svc('KSH','كشف تجربة',500);X.scan=await svc('SCN','أشعة تجربة',1000);X.lab=(await cmd('service',{code:'LAB',name:'تحليل تجربة',department:'التحاليل',price:300,minutes:15,bom:[]})).id;
  await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','execute','collect','book']});
  for(const c of ['SES','KSH','SCN']){await as(1);const ag=(await cmd('agreement',{provider_id:X.provider,service_code:c,rate:20,deduct_material_cost:false,from:addD(-1),to:'2030-01-01',reference:'AG-'+c})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});}
  await db.exec('reset role');await prereq(db,{payerKind:false,LAB:X.lab});await base(db);await db.exec(mig('20261224220000_collect_shares'));await require('./helpers/pays-now-db.cjs')(db);await db.exec(mig('20261224350000_patient_pays_now'));
  await as(1);await cmd('location',{name:'مخزن تجربة'});X.reg=(await cmd('register',{name:'خزنة تجربة',direction:'both'})).id;await db.exec('reset role');
  // the finance link of the live workspace is a later file this harness does not load: let post() write its own line instead of refusing
  for(const {o} of (await db.query("select p.oid::regprocedure::text o from pg_proc p where p.prokind='f' and p.prosrc like '%الربط المالي الفعلي لم يعتمد بعد%'")).rows)await db.exec((await db.query('select pg_get_functiondef($1::regprocedure) d',[o])).rows[0].d.replace(/raise exception 'الربط المالي الفعلي لم يعتمد بعد'/g,()=>'null'));
  const one=async(q,a)=>Object.values((await db.query(q,a)).rows[0])[0];
  X.ent=await one("insert into public.contracting_entities(name,entity_type,category,entity_kind) values('شركة تأمين تجربة','other','insurance','contracted') returning id");await db.query("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2)",[X.ent,addD(-5)]);
  // the entity's own list: the scan is 900, everything else at the centre's price
  const con=await one('select id from public.contracting_entity_contracts where entity_id=$1',[X.ent]),ps=await one("insert into public.pricing_services(name,category) values('أشعة تجربة','أشعة') returning id"),l=await one("insert into clinic_prices.lists(name,status,mode,contract_id,fallback,valid_from,valid_to) values('لائحة تجربة','active','fixed',$1,'block',$2,$3) returning id",[con,addD(-5),X.until]);X.con_id=con;X.ps=ps;
  await db.query('insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$2,900)',[l,ps]);await db.query('update clinic_reception.services set pricing_service_id=$2 where id=$1',[X.scan,ps]);
  await as(3);let n=0;const visit=async(k,s,total,claim)=>{n++;await db.exec('reset role');const a=await one('insert into public.patients(id) values(gen_random_uuid()) returning id'),p=await one("insert into clinic_reception.patients(workspace_id,patient_id,file_no,name,phone,created_by) values($1,$2,$3,$4,$5,$6) returning id",[w,a,'CS-'+n,'مريض تجربة '+n,'0100000094'+n,id(1)]);await as(3);
   const b=(await cmd('book',{patient_id:p,provider_id:X.provider,service_id:s,starts_at:today+'T0'+(3+n)+':00:00Z',same_day_ok:true,...(total?{payer_kind:'contract',payer_mode:'letter',payer_entity_id:X.ent,payer_doc_no:'L-'+n,payer_valid_until:addD(9),payer_total:String(total),payer_claim:String(claim)}:{})})).id;await cmd('arrive',{id:b});
   await db.exec('reset role');X.v[k]=await one('select id from clinic_reception.visits where appointment_id=$1',[b]);await as(3);};
  await visit('part',X.ses,300,240);await visit('none',X.ses,300,300);await visit('both',X.con,500,500);await visit('cash',X.con);
  if(!owner)await cmd('shift_open',{register_id:X.reg});
 }}),{page,errors,calls,db,as}=h,M='.rx-modal',$=s=>page.locator(M+' '+s);
 const sql=async(q,a)=>{await db.exec('reset role');try{return (await db.query(q,a)).rows;}finally{await as(owner?1:3);}};
 for(const f of ['lazy-load.js','upload-box.js','finance/payment-proof.js','finance/finance-cash.js'])await page.addScriptTag({url:'/assets/js/'+f});await page.addStyleTag({content:'.rxa-fab{display:none!important}'});
 const shot=async n=>{if(SHOTS){await page.waitForTimeout(150);await page.locator(M+' .modal').screenshot({path:SHOTS+'/'+n+'-'+width+'.png'});}};
 const txt=async s=>(await $(s).first().textContent()).replace(/\s+/g,' ').trim(),gone=()=>page.waitForSelector(M,{state:'detached',timeout:9000}).catch(async e=>{console.log(await page.evaluate(()=>[...document.querySelectorAll('.rx-modal form input,.rx-modal form select')].filter(x=>!x.checkValidity()||x.name==='shift_id').map(x=>x.name+'='+x.value+' ['+(x.options?[...x.options].map(o=>o.text):'')+'] '+x.validationMessage).join(' | ')+' ST '+document.querySelector('.rx-modal [data-rx-status]').textContent),errors,JSON.stringify(calls.slice(-3)));throw e;});
 const fits=async()=>{const o=await page.evaluate(()=>{const m=document.querySelector('.rx-modal .modal');return [m.scrollWidth-m.clientWidth,[...m.querySelectorAll('button,input:not([type=hidden]):not([type=file]),select')].filter(e=>e.offsetParent&&!e.closest('[data-ss-off]')).map(e=>e.getBoundingClientRect()).filter(r=>r.width>4&&(r.left<0||r.right>innerWidth+1)).length];});assert(o[0]<=1&&!o[1],'layout '+width+' '+o);};
 const act=async(a,v)=>page.evaluate(([a,v])=>window.SSMPDReceptionModules.act(a,v,window.__ctx),[a,v]);
 // the screen's own context (the same object every button gets)
 await page.evaluate(()=>{const P=SSMPDReceptionModules.panel;SSMPDReceptionModules.panel=(s,c)=>{window.__ctx=c;return P(s,c);};});
 const visits=async()=>{if(!await page.locator('[data-rx-section="operations"]').count())await page.getByRole('button',{name:'رجوع للأقسام'}).first().click();await page.locator('[data-rx-section="operations"]').first().click();await page.waitForFunction(()=>window.__ctx&&window.__ctx.data&&window.__ctx.data.orders);await page.waitForTimeout(150);};
 await visits();
 await page.evaluate(()=>SSMPDLazy.script(['assets/js/reception/reception-got-money.js?v=1']));
 const card=async v=>page.evaluate(v=>{const c=window.__ctx,L=SSMPDReceptionLook,x=c.data.visits.find(y=>y.id===v);const d=document.createElement('div');d.innerHTML=L.gmBlock(c,x,true,0);return d.textContent;},v);
 await page.evaluate(()=>SSMPDGotMoney.shares(window.__ctx));
 // the visit cards: the patient's part only
 const est=async k=>page.evaluate(v=>{const o=SSMPDGotMoney.owes(window.__ctx,v);return [o.est,o.payer,o.total];},X.v[k]);
 assert.deepEqual(await est('part'),[60,240,60]);assert.deepEqual(await est('none'),[0,300,0]);assert.deepEqual(await est('both'),[0,500,0]);assert.deepEqual(await est('cash'),[500,0,500]);
 assert.match(await card(X.v.none),/مفيش حاجة على المريض — نفّذ/);
 // 1) part on the patient, part on the entity
 const n0=calls.length;await act('got_money',X.v.part);await $('[data-cs-shares]').waitFor();assert.equal(await txt('#rx-title'),'تحصيل');assert.match(await txt('[data-cs-line]'),/جلسة تجربة ?بجواب موافقة ?300 ج\.م/);
 assert.deepEqual([await txt('[data-cs-patient]'),await txt('[data-cs-payer]')],['60 ج.م','240 ج.م']);assert.equal(await $('[name=amount]').inputValue(),'60');assert.equal(await txt('footer [type=submit]'),'حصّل 60 ج.م');
 assert.equal(await $('[data-cs-method="cash"]').getAttribute('aria-pressed'),'true');await fits();await shot('1-part');
 await $('.modal-close').click();await gone();assert.equal(calls.slice(n0).filter(c=>c.a.p_action==='collect').length,0,'✕ sends nothing');
 await act('got_money',X.v.part);await $('[data-cs-shares]').waitFor();
 for(const m of ['pos','instapay','cash','instapay']){await $(`[data-cs-method="${m}"]`).click();assert.equal(await $('[name=method]').inputValue(),m);assert.equal(await $(`[data-cs-method="${m}"]`).getAttribute('aria-pressed'),'true');}
 assert.equal(await $('[data-pay-proof]').isVisible(),true,'the transfer photo is asked');await $('[data-cs-more] summary').click();assert.equal(await $('[data-cs-more]').getAttribute('open'),'');await fits();
 if(!owner){await $('[data-cs-method="cash"]').click();await page.locator(M+' footer [type=submit]').click();await gone();
  const p=(await sql('select amount,method from clinic_reception.payments'));assert.deepEqual(p.map(x=>[+x.amount,x.method]),[[60,'cash']]);}
 else{await $('.modal-close').click();await gone();}
 // 2) nothing on the patient: no amount, no method, no shift → «نفّذ» opens the usual «تنفيذ»
 await visits();await act('got_money',X.v.none);await $('[data-cs-none]').waitFor();assert.equal(await txt('[data-cs-none]'),'مفيش حاجة تتحصّل من المريض.الـ 300 ج.م كلها على الجهة.');
 assert.deepEqual([await txt('[data-cs-patient]'),await txt('[data-cs-payer]')],['0 ج.م','300 ج.م']);;assert.equal(await $(':is(input:not([type=hidden]),select,[required],[data-cs-method])').count(),0);assert.match(await txt('form'),/من غير مبلغ ومن غير وردية/);await fits();await shot('2-none');
 await $('.modal-close').click();await gone();await act('got_money',X.v.none);await $('[data-cs-none]').waitFor();assert.equal(await txt('footer [type=submit]'),'نفّذ');await $('footer [type=submit]').click();
 await page.waitForFunction(()=>{const t=document.querySelector('.rx-modal #rx-title');return t&&/تنفيذ جلسة تجربة/.test(t.textContent);},null,{timeout:9000});await shot('2b-execute');
 for(const s of ['provider_id','location_id','additional_confirmed'])await $(`select[name=${s}]`).evaluate(e=>{if(!e.value){e.value=[...e.options].find(o=>o.value).value;e.dispatchEvent(new Event('change',{bubbles:true}));}});
 await $('footer [type=submit]').click();await gone();
 assert.deepEqual((await sql("select status from clinic_reception.orders where visit_id=$1",[X.v.none])).map(x=>x.status),['completed'],'executed without a shift');assert.equal((await sql("select count(*)::int n from clinic_reception.payments where amount<=0"))[0].n,0);
 // executed, still nothing on the patient → «تمام» only closes
 await page.evaluate(async v=>{const c=window.__ctx,S=window.SSMPDCollectShare;await S.open(c,v);},X.v.none);if(await page.locator(M+' [data-cs-none]').count()){assert.equal(await txt('footer [type=submit]'),'تمام');await $('footer [type=submit]').click();await gone();}
 // no right to execute → no «نفّذ»
 await sql("create or replace function public.clinic_reception_execute_all_info(p_workspace uuid) returns jsonb language sql as $$select '{\"can_execute\":false}'::jsonb$$");await visits();await act('got_money',X.v.both);await $('[data-cs-none]').waitFor();assert.equal(await txt('footer [type=submit]'),'تمام');await $('footer [type=submit]').click();await gone();
 await sql("create or replace function public.clinic_reception_execute_all_info(p_workspace uuid) returns jsonb language sql as $$select '{\"can_execute\":true}'::jsonb$$");
 // 3) «ضيف خدمة»: a cash visit has no question; a letter visit asks
 const pick=async(n,v)=>$(`select[name=${n}]`).evaluate((e,v)=>{e.value=v;e.dispatchEvent(new Event('change',{bubbles:true}));},v);
 await act('order_add',X.v.cash);await $('select[name=service_id]').waitFor({state:'attached'});await page.waitForTimeout(80);assert.equal(await $('[data-cs-ask]').count(),0);await $('.modal-close').click();await gone();
 await act('order_add',X.v.both);await $('[data-cs-ask]').waitFor();assert.equal(await txt('#rx-title'),'ضيف خدمة');await pick('service_id',X.scan);await pick('provider_id',X.provider);
 assert.equal(await $('[data-cs-letter="no"]').getAttribute('aria-pressed'),'true');assert.deepEqual([await txt('[data-cs-patient]'),await txt('[data-cs-payer]')],['1,000 ج.م','0 ج.م']);await fits();await shot('3-add');
 await $('[data-cs-letter="yes"]').click();assert.equal(await $('[name=payer_doc_no]').isVisible(),true);await page.waitForFunction(e=>document.querySelector('.rx-modal select[name=payer_entity_id]').value===e,X.ent);
 // the letter's total is not the contract price: one line with the reason, and the form does not send
 {const diff=async()=>(await $('[data-cs-diff]').isVisible())?(await txt('[data-cs-diff]')):'',sent=()=>calls.filter(c=>c.n==='clinic_reception_order_add_letter').length;assert.equal(await diff(),'');
  await $('[name=payer_total]').fill('1000');await $('[name=payer_claim]').fill('700');await page.waitForFunction(()=>!document.querySelector('.rx-modal [data-cs-diff]').hidden);
  assert.equal(await diff(),'سعر العقد 900 ج.م · إجمالي الجواب 1,000 ج.م · الفرق 100 ج.م — لو ده المكتوب في الجواب، صوّره وبلّغ مديرك');await fits();await shot('3c-differs');const n0=sent();await $('footer [type=submit]').click();await page.waitForTimeout(150);assert.equal(sent(),n0);assert.equal(await page.locator(M).count(),1);
  await pick('service_id',X.ses);await page.waitForFunction(()=>document.querySelector('.rx-modal [data-cs-diff]').hidden);await page.waitForTimeout(250);assert.equal(await diff(),'','no contract price: no line');await pick('service_id',X.scan);await page.waitForFunction(()=>!document.querySelector('.rx-modal [data-cs-diff]').hidden);
  await sql('update public.contracting_entity_contracts set price_list_terms=$2 where id=$1',[X.con_id,JSON.stringify([{service_id:X.ps,excluded:true}])]);await pick('service_id',X.ses);await page.waitForTimeout(250);await pick('service_id',X.scan);await page.waitForFunction(()=>/مش متعاقد عليها/.test(document.querySelector('.rx-modal [data-cs-diff]').textContent));assert.equal(await $('select[name=payer_entity_id]').evaluate(e=>e.checkValidity()),false);
  await sql("update public.contracting_entity_contracts set price_list_terms='[]' where id=$1",[X.con_id]);await pick('service_id',X.ses);await page.waitForTimeout(250);await pick('service_id',X.scan);await page.waitForTimeout(250);await pick('provider_id',X.provider);await $('[name=payer_total]').fill('900');assert.equal(await diff(),'','the contract price: nothing');}
 await $('[name=payer_doc_no]').fill('ADD-9');await $('[name=payer_valid_until]').fill(X.until);await $('[name=payer_total]').fill('900');await $('[name=payer_claim]').fill('700');assert.deepEqual([await txt('[data-cs-patient]'),await txt('[data-cs-payer]')],['200 ج.م','700 ج.م']);
 await $('footer [type=submit]').click();await page.waitForFunction(()=>/ارفع صورة الجواب/.test(document.querySelector('.rx-modal [data-rx-status]').textContent));
 await $('[data-cs-file]').first().setInputFiles({name:'l.png',mimeType:'image/png',buffer:Buffer.from('iVBORw0KGgo=','base64')});await page.waitForFunction(()=>/اترفعت/.test(document.querySelector('[data-cs-up]').textContent));await fits();await shot('3b-letter');
 if(owner){await $('footer [type=submit]').click();await gone();const o=await sql("select o.price,q.snapshot->>'proof_path' p from clinic_reception.orders o join clinic_reception.order_quotes q on q.order_id=o.id where o.visit_id=$1 and o.service_id=$2",[X.v.both,X.scan]);assert.equal(o.length,1);assert.ok(o[0].p);
  assert.deepEqual((await page.evaluate(async v=>{const r=await SSMPDDb.client.rpc('clinic_reception_arrival',{p_workspace:window.__ctx.workspace,p_action:'due',p_payload:{visit_id:v}});return [+r.data.patient_total,+r.data.payer_total];},X.v.both)),[200,1200]);}
 else{await $('[data-cs-letter="no"]').click();assert.equal(await $('[name=payer_doc_no]').isVisible(),false);await $('footer [type=submit]').click();await gone();assert.equal(calls.filter(c=>c.n==='clinic_reception_order_add_letter').length,0);
  // 4) both in one visit
  await visits();await act('got_money',X.v.both);await $('[data-cs-shares]').waitFor();const L=await $('[data-cs-line]').allTextContents();assert.match(L[0],/كشف تجربة ?بجواب موافقة · على الجهة/);assert.match(L[1],/أشعة تجربة ?من غير جواب · على المريض/);
  assert.deepEqual([await txt('[data-cs-patient]'),await txt('[data-cs-payer]'),await $('[name=amount]').inputValue(),await txt('footer [type=submit]')],['1,000 ج.م','500 ج.م','1000','حصّل 1,000 ج.م']);await fits();await shot('4-both');await $('.modal-close').click();await gone();}
 // a cash visit keeps its usual window
 await visits();await act('got_money',X.v.cash);await page.waitForSelector(M);assert.equal(await page.locator(M+' [data-cs-shares]').count(),0);assert.equal(await $('[name=amount]').inputValue(),'500');await $('.modal-close').click();await gone();
 assert.deepEqual(errors,[]);await page.close();console.log('ok',role,width);
}console.log('PASS collect share UI: part / none / add with and without a letter / both, reception with a drawer and the owner without one, real server');}catch(e){console.error('FAIL',e);process.exit(1);}finally{await browser.close();}process.exit(0);})();
