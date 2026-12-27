// ci:fast
// 20261223320000: a reception message that is too old is never sent. PGlite with the REAL clinic_reception_message_claim / _validate (20261103 + the
// money_returned piece of 20261218473000) over small tables: every kind just inside and just past its limit, at both doors; a kind without a limit is
// not sent; what was refused before is still refused; no waiting row is changed; exact rollback; the live file's body == the migration's.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),R=f=>fs.readFileSync(f,'utf8'),N='20261223320000_reception_message_expiry';
const MIG=R(`supabase/migrations/${N}.sql`),RB=R(`supabase/rollbacks/${N}.rollback.sql`),LIVE=R('tests/reception-message-expiry-live-rollback.sql'),body=s=>s.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
assert.equal(body(LIVE),body(MIG));assert.match(LIVE.trim(),/rollback;$/);
const nt=R('supabase/migrations/20261103_reception_doctor_and_booking_notifications.sql'),cut=(a)=>{const i=nt.indexOf(a);assert(i>=0,a);return nt.slice(i,nt.indexOf('$$;',i)+3);};
const av=R('supabase/migrations/20261218473000_arrival_void.sql'),pay=[...av.matchAll(/\$([cd])\$([\s\S]*?)\$\1\$/g)].filter(x=>x[2].includes('result_ready')).map(x=>x[2]).slice(-2);assert(pay.length===2&&!pay[0].includes("money_returned")&&pay[1].includes("money_returned"));
const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=async(s,a)=>(await db.query(s,a)).rows;try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema clinic_reception;
  create table clinic_reception.settings(id boolean primary key,live_enabled boolean,communications_enabled boolean);insert into clinic_reception.settings values(true,true,true);
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${id(1)}','live');
  create table clinic_reception.patients(id uuid primary key,phone text,patient_id uuid);insert into clinic_reception.patients values('${id(2)}','01000000000','${id(3)}');
  create table clinic_reception.providers(id uuid primary key);insert into clinic_reception.providers values('${id(4)}');
  create table clinic_reception.consents(workspace_id uuid,patient_id uuid,allowed boolean);insert into clinic_reception.consents values('${id(1)}','${id(2)}',true);
  create table public.leads(patient_id uuid,do_not_contact boolean);
  create table clinic_reception.appointments(id uuid primary key,patient_id uuid,provider_id uuid,status text,starts_at timestamptz);
  create table clinic_reception.outbox(id uuid primary key,workspace_id uuid,appointment_id uuid,kind text,version text,body text,status text default 'approved',payload jsonb default '{}',created_at timestamptz,attempts int default 0,lease_token uuid,lease_until timestamptz,delivered_at timestamptz);
  ${cut('create or replace function public.clinic_reception_message_claim')}${cut('create or replace function public.clinic_reception_message_validate')}`);
 await db.query(`do $x$ begin execute replace(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure),$c$${pay[0]}$c$,$d$${pay[1]}$d$); end $x$`);
 const defs=()=>q(`select proname,md5(pg_get_functiondef(oid)) d,proacl::text a from pg_proc where proname like 'clinic_reception_message%' or proname='message_still_useful' order by 1`);
 // ago = how long ago it was written; visit = when the visit starts, relative to now
 const S={confirmation:'booked',reminder:'booked',reschedule:'booked',doctor_booking:'booked',cancellation:'cancelled',queue_called:'arrived',journey_arrived:'arrived',doctor_arrival:'arrived',doctor_delay:'booked',help_ack:'arrived',followup_reminder:'arrived',feedback_request:'completed',result_ready:'completed',followup_booking_offer:'completed',money_returned:'no_show'};
 let n=100;const add=async(kind,ago,visit)=>{const a=id(++n),o=id(++n);await db.query(`insert into clinic_reception.appointments values($1,'${id(2)}','${id(4)}',$2,now()+$3::interval)`,[a,S[kind],visit]);
  await db.query(`insert into clinic_reception.outbox(id,workspace_id,appointment_id,kind,version,body,payload,created_at) select $1,'${id(1)}',a.id,$2,a.starts_at::text||':'||a.status,'x','{"target_phone":"01000000001"}',now()-$3::interval from clinic_reception.appointments a where a.id=$4`,[o,kind,ago,a]);return o;};
 const reset=()=>db.exec('update clinic_reception.outbox set attempts=0,lease_token=null,lease_until=null');
 const claim=async()=>{const r=(await q('select public.clinic_reception_message_claim(50) r'))[0].r;return new Map(r.map(x=>[x.id,x.lease_token]));};
 const keep={},drop={};
 for(const [k,ago,v] of [['confirmation','30 days','1 hour'],['reminder','1 day','1 hour'],['reschedule','1 day','1 hour'],['doctor_booking','9 days','1 hour'],['cancellation','1 hour','1 hour'],['queue_called','29 minutes','-1 hour'],['journey_arrived','119 minutes','-1 hour'],['doctor_arrival','119 minutes','-1 hour'],['doctor_delay','0 minutes','1 hour'],['help_ack','0 minutes','-1 hour'],['feedback_request','47 hours','-2 days'],['result_ready','47 hours','-2 days'],['followup_reminder','47 hours','-2 days'],['followup_booking_offer','47 hours','-2 days'],['money_returned','47 hours','-2 days']])keep[k]=await add(k,ago,v);
 for(const [k,ago,v] of [['confirmation','1 hour','-1 minute'],['reminder','1 hour','-1 minute'],['reschedule','1 hour','-1 minute'],['doctor_booking','1 hour','-1 minute'],['cancellation','1 hour','-25 hours'],['queue_called','31 minutes','-1 hour'],['journey_arrived','121 minutes','-1 hour'],['doctor_arrival','121 minutes','-1 hour'],['doctor_delay','25 hours','1 hour'],['help_ack','25 hours','-1 day'],['feedback_request','49 hours','-3 days'],['result_ready','49 hours','-3 days'],['followup_reminder','49 hours','-3 days'],['followup_booking_offer','49 hours','-3 days'],['money_returned','49 hours','-3 days']])drop[k]=await add(k,ago,v);
 const kinds=[...nt.slice(0,nt.indexOf(']::text[]')).matchAll(/'([a-z_]+)'/g)].map(x=>x[1]).concat('money_returned').sort();assert.deepEqual(Object.keys(keep).sort(),kinds,'every kind of the table is tested');
 // before: the fault — messages about visits that are over would go out
 const before=await claim();for(const k of ['feedback_request','journey_arrived','queue_called','doctor_arrival','doctor_delay','cancellation'])assert(before.has(drop[k]),'before: old '+k+' was taken');for(const k of ['confirmation','money_returned'])assert(!before.has(drop[k]));
 await reset();const d0=await defs(),rows=()=>q('select id,status,attempts,created_at from clinic_reception.outbox order by id'),r0=await rows();
 await db.exec(MIG);assert.deepEqual(await rows(),r0,'the file changes no message');await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const after=await claim();for(const k of kinds){assert(after.has(keep[k]),k+' still goes');assert(!after.has(drop[k]),k+' too old, not taken');}assert.equal(after.size,kinds.length);
 for(const o of Object.values(drop))assert.equal((await q('select attempts from clinic_reception.outbox where id=$1',[o]))[0].attempts,0,'a stale message is not touched');
 // second door: taken in time, but it became old before the sender got to it
 const ok=async o=>(await q('select public.clinic_reception_message_validate($1,$2) v',[o,after.get(o)]))[0].v;
 for(const k of ['queue_called','feedback_request','journey_arrived','doctor_arrival','confirmation'])assert.equal(await ok(keep[k]),true,k);
 await db.query(`update clinic_reception.outbox set created_at=created_at-interval '1 day' where id=any($1)`,[[keep.queue_called,keep.feedback_request,keep.journey_arrived,keep.doctor_arrival]]);
 for(const k of ['queue_called','feedback_request','journey_arrived','doctor_arrival'])assert.equal(await ok(keep[k]),false,k+' became old');
 // unknown kind / missing dates → not sent; old refusals stay
 const u=async(k,w,v)=>(await q('select clinic_reception.message_still_useful($1,$2::timestamptz,$3::timestamptz) v',[k,w,v]))[0].v,now=new Date().toISOString();
 assert.equal(await u('new_kind',now,now),false);assert.equal(await u(null,now,now),false);assert.equal(await u('queue_called',null,now),false);assert.equal(await u('confirmation',now,null),false);
 await reset();await db.exec('update clinic_reception.consents set allowed=false');assert.deepEqual([...(await claim()).keys()].sort(),[keep.doctor_booking],'no consent → no patient message');
 await db.exec('update clinic_reception.consents set allowed=true;update clinic_reception.settings set communications_enabled=false');await reset();assert.equal((await claim()).size,0,'messages off');
 assert.equal((await q(`select has_function_privilege('authenticated','clinic_reception.message_still_useful(text,timestamptz,timestamptz)','execute') v`))[0].v,false);
 await db.exec(RB);assert.deepEqual(await defs(),d0,'exact rollback');await db.exec(MIG);await db.exec(RB);assert.deepEqual(await defs(),d0);
 console.log('PASS reception message expiry');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
