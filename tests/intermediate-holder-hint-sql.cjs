// ci:fast
// 20261218110000 public.clinic_finance_intermediate_holder() (owner bug 2026-12-18 «which Mariam»): any active signed-in staff member gets
// ONLY {register, holder, open} of the active intermediate treasury — open follows its non-main open shift; signed-out / inactive refused;
// double apply refused; the rollback removes it. PGlite on stand-in tables shaped like live. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261218110000_intermediate_holder_hint.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218110000_intermediate_holder_hint.rollback.sql','utf8');
{const L=fs.readFileSync('tests/intermediate-holder-hint-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const A='10000000-0000-4000-8000-000000000001',B='10000000-0000-4000-8000-000000000002',C='10000000-0000-4000-8000-000000000003',R1='20000000-0000-4000-8000-000000000001',R2='20000000-0000-4000-8000-000000000002';
(async()=>{const db=new PGlite(),one=async(s,p)=>(await db.query(s,p)).rows[0];
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  insert into public.admins values('${A}','Mariam Hisham','accountant',true),('${B}','مريم هشام هاشم','reception',true),('${C}','موظف قديم','reception',false);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create table clinic_finance.registers(id uuid primary key,name text,assigned_to uuid,treasury_kind text);
  insert into clinic_finance.registers values('${R1}','خزنة مريم — الحسابات','${A}','cashier'),('${R2}','خزنة استقبال 2','${B}','cashier');
  create table clinic_finance.intermediate_registers(register_id uuid primary key,active boolean default true,created_at timestamptz default now());insert into clinic_finance.intermediate_registers(register_id) values('${R1}');
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(),register_id uuid,status text,ended_at timestamptz,is_main boolean default false);
  insert into clinic_finance.shifts(register_id,status) values('${R2}','open');insert into clinic_finance.shifts(register_id,status,ended_at) values('${R1}','reviewed',now());`);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 const as=async u=>{await db.query("select set_config('test.admin',$1,false)",[u||'']);};
 await as(B);let r=(await one('select public.clinic_finance_intermediate_holder() r')).r;
 assert.deepEqual(r,{register:'خزنة مريم — الحسابات',holder:'Mariam Hisham',open:false},'closed: name + register only');assert.deepEqual(Object.keys(r).sort(),['holder','open','register'],'nothing else');
 await db.query("insert into clinic_finance.shifts(register_id,status) values($1,'open')",[R1]);r=(await one('select public.clinic_finance_intermediate_holder() r')).r;assert.equal(r.open,true,'open after her shift opens');
 await as('');await assert.rejects(()=>one('select public.clinic_finance_intermediate_holder()'),/سجل الدخول/);await as(C);await assert.rejects(()=>one('select public.clinic_finance_intermediate_holder()'),/سجل الدخول/,'inactive refused');
 assert.equal((await one("select has_function_privilege('anon','public.clinic_finance_intermediate_holder()','execute') x")).x,false,'anon cannot');
 await db.exec(RB);assert.equal((await one("select to_regprocedure('public.clinic_finance_intermediate_holder()') x")).x,null,'rollback removes it');
 console.log('PASS intermediate holder hint: {register, holder, open} only, open follows her shift, signed-out / inactive / anon refused, double apply refused, rollback removes it');
})().catch(e=>{console.error(e);process.exit(1);});
