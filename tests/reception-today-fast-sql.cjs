// ci:fast
// 20261215530000 — cheap clinic_reception.today() + training purge + indexes. PGlite with the REAL business-day functions
// (20261127340000) and the REAL training_reset (20261214290000) on stand-in tables shaped like live.
//   (b) old vs new business_day() give the SAME date for every 15 minutes of 2026 (both Cairo DST switches included) and at the
//       03:59 / 04:00 edges; today() = business_day(now()); a cutoff change in the same transaction is seen at once (cache cleared);
//       today / business_day are no longer SECURITY DEFINER and carry no SET clause (so they inline);
//   (c) the two indexes exist;
//   (a) a second «ابدأ تدريب جديد» purges the archived space's rows (the active one keeps its catalog; the live workspace untouched);
//       training_purge refuses the live, the active training and a personal trial space; a row outside reception stops it with nothing
//       deleted; double apply refused; the rollback restores every saved body exactly.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261215530000_reception_today_fast.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215530000_reception_today_fast.rollback.sql','utf8');
{const L=fs.readFileSync('tests/reception-today-fast-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const W='20261017041224_reception_workspace.sql';
const line=(file,start)=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),i=t.indexOf(start);assert(i>=0,start);return t.slice(i,t.indexOf('\n',i));};
const BD=fs.readFileSync('supabase/migrations/20261127340000_business_day.sql','utf8');
const fnsrc=(t,start)=>{const i=t.indexOf(start);assert(i>=0,start);const a=t.indexOf('$',t.indexOf(' as $',i)+4);const tag=t.slice(t.indexOf(' as $',i)+4,t.indexOf('$',t.indexOf(' as $',i)+5)+1);const j=t.indexOf(tag,t.indexOf(tag,i)+tag.length);return t.slice(i,j+tag.length)+';';};
const P1=fs.readFileSync('supabase/migrations/20261214290000_practice_training_space.sql','utf8');
const id=n=>'50000000-0000-4000-8000-'+String(n).padStart(12,'0'),BR='60000000-0000-4000-8000-000000000001',LIVE='70000000-0000-4000-8000-000000000001';
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key,role text,active boolean default true,created_at timestamptz default now());
  create table public.patients(id uuid primary key);create table public.inventory_branches(id uuid primary key);insert into public.inventory_branches values('${BR}');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r and active)$$;
  create function public.default_branch_id() returns uuid language sql stable as $$select '${BR}'::uuid$$;
  create table clinic_reception.settings(id boolean primary key default true,business_day_cutoff time not null default '04:00');insert into clinic_reception.settings default values;`);
 for(const t of ['workspaces','members','patients','providers','services','availability','audit'])await db.exec(line(W,'create table clinic_reception.'+t+'('));
 await db.exec(line('20261017041727_reception_services_packages.sql','create table clinic_reception.doctor_agreements('));
 await db.exec(`alter table clinic_reception.workspaces add column branch_id uuid references public.inventory_branches(id);
  alter table clinic_reception.services add column is_home boolean not null default false, add column nursing boolean not null default false, add column placeholder boolean not null default false;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language sql as $$select public.my_admin_id()$$;`);
 // the REAL business-day functions as on live
 await db.exec(fnsrc(BD,'create function clinic_reception.business_day_cutoff()'));await db.exec(fnsrc(BD,'create function clinic_reception.business_day(p_at'));
 await db.exec(fnsrc(BD,'create or replace function clinic_reception.today()'));
 for(const [n,role] of [[1,'super_admin'],[2,'general_manager'],[3,'reception']])await q('insert into public.admins(id,role) values($1,$2)',[id(n),role]);
 await q("insert into clinic_reception.workspaces(id,name,mode,owner_id,branch_id) values($1,'live','live',$2,$3)",[LIVE,id(1),BR]);
 // live catalog: 3 doctors × services × agreements
 await q(`insert into clinic_reception.providers(workspace_id,name,doctor_key,department,branch) select $1,'د. '||g,'DR-'||g,'dep'||(g%2),'b' from generate_series(1,3) g`,[LIVE]);
 await q(`insert into clinic_reception.services(workspace_id,code,name,department,price,minutes) select $1,'S'||g,'خدمة '||g,'dep'||(g%2),100+g,15 from generate_series(1,20) g`,[LIVE]);
 await q(`insert into clinic_reception.doctor_agreements(workspace_id,provider_id,service_code,rate,valid_from,valid_to,reference,status,created_by)
   select $1,p.id,s.code,30,current_date-30,current_date+30,'x','active',$2 from clinic_reception.providers p join clinic_reception.services s on s.workspace_id=p.workspace_id and s.department=p.department where p.workspace_id=$1`,[LIVE,id(1)]);
 await q("insert into clinic_reception.workspaces(name,mode,owner_id) values('تجربتي','trial',$1)",[id(3)]);const PERSONAL=(await one("select id from clinic_reception.workspaces where name='تجربتي'")).id;
 await db.exec(P1);
 // old business_day values: every 15 minutes of 2026 + edges
 await db.exec(`create table probe(at timestamptz primary key, old date);
  insert into probe(at) select generate_series(timestamptz '2026-01-01 00:00+02', timestamptz '2027-01-01 00:00+02', interval '15 minutes');
  insert into probe(at) values ('2026-12-15 03:59:59+02'),('2026-12-15 04:00:00+02'),('2026-12-15 04:00:01+02'),('2026-04-24 03:59:59+03'),('2026-10-29 23:59:59+03') on conflict do nothing;
  update probe set old = clinic_reception.business_day(at);`);
 const oldToday=(await one('select clinic_reception.today() d')).d;
 // build a training space, then reset → the first one becomes archived (no purge yet: old training_reset)
 const as=async n=>{await db.exec('reset role');await q("select set_config('test.admin',$1,false)",[n?id(n):'']);};
 await as(1);const T1=(await one('select clinic_reception.training_reset($1,$2) w',[BR,id(1)])).w;const T2=(await one('select clinic_reception.training_reset($1,$2) w',[BR,id(1)])).w;
 const cnt=async w=>(await one(`select (select count(*) from clinic_reception.services where workspace_id=$1)::int s,(select count(*) from clinic_reception.doctor_agreements where workspace_id=$1)::int a,
   (select count(*) from clinic_reception.availability where workspace_id=$1)::int v,(select count(*) from clinic_reception.patients where workspace_id=$1)::int p`,[w]));
 assert.deepEqual(await cnt(T1),await cnt(T2),'before: archived space kept its full copy');assert((await cnt(T1)).a>0);
 const liveBefore=await cnt(LIVE);
 const defs=async()=>{const o={};for(const s of ['clinic_reception.business_day(timestamptz)','clinic_reception.today()','clinic_reception.training_reset(uuid,uuid)'])o[s]=(await one('select pg_get_functiondef($1::regprocedure) d',[s])).d;return o;};
 const before=await defs();
 // ---- apply
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // (b) equivalence
 const bad=await one('select count(*)::int n, min(at) first from probe where old is distinct from clinic_reception.business_day(at)');assert.equal(bad.n,0,'business_day differs at '+bad.first);
 assert.equal(String((await one('select clinic_reception.today() d')).d),String(oldToday),'today() unchanged');
 assert.equal((await one("select clinic_reception.business_day('2026-12-15 03:59:59+02') d")).d.toISOString().slice(0,10),'2026-12-14');
 assert.equal((await one("select clinic_reception.business_day('2026-12-15 04:00:00+02') d")).d.toISOString().slice(0,10),'2026-12-15');
 const f=await q("select proname,prosecdef,proconfig from pg_proc where oid in ('clinic_reception.today()'::regprocedure,'clinic_reception.business_day(timestamptz)'::regprocedure) order by 1");
 for(const r of f.rows){assert.equal(r.prosecdef,false,r.proname+' not security definer');assert.equal(r.proconfig,null,r.proname+' no SET clause');}
 // cutoff change inside one transaction is seen at once
 await db.exec('begin');assert.equal((await one("select clinic_reception.business_day('2026-12-15 05:00+02') d")).d.toISOString().slice(0,10),'2026-12-15');
 await db.exec("update clinic_reception.settings set business_day_cutoff='05:30'");
 assert.equal((await one("select clinic_reception.business_day('2026-12-15 05:00+02') d")).d.toISOString().slice(0,10),'2026-12-14','new cutoff seen in the same transaction');
 await db.exec('rollback');assert.equal((await one("select clinic_reception.business_day('2026-12-15 05:00+02') d")).d.toISOString().slice(0,10),'2026-12-15','back after rollback');
 // (c)
 for(const ix of ['doctor_agreements_ws_provider','availability_ws_starts'])assert.equal((await one("select count(*)::int n from pg_indexes where indexname=$1",[ix])).n,1,ix);
 // (a) purge refusals
 for(const w of [LIVE,T2,PERSONAL])await assert.rejects(()=>q('select clinic_reception.training_purge($1)',[w]),/مش مساحة تدريب مؤرشفة/);
 // a row outside reception stops it, nothing deleted
 await db.exec(`create table public.outside(workspace_id uuid);`);await q('insert into public.outside values($1)',[T1]);
 await assert.rejects(()=>q('select clinic_reception.training_purge($1)',[T1]),/برّه الاستقبال/);assert.deepEqual(await cnt(T1),await cnt(T2),'nothing deleted');
 await db.exec('drop table public.outside');
 // reset purges every archived space of the branch
 // only agreements the live workspace really has are copied: drop the live ones of «د. 1»
 await q("delete from clinic_reception.doctor_agreements where workspace_id=$1 and provider_id=(select id from clinic_reception.providers where workspace_id=$1 and name='د. 1')",[LIVE]);
 const liveAg=(await one("select count(*)::int n from clinic_reception.doctor_agreements a join clinic_reception.providers p on p.id=a.provider_id where a.workspace_id=$1 and a.status='active'",[LIVE])).n;
 const T3=(await one('select clinic_reception.training_reset($1,$2) w',[BR,id(1)])).w;
 assert.equal((await cnt(T3)).a,liveAg,'training copies only the live agreements ('+liveAg+'), not one per doctor × service');
 assert.equal((await one("select count(*)::int n from clinic_reception.doctor_agreements a join clinic_reception.providers p on p.id=a.provider_id where a.workspace_id=$1 and p.name='د. 1'",[T3])).n,0,'no live agreement → none copied');
 assert.deepEqual(await cnt(T1),{s:0,a:0,v:0,p:0},'oldest archived purged');assert.deepEqual(await cnt(T2),{s:0,a:0,v:0,p:0},'just archived purged');
 assert((await cnt(T3)).s>0&&(await cnt(T3)).p===10,'active space has its catalog');assert.equal((await cnt(LIVE)).s,liveBefore.s,'live services untouched');assert.equal((await cnt(LIVE)).p,liveBefore.p,'live patients untouched');
 assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='training_purged'")).n,2);
 assert.equal((await one("select count(*)::int n from clinic_reception.workspaces where id in ($1,$2)",[T1,T2])).n,2,'workspace rows kept');
 // rollback
 await db.exec(RB);const after=await defs();for(const k of Object.keys(before))assert.equal(after[k],before[k],k+' restored');
 for(const p of ['clinic_reception.business_day_cutoff_cached()','clinic_reception.training_purge(uuid)'])assert.equal((await one('select to_regprocedure($1) r',[p])).r,null,p);
 assert.equal((await one("select count(*)::int n from pg_indexes where indexname in ('doctor_agreements_ws_provider','availability_ws_starts')")).n,0);
 assert.equal((await one('select count(*)::int n from probe where old is distinct from clinic_reception.business_day(at)')).n,0,'old body back, same values');
 console.log('PASS today_fast: business_day identical over all of 2026 (15-min steps, DST, 03:59/04:00) and inlinable; cutoff change seen at once; indexes; reset purges archived training spaces only (refusals + outside-row stop); rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
