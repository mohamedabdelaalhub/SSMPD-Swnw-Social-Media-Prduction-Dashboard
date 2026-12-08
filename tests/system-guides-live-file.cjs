// ci:fast
// tests/system-guides-live-rollback.sql must stay SELF-CONTAINED (docs/LIVE-TESTS.md): one begin, the body of
// supabase/migrations/20261208300000_system_guides.sql pasted VERBATIM (without its own begin/commit), real-role checks with
// PASS/FAIL notices, rollback. This keeps the two files from drifting, then runs the live file on PGlite and reads its notices.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/system-guides-db.cjs');
const MIG='supabase/migrations/20261208300000_system_guides.sql',LIVE='tests/system-guides-live-rollback.sql';
(async()=>{
 const mig=fs.readFileSync(MIG,'utf8'),live=fs.readFileSync(LIVE,'utf8'),L=mig.split('\n'),bi=L.indexOf('begin;'),ci=L.lastIndexOf('commit;');
 assert(bi>=0&&ci>bi,'migration has begin/commit');const body=L.slice(bi+1,ci).join('\n');
 assert(live.includes(body),'the live test carries the migration body verbatim (re-paste it after any change to the migration)');
 const lines=live.split('\n').map(x=>x.trim());
 assert.equal(lines.filter(x=>x==='begin;').length,1,'one begin');assert.equal(lines.filter(x=>x==='commit;').length,0,'no commit');
 assert.equal(lines.filter(x=>x).pop(),'rollback;','ends with rollback');assert(live.indexOf('begin;')<live.indexOf(body),'begin before the body');
 assert.match(live,/admin_extra_roles/,'actors picked with the docs/LIVE-TESTS.md snippet');assert.match(live,/raise notice 'PASS all /);assert.match(live,/raise notice 'FAIL /);
 const {db}=await boot();try{
  const notes=[];await db.exec(live,{onNotice:n=>notes.push(n.message)});
  const pass=notes.filter(n=>n.startsWith('PASS')),fail=notes.filter(n=>n.startsWith('FAIL'));
  assert.deepEqual(fail,[],'live file checks: '+fail.join(' | '));assert(pass.some(n=>n.startsWith('PASS all ')),'overall PASS line');assert(pass.length>=10,'every check reported: '+pass.length);
  assert.equal((await db.query("select to_regclass('public.system_guides') t")).rows[0].t,null,'rolled back: nothing kept');
  console.log('PASS system guides live file: migration body verbatim, one begin → rollback, LIVE-TESTS actor snippet; on PGlite '+pass.length+' PASS notices, nothing kept.');
 }finally{await db.close();}
})().catch(e=>{console.error(e);process.exitCode=1;});
