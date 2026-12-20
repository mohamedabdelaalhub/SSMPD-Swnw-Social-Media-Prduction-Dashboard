// ci:fast
// «للمراجعة النهاردة» (today-review-inbox.js) — batch 4, inventory (mig 20261220010000): staff supply request, purchase / issue request,
// store-to-store transfer (the reviewer's lane), submitted stock count (approve only), imported opening balance. The approver approves / rejects
// each and it goes to its EXISTING RPC with the arguments its own inventory screen sends; blocked → reason (+ «رفض» where the RPC has one);
// own row no buttons; ✕ (rule 10); English digits. Sample data only.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');const {JSDOM}=require('./helpers/page-jsdom.cjs');
const src=fs.readFileSync(path.join(__dirname,'..','assets','js','today/today-review-inbox.js'),'utf8');
const now=()=>new Date().toISOString();
function fixture(){const b={at:now(),by:'أمين المخزن',mine:false,approve_blocked:null,note_required:true};return {visible:true,can_review:true,treasury:{configured:true,balance:1000,shift:{custodian:'محمود'},count:{last_count:{at:now(),difference:0}}},
 shifts:[],open_shifts:[],handovers:[],
 requests:[
  {...b,source:'inv_supply',kind:'supply',id:'s1',amount:120,store:'فرع 1 / مخزن التمريض',items:'جوانتي × 2 علبة، شاش × 5 لفة',reason:'نقص في الوردية'},
  {...b,source:'inv_supply',kind:'supply',id:'s2',amount:60,store:'فرع 1 / مخزن التمريض',items:'سرنجة × 100 قطعة',approve_blocked:'الرصيد غير المنتهي في المخزن لا يكفي للصرف'},
  {...b,source:'inv_request',kind:'purchase',id:'r1',amount:3500,supplier:'مورد تجريبي',items:'كحول × 10 زجاجة'},
  {...b,source:'inv_request',kind:'issue',id:'r2',amount:200,items:'قطن × 4 لفة'},
  {...b,source:'inv_transfer',kind:'manager',lane:'manager',action:'manager',id:'t1',amount:450,from:'المخزن الرئيسي المركزي',to:'فرع 1 / مخزن التمريض',items:'شاش × 20 لفة',other_signed:true},
  {...b,source:'inv_count',kind:'count',id:'c1',amount:75,name:'جرد ديسمبر',store:'فرع 1 / مخزن التمريض',lines:42,diffs:3,note_required:false,approve_only:true},
  {...b,source:'inv_count',kind:'count',id:'c2',amount:0,name:'جرد ناقص',store:'المخزن الرئيسي المركزي',lines:10,diffs:1,note_required:false,approve_only:true,approve_blocked:'الجرد غير مكتمل أو فروقه مع الحركات اللاحقة ستسبب رصيدًا سالبًا — راجعه من شاشة المخزن'},
  {...b,source:'inv_import',kind:'opening',id:'i1',amount:9800,store:'فرع 2 / الصيدلية',file:'opening.xlsx',rows:57,as_of:'2026-12-01T00:00:00Z',note_required:false},
  {...b,source:'inv_supply',kind:'supply',id:'s3',amount:10,store:'فرع 1 / مخزن التمريض',items:'قطن × 1 لفة',mine:true,by:'أنا'}],
 counts:{requests:8,total:8}};}
const tick=(ms)=>new Promise(r=>setTimeout(r,ms||30));
async function run(role,data){
 const dom=new JSDOM('<!doctype html><html><body><div id="tabs-bar"><button class="tab-btn" data-tab="reception_services">خدمات العيادات الخارجية</button></div><section><div data-journey-root><div class="journey-top"><div class="journey-top-row"><h2>تشغيل اليوم</h2><span class="journey-top-gap"></span></div></div><div data-journey-staff-host></div></div></section></body></html>',{runScripts:'outside-only',pretendToBeVisual:true,url:'https://ssmpd.test/'});
 const w=dom.window,calls=[];let current=data;
 w.SSMPDAuth={currentAdmin:{id:'a1',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show:()=>{},error:()=>{}};
 w.SSMPDDb={client:{rpc:(n,a)=>{calls.push([n,JSON.parse(JSON.stringify(a||{}))]);if(n==='clinic_review_inbox')return Promise.resolve({data:current,error:null});return Promise.resolve({data:null,error:null});}}};
 w.eval(src);await tick();
 const fold=w.document.querySelector('[data-tri-fold-toggle]');if(fold&&fold.getAttribute('aria-expanded')==='false')fold.click();
 const g=w.document.querySelector('[data-tri-grp="requests"]');if(g&&g.getAttribute('aria-expanded')==='false')g.click();
 return {w,d:w.document,calls,set:v=>{current=v;}};
}
async function submit(t,note){const f=t.d.querySelector('.tri-modal form');if(f.elements.note)f.elements.note.value=note;f.dispatchEvent(new t.w.Event('submit',{cancelable:true}));await tick();}
const item=(t,k)=>t.d.querySelector('[data-tri-item="'+k+'"]');
const last=(t,n)=>t.calls.filter(c=>c[0]===n).pop();
const EXP={
 'inv_supply:s1':[/طلب مستلزمات — فرع 1 \/ مخزن التمريض/,/جوانتي × 2 علبة، شاش × 5 لفة/,'inventory_supply_process',(ok,n,c)=>assert.deepEqual(c,{p_id:'s1',p_action:ok?'dispatch':'reject',p_note:ok?'':n})],
 'inv_request:r1':[/طلب شراء — مورد تجريبي/,/كحول × 10 زجاجة/,'inventory_review_request',(ok,n,c)=>assert.deepEqual(c,{p_id:'r1',p_approve:ok,p_note:n})],
 'inv_transfer:t1':[/تحويل مخزني — المخزن الرئيسي المركزي ← فرع 1 \/ مخزن التمريض/,/موافقة المدير \(الموافقة الأخرى تمت\) · شاش × 20 لفة/,'inventory_review_transfer',(ok,n,c)=>assert.deepEqual(c,{p_id:'t1',p_lane:'manager',p_approve:ok,p_note:n})],
 'inv_import:i1':[/رصيد افتتاحي مستورد — فرع 2 \/ الصيدلية/,/opening.xlsx · 57 سطر · بتاريخ 2026-12-01/,'inventory_approve_import',(ok,n,c)=>assert.deepEqual(c,{p_id:'i1',p_approve:ok})]};
(async()=>{
 let t=await run('general_manager',fixture());
 const reqs=t.d.querySelector('[data-tri-grp-sec="requests"]');assert(reqs,'requests group');
 assert(!/نوع طلب غير معروف/.test(t.d.body.textContent));assert(!/[٠-٩]/.test(reqs.textContent),'English digits');
 for(const [k,[ti,su]] of Object.entries(EXP)){const el=item(t,k);assert(el,k+' listed');assert.match(el.textContent,ti,k+' title');assert.match(el.textContent,su,k+' subject');}
 assert.match(item(t,'inv_request:r2').textContent,/طلب صرف من المخزن الرئيسي/);
 // count: approve only (the RPC has no reject)
 const c1=item(t,'inv_count:c1');assert.match(c1.textContent,/اعتماد جرد — جرد ديسمبر/);assert.match(c1.textContent,/42 صنف · 3 بفرق/);
 assert(c1.querySelector('[data-tri-do="approve"]'),'count approve');assert(!c1.querySelector('[data-tri-do="reject"]'),'count: no reject');
 const c2=item(t,'inv_count:c2');assert(!c2.querySelector('[data-tri-do]'),'blocked count: no buttons');assert.match(c2.querySelector('[data-tri-blocked]').textContent,/الجرد غير مكتمل/);
 const s2=item(t,'inv_supply:s2');assert(!s2.querySelector('[data-tri-do="approve"]'));assert(s2.querySelector('[data-tri-do="reject"]'));assert.match(s2.querySelector('[data-tri-blocked]').textContent,/لا يكفي/);
 const own=item(t,'inv_supply:s3');assert(!own.querySelector('[data-tri-do]')&&/لازم حد تاني/.test(own.textContent),'own row: no buttons');
 item(t,'inv_supply:s1').querySelector('[data-tri-do="approve"]').click();assert.match(t.d.querySelector('.tri-modal').textContent,/تُصرف الكمية كاملة من المخزن فورًا/);
 t.d.querySelector('.tri-modal [data-tri-x]').click();assert(!t.d.querySelector('.tri-modal'),'✕ closes');
 for(const [k,[,,rpcName,check]] of Object.entries(EXP)){
  t=await run('general_manager',fixture());item(t,k).querySelector('[data-tri-do="approve"]').click();await submit(t,'تمام');check(true,'تمام',last(t,rpcName)[1]);
  t=await run('general_manager',fixture());item(t,k).querySelector('[data-tri-do="reject"]').click();await submit(t,'غير مطلوب');check(false,'غير مطلوب',last(t,rpcName)[1]);}
 t=await run('general_manager',fixture());item(t,'inv_count:c1').querySelector('[data-tri-do="approve"]').click();await submit(t,'تمام');
 assert.deepEqual(last(t,'inventory_approve_count')[1],{p_session_id:'c1'});
 console.log('PASS inbox inventory 4: supply / purchase / transfer lane / count (approve only) / import titled, approve / reject to each existing RPC with its own arguments, blocked rows, own row, ✕, digits.');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
