// ci:fast
// «تعديلات الحسابات» (mig 20261206700000) — rules 9/10/12 with the real roles and the data the server returns (live mode):
//  reception (reception-only login): «في غلطة» sheet → type chip + description → 'report'; «ابعت البلاغ» stays disabled until both;
//    the done screen + her report's status; ✕ and «رجوع»; «تصحيح المصدر» / «مبلغ الإيصال» / «طريقة الدفع» hidden for her
//    (source-fix allowed() false, fix-visit-money without the amount option, the requests form without method_fix) — not for the accountant.
//  Mariam (accountant): «بلاغات الغلطات» list + tabs + search typing → 'list' with q; «افتح وعدّل» → context → type → impact from the
//    server → settle required when the patient gets money back → 'prepare' with the exact payload; > 30 days note; «مفيش غلطة» → 'close'.
//  Mahmoud (financial manager): pending row with the impact; «راجع واعتمد» only when can_decide; note required → 'decide' approve / reject.
//  The log tab. Every window has ✕; the page has «← رجوع».
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8');const J=x=>JSON.parse(JSON.stringify(x));const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const AP='a0000000-0000-4000-8000-000000000001',INV='i0000000-0000-4000-8000-000000000001',PAY='p0000000-0000-4000-8000-000000000001';
const IMP={kind:'service_void',credit:600,drawer:0,fee_before:300,fee_after:0,fee_later:300,invoice_before:600,invoice_after:0,
 lines:[{key:'invoice',label:'فاتورة المريض',before:600,after:0},{key:'credit',label:'رصيد المريض',change:600},{key:'drawer',label:'الخزنة',change:0},
  {key:'fee',label:'أتعاب د. قدري',before:300,after:0},{key:'paid',label:'صرف الدكتور',later:300}]};
function row(o){return Object.assign({id:'r1',kind:'service',description:'الخدمة اتسجلت كشف والمفروض استشارة',status:'open',reported_at:'2026-12-06T20:00:00Z',reported_by:'منار',
 appointment_id:AP,visit_no:314,patient:'مريض تجربة',file_no:'F-1',doctor:'د. قدري',service:'كشف',amount:600,can_prepare:true,can_decide:false,can_close:true},o||{});}
function env(role,server){
 const w=new JSDOM('<div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[],seen={back:0,sent:0};
 w.crypto={randomUUID:()=>'11111111-2222-4333-8444-555555555555'};
 w.SSMPDAuth={currentAdmin:{id:'me',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};
 w.SSMPDDb={client:{rpc:(fn,a)=>{calls.push([fn,J(a)]);const r=server(fn,a);return Promise.resolve(r instanceof Error?{error:{message:r.message}}:{data:r});}}};
 w.SSMPDToast={show(){}};w.history.back=()=>{seen.back++;};
 w.SSMPDFinanceControls={panel:()=>'<p>other</p>'};
 w.eval(R('assets/js/reception/reception-error-report.js'));w.eval(R('assets/js/finance/finance-corrections.js'));
 return {w,d,calls,seen};}
const last=(e,act)=>e.calls.filter(c=>c[0]==='clinic_finance_corrections'&&c[1].p_action===act).pop();
async function mount(e){const h=e.d.getElementById('host');h.innerHTML=e.w.SSMPDFinanceControls.panel('corrections',{},{});await tick(40);return h.querySelector('[data-corrections]');}
function input(w,el,v){el.value=v;el.dispatchEvent(new w.Event('input',{bubbles:true}));}
function change(w,el){el.dispatchEvent(new w.Event('change',{bubbles:true}));}

(async()=>{
 // ------------------------------------------------------------------ reception: «في غلطة»
 {const mine=[];const e=env('reception',(fn,a)=>{if(a.p_action==='report'){mine.push(row({status:'open'}));return {id:'r1',status:'open'};}if(a.p_action==='mine')return {rows:mine};return null;});
  assert.equal(e.w.SSMPDErrorReport.receptionOnly(),true,'reception login = reception-only');
  let back=0;const m=e.w.SSMPDErrorReport.open(AP,'مريض تجربة · د. قدري · كشف',{onBack:()=>{back++;},onSent:()=>{e.seen.sent++;}});await tick();
  assert.ok(m.querySelector('[data-er-close]'),'✕ on the sheet');
  assert.equal(m.querySelectorAll('[data-er-kind]').length,5,'5 types');
  assert.deepEqual([...m.querySelectorAll('[data-er-kind]')].map(b=>b.textContent),['خدمة غلط','دوا غلط','سعر غلط','مصدر غلط','تاني']);
  const send=m.querySelector('[data-er-send]');assert.equal(send.disabled,true,'disabled before type + description');
  m.querySelector('[data-er-kind="source"]').click();assert.equal(send.disabled,true,'type alone is not enough');
  input(e.w,m.querySelector('[data-er-desc]'),'الحالة جاية من فيزيتا اتسجلت غير معروف');assert.equal(send.disabled,false);
  send.click();await tick(40);
  const c=last(e,'report');assert.deepEqual(c[1].p_payload,{appointment_id:AP,kind:'source',description:'الحالة جاية من فيزيتا اتسجلت غير معروف'});
  assert.ok(m.querySelector('[data-er-done]'),'done screen');assert.equal(e.seen.sent,1);
  assert.ok(m.querySelector('[data-er-mine]').textContent.includes('عند الحسابات'),'her report status');
  m.querySelector('[data-er-close]').click();assert.equal(e.d.querySelector('[data-er]'),null,'✕ closes');
  const m2=e.w.SSMPDErrorReport.open(AP,'x',{onBack:()=>{back++;}});m2.querySelector('[data-er-back]').click();assert.equal(back,1,'«رجوع»');assert.equal(e.d.querySelector('[data-er]'),null);
  // the server refusal is shown, the button comes back
  const e2=env('reception',(fn,a)=>a.p_action==='report'?new Error('فيه بلاغ مفتوح بنفس النوع على الزيارة دي — الحسابات شغالة عليه'):{rows:[]});
  const m3=e2.w.SSMPDErrorReport.open(AP,'x');await tick();m3.querySelector('[data-er-kind="service"]').click();input(e2.w,m3.querySelector('[data-er-desc]'),'غلطة في الخدمة');
  m3.querySelector('[data-er-send]').click();await tick(40);assert.match(m3.querySelector('[data-er-err]').textContent,/بلاغ مفتوح/);assert.equal(m3.querySelector('[data-er-send]').disabled,false);}

 // ------------------------------------------------------------------ reception-only hides «المصدر» / «مبلغ الإيصال» / «طريقة الدفع»
 for(const [role,hidden] of [['reception',true],['accountant',false],['customer_service',false]]){
  const w=new JSDOM('<div id="h"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window;
  w.SSMPDAuth={currentAdmin:{id:'me',role}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show(){}};
  w.SSMPDDb={client:{rpc:(fn)=>Promise.resolve({data:fn==='clinic_reception_receipt_fix_context'?{receipts:[{id:PAY,amount:600,method:'cash'}],invoices:[{id:INV,paid:600,amount:600,description:'كشف'}],credit:0}:null})}};
  w.eval(R('assets/js/reception/reception-error-report.js'));w.eval(R('assets/js/finance/fix-visit-money.js'));
  const h=w.document.getElementById('h');await w.SSMPDFixVisitMoney.mount(h,AP,'ws');
  assert.equal(!h.querySelector('[data-fvm-opt="amount"]'),hidden,role+': «المبلغ اللي اتحصّل اتكتب غلط» '+(hidden?'hidden':'shown'));
  assert.ok(h.querySelector('[data-fvm-opt="price"]')&&h.querySelector('[data-fvm-opt="refund"]'),role+': service / refund stay');
  const src=R('assets/js/source-fix.js');assert.ok(src.includes('SSMPDErrorReport.receptionOnly()) return false'),'source-fix allowed() refuses reception-only');
 }
 assert.ok(R('assets/js/reception/reception-controls.js').includes("types=types.filter(function(x){return x[0]!=='method_fix';})"),'requests form drops method_fix for reception-only');

 // ------------------------------------------------------------------ Mariam: list, search, correction with impact + settle
 {let group=null;const e=env('accountant',(fn,a)=>{const p=a.p_payload||{};
   if(a.p_action==='list'){group=p.group;return {counts:{new:1,pending:0,refund:0,done:0},rows:p.group==='new'?[row()]:[]};}
   if(a.p_action==='context')return {age_days:3,source:'unknown',source_label:'غير معروف',credit:0,invoices:[{id:INV,description:'كشف',amount:600,paid:600,executed:true}],receipts:[{id:PAY,receipt_no:'R-9',amount:600,method:'cash'}]};
   if(a.p_action==='impact')return p.correction==='service_void'?IMP:{kind:p.correction,credit:0,drawer:0,lines:[{key:'drawer',label:'الخزنة',change:0}]};
   if(a.p_action==='prepare')return {id:'r1',status:'sent',needs_owner:false};
   if(a.p_action==='close')return {id:'r1',status:'no_fix'};
   if(a.p_action==='log')return {rows:[row({status:'done',correction_kind:'service_void',impact:IMP,handled_by:'Mariam',decided_by:'محمود'})]};
   return null;});
  assert.equal(e.w.SSMPDErrorReport.receptionOnly(),false);
  const box=await mount(e);
  assert.ok(box.querySelector('[data-cr-back]'),'← رجوع');box.querySelector('[data-cr-back]').click();assert.equal(e.seen.back,1);
  assert.equal(box.querySelectorAll('[data-cr-group]').length,5);assert.match(box.querySelector('[data-cr-group="new"]').textContent,/جديدة \(1\)/);
  assert.equal(box.querySelectorAll('[data-cr-row]').length,1);assert.ok(!box.querySelector('[data-cr-decide]'),'accountant: no approve button');
  // search by typing
  input(e.w,box.querySelector('[data-cr-q]'),'F-1');await tick(400);assert.equal(last(e,'list')[1].p_payload.q,'F-1','search goes to the server');
  // open + correct
  box.querySelector('[data-cr-edit]').click();await tick(40);
  let W=e.d.querySelector('[data-cr-win]');assert.ok(W.querySelector('[data-cr-x]'),'✕ on the correction window');
  assert.equal(W.querySelector('[name=cr-fix]:checked').value,'service_void','suggested from the report type');
  await tick(40);assert.ok(W.querySelector('[data-cr-impact]'),'impact from the server');
  assert.ok(W.querySelector('[data-cr-impact]').textContent.includes('300 يتخصم من صرفه الجاي'),'doctor already paid → next payout');
  const send=W.querySelector('[data-cr-send]');assert.equal(send.disabled,true,'reason + settle missing');
  assert.equal(W.querySelector('[data-cr-settle]').hidden,false,'patient gets money back → choose');
  input(e.w,W.querySelector('[data-cr-why]'),'المريض جاي استشارة مش كشف');assert.equal(send.disabled,true,'settle still missing');
  const rf=W.querySelector('[name=cr-settle][value="refund"]');rf.checked=true;change(e.w,rf);assert.equal(send.disabled,false);
  send.click();await tick(40);
  assert.deepEqual(last(e,'prepare')[1].p_payload,{id:'r1',correction:'service_void',reason:'المريض جاي استشارة مش كشف',subject_id:INV,settle:'refund'});
  assert.equal(e.d.querySelector('[data-cr-win]'),null,'window closes');assert.equal(group,'pending','goes to «مستنية اعتماد»');
  // method fix fields + ✕
  e.w.SSMPDFinanceCorrections._state.group='new';await e.w.SSMPDFinanceCorrections.load(box);
  box.querySelector('[data-cr-edit]').click();await tick(40);W=e.d.querySelector('[data-cr-win]');
  const mf=W.querySelector('[name=cr-fix][value="method_fix"]');mf.checked=true;change(e.w,mf);await tick(40);
  assert.ok(W.querySelector('[data-cr-method]')&&W.querySelector('[data-cr-ref]'),'method + reference');
  assert.equal(last(e,'impact')[1].p_payload.correction,'method_fix');
  const so=W.querySelector('[name=cr-fix][value="source_fix"]');so.checked=true;change(e.w,so);await tick(40);
  assert.ok(W.querySelector('[data-cr-source]').options.length>=13,'sources list (search by typing via select-search: 9+ options)');
  W.querySelector('[data-cr-cancel]').click();assert.equal(e.d.querySelector('[data-cr-win]'),null,'«رجوع» closes');
  // «مفيش غلطة»
  box.querySelector('[data-cr-close]').click();W=e.d.querySelector('[data-cr-win]');assert.ok(W.querySelector('[data-cr-x]'));
  const nb=W.querySelector('[data-cr-done]');assert.equal(nb.disabled,true);input(e.w,W.querySelector('[data-cr-cnote]'),'مفيش غلطة الخدمة صح');nb.click();await tick(40);
  assert.deepEqual(last(e,'close')[1].p_payload,{id:'r1',note:'مفيش غلطة الخدمة صح'});
  // log
  box.querySelector('[data-cr-group="log"]').click();await tick(40);assert.ok(box.querySelector('[data-cr-log]'),'log table');
  assert.match(box.querySelector('[data-cr-log]').textContent,/إلغاء الخدمة/);
  // > 30 days note
  const e3=env('accountant',(fn,a)=>a.p_action==='list'?{counts:{new:1},rows:[row()]}:a.p_action==='context'?{age_days:40,invoices:[],receipts:[]}:null);
  const b3=await mount(e3);b3.querySelector('[data-cr-edit]').click();await tick(40);assert.ok(e3.d.querySelector('[data-cr-old]'),'older than 30 days → owner');}

 // ------------------------------------------------------------------ «الفلوس هترجع»: refused while the money is still credit, the tick appears only then
 {const e=env('accountant',(fn,a)=>{const p=a.p_payload||{};if(a.p_action==='list')return {counts:{refund:1},rows:[row({id:'r1',status:'refund_due',settle:'refund',can_close:true,can_prepare:false})]};
   if(a.p_action==='close'){if(!p.keep_credit)return Error('الفلوس لسه ما اترجعتش: 1000 جنيه لسه رصيد للمريض');return {id:p.id,status:'done'};}return null;});
  e.w.SSMPDFinanceCorrections._state.group='refund';const box=await mount(e);box.querySelector('[data-cr-close]').click();const W=e.d.querySelector('[data-cr-win]'),keep=W.querySelector('[data-cr-keep]'),b=W.querySelector('[data-cr-done]');
  assert.equal(W.querySelector('[data-cr-keepl]').hidden,true);input(e.w,W.querySelector('[data-cr-cnote]'),'تمام');b.click();await tick(40);
  assert.deepEqual(last(e,'close')[1].p_payload,{id:'r1',note:'تمام'});assert.match(W.textContent,/ما اترجعتش/);assert.equal(W.querySelector('[data-cr-keepl]').hidden,false);
  keep.checked=true;b.click();await tick(40);assert.equal(last(e,'close')[1].p_payload.keep_credit,true);assert.equal(e.d.querySelector('[data-cr-win]'),null,'closed');}

 // ------------------------------------------------------------------ Mahmoud: approve / reject with the impact
 {const e=env('financial_manager',(fn,a)=>{const p=a.p_payload||{};
   if(a.p_action==='list')return {counts:{new:0,pending:2},rows:[row({id:'r1',status:'sent',correction_kind:'service_void',impact:IMP,settle:'refund',handled_by:'Mariam',reason:'استشارة مش كشف',can_prepare:false,can_close:false,can_decide:true}),
     row({id:'r2',status:'sent',correction_kind:'credit_note',impact:IMP,needs_owner:true,handled_by:'Mariam',can_prepare:false,can_close:false,can_decide:false})]};
   if(a.p_action==='decide')return {id:p.id};return null;});
  e.w.SSMPDFinanceCorrections._state.group='pending';const box=await mount(e);
  assert.equal(box.querySelectorAll('[data-cr-decide]').length,1,'only where the server allows (r2 = owner only)');
  assert.ok(box.querySelector('[data-cr-row="r2"]').textContent.includes('الاعتماد للمالك'));
  assert.ok(box.querySelector('[data-cr-row="r1"] [data-cr-impact]'),'impact on the card');
  box.querySelector('[data-cr-decide]').click();let W=e.d.querySelector('[data-cr-win]');assert.ok(W.querySelector('[data-cr-x]'));
  assert.ok(W.querySelector('[data-cr-impact]').textContent.includes('600 → 0'),'invoice before → after');
  assert.ok(W.textContent.includes('تترجع للمريض'),'Mariam\'s choice shown');
  const ap=W.querySelector('[data-cr-approve]'),rj=W.querySelector('[data-cr-reject]');assert.equal(ap.disabled,true,'note required');
  input(e.w,W.querySelector('[data-cr-dnote]'),'تمام');ap.click();await tick(40);
  assert.deepEqual(last(e,'decide')[1].p_payload,{id:'r1',approve:true,note:'تمام'});
  box.querySelector('[data-cr-decide]').click();W=e.d.querySelector('[data-cr-win]');input(e.w,W.querySelector('[data-cr-dnote]'),'مش واضح');W.querySelector('[data-cr-reject]').click();await tick(40);
  assert.deepEqual(last(e,'decide')[1].p_payload,{id:'r1',approve:false,note:'مش واضح'});
  box.querySelector('[data-cr-decide]').click();W=e.d.querySelector('[data-cr-win]');W.querySelector('[data-cr-x]').click();assert.equal(e.d.querySelector('[data-cr-win]'),null,'✕ closes');}
 // ------------------------------------------------------------------ the entry in «في غلط في زيارة أو حساب مريض» (fix-visit.js)
 {const w=new JSDOM('<div></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[];
  w.SSMPDAuth={currentAdmin:{id:'me',role:'reception'}};w.SSMPDRoles={rolesOf:a=>[a.role]};w.SSMPDToast={show(){}};
  w.SSMPDDb={client:{rpc:(fn,a)=>{calls.push([fn,J(a)]);return Promise.resolve({data:a&&a.p_action==='mine'?{rows:[]}:null});}}};
  const A={id:AP,visit_id:'v1',queue_status:'completed',patient_name:'مريض تجربة',provider_name:'د. قدري',service_name:'كشف',starts_at:'2026-12-06T18:00:00Z'};
  w.SSMPDTodayOps={appointments:()=>[A],actions:()=>[],context:()=>({workspace:null}),isTrial:()=>false,press:()=>true,day:()=>'2026-12-06',ready:()=>true};
  w.eval(R('assets/js/reception/reception-error-report.js'));w.eval(R('assets/js/reception/fix-visit.js'));
  await w.SSMPDFixVisit.openFor(AP);const b=d.querySelector('[data-fv-report]');assert.ok(b,'«في غلطة — بلّغ الحسابات» in the panel');
  b.click();await tick();assert.ok(d.querySelector('[data-er]'),'opens the sheet');assert.equal(d.querySelector('[data-fv]'),null,'panel closed');
  d.querySelector('[data-er-back]').click();assert.ok(d.querySelector('[data-fv]'),'«رجوع» goes back to the panel');}
 console.log('accounting corrections dom: ok');
})().catch(e=>{console.error(e);process.exit(1);});
