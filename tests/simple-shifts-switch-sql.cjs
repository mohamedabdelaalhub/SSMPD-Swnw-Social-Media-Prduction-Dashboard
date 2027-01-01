// ci:fast
// 20261223200000 the switch-over list, the ON/OFF switch (blind count goes with it), and the money on its way: cash in the books is the same before and after every step.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,key,id,owner,call,mig,open,collect,B,B2,main,r1,r2,r3,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],sw=a=>call('clinic_finance_simple_shifts_switch',[a]),way=()=>call('clinic_finance_cash_on_way',[]),hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]);
 await db.exec(`reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);
  create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));
  create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select '{"notices":[],"unread":0,"limited":false}'::jsonb $$;
  revoke all on function public.personal_home_inbox() from public,anon;grant execute on function public.personal_home_inbox() to authenticated;
  create table public.t_vis(admin_id uuid,branches uuid[]);create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select coalesce((select p=any(branches) from public.t_vis where admin_id=public.my_admin_id()),true) $$;
  create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select null::jsonb $$;`);
 // the blind-count setting (20261126220000) and the platform tables, with the live shape
 await db.exec(`create table if not exists clinic_finance.blind_count_settings(id boolean primary key default true check (id), enabled boolean not null default false,updated_by uuid,updated_at timestamptz);insert into clinic_finance.blind_count_settings(id) values(true) on conflict do nothing;
  create table clinic_finance.platform_custody(register_id uuid primary key,holder_id uuid not null,start_date date not null default current_date,active boolean not null default true);
  create table clinic_finance.platform_handovers(id uuid primary key default gen_random_uuid(),register_id uuid,from_shift uuid,total numeric(14,2) not null,status text not null default 'in_transit',created_by uuid not null,created_at timestamptz not null default now());`);
 // the real settlement file (accounts 4119 / 5227 and its guards) and the real main count function
 await db.exec(mig('20261124190000'));{const t=mig('20261122200000'),f=t.slice(t.indexOf('create function public.clinic_finance_main_count('),t.indexOf('create function public.clinic_finance_main_count_status('));await db.exec(f+';revoke all on function public.clinic_finance_main_count(jsonb,text,uuid) from public,anon;grant execute on function public.clinic_finance_main_count(jsonb,text,uuid) to authenticated');}
 const files=['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000','20261223180000','20261223190000','20261223200000'];
 {const T=fs.readFileSync('tests/simple-shifts-switch-live-rollback.sql','utf8');for(const n of files)assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);
  await db.exec('update public.admins set user_id=id');const my=(await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);assert.equal(rows.length,10);}
 await db.exec('reset role');for(const n of files.slice(0,7))await db.exec(mig(n));
 const shape=async()=>{await db.exec('reset role');return JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', '' from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') order by 1,2`)).rows);};
 const M=mig(files[7]),RB=fs.readFileSync('supabase/rollbacks/20261223200000_simple_shifts_switch.rollback.sql','utf8');
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const f of ['simple_shifts_checks()','simple_shifts_blind()'])assert.equal((await db.query("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f])).rows[0].p,false,f);

 // 1 super admin, 3 financial manager (deputy), 6 general manager (receiver), 4/5/7 reception, 8 another general manager, 9 reception without a drawer
 await owner("insert into admins(id,name,role) values($1,'Other GM','general_manager'),($2,'No Drawer','reception')",[id(8),id(9)]);
 const cash=async()=>Number((await one("select coalesce(sum(l.debit-l.credit),0) s from clinic_finance.lines l where l.account='1119' or clinic_finance.is_cash_account(l.account)")).s),
  on1119=async()=>Number((await one("select coalesce(sum(debit-credit),0) s from clinic_finance.lines where account='1119'")).s),blind=async()=>(await one('select enabled e from clinic_finance.blind_count_settings')).e,
  chk=async()=>{await as(1);const v=await sw('check');v.by=Object.fromEntries(v.checks.map(c=>[c.key,c]));return v;},wayOf=async w=>{await as(w);return way();};

 const bn=(await one('select name n from public.inventory_branches where id=$1',[B])).n;
 // only the super admin; reading changes nothing
 for(const w of [3,4,6,8]){await as(w);await assert.rejects(()=>sw('check'),/للسوبر أدمن/);await assert.rejects(()=>sw('on'),/للسوبر أدمن/);}
 await as(1);await assert.rejects(()=>sw('zzz'),/غير معروف/);await assert.rejects(()=>sw(null),/غير معروف/);
 let v=await chk();assert.deepEqual([v.enabled,v.can_turn_on,v.blind,Number(v.unknown_on_way)],[false,false,false,0]);assert.deepEqual([v.by.no_receiver.level,v.by.no_receiver.names],['stop',[bn]]);assert.deepEqual(v.by.no_drawer.names,['No Drawer']);
 await as(1);await assert.rejects(()=>sw('on'),/محدش متحدد يستلم/);assert.equal(await blind(),false);
 // a receiver who left the clinic is no receiver
 await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id});v=await chk();assert.equal(v.can_turn_on,true);assert.deepEqual([v.by.no_deputy.level,v.by.no_deputy.names],['warn',[bn]]);
 await owner('update admins set active=false where id=$1',[id(6)]);v=await chk();assert.equal(v.can_turn_on,false);assert.ok(v.by.no_receiver);await owner('update admins set active=true where id=$1',[id(6)]);
 await as(1);await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id});v=await chk();assert.equal(v.by.no_deputy,undefined);
 // what each warning is about: an old open shift, a drawer of somebody who left, an old-style end, an opening balance. None of them stops ON
 const s4=await open(4,r1);await collect(s4,300,4);const s5=await open(5,r2);await collect(s5,80,5);const s7=await open(7,r3);
 await owner("set session_replication_role=replica");await owner("update clinic_finance.shifts set opened_at=now()-interval '2 days' where id=any($1)",[[s4,s5]]);await owner('update admins set active=false where id=$1',[id(5)]);
 v=await chk();assert.equal(v.by.old_open.n*1,1);assert.equal(v.by.old_open.names[0],(await one('select name n from admins where id=$1',[id(4)])).n);assert.deepEqual(v.by.inactive.names,['Rec Two']);assert.equal(v.can_turn_on,true);
 await owner('update clinic_finance.shifts set ended_at=now() where id=$1',[s7]);v=await chk();assert.deepEqual(v.by.old_end.names,['Rec Three']);await owner('update clinic_finance.shifts set ended_at=null where id=$1',[s7]);
 const oq=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('opening',$1,10,'رصيد','إيصال','{}',$2,$3) returning id",[s7,id(7),key()])).id;v=await chk();assert.deepEqual(v.by.opening.names,['Rec Three']);await owner("update clinic_finance.requests set status='rejected' where id=$1",[oq]);
 await owner('update admins set active=true where id=$1',[id(5)]);await owner("set session_replication_role=origin");v=await chk();for(const k of ['old_end','opening','inactive'])assert.equal(v.by[k],undefined,k);
 await as(1);assert.ok(v.by.safes.names.length>=1);assert.equal(v.by.safes.level,'info');
 // OFF: a reviewer sees nothing on its way
 assert.deepEqual(await wayOf(8),{enabled:false,count:0,amount:0});

 // ON: blind goes on with it, once; pressing twice changes nothing
 await as(1);v=await sw('on');assert.deepEqual([v.enabled,v.blind,v.can_turn_on],[true,true,false]);assert.equal((await sw('on')).enabled,true);assert.equal(Number((await one("select count(*) n from clinic_finance.audit where action='simple_shifts_on'")).n),1);
 const c0=await cash();assert.equal(c0,380);
 // a hand-in, a mid-shift part that arrives short, a late count and a platform share: the clinic's cash in the books never moves by a piastre
 await as(4);let r=await hi('send',{shift_id:s4,amount:300});assert.equal(r.status,'sent');const h4=r.hand_in.id;assert.equal(await cash(),c0);assert.equal(await on1119(),300);v=await chk();assert.deepEqual([Number(v.unknown_on_way),v.left.on_way*1],[0,1]);
 assert.deepEqual(await wayOf(1),{enabled:true,count:1,amount:300});assert.deepEqual(await wayOf(8),{enabled:true,count:1,amount:300});for(const w of [6,3])assert.deepEqual(await wayOf(w),{enabled:true,count:1,amount:null},'whoever may count it sees no figure');
 assert.deepEqual(await wayOf(4).catch(()=>({enabled:false,count:0})),{enabled:false,count:0},'not for cashiers');
 await owner('insert into public.t_vis values($1,$2)',[id(8),[B2]]);assert.equal((await wayOf(8)).count,0,'another branch');await owner('delete from public.t_vis');
 await collect(s7,70,7);const pe=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('treasury_transfer_out',$1,'نسبة',$2,$3) returning id",[key(),s7,id(7)])).id;await owner("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1119',25,0),($1,'1111',0,25)",[pe]);
 v=await chk();assert.equal(Number(v.unknown_on_way),25,'money in 1119 that nobody holds is said, not hidden');await owner("insert into clinic_finance.platform_custody(register_id,holder_id) values($1,$2)",[main.id,id(3)]);await owner("insert into clinic_finance.platform_handovers(from_shift,total,created_by) values($1,25,$2)",[s7,id(7)]);
 v=await chk();assert.equal(Number(v.unknown_on_way),0);assert.equal(await cash(),c0+70);assert.equal(Number((await wayOf(1)).amount),325);
 // received 290 of 300: 1119 is empty of it and the 10 is on the giver's shift, as a difference to decide
 await as(6);await hi('receive',{id:h4,amount:290});assert.equal(await on1119(),25);assert.equal(await cash(),c0+70);v=await chk();assert.deepEqual([Number(v.unknown_on_way),v.left.on_way*1],[0,0]);

 // OFF with things in flight: allowed, blind goes back, and what is on its way still ends properly
 const run=async()=>{await db.exec('reset role');return (await db.query('select clinic_finance.simple_shift_auto_close_run() v')).rows[0].v;};
 assert.equal((await run()).closed,1);const q=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('expense',$1,5,'طلب اختبار','إيصال','{}',$2,$3) returning id",[s5,id(5),key()])).id;
 await as(1);v=await sw('off');assert.deepEqual([v.enabled,v.blind,v.can_turn_on,v.left.uncounted*1],[false,false,true,1]);assert.equal((await sw('off')).enabled,false);assert.equal(Number((await one("select count(*) n from clinic_finance.audit where action='simple_shifts_off'")).n),1);
 await as(5);const st=await hi('state');assert.equal(st.enabled,false);assert.equal(st.uncounted.length,1);r=await hi('send',{shift_id:s5,amount:80});assert.equal(r.status,'sent');await as(6);assert.equal((await hi('inbox')).incoming.length,1);await hi('receive',{id:r.hand_in.id,amount:80});
 assert.equal(await cash(),c0+70);v=await chk();assert.deepEqual([Number(v.unknown_on_way),v.left.on_way*1,v.left.uncounted*1],[0,0,0]);
 // a request left on a shift this system closed follows its owner even after OFF; one on a shift closed the old way stays, as today
 const old=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('expense',$1,5,'طلب اختبار','إيصال','{}',$2,$3) returning id",[s7,id(7),key()])).id;await owner("set session_replication_role=replica");await owner("update clinic_finance.shifts set status='submitted',closed_at=now(),counted=0 where id=$1",[s7]);await owner("set session_replication_role=origin");
 const n5=await open(5,r2);await open(7,r3);const where=async i=>(await one('select shift_id s from clinic_finance.requests where id=$1',[i])).s;assert.equal(await where(q),n5);assert.equal(await where(old),s7);

 // the owner's own blind setting survives a round trip, and the rollback needs OFF
 await owner('update clinic_finance.blind_count_settings set enabled=true');await as(1);await sw('on');await as(1);assert.equal((await sw('off')).blind,true);await owner('update clinic_finance.blind_count_settings set enabled=false');
 await as(1);await hi('settings_save',{enabled:true});assert.equal(await blind(),true,'every path');await db.exec('reset role');await assert.rejects(()=>db.exec(RB),/اقفل الورديات/);await db.exec('rollback');await as(1);await sw('off');assert.equal(await blind(),false);
 console.log('PASS simple shifts switch: list from the live state, only a missing receiver stops it, blind goes with it and comes back, OFF leaves nothing stuck, cash in the books never moves, 1119 always explained, blind figure, exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
