// ci:fast
// 20270104416000: «توزيع الأدوار الوظيفية» saves. PGlite, the REAL performance_set_role_allocations (old body from the rollback): before, every save
// failed with «column reference "x" is ambiguous»; now the split is stored, and its checks (100%, own roles, who may) are as before.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),N='20270104416000_role_shares_save',MIG=fs.readFileSync(path.join(root,'supabase/migrations',N+'.sql'),'utf8'),RB=fs.readFileSync(path.join(root,'supabase/rollbacks',N+'.rollback.sql'),'utf8');
const OLD=RB.slice(RB.indexOf('-- grant-decision'),RB.indexOf('-- <<< rollback')),A='00000000-0000-4000-8000-000000000001',E='00000000-0000-4000-8000-000000000002';
(async()=>{const db=new PGlite();try{
 await db.exec(`create table public.admins(id uuid primary key,role text,active boolean default true);create table public.admin_extra_roles(admin_id uuid,role text);insert into public.admins values('${A}','general_manager'),('${E}','reception');insert into public.admin_extra_roles values('${E}','nursing');
 create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;
 create table public.performance_role_allocations(admin_id uuid,role text,allocation_pct numeric,set_by uuid,primary key(admin_id,role));`);
 await db.exec(OLD);const as=i=>db.query("select set_config('t.me',$1,false)",[i]),set=l=>db.query('select public.performance_set_role_allocations($1,$2::jsonb)',[E,JSON.stringify({l}).slice(5,-1)]),rows=async()=>(await db.query('select role,allocation_pct::int p from public.performance_role_allocations order by role')).rows.map(r=>r.role+' '+r.p).join();
 await as(A);await assert.rejects(()=>set([{role:'reception',allocation_pct:100}]),/ambiguous/,'the fault');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/مختلف عن المتوقع/);await db.exec('rollback');
 await set([{role:'reception',allocation_pct:100}]);assert.equal(await rows(),'reception 100');await set([{role:'reception',allocation_pct:60},{role:' nursing ',allocation_pct:40}]);assert.equal(await rows(),'nursing 40,reception 60');
 await assert.rejects(()=>set([{role:'reception',allocation_pct:90}]),/100%/);await assert.rejects(()=>set([{role:'accountant',allocation_pct:100}]),/الدور أو النسبة/);assert.equal(await rows(),'nursing 40,reception 60','a refused split changes nothing');await as(E);await assert.rejects(()=>set([{role:'reception',allocation_pct:100}]),/غير مصرح/);
 await as(A);await set([]);assert.equal(await rows(),'');await db.exec(RB);await assert.rejects(()=>set([{role:'reception',allocation_pct:100}]),/ambiguous/,'rollback');console.log('PASS role shares save, with the same checks; rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
