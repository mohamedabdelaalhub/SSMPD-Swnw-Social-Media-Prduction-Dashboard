// ci:fast
// 20261226130000 comments under «طلب تعديل» and an added person: on the real files before it the live dry-run file runs here, then: applying twice, adding again after a removal, the bell read
// per person, a request of another employee never appears, rollback (refused while somebody is added).
const {open,mig,U}=require('./helpers/questions-db.cjs'),fs=require('fs'),assert=require('node:assert/strict');
const N='20261226130000_item_people',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/item-people-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);
const key=()=>require('crypto').randomUUID();
(async()=>{const {db,q,one,as}=await open();try{
 await db.exec(mig('20261226120000_questions_decisions'));
 const sigs=()=>q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') f from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('modreq','public') and p.prokind='f' order by 1"),shape=()=>q("select table_name||'.'||column_name||data_type||is_nullable c from information_schema.columns where table_schema='modreq' order by 1"),before=await sigs(),cols=await shape();
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(lr.map(r=>({...r,chk:r.chk.slice(0,90)})));for(const r of lr)assert.equal(r.ok,true,r.chk+' / '+r.detail);assert.equal(lr.length,Number(LIVE.match(/Expect (\d+) rows/)[1]));assert.deepEqual(await sigs(),before,'the dry run left nothing');
 for(const [n,r] of [[1,'reception'],[2,'super_admin'],[3,'accountant'],[4,'reception']])await q('insert into public.admins(id,user_id,email,name,role) values($1,$1,$2,$3,$4)',[U(n),n+'@invalid.test','تجربة '+n,r]);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');await one('select modreq.set_decider($1)',[U(2)]);
 const sub=async(n,b)=>(await as(n,'select public.modification_request_submit($1)',[{body:b}])).id,r1=await sub(1,'طلب تجربة أول'),r4=await sub(4,'طلب تجربة لموظف تاني');
 const set=(id,n,on)=>as(2,"select public.claude_person_set('request',$1,$2,$3)",[id,U(n),on]),say=(n,id,t)=>as(n,'select public.modification_request_comment($1,$2,$3)',[id,key(),t]),talks=(n,all=false)=>as(n,'select public.modification_request_talks($1)',[all]);
 await say(4,r4,'كلام الموظف التاني');assert.deepEqual((await talks(1)).items,[]);assert.equal((await talks(2,true)).items.length,1);assert.equal((await talks(2,true)).decider,true);await assert.rejects(()=>say(1,r4,'x'),/مش موجود/);
 // added, removed, added again: one line now, both in the history
 await set(r1,3,true);await set(r1,3,false);await assert.rejects(()=>say(3,r1,'x'),/مش موجود/);assert.deepEqual((await set(r1,3,true)).map(p=>p.id),[U(3)]);assert.equal(await one('select count(*)::int from modreq.item_people'),2);await assert.rejects(()=>q('delete from modreq.item_people'),/ما بيتمسحش/);
 const long='كلام '.repeat(5000);await say(3,r1,long);const t=(await talks(1)).items[0];assert.equal(t.talk[0].text,long.trim());assert.deepEqual([t.talk[0].by,t.talk[0].name,t.people[0].name],['other','تجربة 3','تجربة 3']);
 // the bell is read per person; an answer under it clears it
 const bell=async n=>(await as(n,'select public.personal_home_inbox()')).notices.filter(x=>x.key.startsWith('claude_msg:')&&x.id===r1);const b=(await bell(1))[0];assert.deepEqual([b.type,b.read],['modreq_msg',false]);await q('insert into public.personal_notice_reads values($1,$2)',[U(1),b.key]);assert.equal((await bell(1))[0].read,true);assert.equal((await bell(2))[0].read,false);await say(1,r1,'رد');assert.equal((await bell(1)).length,0);assert.equal((await bell(3))[0].type,'claude_ask');
 await assert.rejects(()=>as(2,"select public.claude_person_set('kaza',$1,$2,true)",[r1,U(3)]),/مش مفهوم/);
 await assert.rejects(()=>db.exec(RB),/خد نسخة/);await db.exec('rollback');await db.exec("set swnw.item_people_drop='yes'");await db.exec(RB);assert.deepEqual(await sigs(),before);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');
 assert.deepEqual((await shape()).filter(c=>!/question_events\.question_id/.test(c.c)),cols.filter(c=>!/question_events\.question_id/.test(c.c)));
 console.log('PASS item people SQL: dry-run '+lr.length+' rows, add / remove / add, long comment, bell per person, rollback.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,600),(e.stack||'').split('\n').filter(x=>x.includes('item-people')).join(' '));process.exitCode=1;}finally{await db.close();}})();
