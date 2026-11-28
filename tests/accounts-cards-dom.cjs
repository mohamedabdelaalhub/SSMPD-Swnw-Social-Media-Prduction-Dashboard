// Accounts screens as cards (help 375): the decorator over the real table markup — tiles, search, filter chips, back arrow, cards per row,
// the ORIGINAL table is kept (hidden) and the real buttons are MOVED (handlers intact) so every action still works. Payments, suppliers, month-end.
const {JSDOM}=require(require.resolve('jsdom',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]})),fs=require('fs'),assert=require('node:assert/strict');
const dom=new JSDOM('<body><div id="b"></div></body>',{runScripts:'outside-only'}),w=dom.window,d=w.document;let backed=0;w.SSMPDBackNav={back:()=>{backed++;}};
w.eval(fs.readFileSync('assets/js/accounts-cards.js','utf8'));const AC=w.SSMPDAccountsCards;
const tbl=(hs,rs)=>'<div class="fc-table"><table class="simple"><thead><tr>'+hs.map(h=>'<th>'+h+'</th>').join('')+'</tr></thead><tbody>'+rs.map(r=>'<tr>'+r.map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>';
const clicked=[];const wire=root=>root.querySelectorAll('[data-fin-action]').forEach(b=>{b.onclick=()=>clicked.push(b.dataset.finAction+':'+b.dataset.id);});
const bt=(a,id,t)=>'<button type="button" class="btn ghost sm" data-fin-action="'+a+'" data-id="'+id+'">'+t+'</button>';
// ---- payments
let b=d.getElementById('b');b.innerHTML='<h3>x</h3>'+tbl(['مرجع التحصيل','الفاتورة','رقم ملف المريض','رقم الزيارة','الطريقة','المبلغ','التاريخ','الإجراء'],[['COL-1','INV-1','P-1','V-1','كاش','850.00','2026-11-28',bt('print','p1','طباعة سند داخلي')],['COL-2','INV-2','P-2','—','بطاقة','1,500.00','2026-11-28',bt('print','p2','طباعة سند داخلي')],['COL-3','INV-3','P-3','V-3','كاش','400.00','2026-11-28',bt('print','p3','طباعة سند داخلي')]]);wire(b);
AC.decorate(b,'payments');
assert.equal(b.querySelectorAll('[data-ac-card]').length,3,'a card per row');assert.equal(b.querySelectorAll('.ac-tile').length,3,'total + 2 methods');assert.match(b.querySelector('.ac-sum').textContent,/2,750/);assert.match(b.querySelector('.ac-sum').textContent,/1,250/);
assert.ok(b.querySelector('.fc-table').hidden&&b.querySelector('.fc-table table'),'original table kept, hidden');assert.match(b.querySelector('.fc-table').textContent,/COL-1/,'original text intact');
assert.equal(b.querySelectorAll('.ac-cards [data-fin-action]').length,3,'real buttons moved into the cards');b.querySelector('.ac-cards [data-fin-action="print"][data-id="p2"]').click();assert.deepEqual(clicked,['print:p2'],'moved button still runs its handler');
const s=b.querySelector('[data-ac-search]');s.value='P-2';s.oninput();assert.deepEqual([...b.querySelectorAll('[data-ac-card]')].map(c=>c.hidden),[true,false,true],'search');s.value='';s.oninput();
b.querySelector('[data-ac-f="بطاقة"]').click();assert.deepEqual([...b.querySelectorAll('[data-ac-card]')].map(c=>c.hidden),[true,false,true],'method filter');b.querySelector('[data-ac-f=""]').click();assert.ok([...b.querySelectorAll('[data-ac-card]')].every(c=>!c.hidden));
b.querySelector('[data-ac-back]').click();assert.equal(backed,1,'back arrow');AC.decorate(b,'payments');assert.equal(b.querySelectorAll('[data-ac-card]').length,3,'idempotent');assert.equal(b.querySelectorAll('.ac-sum').length,1);
// ---- suppliers
b.innerHTML=tbl(['المورد','المستحق / رصيد لنا بالسالب'],[['صيدلية النور','12,400.00'],['معمل','-1,250.00']])+'<h4>فواتير</h4>'+tbl(['المورد','رقم الفاتورة','تاريخها','قيمة المستلم'],[['صيدلية النور','INV-1','2026-11-24','4,200.00']])+'<h4>الطلبات</h4>'+tbl(['النوع','المبلغ','الكمية','مرجع المستند','السبب','الحالة','الإجراء'],[['سداد مورد','5,000.00','—','R1','دفعة','قيد المراجعة',bt('supplier-review','a1','مراجعة')],['مرتجع','900.00','—','R2','تالف','معتمد','—']]);wire(b);clicked.length=0;
AC.decorate(b,'suppliers');assert.equal(b.querySelectorAll('[data-ac-card]').length,5);const st=b.querySelector('.ac-sum').textContent;assert.match(st,/11,150/,'sum of balances');assert.match(st,/طلبات قيد المراجعة\s*1/);assert.match(st,/مرتجعات\s*1/);
assert.ok(b.querySelector('.ac-chip.t-wait')&&b.querySelector('.ac-chip.t-ok'),'status colours');b.querySelector('.ac-cards [data-fin-action="supplier-review"]').click();assert.deepEqual(clicked,['supplier-review:a1']);
// ---- month-end (handlers bound the way month-end-accounts.js does: onclick on the nodes)
b.innerHTML='<div class="table-wrap"><table class="data-table"><thead><tr><th>الجهة</th><th>النسبة</th><th>الحالات</th><th>المستحق</th><th>اتسدد</th><th>مستني اعتماد</th><th>المتبقي</th><th></th></tr></thead><tbody><tr><td>فيزيتا<br><small>علينا</small></td><td>10%</td><td>48</td><td>9,600.00</td><td>6,700.00</td><td>1,200.00</td><td>1,700.00</td><td><button class="btn" data-mea-settle="visita">طلب سداد</button> <button class="btn ghost" data-mea-lines="visita">التفاصيل</button></td></tr></tbody></table></div>';
let hit=[];b.querySelectorAll('button').forEach(x=>{x.onclick=()=>hit.push(x.textContent);});AC.decorate(b,'month-end');
assert.match(b.querySelector('.ac-sum').textContent,/9,600/);assert.equal(b.querySelectorAll('.ac-cards button').length,2,'both buttons in the card');b.querySelector('[data-mea-settle]').click();b.querySelector('[data-mea-lines]').click();assert.deepEqual(hit,['طلب سداد','التفاصيل']);
// wiring
const html=fs.readFileSync('index.html','utf8');assert.ok(html.includes('assets/js/accounts-cards.js')&&html.includes('assets/css/accounts-cards.css'));
assert.match(fs.readFileSync('assets/js/finance-cash.js','utf8'),/SSMPDAccountsCards\.decorate\(body,tab\)/);assert.match(fs.readFileSync('assets/js/month-end-accounts.js','utf8'),/decorate\(box,'month-end'\)/);
console.log('PASS accounts cards: payments, suppliers, month-end — tiles, search, filters, back, buttons moved intact.');
