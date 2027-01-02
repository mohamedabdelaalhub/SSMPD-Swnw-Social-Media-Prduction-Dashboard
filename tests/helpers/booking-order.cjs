// «حجز موعد» in the owner's new order (2026-12-24) for tests/booking-order-*.cjs: the real booking screen of booking-wizard-harness.cjs with the
// server switch ON for the signed-in person (20270103400000), entity kinds on the server (PGlite), invented names and prices only.
const assert=require('node:assert/strict'),{openBooking}=require('./booking-wizard-harness.cjs'),{prereq,mig}=require('./entity-kinds-db.cjs'),{approvals,priceRules}=require('./contract-rules-db.cjs');
const M='.rx-modal';
async function openOrder(browser,{width=1440,flag=true,dpr=1,seed,prices=false}={}){const X={};
 const h=await openBooking(browser,{width,height:width<500?844:1000,dpr,capacity:{booked:4,capacity:12},onDialog:d=>d.accept(),seed:async c=>{const {db,cmd,snap,today}=c;
  X.cons=snap.services.find(s=>s.code==='CONSULT').id;X.provider=snap.providers[0].id;[X.p1,X.p2]=snap.patients.map(p=>p.id);
  const LAB=(await cmd('service',{code:'LAB',name:'تحليل تجربة',department:'التحاليل',price:300,minutes:15,bom:[]})).id;X.lab=LAB;
  X.ses=(await cmd('service',{code:'SES',name:'جلسة تجربة',department:snap.providers[0].department,price:800,minutes:15,bom:[]})).id;
  const t=(await cmd('template',{code:'UI-PKG',name:'باكج جلستين تجربة',price:1200,visits:2,validity_days:90,terms:'تجربة',lines:[1,2].map(visit_no=>({visit_no,service_id:X.cons,quantity:1}))})).id;await cmd('package_sell',{patient_id:X.p2,template_id:t});
  await prereq(db,{payerKind:false,LAB});if(prices)await approvals(db);await db.exec(mig('20261222100000_entity_kinds'));if(prices){await priceRules(db);await db.exec(mig('20261224180000_contract_rules_after_list'));await db.exec('reset role');}
  await db.query("update clinic_reception.services set price=500,name='كشف تجربة' where id=$1",[X.cons]);
  await db.query("update clinic_reception.patients set phone='01012345678' where id=$1",[X.p1]);
  await db.query("update clinic_reception.providers set name='د.سلمى تجربة',doctor_key='DR-SALMA' where id=$1",[X.provider]);
  const addD=n=>new Date(Date.parse(today)+n*86400000).toISOString().slice(0,10),one=async(q,a)=>(await db.query(q,a)).rows[0].id;X.until=addD(40);
  const ent=(n,ty,k,m=null)=>one("insert into public.contracting_entities(name,entity_type,category,entity_kind,entity_aliases,reception_default_mode) values($1,$2,'cash',$3,'{}',$4) returning id",[n,ty,k,m]);
  const term=(e,sc,p)=>db.query("insert into clinic_reception.entity_discount_terms(entity_id,scope,percent,valid_from,status) values($1,$2,$3,$4,'active')",[e,sc,p,addD(-5)]);
  X.club=await ent('نادي تجربة','club','direct_discount');await term(X.club,'all',30);X.union=await ent('نقابة خصم تجربة','union','direct_discount');await term(X.union,'all',30);
  X.nur=await ent('حضانة تجربة','nursery','direct_discount');await term(X.nur,'all',40);
  X.card=await ent('كارت تجربة','other','discount_card');await term(X.card,'all',25);
  X.syn=await ent('نقابة لايحة تجربة','union','contracted','entity_cash');await term(X.syn,'consultation',50);await term(X.syn,'other',30);
  X.ins=await ent('شركة تأمين تجربة','other','contracted');X.ins2=await ent('شركة تانية تجربة','other','contracted');
  for(const e of [X.syn,X.ins,X.ins2])await db.query("insert into public.contracting_entity_contracts(entity_id,status,start_date) values($1,'active',$2)",[e,addD(-5)]);
  /* prices: X.ins has its own list (جلسة 450) and a rule (consultations 310), nothing for the lab; X.ins2 excludes the consultation; X.syn has no list and no rule */
  if(prices){const ps={};for(const [k,id,cat] of [['cons',X.cons,'كشف'],['ses',X.ses,'جلسات']]){ps[k]=await one('insert into public.pricing_services(name,category) values($1,$2) returning id',[cat+' تجربة',cat]);await db.query('update clinic_reception.services set pricing_service_id=$2 where id=$1',[id,ps[k]]);}
   await db.exec("insert into clinic_prices.service_group_categories values('كشف','consult')");await db.exec("update public.contracting_entities set category='insurance' where entity_kind='contracted'");
   for(const e of [X.ins,X.ins2]){const ct=await one('select id from public.contracting_entity_contracts where entity_id=$1',[e]),l=await one("insert into clinic_prices.lists(name,status,mode,contract_id,fallback,valid_from,valid_to) values('لايحة تجربة','active','fixed',$1,'block',$2,$3) returning id",[ct,addD(-5),addD(60)]);
    await db.query('insert into clinic_prices.items(list_id,service_id,fixed_price) values($1,$2,450)',[l,ps.ses]);if(e===X.ins)await db.query("insert into clinic_prices.contract_price_rules(contract_id,group_code,source,fixed_price,created_by) values($1,'consult','fixed',310,$2)",[ct,c.id(1)]);
    else await db.query('update public.contracting_entity_contracts set price_list_terms=$2 where id=$1',[ct,JSON.stringify([{service_id:ps.cons,excluded:true}])]);}}
  await db.exec('reset role');await db.exec(mig('20270103400000_booking_switches'));
  if(seed)await seed(c,X);}});
 const {page}=h;await page.addScriptTag({url:'/assets/js/lazy-load.js'});await page.addStyleTag({content:'.rxa-fab{display:none!important}'});
 /* the real switch: nobody → named → everyone; `again` because the page asks once */
 const U3=h.id(3),sw=async(list,row)=>{await h.db.exec('reset role');await h.db.query("update clinic_reception.booking_order_settings set is_on=$1,only_users=$2",[!!list,list===true?null:list||[]]);if(row)await h.db.query("update clinic_reception.booking_document_settings set mode=$1,starts_on='2026-01-01',only_users=$2",[row,row==='off'?[]:[U3]]);await h.as(3);return page.evaluate(w=>SSMPDBookingWizard.switches(w,true),h.w);};
 assert.equal((await page.evaluate(w=>SSMPDBookingWizard.switches(w,true),h.w)).order,false,'the file alone opens nothing');
 if(flag)await sw([U3]);
 const $=s=>page.locator(M+' '+s),settle=()=>page.waitForTimeout(60);
 const T={h,X,page,$,M,sw,U3,
  open:async()=>{const tab=page.locator('[data-rx-section="appointments"]');if(await tab.count())await tab.click();/* the tabs fold away once a section is open */const b=page.locator('[data-rx-action="book"]').first();await b.waitFor();await b.click();await page.waitForSelector(M+' [data-bw]');await $('.rpk-seg4').waitFor({state:'attached'});await settle();},
  close:async()=>{await $('.modal-close').click();await page.waitForSelector(M,{state:'detached'});},
  onStep:async n=>{for(const k of [1,2,3,4,5])assert.equal(await $(`[data-bw-pane="${k}"]`).isVisible(),k===n,`step ${n} alone (pane ${k}) — ${await T.err()}`);},
  err:async()=>(await $('[data-bw-err]').textContent()),
  next:()=>$('[data-bw-next]').click(),go:n=>$(`[data-bw-go="${n}"]`).click(),
  set:async(n,v)=>{await $(`select[name=${n}]`).evaluate((s,v)=>{s.value=v;s.dispatchEvent(new Event('change',{bubbles:true}));},v);await settle();},
  val:n=>$(`[name=${n}]`).first().inputValue(),
  source:async v=>{await $('select[name=source]').selectOption(v);await settle();},src:()=>$('select[name=source]').inputValue(),
  kind:async t=>{const o=$('[data-rpk] > .rpk-seg .rpk-opt').filter({hasText:t}).first();/* force (a package disables the radios; the label still takes the click) does not scroll clear of the sticky steps, so centre it first */await o.evaluate(e=>e.scrollIntoView({block:'center'}));await o.click({force:true});await settle();},
  entity:async id=>{const chip=$(`[data-x-pick="${id}"]`);if(await chip.count()&&await chip.isVisible())await chip.click();else await $('[data-x-e]').selectOption(id);await settle();},
  way:async v=>{await $(`label.rpk-opt:has(input[value=${v}])`).click();await settle();},
  tell:async()=>(await $('[data-bw-tell]').isVisible())?(await $('[data-bw-tell] p').textContent()):'',
  slots:async()=>{await page.waitForFunction(m=>{const s=document.querySelector(m+' select[name=starts_at]');return s&&[...s.options].some(o=>o.value&&o.value!=='__custom__');},M);return $('select[name=starts_at]').evaluate(s=>[...s.options].filter(o=>o.value&&o.value!=='__custom__').pop().value);},
  save:async()=>{const n=h.calls.length;await $('button[type=submit]').click();await page.waitForSelector(M,{state:'detached',timeout:8000}).catch(async e=>{console.log('NOT SAVED',await T.err(),await $('[data-rx-status]').textContent(),await page.evaluate(m=>[...document.querySelector(m+' form').elements].filter(x=>x.willValidate&&!x.checkValidity()).map(x=>x.name+':'+x.validationMessage).join(','),M));throw e;});return h.calls.slice(n).find(c=>c.n==='clinic_reception_command'&&/^(book|walk_in|reschedule)$/.test(c.a.p_action)).a;},
  layout:async()=>{const o=await page.evaluate(m=>{const b=document.querySelector(m+' .bw');return {over:b.scrollWidth-b.clientWidth,page:document.documentElement.scrollWidth-innerWidth,out:[...b.querySelectorAll('button,select,input:not([type=radio]):not([type=hidden]):not([type=checkbox]),.rpk-opt')].filter(e=>e.offsetParent&&!e.closest('.ub-file,.rpk-x-sr,.bw-has-slots>select,.bw-has-days>input')).map(e=>[e.getBoundingClientRect(),e]).filter(([r])=>r.width>2&&(r.left<-1||r.right>innerWidth+1)).map(([r,e])=>e.name||e.className)};},M);assert(o.over<=1&&o.page<=1&&!o.out.length,'nothing outside the screen '+JSON.stringify(o));}};
 return T;}
module.exports={openOrder,M};
