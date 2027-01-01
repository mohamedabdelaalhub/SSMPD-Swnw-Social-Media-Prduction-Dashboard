// ci:fast
// 20270103500000 «السداد قبل الفحص». The REAL reception ↔ finance bridge on PGlite (the setup of tests/payment-own-invoice-sql.cjs: real credit, holds, own-visit payments)
// + this file. OFF: the same day gives the same answers as without the file. ON for one branch: only laboratory and radiology of that branch change. Every exception,
// whose money is whose, the emergency, the manager's list, the setting, the start of a turn, the stop on another text, the exact rollback.
// The other paths (performer, «تنفيذ الكل», «إنهاء الزيارة») are in tests/pay-before-exam-paths-sql.cjs.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const own=fs.readFileSync(path.join(__dirname,'payment-own-invoice-sql.cjs'),'utf8'),base=fs.readFileSync(path.join(__dirname,'cancel-refund-sql.cjs'),'utf8');
const cut=(s,a,b)=>{assert.equal(s.split(a).length,2,'marker moved: '+a);const i=s.indexOf(a),j=s.indexOf(b,i);assert(j>0,'marker moved: '+b);return s.slice(i,j);};
const A0='// ---- أ) nothing paid',E0='})().catch(e=>{console.error(e);process.exit(1);});`';
const head=base.slice(0,base.indexOf(A0)).replace(/__dirname/g,JSON.stringify(__dirname)),tail=base.slice(base.indexOf(E0)).replace(/cancel-refund-run-/,'pay-before-exam-run-');
const setup=cut(own,'const part=(file,a,b)=>','const again=async').replace(/^assert\.(equal|match)\(.*$/gm,'');
const mine=String.raw`
const PF=require(${JSON.stringify(path.join(__dirname,'helpers','pay-first-db.cjs'))}),ME=PF.mig(PF.MIG),RBK=fs.readFileSync(path.join(R,'supabase/rollbacks/'+PF.NAME+'.rollback.sql'),'utf8');
await db.exec('reset role');await db.exec(M2);
// the REAL queue, as on the server: the entry of a booking is made by a trigger on the booking, with no visit on it, and «بدء الكشف» / «بدء» of a room are the real functions
await db.exec("drop table if exists clinic_reception.queue_entries cascade;drop table if exists clinic_reception.dept_tickets cascade;alter table clinic_reception.outbox add column if not exists payload jsonb not null default '{}';alter table leads add column if not exists do_not_contact boolean default false;create table if not exists clinic_reception.masa_doctor_links(masa_doctor_id int primary key,workspace_id uuid,provider_id uuid,status text)");
await db.exec(fs.readFileSync(path.join(R,'tests/fixtures/journey-backend.sql'),'utf8'));for(const m of ['reception_journey_action_permissions','reception_queue_rooms_tickets','reception_start_visit_and_payout','journey_mistaken_undo'])await db.exec(fs.readFileSync(path.join(R,'supabase/migrations',fs.readdirSync(path.join(R,'supabase/migrations')).find(f=>f.endsWith('_'+m+'.sql'))),'utf8'));
await PF.stand(db);
await q('update clinic_reception.workspaces set branch_id=$1 where id=$2',[PF.HOME,live]);
await db.exec("alter table public.admins add column if not exists name text");await q("update admins set name='مدير '||role where name is null");
const NURSE=id(21),HEADN=id(22),DOC=id(23),GM=id(24);await q("insert into admins(id,name,role) values($1,'ممرضة تجريبية','nursing'),($2,'رئيسة تمريض تجريبية','head_nursing'),($3,'طبيب تجريبي','sono_doctor'),($4,'مدير تجريبي','general_manager')",[NURSE,HEADN,DOC,GM]);
await as(1);const L={},PV={};
for(const [k,n_,d,pr] of [['LAB','صورة دم تجريبية','التحاليل',100],['LAB2','تحليل تجريبي','باقي التحاليل',50],['XR','أشعة تجريبية','الاشعة',300],['CON','كشف تجريبي','جلدية',200],['SES','جلسة تجريبية','جلدية',150]]){
 L[k]=(await cmd(live,'service',{code:'PF-'+k,name:n_,department:d,price:pr,minutes:5,bom:[]})).id;
 await db.exec('reset role');PV[k]=d==='جلدية'?provider:(await q("insert into clinic_reception.providers(workspace_id,name,department,branch,active) select workspace_id,$1,$1,branch,true from clinic_reception.providers where id=$2 returning id",[d,provider]))[0].id;
 await as(1);const a=(await cmd(live,'agreement',{provider_id:PV[k],service_code:'PF-'+k,rate:20,from:date,to:'2030-01-01',reference:'AG-PF'+k})).id;await as(3);await cmd(live,'agreement_review',{id:a,approve:true});await as(1);}
const tick=()=>new Promise(z=>setTimeout(z,4));
const V=async(...svc)=>{const x=await visitOf([L.CON]);x.id=x.o[0];x.of={CON:x.o[0]};await tick();for(const s of svc)await add(x,s);if(!svc.includes('CON')){await db.exec('reset role');await q("update clinic_reception.orders set status='cancelled' where id=$1",[x.of.CON]);delete x.of.CON;}return x;};
const add=async(x,s)=>{if(s==='CON')return x.of.CON;await db.exec('reset role');x.of[s]=(await q("insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,created_by,created_at) select $1,$2,s.id,$4,s.price,to_jsonb(s),$5,clock_timestamp() from clinic_reception.services s where s.id=$3 returning id",[live,x.v,L[s],PV[s],id(1)]))[0].id;await tick();return x.of[s];};
const exec=async(x,s,who=RC)=>{await as(who);return cmd(live,'execute',{id:x.of[s],location_id:loc,materials:[],additional_confirmed:true});};
const later=async x=>{await db.exec('reset role');await q("update clinic_reception.orders set created_at=created_at-interval '10 minutes' where visit_id=$1",[x.v]);};   // what is added after this came later than the desk's two minutes
const take=async(x,amount,p)=>{await as(RC);const r=await cmd(live,'collect',{patient_id:x.p,amount,method:'cash',shift_id:s4,reference:'PF-'+(++ref),visit_id:x.v,...p});await tick();return r;};
const st=async(x,s)=>{await db.exec('reset role');return (await one('select clinic_reception.pay_first_state($1) s',[x.of[s]])).s;};
const asId=async uid=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false)",[uid]);await db.exec('set role authenticated');};
const rpcAs=async(uid,a,p)=>{await asId(uid);return (await db.query('select public.clinic_reception_pay_first($1,$2) v',[a,JSON.stringify(p||{})])).rows[0].v;};
const no=async f=>{let m='';try{await f();}catch(e){m=e.message;}return m;};
const BLOCK=/بانتظار السداد\. يُرجى تحصيل قيمتها في الاستقبال أولًا/;
// one ordinary day: the same steps with and without the file. Every answer and every row of money that comes out of it
const dayRun=async()=>{const o=[],w=async f=>{try{const r=await f();return r&&typeof r==='object'?Object.keys(r).sort().join():'ok';}catch(e){return e.message;}};
 for(const svc of [['LAB'],['XR'],['CON','LAB'],['SES','XR','LAB2']]){const x=await V(...svc);o.push(await w(()=>exec(x,svc[0])));if(svc[1]){o.push(await w(()=>take(x,100)));o.push(await w(()=>exec(x,svc[1])));}
  await db.exec('reset role');o.push(JSON.stringify(await q("select o.status,o.net_revenue::text,o.doctor_fee::text,i.amount::text,clinic_reception.due(i.id)::text due from clinic_reception.orders o left join clinic_reception.invoices i on i.order_id=o.id where o.visit_id=$1 order by o.created_at",[x.v])),(await one('select clinic_reception.visit_to_collect($1)::text c',[x.v])).c);}
 return o;};
const objs=async()=>{await db.exec('reset role');return JSON.stringify([(await q("select p.oid::regprocedure::text||md5(pg_get_functiondef(p.oid))||coalesce(p.proacl::text,'') s from pg_proc p join pg_namespace x on x.oid=p.pronamespace where x.nspname in ('clinic_reception','public','clinic_finance') and p.prokind='f' order by 1")).map(z=>z.s),
 (await q("select tgrelid::regclass||tgname||pg_get_triggerdef(oid) t from pg_trigger where not tgisinternal order by 1")).map(z=>z.t),(await q("select c.oid::regclass||coalesce(c.relacl::text,'') t from pg_class c join pg_namespace x on x.oid=c.relnamespace where x.nspname in ('clinic_reception','public','clinic_finance') order by 1")).map(z=>z.t)]);};
const was=await objs(),without=await dayRun();
// ---------- stop when a function it reads is not the reviewed text, or a second place completes a service
{const d=(await one("select pg_get_functiondef('clinic_reception.due(uuid)'::regprocedure) d")).d;await db.exec(d.replace('i.credit_amount','i.credit_amount+0'));await rejects(()=>db.exec(ME),/due\(uuid\) نصها اتغيّر/);await db.exec('rollback');await db.exec(d);
 await db.exec("create function clinic_reception.t_other() returns void language sql as $f$update clinic_reception.orders set status='completed' where false$f$");await rejects(()=>db.exec(ME),/بيتسجل من 2 مكان/);await db.exec('rollback');await db.exec('drop function clinic_reception.t_other()');
 assert.equal(await objs(),was,'a refused apply leaves nothing');}
// ---------- the live dry-run file: the same two bodies, and it runs as sent (accounts by their sign-in, as live)
{const LV=fs.readFileSync(path.join(R,'tests/pay-before-exam-live-rollback.sql'),'utf8');assert.equal(btw(LV,'-- >>> body >>>\n','\n-- <<< body <<<'),btw(ME,'-- >>> body >>>\n','\n-- <<< body <<<'));assert.equal(btw(LV,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'),btw(RBK,'-- >>> rollback >>>\n','\n-- <<< rollback <<<'));
 assert.match(LV.trim(),/\nrollback;$/);assert.doesNotMatch(LV,/\bcommit;/i);
 await db.exec("create schema if not exists auth;create table if not exists auth.users(id uuid primary key);alter table auth.users add column if not exists aud text,add column if not exists role text,add column if not exists email text,add column if not exists created_at timestamptz,add column if not exists updated_at timestamptz;alter table public.admins alter column id set default gen_random_uuid(),add column if not exists user_id uuid,add column if not exists email text");
 await db.exec("alter table clinic_reception.queue_entries add column if not exists workspace_id uuid,add column if not exists visit_id uuid,add column if not exists patient_id uuid,add column if not exists provider_id uuid,add column if not exists scheduled_at timestamptz");
 const old=(await one("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).d;await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer set search_path=pg_catalog,public as $f$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$f$");
 const out=(await db.exec(LV)).filter(z=>z.fields&&z.fields.some(c=>c.name==='step')).pop().rows;if(process.env.LIVE_SHOW)for(const z of out)console.log(z.result,z.step,'—',z.detail);
 for(const z of out)assert.equal(z.result,'PASS',z.step+' — '+z.detail);assert.equal(out.length,21);await db.exec(old);assert.equal(await objs(),was,'nothing stays');}
await db.exec(ME);await rejects(()=>db.exec(ME),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
// ---------- OFF: identical
assert.deepEqual(await dayRun(),without,'switch off: every answer is the same');
{const x=await V('LAB');assert.equal(await st(x,'LAB'),'off');await asId(id(1));const r=await rpcAs(id(1),'check',{visit_id:x.v});assert.equal(r.on,false);}
// ---------- the setting
assert.equal(await rpcAs(GM,'setting'),null,'no card for a manager');assert.equal(await rpcAs(id(RC),'setting'),null);
assert.match(await no(()=>rpcAs(GM,'setting_save',{branch_id:PF.HOME,scope:'all'})),/للسوبر أدمن فقط/);
// «كل الفروع»: nothing but «choose a branch», and nothing is saved. A branch he is not working in is refused, read or write
assert.deepEqual(await rpcAs(id(1),'setting'),{pick:true});assert.match(await no(()=>rpcAs(id(1),'setting_save',{scope:'all'})),/اختر الفرع أولًا/);const OTHER=/ليس الفرع الذي تعمل عليه الآن/;
for(const a of ['setting','setting_save'])assert.match(await no(()=>rpcAs(id(1),a,{branch_id:PF.HOME,scope:'all'})),OTHER);
await PF.at(db,id(1),PF.HOME);for(const b of [PF.ZAM,PF.THIRD,id(90),undefined])for(const a of ['setting','setting_save'])assert.match(await no(()=>rpcAs(id(1),a,{branch_id:b,scope:'all'})),OTHER);
assert.equal((await one('select count(*)::int n from clinic_reception.pay_first_settings')).n,0,'nothing was saved');
let S=await rpcAs(id(1),'setting',{branch_id:PF.HOME});assert.deepEqual([S.branch.id,S.branch.scope,S.log],[PF.HOME,'off',[]]);assert.doesNotMatch(JSON.stringify(S),/زمزم|فرع ثالث/,'one branch in the answer');
assert.match(await no(()=>rpcAs(id(1),'setting_save',{branch_id:PF.HOME,scope:'some'})),/الاختيارات الثلاثة/);
// a visit in progress when the switch goes on
const running=await V('LAB','XR');await tick();
S=await rpcAs(id(1),'setting_save',{branch_id:PF.HOME,scope:'tests'});assert.equal(S.branch.scope,'tests');assert.deepEqual((await (async()=>{await db.exec('reset role');return q('select branch_id b,scope from clinic_reception.pay_first_settings');})()).map(z=>[z.b,z.scope]),[[PF.HOME,'tests']]);assert.equal(S.log.length,1);assert.deepEqual([S.log[0].from,S.log[0].to],['off','tests']);
assert.deepEqual([...S.departments].sort(),['الاشعة','التحاليل','باقي التحاليل'].sort());
await rpcAs(id(1),'setting_save',{branch_id:PF.HOME,scope:'tests'});assert.equal((await rpcAs(id(1),'setting',{branch_id:PF.HOME})).log.length,1,'the same choice again writes nothing');
await PF.at(db,id(1),PF.ZAM);S=await rpcAs(id(1),'setting',{branch_id:PF.ZAM});assert.deepEqual([S.branch.scope,S.log,S.departments],['off',[],[]],'the other branch: its own setting, departments and changes only');await PF.at(db,id(1),PF.HOME);
await tick();assert.equal(await st(running,'LAB'),'before_switch');await exec(running,'LAB');await exec(running,'XR');
// ---------- which services: names in any spelling, and the category's group
await db.exec('reset role');for(const [d,k] of [['التحاليل','lab'],['باقي التحاليل','lab'],['المعمل','lab'],['الاشعة','radiology'],['الأشعة','radiology'],['أشعة تشخيصية','radiology'],['جلدية',null],['العلاج بالأشعة',null],['الطوارئ',null],['النسا والتوليد',null],[null,null]])assert.equal((await one('select clinic_reception.pay_first_kind($1) k',[d])).k,k,String(d));
await q("insert into clinic_prices.service_group_categories values('قسم س','radiology'),('قسم ص','clinics') on conflict do nothing");assert.equal((await one("select clinic_reception.pay_first_kind('قسم س') k")).k,'radiology');assert.equal((await one("select clinic_reception.pay_first_kind('قسم ص') k")).k,null);
// ---------- ON: a test unpaid is refused with nothing posted, everything else as today
{const x=await V('CON','LAB','XR','SES');const n0=(await one('select (select count(*) from clinic_reception.journal)||$$/$$||(select count(*) from clinic_reception.invoices)||$$/$$||(select count(*) from clinic_reception.commands) c')).c;
 for(const s of ['LAB','XR'])assert.match(await no(()=>exec(x,s)),BLOCK,s);assert.equal((await one('select (select count(*) from clinic_reception.journal)||$$/$$||(select count(*) from clinic_reception.invoices)||$$/$$||(select count(*) from clinic_reception.commands) c')).c,n0,'nothing written by a refusal');
 await exec(x,'CON');await exec(x,'SES');assert.equal(await st(x,'LAB'),'unpaid');
 // the debt of the consultation and the session (350) stands; he pays the blood test only
 await take(x,100);assert.equal(await st(x,'LAB'),'paid');assert.equal(await st(x,'XR'),'unpaid','the money of one test is not another test');await exec(x,'LAB');
 assert.equal(await st(x,'XR'),'unpaid');assert.match(await no(()=>exec(x,'XR')),BLOCK);await take(x,300);await exec(x,'XR');
 assert.equal(+(await one('select clinic_reception.visit_to_collect($1) c',[x.v])).c,350,'the rest stays on the patient');}
// the most common day: he pays the consultation at the desk, the doctor then asks for a test. The consultation's money is not the test's, done or not done yet
for(const done of [false,true]){const x=await V('CON');await take(x,200);if(done)await exec(x,'CON');await later(x);await add(x,'LAB');assert.equal(await st(x,'LAB'),'unpaid','consultation '+(done?'done':'not recorded yet'));
 assert.equal(+(await one('select clinic_reception.visit_to_collect($1) c',[x.v])).c,100);await take(x,100);assert.equal(await st(x,'LAB'),'paid');await exec(x,'LAB');await db.exec('reset role');if(!done)await exec(x,'CON');assert.equal(+(await one('select clinic_reception.visit_to_collect($1) c',[x.v])).c,0);}
// both on the visit and he pays exactly the consultation → the test waits; he pays exactly the test → the consultation's debt does not stop it, whichever is done first
{let x=await V('CON','LAB');await take(x,200);assert.equal(await st(x,'LAB'),'unpaid');x=await V('CON','LAB');await take(x,100);assert.equal(await st(x,'LAB'),'paid');await exec(x,'CON');assert.equal(await st(x,'LAB'),'paid','the consultation used the credit, the test is still paid');await exec(x,'LAB');
 x=await V('LAB','LAB2');await take(x,100);assert.equal(await st(x,'LAB'),'paid');await exec(x,'LAB');assert.equal(await st(x,'LAB2'),'unpaid');x=await V('LAB','LAB2');await take(x,150);await exec(x,'LAB2');await exec(x,'LAB');}
// more than he owed then covers what is added later
{const x=await V('CON');await take(x,300);await later(x);await add(x,'LAB');assert.equal(await st(x,'LAB'),'paid');await exec(x,'LAB');}
// money of another visit is not this one's
{const y=await V('LAB');await take(y,100);const x=await V('LAB');await db.exec('reset role');await q('update clinic_reception.visits set patient_id=$1 where id=$2',[y.p,x.v]);x.p=y.p;assert.equal(await st(x,'LAB'),'unpaid');assert.equal(await st(y,'LAB'),'paid');}
// ---------- rounding: under one pound never blocks, one pound does
{const x=await V('LAB');await db.exec('reset role');await q("update clinic_reception.orders set price=100.45 where id=$1",[x.of.LAB]);await take(x,100);assert.equal(await st(x,'LAB'),'paid');await exec(x,'LAB');const y=await V('LAB');await take(y,99);assert.equal(await st(y,'LAB'),'unpaid');}
// ---------- cash with the employee before the service, and «على حساب الموظف» asked at arrival
{const x=await V('CON','LAB');await as(RC);await call('clinic_reception_holds',[live,'take',{patient_id:x.p,visit_id:x.v,amount:100},key()]);assert.equal(await st(x,'LAB'),'paid');await exec(x,'CON');await exec(x,'LAB');
 const y=await V('LAB');await db.exec('reset role');await q("insert into clinic_finance.employee_debts(visit_id,amount) values($1,100)",[y.v]);assert.equal(await st(y,'LAB'),'unpaid','«على حساب الموظف» before its approval is not a payment');}
// ---------- free, discounts, the payer
{const x=await V('LAB','XR');await db.exec('reset role');await q('update clinic_reception.orders set discount=100 where id=$1',[x.of.LAB]);assert.equal(await st(x,'LAB'),'nothing_due');await q('update clinic_reception.orders set discount=50 where id=$1',[x.of.XR]);await take(x,150);assert.equal(await st(x,'XR'),'paid');
 const y=await V('XR');await db.exec('reset role');await db.exec('set session_replication_role=replica');const quote=c=>q("insert into clinic_reception.order_quotes(order_id,workspace_id,contract_id,snapshot,authorization_ref,quoted_by) values($1,$2,gen_random_uuid(),$3,'A-1',$4) on conflict(order_id) do update set snapshot=excluded.snapshot",[y.of.XR,live,JSON.stringify({coverage:c,valid_from:'2020-01-01',valid_to:'2099-01-01'}),id(1)]);
 await quote(100);assert.equal(await st(y,'XR'),'nothing_due','the payer approved all of it');await quote(80);assert.equal(await st(y,'XR'),'unpaid','the patient’s own 60 is collected first');await db.exec('set session_replication_role=origin');await take(y,60);assert.equal(await st(y,'XR'),'paid');}
// ---------- a package session, a correction the accounts approved
{const x=await V('LAB','XR','LAB2');await db.exec('reset role');await db.exec('set session_replication_role=replica');await q('update clinic_reception.orders set entitlement_id=gen_random_uuid() where id=$1',[x.of.LAB]);assert.equal(await st(x,'LAB'),'package');await q('update clinic_reception.orders set entitlement_id=null where id=$1',[x.of.LAB]);
 await q("insert into clinic_reception.late_adds(visit_id,service_id,status) values($1,$2,'reopened')",[x.v,L.XR]);await q("insert into clinic_reception.service_swaps(visit_id,new_service_id,status) values($1,$2,'voided')",[x.v,L.LAB2]);await db.exec('set session_replication_role=origin');
 assert.deepEqual([await st(x,'XR'),await st(x,'LAB2'),await st(x,'LAB')],['correction','correction','unpaid']);await q("update clinic_reception.late_adds set status='done' where visit_id=$1",[x.v]);assert.equal(await st(x,'XR'),'unpaid','once only');}
// ---------- the emergency
{const x=await V('LAB','XR');for(const u of [NURSE,HEADN,DOC])assert.match(await no(()=>rpcAs(u,'emergency',{order_ids:[x.of.LAB],decided_by:'طبيب تجريبي'})),/من الاستقبال فقط/);
 // … even with the desk capability on the workspace: the role decides; a nurse who is also reception is reception
 await db.exec('reset role');await q("insert into clinic_reception.members(workspace_id,admin_id,capabilities) values($1,$2,array['view','collect'])",[live,HEADN]);assert.match(await no(()=>rpcAs(HEADN,'emergency',{order_ids:[x.of.LAB],decided_by:'طبيب تجريبي'})),/من الاستقبال فقط/);await db.exec('reset role');await q('delete from clinic_reception.members where admin_id=$1',[HEADN]);
 assert.equal((await one('select count(*)::int n from clinic_reception.pay_first_emergencies')).n,0);
 for(const n of [' ',undefined])assert.match(await no(()=>rpcAs(id(RC),'emergency',{order_ids:[x.of.LAB],decided_by:n})),/اسم الطبيب صاحب القرار/);
 let r=await rpcAs(id(RC),'emergency',{order_ids:[x.of.LAB],decided_by:'طبيب تجريبي',note:'ألم شديد'});assert.deepEqual(r.rows.map(z=>z.state),['emergency']);assert.equal(await st(x,'XR'),'unpaid','one service, not the visit');await rpcAs(id(RC),'emergency',{order_ids:[x.of.LAB],decided_by:'شخص آخر'});for(const u of [NURSE,DOC])assert.deepEqual((await rpcAs(u,'check',{order_ids:[x.of.LAB]})).rows.map(z=>z.state),['emergency'],'they see the state');
 await db.exec('reset role');assert.deepEqual((await q('select reason,decided_by,recorded_by from clinic_reception.pay_first_emergencies where order_id=$1',[x.of.LAB]))[0],{reason:'حالة طارئة',decided_by:'طبيب تجريبي',recorded_by:id(RC)},'the first record stays');
 assert.equal((await q("select 1 from clinic_reception.audit where action='unpaid_execute_reason' and entity_id=$1 and detail->>'decided_by'='طبيب تجريبي'",[x.of.LAB])).length,1);
 await PF.at(db,GM,PF.HOME);let l=await rpcAs(GM,'emergencies',{branch_id:PF.HOME});assert.equal(l.count,0,'not done yet');await exec(x,'LAB');assert.match(await no(()=>exec(x,'XR')),BLOCK);
 l=await rpcAs(GM,'emergencies',{branch_id:PF.HOME});assert.deepEqual([l.count,+l.total,l.rows[0].decided_by,l.rows[0].service,l.branch.id],[1,100,'طبيب تجريبي','صورة دم تجريبية',PF.HOME]);
 for(const b of [PF.ZAM,undefined])assert.match(await no(()=>rpcAs(GM,'emergencies',{branch_id:b})),OTHER);await PF.at(db,GM,PF.ZAM);l=await rpcAs(GM,'emergencies',{branch_id:PF.ZAM});assert.deepEqual([l.count,l.branch.id],[0,PF.ZAM]);
 await PF.at(db,GM,null);assert.deepEqual(await rpcAs(GM,'emergencies'),{pick:true,any:true},'«كل الفروع»: no row and no figure');await PF.at(db,GM,PF.HOME);
 for(const u of [id(RC),HEADN,DOC])assert.match(await no(()=>rpcAs(u,'emergencies')),/للإدارة فقط/);
 // its debt does not take the money of the next test
 await take(x,300);assert.equal(await st(x,'XR'),'paid');await db.exec('reset role');const inv=(await one('select id from clinic_reception.invoices where order_id=$1',[x.of.LAB])).id;await take(x,100,{invoice_id:inv,visit_id:undefined});assert.equal((await rpcAs(GM,'emergencies',{branch_id:PF.HOME})).count,0,'paid → leaves the list');await PF.at(db,GM,null);assert.equal((await rpcAs(GM,'emergencies')).any,false);
 assert.match(await no(()=>rpcAs(id(RC),'emergency',{order_ids:[x.of.XR],decided_by:'طبيب تجريبي'})),/ليست بانتظار السداد/);}
// ---------- what the screens get: no amount for anybody
{const x=await V('LAB','CON');let r=await rpcAs(NURSE,'check',{visit_id:x.v});assert.deepEqual([r.on,r.can_collect,r.can_emergency],[true,false,false]);assert.deepEqual(r.rows.map(z=>[z.name,z.kind,z.state]),[['كشف تجريبي',null,'other'],['صورة دم تجريبية','lab','unpaid']]);assert.doesNotMatch(JSON.stringify(r).replace(/[0-9a-f]{8}-[0-9a-f-]{27}/g,''),/price|amount|due|100/);
 r=await rpcAs(id(RC),'check',{order_ids:[x.of.LAB]});assert.deepEqual([r.can_collect,r.can_emergency,r.rows.length],[true,true,1]);r=await rpcAs(DOC,'check',{appointment_id:x.a});assert.deepEqual([r.can_collect,r.can_emergency,r.rows.length],[false,false,2]);
 await db.exec('reset role');await q('insert into public.admin_branches values($1,$2)',[NURSE,PF.ZAM]);assert.match(await no(()=>rpcAs(NURSE,'check',{visit_id:x.v})),/الفرع غير متاح/);
 // of both branches and working in the other one: this visit is not shown there and nothing is recorded on it
 await db.exec('reset role');await q('insert into public.admin_branches values($1,$2),($3,$2),($3,$4)',[NURSE,PF.HOME,id(RC),PF.ZAM]);for(const u of [NURSE,id(RC)]){await PF.at(db,u,PF.ZAM);assert.match(await no(()=>rpcAs(u,'check',{visit_id:x.v})),/في فرع آخر/);}
 assert.match(await no(()=>rpcAs(id(RC),'emergency',{order_ids:[x.of.LAB],decided_by:'طبيب تجريبي'})),/في فرع آخر/);await PF.at(db,NURSE,PF.HOME);assert.equal((await rpcAs(NURSE,'check',{visit_id:x.v})).rows.length,2);await db.exec('reset role');await q('delete from public.admin_active_branch where admin_id=any($1)',[[NURSE,id(RC)]]);await q('delete from public.admin_branches');
 assert.equal(await no(()=>rpcAs(NURSE,'check',{order_ids:['x']})),'طلب غير صالح');}
// ---------- the start of a turn: refused only when nothing on the visit may be done
// through the REAL buttons: «بدء الكشف» (one function for reception, today's work and the doctor) and «بدء» of a laboratory room. Straight, after a call, after a hold
{const room=(await (async()=>{await db.exec('reset role');return q("insert into clinic_reception.rooms(workspace_id,label,kind) values($1,'معمل تجربة','lab') returning id",[live]);})())[0].id;let no_=0;
 const entry=async x=>{await db.exec('reset role');return (await one('select status from clinic_reception.queue_entries where appointment_id=$1',[x.a])).status;};
 const start=async x=>{await as(RC);return no(()=>call('clinic_reception_journey_command',[live,'consultation_start',{appointment_id:x.a},key()]));};
 const lab=async x=>{await db.exec('reset role');const t=(await q("insert into clinic_reception.dept_tickets(workspace_id,room_id,ticket_date,ticket_no,appointment_id) values($1,$2,current_date,$3,$4) returning id",[live,room,++no_,x.a]))[0].id;await as(RC);return no(()=>call('clinic_reception_queue',[live,'dept_start',{id:t}]));};
 const NO=/لا يمكن بدء الفحص قبل السداد/,set=async(x,v)=>{await db.exec('reset role');await q('update clinic_reception.queue_entries set status=$2 where appointment_id=$1',[x.a,v]);};
 for(const go of [start,lab]){const w=await V('LAB');const at0=await entry(w);assert.match(await go(w),NO);assert.equal(await entry(w),at0,'nothing moved');assert.equal(await go(await V('LAB','CON')),'');
  const x=await V('XR');await take(x,300);assert.equal(await go(x),'');const y=await V('LAB');await rpcAs(id(RC),'emergency',{order_ids:[y.of.LAB],decided_by:'طبيب تجريبي'});assert.equal(await go(y),'');if(go===start)assert.equal(await entry(y),'in_service');}
 const w=await V('LAB');for(const v of ['called','on_hold','waiting']){await set(w,v);assert.match(await start(w),NO,v);assert.equal(await entry(w),v);}}
// ---------- one branch only: the same visit in another branch answers as today, and «all services» there reaches everything
{const x=await V('LAB','CON');await db.exec('reset role');await q('update clinic_reception.workspaces set branch_id=$1 where id=$2',[PF.THIRD,live]);assert.deepEqual([await st(x,'LAB'),await st(x,'CON')],['off','off']);
 await q('update clinic_reception.workspaces set branch_id=$1 where id=$2',[PF.ZAM,live]);await PF.at(db,id(1),PF.ZAM);await rpcAs(id(1),'setting_save',{branch_id:PF.ZAM,scope:'all'});const y=await V('CON','SES','LAB');assert.deepEqual([await st(y,'CON'),await st(y,'SES'),await st(y,'LAB')],['unpaid','unpaid','unpaid']);assert.match(await no(()=>exec(y,'CON')),BLOCK);
 await take(y,200);assert.deepEqual([await st(y,'CON'),await st(y,'SES'),await st(y,'LAB')],['paid','unpaid','unpaid']);await exec(y,'CON');await take(y,250);await exec(y,'SES');await exec(y,'LAB');
 await rpcAs(id(1),'setting_save',{branch_id:PF.ZAM,scope:'off'});await PF.at(db,id(1),PF.HOME);await db.exec('reset role');await q('update clinic_reception.workspaces set branch_id=null where id=$1',[live]);assert.equal(await st(await V('LAB'),'LAB'),'unpaid','a workspace with no branch is the default one');await q('update clinic_reception.workspaces set branch_id=$1 where id=$2',[PF.HOME,live]);}
// ---------- the options of a branch: careful until somebody chooses. Not sent = not changed
{const DEF={after:[],debt:false,night:'desk',from:'00:00',to:'08:00'},save=(more,scope='tests')=>rpcAs(id(1),'setting_save',{branch_id:PF.HOME,scope,more});S=await rpcAs(id(1),'setting',{branch_id:PF.HOME});assert.deepEqual(S.more,DEF);assert(S.all_departments.includes('جلدية'));
 for(const bad of [{after:['قسم وهمي']},{after:'x'},{debt:'yes'},{night:'nursing'},{from:'25:00'},{from:'08:00'}])assert.match(await no(()=>save(bad)),/راجع الخيارات|قسم غير موجود/,JSON.stringify(bad));
 const since=S.branch.since,x=await V('LAB','XR');assert.equal(await st(x,'XR'),'unpaid');S=await save({after:['الاشعة']});assert.deepEqual([S.more.after,S.branch.since,S.log[0].more],[['الاشعة'],since,true]);assert.equal(await st(x,'XR'),'after_exam');assert.equal(await st(x,'LAB'),'unpaid');
 await take(x,300);assert.equal(await st(x,'LAB'),'unpaid','the exact price of the other service is that service');await exec(x,'XR');const y=await V('LAB');await tick();S=await save({after:[]});assert.notEqual(S.branch.since,since,'made stricter: visits already open are left alone');assert.equal(await st(y,'LAB'),'before_switch');
 // «على حساب الموظف» waiting for its approval
 const z=await V('LAB');await db.exec('reset role');await q("insert into clinic_finance.employee_debts(visit_id,amount) values($1,100)",[z.v]);assert.equal(await st(z,'LAB'),'unpaid');await save({debt:true});assert.equal(await st(z,'LAB'),'paid');await db.exec("update clinic_finance.employee_debts set status='rejected'");assert.equal(await st(z,'LAB'),'unpaid','refused: it waits again');
 await save({debt:false});
 // at night: the head nurse, only if the branch chose it, only in its hours; a nurse or a doctor never
 const w=await V('LAB');const hm=h=>new Date(Date.now()+h*3600e3).toLocaleTimeString('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit'});const e=u=>rpcAs(u,'emergency',{order_ids:[w.of.LAB],decided_by:'طبيب تجريبي'});
 await save({night:'head_nursing',from:hm(2),to:hm(4)});assert.match(await no(()=>e(HEADN)),/من الاستقبال فقط/,'outside the hours');await save({from:hm(-1),to:hm(1)});for(const u of [NURSE,DOC])assert.match(await no(()=>e(u)),/من الاستقبال فقط/);
 assert.equal((await rpcAs(HEADN,'check',{visit_id:w.v})).can_emergency,true);await e(HEADN);assert.equal(await st(w,'LAB'),'emergency');S=await save(DEF);assert.deepEqual(S.more,DEF);assert.match(await no(()=>e(HEADN)),/من الاستقبال فقط/);
 await rpcAs(id(1),'setting_save',{branch_id:PF.HOME,scope:'tests'});assert.deepEqual((await rpcAs(id(1),'setting',{branch_id:PF.HOME})).more,DEF);}
// ---------- the books, the rights, the rollback
await db.exec('reset role');assert.equal((await q("select entry_id from clinic_finance.lines group by entry_id having sum(debit)<>sum(credit)")).length,0);
for(const f of ['pay_first_state(uuid)','pay_first_paid(uuid)','pay_first_gate()','pay_first_start()','pay_first_kind(text)','pay_first_open_account(uuid)','pay_first_may_record(uuid)','pay_first_more(uuid)'])assert.equal((await one("select has_function_privilege('authenticated','clinic_reception."+f+"','execute') x")).x,false,f);
for(const t of ['pay_first_settings','pay_first_log','pay_first_emergencies'])assert.equal((await one("select has_table_privilege('authenticated','clinic_reception."+t+"','select') x")).x,false,t);
assert.equal((await one("select has_function_privilege('anon','public.clinic_reception_pay_first(text,jsonb)','execute') x")).x,false);
await rejects(()=>db.exec(RBK),/اقفل «السداد قبل الفحص»/);await db.exec('rollback');await rpcAs(id(1),'setting_save',{branch_id:PF.HOME,scope:'off'});await db.exec('reset role');await rejects(()=>db.exec(RBK),/حالات طارئة متسجلة/);await db.exec('rollback');
{const x=await V('XR');await exec(x,'XR');}   // off again: as before
await db.exec('reset role');await db.exec('delete from clinic_reception.pay_first_emergencies');await db.exec(RBK);assert.equal(await objs(),was,'exact rollback');
await db.close();console.log('PASS pay-before-exam: off = the same answers, on = only the tests of that branch wait for their own money, exceptions, emergency + list, setting + log, turn start, stop on another text, exact rollback');
`;
const file=path.join(require('os').tmpdir(),'pay-before-exam-'+process.pid+'.cjs');
fs.writeFileSync(file,head+setup+mine+tail);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
