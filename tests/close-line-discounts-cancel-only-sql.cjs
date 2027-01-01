// ci:fast
// 20261218130000 hotfix (finance-audit R6): a pending discount must NOT be auto-closed when its line is COMPLETED (the patient would be
// billed full price) — only when the line is cancelled, or its service swapped while waiting. PGlite with the real reception functions,
// 20261218100000 applied first (the bug reproduced), then the hotfix; double apply refused; rollback exact. Sample data only.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const M1=fs.readFileSync('supabase/migrations/20261218100000_discount_review_closed_service.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261218130000_close_line_discounts_cancel_only.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218130000_close_line_discounts_cancel_only.rollback.sql','utf8');
{const L=fs.readFileSync('tests/close-line-discounts-cancel-only-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
(async()=>{const {db,as,rpc,id}=await boot(['reception_services_packages']);const w=await rpc('clinic_reception_bootstrap');
 const cmd=(a,p)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:randomUUID()});
 const s0=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:'2026-01-01',p_to:'2026-01-01'});const provider=s0.providers[0].id;
 await cmd('member',{admin_id:id(2),capabilities:['view','book','execute','collect']});
 const service=(await cmd('service',{code:'S-INJ',name:'حقنة عضل تجربة',department:s0.providers[0].department,price:50,minutes:10,bom:[]})).id;
 await db.exec('reset role');
 const s2=(await db.query("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes) select workspace_id,'S-INJ2','حقنة تانية',department,60,10 from clinic_reception.services where id=$1 returning id",[service])).rows[0].id;
 const ap=(await db.query(`insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,starts_at,ends_at,status,created_by) values($1,$2,$3,$4,now(),now()+interval '10 min','arrived',$5) returning id`,[w,s0.patients[0].id,provider,service,id(1)])).rows[0].id;
 const visit=(await db.query(`insert into clinic_reception.visits(workspace_id,appointment_id,patient_id,status,opened_by) values($1,$2,$3,'open',$4) returning id`,[w,ap,s0.patients[0].id,id(1)])).rows[0].id;
 const line=async()=>{await db.exec('reset role');return (await db.query(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,provider_id,price,snapshot,created_by) values($1,$2,$3,$4,50,'{"name":"حقنة"}',$5) returning id`,[w,visit,service,provider,id(1)])).rows[0].id;};
 const request=async o=>{await as(2);await cmd('discount',{id:o,percent:20,reason:'حقن يومية متفق عليها'});await db.exec('reset role');return (await db.query('select id from clinic_reception.discount_requests where order_id=$1',[o])).rows[0].id;};
 const st=async r=>{await db.exec('reset role');return (await db.query('select status,review_note from clinic_reception.discount_requests where id=$1',[r])).rows[0];};
 const complete=o=>db.query("update clinic_reception.orders set status='completed' where id=$1",[o]);
 await db.exec('reset role');await db.exec(M1);
 // the bug (R6): completing the line auto-rejected its pending discount
 let o=await line(),r=await request(o);await complete(o);assert.equal((await st(r)).status,'rejected','before the hotfix: completed → closed (the bug)');
 await db.exec('reset role');const before=(await db.query("select pg_get_functiondef('clinic_reception.close_line_discounts()'::regprocedure) d")).rows[0].d;
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 o=await line();r=await request(o);await complete(o);let x=await st(r);assert.equal(x.status,'pending','after: a completed line keeps its pending discount');assert.equal(x.review_note,null);
 o=await line();r=await request(o);await db.query("update clinic_reception.orders set status='cancelled' where id=$1",[o]);x=await st(r);assert.equal(x.status,'rejected');assert.equal(x.review_note,'اتقفل — الخدمة اتلغت','cancelled still closes');
 o=await line();r=await request(o);await db.query("update clinic_reception.orders set service_id=$1 where id=$2",[s2,o]);x=await st(r);assert.equal(x.status,'rejected');assert.equal(x.review_note,'اتقفل — الخدمة اتغيّرت','swapped while waiting still closes');
 o=await line();r=await request(o);await db.query("update clinic_reception.orders set status='completed',service_id=$1 where id=$2",[s2,o]);assert.equal((await st(r)).status,'pending','completed (even with a service change) never closes');
 await db.exec(RB);assert.equal((await db.query("select pg_get_functiondef('clinic_reception.close_line_discounts()'::regprocedure) d")).rows[0].d,before,'rollback exact');
 assert.equal((await db.query("select to_regclass('clinic_reception.close_line_discounts_saved_defs') r")).rows[0].r,null);
 console.log('PASS close_line_discounts hotfix: completed line keeps its pending discount (bug reproduced first); cancelled / swapped-while-waiting still close; double apply refused; rollback exact');
})().catch(e=>{console.error(e);process.exit(1);});
