// ci:fast
// The live dry-run of 20261231950000 holds the migration and the rollback word for word, passes every step on PGlite (alone and with «no empty check») and keeps nothing.
const assert=require('node:assert/strict'),fs=require('fs'),{mig,rollback}=require('./helpers/patient-safety-db.cjs'),{makeTriage,NOT_EMPTY}=require('./helpers/triage-db.cjs');
const s=fs.readFileSync('tests/triage-two-nurses-live-rollback.sql','utf8'),cut=(x,w)=>x.slice(x.indexOf('-- >>> '+w),x.indexOf('-- <<< '+w));
assert(s.includes(cut(mig('triage_two_nurses'),'body')),'migration body differs');assert(s.includes(cut(rollback('triage_two_nurses'),'rollback')),'rollback body differs');
assert.equal(s.match(/^begin;$/gm).length,1);assert.match(s,/\nrollback;\s*$/);assert.doesNotMatch(s,/^commit;/m);assert.doesNotMatch(s,/set_config\('session_replication_role/);
(async()=>{for(const extra of ['',NOT_EMPTY]){
 const {db,val}=await makeTriage(`create schema auth; create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  alter table public.admins alter column id set default gen_random_uuid(),add column user_id uuid references auth.users(id),add column active boolean;
  create or replace function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  alter table clinic_reception.patients add column created_by uuid not null;alter table clinic_reception.appointments add column ends_at timestamptz,add column created_by uuid not null;
  create table clinic_reception.providers(id uuid primary key,workspace_id uuid,name text,doctor_key text,department text);create table clinic_reception.services(id uuid primary key,workspace_id uuid,code text,name text,department text);
  insert into clinic_reception.providers select gen_random_uuid(),id,'د',null,'ق' from clinic_reception.workspaces;insert into clinic_reception.services select gen_random_uuid(),id,'c','خ','ق' from clinic_reception.workspaces;
  create function public.clinic_reception_nursing(w uuid,a text,p jsonb) returns jsonb language sql security definer as $$select public.nursing_before_cost(w,a,p)$$;`);
 if(extra)await db.exec(extra);
 const count=()=>val('select (select count(*) from public.admins)+(select count(*) from clinic_reception.visit_triage_log)+(select count(*) from clinic_reception.appointments)'),c0=await count();
 const rows=(await db.exec(s)).filter(r=>r.fields.some(f=>f.name==='result')).at(-1).rows;
 assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,19);assert.equal(await count(),c0,'nothing kept');
 assert.equal(await val("select to_regprocedure('clinic_reception.triage_merge(uuid,jsonb)')::text"),null);await db.close();}
 console.log('PASS triage live dry-run on PGlite');process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
