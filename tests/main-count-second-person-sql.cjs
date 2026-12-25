// ci:fast
// 20261226020000: every main count waits for a second person, matching or not. The REAL count, close, weekly-count and review functions.
const boot=require('./helpers/simple-shifts.cjs'),fs=require('fs'),assert=require('assert/strict');
(async()=>{const x=await boot(),{db,as,key,id,owner,call,mig,open,collect,B,main,rs}=x;
try{
 const one=async(q,a=[])=>(await owner(q,a))[0],sf=(a,p={},k=key())=>call('clinic_finance_safes',[a,p,k]);
 await db.exec(`reset role;create table if not exists public.admin_extra_roles(admin_id uuid,role text);
  create table if not exists public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));
  create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select '{"notices":[],"unread":0,"limited":false}'::jsonb $$;
  revoke all on function public.personal_home_inbox() from public,anon;grant execute on function public.personal_home_inbox() to authenticated;
  create table public.t_vis(admin_id uuid,branches uuid[]);create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable security definer set search_path=pg_catalog,public as $$ select coalesce((select p=any(branches) from public.t_vis where admin_id=public.my_admin_id()),true) $$;
  create or replace function clinic_reception.shift_guard_state() returns jsonb language sql stable security definer set search_path=pg_catalog,public as $$ select null::jsonb $$;`);
 // the real settlement file (accounts 4119 / 5227 and its guards) and the real main count function
 await db.exec(mig('20261124190000'));{const t=mig('20261122200000'),f=t.slice(t.indexOf('create function public.clinic_finance_main_count('),t.indexOf('create function public.clinic_finance_main_count_status('));await db.exec(f+';revoke all on function public.clinic_finance_main_count(jsonb,text,uuid) from public,anon;grant execute on function public.clinic_finance_main_count(jsonb,text,uuid) to authenticated');}
 for(const n of ['20261223120000','20261223140000','20261223150000','20261223160000','20261223170000','20261223180000','20261223190000'])await db.exec(mig(n));
 const M=mig('20261226020000'),RB=fs.readFileSync('supabase/rollbacks/20261226020000_main_count_second_person.rollback.sql','utf8'),def=async()=>{await db.exec('reset role');return JSON.stringify((await db.query("select pg_get_functiondef(p.oid) d,(select string_agg(a::text,',' order by a::text) from unnest(proacl) a) a,to_regclass('clinic_finance.main_second_saved_defs')::text t from pg_proc p where oid='public.clinic_finance_main_count(jsonb,text,uuid)'::regprocedure")).rows);};
 await open(3,main);await as(1);await call('clinic_finance_hand_in',['settings_save',{branch_id:B,receiver_admin:id(6),receiver_register:rs.id,deputy_admin:id(3),deputy_register:main.id,enabled:true},key()]);
 const cur=async()=>(await one("select id from clinic_finance.shifts where register_id=$1 and status='open'",[main.id])).id,st=async s=>one('select status,reviewed_by from clinic_finance.shifts where id=$1',[s]),seen=async()=>{await as(1);return (await sf('list')).safes.find(z=>z.id===main.id).last_status;};
 await collect(await cur(),400,3);const count=async()=>{const s=await cur();await as(3);assert.equal((await sf('count',{register_id:main.id,amount:400,counts:{'200':2}})).status,'done');return s;};
 // before this file: a matching count reviewed itself
 assert.equal((await st(await count())).status,'reviewed');
 {const T=fs.readFileSync('tests/main-count-second-person-live-rollback.sql','utf8');assert.equal(T.split('-- >>> body 20261226020000 >>>\n')[1].split('\n-- <<< body')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
  await db.exec('reset role');const rows=(await db.exec(T)).flatMap(r=>r.rows||[]).filter(r=>r.result);assert.deepEqual(rows.map(r=>r.result),['PASS','PASS','PASS','PASS'],JSON.stringify(rows));}
 const d0=await def();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');await db.exec(RB);assert.equal(await def(),d0,'exact rollback');await db.exec(M);
 // after: it waits, from the weekly sheet and from the old button; the counter cannot review it, somebody else can; the next count is not held up
 const a=await count();assert.deepEqual(await st(a),{status:'submitted',reviewed_by:null});assert.equal(await seen(),'main_waiting');assert.equal(Number((await one('select count(*) n from clinic_finance.cash_cases where shift_id=$1',[a])).n),0,'matching: no case');
 const b=await cur();await as(3);const r=await call('clinic_finance_main_count',[{'200':2},'',key()]);assert.equal(r.closed_shift,b);assert.equal((await st(b)).status,'submitted');
 await as(3);await assert.rejects(()=>call('clinic_finance_review_shift',[b,'مطابق']),/بنفسك/);await as(1);await call('clinic_finance_review_shift',[b,'مطابق']);assert.deepEqual(await st(b),{status:'reviewed',reviewed_by:id(1)});assert.equal(await seen(),'matched');
 await db.exec('reset role');await db.exec(RB);assert.equal(await def(),d0);
 console.log('PASS main count: a matching count waits for a second person too, never the counter; next count not held up; exact rollback');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
