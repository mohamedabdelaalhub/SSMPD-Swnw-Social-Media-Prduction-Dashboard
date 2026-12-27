// ci:fast
// 20261223330000: a booking follows its service to the new version (same code). PGlite on the REAL reception tables and commands. The old fault first (moving is
// refused); same price → follows when the version is written; another price or a package → keeps its version and the booked price, and can be moved; retries;
// arrival price; placeholder and stopped services untouched; a guard on one booking never stops the price update; extra services; rights; exact rollback.
const boot=require('./helpers/reception-bridge.cjs'),fs=require('fs'),assert=require('node:assert/strict'),R=f=>fs.readFileSync(f,'utf8'),N='20261223330000_booking_follows_service';
const MIG=R(`supabase/migrations/${N}.sql`),RB=R(`supabase/rollbacks/${N}.rollback.sql`),LIVE=R('tests/booking-follows-service-live-rollback.sql'),OPS=R('docs/ops/2026-12-24-bookings-on-old-service.sql'),part=(s,k)=>s.split(`-- >>> ${k} >>>\n`)[1].split(`\n-- <<< ${k} <<<`)[0];
assert.equal(part(LIVE,'body'),part(MIG,'body'));assert.equal(part(LIVE,'rollback'),part(RB,'rollback'));assert.match(LIVE.trim(),/rollback;$/);assert.match(OPS,/begin transaction read only;/);
(async()=>{const b=await boot(['reception_consultation_eligibility','reception_provider_service_scopes','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','reception_basic_services_readiness','reception_masa_links_fallback_booking','reception_booking_gap','reception_manual_overbook','reception_lab_units','reception_booking_qty_continuation_no_answer','reception_arrival_sessions','booking_service_later','booking_manual_time']);
const {db,as,call,owner,key,id}=b;try{await as(1);
 const ws=await call('clinic_reception_bootstrap'),cmd=(a,p,k=key())=>call('clinic_reception_command',[ws,a,p,k]),q=async(s,a)=>{const r=await owner(s,a);await as(1);return r;},one=async(s,a)=>Object.values((await q(s,a))[0])[0];
 const su=async(s,a)=>{await db.exec('reset role');const r=a?await db.query(s,a):await db.exec(s);await as(1);return r;};
 const tomorrow=new Date(Date.now()+864e5).toISOString().slice(0,10),T=h=>tomorrow+'T'+h+':00Z';
 const prov=(await cmd('provider',{name:'طبيب المتابعة',department:'جلدية',branch:'حدائق الأهرام'})).id;await cmd('availability',{provider_id:prov,starts_at:T('00:00'),ends_at:T('23:59')});
 const svc=(code,price,x={})=>cmd('service',{code,name:'خدمة '+code,department:'جلدية',price,minutes:30,bom:[],...x}).then(r=>r.id);
 let m=-40;const slot=()=>{m+=40;assert(m<1400);return T(String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0'));};
 const pat=(await cmd('patient',{name:'مريض تجربة',file_no:'BF-1',phone:'01000000000'})).id;
 const book=async s=>(await cmd('book',{patient_id:pat,provider_id:prov,service_id:s,starts_at:slot(),same_day_ok:true})).id;
 const at=a=>one('select service_id from clinic_reception.appointments where id=$1',[a]),kept=a=>one("select count(*)::int from clinic_reception.audit where action='booking_price_kept' and entity_id=$1",[a]);
 const move=async(a,x={},k)=>cmd('reschedule',{id:a,patient_id:pat,provider_id:prov,service_id:await at(a),starts_at:slot(),same_day_ok:true,...x},k);   // as the screen and the Masa moves send it
 const sigs=()=>q("select p.oid::regprocedure::text n,md5(pg_get_functiondef(p.oid)) d,p.proacl::text a from pg_proc p join pg_namespace s on s.oid=p.pronamespace where s.nspname in ('clinic_reception','public') and p.proname !~ '^_' union all select tgname,tgrelid::regclass::text,'' from pg_trigger where not tgisinternal union all select indexname,indexdef,'' from pg_indexes where schemaname='clinic_reception' order by 1,2");
 await owner(`create table clinic_reception.appointment_extra_lines(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,service_id uuid,added_order_id uuid)`);await as(1);
 // the fault today
 const a1=await svc('SAME',100),x1=await book(a1);const a2=await svc('SAME',100,{minutes:35});assert.notEqual(a1,a2);await assert.rejects(()=>move(x1),/الخدمة غير متاحة/,'the fault: a booking on an older version cannot be moved');
 const p1=await svc('PRICE',200),y1=await book(p1);const p2=await svc('PRICE',300);
 const before=await sigs();await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await as(1);
 assert.equal(await at(x1),a1,'applying touches no booking');
 // the waiting one follows when it is moved; another price keeps its version
 await move(x1);assert.equal(await at(x1),a2);assert.equal(await kept(x1),0);
 let k=key(),pl={id:y1,minutes:30,starts_at:slot(),same_day_ok:true};await cmd('reschedule',pl,k);assert.equal(await at(y1),p1,'keeps the version it was booked on');assert.equal(await kept(y1),1);assert.deepEqual(await cmd('reschedule',pl,k),{id:y1},'the same press again');assert.equal(await at(y1),p1);assert.equal(await kept(y1),1,'a retry writes nothing new');
 await move(y1,{service_id:p2});assert.equal(await at(y1),p1,'same service picked again from the list = same service, booked price');await move(y1,{service_id:p1});assert.equal(await at(y1),p1);
 // retry with the old id after it followed
 const a3=await svc('SAME',100),x2=await book(a3);await su('update clinic_reception.appointments set service_id=$1 where id=$2',[a1,x2]);
 k=key();pl={id:x2,service_id:a1,starts_at:slot(),same_day_ok:true};await cmd('reschedule',pl,k);assert.equal(await at(x2),a3);await cmd('reschedule',pl,k);
 // the moment a version is written: same price follows, another price stays, and back
 assert.equal(await at(x1),a3);const a4=await svc('SAME',100,{minutes:20});assert.equal(await at(x1),a4);assert.equal(await at(x2),a4);const a5=await svc('SAME',150);assert.equal(await at(x1),a4,'another price: stays');const a6=await svc('SAME',100);assert.equal(await at(x1),a6,'the price came back: follows');void a5;
 // choosing another service on purpose changes the service
 await move(y1,{service_id:a6});assert.equal(await at(y1),a6);
 // arrival: the booked price
 const y2=await book(p2),p3=await svc('PRICE',350);const v=(await cmd('arrive',{id:y2,encounter_type:'session'})).id;assert.equal(+await one('select price from clinic_reception.orders where visit_id=$1',[v]),300,'arrival takes the booked price');
 // extra services waiting for the arrival
 const x3=await book(p3);
 await su('insert into clinic_reception.appointment_extra_lines(workspace_id,appointment_id,service_id) values($1,$2,$3),($1,$2,$4)',[ws,x3,a4,a5]);await as(1);await cmd('arrive',{id:x3,encounter_type:'session'});
 assert.deepEqual((await q('select service_id from clinic_reception.appointment_extra_lines order by service_id')).map(r=>r.service_id).sort(),[a6,a5].sort(),'same price follows, another price does not');
 // a package booking keeps its version and still moves
 const g1=await svc('PACK',400),tpl=(await cmd('template',{code:'BF-PKG',name:'باكج تجربة',price:700,visits:2,validity_days:90,terms:'باكج تجربة للاختبار',lines:[1,2].map(visit_no=>({visit_no,service_id:g1,quantity:1}))})).id;const pk=(await cmd('package_sell',{patient_id:pat,template_id:tpl})).id;
 const z1=(await cmd('book',{patient_id:pat,provider_id:prov,service_id:g1,package_id:pk,package_visit_no:1,starts_at:slot(),same_day_ok:true})).id;const g2=await svc('PACK',400);assert.equal(await at(z1),g1);
 await move(z1,{package_id:pk,package_visit_no:1});assert.equal(await at(z1),g1,'the version the package was sold with');void g2;
 // a stopped service is refused as before; «الخدمة تتحدد عند الحضور» is left alone
 const s1=await svc('STOP',50),z2=await book(s1);await owner('update clinic_reception.services set active=false where id=$1',[s1]);await as(1);await assert.rejects(()=>move(z2),/الخدمة غير متاحة/);assert.equal(await at(z2),s1);
 const later=(await cmd('book',{patient_id:pat,provider_id:prov,service_later:true,starts_at:slot(),same_day_ok:true})).id,ph=await at(later);await move(later,{service_id:undefined,service_later:true});assert.equal(await at(later),ph);
 // a guard on one booking never stops the price update
 const n1=await svc('GUARD',60),z3=await book(n1);await su(`create function clinic_reception._no() returns trigger language plpgsql as $$begin raise exception 'no';end$$;create trigger _no before update of service_id on clinic_reception.appointments for each row execute function clinic_reception._no()`);
 const n2=await svc('GUARD',60);assert(n2);assert.equal(await at(z3),n1);await su('drop trigger _no on clinic_reception.appointments;drop function clinic_reception._no()');
 assert.equal(await one('select clinic_reception.booking_follow_service($1)',[ws]),1,'all at once: the one left');assert.equal(await at(z3),n2);assert.equal(await one('select clinic_reception.booking_follow_service($1)',[ws]),0);
 // past bookings are not rewritten in bulk; the read-only list
 const rows=(await db.exec('reset role;'+OPS)).filter(r=>r.fields&&r.fields.length>3);assert.equal(rows.length,1);await as(1);
 // rights: an outsider reaches nothing
 await as(5);await assert.rejects(()=>cmd('reschedule',{id:z3,patient_id:pat,provider_id:prov,service_id:n1,starts_at:T('23:20'),same_day_ok:true}),/سجل الدخول|صلاحية|المساحة/);await as(1);assert.equal(await at(z3),n2);
 assert.equal(await one("select has_function_privilege('authenticated','clinic_reception.booking_follow_service(uuid,text,uuid)','execute')"),false);assert.equal(await one("select has_function_privilege('authenticated','clinic_reception.command_before_service_follow(uuid,text,jsonb,uuid)','execute')"),false);
 await db.exec('reset role');await db.exec(RB);assert.deepEqual(await sigs(),before,'exact rollback');await db.exec('reset role');await db.exec(MIG);await db.exec(RB);
 // the live dry-run file itself, on this data as a live workspace (moving may be refused there for other reasons; everything else must pass)
 const o1=await svc('LAST',70),w1=await book(o1);await svc('LAST',70);await su(`alter table public.admins add column if not exists user_id uuid default gen_random_uuid();create table if not exists public.admin_extra_roles(admin_id uuid,role text);update clinic_reception.workspaces set mode='live' where id='${ws}'`);await db.exec('reset role');
 const lr=(await db.exec(LIVE)).filter(r=>r.fields&&r.fields.some(f=>f.name==='chk')).pop().rows;if(process.env.SHOW)console.table(lr);assert(lr.length>=7);for(const r of lr)if(r.n!==2)assert.equal(r.ok,true,r.chk+' '+r.detail);await as(1);assert.equal(await at(w1),o1,'nothing kept');
 console.log('PASS booking follows its service: same price follows, another price and packages keep theirs and move, retries, arrival price, extras, stopped / later services, guards, rights, exact rollback.');
}catch(e){console.error(e.message,(e.where||'').slice(0,300),(e.stack||'').split('\n').filter(x=>x.includes('follows')).join(' '));process.exitCode=1;}finally{await db.close();}})();
