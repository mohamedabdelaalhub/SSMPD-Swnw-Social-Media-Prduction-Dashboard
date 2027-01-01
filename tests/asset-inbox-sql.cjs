// ci:fast
// 20261219350000 «تنبيه الأصول» (owner 2026-12-19 «ابني تنبيه الأصول»; standing rule: every request reaches its approver in the orange
// button). PGlite on the shared supplier fixture + the real 20261217010000 + 20261219330000 (gift) + this file. Checks:
// (1) the WHOLE existing asset-or-expense test and gift test still pass with this file on top;
// (2) the live dry-run file runs here as written (body + rollback block verbatim, live grants, every check true, nothing kept);
// (3) inbox: pending → «requests» source 'asset_classification' for a finance reviewer (counted), «mine» for the maker (not counted),
//     nothing for a role without finance review; decided by the existing 'review';
// (4) duplicate guard: same supplier + normalized invoice no. refused while pending / approved; rejected / cancelled / another supplier /
//     store / gift not blocked; same token = the earlier row;
// (5) 'cancel': maker only, pending only, status 'cancelled', frees the store line; (6) re-run refused; exact rollback on a fresh copy.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),os=require('os'),path=require('path'),assert=require('node:assert/strict'),{execFileSync}=require('child_process');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const MIGS=['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
const BASE=fs.readFileSync('supabase/migrations/20261217010000_asset_or_expense.sql','utf8');
const GIFT=fs.readFileSync('supabase/migrations/20261219330000_asset_gift.sql','utf8');
const MIG_F='supabase/migrations/20261219350000_asset_inbox.sql',MIG=fs.readFileSync(MIG_F,'utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261219350000_asset_inbox.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/asset-inbox-live-rollback.sql','utf8');
const USAGE=fs.readFileSync('tests/fixtures/post-inventory-usage-live.sql','utf8');
const src=fs.readFileSync('tests/asset-or-expense-sql.cjs','utf8');
const EXTRA=src.slice(src.indexOf('const EXTRA=`')+13,src.indexOf('`;',src.indexOf('const EXTRA=`'))).replace('${U(600)}',U(600)).replace('${USAGE}',USAGE);
// a minimal «للمراجعة النهاردة» (the real one is a long wrapper chain over reception + finance; only its shape matters here)
const INBOX=`create function public.clinic_review_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('visible', true, 'requests', '[]'::jsonb, 'counts', jsonb_build_object('requests', 0, 'total', 0)) $$;
  revoke all on function public.clinic_review_inbox() from public, anon; grant execute on function public.clinic_review_inbox() to authenticated;`;
const fresh=async()=>{const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND,...MIGS,EXTRA,BASE,GIFT,INBOX]) await db.exec(s);return db;};
const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10);
(async()=>{
  // (1) existing tests with this file on top (asset-or-expense: gift + this; gift test unchanged — it applies gift only)
  const both=path.join(os.tmpdir(),'asset-inbox-extra-'+process.pid+'.sql');
  fs.writeFileSync(both,GIFT+'\n'+INBOX+'\n'+MIG);
  try{execFileSync(process.execPath,['tests/asset-or-expense-sql.cjs'],{env:{...process.env,ASSET_EXTRA_MIG:both},stdio:'pipe'});}finally{fs.unlinkSync(both);}
  // the live file carries the body and the rollback block verbatim
  const body=MIG.split('copied verbatim into tests/asset-inbox-live-rollback.sql) >>>\n')[1].split('-- <<< body <<<')[0];
  assert.ok(LIVE.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
  const rbdo=RB.slice(RB.indexOf('do $$\n'),RB.indexOf('end $$;\n')+7);
  assert.ok(LIVE.includes('execute $rbq$'+rbdo+'$rbq$;'),'live file runs the rollback block verbatim');
  assert.ok(/rollback;\s*$/.test(LIVE));
  assert.ok(/ro_wall_attach/.test(MIG)===false,'no new table → no ro_wall line needed');

  // (2) the live file, fixture shaped like live
  const db=await fresh();
  await db.exec(`alter table public.admins add column user_id uuid, add column created_at timestamptz default now(), add column email text; update public.admins set user_id=id;
    create schema auth; create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create or replace function public.my_admin_id() returns uuid language sql stable as $$select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid),nullif(current_setting('t.me',true),'')::uuid)$$;
    revoke all on schema clinic_finance from public, authenticated;
    grant select on public.admins to authenticated;`);
  if(!(await db.query(`select count(*)::int n from public.inventory_suppliers where active`)).rows[0].n>=2) throw new Error('fixture needs 2 suppliers');
  assert.equal((await db.query(`select has_schema_privilege('authenticated','clinic_finance','usage') u`)).rows[0].u,false);
  const out=(await db.exec(LIVE)).find(r=>r.fields.some(f=>f.name==='chk')).rows;
  if(process.env.SHOW) console.table(out);
  for(const r of out) assert.equal(r.ok,true,r.chk+': '+r.detail);
  assert.ok(out.some(r=>r.chk==='999 all checks')&&out.length>=13,'all live checks ran');
  assert.equal((await db.query(`select to_regprocedure('clinic_finance.asset_choice_before_inbox(text,jsonb)') p`)).rows[0].p,null,'live file keeps nothing');

  // (3)–(5) applied for real
  await db.exec(MIG);
  await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  await db.exec(`select set_config('request.jwt.claim.sub','',false)`);
  const run=async(me,a,p={})=>{await db.exec(`set t.me='${me}'`);try{return (await db.query(`select public.clinic_finance_asset_choice($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const inbox=async me=>{await db.exec(`set t.me='${me}'`);return (await db.query(`select public.clinic_review_inbox() r`)).rows[0].r;};
  const ACC=U(1),FM=U(2);
  const ty=(await run(ACC,'context')).types[0].id;
  const sup=(await db.query(`select id from public.inventory_suppliers where active order by name`)).rows.map(r=>r.id);
  const req={choice:'asset',funding:'supplier',cost:500,name:'شاشة عرض',asset_type_id:ty,start_date:today,supplier_id:sup[0]};
  const A=await run(ACC,'request',{...req,supplier_ref:'INV-1163',token:U(960)});
  await assert.rejects(run(ACC,'request',{...req,supplier_ref:' inv 1163 ',token:U(961)}),/مسجّلة من قبل/);
  await assert.rejects(run(FM,'request',{...req,supplier_ref:'inv/١١٦٣',token:U(961)}),/مسجّلة من قبل/,'any maker, Arabic digits');
  assert.equal((await run(ACC,'request',{...req,supplier_ref:'INV-1163',token:U(960)})).repeat,true,'same token = earlier row');
  const B=await run(ACC,'request',{...req,supplier_id:sup[1],supplier_ref:'INV-1163',token:U(962)});
  assert.equal(B.status,'pending','another supplier is not a duplicate');
  // inbox
  const ibF=await inbox(FM),ibA=await inbox(ACC);
  const rowF=ibF.requests.find(r=>r.id===A.id);
  assert.ok(rowF&&rowF.source==='asset_classification'&&rowF.mine===false&&rowF.rpc==='clinic_finance_asset_choice'&&rowF.action==='review'&&Number(rowF.amount)===500&&rowF.note_required===true);
  assert.equal(ibF.counts.requests,2);assert.equal(ibF.counts.total,2);
  assert.equal(ibA.requests.filter(r=>r.source==='asset_classification').length,0,'the accountant (no finance review) does not get them');
  const FM2=(await db.query(`insert into public.admins(id,name,role,active,user_id) values('${U(970)}','مدير مالي 2','financial_manager',true,'${U(970)}') returning id`)).rows[0].id;
  // cancel
  await assert.rejects(run(FM,'cancel',{id:A.id}),/صاحبه فقط/);
  const C=await run(ACC,'cancel',{id:A.id,note:'اتسجل غلط'});
  assert.equal(C.status,'cancelled');assert.equal(C.review_note,'ألغاه صاحب الطلب: اتسجل غلط');
  await assert.rejects(run(ACC,'cancel',{id:A.id}),/لم يعد بانتظار الاعتماد/);
  await assert.rejects(run(FM,'review',{id:A.id,approve:true,note:'تمام'}),/مش متاح للاعتماد/);
  assert.ok(!(await inbox(FM)).requests.some(r=>r.id===A.id),'cancelled leaves the inbox');
  assert.equal((await db.query(`select count(*)::int n from clinic_finance.audit where action='asset_choice_cancel'`)).rows[0].n,1);
  const A2=await run(ACC,'request',{...req,supplier_ref:'inv1163',token:U(963)});
  await run(FM,'review',{id:A2.id,approve:true,note:'معتمد'});
  await assert.rejects(run(ACC,'request',{...req,supplier_ref:'INV 1163',token:U(964)}),/مسجّلة من قبل.*معتمدة/,'approved blocks');
  await assert.rejects(run(ACC,'cancel',{id:A2.id}),/لم يعد بانتظار الاعتماد/);
  const R=await run(ACC,'request',{...req,supplier_ref:'X-9',token:U(965)});
  await run(FM,'review',{id:R.id,approve:false,note:'مرفوض'});
  assert.equal((await run(ACC,'request',{...req,supplier_ref:'x9',token:U(966)})).status,'pending','rejected does not block');
  // store line: cancel frees the quantity
  const mv=(await db.query(`select id, clinic_finance.asset_line_free(id)::float f from public.inventory_movements where movement_type='receipt' and reference_type='purchase' and unit_cost>0 order by created_at limit 1`)).rows[0];
  const S=await run(ACC,'request',{choice:'expense',funding:'store',movement_id:mv.id,quantity:1,expense_account:'5123',token:U(967)});
  assert.equal(Number((await db.query(`select clinic_finance.asset_line_free($1) f`,[mv.id])).rows[0].f),mv.f-1);
  await run(ACC,'cancel',{id:S.id});
  assert.equal(Number((await db.query(`select clinic_finance.asset_line_free($1) f`,[mv.id])).rows[0].f),mv.f,'cancel frees the store line');
  // grants
  const gr=(await db.query(`select p.proname,has_function_privilege('authenticated',p.oid,'execute') a,has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_asset_choice','asset_choice_before_inbox','clinic_review_inbox','review_inbox_before_asset','asset_ref_key')`)).rows;
  assert.equal(gr.length,5);
  for(const r of gr){assert.equal(r.n,false,r.proname);assert.equal(r.a,['clinic_finance_asset_choice','clinic_review_inbox'].includes(r.proname),r.proname);}
  void FM2;
  // (6) exact rollback on a fresh copy (with a cancelled row: it becomes rejected)
  const d2=await fresh();
  const snap=async()=>(await d2.query(`select pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure) f,
      pg_get_functiondef('public.clinic_review_inbox()'::regprocedure) i,
      (select string_agg(conname||' '||pg_get_constraintdef(oid),'; ' order by conname) from pg_constraint where conrelid='clinic_finance.asset_classifications'::regclass) k,
      (select string_agg(indexname,',' order by indexname) from pg_indexes where tablename='asset_classifications') x,
      (select count(*)::int from pg_proc where pronamespace='clinic_finance'::regnamespace) np,
      (select count(*)::int from clinic_finance.asset_choice_saved_defs) s,
      (select proacl::text from pg_proc where oid='public.clinic_finance_asset_choice(text,jsonb)'::regprocedure) g,
      (select proacl::text from pg_proc where oid='public.clinic_review_inbox()'::regprocedure) gi`)).rows[0];
  const s0=await snap();await d2.exec(MIG);assert.notDeepEqual(await snap(),s0);
  await d2.exec(`set t.me='${ACC}'`);
  const t=(await d2.query(`select public.clinic_finance_asset_choice('request',$1::jsonb) r`,[JSON.stringify({...req,asset_type_id:(await d2.query(`select id from clinic_finance.asset_types where active limit 1`)).rows[0].id,supplier_ref:'RB-1',token:U(980)})])).rows[0].r;
  await d2.query(`select public.clinic_finance_asset_choice('cancel',$1::jsonb)`,[JSON.stringify({id:t.id})]);
  await d2.exec(RB);assert.deepEqual(await snap(),s0,'exact rollback');
  assert.equal((await d2.query(`select status from clinic_finance.asset_classifications where id=$1`,[t.id])).rows[0].status,'rejected');
  await d2.exec(MIG);   // applies again after the rollback
  console.log('asset-inbox-sql: OK');
  process.exit(0);
})().catch(e=>{console.error(e.stdout?String(e.stdout)+String(e.stderr):e);process.exit(1);});
