// ci:fast
// 20261206110000 «إشعار حجز جديد / اعتماد الطلب» (owner 2026-12-06 «تمام»). PGlite, the real reception functions:
//  - a manual booking with source vezeeta → one booking notice «فيزيتا»; walk-in / phone bookings → none; the trial workspace → none;
//  - an auto-booking (external_bookings linked in the SAME transaction) → «وكيل الواتساب» (deferred trigger sees the link);
//  - who sees it: reception / super admin yes; the doctor linked to that provider yes, another doctor no; a designer no (RLS + feed);
//  - the feed leaves out what I booked myself, keeps decisions on MY requests (unread, 3 days), oldest first;
//  - ✕ (app_toasts_dismiss) → gone from the feed for me only; a broken lookup never blocks a booking; rollback removes everything.
const boot=require('./helpers/reception.cjs'),assert=require('node:assert/strict'),fs=require('fs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261206110000_app_toasts.sql',RB='supabase/rollbacks/20261206110000_app_toasts.rollback.sql';
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 await db.exec('reset role');
 await db.exec(`insert into admins values('${id(4)}','doctor',true),('${id(5)}','doctor',true),('${id(6)}','designer',true);
  create schema if not exists clinic_people;create table clinic_people.people(id uuid primary key default gen_random_uuid(),admin_id uuid,doctor_key text);
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text not null,appointment_id uuid,created_at timestamptz default now());
  create table public.request_decision_notices(id uuid primary key default gen_random_uuid(),recipient_admin_id uuid not null,source text,source_id uuid,decision text,kind_label text,subject text,
    decided_by uuid,decided_by_name text,note text,visit_id uuid,appointment_id uuid,appointment_day date,created_at timestamptz not null default now(),read_at timestamptz);`);
 await as(1);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(p_action,p_payload)=>rpc('clinic_reception_command',{p_workspace:ws,p_action,p_payload,p_token:randomUUID()});
 let data=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 const provider=data.providers[0].id,dept=data.providers[0].department,patient=data.patients[0];
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('service',{code:'CHK',name:'كشف تجريبي',department:dept,price:300,minutes:15,bom:[]});
 data=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const svc=data.services.find(x=>x.code==='CHK').id;
 await cmd('availability',{provider_id:provider,starts_at:day+'T04:00Z',ends_at:day+'T21:00Z'});
 await db.exec('reset role');
 const hasMode=(await db.query("select 1 from information_schema.columns where table_schema='clinic_reception' and table_name='workspaces' and column_name='mode'")).rows.length;
 if(!hasMode)await db.exec("alter table clinic_reception.workspaces add column mode text not null default 'live'");
 await db.exec(`update clinic_reception.workspaces set mode='trial' where id='${ws}'`);
 await db.exec(`update clinic_reception.providers set doctor_key='DR-A' where id='${provider}';insert into clinic_people.people(admin_id,doctor_key) values('${id(4)}','DR-A'),('${id(5)}','DR-B')`);
 await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const notices=async()=>{await db.exec('reset role');return (await db.query('select * from public.booking_notices order by created_at')).rows;};
 const at=h=>day+'T'+String(h).padStart(2,'0')+':00Z';
 // trial workspace → nothing
 await as(1);await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(5),source:'vezeeta'});
 assert.equal((await notices()).length,0,'trial workspace: no notice');
 await db.exec(`update clinic_reception.workspaces set mode='live' where id='${ws}';update clinic_reception.settings set live_enabled=true,cutover_at=now() where id`);
 // manual vezeeta by the manager (admin 1) → notice; walk_in / phone → none
 await as(1);const a1=(await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(6),source:'vezeeta'})).id;
 await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(7),source:'walk_in'});
 await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(8),source:'phone'});
 let ns=await notices();assert.equal(ns.length,1);assert.equal(ns[0].appointment_id,a1);assert.equal(ns[0].source_label,'فيزيتا');
 assert.equal(ns[0].patient_name,patient.name);assert.equal(ns[0].service_name,'كشف تجريبي');assert.equal(ns[0].doctor_key,'DR-A');
 // an auto-booking: the appointment, then the external link in the same transaction → «وكيل الواتساب»
 await db.exec('reset role');await db.exec('begin');await as(1);
 const a2=(await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(9),source:'whatsapp'})).id;
 await db.exec('reset role');await db.query("insert into clinic_reception.external_bookings(source,appointment_id) values('whatsapp',$1)",[a2]);await db.exec('commit');
 ns=await notices();assert.equal(ns.length,2);assert.equal(ns[1].source_label,'وكيل الواتساب','deferred: sees the link made after the insert');
 // a decision on admin 3's request (and one for someone else)
 await db.exec(`insert into public.request_decision_notices(recipient_admin_id,decision,kind_label,subject,decided_by_name) values('${id(3)}','approved','صرف عهدة','750 ج','المدير المالي'),('${id(1)}','rejected','خصم','x','y')`);
 const feed=async n=>{await as(n);return (await db.query('select public.app_toasts_feed() f')).rows[0].f;};
 let f=await feed(3);assert.deepEqual(f.bookings.map(b=>b.source_label),['فيزيتا','وكيل الواتساب'],'reception sees both, oldest first');
 assert.equal(f.decisions.length,1);assert.equal(f.decisions[0].kind_label,'صرف عهدة');assert.equal(f.bookings[0].day,day);
 assert.equal((await feed(1)).bookings.length,0,'what I booked myself is not shown to me');
 assert.equal((await feed(4)).bookings.length,2,'the linked doctor sees his bookings');
 assert.equal((await feed(5)).bookings.length,0,'another doctor sees nothing');
 assert.equal((await feed(6)).bookings.length,0,'a designer sees nothing');
 // RLS (Realtime reads through it)
 const rls=async n=>{await as(n);return (await db.query('select count(*)::int c from public.booking_notices')).rows[0].c;};
 assert.equal(await rls(3),2);assert.equal(await rls(4),2);assert.equal(await rls(5),0);assert.equal(await rls(6),0);
 await as(6);await assert.rejects(()=>db.query('select * from public.app_toast_dismissals'),/permission denied/);
 // ✕
 await as(3);const r=(await db.query("select public.app_toasts_dismiss('booking',$1::uuid[]) r",[[f.bookings[0].id]])).rows[0].r;assert.equal(r.dismissed,1);
 await db.query("select public.app_toasts_dismiss('decision',$1::uuid[])",[[f.decisions[0].id]]);
 f=await feed(3);assert.deepEqual(f.bookings.map(b=>b.source_label),['وكيل الواتساب']);assert.equal(f.decisions.length,0);
 assert.equal((await feed(4)).bookings.length,2,'closing is per person');
 await as(3);await assert.rejects(()=>db.query("select public.app_toasts_dismiss('zzz',$1::uuid[])",[[randomUUID()]]),/نوع غير صحيح/);
 // a broken lookup never blocks a booking
 await db.exec('reset role');await db.exec('alter table clinic_reception.external_bookings rename to external_bookings_x');
 await as(1);const a3=(await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(10),source:'vezeeta'})).id;assert.ok(a3,'booking still works');
 await db.exec('reset role');await db.exec('alter table clinic_reception.external_bookings_x rename to external_bookings');
 // the live test carries the migration body
 const LIVE=fs.readFileSync('tests/app-toasts-live-rollback.sql','utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(LIVE.trim(),/rollback;$/);
 // rollback
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query("select to_regclass('public.booking_notices') a,to_regclass('public.app_toast_dismissals') b")).rows[0].a,null);
 assert.equal((await db.query("select count(*)::int n from pg_trigger where tgname='trg_booking_notice'")).rows[0].n,0);
 await as(1);assert.ok((await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:at(11),source:'vezeeta'})).id,'booking after rollback');
 console.log('PASS app toasts: vezeeta / auto-booking (deferred link) notices, walk-in / phone / trial none; reception + linked doctor see, other doctor / designer not (feed + RLS); own bookings hidden; decisions on my requests; ✕ per person; never blocks a booking; rollback.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
