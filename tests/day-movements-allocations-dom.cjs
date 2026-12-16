// ci:fast
// «تفاصيل الحركة» — owner 2026-12-11 («اتحصّل في وردية تانية … ليه مش بيقول لي وردية مين؟ … مفهومش تواريخ»; sample «الشكل كويس»).
// With mig 20261211300000 each service has 'allocations': the visit window shows the date with the time, the split under «اتحصّل»
// (e.g. «78.52 من رصيد المريض + 1.48 نقدي»), and «الدفعات»: one line per amount with day + time, chip (this shift / another shift /
// patient credit), method, receipt, whose shift (opened when) and who took it. No «اتحصّل في وردية تانية» row any more. Older data
// without 'allocations' keeps the old rows. Names and numbers are invented.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{
const d=new JSDOM('<main id="h"></main>',{runScripts:'outside-only',url:'https://x.test/'}),w=d.window,doc=w.document,errors=[];w.addEventListener('error',e=>errors.push(e.message));
for(const f of ['swnw-print','finance/finance-shift-movements','finance/finance-day-movements'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
const tick=()=>new Promise(r=>setTimeout(r,15)),sq=t=>t.replace(/\s+/g,' ');
const svc=(o)=>Object.assign({id:'o',name:'خدمة',provider:'تمريض',provider_id:'p1',status:'done',gross:80,discount_percent:0,discount:0,due:80,claim:0,doctor_fee:0,request:null,finance_invoice_id:null},o);
const day={manager:false,blind_count:false,can_set_blind:false,shifts:[{id:'s1',register_name:'خزينة الاستقبال 1',cashier_name:'سارة يوسف',status:'open',opening_book:0}],channels:{},payouts:[],
 visits:[
  {id:'v1',visit_no:301,at:'2026-12-11T12:58:00Z',patient:'منى عبد الرحمن',file_no:'P-2026-900123',provider:'التمريض',provider_id:'p1',source:'walk_in',fixes:[],
   services:[svc({id:'o1',name:'حقنة وريد (شاملة المستلزمات)',collected_here:1.48,collected_total:80,
    payments:[{method:'cash',amount:1.48,receipt_no:'RC-2026-900213',reference:'RC-2026-900213',at:'2026-12-11T13:02:00Z'}],
    allocations:[
     {source:'credit',amount:78.52,at:'2026-12-11T12:58:00Z',here:false,method:null,receipt_no:null,by:null,shift:null,credit_from:{kind:'service_void_credit',at:'2026-12-09T09:00:00Z',receipt_no:'RC-2026-900180'}},
     {source:'payment',amount:1.48,at:'2026-12-11T13:02:00Z',here:true,method:'cash',receipt_no:'RC-2026-900213',by:'سارة يوسف',shift:{cashier:'سارة يوسف',opened_at:'2026-12-11T06:10:00Z',register:'خزينة الاستقبال 1'},credit_from:null}]})]},
  {id:'v2',visit_no:302,at:'2026-12-10T17:40:00Z',patient:'كريم فتحي',file_no:'P-2026-900456',provider:'د. عادل نبيل',provider_id:'p2',source:'whatsapp',fixes:[],
   services:[svc({id:'o2',name:'كشف + أشعة',provider:'د. عادل نبيل',provider_id:'p2',gross:600,due:600,collected_here:400,collected_total:600,
    payments:[{method:'pos',amount:400,receipt_no:'RC-2026-900207',reference:'RC-2026-900207',at:'2026-12-11T07:15:00Z'}],
    allocations:[
     {source:'payment',amount:200,at:'2026-12-10T17:45:00Z',here:false,method:'cash',receipt_no:'RC-2026-900201',by:'هاني سمير',shift:{cashier:'هاني سمير',opened_at:'2026-12-10T14:00:00Z',register:'خزينة الاستقبال 2'},credit_from:null},
     {source:'payment',amount:400,at:'2026-12-11T07:15:00Z',here:true,method:'pos',receipt_no:'RC-2026-900207',by:'سارة يوسف',shift:{cashier:'سارة يوسف',opened_at:'2026-12-11T06:10:00Z',register:'خزينة الاستقبال 1'},credit_from:null}]})]},
  {id:'v3',visit_no:303,at:'2026-12-11T09:00:00Z',patient:'نادر سليم',file_no:'P-2026-900789',provider:'التمريض',provider_id:'p1',source:'walk_in',fixes:[],
   services:[svc({id:'o3',name:'قياس ضغط',gross:30,due:30,collected_here:10,collected_total:30,payments:[{method:'cash',amount:10,receipt_no:'RC-2026-900220',reference:'RC-2026-900220',at:'2026-12-11T09:05:00Z'}]})]}]};
const mv=[{at:'2026-12-11T13:02:00Z',direction:'in',kind:'self',title:'منى عبد الرحمن',detail:'حقنة',method:'cash',reference:'RC-2026-900213',amount:1.48}];
const rpc=(n)=>Promise.resolve(n==='clinic_finance_day_movements'?day:{shifts:day.shifts,movements:mv,manager:false});
const host=doc.createElement('div');doc.body.append(host);w.SSMPDShiftMovements.mount(host,{rpc});await tick();
host.querySelector('[data-dm-tab=patients]').click();
const open=i=>{host.querySelector('[data-dm-open=v'+i+']').click();return host.querySelector('[data-dm-pop]');};
// 1) credit + cash
let pop=open(0),t=sq(pop.textContent);
assert(/الجمعة 11\/12 · 02:58/.test(t),'date with the time in the header: '+t.slice(0,120));
assert(!t.includes('اتحصّل في وردية تانية'),'no vague «اتحصّل في وردية تانية» row');assert(!pop.querySelector('[data-dm-receipts]'),'receipts are inside «الدفعات» now');
assert(!t.includes('طريقة الدفع'),'method lives on each payment line');
assert.equal(sq(pop.querySelector('[data-dm-split]').textContent),'78.52 من رصيد المريض + 1.48 نقدي','split under «اتحصّل»');
let A=pop.querySelector('[data-dm-allocs]');assert(A&&A.querySelector('h4').textContent.includes('الدفعات (2)'));
let L=[...A.querySelectorAll('[data-dm-pay]')].map(x=>sq(x.textContent));
assert(L[0].includes('الجمعة 11/12')&&L[0].includes('من رصيد المريض')&&L[0].includes('78.52'),'credit line: '+L[0]);
assert(L[0].includes('اتخصم من رصيد سابق للمريض')&&L[0].includes('إلغاء خدمة')&&L[0].includes('الأربعاء 9/12')&&L[0].includes('RC-2026-900180'),'where the credit came from: '+L[0]);
assert(!L[0].includes('وردية تانية'),'credit is not «another shift»');
for(const s of ['03:02','في ورديتك دي','1.48','نقدي','إيصال RC-2026-900213','وردية سارة يوسف','فتحت الجمعة 11/12 · 08:10','حصّلها سارة يوسف'])assert(L[1].includes(s),'cash line has '+s+': '+L[1]);
const x=pop.querySelector('[data-dm-close]');assert(x,'✕');x.click();assert(host.querySelector('[data-dm-ov]').hidden);
// 2) two shifts: whose shift and when
pop=open(1);t=sq(pop.textContent);assert.equal(sq(pop.querySelector('[data-dm-split]').textContent),'200 في وردية تانية + 400 فيزا');
L=[...pop.querySelectorAll('[data-dm-pay]')].map(x=>sq(x.textContent));
for(const s of ['الخميس 10/12','وردية تانية','200','نقدي','RC-2026-900201','وردية هاني سمير','فتحت الخميس 10/12 · 04:00','حصّلها هاني سمير'])assert(L[0].includes(s),'other shift line has '+s+': '+L[0]);
assert(L[1].includes('في ورديتك دي')&&L[1].includes('فيزا'));pop.querySelector('[data-dm-close]').click();
// 3) older data without 'allocations': old rows kept
pop=open(2);t=sq(pop.textContent);assert(t.includes('طريقة الدفع')&&t.includes('اتحصّل في وردية تانية')&&pop.querySelector('[data-dm-receipts]')&&!pop.querySelector('[data-dm-allocs]'),'fallback for older data');
assert(!pop.querySelector('[data-dm-split]'));
assert.deepEqual(errors,[]);console.log('PASS day movements allocations UI: date in header, split «78.52 من رصيد المريض + 1.48 نقدي», «الدفعات» lines (day+time, chip, method, receipt, whose shift opened when, who took it, credit origin), two shifts, no vague «وردية تانية» row, old data fallback, ✕');
})().catch(e=>{console.error(e);process.exit(1);});
