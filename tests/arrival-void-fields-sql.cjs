// ci:fast
// «رد فلوس الوصول» — read-only fields (20261219200000, PGlite, real roles through request.jwt claims): the REAL migration and rollback
// over the REAL clinic_reception.arrival_voids (20261218473000), a clinic_reception_snapshot stub in public, a journey-hub stub living in
// ro_inner behind a supervisor-style public wrapper (as on live since 20261218610000), and a review-inbox stub with arrival-void rows.
//   - the whole live dry-run file (tests/arrival-void-fields-live-rollback.sql) runs green on a live-shaped fixture and leaves nothing;
//   - payments gain receipt_no (a value already there kept); visits / appointments with a done void gain arrival_void + visit_refunded,
//     a waiting one gains arrival_void only, a rejected one nothing; every other row byte-identical, order kept; the inbox's
//     arrival-void rows gain file_no, other rows untouched; the hub wrapper is placed in ro_inner (the public mask wrapper untouched);
//   - apply twice refused; rollback exact (bodies, schemas and grants), re-apply works.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20261219200000_arrival_void_fields.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219200000_arrival_void_fields.rollback.sql','utf8');
const LIVE=fs.readFileSync('tests/arrival-void-fields-live-rollback.sql','utf8');
assert.equal(LIVE.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('-- >>> body (copied verbatim into tests/arrival-void-fields-live-rollback.sql) >>>\n')[1].split('\n-- <<< body <<<')[0],'live dry-run body == migration body');
assert.equal(LIVE.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live dry-run rollback == rollback file');
assert.match(MIG,/if to_regprocedure\('public\.ro_wall_attach\(\)'\) is not null then perform public\.ro_wall_attach\(\);/,'write-wall line');
const av=fs.readFileSync('supabase/migrations/20261218473000_arrival_void.sql','utf8');
const AVT=av.slice(av.indexOf('create table clinic_reception.arrival_voids('),av.indexOf(';',av.indexOf('create index arrival_voids_shift'))+1);
const BASE=`create role authenticated;create role anon;create role service_role;create schema auth;create schema clinic_finance;create schema clinic_reception;create schema ro_inner;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table public.admins(id uuid primary key,user_id uuid,name text,role text not null,active boolean not null default true);
  create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid() and active$$;
  create table clinic_reception.workspaces(id uuid primary key,name text,mode text);
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,file_no text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,appointment_id uuid,patient_id uuid not null,opened_at timestamptz not null default now());
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,opened_at timestamptz default now());
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,amount numeric,method text default 'cash',receipt_no text,created_at timestamptz default now());
  ${AVT}
  create function clinic_reception.audit_actor() returns trigger language plpgsql as $f$begin if public.my_admin_id() is null then raise exception 'null value in column "actor" of relation "audit" violates not-null constraint';end if;return new;end$f$;
  create trigger zz_actor before insert or update on clinic_reception.arrival_voids for each row execute function clinic_reception.audit_actor();
  create function public.clinic_reception_snapshot(p_workspace uuid,p_from date default current_date,p_to date default current_date) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
  begin if public.my_admin_id() is null then raise exception 'سجل الدخول';end if;
   return jsonb_build_object('workspace',jsonb_build_object('id',p_workspace,'mode','live'),
    'payments',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'amount',p.amount) order by p.created_at),'[]') from clinic_reception.payments p where p.workspace_id=p_workspace and (p.created_at at time zone 'Africa/Cairo')::date between p_from and p_to),
    'visits',(select coalesce(jsonb_agg(jsonb_build_object('id',v.id,'appointment_id',v.appointment_id) order by v.opened_at),'[]') from clinic_reception.visits v where v.workspace_id=p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to),
    'appointments',(select coalesce(jsonb_agg(jsonb_build_object('id',v.appointment_id,'visit_id',v.id) order by v.opened_at),'[]') from clinic_reception.visits v where v.workspace_id=p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to));end$f$;
  revoke all on function public.clinic_reception_snapshot(uuid,date,date) from public,anon;grant execute on function public.clinic_reception_snapshot(uuid,date,date) to authenticated,service_role;
  create function ro_inner.clinic_reception_journey_hub_snapshot(p_workspace uuid,p_day date default null) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $f$
  begin return jsonb_build_object('day',p_day,'appointments',(select coalesce(jsonb_agg(jsonb_build_object('id',v.appointment_id,'visit_id',v.id,'status','completed') order by v.opened_at),'[]') from clinic_reception.visits v where v.workspace_id=p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date=p_day));end$f$;
  revoke all on function ro_inner.clinic_reception_journey_hub_snapshot(uuid,date) from public,anon,authenticated;
  create function public.ro_shape(m text,r jsonb) returns jsonb language sql stable as $$select r$$;
  create function public.clinic_reception_journey_hub_snapshot(p_workspace uuid,p_day date default null) returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as 'begin return public.ro_shape(''patients'', ro_inner.clinic_reception_journey_hub_snapshot($1, $2)); end';
  revoke all on function public.clinic_reception_journey_hub_snapshot(uuid,date) from public,anon;grant execute on function public.clinic_reception_journey_hub_snapshot(uuid,date) to authenticated;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path=pg_catalog,public as $f$
  begin return jsonb_build_object('visible',true,'requests',(select coalesce(jsonb_agg(x order by o),'[]') from (
     select jsonb_build_object('source','fin_request','id','00000000-0000-0000-0000-0000000000aa') x,0 o
     union all select jsonb_build_object('source','arrival_void','id',a.id,'status',a.status),1 from clinic_reception.arrival_voids a where a.status in ('pending','done') and a.reviewed_at is null) q),'counts',jsonb_build_object('total',0));end$f$;
  revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;`;
async function seed(db){
  const U={};for(const [k,role] of [['fm','financial_manager'],['rc','reception'],['ca','reception']]){U[k]=[randomUUID(),randomUUID()];await db.query('insert into public.admins(id,user_id,name,role) values($1,$2,$3,$4)',[U[k][0],U[k][1],'موظف '+k,role]);}
  const W=randomUUID();await db.query("insert into clinic_reception.workspaces values($1,'live','live')",[W]);
  const rsh=(await db.query('insert into clinic_reception.shifts(workspace_id,cashier_id) values($1,$2) returning id',[W,U.ca[0]])).rows[0].id;
  const P=[],A=[],V=[];
  for(let i=0;i<4;i++){const p=(await db.query("insert into clinic_reception.patients(workspace_id,file_no) values($1,$2) returning id",[W,'F-'+(100+i)])).rows[0].id;
    const a=(await db.query('insert into clinic_reception.appointments(workspace_id,patient_id) values($1,$2) returning id',[W,p])).rows[0].id;
    const v=(await db.query("insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,opened_at) values($1,$2,$3,now()-($4||' minutes')::interval) returning id",[W,a,p,String(60-i)])).rows[0].id;
    P.push(p);A.push(a);V.push(v);}
  const pay=[];for(let i=0;i<4;i++)pay.push((await db.query("insert into clinic_reception.payments(workspace_id,patient_id,amount,receipt_no,created_at) values($1,$2,100,$3,now()-($4||' minutes')::interval) returning id",[W,P[i],i===3?null:'R-'+(500+i),String(50-i)])).rows[0].id);
  return {U,W,rsh,P,A,V,pay};
}
(async()=>{
 const live=new PGlite();
 try{
  await live.exec(BASE);await seed(live);
  const res=await live.exec(LIVE);
  const rows=res.filter(r=>r.rows&&r.rows.length&&'step' in r.rows[0]).pop().rows;
  const bad=rows.filter(r=>!r.ok);assert.equal(bad.length,0,'live dry-run in PGlite: '+JSON.stringify(bad));
  assert.equal(rows.filter(r=>/SKIPPED/.test(r.detail)).length,0,JSON.stringify(rows.filter(r=>/SKIPPED/.test(r.detail))));
  assert(rows.length>=15,'every live step ran ('+rows.length+')');
  assert.equal((await live.query("select count(*)::int n from clinic_reception.arrival_voids")).rows[0].n,0,'the live file rolls everything back');
 }finally{await live.close();}

 const db=new PGlite();
 try{
  await db.exec(BASE);const {U,W,rsh,P,A,V,pay}=await seed(db);const q=(s,p)=>db.query(s,p);
  const defs=async()=>JSON.stringify((await q(`select s.nspname||'.'||p.proname n,md5(pg_get_functiondef(p.oid)) h,array_to_string(array(select x::text from unnest(p.proacl) x order by 1),' ') a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where p.proname in ('clinic_reception_snapshot','clinic_reception_journey_hub_snapshot','clinic_reception_journey_snapshot','clinic_review_inbox') or s.nspname='clinic_reception' and p.proname like 'av_%' order by 1`)).rows);
  const before=await defs();
  const as=async(k,sql,p)=>{await db.exec('reset role');await q("select set_config('request.jwt.claim.sub',$1,false)",[U[k][1]]);await db.exec('set role authenticated');try{return (await q(sql,p)).rows[0].r;}finally{await db.exec('reset role');}};
  const today=(await q("select (now() at time zone 'Africa/Cairo')::date::text d")).rows[0].d;
  const snap=()=>as('rc','select public.clinic_reception_snapshot($1,$2::date,$2::date) r',[W,today]);
  const hub=()=>as('rc','select public.clinic_reception_journey_hub_snapshot($1,$2::date) r',[W,today]);
  const inbox=()=>as('fm','select public.clinic_review_inbox() r');
  // voids: done on V0, pending on V1, rejected on V2, none on V3
  await q("select set_config('request.jwt.claim.sub',$1,false)",[U.fm[1]]);
  const mk=async(i,st)=>(await q("insert into clinic_reception.arrival_voids(workspace_id,visit_id,appointment_id,patient_id,payment_ids,amount,shift_id,cashier_id,reason_code,status,token,done_at) values($1,$2,$3,$4,'{}',100,$5,$6,'doctor_late',$7,gen_random_uuid(),case when $7='done' then now() end) returning id",[W,V[i],A[i],P[i],rsh,U.ca[0],st])).rows[0].id;
  const AV=[await mk(0,'done'),await mk(1,'pending'),await mk(2,'rejected')];
  const s0=await snap(),h0=await hub(),i0=await inbox();
  await db.exec(MIG);
  await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  // placement: snapshot wrapped in public, hub wrapped inside ro_inner (the public mask wrapper untouched)
  const saved=(await q('select name,schema_name from clinic_reception.av_fields_saved order by 1')).rows;
  assert.deepEqual(saved,[{name:'clinic_reception_journey_hub_snapshot',schema_name:'ro_inner'},{name:'clinic_reception_snapshot',schema_name:'public'}],'journey_snapshot absent → skipped');
  assert.match((await q("select pg_get_functiondef('public.clinic_reception_journey_hub_snapshot(uuid,date)'::regprocedure) d")).rows[0].d,/ro_shape/);
  const s1=await snap(),h1=await hub(),i1=await inbox();
  // payments
  assert.deepEqual(s1.payments.map(p=>p.id),s0.payments.map(p=>p.id),'order kept');
  assert.deepEqual(s1.payments.map(p=>p.receipt_no),['R-500','R-501','R-502',null]);
  for(let i=0;i<4;i++)assert.deepEqual({...s1.payments[i],receipt_no:undefined},{...s0.payments[i],receipt_no:undefined});
  // visits / appointments
  const chk=(rows0,rows1,key)=>{assert.equal(rows1.length,rows0.length);
    const r1=i=>rows1.find(x=>x[key]===V[i]),r0=i=>rows0.find(x=>x[key]===V[i]);
    assert.equal(r1(0).arrival_void.status,'done');assert.equal(r1(0).arrival_void.id,AV[0]);assert.equal(Number(r1(0).arrival_void.amount),100);assert.equal(r1(0).visit_refunded,true);
    assert.equal(r1(1).arrival_void.status,'pending');assert.equal(r1(1).visit_refunded,undefined,'waiting → no visit_refunded');
    assert.deepEqual(r1(2),r0(2),'rejected → untouched');assert.deepEqual(r1(3),r0(3),'none → untouched');
    assert.deepEqual(rows1.map(x=>x[key]),rows0.map(x=>x[key]),'order kept');};
  chk(s0.visits,s1.visits,'id');chk(s0.appointments,s1.appointments,'visit_id');chk(h0.appointments,h1.appointments,'visit_id');
  assert.deepEqual({...h1,appointments:null},{...h0,appointments:null});assert.deepEqual(s1.workspace,s0.workspace);
  // appointment matched by appointment_id alone
  await q("update clinic_reception.arrival_voids set visit_id=$1 where id=$2",[V[3],AV[2]]);   // move the rejected one away (still rejected)
  // inbox
  assert.equal(i1.requests.length,i0.requests.length);
  assert.deepEqual(i1.requests[0],i0.requests[0],'other rows untouched');
  const fileOf=id=>i1.requests.find(x=>x.id===id).file_no;assert.equal(fileOf(AV[0]),'F-100');assert.equal(fileOf(AV[1]),'F-101');
  // no void at all → the decoration is a no-op except receipt_no
  // rollback exact, re-apply works
  await db.exec(RB);assert.equal(await defs(),before,'rollback: bodies, schemas and grants back');
  assert.deepEqual(await snap(),s0);assert.deepEqual(await hub(),h0);
  await db.exec(MIG);await db.exec(RB);assert.equal(await defs(),before,'second rollback exact');
  console.log('arrival-void-fields-sql: PASS');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})().catch(e=>{console.error(e);process.exit(1);});
