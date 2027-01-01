// ci:fast
// 20261217010000 — «مصروف أو أصل ثابت» + «معدلات الإهلاك». PGlite: the shared supplier fixture (+ steps A, B, C) and the LIVE
// clinic_finance.post_inventory_usage text (tests/fixtures/post-inventory-usage-live.sql, 2026-12-17) with its movement trigger, so the
// anchored patch is proven on the real function. Checks: 31 seeded types (shortest life), access; store line → asset with «تعديل المعدل»
// (reason required), maker ≠ checker, accountant can't approve, the store issue posts ONLY 1211/1131 (no 5123), the asset lands in the
// asset register with months / residual / start the existing depreciation reads; on credit from a supplier → 1211/2111 + supplier
// balance, statement closing == balance; expense from cash (leaf account only) and from the store; reject posts nothing; other store
// issues still post 5123; type_save; pending shows default vs edited; grants; exact rollback (refused once used; restores the trigger
// function on a fresh copy); live body == migration body.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const MIGS=['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
const MIG=fs.readFileSync('supabase/migrations/20261217010000_asset_or_expense.sql','utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261217010000_asset_or_expense.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/asset-or-expense-live-rollback.sql','utf8');
const USAGE=fs.readFileSync('tests/fixtures/post-inventory-usage-live.sql','utf8');
assert.equal(LIVE.slice(LIVE.indexOf('-- >>> body >>>\n')+16,LIVE.indexOf('\n-- <<< body <<<')).trim(),MIG.slice(MIG.indexOf('begin;\n')+7,MIG.lastIndexOf('\ncommit;')).trim(),'live body == migration body');
assert.ok(/rollback;\s*$/.test(LIVE));
const EXTRA=`create table clinic_finance.shifts(id uuid primary key default gen_random_uuid());
insert into clinic_finance.shifts(id) values('${U(600)}');
insert into clinic_finance.accounts values('1211','تكلفة الأصول الثابتة','asset'),('1291','مجمع إهلاك الأصول','asset'),('5123','استهلاك مستلزمات','expense'),('05','المصروفات','expense'),('0504','مصروفات التشغيل','expense'),('05040201','مصاريف مستلزمات طبية','expense');
create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),kind text not null,subject text not null,reference text not null unique,amount numeric(14,2) not null,payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),status text not null default 'pending',reviewed_by uuid,review_note text,unique(created_by,token));
${USAGE};
create trigger clinic_finance_inventory_usage after insert on public.inventory_movements for each row execute function clinic_finance.post_inventory_usage();`;
const fresh=async()=>{const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND,...MIGS,EXTRA]) await db.exec(s);return db;};
const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10);
(async()=>{
  const db=await fresh();await db.exec(MIG);
  // tests/asset-gift-sql.cjs re-runs this whole file with the gift funding applied on top: the four fundings must behave exactly as before
  if(process.env.ASSET_EXTRA_MIG)await db.exec(fs.readFileSync(process.env.ASSET_EXTRA_MIG,'utf8'));
  await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const run=async(me,fn,a,p={})=>{await db.exec(`set t.me='${me}'`);try{return (await db.query(`select public.${fn}($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const ac=(me,a,p)=>run(me,'clinic_finance_asset_choice',a,p);
  const ACC=U(1),FM=U(2),REC=U(3);
  const ledger=async(src,id)=>(await db.query(`select l.account,l.debit::float d,l.credit::float c from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source=$1 and e.source_id=$2 order by l.debit desc`,[src,id])).rows;
  await assert.rejects(ac(REC,'context'),/ليس لديك صلاحية/);
  let C=await ac(ACC,'context',{movement_id:U(60)});
  assert.equal(C.types.length,31);const BP=C.types.find(t=>t.name==='جهاز ضغط إلكتروني');assert.equal(Number(BP.life_years),6);assert.equal(Number(BP.rate),16.67);
  assert.equal(Number(C.types.find(t=>t.name.startsWith('كمبيوتر')).life_years),3);
  assert.deepEqual(C.expense_accounts.map(a=>a.code),['05040201','5122','5123'],'leaf expense accounts only');
  assert.equal(Number(C.line.free),18,'20 received − 2 returned');assert.equal(C.line.invoice,'INV-1');assert.equal(C.can_review,false);
  // store line → asset, rate edited
  const st={choice:'asset',funding:'store',movement_id:U(60),quantity:1,asset_type_id:BP.id,start_date:today,name:'جهاز ضغط — الباطنة'};
  await assert.rejects(ac(ACC,'request',{...st,token:U(900),life_years:3}),/سبب تعديل المعدل/);
  await assert.rejects(ac(ACC,'request',{...st,token:U(900),quantity:19,life_years:3,edit_reason:'استخدام يومي'}),/أكبر من المتاح من الصنف ده \(18/);
  await assert.rejects(ac(ACC,'request',{...st,token:U(900),asset_type_id:null}),/نوع الأصل/);
  await assert.rejects(ac(ACC,'request',{...st,token:U(900),choice:'x'}),/مصروف أو أصل ثابت/);
  const R1=await ac(ACC,'request',{...st,token:U(901),life_years:3,edit_reason:'بيتغيّر كل 3 سنين'});
  assert.equal(R1.edited,true);assert.equal(Number(R1.default_rate),16.67);assert.equal(Number(R1.rate),33.33);assert.equal(Number(R1.cost),95);assert.equal(R1.months,36);assert.equal(Number(R1.monthly),2.64);
  assert.equal(R1.debit,'1211');assert.equal(R1.credit,'1131');
  assert.equal((await ac(ACC,'request',{...st,token:U(901),life_years:3,edit_reason:'بيتغيّر كل 3 سنين'})).repeat,true);
  assert.equal(Number((await ac(ACC,'context',{movement_id:U(60)})).line.free),17,'pending reserves');
  await assert.rejects(ac(ACC,'review',{id:R1.id,approve:true,note:'تمام'}),/ليس لديك صلاحية/,'accountant does not approve');
  const P=await ac(FM,'pending');assert.equal(P.items[0].id,R1.id);assert.equal(P.items[0].type,'جهاز ضغط إلكتروني');assert.equal(Number(P.items[0].default_years),6);assert.equal(Number(P.items[0].life_years),3);
  const A1=await ac(FM,'review',{id:R1.id,approve:true,note:'معتمد'});
  assert.equal(A1.status,'approved');assert.match(A1.asset_ref,/^AST-/);
  assert.deepEqual(await ledger('asset_classification',R1.id),[{account:'1211',d:95,c:0},{account:'1131',d:0,c:95}]);
  const mv=(await db.query(`select id,location_id,quantity_delta::float q from public.inventory_movements where reference_type='asset_classification' and reference_id=$1`,[R1.id])).rows;
  assert.deepEqual(mv.map(x=>[x.location_id,x.q]),[[U(30),-1]],'stock leaves the receipt store');
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.entries where source='inventory_usage' and source_id=$1`,[mv[0].id])).rows[0].n,0,'no 5123 consumption for a classified issue');
  const br=(await db.query(`select kind,status,amount::float a,payload from clinic_finance.business_requests where reference=$1`,[A1.asset_ref])).rows[0];
  assert.equal(br.kind,'asset');assert.equal(br.status,'approved');assert.equal(br.a,95);
  assert.equal(br.payload.months,36);assert.equal(Number(br.payload.residual),0);assert.equal(br.payload.start,today);assert.equal(Number(br.payload.life_years),3);assert.equal(Number(br.payload.default_years),6);
  assert.equal(Math.round((br.a-Number(br.payload.residual))/br.payload.months*100)/100,2.64,'the existing monthly depreciation formula');
  // on credit from a supplier: the BP device 2,360, default life
  const bal0=Number((await run(FM,'clinic_finance_supplier_invoices','statement',{supplier_id:U(10)})).balance);
  await assert.rejects(ac(ACC,'request',{choice:'asset',funding:'supplier',supplier_id:U(10),cost:2360,asset_type_id:BP.id,start_date:today,name:'جهاز ضغط',token:U(902)}),/رقم فاتورة المورد/);
  const R2=await ac(ACC,'request',{choice:'asset',funding:'supplier',supplier_id:U(10),supplier_ref:'INV-7781',cost:2360,asset_type_id:BP.id,start_date:today,name:'جهاز ضغط إلكتروني',token:U(902)});
  assert.equal(R2.edited,false);assert.equal(Number(R2.monthly),32.78,'2360 / 72');
  await ac(FM,'review',{id:R2.id,approve:true,note:'معتمد'});
  assert.deepEqual(await ledger('asset_classification',R2.id),[{account:'1211',d:2360,c:0},{account:'2111',d:0,c:2360}]);
  const S=await run(FM,'clinic_finance_supplier_invoices','statement',{supplier_id:U(10)});
  assert.equal(Number(S.balance),bal0+2360);assert.equal(Number(S.closing),Number(S.balance));assert.ok(S.rows.some(r=>r.kind==='charge'&&r.label.includes('INV-7781')));
  // expense from cash (leaf account only) and from the store
  await assert.rejects(ac(ACC,'request',{choice:'expense',funding:'cash',shift_id:U(600),cost:150,name:'كرسي',expense_account:'05',token:U(903)}),/حساب المصروف/,'a header account is refused');
  await assert.rejects(ac(ACC,'request',{choice:'expense',funding:'cash',cost:150,name:'كرسي',expense_account:'05040201',token:U(903)}),/الوردية النقدية/);
  const R3=await ac(ACC,'request',{choice:'expense',funding:'cash',shift_id:U(600),cost:150,name:'كرسي انتظار',expense_account:'05040201',token:U(903)});
  await ac(FM,'review',{id:R3.id,approve:true,note:'معتمد'});
  assert.deepEqual(await ledger('asset_classification',R3.id),[{account:'05040201',d:150,c:0},{account:'1111',d:0,c:150}]);
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.business_requests where payload->>'classification_id'=$1`,[R3.id])).rows[0].n,0,'expense adds no asset');
  const R4=await ac(ACC,'request',{choice:'expense',funding:'store',movement_id:U(61),quantity:2,name:'شاش',expense_account:'5123',token:U(904)});
  assert.equal(Number(R4.cost),12);await ac(FM,'review',{id:R4.id,approve:true,note:'معتمد'});
  assert.deepEqual(await ledger('asset_classification',R4.id),[{account:'5123',d:12,c:0},{account:'1131',d:0,c:12}]);
  // reject: nothing moves
  const R5=await ac(ACC,'request',{choice:'expense',funding:'bank',cost:10,name:'تجربة',expense_account:'5123',token:U(905)});
  const n0=(await db.query(`select count(*)::int n from clinic_finance.entries`)).rows[0].n;
  const X=await ac(FM,'review',{id:R5.id,approve:false,note:'مش مطابق'});assert.equal(X.status,'rejected');
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.entries`)).rows[0].n,n0);
  await assert.rejects(ac(FM,'review',{id:R5.id,approve:true,note:'تاني'}),/مش متاح/);
  // maker ≠ checker
  const R6=await ac(FM,'request',{choice:'expense',funding:'bank',cost:10,name:'تجربة 2',expense_account:'5123',token:U(906)});
  await assert.rejects(ac(FM,'review',{id:R6.id,approve:true,note:'تمام'}),/طلبك بنفسك/);
  // other store issues still post 5123
  await db.exec(`set t.me='${FM}'`);
  await db.exec(`insert into public.inventory_movements(id,item_id,movement_type,quantity_delta,unit_cost,reference_type,location_id) values('${U(70)}'::uuid,'${U(21)}','issue',-1,6,'staff_supply','${U(30)}')`).catch(async()=>{await db.exec('rollback');await db.exec(`insert into public.inventory_movements(item_id,movement_type,quantity_delta,unit_cost,reference_type,location_id) values('${U(21)}','issue',-1,6,'staff_supply','${U(30)}')`);});
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.entries where source='inventory_usage'`)).rows[0].n,1,'a normal issue still posts consumption');
  // rates table
  await assert.rejects(ac(REC,'type_save',{name:'جديد',life_years:4}),/ليس لديك صلاحية/);
  const T=await ac(ACC,'type_save',{name:'ميزان طبي',life_years:4});assert.equal(Number(T.rate),25);
  await assert.rejects(ac(ACC,'type_save',{name:'ميزان طبي',life_years:4}),/موجود/);
  const T2=await ac(ACC,'type_save',{id:BP.id,name:'جهاز ضغط إلكتروني',life_years:5});assert.equal(Number(T2.rate),20);
  assert.equal(Number((await ac(FM,'pending')).items.find(i=>i.id===R1.id).default_years),6,'a type edit does not change a recorded asset');
  await assert.rejects(ac(ACC,'nope'),/إجراء غير معروف/);
  const g=(await db.query(`select p.proname,has_function_privilege('authenticated',p.oid,'execute') a,has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_asset_choice','asset_choice_row','asset_line_free','post_inventory_usage')`)).rows;
  for(const r of g){assert.equal(r.n,false,r.proname);assert.equal(r.a,r.proname==='clinic_finance_asset_choice',r.proname);}
  await assert.rejects(db.exec(RB),/فيه تصنيفات/);await db.exec('rollback');
  const d2=await fresh();
  const snap=async()=>(await d2.query(`select pg_get_functiondef('clinic_finance.post_inventory_usage()'::regprocedure) u,(select count(*)::int from pg_proc) f,(select count(*)::int from pg_class) c`)).rows[0];
  const s0=await snap();await d2.exec(MIG);assert.notEqual((await snap()).u,s0.u);await d2.exec(RB);assert.deepEqual(await snap(),s0,'exact rollback');
  console.log('asset-or-expense-sql: OK');
})().catch(e=>{console.error(e);process.exit(1);});
