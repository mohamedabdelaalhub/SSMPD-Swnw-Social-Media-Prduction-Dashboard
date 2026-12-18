// ci:fast
// 20261218230000 R4 «كاش قبل الخدمة» counts in what is owed (finance audit 2026-12-18 #5). PGlite with the real 20261204090000
// («الباقي على المريض») applied on stubs; holds matched by visit / appointment / patient like the convert; returned holds and other
// visits ignored. visit_due: due = invoices due − held (floored 0), invoices_due / held / held_by; defer: amount = owed − held, refused
// when held covers (hint held_covers, nothing written), access checked first; list: remaining − held, covered rows leave the open list,
// counts follow; visit_to_collect − held floored 0; visit_owed unchanged (the convert needs it). Live dry-run body == migration body, the
// live check block runs here as a real 'authenticated' role with JWT claims, the live rollback block == the rollback file; exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const W='00000000-0000-0000-0000-0000000000f1',A='00000000-0000-0000-0000-0000000000a1',CS='00000000-0000-0000-0000-0000000000a2',CS2='00000000-0000-0000-0000-0000000000a3',
  PT='00000000-0000-0000-0000-0000000000c1',PT2='00000000-0000-0000-0000-0000000000c2',AP='00000000-0000-0000-0000-0000000000d1',V='00000000-0000-0000-0000-0000000000e1',V2='00000000-0000-0000-0000-0000000000e2';
 const M=fs.readFileSync('supabase/migrations/20261218230000_held_in_owed.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218230000_held_in_owed.rollback.sql','utf8');
 const L=fs.readFileSync('tests/held-in-owed-live-rollback.sql','utf8');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
 assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
 try{await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema auth;
  create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
  create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,name text,email text,role text,active boolean default true,created_at timestamptz default now());
  insert into public.admins(id,name,email,role) values('${A}','مازن','m@x','reception'),('${CS}','سارة','s@x','customer_service'),('${CS2}','منى','n@x','reception');
  create table public.admin_extra_roles(admin_id uuid,role text);
  create table public.inventory_branches(id uuid primary key);create table public.admin_branches(admin_id uuid,branch_id uuid,primary key(admin_id,branch_id));
  create function public.default_branch_id() returns uuid language sql as $$select null::uuid$$;
  create table perm(action text);insert into perm values('view'),('execute');
  create function public.my_admin_id() returns uuid language sql stable as $$select coalesce((select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid),'${A}'::uuid)$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text default 'live',created_at timestamptz default now());insert into clinic_reception.workspaces(id) values('${W}');
  create table clinic_reception.members(workspace_id uuid,admin_id uuid,capabilities text[]);insert into clinic_reception.members values('${W}','${A}',array['view','collect','execute']);
  create function clinic_reception.access(w uuid,a text) returns uuid language plpgsql as $$declare me uuid:=public.my_admin_id();begin
    if nullif(current_setting('request.jwt.claim.sub',true),'') is not null then
      if not exists(select 1 from clinic_reception.members m where m.workspace_id=w and m.admin_id=me and a=any(m.capabilities)) then raise exception 'لا توجد صلاحية %',a;end if;return me;end if;
    if not exists(select 1 from perm where action=a) then raise exception 'لا توجد صلاحية %',a;end if;return me;end$$;
  create function clinic_reception.follow_up_can_change(w uuid) returns uuid language plpgsql as $$declare me uuid;begin
    begin me:=clinic_reception.access(w,'execute');exception when others then me:=null;end;if me is null then me:=clinic_reception.access(w,'book');end if;return me;end$$;
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,name text,phone text,file_no text);
  insert into clinic_reception.patients values('${PT}','${W}','مريضة تجريبية','01000000000','F1'),('${PT2}','${W}','مريض تجريبي',null,'F2');
  create table clinic_reception.appointments(id uuid primary key,workspace_id uuid);insert into clinic_reception.appointments values('${AP}','${W}');
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,appointment_id uuid,patient_id uuid,visit_no bigint,status text default 'open');
  insert into clinic_reception.visits values('${V}','${W}','${AP}','${PT}',53,'completed'),('${V2}','${W}',null,'${PT2}',54,'completed');
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid,package_id uuid,kind text,amount numeric,payer_amount numeric default 0,credit_amount numeric default 0,created_at timestamptz default clock_timestamp());
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),workspace_id uuid,invoice_id uuid,payment_id uuid,source text,amount numeric);
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,amount numeric,shift_id uuid);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric,status text);
  create table clinic_reception.audit(id serial,workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
  create table jl(source text,debit text,credit text,amount numeric,dims jsonb);
  create function clinic_reception.post(w uuid,s text,i uuid,d text,dr text,cr text,a numeric,dims jsonb default '{}') returns uuid language plpgsql as $$begin insert into jl values(s,dr,cr,a,dims);return i;end$$;
  create function clinic_reception.balance(w uuid,acc text,dim text default null,val text default null) returns numeric language sql as $$select coalesce(sum(case when debit=acc then amount else 0 end)-sum(case when credit=acc then amount else 0 end),0) from jl where (debit=acc or credit=acc) and (dim is null or dims->>dim=val)$$;
  create function clinic_reception.due(p uuid) returns numeric language sql as $$select i.amount-i.payer_amount-i.credit_amount-coalesce((select sum(amount) from clinic_reception.allocations where invoice_id=i.id),0) from clinic_reception.invoices i where i.id=p$$;`);
  await db.exec(fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8'));
  // the live pieces 20261204090000 does not create: holds (live columns used here) + the arrival figure (its real body is orders + invoices − credit;
  // a stand-in with the same signature: the wrapper only renames it)
  await db.exec(`create table clinic_reception.pre_service_holds(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,branch_id uuid,patient_id uuid not null,
      visit_id uuid,appointment_id uuid,amount numeric(14,2) not null check(amount>0),method text not null default 'cash',taken_by uuid not null,holder_id uuid not null,
      holder_shift_id uuid,handover_to uuid,status text not null default 'pending',note text,reason text,token uuid not null,created_at timestamptz not null default now(),closed_at timestamptz);
    create function clinic_reception.visit_to_collect(p uuid) returns numeric language sql stable security definer as $$select clinic_reception.visit_owed(p)+100$$;
    revoke all on function clinic_reception.visit_to_collect(uuid) from public,anon,authenticated;`);
  const defs=async()=>(await q(`select p.oid::regprocedure::text sig,pg_get_functiondef(p.oid) d,coalesce(p.proacl::text,'') acl from pg_proc p join pg_namespace n on n.oid=p.pronamespace
     where n.nspname in ('public','clinic_reception') and p.proname in ('clinic_reception_owed','visit_to_collect','visit_owed') order by 1`)).rows;
  const before=await defs();
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const call=async(a,p)=>(await one('select public.clinic_reception_owed($1,$2,$3) r',[W,a,p||{}])).r;
  const inv=async(v,pt,amount)=>(await one(`insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,kind,amount) values($1,$2,$3,gen_random_uuid(),'service',$4) returning id`,[W,pt,v,amount])).id;
  const hold=(f)=>q(`insert into clinic_reception.pre_service_holds(workspace_id,patient_id,visit_id,appointment_id,amount,taken_by,holder_id,token,status,closed_at)
      values($1,$2,$3,$4,$5,$6,$6,gen_random_uuid(),$7,case when $7='pending' then null else now() end)`,[W,f.pt||PT,f.v||null,f.ap||null,f.amount,f.by||A,f.status||'pending']);
  await inv(V,PT,300);await inv(V2,PT2,80);
  let x=await call('visit_due',{visit_id:V});assert.equal(+x.due,300);assert.equal(+x.held,0);assert.equal(+x.invoices_due,300);assert.deepEqual(x.held_by,[]);
  assert.equal(+(await one('select clinic_reception.visit_to_collect($1) c',[V])).c,400);
  // holds: on the visit (another holder), on its appointment, patient-only; returned and other-visit holds are ignored
  await hold({v:V,amount:120,by:CS2});await hold({ap:AP,amount:30});await hold({amount:10});await hold({v:V,amount:999,status:'returned'});await hold({pt:PT2,v:V2,amount:5});
  assert.equal(+(await one('select clinic_reception.visit_held($1) h',[V])).h,160);assert.equal(+(await one('select clinic_reception.visit_held($1) h',[V2])).h,5);
  x=await call('visit_due',{visit_id:V});assert.equal(+x.due,140,'invoices 300 − held 160');assert.equal(+x.invoices_due,300);assert.equal(+x.held,160);
  assert.deepEqual(x.held_by.map(h=>[h.holder_id,+h.amount,h.holder_name]),[[CS2,120,'منى'],[A,40,'مازن']]);
  x=await call('visit_due',{appointment_id:AP});assert.equal(+x.due,140,'by appointment too');
  assert.equal(+(await one('select clinic_reception.visit_owed($1) d',[V])).d,300,'visit_owed unchanged — the convert posts against the full invoice due');
  assert.equal(+(await one('select clinic_reception.visit_to_collect($1) c',[V])).c,240,'arrival figure − held');
  // defer: access first, then the follow-up is owed − held
  await q("delete from perm where action='execute'");await assert.rejects(()=>call('defer',{visit_id:V,due_on:'2099-01-01',follower_id:CS}),/لا توجد صلاحية/);await q("insert into perm values('execute')");
  const today=(await one("select ((now() at time zone 'Africa/Cairo')::date+3)::text d")).d;
  x=await call('defer',{visit_id:V,due_on:today,follower_id:CS});assert.equal(+x.amount,140);assert.equal(+x.held,160);
  assert.equal(+(await one('select amount from clinic_reception.owed_follow_ups where visit_id=$1',[V])).amount,140);
  let Ls=await call('list',{});assert.equal(Ls.rows.length,1);assert.equal(+Ls.rows[0].remaining,140);assert.equal(+Ls.rows[0].held,160);assert.equal(+Ls.counts.total,140);assert.equal(+Ls.counts.open,1);
  // a hold that covers the rest: nothing left to collect or defer
  await hold({v:V,amount:500,by:CS2});
  x=await call('visit_due',{visit_id:V});assert.equal(+x.due,0);assert.equal(+x.held,660);assert.equal(+x.invoices_due,300);
  assert.equal(+(await one('select clinic_reception.visit_to_collect($1) c',[V])).c,0,'floored 0');
  const n0=+(await one('select count(*) n from clinic_reception.owed_follow_up_events')).n;
  let hint=null;try{await call('defer',{visit_id:V,due_on:today,follower_id:CS});}catch(e){hint=e.hint;assert.match(e.message,/كاش قبل الخدمة مع موظف/);}
  assert.equal(hint,'held_covers');assert.equal(+(await one('select count(*) n from clinic_reception.owed_follow_up_events')).n,n0,'nothing written');
  Ls=await call('list',{});assert.equal(Ls.rows.length,0,'covered → leaves the open list');assert.equal(+Ls.counts.open,0);assert.equal(+Ls.counts.total,0);
  x=await call('visit_due',{visit_id:V2});assert.equal(+x.due,75);
  x=await call('visit_due',{visit_id:'00000000-0000-0000-0000-000000000999'});assert.equal(x.visit_id,null);assert.equal(+x.due,0);assert.equal(x.held,undefined);
  // grants: the RPC for authenticated only, helpers for nobody
  assert.equal((await one("select has_function_privilege('authenticated','public.clinic_reception_owed(uuid,text,jsonb)','execute') g")).g,true);
  for(const f of ['clinic_reception.visit_held(uuid)','clinic_reception.visit_held_by(uuid)','clinic_reception.visit_to_collect(uuid)','clinic_reception.owed_before_held(uuid,text,jsonb)'])
   assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') g",[f])).g,false,f);
  // ---- the LIVE dry-run check block, run here unchanged before the apply (fresh db state: migration rolled back, then the file as-is)
  await db.exec(RB);
  await q("delete from clinic_reception.pre_service_holds");
  await db.exec('grant usage on schema clinic_reception, auth to authenticated');
  const res=(await db.exec(L.replace(/\nrollback;\s*$/,'\n')));const rows=res[res.length-1].rows;await db.exec('rollback');
  for(const r of rows)assert.equal(r.ok,true,r.step+' — '+r.detail);
  assert.deepEqual(rows.map(r=>r.step.slice(0,2)),['01','02','03','04','05','06'],JSON.stringify(rows));
  // ---- exact rollback
  assert.deepEqual(await defs(),before,'rollback (live block) restored the exact definitions and grants');
  await db.exec(M);await db.exec(RB);assert.deepEqual(await defs(),before,'rollback file restores the exact definitions and grants');
  assert.equal((await one("select to_regprocedure('clinic_reception.visit_held(uuid)') p")).p,null);
  console.log('PASS held in owed (R4): pending pre-service cash of a visit (visit / appointment / patient match, any holder) is taken off visit_due, defer, list and visit_to_collect (floored 0); visit_owed unchanged; held covering the rest → defer refused (held_covers); live dry-run block passes as authenticated with claims; exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
