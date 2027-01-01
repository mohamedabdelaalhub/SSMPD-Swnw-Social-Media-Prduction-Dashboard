// ci:fast
// 20261227200000 «أسئلة الدعم الفني»: on the real files before it the live dry-run file runs here, then: a function changed by somebody else stops it, applying twice, rollback letter by letter.
const {open,mig}=require('./helpers/questions-db.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261227200000_support_questions_name',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/support-questions-name-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
(async()=>{const {db,q,one}=await open();try{
 for(const m of ['20261226120000_questions_decisions','20261226130000_item_people','20261227120000_claude_ask_push','20261227180000_claude_push_hours'])await db.exec(mig(m));
 const sigs=()=>q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') f from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('modreq','public') and p.prokind='f' order by 1"),before=await sigs();
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='result')).pop().rows;if(process.env.SHOW)console.table(lr);for(const r of lr)assert.equal(r.result,'PASS',r.step+' / '+r.actual);assert.equal(lr.length,Number(LIVE.match(/Expect (\d+) rows/)[1]));assert.deepEqual(await sigs(),before,'the dry run left nothing');
 await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');
 // a body somebody changed meanwhile: nothing is applied, the first function neither
 const undo=await one("select pg_get_functiondef('public.claude_decision_undo(uuid)'::regprocedure)");await db.exec(undo.replace('perform modreq.must_decide();','perform modreq.must_decide(); '));const other=await sigs();await assert.rejects(()=>db.exec(MIG),/claude_decision_undo\(uuid\) مش زي المتوقع/);await db.exec('rollback');assert.deepEqual(await sigs(),other);await db.exec(undo);assert.deepEqual(await sigs(),before);
 await db.exec(MIG);assert.equal((await sigs()).filter((x,i)=>x.f!==before[i].f).length,3);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 await db.exec(RB);assert.deepEqual(await sigs(),before);await db.exec(MIG);
 console.log('PASS support questions name SQL: dry-run '+lr.length+' rows, a changed function stops it, applying twice, rollback letter by letter.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,600));process.exitCode=1;}finally{await db.close();}})();
