// ci:fast
// «مرضى محتاجين رد» (20261224210000): the end-of-shift list, «جه» with late messages held back, and taking back a mistaken «ماجاش».
// The real reception command chain, journey command, outbox and queue triggers; follow-up / lead tables at the size this needs.
const fs=require('fs'),path=require('path');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8'),cut=src.indexOf('// A legacy inventory use');
if(cut<0||!src.includes('await boot()'))throw Error('reception-bridge.cjs setup markers moved; update this test');
const mig=s=>JSON.stringify('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.endsWith('_'+s+'.sql')));
const bootExpr=`await (async()=>{const b=await boot(['reception_booking_confirm_duration','reception_weekly_schedule_walk_in','reception_consultation_eligibility','reception_provider_service_scopes','reception_basic_services_readiness','reception_masa_links_fallback_booking','reception_booking_gap']);const R=f=>require('fs').readFileSync(f,'utf8');
 await b.db.exec("reset role;alter table clinic_reception.outbox add column if not exists payload jsonb not null default '{}';alter table leads add column if not exists do_not_contact boolean default false;alter table clinic_reception.appointments add column if not exists service_later boolean not null default false;");
 await b.db.exec(R('tests/fixtures/journey-backend.sql'));
 for(const f of [${mig('reception_journey_action_permissions')},${mig('reception_queue_rooms_tickets')},${mig('reception_start_visit_and_payout')},${mig('journey_mistaken_undo')}])await b.db.exec(R(f));
 const nt=R('supabase/migrations/20261103_reception_doctor_and_booking_notifications.sql');
 await b.db.exec("alter table clinic_reception.outbox drop constraint outbox_kind_check;create schema if not exists clinic_people;create table if not exists clinic_people.people(id uuid default gen_random_uuid(),doctor_key text,status text,phone text,updated_at timestamptz);");
 const i=nt.search(/create or replace function clinic_reception.queue_appointment_communications/i),t=nt.search(/create trigger trg_appointment_communications/i);
 await b.db.exec(nt.slice(i,nt.indexOf(';',t)+1));
 const has=async s=>(await b.db.query('select to_regprocedure($1) is not null x',[s])).rows[0].x;
 if(!await has('clinic_reception.business_day(timestamptz)'))await b.db.exec("create function clinic_reception.business_day(p_at timestamptz) returns date language sql stable as $$select ((p_at at time zone 'Africa/Cairo')-interval '4 hours')::date$$");
 const fu=R('supabase/migrations/20261128160000_follow_up_visits.sql'),cut2=(s,e)=>{const a=fu.indexOf(s);return fu.slice(a,fu.indexOf(e,a)+e.length);};
 await b.db.exec("create table clinic_reception.visit_follow_ups(id uuid primary key default gen_random_uuid(),included int);create table clinic_reception.follow_up_uses(appointment_id uuid primary key,follow_up_id uuid,order_id uuid,status text default 'held',updated_at timestamptz default now());"+cut2('create function clinic_reception.follow_up_left','$$;')+cut2('create function clinic_reception.follow_up_appt_after','end $$;')+cut2('create trigger trg_follow_up_appt ',';'));
 const ld=R('supabase/migrations/20261129170000_lead_auto_booking_link.sql'),l0=ld.indexOf('create function clinic_reception.lead_booking_status_follow');
 await b.db.exec("create table if not exists lead_attempts(id uuid primary key default gen_random_uuid(),lead_id uuid,employee_id uuid,attempt_date timestamptz not null default now(),result text,notes text);"+ld.slice(l0,ld.indexOf(';',ld.indexOf('create trigger reception_lead_booking_follow'))+1));
 return b;})()`;
const prefix=src.slice(0,cut).replace('await boot()',()=>bootExpr).replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=`
{const R=f=>fs.readFileSync(f,'utf8'),fs=require('fs'),M=R('supabase/migrations/20261224210000_shift_replies.sql'),RB=R('supabase/rollbacks/20261224210000_shift_replies.rollback.sql');
const q=async(sql,a)=>{const r=await owner(sql,a);await as(1);return r;},one=async(sql,a)=>(await q(sql,a))[0];
await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف/);await db.exec('rollback');
const grants=(await db.query("select has_function_privilege('anon','public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)','execute') x,has_function_privilege('authenticated','public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)','execute') y")).rows[0];
assert.deepEqual(grants,{x:false,y:true},'signed-in staff only');
/* id 2 = the cashier of this shift, id 4 = another cashier */
await q("update admins set role='reception',active=true where id=any($1)",[[id(2),id(4)]]);
for(const n of [2,4])await cmd(live,'member',{admin_id:id(n),capabilities:['view','book','execute','collect']});
const doc=(await cmd(live,'provider',{name:'طبيب القايمة',department:'جلدية',branch:'حدائق الأهرام'})).id,svc=(await snap(live)).services.find(x=>x.code==='DERM').id;
await q("update clinic_reception.providers set doctor_key='EOS-DOC' where id=$1",[doc]);
await q("insert into clinic_people.people(doctor_key,status,phone,updated_at) values('EOS-DOC','active','0000',now())");
await q("update clinic_reception.shifts set status='reviewed' where status='open'").catch(()=>0);
const regOf=async n=>(await one("insert into clinic_reception.registers(workspace_id,name,direction) values($1,$2,'both') returning id",[live,'درج '+n])).id;
const shift=async(n,open)=>(await one("insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,opened_at) values($1,$2,$3,now()-$4::interval) returning id",[live,await regOf(n),id(n),open])).id;
const book=async(back,mins=10,extra={})=>(await one("insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,created_by,service_later) values($1,$2,$3,$4,now()-$5::interval,now()-$5::interval+make_interval(mins=>$6),$7,$8) returning id",[live,pat,doc,svc,back,mins,id(1),!!extra.later])).id;
const S=(n,a,p={},t=key())=>as(n).then(()=>call('clinic_reception_shift_replies',[live,a,p,t]));
const st=async a=>(await one('select status from clinic_reception.appointments where id=$1',[a])).status;
const ids=r=>r.rows.map(x=>x.id);
const a1=await book('4 hours'),a2=await book('3 hours'),a3=await book('20 minutes'),future=await book('-2 hours'),old=await book('40 hours'),later=await book('2 hours',10,{later:true});

/* no open shift → nothing, and nothing can be recorded */
let r=await S(2,'list');assert.deepEqual(r,{shift:null,rows:[]});
await assert.rejects(()=>S(2,'came',{id:a1}),/مفيش وردية مفتوحة/);
const sh=await shift(2,'5 hours');
r=await S(2,'list');assert.equal(r.shift,sh);assert.deepEqual(ids(r),[a1,a2,later,a3],'passed and unanswered, oldest first; not the coming one and not an earlier day');
assert.deepEqual([r.rows[0].name,r.rows[0].provider,r.rows[0].state,r.rows[0].needs_service,r.rows[2].needs_service].slice(1),['طبيب القايمة','booked',false,true]);
await assert.rejects(()=>S(2,'nope'),/إجراء غير معروف/);
await q("update admins set role='page_manager' where id=$1",[id(4)]);await assert.rejects(()=>S(4,'list'),/لموظف الاستقبال/);await q("update admins set role='reception' where id=$1",[id(4)]);

/* «جه»: the real arrival; hours late → no «وصلت» message is left to send; twice with one token → one visit */
const tk=key();r=await S(2,'came',{id:a1},tk);assert.equal(r.state,'arrived');assert(r.visit_id);
assert.equal((await S(2,'came',{id:a1},tk)).duplicate,true);
assert.equal(await st(a1),'arrived');assert.equal(+(await one('select count(*) n from clinic_reception.visits where appointment_id=$1',[a1])).n,1);
assert.equal((await one('select status from clinic_reception.queue_entries where appointment_id=$1',[a1])).status,'waiting');
let box=await q("select kind,status from clinic_reception.outbox where appointment_id=$1 order by kind",[a1]);
assert(box.some(x=>x.kind==='journey_arrived')&&box.some(x=>x.kind==='doctor_arrival'),'the arrival step did queue its messages');
assert(box.filter(x=>/arriv/.test(x.kind)).every(x=>x.status==='cancelled'),'late: none is left to send');
assert(box.find(x=>x.kind==='confirmation').status!=='cancelled','an older message is not touched');
r=await S(2,'came',{id:a3});box=await q("select kind,status from clinic_reception.outbox where appointment_id=$1",[a3]);
assert(box.filter(x=>/arriv/.test(x.kind)).length===2&&box.filter(x=>/arriv/.test(x.kind)).every(x=>x.status==='approved'),'20 minutes late: a normal arrival with its messages');
await assert.rejects(()=>S(2,'came',{id:a1}),/اتسجّل له رد خلاص/);await assert.rejects(()=>S(2,'came',{id:future}),/لسه ما جاش/);

/* «ماجاش» by the existing command, then «رجّعها» */
const fu=(await one("insert into clinic_reception.visit_follow_ups(included) values(1) returning id")).id;await q("insert into clinic_reception.follow_up_uses(appointment_id,follow_up_id) values($1,$2)",[a2,fu]);
const lead=(await one("insert into leads(current_status) values('new') returning id")).id;
await q("insert into clinic_reception.attributions(appointment_id,workspace_id,lead_id,source,evidence,notes,created_by,snapshot) values($1,$2,$3,'unknown','unknown','اختبار',$4,'{}')",[a2,live,lead,id(1)]);
await q("update leads set current_status='booked_on_system' where id=$1",[lead]);
const noShow=async(n,a)=>{await as(n);return call('clinic_reception_journey_command',[live,'no_show',{appointment_id:a,reason:'المريض ماجاش'},key()]);};
const leadSt=async()=>(await one('select current_status s from leads where id=$1',[lead])).s,held=async()=>(await one('select status s from clinic_reception.follow_up_uses where appointment_id=$1',[a2])).s;
await noShow(2,a2);assert.equal(await st(a2),'no_show');assert.equal(await held(),'released');assert.equal(await leadSt(),'in_progress');
r=await S(2,'list');assert.equal(r.rows.find(x=>x.id===a2).state,'no_show','my own no-show stays listed so it can be taken back');
await shift(4,'5 hours');assert(!ids(await S(4,'list')).includes(a2),'not in a colleague’s list');
await assert.rejects(()=>S(4,'undo',{id:a2}),/انت سجّلتها/);await assert.rejects(()=>S(2,'undo',{id:a1}),/انت سجّلتها/);
const before=await q('select id,status from clinic_reception.outbox where appointment_id=$1 order by id',[a2]),ut=key();
assert.deepEqual(await S(2,'undo',{id:a2},ut),{id:a2,state:'booked'});assert.equal((await S(2,'undo',{id:a2},ut)).duplicate,true);
assert.equal(await st(a2),'booked');assert.equal((await one('select cancel_reason c from clinic_reception.appointments where id=$1',[a2])).c,null);
assert.equal((await one('select status from clinic_reception.queue_entries where appointment_id=$1',[a2])).status,'expected');
assert.equal(await held(),'held');assert.equal(await leadSt(),'booked_on_system');
assert.equal(+(await one("select count(*) n from clinic_reception.outbox where appointment_id=$1 and status in ('draft','approved')",[a2])).n,0,'no «تم تأكيد حجزك» goes out');
assert(before.length>0);
assert.deepEqual((await one("select metadata->>'mistaken' m from clinic_reception.journey_events where appointment_id=$1 and event_type='appointment.no_show'",[a2])).m,'true');
assert.equal(+(await one("select count(*) n from clinic_reception.audit where entity_id=$1 and action='no_show_undo' and actor_id=$2",[a2,id(2)])).n,1);
/* a second mistake on the same booking works the same way */
await noShow(2,a2);assert.equal(await leadSt(),'in_progress');await S(2,'undo',{id:a2});assert.equal(await leadSt(),'booked_on_system');
/* the place was taken meanwhile → refused, nothing half done */
await noShow(2,a2);await book('3 hours');await assert.rejects(()=>S(2,'undo',{id:a2}),/لازم .* بين كل حجز/);assert.equal(await st(a2),'no_show');
/* the follow-up was used by another booking meanwhile → refused */
const a5=await book('100 minutes');await q("insert into clinic_reception.follow_up_uses(appointment_id,follow_up_id) values($1,$2)",[a5,fu]);
const a6=await book('80 minutes');const fu2=(await one("insert into clinic_reception.visit_follow_ups(included) values(1) returning id")).id;await q("insert into clinic_reception.follow_up_uses(appointment_id,follow_up_id) values($1,$2)",[a6,fu2]);
await noShow(2,a6);await q("update clinic_reception.follow_up_uses set follow_up_id=$2 where appointment_id=$1",[a5,fu2]);await assert.rejects(()=>S(2,'undo',{id:a6}),/اتحجزت في ميعاد تاني/);assert.equal(await st(a6),'no_show');
/* the shift ended → it can no longer be taken back */
const a7=await book('60 minutes');await noShow(2,a7);await q("update clinic_reception.shifts set status='reviewed' where id=$1",[sh]).catch(()=>q("update clinic_reception.shifts set status='closed' where id=$1",[sh]));
await assert.rejects(()=>S(2,'undo',{id:a7}),/مفيش وردية مفتوحة/);
/* the trial workspace never has rows */
await as(1);assert.deepEqual(await call('clinic_reception_shift_replies',[trial,'list',{},null]),{shift:null,rows:[]});
await db.exec('reset role');await db.exec(RB);assert.equal((await db.query("select to_regprocedure('public.clinic_reception_shift_replies(uuid,text,jsonb,uuid)') x")).rows[0].x,null);
await db.close();console.log('PASS shift replies: list, «جه» without late messages, undo of «ماجاش» with everything it took, who and when, rollback.');process.exit(0);}})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'shift-replies-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
