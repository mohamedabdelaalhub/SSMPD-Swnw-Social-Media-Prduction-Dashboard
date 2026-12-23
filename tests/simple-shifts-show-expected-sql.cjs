// ci:fast
// 20261223235000 (owner 2026-12-23 «خلّي المبلغ المتوقع يظهر للكاشير وقت التسليم»): the cashier sees what should be in their own drawer, the receiver counts blind.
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
 // the blind-count files as on live; the four reads that this file does not touch stand in with their signatures
 if(!(await Q("select to_regclass('clinic_finance.blind_count_settings') r"))[0].r)await db.exec(mig('20261126220000'));
 await db.exec('alter function public.clinic_finance_day_movements(uuid,date,date,uuid) rename to day_movements_before_money_scope;alter function public.day_movements_before_money_scope(uuid,date,date,uuid) set schema clinic_finance;create function public.clinic_finance_day_movements(p_shift uuid default null,p_from date default null,p_to date default null,p_cashier uuid default null) returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select clinic_finance.day_movements_before_money_scope(p_shift,p_from,p_to,p_cashier) $$');
 await db.exec(mig('20261127020000'));await db.exec(`create function public.clinic_finance_main_custody(p_action text,p jsonb default '{}'::jsonb,p_token uuid default null) returns jsonb language sql security definer as $$select '{}'::jsonb$$;
  create function public.clinic_finance_main_count_status() returns jsonb language sql stable security definer as $$select '{}'::jsonb$$;create function public.clinic_review_inbox() returns jsonb language sql stable security definer as $$select '{}'::jsonb$$;
  create function clinic_finance.intermediate_available(p_shift uuid) returns numeric language sql stable security definer as $$select clinic_finance.shift_available(p_shift)$$;
  create function public.clinic_finance_intermediate(p_action text,p jsonb default '{}'::jsonb,p_token uuid default null) returns jsonb language sql security definer as $$select '{}'::jsonb$$;`);
 await db.exec("create table if not exists clinic_finance.cash_vouchers(id uuid primary key default gen_random_uuid(),shift_id uuid,status text not null default 'pending');create table if not exists clinic_finance.month_end_parties(key text primary key,direction text);create table if not exists clinic_finance.month_end_settlements(id uuid primary key default gen_random_uuid(),party text,month date,amount numeric,method text,shift_id uuid,reference text,created_by uuid,token uuid,status text not null default 'pending')");
 for(const n of ['20261218170000','20261218180000','20261218270000','20261218220000','20261218440000'])await db.exec(mig(n));
 for(const n of ['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000','20261223180000'])await db.exec(mig(n));
 await db.exec("set session_replication_role=replica;update clinic_finance.registers set operation_mode='both' where treasury_kind='collection';set session_replication_role=origin");
 await db.exec(mig('20261223220000'));
 // the real platform share function on a table that says what is due
 await db.exec(`create table clinic_finance.platform_handover_lines(handover_id uuid,platform text,month date,amount numeric);alter table clinic_finance.platform_handovers add column if not exists out_entry uuid;create table public.t_due(register_id uuid,due numeric);
  create function clinic_finance.platform_share_due(p_register uuid) returns table(platform text,month date,share numeric,handed numeric,due numeric) language sql stable security definer set search_path=pg_catalog,public as $$ select 'منصة',date '2026-12-01',d.due,0::numeric,d.due-coalesce((select sum(h.total) from clinic_finance.platform_handovers h where h.register_id=p_register),0) from public.t_due d where d.register_id=p_register $$;`);
 for(const n of ['clinic_finance.platform_custody_register','clinic_finance.platform_share_out'])await db.exec(fnText('20261207100000',n).replace("post('platform_share_out'","post('treasury_transfer_out'"));   // the drawer guard of this fixture knows the older source only
 const M=mig('20261223235000'),RB=fs.readFileSync('supabase/rollbacks/20261223235000_simple_shifts_cashier_sees_expected.rollback.sql','utf8');
 await assert.rejects(()=>db.exec(M),/20261223233000/);await db.exec('rollback');await db.exec(mig('20261223233000'));
 {const T=fs.readFileSync('tests/simple-shifts-show-expected-live-rollback.sql','utf8');assert.equal(T.split('-- >>> body 20261223235000 >>>\n')[1].split('\n-- <<< body 20261223235000')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
  await db.exec('reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table if not exists public.admin_branches(admin_id uuid,branch_id uuid,primary key(admin_id,branch_id));update public.admins set user_id=id');
  const my=(await Q("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d"))[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,10,JSON.stringify(rows));}
 const shape=async()=>{await db.exec('reset role');return JSON.stringify(await Q(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text||prosecdef::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','clinic_reception','public')
   union all select 't', c.oid::regclass::text, '', coalesce(relacl::text,'') from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','clinic_reception','public') order by 1,2`));};
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);

 const n=Number,ph=(a,p={})=>call('clinic_finance_peer_handover',[a,p,key()]),tc=(a,p)=>call('clinic_finance_treasury_command',[a,p,key()]),blind=on=>owner('update clinic_finance.blind_count_settings set enabled=$1',[on]);
 const cash=async()=>n((await one("select coalesce(sum(l.debit-l.credit),0) s from clinic_finance.lines l where l.account='1119' or clinic_finance.is_cash_account(l.account)")).s);
 const seen=async who=>{await as(who);return n((await hi('state')).shift.expected);},rec=async s=>n((await one('select expected_amount e from clinic_finance.hand_ins where shift_id=$1',[s])).e),kase=async s=>n((await one('select difference d from clinic_finance.cash_cases where shift_id=$1',[s]))?.d||0);
 const FIG=/"(amount|sent_amount|expected|expected_amount|difference|available|handover_difference)"/;
 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});await blind(true);
 const s6=await open(6,rs);await collect(s6,900,6);
 await as(3);const sm=(await owner("insert into clinic_finance.shifts(register_id,cashier_id,token,opening_book) values($1,$2,$3,0) returning id",[main.id,id(3),key()]))[0].id;

 // 1) X = what «سلّمت الفلوس» records: with a colleague handover and the platform share still inside
 const s4=await open(4,r1),s5=await open(5,r2);await collect(s4,500,4);assert.equal(await seen(4),500);
 const p1=await ph('request',{from_shift:s4,to_shift:s5,amount:60});assert.equal(n(p1.expected_amount),60,'the sender sees their own row');
 await as(1);await b.fin('ledger_command',['account_create',{code:'0101010106',name:'عهدة المنصات',kind:'asset',parent_code:'01010101'},key()]);const rc=await x.treasury('register_save',{name:'عهدة المنصات',treasury_kind:'collection',account_code:'0101010106',assigned_to:id(3),parent_register_id:main.id});
 await owner('insert into clinic_finance.platform_custody(register_id,holder_id) values($1,$2)',[rc.id,id(3)]);
 await owner('insert into t_due values($1,25)',[r1.id]);assert.equal(await seen(4),415,'500 - 60 - 25');
 await owner('update t_due set due=100000');assert.equal(await seen(4),0,'the share takes what is there, never more');await owner('update t_due set due=25');
 // the receivers of both see no figure
 await as(5);{const i=await ph('inbox');assert.equal(i.incoming.length,1);assert.doesNotMatch(JSON.stringify(i.incoming),FIG);}
 await as(4);{const i=await ph('inbox');assert.equal(n(i.outgoing[0].expected_amount),60);}
 // old window, end of shift: what is left after the share
 await as(4);{const o=(await ph('options')).shift;assert.equal(n(o.expected),415);assert.ok('available' in o);}
 // 2) asked again, nothing recorded
 const c0=await cash();await as(4);
 for(const [p,want] of [[{amount:415,seen:500},'changed'],[{amount:415,seen:null},'changed'],[{amount:415,seen:'abc'},'changed'],[{amount:410,seen:415},'differs'],[{amount:410,seen:415,sure:'no'},'differs']]){const r=await hi('send',{shift_id:s4,...p});assert.deepEqual(r,{status:want,expected:415});}
 assert.deepEqual([n((await one('select count(*) c from clinic_finance.hand_in_counts where shift_id=$1',[s4])).c),n((await one('select count(*) c from clinic_finance.platform_handovers')).c),(await one('select status from clinic_finance.shifts where id=$1',[s4])).status],[0,0,'open']);
 // an older screen: one recount without a figure, as before
 await as(4);assert.deepEqual(await hi('send',{shift_id:s4,amount:410}),{status:'recount'});
 const a4=await hi('send',{shift_id:s4,amount:410,seen:415,sure:true});assert.equal(a4.status,'sent');assert.equal(await rec(s4),415,'recorded = shown');assert.equal(n(a4.hand_in.expected),415,'while it can still be fixed');assert.equal(await cash(),c0);
 // the receiver: no figure at all, then the difference is a case to decide
 await as(6);assert.doesNotMatch(JSON.stringify(await hi('inbox')),FIG);await hi('receive',{id:a4.hand_in.id,amount:410});assert.equal(await kase(s4),-5);assert.equal(await cash(),c0);
 await as(4);assert.equal((await hi('state')).mine.find(y=>y.id===a4.hand_in.id).expected,null,'received: gone');
 // same count = no question
 await owner('delete from t_due');const s4b=await open(4,r1);await collect(s4b,100,4);await as(4);{const t1=await tc('transfer_request',{from_shift:s4b,to_register:main.id,amount:20,reason:'تسليم',reference:'R-1'});assert.ok('expected_amount' in t1);}assert.equal(await seen(4),80,'a main handover on its way');assert.equal((await hi('send',{shift_id:s4b,amount:80,seen:80})).status,'sent');
 // 3) the late count
 await collect(s5,120,5);await owner("update clinic_finance.shifts set opened_at=now()-interval '26 hours' where id=$1",[s5]);await db.exec("reset role;select set_config('test.admin','',false)");await Q('select clinic_finance.simple_shift_auto_close_run() v');
 await as(5);assert.equal(n((await hi('state')).uncounted[0].expected),120);assert.deepEqual(await hi('send',{shift_id:s5,amount:110,seen:120}),{status:'differs',expected:120});assert.deepEqual(await hi('send',{shift_id:s5,amount:110,seen:90,sure:true}),{status:'changed',expected:120});
 assert.equal((await hi('send',{shift_id:s5,amount:110,seen:120,sure:true})).status,'sent');assert.equal(await rec(s5),120);

 // 4) blind ON, every other answer: the own reception drawer is shown, the safes and other people's drawers are not
 const s7=await open(7,x.r3);await collect(s7,200,7);
 const row=(v,s)=>[].concat(v.shifts||[],v.active_shifts||[]).find(y=>y.id===s)||{},book=()=>call('clinic_booking_snapshot',[date,date]),fsnap=()=>call('clinic_finance_snapshot',[date,date]);
 await as(7);{const b=await book();assert.equal(b.blind_count,true);assert.equal(n(row(b,s7).expected),200);assert.equal(row(b,s7).blind_off,true);
  const d=await call('clinic_finance_day_movements',[]);assert.equal(d.blind_count,true);assert.ok('opening_book' in d.shifts[0]);}
 const see=async(who,s)=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false)",[id(who)]);return (await db.query('select clinic_finance.sees_expected($1) v',[s])).rows[0].v;};
 assert.deepEqual([await see(7,s7),await see(5,s7),await see(6,s6),await see(3,sm),await see(1,s7)],[true,false,false,false,false]);
 // the safe's holder is blind on it with the count ON (their weekly count is another decision)
 await as(6);assert.equal((await ph('options')).shift.expected,undefined);
 // a main handover counted short: the giver sees the difference of their own shift, the counting side gets no figure
 await as(7);const t7=await tc('transfer_request',{from_shift:s7,to_register:main.id,amount:50,reason:'تسليم',reference:'R-2'});await as(6);const seenBy6=await call('clinic_reception_shift_handovers',[[s7]]);
 await as(7);{const m=(await call('clinic_reception_shift_handovers',[null])).find(y=>y.shift_id===s7);assert.ok(m.items.every(i=>'expected' in i&&'difference' in i));}assert.ok(t7.id&&seenBy6);
 await as(5);assert.doesNotMatch(JSON.stringify(await call('clinic_reception_shift_handovers',[[s7]])),FIG);
 // 5) blind OFF: as today, plus the figure in the old window
 await blind(false);await as(7);{const o=(await ph('options')).shift;assert.equal(n(o.expected),150);assert.ok('available' in o);}assert.equal(n(row(await book(),s7).expected),200);assert.deepEqual([await see(7,s7),await see(6,s6),await see(5,s7)],[true,true,false]);
 {const s9=await open(4,r1);await collect(s9,50,4);await as(4);await ph('request',{from_shift:s9,to_shift:s6,amount:10});await as(6);assert.equal(n((await ph('inbox')).incoming[0].amount),10,'blind OFF: the receiver as today');}
 assert.equal(n((await one('select count(*) n from (select entry_id from clinic_finance.lines group by 1 having sum(debit)<>sum(credit)) q')).n),0);
 for(const f of ['sees_expected(uuid)','blind_own(jsonb)','platform_share_next(uuid,numeric)','hand_in_expected(uuid)','hand_in_doubt(jsonb,numeric,numeric)'])assert.equal((await owner("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f]))[0].p,false,f);
 await db.exec('reset role');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await as(7);assert.equal((await hi('state')).shift.expected,undefined);
 console.log('PASS cashier sees the expected amount: equals what is recorded (handovers on their way, platform share), changed / differs record nothing, old screen recount, late count, receivers and safes blind, blind OFF as today, exact rollback');
};
new Function('require','__body','process',prefix+'\ntry{await __body(b,{live,cmd,snap,provider,service,date,loc,item});}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});')(require,body,process);
