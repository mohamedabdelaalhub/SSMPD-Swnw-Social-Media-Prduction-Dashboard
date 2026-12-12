// «عايز شريط الايام دا سكرول يعني لما اسحبه يمين وشمال يجيبلي الايام» (owner 2026-12-09). Real reception-workspace.js + CSS, PGlite
// reception backend, super admin, 390 (phone, touch) and 1280 (mouse). The week strip of «الحجز والاستقبال»:
//   · today selected and centred on open; today outlined, the dot on a day with bookings, 7 days fill the width;
//   · RTL: yesterday is to the RIGHT of today, tomorrow to the LEFT;
//   · scrolling to the end (later days) adds more days; scrolling to the start (earlier days) adds days BEFORE without moving what is
//     on screen; a far day (+40) is reachable and tapping it selects it (the timeline loads that week);
//   · desktop: a mouse drag scrolls without selecting; the wheel scrolls the days; the week arrows still work; no page sideways scroll.
// STRIP_SHOTS=<dir> saves screenshots.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs'),boot=require('./helpers/reception.cjs');
const cairoDay=(t)=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
const add=(d,n)=>{const x=new Date(d+'T12:00:00Z');x.setUTCDate(x.getUTCDate()+n);return x.toISOString().slice(0,10);};
const SHOTS=process.env.STRIP_SHOTS||'';
(async()=>{const browser=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});try{for(const width of [390,1280]){
 const phone=width<500,{db,rpc}=await boot(['booking_confirm_duration']);
 const today=cairoDay(new Date());
 const at=(day,hhmm)=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+day.slice(0,4),+day.slice(5,7)-1,+day.slice(8,10),h-2,m)).toISOString();};
 const w=await rpc('clinic_reception_bootstrap');const snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});
 const provider=snap.providers[0].id,service=snap.services.find(s=>s.code==='CONSULT').id,p1=snap.patients[0].id;let k=300;const key=()=>'62000000-0000-4000-8000-'+String(++k).padStart(12,'0');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:key()});
 await cmd('availability',{provider_id:provider,starts_at:at(today,'08:00'),ends_at:at(today,'18:00')});await cmd('book',{patient_id:p1,provider_id:provider,service_id:service,starts_at:at(today,'11:00')});
 const ctx=await browser.newContext({viewport:{width,height:900},isMobile:phone,hasTouch:phone,timezoneId:'Africa/Cairo',deviceScaleFactor:SHOTS?2:1}),page=await ctx.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.clock.setFixedTime(new Date(at(today,'10:05')));
 await page.exposeFunction('rxRpc',rpc);await page.route('https://reception.test/',r=>r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><main id="root" style="padding:16px 16px 1400px"></main></html>'}));await page.goto('https://reception.test/');
 for(const f of ['styles','finance-cash','reception-workspace','dashboard-glass'])await page.addStyleTag({content:fs.readFileSync('assets/css/'+f+'.css','utf8')});
 await page.addScriptTag({content:`window.SSMPDAuth={currentAdmin:{id:'me',role:'super_admin'}};window.SSMPDRoles={canSeeTab:()=>true};window.SSMPDDb={receptionBootstrap:()=>rxRpc('clinic_reception_bootstrap'),receptionSnapshot:(w,f,t)=>rxRpc('clinic_reception_snapshot',{p_workspace:w,p_from:f,p_to:t}).then(r=>Object.assign(r,{closures:[]})),receptionCommand:(w,a,p,k)=>rxRpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:k})};`});
 await page.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-workspace.js','utf8')});await page.evaluate(()=>SSMPDReception.render(document.querySelector('#root')));await page.waitForSelector('[data-rx-section]');await page.locator('[data-guide-skip]').click();
 await page.locator('[data-rx-section="appointments"]').click();await page.waitForSelector('[data-tl-strip] .rx-tl-wd.on');
 const box=(d)=>page.evaluate(d=>{const b=document.querySelector(`[data-tl-strip] .rx-tl-wd[data-id="${d}"]`);if(!b)return null;const r=b.getBoundingClientRect();return {l:r.left,r:r.right,c:r.left+r.width/2,w:r.width};},d);
 const strip=()=>page.evaluate(()=>{const s=document.querySelector('[data-tl-strip]'),r=s.getBoundingClientRect();return {l:r.left,r:r.right,c:r.left+r.width/2,n:s.querySelectorAll('.rx-tl-wd').length,from:s.dataset.from,to:s.dataset.to,sl:s.scrollLeft};});
 // centred today, RTL order, today / dot
 let s0=strip(),t0=await box(today);s0=await s0;assert.equal(await page.locator('[data-tl-strip] .rx-tl-wd.on').getAttribute('data-id'),today);
 assert(Math.abs(t0.c-s0.c)<=t0.w,width+': today centred ('+Math.round(t0.c)+' vs '+Math.round(s0.c)+')');
 const y=await box(add(today,-1)),tm=await box(add(today,1));assert(y.c>t0.c&&tm.c<t0.c,'RTL: yesterday right, tomorrow left');
 assert(/\btoday\b/.test(await page.locator(`[data-tl-strip] .rx-tl-wd[data-id="${today}"]`).getAttribute('class')),'today class (outline)');
 assert.equal(await page.locator(`[data-tl-strip] .rx-tl-wd[data-id="${today}"] i`).isHidden(),false,'dot on today (has a booking)');
 const vis=await page.evaluate(()=>{const s=document.querySelector('[data-tl-strip]'),r=s.getBoundingClientRect();return [...s.querySelectorAll('.rx-tl-wd')].filter(b=>{const q=b.getBoundingClientRect();return q.left>=r.left-1&&q.right<=r.right+1;}).length;});assert(vis>=6&&vis<=7,'7 days fill the width: '+vis);
 if(SHOTS&&phone){await page.locator('[data-tl] .rx-tl-head').evaluate(e=>e.scrollIntoView({block:'start'}));await page.screenshot({path:path.join(SHOTS,'strip-open.png'),clip:{x:0,y:0,width,height:520}});}
 // swipe to the later end → more days appended
 const n0=s0.n,to0=s0.to;
 await page.evaluate(()=>{const s=document.querySelector('[data-tl-strip]');s.scrollLeft=-(s.scrollWidth);s.dispatchEvent(new Event('scroll'));});
 await page.waitForFunction(t=>document.querySelector('[data-tl-strip]').dataset.to>t,to0);
 let s1=await strip();assert(s1.n>n0&&s1.to>to0,'later days added: '+s1.to);
 // the start (earlier days): days added before, what is on screen does not jump
 await page.evaluate(()=>{const s=document.querySelector('[data-tl-strip]');s.scrollLeft=0;});await page.waitForTimeout(50);
 const from0=(await strip()).from,anchor=await page.evaluate(()=>{const s=document.querySelector('[data-tl-strip]'),r=s.getBoundingClientRect();const b=[...s.querySelectorAll('.rx-tl-wd')].find(x=>{const q=x.getBoundingClientRect();return q.left>=r.left&&q.right<=r.right;});return b.dataset.id;});
 const a0=await box(anchor);await page.evaluate(()=>document.querySelector('[data-tl-strip]').dispatchEvent(new Event('scroll')));
 await page.waitForFunction(f=>document.querySelector('[data-tl-strip]').dataset.from<f,from0);
 const a1=await box(anchor);assert(Math.abs(a1.c-a0.c)<=2,'what is on screen stays put after adding earlier days ('+Math.round(a0.c)+' → '+Math.round(a1.c)+')');
 assert((await strip()).from<from0,'earlier days added');
 // a far day: +40 → tap selects it, the timeline loads that week
 const far=add(today,40);await page.evaluate(d=>{const s=document.querySelector('[data-tl-strip]');s.scrollLeft=-(s.scrollWidth);s.dispatchEvent(new Event('scroll'));},far);
 await page.waitForFunction(d=>!!document.querySelector(`[data-tl-strip] .rx-tl-wd[data-id="${d}"]`),far);
 await page.evaluate(d=>document.querySelector(`[data-tl-strip] .rx-tl-wd[data-id="${d}"]`).scrollIntoView({inline:'center',block:'nearest'}),far);
 await page.locator(`[data-tl-strip] .rx-tl-wd[data-id="${far}"]`).click();
 await page.waitForFunction(d=>{const o=document.querySelector('[data-tl-strip] .rx-tl-wd.on');return o&&o.dataset.id===d;},far);
 const fb=await box(far),fs2=await strip();assert(Math.abs(fb.c-fs2.c)<=fb.w,'the picked day is centred after the redraw');
 assert.match(await page.locator('.rx-tl-title').textContent(),/[^\s]/);
 if(SHOTS&&phone){await page.locator('[data-tl] .rx-tl-head').evaluate(e=>e.scrollIntoView({block:'start'}));await page.screenshot({path:path.join(SHOTS,'strip-far.png'),clip:{x:0,y:0,width,height:520}});}
 // arrows still there and working (previous week)
 const prev=page.locator('.rx-tl-arrow[aria-label="الأسبوع اللي فات"]');assert.equal(await prev.count(),1);await prev.click();
 await page.waitForFunction(d=>{const o=document.querySelector('[data-tl-strip] .rx-tl-wd.on');return o&&o.dataset.id<d;},far);
 if(!phone){
  // mouse drag scrolls and does NOT select
  const on0=await page.locator('[data-tl-strip] .rx-tl-wd.on').getAttribute('data-id'),sl0=(await strip()).sl,sr=await strip();
  await page.mouse.move(sr.c,(await page.locator('[data-tl-strip]').boundingBox()).y+30);await page.mouse.down();await page.mouse.move(sr.c+180,(await page.locator('[data-tl-strip]').boundingBox()).y+30,{steps:8});await page.mouse.up();
  await page.waitForTimeout(150);assert.notEqual((await strip()).sl,sl0,'drag scrolls');assert.equal(await page.locator('[data-tl-strip] .rx-tl-wd.on').getAttribute('data-id'),on0,'a drag does not select a day');
  // wheel scrolls the days
  const sl1=(await strip()).sl;await page.locator('[data-tl-strip]').hover();await page.mouse.wheel(0,240);await page.waitForTimeout(150);assert.notEqual((await strip()).sl,sl1,'wheel scrolls the days');
 }
 assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth+1),width+': no page sideways scroll');
 assert.deepEqual(errors,[]);await ctx.close();await db.close();}
 console.log('PASS reception day strip swipe (390 / 1280): today centred, RTL order, 7 fill the width, more days added at both ends without a jump, far day selectable, arrows kept, mouse drag + wheel on desktop, no page overflow.');
}finally{await browser.close();}})().catch(e=>{console.error(e);process.exitCode=1;});
