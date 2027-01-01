// ci:fast
// 20261229600000 the typing sign: the live dry-run file runs here on the real files before it, then: applying twice, a person who finishes his own question keeps the sign, a question closed by us
// loses it, a read-only account reads, old rows are swept, the reply still arrives when clearing fails, rollback.
const {open,mig,U}=require('./helpers/questions-db.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261229600000_support_typing',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/support-typing-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
(async()=>{const {db,q,one,as}=await open();try{
 for(const m of ['20261226120000_questions_decisions','20261226130000_item_people'])await db.exec(mig(m));
 const sigs=()=>q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') f from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('modreq','public') and p.prokind='f' order by 1"),before=await sigs();
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='result')).pop().rows;for(const r of lr)assert.equal(r.result,'PASS',r.step+' / '+r.actual);assert.equal(lr.length,Number(LIVE.match(/Expect (\d+) rows/)[1]));assert.deepEqual(await sigs(),before,'the dry run left nothing');
 for(const [n,r] of [[1,'reception'],[2,'super_admin'],[3,'system_supervisor']])await q('insert into public.admins(id,user_id,email,name,role) values($1,$1,$2,$3,$4)',[U(n),n+'@invalid.test','تجربة '+n,r]);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 const see=async n=>(await as(n,'select public.support_typing_now()')).items,ask=async b=>{const k=await one('select modreq.ask($1,$2)',[U(1),b]);return[k,await one('select id from modreq.questions where number=$1',[k])];},on=(k,s=120,t='typing')=>one("select modreq.support_typing('question',$1,$2,$3)",[k,s,t]);
 const [a,aid]=await ask('سؤال تجربة أول؟'),[b]=await ask('سؤال تجربة ثاني؟');await on(a);await on(b);assert.equal((await see(1)).length,2);assert.deepEqual(await see(3),[],'a read-only account may ask and has none');
 await as(1,'select public.claude_question_comment($1,gen_random_uuid(),null,$2)',[aid,'رد']);await as(1,'select public.claude_question_done($1)',[aid]);assert((await see(1)).some(i=>i.id===aid),'he finished it himself: support is still reading');
 await q("update modreq.questions set status='closed',closed_at=now() where number=$1",[b]);assert.deepEqual((await see(1)).map(i=>i.id),[aid]);
 await q("update modreq.typing set until=now()-interval '1 second'");const [c]=await ask('سؤال تجربة ثالث؟');await on(c,60,'review');assert.equal(await one('select count(*)::int from modreq.typing'),1,'what ended is swept');
 assert.equal(await one("select count(*)::int from pg_trigger where tgrelid='modreq.typing'::regclass and tgname='_ro_wall'"),1);
 // clearing fails: the reply is still there
 await db.exec('alter table modreq.typing rename to typing_away');await one('select modreq.ask_reply($1,$2)',[c,'رد']);await db.exec('alter table modreq.typing_away rename to typing');assert.equal(await one("select count(*)::int from modreq.messages where kind='reply'"),1);
 await db.exec(RB);assert.deepEqual(await sigs(),before);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');
 console.log('PASS support typing SQL: dry-run '+lr.length+' rows, own items only, renewed, cleared, swept, rollback.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,600),(e.stack||'').split('\n').filter(x=>x.includes('support-typing')).join(' '));process.exitCode=1;}finally{await db.close();}})();
