// ci:fast
// mig 20261129250000 (hub 2026-11-29): clinic_finance_day_movements lists a cancelled service with its void info, and the visit's
// credit trail. Same live reception setup as tests/day-movements-sql.cjs (a 106 service invoice paid «LIVE-CASH» in admin 1's shift).
const fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8');const cut=src.indexOf('// A legacy inventory use');
assert(cut>0&&src.includes('await boot()'),'reception-bridge.cjs setup markers moved; update this test');
const prefix=src.slice(0,cut).replace('await boot()',"await boot(['reception_finance_corrections','finance_shift_movements'])").replace("require('./helpers/reception-bridge.cjs')",'require('+JSON.stringify(path.join(__dirname,'helpers','reception-bridge.cjs'))+')');
const body=`
const q=(sql,args)=>owner(sql,args);const rd=f=>require('fs').readFileSync(f,'utf8');
await db.exec('reset role');await db.exec(rd('supabase/migrations/20261126220000_day_movements.sql'));
const M=rd('supabase/migrations/20261129250000_day_movements_void_credit.sql'),R=rd('supabase/rollbacks/20261129250000_day_movements_void_credit.rollback.sql');
await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
const inv=s.invoices[0].id;const iv=(await q('select * from clinic_reception.invoices where id=$1',[inv]))[0];
// before any void: unchanged shape, no credit, 'void' null
await as(1);let d=await call('clinic_finance_day_movements',[]);let v=d.visits.find(x=>x.id===iv.visit_id);assert(v,'visit listed');
assert.equal(v.credit,null);assert.equal(v.services.find(x=>x.finance_invoice_id!==undefined&&x.void===null)!==undefined,true);
const pre=+(await q("select -clinic_reception.balance($1,'2150','patient_id',$2) b",[live,iv.patient_id]))[0].b;const paid=+v.services.reduce((t,x)=>t+ +x.collected_here,0);assert(paid>0);
// the service is voided (approved «إلغاء خدمة اتدخلت بالغلط»): order cancelled, paid part → patient credit (2150)
const rq=(await q("insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,payload,reason,evidence,status,created_by,reviewed_by,review_note) values($1,'service_void',$2,$3,'{}','الكشف اتسجل غلط','-','approved',$4,$5,'تمام') returning id",[live,inv,paid,id(1),id(3)]))[0].id;
await q("update clinic_reception.orders set status='cancelled' where id=$1",[iv.order_id]);
const je=(await q("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values($1,'service_void_credit',$2,'x',jsonb_build_object('patient_id',$3::text,'invoice_id',$4::text),$5) returning id",[live,rq,iv.patient_id,inv,id(3)]))[0].id;
await q("insert into clinic_reception.journal_lines values($1,'4192',$2,0),($1,'2150',0,$2)",[je,paid]);
// part of the credit used later on an invoice of the same patient
await q("insert into clinic_reception.allocations(workspace_id,invoice_id,source,amount,created_at) values($1,$2,'credit',40,now()+interval '1 minute')",[live,inv]);
const je2=(await q("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values($1,'credit_apply',gen_random_uuid(),'x',jsonb_build_object('patient_id',$2::text,'invoice_id',$3::text),$4) returning id",[live,iv.patient_id,inv,id(1)]))[0].id;
await q("insert into clinic_reception.journal_lines values($1,'2150',40,0),($1,'1122',0,40)",[je2]);
await as(1);d=await call('clinic_finance_day_movements',[]);v=d.visits.find(x=>x.id===iv.visit_id);assert(v,'still listed');
const sv=v.services.find(x=>x.id===iv.order_id);assert(sv,'the cancelled service is listed now');assert.equal(sv.status,'cancelled');
assert.equal(+sv.collected_here,paid,'its receipt stays «collected here»');assert(sv.payments.length>=1);
assert.equal(sv.void.reason,'الكشف اتسجل غلط');assert(sv.void.by&&sv.void.approved_by&&sv.void.at,'who asked / approved / when');assert.equal(+sv.void.to_credit,paid);
assert.equal(+v.credit.to_credit,paid);assert.equal(v.credit.uses.length,1);assert.equal(+v.credit.uses[0].amount,40);assert(v.credit.uses[0].visit_no!=null&&v.credit.uses[0].service);
assert.equal(+v.credit.balance,+(pre+paid-40).toFixed(2),'patient credit balance now (earlier credit + this − used)');
// scope unchanged: another employee sees nothing; read-only
await as(4);assert.equal((await call('clinic_finance_day_movements',[])).visits.length,0);
await db.exec('reset role');await db.exec('begin read only');await as(1);await call('clinic_finance_day_movements',[]);await db.exec('reset role');await db.exec('rollback');
// rollback restores the old definition (cancelled service hidden again)
await db.exec(R);await as(1);d=await call('clinic_finance_day_movements',[]);v=d.visits.find(x=>x.id===iv.visit_id);
assert(!v||(!v.services.some(x=>x.id===iv.order_id)&&v.credit===undefined),'old shape back');
await db.exec('reset role');assert.equal((await db.query("select to_regclass('clinic_finance.day_movements_saved_defs') t")).rows[0].t,null);
await db.exec('reset role');await db.exec(M);
await db.close();console.log('PASS day movements void/credit: cancelled service listed with receipt + reason/asked/approved/at + to_credit; visit credit trail (to_credit, uses, balance); scope + read-only unchanged; re-apply refused; rollback restores; re-apply after rollback works.');})().catch(e=>{console.error(e);process.exit(1);});`;
const file=path.join(require('os').tmpdir(),'day-movements-void-run-'+process.pid+'.cjs');
fs.writeFileSync(file,prefix+body);try{require(file);}finally{setTimeout(()=>{try{fs.unlinkSync(file);}catch(_){}},0);}
