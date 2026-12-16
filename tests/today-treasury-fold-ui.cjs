// «تشغيل اليوم» (owner 2026-11-30): «اقفلي الخزن دي كلها في زرار انا اللي افتحه… ماتخليش الخزن تفصل بين هيدر تشغيل اليوم والتايم لاين».
// Real Chromium, super_admin and financial_manager, 390 and 1280. Sample data only:
// - the treasury cards are in one closed fold «💰 الخزن» BELOW the timeline;
// - the header chip and the bar open it, and «استلام» inside still opens its dialog;
// - the filters are the same compact pills as «الحجز والاستقبال», with a popover that has search and ✕, and the pill's ✕ resets the filter.
const assert=require('node:assert/strict');
const fs=require('fs'),{chromium}=require('./helpers/page-playwright.cjs');
const css=['styles','dashboard-theme','reception-workspace','today-operations','today-review-inbox'].map(f=>fs.readFileSync('assets/css/'+f+'.css','utf8')).join('\n');
(async()=>{const b=await chromium.launch(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{});try{for(const [width,role] of [[390,'super_admin'],[1280,'financial_manager'],[360,'super_admin']]){const p=await b.newPage({viewport:{width,height:900},timezoneId:'Africa/Cairo',deviceScaleFactor:2});const errs=[];p.on('pageerror',e=>errs.push(e.message));
 await p.route('https://ssmpd.test/**',r=>{const u=new URL(r.request().url()).pathname;if(u!=='/'){const f=require('path').join(process.cwd(),decodeURIComponent(u));return fs.existsSync(f)?r.fulfill({contentType:u.endsWith('.css')?'text/css':'application/javascript',body:fs.readFileSync(f)}):r.fulfill({status:404,body:''});}return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body style="margin:0"><div id="tabs-bar"></div><div id="view-container" style="padding:12px"><main id="host"></main></div></body></html>'});});await p.goto('https://ssmpd.test/');
 await p.addStyleTag({content:css});
 await p.evaluate((ROLE)=>{const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ago=m=>new Date(Date.now()-m*60000).toISOString();
  const ap=(id,name,q,mins,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. سارة',department:'عيادة',service_name:'كشف',starts_at:ago(mins),queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_payable_total:0,due_invoices:[]},extra||{});
  window.__m={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap('1','محمود عبد اللطيف','waiting',60,{wait_minutes:44,visit_id:'v1'}),ap('2','عزه عبد الحميد','expected',-30),ap('3','شهاب الدين ابراهيم','completed',120,{visit_id:'v3'}),ap('4','نجلاء حسن','expected',-90)]};
  const sh=i=>({id:'f'+i,register:'خزنة الاستقبال',cashier:['منار','مازن','هالة','أحمد','سارة'][i%5],closed_at:ago(i<2?60*30:60*(i+1)),counted:1000*i,expected:1000*i,difference:i===3?-50:0,mine:false,rpc:'clinic_reception_command',action:'shift_review',target_id:'r'+i,workspace_id:'ws1'});
  window.__inbox={visible:true,can_review:true,treasury:{configured:true,balance:17998,shift:{custodian:'محمود عبدالعال'},count:{last_count:{at:ago(600),difference:0}}},shifts:Array.from({length:10},(_,i)=>sh(i+1)),open_shifts:[],handovers:[],requests:[],counts:{total:10}};
  window.SSMPDAuth={currentAdmin:{id:'u1',role:ROLE}};window.SSMPDRoles={rolesOf:()=>[ROLE],hasRole:(a,r)=>r===ROLE,hasAnyRole:()=>true};
  window.SSMPDDb={client:{rpc:async n=>n==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(window.__m)),error:null}:n==='clinic_review_inbox'?{data:JSON.parse(JSON.stringify(window.__inbox)),error:null}:{data:null,error:{message:'x'}}}};
  window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};},role);
 for(const f of ['today/today-operations','today/today-operations-unified'])await p.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await p.evaluate(()=>{const host=document.querySelector('#host');host.innerHTML=window.SSMPDReceptionModules.panel('journey',{host,workspace:'ws1',data:{invoices:[]},modal:()=>null,field:()=>'',select:()=>''});});
 await p.waitForSelector('.journey-hour .journey-chip');
 await p.addScriptTag({content:fs.readFileSync('assets/js/today/today-review-inbox.js','utf8')});
 await p.waitForTimeout(800);
 const m=await p.evaluate(()=>{const t=document.querySelector('.journey-top').getBoundingClientRect(),c=document.querySelector('.journey-hour .journey-chip').getBoundingClientRect();return Math.round(c.top-t.bottom);});
 assert(m<400,'header → first patient stays close ('+m+'px, was ~1800 with the treasury cards in between) @'+width);
 const fold=p.locator('[data-tri-fold]');assert(await fold.isVisible(),'fold bar shown');assert(await p.locator('[data-review-inbox]').isHidden(),'fold closed by default @'+width);
 assert(await p.evaluate(()=>{const f=document.querySelector('[data-tri-fold]'),b=document.querySelector('[data-journey-board-host]');return !!(b.compareDocumentPosition(f)&Node.DOCUMENT_POSITION_FOLLOWING);}),'fold is BELOW the timeline');
 const bar=p.locator('[data-tri-fold-toggle]');const bt=await bar.innerText();assert(/الرئيسية 17,998/.test(bt)&&/10 مستنية استلام/.test(bt)&&/2 محتاج انتباه/.test(bt),'one-line summary: '+bt);
 assert(await fold.evaluate(e=>e.classList.contains('is-urgent')),'orange when something needs attention');
 const chip=p.locator('.journey-top-row [data-tri-chip]');assert(await chip.isVisible(),'chip in the header @'+width);assert.equal((await chip.locator('b').innerText()).trim(),'10');
 const cb=await chip.boundingBox();assert(cb.x>=0&&cb.x+cb.width<=width,'chip on screen');
 await chip.click();await p.waitForTimeout(400);assert(await p.locator('[data-review-inbox]').isVisible(),'chip opens the fold');
 assert.equal(await p.evaluate(()=>localStorage.getItem('ssmpd.triFold.u1')),'1','remembered');
 // owner «الورديات يا عم، طويلة»: one short line per shift, flagged first, 4 shown, «عرض الكل», search > 9, register once, no «استلام الكل»
 assert(await p.locator('[data-tri-treasury]').isVisible(),'main treasury card visible');assert(await p.locator('[data-tri-shifts]').isHidden(),'shifts group closed');
 const gb=p.locator('[data-tri-grp="shifts"]');const gt=await gb.innerText();assert(/ورديات مستنية استلام/.test(gt)&&/10/.test(gt)&&/⚠ 2/.test(gt),'shifts button: '+gt);
 await gb.click();assert(await p.locator('[data-tri-shifts]').isVisible(),'shifts open on tap');
 const rows=p.locator('[data-tri-shifts] .tri-row');assert.equal(await rows.count(),10);assert.equal(await p.locator('[data-tri-shifts] .tri-row:visible').count(),4,'4 shown @'+width);
 if(width<=420){const hs=await p.locator('[data-tri-shifts] .tri-row:visible').evaluateAll(l=>l.map(e=>e.getBoundingClientRect().height));assert(hs.every(h=>h<=64),'each shift is one short line: '+hs.join(','));}
 const first2=await p.locator('[data-tri-shifts] .tri-row:visible').evaluateAll(l=>l.slice(0,2).map(e=>e.classList.contains('is-flag')));assert.deepEqual(first2,[true,true],'difference / older than a day come first');
 assert.match(await p.locator('[data-tri-shifts] .tri-row.is-flag .tri-neg').first().innerText().catch(()=>''),/عجز 50|أكتر من يوم/);
 assert.equal(await p.locator('[data-tri-shifts] .tri-reg').count(),1,'one register → written once');assert.equal(await p.locator('[data-tri-shifts] .tri-kind').count(),0,'no tag on every line');
 assert.equal(await p.locator('[data-tri-shifts]').getByText('استلام الكل').count(),0,'no «استلام الكل»');
 await p.locator('[data-tri-all]').click();assert.equal(await p.locator('[data-tri-shifts] .tri-row:visible').count(),10,'«عرض الكل (10)»');
 await p.locator('[data-tri-q]').fill('منار');const vis=await p.locator('[data-tri-shifts] .tri-row:visible').count();assert(vis>=1&&vis<10,'name search narrows');await p.locator('[data-tri-q]').fill('');
 await p.locator('[data-tri-all]').click();assert.equal(await p.locator('[data-tri-shifts] .tri-row:visible').count(),4);
 await p.locator('[data-tri-shifts] .tri-row-main').first().click();assert.match(await p.locator('[data-tri-shifts] .tri-details').first().innerText(),/المعدود .* المتوقع/,'tap the line → counted / expected');
 await p.locator('[data-tri-do="approve"]').first().click();assert(await p.locator('.tri-modal').isVisible(),'«استلام» inside still opens its dialog');await p.locator('.tri-modal [data-tri-cancel]').first().click();
 await bar.click();assert(await p.locator('[data-review-inbox]').isHidden(),'bar closes it');
 // filters = same pills as «الحجز والاستقبال»
 assert.equal(await p.evaluate(()=>[...document.querySelectorAll('.journey-tools-filters label')].filter(l=>!l.matches('.rx-tl-search')&&!l.closest('.rx-tl-sr')&&l.getBoundingClientRect().height>2).length),0,'no big «الأطباء/الحالة» labels');
 assert((await p.locator('[data-jp="doctor"]').innerText()).includes('الطبيب: الكل')&&(await p.locator('[data-jp="status"]').innerText()).includes('الحالة: الكل'));
 const all=await p.locator('.journey-hour .journey-chip').count();
 await p.locator('[data-jp="status"]').click();assert(await p.locator('.rx-tl-pop').isVisible(),'popover');const pb=await p.locator('.rx-tl-pop').boundingBox();assert(pb.x>=0&&pb.x+pb.width<=width+1,'popover on screen @'+width);
 await p.locator('[data-jp-q]').fill('الطريق');assert.equal(await p.locator('.rx-tl-popopt:visible').count(),1,'typing filters the options');
 await p.locator('[data-jp-close]').click();assert.equal(await p.locator('.rx-tl-pop').count(),0,'✕ closes');
 await p.locator('[data-jp="status"]').click();await p.locator('[data-jp-v="waiting"]').click();await p.waitForTimeout(200);
 assert.equal(await p.locator('[data-journey-status]').inputValue(),'waiting');assert(await p.locator('[data-jp-wrap="status"]').evaluate(e=>e.classList.contains('is-set')),'active pill coloured');
 assert((await p.locator('.journey-hour .journey-chip').count())<all,'status filter narrows the board');
 await p.locator('[data-jp-clear="status"]').click();await p.waitForTimeout(200);assert.equal(await p.locator('[data-journey-status]').inputValue(),'','✕ resets');assert.equal(await p.locator('.journey-hour .journey-chip').count(),all);
 await p.locator('[data-jp="doctor"]').click();await p.locator('.rx-tl-popopt').nth(1).click();await p.waitForTimeout(300);assert(await p.locator('[data-jp-wrap="doctor"]').evaluate(e=>e.classList.contains('is-set')),'doctor pill set after full re-render');
 assert((await p.locator('[data-jp="doctor"]').innerText()).includes('د. سارة'));await p.locator('[data-jp-clear="doctor"]').click();await p.waitForTimeout(300);
 assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no sideways scroll @'+width);
 await p.waitForSelector('.tds-tiles .tds-tile, .tds-tiles button',{timeout:5000}).catch(()=>{});
 assert(await p.evaluate(()=>[...document.querySelectorAll('.journey-chips .journey-metric')].every(c=>{const r=c.getBoundingClientRect();return r.left>=-0.5&&r.right<=innerWidth+0.5;})),'status chips never cut at the edge @'+width);
 if(width<=520)assert(await p.evaluate(()=>{const t=document.querySelector('.tds-tiles');if(!t)return true;document.body.classList.add('fd-has-dock');const pe=parseFloat(getComputedStyle(t).paddingInlineEnd);document.body.classList.remove('fd-has-dock');return pe>=50;}),'number cards keep clear of the floating shelf @'+width);
 if(process.env.SHOT_DIR)await p.screenshot({path:process.env.SHOT_DIR+'/today-fold-'+width+'.png'});
 assert.deepEqual(errs,[]);
 await p.close();}}finally{await b.close();}
 console.log('PASS «تشغيل اليوم» treasury fold + pills (super_admin 390/360, financial_manager 1280): treasury cards in one closed «💰 الخزن» fold below the timeline (header → first patient <400px), one-line summary, orange when urgent, header chip opens + remembers, «استلام» dialog inside, shifts group a closed button with count/⚠ (main treasury card visible), shifts one short line each (flagged first, 4 + «عرض الكل», name search, register once, no «استلام الكل»), pills with searchable popover/✕/reset, status chips wrap without being cut, number cards clear of the floating shelf on phones, no sideways scroll.');})().catch(e=>{console.error(e);process.exit(1);});
