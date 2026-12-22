// ci:fast
// 20261222200000 «مشكلتك اتحلت؟»: before / after 10 minutes, another person's request refused, rejected never asked, old done never asked,
// solve, reopen (same number, reply kept), second round, double tap, counts (silence is not solved), read-only wall attached, rollback.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),assert=require('node:assert/strict');
(async()=>{const db=new PGlite();
 await db.exec(`create role anon;create role authenticated;create role service_role;grant usage on schema public to authenticated;
  create schema auth;create function auth.role() returns text language sql stable as $$select 'authenticated'$$;
  create table admins(id uuid primary key,email text not null,name text,role text,active boolean default true);
  create function my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from admins where id=my_admin_id() and role=r)$$;
  create table wall_calls(n int);create function ro_wall_attach() returns void language sql as $$insert into wall_calls values(1)$$;
  create schema storage;grant usage on schema storage to authenticated;
  create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(id uuid primary key default gen_random_uuid(),bucket_id text,name text);alter table storage.objects enable row level security;`);
 const id=n=>'65000000-0000-4000-8000-'+String(n).padStart(12,'0');
 for(const [n,r] of [[1,'super_admin'],[3,'reception'],[4,'designer']])await db.query('insert into admins(id,email,name,role) values($1,$2,$3,$4)',[id(n),'a'+n+'@x.test','u'+n,r]);
 const read=f=>fs.readFileSync(f,'utf8');
 await db.exec(read('supabase/migrations/20261215400000_modification_requests.sql'));
 const sql=async(q,a)=>{await db.exec('reset role');return (await db.query(q,a)).rows;};
 const as=async n=>{await db.exec('reset role');await db.query("select set_config('test.admin',$1,false)",[n?id(n):'']);await db.exec('set role authenticated');};
 const call=async(fn,args=[])=>(await db.query(`select public.${fn}(${args.map((_,i)=>'$'+(i+1)).join(',')}) r`,args)).rows[0].r;
 const P=JSON.stringify({body:'زرار الحفظ مش بيعمل حاجة لما أدوس عليه',screen:'x',screen_label:'x'});
 // ops SQL, as the main chat does it: update + log
 const done=async(rid,ago,status='done',note='اتظبط، جرّب')=>{await sql(`update modreq.requests set status=$2,status_note=$3,status_at=now()-($4||' minutes')::interval where id=$1`,[rid,status,note,ago]);
  await sql(`insert into modreq.status_log(request_id,from_status,to_status,note) values($1,'new',$2,$3)`,[rid,status,note]);};
 await as(3);const old=await call('modification_request_submit',[P]);await done(old.id,60);
 const M=read('supabase/migrations/20261222200000_modification_followups.sql');await db.exec('reset role');await db.exec(M);
 await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 assert.equal((await sql('select count(*)::int n from wall_calls'))[0].n,1,'read-only wall attached');
 // the start stamp is pushed back so that «N minutes ago» falls after it
 await sql("update modreq.followup_start set at=now()-interval '30 minutes'");
 await as(3);const a=await call('modification_request_submit',[P]),b=await call('modification_request_submit',[P]),c=await call('modification_request_submit',[P]);
 const list=async(all=false)=>call('modification_request_followups',[all]);
 const st=async x=>(await list()).items.find(i=>i.id===x.id);
 await done(a.id,9);await as(3);assert.equal((await st(a)).state,'wait','before 10 minutes');
 const answer=(x,v,t,round)=>call('modification_request_followup_answer',[x.id,v,t,round]);
 await assert.rejects(async()=>answer(a,'solved','',(await st(a)).round),/لسه مش مطلوب/);
 await done(a.id,11);await done(b.id,12);await done(c.id,15,'rejected','مش هينفع');await as(3);
 assert.equal((await st(a)).state,'ask','after 10 minutes');assert.equal((await st(c)).state,'','rejected is not asked');assert.equal((await st(old)).state,'','done before the migration');
 assert.deepEqual((await list()).counts,{solved:0,still:0,unconfirmed:2,due:2},'silence is not solved');
 const ra=(await st(a)).round,rb=(await st(b)).round;
 await as(4);await assert.rejects(()=>answer(a,'solved','',ra),/لصاحب الطلب بس/);await assert.rejects(()=>list(true),/للمالك والإدارة بس/);
 assert.equal((await list()).items.length,0);await as(1);await assert.rejects(()=>answer(a,'solved','',ra),/لصاحب الطلب بس/,'not even a manager');
 await as(null);await assert.rejects(()=>list(),/سجل الدخول/);
 await as(3);await assert.rejects(()=>db.query('select * from modreq.followups'),/permission denied/);
 assert.equal((await answer(a,'solved','',ra)).state,'solved');assert.equal((await answer(a,'still','بعد التأكيد',ra)).already,true,'double tap');
 await assert.rejects(()=>answer(b,'still','لا',rb),/3 حروف/);await assert.rejects(()=>answer(b,'still','ا'.repeat(501),rb),/500 حرف/);
 let r=await answer(b,'still','لسه بيلف وما بيحفظش',rb);assert.equal(r.state,'still');assert.equal(r.number,b.number);
 assert.equal((await answer(b,'still','تاني',rb)).already,true);
 let row=(await sql('select status,status_note,mail_status from modreq.requests where id=$1',[b.id]))[0];
 assert.deepEqual(row,{status:'in_progress',status_note:'اتظبط، جرّب',mail_status:'pending'},'reopened, reply kept');
 // the watcher's query gives the latest reopen; a solved answer does not move it
 const poll=async()=>(await sql("select f.id,r.number from modreq.followups f join modreq.requests r on r.id=f.request_id where f.answer='still' order by f.id desc limit 1"))[0];
 assert.equal(Number((await poll()).number),Number(b.number));
 // the read-only supervisor may read all, as for the list
 await db.exec('reset role');await db.exec('create function modreq.can_read_all() returns boolean language sql stable as $$select true$$');
 await as(4);assert.equal((await list(true)).items.length,4);await assert.rejects(()=>answer(b,'solved','',rb),/لصاحب الطلب بس/);
 await db.exec('reset role');await db.exec('drop function modreq.can_read_all()');
 assert.equal((await sql('select count(*)::int n from modreq.followups where request_id=$1',[b.id]))[0].n,1);
 await as(1);assert.deepEqual((await list(true)).counts,{solved:1,still:1,unconfirmed:0,due:0});
 // second round
 await done(b.id,10,'done','اتظبط تاني');await as(3);let s=await st(b);assert.equal(s.state,'ask');
 await assert.rejects(()=>answer(b,'solved','',new Date(0).toISOString()),/حالة الطلب اتغيّرت/);
 r=await answer(b,'solved','',s.round);assert.equal(r.state,'solved');assert.deepEqual(r.rounds.map(x=>[x.answer,x.reply]),[['still','اتظبط، جرّب'],['solved','اتظبط تاني']]);
 // existing manager RPC and history still work
 await as(1);const L=await call('modification_request_list',[null]);assert.ok(L.items.find(i=>i.id===b.id).history.some(h=>/لسه فيه مشكلة/.test(h.note)));
 await db.exec('reset role');await db.exec(read('supabase/rollbacks/20261222200000_modification_followups.rollback.sql'));
 assert.equal((await sql('select count(*)::int n from modreq.followups'))[0].n,3,'answers kept by rollback');
 await db.exec(M);await db.exec('delete from modreq.followups');await db.exec(read('supabase/rollbacks/20261222200000_modification_followups.rollback.sql'));
 assert.equal((await sql("select to_regclass('modreq.followups') t"))[0].t,null);
 console.log('modification-followups-sql: ok');await db.close();
})().catch(e=>{console.error(e);process.exit(1);});
