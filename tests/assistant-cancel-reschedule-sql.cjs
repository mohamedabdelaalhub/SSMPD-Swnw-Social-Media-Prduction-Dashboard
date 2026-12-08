// ci:fast
// «✦ مساعد الاستقبال» cancels / reschedules a booking (owner 2026-12-08, mig 20261208100000). PGlite, reception bridge boot, the real
// 20261207700000 first. «سجّل» = nothing changes (the real command is tried inside a savepoint and rolled back: same permission / checks /
// messages); «أكّد» = the real public.clinic_reception_command('cancel' | 'reschedule') as THE MEMBER; reason required; arrived = refused
// («إلغاء خدمة»); taken slot refused at «سجّل»; the booking's own fields kept (source); one pending per booking; another member cannot
// confirm; the general manager / the member can drop a hold; expiry changes nothing; can; audit; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const BASE='supabase/migrations/20261207700000_reception_assistant_pending.sql',MIG='supabase/migrations/20261208100000_assistant_cancel_reschedule.sql',RB='supabase/rollbacks/20261208100000_assistant_cancel_reschedule.rollback.sql';
(async()=>{const {db,as,call,key,id}=await boot();
 await db.exec('reset role');await db.exec('alter table admins add column if not exists user_id uuid;update admins set user_id=id');
 await db.exec(`create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(),recipient_admin_id uuid not null,kind text not null constraint staff_notifications_kind_check check (kind in ('booking_today','arrived')),title text not null,created_at timestamptz default now(),read_at timestamptz);
   create table if not exists public.admin_extra_roles(admin_id uuid,role text);`);
 await db.exec(fs.readFileSync(BASE,'utf8'));
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 await as(1);const w=await call('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(Date.now()+86400000));
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),asst=(a,p)=>call('clinic_reception_assistant',[w,a,p]);
 const owner=async(q,v)=>{await db.exec('reset role');const r=(await db.query(q,v)).rows;return r;};
 let s=await call('clinic_reception_snapshot',[w,date,date]);const pat=s.patients[0].id,pro=s.providers[0].id,svc=s.services[0].id;
 await cmd('member',{admin_id:id(4),capabilities:['view','book']});await cmd('member',{admin_id:id(2),capabilities:['view','book','collect']});await cmd('member',{admin_id:id(3),capabilities:['view']});
 await cmd('availability',{provider_id:pro,starts_at:date+'T05:00Z',ends_at:date+'T20:00Z'});
 const at=h=>date+'T'+String(h).padStart(2,'0')+':00:00.000Z',booking=(h,extra={})=>({patient_id:pat,provider_id:pro,service_id:svc,starts_at:at(h),source:'phone',same_day_ok:true,confirm_duplicate:true,...extra});
 const appt=async i=>(await owner('select * from clinic_reception.appointments where id=$1',[i]))[0];
 await as(4);
 // can
 assert.deepEqual((({cancel,reschedule})=>({cancel,reschedule}))(await asst('can',{})),{cancel:true,reschedule:true});
 await as(3);assert.deepEqual((({cancel,reschedule})=>({cancel,reschedule}))(await asst('can',{})),{cancel:false,reschedule:false},'view only');
 await as(4);const b1=(await cmd('book',booking(9))).id;
 await as(3);await assert.rejects(()=>asst('hold_cancel',{appointment_id:b1,reason:'المريض اعتذر'}),/صلاحية|غير مصرح|ليس لديك/,'view-only member refused');
 // ── cancel
 await as(4);
 await assert.rejects(()=>asst('hold_cancel',{appointment_id:b1,reason:' '}),/اكتب سبب الإلغاء/);
 const c1=await asst('hold_cancel',{appointment_id:b1,reason:'المريض اعتذر',summary:{bullets:[]}});
 assert.equal(c1.state,'pending');assert.equal((await appt(b1)).status,'booked','«سجّل» changes nothing');
 await assert.rejects(()=>asst('hold_reschedule',{appointment_id:b1,booking:{starts_at:at(10)}}),/فيه طلب مستني تأكيد/,'one pending per booking');
 await as(2);await assert.rejects(()=>asst('confirm',{id:c1.id}),/للي طلب العملية بس/,'another member cannot confirm');
 await as(4);assert.equal((await asst('confirm',{id:c1.id})).state,'confirmed');
 let A=await appt(b1);assert.deepEqual([A.status,A.cancel_reason],['cancelled','المريض اعتذر'],'the real cancel, with the reason');
 assert.equal((await asst('confirm',{id:c1.id})).state,'confirmed','a second «أكّد» only answers');
 await assert.rejects(()=>asst('hold_cancel',{appointment_id:b1,reason:'تاني'}),/متلغي قبل كده/);
 // arrived → «إلغاء خدمة»
 const nowISO=new Date(Math.ceil(Date.now()/900e3)*900e3).toISOString();
 await as(1);await cmd('availability',{provider_id:pro,starts_at:new Date(Date.now()-3600e3).toISOString(),ends_at:new Date(Date.now()+5*3600e3).toISOString()});
 const b2=(await cmd('book',{...booking(0),starts_at:nowISO})).id;await cmd('arrive',{id:b2});
 await as(4);await assert.rejects(()=>asst('hold_cancel',{appointment_id:b2,reason:'غلط'}),/المريض وصل خلاص — ده بقى «إلغاء خدمة»/);
 // ── reschedule
 const b3=(await cmd('book',booking(10,{source:'facebook'}))).id;const b4=(await cmd('book',booking(14))).id;
 await assert.rejects(()=>asst('hold_reschedule',{appointment_id:b3,booking:{}}),/الميعاد الجديد إمتى؟/);
 await assert.rejects(()=>asst('hold_reschedule',{appointment_id:b3,booking:{starts_at:at(14)}}),/يتداخل|محجوز|متاح/,'taken slot refused at «سجّل» by the real command');
 assert.equal((await owner(`select count(*)::int n from clinic_reception.assistant_actions where appointment_id=$1`,[b3]))[0].n,0,'nothing held when refused');
 const r1=await asst('hold_reschedule',{appointment_id:b3,booking:{starts_at:at(12)}});
 A=await appt(b3);
 assert.equal(Date.parse(A.starts_at),Date.parse(at(10)),'«سجّل» changes nothing');
 assert.equal((await asst('confirm',{id:r1.id})).state,'confirmed');
 A=await appt(b3);assert.equal(Date.parse(A.starts_at),Date.parse(at(12)),'moved');assert.equal(A.source,'facebook','its own fields kept');assert.equal(A.status,'booked');
 // drop a hold (the member) → nothing changes; expiry → nothing changes
 const r2=await asst('hold_reschedule',{appointment_id:b3,booking:{starts_at:at(16)}});assert.equal((await asst('cancel',{id:r2.id})).state,'cancelled');
 assert.equal(Date.parse((await appt(b3)).starts_at),Date.parse(at(12)));
 const r3=await asst('hold_cancel',{appointment_id:b4,reason:'اعتذر'});await owner(`update clinic_reception.assistant_actions set expires_at=now()-interval '1 second' where id=$1`,[r3.id]);
 await as(4);const e3=await asst('confirm',{id:r3.id});assert.equal(e3.state,'expired');assert.equal((await appt(b4)).status,'booked','expiry changes nothing');
 // general manager can drop someone's hold; booking / collect paths still answer through the previous body
 const r4=await asst('hold_cancel',{appointment_id:b4,reason:'اعتذر'});await as(1);assert.equal((await asst('cancel',{id:r4.id})).state,'cancelled');
 await as(4);const hb=await asst('hold_book',{booking:booking(17)});assert.equal(hb.kind,'book','booking still works');await asst('cancel',{id:hb.id});
 // audit
 const au=await owner(`select action, detail->>'kind' k from clinic_reception.audit where action like 'assistant_%' and detail->>'kind' in ('cancel','reschedule') order by id`);
 assert(au.some(x=>x.action==='assistant_hold'&&x.k==='cancel')&&au.some(x=>x.action==='assistant_confirm'&&x.k==='reschedule'),'audit');
 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await owner(`select to_regprocedure('clinic_reception.assistant_before_cancel_reschedule(uuid,text,jsonb)') r`))[0].r,null);
 await as(4);await assert.rejects(()=>asst('hold_cancel',{appointment_id:b4,reason:'x y z'}),/إجراء غير معروف/,'rollback: previous function');
 console.log('PASS assistant cancel / reschedule (mig 20261208100000): can, view-only refused, reason required, «سجّل» changes nothing (real command tried and rolled back), one pending per booking, only the asker confirms, real cancel with reason, arrived → «إلغاء خدمة», taken slot refused, reschedule keeps its own fields, drop / expiry change nothing, GM drops a hold, booking path intact, audit, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
