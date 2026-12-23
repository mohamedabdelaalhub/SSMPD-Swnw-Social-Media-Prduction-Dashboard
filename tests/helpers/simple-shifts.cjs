// the fixture of tests/simple-shifts-hand-in-sql.cjs (live-shaped branches, registers, unique indexes) for the later steps of simple shifts
const boot=require('./reception-bridge.cjs'),fs=require('fs');
module.exports=async()=>{const x=await boot(['reception_canonical_catalog']),{db,as,fin,key,id,owner,call}=x;
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 const has=async f=>(await db.query('select to_regprocedure($1) r',[f])).rows[0].r;
 await db.exec('reset role');for(const n of ['20261017212113','20261018205000','20261019001000'])await db.exec(mig(n));
 if(!await has('public.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'))await db.exec(mig('20261116150000_finance_shift_movements'));
 await db.exec(mig('20261118160000'));await db.exec(mig('20261122010000'));
 // stand-ins with the live shape: branches, business day (04:00), intermediate registers, platform custody share
 const B='00000000-0000-4000-8000-000000000002',B2='00000000-0000-4000-8000-000000000003';
 await db.exec(`create table if not exists public.inventory_branches(id uuid primary key default gen_random_uuid(), name text not null unique, active boolean not null default true, created_at timestamptz not null default now());
  insert into public.inventory_branches(id,name) values('${B}','فرع أ'),('${B2}','فرع ب') on conflict do nothing;
  alter table clinic_finance.registers add column if not exists branch_id uuid not null default '${B}';
  alter table clinic_finance.shifts add column if not exists branch_id uuid not null default '${B}';
  create table clinic_finance.intermediate_registers(register_id uuid primary key references clinic_finance.registers(id), active boolean not null default true);
  create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
   select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
 if(!await has('clinic_reception.business_day(timestamptz)'))await db.exec("create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $$ select ((p_at at time zone 'Africa/Cairo') - interval '4 hours')::date $$");
 // the live dry-runs make a throwaway account: auth.users and the e-mail column with the live shape
 await db.exec('create schema if not exists auth;create table if not exists auth.users(id uuid primary key);alter table auth.users add column if not exists aud text,add column if not exists role text,add column if not exists email text,add column if not exists created_at timestamptz,add column if not exists updated_at timestamptz;alter table public.admins add column if not exists email text,add column if not exists user_id uuid,alter column id set default gen_random_uuid()');
 await owner("insert into admins(id,name,role) values($1,'Rec Two','reception'),($2,'Holder','general_manager'),($3,'Rec Three','reception')",[id(5),id(6),id(7)]);
 const chart=(a,p)=>fin('ledger_command',[a,p,key()]),treasury=(a,p,k=key())=>fin('treasury_command',[a,p,k]);
 await as(1);let parent=null;for(let l=1;l<=5;l++){const a=await chart('account_create',{code:'01'+'01'.repeat(l-1),name:'مستوى '+l,kind:'asset',parent_code:parent,is_postable:l===5});parent=a.code;}
 for(const c of ['02','03','04','05'])await chart('account_create',{code:'01010101'+c,name:'درج '+c,kind:'asset',parent_code:'01010101'});
 const main=await treasury('register_save',{name:'الرئيسية',treasury_kind:'main',account_code:parent,assigned_to:id(3),limit:1000});
 const reg=(name,code,who)=>treasury('register_save',{name,treasury_kind:'collection',account_code:code,assigned_to:id(who),parent_register_id:main.id});
 const r1=await reg('درج 1','0101010102',4),r2=await reg('درج 2','0101010103',5),rs=await reg('خزنة الفرع','0101010104',6),r3=await reg('درج 3','0101010105',7);
 await owner('insert into clinic_finance.intermediate_registers(register_id) values($1)',[rs.id]);
 {await db.exec('reset role');const ix=(await db.query("select indexname from pg_indexes where schemaname='clinic_finance' and tablename='shifts' and indexdef ilike '%unique%' and indexname not in ('shifts_pkey','shifts_cashier_id_token_key')")).rows;
  for(const r of ix)await db.exec('drop index clinic_finance.'+r.indexname);
  await db.exec(`create unique index a1 on clinic_finance.shifts(register_id) where status='open' and is_main;create unique index a2 on clinic_finance.shifts(cashier_id) where status='open' and is_main;
   create unique index a3 on clinic_finance.shifts(register_id) where status='open' and ended_at is null and not is_main;create unique index a4 on clinic_finance.shifts(cashier_id) where status='open' and ended_at is null and not is_main;`);}
 for(const n of ['20261206300000','20261218010000','20261218020000','20261218150000','20261218160000','20261219210000'])await db.exec(mig(n));
 const open=async(who,r)=>{await as(who);return call('clinic_booking_shift',['open',{register_id:r.id},key()]);};
 // one transaction per collection, like the real one
 const collect=async(shift,amt,who,acc='1111')=>{const e=(await owner('insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values($1,$2,$3,$4,$5) returning id',['fixture',key(),'تحصيل اختبار',shift,id(who)]))[0].id;await db.query("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,$2,$3,0),($1,'4110',0,$3)",[e,acc,amt]);};
 return {...x,mig,has,treasury,open,collect,B,B2,main,r1,r2,r3,rs};};
