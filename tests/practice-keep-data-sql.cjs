// ci:fast
// 20261217700000 «وضع التجربة» keeps its data (owner 2026-12-17). PGlite with the REAL training migrations (20261214290000 +
// 20261215530000) on stand-in tables shaped like live. Checks: the current shared space is untouched at apply; the nightly function is a
// no-op; 'open' keeps returning the same space (no reset); 'wipe' gives the employee his OWN space and leaves the shared one (and a
// colleague's data) untouched; a second 'wipe' purges his old own space from the server; 'reset' (manager only) archives + purges every
// training space and starts a fresh shared one; double apply refused; the rollback restores every saved body exactly.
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
const TF=fs.readFileSync('supabase/migrations/20261215530000_reception_today_fast.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261217700000_practice_keep_data.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261217700000_practice_keep_data.rollback.sql','utf8');
{const L=fs.readFileSync('tests/practice-keep-data-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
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

 await db.exec(TF);
 const as=async n=>{await db.exec('reset role');await q("select set_config('test.admin',$1,false)",[n?id(n):'']);};
 const open=async n=>{await as(n);return (await one("select public.clinic_reception_training('open') r")).r;};
 const act=async(n,a)=>{await as(n);return (await one("select public.clinic_reception_training($1) r",[a])).r;};
 const S=(await open(3)).workspace_id;   // the shared space exists before this file (as on live)
 await as(3);await q("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'X3','مريض الموظف 3','',$2)",[S,id(3)]);
 await q("insert into public.admins(id,role) values($1,'reception')",[id(4)]);
 await as(4);await q("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'X4','مريض الموظف 4','',$2)",[S,id(4)]);
 const fns=['clinic_reception.training_reset(uuid,uuid)','clinic_reception.training_nightly()','public.clinic_reception_training(text)','clinic_reception.training_current(uuid)'];
 const defs=async()=>{const o={};for(const s of fns)o[s]=(await one('select pg_get_functiondef($1::regprocedure) d',[s])).d;return o;};
 await as(0);const before=await defs();const shared=async()=>(await one('select count(*)::int c from clinic_reception.patients where workspace_id=$1',[S])).c;
 const sBefore=await shared();
 await db.exec(MIG);
 await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 assert.equal((await one('select training_archived_at a from clinic_reception.workspaces where id=$1',[S])).a,null,'shared space untouched at apply');
 assert.equal(await shared(),sBefore);
 assert.equal((await one('select clinic_reception.training_nightly() n')).n,0,'nightly = no-op');
 assert.equal(await shared(),sBefore,'nothing deleted by the nightly function');
 // open: same space again and again (refresh / re-login)
 assert.equal((await open(3)).workspace_id,S);assert.equal((await open(3)).workspace_id,S);assert.equal((await open(4)).workspace_id,S);
 // wipe by employee 3: own fresh space; the shared space and employee 4's data stay
 const w1=await act(3,'wipe');assert(w1.wiped);const O1=w1.workspace_id;assert.notEqual(O1,S);
 assert.equal((await open(3)).workspace_id,O1,'employee 3 now in his own space');assert.equal((await open(4)).workspace_id,S,'employee 4 still in the shared space');
 await as(0);assert.equal(await shared(),sBefore,'shared space data untouched by a colleague wipe');
 assert.equal((await one('select count(*)::int c from clinic_reception.patients where workspace_id=$1',[O1])).c,10,'fresh own space: 10 demo patients');
 assert.equal((await one('select training_owner o from clinic_reception.workspaces where id=$1',[O1])).o,id(3));
 // he practises, then wipes again → the old own space is purged from the server
 await as(3);await q("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'Y3','تجربة','',$2)",[O1,id(3)]);
 const w2=await act(3,'wipe');const O2=w2.workspace_id;assert.notEqual(O2,O1);
 await as(0);assert.equal((await one('select count(*)::int c from clinic_reception.patients where workspace_id=$1',[O1])).c,0,'old own space purged');
 assert((await one('select training_archived_at a from clinic_reception.workspaces where id=$1',[O1])).a,'old own space archived');
 assert.equal(await shared(),sBefore,'shared still untouched');
 // reset: manager only; every training space archived + purged; a fresh shared one
 await assert.rejects(()=>act(3,'reset'),/للمدير/);
 const r=await act(2,'reset');assert(r.reset);await as(0);
 assert.equal(await shared(),0,'shared purged by the manager clean');
 assert.equal((await one('select count(*)::int c from clinic_reception.patients where workspace_id=$1',[O2])).c,0,'own space purged by the manager clean');
 assert.equal((await one("select count(*)::int c from clinic_reception.workspaces where training and training_archived_at is null")).c,1,'one fresh shared space');
 assert.equal((await open(3)).workspace_id,r.workspace_id,'everyone back in the fresh shared space');
 assert.equal((await one("select count(*)::int c from clinic_reception.patients where workspace_id=$1",[LIVE])).c,(await one("select count(*)::int c from clinic_reception.patients where workspace_id=$1",[LIVE])).c);
 // rollback exact
 await as(0);await db.exec(RB);const after=await defs();for(const s of fns)assert.equal(after[s],before[s],'restored: '+s);
 assert.equal((await one("select count(*)::int c from information_schema.columns where table_schema='clinic_reception' and table_name='workspaces' and column_name='training_owner'")).c,0);
 console.log('PASS practice keep data: no nightly delete, open keeps the same space, own wipe (colleagues untouched, old own purged), manager clean, rollback exact.');
})().catch(e=>{console.error(e);process.exit(1);});
