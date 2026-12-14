// ci:fast
// 20261214280000 «وضع التجربة» leak guards. PGlite: the REAL bodies of request_decision_notify / notify_nursing / approval_alerts_sweep /
// clinic_rcm_day_summary are taken from their migration files (so the anchors are the real ones); kpi_hub_aggregates and the inbox base are
// small stand-ins carrying the same anchor / item shape. Checks: a non-live provider loses its doctor_key (live keeps it); a decision on a
// non-live row and a non-live booking notify nobody while live rows still run the body; the RCM readers join live; KPI counts live only;
// the reviewers' inbox drops non-live items and keeps live / workspace-less ones; double apply refused; the rollback restores every body.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261214280000_practice_leak_guards.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261214280000_practice_leak_guards.rollback.sql','utf8');
{const L=fs.readFileSync('tests/practice-leak-guards-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const src=(file,start)=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),i=t.indexOf(start);assert(i>=0,start);const j=t.indexOf('$$;',t.indexOf('$$',t.indexOf('$$',i)+2)-1);return t.slice(i,t.indexOf('\n',j)+1);};
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const LIVE='11111111-1111-4111-8111-111111111111',TRIAL='22222222-2222-4222-8222-222222222222';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key,role text,active boolean default true);
  create function public.my_admin_id() returns uuid language sql stable as $$select null::uuid$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${LIVE}','live'),('${TRIAL}','trial');
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,doctor_key text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,starts_at timestamptz,status text,arrived_at timestamptz);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,status text,created_by uuid,kind text,payload jsonb);
  create table clinic_reception.approval_cases(id uuid primary key default gen_random_uuid(),workspace_id uuid,branch_id uuid,status text,performed_on date);
  create table public.hits(what text);create table public.patients(id uuid primary key);
  create function clinic_reception.today() returns date language sql stable as $$select current_date$$;
  create function public.kpi_hub_aggregates(p_weeks integer default 12) returns jsonb language sql stable as $function$ select to_jsonb((select count(*) from (select status, arrived_at from clinic_reception.appointments) a)) $function$;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$ select jsonb_build_object('visible',true,'requests',jsonb_build_array(
    jsonb_build_object('id','a','workspace_id','${LIVE}'),jsonb_build_object('id','b','workspace_id','${TRIAL}'),jsonb_build_object('id','c')),'shifts','[]'::jsonb,'treasury',jsonb_build_object('balance',1)) $$;`);
 await db.exec(src('20261205430000_request_decision_notices.sql','create function clinic_reception.request_decision_notify()'));
 await db.exec(src('20261120260000_reception_nursing_day_ops.sql','create or replace function clinic_reception.notify_nursing()'));
 await db.exec(src('20261213400000_rcm_alerts_daily.sql','create function clinic_reception.approval_alerts_sweep('));
 await db.exec(src('20261213400000_rcm_alerts_daily.sql','create function public.clinic_rcm_day_summary('));
 await db.exec(`create trigger trg_request_decision_notify after update of status on clinic_reception.requests for each row execute function clinic_reception.request_decision_notify();
  create trigger trg_notify_nursing after insert or update on clinic_reception.appointments for each row execute function clinic_reception.notify_nursing();`);
 const defs=async()=>{const o={};for(const s of ['clinic_reception.request_decision_notify()','clinic_reception.notify_nursing()','clinic_reception.approval_alerts_sweep(date)','public.clinic_rcm_day_summary(uuid,date,date,uuid)','public.kpi_hub_aggregates(integer)','public.clinic_review_inbox()'])o[s]=(await one('select pg_get_functiondef($1::regprocedure) d',[s])).d;return o;};
 const before=await defs();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // r1
 await q("insert into clinic_reception.providers(workspace_id,doctor_key) values($1,'DR-REAL'),($2,'DR-REAL')",[LIVE,TRIAL]);
 const pk=(await q('select workspace_id,doctor_key from clinic_reception.providers')).rows;
 assert.equal(pk.find(x=>x.workspace_id===LIVE).doctor_key,'DR-REAL','live keeps');assert.equal(pk.find(x=>x.workspace_id===TRIAL).doctor_key,null,'trial: no real doctor_key');
 // r3: a trial decision returns at once (the real body would raise on the missing notices table); live runs the body (st unchanged → return)
 const rq=(await one("insert into clinic_reception.requests(workspace_id,status,kind,payload) values($1,'pending','refund','{}') returning id",[TRIAL])).id;
 await q("update clinic_reception.requests set status='approved' where id=$1",[rq]);
 const rl=(await one("insert into clinic_reception.requests(workspace_id,status,kind,payload) values($1,'pending','refund','{}') returning id",[LIVE])).id;
 await q("update clinic_reception.requests set status='pending' where id=$1",[rl]);
 // r4: trial booking today → nothing; live booking another day → body runs and returns
 await q("insert into clinic_reception.appointments(workspace_id,starts_at,status) values($1,now(),'booked')",[TRIAL]);
 await q("insert into clinic_reception.appointments(workspace_id,starts_at,status) values($1,now()+interval '3 days','booked')",[LIVE]);
 // the guards are the FIRST statement of each trigger body (before its own error-swallowing block)
 assert.match((await one("select pg_get_functiondef('clinic_reception.request_decision_notify()'::regprocedure) d")).d,/\nbegin\n  if r \? 'workspace_id' and nullif\(r->>'workspace_id', ''\) is not null and not clinic_reception\.ws_is_live\(\(r->>'workspace_id'\)::uuid\) then return new; end if;\n  begin\n/);
 assert.match((await one("select pg_get_functiondef('clinic_reception.notify_nursing()'::regprocedure) d")).d,/\nbegin\n  if not clinic_reception\.ws_is_live\(new\.workspace_id\) then return new; end if;\n  begin\n/);
 // r5: the readers join live workspaces
 for(const s of ['clinic_reception.approval_alerts_sweep(date)','public.clinic_rcm_day_summary(uuid,date,date,uuid)'])
  assert.match((await one('select pg_get_functiondef($1::regprocedure) d',[s])).d,/join clinic_reception\.workspaces pw_ on pw_\.id = c\.workspace_id and pw_\.mode = 'live'/,s);
 // r6
 assert.equal(Number((await one('select public.kpi_hub_aggregates() r')).r),1,'KPI counts the live appointment only');
 // r2
 const I=(await one('select public.clinic_review_inbox() r')).r;
 assert.deepEqual(I.requests.map(x=>x.id),['a','c'],'trial item dropped, live and workspace-less kept');assert.equal(I.visible,true);assert.equal(I.treasury.balance,1);
 // rollback exact
 await db.exec(RB);const after=await defs();
 for(const k of Object.keys(before))assert.equal(after[k],before[k],k+' restored');
 assert.equal((await one("select to_regprocedure('clinic_reception.ws_is_live(uuid)') r")).r,null);
 console.log('PASS «وضع التجربة» leak guards: non-live provider has no real doctor_key; decisions / nursing notices of non-live rows notify nobody (live bodies still run); RCM readers join live; KPI counts live; reviewers inbox drops non-live items; rollback restores every body');
})().catch(e=>{console.error(e);process.exit(1);});
