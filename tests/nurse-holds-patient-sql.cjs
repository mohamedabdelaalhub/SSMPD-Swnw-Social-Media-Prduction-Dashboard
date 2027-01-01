// ci:fast
// 20261231990000 (owner 2027-01-01): one nurse per patient. take → out of the other nurses' list, refusals, return, move, the ends (saved / 15 minutes /
// punched out / visit ended), the old open page, the supplies step, the log, rollback letter for letter.
// CI: PGlite with the untouched bodies of the two patched functions and a small stand-in for the layer under them.
// HOLD_LAB=<database> HOLD_PG=<host> HOLD_PORT=<port>: the same scenario on a full copy of the schema through role authenticated, with one real connection per
// person, and the two-connections race (needs the «pg» module, five arrived patients, and the accounts nurse / nurse2 / hn / gm / dr1 @invalid.test).
const assert=require('node:assert/strict'),{make,def,mig,rollback,id,WS,N1,N2}=require('./helpers/patient-safety-db.cjs');
const M='nurse_holds_patient',F1='public.nursing_before_doctor_scope(uuid,text,jsonb)',F2='public.clinic_reception_performer(uuid,text,jsonb)',GOT='استلام المريض',LAB=process.env.HOLD_LAB;
const HN=id(13),GM=id(14),DR=id(15);
async function small(){const {db,as,val,body}=await make(`set check_function_bodies=off; alter table public.admins add active boolean default true;
 insert into public.admins values('${HN}','رئيسة تمريض','hn@test','head_nursing'),('${GM}','مدير','gm@test','general_manager'),('${DR}','دكتور','dr@test','sono_doctor');
 create table clinic_reception.providers(id uuid primary key,department text); insert into clinic_reception.providers values('${id(21)}','general'),('${id(22)}','dental');
 create table clinic_reception.queue_entries(appointment_id uuid,status text); create table clinic_reception.visits(id uuid primary key,appointment_id uuid,workspace_id uuid,status text default 'open');
 create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text default 'ordered',snapshot jsonb); create table clinic_reception.order_done(order_id uuid,replayed_at timestamptz);
 create table clinic_reception.visit_triage(appointment_id uuid primary key,nurse_id uuid,status text);
 create table clinic_reception.nursing_prep(appointment_id uuid,item text,done_by uuid,done_at timestamptz default now(),primary key(appointment_id,item));
 create table t_presence(admin uuid primary key,j jsonb); insert into t_presence select a.id,'{"state":"present"}' from public.admins a;
 create function clinic_reception.access(uuid,text) returns uuid language plpgsql as $$begin if public.my_admin_id() is null then raise exception 'no access' using errcode='42501'; end if; return public.my_admin_id(); end$$;
 create function clinic_reception.is_nurse(u uuid) returns boolean language sql as $$select exists(select 1 from public.admins where id=u and role in('nursing','head_nursing'))$$;
 create function clinic_reception.is_doctor_assistant(uuid) returns boolean language sql as $$select false$$;
 create function clinic_reception.today() returns date language sql as $$select current_date$$;
 create function clinic_reception.can_see_cost() returns boolean language sql as $$select true$$;
 create function clinic_reception.nurse_presence(u uuid,date) returns jsonb language sql as $$select j from t_presence where admin=u$$;
 create function clinic_reception.nurse_section(uuid) returns text language sql as $$select 'general'$$;
 create function clinic_reception.appointment_section(u uuid) returns text language sql as $$select department from clinic_reception.providers where id=u$$;
 create function clinic_reception.performer_dept_ok(s jsonb,d text) returns boolean language sql as $$select s ? d$$;
 create function public.nursing_before_cost(w uuid,k text,p jsonb) returns jsonb language plpgsql as $$declare a uuid:=(p->>'appointment_id')::uuid; begin
  if k='day' then return jsonb_build_object('appointments',(select jsonb_agg(jsonb_build_object('id',a2.id,'section',clinic_reception.appointment_section(a2.provider_id),'patient_name',pt.name,'file_no',pt.file_no,'archive_patient_id',pt.patient_id,
    'triage',coalesce((select status from clinic_reception.visit_triage where appointment_id=a2.id),'none'),'prep',coalesce((select jsonb_agg(item) from clinic_reception.nursing_prep where appointment_id=a2.id),'[]')) order by a2.id)
    from clinic_reception.appointments a2 join clinic_reception.patients pt on pt.id=a2.patient_id where a2.status<>'cancelled'));
  elsif k='prep_set' then if coalesce((p->>'done')::boolean,true) then insert into clinic_reception.nursing_prep values(a,p->>'item',public.my_admin_id()) on conflict(appointment_id,item) do update set done_by=public.my_admin_id();
    else delete from clinic_reception.nursing_prep where appointment_id=a and item=p->>'item'; end if; return '{"ok":true}';
  elsif k='triage_save' then insert into clinic_reception.visit_triage values(a,public.my_admin_id(),p->>'status') on conflict(appointment_id) do update set status=excluded.status,nurse_id=excluded.nurse_id; return jsonb_build_object('ok',true,'status',p->>'status');
  elsif k='triage_get' then return jsonb_build_object('triage',(select to_jsonb(t) from clinic_reception.visit_triage t where appointment_id=a)); end if; raise exception 'إجراء غير معروف'; end$$;
 ${def('nursing_before_doctor_scope','clinic_reception_nursing','clinic_reception_performer')}
 insert into clinic_reception.patients select ('00000000-0000-4000-8000-0000000005'||lpad(n::text,2,'0'))::uuid,'${WS}',('00000000-0000-4000-8000-0000000006'||lpad(n::text,2,'0'))::uuid,'أمنية تجربة '||n,'TEST-'||(700+n) from generate_series(1,5) n;
 insert into clinic_reception.appointments(id,workspace_id,patient_id,provider_id,status) select ('00000000-0000-4000-8000-0000000007'||lpad(n::text,2,'0'))::uuid,'${WS}',('00000000-0000-4000-8000-0000000005'||lpad(n::text,2,'0'))::uuid,'${id(21)}','arrived' from generate_series(1,5) n;
 insert into clinic_reception.queue_entries select a.id,'waiting' from clinic_reception.appointments a;`);
 const who={nurse:N1,nurse2:N2,hn:HN,gm:GM,dr1:DR},q=async(s,a)=>(await db.query(s,a)).rows;
 const before=[await body(F1),await body(F2)];await db.exec(mig(M));await assert.rejects(()=>db.exec(mig(M)),/تم تطبيق/);await db.exec('rollback');
 const call=async(w,k,p)=>{await as(who[w]);return val('select public.clinic_reception_nursing($1,$2,$3::jsonb)',[WS,k,JSON.stringify(p||{})]);};
 return {q,call,who,name:'أمنية تجربة ٣',file:'test-703',punchOut:async w=>{await q(`update t_presence set j=jsonb_build_object('state','out','last_out',clock_timestamp()) where admin=$1`,[who[w]]);},punchIn:w=>q(`update t_presence set j='{"state":"present"}' where admin=$1`,[who[w]]),
  supplies:async a=>{const v=id(801),o1=id(811),o2=id(812);await q(`insert into clinic_reception.visits values($1,$2,$3)`,[v,a,WS]);await q(`insert into clinic_reception.orders values($1,$3,'ordered','{"department":"g"}'),($2,$3,'ordered','{"department":"x"}')`,[o1,o2,v]);
   const done=async(w,o)=>{await as(who[w]);await q(`insert into clinic_reception.order_done values($1,null)`,[o]);await q(`select clinic_reception.nursing_hold_supplies($1,'["g"]')`,[v]);};return {mine:w=>done(w,o1),rest:w=>done(w,o2)};},
  end:async()=>{await db.exec(rollback(M));assert.deepEqual([await body(F1),await body(F2)],before,'rollback letter for letter');assert.equal(await val(`select to_regclass('clinic_reception.nursing_holds')`),null);await db.exec(mig(M));await db.close();}};}
async function lab(){const {Client}=require('pg'),open=async()=>{const c=new Client({host:process.env.HOLD_PG||'127.0.0.1',port:+(process.env.HOLD_PORT||5432),user:'postgres',database:LAB});await c.connect();return c;},root=await open(),q=async(s,a)=>(await root.query(s,a)).rows;
 const who={},uid={},con={},W=(await q(`select id from clinic_reception.workspaces where mode='live' limit 1`))[0].id;for(const w of ['nurse','nurse2','hn','gm','dr1']){const r=(await q('select id,user_id from public.admins where email=$1',[w+'@invalid.test']))[0];who[w]=r.id;uid[w]=r.user_id;con[w]=await open();}
 const call=async(w,k,p,wait=0)=>{const c=con[w];await c.query('begin');try{await c.query(`select set_config('request.jwt.claims',$1,true),set_config('request.jwt.claim.sub',$2,true),set_config('request.jwt.claim.role','authenticated',true)`,[JSON.stringify({sub:uid[w],role:'authenticated'}),uid[w]]);await c.query('set local role authenticated');
  const r=(await c.query('select public.clinic_reception_nursing($1,$2,$3::jsonb) r',[W,k,JSON.stringify(p||{})])).rows[0].r;if(wait)await new Promise(z=>setTimeout(z,wait));await c.query('commit');return r;}catch(e){await c.query('rollback');throw e;}};
 const P=(await call('hn','day')).appointments,t=P[2],dev=async(w,k)=>q(`insert into clinic_people.device_punches(device_id,device_user_id,ts,punch) select m.device_id,m.device_user_id,clock_timestamp(),$2 from clinic_people.device_user_map m join clinic_people.people p on p.id=m.person_id where p.admin_id=$1`,[who[w],k]);
 return {q,call,who,race:true,name:t.patient_name.replace(/[أإآ]/g,'ا').slice(0,9),file:t.file_no.toLowerCase(),punchOut:w=>dev(w,1),punchIn:w=>dev(w,0),end:async()=>{for(const c of [root,...Object.values(con)])await c.end();}};}
(async()=>{const X=LAB?await lab():await small(),{q,call,who}=X,held=a=>q('select nurse_id,stage from clinic_reception.nursing_holds where appointment_id=$1',[a]).then(r=>r[0]&&r[0].nurse_id),no=/زميلك/;
 const log=a=>q('select action,nurse_id,to_nurse_id,actor_id from clinic_reception.nursing_hold_log where appointment_id=$1 order by id',[a]).then(r=>r.map(x=>x.action).join());
 const day=w=>call(w,'day'),ids=d=>d.appointments.map(a=>a.id),row=(d,a)=>d.appointments.find(x=>x.id===a),age=(a,m)=>q(`update clinic_reception.nursing_holds set touched_at=clock_timestamp()-make_interval(mins=>$2) where appointment_id=$1`,[a,m]),refused=p=>assert.rejects(p,e=>no.test(e.message)&&e.hint==='nursing_hold');
 const all=ids(await day('hn')),[A,B,C,D,E]=all,S=(a,status='recorded')=>({appointment_id:a,status,bp_sys:120,bp_dia:80,vital_states:{bp:'measured'}}),G=(a,done=true)=>({appointment_id:a,item:GOT,done});assert(all.length>=5);assert.deepEqual(ids(await day('nurse2')),all,'everybody sees all the waiting patients');

 // take: the holder keeps him, the colleague loses him (the server leaves him out), and sees a number only
 assert.equal((await call('nurse','hold_take',{appointment_id:A})).held,true);let d1=await day('nurse'),d2=await day('nurse2');const sec=row(d1,A).section;
 assert.deepEqual(row(d1,A).held,{mine:true,stage:'check'});assert(!ids(d2).includes(A));assert.equal(d2.appointments.length,all.length-1);assert.deepEqual(d2.with_others,{[sec]:1});assert(!JSON.stringify(d2).includes(row(d1,A).patient_name),'the name is not sent at all');assert.deepEqual(d1.with_others,{});
 // refusals: take, every prep mark, draft and final save; the holder takes again freely; the doctor reads
 await refused(call('nurse2','hold_take',{appointment_id:A}));await refused(call('nurse2','prep_set',G(A)));await refused(call('nurse2','prep_set',{appointment_id:A,item:'ملف المريض مفتوح',done:true}));await refused(call('nurse2','triage_save',S(A,'draft')));await refused(call('nurse2','triage_save',S(A)));await refused(call('nurse2','hold_return',{appointment_id:A}));
 await assert.rejects(call('nurse2','hold_move',{appointment_id:A,to:who.nurse2}),/لرئيس التمريض/);assert.equal((await call('nurse','hold_take',{appointment_id:A})).held,true);assert.equal(await log(A),'take');assert.equal((await call('dr1','triage_get',{appointment_id:A})).triage,null);
 // search: by part of the name, by file number, by appointment; nothing for a free patient, one letter, or the holder
 await call('nurse','hold_take',{appointment_id:C});for(const p of [{q:X.name},{q:X.file},{appointment_id:C}])assert.equal((await call('nurse2','hold_find',p)).found.length,1,JSON.stringify(p));for(const p of [{q:X.name.slice(0,1)},{q:''},{appointment_id:B},{}])assert.equal((await call('nurse2','hold_find',p)).found.length,0);assert.equal((await call('nurse','hold_find',{q:X.file})).found.length,0);
 // return: back in every list, from the first step; a draft stays
 await call('nurse','prep_set',G(C));await call('nurse','hold_return',{appointment_id:C});d2=await day('nurse2');assert(!row(d2,C).prep.includes(GOT)&&!row(d2,C).held);assert.equal(await log(C),'take,return');
 await call('nurse','triage_save',S(A,'draft'));assert.equal(await held(A),who.nurse,'a draft keeps him');await call('nurse','hold_return',{appointment_id:A});assert.equal(row(await day('nurse2'),A).triage,'draft');
 // the colleague completes the draft; the save ends it and everybody sees him again for step 3
 await call('nurse2','hold_take',{appointment_id:A});await refused(call('nurse','triage_save',S(A)));await call('nurse2','triage_save',S(A));assert.equal(await held(A),undefined);assert.equal(row(await day('nurse'),A).triage,'recorded');assert.equal(await log(A),'take,return,take,saved');

 // 15 minutes: computed on read; the late save is accepted when nobody took him, refused when somebody did
 await call('nurse','prep_set',G(B));await age(B,14);assert(!ids(await day('nurse2')).includes(B));await age(B,16);d2=await day('nurse2');assert(row(d2,B)&&!row(d2,B).held&&!row(d2,B).prep.includes(GOT),'free again, from the first step');assert.equal(row(await day('nurse'),B).held,undefined);
 assert.equal((await call('nurse','triage_save',S(B,'draft'))).status,'draft');assert.equal(await held(B),who.nurse);await age(B,16);await call('nurse2','hold_take',{appointment_id:B});await refused(call('nurse','triage_save',S(B)));assert.equal(await log(B),'take,expire,take,expire,take');
 assert(new Date((await q(`select at from clinic_reception.nursing_hold_log where appointment_id=$1 and action='expire' order by id limit 1`,[B]))[0].at)<new Date(),'an end by time has its own time');
 await age(B,14);await call('nurse2','triage_save',S(B,'draft'));await age(B,14);assert.equal(await held(B),who.nurse2);
 // she punched out after her last touch → free; a take after the punch counts again
 await X.punchOut('nurse2');assert(!row(await day('nurse'),B).held);assert.equal((await call('nurse','hold_take',{appointment_id:B})).held,true);assert.match(await log(B),/clocked_out,take$/);await call('nurse2','hold_take',{appointment_id:C});assert(!ids(await day('nurse')).includes(C));await call('nurse2','hold_return',{appointment_id:C});await X.punchIn('nurse2');

 // an old page: «تأكيد الاستلام» alone takes, «إلغاء الاستلام» returns, a draft with no take takes
 await call('nurse2','prep_set',G(D));assert.equal(await held(D),who.nurse2);await refused(call('nurse','prep_set',G(D)));await call('nurse2','prep_set',G(D,false));assert.equal(await held(D),undefined);await call('nurse2','prep_set',{appointment_id:D,item:'ملف المريض مفتوح',done:true});assert.equal(await held(D),undefined,'another prep mark is not a take');
 await call('nurse','triage_save',S(D,'draft'));assert.equal(await held(D),who.nurse);

 // head nursing and the managers: all rows with the holder's name, read, return, move to a present nurse; recording needs the patient first
 for(const w of ['hn','gm']){const d=await day(w);assert.deepEqual(ids(d),all);assert.equal(row(d,D).held.nurse_id,who.nurse);assert(row(d,D).held.by);assert.equal(row(d,D).held.mine,false);assert.deepEqual(d.with_others,{});}
 const t=await call('hn','hold_take',{appointment_id:D});assert.equal(t.held,false);assert(t.by);await refused(call('hn','triage_save',S(D)));await refused(call('gm','triage_save',S(D)));assert.equal((await call('gm','hold_take',{appointment_id:E})).held,false,'a manager who looks does not take');assert.equal(await held(E),undefined);
 await X.punchOut('nurse2');await assert.rejects(call('hn','hold_move',{appointment_id:D,to:who.nurse2}),/غير حاضر/);await X.punchIn('nurse2');await assert.rejects(call('hn','hold_move',{appointment_id:D,to:who.dr1}),/اختر ممرض/);
 await call('hn','hold_move',{appointment_id:D,to:who.nurse2});assert(!ids(await day('nurse')).includes(D));assert.equal(row(await day('nurse2'),D).held.mine,true);await refused(call('nurse','triage_save',S(D)));await call('gm','hold_return',{appointment_id:D});assert(ids(await day('nurse')).includes(D));
 const mv=(await q(`select nurse_id,to_nurse_id,actor_id from clinic_reception.nursing_hold_log where appointment_id=$1 and action='move'`,[D]))[0];assert.deepEqual(mv,{nurse_id:who.nurse,to_nurse_id:who.nurse2,actor_id:who.hn});assert.match(await log(D),/take,move,return$/);
 // the visit ends: no hold counts, a take of an ended visit holds nothing
 if(!LAB){await call('nurse','hold_take',{appointment_id:E});await q(`update clinic_reception.appointments set status='completed' where id=$1`,[E]);assert(ids(await day('nurse2')).includes(E));assert.equal((await call('nurse2','hold_take',{appointment_id:E})).held,false);assert.match(await log(E),/take,visit_ended$/);
  // step 3: held until nothing is left for her sections; another person's save ends it only when nothing at all is left
  const s=await X.supplies(A);await call('nurse','hold_take',{appointment_id:A,stage:'supplies'});assert.equal(row(await day('nurse'),A).held.stage,'supplies');await refused(call('nurse2','hold_take',{appointment_id:A,stage:'supplies'}));await s.rest('nurse2');assert.equal(await held(A),who.nurse);await s.mine('nurse');assert.equal(await held(A),undefined);
  // a general nurse keeps a dental patient she took: the received mark is hers (taken_by_general reads it)
  await q(`update clinic_reception.appointments set provider_id=$2 where id=$1`,[C,id(22)]);await call('nurse','hold_take',{appointment_id:C});assert.equal((await q('select done_by from clinic_reception.nursing_prep where appointment_id=$1 and item=$2',[C,GOT]))[0].done_by,who.nurse);}
 // nobody signed in, and no door around the public function
 assert.equal((await q(`select count(*)::int n from pg_proc p where p.pronamespace='clinic_reception'::regnamespace and p.proname ~ '^nursing_(hold|day_hold|with_hold)' and has_function_privilege('authenticated',p.oid,'execute')`))[0].n,0);
 assert.equal((await q(`select count(*)::int n from pg_class where relname in('nursing_holds','nursing_hold_log') and relrowsecurity and not has_table_privilege('authenticated',oid,'select')`))[0].n,2);

 if(X.race){let won={};const free=()=>call('gm','hold_return',{appointment_id:E}),two=async(a,b)=>{await free();const r=await Promise.allSettled([a(),b()]),ok=r.filter(x=>x.status==='fulfilled');assert.equal(ok.length,1,'one winner');const bad=r.find(x=>x.status==='rejected').reason;assert(no.test(bad.message)&&bad.hint==='nursing_hold',bad.message);const w=r[0].status==='fulfilled'?'nurse':'nurse2';won[w]=(won[w]||0)+1;assert.equal(await held(E),who[w]);};
  const T={appointment_id:E};for(let i=0;i<30;i++)await two(()=>call('nurse','hold_take',T),()=>call('nurse2','hold_take',T));
  await two(()=>call('nurse','hold_take',T,300),()=>call('nurse2','hold_take',T));await two(()=>call('nurse','hold_take',T),()=>call('nurse2','prep_set',G(E)));await two(()=>call('nurse','triage_save',S(E,'draft')),()=>call('nurse2','hold_take',T));
  await free();const r=await Promise.allSettled([call('nurse','triage_save',S(E),300),call('nurse2','triage_save',S(E))]);assert(r.every(x=>x.status==='fulfilled'),'two final saves with no hold: the second waits, then merges (20261231950000)');console.log('  race on two connections, winners:',won);}
 await X.end();console.log('PASS nurse holds patient: one winner, filtered list, refusals, return, draft, 15 minutes, clock-out, old page, head nursing, log'+(LAB?', full schema':', supplies, rollback'));
})().catch(e=>{console.error(e);process.exit(1);});
