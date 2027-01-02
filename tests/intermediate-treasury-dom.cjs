// ci:fast
// «الخزينة الوسيطة» — خزينة مريم (mig 20261206620000) — rules 9/10/12 with the real role data the server returns (live mode):
//  Mariam (accountant, the register's cashier, open shift): tiles; «كهربا» → clinic_finance_request general_expense electricity cash on HER
//    shift; «سداد منصة» → clinic_finance_month_end settle_request method cash with shift_id = her shift; «صرف لطبيب» opens «الأطباء والأتعاب»;
//    «ورّد للبنك» opens the deposit window; «سلّم للرئيسية» opens the handover window; «⬇ التقرير الأسبوعي» → report → CSV; «← رجوع».
//  Mariam without an open shift: no pay buttons, «افتح ورديتك» opens «الخزائن والورديات».
//  Financial manager (approver): no pay / deposit / handover buttons (approving stays in «للمراجعة النهاردة»), no settings.
//  Owner: the settings form → 'settings' with alert amount, WhatsApp numbers, template and reviewers.
//  Reminders show «اتبعت» ONLY for an acked 'sent' outbox row. Every window has ✕.
// + the deposit window method (انستاباي / إيداع نقدي), the review inbox hiding «اتأكد» when can_confirm=false, and «طلب سداد» from my treasury.
const {JSDOM}=require('./helpers/page-jsdom.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8');const J=x=>JSON.parse(JSON.stringify(x));const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const SH='d39a8e5c-0000-4000-8000-000000000000',REG='25a2b065-0000-4000-8000-000000000000';
function status(o){return Object.assign({register:{id:REG,name:'خزينة مريم — الحسابات',cashier:'Mariam Hisham',cashier_id:'MAR'},
 me:{id:'MAR',approver:false,cashier:true,super:false},shift:{id:SH,opened_at:'2026-12-06T20:30:00Z',cash:18740,mine:true},alert_amount:10000,
 week:{from:'2026-12-05',to:'2026-12-06',cash:18740,received:24300,received_count:11,waiting_count:1,waiting:3210,doctors:3800,electricity:500,platforms:1320,deposited:1000,deposits_pending:1000,to_main:0,approvals_waiting:1},
 receipts:[{id:'h1',created_at:'2026-12-05T21:40:00Z',from_name:'منار',from_register:'خزينة منار',amount:3210,status:'pending',end_of_shift:true},{id:'h2',created_at:'2026-12-04T22:20:00Z',from_name:'زينة',from_register:'خزينة زينة',amount:4150,status:'accepted',end_of_shift:true}],
 payouts:[{kind:'doctor',id:'p1',at:'2026-12-06T10:00:00Z',amount:300,status:'approved',details:'RX-302',by:'Mariam Hisham',reviewed_by:'محمود عبدالعال',over_alert:false},
  {kind:'platform',id:'p2',at:'2026-12-06T11:00:00Z',amount:12000,status:'pending',details:'اكشف — فاتورة نوفمبر',by:'Mariam Hisham',over_alert:true}],
 deposits:[{id:'d1',at:'2026-12-06T12:00:00Z',method:'bank_cash',account:'بنك الشركة',reference:'SLIP-1',amount:1000,status:'pending'}],
 reminders:[{id:'r1',kind:'review_wednesday',for_date:'2026-12-02',message:'تذكير من داشبورد سونو — مراجعة خزينة مريم',recipients:[
   {name:'محمود عبدالعال',dashboard:true,wa_status:'sent'},{name:'Mariam Hisham',dashboard:true,wa_status:'failed',wa_error:'عدّى 24 ساعة من آخر رسالة'},{name:'شروق',dashboard:true,wa_status:'queued'}]}],
 settings:null},o||{});}
function env(st){const w=new JSDOM('<div id="tabs"><button data-fc-tab="doctors">الأطباء</button><button data-fc-tab="shifts">الخزائن</button><button data-fc-tab="suppliers">الموردون</button></div><div id="host"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,d=w.document,calls=[],seen={tab:[],back:0,deposit:0,send:0,csv:0};
 w.crypto={randomUUID:()=>'11111111-2222-4333-8444-555555555555'};
 w.SSMPDDb={client:{rpc:(fn,a)=>{calls.push([fn,a]);let data=null;
   if(fn==='clinic_finance_intermediate'&&a.p_action==='status')data=st;
   else if(fn==='clinic_finance_intermediate'&&a.p_action==='report')data={from:'2026-12-05',to:'2026-12-06',rows:[{at:'2026-12-06T10:00:00Z',source:'doctor_payment',description:'صرف مستحقات طبيب',in:0,out:300,by:'محمود'}]};
   else if(fn==='clinic_finance_intermediate')data={ok:true};
   else if(fn==='clinic_finance_request')data='req-1';
   else if(fn==='clinic_finance_month_end')data={id:'st-1',shift_id:a.p.shift_id};
   return Promise.resolve({data});}}};
 w.SSMPDToast={show(){}};
 d.querySelectorAll('[data-fc-tab]').forEach(b=>b.addEventListener('click',()=>seen.tab.push(b.getAttribute('data-fc-tab'))));
 w.history.back=()=>{seen.back++;};
 w.SSMPDInstapay={cashier(o){seen.deposit++;seen.depositOpts=o;return Promise.resolve(null);}};
 w.SSMPDPeerHandover={openSend(){seen.send++;}};
 w.URL.createObjectURL=()=>'blob:x';w.HTMLAnchorElement.prototype.click=function(){seen.csv++;};
 w.SSMPDFinanceControls={panel:()=>'<p>other</p>',act(){},due(){},ledger(){}};
 w.eval(R('assets/js/finance/finance-charge-month.js'));w.eval(R('assets/js/finance/finance-intermediate.js'));
 return {w,d,calls,seen};}
async function mount(e){const h=e.d.getElementById('host');h.innerHTML=e.w.SSMPDFinanceControls.panel('intermediate',{},{});await tick();return h.querySelector('[data-intermediate]');}

(async()=>{
 // ---------------------------------------------------------------- Mariam (accountant cashier) with her open shift
 let e=env(status());let box=await mount(e);
 assert.ok(box.querySelector('[data-int-ready]'),'the page rendered');
 assert.equal(e.w.SSMPDFinanceControls.panel('other',{},{}),'<p>other</p>','other tabs still go to the previous layer');
 const txt=box.textContent;assert.match(txt,/18,740/);assert.match(txt,/24,300/);assert.match(txt,/5,620/,'paid = doctors + electricity + platforms');
 assert.match(txt,/فوق حد التنبيه/,'over-alert payout flagged');assert.match(txt,/إيداع نقدي في البنك/);
 // reminders: only the acked one says «اتبعت»
 const rem=box.querySelector('[data-int-reminders]').textContent;
 assert.match(rem,/محمود عبدالعال: على الداشبورد · اتبعت على الواتساب/);assert.match(rem,/Mariam Hisham: على الداشبورد · ما اتبعتش/);assert.match(rem,/في الطابور — لسه ما اتبعتش/);
 assert.ok(!box.querySelector('[data-int-settings]'),'no settings for the cashier');
 // back
 box.querySelector('[data-int-back]').click();assert.equal(e.seen.back,1,'← رجوع goes back');
 // weekly report CSV
 box.querySelector('[data-int-csv]').click();await tick();
 assert.ok(e.calls.find(c=>c[0]==='clinic_finance_intermediate'&&c[1].p_action==='report'),'report RPC');assert.equal(e.seen.csv,1,'CSV downloaded');
 // deposit + handover windows
 box.querySelector('[data-int-deposit]').click();assert.equal(e.seen.deposit,1,'deposit window opened');assert.equal(typeof e.seen.depositOpts.onDone,'function');
 box.querySelector('[data-int-main]').click();assert.equal(e.seen.send,1,'handover window opened');
 // doctor → «الأطباء والأتعاب», supplier → «الموردون والمرتجعات» (20261206640000: every expense kind)
 box.querySelector('[data-int-doctor]').click();assert.deepEqual(e.seen.tab,['doctors']);
 box.querySelector('[data-int-supplier]').click();assert.deepEqual(e.seen.tab,['doctors','suppliers']);
 // any expense category: the internet bill (other)
 box.querySelector('[data-int-elec]').click();await tick();{const m0=e.d.querySelector('.int-modal'),f0=m0.querySelector('form');
 f0.elements.amount.value='550';f0.dispatchEvent(new e.w.Event('submit'));await tick();assert.match(m0.querySelector('.int-err').textContent,/عن شهر إيه/,'no request without its month (owner 2027-01-01)');const mb=m0.querySelector('[data-chm-q=for] button[data-m]');var MONTH=mb.dataset.m;mb.click();f0.elements.category.value='other';f0.elements.amount.value='550';f0.elements.reason.value='فاتورة النت';f0.elements.evidence.value='فاتورة 9';
 f0.dispatchEvent(new e.w.Event('submit'));await tick();const r0=e.calls.filter(c=>c[0]==='clinic_finance_request').pop();assert.equal(r0[1].p_payload.category,'other');assert.equal(r0[1].p_payload.amount,550);
 e.calls.splice(e.calls.indexOf(r0),1);box=e.d.querySelector('[data-intermediate]');}
 // electricity
 box.querySelector('[data-int-elec]').click();let m=e.d.querySelector('.int-modal');assert.ok(m.querySelector('.modal-close'),'electricity window has ✕');
 await tick();m.querySelector('[data-chm-q=for] button[data-m]').click();let f=m.querySelector('form');f.elements.amount.value='500';f.elements.reason.value='شحن كارت الكهربا';f.elements.evidence.value='كارت 123';f.dispatchEvent(new e.w.Event('submit'));await tick();
 let rq=e.calls.find(c=>c[0]==='clinic_finance_request');assert.ok(rq,'electricity request sent');
 assert.deepEqual(J(rq[1].p_payload),{kind:'general_expense',category:'electricity',method:'cash',shift_id:SH,amount:500,reason:'شحن كارت الكهربا',evidence:'كارت 123',month_for:MONTH,month_to:null,month_charge:MONTH});
 assert.match(rq[1].p_token,/^[0-9a-f-]{36}$/,'a request token is sent');assert.ok(!e.d.querySelector('.int-modal'),'window closed after sending');
 // over the cash → refused in the window
 box=e.d.querySelector('[data-intermediate]');box.querySelector('[data-int-elec]').click();m=e.d.querySelector('.int-modal');f=m.querySelector('form');
 f.elements.amount.value='99999';f.elements.reason.value='فاتورة النت';f.elements.evidence.value='x1';f.dispatchEvent(new e.w.Event('submit'));await tick();
 assert.match(m.querySelector('.int-err').textContent,/أكبر من الكاش/);m.querySelector('.modal-close').click();assert.ok(!e.d.querySelector('.int-modal'),'✕ closes');
 // platform settlement from her shift
 box.querySelector('[data-int-platform]').click();m=e.d.querySelector('.int-modal');f=m.querySelector('form');
 f.elements.party.value='akshef';f.elements.month.value='2026-11';f.elements.amount.value='1320';f.elements.reference.value='فاتورة نوفمبر';f.dispatchEvent(new e.w.Event('submit'));await tick();
 let se=e.calls.find(c=>c[0]==='clinic_finance_month_end');assert.ok(se,'settlement request sent');
 assert.equal(se[1].p_action,'settle_request');assert.equal(se[1].p.method,'cash');assert.equal(se[1].p.shift_id,SH);assert.equal(se[1].p.party,'akshef');assert.equal(se[1].p.month,'2026-11-01');assert.equal(se[1].p.amount,1320);
 // «طلب سداد» in «حسابات آخر الشهر» can use her shift
 const mine=await e.w.SSMPDFinanceIntermediate.myShift();assert.deepEqual(J(mine),{id:SH,name:'خزينة مريم — الحسابات',cash:18740});

 // ---------------------------------------------------------------- Mariam without an open shift
 e=env(status({shift:null}));box=await mount(e);
 assert.ok(!box.querySelector('[data-int-elec]')&&!box.querySelector('[data-int-deposit]')&&!box.querySelector('[data-int-main]'),'no pay buttons without a shift');
 box.querySelector('[data-int-open]').click();assert.deepEqual(e.seen.tab,['shifts'],'«افتح ورديتك» opens the shifts tab');
 assert.equal(await e.w.SSMPDFinanceIntermediate.myShift(),null);

 // ---------------------------------------------------------------- the financial manager (approver)
 e=env(status({me:{id:'FM',approver:true,cashier:false,super:false},shift:{id:SH,opened_at:'2026-12-06T20:30:00Z',cash:18740,mine:false}}));box=await mount(e);
 assert.ok(!box.querySelector('[data-int-elec]')&&!box.querySelector('[data-int-platform]')&&!box.querySelector('[data-int-doctor]')&&!box.querySelector('[data-int-deposit]')&&!box.querySelector('[data-int-main]'),'approver gets no cashier buttons');
 assert.match(box.textContent,/للمراجعة النهاردة/);assert.ok(box.querySelector('[data-int-csv]'),'approver can download the report');assert.ok(!box.querySelector('[data-int-settings]'));
 assert.equal(await e.w.SSMPDFinanceIntermediate.myShift(),null,'not his shift');

 // ---------------------------------------------------------------- the owner: settings
 e=env(status({me:{id:'OWN',approver:true,cashier:false,super:true},shift:{id:SH,opened_at:'2026-12-06T20:30:00Z',cash:18740,mine:false},
  settings:{alert_amount:10000,reviewer_ids:['FM'],wa_template:null,templates:[{name:'staff_reminder_ar',language:'ar'}],
   people:[{id:'MAR',name:'Mariam Hisham',cashier:true,reviewer:false,wa_id:null},{id:'FM',name:'محمود عبدالعال',cashier:false,reviewer:true,wa_id:'201000000001'},{id:'GM',name:'شروق',cashier:false,reviewer:false,wa_id:null}]}}));
 box=await mount(e);const sf=box.querySelector('[data-int-settings]');assert.ok(sf,'owner sees the settings');
 sf.elements.alert_amount.value='15000';sf.querySelector('[data-int-wa="MAR"]').value='201000000002';sf.querySelector('[data-int-rev="GM"]').checked=true;sf.elements.wa_template.value='staff_reminder_ar|ar';
 sf.dispatchEvent(new e.w.Event('submit'));await tick();
 const sv=e.calls.find(c=>c[0]==='clinic_finance_intermediate'&&c[1].p_action==='settings');assert.ok(sv,'settings saved');
 assert.equal(sv[1].p.alert_amount,'15000');assert.equal(sv[1].p.wa_template,'staff_reminder_ar');assert.equal(sv[1].p.wa_template_language,'ar');
 assert.deepEqual(J(sv[1].p.reviewer_ids),['FM','GM']);assert.deepEqual(J(sv[1].p.contacts.find(c=>c.admin_id==='MAR')),{admin_id:'MAR',wa_id:'201000000002'});

 // ---------------------------------------------------------------- review inbox: «اتأكد» hidden when the server says can_confirm=false
 const src=R('assets/js/today/today-review-inbox.js');
 assert.match(src,/it\.source === 'instapay_deposit' && !it\.mine && it\.can_confirm === false/,'inbox hides confirm when not allowed');
 assert.match(src,/it\.method === 'bank_cash' \? 'إيداع نقدي في البنك — '/,'inbox names the cash bank deposit');
 // ---------------------------------------------------------------- deposit window: method + labels + payload
 const dep=R('assets/js/finance/finance-instapay-deposits.js');
 assert.match(dep,/name="method" value="bank_cash"/);assert.match(dep,/رقم إيصال الإيداع/);assert.match(dep,/method: \(f\.elements\.method && f\.elements\.method\.value\) \|\| 'instapay'/);
 // ---------------------------------------------------------------- «طلب سداد»: source choice wired
 const me=R('assets/js/finance/month-end-accounts.js');assert.match(me,/I\.myShift\(\)/);assert.match(me,/pl\.shift_id=mine\.id/);
 console.log('intermediate treasury DOM: all checks passed');
})().catch(e=>{console.error(e);process.exit(1);});
