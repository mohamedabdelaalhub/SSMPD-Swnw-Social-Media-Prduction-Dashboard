// ci:fast
// 20261223180000 «مين لسه عنده فلوس»: every kind of open money by name, blind for whoever counts, the 12:00 alert in the bell without a job, reminders, settings choices.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,key,id,owner,call,mig,open,collect,B,B2,main,r1,r2,r3,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],hi=(a,p={},k=key())=>call('clinic_finance_hand_in',[a,p,k]),mh=(a,p={})=>call('clinic_finance_money_holders',[a,p]);
 await db.exec(`reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);create table public.t_guard(v jsonb);
  create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select v from public.t_guard $$;
  create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));
  create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select '{"notices":[{"key":"old:1","type":"task","id":"1","at":"2026-01-01T00:00:00Z","message":"قديم","read":true}],"unread":0,"limited":false}'::jsonb $$;
  revoke all on function public.personal_home_inbox() from public,anon;grant execute on function public.personal_home_inbox() to authenticated;
  create table public.t_vis(admin_id uuid,branches uuid[]);create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select coalesce((select p=any(branches) from public.t_vis where admin_id=public.my_admin_id()),true) $$;
  create table clinic_finance.platform_custody(register_id uuid primary key,holder_id uuid not null,start_date date not null default current_date,active boolean not null default true);
  create table clinic_finance.platform_handovers(id uuid primary key default gen_random_uuid(),register_id uuid,from_shift uuid,total numeric(14,2) not null,status text not null default 'in_transit',created_by uuid not null,created_at timestamptz not null default now());`);
 const files=['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000','20261223180000'];
 {const T=fs.readFileSync('tests/simple-shifts-who-holds-live-rollback.sql','utf8');for(const n of files)assert.equal(T.split('-- >>> body '+n+' >>>\n')[1].split('\n-- <<< body '+n)[0],mig(n).split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == '+n);
  await db.exec('alter table public.admins add column if not exists user_id uuid;update public.admins set user_id=id');const my=(await db.query("select pg_get_functiondef('public.my_admin_id()'::regprocedure) d")).rows[0].d;
  await db.exec("create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$");const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);await db.exec(my);assert.equal(rows.length,9,JSON.stringify(rows));assert.deepEqual(rows.filter(r=>r.result!=='PASS'),[]);}
 await db.exec('reset role');for(const n of files.slice(0,5))await db.exec(mig(n));
 const shape=async()=>{await db.exec('reset role');return JSON.stringify((await db.query(`select 'f' k, p.oid::regprocedure::text n, md5(prosrc)||provolatile::text h, coalesce((select string_agg(a::text,',' order by a::text) from unnest(proacl) a),'') a from pg_proc p join pg_namespace s on s.oid=pronamespace where nspname in ('clinic_finance','public')
   union all select 't', c.oid::regclass::text, '', '' from pg_class c join pg_namespace s on s.oid=relnamespace where nspname in ('clinic_finance','public') order by 1,2`)).rows);};
 const M=mig('20261223180000'),RB=fs.readFileSync('supabase/rollbacks/20261223180000_simple_shifts_who_holds.rollback.sql','utf8');
 const s0=await shape();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await shape(),s0,'exact rollback');await db.exec(M);
 for(const f of ['hand_in_open_items()','money_notices_feed()','money_inbox_merge(jsonb)','home_inbox_before_money()'])assert.equal((await db.query("select has_function_privilege('authenticated',$1,'execute') p",['clinic_finance.'+f])).rows[0].p,false,f);
 const bell=async who=>{await as(who);return (await call('personal_home_inbox',[])).notices.filter(n=>/^money/.test(n.type));};

 // who: 1 super admin, 3 financial manager (deputy), 6 general manager (receiver), 4/5/7 reception. A second general manager counts nothing
 await owner("insert into admins(id,name,role) values($1,'Other GM','general_manager')",[id(8)]);
 // OFF: nothing new for anyone
 const p1shift=await open(7,r3);await owner("insert into clinic_finance.platform_custody(register_id,holder_id) values($1,$2)",[main.id,id(3)]);await owner("insert into clinic_finance.platform_handovers(from_shift,total,created_by,created_at) values($1,25,$2,now()-interval '3 days')",[p1shift,id(7)]);
 await as(1);{const v=await mh('list');assert.equal(v.enabled,false);assert.equal(v.can_setup,true);assert.deepEqual([v.items,v.working,v.late],[[],[],0]);}assert.deepEqual(await bell(1),[]);
 await as(4);await assert.rejects(()=>mh('list'),/للإدارة بس/);await as(3);await assert.rejects(()=>mh('options'),/سوبر أدمن/);

 // choices for the settings: only safes that saving accepts
 await as(1);{const o=await mh('options');assert.equal(o.deadline_time,'12:00');const b=o.branches.find(y=>y.id===B);assert.ok(b);assert.equal(o.branches.some(y=>y.id===B2),false,'a branch without a reception drawer needs no receiver');assert.equal(b.current,null);
  assert.equal(b.registers.find(r=>r.id===rs.id).admin_id,id(6));assert.equal(b.registers.find(r=>r.main).admin_id,null);assert.ok(o.people.some(q=>q.id===id(3)));assert.equal(o.people.some(q=>q.id===id(4)),false);}
 await hi('settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true});await as(1);assert.equal((await mh('options')).branches.find(y=>y.id===B).current.receiver_admin,id(6));

 // one of each: uncounted, waiting hand-in, part on its way, platform share, two open drawers
 const a1=await open(4,r1);await collect(a1,300,4);await owner("update clinic_finance.shifts set opened_at=now()-interval '26 hours' where id=$1",[a1]);await db.exec('reset role');await db.query('select clinic_finance.simple_shift_auto_close_run()');
 const b1=await open(5,r2);await collect(b1,100,5);await collect(p1shift,70,7);await as(5);await call('clinic_finance_peer_handover',['request',{from_shift:b1,to_shift:p1shift,amount:20},key()]);await as(5);const h=(await hi('send',{shift_id:b1,amount:80})).hand_in;
 const list=async who=>{await as(who);return mh('list');},by=(v,k)=>v.items.find(i=>i.kind===k);
 let v=await list(1);assert.deepEqual(v.items.map(i=>[i.kind,Number(i.amount)]).sort(),[['hand_in',80],['part',20],['platform',25],['uncounted',300]]);assert.deepEqual(v.working.map(i=>[i.id,Number(i.amount)]),[[p1shift,70]]);assert.equal(Number(v.total),495);assert.equal(v.people,3);
 assert.equal(by(v,'uncounted').name,(await one('select name n from admins where id=$1',[id(4)])).n);assert.equal(by(v,'uncounted').to_name,null);assert.equal(by(v,'hand_in').to_name,'Holder');assert.equal(by(v,'platform').late,true,'platform shares have the same deadline');
 // money on the list = the ledger: open drawers + 1119 (the platform row here is a stand-in without an entry)
 assert.equal(Number((await one("select sum(l.debit-l.credit) s from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where clinic_finance.is_cash_account(l.account) or l.account='1119'")).s),470);
 // blind: the receiver and the deputy get no amount and no total; a manager who counts nothing sees all
 for(const w of [6,3]){v=await list(w);for(const i of [...v.items.filter(i=>i.kind!=='platform'),...v.working])assert.equal(i.amount,null,w+' '+i.kind);assert.equal(v.total,null);assert.equal(Number(by(v,'platform').amount),25);assert.equal(v.can_setup,false);assert.doesNotMatch(JSON.stringify(v,(k,z)=>/^id$|at$/.test(k)?undefined:z),/300|495|80|20|70/);}
 v=await list(8);assert.equal(Number(v.total),495);await owner('insert into public.t_vis values($1,$2)',[id(8),[B2]]);v=await list(8);assert.deepEqual([v.items,v.working,v.people],[[],[],0],'only the branches they see');

 // 12:00: nothing before it, one line per late item for the super admin only, no amount, read once, gone when done
 await owner("update clinic_finance.uncounted_closes set due_at=now()+interval '1 hour'");await owner("update clinic_finance.hand_ins set due_at=now()+interval '1 hour'");await owner("update clinic_finance.hand_in_parts set due_at=now()+interval '1 hour'");
 let n=await bell(1);assert.deepEqual(n.map(i=>i.type),['money_late']);assert.match(n[0].message,/منصات/);
 await owner("update clinic_finance.uncounted_closes set due_at=now()-interval '1 minute'");await owner("update clinic_finance.hand_ins set due_at=now()-interval '1 minute'");
 n=await bell(1);assert.equal(n.length,3);assert.doesNotMatch(n.map(i=>i.message).join(' ').replace(/Test \d/g,''),/\d/);assert.equal((await call('personal_home_inbox',[])).unread,3);assert.equal((await call('personal_home_inbox',[])).notices.length,4,'the old lines stay');
 await owner('insert into public.personal_notice_reads values($1,$2)',[id(1),'money_late:'+h.id]);assert.equal((await bell(1)).find(i=>i.id===h.id).read,true);
 for(const w of [3,4,6])assert.deepEqual(await bell(w),[],'alerts are for the owner: '+w);
 assert.equal((await list(1)).late,3);

 // reminders: to the person it waits for, no amount, once an hour, never to oneself
 await as(6);let r=await mh('remind',{});assert.equal(r.reminded.length,3,'cashier, colleague, platform holder: '+JSON.stringify(r));
 n=await bell(4);assert.equal(n.length,1);assert.equal(n[0].type,'money_ask');assert.equal(n[0].id,'uncounted');assert.match(n[0].message,/Holder بيفكّرك: عدّ فلوس ورديتك/);assert.doesNotMatch(n[0].message.replace(/Test \d/g,''),/\d/);
 assert.match((await bell(7))[0].message,/أكّد استلام الفلوس من/);assert.match((await bell(3))[0].message,/نسبة المنصات/);assert.deepEqual(await bell(6),[]);
 await as(1);assert.equal((await mh('remind',{})).reminded.length,1,'only the receiver was skipped');await as(1);assert.deepEqual((await mh('remind',{})).reminded,[]);assert.equal((await bell(6)).length,1);assert.ok((await list(1)).items.every(i=>i.reminded_at));

 // done: off the list and out of the bell
 await as(4);await hi('send',{shift_id:a1,amount:300});assert.deepEqual(await bell(4),[]);await as(6);await hi('receive',{id:h.id,amount:80});assert.deepEqual(await bell(6),[]);
 v=await list(1);assert.deepEqual(v.items.map(i=>i.kind).sort(),['hand_in','part','platform']);assert.equal(v.late,1);
 // a part that arrives short, giver without a shift: stays by name, never late, no reminder; and a shift the close had to leave open
 await as(7);await hi('receive',{id:by(v,'part').id,amount:15});v=await list(1);assert.equal(Number(by(v,'remainder').amount),5);assert.equal(by(v,'remainder').late,false);
 const d1=await open(4,r1);await collect(d1,60,4);await owner("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('opening',$1,40,'رصيد أول','إيصال','{}',$2,$3)",[d1,id(4),key()]);await owner("update clinic_finance.shifts set opened_at=now()-interval '50 hours' where id=$1",[d1]);
 await db.exec('reset role');await db.query('select clinic_finance.simple_shift_auto_close_run()');v=await list(1);assert.match(by(v,'blocked').why,/رصيد أول/);assert.equal(v.working.some(i=>i.id===d1),false,'listed once');assert.match((await bell(1)).map(i=>i.message).join(),/لسه مفتوحة باسم/);
 // differences waiting for a decision are counted here and decided elsewhere
 assert.equal(v.differences,Number((await one("select count(*) n from clinic_finance.cash_cases where status<>'decided'")).n));
 await db.exec('reset role');await db.exec(RB);await as(1);assert.equal((await call('personal_home_inbox',[])).notices.length,1);
 console.log('PASS simple shifts who holds: OFF empty; every kind once by name; total = ledger; blind for whoever counts; branches; 12:00 alert without a job, no amount, gone when done; reminders once an hour; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
