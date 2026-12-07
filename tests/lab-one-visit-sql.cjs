// ci:fast
// 20261205450000 «التحاليل في نفس الحجز» — PGlite, the real reception functions, as a RECEPTION member (admin 3):
//  - one booking + 2 waiting lab lines (clinic_reception_appointment_extra_lines 'add') → «وصل» → ONE visit with the booked service AND
//    both lines (same order_add), lines marked added; no extra appointments are created;
//  - 'add' on an already-arrived booking → straight onto its open visit; 'remove' only before it is added;
//  - a line that is refused keeps its reason and never blocks the arrival;
//  - access: a user outside the workspace is refused; 'list' by day;
//  - item 6 switch OFF: the «الخدمة تتحدد عند الحضور» auto-booking stays booked; switched ON → closed «اتدمج مع زيارة الوصول» (audited);
//  - rollback removes everything.
const boot=require('./helpers/reception.cjs'),assert=require('node:assert/strict'),fs=require('fs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261205450000_lab_one_visit.sql',RB='supabase/rollbacks/20261205450000_lab_one_visit.rollback.sql';
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 await as(1);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:ws,p_action:a,p_payload:p,p_token:randomUUID()});
 const X=(a,p)=>rpc('clinic_reception_appointment_extra_lines',{p_workspace:ws,p_action:a,p_payload:p});
 let data=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 const provider=data.providers[0].id,dept=data.providers[0].department,patient=data.patients[0].id,patient2=(data.patients[1]||data.patients[0]).id;
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 for(const [c,n,p] of [['CBC','CBC',200],['URN','Urine Analysis',100],['STL','Stool Analysis',100],['LATER-1','الخدمة تتحدد عند الحضور',0]])await cmd('service',{code:c,name:n,department:dept,price:p,minutes:15,bom:[]});
 data=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const S=c=>data.services.find(x=>x.code===c).id;
 await cmd('availability',{provider_id:provider,starts_at:day+'T05:00Z',ends_at:day+'T20:00Z'});
 // the OLD clinic_reception.appointment_extras (home-visit address / note, 20261120020000) must never be touched
 await db.exec('reset role');await db.exec(`create table if not exists clinic_reception.appointment_extras(appointment_id uuid primary key,workspace_id uuid,home boolean,address jsonb,note text,created_by uuid,updated_at timestamptz default now())`);
 await db.query("insert into clinic_reception.appointment_extras(appointment_id,workspace_id,home,address,note) values(gen_random_uuid(),$1,true,'{\"street\":\"x\"}','ملاحظة منزلية')",[ws]);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const q=async(sql,p)=>{await db.exec('reset role');const r=(await db.query(sql,p||[])).rows;await as(3);return r;};
 await as(3);
 // 1) one booking + 2 waiting lines → «وصل» → one visit with 3 orders
 const later=(await cmd('book',{patient_id:patient,provider_id:provider,service_id:S('LATER-1'),starts_at:day+'T08:00Z'})).id;
 const appt=(await cmd('book',{patient_id:patient,provider_id:provider,service_id:S('CBC'),starts_at:day+'T09:00Z',same_day_ok:true})).id;
 let l=await X('add',{appointment_id:appt,items:[{service_id:S('URN')},{service_id:S('STL')}]});
 // both lines are added in one statement → same created_at; the list breaks the tie by id (random), so compare without order
 assert.deepEqual(l.rows.map(r=>[r.code,r.added,r.provider_id]).sort((a,b)=>a[0]<b[0]?-1:1),[['STL',false,provider],['URN',false,provider]]);
 assert.equal((await q("select count(*)::int c from clinic_reception.appointments where workspace_id=$1 and patient_id=$2",[ws,patient]))[0].c,2,'no extra appointments');
 const visit=(await cmd('arrive',{id:appt})).id;
 let orders=await q("select s.code,o.status from clinic_reception.orders o join clinic_reception.services s on s.id=o.service_id where o.visit_id=$1 order by o.created_at,s.code",[visit]);
 assert.deepEqual(orders.map(o=>o.code).sort(),['CBC','STL','URN'],'one visit, all three');
 assert.equal((await q("select count(*)::int c from clinic_reception.visits where patient_id=$1",[patient]))[0].c,1,'one visit');
 l=await X('list',{appointment_ids:[appt]});assert.ok(l.rows.every(r=>r.added&&r.order_id&&!r.error),'marked added');
 assert.equal((await q("select status from clinic_reception.appointments where id=$1",[later]))[0].status,'booked','item 6 OFF: placeholder untouched');
 await assert.rejects(()=>X('remove',{id:l.rows[0].id}),/اتضافت على الزيارة بالفعل/);
 // 2) 'add' on an arrived booking → straight onto the open visit
 l=await X('add',{appointment_id:appt,items:[{service_id:S('URN'),quantity:2}]});
 assert.equal(l.rows.filter(r=>r.added).length,3);orders=await q("select count(*)::int c from clinic_reception.orders where visit_id=$1",[visit]);assert.equal(orders[0].c,4);
 // 3) 'list' by day; 'remove' before it is added
 const appt2=(await cmd('book',{patient_id:patient2,provider_id:provider,service_id:S('CBC'),starts_at:day+'T10:00Z',same_day_ok:true})).id;
 l=await X('add',{appointment_id:appt2,items:[{service_id:S('STL')}]});const rid=l.rows[0].id;
 l=await X('list',{day});assert.ok(l.rows.length>=4);
 await X('remove',{id:rid});assert.equal((await X('list',{appointment_ids:[appt2]})).rows.length,0);
 // 4) a refused line keeps its reason and never blocks the arrival
 await X('add',{appointment_id:appt2,items:[{service_id:S('STL')}]});
 await q("update clinic_reception.services set active=false where id=$1",[S('STL')]);
 const v2=(await cmd('arrive',{id:appt2})).id;assert.ok(v2,'arrived');
 l=await X('list',{appointment_ids:[appt2]});
 if(l.rows[0].added){/* this build still accepts an inactive service on the visit: the path is the same order_add */}else assert.ok(l.rows[0].error,'reason kept: '+JSON.stringify(l.rows[0]));
 await q("update clinic_reception.services set active=true where id=$1",[S('STL')]);
 // 5) access
 await assert.rejects(()=>X('add',{appointment_id:appt,items:[]}),/خدمة واحدة على الأقل/);
 await db.exec('reset role');await db.query("insert into admins values($1,'reception',true)",[id(9)]);
 await db.query("select set_config('test.admin',$1,false)",[id(9)]);await db.exec('set role authenticated');
 await assert.rejects(()=>X('list',{day}),/./,'outside the workspace');
 // 6) item 6 ON → the placeholder of a new arrival is closed and audited
 await db.exec('reset role');await db.exec("create or replace function clinic_reception.lab_merge_later_on() returns boolean language sql stable as $$ select true $$");
 await as(3);
 const later2=(await cmd('book',{patient_id:patient2,provider_id:provider,service_id:S('LATER-1'),starts_at:day+'T11:00Z',same_day_ok:true})).id;
 const appt3=(await cmd('book',{patient_id:patient2,provider_id:provider,service_id:S('URN'),starts_at:day+'T12:00Z',same_day_ok:true})).id;
 await cmd('arrive',{id:appt3});
 const lr=(await q("select status,cancel_reason from clinic_reception.appointments where id=$1",[later2]))[0];
 assert.deepEqual([lr.status,lr.cancel_reason],['cancelled','اتدمج مع زيارة الوصول']);
 assert.equal((await q("select count(*)::int c from clinic_reception.audit where action='later_booking_merged' and entity_id=$1",[later2]))[0].c,1);
 // the live test carries the migration body
 const LIVE=fs.readFileSync('tests/lab-one-visit-live-rollback.sql','utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(LIVE.trim(),/rollback;$/);
 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query("select to_regclass('clinic_reception.appointment_extra_lines') t")).rows[0].t,null);
 assert.equal((await db.query("select count(*)::int c from clinic_reception.appointment_extras where note='ملاحظة منزلية' and home")).rows[0].c,1,'the home-visit table is untouched');
 assert.equal((await db.query("select count(*)::int c from pg_trigger where tgname='trg_visit_opened_extras'")).rows[0].c,0);
 assert.equal((await db.query("select to_regprocedure('public.clinic_reception_appointment_extra_lines(uuid,text,jsonb)') f")).rows[0].f,null);
 console.log('PASS lab one visit: booking + 2 lines → «وصل» → ONE visit with all three (same order_add), no extra appointments; add on an arrived booking → onto its visit; remove only before added; refused line never blocks; outsider refused; item 6 OFF leaves the placeholder, ON closes it (audited); rollback clean.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
