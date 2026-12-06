// ci:fast
// tests/reception-booking-drafts-live-rollback.sql must stay SELF-CONTAINED (docs/LIVE-TESTS.md: the live bridge takes one stdin file,
// no \i): one begin, the body of supabase/migrations/20261206230000_reception_booking_drafts.sql pasted VERBATIM (without its own
// begin/commit), real-role checks with PASS/FAIL notices, rollback. This test keeps the two files from drifting, then runs the live
// file on PGlite with the real reception server functions (helpers/reception.cjs) and reads its notices.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs');
const MIG='supabase/migrations/20261206230000_reception_booking_drafts.sql',LIVE='tests/reception-booking-drafts-live-rollback.sql';
(async()=>{
 const mig=fs.readFileSync(MIG,'utf8'),live=fs.readFileSync(LIVE,'utf8'),L=mig.split('\n'),bi=L.indexOf('begin;'),ci=L.lastIndexOf('commit;');
 assert(bi>=0&&ci>bi,'migration has begin/commit');const body=L.slice(bi+1,ci).join('\n');
 assert(live.includes(body),'the live test carries the migration body verbatim (re-paste it after any change to the migration)');
 const stmts=live.split('\n').map(x=>x.trim());
 assert.equal(stmts.filter(x=>x==='begin;').length,1,'one begin');assert.equal(stmts.filter(x=>x==='commit;').length,0,'no commit');
 assert.equal(stmts.filter(x=>x).pop(),'rollback;','ends with rollback');
 assert(live.indexOf('begin;')<live.indexOf(body),'begin before the migration body');
 assert.match(live,/admin_extra_roles/,'actors picked with the docs/LIVE-TESTS.md snippet');assert.match(live,/raise notice 'PASS all /);assert.match(live,/raise notice 'FAIL /);
 // run it on PGlite: a live-like workspace, a plain reception member with «book», a page_manager outside reception
 const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);try{
  const w=await rpc('clinic_reception_bootstrap');let k=1;const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:'63000000-0000-4000-8000-'+String(++k).padStart(12,'0')});
  await cmd('member',{admin_id:id(3),capabilities:['view','book']});
  await db.exec('reset role');
  await db.exec(`alter table admins add column user_id uuid;alter table admins add column name text;alter table admins add column created_at timestamptz default now();
   create table admin_extra_roles(admin_id uuid,role text);grant select on admins to authenticated;
   create or replace function my_admin_id() returns uuid language sql stable as $$select coalesce((select a.id from admins a where a.user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid),nullif(current_setting('test.admin',true),'')::uuid)$$;`);
  await db.query("insert into admins(id,role,active) values($1,'page_manager',true)",[id(4)]);
  await db.query("update admins set user_id=gen_random_uuid(),name=case role when 'reception' then 'استقبال' else role end");
  await db.query("insert into clinic_reception.settings(id) values(true) on conflict do nothing");await db.query("update clinic_reception.settings set live_enabled=true,cutover_at=now() where id");
  await db.query("update clinic_reception.workspaces set mode='live' where id=$1",[w]);
  await db.exec("select set_config('test.admin','',false)");
  const notes=[];await db.exec(live,{onNotice:n=>notes.push(n.message)});
  const pass=notes.filter(n=>n.startsWith('PASS')),fail=notes.filter(n=>n.startsWith('FAIL'));
  assert.deepEqual(fail,[],'live file checks: '+fail.join(' | '));assert(pass.some(n=>n.startsWith('PASS all ')),'overall PASS line');assert(pass.length>=8,'every check reported: '+pass.length);
  assert.equal((await db.query("select to_regclass('clinic_reception.booking_drafts') t")).rows[0].t,null,'rolled back: nothing kept');
  console.log('PASS booking-drafts live file: migration body verbatim, one begin → rollback, LIVE-TESTS actor snippet; on PGlite '+pass.length+' PASS notices ('+pass.map(n=>n.split(':')[0].slice(5)).join(', ')+'), nothing kept.');
 }finally{await db.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
