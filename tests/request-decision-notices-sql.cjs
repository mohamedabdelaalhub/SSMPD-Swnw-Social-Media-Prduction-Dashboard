// ci:fast
// 20261205400000 «إشعار بقرار الطلب» (owner 2026-12-05 «ظبط الإشعار باعتماد الطلبات»). PGlite, the real reception functions:
//  - a RECEPTION member (admin 3) asks for a 20% discount → a manager (admin 1) rejects it with discount_review → admin 3's bell
//    (personal_home_inbox) shows «طلبك (خصم 20% — <service> — <patient>) اترفض من <name> — HH:MM: …»;
//  - a clinic_reception.requests row (any kind) approved → «… اتقبل من …»; rejected with a note → the note is in the text;
//  - the decider deciding their own request → no notice; the same status written again → no duplicate;
//  - RLS: admin 1 doesn't see admin 3's notices; clinic_reception_decision_notice(id) → own only, marks read (bell «read»);
//  - the trigger never blocks a decision (a broken lookup is swallowed); rollback restores the bell and removes everything.
const boot=require('./helpers/reception.cjs'),assert=require('node:assert/strict'),fs=require('fs'),{randomUUID}=require('crypto');
const MIG='supabase/migrations/20261205400000_request_decision_notices.sql',RB='supabase/rollbacks/20261205400000_request_decision_notices.rollback.sql';
(async()=>{const {db,rpc,id,as}=await boot(['reception_services_packages','reception_contracts_controls']);
 await db.exec('reset role');
 await db.exec(`create schema if not exists clinic_finance;alter table admins add column if not exists name text;update admins set name=case role when 'reception' then 'موظفة استقبال' else 'مدير تجريبي' end;
  create table public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));grant select,insert on public.personal_notice_reads to authenticated;
  create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$select jsonb_build_object('notices','[]'::jsonb,'unread',0,'limited',false)$$;
  grant execute on function public.personal_home_inbox() to authenticated;`);
 await as(1);const ws=await rpc('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
 const cmd=(p_action,p_payload)=>rpc('clinic_reception_command',{p_workspace:ws,p_action,p_payload,p_token:randomUUID()});
 let data=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});
 const provider=data.providers[0].id,dept=data.providers[0].department,patient=data.patients[0];
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('service',{code:'LSR',name:'ليزر تجريبي',department:dept,price:500,minutes:15,bom:[]});
 data=await rpc('clinic_reception_snapshot',{p_workspace:ws,p_from:day,p_to:day});const svc=data.services.find(x=>x.code==='LSR').id;
 await cmd('availability',{provider_id:provider,starts_at:day+'T05:00Z',ends_at:day+'T20:00Z'});
 const appt=(await cmd('book',{patient_id:patient.id,provider_id:provider,service_id:svc,starts_at:day+'T08:00Z'})).id;const visit=(await cmd('arrive',{id:appt})).id;
 await db.exec('reset role');await db.exec(fs.readFileSync(MIG,'utf8'));
 await assert.rejects(()=>db.exec(fs.readFileSync(MIG,'utf8')),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const order=(await db.query('select id from clinic_reception.orders where visit_id=$1',[visit])).rows[0].id;
 const inbox=async n=>{await as(n);return (await db.query('select public.personal_home_inbox() v')).rows[0].v;};
 // 1) discount request by reception → rejected by the manager
 await as(3);await cmd('discount',{id:order,percent:20,reason:'عميل قديم'});
 await db.exec('reset role');const dr=(await db.query("select id,status from clinic_reception.discount_requests where order_id=$1",[order])).rows[0];assert.equal(dr.status,'pending');
 await as(1);await cmd('discount_review',{id:dr.id,approve:false});
 let box=await inbox(3);assert.equal(box.notices.length,1);let n=box.notices[0];
 assert.equal(n.type,'rq_decision');assert.match(n.key,/^rqd:/);assert.equal(n.read,false);assert.equal(box.unread,1);
 const hm=new Intl.DateTimeFormat('en-GB',{timeZone:'Africa/Cairo',hour:'2-digit',minute:'2-digit',hour12:false}).format(new Date());
 assert.match(n.message,new RegExp('^طلبك \\(خصم 20% — ليزر تجريبي — '+patient.name.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')+'.*\\) اترفض من مدير تجريبي — \\d\\d:\\d\\d: من غير سبب مكتوب$'));
 assert.ok(n.message.includes(hm.slice(0,2)),'Cairo time');
 assert.equal((await inbox(1)).notices.length,0,'the decider gets nothing');
 // 2) a generic request (clinic_reception.requests) approved / rejected with a note
 await db.exec('reset role');
 const inv=(await db.query("select id from clinic_reception.invoices where visit_id=$1 limit 1",[visit])).rows[0]||null;
 const mk=async(kind,amount,by)=>(await db.query(`insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,created_by) values($1,$2,$3,$4,$5,'سبب','مرجع',$6) returning id`,[ws,kind,inv?inv.id:null,amount,JSON.stringify({visit_id:visit,appointment_id:appt}),by])).rows[0].id;
 const r1=await mk('expense',150,id(3)),r2=await mk('refund',90,id(3)),r3=await mk('expense',10,id(1));
 await db.query("update clinic_reception.requests set status='approved',reviewed_by=$2 where id=$1",[r1,id(1)]);
 await db.query("update clinic_reception.requests set status='rejected',reviewed_by=$2,review_note='مفيش إيصال' where id=$1",[r2,id(1)]);
 await db.query("update clinic_reception.requests set status='approved',reviewed_by=$2 where id=$1",[r3,id(1)]);   // own request → nothing
 await db.query("update clinic_reception.requests set status='approved',reviewed_by=$2 where id=$1",[r1,id(1)]);   // same status again → no duplicate
 box=await inbox(3);assert.equal(box.notices.length,3);assert.equal(box.unread,3);
 const msgs=box.notices.map(x=>x.message);
 assert.ok(msgs.some(m=>/^طلبك \(مصروف — .*150\.00 ج.*\) اتقبل من مدير تجريبي — \d\d:\d\d$/.test(m)),msgs.join('\n'));
 assert.ok(msgs.some(m=>/^طلبك \(استرداد فلوس — .*90\.00 ج.*\) اترفض من مدير تجريبي — \d\d:\d\d: مفيش إيصال$/.test(m)),msgs.join('\n'));
 assert.equal((await inbox(1)).notices.length,0);
 // 3) RLS + open one notice (own only), marks read
 await as(1);assert.equal((await db.query('select count(*)::int c from public.request_decision_notices')).rows[0].c,0,'RLS: not mine');
 const target=box.notices.find(x=>/اترفض/.test(x.message)&&/استرداد/.test(x.message));
 await assert.rejects(()=>rpc('clinic_reception_decision_notice',{p_id:target.id}),/مش ليك/);
 await as(3);assert.equal((await db.query('select count(*)::int c from public.request_decision_notices')).rows[0].c,3,'RLS: mine');
 const one=await rpc('clinic_reception_decision_notice',{p_id:target.id});
 assert.equal(one.decision,'rejected');assert.equal(one.note,'مفيش إيصال');assert.equal(one.appointment_id,appt);assert.equal(one.day,day);assert.equal(one.visit_id,visit);
 box=await inbox(3);assert.equal(box.unread,2);assert.equal(box.notices.find(x=>x.id===target.id).read,true);
 await assert.rejects(()=>db.query("insert into public.request_decision_notices(recipient_admin_id,source,source_id,decision,kind_label) values($1,'x',$1,'approved','x')",[id(3)]),/permission denied/);
 // 4) never blocks a decision: a broken lookup is swallowed
 await db.exec('reset role');await db.exec('alter function clinic_reception.decision_patient_label(uuid) rename to decision_patient_label_x');
 const r4=await mk('fund',5,id(3));await db.query("update clinic_reception.requests set status='approved',reviewed_by=$2 where id=$1",[r4,id(1)]);
 assert.equal((await db.query("select status from clinic_reception.requests where id=$1",[r4])).rows[0].status,'approved','decision saved');
 await db.exec('alter function clinic_reception.decision_patient_label_x(uuid) rename to decision_patient_label');
 // 5) rollback
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.equal((await db.query("select to_regclass('public.request_decision_notices') t")).rows[0].t,null);
 assert.equal((await db.query("select count(*)::int c from pg_trigger where tgname='trg_request_decision_notify'")).rows[0].c,0);
 assert.equal((await db.query("select to_regprocedure('clinic_finance.home_inbox_before_request_decisions()') f")).rows[0].f,null);
 box=await inbox(3);assert.deepEqual(box,{notices:[],unread:0,limited:false},'bell back to the original');
 const LIVE=fs.readFileSync('tests/request-decision-notices-live-rollback.sql','utf8'),M=fs.readFileSync(MIG,'utf8');
 assert.ok(LIVE.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()),'live test carries the migration body');assert.match(LIVE.trim(),/rollback;$/);
 console.log('PASS request-decision notices: reception discount rejected → bell notice «… اترفض من …: السبب»; requests approved / rejected with note; own decision / repeat → none; RLS own only; open marks read; never blocks; rollback clean.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
