// ci:fast
// 20261223233000 (owner 2026-12-23 «موافق على التلاتة»): «سلّمت الفلوس» closes the shift while pre-service cash stays on the cashier's name.
// The REAL reception ↔ finance bridge, on top of 20261223220000.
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
 await db.exec(mig('20261223220000'));
 const M=mig('20261223233000'),RB=fs.readFileSync('supabase/rollbacks/20261223233000_simple_shifts_send_with_advance.rollback.sql','utf8');
 {const T=fs.readFileSync('tests/simple-shifts-send-advance-live-rollback.sql','utf8');assert.equal(T.split('-- >>> body 20261223233000 >>>\n')[1].split('\n-- <<< body 20261223233000')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
  await db.exec('reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table if not exists public.admin_branches(admin_id uuid,branch_id uuid,primary key(admin_id,branch_id));alter table public.patients add column if not exists age int,add column if not exists created_by uuid,alter column patient_code set default \'RX-LIVE\';update public.admins set user_id=id');
  // live's own patient rules (name of two words, letters only; phone; age) run in the dry-run too: a fixture they refuse fails here first
  const PS=mig('20261017224904'),cut=(a,z)=>PS.slice(PS.indexOf(a),PS.indexOf(z,PS.indexOf(a)));await db.exec('reset role;create schema if not exists psychcare;'+cut('create function psychcare.phone(','create function psychcare.patient_basics_guard')+cut('create function psychcare.patient_basics_guard','-- A restrictive policy'));
  await assert.rejects(()=>db.exec("insert into public.patients(full_name,phone,age) values('مريض تجربة (x)','01000000009',30)"),/كلمتين/);
  const my=(await Q("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d"))[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);await db.exec('drop trigger patient_basics_guard on public.patients;drop schema psychcare cascade');assert.equal(rows.length,10,JSON.stringify(rows));assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);}
 const shape=async()=>{await db.exec('reset role');return JSON.stringify(await Q(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text||prosecdef::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','clinic_reception','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','clinic_reception','public') union all select 'g', tgrelid::regclass::text||tgname, '', '' from pg_trigger where not tgisinternal order by 1,2`));};
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);

 const run=async()=>{await db.exec("reset role;select set_config('test.admin','',false)");return (await Q('select clinic_finance.simple_shift_auto_close_run() v'))[0].v;};
 const yesterday=s=>owner("update clinic_finance.shifts set opened_at=now()-interval '26 hours' where id=$1",[s]),fin=s=>one('select status,counted,end_counted from clinic_finance.shifts where id=$1',[s]),copy=async s=>(await one('select status from clinic_reception.shifts where finance_shift_id=$1',[s])).status;
 const cash=async s=>Number((await one('select clinic_finance.shift_cash($1) c',[s])).c),entries=async()=>Number((await one('select count(*) n from clinic_finance.entries')).n),hold=i=>one('select status,holder_id h,amount a from clinic_reception.pre_service_holds where id=$1',[i]);
 const sync=()=>owner('select clinic_reception.sync_native_links($1)',[live]),holders=async()=>{await as(1);return call('clinic_finance_money_holders',['list',{}]);};
 await as(1);for(const n of [4,5])await cmd(live,'member',{admin_id:id(n),capabilities:['view','book','execute','collect']});
 let hour=12;const patient=async code=>{const a=(await owner("insert into patients(patient_code,full_name,phone) values($1,$2,$3) returning id",[code,'مريض تجربة '+code,'0100000'+String(1000+hour)]))[0].id;await as(1);return (await cmd(live,'patient_attach',{patient_id:a})).id;};
 const visit=async p=>{const a=(await cmd(live,'book',{patient_id:p,provider_id:provider,service_id:service,starts_at:date+'T'+(hour++)+':00Z'})).id;return (await cmd(live,'arrive',{id:a,encounter_type:'session'})).id;};
 const pA=await patient('ADV-A'),vA=await visit(pA),pB=await patient('ADV-B');

 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});
 const s6=await open(6,rs);await sync();
 const a1=await open(4,r1);await collect(a1,300,4);await sync();await as(4);const h1=(await H('take',{patient_id:pA,visit_id:vA,amount:80})).id;
 const flag=async()=>(await Q("select coalesce(current_setting('clinic_finance.auto_close_shift',true),'') v"))[0].v;
 // every other close keeps the rule of 2026-12-14, ON or OFF; OFF refuses the button itself
 const refused=async()=>{for(const q of ["update clinic_finance.shifts set status='submitted' where id=$1","update clinic_finance.shifts set ended_at=now() where id=$1"])await assert.rejects(()=>owner(q,[a1]),/معاك فلوس قبل الخدمة/);await assert.rejects(()=>owner("update clinic_reception.shifts set status='submitted' where finance_shift_id=$1",[a1]),/معاك فلوس قبل الخدمة/);};
 await refused();await owner('update clinic_finance.simple_shift_settings set enabled=false');await refused();await as(4);await assert.rejects(()=>hi('send',{shift_id:a1,amount:300}),/مش متشغّلة/);assert.equal((await fin(a1)).status,'open');await owner('update clinic_finance.simple_shift_settings set enabled=true');
 // counting the pre-service cash with the drawer asks for a recount: nothing closes, and the exemption does not stay behind
 await as(4);assert.equal(Number((await hi('state')).advance.amount),80);assert.deepEqual(await hi('send',{shift_id:a1,amount:380}),{status:'recount'});assert.equal((await fin(a1)).status,'open');assert.equal(await flag(),'');await refused();
 // the right count: closed, the receiver gets the drawer only, the cash stays on the name
 await as(4);const tk=key(),r=await hi('send',{shift_id:a1,amount:300},tk);assert.equal(r.status,'sent');assert.equal(Number(r.hand_in.amount),300);assert.equal(await flag(),'');assert.equal((await hi('send',{shift_id:a1,amount:300},tk)).hand_in.id,r.hand_in.id,'replay');
 assert.equal((await fin(a1)).status,'submitted');assert.equal(await cash(a1),0);{const x=await hold(h1);assert.deepEqual([x.status,x.h,Number(x.a)],['pending',id(4),80]);}
 assert.equal(Number((await one("select (detail->>'advance')::numeric a from clinic_finance.audit where action='hand_in_sent' and entity_id=$1",[r.hand_in.id])).a),80);
 assert.equal(await copy(a1),'open');await sync();assert.equal(await copy(a1),'submitted');
 {await as(4);const s=await hi('state');assert.deepEqual([Number(s.advance.amount),Number(s.advance.carried)],[80,80],'the same card as after 04:00');const l=await holders();assert.deepEqual(l.advances.map(a=>[Number(a.amount),a.count]),[[80,1]]);assert.equal(Number(l.total),300,'outside the total');}
 {await as(6);const i=(await hi('inbox')).incoming;assert.equal(i.length,1);assert(!/80|advance/.test(JSON.stringify(Object.keys(i[0]))),'the receiver sees nothing of it');const c0=await cash(s6);await hi('receive',{id:r.hand_in.id,amount:300});assert.equal(await cash(s6),c0+300);}
 assert.equal((await fin(a1)).status,'reviewed');assert.equal((await owner('select 1 from clinic_finance.cash_cases where shift_id=$1',[a1])).length,0,'no difference');assert.equal((await hold(h1)).status,'pending');
 // after the visit the next shift opens by itself and takes the receipt, as in 20261223220000
 await as(1);const s=await snap(live),oA=s.orders.find(o=>o.visit_id===vA&&o.status==='ordered').id;await cmd(live,'execute',{id:oA,location_id:v.loc,materials:[{item_id:v.item,quantity:1}],additional_confirmed:true});await cmd(live,'visit_close',{id:vA,reason:'انتهت الزيارة'});
 await as(4);assert.equal(Number((await H('convert',{visit_id:vA})).converted),80);const a2=(await one("select id from clinic_finance.shifts where cashier_id=$1 and status='open'",[id(4)])).id;assert.notEqual(a2,a1);assert.equal(await cash(a2),80);assert.deepEqual((await holders()).advances,[]);
 // a cashier with an empty drawer and only that cash; then a second shift closed over the same old cash
 const b1=await open(5,r2);await sync();await as(5);const h2=(await H('take',{patient_id:pB,amount:50})).id;assert.equal((await hi('send',{shift_id:b1,amount:0})).hand_in.status,'nothing');assert.equal((await owner('select 1 from clinic_finance.cash_cases where shift_id=$1',[b1])).length,0);await sync();
 const b2=await open(5,r2);await collect(b2,120,5);await sync();await as(5);await db.exec('begin');assert.equal((await hi('send',{shift_id:b2,amount:120})).status,'sent');assert.equal(await flag(),'','taken back inside the same transaction');await db.exec('commit');await sync();assert.equal(Number((await hi('state')).advance.carried),50);
 // the late count after 04:00 is unchanged
 await as(4);const h3=(await H('take',{patient_id:pB,amount:40})).id;await yesterday(a2);await run();await sync();await as(4);assert.deepEqual(await hi('send',{shift_id:a2,amount:120}),{status:'recount'});assert.equal((await hi('send',{shift_id:a2,amount:80})).status,'sent');assert.equal((await hold(h3)).status,'pending');
 // returned to the patient with no shift open
 await as(5);await H('return',{id:h2,reason:'المريض مشي'});assert.equal((await hi('state')).advance,null);
 assert.equal(Number((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0);
 // rollback: exact, and the button is refused again while the cash is in hand
 await db.exec('reset role');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');const c1=await open(4,r1);await sync();await as(4);await assert.rejects(()=>hi('send',{shift_id:c1,amount:0}),/معاك فلوس قبل الخدمة/);
 console.log('PASS «سلّمت الفلوس» with pre-service cash: closes, drawer only to the receiver, cash on the name, next shift, late count, OFF and other closes refused, exact rollback');
};
new Function('require','__body','process',prefix+'\ntry{await __body(b,{live,cmd,snap,provider,service,date,loc,item});}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});')(require,body,process);
