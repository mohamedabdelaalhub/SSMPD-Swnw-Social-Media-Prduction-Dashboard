// ci:fast
// 20261229800000_ask_long_question: a question of any normal length (20,000 letters at most) on the real files before it. The live dry-run file runs here, then applying twice, the way back, and its refusal while a long question is saved.
const fs=require('fs'),assert=require('node:assert/strict'),{open,mig,U}=require('./helpers/questions-db.cjs');
const N='20261229800000_ask_long_question',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/ask-long-question-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
(async()=>{const {db,one}=await open();try{
 await db.exec(mig('20261226120000_questions_decisions'));
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;for(const r of rows)assert.equal(r.ok,true,r.chk+' — '+r.detail);assert.equal(rows.length,9);assert.equal(await one('select count(*)::int from modreq.questions'),0,'nothing stayed');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 await db.query("insert into auth.users(id) values($1)",[U(1)]);const id=await one("insert into public.admins(user_id,email,name,role) values($1,'a@invalid.test','تجربة','reception') returning id",[U(1)]);
 await db.exec(RB);await assert.rejects(()=>one('select modreq.ask($1,$2)',[id,'س'.repeat(501)]),/questions_body_check/);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');await db.exec(MIG);
 await one('select modreq.ask($1,$2)',[id,'س'.repeat(900)]);await assert.rejects(()=>db.exec(RB),/أطول من 500/,'a long question is never locked');await db.exec('rollback');
 console.log('PASS ask long question SQL: dry-run 9 rows, applying twice, the way back.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,400));process.exitCode=1;}finally{await db.close();}})();
