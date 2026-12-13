// ci:fast
// 20261213970000 (meeting 2026-12-13): «+أسبوعين بتعليمات الطبيب» on the existing «متابعة» extension (1..3 days as before, up to 14 only
// «بتعليمات الطبيب», still approved by ANOTHER person) + public.clinic_reception_previous_services (service + date + doctor ONLY).
// Harness copied from follow-up-visits-sql.cjs (real reception server functions on PGlite). Exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const mig=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in']);
 const w=await rpc('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const yday=new Date(Date.parse(date)-86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t});
 const fu=(a,p)=>rpc('clinic_reception_follow_up',{p_workspace:w,p_action:a,p_payload:p||{}});
 const q=async(sql,a,who=1)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(who);return r;};
 let s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:date});const provider=s.providers[0].id,dept=s.providers[0].department;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book','finance_review']});
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 for(const [c,n,pr] of [['KSF','كشف أسنان',300],['RCT','حشو عصب',1000],['FU','متابعة أسنان',150]])await cmd('service',{code:c,name:n,department:dept,price:pr,minutes:15,bom:[]});
 s=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:date});const S=c=>s.services.find(x=>x.code===c).id;
 for(const [c,r] of [['KSF',20],['RCT',30],['FU',50]]){const ag=(await cmd('agreement',{provider_id:provider,service_code:c,rate:r,deduct_material_cost:false,from:yday,to:'2030-01-01',reference:'AG-'+c})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);}
 await cmd('availability',{provider_id:provider,starts_at:date+'T04:00:00Z',ends_at:date+'T21:00:00Z'});
 // live helpers this partial database lacks (same bodies as live)
 await db.exec('reset role');
 if(!(await db.query("select to_regprocedure('clinic_reception.consult_kind(text)') p")).rows[0].p)await db.exec(mig(fs.readdirSync('supabase/migrations').find(n=>n.startsWith('20261124210000'))).split('create function clinic_reception.consult_pickable')[0].replace(/^[\s\S]*?(create function clinic_reception\.consult_kind)/,'$1'));
 if(!(await db.query("select to_regprocedure('clinic_reception.serves_service(uuid,text,text)') p")).rows[0].p)await db.exec(`create function clinic_reception.serves_service(p_provider uuid,p_department text,p_code text) returns boolean language sql stable as $$select exists(select 1 from clinic_reception.providers p where p.id=p_provider and p.department=p_department)$$;`);
 if(!(await db.query("select to_regprocedure('clinic_reception.today()') p")).rows[0].p)await db.exec(`create function clinic_reception.today() returns date language sql stable as $$select (now() at time zone 'Africa/Cairo')::date$$;`);
 // live: «if net+extra<0» (20261017051044) — a 0-priced included follow-up can be executed
 await db.exec(`alter table clinic_reception.invoices drop constraint invoices_amount_check;alter table clinic_reception.invoices add constraint invoices_amount_check check(amount>=0);`);
 await db.exec(`do $x$ begin execute replace(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure),'if net+extra<=0 then','if net+extra<0 then'); end $x$;`);
 // live has the contract line with clinic_reception.today() (business-day fix), not current_date: test against that form
 await db.exec(`do $x$ begin execute replace(pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure),$q$service_code=o.snapshot->>'code' and status='active' and current_date between valid_from and valid_to;$q$,$q$service_code=o.snapshot->>'code' and status='active' and clinic_reception.today() between valid_from and valid_to;$q$); end $x$;`);
 assert.match((await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d,/and status='active' and clinic_reception\.today\(\) between valid_from and valid_to;/,'simulated live form');
 const M=mig('20261128160000_follow_up_visits.sql');await db.exec(M);
 {const d=(await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
  assert(d.includes("o.snapshot ? 'follow_up'")&&d.includes("clinic_reception.today() between valid_from and valid_to\n"),'patched, keeping today()');}await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
 const pat=async n=>(await db.query("insert into clinic_reception.patients(workspace_id,file_no,name,phone,created_by) values($1,$2,$3,'01000000000',$4) returning id",[w,'F'+n,'مريض '+n,id(1)])).rows[0].id;
 const A=await pat(1),B=await pat(2);await as(1);
 let slot=6;const at=()=>date+'T'+String(slot++).padStart(2,'0')+':00:00Z';
 const visitOf=async ap=>(await cmd('arrive',{id:ap})).id;
 const orderOf=async v=>(await q('select * from clinic_reception.orders where visit_id=$1 order by created_at',[v]))[0];
 // origin with a 14-day rule (the consultation window = data), executed
 await as(1);await fu('rules_set',{service_id:S('KSF'),included_count:1,valid_days:14});
 const ap0=(await cmd('book',{patient_id:A,provider_id:provider,service_id:S('KSF'),starts_at:at()})).id;const v0=await visitOf(ap0);await cmd('execute',{id:(await orderOf(v0)).id});
 await as(3);let F=(await fu('sources',{patient_id:A})).follow_ups[0];assert.equal(F.included,1);
 assert.equal(F.valid_until,new Date(Date.parse(date)+14*86400000).toISOString().slice(0,10),'valid 14 days');
 // before this file: 14 days refused
 await assert.rejects(()=>fu('extend_request',{follow_up_id:F.id,days:14,reason:'تعليمات الدكتور',doctor_instruction:true}),/3 أيام/);
 // apply (+ live dry-run body == migration body)
 const MIG=mig('20261213970000_consult_window_doctor_extension.sql');
 {const L=fs.readFileSync('tests/consult-window-live-rollback.sql','utf8');const lb=L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
  assert.equal(lb,MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L,/\nrollback;\s*$/);}
 await db.exec('reset role');const before=(await db.query("select pg_get_functiondef('public.clinic_reception_follow_up(uuid,text,jsonb)'::regprocedure) d")).rows[0].d;
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 // 4..14 days only «بتعليمات الطبيب»; 15 never; 1..3 as before
 await as(3);await assert.rejects(()=>fu('extend_request',{follow_up_id:F.id,days:7,reason:'الدكتور طلب'}),/بتعليمات الطبيب/);
 await assert.rejects(()=>fu('extend_request',{follow_up_id:F.id,days:15,reason:'الدكتور طلب',doctor_instruction:true}),/14 يوم/);
 const ex=await fu('extend_request',{follow_up_id:F.id,days:14,reason:'تعليمات د. أحمد: أسبوعين كمان',doctor_instruction:true});assert.equal(ex.status,'pending');assert.equal(ex.doctor_instruction,true);assert.equal(ex.days,14);
 await assert.rejects(()=>fu('extend_review',{id:ex.id,approve:true}),/حد تاني|الحسابات/);
 await as(1);let lst=await fu('extensions');assert.equal(lst.items[0].doctor_instruction,true);await fu('extend_review',{id:ex.id,approve:true});
 await as(3);F=(await fu('sources',{patient_id:A})).follow_ups[0];
 assert.equal(F.valid_until,new Date(Date.parse(date)+28*86400000).toISOString().slice(0,10),'14 + 14 days');
 // the table itself refuses > 3 days without the flag
 await db.exec('reset role');await assert.rejects(()=>db.query("insert into clinic_reception.follow_up_extensions(follow_up_id,days,reason,requested_by) values($1,5,'سبب طويل',$2)",[F.id,id(3)]),/check/i);await db.exec('rollback');
 // a normal 2-day request still works (another follow-up)
 await as(1);const ap1=(await cmd('book',{patient_id:B,provider_id:provider,service_id:S('KSF'),starts_at:at()})).id;const v1=await visitOf(ap1);await cmd('execute',{id:(await orderOf(v1)).id});
 await as(3);const G=(await fu('sources',{patient_id:B})).follow_ups[0];const ex2=await fu('extend_request',{follow_up_id:G.id,days:2,reason:'الدكتور كان مسافر'});assert.equal(ex2.doctor_instruction,false);
 // previous services: service + date + doctor ONLY, newest first, as a reception member
 const pv=await rpc('clinic_reception_previous_services',{p_workspace:w,p_patient:A});
 assert(pv.length>=1);assert.deepEqual(Object.keys(pv[0]).sort(),['date','doctor','service']);assert.equal(pv[0].service,'كشف أسنان');assert.equal(pv[0].date,date);assert.ok(pv[0].doctor);
 assert.deepEqual(await rpc('clinic_reception_previous_services',{p_workspace:w,p_patient:randomUUID()}),[]);
 // rollback refused while a > 3 day extension exists; exact otherwise
 await db.exec('reset role');const R=fs.readFileSync('supabase/rollbacks/20261213970000_consult_window_doctor_extension.rollback.sql','utf8');
 await assert.rejects(()=>db.exec(R),/أكتر من 3 أيام/);await db.exec('rollback');
 await db.query("delete from clinic_reception.follow_up_extensions where days>3");await db.exec(R);
 assert.equal((await db.query("select pg_get_functiondef('public.clinic_reception_follow_up(uuid,text,jsonb)'::regprocedure) d")).rows[0].d,before,'exact body back');
 assert.equal((await db.query("select to_regprocedure('public.clinic_reception_previous_services(uuid,uuid)') p")).rows[0].p,null);
 console.log('PASS consult window: 14-day rule (data), +14 days only «بتعليمات الطبيب» approved by another person, 1..3 unchanged, previous services = service/date/doctor only, exact rollback');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
