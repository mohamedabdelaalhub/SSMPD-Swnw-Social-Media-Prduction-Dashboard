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
 // ---- access: not a member → refused; another workspace's appointment → not found ----
 await q(`insert into admins values($1,'reception',true)`,[id(8)]);await assert.rejects(()=>det(8,a1),/صلاحية/);
 await assert.rejects(()=>det(1,'00000000-0000-4000-8000-000000000000'),/الحجز مش موجود/);
 // ---- rollback ----
 await ex(fs.readFileSync('supabase/rollbacks/20261210700000_reception_booking_details.rollback.sql','utf8'));
 assert.equal((await q(`select to_regprocedure('public.clinic_reception_booking_details(uuid,uuid)') f`))[0].f,null);
 console.log('PASS clinic_reception_booking_details: booked → estimated split from the agreement (super/GM/accountant), executed → stored doctor_fee + net_revenue − fee, receipts with method + receipt no; reception: money yes, shares NO (no key at all); customer service: no money, no shares; non-member refused; re-apply refused; rollback drops it.');
})().catch(e=>{console.error(e);process.exit(1);});
