// ci:fast
// 20261209200000 «تنبيه النظام» — the Masa bridge is down (owner 2026-12-09 via main chat 8). PGlite:
//  - recipients = active super_admin / financial_manager / accountant (main OR extra role) ∪ ops_private.system_alert_extra, deduped;
//    reception / page_manager / inactive admins get nothing; the extra list ships empty;
//  - the same kind within 10 minutes is not fanned out twice; another kind is; message clipped to 300 / default text;
//  - public.system_alert_notify is service_role only (authenticated / anon refused); bad kind refused;
//  - the bell (personal_home_inbox) shows «⚠️ تنبيه النظام: …» type sys_alert key sys:<id> for the recipient only, unread count;
//  - public.system_alert_notice(id): own only, marks read (bell «read»); RLS: own rows only; no insert for authenticated;
//  - rollback restores the bell chain and removes everything.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG='supabase/migrations/20261209200000_system_alert_notices.sql',RB='supabase/rollbacks/20261209200000_system_alert_notices.rollback.sql';
const A=n=>'00000000-0000-4000-8000-00000000000'+n;
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to anon,authenticated,service_role;
  create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,role text,active boolean default true);
  create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.me',true),'')::uuid$$;
  grant execute on function public.my_admin_id() to authenticated;
  create table public.personal_notice_reads(admin_id uuid not null,notice_key text not null,primary key(admin_id,notice_key));grant select,insert on public.personal_notice_reads to authenticated;
  create function public.personal_home_inbox() returns jsonb language sql stable security definer as $$select jsonb_build_object('notices',jsonb_build_array(jsonb_build_object('key','task:1','type','task','id','1','at','2026-01-01T00:00:00Z','message','قديم','read',true)),'unread',0,'limited',false)$$;
  grant execute on function public.personal_home_inbox() to authenticated;
  insert into public.admins values('${A(1)}','SA','super_admin',true),('${A(2)}','FM','financial_manager',true),('${A(3)}','ACC','accountant',true),
   ('${A(4)}','REC','reception',true),('${A(5)}','REC+FM','reception',true),('${A(6)}','OLD SA','super_admin',false),('${A(7)}','Owner','general_manager',true),('${A(8)}','PM','page_manager',true);
  insert into public.admin_extra_roles values('${A(5)}','financial_manager'),('${A(1)}','accountant');`);
 const M=fs.readFileSync(MIG,'utf8');
 { const live=fs.readFileSync('tests/system-alert-notices-live-rollback.sql','utf8'),core=M.replace('\nbegin;\n','\n').replace(/commit;\s*$/,'').trim().split('\n').slice(1).join('\n');
   assert.ok(live.includes(core),'live dry-run has the migration body verbatim (minus its own begin / commit)');assert.match(live,/rollback;\s*$/);assert.match(live,/admin_extra_roles xr_e/); }await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const before=(await db.query(`select pg_get_functiondef('public.personal_home_inbox()'::regprocedure) d`)).rows[0].d;
 assert.match(before,/system_alert_inbox_merge/,'bell wrapped');
 assert.equal((await db.query('select count(*)::int n from ops_private.system_alert_extra')).rows[0].n,0,'extra list ships empty');
 const svc=async(k,m)=>{await db.exec('set role service_role');try{return (await db.query('select public.system_alert_notify($1,$2) v',[k,m])).rows[0].v;}finally{await db.exec('reset role');}};
 const as=async(n,sql,p)=>{await db.query("select set_config('test.me',$1,false)",[n?A(n):'']);await db.exec('set role authenticated');try{return (await db.query(sql,p)).rows;}finally{await db.exec('reset role');}};
 const inbox=async n=>(await as(n,'select public.personal_home_inbox() v'))[0].v;
 // door: service_role only
 for(const r of ['authenticated','anon']){await db.exec('set role '+r);await assert.rejects(()=>db.query("select public.system_alert_notify('bridge_down','x')"),/permission denied/,r);await db.exec('reset role');}
 await assert.rejects(()=>svc('nope','x'),/نوع تنبيه غير معروف/);
 // fan-out
 let r=await svc('bridge_down',null);assert.deepEqual(r,{ok:true,sent:4},'SA, FM, ACC, REC+FM (extra role) — deduped SA (main+extra)');
 const who=async k=>(await db.query('select array_agg(a.name order by a.name) w from public.system_alert_notices n join public.admins a on a.id=n.recipient_admin_id where n.kind=$1',[k])).rows[0].w;
 assert.deepEqual(await who('bridge_down'),['ACC','FM','REC+FM','SA']);
 assert.match((await db.query("select message from public.system_alert_notices limit 1")).rows[0].message,/^الربط مع ماسا واقع/,'default text');
 assert.deepEqual(await svc('bridge_down','again'),{ok:true,sent:0},'same kind within 10 min → skipped');
 assert.deepEqual(await svc('bridge_reminder','x'.repeat(400)),{ok:true,sent:4},'another kind goes out');
 assert.equal((await db.query("select max(length(message))::int n from public.system_alert_notices where kind='bridge_reminder'")).rows[0].n,300,'clipped to 300');
 await db.query("update public.system_alert_notices set created_at=now()-interval '11 minutes' where kind='bridge_down'");
 // owner + Shrouk added by the main chat after release
 await db.query(`insert into ops_private.system_alert_extra(admin_id,note) values('${A(7)}','owner'),('${A(1)}','dup of a role')`);
 r=await svc('bridge_down','الربط واقع من 10 دقايق');assert.equal(r.sent,5,'after 10 min it goes out again + the owner from the extra list, SA once');
 // the bell
 let b=await inbox(2);const sys=b.notices.filter(n=>n.type==='sys_alert');
 assert.equal(sys.length,3);assert.match(sys[0].key,/^sys:/);assert.match(sys[0].message,/^⚠️ تنبيه النظام: الربط واقع من 10 دقايق$/);assert.equal(b.unread,3);
 assert.ok(b.notices.some(n=>n.key==='task:1'),'older notices kept');
 for(const n of [4,8])assert.equal((await inbox(n)).notices.filter(x=>x.type==='sys_alert').length,0,'reception / page manager: nothing');
 assert.equal((await inbox(7)).notices.filter(x=>x.type==='sys_alert').length,1,'owner via the extra list');
 // RLS + open
 assert.equal((await as(4,'select count(*)::int n from public.system_alert_notices'))[0].n,0,'RLS own only');
 assert.equal((await as(2,'select count(*)::int n from public.system_alert_notices'))[0].n,3);
 await assert.rejects(()=>as(2,"insert into public.system_alert_notices(recipient_admin_id,kind,message) values($1,'bridge_up','x')",[A(2)]),/permission denied/);
 const nid=sys[0].id;
 await assert.rejects(()=>as(4,'select public.system_alert_notice($1) v',[nid]),/مش ليك/);
 const o=(await as(2,'select public.system_alert_notice($1) v',[nid]))[0].v;
 assert.equal(o.kind,'bridge_down');assert.equal(o.message,'الربط واقع من 10 دقايق');assert(o.down_since,'down since the first bridge_down');
 b=await inbox(2);assert.equal(b.notices.find(n=>n.id===nid).read,true);assert.equal(b.unread,2);
 await svc('bridge_up',null);const up=(await inbox(2)).notices.find(n=>n.type==='sys_alert');assert.match(up.message,/رجع يشتغل/);
 assert.equal((await as(2,'select public.system_alert_notice($1) v',[up.id]))[0].v.down_since,null,'recovery notice: no down_since');
 // rollback
 await db.exec(fs.readFileSync(RB,'utf8'));
 assert.doesNotMatch((await db.query(`select pg_get_functiondef('public.personal_home_inbox()'::regprocedure) d`)).rows[0].d,/system_alert/);
 assert.equal((await as(2,'select public.personal_home_inbox() v'))[0].v.notices.length,1,'bell back to the layer below');
 for(const f of ['public.system_alert_notify(text,text)','public.system_alert_notice(uuid)','ops_private.system_alert_fanout(text,text)'])
   assert.equal((await db.query('select to_regprocedure($1) r',[f])).rows[0].r,null,f);
 assert.equal((await db.query("select to_regclass('public.system_alert_notices') r")).rows[0].r,null);
 assert.equal((await db.query("select count(*)::int n from public.personal_notice_reads where notice_key like 'sys:%'")).rows[0].n,0);
 await db.exec(M);await db.exec(fs.readFileSync(RB,'utf8'));
 console.log('PASS system alert notices (mig 20261209200000): SA/FM/ACC (main or extra role) + extra list, deduped; reception/PM/inactive none; 10-min dedupe per kind; service_role-only door; bell sys_alert + unread; open own only marks read; RLS; rollback + re-apply.');
})().catch(e=>{console.error(e);process.exit(1);});
