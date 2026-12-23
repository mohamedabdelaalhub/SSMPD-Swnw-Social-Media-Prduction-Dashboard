// ci:fast
// 20261223220000 (owner 2026-12-23 «أ»): the 04:00 close with pre-service cash in hand. Real reception ↔ finance bridge: a real visit, invoice and receipt.
const fs=require('fs'),path=require('path'),assert=require('assert/strict');
const src=fs.readFileSync(path.join(__dirname,'reception-bridge.cjs'),'utf8'),cut=src.indexOf('// A legacy inventory use');assert(cut>0,'reception-bridge.cjs setup markers moved');
const helpers=JSON.stringify(path.join(__dirname,'helpers')+path.sep);
const prefix=src.slice(0,cut).replace("require('./helpers/reception-bridge.cjs')",'require('+helpers+"+'reception-bridge.cjs')");
const body=async(b,v)=>{const {db,as,owner,key,id,call}=b,{live,cmd,snap,provider,service,date}=v,Q=async s=>(await db.query(s)).rows;
 // the simple-shifts fixture (drawers 4, 5, 7; branch safe 6) on top of this database, which already has a live workspace
 const bridge=require.resolve('./helpers/reception-bridge.cjs');require.cache[bridge].exports=async()=>b;
 await db.exec('reset role');
 const x=await require('./helpers/simple-shifts.cjs')(),{mig,open,collect,B,r1,r2,rs,main}=x;
 const one=async(q,a=[])=>(await owner(q,a))[0],hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]),H=(a,p={},t=key())=>call('clinic_reception_holds',[live,a,p,t]);
 const fnText=(file,name)=>{const t=mig(file),a=t.indexOf('create function '+name+'('),o=t.indexOf('$$',a);assert(a>0,name);return t.slice(a,t.indexOf('$$;',o+2)+3);};
 await db.exec('reset role');for(const [f,n] of [['20261204090000','clinic_reception.credit_free'],['20261204090000','clinic_reception.visit_owed'],['20261205100000','clinic_reception.order_patient_estimate']])await db.exec(fnText(f,n));
 await db.exec("alter table clinic_reception.appointments add column if not exists payer_kind text, add column if not exists payer_pending boolean not null default false, add column if not exists patient_owner_provider_id uuid, add column if not exists referrer_kind text, add column if not exists referrer_provider_id uuid");
 // what every opening of the reception screen runs on live: the reception copy follows the finance shift
 {const has=(await Q("select to_regprocedure('clinic_reception.sync_native_links(uuid)') r"))[0].r;if(!has)await db.exec(fnText('20261017130324','clinic_reception.sync_native_links'));}
 // 20261123140000: its two indexes are for reception's own shifts only, not for finance-linked copies
 for(const i of ['shifts_register_id_idx','shifts_workspace_id_cashier_id_idx'])await db.exec('drop index if exists clinic_reception.'+i);
 await db.exec(mig('20261214180000'));await db.exec(mig('20261216110000'));
 await db.exec("create or replace function public.personal_home_inbox() returns jsonb language sql stable as $$ select '{\"notices\":[],\"unread\":0}'::jsonb $$;create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));create table if not exists clinic_finance.platform_custody(register_id uuid primary key,holder_id uuid not null,start_date date not null default current_date,active boolean not null default true);create table if not exists clinic_finance.platform_handovers(id uuid primary key default gen_random_uuid(),register_id uuid,from_shift uuid,total numeric(14,2) not null,status text not null default 'in_transit',created_by uuid not null,created_at timestamptz not null default now());create or replace function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$ select true $$");
 await db.exec("create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select null::jsonb $$;revoke all on function clinic_reception.shift_guard_state() from public,anon,authenticated");
 for(const n of ['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000','20261223180000'])await db.exec(mig(n));
 await db.exec("set session_replication_role=replica;update clinic_finance.registers set operation_mode='both' where treasury_kind='collection';set session_replication_role=origin");
 const M=mig('20261223220000'),RB=fs.readFileSync('supabase/rollbacks/20261223220000_simple_shifts_close_with_advance.rollback.sql','utf8');
 {const T=fs.readFileSync('tests/simple-shifts-advance-live-rollback.sql','utf8');assert.equal(T.split('-- >>> body 20261223220000 >>>\n')[1].split('\n-- <<< body 20261223220000')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
  await db.exec('reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table if not exists public.admin_branches(admin_id uuid,branch_id uuid,primary key(admin_id,branch_id));alter table public.patients add column if not exists age int,add column if not exists created_by uuid,alter column patient_code set default \'RX-LIVE\';update public.admins set user_id=id');
  // live's own patient rules (name of two words, letters only; phone; age) run in the dry-run too: a fixture they refuse fails here first
  const PS=mig('20261017224904'),cut=(a,z)=>PS.slice(PS.indexOf(a),PS.indexOf(z,PS.indexOf(a)));await db.exec('reset role;create schema if not exists psychcare;'+cut('create function psychcare.phone(','create function psychcare.patient_basics_guard')+cut('create function psychcare.patient_basics_guard','-- A restrictive policy'));
  await assert.rejects(()=>db.exec("insert into public.patients(full_name,phone,age) values('مريض تجربة (x)','01000000009',30)"),/كلمتين/);
  const my=(await Q("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d"))[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);await db.exec('drop trigger patient_basics_guard on public.patients;drop schema psychcare cascade');assert.equal(rows.length,10,JSON.stringify(rows));assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);}
 const shape=async()=>{await db.exec('reset role');return JSON.stringify(await Q(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text||prosecdef::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','clinic_reception','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','clinic_reception','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal order by 1,2`));};
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const f of ['clinic_finance.advance_carried()','clinic_finance.advance_mine(uuid)','clinic_finance.advance_list()','clinic_reception.advance_shift(uuid)','clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)','clinic_finance.simple_shift_auto_close(uuid)'])assert.equal((await db.query("select has_function_privilege('authenticated',$1,'execute') p",[f])).rows[0].p,false,f);

 const run=async()=>{await db.exec("reset role;select set_config('test.admin','',false)");return (await Q('select clinic_finance.simple_shift_auto_close_run() v'))[0].v;};
 const yesterday=s=>owner("update clinic_finance.shifts set opened_at=now()-interval '26 hours' where id=$1",[s]),fin=s=>one('select status,counted,end_counted from clinic_finance.shifts where id=$1',[s]),copy=async s=>(await one('select status from clinic_reception.shifts where finance_shift_id=$1',[s])).status;
 const cash=async s=>Number((await one('select clinic_finance.shift_cash($1) c',[s])).c),entries=async()=>Number((await one('select count(*) n from clinic_finance.entries')).n),hold=i=>one('select status,holder_id h,amount a from clinic_reception.pre_service_holds where id=$1',[i]);
 const sync=()=>owner('select clinic_reception.sync_native_links($1)',[live]),holders=async()=>{await as(1);return call('clinic_finance_money_holders',['list',{}]);};
 await as(1);for(const n of [4,5])await cmd(live,'member',{admin_id:id(n),capabilities:['view','book','execute','collect']});
 let hour=12;const patient=async code=>{const a=(await owner("insert into patients(patient_code,full_name,phone) values($1,$2,$3) returning id",[code,'مريض تجربة '+code,'0100000'+String(1000+hour)]))[0].id;await as(1);return (await cmd(live,'patient_attach',{patient_id:a})).id;};
 const visit=async p=>{const a=(await cmd(live,'book',{patient_id:p,provider_id:provider,service_id:service,starts_at:date+'T'+(hour++)+':00Z'})).id;return (await cmd(live,'arrive',{id:a,encounter_type:'session'})).id;};
 const pA=await patient('ADV-A'),vA=await visit(pA),pB=await patient('ADV-B');

 // the button and today's close are unchanged: refused while the cash is in hand
 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});
 const a1=await open(4,r1);await collect(a1,300,4);await sync();await as(4);assert.equal((await hi('state')).advance,null);
 const h1=(await H('take',{patient_id:pA,visit_id:vA,amount:80})).id;
 {const s=await hi('state');assert.deepEqual([Number(s.advance.amount),s.advance.count,Number(s.advance.carried)],[80,1,0],'in hand on an open shift: nothing carried yet');}
 await assert.rejects(()=>hi('send',{shift_id:a1,amount:300}),/معاك فلوس قبل الخدمة/);await db.exec('reset role');
 await assert.rejects(()=>owner("update clinic_finance.shifts set status='submitted' where id=$1",[a1]),/معاك فلوس قبل الخدمة/);await assert.rejects(()=>owner("update clinic_reception.shifts set status='submitted' where finance_shift_id=$1",[a1]),/معاك فلوس قبل الخدمة/);
 assert.deepEqual((await holders()).advances,[]);

 // 04:00: one with drawer cash, one with only pre-service cash
 const b1=await open(5,r2);await sync();await as(5);const h2=(await H('take',{patient_id:pB,amount:50})).id;await yesterday(a1);await yesterday(b1);
 const n0=await entries();assert.deepEqual(await run(),{enabled:true,closed:2,kept_open:0});
 assert.deepEqual(await fin(a1),{status:'submitted',counted:null,end_counted:null});assert.deepEqual(await fin(b1),{status:'reviewed',counted:null,end_counted:null});assert.equal(await entries(),n0,'no ledger entry');assert.equal(await cash(a1),300,'the advance never enters the drawer');
 for(const [h,n,a] of [[h1,4,80],[h2,5,50]]){const r=await hold(h);assert.deepEqual([r.status,r.h,Number(r.a)],['pending',id(n),a],'still on the same name');}
 assert.equal(Number((await one("select (detail->>'advance')::numeric a from clinic_finance.audit where action='shift_auto_closed' and entity_id=$1",[a1])).a),80);
 // the exemption was for that close only
 assert.equal((await Q("select coalesce(current_setting('clinic_finance.auto_close_shift',true),'') v"))[0].v,'');
 // the reception copy follows later, in somebody else's session, without stopping their screen
 assert.equal(await copy(a1),'open');await sync();assert.equal(await copy(a1),'submitted');assert.equal(await copy(b1),'reviewed');

 // by name, outside the total, never late
 {const l=await holders();assert.deepEqual(l.advances.map(a=>[a.name,Number(a.amount),a.count]).sort((p,q)=>p[1]-q[1]).map(a=>a.slice(1)),[[50,1],[80,1]]);assert.equal(Number(l.total),300);assert.deepEqual(l.items.map(i=>i.kind),['uncounted'],'nothing is «blocked» for it any more');}
 // returning it needs no shift; only the holder can
 await as(4);await assert.rejects(()=>H('return',{id:h2,reason:'المريض مشي'}),/هي اللي ترجّعها/);await as(5);await H('return',{id:h2,reason:'المريض مشي'});assert.equal((await hi('state')).advance,null);assert.equal((await holders()).advances.length,1);

 // the late count: the drawer only. Counting the advance too asks for a recount, and the right count closes without a difference
 await as(4);{const s=await hi('state');assert.deepEqual([Number(s.advance.amount),Number(s.advance.carried)],[80,80]);}
 assert.deepEqual(await hi('send',{shift_id:a1,amount:380}),{status:'recount'});const late=await hi('send',{shift_id:a1,amount:300});assert.equal(late.status,'sent');
 await as(6);await hi('receive',{id:late.hand_in.id,amount:300});assert.equal((await fin(a1)).status,'reviewed');assert.equal((await owner('select 1 from clinic_finance.cash_cases where shift_id=$1',[a1])).length,0,'no difference');assert.equal((await hold(h1)).status,'pending');

 // the visit ends after 04:00 with no open shift: the next shift opens by itself and takes the receipt
 await as(1);const s=await snap(live),oA=s.orders.find(o=>o.visit_id===vA&&o.status==='ordered').id;
 await cmd(live,'execute',{id:oA,location_id:v.loc,materials:[{item_id:v.item,quantity:1}],additional_confirmed:true});await cmd(live,'visit_close',{id:vA,reason:'انتهت الزيارة'});
 const due=Number((await one('select clinic_reception.visit_owed($1) d',[vA])).d);assert.ok(due>=80,'the fixture owes more than the advance: '+due);
 await as(1);{const c=await H('convert',{visit_id:vA});assert.equal(+c.converted,0);assert.equal(c.waiting[0].holder_id,id(4),'nobody converts for the holder');}
 await as(4);const c=await H('convert',{visit_id:vA});assert.equal(Number(c.converted),80,JSON.stringify(c));
 const a2=(await one("select id from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(4)])).id;assert.notEqual(a2,a1);assert.equal(await cash(a2),80,'on the next shift');assert.equal(await cash(a1),0);assert.equal((await hold(h1)).status,'converted');
 assert.equal(+(await H('convert',{visit_id:vA})).converted,0,'once');assert.deepEqual((await holders()).advances,[]);await as(4);assert.equal((await hi('state')).advance,null);assert.equal((await hi('send',{shift_id:a2,amount:80})).status,'sent','the next shift closes with the button');

 // carried over two nights: still one name, and the next payment closes the same way when the job did not run
 const a3=await open(4,r1);await sync();await as(4);const h3=(await H('take',{patient_id:pB,amount:40})).id;await yesterday(a3);await as(4);const e=await call('clinic_finance_shift_ensure',[key()]);assert.equal(e.opened,true);assert.equal((await fin(a3)).status,'reviewed');
 await yesterday(e.shift_id);assert.equal((await run()).closed,1);await sync();{const l=await holders();assert.deepEqual(l.advances.map(a=>[Number(a.amount),a.count]),[[40,1]]);}
 // handed to a colleague with an open shift: it leaves the first name
 const d1=await open(5,r2);await sync();await as(4);await H('handover',{ids:[h3],to_admin_id:id(5),note:'مروّح'});await as(5);await H('handover_accept',{ids:[h3]});assert.equal((await hold(h3)).h,id(5));assert.deepEqual((await holders()).advances,[]);await as(5);await assert.rejects(()=>hi('send',{shift_id:d1,amount:0}),/معاك فلوس قبل الخدمة/);

 // no drawer: the old answer, the cash stays pending. OFF: nothing opens by itself
 const vB=await visit(pB);await as(1);{const o=(await snap(live)).orders.find(o=>o.visit_id===vB&&o.status==='ordered').id;await cmd(live,'execute',{id:o,location_id:v.loc,materials:[{item_id:v.item,quantity:1}],additional_confirmed:true});}await cmd(live,'visit_close',{id:vB,reason:'انتهت الزيارة'});
 await yesterday(d1);assert.equal((await run()).closed,1);await sync();await owner('update clinic_finance.simple_shift_settings set enabled=false');await as(5);assert.equal((await H('convert',{visit_id:vB})).reason,'no_shift');
 await owner('update clinic_finance.simple_shift_settings set enabled=true');await db.exec("set session_replication_role=replica");await owner('update clinic_finance.registers set assigned_to=null where id=$1',[r2.id]);await as(5);{const r=await H('convert',{visit_id:vB});assert.equal(r.reason,'no_shift');assert.match(r.message,/افتح ورديتك/);}
 await owner('update clinic_finance.registers set assigned_to=$2 where id=$1',[r2.id,id(5)]);await db.exec("reset role;set session_replication_role=origin");assert.equal((await hold(h3)).status,'pending');
 // an opening balance waiting for approval still keeps a shift open
 const g=await open(5,r2);await sync();await owner("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('opening',$1,40,'رصيد أول','إيصال','{}',$2,$3)",[g,id(5),key()]);await yesterday(g);assert.deepEqual(await run(),{enabled:true,closed:0,kept_open:1});await owner("update clinic_finance.requests set status='rejected' where shift_id=$1",[g]);
 // rollback: refused while a copy still has to follow, exact after it did, and the cash is still there
 assert.equal((await run()).closed,1);await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/افتح شاشة الاستقبال/);await db.exec('rollback');await sync();await db.exec('reset role');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');assert.equal((await hold(h3)).status,'pending');await sync();
 assert.equal(Number((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0);
 console.log('PASS simple shifts, pre-service cash at 04:00: closes, stays on the name, reception copy follows, late count without it, receipt on the next shift, button unchanged, exact rollback');
};
new Function('require','__body','process',prefix+'\ntry{await __body(b,{live,cmd,snap,provider,service,date,loc,item});}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});')(require,body,process);
