// ci:fast
// 20261229820000_request_limits_open: requests without a daily count or a 2,000-letter limit for a named person only. The live dry-run file runs here (10 rows), then applying twice and the way back; and the page reads what the server says.
const fs=require('fs'),assert=require('node:assert/strict'),{open,mig}=require('./helpers/questions-db.cjs');
const N='20261229820000_request_limits_open',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/request-limits-open-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
const JS=rd('assets/js/modification-request.js');for(const f of JS.matchAll(/^  function (\w+)\(/gm))assert.equal(JS.split('\n  function '+f[1]+'(').length,2,'two functions of one name: '+f[1]);const S={text:'x'.repeat(2500)},fns=JS.slice(JS.indexOf('  function most()'),JS.indexOf('  function formHtml()')),page=new Function('S','num','MAX_CHARS',fns+';return{most,letters,left}')(S,String,2000);
S.me={daily_limit:20,used_today:5,max_chars:2000};assert.deepEqual([page.most(),page.letters(),page.left()],[2000,'2500 / 2000',15]);S.me={daily_limit:20,used_today:20};assert.deepEqual([page.most(),page.left()],[2000,0],'an older server');
S.me={daily_limit:null,used_today:40,max_chars:100000};assert.deepEqual([page.most(),page.letters(),page.left()],[100000,'2500',null],'opened: no count of the day, no bound shown');S.me=null;assert.equal(page.left(),null);
(async()=>{const {db,one}=await open();try{
 const rows=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(rows);for(const r of rows)assert.equal(r.ok,true,r.chk+' — '+r.detail);assert.equal(rows.length,10);assert.equal(await one('select count(*)::int from modreq.requests'),0,'nothing stayed');
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');await db.exec(RB);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');await db.exec(MIG);
 console.log('PASS request limits open SQL: dry-run 10 rows, the page, applying twice, the way back.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,400));process.exitCode=1;}finally{await db.close();}})();
