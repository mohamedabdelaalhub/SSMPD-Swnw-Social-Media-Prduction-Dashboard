// ci:fast
// 20261214290000 «وضع التجربة» P1 — the shared training space. PGlite with the real table shapes (workspaces / members / providers /
// services / doctor_agreements / availability / patients / audit, taken from their migrations) and a members-based stand-in for the
// previous access body. Checks: the first «open» creates ONE training space for the branch (copy of the live catalog: doctors without
// doctor_key, active services without stock recipe or device and placeholders skipped, one active agreement per doctor × department
// service at the live rate or 0, today's availability, 10 demo patients with fake phones and no archive link) and makes the caller a
// member; a second «open» reuses it; any active employee gets view/book/execute/collect there but never review/manage; an inactive
// employee, a live workspace and an ARCHIVED training space keep the previous rules; «reset» is super admin / general manager only and
// archives the old space; personal trial spaces stay one per owner; double apply refused; rollback exact (and refused once spaces exist).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261214290000_practice_training_space.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261214290000_practice_training_space.rollback.sql','utf8');
{const L=fs.readFileSync('tests/practice-training-space-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const line=(file,start)=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),i=t.indexOf(start);assert(i>=0,start);return t.slice(i,t.indexOf('\n',i));};
const id=n=>'50000000-0000-4000-8000-'+String(n).padStart(12,'0'),BR='60000000-0000-4000-8000-000000000001',LIVE='70000000-0000-4000-8000-000000000001';
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const W='20261017041224_reception_workspace.sql';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key,role text,active boolean default true,created_at timestamptz default now());
  create table public.patients(id uuid primary key);create table public.inventory_branches(id uuid primary key);insert into public.inventory_branches values('${BR}');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r and active)$$;
  create function public.default_branch_id() returns uuid language sql stable as $$select '${BR}'::uuid$$;`);
 for(const t of ['workspaces','members','patients','providers','services','availability','audit'])await db.exec(line(W,'create table clinic_reception.'+t+'('));
 await db.exec(line(W,'create unique index on clinic_reception.services(workspace_id,code) where active;'));
 await db.exec(line('20261017041727_reception_services_packages.sql','create table clinic_reception.doctor_agreements('));
 await db.exec(`alter table clinic_reception.workspaces add column branch_id uuid references public.inventory_branches(id);
  alter table clinic_reception.services add column is_home boolean not null default false, add column nursing boolean not null default false, add column placeholder boolean not null default false;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql security definer set search_path=pg_catalog,public as $$
  begin if exists(select 1 from clinic_reception.members where workspace_id=p_workspace and admin_id=public.my_admin_id() and p_action=any(capabilities)) then return public.my_admin_id(); end if;
   raise exception 'غير مصرح' using errcode='42501'; end $$;`);
 for(const [n,role,active] of [[1,'super_admin',true],[2,'general_manager',true],[3,'reception',true],[4,'designer',true],[5,'nurse',false]])await q('insert into public.admins(id,role,active) values($1,$2,$3)',[id(n),role,active]);
 await q("insert into clinic_reception.workspaces(id,name,mode,owner_id,branch_id) values($1,'live','live',$2,$3)",[LIVE,id(1),BR]);
 await q(`insert into clinic_reception.providers(workspace_id,name,doctor_key,department,branch,active) values
   ($1,'د. أ','DR-A','dental','b',true),($1,'د. ب','DR-B','derma','b',true),($1,'د. قديم','DR-C','dental','b',false)`,[LIVE]);
 await q(`insert into clinic_reception.services(workspace_id,code,name,version,department,price,minutes,requires_device,bom,active,is_home,placeholder) values
   ($1,'S1','كشف أسنان',2,'dental',300,15,true,'[{"item":"x"}]',true,false,false),($1,'S1','كشف أسنان قديم',1,'dental',200,15,false,'[]',false,false,false),
   ($1,'S2','كشف جلدية',1,'derma',250,15,false,'[]',true,true,false),($1,'S3','مكان مؤقت',1,'derma',0,15,false,'[]',true,false,true)`,[LIVE]);
 await q(`insert into clinic_reception.doctor_agreements(workspace_id,provider_id,service_code,rate,valid_from,valid_to,reference,status,created_by)
   select $1,id,'S1',40,current_date-10,current_date+10,'x','active',$2 from clinic_reception.providers where workspace_id=$1 and name='د. أ'`,[LIVE,id(1)]);
 await q("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,'F1','مريض حقيقي','01234567890',$2)",[LIVE,id(1)]);
 // a personal trial space (the old rule: one per owner)
 await q("insert into clinic_reception.workspaces(name,mode,owner_id) values('تجربتي','trial',$1)",[id(3)]);
 const defs=async()=>{const o={};for(const s of ['clinic_reception.access(uuid,text)'])o[s]=(await one('select pg_get_functiondef($1::regprocedure) d',[s])).d;
  o.con=(await q("select conname from pg_constraint where conrelid='clinic_reception.workspaces'::regclass order by 1")).rows.map(r=>r.conname).join();
  o.cols=(await q("select column_name from information_schema.columns where table_schema='clinic_reception' and table_name='workspaces' order by 1")).rows.map(r=>r.column_name).join();return o;};
 const before=await defs();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 const as=async n=>{await db.exec('reset role');await q("select set_config('test.admin',$1,false)",[n?id(n):'']);await db.exec('set role authenticated');};
 const call=async(a)=>(await one('select public.clinic_reception_training($1) r',[a])).r;
 const acc=async(w,a)=>{await db.exec('reset role');return (await one('select clinic_reception.access($1,$2) r',[w,a])).r;};
 const owner=async(s,p)=>{await db.exec('reset role');return (await q(s,p)).rows;};
 // anon refused
 await as(null);await assert.rejects(()=>call('open'),/سجّل الدخول|permission denied/);
 // first open by a designer (not reception) creates the space
 await as(4);const o1=await call('open');const T=o1.workspace_id;assert.equal(o1.training,true);
 await as(3);const o2=await call('open');assert.equal(o2.workspace_id,T,'second open reuses the same space');
 let r=await owner("select count(*)::int n from clinic_reception.workspaces where training");assert.equal(r[0].n,1);
 r=await owner('select name,doctor_key,department from clinic_reception.providers where workspace_id=$1 order by name',[T]);
 assert.deepEqual(r.map(x=>x.name),['د. أ','د. ب'],'active doctors only');assert(r.every(x=>x.doctor_key===null),'no real doctor_key');
 r=await owner('select code,price::numeric p,requires_device,bom,is_home,version from clinic_reception.services where workspace_id=$1 order by code',[T]);
 assert.deepEqual(r.map(x=>[x.code,Number(x.p),x.requires_device,JSON.stringify(x.bom),x.is_home]),[['S1',300,false,'[]',false],['S2',250,false,'[]',true]],'active services, latest version, no recipe/device, placeholder skipped');
 r=await owner('select p.name,a.service_code,a.rate::numeric rate,a.status from clinic_reception.doctor_agreements a join clinic_reception.providers p on p.id=a.provider_id where a.workspace_id=$1 order by 1',[T]);
 assert.deepEqual(r.map(x=>[x.name,x.service_code,Number(x.rate),x.status]),[['د. أ','S1',40,'active'],['د. ب','S2',0,'active']],'one active agreement per doctor × department service, live rate or 0');
 r=await owner("select count(*)::int n, bool_and((starts_at at time zone 'Africa/Cairo')::date=(now() at time zone 'Africa/Cairo')::date) today from clinic_reception.availability where workspace_id=$1",[T]);
 assert.equal(r[0].n,2);assert.equal(r[0].today,true);
 r=await owner("select file_no,phone,patient_id from clinic_reception.patients where workspace_id=$1 order by file_no",[T]);
 assert.equal(r.length,10);assert.equal(r[0].file_no,'TRN-001');assert(r.every(x=>/^0100000\d{4}$/.test(x.phone)&&x.patient_id===null),'fake phones, no archive link');
 r=await owner('select admin_id from clinic_reception.members where workspace_id=$1 order by 1',[T]);assert.deepEqual(r.map(x=>x.admin_id),[id(3),id(4)]);
 // access: any active employee — reception rights only
 await as(4);for(const a of ['view','book','execute','collect'])assert.equal(await acc(T,a),id(4),a);
 await owner('delete from clinic_reception.members where admin_id=$1',[id(4)]);
 await as(4);assert.equal(await acc(T,'book'),id(4),'even without membership');
 await assert.rejects(()=>acc(T,'review'),/غير مصرح/);await assert.rejects(()=>acc(T,'manage'),/غير مصرح/);
 await assert.rejects(()=>acc(LIVE,'view'),/غير مصرح/,'live workspace: previous rules');
 await as(5);await assert.rejects(()=>acc(T,'view'),/غير مصرح/,'inactive employee');
 // reset: managers only, archives the old one
 await as(3);await assert.rejects(()=>call('reset'),/للمدير بس/);
 await as(2);const rs=await call('reset');assert.equal(rs.reset,true);assert.notEqual(rs.workspace_id,T);
 r=await owner('select id,training_archived_at is not null arch from clinic_reception.workspaces where training order by created_at');assert.deepEqual(r.map(x=>x.arch),[true,false]);
 await as(4);await assert.rejects(()=>acc(T,'view'),/غير مصرح/,'archived space: previous rules');assert.equal(await acc(rs.workspace_id,'view'),id(4));
 await as(1);assert.equal((await call('open')).workspace_id,rs.workspace_id);
 r=await owner("select count(*)::int n from clinic_reception.audit where action='training_reset'");assert.equal(r[0].n,2);
 // nightly: a fresh space for the branch
 r=await owner('select clinic_reception.training_nightly() n');assert.equal(r[0].n,1);
 r=await owner("select count(*)::int n from clinic_reception.workspaces where training and training_archived_at is null");assert.equal(r[0].n,1);
 // personal trial spaces still one per owner
 await assert.rejects(()=>owner("insert into clinic_reception.workspaces(name,mode,owner_id) values('تاني','trial',$1)",[id(3)]),/workspaces_owner_mode_personal/);
 // live data untouched
 r=await owner("select (select count(*) from clinic_reception.providers where workspace_id=$1 and doctor_key is not null)::int k,(select count(*) from clinic_reception.patients where workspace_id=$1)::int p",[LIVE]);assert.deepEqual([r[0].k,r[0].p],[3,1]);
 // rollback refused once spaces exist; exact when none
 await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/مساحات تدريب/);await db.exec('rollback');
 await db.exec(`delete from clinic_reception.audit where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.members where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.availability where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.doctor_agreements where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.patients where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.services where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.providers where workspace_id in (select id from clinic_reception.workspaces where training);
  delete from clinic_reception.workspaces where training;`);
 await db.exec(RB);const after=await defs();for(const k of Object.keys(before))assert.equal(after[k],before[k],k+' restored');
 for(const f of ['clinic_reception.access_before_training(uuid,text)','public.clinic_reception_training(text)','clinic_reception.training_reset(uuid,uuid)'])assert.equal((await one('select to_regprocedure($1) r',[f])).r,null,f);
 console.log('PASS «وضع التجربة» P1: one shared training space per branch (live catalog copy without doctor keys / stock / device, agreements, today slots, 10 demo patients); any active employee gets reception rights there only; reset = managers, archives; nightly; rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
