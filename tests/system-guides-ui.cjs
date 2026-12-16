// «دليل النظام» screen (owner 2026-12-08, approved mockup docs/ui-references/mockups/system-guides.html): real render-guides.js with a
// mocked server, for reception / financial_manager / page_manager / super_admin / general_manager at 1280 and 390. Every button is
// pressed: filters, role pills, search typed (Arabic-tolerant) jumping to the page, reader prev / next / TOC (column + mobile sheet with
// ✕), «تنزيل PDF», last page → mark_guide_read with the guide's version by itself + «تم الاطلاع على الدليل ✓» (owner 2026-12-08), ✕ / Esc close, «مين اطّلع على إيه» only for super / GM.
// SHOTS=1 writes docs/ui-references/mockups/system-guides-built-*.png.
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openGuides,GUIDES}=require('./helpers/system-guides-harness.cjs');
const SHOTS=!!process.env.SHOTS,DIR='docs/ui-references/mockups/';
const SEES={reception:[1,2,3,5],financial_manager:[4,5],page_manager:[5],super_admin:[1,2,3,4,5],general_manager:[1,2,3,4,5]};
(async()=>{const browser=await chromium.launch(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{});const done=[];try{
 for(const role of Object.keys(SEES))for(const width of [1280,390]){
  const mobile=width<500,boss=role==='super_admin'||role==='general_manager',tag=role+'@'+width;
  const {page,errors}=await openGuides(browser,width,mobile?844:900,role,{dpr:SHOTS?2:1,reads:role==='reception'?[{admin_id:'74000000-0000-4000-8000-000000000001',guide_id:GUIDES[1].id,version:1}]:[]});
  const shot=async n=>{if(SHOTS&&(role==='reception'||role==='super_admin'))await page.screenshot({path:DIR+'system-guides-built-'+n+'-'+(mobile?'mobile':'desktop')+'.png',fullPage:true});};
  const calls=()=>page.evaluate(()=>window.calls),noOverflow=async w=>assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),'no sideways scroll '+tag+' '+w);
  await page.waitForSelector('.sg-g');await page.waitForTimeout(150);
  const titles=await page.$$eval('.sg-g .sg-bd>b',b=>b.map(x=>x.textContent));
  assert.deepEqual(titles.sort(),SEES[role].map(n=>GUIDES[n-1].title).sort(),'guides by role '+tag);
  assert.equal(await page.locator('[data-sg-reads]').count(),boss?1:0,'«مين اطّلع على إيه» only for super / GM '+tag);
  assert.equal(await page.locator('.sg-roles').count(),boss?1:0,'role filter only for super / GM '+tag);
  assert(await page.locator('.sg-cover img').count()>=1,'covers from signed page 1 '+tag);
  // «جديد» = updated in the last 7 days; «تم الاطلاع ✓» only at the current version (reception read v1 of a v2 guide → لم يطّلع بعد)
  const fresh=SEES[role].filter(n=>[1,2,4].includes(n)).length;assert.equal(await page.locator('.sg-tag').count(),fresh,'«جديد» pills '+tag);
  assert.equal(await page.locator('.sg-read.sg-pos').count(),0,'old version read is not «تم الاطلاع» '+tag);
  await noOverflow('list');await shot(role==='reception'?'reception':'admin');
  // filters
  await page.click('[data-sg-filter="new"]');assert.equal(await page.locator('.sg-g').count(),fresh,'new filter '+tag);
  await page.click('[data-sg-filter="unread"]');assert.equal(await page.locator('.sg-g').count(),SEES[role].length,'unread filter '+tag);
  await page.click('[data-sg-filter="all"]');
  if(boss){await page.click('[data-sg-group="finance"]');assert.deepEqual(await page.$$eval('.sg-g .sg-bd>b',b=>b.map(x=>x.textContent)),[GUIDES[3].title],'role pill '+tag);await page.click('[data-sg-group=""]');}
  // search typed, Arabic-tolerant (اخصم with alef variants is not needed: «الخصم» vs «الخصم» / «تسويه» for «تسوية»)
  const seesBooking=SEES[role].includes(1);
  if(seesBooking||SEES[role].includes(4)){
   await page.fill('[data-sg-q]',seesBooking?'الخصم':'تسويه');await page.waitForSelector('.sg-hit');
   assert((await page.locator('.sg-hit').count())>=1,'search hits '+tag);if(role==='reception')await shot('search');
   await page.click('.sg-hit[data-sg-page]:not([data-sg-page="1"])');
  }else{await page.fill('[data-sg-q]','الحضور');await page.waitForSelector('.sg-hit');await page.click('.sg-hit');}
  await page.waitForSelector('.sg-sheet-page img');
  const ct=await page.locator('.sg-ct').textContent();const [p0,n0]=ct.split('/').map(s=>+s.trim());assert(p0>=1&&n0>=6,'reader opened at the hit page '+tag+' '+ct);
  // prev / next
  if(p0>1){await page.click('[data-sg-prev]');assert.equal(await page.locator('.sg-ct').textContent(),(p0-1)+' / '+n0,'prev '+tag);}
  await page.click('[data-sg-next]');
  // TOC: column on desktop, bottom sheet with ✕ on mobile
  if(mobile){assert.equal(await page.locator('.sg-toc').isVisible(),false,'no TOC column on phones');await page.click('[data-sg-toc]');await page.waitForSelector('.sg-bsheet');
   if(role==='reception')await shot('reader-toc');await page.click('.sg-bhd [data-sg-sheetx]');assert.equal(await page.locator('.sg-bsheet').count(),0,'sheet ✕ '+tag);
   await page.click('[data-sg-toc]');await page.click('.sg-bsheet [data-sg-go="2"]');assert.equal(await page.locator('.sg-bsheet').count(),0,'sheet closes on pick');
  }else{await page.click('.sg-toc [data-sg-go="2"]');}
  assert.equal(await page.locator('.sg-ct').textContent(),'2 / '+n0,'TOC jump '+tag);
  if(role==='reception')await shot('reader');
  // download
  await page.click('[data-sg-pdf]');await page.waitForTimeout(50);
  assert((await calls()).some(c=>c.signOne&&/\/guide\.pdf$/.test(c.signOne)&&c.download),'«تنزيل PDF» signs the pdf for download '+tag);
  // last page → recorded by itself (owner 2026-12-08: no button, no hint)
  assert.equal(await page.locator('.sg-seen').count(),0,'no «تم الاطلاع» before the last page');assert(!(await calls()).some(c=>c.rpc==='mark_guide_read'),'nothing recorded before the last page '+tag);
  await page.click('[data-sg-go="'+n0+'"]'+(mobile?'':''),{trial:false}).catch(async()=>{await page.click('[data-sg-toc]');await page.click('.sg-bsheet [data-sg-go="'+n0+'"]');});
  assert.equal(await page.locator('.sg-ct').textContent(),n0+' / '+n0,'last page '+tag);
  assert.equal(await page.locator('[data-sg-next]').isDisabled(),true,'next disabled at the end');
  const gid=await page.evaluate(()=>window.calls.filter(c=>c.rpc==='guide_page_urls'&&c.args.p_to!==1).pop().args.p_guide),g=GUIDES.find(x=>x.id===gid);
  await page.waitForSelector('.sg-seen:not(.sg-fail)');assert.equal(await page.locator('.sg-seen').textContent(),'تم الاطلاع على الدليل ✓');
  const marks=(await calls()).filter(c=>c.rpc==='mark_guide_read');assert.equal(marks.length,1,'recorded once '+tag);
  assert.deepEqual(marks[0].args,{p_guide:g.id,p_version:g.version},'mark read with the version '+tag);
  await noOverflow('reader');
  // ✕ closes the reader back to the search results; the search ✕ goes back to the cards, which now say «تم الاطلاع ✓»
  await page.click('[data-sg-close]');await page.waitForSelector('.sg-hit');assert.equal(await page.inputValue('[data-sg-q]').then(v=>!!v),true,'back to the results '+tag);
  await page.click('[data-sg-qx]');await page.waitForSelector('.sg-g');
  assert.equal(await page.locator('.sg-read.sg-pos').count(),1,'card shows «تم الاطلاع ✓» '+tag);
  // Esc closes too
  await page.click('.sg-g .sg-open >> nth=0');await page.waitForSelector('.sg-rh [data-sg-close]');await page.keyboard.press('Escape');await page.waitForSelector('.sg-g');
  // search ✕
  await page.fill('[data-sg-q]','لا يوجد شيء كده');await page.waitForSelector('.sg-empty');await page.click('[data-sg-qx]');await page.waitForSelector('.sg-g');
  // «مين اطّلع على إيه»
  if(boss){await page.click('[data-sg-reads]');await page.waitForSelector(mobile?'.sg-mcard':'.sg-mx');await page.waitForTimeout(80);
   assert((await calls()).some(c=>c.rpc==='guide_reads_matrix'),'matrix RPC '+tag);await noOverflow('reads');
   if(role==='super_admin')await shot('reads');
   await page.click('[data-sg-mrole="reception"]');await page.waitForTimeout(80);
   assert.equal((await calls()).filter(c=>c.rpc==='guide_reads_matrix').pop().args.p_role,'reception,customer_service','role pill sends the group '+tag);
   await page.fill('[data-sg-mq]','منى');await page.waitForTimeout(400);
   assert.equal((await calls()).filter(c=>c.rpc==='guide_reads_matrix').pop().args.p_search,'منى','typed search '+tag);
   await page.click('[data-sg-readsx]');await page.waitForSelector('.sg-g');}
  else assert(!(await calls()).some(c=>c.rpc==='guide_reads_matrix'),'no matrix call for '+tag);
  assert.deepEqual(errors,[],'no errors '+tag);await page.close();done.push(tag);
 }
 // empty state (role with no guides)
 const {page}=await openGuides(browser,1280,800,'designer',{});await page.evaluate(()=>{});await page.waitForSelector('.sg-card');await page.waitForTimeout(100);
 assert.match(await page.locator('.sg').textContent(),/لسه مفيش أدلة لدورك|الحضور بالموبايل/);await page.close();
 console.log('PASS system guides UI ('+done.join(', ')+'): guides by role, «جديد» + «تم الاطلاع ✓» by version, filters, role pills (super/GM), typed Arabic search → page, reader prev/next/TOC (column + phone sheet ✕), «تنزيل PDF» signed download, last page → mark_guide_read(guide, version) once by itself + «تم الاطلاع على الدليل ✓», ✕ / Esc close, «مين اطّلع على إيه» super/GM only with role group + typed search, no sideways scroll, no errors.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
