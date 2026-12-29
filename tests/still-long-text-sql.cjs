// ci:fast
// 20261229810000_still_long_text: «لسه فيه مشكلة» with a text of any normal length, on the real files before it. The live dry-run file runs here (8 rows), then applying twice, the way back, and the way back while a long text is saved; the page no longer cuts the text.
const fs=require('fs'),assert=require('node:assert/strict'),{open,mig}=require('./helpers/questions-db.cjs');
const N='20261229810000_still_long_text',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/still-long-text-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
const JS=rd('assets/js/modification-request.js');assert.match(JS,/data-mr-still rows="3" maxlength="20000"/);assert.match(JS,/askText = t\.value\.slice\(0, 20000\)/);
(async()=>{const {db,one}=await open();try{
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(rows);for(const r of rows)assert.equal(r.ok,true,r.chk+' — '+r.detail);assert.equal(rows.length,8);assert.equal(await one('select count(*)::int from modreq.requests'),0,'nothing stayed');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');await db.exec(RB);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');await db.exec(MIG);
 console.log('PASS still long text SQL: dry-run 8 rows, applying twice, the way back.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,400));process.exitCode=1;}finally{await db.close();}})();
