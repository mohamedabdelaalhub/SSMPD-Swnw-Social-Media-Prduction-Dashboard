// ci:fast
// 20261215510000: the HR flex trigger skips non-live (training / trial) availability. PGlite with the REAL clinic_people.flex_on_availability
// body and its 3 statement triggers (from 20261127130000); flex_refresh is a stand-in that records its calls. Checks: live insert / update /
// delete still refresh; trial insert / update / delete do not; a mixed insert (one live row) still refreshes; double apply refused;
// the rollback restores the exact old body.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261215510000_flex_skip_non_live.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215510000_flex_skip_non_live.rollback.sql','utf8');
{const L=fs.readFileSync('tests/flex-skip-non-live-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const src=fs.readFileSync('supabase/migrations/20261127130000_hr_flex_shifts.sql','utf8');
const fn=src.slice(src.indexOf('create function clinic_people.flex_on_availability()'),src.indexOf('-- 3. attendance'));
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const LIVE='11111111-1111-4111-8111-111111111111',TRIAL='22222222-2222-4222-8222-222222222222';
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_people;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${LIVE}','live'),('${TRIAL}','trial');
  create table clinic_reception.availability(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,starts_at timestamptz,ends_at timestamptz,source text);
  create table clinic_people.flex_links(id int);insert into clinic_people.flex_links values(1);
  create table clinic_people.calls(a date,b date);
  create function clinic_people.flex_refresh(a date,b date) returns void language sql as $$insert into clinic_people.calls values(a,b)$$;`);
 await db.exec(fn);
 const n=async()=>Number((await one('select count(*) c from clinic_people.calls')).c);
 const before=(await one("select pg_get_functiondef('clinic_people.flex_on_availability()'::regprocedure) d")).d;
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 const ins=w=>q(`insert into clinic_reception.availability(workspace_id,starts_at,ends_at) values($1,now()+interval '1 hour',now()+interval '2 hours')`,[w]);
 let c=await n();await ins(TRIAL);assert.equal(await n(),c,'trial insert: no refresh');
 await q("update clinic_reception.availability set ends_at=ends_at+interval '1 minute' where workspace_id=$1",[TRIAL]);assert.equal(await n(),c,'trial update: no refresh');
 await q("delete from clinic_reception.availability where workspace_id=$1",[TRIAL]);assert.equal(await n(),c,'trial delete: no refresh');
 await ins(LIVE);assert.equal(await n(),c+1,'live insert refreshes');
 await q("update clinic_reception.availability set ends_at=ends_at+interval '1 minute' where workspace_id=$1",[LIVE]);assert.equal(await n(),c+2,'live update refreshes');
 await q("delete from clinic_reception.availability where workspace_id=$1",[LIVE]);assert.equal(await n(),c+3,'live delete refreshes');
 await q(`insert into clinic_reception.availability(workspace_id,starts_at,ends_at) values($1,now()+interval '1 hour',now()+interval '2 hours'),($2,now()+interval '1 hour',now()+interval '2 hours')`,[TRIAL,LIVE]);assert.equal(await n(),c+4,'mixed insert refreshes');
 await db.exec(RB);assert.equal((await one("select pg_get_functiondef('clinic_people.flex_on_availability()'::regprocedure) d")).d,before,'rollback exact');
 assert.equal((await one("select to_regclass('clinic_people.flex_skip_saved_def') r")).r,null);
 console.log('PASS flex trigger skips training / trial availability; live and mixed changes still refresh; rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
