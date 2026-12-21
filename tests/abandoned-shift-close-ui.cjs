// ci:fast
// «قفل وردية موظف ساب الشغل» (owner 2026-12-21 «موافق ابنيه»): real Chromium, sample data only, 390 + 1440.
// super_admin: «🔒 قفل (موظف ساب الشغل)» only on EMPTY open shifts of someone else (not on 2,350 / not on my own); the sheet opens
// (lazy today-abandon-shift.js) with real times, ✕ and «رجوع» close it, a short reason is refused locally, «قفل الوردية» sends
// clinic_finance_close_abandoned_shift {p_shift, p_reason} and the row goes away; the amount is on the same side on every open row.
// financial_manager / general_manager: no button. Screenshots → docs/ui-references/screens/2026-12-21-abandoned-shift-close/.
const assert=require('node:assert/strict');
const fs=require('fs'),{chromium}=require('./helpers/page-playwright.cjs');
const css=['styles','dashboard-theme','reception-workspace','today-operations','today-review-inbox'].map(f=>fs.readFileSync('assets/css/'+f+'.css','utf8')).join('\n');
const path=require('path');const OUT=process.env.SHOTS||'';
(async()=>{const b=await chromium.launch(process.env.PW_CHROMIUM?{executablePath:process.env.PW_CHROMIUM}:{});try{for(const [width,role] of [[390,'super_admin'],[1440,'super_admin'],[390,'financial_manager'],[1440,'general_manager']]){const p=await b.newPage({viewport:{width,height:width<500?844:900},timezoneId:'Africa/Cairo',deviceScaleFactor:2});const errs=[];p.on('pageerror',e=>errs.push(e.message));
 await p.route('https://ssmpd.test/**',r=>{const u=new URL(r.request().url()).pathname;if(u!=='/'){const f=require('path').join(process.cwd(),decodeURIComponent(u));return fs.existsSync(f)?r.fulfill({contentType:u.endsWith('.css')?'text/css':'application/javascript',body:fs.readFileSync(f)}):r.fulfill({status:404,body:''});}return r.fulfill({contentType:'text/html',body:'<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><body style="margin:0"><div id="tabs-bar"></div><div id="view-container" style="padding:12px"><main id="host"></main></div></body></html>'});});await p.goto('https://ssmpd.test/');
 await p.addStyleTag({content:css});
 await p.evaluate((ROLE)=>{const day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
  const ago=m=>new Date(Date.now()-m*60000).toISOString();
  const ap=(id,name,q,mins,extra)=>Object.assign({id,patient_id:'p'+id,patient_name:name,file_no:'F'+id,phone:'0100'+id,provider_id:'d1',provider_name:'د. سارة',department:'عيادة',service_name:'كشف',starts_at:ago(mins),queue_status:q,priority:0,wait_minutes:0,can_view_finance:true,patient_due:0,patient_payable_total:0,due_invoices:[]},extra||{});
  window.__m={day,settings:{max_wait_minutes:20},can_view_finance:true,doctor_sessions:[],help_requests:[],events:[],outbox:[],appointments:[ap('1','محمود عبد اللطيف','waiting',60,{wait_minutes:44,visit_id:'v1'}),ap('2','عزه عبد الحميد','expected',-30),ap('3','شهاب الدين ابراهيم','completed',120,{visit_id:'v3'}),ap('4','نجلاء حسن','expected',-90)]};
  const sh=i=>({id:'f'+i,register:'خزنة الاستقبال',cashier:['منار','مازن','هالة','أحمد','سارة'][i%5],closed_at:ago(i<2?60*30:60*(i+1)),counted:1000*i,expected:1000*i,difference:i===3?-50:0,mine:false,rpc:'clinic_reception_command',action:'shift_review',target_id:'r'+i,workspace_id:'ws1'});
  window.__inbox={visible:true,can_review:true,treasury:{configured:true,balance:17998,shift:{custodian:'محمود عبدالعال'},count:{last_count:{at:ago(600),difference:0}}},shifts:Array.from({length:2},(_,i)=>sh(i+1)),open_shifts:[{id:'fc337a3d',register:'خزينة مريم',cashier:'مريم (موظفة سابقة)',opened_at:ago(60*38),expected:0,mine:false},{id:'dae0a687',register:'خزينة مريم — الحسابات',cashier:'مريم (موظفة سابقة)',opened_at:ago(60*38),expected:0,mine:false},{id:'x3',register:'خزنة الاستقبال',cashier:'منار',opened_at:ago(180),expected:2350,mine:false},{id:'x4',register:'خزنة الاستقبال 2',cashier:'سوبر أدمن',opened_at:ago(30),expected:0,mine:true}],handovers:[],requests:[],counts:{total:10}};
  window.SSMPDAuth={currentAdmin:{id:'u1',role:ROLE}};window.SSMPDRoles={rolesOf:()=>[ROLE],hasRole:(a,r)=>r===ROLE,hasAnyRole:()=>true};
  window.__calls=[];window.SSMPDLazy={css:()=>Promise.resolve(),script:a=>Promise.all(a.map(u=>new Promise((ok,no)=>{const t=document.createElement('script');t.src='/'+u;t.onload=ok;t.onerror=()=>no(new Error('load '+u));document.head.appendChild(t);})))};
  window.SSMPDDb={client:{rpc:async(n,a)=>(window.__calls.push([n,a]),n==='clinic_finance_close_abandoned_shift')?(window.__inbox.open_shifts=window.__inbox.open_shifts.filter(x=>x.id!==a.p_shift),{data:{closed_shift:a.p_shift},error:null}):n==='clinic_reception_journey_hub_snapshot'?{data:JSON.parse(JSON.stringify(window.__m)),error:null}:n==='clinic_review_inbox'?{data:JSON.parse(JSON.stringify(window.__inbox)),error:null}:{data:null,error:{message:'x'}}}};
  window.SSMPDReceptionModules={sections:()=>[],panel:()=>'',act:()=>false,bookingFields:()=>'',bookingWire:()=>{}};},role);
 for(const f of ['today/today-operations','today/today-operations-unified'])await p.addScriptTag({content:fs.readFileSync('assets/js/'+f+'.js','utf8')});
 await p.evaluate(()=>{const host=document.querySelector('#host');host.innerHTML=window.SSMPDReceptionModules.panel('journey',{host,workspace:'ws1',data:{invoices:[]},modal:()=>null,field:()=>'',select:()=>''});});
 await p.waitForSelector('.journey-hour .journey-chip');
 await p.addScriptTag({content:fs.readFileSync('assets/js/today/today-review-inbox.js','utf8')});
 await p.locator('[data-tri-fold-toggle]').click();await p.waitForTimeout(300);
 await p.locator('[data-tri-grp="shifts"]').click();await p.waitForTimeout(300);

 const rows=p.locator('[data-tri-shifts] .tri-open');assert.equal(await rows.count(),4,'4 open shifts');
 // the amount sits on the same (end) side of the first line on every open row
 const ax=await rows.evaluateAll(l=>l.map(r=>{const a=r.querySelector('.tri-amt').getBoundingClientRect(),n=r.querySelector('.tri-oname').getBoundingClientRect(),b=r.getBoundingClientRect();return {left:Math.round(a.left-b.left),top:Math.round(a.top-n.top)};}));
 assert(ax.every(x=>x.left===ax[0].left&&Math.abs(x.top)<=4),'amount same place on every row @'+width+': '+JSON.stringify(ax));
 const btns=p.locator('[data-tri-abandon]');
 if(role!=='super_admin'){assert.equal(await btns.count(),0,'no button for '+role);if(errs.length)throw new Error(errs.join('\n'));await p.close();continue;}
 assert.deepEqual(await btns.evaluateAll(l=>l.map(b=>b.getAttribute('data-tri-abandon'))),['fc337a3d','dae0a687'],'only empty, not mine');
 assert.match(await btns.first().innerText(),/🔒 قفل \(موظف ساب الشغل\)/);
 if(OUT){await p.locator('[data-tri-shifts]').scrollIntoViewIfNeeded();await p.screenshot({path:path.join(OUT,width+'-1-row-button.png')});}
 await btns.first().click();const m=p.locator('.tri-modal.tri-ab-modal');await m.waitFor();
 const sum=await m.locator('.tri-ab-sum').innerText();assert(/خزينة مريم/.test(sum)&&/مريم \(موظفة سابقة\)/.test(sum)&&/مفتوحة من/.test(sum),'summary: '+sum);
 assert(!/[٠-٩]/.test(await m.innerText()),'English digits only');
 const bb=await m.locator('.tri-box').boundingBox();assert(bb.x>=0&&bb.x+bb.width<=width+1,'sheet on screen @'+width);
 await m.locator('[data-tri-x]').click();assert.equal(await p.locator('.tri-ab-modal').count(),0,'✕ closes');
 await btns.first().click();await m.waitFor();await m.locator('[data-tri-cancel]').click();assert.equal(await p.locator('.tri-ab-modal').count(),0,'«رجوع» closes');
 await btns.first().click();await m.waitFor();
 await m.locator('[data-ab-reason]').fill('ا');await m.locator('[data-ab-go]').click();assert.match(await m.locator('[data-tri-err]').innerText(),/3 حروف/);
 assert.equal((await p.evaluate(()=>window.__calls)).filter(c=>c[0]==='clinic_finance_close_abandoned_shift').length,0,'nothing sent');
 await m.locator('[data-ab-reason]').fill('الموظفة سابت الشغل والوردية فاضية');
assert(await m.locator('[data-tri-err]').isHidden(),'typing clears the error');
 if(OUT)await p.screenshot({path:path.join(OUT,width+'-2-confirm-sheet.png')});
 await m.locator('[data-ab-go]').click();await p.waitForTimeout(300);
 const sent=(await p.evaluate(()=>window.__calls)).filter(c=>c[0]==='clinic_finance_close_abandoned_shift');
 assert.deepEqual(sent,[['clinic_finance_close_abandoned_shift',{p_shift:'fc337a3d',p_reason:'الموظفة سابت الشغل والوردية فاضية'}]]);
 assert.equal(await p.locator('.tri-ab-modal').count(),0,'sheet closed');assert.equal(await p.locator('[data-tri-open="fc337a3d"]').count(),0,'row gone');
 if(errs.length)throw new Error(errs.join('\n'));await p.close();}}finally{await b.close();}console.log('PASS abandoned shift close UI: super admin only on empty not-mine rows, sheet ✕/رجوع, reason checked, RPC args exact, row removed, amount aligned');process.exit(0);})().catch(e=>{console.error(e);process.exit(1);});
