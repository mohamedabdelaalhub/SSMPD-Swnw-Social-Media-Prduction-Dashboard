// ci:fast
// 20261231900000: a staff sign-in is recorded. PGlite with the rules of login_sessions: the screen writes the row and reads its id back in one request,
// then writes «last seen» and the sign-out by that id. Before, only managers could read, so the whole request was refused; now a person reads their own
// rows, nobody else's, and still cannot write a row for another person.
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),N='20261231900000_login_own_session',MIG=fs.readFileSync(path.join(root,'supabase/migrations',N+'.sql'),'utf8'),RB=fs.readFileSync(path.join(root,'supabase/rollbacks',N+'.rollback.sql'),'utf8'),id=n=>'00000000-0000-4000-8000-00000000000'+n;
(async()=>{const db=new PGlite();try{
 await db.exec(`create role authenticated;create table public.login_sessions(id uuid primary key default gen_random_uuid(),admin_id uuid,login_at timestamptz default now(),last_seen_at timestamptz,logout_at timestamptz);alter table public.login_sessions enable row level security;
 create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;create function public.is_super() returns boolean language sql stable as $$select public.my_admin_id()='${id(1)}'$$;
 create policy "own insert session" on public.login_sessions for insert to authenticated with check(admin_id=public.my_admin_id());create policy "own update session" on public.login_sessions for update to authenticated using(admin_id=public.my_admin_id()) with check(admin_id=public.my_admin_id());create policy "super reads sessions" on public.login_sessions for select to authenticated using(public.is_super());
 grant usage on schema public to authenticated;grant select,insert,update on public.login_sessions to authenticated;`);
 const as=async(n,f)=>{await db.query("select set_config('t.me',$1,false)",[id(n)]);await db.exec('set role authenticated');try{return await f();}finally{await db.exec('reset role');}},enter=n=>db.query('insert into public.login_sessions(admin_id) values($1) returning id',[id(n)]),n=async()=>(await db.query('select id from public.login_sessions')).rows.length;
 await assert.rejects(()=>as(2,()=>enter(2)),/row-level security/,'the fault');await as(1,()=>enter(1));await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/من قبل/);await db.exec('rollback');
 const s=(await as(2,()=>enter(2))).rows[0].id;assert.equal((await as(2,()=>db.query('update public.login_sessions set last_seen_at=now(),logout_at=now() where id=$1',[s]))).affectedRows,1);
 await as(3,()=>enter(3));assert.equal(await as(2,n),1,'own rows only');assert.equal(await as(1,n),3,'the owner reads all');await assert.rejects(()=>as(2,()=>enter(3)),/row-level security/);assert.equal((await as(3,()=>db.query('update public.login_sessions set logout_at=null where id=$1',[s]))).affectedRows,0);
 await db.exec(RB);await assert.rejects(()=>as(2,()=>enter(2)),/row-level security/,'rollback');console.log('PASS staff sign-ins are recorded, each person reads only their own; rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
