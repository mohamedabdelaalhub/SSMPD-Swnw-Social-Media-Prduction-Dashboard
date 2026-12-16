// ci:fast
// 20261216410000 — «فواتير الموردين» step A (read-only). PGlite with the supplier tables at their real columns and
// clinic_finance.supplier_balance / allowed at their live shape. Two receipts on one order (partial deliveries, linked by created_at),
// a direct invoice, an approved and a pending supplier return, an approved payment, a refund, a legacy payment event, an opening
// event and a live reception journal line on 2111. Checks: access (finance view only), list values, detail lines + returns,
// statement closing == supplier_balance for every supplier (and with a period), «سداد قديم غير مربوط» labels, the 4 print payloads
// and their numbers, unknown action refused, nothing written, exact rollback, live body == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const MIG=fs.readFileSync('supabase/migrations/20261216410000_supplier_invoices_view.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216410000_supplier_invoices_view.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/supplier-invoices-view-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE),'live dry-run ends in rollback');
assert.ok(!/\b(insert|update|delete)\s+(into\s+)?(clinic_finance|public|clinic_reception)\./i.test(MIG),'the migration writes no rows');
const {SCHEMA,DATA,U}=require('./fixtures/supplier-invoices.cjs');
(async()=>{
  const db=new PGlite();
  await db.exec(SCHEMA);await db.exec(DATA);
  const fnsBefore=(await db.query(`select count(*)::int n from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_finance')`)).rows[0].n;
  await db.exec(MIG);
  await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/,'second apply refused');await db.exec('rollback');
  const call=async(me,a,p={})=>{await db.exec(`set t.me='${me||''}'`);return (await db.query(`select public.clinic_finance_supplier_invoices($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;};
  // access
  for(const who of [U(3),U(4),'']) await assert.rejects(call(who,'list'),/ليس لديك صلاحية/,'no finance access refused');
  const L=await call(U(1),'list');
  assert.equal(L.invoices.length,3,'one invoice per receipt');
  const by=Object.fromEntries(L.invoices.map(i=>[i.reference,i]));
  assert.equal(Number(by['INV-1'].total),1900,'INV-1 = its own delivery only (not the whole order)');
  assert.equal(Number(by['INV-2'].total),600,'INV-2 = the second delivery (100 × 6)');
  assert.equal(Number(by['INV-1'].returns),190,'approved return on INV-1');
  assert.equal(Number(by['INV-1'].remaining),1710);
  assert.equal(Number(by['INV-2'].pending_returns),30,'pending return shown, not deducted');
  assert.equal(Number(by['INV-2'].remaining),600);
  assert.equal(by['INV-2'].invoice_date,'2026-11-20','no saved invoice date → the receipt day');
  assert.deepEqual(L.invoices.map(i=>i.no).sort(),['GRN-2026-000001','GRN-2026-000002','GRN-2026-000003']);
  assert.equal(by['INV-1'].pr_no,'PR-2026-000001');assert.equal(by['LEN-9'].pr_no,'PR-2026-000002','issue requests are not counted');
  assert.equal(by['INV-1'].received_by,'أمين مخزن');
  assert.equal(Number(L.unlinked_paid),1400,'approved payment 1000 + legacy payment event 400 (the rejected one ignored)');
  assert.equal((await call(U(2),'list',{supplier_id:U(11)})).invoices.length,1,'filter by supplier');
  // detail
  const D=await call(U(2),'detail',{id:U(51)});
  assert.equal(D.lines.length,1);assert.equal(D.lines[0].item,'شاش');assert.equal(Number(D.lines[0].total),600);assert.equal(D.lines[0].lot,'L-7');
  assert.equal(Number(D.lines[0].requested),100);assert.equal(D.location,'مخزن المستلزمات الرئيسي');
  assert.equal(D.returns.length,1);assert.equal(D.returns[0].status,'pending');assert.equal(D.returns[0].no,null,'a pending return has no debit-note number');
  const D1=await call(U(2),'print_grn',{id:U(50)});
  assert.equal(Number(D1.lines[0].returned),2);assert.equal(D1.returns[0].no,'DN-2026-000001');
  await assert.rejects(call(U(1),'detail',{id:U(99)}),/الفاتورة مش موجودة/);
  // statement == official balance for every supplier, whole history and with a period
  for(const s of L.suppliers){
    const S=await call(U(1),'statement',{supplier_id:s.id});
    assert.equal(Number(S.closing),Number(S.balance),'closing == supplier_balance for '+s.name);
    assert.equal(Number(s.balance),Number(S.balance));
    assert.ok(!S.rows.some(r=>r.kind==='adjust'),'no rounding gap');
    if(S.rows.length) assert.equal(Number(S.rows[S.rows.length-1].balance),Number(S.closing),'running balance ends at closing');
  }
  const N=await call(U(1),'statement',{supplier_id:U(10)});
  // 300 opening + 1900 + 600 − 190 return − 1000 payment + 75 reception (practice workspace ignored) = 1685
  assert.equal(Number(N.balance),1685);
  assert.ok(N.rows.some(r=>r.kind==='payment'&&r.label.startsWith('سداد قديم غير مربوط')&&r.doc==='SP-2026-000001'),'old payment labelled + voucher number');
  assert.ok(N.rows.some(r=>r.kind==='reception'&&Number(r.credit)===0&&Number(r.debit)===75));
  assert.ok(N.rows.some(r=>r.kind==='return'&&Number(r.credit)===190));
  assert.equal(N.invoices.length,2);
  const P=await call(U(1),'statement',{supplier_id:U(10),from:'2026-11-21',to:'2026-11-30'});
  assert.equal(Number(P.opening),2800,'opening = 300 + 1900 + 600 before the period');
  assert.equal(Number(P.closing),1610,'2800 − 190 − 1000');
  const LN=await call(U(1),'statement',{supplier_id:U(11)});
  assert.ok(LN.rows.some(r=>r.kind==='unlinked'&&r.label==='سداد قديم غير مربوط — سداد LEN من فلوس المنصات'));
  assert.ok(LN.rows.some(r=>r.kind==='refund'&&Number(r.debit)===20));
  assert.equal(Number(LN.closing),160,'540 − 400 + 20');
  await assert.rejects(call(U(1),'statement',{supplier_id:U(99)}),/اختار المورد/);
  await assert.rejects(call(U(1),'statement',{supplier_id:U(10),from:'2026-12-01',to:'2026-11-01'}),/راجع الفترة/);
  // prints
  const PR=await call(U(1),'print_pr',{order_id:U(40)});
  assert.equal(PR.no,'PR-2026-000001');assert.equal(PR.requester,'أمين مخزن');assert.equal(PR.reviewer,'مدير مالي');
  assert.equal(PR.lines.length,2);assert.equal(Number(PR.lines.find(l=>l.item==='شاش').total),600,'100 × 60 / 10 per pack');
  await assert.rejects(call(U(1),'print_pr',{order_id:U(42)}),/طلب الشراء مش موجود/,'an issue request is not a purchase request');
  const V=await call(U(1),'print_voucher',{id:U(72)});
  assert.equal(V.no,'SP-2026-000001');assert.equal(Number(V.amount),1000);assert.equal(V.method,'bank');assert.equal(V.reviewed_by,'مدير مالي');
  assert.equal(Number(V.balance_after),1610,'balance right after the payment');assert.deepEqual(V.invoices,[]);
  await assert.rejects(call(U(1),'print_voucher',{id:U(73)}),/لسه ما اتعتمدش/,'rejected payment has no voucher');
  await assert.rejects(call(U(1),'print_voucher',{id:U(70)}),/لسه ما اتعتمدش/,'a return is not a payment voucher');
  const DN=await call(U(1),'print_dn',{id:U(70)});
  assert.equal(DN.no,'DN-2026-000001');assert.equal(Number(DN.amount),190);assert.equal(DN.item,'جوانتي');assert.equal(DN.invoice.reference,'INV-1');
  assert.equal(Number(DN.invoice.remaining),1710);
  await assert.rejects(call(U(1),'print_dn',{id:U(71)}),/لسه ما اتعتمدش/,'pending return has no debit note');
  await assert.rejects(call(U(1),'nope'),/إجراء غير معروف/);
  // read-only: the tables are unchanged
  const cnt=async()=>(await db.query(`select (select count(*) from clinic_finance.supplier_actions)+(select count(*) from clinic_finance.supplier_events)+(select count(*) from clinic_finance.supplier_receipts) n`)).rows[0].n;
  assert.equal(Number(await cnt()),14,'5 actions + 6 events + 3 receipts, unchanged');
  // grants: helpers closed, the RPC open to authenticated only
  const g=(await db.query(`select p.proname, has_function_privilege('authenticated',p.oid,'execute') a, has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_supplier_invoices','supplier_invoice_rows','supplier_action_rows','supplier_statement_rows')`)).rows;
  for(const r of g){assert.equal(r.n,false,r.proname+' anon');assert.equal(r.a,r.proname==='clinic_finance_supplier_invoices',r.proname+' authenticated');}
  // exact rollback
  await db.exec(RB);
  assert.equal((await db.query(`select count(*)::int n from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','clinic_finance')`)).rows[0].n,fnsBefore,'rollback drops exactly what was added');
  await db.exec(MIG);
  console.log('supplier-invoices-view-sql: OK');
})().catch(e=>{console.error(e);process.exit(1);});
