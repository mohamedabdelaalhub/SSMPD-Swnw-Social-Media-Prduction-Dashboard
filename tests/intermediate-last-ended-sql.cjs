// ci:fast
// 20261219240000 public.clinic_finance_intermediate_holder() gains `last_ended_at` (owner 2026-12-19 via Main: the screen says WHY the
// intermediate treasury is not offered). Read-only: keys become {register, holder, open, last_ended_at}; the rest is unchanged; null when the
// register never had an ended shift; signed-out refused as before; double apply refused; the exact rollback restores the old body + ACL.
// The whole live dry-run file runs here too (real authenticated role, JWT claims). PGlite on stand-in tables shaped like live. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const BASE=fs.readFileSync('supabase/migrations/20261218110000_intermediate_holder_hint.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261219240000_intermediate_last_ended.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219240000_intermediate_last_ended.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/intermediate-last-ended-live-rollback.sql','utf8');
assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split(' >>>\n')[1].split('\n-- <<< body <<<')[0],'live body == migration body');
assert.equal(LIVE.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live rollback == rollback file');
const A='10000000-0000-4000-8000-000000000001',B='10000000-0000-4000-8000-000000000002',UA='30000000-0000-4000-8000-000000000001',UB='30000000-0000-4000-8000-000000000002',
  R1='20000000-0000-4000-8000-000000000001',R2='20000000-0000-4000-8000-000000000002';
(async()=>{const db=new PGlite(),one=async(s,p)=>(await db.query(s,p)).rows[0];
 await db.exec(`create role authenticated;create role anon;grant usage on schema public to authenticated;create schema clinic_finance;grant usage on schema clinic_finance to authenticated;
  create table public.admins(id uuid primary key,user_id uuid,name text,role text,active boolean default true,created_at timestamptz default now());
  insert into public.admins values('${A}','${UA}','Sample A','accountant',true,now()-interval '2 day'),('${B}','${UB}','Sample B','reception',true,now()-interval '1 day');
  create table public.admin_extra_roles(admin_id uuid,role text);grant select on public.admins,public.admin_extra_roles to authenticated;
  create function public.my_admin_id() returns uuid language sql stable security definer as $$
    select id from public.admins where user_id = nullif(coalesce(nullif(current_setting('test.uid',true),''),current_setting('request.jwt.claim.sub',true)),'')::uuid and active$$;
  create table clinic_finance.registers(id uuid primary key,name text,assigned_to uuid);
  insert into clinic_finance.registers values('${R1}','Intermediate','${A}'),('${R2}','Reception 2','${B}');
  create table clinic_finance.intermediate_registers(register_id uuid primary key,active boolean default true,created_at timestamptz default now());insert into clinic_finance.intermediate_registers(register_id) values('${R1}');
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(),register_id uuid,status text,ended_at timestamptz,is_main boolean default false);
  insert into clinic_finance.shifts(register_id,status) values('${R2}','open');`);
 await db.exec(BASE);
 const fp=async()=>(await one("select md5(pg_get_functiondef('public.clinic_finance_intermediate_holder()'::regprocedure)) m,(select proacl::text from pg_proc where oid='public.clinic_finance_intermediate_holder()'::regprocedure) a"));
 const before=await fp();
 const as=async u=>{await db.query("select set_config('test.uid',$1,false)",[u||'']);};
 const call=async()=>(await one('select public.clinic_finance_intermediate_holder() r')).r;
 await as(UB);const old=await call();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 let r=await call();
 assert.deepEqual(Object.keys(r).sort(),['holder','last_ended_at','open','register'],'one key added');assert.equal(r.last_ended_at,null,'never ended → null');
 const {last_ended_at,...rest}=r;assert.deepEqual(rest,old,'register/holder/open unchanged');
 await db.exec(`insert into clinic_finance.shifts(register_id,status,ended_at) values('${R1}','reviewed','2026-12-19 14:38:00+00'),('${R1}','reviewed','2026-12-18 15:00:00+00'),('${R2}','reviewed','2026-12-19 18:00:00+00')`);
 r=await call();assert.equal(new Date(r.last_ended_at).toISOString(),'2026-12-19T14:38:00.000Z','last ended of the intermediate register only');assert.equal(r.open,false);
 await db.exec(`insert into clinic_finance.shifts(register_id,status) values('${R1}','open')`);r=await call();assert.equal(r.open,true,'open still follows her shift');
 await as('');await assert.rejects(call,/سجل الدخول/,'signed-out refused');
 assert.equal((await one("select has_function_privilege('anon','public.clinic_finance_intermediate_holder()','execute') x")).x,false,'anon cannot');
 await db.exec(RB);assert.deepEqual(await fp(),before,'rollback restores exact body + ACL');assert.equal((await one("select to_regclass('clinic_finance.inter_last_ended_saved')::text x")).x,null);
 await as(UB);assert.deepEqual(Object.keys(await call()).sort(),['holder','open','register'],'old shape back');await as('');
 // the whole live file, as the ops bridge would run it (superuser session; it impersonates the plain reception account itself)
 const res=await db.exec(LIVE);const rows=res.find(x=>x.fields.some(f=>f.name==='chk')).rows;
 for(const x of rows)assert.equal(x.ok,true,`live step ${x.chk}: ${x.detail}`);assert.equal(rows.length,7,'steps 00–05 + 999');
 assert.deepEqual(await fp(),before,'live file leaves nothing behind');
 console.log('PASS intermediate last_ended_at: one read-only key, rest unchanged, null when never ended, signed-out / anon refused, double apply refused, exact rollback; live file 7/7 ok');
})().catch(e=>{console.error(e);process.exit(1);});
