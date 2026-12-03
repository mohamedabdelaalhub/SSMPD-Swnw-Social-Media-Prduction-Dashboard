// ci:fast
// 20261204090000 «الدفع قبل أو بعد الخدمة»: prepaid credit is used by itself when a service invoice is created («تنفيذ»), at the end
// of the transaction (after package/insurance shares), minus pending refunds; never more than the due; never blocks; «الباقي يتأجل»
// with date + customer-service follower; list (live remaining, scopes, counts); contact; access; rollback file.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const W='00000000-0000-0000-0000-0000000000f1',A='00000000-0000-0000-0000-0000000000a1',CS='00000000-0000-0000-0000-0000000000a2',CS2='00000000-0000-0000-0000-0000000000a3',RX='00000000-0000-0000-0000-0000000000a4',
  PT='00000000-0000-0000-0000-0000000000c1',PT2='00000000-0000-0000-0000-0000000000c2',AP='00000000-0000-0000-0000-0000000000d1',V='00000000-0000-0000-0000-0000000000e1',V2='00000000-0000-0000-0000-0000000000e2';
 try{await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key,name text,email text,role text,active boolean default true);
  insert into public.admins values('${A}','مازن','m@x','reception',true),('${CS}','سارة','s@x','customer_service',true),('${CS2}','منى','n@x','page_manager',true),('${RX}','قديم','o@x','customer_service',false);
  create table public.admin_extra_roles(admin_id uuid,role text);insert into public.admin_extra_roles values('${CS2}','customer_service');
  create table perm(action text);insert into perm values('view'),('execute');
  create function public.my_admin_id() returns uuid language sql as $$select '${A}'::uuid$$;
  create function clinic_reception.access(w uuid,a text) returns uuid language plpgsql as $$begin if not exists(select 1 from perm where action=a) then raise exception 'لا توجد صلاحية %',a;end if;return '${A}'::uuid;end$$;
  create function clinic_reception.follow_up_can_change(w uuid) returns uuid language plpgsql as $$begin if exists(select 1 from perm where action in ('execute','book')) then return '${A}'::uuid;end if;raise exception 'لا توجد صلاحية';end$$;
  create table clinic_reception.workspaces(id uuid primary key);insert into clinic_reception.workspaces values('${W}');
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,name text,phone text,file_no text);
  insert into clinic_reception.patients values('${PT}','${W}','سارة تجريبية','01000000000','F1'),('${PT2}','${W}','علي تجريبي',null,'F2');
  create table clinic_reception.appointments(id uuid primary key,workspace_id uuid);insert into clinic_reception.appointments values('${AP}','${W}');
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,appointment_id uuid,patient_id uuid,visit_no bigint,status text default 'open');
  insert into clinic_reception.visits values('${V}','${W}','${AP}','${PT}',53,'open'),('${V2}','${W}',null,'${PT2}',54,'completed');
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid,package_id uuid,kind text,amount numeric,payer_amount numeric default 0,credit_amount numeric default 0,created_at timestamptz default clock_timestamp());
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),workspace_id uuid,invoice_id uuid,payment_id uuid,source text,amount numeric);
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,amount numeric,shift_id uuid);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric,status text);
  create table clinic_reception.audit(id serial,workspace_id uuid,actor_id uuid,action text,entity_id uuid,detail jsonb);
  create table jl(source text,debit text,credit text,amount numeric,dims jsonb);
  create function clinic_reception.post(w uuid,s text,i uuid,d text,dr text,cr text,a numeric,dims jsonb default '{}') returns uuid language plpgsql as $$begin if exists(select 1 from perm where action='boom') then raise exception 'boom';end if;insert into jl values(s,dr,cr,a,dims);return i;end$$;
  create function clinic_reception.balance(w uuid,acc text,dim text default null,val text default null) returns numeric language sql as $$select coalesce(sum(case when debit=acc then amount else 0 end)-sum(case when credit=acc then amount else 0 end),0) from jl where (debit=acc or credit=acc) and (dim is null or dims->>dim=val)$$;
  create function clinic_reception.due(p uuid) returns numeric language sql as $$select i.amount-i.payer_amount-i.credit_amount-coalesce((select sum(amount) from clinic_reception.allocations where invoice_id=i.id),0) from clinic_reception.invoices i where i.id=p$$;`);
  const M=fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8');
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const credit=async p=>+(await one("select clinic_reception.credit_free($1,$2) c",[W,p])).c;
  const due=async i=>+(await one('select clinic_reception.due($1) d',[i])).d;
  const inv=async(amount,extra='')=>(await one(`insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,kind,amount) values($1,$2,$3,gen_random_uuid(),'service',$4) returning id`,[W,PT,V,amount])).id;
  // prepay 1,400 → credit (what «تسجيل تحصيل» without an invoice already does)
  const pay=(await one("insert into clinic_reception.payments(workspace_id,patient_id,amount) values($1,$2,1400) returning id",[W,PT])).id;
  await q(`insert into jl values('patient_credit','1111','2150',1400,jsonb_build_object('patient_id','${PT}'))`);
  assert.equal(await credit(PT),1400);
  // 1) «تنفيذ» of the 500 consult → credit used by itself (at commit), no cash line
  await db.exec('begin');const i1=await inv(500);assert.equal(await due(i1),500,'deferred: not yet inside the transaction');await db.exec('commit');
  assert.equal(await due(i1),0,'auto credit covered the invoice');assert.equal(await credit(PT),900);
  const al=await one("select source,amount,payment_id from clinic_reception.allocations where invoice_id=$1",[i1]);assert.equal(al.source,'credit');assert.equal(+al.amount,500);assert.equal(al.payment_id,null);
  assert.deepEqual((await q("select source,debit,credit,amount::int a from jl where source='credit_apply'")).rows,[{source:'credit_apply',debit:'2150',credit:'1122',a:500}]);
  assert.equal((await q("select 1 from jl where debit='1111' and source<>'patient_credit'")).rows.length,0,'no new cash');
  assert.equal((await one("select action,(detail->>'amount')::numeric::int a from clinic_reception.audit")).a,500);
  // 2) a pending refund request holds its money; the rest covers part of a 1,000 invoice
  await q("insert into clinic_reception.requests(workspace_id,kind,subject_id,amount,status) values($1,'refund',$2,300,'pending')",[W,pay]);
  assert.equal(await credit(PT),600);
  const i2=await inv(1000);assert.equal(await due(i2),400,'600 used, 400 still owed');assert.equal(await credit(PT),0);
  // 3) package-covered / insurance share is read at commit: a package allocation inside the same txn leaves nothing for credit
  await q("update clinic_reception.requests set status='rejected'");assert.equal(await credit(PT),300);
  await db.exec('begin');const i3=await inv(200);await q("insert into clinic_reception.allocations(workspace_id,invoice_id,source,amount) values($1,$2,'package',200)",[W,i3]);await db.exec('commit');
  assert.equal(await due(i3),0);assert.equal(await credit(PT),300,'credit untouched when the package already paid');
  // 4) not a service invoice of an order → untouched
  const i4=(await one(`insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,kind,amount) values($1,$2,$3,'installment',100) returning id`,[W,PT,V])).id;
  assert.equal(await due(i4),100);
  // 5) a posting error never blocks the execution
  await q("insert into perm values('boom')");const i5=await inv(50);assert.equal(await due(i5),50,'skipped, invoice kept');await q("delete from perm where action='boom'");
  // ── «الباقي يتأجل» ──
  const api=(a,p)=>one('select public.clinic_reception_owed($1,$2,$3) r',[W,a,p]).then(r=>r.r);
  const fl=await api('followers',{});assert.deepEqual(fl.rows.map(r=>r.id).sort(),[CS,CS2].sort(),'active customer service (role or extra role) only');
  let vd=await api('visit_due',{appointment_id:AP});assert.equal(vd.visit_id,V);assert.equal(+vd.due,400+100+50);assert.equal(vd.follow_up,null);
  assert.equal(+(await api('visit_due',{visit_id:'00000000-0000-0000-0000-000000000999'})).due,0);
  const today=(await api('list',{})).today;const plus=n=>{const d=new Date(today+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10);};
  await assert.rejects(()=>api('defer',{visit_id:V,due_on:'2020-01-01',follower_id:CS}),/هيدفع إمتى/);await assert.rejects(()=>api('defer',{visit_id:V,due_on:plus(400),follower_id:CS}),/أقصى سنة/);
  await assert.rejects(()=>api('defer',{visit_id:V,due_on:today,follower_id:A}),/خدمة العملاء/,'a reception account cannot be the follower');
  await assert.rejects(()=>api('defer',{visit_id:V,due_on:today,follower_id:RX}),/خدمة العملاء/,'inactive');
  await assert.rejects(()=>api('defer',{visit_id:V2,due_on:today,follower_id:CS}),/مفيش مبلغ باقي/);
  const f1=await api('defer',{appointment_id:AP,due_on:today,follower_id:CS,note:'هيحوّل إنستا باي'});assert.equal(+f1.amount,550);
  const f1b=await api('defer',{visit_id:V,due_on:plus(10),follower_id:CS2});assert.equal(f1b.id,f1.id,'one open row per visit');
  let l=await api('list',{});assert.equal(l.rows.length,1);assert.equal(l.rows[0].follower_name,'منى');assert.equal(l.rows[0].note,'هيحوّل إنستا باي');assert.equal(+l.rows[0].remaining,550);assert.equal(l.rows[0].invoice_ids.length,3);
  assert.equal(l.counts.open,1);assert.equal(+l.counts.total,550);assert.equal((await api('list',{scope:'mine'})).rows.length,0,'follower is منى, caller is مازن');
  await q("update clinic_reception.owed_follow_ups set due_on=current_date-3");assert.equal((await api('list',{scope:'late'})).rows.length,1);assert.equal((await api('list',{scope:'today'})).rows.length,0);
  // contact
  await assert.rejects(()=>api('contact',{id:f1.id,outcome:'x'}),/نتيجة التواصل/);
  await assert.rejects(()=>api('contact',{id:f1.id,outcome:'promised'}),/يوم كام/);
  await api('contact',{id:f1.id,outcome:'no_answer'});
  const c2=await api('contact',{id:f1.id,outcome:'promised',promised_on:plus(20),note:'آخر الأسبوع'});assert.equal(c2.due_on,plus(20));
  l=await api('list',{});assert.equal(l.rows[0].contacts,2);assert.equal(l.rows[0].last_outcome,'promised');
  // collected later (whatever shift) → remaining 0 → «اتدفعت»
  for(const i of [i2,i4,i5]){await q("insert into clinic_reception.allocations(workspace_id,invoice_id,source,amount) values($1,$2,'payment',clinic_reception.due($2))",[W,i]);}
  l=await api('list',{});assert.equal(l.rows.length,0);assert.equal((await api('list',{scope:'paid'})).rows.length,1);
  assert.deepEqual((await q("select kind from clinic_reception.owed_follow_up_events order by id")).rows.map(r=>r.kind),['deferred','redeferred','contact','contact']);
  // access: view only → list ok, no defer / contact
  await q("delete from perm where action='execute'");await api('list',{});await assert.rejects(()=>api('contact',{id:f1.id,outcome:'answered'}),/صلاحية/);
  await q("delete from perm");await assert.rejects(()=>api('list',{}),/صلاحية/);
  await assert.rejects(()=>api('nope',{}),/غير معروف/);
  // rollback file
  await db.exec(fs.readFileSync('supabase/rollbacks/20261204090000_pay_before_after_service.rollback.sql','utf8'));
  assert.equal((await one("select to_regclass('clinic_reception.owed_follow_ups') t")).t,null);
  assert.equal((await one("select count(*)::int n from pg_trigger where tgname='invoices_auto_credit'")).n,0);
  console.log('pay-before-after-sql: OK');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
