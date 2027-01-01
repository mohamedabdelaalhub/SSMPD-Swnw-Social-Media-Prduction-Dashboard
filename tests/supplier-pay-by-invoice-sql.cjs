// ci:fast
// 20261216420000 — «طلب سداد مورد» بالفواتير + الشيكات تحت الصرف (step B). PGlite: the shared supplier fixture, step A applied, and the
// LIVE clinic_finance_supplier_command text (tests/fixtures/supplier-command-live.sql, pg_get_functiondef 2026-12-16) so both
// anchored patches are proven on the real function. Checks: the old direct supplier_payment request is refused; invoices required,
// ≤ what is left (pending requests reserve), duplicates / other supplier refused, token repeat; maker ≠ checker; bank approval posts
// 2111/1112 and the invoices show paid; linking an old payment (once, ≤ its amount); cheque fields required, number unique per
// account, a rejected request frees the number; cheque approval posts 2111/2113; «اتصرف» only from the due date (2113/1112);
// «ارتد» financial manager only (2113/2111 + back on the supplier, no longer paid on its invoice); the cheques list; the voucher lists
// invoices + cheque; statement closing == supplier_balance for every supplier throughout; grants; the exact rollback (refused while
// used, restores supplier_command / step A / the method check / 2113 on a fresh copy); live body == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const A=fs.readFileSync('supabase/migrations/20261216410000_supplier_invoices_view.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261216420000_supplier_pay_by_invoice_cheques.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216420000_supplier_pay_by_invoice_cheques.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/supplier-pay-by-invoice-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE),'live dry-run ends in rollback');
const fresh=async()=>{const db=new PGlite();await db.exec(SCHEMA);await db.exec(DATA);await db.exec(FIN);await db.exec(COMMAND);await db.exec(A);return db;};
const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10),tomorrow=new Date(Date.now()+26*3600e3).toISOString().slice(0,10);
(async()=>{
  const db=await fresh();
  const cmdBefore=(await db.query(`select pg_get_functiondef('public.clinic_finance_supplier_command(text,jsonb,uuid)'::regprocedure) d`)).rows[0].d;
  await db.exec(MIG);
  await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const as=async me=>db.exec(`set t.me='${me}'`);
  const pay=async(me,a,p={})=>{await as(me);try{return (await db.query(`select public.clinic_finance_supplier_pay($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const inv=async(me,a,p={})=>{await as(me);return (await db.query(`select public.clinic_finance_supplier_invoices($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;};
  const cmd=async(me,a,p,tok)=>{await as(me);try{return (await db.query(`select public.clinic_finance_supplier_command($1,$2::jsonb,$3) r`,[a,JSON.stringify(p),tok||U(900+Math.floor(Math.random()*90))])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const ACC=U(1),FM=U(2),REC=U(3);
  const balOk=async()=>{for(const s of [U(10),U(11),U(12)]){const S=await inv(ACC,'statement',{supplier_id:s});assert.equal(Number(S.closing),Number(S.balance),'closing == balance '+s);assert.ok(!S.rows.some(r=>r.kind==='adjust'));}};
  const ledger=async src=>(await db.query(`select l.account,l.debit::float d,l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source=$1 order by l.debit desc`,[src])).rows;
  await balOk();
  // the old direct request is refused (rule: every supplier payment names its invoices)
  await assert.rejects(cmd(ACC,'request',{kind:'supplier_payment',supplier_id:U(10),amount:100,method:'bank',reference:'TRX-9',note:'دفعة'}),/لازم تختار الفواتير/);
  // a refund / return through the command still work as before (no invoice needed)
  assert.ok(await cmd(ACC,'request',{kind:'supplier_refund',supplier_id:U(11),amount:5,method:'bank',reference:'RF-9',note:'رد صغير'}));
  await assert.rejects(pay(REC,'context',{supplier_id:U(10)}),/ليس لديك صلاحية/);
  let C=await pay(ACC,'context',{supplier_id:U(10)});
  const open=Object.fromEntries(C.invoices.map(i=>[i.reference,Number(i.open)]));
  assert.deepEqual(open,{'INV-1':1710,'INV-2':600});
  assert.equal(C.unlinked.length,1);assert.equal(C.unlinked[0].kind,'action');assert.equal(Number(C.unlinked[0].amount),1000);
  assert.equal(C.can_create,true);assert.equal(C.can_review,false,'accountant does not review');
  // validation
  const base={supplier_id:U(10),method:'bank',reference:'TRX-20',note:'سداد ديسمبر'};
  await assert.rejects(pay(ACC,'request',{...base,token:U(501),invoices:[]}),/فاتورة واحدة على الأقل/);
  await assert.rejects(pay(ACC,'request',{...base,token:U(501),invoices:[{id:U(51),amount:700}]}),/أكبر من الباقي على الفاتورة INV-2 \(600/);
  await assert.rejects(pay(ACC,'request',{...base,token:U(501),invoices:[{id:U(51),amount:10},{id:U(51),amount:5}]}),/متكررة/);
  await assert.rejects(pay(ACC,'request',{...base,token:U(501),invoices:[{id:U(52),amount:10}]}),/مش للمورد ده/);
  await assert.rejects(pay(ACC,'request',{...base,token:U(501),invoices:[{id:U(51),amount:10.005}]}),/راجع المبلغ/);
  await assert.rejects(pay(ACC,'request',{...base,method:'visa',token:U(501),invoices:[{id:U(51),amount:10}]}),/حدد طريقة السداد/);
  // a bank payment on two invoices (partial on INV-1)
  const P1=await pay(ACC,'request',{...base,token:U(501),invoices:[{id:U(50),amount:500},{id:U(51),amount:600}]});
  assert.equal(Number(P1.amount),1100);
  assert.equal((await pay(ACC,'request',{...base,token:U(501),invoices:[{id:U(50),amount:500},{id:U(51),amount:600}]})).repeat,true,'token repeat');
  C=await pay(ACC,'context',{supplier_id:U(10)});
  assert.deepEqual(C.invoices.map(i=>[i.reference,Number(i.open)]),[['INV-1',1210]],'pending request reserves; INV-2 fully reserved is hidden');
  await assert.rejects(pay(ACC,'request',{...base,token:U(502),invoices:[{id:U(51),amount:1}]}),/أكبر من الباقي/);
  await assert.rejects(cmd(ACC,'review',{id:P1.id,approve:true,note:'تمام'}),/لا يمكنك اعتماد طلبك|ليس لديك صلاحية/,'maker ≠ checker');
  await cmd(FM,'review',{id:P1.id,approve:true,note:'معتمد'});
  assert.deepEqual(await ledger('supplier_payment'),[{account:'2111',d:1100,c:0},{account:'1112',d:0,c:1100}]);
  let L=await inv(ACC,'list',{supplier_id:U(10)});let by=Object.fromEntries(L.invoices.map(i=>[i.reference,i]));
  assert.equal(Number(by['INV-1'].paid),500);assert.equal(Number(by['INV-1'].remaining),1210);assert.equal(Number(by['INV-2'].remaining),0);
  assert.equal(Number(L.unlinked_paid),1000,'only the old 1000 is unlinked now');
  await balOk();
  let V=await inv(ACC,'print_voucher',{id:P1.id});
  assert.equal(V.invoices.length,2);assert.equal(V.cheque,null);
  assert.deepEqual(V.invoices.map(i=>[i.reference,Number(i.before),Number(i.this),Number(i.remaining)]),[['INV-1',0,500,1210],['INV-2',0,600,0]]);
  let S=await inv(ACC,'statement',{supplier_id:U(10)});
  assert.ok(S.rows.some(r=>r.kind==='payment'&&r.label==='سداد على فواتير INV-1، INV-2 (تحويل بنكي TRX-20)'));
  // link the old 1000 payment: over its amount refused, then 1000 on INV-1, once
  await assert.rejects(pay(ACC,'link_old',{supplier_id:U(10),kind:'action',id:U(72),invoices:[{id:U(50),amount:1100}]}),/أكبر من مبلغ السداد/);
  await pay(ACC,'link_old',{supplier_id:U(10),kind:'action',id:U(72),invoices:[{id:U(50),amount:1000}]});
  await assert.rejects(pay(ACC,'link_old',{supplier_id:U(10),kind:'action',id:U(72),invoices:[{id:U(50),amount:1}]}),/اتربط بفواتير قبل كده/);
  L=await inv(ACC,'list',{supplier_id:U(10)});assert.equal(Number(L.unlinked_paid),0);
  by=Object.fromEntries(L.invoices.map(i=>[i.reference,i]));assert.equal(Number(by['INV-1'].remaining),210);
  // lenos: link the legacy 400 event, then a cheque for the rest of LEN-9 (140)
  C=await pay(ACC,'context',{supplier_id:U(11)});assert.equal(C.unlinked[0].kind,'event');assert.equal(Number(C.unlinked[0].amount),400);
  await pay(ACC,'link_old',{supplier_id:U(11),kind:'event',id:C.unlinked[0].id,invoices:[{id:U(52),amount:400}]});
  S=await inv(ACC,'statement',{supplier_id:U(11)});assert.ok(S.rows.some(r=>r.kind==='unlinked'&&r.linked&&r.label.startsWith('سداد على فواتير LEN-9 — ')));
  const chq={no:'00412387',bank:'البنك الأهلي — الحساب الجاري',due_date:today,payee:'lenos'};
  await assert.rejects(pay(ACC,'request',{supplier_id:U(11),method:'cheque',note:'شيك',token:U(510),invoices:[{id:U(52),amount:140}],cheque:{...chq,no:''}}),/رقم الشيك/);
  const Q1=await pay(ACC,'request',{supplier_id:U(11),method:'cheque',note:'شيك ديسمبر',token:U(510),invoices:[{id:U(52),amount:140}],cheque:chq});
  assert.equal((await db.query(`select reference,method from clinic_finance.supplier_actions where id=$1`,[Q1.id])).rows[0].reference,'شيك 00412387','reference defaults to the cheque number');
  await assert.rejects(pay(ACC,'request',{supplier_id:U(10),method:'cheque',note:'شيك',token:U(511),invoices:[{id:U(50),amount:10}],cheque:chq}),/متسجل قبل كده/,'same number, same account');
  // a rejected request frees its number
  const Q0=await pay(ACC,'request',{supplier_id:U(10),method:'cheque',note:'شيك',token:U(512),invoices:[{id:U(50),amount:10}],cheque:{...chq,no:'777'}});
  await cmd(FM,'review',{id:Q0.id,approve:false,note:'رقم غلط'});
  assert.equal((await db.query(`select status from clinic_finance.supplier_cheques where action_id=$1`,[Q0.id])).rows[0].status,'void');
  const Q2=await pay(ACC,'request',{supplier_id:U(10),method:'cheque',note:'شيك',token:U(513),invoices:[{id:U(50),amount:100}],cheque:{...chq,no:'777'}});
  const Q3=await pay(ACC,'request',{supplier_id:U(10),method:'cheque',note:'شيك آجل',token:U(514),invoices:[{id:U(50),amount:50}],cheque:{...chq,no:'888',due_date:tomorrow}});
  for(const q of [Q1,Q2,Q3]) await cmd(FM,'review',{id:q.id,approve:true,note:'معتمد'});
  assert.deepEqual((await db.query(`select l.account,sum(l.debit)::float d,sum(l.credit)::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='supplier_payment' and e.source_id = any($1::uuid[]) group by l.account order by l.account`,[[Q1.id,Q2.id,Q3.id]])).rows,
    [{account:'2111',d:290,c:0},{account:'2113',d:0,c:290}],'cheques post to 2113 on approval');
  await balOk();
  V=await inv(ACC,'print_voucher',{id:Q1.id});
  assert.equal(V.cheque.no,'00412387');assert.equal(V.cheque.bank,chq.bank);assert.equal(V.cheque.status,'open');assert.equal(V.method,'cheque');
  assert.deepEqual(V.invoices.map(i=>[i.reference,Number(i.before),Number(i.this),Number(i.remaining)]),[['LEN-9',400,140,0]],'linked legacy 400 counted before');
  // cheques list: open first, by due date, due flag
  let K=await pay(ACC,'cheques');
  assert.deepEqual(K.cheques.filter(c=>c.status==='open').map(c=>[c.no,c.due]),[['00412387',true],['777',true],['888',false]]);
  assert.equal(K.cheques.some(c=>c.no==='777'&&c.status==='void'),false,'void cheques are not listed');
  // clear: from the due date only
  await assert.rejects(pay(ACC,'cheque_clear',{id:Q3.id,note:'صرف'}),/لسه ميعاده ما جاش/);
  await assert.rejects(pay(ACC,'cheque_clear',{id:Q1.id,note:''}),/اكتب ملاحظة/);
  await pay(ACC,'cheque_clear',{id:Q1.id,note:'ظهر في كشف البنك'});
  assert.deepEqual(await ledger('supplier_cheque_clear'),[{account:'2113',d:140,c:0},{account:'1112',d:0,c:140}]);
  await assert.rejects(pay(ACC,'cheque_clear',{id:Q1.id,note:'تاني'}),/مش تحت الصرف/);
  // bounce: financial manager only; back on the supplier; no longer paid on INV-1
  const before=Number((await inv(ACC,'statement',{supplier_id:U(10)})).balance);
  await assert.rejects(pay(ACC,'cheque_bounce',{id:Q2.id,note:'رصيد غير كافي'}),/ليس لديك صلاحية/);
  await pay(FM,'cheque_bounce',{id:Q2.id,note:'رصيد غير كافي'});
  assert.deepEqual(await ledger('supplier_cheque_bounce'),[{account:'2113',d:100,c:0},{account:'2111',d:0,c:100}]);
  S=await inv(ACC,'statement',{supplier_id:U(10)});assert.equal(Number(S.balance),before+100);
  assert.ok(S.rows.some(r=>r.kind==='charge'&&r.label.startsWith('شيك مرتد — رقم 777')));
  L=await inv(ACC,'list',{supplier_id:U(10)});by=Object.fromEntries(L.invoices.map(i=>[i.reference,i]));
  assert.equal(Number(by['INV-1'].paid),1550,'500 + 1000 + 50 (the bounced 100 no longer counts)');
  await balOk();
  K=await pay(ACC,'cheques');
  assert.deepEqual(K.cheques.map(c=>[c.no,c.status]),[['888','open'],['00412387','cleared'],['777','bounced']]);
  await assert.rejects(pay(ACC,'nope'),/إجراء غير معروف/);
  // grants
  const g=(await db.query(`select p.proname,has_function_privilege('authenticated',p.oid,'execute') a,has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_supplier_pay','clinic_finance_supplier_command','clinic_finance_supplier_invoices','supplier_invoice_rows','supplier_statement_rows','supplier_invoice_open','supplier_cheque_void')`)).rows;
  for(const r of g){assert.equal(r.n,false,r.proname+' anon');assert.equal(r.a,r.proname.startsWith('clinic_finance_supplier'),r.proname+' authenticated');}
  // rollback refused while used
  await assert.rejects(db.exec(RB),/فيه شيكات/);await db.exec('rollback');
  // exact rollback on a fresh copy
  const d2=await fresh();
  const snap=async()=>(await d2.query(`select (select pg_get_functiondef('public.clinic_finance_supplier_command(text,jsonb,uuid)'::regprocedure)) c,
    (select pg_get_functiondef('public.clinic_finance_supplier_invoices(text,jsonb)'::regprocedure)) i,
    (select pg_get_functiondef('clinic_finance.supplier_invoice_rows()'::regprocedure)) r,
    (select pg_get_functiondef('clinic_finance.supplier_statement_rows(uuid)'::regprocedure)) s,
    (select pg_get_constraintdef(oid) from pg_constraint where conname='supplier_actions_method_check') k,
    (select count(*)::int from clinic_finance.accounts) a, (select count(*)::int from pg_proc) f`)).rows[0];
  const s0=await snap();assert.equal(s0.c,cmdBefore);
  await d2.exec(MIG);assert.notEqual((await snap()).c,s0.c);
  await d2.exec(RB);assert.deepEqual(await snap(),s0,'rollback restores everything');
  for(const fn of ['supplier_invoice_rows','supplier_statement_rows'])
    assert.equal((await d2.query(`select has_function_privilege('authenticated',p.oid,'execute') a from pg_proc p where proname=$1`,[fn])).rows[0].a,false,fn+' closed after rollback');
  await d2.exec(MIG);
  console.log('supplier-pay-by-invoice-sql: OK');
})().catch(e=>{console.error(e);process.exit(1);});
