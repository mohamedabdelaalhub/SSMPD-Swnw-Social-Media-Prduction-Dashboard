// ci:fast
// Reception report 2026-12-01 (via the hub): a «الخدمة تتحدد عند الحضور» booking whose chosen service is longer than the reserved
// time while the doctor's next slot is taken. Before: «وصل» refused with no way forward. Now (20261201240000): the same refusal
// carries HINT 'arrive_overlap' + the overlapping bookings; with confirm_overlap the arrival goes through, the booking takes the
// service and keeps its reserved time (overlap handled by the doctor), the decision is in clinic_reception.audit; fitting arrivals, normal
// bookings and other actions are unchanged; a replay of the confirmed token returns the first answer; rollback restores the refusal.
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace('await boot()',"await boot(['reception_consultation_eligibility','reception_provider_service_scopes','reception_booking_confirm_duration','reception_weekly_schedule_walk_in','reception_basic_services_readiness','reception_masa_links_fallback_booking','reception_booking_gap','reception_manual_overbook','reception_lab_units','reception_booking_qty_continuation_no_answer','reception_arrival_sessions','booking_service_later','arrive_overlap_confirm'])").replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=`
{const q=async(sql,a)=>{const r=await owner(sql,a);await as(1);return r;};await as(1);
const long=(await cmd(live,'service',{code:'DERM60',name:'جلسة طويلة',department:'جلدية',price:300,minutes:60,bom:[]})).id;
const book=(p,t)=>cmd(live,'book',{patient_id:pat,provider_id:provider,starts_at:date+'T'+t+':00Z',same_day_ok:true,...p});
const a1=(await book({service_later:true},'10:00')).id;
const nxt=(await book({service_id:service},'10:35')).id;
// without confirmation: the same refusal, now with the hint + the overlapping booking
let err=null;try{await cmd(live,'arrive',{id:a1,service_id:long,encounter_type:'session'});}catch(e){err=e;}
assert(err&&/أطول من الوقت المحجوز/.test(err.message),'still refused without confirmation');assert.equal(err.hint,'arrive_overlap','hint for the screen');
assert(JSON.parse(err.detail).overlaps.some(o=>o.id===nxt),'detail lists the next booking');
let s=await snap(live);assert.equal(s.appointments.find(x=>x.id===a1).status,'booked');assert.equal(s.appointments.find(x=>x.id===a1).service_later,true,'refusal changes nothing');
// confirmed: the arrival goes through with the full length
const tok='61000000-0000-4000-8000-00000000a0e1';
const r1=await cmd(live,'arrive',{id:a1,service_id:long,encounter_type:'session',confirm_overlap:true},tok);
assert(r1&&r1.id,'visit opened');s=await snap(live);const ap=s.appointments.find(x=>x.id===a1);
assert.notEqual(ap.status,'booked','arrived');assert.equal(ap.service_later,false);assert.equal(ap.service_id,long);
assert.equal((Date.parse(ap.ends_at)-Date.parse(ap.starts_at))/60000,30,'reserved time kept (no gap / fallback guard on the next booking)');
const o1=s.orders.find(o=>o.visit_id===r1.id);assert.equal(o1.service_id,long);assert.equal(+o1.price,300,'real price');
assert.equal(s.appointments.find(x=>x.id===nxt).status,'booked','the next booking is untouched');
const au=await q("select actor_id::text a, detail from clinic_reception.audit where action='arrive_overlap' and entity_id=$1",[a1]);
assert.equal(au.length,1,'decision logged');assert.equal(au[0].a,id(1));assert.equal(au[0].detail.minutes,60);assert(au[0].detail.overlaps.some(o=>o.id===nxt));assert.equal((Date.parse(au[0].detail.needs_until)-Date.parse(au[0].detail.reserved_until))/60000,30,'log keeps how much longer it needs');
// replaying the confirmed token returns the first answer (no second visit / audit row)
const r1b=await cmd(live,'arrive',{id:a1,service_id:long,encounter_type:'session',confirm_overlap:true},tok);assert.equal(r1b.id,r1.id,'replay');
assert.equal((await q("select count(*)::int n from clinic_reception.audit where action='arrive_overlap'"))[0].n,1);
// a fitting service still arrives without any question; a normal booking is unchanged
const a3=(await book({service_later:true},'12:00')).id;const r3=await cmd(live,'arrive',{id:a3,service_id:service,encounter_type:'session'});assert(r3&&r3.id);
assert.equal((await q("select count(*)::int n from clinic_reception.audit where action='arrive_overlap'"))[0].n,1,'no log when it fits');
const r4=await cmd(live,'arrive',{id:nxt,encounter_type:'session',confirm_overlap:true});assert(r4&&r4.id,'normal booking: flag ignored');
// still refused: not the doctor's service, even with confirmation
await cmd(live,'service',{code:'LAB9',name:'تحليل',department:'التحاليل',price:50,minutes:10,bom:[]});const lab9=(await snap(live)).services.find(x=>x.code==='LAB9').id;
const a5=(await book({service_later:true},'14:00')).id;await assert.rejects(()=>cmd(live,'arrive',{id:a5,service_id:lab9,confirm_overlap:true}),/مش من خدمات الدكتور/);
// privileges: the wrapper keeps the wrapped function's grants; the inner one is not callable
assert.equal((await q("select has_function_privilege('authenticated','public.clinic_reception_command(uuid,text,jsonb,uuid)','execute') a, has_function_privilege('authenticated','clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)','execute') b"))[0].a,true);
assert.equal((await q("select has_function_privilege('authenticated','clinic_reception.command_before_arrive_overlap(uuid,text,jsonb,uuid)','execute') b"))[0].b,false);
// rollback: the refusal is back (no confirm path)
await db.exec('reset role');await db.exec(require('fs').readFileSync(${JSON.stringify(require('path').join(__dirname,'..','supabase','rollbacks','20261201240000_arrive_overlap_confirm.rollback.sql'))},'utf8'));
await as(1);const a6=(await book({service_later:true},'16:00')).id;await book({service_id:service},'16:35');
await assert.rejects(()=>cmd(live,'arrive',{id:a6,service_id:long,confirm_overlap:true}),/أطول من الوقت المحجوز/,'after rollback the old refusal');
await db.close();console.log('PASS arrive overlap: refusal now carries hint + overlaps, «سجّل برضه» (confirm_overlap) arrives (reserved time kept) + real price + audit, next booking untouched, replay safe, fitting/normal arrivals unchanged, foreign service still refused, grants kept, rollback.');}})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(__dirname,'.arrive-overlap-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
