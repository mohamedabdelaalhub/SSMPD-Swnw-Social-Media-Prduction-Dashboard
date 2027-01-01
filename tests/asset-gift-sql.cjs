// ci:fast
// 20261219330000 «هدية من شركة (بدون مقابل)» (owner 2026-12-19 «موافق ابني الهدايا»). PGlite on the shared supplier fixture + the real
// 20261217010000. Checks: (1) the WHOLE existing asset-or-expense test passes with the gift migration on top (store / supplier / cash /
// bank unchanged); (2) the live dry-run file runs here as written (body + rollback guard verbatim; every check true; nothing kept);
// (3) gift rules: asset only, donor = supplier or typed name, value > 0, letter ref optional, maker ≠ checker, Dr 1211 / Cr the gift
// account, no supplier / store / cash / bank movement, asset registered (method gift, months); (4) the gift account code is written in
// ONE place; (5) re-run refused; rollback refused once a gift exists, exact on a fresh copy.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict'),{execFileSync}=require('child_process');
const {SCHEMA,DATA,U,FIN,COMMAND}=require('./fixtures/supplier-invoices.cjs');
const MIGS=['20261216410000_supplier_invoices_view','20261216420000_supplier_pay_by_invoice_cheques','20261216430000_supplier_return_by_invoice'].map(f=>fs.readFileSync('supabase/migrations/'+f+'.sql','utf8'));
const BASE=fs.readFileSync('supabase/migrations/20261217010000_asset_or_expense.sql','utf8');
const GIFT_F='supabase/migrations/20261219330000_asset_gift.sql',GIFT=fs.readFileSync(GIFT_F,'utf8');
const RB=fs.readFileSync('supabase/rollbacks/20261219330000_asset_gift.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/asset-gift-live-rollback.sql','utf8');
const USAGE=fs.readFileSync('tests/fixtures/post-inventory-usage-live.sql','utf8');
const src=fs.readFileSync('tests/asset-or-expense-sql.cjs','utf8');
const EXTRA=src.slice(src.indexOf('const EXTRA=`')+13,src.indexOf('`;',src.indexOf('const EXTRA=`'))).replace('${U(600)}',U(600)).replace('${USAGE}',USAGE);
const fresh=async()=>{const db=new PGlite();for(const s of [SCHEMA,DATA,FIN,COMMAND,...MIGS,EXTRA,BASE]) await db.exec(s);return db;};
const today=new Date(Date.now()+2*3600e3).toISOString().slice(0,10);
(async()=>{
  // (1) the four existing fundings: the whole existing test, gift applied on top
  execFileSync(process.execPath,['tests/asset-or-expense-sql.cjs'],{env:{...process.env,ASSET_EXTRA_MIG:GIFT_F},stdio:'pipe'});
  // (4) one place
  assert.equal((GIFT.match(/'3120'/g)||[]).length,1,'the gift account code appears once (clinic_finance.gift_asset_account)');
  // live file carries the body and the rollback guard verbatim
  const body=GIFT.split('copied verbatim into tests/asset-gift-live-rollback.sql) >>>\n')[1].split('-- <<< body <<<')[0];
  assert.ok(LIVE.includes('-- >>> body >>>\n'+body+'-- <<< body <<<'),'live body == migration body');
  const rbdo=RB.slice(RB.indexOf('do $$\n'),RB.indexOf('end $$;\n')+7);
  assert.ok(LIVE.includes('execute $rbq$'+rbdo+'$rbq$;'),'live file runs the rollback guard verbatim');
  assert.ok(/rollback;\s*$/.test(LIVE));

  // (2) the live file, with the fixture shaped like live (user_id, created_at, extra roles, jwt identity)
  const db=await fresh();
  await db.exec(`alter table public.admins add column user_id uuid, add column created_at timestamptz default now(), add column email text; update public.admins set user_id=id;
    create schema auth; create table auth.users(id uuid primary key, aud text, role text, email text, created_at timestamptz, updated_at timestamptz);
    create table public.admin_extra_roles(admin_id uuid, role text);
    create or replace function public.my_admin_id() returns uuid language sql stable as $$select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid),nullif(current_setting('t.me',true),'')::uuid)$$;
    revoke all on schema clinic_finance from public, authenticated; -- as live: authenticated reaches finance only through public.* SECURITY DEFINER RPCs
    grant select on public.admins to authenticated; -- live allowed() / my_admin_id() are SECURITY DEFINER; the fixture copies are not`);
  // the live chart: account_config + its real hierarchy guard (20261017212113 + 20261018205000), 03 › 0301 «رأس المال» as group accounts
  const CHART=fs.readFileSync('supabase/migrations/20261018205000_accountant_chart_treasury.sql','utf8');
  const fn=n=>{const i=CHART.indexOf('create function clinic_finance.'+n+'(');return CHART.slice(i,CHART.indexOf('$$;',i)+3);};
  await db.exec(`create table clinic_finance.account_config(code text primary key references clinic_finance.accounts(code), parent_code text references clinic_finance.accounts(code),
      is_system boolean not null default false, active boolean not null default true, archived boolean not null default false, revision integer not null default 1,
      is_postable boolean not null default true, check(code is distinct from parent_code));
    create function clinic_finance.account_in_use(p_code text) returns boolean language sql stable as $q$select exists(select 1 from clinic_finance.lines where account=p_code)$q$;
    ${fn('account_level')};${fn('account_hierarchy_guard')};
    create trigger account_hierarchy_guard before insert or update on clinic_finance.account_config for each row execute function clinic_finance.account_hierarchy_guard();
    insert into clinic_finance.accounts values('03','حقوق الملكية','equity'),('0301','رأس المال','equity');
    insert into clinic_finance.account_config(code,parent_code,is_postable) values('03',null,false),('0301','03',false);`);
  assert.equal((await db.query(`select has_schema_privilege('authenticated','clinic_finance','usage') u`)).rows[0].u,false,'live grants: no USAGE on clinic_finance for authenticated');
  const out=(await db.exec(LIVE)).find(r=>r.fields.some(f=>f.name==='chk')).rows;
  for(const r of out) assert.equal(r.ok,true,r.chk+': '+r.detail);
  if(process.env.SHOW) console.table(out);
  assert.ok(out.some(r=>r.chk==='999 all checks')&&out.length>=12,'all live checks ran');
  assert.equal((await db.query(`select to_regprocedure('clinic_finance.gift_asset_account()') p`)).rows[0].p,null,'live file keeps nothing');

  // (3) gift rules, applied for real
  await db.exec(GIFT);
  await assert.rejects(db.exec(GIFT),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  await db.exec(`select set_config('request.jwt.claim.sub','',false)`);
  const run=async(me,a,p={})=>{await db.exec(`set t.me='${me}'`);try{return (await db.query(`select public.clinic_finance_asset_choice($1,$2::jsonb) r`,[a,JSON.stringify(p)])).rows[0].r;}catch(e){await db.exec('rollback').catch(()=>{});throw e;}};
  const ACC=U(1),FM=U(2);
  const ty=(await run(ACC,'context')).types.find(t=>t.name==='جهاز ضغط إلكتروني').id;
  const g={choice:'asset',funding:'gift',cost:45000,name:'جهاز رسم قلب',asset_type_id:ty,start_date:today};
  await assert.rejects(run(ACC,'request',{...g,choice:'expense',expense_account:'5123',supplier_id:U(10),token:U(950)}),/أصل ثابت بس/);
  await assert.rejects(run(ACC,'request',{...g,token:U(951)}),/الشركة المُهدية/);
  await assert.rejects(run(ACC,'request',{...g,donor_name:'x',token:U(951)}),/الشركة المُهدية/);
  await assert.rejects(run(ACC,'request',{...g,supplier_id:U(10),cost:0,token:U(951)}),/اكتب التمن/);
  await assert.rejects(run(ACC,'request',{...g,supplier_id:U(10),residual:45000,token:U(951)}),/أقل من التمن/);
  const bal0=Number((await db.query(`select clinic_finance.supplier_balance($1) b`,[U(10)])).rows[0].b);
  const mv0=(await db.query(`select count(*)::int n from public.inventory_movements`)).rows[0].n;
  const G1=await run(ACC,'request',{...g,supplier_id:U(10),gift_ref:'خطاب 2026/118',shift_id:U(600),token:U(952)});
  assert.equal(G1.credit,'3120');assert.equal(G1.credit_name,'أصول مهداة');assert.equal(G1.donor,'شركة النور');assert.equal(G1.gift_ref,'خطاب 2026/118');
  assert.equal(Number(G1.monthly),625);assert.equal(G1.months,72);
  assert.equal((await db.query(`select shift_id from clinic_finance.asset_classifications where id=$1`,[G1.id])).rows[0].shift_id,null,'a gift never holds a cash shift');
  const G2=await run(ACC,'request',{...g,donor_name:'شركة المستقبل',cost:1000,token:U(953)});
  assert.equal(G2.donor,'شركة المستقبل');assert.equal(G2.gift_ref,null);
  await assert.rejects(run(ACC,'review',{id:G1.id,approve:true,note:'تمام'}),/ليس لديك صلاحية/);
  await assert.rejects(run(FM,'request',{...g,donor_name:'شركة',token:U(954)}).then(r=>run(FM,'review',{id:r.id,approve:true,note:'تمام'})),/طلبك بنفسك/,'maker ≠ checker');
  const P=await run(FM,'pending');assert.ok(P.items.find(i=>i.id===G1.id&&i.funding==='gift'&&i.donor==='شركة النور'));
  await run(FM,'review',{id:G1.id,approve:true,note:'معتمد'});await run(FM,'review',{id:G2.id,approve:true,note:'معتمد'});
  const led=async id=>(await db.query(`select l.account,l.debit::float d,l.credit::float c,e.shift_id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source='asset_classification' and e.source_id=$1 order by l.debit desc`,[id])).rows;
  assert.deepEqual(await led(G1.id),[{account:'1211',d:45000,c:0,shift_id:null},{account:'3120',d:0,c:45000,shift_id:null}]);
  assert.deepEqual((await led(G2.id)).map(x=>x.account),['1211','3120']);
  assert.equal(Number((await db.query(`select clinic_finance.supplier_balance($1) b`,[U(10)])).rows[0].b),bal0,'the donor supplier owes / is owed nothing');
  assert.equal((await db.query(`select count(*)::int n from public.inventory_movements`)).rows[0].n,mv0,'no store movement');
  const br=(await db.query(`select b.kind,b.status,b.amount::float a,b.payload from clinic_finance.business_requests b join clinic_finance.asset_classifications c on c.asset_request_id=b.id where c.id=$1`,[G1.id])).rows[0];
  assert.equal(br.kind,'asset');assert.equal(br.status,'approved');assert.equal(br.payload.method,'gift');assert.equal(br.payload.months,72);
  assert.equal(Math.round((br.a-Number(br.payload.residual))/br.payload.months*100)/100,625,'the existing monthly depreciation formula');
  assert.equal((await db.query(`select kind from clinic_finance.accounts where code='3120'`)).rows[0].kind,'equity');
  assert.deepEqual((await db.query(`select parent_code,is_system,is_postable from clinic_finance.account_config where code='3120'`)).rows,[{parent_code:'0301',is_system:true,is_postable:true}],'under 0301 «رأس المال»');
  // grants
  const gr=(await db.query(`select p.proname,has_function_privilege('authenticated',p.oid,'execute') a,has_function_privilege('anon',p.oid,'execute') n from pg_proc p where p.proname in ('clinic_finance_asset_choice','asset_choice_row','gift_asset_account')`)).rows;
  for(const r of gr){assert.equal(r.n,false,r.proname);assert.equal(r.a,r.proname==='clinic_finance_asset_choice',r.proname);}
  // (5) rollback: refused once a gift exists; exact on a fresh copy
  await assert.rejects(db.exec(RB),/فيه هدايا متسجّلة/);await db.exec('rollback');
  const d2=await fresh();
  const snap=async()=>(await d2.query(`select pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure) f,
      pg_get_functiondef('clinic_finance.asset_choice_row(clinic_finance.asset_classifications)'::regprocedure) r,
      (select string_agg(conname||' '||pg_get_constraintdef(oid),'; ' order by conname) from pg_constraint where conrelid='clinic_finance.asset_classifications'::regclass) k,
      (select string_agg(attname,',' order by attnum) from pg_attribute where attrelid='clinic_finance.asset_classifications'::regclass and attnum>0 and not attisdropped) c,
      (select count(*)::int from clinic_finance.accounts) a,(select count(*)::int from clinic_finance.asset_choice_saved_defs) s,
      (select proacl::text from pg_proc where oid='public.clinic_finance_asset_choice(text,jsonb)'::regprocedure) g`)).rows[0];
  const s0=await snap();await d2.exec(GIFT);assert.notDeepEqual(await snap(),s0);await d2.exec(RB);assert.deepEqual(await snap(),s0,'exact rollback');
  await d2.exec(GIFT);   // applies again after the rollback
  console.log('asset-gift-sql: OK');
})().catch(e=>{console.error(e.stdout?String(e.stdout)+String(e.stderr):e);process.exit(1);});
