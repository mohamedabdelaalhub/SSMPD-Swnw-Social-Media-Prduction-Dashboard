// ci:fast
// 20261223237000: «سوّيها» on a request the cashier of a handed-over shift confirmed. Real treasury / hand-over / case / cross-shift code:
// she hands over 590 against 390 → case +200 → the visit's 200 is posted on HER shift; every refusal leaves nothing; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('assert/strict');
const EXTRA=(process.env.XS_EXTRA||'').split(',').filter(Boolean),WHEN=process.env.XS_WHEN||'before';   // other migrations, applied before / after this one
(async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
try{
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8'),rd=f=>fs.readFileSync(f,'utf8');
 const one=async(q,p)=>(await owner(q,p))[0],num=async(q,p)=>Number(Object.values(await one(q,p))[0]);
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));if(!(await db.query("select to_regprocedure('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)') r")).rows[0].r)await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
 create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Mariam','reception')",[id(5),id(6)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الخزينة الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const r1=await treasury('register_save',{name:'درج الليل',treasury_kind:'collection',account_code:'0101010102',assigned_to:id(4),parent_register_id:main.id});
 const r2=await treasury('register_save',{name:'درج الصبح',treasury_kind:'collection',account_code:'0101010103',assigned_to:id(5),parent_register_id:main.id});
 await db.exec('reset role');for(const n of ['20261218010000','20261218020000','20261218150000','20261218160000','20261219210000','20261124190000','20261125050000','20261208920000'])await db.exec(mig(n));
 await db.exec("alter table clinic_finance.cash_cases add column carried_duplicate boolean not null default false");   // 20261206610000
 await owner("insert into clinic_finance.accounts(code,name,kind) values('5227','عجز الخزينة','expense'),('4119','زيادة','income') on conflict do nothing");
 await owner("insert into clinic_finance.account_config(code,is_system) values('5227',true),('4119',true) on conflict do nothing");
 // the reception side: a live workspace, the real cross-shift request, and the receipt columns later migrations added
 await db.exec(`create table if not exists admin_extra_roles(admin_id uuid, role text);
  create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(), recipient_admin_id uuid not null, kind text not null, title text not null, created_at timestamptz not null default now(), read_at timestamptz);
  do $$ begin if not exists (select 1 from pg_constraint where conname='staff_notifications_kind_check') then alter table public.staff_notifications add constraint staff_notifications_kind_check check (kind in ('booking_today','arrived')); end if; end $$;
  alter table clinic_reception.payments add column if not exists receipt_no text, add column if not exists note text;
  create or replace function clinic_reception.access(p_workspace uuid, p_action text) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$ select public.my_admin_id() $$;`);
 await db.exec(mig('20261217600000'));
 const ws=(await one("insert into clinic_reception.workspaces(name,mode,owner_id) values('XS','live',$1) returning id",[id(1)])).id;
 for(const m of (WHEN==='before'?EXTRA:[]))await db.exec(rd(m));
 const pt=(await one("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'XS-1','مريض تجربة','',$2) returning id",[ws,id(1)])).id;
 const rr=(await one("insert into clinic_reception.registers(workspace_id,name,direction,finance_register_id) values($1,'درج الليل','both',$2) returning id",[ws,r1.id])).id;
 const collect=async(shift,amt)=>{const e=(await one('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(4)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,0),($1,'4110',0,$2)",[e,amt]);};
 // fixture rows only: visits / invoices without the booking journey
 const visit=async(...amts)=>{await db.exec('reset role;set session_replication_role=replica');const v=key();await db.query('insert into clinic_reception.visits(id,workspace_id,appointment_id,patient_id,opened_by) values($1,$2,$3,$4,$5)',[v,ws,key(),pt,id(1)]);
  for(const a of amts)await db.query("insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,kind,amount,description) values($1,$2,$3,'service',$4,'خدمة')",[ws,pt,v,a]);await db.exec('set session_replication_role=origin');return v;};
 const night=async(got,counts,note)=>{   // a night shift: receipts, then the end of the shift received by the main safe
  await as(4);const s=await call('clinic_booking_shift',['open',{register_id:r1.id},key()]);await collect(s,got);
  const rs=(await one("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,finance_shift_id) values($1,$2,$3,$4) returning id",[ws,rr,id(4),s])).id;
  await as(4);await treasury('end_shift',{shift_id:s,counts,note});await owner("update clinic_reception.shifts set status='reviewed' where id=$1",[rs]);
  const tr=(await one("select id from clinic_finance.treasury_transfers where from_shift=$1 and status='pending'",[s])).id;return {s,rs,receive:async()=>{await as(3);await treasury('transfer_review',{id:tr,approve:true,note:'عدّيت واستلمت'});}};};
 const xs=(a,p)=>call('clinic_reception_cross_shift',[ws,a,p,key()]);
 const ask=async(v,rs,amount,yes=true)=>{await as(5);const r=await xs('request',{visit_id:v,shift_id:rs,amount});if(yes){await as(4);assert.equal((await xs('confirm',{id:r.id})).status,'confirmed_closed');}return r.id;};
 const ok=(id_)=>xs('decide',{id:id_,approve:true});
 const total=async()=>JSON.stringify([await num('select count(*) from clinic_finance.entries'),await num('select count(*) from clinic_reception.journal'),await num('select count(*) from clinic_reception.payments'),await num('select count(*) from clinic_reception.allocations'),await num("select coalesce(sum(debit-credit),0) from clinic_finance.lines where account='1122'")]);
 const book=async()=>num('select clinic_finance.treasury_balance($1)',[r1.id]),safe=async()=>num('select clinic_finance.treasury_balance($1)',[main.id]),income=async()=>num("select coalesce(sum(credit-debit),0) from clinic_finance.lines where account='4119'"),
  kase=async s=>one('select * from clinic_finance.cash_cases where shift_id=$1',[s]),same=async(f,re,m)=>{const b=await total();await assert.rejects(f,re,m);assert.equal(await total(),b,'nothing written: '+(m||re));};
 await as(3);await fin('open_shift',[main.id,key()]);

 const M=rd('supabase/migrations/20261223237000_cross_shift_settle.sql'),RB=rd('supabase/rollbacks/20261223237000_cross_shift_settle.rollback.sql');
 const shot=async()=>JSON.stringify(await owner("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) m,coalesce(p.proacl::text,'') a from pg_proc p where p.pronamespace in ('clinic_finance'::regnamespace,'clinic_reception'::regnamespace) and p.prokind='f' order by 1"))+JSON.stringify(await owner("select relname from pg_class where relnamespace='clinic_finance'::regnamespace and relkind='r' order by 1"));

 // before: the button can only refuse
 const a=await night(390,{'100':5,'50':1,'20':2},'فلوس لسه ما اتسجلتش');await a.receive();const c1=await kase(a.s);assert.equal(Number(c1.difference),200);assert.equal(await book(),-200);
 const v1=await visit(200),q1=await ask(v1,a.rs,200);await as(2);await same(()=>ok(q1),/لسه مش متركبة/);
 const s0=await shot();await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 for(const m of (WHEN==='after'?EXTRA:[]))await db.exec(rd(m));

 // who: the function itself refuses the presser, the cashier and anyone outside the accounts, whatever calls it
 const direct=async(who,r)=>{await as(who);await db.exec('reset role');return db.query('select clinic_finance.cross_shift_collect_settle($1)',[r]);};
 await same(()=>direct(5,q1),/للحسابات بس/);await same(()=>direct(4,q1),/للحسابات بس/);
 await owner("insert into admin_extra_roles values($1,'accountant')",[id(4)]);await same(()=>direct(4,q1),/وغير صاحبة الوردية/);await owner('delete from admin_extra_roles');
 for(const f of ['cross_shift_collect_settle(uuid)','cross_shift_ok(text,uuid,uuid)'])for(const r of ['anon','authenticated'])assert.equal((await one('select has_function_privilege($1,$2,$3) g',[r,'clinic_finance.'+f,'execute'])).g,false,f);
 // the case has a settlement waiting / is a duplicate; the visit owes nothing yet
 await owner("update clinic_finance.cash_cases set settle_status='pending' where id=$1",[c1.id]);await as(2);await same(()=>ok(q1),/عليها تسوية بالفعل/);
 await owner("update clinic_finance.cash_cases set settle_status='approved' where id=$1",[c1.id]);await as(2);await same(()=>ok(q1),/عليها تسوية بالفعل/);
 await owner('update clinic_finance.cash_cases set settle_status=null,carried_duplicate=true where id=$1',[c1.id]);await as(2);await same(()=>ok(q1),/عليها تسوية بالفعل/);
 await owner('update clinic_finance.cash_cases set carried_duplicate=false where id=$1',[c1.id]);
 await owner('update clinic_reception.invoices set credit_amount=0,payer_amount=150 where visit_id=$1',[v1]).catch(()=>owner('update clinic_reception.invoices set payer_amount=150 where visit_id=$1',[v1]));
 await as(2);await same(()=>ok(q1),/50.* ج بس — نفّذ الخدمة/);await owner('update clinic_reception.invoices set payer_amount=0 where visit_id=$1',[v1]);
 // above the surplus
 await owner('update clinic_reception.cross_shift_collects set amount=201 where id=$1',[q1]);await as(2);await same(()=>ok(q1),/أكبر من اللي فاضل/);await owner('update clinic_reception.cross_shift_collects set amount=200 where id=$1',[q1]);
 // an ordinary entry on an ended shift is still refused, also under the collection's own source name
 for(const src of ['fixture','reception_invoice_payment'])await assert.rejects(()=>owner("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,'x',$3,$4)",[src,key(),a.s,id(2)]),/انتهت الوردية/);

 // the settlement: her drawer −200 → 0; the safe, the surplus income and the case untouched; the visit paid; the receipt in her name
 const safe0=await safe(),inc0=await income();await as(2);assert.equal((await ok(q1)).status,'settled');
 assert.deepEqual([await book(),await safe()-safe0,await income()-inc0],[0,0,0]);
 assert.equal(await num('select sum(clinic_reception.due(id)) from clinic_reception.invoices where visit_id=$1',[v1]),0);
 const p1=await one('select * from clinic_reception.payments where created_by=$1',[id(4)]);assert.deepEqual([Number(p1.amount),p1.method,p1.shift_id],[200,'cash',a.rs]);
 const en=await owner("select e.shift_id,e.source,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id join clinic_reception.journal j on j.finance_entry_id=e.id where j.dimensions->>'cross_shift_request'=$1 order by l.debit desc",[q1]);
 assert.deepEqual(en.map(l=>[l.shift_id,l.source,l.account,Number(l.debit),Number(l.credit)]),[[a.s,'reception_invoice_payment','0101010102',200,0],[a.s,'reception_invoice_payment','1122',0,200]]);
 {const c=await kase(a.s);assert.deepEqual([c.status,c.settle_status,Number(c.difference)],['recorded',null,200],'the case is the accounts\' own decision');}
 assert.equal(await num('select clinic_finance.case_settle_amount($1)',[c1.id]),0,'nothing is left to book as a surplus');
 // second press
 await as(2);await same(()=>ok(q1),/مع صاحبة الوردية/);await same(()=>direct(2,q1),/اتسوّى قبل كده/);
 // the door is shut again for that journal row
 {const j=(await one("select id from clinic_reception.journal where dimensions->>'cross_shift_request'=$1",[q1])).id;assert.equal((await one("select clinic_finance.cross_shift_ok('reception_invoice_payment',$1,$2) v",[j,a.s])).v,false);}

 // two visits on one surplus of 300 while another shift of the same drawer is 500 over: each case only gives its own
 await owner("update clinic_finance.shifts set status='reviewed' where id=$1",[a.s]);
 const b=await night(100,{'200':2},'زيادة 300');await b.receive();await owner("update clinic_finance.shifts set status='reviewed' where id=$1",[b.s]);
 const c=await night(100,{'200':3},'زيادة 500');
 const vw=await visit(50),qw=await ask(vw,c.rs,50);await as(2);await same(()=>ok(qw),/لسه ما اتقفلتش/,'not received yet');await c.receive();
 assert.equal(await book(),-800);
 const v2=await visit(100,150),q2=await ask(v2,b.rs,250),v3=await visit(60),q3=await ask(v3,b.rs,60);
 await as(2);await ok(q2);assert.equal(await book(),-550);assert.equal(await num("select count(*) from clinic_finance.entries where source='reception_invoice_payment_multi'"),2,'one entry per invoice');
 await as(2);await same(()=>ok(q3),/فاضل من زيادة الوردية \(50/,'the other shift\'s surplus is not used');
 // a balanced shift has no surplus to give; an unconfirmed request cannot be settled
 await owner("update clinic_finance.shifts set status='reviewed' where id=$1",[c.s]);const d=await night(100,{'100':1});await d.receive();
 const v4=await visit(70),q4=await ask(v4,d.rs,70);await as(2);await same(()=>ok(q4),/مفيهاش زيادة/);
 const v5=await visit(70),q5=await ask(v5,c.rs,70,false);await same(()=>direct(2,q5),/أيوه استلمتها/);
 assert.equal(await num('select coalesce(sum(debit)-sum(credit),0) from clinic_finance.lines'),0,'balanced');
 assert.equal(await num('select count(*) from clinic_finance.cash_cases'),3,'no new case');
 if(EXTRA.length){console.log('PASS with '+EXTRA.length+' other migrations '+WHEN);return;}
 // exact rollback; the settled requests are kept
 await db.exec('reset role');await db.exec(RB);assert.equal(await num('select count(*) from clinic_finance.cross_shift_settlements_backup'),2);await db.exec('drop table clinic_finance.cross_shift_settlements_backup');assert.equal(await shot(),s0,'exact rollback');
 await db.exec(M);await db.exec(RB);
 {const L=rd('tests/cross-shift-settle-live-rollback.sql'),bd=s=>s.split('\nbegin;\n')[1].split('\ncommit;')[0];
  assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],bd(M),'live dry-run body == migration body');assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],bd(RB),'live rollback block == rollback file');assert.match(L,/\nrollback;\s*$/);
  // the live file as sent, on this database
  await db.exec(`create schema if not exists auth;create table if not exists auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
   alter table public.admins alter column id set default gen_random_uuid(), add column if not exists user_id uuid, add column if not exists email text, add column if not exists active boolean default true;
   alter table clinic_reception.workspaces add column if not exists branch_id uuid;create or replace function public.default_branch_id() returns uuid language sql stable as $$select '${key()}'::uuid$$;update clinic_reception.workspaces set branch_id=public.default_branch_id();
   create or replace function clinic_reception.xs_no() returns trigger language plpgsql as $$begin new.receipt_no:='T';return new;end$$;create trigger xs_no before insert on clinic_reception.payments for each row execute function clinic_reception.xs_no();
   create or replace function public.my_admin_id() returns uuid language sql stable security definer set search_path=pg_catalog,public as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
   set session_replication_role=replica;insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,status,created_by) values('${ws}','${key()}','${key()}','${key()}',1,'{}','completed','${id(1)}');set session_replication_role=origin;
   alter table clinic_reception.appointments drop constraint if exists appointments_provider_id_fkey, drop constraint if exists appointments_service_id_fkey;`);
  const out=(await db.exec(L.replace(/\nrollback;\s*$/,'\n'))).pop().rows;await db.exec('rollback');for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);assert.equal(out.length,11);}
 console.log('PASS cross-shift settle: 200 above the receipts of a handed-over shift goes to the patient\'s visit on that shift; every refusal writes nothing; two requests share one surplus and never another shift\'s; the ended-shift door opens for these rows only; exact rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
