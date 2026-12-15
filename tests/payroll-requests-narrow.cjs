// ci:fast
// «المرتبات والسلف» on a narrow screen (owner 2026-12-15 «تعديل الشكل»): the «الطلبات» / «محتاج منك» / «الموظفين» lists stack as cards
// whenever the LIST is narrow (container query) — a 390px phone AND a 680px content column on a 1024px screen (side rail / zoom), where
// the desktop columns used to squeeze the description to 0px (475px rows, amount over the text, status far left). Real Chromium, the real
// finance-controls chain and finance-today.css. Checks: no row taller than 200px, description ≥ 140px wide and not under the amount,
// status chip on the amount's line, the long reference wraps inside the card, no horizontal overflow; desktop (1280) keeps its columns;
// every button is still there and opens its window (rule 11).
const fs=require('node:fs'),path=require('node:path'),http=require('node:http'),assert=require('node:assert/strict');const {chromium}=require('./helpers/page-playwright.cjs');const root=path.resolve(__dirname,'..');
const ME='00000000-0000-4000-8000-000000000003',X='00000000-0000-4000-8000-000000000009';
const D={me:ME,can_create:true,can_review:true,active_shifts:[],
 employee_balances:[{subject:'EMP-000004',name:'منى سعيد',due:5200,advance:0,pending:1},{subject:'EMP-000006',name:null,due:4800,advance:1000,pending:0},{subject:'EMP-000001',name:null,due:0,advance:0,pending:0},{subject:'EMP-000003',name:'أ. سامح',due:0,advance:0,pending:0},{subject:'EMP-000008',name:'هبة محمود',due:0,advance:0,pending:1}],
 employment_contracts:[{id:'c6',subject:'EMP-000006',amount:4800,status:'approved',payload:{employee_name:'أحمد فتحي'}}],
 business_requests:[{id:'q1',kind:'advance',subject:'EMP-000008',reference:'ADV-1',amount:1500,status:'pending',created_by:X,payload:{note:'سلفة طارئة'}},{id:'q2',kind:'payroll',subject:'EMP-000004',reference:'PAY-1',amount:5200,status:'approved',created_by:X,payload:{note:'مرتب نوفمبر'},created_at:'2026-11-20T10:00:00Z'},{id:'q3',kind:'employment',subject:'EMP-000060',reference:'EMP-000060-EMPLOYMENT-2026-11',amount:12000,status:'approved',created_by:X,payload:{employee_name:'سارة محمود عبدالعزيز',note:'استيراد بيانات الموظفين (تقرير شروق + تقرير محمود) — موافقة المالك 2026-11-15'},created_at:'2026-11-15T10:00:00Z'}]};
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/assets/css/styles.css"><link rel="stylesheet" href="/assets/css/finance-cash.css"><link rel="stylesheet" href="/assets/css/finance-today.css"></head><body><main id="root" style="padding:16px"></main><script>if(location.hash==='#narrow')document.getElementById('root').style.width='680px';</script><script>
window.D=${JSON.stringify(D)};window.SSMPDAuth={currentAdmin:{id:'${ME}'}};window.SSMPDToast={show(){},error(){}};window.SSMPDDb={client:{rpc:async()=>({data:null})}};
window.draw=function(){var h=SSMPDFinanceCash.helpers,r=document.getElementById('root');r.innerHTML=SSMPDFinanceControls.panel('payroll',D,h);r.querySelectorAll('[data-fin-action]').forEach(function(b){b.onclick=function(){document.querySelectorAll('.fc-modal').forEach(function(m){m.remove();});SSMPDFinanceControls.act(b.dataset.finAction,b.dataset.id,D,h);};});};
</script>${['finance/finance-controls','finance/finance-business','finance/finance-treasury','finance/ledger-editor','finance/accountant-workspace','finance/finance-statement-import','finance/finance-account-statements','finance/finance-labels','finance/finance-cash'].map(f=>'<script src="/assets/js/'+f+'.js"></script>').join('')}</body></html>`;
(async()=>{const server=http.createServer((req,res)=>{const u=req.url.split('?')[0];if(u==='/'){res.setHeader('content-type','text/html; charset=utf-8');return res.end(html);}const p=path.join(root,u);if(!p.startsWith(root)||!fs.existsSync(p)){res.statusCode=404;return res.end();}res.setHeader('content-type',p.endsWith('.css')?'text/css; charset=utf-8':'text/javascript; charset=utf-8');res.end(fs.readFileSync(p));}).listen(0);
const browser=await chromium.launch({args:['--no-sandbox']});const shots=process.env.PR_SHOTS;
try{for(const [width,hash] of [[390,''],[1024,'#narrow'],[1280,'']]){const page=await browser.newPage({viewport:{width,height:900}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.goto('http://localhost:'+server.address().port+'/'+hash);await page.evaluate(()=>draw());
 const label=width+(hash?' narrow':'');
 const rows=await page.$$eval('[data-pr-reqs] .fc-ho, [data-pr-need] .fc-ho',rs=>rs.map(r=>{const b=x=>x?x.getBoundingClientRect():null,w=b(r.querySelector('.fc-ho-w')),m=b(r.querySelector('.fc-ho-m')),s=b(r.querySelector('.fc-ho-s'));
   return {h:r.getBoundingClientRect().height,cols:getComputedStyle(r).gridTemplateColumns.split(' ').length,ww:w.width,wBottom:w.bottom,mTop:m.top,mMid:(m.top+m.bottom)/2,sMid:s?(s.top+s.bottom)/2:null,sw:r.scrollWidth,cw:r.clientWidth};}));
 assert.equal(rows.length,3,label+': 2 requests + 1 «محتاج منك»');
 if(width===1280){for(const r of rows)assert.equal(r.cols,5,label+': desktop keeps its 5 columns');}
 else for(const r of rows){
  assert(r.h<200,label+': row height '+r.h);assert(r.ww>=140,label+': description width '+r.ww);
  assert(r.wBottom<=r.mTop+1,label+': the amount sits below the name / description, not on top of it');
  assert(r.sMid!==null&&Math.abs(r.sMid-r.mMid)<14,label+': the status chip is on the amount\'s line');
  assert(r.sw<=r.cw+1,label+': nothing sticks out of the card');}
 // the employees list too
 const emp=await page.$$eval('[data-pr-list] .fc-pr:not([hidden])',rs=>rs.map(r=>({h:r.getBoundingClientRect().height,sw:r.scrollWidth,cw:r.clientWidth})));
 for(const r of emp){assert(r.h<200,label+': employee row '+r.h);assert(r.sw<=r.cw+1);}
 assert.match(await page.locator('[data-pr-reqs]').innerText(),/EMP-000060-EMPLOYMENT-2026-11/,'the long reference is shown (wrapped), not cut');
 const size=await page.evaluate(()=>({w:innerWidth,s:document.documentElement.scrollWidth}));assert(size.s<=size.w+1,label+': no horizontal page scroll');
 if(shots)await page.screenshot({path:path.join(shots,'pr-narrow-'+label.replace(' ','-')+'.png'),fullPage:true});
 // every button still there and working (rule 11)
 for(const t of ['طلب صرف مرتب','سجّل عقد أو مرتب أو سلفة','راجع','اعرض الكل'])assert.equal(await page.getByRole('button',{name:t}).count()>=1,true,label+': button «'+t+'»');
 await page.click('[data-pr-need] [data-fin-action="business-review"]');await page.waitForSelector('.fc-modal');
 assert(await page.locator('.fc-modal [data-close], .fc-modal .modal-close, .fc-modal button:has-text("✕"), .fc-modal button:has-text("إلغاء")').count()>=1,label+': the window has a close');
 await page.evaluate(()=>document.querySelectorAll('.fc-modal').forEach(m=>m.remove()));
 await page.click('[data-pr-all]');assert.equal(await page.locator('[data-pr-all]').innerText(),'اخفي اللي رصيدهم صفر');
 assert.deepEqual(errors,[]);await page.close();}
 console.log('PASS payroll lists on a narrow screen: 390px phone and a 680px column on a 1024px screen stack as cards (rows < 200px, description ≥ 140px and above the amount, status on the amount line, long reference wrapped, no overflow); desktop keeps 5 columns; every button still there');
}finally{await browser.close();server.close();}})().catch(e=>{console.error(e);process.exit(1);});
