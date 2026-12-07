// ci:fast
// «✦ مساعد الاستقبال» — the pending step (owner 2026-12-07, mig 20261207700000). PGlite, reception bridge boot.
//   booking «سجّل» = a real appointment made AS THE STAFF MEMBER, held (slot taken, patient/doctor messages on hold) until the same
//   member presses «أكّد»; «مصدر الحجز» enforced; same token twice = one hold; another member cannot confirm; cancel frees the slot;
//   15 minutes without «أكّد» → cancelled by itself (sweep), slot free again; collection «سجّل» moves no money, amount from the invoice
//   (more than the due refused), «أكّد» collects AS THE MEMBER with the ✦ tag, refused when the invoice changed; a member without
//   'collect' cannot prepare one; audit rows; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261207700000_reception_assistant_pending.sql',RB='supabase/rollbacks/20261207700000_reception_assistant_pending.rollback.sql';
(async()=>{const {db,as,call,key,id}=await boot();
 await db.exec('reset role');
 // live admins carry user_id (the system / requester account the expiry acts as); the test stand-in table does not
 await db.exec('alter table admins add column if not exists user_id uuid;update admins set user_id=id');
 // the live notice table with its original kind list (the migration adds 'assistant_budget' without dropping any)
 await db.exec(`create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(),recipient_admin_id uuid not null,kind text not null constraint staff_notifications_kind_check check (kind in ('booking_today','arrived')),title text not null,created_at timestamptz default now(),read_at timestamptz);
   create table if not exists public.admin_extra_roles(admin_id uuid,role text);`);
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 await as(1);const w=await call('clinic_reception_bootstrap'),date=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(Date.now()+86400000));
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),asst=(a,p)=>call('clinic_reception_assistant',[w,a,p]);
 const owner=async(q,v)=>{await db.exec('reset role');const r=(await db.query(q,v)).rows;return r;};
 let s=await call('clinic_reception_snapshot',[w,date,date]);const pat=s.patients[0].id,pro=s.providers[0].id,svc=s.services[0].id;
 await cmd('member',{admin_id:id(4),capabilities:['view','book']});await cmd('member',{admin_id:id(2),capabilities:['view','book','collect']});
 await cmd('availability',{provider_id:pro,starts_at:date+'T05:00Z',ends_at:date+'T20:00Z'});
 const at=h=>date+'T'+String(h).padStart(2,'0')+':00Z',booking=(h,extra={})=>({patient_id:pat,provider_id:pro,service_id:svc,starts_at:at(h),source:'phone',...extra});
 const appt=async i=>(await owner('select * from clinic_reception.appointments where id=$1',[i]))[0];

 // ── booking: «مصدر الحجز» first, then a real held appointment as the reception member
 await as(4);
 await assert.rejects(()=>asst('hold_book',{booking:booking(9,{source:''})}),/مصدر الحجز/);
 await assert.rejects(()=>asst('hold_book',{booking:booking(9,{source:'doctor_referral'})}),/الدكتور المحوِّل/);
 await assert.rejects(()=>asst('hold_book',{booking:{patient_id:pat}}),/ناقصة/);
 // an approved patient message on the new appointment is put on hold (stand-in for queue_appointment_communications)
 await db.exec('reset role');await db.exec(`create function clinic_reception.test_outbox() returns trigger language plpgsql security definer as $f$ begin
     insert into clinic_reception.outbox(workspace_id,appointment_id,kind,version,body,status,created_by) values(new.workspace_id,new.id,'confirmation',new.starts_at::text,'تأكيد','approved',new.created_by); return new; end $f$;
   create trigger test_outbox after insert on clinic_reception.appointments for each row execute function clinic_reception.test_outbox();`);
 await as(4);const tok=randomUUID();
 const h1=await asst('hold_book',{booking:booking(9),token:tok,summary:{patient:'مريض تجربة'},conversation_id:'c-1'});
 assert.equal(h1.state,'pending');assert(h1.appointment_id);assert(Date.parse(h1.expires_at)-Date.now()>14*60e3&&Date.parse(h1.expires_at)-Date.now()<=15*60e3,'15 minutes');
 let A=await appt(h1.appointment_id);assert.deepEqual([A.status,A.assistant_pending,A.assistant_action_id,A.created_by],['booked',true,h1.id,id(4)],'a real booking by the member, held');
 assert.deepEqual((await owner('select status from clinic_reception.outbox where appointment_id=$1',[A.id])).map(r=>r.status),['draft'],'patient message on hold');
 const again=await asst('hold_book',{booking:booking(9),token:tok});assert.equal(again.id,h1.id,'same token = same hold');
 await as(2);await assert.rejects(()=>cmd('book',booking(9)),/يتداخل|متاح|محجوز/,'the slot is held for everyone');
 await assert.rejects(()=>asst('confirm',{id:h1.id}),/للي طلب العملية بس/,'another member cannot confirm');
 await as(4);const c1=await asst('confirm',{id:h1.id});assert.equal(c1.state,'confirmed');
 A=await appt(h1.appointment_id);assert.deepEqual([A.status,A.assistant_pending,A.assistant_confirmed_by],['booked',false,id(4)],'confirmed + ✦ tag');
 assert.deepEqual((await owner('select status from clinic_reception.outbox where appointment_id=$1',[A.id])).map(r=>r.status),['approved'],'message released');
 assert.equal((await asst('confirm',{id:h1.id})).state,'confirmed','a second «أكّد» just answers the state');

 // ── cancel before «أكّد»: the appointment is cancelled, the slot is free again
 const h2=await asst('hold_book',{booking:booking(11)});await asst('cancel',{id:h2.id});
 A=await appt(h2.appointment_id);assert.deepEqual([A.status,A.assistant_pending],['cancelled',false]);
 assert.equal((await owner(`select state from clinic_reception.assistant_actions where id=$1`,[h2.id]))[0].state,'cancelled');
 assert((await cmd('book',booking(11))).id,'slot free after cancel');

 // ── 15 minutes without «أكّد» → cancelled by itself (sweep on the next call / cron), slot free again
 const h3=await asst('hold_book',{booking:booking(13)});
 await owner(`update clinic_reception.assistant_actions set expires_at=now()-interval '1 second' where id=$1`,[h3.id]);
 await as(4);const e3=await asst('confirm',{id:h3.id});assert.equal(e3.state,'expired');assert.match(e3.message,/المهلة خلصت/);
 A=await appt(h3.appointment_id);assert.deepEqual([A.status,A.assistant_pending],['cancelled',false],'expired hold released');
 assert.match(A.cancel_reason,/ماتأكدش من مساعد الاستقبال/);
 assert.equal((await owner(`select state from clinic_reception.assistant_actions where id=$1`,[h3.id]))[0].state,'expired');
 assert((await cmd('book',booking(13))).id,'slot free after expiry');

 // ── collection: no money until «أكّد»; amount from the invoice; 'collect' needed
 const inv=async amount=>(await owner("insert into clinic_reception.invoices(workspace_id,patient_id,kind,amount,description) values($1,$2,'service',$3,'كشف') returning id",[w,pat,amount]))[0].id;
 const due=async i=>+(await owner('select clinic_reception.due($1) d',[i]))[0].d,pays=async()=>+(await owner('select count(*) n from clinic_reception.payments'))[0].n;
 const i1=await inv(500);
 await as(4);await assert.rejects(()=>asst('hold_collect',{invoice_id:i1,method:'bank',reference:'TR-1'}),/صلاحي|غير مسموح|ليس لديك/,'no collect capability');
 await as(2);await assert.rejects(()=>asst('hold_collect',{invoice_id:i1,method:'bank',reference:'TR-1',amount:'600'}),/عليها 500/);
 const p0=await pays();const k1=await asst('hold_collect',{invoice_id:i1,method:'bank',summary:{said:450}});
 assert.deepEqual([k1.due,k1.amount],[500,500],'amount from the invoice');assert.equal(await pays(),p0,'no money yet');assert.equal(await due(i1),500);
 await as(4);await assert.rejects(()=>asst('confirm',{id:k1.id}),/للي طلب العملية بس/);
 await as(2);await assert.rejects(()=>asst('confirm',{id:k1.id}),/رقم المرجع/,'the reference is asked on the card');assert.equal(await pays(),p0);
 const kc=await asst('confirm',{id:k1.id,reference:'TR-1'});assert(kc.payment_id,'collected');assert.equal(await due(i1),0);
 assert.equal((await owner('select assistant_action_id from clinic_reception.payments where id=$1',[kc.payment_id]))[0].assistant_action_id,k1.id,'✦ tag on the payment');
 // invoice changed between «سجّل» and «أكّد» → refused, nothing collected
 const i2=await inv(300);const k2=await asst('hold_collect',{invoice_id:i2,method:'bank',reference:'TR-2'});
 await owner('update clinic_reception.invoices set amount=350 where id=$1',[i2]);
 await as(2);const p1=await pays();await assert.rejects(()=>asst('confirm',{id:k2.id}),/اتغيّرت/);assert.equal(await pays(),p1);
 await assert.rejects(()=>asst('hold_collect',{invoice_id:i1,method:'bank',reference:'TR-3'}),/مدفوعة بالكامل/);

 // ── «can»: what each member may ask for (the screen shows only that)
 await as(4);assert.deepEqual(JSON.parse(JSON.stringify(await asst('can',{}))),{book:true,collect:false});
 await as(2);assert.deepEqual(JSON.parse(JSON.stringify(await asst('can',{}))),{book:true,collect:true});

 // ── list + audit
 await as(4);const L=await asst('list',{});assert(L.actions.every(x=>x.requested_by===id(4)),'a member sees own actions');assert(L.actions.length>=3);
 await as(1);const LA=await asst('list',{});assert(LA.actions.some(x=>x.requested_by===id(2)),'super admin sees all');
 const audit=(await owner(`select action from clinic_reception.audit where action like 'assistant_%' order by id`)).map(r=>r.action);
 for(const a of ['assistant_hold','assistant_confirm','assistant_cancel','assistant_expire'])assert(audit.includes(a),'audit '+a);

 // ── its own daily budget: $5, Sonnet prices, 80% notice once, refused at the limit, the super admin changes it
 await as(4);assert.deepEqual(JSON.parse(JSON.stringify(await call('clinic_reception_assistant_usage_take',[]))),{ok:true});
 await assert.rejects(()=>call('clinic_reception_assistant_usage_record',[1,1,0,0]),/permission denied/,'only the service key records usage');
 const rec=async(i,o,cr,cw)=>{await db.exec('reset role');await db.query('select public.clinic_reception_assistant_usage_record($1,$2,$3,$4)',[i,o,cr,cw]);};
 await rec(1000000,0,0,0);   // $2.00 input
 let B=await call('clinic_reception_assistant_budget',[null]);assert.deepEqual([+B.cap_usd,+B.spent_usd,B.can_edit],[5,2,false],'reception reads the budget');
 await rec(0,200000,1000000,0);   // + $2.00 output + $0.10 cache read = $4.10 ≥ 80%
 const notes=async()=>{await db.exec('reset role');return (await db.query(`select count(*) n from public.staff_notifications where kind='assistant_budget'`)).rows[0].n;};
 const n80=+await notes();assert(n80>=1,'80% notice to the super admins');
 await rec(0,1000,0,0);assert.equal(+await notes(),n80,'once a day');
 await as(4);assert.equal((await call('clinic_reception_assistant_usage_take',[])).ok,true,'under the limit');
 await rec(0,0,0,400000);   // + $1.00 cache write → $5.11
 await as(4);assert.deepEqual(JSON.parse(JSON.stringify(await call('clinic_reception_assistant_usage_take',[]))),{ok:false,reason:'cap'},'refused at the limit');
 await assert.rejects(()=>call('clinic_reception_assistant_budget',[10]),/للسوبر أدمن بس/);
 await as(1);B=await call('clinic_reception_assistant_budget',[10]);assert.deepEqual([+B.cap_usd,B.can_edit],[10,true]);
 await as(4);assert.equal((await call('clinic_reception_assistant_usage_take',[])).ok,true,'a higher limit opens it again');

 // ── rollback: a pending hold is released, everything else stays a normal record
 await as(4);const h4=await asst('hold_book',{booking:booking(15)});
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await owner('select status from clinic_reception.appointments where id=$1',[h4.appointment_id]))[0].status,'cancelled','rollback releases pending holds');
 assert.equal((await owner(`select to_regclass('clinic_reception.assistant_actions') r`))[0].r,null);
 assert.equal((await owner(`select count(*) n from information_schema.columns where table_schema='clinic_reception' and column_name like 'assistant_%'`))[0].n,0);
 assert.equal((await owner(`select count(*) n from public.staff_notifications where kind='assistant_budget'`))[0].n,0);
 assert.doesNotMatch((await owner(`select pg_get_constraintdef(oid) d from pg_constraint where conname='staff_notifications_kind_check'`))[0].d,/assistant_budget/,'kind list back as it was');
 console.log('PASS reception assistant pending (mig 20261207700000): held booking as the member (source enforced, slot taken, messages held, same token = one hold), only the requester confirms (✦ tag, messages released), cancel / 15-min expiry free the slot, collection prepared without money (amount from the invoice, over-due refused, collect capability needed), «أكّد» collects with the ✦ tag, changed invoice refused, list/audit, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
