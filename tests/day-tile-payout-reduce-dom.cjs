// ci:fast
// covers assets/js/finance/finance-day-movements.js (build → sum / outRows)
// «حركات اليوم» summary after a desk payout is reduced post-approval (finance source doctor_payment_reduce, 2026-12-05: a 300 payout
// became 200 and 100 went back to the shift). The movement row still carries the original −300, so the tile used to show
// «للأطباء 500 · مصروفات وغيرها 100» and a drawer 100 short. The row now takes the payout's current amount (matched by reference).
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const d=new JSDOM('<main></main>',{runScripts:'outside-only',url:'https://x.test/'}),w=d.window;
for(const f of ['swnw-print','finance/finance-shift-movements','finance/finance-day-movements'])w.eval(fs.readFileSync('assets/js/'+f+'.js','utf8'));
const H=w.SSMPDShiftMovements.dayHelpers;assert(H&&H.build,'helpers exported');
// invented shift: 4000 cash in, two doctor payouts approved at 300 each, one later reduced to 200, one petty expense 50
const mv={movements:[
 {at:'2026-12-05T17:00:00Z',direction:'in',kind:'self',title:'مريض',detail:'كشف',method:'cash',reference:'RC-1',amount:4000},
 {at:'2026-12-05T19:35:00Z',direction:'out',kind:'out',title:'صرف مستحقات طبيب — صرف استقبال — د.أ — 0837bdab',detail:'doctor_payment',method:'cash',reference:'',amount:-300},
 {at:'2026-12-05T19:36:00Z',direction:'out',kind:'out',title:'صرف مستحقات طبيب — صرف استقبال — د.ب — 11aa22bb',detail:'doctor_payment',method:'cash',reference:'',amount:-300},
 {at:'2026-12-05T20:00:00Z',direction:'out',kind:'out',title:'مصروف',detail:'shift_expense',method:'cash',reference:'',amount:-50},
 {at:'2026-12-05T20:10:00Z',direction:'out',kind:'out',title:'صرف مستحقات طبيب — من شاشة الحسابات',detail:'doctor_payment',method:'cash',reference:'',amount:-120}]};
const day={shifts:[],visits:[],channels:{},payouts:[
 {id:'a',provider_id:'p1',doctor_name:'د.أ',amount:200,method:'cash',reference:'صرف استقبال — د.أ — 0837bdab'},
 {id:'b',provider_id:'p2',doctor_name:'د.ب',amount:300,method:'cash',reference:'صرف استقبال — د.ب — 11aa22bb'}]};
const r=H.build(day,mv),s=r.sum;
assert.equal(s.paidDoctors,500,'paid to doctors = current payout amounts');
assert.equal(s.outAll,670,'reduced payout counts 200; unmatched doctor row (120) and expense (50) kept as they are');
assert.equal(s.other,170,'other = expense 50 + the doctor payment that has no desk payout row 120');
assert.equal(s.cashIn-s.cashOut,3330,'drawer = 4000 − 200 − 300 − 50 − 120');
const red=r.outRows.find(x=>x.title.includes('0837bdab'));assert.equal(red.amount,-200);assert.equal(red.reduced_from,300,'keeps the original for display');
assert.equal(r.outRows.find(x=>x.title.includes('11aa22bb')).amount,-300,'unchanged payout untouched');
// nothing reduced → identical numbers to before (no payout list at all)
const r0=H.build({shifts:[],visits:[],channels:{},payouts:[]},mv);assert.equal(r0.sum.outAll,770);
console.log('PASS day tile payout reduce: reduced desk payout counted at its current amount, others untouched');
