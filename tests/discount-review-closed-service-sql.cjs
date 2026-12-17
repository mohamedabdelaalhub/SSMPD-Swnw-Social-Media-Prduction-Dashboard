// ci:fast
// 20261218100000 (owner bug 2026-12-18, visit 634): a pending «خصم 20%» on a line cancelled afterwards could be neither approved nor
// rejected («الخدمة لم تعد قابلة للخصم» for both) — stuck in the approvals list. PGlite with the real reception service functions:
// before = both refused; after = «رفض» closes it (the order untouched), «اعتماد» says what to do; an open line still approves; double
// apply refused; the rollback brings back the exact previous body. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20261218100000_discount_review_closed_service.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218100000_discount_review_closed_service.rollback.sql','utf8');
{const L=fs.readFileSync('tests/discount-review-closed-service-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages']);const w=await rpc('clinic_reception_bootstrap');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:randomUUID()});
 const s0=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:'2026-01-01',p_to:'2026-01-01'});const provider=s0.providers[0].id;
 await cmd('member',{admin_id:id(2),capabilities:['view','book','execute','collect']});await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect','review','finance_review']});
 const service=(await cmd('service',{code:'S-INJ',name:'حقنة عضل تجربة',department:s0.providers[0].department,price:50,minutes:10,bom:[]})).id;
 await db.exec('reset role');
 const ap=(await db.query(`insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,now(),now()+interval '10 min','arrived',$5) returning id`,[w,s0.patients[0].id,provider,service,id(1)])).rows[0].id;
 const visit=(await db.query(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,opened_by) values($1,$2,$3,'open',$4) returning id`,[w,ap,s0.patients[0].id,id(1)])).rows[0].id;
 const order=async()=>{await db.exec('reset role');const o=(await db.query(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,created_by) values($1,$2,$3,$4,50,'{"name":"حقنة"}',$5) returning id`,[w,visit,service,provider,id(1)])).rows[0].id;return o;};
 const request=async o=>{await as(2);await cmd('discount',{id:o,percent:20,reason:'حقن يومية متفق عليها'});await db.exec('reset role');return (await db.query('select id from clinic_reception.discount_requests where order_id=$1',[o])).rows[0].id;};
 const review=async(r,approve)=>{await as(3);return cmd('discount_review',{id:r,approve,note:'راجعت'});};
 const st=async r=>{await db.exec('reset role');return (await db.query('select status from clinic_reception.discount_requests where id=$1',[r])).rows[0].status;};
 // the visit-634 shape: request, then the line is cancelled
 const o1=await order(),r1=await request(o1);await as(2);await cmd('order_cancel',{id:o1,reason:'اتلغت'});
 await assert.rejects(()=>review(r1,true),/الخدمة لم تعد قابلة للخصم/,'before: approve refused');
 await assert.rejects(()=>review(r1,false),/الخدمة لم تعد قابلة للخصم/,'before: even «رفض» refused (the bug)');
 await db.exec('reset role');const before=(await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 await assert.rejects(()=>review(r1,true),/اتلغت أو اتنفذت.*ارفض الطلب/,'after: approve explains what to do');
 assert.equal(await st(r1),'pending');
 await review(r1,false);assert.equal(await st(r1),'rejected','after: «رفض» closes it');
 await db.exec('reset role');const ord=(await db.query('select status,discount from clinic_reception.orders where id=$1',[o1])).rows[0];assert.equal(ord.status,'cancelled');assert.equal(+ord.discount,0,'order untouched');
 // an open line still approves; the requester still can't review it
 const o2=await order(),r2=await request(o2);await as(2);await assert.rejects(()=>cmd('discount_review',{id:r2,approve:true}));
 await review(r2,true);assert.equal(await st(r2),'approved');await db.exec('reset role');assert.equal(+(await db.query('select discount from clinic_reception.orders where id=$1',[o2])).rows[0].discount,20);
 // rollback exact
 await db.exec(RB);const after=(await db.query("select pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;assert.equal(after,before,'rollback exact');
 assert.equal((await db.query("select to_regclass('clinic_reception.discount_review_saved_defs') r")).rows[0].r,null);
 console.log('PASS discount review on a closed line: before both refused; after «رفض» closes it (order untouched) and «اعتماد» explains; open line approves (not by the requester); double apply refused; rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
