// ci:fast
// 20261223230000 (owner 2026-12-23 «ماشي»): a colleague in the same branch pays a waiting cash refund from their own open drawer.
// The REAL reception ↔ finance bridge: a real visit, receipt, «إلغاء واسترداد» of a performed service, and the one approval that pays it.
const fs=require('fs'),path=require('path'),assert=require('assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8'),cut=src.indexOf('// A legacy inventory use');assert(cut>0,'reception-bridge.cjs setup markers moved');
const helpers=JSON.stringify(path.join(__dirname,'helpers')+path.sep);
const prefix=src.slice(0,cut).replace("require('./helpers/reception-bridge.cjs')",'require('+helpers+"+'reception-bridge.cjs')");
const body=async(b,v)=>{const {db,as,owner,key,id,call}=b,{live,cmd,provider,date,loc}=v,Q=async(s,a)=>(await db.query(s,a)).rows;
 const bridge=require.resolve('./helpers/reception-bridge.cjs');require.cache[bridge].exports=async()=>b;
 await db.exec('reset role');
 const x=await require('./helpers/simple-shifts.cjs')(),{mig,open,B,B2,r1,r2,r3,rs,main}=x;
 const one=async(q,a=[])=>(await owner(q,a))[0],hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]);
 const fnText=(file,name)=>{const t=mig(file),a=t.indexOf('create function '+name+'('),o=t.indexOf('$$',a);assert(a>0,name);return t.slice(a,t.indexOf('$$;',o+2)+3);};
 await db.exec('reset role');for(const [f,n] of [['20261204090000','clinic_reception.credit_free'],['20261204090000','clinic_reception.visit_owed'],['20261205100000','clinic_reception.order_patient_estimate']])await db.exec(fnText(f,n));
 await db.exec("alter table clinic_reception.appointments add column if not exists payer_kind text, add column if not exists payer_pending boolean not null default false, add column if not exists patient_owner_provider_id uuid, add column if not exists referrer_kind text, add column if not exists referrer_provider_id uuid");
 if(!(await Q("select to_regprocedure('clinic_reception.sync_native_links(uuid)') r"))[0].r)await db.exec(fnText('20261017130324','clinic_reception.sync_native_links'));
 for(const i of ['shifts_register_id_idx','shifts_workspace_id_cashier_id_idx'])await db.exec('drop index if exists clinic_reception.'+i);   // live: 20261123140000
 await db.exec(mig('20261115240000'));await db.exec(mig('20261214180000'));await db.exec(mig('20261216110000'));
 // what cancel_refund needs around it (the same stand-ins as tests/cancel-refund-sql.cjs)
 const nt=mig('20261103_'),ca=nt.indexOf('create or replace function public.clinic_reception_message_claim'),ka=nt.indexOf('alter table clinic_reception.outbox add constraint outbox_kind_check');
 await db.exec('alter table clinic_reception.outbox drop constraint if exists outbox_kind_check;'+nt.slice(ka,nt.indexOf(';',ka)+1));await db.exec(nt.slice(ca,nt.indexOf('$$;',ca)+3));
 await db.exec("create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table if not exists public.admin_branches(admin_id uuid,branch_id uuid,primary key(admin_id,branch_id));create table if not exists clinic_reception.queue_entries(id uuid primary key default gen_random_uuid(),appointment_id uuid,status text check(status in ('waiting','called','in_service','done','cancelled')),updated_by uuid,updated_at timestamptz);create table if not exists clinic_reception.order_done(order_id uuid primary key,visit_id uuid,replayed_at timestamptz);alter table public.task_notifications alter column task_id drop not null");
 await db.exec("create or replace function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $f$declare x jsonb;begin if not coalesce(clinic_finance.allowed('review'),false) then return jsonb_build_object('visible',false);end if;select coalesce(jsonb_agg(jsonb_build_object('source','rx_request','kind',r.kind,'id',r.id,'amount',r.amount)),'[]') into x from clinic_reception.requests r where r.status='pending';return jsonb_build_object('visible',true,'requests',x,'counts',jsonb_build_object('requests',jsonb_array_length(x),'total',jsonb_array_length(x)));end$f$");
 await db.exec(mig('20261218473000'));await db.exec(mig('20261222110000'));
 await db.exec(mig('20261223120000'));await db.exec(mig('20261223140000'));
 await db.exec("set session_replication_role=replica;update clinic_finance.registers set operation_mode='both' where treasury_kind='collection';set session_replication_role=origin");
 const M=mig('20261223230000'),RB=fs.readFileSync('supabase/rollbacks/20261223230000_simple_shifts_refund_colleague.rollback.sql','utf8');
 const shape=async()=>{await db.exec('reset role');return JSON.stringify(await Q(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text||prosecdef::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','clinic_reception','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','clinic_reception','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal order by 1,2`));};
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const f of ['clinic_reception.refund_take(uuid,uuid,uuid)','clinic_reception.refund_take_shift(uuid,uuid)','clinic_reception.refund_take_json(clinic_reception.cancel_refunds)','clinic_reception.refund_take_inbox(uuid)','clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds)'])assert.equal((await Q("select has_function_privilege('authenticated',$1,'execute') p",[f]))[0].p,false,f);

 // the live dry-run: the same body, and it passes here (rolled back) on a database without the file
 const dry=async()=>{const T=fs.readFileSync('tests/simple-shifts-refund-colleague-live-rollback.sql','utf8');assert.equal(T.split('-- >>> body 20261223230000 >>>\n')[1].split('\n-- <<< body 20261223230000')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
  await db.exec('reset role;alter table public.patients add column if not exists age int;update public.admins set user_id=id');
  // live's own patient rules (name of two words, letters only; phone; age) run in the dry-run too: a fixture they refuse fails here first
  const PS=mig('20261017224904'),cut=(a,z)=>PS.slice(PS.indexOf(a),PS.indexOf(z,PS.indexOf(a)));await db.exec('reset role;create schema if not exists psychcare;'+cut('create function psychcare.phone(','create function psychcare.patient_basics_guard')+cut('create function psychcare.patient_basics_guard','-- A restrictive policy'));
  await assert.rejects(()=>db.exec("insert into public.patients(full_name,phone,age) values('مريض تجربة (x)','01000000009',30)"),/كلمتين/);
  const my=(await Q("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d"))[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");// live's guard on public.admins too: a role or an active flag never changes after the insert
  const GA=mig('20261107180000'),had=(await Q("select to_regprocedure('public.is_super()') r"))[0].r;if(!had)await db.exec("create function public.is_super() returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role='super_admin')$$");
  await db.exec(GA.slice(GA.indexOf('create or replace function public.guard_admin_changes()'),GA.indexOf('commit;')>0?GA.indexOf('commit;'):undefined));await assert.rejects(()=>db.exec("update public.admins set role='general_manager' where role='reception'"),/بتغيير الدور/);
  const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec('drop trigger admins_guard on public.admins;drop function public.guard_admin_changes();'+(had?'':'drop function public.is_super()'));await db.exec(my);await db.exec('drop trigger patient_basics_guard on public.patients;drop schema psychcare cascade');assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,10);};
 const cash=async s=>Number((await one('select clinic_finance.shift_cash($1) c',[s])).c),sync=()=>owner('select clinic_reception.sync_native_links($1)',[live]),copy=async s=>(await one('select id from clinic_reception.shifts where finance_shift_id=$1',[s])).id;
 const CR=async(who,a,p={},t=key())=>{await as(who);return call('clinic_reception_cancel_refund',[live,a,p,t]);},review=async(who,rid,approve=true)=>{await as(who);return cmd(live,'request_review',{id:rid,approve,note:'مراجعة تجربة'});};
 const books=async()=>one("select coalesce(sum(debit),0)::text d,coalesce(sum(credit),0)::text c,count(*)::int n from clinic_finance.lines"),told=who=>owner('select message from public.task_notifications where recipient_id=$1 order by ctid',[id(who)]).then(r=>r.map(z=>z.message));
 await as(1);for(const n of [4,5,7])await cmd(live,'member',{admin_id:id(n),capabilities:['view','book','execute','collect']});await cmd(live,'member',{admin_id:id(6),capabilities:['view','book','execute','collect','review']});
 await owner("update public.admins set role='financial_manager' where id=$1",[id(3)]);
 const setOn=async on=>{await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:on});};
 // a service without materials, with the doctor's agreement approved by another person
 await as(1);const service=(await cmd(live,'service',{code:'RT-A',name:'كشف تجربة',department:'جلدية',price:100,minutes:5,bom:[]})).id,ag=(await cmd(live,'agreement',{provider_id:provider,service_code:'RT-A',rate:20,from:date,to:'2030-01-01',reference:'AG-RT'})).id;await as(3);await cmd(live,'agreement_review',{id:ag,approve:true});
 let hour=12,ref=0;
 // a paid, performed visit collected by 4, then «إلغاء واسترداد» in cash asked by 4
 const ask=async(sh,amount=100,who=4)=>{const code='RT-'+(++ref),a=(await owner("insert into patients(patient_code,full_name,phone) values($1,$2,$3) returning id",[code,'مريض تجربة '+code,'0100000'+String(2000+ref)]))[0].id;await as(1);
  const p=(await cmd(live,'patient_attach',{patient_id:a})).id,ap=(await cmd(live,'book',{patient_id:p,provider_id:provider,service_id:service,starts_at:date+'T'+String(hour++).padStart(2,'0')+':00Z'})).id,vis=(await cmd(live,'arrive',{id:ap,encounter_type:'session'})).id;
  const o=(await one('select id from clinic_reception.orders where visit_id=$1',[vis])).id;await cmd(live,'execute',{id:o,location_id:loc,materials:[],additional_confirmed:true});const due=Number((await one('select clinic_reception.visit_owed($1) d',[vis])).d);
  await as(who);await cmd(live,'collect',{patient_id:p,amount:due,method:'cash',shift_id:await copy(sh),reference:'RT-PAY-'+ref});
  const r=await CR(who,'submit',{visit_id:vis,order_ids:[o],settle:'cash',reason_code:'changed_mind'});assert.equal(r.status,'waiting_approval',JSON.stringify(r));
  return {id:r.id,due,ap,p,rid:(await one('select request_id r from clinic_reception.cancel_refunds where id=$1',[r.id])).r};};
 const item=async(who,z)=>(await CR(who,'board',{appointment_ids:[z.ap]},null)).rows[0].items.find(i=>i.id===z.id);
 const a1=await open(4,r1),b1=await open(5,r2);await sync();
 const z1=await ask(a1);
 // OFF: no button, and the server refuses
 {const i=await item(5,z1);assert.equal(i.can_take,undefined);await assert.rejects(()=>CR(5,'take',{id:z1.id}),/الورديات البسيطة مقفولة/);}
 await setOn(true);
 // an empty drawer, no drawer, another branch, the asker: refused, nothing changes
 assert.equal((await item(5,z1)).can_take,true);assert.equal((await item(4,z1)).can_take,undefined,'the asker has no button');
 await assert.rejects(()=>CR(5,'take',{id:z1.id}),/مش مكفّي/);await assert.rejects(()=>CR(4,'take',{id:z1.id}),/ده طلبك/);await assert.rejects(()=>CR(7,'take',{id:z1.id}),/درجك مفتوح في نفس الفرع/);
 const c1=await open(7,r3);await sync();await x.collect(c1,500,7);await db.exec('reset role');
 await db.exec(`set session_replication_role=replica;update clinic_finance.shifts set branch_id='${B2}' where id='${c1}';set session_replication_role=origin`);
 assert.equal((await item(7,z1)).can_take,undefined,'another branch: no button');await assert.rejects(()=>CR(7,'take',{id:z1.id}),/نفس الفرع/);
 await assert.rejects(()=>CR(2,'take',{id:z1.id}),/صلاحية|مسموح|عضو|متاح/);
 assert.equal((await owner('select 1 from clinic_reception.refund_takes')).length,0);
 // the branch safe is not a reception drawer
 const s6=await open(6,rs);await sync();await x.collect(s6,900,6);await assert.rejects(()=>CR(6,'take',{id:z1.id}),/درجك مفتوح/);
 // taken by 5: no money moves, one payer for good
 await x.collect(b1,400,5);const ca0=await cash(a1),cb0=await cash(b1),k0=await books();
 let r=await CR(5,'take',{id:z1.id});assert.equal(r.payer_me,true);assert.equal(r.can_take,undefined);assert.equal((await CR(5,'take',{id:z1.id})).replayed,true);
 assert.deepEqual([await cash(a1),await cash(b1),await books()],[ca0,cb0,k0],'taking moves nothing');
 await owner(`update clinic_finance.shifts set branch_id=$1 where id=$2`,[B,c1]);await assert.rejects(()=>CR(7,'take',{id:z1.id}),/هيدفعها من درجه خلاص/);
 {const i=await item(4,z1);assert.equal(i.payer,'Rec Two');assert.equal(i.payer_me,false);assert.match((await told(4)).at(-1),/Rec Two هيدفعه من درجه\. ما تدفعوش إنت/);}
 // the payer can neither approve nor refuse, even as financial manager or super admin; the asker still can't
 await as(1);for(const n of [4,5])await cmd(live,'member',{admin_id:id(n),capabilities:['view','book','execute','collect','review']});
 await owner("insert into admin_module_permissions(admin_id,module_key,can_view,can_create,can_update) select z,'accounting',true,true,true from unnest($1::uuid[]) z",[[id(4),id(5)]]);
 for(const role of ['financial_manager','super_admin']){await owner('update public.admins set role=$1 where id=$2',[role,id(5)]);await assert.rejects(()=>review(5,z1.rid),/لازم حد تاني يرد/);await assert.rejects(()=>review(5,z1.rid,false),/لازم حد تاني يرد/);
  await as(5);const q=(await call('clinic_review_inbox',[])).requests.find(e=>e.id===z1.rid);assert.equal(q.refund_payer_me,true);}
 await owner("update public.admins set role='reception' where id=$1",[id(5)]);
 await owner("update public.admins set role='financial_manager' where id=$1",[id(4)]);await assert.rejects(()=>review(4,z1.rid),e=>!/ليس لديك صلاحية/.test(e.message)||assert.fail(e.message));await owner("update public.admins set role='reception' where id=$1",[id(4)]);
 assert.equal((await one('select status from clinic_reception.requests where id=$1',[z1.rid])).status,'pending');
 // the asker's shift closes; the refund is still approved and comes out of the colleague's drawer only
 await as(4);await hi('send',{shift_id:a1,amount:ca0});assert.equal((await one('select status from clinic_finance.shifts where id=$1',[a1])).status,'submitted');await sync();const caEnd=await cash(a1);
 {await as(3);const q=(await call('clinic_review_inbox',[])).requests.find(e=>e.id===z1.rid);assert.equal(q.refund_payer,'Rec Two');assert.equal(q.refund_payer_me,false);assert.equal(q.refund_blocked,null,'not blocked by the asker\'s closed shift');}
 await assert.rejects(()=>db.exec('reset role;'+RB),/لسه مستني/);await db.exec('rollback');
 await review(3,z1.rid);
 assert.equal(await cash(b1),cb0-z1.due,"out of the payer's drawer");assert.equal(await cash(a1),caEnd,"the asker's drawer is not charged");
 {const k=await books();assert.equal(k.d,k.c,'books balance');const i=await item(4,z1);assert.equal(i.status,'done');assert.equal(i.payer,'Rec Two');}
 const m=(await told(5)).at(-1);assert.match(m,/ادفعها للمريض دلوقتي من درجك/);for(const t of [...await told(4),...await told(5)])assert(!/مريض تجربة|0100000/.test(t),'no patient data');
 await assert.rejects(()=>CR(7,'take',{id:z1.id}),/خلاص/);
 // refused: nothing is paid and the payer hears it
 const a2=await open(4,r1);await sync();const z2=await ask(a2);await CR(5,'take',{id:z2.id});const cb1=await cash(b1);await review(3,z2.rid,false);assert.equal(await cash(b1),cb1);assert.match((await told(5)).at(-1),/ما تدفعش حاجة/);
 // not taken: exactly as before, from the asker's own drawer
 const z3=await ask(a2),ca3=await cash(a2);await review(3,z3.rid);assert.equal(await cash(a2),ca3-z3.due);await assert.rejects(()=>CR(5,'take',{id:z3.id}),/خلاص/);
 // the payer's shift closed before the answer: refused with the sentence of today, nothing changes; then it can be refused
 const z4=await ask(a2);await CR(5,'take',{id:z4.id});await as(5);await hi('send',{shift_id:b1,amount:await cash(b1).then(async c=>{await as(5);return c;})});await sync();
 await assert.rejects(()=>review(3,z4.rid),/اتقفلت/);assert.equal((await one('select status from clinic_reception.requests where id=$1',[z4.rid])).status,'pending');await review(3,z4.rid,false);
 await db.exec('reset role;'+RB);assert.equal(await shape(),s0,'exact rollback after use');await dry();
 console.log("PASS colleague refund: same branch, open drawer, one payer, payer never decides, asker's drawer untouched, rollback");
};
new Function('require','__body','process',prefix+'\ntry{await __body(b,{live,cmd,snap,provider,service,date,loc,item});}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});')(require,body,process);
