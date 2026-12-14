// ci:fast
// 20261214200000 «غيّر الخدمة / دكتور تاني» on an OPEN visit (owner 2026-12-14: no restrictions before «إنهاء»). PGlite with the real
// reception migrations, as a RECEPTION user (execute right):
//  * order_provider: a waiting service moves to another doctor of its department in place (price kept, audited); a doctor who does
//    not serve the service → the scope refusal; the same doctor → refused;
//  * order_swap: ONE transaction = the existing order_cancel («تغيير الخدمة إلى …») + order_add; replay with the same token returns
//    the same result; a failing add (doctor not serving the new service) leaves the old service untouched;
//  * an executed service and a finished visit are refused (those go through the after-finish approvals);
//  * every other action passes through unchanged; double apply refused; the rollback restores the previous command exactly.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception.cjs'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20261214200000_open_visit_service_change.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261214200000_open_visit_service_change.rollback.sql','utf8');
{const L=fs.readFileSync('tests/open-visit-service-change-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const cairoDay=t=>new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(t);
(async()=>{
 const {db,rpc,as,id}=await boot(['reception_services_packages','reception_contracts_controls','reception_booking_qty_continuation_no_answer','reception_booking_confirm_duration','reception_weekly_schedule_walk_in']);
 const owner=async(sql,p)=>{await db.exec('reset role');const r=await db.query(sql,p);await as(3);return r;};
 await db.exec('reset role');
 // doctor-scope helpers of 20261126050000 (not in this reduced boot): same department = serves
 const has=async sig=>(await db.query('select to_regprocedure($1) r',[sig])).rows[0].r!==null;
 if(!(await has('clinic_reception.today()')))await db.exec("create function clinic_reception.today() returns date language sql stable as $b$select (now() at time zone 'Africa/Cairo')::date$b$");
 if(!(await has('clinic_reception.provider_serves_code(uuid,text,text,date)')))await db.exec("create function clinic_reception.provider_serves_code(p uuid,d text,c text,t date) returns boolean language sql stable as $b$select exists(select 1 from clinic_reception.providers where id=p and department=d)$b$");
 if(!(await has('clinic_reception.scope_refusal(uuid,text,text,text)')))await db.exec("create function clinic_reception.scope_refusal(p uuid,d text,c text,f text) returns text language sql stable as $b$select f$b$");
 const before=(await db.query("select pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d;
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 await as(1);const w=await rpc('clinic_reception_bootstrap');const today=cairoDay(new Date());
 const at=hhmm=>{const [h,m]=hhmm.split(':').map(Number);return new Date(Date.UTC(+today.slice(0,4),+today.slice(5,7)-1,+today.slice(8,10),h-2,m)).toISOString();};
 const cmd=(a,p,t)=>rpc('clinic_reception_command',{p_workspace:w,p_action:a,p_payload:p,p_token:t||randomUUID()});
 let snap=await rpc('clinic_reception_snapshot',{p_workspace:w,p_from:today,p_to:today});
 const P1=snap.providers[0],svc=snap.services.find(s=>s.code==='CONSULT')||snap.services[0];
 await cmd('member',{admin_id:id(3),capabilities:['view','book','execute','collect']});
 await cmd('availability',{provider_id:P1.id,starts_at:at('00:05'),ends_at:at('23:55')});
 await db.exec('reset role');
 const P2=(await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch,active) values($1,'دكتور تاني',$2,'حدائق الأهرام',true) returning id",[w,P1.department])).rows[0].id;
 const PX=(await db.query("insert into clinic_reception.providers(workspace_id,name,department,branch,active) values($1,'دكتور قسم تاني','قسم تجربة آخر','حدائق الأهرام',true) returning id",[w])).rows[0].id;
 const S2=(await db.query("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes,active) values($1,'SW2','خدمة تانية تجربة',$2,250,20,true) returning id",[w,P1.department])).rows[0].id;
 const SX=(await db.query("insert into clinic_reception.services(workspace_id,code,name,department,price,minutes,active) values($1,'SWX','خدمة قسم تاني',$2,300,20,true) returning id",[w,'قسم تجربة آخر'])).rows[0].id;
 await as(3);
 const ap=(await cmd('book',{patient_id:snap.patients[0].id,provider_id:P1.id,service_id:svc.id,starts_at:at('20:00')})).id;await cmd('arrive',{id:ap});
 const visit=(await owner('select id from clinic_reception.visits where appointment_id=$1',[ap])).rows[0].id;
 let o=(await owner("select * from clinic_reception.orders where visit_id=$1 and status='ordered'",[visit])).rows[0];
 if(!o){await cmd('order_add',{visit_id:visit,service_id:svc.id,provider_id:P1.id});o=(await owner("select * from clinic_reception.orders where visit_id=$1 and status='ordered'",[visit])).rows[0];}
 assert(o,'a waiting service on the open visit');
 // order_provider
 await assert.rejects(()=>cmd('order_provider',{order_id:o.id,provider_id:P1.id}),/نفس الدكتور/);
 await assert.rejects(()=>cmd('order_provider',{order_id:o.id,provider_id:PX}),/مش بيعمل الخدمة/);
 const mv=await cmd('order_provider',{order_id:o.id,provider_id:P2});assert.equal(mv.provider_id,P2);
 let o2=(await owner('select * from clinic_reception.orders where id=$1',[o.id])).rows[0];assert.equal(o2.provider_id,P2);assert.equal(Number(o2.price),Number(o.price),'price kept');assert.equal(o2.status,'ordered');
 assert.equal((await owner("select count(*)::int n from clinic_reception.audit where action='order_provider' and entity_id=$1",[o.id])).rows[0].n,1,'audited');
 // #1443 / #1447 (when present): a pending / approved relief blocks the change; a doctor change re-applies the waiver terms
 await db.exec('reset role');await db.exec(`create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid(),order_id uuid,status text);
  create table public.term_calls(order_id uuid);
  create function clinic_reception.line_relief_term_apply(p uuid) returns void language sql as $b$ insert into public.term_calls values (p) $b$;
  grant all on public.term_calls to authenticated;`);await as(3);
 const rel=(await owner("insert into clinic_reception.line_reliefs(order_id,status) values($1,'approved') returning id",[o.id])).rows[0].id;
 await assert.rejects(()=>cmd('order_provider',{order_id:o.id,provider_id:P1.id}),/خصم استثنائي أو تنازل طبيب/);
 await assert.rejects(()=>cmd('order_swap',{order_id:o.id,service_id:S2}),/خصم استثنائي أو تنازل طبيب/);
 await owner("update clinic_reception.line_reliefs set status='cancelled' where id=$1",[rel]);
 await cmd('order_provider',{order_id:o.id,provider_id:P1.id});assert.equal((await owner('select count(*)::int n from public.term_calls where order_id=$1',[o.id])).rows[0].n,1,'waiver terms re-applied after a doctor change');
 await cmd('order_provider',{order_id:o.id,provider_id:P2});
 // order_swap: atomic failure first (new service of another department with this doctor)
 await assert.rejects(()=>cmd('order_swap',{order_id:o.id,service_id:SX}),/راجع الخدمة وطبيبها|خدمات الدكتور|الدكتور/);
 assert.equal((await owner('select status from clinic_reception.orders where id=$1',[o.id])).rows[0].status,'ordered','failed swap leaves the old service');
 const tok=randomUUID();const sw=await cmd('order_swap',{order_id:o.id,service_id:S2},tok);
 assert.equal((await owner('select status from clinic_reception.orders where id=$1',[o.id])).rows[0].status,'cancelled','old cancelled');
 const nw=(await owner('select * from clinic_reception.orders where id=$1',[sw.order_id])).rows[0];
 assert.equal(nw.service_id,S2);assert.equal(nw.status,'ordered');assert.equal(nw.provider_id,P2,'doctor kept by default');assert.equal(Number(nw.price),250);assert.equal(nw.visit_id,visit);
 assert.match((await owner("select detail from clinic_reception.audit where action='order_swap' and entity_id=$1",[o.id])).rows[0].detail.to_service,/خدمة تانية/);
 assert.deepEqual(await cmd('order_swap',{order_id:o.id,service_id:S2},tok),sw,'same token replays');
 assert.equal((await owner("select count(*)::int n from clinic_reception.orders where visit_id=$1 and status='ordered'",[visit])).rows[0].n,1,'no extra order on replay');
 await assert.rejects(()=>cmd('order_swap',{order_id:o.id,service_id:svc.id}),/اتنفذت/,'a cancelled order is not waiting');
 // swap to another doctor explicitly
 const sw2=await cmd('order_swap',{order_id:sw.order_id,service_id:svc.id,provider_id:P1.id});
 assert.equal((await owner('select provider_id from clinic_reception.orders where id=$1',[sw2.order_id])).rows[0].provider_id,P1.id);
 // executed / finished visit refused
 await owner("update clinic_reception.orders set status='completed' where id=$1",[sw2.order_id]);
 await assert.rejects(()=>cmd('order_provider',{order_id:sw2.order_id,provider_id:P2}),/اتنفذت/);
 await owner("update clinic_reception.orders set status='ordered' where id=$1",[sw2.order_id]);
 await owner("update clinic_reception.visits set status='completed' where id=$1",[visit]);
 await assert.rejects(()=>cmd('order_swap',{order_id:sw2.order_id,service_id:S2}),/الزيارة خلصت/);
 // pass-through
 await owner("update clinic_reception.visits set status='open' where id=$1",[visit]);
 const add=await cmd('order_add',{visit_id:visit,service_id:S2,provider_id:P1.id,confirm_duplicate:true});assert(add.id,'order_add unchanged');
 // rollback exact
 await db.exec('reset role');await db.exec(RB);
 assert.equal((await db.query("select pg_get_functiondef('public.clinic_reception_command(uuid,text,jsonb,uuid)'::regprocedure) d")).rows[0].d,before,'previous command restored exactly');
 assert.equal((await db.query("select to_regprocedure('clinic_reception.command_before_open_visit_change(uuid,text,jsonb,uuid)') r")).rows[0].r,null);
 console.log('PASS «غيّر الخدمة / دكتور تاني» (open visit, reception): order_provider in place (scope refusal, same doctor refused, price kept, audited), order_swap = cancel + add in one transaction (atomic on failure, token replay, doctor kept or chosen), executed / finished refused, other actions unchanged, rollback exact');
 await db.close();
})().catch(e=>{console.error(e);process.exit(1);});
