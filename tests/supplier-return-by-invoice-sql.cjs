// ci:fast
// 20261216430000 — «مرتجع من فاتورة» + «إشعار مدين» (step C). PGlite: the shared supplier fixture, steps A + B applied, the LIVE
// clinic_finance_supplier_command text. Checks: context (lines, already returned, left, can_request by role + store permission);
// request (lines of THIS invoice only, quantity ≤ received − returned incl. pending, reason, duplicates, token repeat); the batch
// appears in «pending»; the maker cannot approve; the checker approves the whole batch → stock out of the receipt's store, supplier
// balance and the invoice's returns down by the credit, 2111/1131 postings; one DN for the batch (older single returns keep theirs);
// reject leaves stock untouched; statement closing == balance; grants; exact rollback (refused once used; restores on a fresh copy,
// also when applied right after step A); live body == migration body.
process.env.FIXED_DAY_NOW=process.env.FIXED_DAY_NOW||'2026-12-20T10:00:00Z';require('./helpers/fixed-day.cjs'); // debit notes are numbered per year; the ones below are 2026
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const A=fs.readFileSync('supabase/migrations/20261216410000_supplier_invoices_view.sql','utf8');
const B=fs.readFileSync('supabase/migrations/20261216420000_supplier_pay_by_invoice_cheques.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261216430000_supplier_return_by_invoice.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261216430000_supplier_return_by_invoice.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/supplier-return-by-invoice-live-rollback.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE));
const fresh=async(withB)=>{const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND,A].concat(withB?[B]:[])) await db.exec(s);return db;};
(async()=>{
  const db=await fresh(true);await db.exec(MIG);
  await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const run=async(me,fn,a,p={})=>{await db.exec(`set t.me='${me}'`);try{return (await db.query(`select public.${fn}($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const ret=(me,a,p)=>run(me,'clinic_finance_supplier_return',a,p),inv=(me,a,p)=>run(me,'clinic_finance_supplier_invoices',a,p);
  const ACC=U(1),FM=U(2),REC=U(3),OWN=U(5);
  await assert.rejects(ret(REC,'context',{receipt_id:U(50)}),/ليس لديك صلاحية/);
  let C=await ret(ACC,'context',{receipt_id:U(50)});
  assert.equal(C.can_request,false,'accountant without store permission: no request button');
  C=await ret(FM,'context',{receipt_id:U(50)});assert.equal(C.can_request,true);
  assert.deepEqual(C.lines.map(l=>[l.item,Number(l.received),Number(l.returned),Number(l.left)]),[['جوانتي',20,2,18]]);
  C=await ret(FM,'context',{receipt_id:U(51)});assert.deepEqual(C.lines.map(l=>[Number(l.returned),Number(l.left)]),[[5,95]],'pending return counted');
  const bal0=Number((await inv(FM,'statement',{supplier_id:U(10)})).balance);
  const req=(tok,lines,reason='عبوات تالفة')=>ret(FM,'request',{receipt_id:U(50),reason,token:tok,lines});
  await assert.rejects(req(U(800),[{movement_id:U(60),quantity:19}]),/أكبر من المستلم ناقص اللي اترجع قبل كده \(18/);
  await assert.rejects(req(U(800),[{movement_id:U(61),quantity:1}]),/مش من الفاتورة دي/,'a line of another invoice');
  await assert.rejects(req(U(800),[]),/صنف واحد على الأقل/);
  await assert.rejects(req(U(800),[{movement_id:U(60),quantity:1}],'x'),/سبب الإرجاع/);
  await assert.rejects(req(U(800),[{movement_id:U(60),quantity:1},{movement_id:U(60),quantity:1}]),/متكرر/);
  await assert.rejects(req(U(800),[{movement_id:U(60),quantity:0.0001}]),/راجع الكمية/);
  const R1=await req(U(801),[{movement_id:U(60),quantity:3}]);
  assert.equal(R1.lines,1);assert.equal((await req(U(801),[{movement_id:U(60),quantity:3}])).repeat,true,'token repeat');
  // INV-2 batch with the second line, to prove one DN per batch across two requests of one invoice
  const R2=await ret(FM,'request',{receipt_id:U(51),reason:'مقاس غلط',token:U(802),lines:[{movement_id:U(61),quantity:10}]});
  let P=await ret(OWN,'pending');
  assert.deepEqual(P.returns.map(b=>[b.reference,Number(b.amount)]),[['INV-1',285],['INV-2',60]]);assert.equal(P.can_review,true);
  assert.equal((await ret(FM,'pending')).returns[0].mine,true);
  await assert.rejects(ret(FM,'review',{id:R1.id,approve:true,note:'تمام'}),/لا يمكنك اعتماد طلبك/,'maker ≠ checker');
  await assert.rejects(ret(ACC,'review',{id:R1.id,approve:true,note:'تمام'}),/ليس لديك صلاحية/);
  const mv0=(await db.query(`select count(*)::int n from public.inventory_movements where reference_type='supplier_return'`)).rows[0].n;
  const V1=await ret(OWN,'review',{id:R1.id,approve:true,note:'معتمد'});
  assert.equal(V1.approved,true);assert.equal(V1.debit_note,'DN-2026-000002','older single return keeps DN-…-000001');
  await assert.rejects(ret(OWN,'review',{id:R1.id,approve:true,note:'تاني'}),/اتاخد فيه قرار/);
  const mv=(await db.query(`select location_id,quantity_delta::float q from public.inventory_movements where reference_type='supplier_return' and reference_id in (select id from clinic_finance.supplier_actions where payload->>'batch'=$1)`,[R1.id])).rows;
  assert.deepEqual(mv,[{location_id:U(30),q:-3}],'stock out of the receipt store');
  assert.deepEqual((await db.query(`select l.account,l.debit::float d,l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id join clinic_finance.supplier_actions a on a.id=e.source_id where e.source='supplier_return_credit' and a.payload->>'batch'=$1 order by l.debit desc`,[R1.id])).rows,
    [{account:'2111',d:285,c:0},{account:'1131',d:0,c:285}]);
  let S=await inv(FM,'statement',{supplier_id:U(10)});assert.equal(Number(S.balance),bal0-285);assert.equal(Number(S.closing),Number(S.balance));
  const L=await inv(FM,'list',{supplier_id:U(10)});assert.equal(Number(L.invoices.find(i=>i.reference==='INV-1').returns),475,'190 + 285');
  const D=await inv(FM,'print_dn',{id:V1.action_id});
  assert.equal(D.no,'DN-2026-000002');assert.equal(D.lines.length,1);assert.equal(Number(D.amount),285);assert.equal(D.reason,'عبوات تالفة');
  assert.equal(D.invoice.reference,'INV-1');assert.equal(Number(D.invoice.remaining),1710-285);
  assert.equal((await inv(FM,'print_dn',{id:U(70)})).no,'DN-2026-000001');
  // a two-line batch → one DN with both lines: add a receipt line to INV-1 first (a second item in the same delivery)
  await db.exec(`insert into public.inventory_movements(id,item_id,movement_type,quantity_delta,unit_cost,reference_type,reference_id,created_at,location_id) values('${U(64)}','${U(22)}','receipt',12,45,'purchase','${U(40)}','2026-11-05 12:00+02','${U(30)}');
    insert into clinic_finance.supplier_events(supplier_id,movement_id,amount,description,created_at) values('${U(10)}','${U(64)}',540,'توريد أمر شراء','2026-11-05 12:00+02')`);
  const R3=await req(U(803),[{movement_id:U(60),quantity:1},{movement_id:U(64),quantity:2}]);assert.equal(R3.lines,2);
  const V3=await ret(OWN,'review',{id:R3.id,approve:true,note:'معتمد'});
  const D3=await inv(FM,'print_dn',{id:V3.action_id});
  assert.equal(D3.lines.length,2);assert.equal(Number(D3.amount),95+90);assert.equal(D3.no,'DN-2026-000003');
  // reject: nothing moves
  const n0=(await db.query(`select count(*)::int n from public.inventory_movements`)).rows[0].n;
  const V2=await ret(OWN,'review',{id:R2.id,approve:false,note:'مش مطابق'});assert.equal(V2.approved,false);assert.equal(V2.debit_note,null);
  assert.equal((await db.query(`select count(*)::int n from public.inventory_movements`)).rows[0].n,n0);
  for(const s of [U(10),U(11)]){S=await inv(FM,'statement',{supplier_id:s});assert.equal(Number(S.closing),Number(S.balance));}
  assert.equal(mv0+3,(await db.query(`select count(*)::int n from public.inventory_movements where reference_type='supplier_return'`)).rows[0].n);
  await assert.rejects(ret(FM,'nope'),/إجراء غير معروف/);
  const g=(await db.query(`select p.proname,has_function_privilege('authenticated',p.oid,'execute') a,has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_supplier_return','supplier_action_rows','supplier_return_doc','clinic_finance_supplier_invoices')`)).rows;
  for(const r of g){assert.equal(r.n,false);assert.equal(r.a,r.proname.startsWith('clinic_finance_supplier'),r.proname);}
  await assert.rejects(db.exec(RB),/فيه مرتجعات/);await db.exec('rollback');
  for(const withB of [false,true]){
    const d2=await fresh(withB);
    const snap=async()=>(await d2.query(`select pg_get_functiondef('clinic_finance.supplier_action_rows()'::regprocedure) a, pg_get_functiondef('public.clinic_finance_supplier_invoices(text,jsonb)'::regprocedure) i,(select count(*)::int from pg_proc) f,(select count(*)::int from pg_class) c`)).rows[0];
    const s0=await snap();await d2.exec(MIG);await d2.exec(RB);assert.deepEqual(await snap(),s0,'exact rollback (after A'+(withB?' + B':'')+')');
    assert.equal((await d2.query(`select has_function_privilege('authenticated','clinic_finance.supplier_action_rows()'::regprocedure,'execute') a`)).rows[0].a,false);
  }
  console.log('supplier-return-by-invoice-sql: OK');
})().catch(e=>{console.error(e);process.exit(1);});
