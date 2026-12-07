// ci:fast
// «عدد الجلسات» في حجز الباقة (owner 2026-12-07 «نفّذ عدد الجلسات في الباقة»; mig 20261207720000). PGlite, reception + packages + the booking
// length layer (booking_minutes). A 12-visit × 1-session package (the live shape):
//   N=1 = today (unchanged); N=2 → ONE appointment, length × 2, package_visits = [first, next free], no duplicate question;
//   arrive → 2 package orders; «تنفيذ» on each → 2 sessions used, the doctor's share on EACH; cancel → both visits free again;
//   a visit inside another booking's package_visits counts as taken; fewer sessions left than N → «الرصيد مش كفاية: باقي X جلسة»;
//   N outside 1–3 refused; reschedule keeps N (or takes a new one); rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261207720000_package_session_count.sql',RB='supabase/rollbacks/20261207720000_package_session_count.rollback.sql';
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_confirm_duration']);
 const w=await rpc('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(Date.now()+86400000));
 const ago=n=>new Date(Date.parse(date)-n*86400000).toISOString().slice(0,10);
 const cmd=(a,p,t=randomUUID())=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t}),snap=()=>rpc('clinic_reception_snapshot',{p_workspace:w,p_from:date,p_to:date});
 const q=async(sql,a,who=1)=>{await db.exec('reset role');const r=(await db.query(sql,a)).rows;await as(who);return r;};
 let s=await snap();const patient=s.patients[0].id,provider=s.providers[0].id,dept=s.providers[0].department;
 await cmd('member',{admin_id:id(2),capabilities:['view','manage','review','warehouse','execute','collect','book']});
 const svc=(await cmd('service',{code:'PT1',name:'جلسة علاج طبيعي تجربة',department:dept,price:350,minutes:30,bom:[]})).id;
 // from:ago(2): «date» is tomorrow in Cairo, and «تنفيذ» checks the agreement against the database's current_date (UTC
 // here). Between 22:00 and 24:00 UTC, ago(1) is still tomorrow in UTC and the agreement did not cover today yet (CI red
 // at 22:05 UTC on 2026-12-07: «يلزم عقد أتعاب معتمد للخدمة المنفذة»).
 const ag=(await cmd('agreement',{provider_id:provider,service_code:'PT1',rate:40,deduct_material_cost:false,from:ago(2),to:'2030-01-01',reference:'PT-AG'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:provider,starts_at:date+'T04:00:00Z',ends_at:date+'T21:00:00Z'});
 const T=(await cmd('template',{code:'PT12',name:'باقة علاج طبيعي 12 جلسة',price:'4200',visits:12,validity_days:120,terms:'تجربة',lines:[...Array(12)].map((_,i)=>({visit_no:i+1,service_id:svc,quantity:'1'}))})).id;
 const P=(await cmd('package_sell',{patient_id:patient,template_id:T})).id;
 // live: the base booking length comes from booking_minutes (20261017051044's patch of workspace_command) — the same patch here
 await db.exec('reset role');await db.exec(`do $x$ declare def text := pg_get_functiondef('clinic_reception.workspace_command(uuid,text,jsonb,uuid)'::regprocedure); p text; begin
   p := replace(def, 'e:=t+make_interval(mins=>s.minutes);', 'e:=t+make_interval(mins=>clinic_reception.booking_minutes(p_workspace,p_payload));'); if p <> def then execute p; end if; end $x$;`);
 const M=fs.readFileSync(MIG,'utf8');await db.exec('reset role');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});await as(1);
 const book=(h,extra={})=>cmd('book',{patient_id:patient,provider_id:provider,service_id:svc,starts_at:date+'T'+h+':00Z',package_id:P,same_day_ok:true,...extra});
 const appt=async i=>(await q('select * from clinic_reception.appointments where id=$1',[i]))[0];
 const mins=a=>(Date.parse(a.ends_at)-Date.parse(a.starts_at))/60000;

 // N=1: today's booking, unchanged
 const a1=(await book('06:00',{package_visit_no:1})).id;let A=await appt(a1);assert.deepEqual([A.package_visit_no,A.package_visits,mins(A)],[1,null,30],'N=1 unchanged');
 // N outside 1–3
 await assert.rejects(()=>book('07:00',{package_visit_no:2,package_sessions:4}),/عدد الجلسات من 1 لـ 3/);
 // N=2: one booking, 60 minutes, visits [2,3]
 const a2=(await book('07:00',{package_visit_no:2,package_sessions:2})).id;A=await appt(a2);
 assert.deepEqual([A.package_visit_no,A.package_visits,mins(A)],[2,[2,3],60],'two sessions in one booking');
 // visit 3 is taken inside a2's package_visits
 await assert.rejects(()=>book('09:00',{package_visit_no:3}),/زيارة الباكج محجوزة بالفعل/);
 // the next N=2 skips the taken visits → [4,5]
 const a3=(await book('09:00',{package_visit_no:4,package_sessions:2})).id;assert.deepEqual((await appt(a3)).package_visits,[4,5]);
 // arrive → 2 package orders; execute each → 2 sessions used, the doctor's share on each
 await cmd('arrive',{id:a2});const visit=(await q('select id from clinic_reception.visits where appointment_id=$1',[a2]))[0];
 const os=(await q('select o.*,e.visit_no from clinic_reception.orders o join clinic_reception.entitlements e on e.id=o.entitlement_id where o.visit_id=$1 order by e.visit_no',[visit.id]));
 assert.deepEqual(os.map(o=>o.visit_no),[2,3],'one order per visit');assert(os.every(o=>+o.quantity===1),'one session each');
 await as(2);for(const o of os)await cmd('execute',{id:o.id});await as(1);
 const used=await q('select visit_no,used from clinic_reception.entitlements where package_id=$1 and visit_no in (2,3) order by visit_no',[P]);assert.deepEqual(used.map(u=>+u.used),[1,1],'2 sessions used');
 const fees=await q("select o.doctor_fee from clinic_reception.orders o where o.visit_id=$1 order by o.id",[visit.id]);assert.equal(fees.length,2);assert(fees.every(f=>+f.doctor_fee>0),'doctor share on each session');
 // cancel a3 → visits 4 and 5 free again
 await cmd('cancel',{id:a3,reason:'المريضة اعتذرت'});
 assert.deepEqual((await appt((await book('11:00',{package_visit_no:4,package_sessions:2})).id)).package_visits,[4,5],'freed by the cancel');
 // balance: block everything but one session, then N=2 is refused with what is left
 await q("update clinic_reception.entitlements set used=quantity where package_id=$1 and visit_no between 6 and 11",[P]);
 await assert.rejects(()=>book('13:00',{package_visit_no:12,package_sessions:2}),/الرصيد مش كفاية: باقي 1 جلسة/);
 assert.equal((await book('13:00',{package_visit_no:12})).id.length,36,'the last single session still books');
 // reschedule keeps N (and the length); a new N can be given
 const a5=(await q("select id from clinic_reception.appointments where package_visits=array[4,5] and status='booked'"))[0].id;
 await cmd('reschedule',{id:a5,patient_id:patient,provider_id:provider,service_id:svc,starts_at:date+'T15:00:00Z',package_id:P,package_visit_no:4});
 A=await appt(a5);assert.deepEqual([A.package_visits,mins(A)],[[4,5],60],'reschedule keeps the 2 sessions');
 await cmd('reschedule',{id:a5,patient_id:patient,provider_id:provider,service_id:svc,starts_at:date+'T16:00:00Z',package_id:P,package_visit_no:4,package_sessions:1});
 A=await appt(a5);assert.deepEqual([A.package_visits,mins(A)],[null,30],'back to one session');
 // a booking without a package is untouched by the new field
 const plain=(await cmd('book',{patient_id:patient,provider_id:provider,service_id:svc,starts_at:date+'T18:00:00Z',same_day_ok:true,confirm_duplicate:true})).id;assert.equal((await appt(plain)).package_visits,null);

 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await q(`select count(*) n from information_schema.columns where table_schema='clinic_reception' and table_name='appointments' and column_name='package_visits'`))[0].n,0);
 assert.equal((await q(`select to_regprocedure('clinic_reception.command_before_package_sessions(uuid,text,jsonb,uuid)') r`))[0].r,null);
 assert((await book('19:00',{package_visit_no:6}).catch(e=>({err:e.message}))),'the command still answers after the rollback');
 console.log('PASS package session count (mig 20261207720000): N=1 unchanged, N=2 one booking ×2 length with visits [first,next free], taken visits skipped / refused, arrive → one order per visit, execute → 2 sessions used + doctor share on each, cancel frees both, short balance refused with what is left, reschedule keeps / changes N, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
