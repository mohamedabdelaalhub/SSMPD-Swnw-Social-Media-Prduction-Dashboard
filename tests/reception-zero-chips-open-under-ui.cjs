// Owner reports 2026-11-30 (reception screen, phone), real Chromium as reception at 390 and 1280:
// (a) «متابعات مطلوبة» / «تذكيرات» / «استهلاك أمس» mini-card chips: a count of 0 is neutral grey, the colour (late red / today orange /
//     done green) shows only when the number is above 0 — and it follows live updates (reception-minicards.js .is-zero).
// (b) «تشغيل اليوم» timeline: tapping a name (نجلاء, third in its hour) keeps the pill on its line and opens the details right under that
//     line — the other names of the same hour do not jump; the details come into view. Tapping again closes them (no extra ✕ needed: the
//     pill itself is the toggle, as before).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict'),{chromium}=require('./helpers/page-playwright.cjs');
const S=process.env.ZC_SHOTS;
(async()=>{const b=await chromium.launch({...(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{}),args:['--no-sandbox']});
try{for(const width of [390,1280]){
 // ---------- (a) mini-card chips
 let p=await b.newPage({viewport:{width,height:900}});const errs=[];p.on('pageerror',e=>errs.push(e.message));
 await p.setContent('<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><body><main id="host"><section data-rse>مصاريف</section></main></body></html>');
 await p.addStyleTag({content:fs.readFileSync('assets/css/styles.css','utf8').match(/--c-positive:[^;]+;/)[0].replace(/^/,':root{').concat('}')});
 await p.addStyleTag({content:fs.readFileSync('assets/css/reception-minicards.css','utf8')});
 await p.addScriptTag({content:fs.readFileSync('assets/js/reception/reception-minicards.js','utf8')});
 await p.evaluate(()=>{const host=document.getElementById('host');
  SSMPDMiniCards.slot(host,'fu',1).innerHTML='<h4>متابعات مطلوبة</h4><span class="nums"><span class="n late"><b>0</b> متأخرة</span><span class="n wait"><b>0</b> النهارده</span><span class="n"><b>3</b> خلال أسبوعين</span></span>';
  SSMPDMiniCards.slot(host,'rem',2).innerHTML='<h4>تذكيرات غداً</h4><span class="nums"><span class="n wait"><b>2</b> لسه</span><span class="n ok"><b>0</b> اتبعت</span></span>';
  SSMPDMiniCards.slot(host,'use',3).innerHTML='<h4>استهلاك أمس</h4><span class="nums"><span class="n wait"><b>0</b> ناقص</span><span class="n ok"><b>4</b> اتسجل</span></span>';});
 await p.waitForTimeout(50);
 const col=sel=>p.locator(sel).evaluate(e=>getComputedStyle(e).color);
 const grey=await col('[data-mini="fu"] .n.late');
 assert.equal(grey,'rgb(138, 148, 166)','0 متأخرة is grey, not red');assert.equal(await col('[data-mini="fu"] .n.wait'),grey,'0 النهارده is grey, not orange');
 assert.equal(await col('[data-mini="rem"] .n.ok'),grey,'0 اتبعت is grey');assert.equal(await col('[data-mini="use"] .n.wait'),grey,'0 ناقص is grey');
 assert.equal(await col('[data-mini="rem"] .n.wait'),'rgb(241, 90, 34)','2 لسه keeps its orange');assert.equal(await col('[data-mini="use"] .n.ok'),'rgb(0, 176, 189)','4 اتسجل keeps its positive colour (#00B0BD, owner 2026-11-30)');
 if(S)await p.locator('[data-rx-minirow]').screenshot({path:path.join(S,'chips-after-'+width+'.png')});
 // live update: a late follow-up appears → red; back to 0 → grey
 await p.evaluate(()=>{document.querySelector('[data-mini="fu"] .n.late b').textContent='1';});await p.waitForTimeout(50);
 assert.equal(await col('[data-mini="fu"] .n.late'),'rgb(208, 64, 42)','1 متأخرة turns red');
 await p.evaluate(()=>{document.querySelector('[data-mini="fu"]').innerHTML='<h4>متابعات مطلوبة</h4><span class="nums"><span class="n late"><b>0</b> متأخرة</span></span>';});await p.waitForTimeout(50);
 assert.equal(await col('[data-mini="fu"] .n.late'),grey,'re-rendered 0 is grey again');
 assert.deepEqual(errs,[]);await p.close();
 // ---------- (b) timeline: open under the tapped name
 p=await b.newPage({viewport:{width,height:900},timezoneId:'Africa/Cairo'});p.on('pageerror',e=>errs.push(e.message));
 await p.setContent('<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body style="margin:0"><div id="view-container" style="padding:12px"><main id="host"></main></div></body></html>');
 await p.addStyleTag({content:['styles','dashboard-theme','reception-workspace','today-operations'].map(f=>fs.readFileSync('assets/css/'+f+'.css','utf8')).join('\n')});
 await p.evaluate(()=>{const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const at=new Date(Date.now()+3*3600e3);at.setMinutes(0,0,0);const s=m=>new Date(at.getTime()+m*60000).toISOString();
  const ap=(id,name,m)=>({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. سارة',department:'عيادة',service_name:'كشف',starts_at:s(m),queue_status:'expected',priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_payable_total:0,due_invoices:[]});
  window.__m={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap('2','منى سعيد',0),ap('3','نعمه محمد',5),ap('1','نجلاء زكريا الحضري',10),ap('4','سارة',20)]};
  window.SSMPDAuth={currentAdmin:{id:'u1',role:'reception'}};window.SSMPDRoles={rolesOf:()=>['reception'],hasRole:(a,r)=>r==='reception',hasAnyRole:()=>false};
  window.SSMPDDb={client:{rpc:async n=>n==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(window.__m)),error:null}:{data:null,error:{message:'x'}}}};
  window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};});
 for(const f of ['today/today-operations','today/today-operations-unified'])await p.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await p.evaluate(()=>{const host=document.querySelector('#host');host.innerHTML=window.SSMPDReceptionModules.panel('journey',{host,workspace:'ws1',data:{invoices:[]},modal:()=>null,field:()=>'',select:()=>''});});
 await p.waitForSelector('.journey-hour .journey-chip');
 const box=async id=>(await p.locator('.journey-card[data-appointment="'+id+'"] [data-journey-open]').boundingBox());
 const before={n:await box('1'),m:await box('2'),q:await box('3')};
 await p.locator('.journey-card[data-appointment="1"] [data-journey-open]').click();await p.waitForTimeout(400);
 const after={n:await box('1'),m:await box('2'),q:await box('3')},det=await p.locator('.journey-card[data-appointment="1"] .journey-card-detail').boundingBox();
 assert.equal(Math.round(after.n.y),Math.round(before.n.y),'the tapped pill stays on its line');
 assert.equal(Math.round(after.m.y),Math.round(before.m.y));assert.equal(Math.round(after.q.y),Math.round(before.q.y),'the other names of the hour do not move');
 assert(det&&det.y>=after.n.y+after.n.height-1&&det.y-(after.n.y+after.n.height)<40,'details right under the tapped line');
 assert(det.y>=Math.max(after.m.y+after.m.height,after.q.y+after.q.height)-1,'below the line, not between other names');
 assert(await p.locator('.journey-card[data-appointment="1"] .journey-card-detail').isVisible());
 const vh=await p.evaluate(()=>innerHeight);assert(det.y<vh,'details in view');
 assert.equal(await p.locator('.journey-card[data-appointment="1"] [data-journey-open]').getAttribute('aria-expanded'),'true');
 if(S)await p.screenshot({path:path.join(S,'timeline-after-'+width+'.png')});
 await p.locator('.journey-card[data-appointment="1"] [data-journey-open]').click();await p.waitForTimeout(100);
 assert.equal(await p.locator('.journey-card[data-appointment="1"] .journey-card-detail').isVisible(),false,'tapping the name again closes');
 assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'no sideways scroll @'+width);
 assert.deepEqual(errs,[]);await p.close();}}finally{await b.close();}
 console.log('PASS reception 390/1280: zero-count chips grey (colour only above 0, follows live updates); timeline — tapped name stays on its line, details open right under it and come into view, others do not move, tap again closes');
})().catch(e=>{console.error(e);process.exit(1);});
