// ci:fast
// «تحصيلاتي بالتفصيل» — a cancelled service (hub 2026-11-29, mig 20261129250000). Reception cashier, own shift, live data shape:
// the visit row shows the money collected in this shift (600) with «اتحوّل رصيد»; the visit popup shows the cancelled service struck
// through with reason / who asked / who approved, the receipts, and the credit trail (600 → −360 on visit #252 → 240 left).
// Due / doctor share / discounts skip the cancelled service. Every window has ✕ (rule 10). Names and numbers are invented.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{
const d=new JSDOM('<main id="h"></main>',{runScripts:'outside-only',url:'https://x.test/'}),w=d.window,doc=w.document,errors=[];w.addEventListener('error',e=>errors.push(e.message));
for(const f of ['swnw-print','finance/finance-shift-movements','finance/finance-day-movements'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
const tick=()=>new Promise(r=>setTimeout(r,15));
const pay=[{method:'cash',amount:600,receipt_no:'RC-2026-900049',reference:'RC-2026-900049',at:'2026-11-29T06:09:00Z'}];
const day={manager:false,blind_count:false,can_set_blind:false,shifts:[{id:'s1',register_name:'خزينة الاستقبال 1',cashier_name:'هبة',status:'open',opening_book:0}],channels:{},payouts:[],
 visits:[{id:'v236',visit_no:236,at:'2026-11-29T06:09:00Z',patient:'ريم سامي',file_no:'P-2026-900777',provider:'د. عمرو فكري',provider_id:'p1',source:'phone',fixes:[],
  services:[{id:'o1',name:'كشف استشاري',provider:'د. عمرو فكري',provider_id:'p1',status:'cancelled',gross:600,discount_percent:0,discount:0,due:600,claim:0,doctor_fee:300,
    collected_here:600,collected_total:600,payments:pay,request:null,finance_invoice_id:null,
    void:{reason:'الكشف اتسجل على الدكتور الغلط',note:'تمام',by:'هبة',approved_by:'مازن',at:'2026-11-29T07:30:00Z',to_credit:600,to_package:100}}],
  credit:{to_credit:600,at:'2026-11-29T07:30:00Z',balance:240,uses:[{amount:360,at:'2026-11-29T07:40:00Z',visit_id:'v252',visit_no:252,service:'كشف الاستشاري'}]}}]};
const mv=[{at:'2026-11-29T06:09:00Z',direction:'in',kind:'self',title:'ريم سامي',detail:'كشف استشاري',method:'cash',reference:'RC-2026-900049',amount:600}];
const calls=[];const rpc=(n,a)=>{calls.push(n);return Promise.resolve(n==='clinic_finance_day_movements'?day:{shifts:day.shifts,movements:mv,manager:false});};
const host=doc.createElement('div');doc.body.append(host);w.SSMPDShiftMovements.mount(host,{rpc});await tick();
assert.deepEqual(calls,['clinic_finance_shift_movements','clinic_finance_day_movements'],'read-only calls only');
host.querySelector('[data-dm-tab=patients]').click();
const row=host.querySelector('[data-dm-open=v0]');assert(row,'the visit is listed');
assert(row.textContent.includes('600')&&row.textContent.includes('ج.م'),'row shows the 600 collected here (not 0)');
assert(row.textContent.includes('اتحوّل رصيد'),'row is marked «اتحوّل رصيد»');
assert(!/مش متحصّل|متحصّل جزئي/.test(row.textContent),'a cancelled service is not «not collected»');
row.click();const pop=host.querySelector('[data-dm-pop]'),t=pop.textContent;
const vd=pop.querySelector('[data-dm-void]');assert(vd&&vd.querySelector('h4 s')&&vd.textContent.includes('كشف استشاري')&&vd.textContent.includes('اتلغت'),'cancelled service struck through');
for(const s of ['الكشف اتسجل على الدكتور الغلط','هبة','مازن','اتحوّل رصيد للمريض','الجلسة رجعت للباكج بقيمتها'])assert(vd.textContent.includes(s),'void detail: '+s);
const rc=pop.querySelector('[data-dm-receipts]');assert(rc&&rc.textContent.includes('RC-2026-900049')&&rc.textContent.includes('نقدي')&&rc.textContent.includes('600'),'receipts: number, method, amount');
const cr=pop.querySelector('[data-dm-credit]');assert(cr,'credit trail');
assert(cr.textContent.includes('اتحوّل رصيد للمريض')&&cr.textContent.includes('600'));
assert(cr.textContent.includes('#252')&&cr.textContent.includes('كشف الاستشاري')&&cr.textContent.includes('360'),'used 360 on visit 252');
assert(/فاضل رصيد\s*240/.test(cr.textContent.replace(/\s+/g,' ')),'240 left');
assert(t.includes('التوزيع')&&/نصيب الطبيب\s*0/.test(t.replace(/\s+/g,' ')),'doctor share of a cancelled service = 0 (fee reversed)');
const x=pop.querySelector('[data-dm-close]');assert(x,'✕ on the visit window');x.click();assert(host.querySelector('[data-dm-ov]').hidden,'✕ closes');
// doctors / discounts skip the cancelled service
host.querySelector('[data-dm-tab=doctors]').click();assert(!host.querySelector('[data-dm-list]').textContent.includes('300'),'no doctor share for a cancelled service');
host.querySelector('[data-dm-tab=discounts]').click();assert(host.querySelector('[data-dm-list]').textContent.includes('مفيش خصومات'));
// export notes carry the mark
const T=w.SSMPDShiftMovements.dayHelpers.table('patients',w.SSMPDShiftMovements.dayHelpers.build(day,{movements:mv}));
assert.equal(T.rows[0][6],600);assert.equal(T.rows[0][5],0,'not due any more');assert(String(T.rows[0][11]).includes('اتحوّل رصيد'));
// credit trail caps the uses at what this visit turned into credit
const C=w.SSMPDShiftMovements.dayHelpers.creditTrail({credit:{to_credit:600,balance:900,uses:[{amount:500},{amount:400}]}});
assert.deepEqual([...C.uses].map(u=>u.amount),[500,100]);assert.equal(C.left,0);
assert.deepEqual(errors,[]);console.log('PASS day movements — cancelled service: row 600 «اتحوّل رصيد», struck service + reason/who, receipts, credit 600 → −360 #252 → 240, no doctor share, ✕');
})().catch(e=>{console.error(e);process.exit(1);});
