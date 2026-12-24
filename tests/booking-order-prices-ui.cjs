// The entity's list and price in step 3 of the new booking order (switch ON), real screen + the real price functions (20261224180000), RECEPTION, 1440 and 390:
// the contract's price in the search, the summary and the review; no contract price is said and stays choosable; an excluded service is taken off with the
// server's reason and stays closed; the letter's total against the contract price stops step 3; the server's refusal of the list is shown; cash as today.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openOrder,M}=require('./helpers/booking-order.cjs');
const SHOTS=process.env.SHOTS,WIDTHS=process.env.WIDTH?[+process.env.WIDTH]:[1440,390];
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{
 await Promise.all(WIDTHS.map(async width=>{const T=await openOrder(browser,{width,dpr:SHOTS?2:1,prices:true}),{h,X,page,$}=T;
  const shot=async(n,sel)=>{await page.waitForTimeout(80);if(sel)await $(sel).evaluate(e=>e.scrollIntoView({block:'center'}));if(SHOTS)await page.screenshot({path:`${SHOTS}/${n}-${width}.png`});};
  const price=async()=>(await $('[data-bw-price]').textContent()).replace(/\s+/g,' '),opt=v=>$('select[name=service_id]').evaluate((s,v)=>{const o=[...s.options].find(o=>o.value===v);return [o.textContent,o.disabled];},v);
  const to3=async(e,way)=>{await T.open();await T.set('patient_id',X.p1);await T.next();await T.kind('جهة تعاقد');await T.entity(e);await T.way(way);await $('input[name=payer_doc_no]').fill('AP-'+Math.random().toString(36).slice(2,8));if(way==='letter')await $('input[name=payer_valid_until]').fill(X.until);await T.source('phone');await T.next();await T.onStep(3);await page.waitForTimeout(400);};
  const pick=async v=>{await T.set('service_id',v);await page.waitForTimeout(400);};
  // ---------- cash: the centre's price as always
  await T.open();await T.set('patient_id',X.p1);await T.next();await T.kind('كاش');await T.source('phone');await T.next();await pick(X.cons);assert.match(await price(),/سعر الخدمة.*500/);assert.match((await opt(X.cons))[0],/500/);await T.close();
  // ---------- letter: the contract's prices
  await to3(X.ins,'letter');assert.equal(await $('[data-bw-pane="2"] p:not(.rpk-title):visible').count(),0,'no explanation');
  assert.deepEqual([await opt(X.cons),await opt(X.ses)].map(o=>[/310|450/.test(o[0]),/500|800/.test(o[0]),o[1]]),[[true,false,false],[true,false,false]]);assert.deepEqual(await opt(X.lab),['تحليل تجربة — مفيش سعر في العقد',false]);
  await $('#rx-svc-q').fill('تجربة');await $('#rx-svc-list [role=option]').first().waitFor();const L=(await $('#rx-svc-list').textContent()).replace(/\s+/g,' ');assert.match(L,/310 ج\.م سعر العقد/);assert.match(L,/450 ج\.م سعر العقد/);assert.match(L,/مفيش سعر في العقد/);assert.doesNotMatch(L,/500|800|300/);await shot('step3-entity-list');
  await pick(X.lab);assert.match(await price(),/سعر العقد.*مفيش سعر في العقد/);assert.doesNotMatch(await price(),/300/);
  await pick(X.cons);assert.match(await price(),/سعر العقد.*310/);assert.doesNotMatch(await $('[data-bw-sum]').textContent(),/500/);
  // the total against the contract price: said next to the field, and step 3 does not pass
  await $('input[name=payer_total]').fill('500');await $('input[name=payer_claim]').fill('100');assert.match((await $('[data-x-diff]').textContent()).replace(/\s+/g,' '),/سعر العقد 310 ج\.م · إجمالي الجواب 500 ج\.م .*صوّره وبلّغ مديرك/);assert.equal(await $('[data-rpk-money] [data-x-diff]').count(),1,'next to the fields');
  await T.next();await T.onStep(3);assert.equal(await T.err(),'إجمالي الجواب مختلف عن سعر العقد');await T.layout();await shot('step3-letter-differs','[data-x-diff]');await $('input[name=payer_total]').fill('310');assert.equal(await $('[data-x-diff]').isVisible(),false);
  await shot('step3-contract-price','[data-rpk-money]');await T.next();await T.onStep(4);await T.set('provider_id',X.provider);await T.set('starts_at',await T.slots());await T.next();await T.onStep(5);
  const rv=(await $('[data-bw-review]').textContent()).replace(/\s+/g,' ');assert.match(rv,/سعر العقد ?310/);assert.doesNotMatch(rv,/500|سعر الخدمة/);await shot('step5-contract-price','.bw-money');const b=await T.save();assert.deepEqual([b.p_payload.payer_total,b.p_payload.payer_claim,b.p_payload.payer_mode],['310','100','letter']);
  // ---------- an excluded service: taken off with the server's reason, closed in the list; the other service is fine
  await to3(X.ins2,'letter');await pick(X.cons);assert.equal(await T.val('service_id'),'');assert.equal(await T.tell(),'«كشف تجربة»: الخدمة دي مش متعاقد عليها مع الجهة.');assert.deepEqual(await opt(X.cons),['كشف تجربة — مش متعاقد عليها',true]);await shot('step3-excluded');
  await pick(X.ses);assert.equal(await T.val('service_id'),X.ses);assert.equal(await T.tell(),'');assert.match(await price(),/سعر العقد.*450/);
  // another entity: its own list; nothing is remembered from the one before
  await T.go(2);await T.entity(X.ins);await page.waitForTimeout(400);assert.equal((await opt(X.cons))[1],false);assert.match(await T.tell(),/الجهة بقت/);await T.close();
  // ---------- coupon: the contract's consultation price
  await to3(X.ins,'coupon');await pick(X.cons);await $('input[name=payer_claim]').fill('10');assert.match((await $('[data-rpk-xsum]').textContent()).replace(/\s+/g,' '),/الكشف310 ج\.م.*المريض يدفع300/);assert.match(await price(),/310/);await T.close();
  // ---------- no list on the server: its own words, no centre price in its place
  await to3(X.syn,'letter');assert.match(await $('[data-rpk-entmsg]').textContent(),/مفيش قايمة أسعار متفعّلة/);assert.equal(await $('[data-rpk-entmsg]').isVisible(),true);assert.doesNotMatch((await opt(X.cons))[0],/500/);await pick(X.cons);assert.match(await price(),/سعر العقد.*مش معروف/);
  // «كاش بخصم الجهة» is the centre's price less the entity's percent
  await T.go(2);await T.way('entity_cash');await $('input[name=payer_member_no]').fill('M-1');await T.next();await T.onStep(3);await pick(X.cons);assert.equal(await $('[data-rpk-entmsg]').isVisible(),false);assert.match(await price(),/سعر الخدمة.*500/);assert.match((await $('[data-rpk-xsum]').textContent()).replace(/\s+/g,' '),/المريض يدفع250/);await T.close();
  // ---------- switch off: the older screen keeps the centre's price in the list and the summary
  await page.evaluate(()=>{window.SSMPD_CONFIG={flags:{}};});await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(M+' [data-bw]');await T.set('patient_id',X.p1);await $('[data-rx-src-pick="phone"]').click();await T.next();await T.kind('جهة تعاقد');await T.entity(X.ins);await T.way('letter');await page.waitForTimeout(200);await T.set('service_id',X.cons);assert.match((await opt(X.cons))[0],/500/);assert.match(await $('[data-bw-sum]').textContent(),/سعر الخدمة/);await T.close();
  assert.deepEqual(h.errors,[]);await page.close();}));
 console.log('PASS booking order prices ('+WIDTHS.join(' + ')+'): contract price in the list, summary and review; no price said; excluded taken off with the reason; letter total stops step 3; coupon; a contract without a list; cash and entity cash as today; switch off as before');
}finally{await browser.close();}process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
