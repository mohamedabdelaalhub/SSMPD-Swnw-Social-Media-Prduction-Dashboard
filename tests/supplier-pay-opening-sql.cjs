// ci:fast
// 20261217020000 — the supplier's opening balance is payable in «طلب سداد مورد» like an invoice. PGlite: the shared supplier fixture
// with steps A + B + C and the LIVE supplier_command text; the approved opening is the exact shape 20261216830000 writes (a
// supplier_actions 'supplier_opening' row + one supplier_events +amount). Checks: the payable opening is listed (receivable / pending
// ones are not), partial ≤ left, pending reserves, approval posts the usual 2111/1112, statement closing == balance with the payment
// labelled on the opening (not «سداد قديم غير مربوط»), invoice + opening in one payment, a bounced cheque re-opens it, link_old to the
// opening, the voucher lists it, another supplier's opening refused, grants, exact rollback (refused once used), live body == migration.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const MIGS=['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
const MIG=fs.readFileSync('supabase/migrations/20261217020000_supplier_pay_opening.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261217020000_supplier_pay_opening.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/supplier-pay-opening-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE));
// what 20261216830000 leaves behind (its own path is tested in tests/supplier-opening-balance-*)
const OPEN=`create function clinic_finance.supplier_command_pre_opening(text,jsonb,uuid) returns uuid language sql as $$select null::uuid$$;
alter table clinic_finance.supplier_actions add constraint supplier_actions_kind_check check (kind in ('supplier_payment','supplier_refund','supplier_return','patient_return','supplier_opening'));
insert into clinic_finance.supplier_actions(id,kind,supplier_id,amount,reference,note,payload,created_by,created_at,status,reviewed_by,reviewed_at) values
 ('${U(80)}','supplier_opening','${U(10)}',26507,'OB-1','رصيد افتتاحي','{"direction":"payable","as_of":"2026-11-30"}','${U(1)}','2026-12-16 20:00+02','approved','${U(2)}','2026-12-16 21:00+02'),
 ('${U(81)}','supplier_opening','${U(11)}',300,'OB-2','رصيد افتتاحي','{"direction":"receivable","as_of":"2026-11-30"}','${U(1)}','2026-12-16 20:00+02','approved','${U(2)}','2026-12-16 21:00+02'),
 ('${U(82)}','supplier_opening','${U(12)}',500,'OB-3','رصيد افتتاحي','{"direction":"payable","as_of":"2026-11-30"}','${U(1)}','2026-12-16 20:00+02','pending',null,null);
insert into clinic_finance.supplier_events(supplier_id,amount,description,created_at) values('${U(10)}',26507,'رصيد افتتاحي — OB-1','2026-12-16 21:00+02'),('${U(11)}',-300,'رصيد افتتاحي — OB-2','2026-12-16 21:00+02');`;
const fresh=async()=>{const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND,...MIGS,OPEN]) await db.exec(s);return db;};
const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10);
(async()=>{
  const db=await fresh();await db.exec(MIG);
  await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const run=async(me,fn,a,p={})=>{await db.exec(`set t.me='${me}'`);try{return (await db.query(`select public.${fn}($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const pay=(me,a,p)=>run(me,'clinic_finance_supplier_pay',a,p),inv=(me,a,p)=>run(me,'clinic_finance_supplier_invoices',a,p);
  const cmd=async(me,a,p)=>{await db.exec(`set t.me='${me}'`);return (await db.query(`select public.clinic_finance_supplier_command($1,$2::jsonb,null) r`,[a,JSON.stringify(p)])).rows[0].r;};
  const ACC=U(1),FM=U(2);
  const balOk=async()=>{for(const s of [U(10),U(11),U(12)]){const S=await inv(ACC,'statement',{supplier_id:s});assert.equal(Number(S.closing),Number(S.balance),'closing == balance');}};
  await balOk();
  let C=await pay(ACC,'context',{supplier_id:U(10)});
  let op=C.invoices.find(i=>i.kind==='opening');
  assert.ok(op,'the payable opening is listed');assert.equal(op.id,U(80));assert.equal(op.reference,'رصيد افتتاحي (حتى 30/11/2026)');assert.equal(Number(op.open),26507);
  assert.equal((await pay(ACC,'context',{supplier_id:U(11)})).invoices.some(i=>i.kind==='opening'),false,'a receivable opening is not a payable line');
  assert.equal((await pay(ACC,'context',{supplier_id:U(12)})).invoices.some(i=>i.kind==='opening'),false,'a pending opening is not listed');
  const base={supplier_id:U(10),method:'bank',reference:'TRX-7000',note:'دفعة من الرصيد الافتتاحي'};
  await assert.rejects(pay(ACC,'request',{...base,token:U(901),invoices:[{id:U(80),amount:26508}]}),/أكبر من الباقي على الفاتورة رصيد افتتاحي \(26507/);
  await assert.rejects(pay(ACC,'request',{...base,supplier_id:U(12),token:U(901),invoices:[{id:U(82),amount:1}]}),/مش للمورد ده/,'pending opening');
  await assert.rejects(pay(ACC,'request',{...base,supplier_id:U(11),token:U(901),invoices:[{id:U(80),amount:1}]}),/مش للمورد ده/,'another supplier\'s opening');
  const P1=await pay(ACC,'request',{...base,token:U(901),invoices:[{id:U(80),amount:7000}]});
  assert.equal(Number(P1.amount),7000);
  C=await pay(ACC,'context',{supplier_id:U(10)});op=C.invoices.find(i=>i.kind==='opening');
  assert.equal(Number(op.open),19507);assert.equal(Number(op.reserved),7000);
  await cmd(FM,'review',{id:P1.id,approve:true,note:'معتمد'});
  assert.deepEqual((await db.query(`select l.account,l.debit::float d,l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='supplier_payment' and e.source_id=$1 order by l.debit desc`,[P1.id])).rows,[{account:'2111',d:7000,c:0},{account:'1112',d:0,c:7000}]);
  await balOk();
  let S=await inv(ACC,'statement',{supplier_id:U(10)});
  assert.ok(S.rows.some(r=>r.kind==='payment'&&r.label==='سداد على فواتير رصيد افتتاحي (تحويل بنكي TRX-7000)'&&r.linked));
  assert.equal(Number(S.unlinked_paid),1000,'only the old 1000 is unlinked');
  C=await pay(ACC,'context',{supplier_id:U(10)});op=C.invoices.find(i=>i.kind==='opening');assert.equal(Number(op.open),19507);assert.equal(Number(op.paid),7000);assert.equal(Number(op.reserved),0);
  let V=await inv(ACC,'print_voucher',{id:P1.id});
  assert.deepEqual(V.openings.map(o=>[o.reference,Number(o.this)]),[['رصيد افتتاحي (حتى 30/11/2026)',7000]]);assert.deepEqual(V.invoices,[]);
  // invoice + opening in one payment
  const P2=await pay(ACC,'request',{...base,reference:'TRX-2',token:U(902),invoices:[{id:U(50),amount:100},{id:U(80),amount:500}]});
  assert.equal(Number(P2.amount),600);await cmd(FM,'review',{id:P2.id,approve:true,note:'معتمد'});
  V=await inv(ACC,'print_voucher',{id:P2.id});assert.equal(V.invoices.length,1);assert.equal(V.openings.length,1);
  // a bounced cheque on the opening re-opens it
  const Q=await pay(ACC,'request',{supplier_id:U(10),method:'cheque',note:'شيك',token:U(903),invoices:[{id:U(80),amount:1000}],cheque:{no:'777',bank:'بنك',due_date:today,payee:'شركة النور'}});
  await cmd(FM,'review',{id:Q.id,approve:true,note:'معتمد'});
  op=(await pay(ACC,'context',{supplier_id:U(10)})).invoices.find(i=>i.kind==='opening');assert.equal(Number(op.open),18007);
  await pay(FM,'cheque_bounce',{id:Q.id,note:'ارتد'});
  op=(await pay(ACC,'context',{supplier_id:U(10)})).invoices.find(i=>i.kind==='opening');assert.equal(Number(op.open),19007,'bounced cheque no longer counts');
  await balOk();
  // link the old 1000 payment to the opening
  await pay(ACC,'link_old',{supplier_id:U(10),kind:'action',id:U(72),invoices:[{id:U(80),amount:1000}]});
  op=(await pay(ACC,'context',{supplier_id:U(10)})).invoices.find(i=>i.kind==='opening');assert.equal(Number(op.open),18007);
  S=await inv(ACC,'statement',{supplier_id:U(10)});assert.equal(Number(S.unlinked_paid),0);
  await assert.rejects(pay(ACC,'link_old',{supplier_id:U(10),kind:'action',id:U(72),invoices:[{id:U(80),amount:1}]}),/اتربط بفواتير قبل كده/);
  await balOk();
  // invoices are unaffected
  const L=await inv(ACC,'list',{supplier_id:U(10)});assert.equal(Number(L.invoices.find(i=>i.reference==='INV-1').paid),100);
  const g=(await db.query(`select p.proname,has_function_privilege('authenticated',p.oid,'execute') a,has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_supplier_pay','clinic_finance_supplier_invoices','supplier_statement_rows','supplier_opening_open','supplier_opening_of','supplier_opening_reserved')`)).rows;
  for(const r of g){assert.equal(r.n,false,r.proname);assert.equal(r.a,r.proname.startsWith('clinic_finance_supplier'),r.proname);}
  await assert.rejects(db.exec(RB),/اتربط برصيد افتتاحي/);await db.exec('rollback');
  const d2=await fresh();
  const snap=async()=>(await d2.query(`select pg_get_functiondef('public.clinic_finance_supplier_pay(text,jsonb)'::regprocedure) p,pg_get_functiondef('clinic_finance.supplier_statement_rows(uuid)'::regprocedure) s,
    pg_get_functiondef('public.clinic_finance_supplier_invoices(text,jsonb)'::regprocedure) i,(select count(*)::int from pg_proc) f,
    (select string_agg(column_name||':'||is_nullable,',' order by column_name) from information_schema.columns where table_name='supplier_payment_invoices') c`)).rows[0];
  const s0=await snap();await d2.exec(MIG);await d2.exec(RB);assert.deepEqual(await snap(),s0,'exact rollback');
  console.log('supplier-pay-opening-sql: OK');
})().catch(e=>{console.error(e);process.exit(1);});
