// ci:fast
// 20261218170000 public.clinic_reception_shift_handovers(uuid[]) — «تسليمات هذه الوردية» (owner «موافق» 2026-12-18). PGlite on stand-in
// tables shaped like live: a shift's peer + main handovers with amount / receiver / status / difference, one total line (total handed,
// net difference of received ones, pending), «ended»; null = my own unreviewed shifts; a colleague's shift → only {ended, pending_count};
// a finance role sees all; works with and without Finance 5's difference columns; signed-out refused; double apply refused; rollback removes it.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261218170000_shift_handovers_list.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218170000_shift_handovers_list.rollback.sql','utf8');
{const L=fs.readFileSync('tests/shift-handovers-list-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const u=n=>'10000000-0000-4000-8000-00000000000'+n;
(async()=>{const db=new PGlite(),one=async(q,p)=>(await db.query(q,p)).rows[0];
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  insert into public.admins values('${u(1)}','زينة','reception',true),('${u(2)}','مريم','accountant',true),('${u(3)}','مازن','reception',true),('${u(4)}','قديم','reception',false);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(),name text);insert into clinic_finance.registers(id,name) values('${u(9)}','الخزينة الرئيسية');
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(),cashier_id uuid,status text,ended_at timestamptz,is_main boolean default false,opened_at timestamptz default now());
  create table clinic_finance.peer_handovers(id uuid primary key default gen_random_uuid(),from_shift uuid,to_shift uuid,amount numeric,status text,end_of_shift boolean default false,created_at timestamptz default now());
  create table clinic_finance.treasury_transfers(id uuid primary key default gen_random_uuid(),from_shift uuid,to_register uuid,amount numeric,status text,created_at timestamptz default now());`);
 const sh=async(c,st,ended)=>(await one("insert into clinic_finance.shifts(cashier_id,status,ended_at) values($1,$2,$3) returning id",[c,st,ended])).id;
 const Z=await sh(u(1),'open',null),M=await sh(u(2),'open',null),Q=await sh(u(3),'open',null),OLD=await sh(u(1),'reviewed','2026-12-01');
 await db.query("insert into clinic_finance.peer_handovers(from_shift,to_shift,amount,status,created_at) values($1,$2,3000,'accepted',now()-interval '2 hours'),($1,$2,5710,'pending',now()-interval '1 hour'),($1,$2,100,'rejected',now())",[Z,M]);
 await db.query("insert into clinic_finance.treasury_transfers(from_shift,to_register,amount,status) values($1,$2,500,'approved')",[Z,u(9)]);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 const as=async n=>db.query("select set_config('test.admin',$1,false)",[n?u(n):'']);const call=async a=>(await one('select public.clinic_reception_shift_handovers($1::uuid[]) r',[a])).r;
 await as(1);let r=await call(null);assert.equal(r.length,1,'null = my own unreviewed shift only');let e=r[0];
 assert.equal(e.shift_id,Z);assert.equal(e.ended,false);assert.equal(e.mine,true);assert.equal(e.items.length,4);
 assert.deepEqual(e.items.map(x=>[x.kind,x.status,+x.amount,x.to]),[['peer','accepted',3000,'مريم'],['peer','pending',5710,'مريم'],['peer','rejected',100,'مريم'],['main','approved',500,'الخزينة الرئيسية']]);
 assert.equal(+e.total,9210,'handed = pending + received (rejected excluded)');assert.equal(+e.pending,5710);assert.equal(e.pending_count,1);assert.equal(e.net_difference,null,'blind count: no net difference for the cashier');
 // a colleague's shift: only ended + pending count
 await as(3);r=await call([Z,Q]);const z=r.find(x=>x.shift_id===Z);assert.deepEqual(Object.keys(z).sort(),['ended','mine','pending_count','shift_id'],'no amounts of a colleague');assert.equal(z.pending_count,1);
 // finance role sees all
 await as(2);r=await call([Z]);assert.equal(r[0].items.length,4);
 // ended + pending → ended true; Finance 5's difference column read when present
 await db.query("update clinic_finance.shifts set ended_at=now() where id=$1",[Z]);await db.exec("alter table clinic_finance.peer_handovers add column difference numeric, add column expected_amount numeric;update clinic_finance.peer_handovers set difference=-20,expected_amount=3020 where status='accepted'");
 await as(1);e=(await call([Z]))[0];assert.equal(e.ended,true,'ended shift');
 assert.equal(e.net_difference,null,'blind count: cashier never gets the net difference before review');assert(!('difference' in e.items[0])&&!('expected' in e.items[0]),'nor per-handover difference / expected');
 await as(2);e=(await call([Z]))[0];assert.equal(+e.net_difference,-20,'finance: net difference of received handovers');assert.equal(+e.items[0].difference,-20);assert.equal(+e.items[0].expected,3020);
 await db.query("update clinic_finance.shifts set status='reviewed' where id=$1",[Z]);await as(1);e=(await call([Z]))[0];assert.equal(+e.net_difference,-20,'after review the cashier sees it');
 await as(null);await assert.rejects(()=>call(null),/سجل الدخول/);await as(4);await assert.rejects(()=>call(null),/سجل الدخول/,'inactive refused');
 assert.equal((await one("select has_function_privilege('anon','public.clinic_reception_shift_handovers(uuid[])','execute') x")).x,false);
 await db.exec(RB);assert.equal((await one("select to_regprocedure('public.clinic_reception_shift_handovers(uuid[])') x")).x,null);
 console.log('PASS shift handovers list: own shift rows + one total line, blind count (no expected / difference for the cashier before review) (rejected excluded), colleague → ended + count only, finance sees all, ended flag, Finance 5 difference read when present, signed-out / inactive / anon refused, double apply refused, rollback removes it');
})().catch(e=>{console.error(e);process.exit(1);});
