// ci:fast
// «حجز موعد» header on a phone (owner 2026-12-11, phone screenshot of «حجز سريع — مريض موجود دلوقتي»: the title «حجز موعد» showed one letter
// per line and the ✕ could not be seen). Cause: dashboard-theme.css gives every popup title flex:1 + min-width:0 + overflow-wrap:anywhere and
// every ✕ white (made for the blue popup header); the wizard header is white and, on a phone, back arrow + «شرح النموذج» + «حجز سريع» /
// «رجوع للحجز بالخطوات» + ✕ fill the row, so the title got ~0px and the ✕ was white on white.
// Covers assets/css/reception-booking-wizard.css only. Real «حجز موعد» (helpers/booking-wizard-harness.cjs): reception user, LIVE workspace,
// real server functions. «شرح النموذج» is put in the header exactly as dashboard-help.js does (button.dh-form-help[data-dh-in-head] before ✕),
// because the harness loads the reception scripts only. Widths 1280 / 390 / 360, step mode and «حجز سريع» mode; ✕, «حجز سريع» and
// «رجوع للحجز بالخطوات» are clicked (rule 10: ✕ always visible and working).
const assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),{openBooking}=require('./helpers/booking-wizard-harness.cjs');
const SHOTS=process.env.RECEPTION_QA;
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const width of [1280,390,360]){
 const mobile=width<500,h=await openBooking(browser,{width,height:mobile?844:900,dpr:SHOTS?2:1});const {page,errors}=h,M='.rx-modal';
 await page.locator('[data-rx-section="appointments"]').click();await page.locator('[data-rx-action="book"]').first().click();await page.waitForSelector(`${M} [data-bw-quick]`);
 // «شرح النموذج» in the header, the way dashboard-help.js puts it (enhance → head.insertBefore(b, ✕))
 await page.evaluate(()=>{const head=document.querySelector('.rx-modal .modal-head'),x=head.querySelector('.modal-close'),b=document.createElement('button');b.type='button';b.className='btn dh-form-help';b.dataset.dashboardHelp='1';b.setAttribute('data-dh-in-head','');b.textContent='شرح النموذج';head.insertBefore(b,x);});
 const measure=()=>page.evaluate(()=>{const q=s=>document.querySelector('.rx-modal '+s),r=e=>e.getBoundingClientRect(),h3=q('.modal-head h3'),x=q('.modal-head .modal-close'),back=q('[data-bw-back]'),qb=q('[data-bw-quick]'),help=q('.modal-head .dh-form-help'),sub=q('[data-bw-sub]'),head=q('.modal-head');
  const cs=getComputedStyle(h3),lh=parseFloat(cs.lineHeight)||parseFloat(cs.fontSize)*1.4,box=e=>{const b=r(e);return {x:Math.round(b.left),y:Math.round(b.top),w:Math.round(b.width),h:Math.round(b.height),r:Math.round(b.right),b:Math.round(b.bottom)};};
  const rgb=c=>(c.match(/[\d.]+/g)||[]).slice(0,3).map(Number),lum=c=>{const [R,G,B]=rgb(c).map(v=>{v/=255;return v<=.03928?v/12.92:Math.pow((v+.055)/1.055,2.4);});return .2126*R+.7152*G+.0722*B;};
  const xs=getComputedStyle(x),bgOf=e=>{for(let n=e;n;n=n.parentElement){const c=getComputedStyle(n).backgroundColor;if(c&&!/rgba\(0, 0, 0, 0\)|transparent/.test(c)&&!/,\s*0\)$/.test(c))return c;}return 'rgb(255, 255, 255)';};
  const L1=lum(xs.color),L2=lum(bgOf(x)),contrast=(Math.max(L1,L2)+.05)/(Math.min(L1,L2)+.05);
  return {vw:innerWidth,h3:box(h3),h3Text:h3.textContent.trim(),h3Lines:Math.round(r(h3).height/lh),h3Clipped:h3.scrollWidth>h3.clientWidth+1,x:box(x),back:box(back),qb:box(qb),qbText:qb.textContent.trim(),help:box(help),sub:box(sub),head:box(head),contrast:Math.round(contrast*10)/10};});
 const overlap=(a,b)=>a.x<b.r-1&&b.x<a.r-1&&a.y<b.b-1&&b.y<a.b-1;
 for(const mode of ['steps','quick']){
  if(mode==='quick')await page.locator(`${M} [data-bw-quick]`).click();
  const m=await measure(),tag=`${width} ${mode}: ${JSON.stringify(m)}`;
  assert.equal(m.h3Text,'حجز موعد','title text');
  assert.equal(m.h3Lines,1,'«حجز موعد» on ONE line '+tag);assert(!m.h3Clipped,'title not cut '+tag);assert(m.h3.w>=40,'title has a real width '+tag);
  if(mode==='quick')assert.equal(m.qbText,'رجوع للحجز بالخطوات');
  for(const [n,b] of Object.entries({x:m.x,back:m.back,qb:m.qb,help:m.help}))assert(b.w>0&&b.x>=0&&b.r<=m.vw+1,`${n} on screen `+tag);
  assert(m.contrast>=3,'✕ visible against the header (not white on white) '+tag);
  for(const [a,b] of [['h3','x'],['h3','back'],['h3','qb'],['h3','help'],['qb','help'],['qb','x'],['help','x']])assert(!overlap(m[a],m[b]),`${a} and ${b} do not overlap `+tag);
  assert(m.back.r>=m.head.r-60,'back arrow at the far right '+tag);assert(m.x.x<=m.head.x+60,'✕ at the far left '+tag);
  if(mobile){
   const mid=b=>b.y+b.h/2;assert(Math.abs(mid(m.h3)-mid(m.back))<8&&Math.abs(mid(m.h3)-mid(m.x))<8,'phone row 1 = → · title · ✕ '+tag);
   assert(m.qb.y>=m.h3.b-1&&m.help.y>=m.h3.b-1,'«حجز سريع» and «شرح النموذج» under the title on a phone '+tag);
   assert(m.head.h<=170,'header stays short on a phone '+tag);
  }
  if(SHOTS)await page.screenshot({path:`/tmp/bw-head-${width}-${mode}.png`});
 }
 // back to steps, then ✕ closes (rule 10)
 await page.locator(`${M} [data-bw-quick]`).click();assert.equal((await page.locator(`${M} [data-bw-quick]`).textContent()).trim(),'حجز سريع');
 await page.locator(`${M} .modal-close`).click();await page.waitForFunction(()=>!document.querySelector('.rx-modal [data-bw]')||!document.querySelector('.rx-modal [data-bw]').offsetParent,null,{timeout:5000});
 assert.deepEqual(errors,[],'no page errors '+width);await page.close();
}console.log('PASS booking wizard header (1280/390/360, steps + «حجز سريع»): title «حجز موعد» on one line with a real width, → at the far right, ✕ at the far left and visible (not white on white), phone row 1 = → · title · ✕ with «حجز سريع» + «شرح النموذج» under it, nothing overlaps, ✕ closes.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exit(1);});
