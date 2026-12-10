// ci:fast
// 20261210700000 «تفاصيل» الحجز (public.clinic_reception_booking_details): read-only, same access as the day board.
// Who sees what: money (collected / remaining / receipts) for money_scope <> 'none' (super / GM / FM / accountant / reception);
// doctor + centre share for money_scope = 'all' only (NOT reception); a board member with no money role sees neither.
// Before arrival: the booked service + an ESTIMATED split from the active reception agreement. After execution + payment: the STORED
// orders.doctor_fee / net_revenue and the agreement rate, every receipt (method, amount, receipt no). Re-apply refused; rollback drops it.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/booking-details-db.cjs');
(async()=>{const {db,id,q,ex,book,seedPaid,ag,apply,M,det}=await boot();
 await apply();await assert.rejects(()=>ex(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // ---- before arrival ----
 const a1=await book('whatsapp');
 const sa=await det(1,a1),rc=await det(3,a1),cs=await det(6,a1),gm=await det(5,a1),acc=await det(7,a1);
 assert.equal(sa.booking.source,'whatsapp');assert.equal(sa.booking.booked_by,'موظف');assert.equal(sa.patient.phone,'01000000001');
 assert.equal(sa.services.length,1);assert.equal(sa.services[0].status,'booked');assert.equal(+sa.services[0].gross,400);
 assert.equal(sa.shares_hidden,false);assert.equal(sa.services[0].estimated,true);
 assert.equal(+sa.services[0].doctor_percent,40);assert.equal(+sa.services[0].doctor_amount,160);assert.equal(+sa.services[0].center_amount,240);assert.equal(+sa.services[0].center_percent,60);
 assert.equal(sa.share_totals.estimated,true);assert.equal(+sa.share_totals.doctor_amount,160);
 for(const [r,label] of [[gm,'GM'],[acc,'accountant']]){assert.equal(r.shares_hidden,false,label+' sees shares');assert.equal(+r.services[0].doctor_amount,160);}
 assert.equal(rc.money_hidden,false);assert.equal(rc.shares_hidden,true,'reception: no shares');
 const keys=o=>JSON.stringify(o).match(/"(doctor_amount|doctor_percent|center_amount|center_percent|share_totals)"/g);
 assert.equal(keys(rc),null,'reception gets no share key at all');assert.ok(rc.totals,'reception gets the money totals');
 assert.equal(cs.money_hidden,true);assert.equal(cs.shares_hidden,true);assert.equal(keys(cs),null);
 assert.equal(JSON.stringify(cs).match(/"(collected|remaining|receipts|totals)"/g),null,'no money role: no money keys');assert.equal(cs.patient.name,'مريض تجريبي');
 // no agreement → estimated, no_agreement
 await q(`update clinic_reception.doctor_agreements set status='rejected' where id=$1`,[ag]);
 assert.equal((await det(1,a1)).services[0].no_agreement,true);await q(`update clinic_reception.doctor_agreements set status='active' where id=$1`,[ag]);
 // ---- arrived, executed (stored fee), paid in two receipts ----
 const a2=await seedPaid();
 const s2=await det(1,a2),r2=await det(3,a2),c2=await det(6,a2);
 const x=s2.services[0];assert.equal(x.status,'completed');assert.equal(+x.gross,400);assert.equal(+x.discount,40);assert.equal(+x.due,360);
 assert.equal(+x.collected,300);assert.equal(+x.remaining,60);assert.deepEqual(x.receipts.map(r=>[r.method,+r.amount,r.receipt_no]),[['cash',200,'RC-1'],['instapay',100,'RC-2']]);
 assert.equal(x.estimated,false);assert.equal(+x.doctor_amount,144,'the STORED doctor_fee');assert.equal(+x.doctor_percent,40);assert.equal(+x.center_amount,216,'net_revenue − doctor_fee');assert.equal(+x.center_percent,60);
 assert.deepEqual([+s2.totals.due,+s2.totals.collected,+s2.totals.remaining],[360,300,60]);assert.equal(s2.visit_no!=null,true);
 assert.equal(+r2.services[0].collected,300);assert.equal(r2.services[0].receipts.length,2);assert.equal(keys(r2),null,'reception after collection: still no shares');
 assert.equal(c2.money_hidden,true);assert.equal(JSON.stringify(c2).match(/"(collected|receipts|doctor_amount)"/g),null);
 // ---- the rest of the booking: place, times, notes, messages (error CODE only), refunds + insurance for money roles ----
 await q(`alter table clinic_reception.outbox add column if not exists delivered_at timestamptz, add column if not exists last_error text`);
 await q(`insert into clinic_reception.outbox(workspace_id,appointment_id,kind,version,body,status,created_by,last_error) values((select workspace_id from clinic_reception.appointments where id=$1),$1,'reminder','v1','نص الرسالة السرّي 01000000001','approved',$2,'WA_131026 recipient 01000000001 not on WhatsApp')`,[a2,id(1)]);
 const inv2=(await q(`select i.id from clinic_reception.invoices i join clinic_reception.visits v on v.id=i.visit_id where v.appointment_id=$1`,[a2]))[0].id;
 await q(`insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,created_by) values((select workspace_id from clinic_reception.appointments where id=$1),'refund',$2,50,'{}','المريض اتأخر عليه','-',$3)`,[a2,inv2,id(3)]);
 const m1=await det(1,a2),m3=await det(3,a2),m6=await det(6,a2);
 assert.equal(m1.place.department,'جلدية');assert.equal(m1.place.branch,'حدائق الأهرام');assert.ok(m1.times.booked_at);assert.ok(m1.times.visit_opened_at);
 assert.deepEqual(m1.messages.map(x=>[x.kind,x.status,x.error_code]),[['reminder','approved','WA_131026']],'error CODE only');
 for(const r of [m1,m3,m6])assert.doesNotMatch(JSON.stringify(r.messages),/نص الرسالة|01000000001 not|recipient/,'never the message text / number');
 assert.equal(m1.services[0].executed_by,null,'executed_by null when nobody recorded');assert.equal(m1.linked.package,false);assert.ok('cancel_reason' in m1.notes);
 assert.deepEqual(m3.refunds.map(x=>[x.kind,x.status,+x.amount,x.reason]),[['refund','pending',50,'المريض اتأخر عليه']],'reception sees the refund request');assert.ok(Array.isArray(m3.insurance));
 assert.ok(m3.services[0].receipts.every(r=>'register' in r),'register per receipt');
 assert.equal(m6.refunds,undefined,'no money role: no refunds key');assert.equal(m6.insurance,undefined,'no money role: no insurance key');assert.deepEqual(m6.place,m1.place);
 assert.equal(keys(m3),null,'reception: still no share key');
 // ---- the window's buttons (owner 2026-12-10): edit = booked + 'book' (reschedule RPC gate); report = a visit, not cancelled / no-show ----
 assert.deepEqual((await det(3,a1)).actions,{edit:true,report:false},'booked: «تعديل» for a booking member');
 assert.deepEqual((await det(9,a1)).actions,{edit:false,report:false},'view-only member: no «تعديل»');
 assert.deepEqual((await det(3,a2)).actions,{edit:false,report:true},'visit: «طلب إصلاح»');assert.deepEqual((await det(9,a2)).actions,{edit:false,report:true},'report needs only view');
 await q(`update clinic_reception.appointments set status='cancelled' where id=$1`,[a1]);assert.deepEqual((await det(3,a1)).actions,{edit:false,report:false},'cancelled: neither');
 await q(`update clinic_reception.appointments set status='booked' where id=$1`,[a1]);
 // ---- access: not a member → refused; another workspace's appointment → not found ----
 await q(`insert into admins values($1,'reception',true)`,[id(8)]);await assert.rejects(()=>det(8,a1),/صلاحية/);
 await assert.rejects(()=>det(1,'00000000-0000-4000-8000-000000000000'),/الحجز مش موجود/);
 // ---- rollback ----
 await ex(fs.readFileSync('supabase/rollbacks/20261210700000_reception_booking_details.rollback.sql','utf8'));
 assert.equal((await q(`select to_regprocedure('public.clinic_reception_booking_details(uuid,uuid)') f`))[0].f,null);
 console.log('PASS clinic_reception_booking_details: booked → estimated split from the agreement (super/GM/accountant), executed → stored doctor_fee + net_revenue − fee, receipts with method + receipt no; reception: money yes, shares NO (no key at all); customer service: no money, no shares; non-member refused; re-apply refused; rollback drops it.');
})().catch(e=>{console.error(e);process.exit(1);});
