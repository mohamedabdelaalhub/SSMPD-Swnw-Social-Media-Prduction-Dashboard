// ci:fast
// 20261224230000: a drawer surplus that is a patient's payment for a service nobody entered → service income on its own shift, by the owner alone.
// Real treasury / hand-over / case-settlement code. Every refusal writes nothing; the normal surplus way still works; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const rd=f=>fs.readFileSync(f,'utf8'),mig=n=>rd('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)));
 const one=async(q,p)=>(await owner(q,p))[0],num=async(q,p)=>Number(Object.values(await one(q,p))[0]);
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$ select null::uuid $$;`);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 await chart('account_create',{code:'0101010102',name:'درج',kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'درج الليل',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261219210000','20261124190000','20261125050000','20261208920000'])await db.exec(mig(n));
 // later pieces, as the live database has them
 await db.exec(`create table if not exists clinic_finance.cross_shift_settlements(request_id uuid primary key, case_id uuid, amount numeric);
  do $$ begin if to_regprocedure('clinic_finance.branch_visible(uuid)') is null then execute 'create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as ''select true'''; end if;
   if to_regprocedure('public.has_role(text)') is null then execute 'create function public.has_role(r text) returns boolean language sql stable security definer set search_path = pg_catalog, public as ''select exists(select 1 from public.admins where id = public.my_admin_id() and role = r)'''; end if; end $$;
  alter table clinic_finance.entries add column if not exists branch_id uuid;
  alter table clinic_finance.registers add column if not exists branch_id uuid not null default '${id(99)}';`);
 await owner("insert into clinic_finance.accounts(code,name,kind) values('5227','عجز الخزينة','expense'),('4119','زيادة','income') on conflict do nothing");
 await owner("insert into clinic_finance.account_config(code,is_system) values('5227',true),('4119',true) on conflict do nothing");
 const collect=async(shift,amt,who)=>{const e=(await one('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)])).id;
  await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 const net=a=>num('select coalesce(sum(debit-credit),0) from clinic_finance.lines where account=$1',[a]);
 await as(3);const s0=await fin('open_shift',[main.id,key()]);await collect(s0,1000,3);
 // the drawer hands over 200 above its receipts → the surplus is booked as income while the cash is already in the safe
 await as(4);const d=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(d,300,4);await treasury('end_shift',{shift_id:d,counts:{'100':5},note:'فلوس لسه ما اتسجلتش'});
 await as(3);await treasury('transfer_review',{id:(await one('select id from clinic_finance.treasury_transfers where from_shift=$1',[d])).id,approve:true,note:'عدّيت واستلمت'});
 const c=(await one('select id,difference from clinic_finance.cash_cases where shift_id=$1',[d]))||(await one('insert into clinic_finance.cash_cases(shift_id,difference) values($1,200) returning id,difference',[d]));assert.equal(Number(c.difference),200);
 if(!(await one("select count(*)::int n from pg_attribute where attrelid='clinic_finance.cash_cases'::regclass and attname='carried_duplicate'")).n)await owner('alter table clinic_finance.cash_cases add carried_duplicate boolean not null default false');
 const M=rd('supabase/migrations/20261224230000_case_service_income.sql'),RB=rd('supabase/rollbacks/20261224230000_case_service_income.rollback.sql');
 const shot=async()=>JSON.stringify([await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,coalesce(p.proacl::text,'') a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'public'::regnamespace) and p.prokind='f' order by 1"),
  await owner("select conname,pg_get_constraintdef(oid) d from pg_constraint where conrelid='clinic_finance.cash_cases'::regclass order by 1")]);
 const before=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const go=(a,p={},k=key())=>call('clinic_finance_owner_case_service',[a,p,k]);
 const total=async()=>JSON.stringify(await one("select (select count(*) from clinic_finance.entries) e,(select count(*) from clinic_finance.lines) l,(select count(*) from clinic_finance.audit) a,(select jsonb_agg(to_jsonb(k) order by k.id) from clinic_finance.cash_cases k)::text k"));
 const same=async(f,re)=>{const b=await total();await assert.rejects(f,re);assert.equal(await total(),b,'nothing written: '+re);};
 const good={case_id:c.id,amount:'200',note:'خدمة اتدفعت وما اتسجلتش'},cs=()=>one('select * from clinic_finance.cash_cases where id=$1',[c.id]);
 // the owner only
 for(const w of [2,3,4]){await as(w);for(const a of ['preview','apply'])await same(()=>go(a,good),/لصاحب المركز بس/);}
 assert.equal((await one("select has_function_privilege('anon','public.clinic_finance_owner_case_service(text,jsonb,uuid)','execute') g")).g,false);
 await as(1);{const b=await total(),p=await go('preview',{case_id:c.id});assert.deepEqual([Number(p.amount),Number(p.after)-Number(p.book)],[200,200]);assert.equal(await total(),b);}
 for(const [ch,re] of [[{case_id:key()},/غير موجود/],[{case_id:null},/غير موجود/],[{amount:'199.99'},/راجع الرقم/],[{amount:'201'},/راجع الرقم/],[{amount:''},/اكتب المبلغ/],[{amount:'-200'},/اكتب المبلغ/],[{note:'لا'},/اكتب البيان/],[{note:null},/اكتب البيان/]])await same(()=>go('apply',{...good,...ch}),re);
 await same(()=>go('delete',good),/غير معروف/);await same(()=>go('apply',good,null),/مفتاح/);
 // what is not a free surplus
 for(const [set,re] of [["settle_status='pending'",/تسوية بالفعل/],["settle_status='approved'",/تسوية بالفعل/],["carried_duplicate=true",/تسوية بالفعل/],["difference=-200",/عجز مش زيادة/]]){
  await db.exec('reset role');await db.exec('begin');await owner(`update clinic_finance.cash_cases set ${set} where id='${c.id}'`);await as(1);await assert.rejects(()=>go('preview',{case_id:c.id}),re);await db.exec('rollback');}
 // a part already became a patient's receipt → only the remainder
 await db.exec('reset role');await db.exec('begin');await owner('insert into clinic_finance.cross_shift_settlements(request_id,case_id,amount) values($1,$2,150)',[key(),c.id]);await as(1);assert.equal(Number((await go('preview',{case_id:c.id})).amount),50);await db.exec('rollback');
 // an earlier written decision stays as it was
 await db.exec('reset role');await db.exec('begin');await owner("update clinic_finance.cash_cases set status='decided',responsibility='no_employee_fault',decision='no_employee_charge',decision_note='قديم' where id=$1",[c.id]);await as(1);await go('apply',good);{const z=await cs();assert.deepEqual([z.decision,z.decision_note,z.settle_kind],['no_employee_charge','قديم','service_income']);}await db.exec('rollback');
 // the entry
 await as(1);const inc=await net('4110'),sur=await net('4119'),dr=await net('0101010102'),k=key(),r=await go('apply',good,k);
 assert.deepEqual([await net('4110')-inc,await net('4119')-sur,await net('0101010102')-dr],[-200,0,200],'service income, not surplus income');
 {const l=await owner('select e.shift_id,e.source,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.id=$1 order by l.debit desc',[r.entry_id]);
  assert.deepEqual(l.map(z=>[z.shift_id,z.source,z.account,Number(z.debit),Number(z.credit)]),[[d,'cash_case_settlement','0101010102',200,0],[d,'cash_case_settlement','4110',0,200]]);}
 {const z=await cs();assert.deepEqual([z.status,z.responsibility,z.decision,z.settle_status,z.settle_kind,z.settle_entry_id],['decided','process_error','correct_records','approved','service_income',r.entry_id]);}
 assert.equal(await num('select coalesce(sum(debit-credit),0) from clinic_finance.lines'),0,'balanced');
 {const b=await total();assert.deepEqual(await go('apply',good,k),r);assert.equal(await total(),b);await same(()=>go('apply',{...good,note:'كلام تاني خالص'},k),/مفتاح مكرر/);await same(()=>go('apply',good),/تسوية بالفعل/);}
 // rollback: refused once used, exact when not
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/الرجوع ممنوع/);await db.exec('rollback');await owner("update clinic_finance.cash_cases set settle_kind='surplus_income' where id=$1",[c.id]);await db.exec('reset role');await db.exec(RB);assert.equal(await shot(),before);
 {const L=rd('tests/case-service-income-live-rollback.sql'),cut=(s,m)=>s.split('-- >>> '+m+' >>>\n')[1].split('-- <<< '+m+' <<<')[0];assert.equal(cut(L,'body'),cut(M,'body'),'live body == migration');assert.equal(cut(L,'rollback'),cut(RB,'rollback'),'live rollback == rollback');}
 console.log('PASS case service income: owner only, the whole remainder, service income on its own shift, case closed, once, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
