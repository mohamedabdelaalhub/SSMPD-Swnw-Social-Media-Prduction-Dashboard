// ci:fast
// «افتح للمحاسب عرض الدفاتر» (owner 2026-12-06, mig 20261206320000) — rules 9/10/11, DOM with the real role data:
//  * accountant (can_view_books, no can_review): the accounting menu shows «القيود وميزان المراجعة», «القوائم المالية», «تحصيل ماسا»,
//    «صافي القديم (ماسا)», «مصروفات الورديات» and NOT «الأرصدة والتصحيحات», «الشجرة المحاسبية», «سجل المراجعة», «إعدادات الخزن والإقفال»;
//    the ledger has no «إضافة قيد» / «المسودات والمراجعة» / «الشجرة المحاسبية» / correction buttons, only «فتح العملية الأصلية»
//    (which runs clinic_finance_entry_origin, now readable by the accountant); Masa has no «صنّف الحسابات».
//  * financial manager (can_review): everything as before.
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('fs'),assert=require('node:assert/strict');
const R=f=>fs.readFileSync(f,'utf8');
const tick=(ms=20)=>new Promise(r=>setTimeout(r,ms));
const trial=[{code:'1111',name:'الخزينة',opening:0,debit:500,credit:200,balance:300},{code:'4110',name:'إيراد',opening:0,debit:0,credit:300,balance:-300}];
const entries=[{id:'e1',event_no:9,business_date:'2026-12-05',description:'تحصيل',source:'reception_payment',lines:[{account:'1111',debit:300,credit:0},{account:'4110',debit:0,credit:300}]}];
const esc=v=>String(v==null?'':v).replace(/&/g,'&amp;').replace(/</g,'&lt;'),money=v=>Number(v).toLocaleString('en-US',{minimumFractionDigits:2});
const btn=(a,id,t)=>'<button type="button" class="btn ghost sm" data-fin-action="'+a+'" data-id="'+id+'">'+t+'</button>';
const table=(hd,rows)=>'<table><thead><tr>'+hd.map(x=>'<th>'+x+'</th>').join('')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+r.map(c=>'<td>'+c+'</td>').join('')+'</tr>').join('')+'</tbody></table>';
const h={esc,money,btn,table,stamp:x=>x,auditList:()=>'',auditName:x=>x};

(async()=>{
 // ---- 1. the ledger (ledger-editor.js over finance-controls.js)
 for(const role of ['accountant','financial_manager']){
  const w=new JSDOM('<div id="b"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,doc=w.document,calls=[];
  w.SSMPDDb={financeEntryOrigin:async id=>{calls.push(id);return {id,source:'reception_payment',register_name:'خزينة'};},financeLedgerCommand:async()=>({})};
  w.eval(R('assets/js/finance/finance-controls.js'));w.eval(R('assets/js/finance/ledger-editor.js'));
  const LE=w.SSMPDLedgerEditor;assert.ok(LE&&LE.ledger,'ledger editor loaded');
  const rv=role==='financial_manager';
  doc.getElementById('b').innerHTML=LE.ledger({trial,entries:entries.map(e=>({...e,can_reverse:rv})),can_review:rv,can_view_books:true},h);
  const acts=[...doc.querySelectorAll('[data-fin-action]')].map(b=>b.dataset.finAction);
  for(const a of ['manual-new','ledger-drafts','ledger-chart','ledger-correct','manual-reverse'])
   assert.equal(acts.includes(a),rv,role+': «'+a+'» '+(rv?'shown':'hidden'));
  assert.ok(acts.includes('ledger-origin'),role+': «فتح العملية الأصلية» shown');
  assert.equal(!!doc.querySelector('[data-le-readonly]'),!rv,role+': read-only note');
  assert.match(doc.getElementById('b').textContent,/الخزينة/,role+': trial balance rendered');
  const modal=(title,body)=>{doc.body.insertAdjacentHTML('beforeend','<div class="fc-modal"><h3>'+title+'</h3><button type="button" data-close>✕</button>'+body+'</div>');};
  const r=w.SSMPDFinanceControls.act('ledger-origin','e1',{entries,can_review:rv,can_view_books:true},{...h,modal,field(){return '';},select(){return '';}});await tick();
  assert.ok(r,role+': «فتح العملية الأصلية» handled');assert.deepEqual(calls,['e1'],role+': «فتح العملية الأصلية» calls clinic_finance_entry_origin');
  const m=doc.querySelector('.fc-modal');assert.ok(m&&/العملية الأصلية/.test(m.textContent),role+': origin window opens');
  assert.ok(m.querySelector('[data-close]'),role+': origin window has ✕ (rule 10)');assert.ok(m.querySelector('[data-fin-action="origin-goto"]'),role+': «فتح قسم العملية» shown');
 }

 // ---- 2. Masa net: classify only for the reviewer
 for(const rv of [false,true]){
  const w=new JSDOM('<div id="host"></div>',{runScripts:'outside-only',url:'https://t.invalid'}).window,d=w.document;
  const report={from:'2026-12-01',to:'2026-12-06',group_by:'month',totals:{income:100,operating:40,advance:0,partner_draw:0,transfer:0,ignored:0,unclassified:10,net_cash:60,net_operating:60},
   by_period:[{period:'2026-12',income:100,operating:40,advance:0,partner_draw:0,transfer:0,net_cash:60,net_operating:60}],unclassified_accounts:[{account:'مستلزمات',code:'5101',amount:10,payouts:1}],
   top_accounts:[{account:'رواتب',kind:'operating',amount:40,payouts:1}]};
  w.SSMPDDb={client:{rpc:(n,a)=>Promise.resolve({data:a.p_action==='classify'?{ok:true}:report})}};
  w.SSMPDFinanceControls={panel:t=>t==='masa-payments'?'<div class="mp" data-masa-payments>x</div>':'other',act(){},due(){},ledger(){}};w.SSMPDToast={show(){}};
  w.eval(R('assets/js/finance/finance-masa-net.js'));
  d.getElementById('host').innerHTML=w.SSMPDFinanceControls.panel('masa-net',{can_review:rv,can_view_books:true});await tick(80);
  assert.ok(d.querySelector('[data-mn-pane="net"]'),'masa net renders ('+(rv?'FM':'accountant')+')');
  assert.equal(!!d.querySelector('[data-mn-classify]'),rv,(rv?'FM sees':'accountant does not see')+' «صنّف الحسابات»');
 }

 // ---- 3. the accounting menu (finance-cash.js availablePanels) per role
 for(const role of ['accountant','financial_manager']){
  const rv=role==='financial_manager';
  const w=new JSDOM('<div id="root"></div>',{runScripts:'outside-only',url:'https://x.test/'}).window,doc=w.document;
  const snap={me:'U',can_create:true,can_review:rv,can_view_books:true,registers:[],shifts:[],active_shifts:[],invoices:[],payments:[],requests:[],disbursements:[],cash_cases:[],
   trial,entries,audit:rv?[]:[],accounts:[],finance_accounts:[],financial_reports:{profit_loss:[],balance_sheet:[]},closed_through:null};
  w.SSMPDDb={financeSnapshot:async()=>snap,client:{rpc:()=>Promise.resolve({data:null})}};
  w.SSMPDNavState={once:()=>null};
  w.eval(R('assets/js/finance/finance-cash.js'));
  const FC=w.SSMPDFinanceCash;FC.render(doc.getElementById('root'));await tick(80);
  for(const id of ['ledger','reports','masa-payments','masa-net','shift-expenses']) assert.ok(FC.allows(id),role+': «'+id+'» open');
  for(const id of ['manual','chart','audit','settings']) assert.equal(FC.allows(id),rv,role+': «'+id+'» '+(rv?'open':'closed'));
 }
 console.log('PASS accountant read-only books: menu per role, ledger without write buttons + entry origin, Masa without classify; FM unchanged.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
