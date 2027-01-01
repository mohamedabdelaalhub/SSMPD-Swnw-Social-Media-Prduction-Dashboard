// ci:fast
// 20261227180000 «مواعيد الإشعارات»: on the real files before it (20261227120000 too) the live dry-run file runs here at four hours, then days of a clock we move through the real push_due():
// not edited = as today, other hours, past midnight, any time, the owner's own hours, two questions waiting = one notification, answered while waiting = none, the reminder, the summer-time nights,
// who may read and change, what is refused, the log, applying twice, rollback.
const R=Date;let off=0;class F extends R{constructor(...a){if(a.length)super(...a);else super(R.now()+off);}static now(){return R.now()+off;}}global.Date=F;
const {open,mig,U}=require('./helpers/questions-db.cjs'),fs=require('fs'),assert=require('node:assert/strict'),key=()=>require('crypto').randomUUID();
const N='20261227180000_claude_push_hours',rd=p=>fs.readFileSync(p,'utf8'),MIG=mig(N),RB=rd(`supabase/rollbacks/${N}.rollback.sql`),LIVE=rd('tests/claude-push-hours-live-rollback.sql');
const part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);assert.match(MIG,/perform public\.ro_wall_attach\(\); end if; end \$\$;\n-- <<< body <<<\ncommit;\s*$/);
const at=t=>{off=R.parse('2027-01-'+t+'+02:00')-R.now();},addr=x=>'https://fcm.googleapis.com/fcm/send/test-'+x;
(async()=>{at('10T12:00:00');const {db,q,one,as}=await open();try{
 for(const m of ['20261226120000_questions_decisions','20261226130000_item_people'])await db.exec(mig(m));
 await assert.rejects(()=>db.exec(MIG),/20261227120000 الأول/);await db.exec('rollback');await db.exec(mig('20261227120000_claude_ask_push'));
 const sigs=()=>q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') f from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('modreq','public') and p.prokind='f' order by 1"),before=await sigs();
 for(const t of ['10T00:20:00','10T09:30:00','10T12:00:00','10T23:30:00']){at(t);const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='result')).pop().rows;if(process.env.SHOW)console.table(lr);for(const r of lr)assert.equal(r.result,'PASS',t+' '+r.step+' / '+r.actual);assert.equal(lr.length,Number(LIVE.match(/Expect (\d+) rows/)[1]));}assert.deepEqual(await sigs(),before,'the dry run left nothing');
 for(const [n,r] of [[1,'reception'],[2,'super_admin'],[3,'super_admin'],[4,'system_supervisor']])await q('insert into public.admins(id,user_id,email,name,role) values($1,$1,$2,$3,$4)',[U(n),n+'@invalid.test','تجربة '+n,r]);
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');await one('select modreq.set_decider($1)',[U(2)]);
 const save=(n,{any=false,from='10:00',to='23:00',own=false,of='09:00',ot='23:00'}={})=>as(n,'select public.claude_push_hours_save($1,$2,$3,$4,$5,$6)',[any,from,to,own,of,ot]),due=async()=>(await one('select modreq.push_due()')).map(x=>[x.address.slice(-2),x.n,x.q]),ask=async(n,b)=>{const k=await one('select modreq.ask($1,$2)',[U(n),b]);return one('select id from modreq.questions where number=$1',[k]);};
 const answer=async(n,id)=>{await as(n,'select public.claude_question_comment($1,$2,null,$3)',[id,key(),'رد']);await as(n,'select public.claude_question_done($1)',[id]);};
 // who
 assert.equal((await as(2,'select public.claude_push_hours()')).from,'10:00');for(const n of [1,3,4]){assert.equal(await as(n,'select public.claude_push_hours()'),null);await assert.rejects(()=>save(n,{any:true}),e=>e.code==='42501'&&/المالك بس/.test(e.message));}
 for(const s of ['select * from modreq.push_hours','update modreq.push_hours set any_time=true','select * from modreq.push_hours_log','select modreq.push_hours_now()'])await assert.rejects(()=>as(2,s),/permission denied/,'even he only through the card');
 await assert.rejects(()=>q("update modreq.push_hours set to_at=from_at"),/check/);await assert.rejects(()=>q('insert into modreq.push_hours(one) values(false)'),/check/);
 at('11T12:00:00');await one('select modreq.push_set_key($1)',['B'+'A'.repeat(86)]);for(const n of [1,2]){await one('select modreq.push_allow($1,true)',[U(n)]);await as(n,'select public.claude_push_save($1,$2,$3)',[addr(n===1?'a1':'o1'),'B'+'A'.repeat(86),'A'.repeat(22)]);}
 // not edited: the team waits for 10:00, the owner does not
 at('11T23:30:00');const a=await ask(1,'بالليل؟'),o=await ask(2,'للمالك؟');at('11T23:31:00');assert.deepEqual(await due(),[['o1',1,o]]);at('12T09:59:30');assert.equal((await due()).filter(x=>x[0]==='a1').length,0);at('12T10:00:05');assert.deepEqual(await due(),[['a1',1,a]]);await answer(1,a);await as(2,'select public.claude_decision_reply($1,$2,null,$3)',[o,key(),'رد']);
 // 14:00 to 02:00: 01:30 goes, 03:00 and 13:00 wait; two waiting = one with the number; one answered while waiting = none for it
 at('13T12:00:00');await save(2,{from:'14:00',to:'02:00'});at('14T01:30:00');const b=await ask(1,'بعد نص الليل؟');at('14T01:31:00');assert.deepEqual(await due(),[['a1',1,b]]);await answer(1,b);
 at('14T03:00:00');const c1=await ask(1,'الفجر؟'),c2=await ask(1,'الفجر تاني؟'),c3=await ask(1,'واترد عليه؟');at('14T03:05:00');assert.deepEqual(await due(),[]);await answer(1,c3);at('14T13:59:30');assert.deepEqual(await due(),[],'not lost, not early');at('14T14:00:05');assert.deepEqual(await due(),[['a1',2,null]],'when the hours open: one with the number');assert.deepEqual(await due(),[]);await answer(1,c1);await answer(1,c2);
 // the bell's reminder (4 working hours) waits for the hours too
 at('15T12:00:00');await save(2,{from:'10:00',to:'14:00'});const d=await ask(1,'تذكير؟');at('15T12:01:00');assert.deepEqual(await due(),[['a1',1,d]]);at('15T16:30:00');assert.deepEqual(await due(),[],'due at 16:00, the hours ended at 14:00');at('16T10:00:05');assert.deepEqual(await due(),[['a1',1,d]]);await answer(1,d);
 // any time; the owner's own hours are his alone
 at('17T03:00:00');await save(2,{any:true,own:true,of:'11:00',ot:'20:00'});const e=await ask(1,'أي وقت؟'),f=await ask(2,'مواعيده هو؟');at('17T03:01:00');assert.deepEqual(await due(),[['a1',1,e]]);at('17T10:59:30');assert.equal((await due()).filter(x=>x[0]==='o1').length,0);at('17T11:00:05');const own=(await due()).filter(x=>x[0]==='o1');assert.equal(own.length,1);assert.equal(own[0][2],f);
 // the nights the clock changes in Cairo (2026-04-24 00:00 -> 01:00, 2026-10-30 00:00 -> 23:00): what is left is counted in real seconds
 await save(2,{from:'14:00',to:'02:00'});const win=t=>one('select modreq.push_window(false,$1::timestamptz)',[t]);assert.equal(await win('2026-04-23T23:00:00+02:00'),7200);assert.equal(await win('2026-10-29T22:00:00+03:00'),18000);
 // the log
 const log=await q('select admin_id,was,became from modreq.push_hours_log order by id');assert.equal(log.length,4);assert(log.every(x=>x.admin_id===U(2)));assert.deepEqual([log[0].was.from,log[0].became.from,log[0].became.to],['10:00','14:00','02:00']);await save(2,{from:'14:00',to:'02:00'});assert.equal(await one('select count(*)::int from modreq.push_hours_log'),4);
 // the one who decides changes: the card goes with it
 await one('select modreq.set_decider($1)',[U(3)]);assert.equal(await as(2,'select public.claude_push_hours()'),null);await assert.rejects(()=>save(2),/المالك بس/);assert.equal((await save(3)).to,'23:00');
 await db.exec(RB);assert.deepEqual(await sigs(),before);await assert.rejects(()=>db.exec(RB),/مش مطبق/);await db.exec('rollback');await db.exec(rd('supabase/rollbacks/20261227120000_claude_ask_push.rollback.sql'));
 console.log('PASS claude push hours SQL: dry-run file at four hours, as today, other hours, past midnight, any time, own hours, waiting not lost, reminder, clock change, rights, refusals, log, rollback.');
}catch(e){console.error('FAIL',e.message,(e.where||'').slice(0,600),(e.stack||'').split('\n').filter(x=>x.includes('push-hours')).join(' '));process.exitCode=1;}finally{await db.close();}})();
