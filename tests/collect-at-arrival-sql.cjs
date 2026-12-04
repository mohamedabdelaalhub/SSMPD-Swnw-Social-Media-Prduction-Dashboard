// ci:fast
// 20261205100000 «التحصيل عند الوصول»: what is left to collect on a visit (not-executed services at the patient share — discount,
// contract coverage, package lines 0 — + invoice dues − free credit), «هيدفع بعدين» needs a reason, board states, access, rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const W='00000000-0000-0000-0000-0000000000f1',A='00000000-0000-0000-0000-0000000000a1',PT='00000000-0000-0000-0000-0000000000c1',PT2='00000000-0000-0000-0000-0000000000c2',
  AP='00000000-0000-0000-0000-0000000000d1',AP2='00000000-0000-0000-0000-0000000000d2',V='00000000-0000-0000-0000-0000000000e1',V2='00000000-0000-0000-0000-0000000000e2';
 try{await db.exec(`create role authenticated;create role anon;create schema clinic_reception;
  create table public.admins(id uuid primary key);insert into public.admins values('${A}');
  create table perm(action text);insert into perm values('view'),('execute');
  create function public.my_admin_id() returns uuid language sql as $$select '${A}'::uuid$$;
  create function clinic_reception.access(w uuid,a text) returns uuid language plpgsql as $$begin if not exists(select 1 from perm where action=a) then raise exception 'لا توجد صلاحية %',a;end if;return '${A}'::uuid;end$$;
  create function clinic_reception.follow_up_can_change(w uuid) returns uuid language plpgsql as $$begin if exists(select 1 from perm where action in ('execute','book')) then return '${A}'::uuid;end if;raise exception 'لا توجد صلاحية';end$$;
  create table clinic_reception.workspaces(id uuid primary key);insert into clinic_reception.workspaces values('${W}');
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,name text,file_no text);
  insert into clinic_reception.patients values('${PT}','${W}','سارة تجريبية','F1'),('${PT2}','${W}','علي تجريبي','F2');
  create table clinic_reception.services(id uuid primary key,name text);
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,appointment_id uuid,patient_id uuid,visit_no bigint,status text default 'open',opened_at timestamptz default now()-interval '1 hour');
  insert into clinic_reception.visits values('${V}','${W}','${AP}','${PT}',53,'open'),('${V2}','${W}','${AP2}','${PT2}',54,'open');
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,price numeric,quantity numeric default 1,discount numeric default 0,status text default 'ordered',entitlement_id uuid,snapshot jsonb default '{}',created_at timestamptz default clock_timestamp());
  create table clinic_reception.order_quotes(order_id uuid primary key,snapshot jsonb);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,visit_id uuid,order_id uuid,package_id uuid,amount numeric,payer_amount numeric default 0,credit_amount numeric default 0,created_at timestamptz default clock_timestamp());
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),invoice_id uuid,payment_id uuid,source text default 'payment',amount numeric);
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,method text,reference text,receipt_no text,proof_path text,amount numeric,credit_amount numeric default 0,created_at timestamptz default clock_timestamp());
  create function public.clinic_reception_invoice_print(p_workspace uuid,p_visit uuid) returns jsonb language sql as $$
    select jsonb_build_object('visit_id',p_visit,'payments',coalesce((select jsonb_agg(jsonb_build_object('receipt_no',p.receipt_no,'method',p.method,'amount',a.amount,'at',p.created_at)) from clinic_reception.allocations a join clinic_reception.invoices i on i.id=a.invoice_id and i.visit_id=p_visit join clinic_reception.payments p on p.id=a.payment_id),'[]'::jsonb))$$;
  create table jl(debit text,credit text,amount numeric,dims jsonb);
  create function clinic_reception.due(p uuid) returns numeric language sql as $$select i.amount-i.payer_amount-i.credit_amount-coalesce((select sum(amount) from clinic_reception.allocations where invoice_id=i.id),0) from clinic_reception.invoices i where i.id=p$$;
  create function clinic_reception.credit_free(w uuid,p uuid) returns numeric language sql as $$select greatest(0,coalesce(sum(case when credit='2150' then amount else -amount end),0)) from jl where dims->>'patient_id'=p::text and (debit='2150' or credit='2150')$$;`);
  const M=fs.readFileSync('supabase/migrations/20261205100000_collect_at_arrival.sql','utf8');
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const api=(a,p)=>one('select public.clinic_reception_arrival($1,$2,$3) r',[W,a,p]).then(r=>r.r);
  const tc=async v=>+(await one('select clinic_reception.visit_to_collect($1) t',[v])).t;
  // consult 500 with «فيزيتا شامل» 40% → 300 at arrival
  const o1=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,price,discount,snapshot) values($1,$2,500,40,'{"name":"كشف باطنة"}') returning id`,[W,V])).id;
  assert.equal(await tc(V),300);
  let d=await api('due',{appointment_id:AP});assert.equal(d.visit_id,V);assert.equal(+d.to_collect,300);assert.equal(d.lines[0].name,'كشف باطنة');assert.equal(+d.lines[0].patient,300);assert.equal(d.pay_later,null);
  // contract 80% coverage → patient 20%; package line → 0
  await q(`insert into clinic_reception.orders(id,workspace_id,visit_id,price) values('00000000-0000-0000-0000-0000000000a9',$1,$2,400)`,[W,V2]);
  await q(`insert into clinic_reception.order_quotes values('00000000-0000-0000-0000-0000000000a9','{"coverage":"80"}')`);
  await q(`insert into clinic_reception.orders(workspace_id,visit_id,price,entitlement_id) values($1,$2,900,gen_random_uuid())`,[W,V2]);
  assert.equal(await tc(V2),80,'20% of 400; package line 0');
  // prepaid 300 at arrival (credit) → nothing left; board = paid
  await q(`insert into jl values('1111','2150',300,'{"patient_id":"${PT}"}')`);assert.equal(await tc(V),0);
  let b=await api('board',{appointment_ids:[AP,AP2]});const st=Object.fromEntries(b.rows.map(r=>[r.appointment_id,r.state]));assert.equal(st[AP],'paid');assert.equal(st[AP2],'waiting');
  // executed: invoice 300 covered by the credit (auto credit) → still 0; a second service added inside the clinic → the difference only
  await q(`update clinic_reception.orders set status='completed' where id=$1`,[o1]);
  const i1=(await one(`insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,amount) values($1,$2,$3,$4,300) returning id`,[W,PT,V,o1])).id;
  await q(`insert into clinic_reception.allocations(invoice_id,amount) values($1,300)`,[i1]);await q(`insert into jl values('2150','1122',300,'{"patient_id":"${PT}"}')`);
  assert.equal(await tc(V),0);
  await q(`insert into clinic_reception.orders(workspace_id,visit_id,price,snapshot) values($1,$2,300,'{"name":"جلسة"}')`,[W,V]);
  const o3=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,price,status,snapshot) values($1,$2,200,'completed','{"name":"حقنة"}') returning id`,[W,V])).id;
  await q(`insert into clinic_reception.invoices(workspace_id,patient_id,visit_id,order_id,amount) values($1,$2,$3,$4,200)`,[W,PT,V,o3]);
  d=await api('due',{visit_id:V});assert.equal(+d.to_collect,500,'300 not executed + 200 due');assert.equal(d.lines.length,3);assert.equal(+d.paid,300);assert.equal(d.invoice_ids.length,1);
  // insurance share already on an invoice is not the patient's
  await q(`update clinic_reception.invoices set payer_amount=150 where order_id=$1`,[o3]);assert.equal(await tc(V),350);
  // ONE visit paper: the arrival money (credit → allocation without payment) + the difference receipt
  await q(`insert into clinic_reception.payments(workspace_id,patient_id,method,reference,receipt_no,amount,credit_amount,created_at) values($1,$2,'cash','x','RC-ARR',300,300,now()-interval '30 minutes')`,[W,PT]);
  await q(`update clinic_reception.allocations set source='credit' where invoice_id=$1`,[i1]);
  const pd=(await one(`insert into clinic_reception.payments(workspace_id,patient_id,method,reference,receipt_no,amount) values($1,$2,'pos','REF9','RC-DIFF',200) returning id`,[W,PT])).id;
  await q(`insert into clinic_reception.allocations(invoice_id,payment_id,amount) select id,$1,200 from clinic_reception.invoices where order_id=$2`,[pd,o3]);
  let pr=(await one('select public.clinic_reception_invoice_print($1,$2) r',[W,V])).r;
  assert.deepEqual(pr.payments.map(x=>[x.receipt_no,+x.amount,x.kind||'payment']),[['RC-ARR',300,'credit'],['RC-DIFF',200,'payment']],'both on one paper, arrival first');
  assert.equal(pr.payments[0].note,'دفعة عند الوصول (مدفوع مقدّم)');assert.equal(pr.payments[0].reference,null,'cash: no reference');
  // credit older than the visit → one «من رصيد سابق» line for the rest
  await q(`update clinic_reception.payments set created_at=now()-interval '5 days' where receipt_no='RC-ARR'`);
  pr=(await one('select public.clinic_reception_invoice_print($1,$2) r',[W,V])).r;
  assert.equal(pr.payments.length,2);assert.ok(pr.payments.some(x=>x.receipt_no==='RC-DIFF'));
  assert.ok(pr.payments.some(x=>x.method==='credit'&&+x.amount===300&&x.note==='من رصيد سابق للمريض'));
  await q(`update clinic_reception.payments set created_at=now()-interval '30 minutes' where receipt_no='RC-ARR'`);
  // a visit with no credit used → the paper is untouched
  pr=(await one('select public.clinic_reception_invoice_print($1,$2) r',[W,V2])).r;assert.deepEqual(pr.payments,[]);
  // «هيدفع بعدين»: reason mandatory
  await assert.rejects(()=>api('pay_later',{visit_id:V2}),/اختار سبب/);
  await assert.rejects(()=>api('pay_later',{visit_id:V2,reason_code:'x'}),/اختار سبب/);
  await assert.rejects(()=>api('pay_later',{visit_id:V2,reason_code:'other',reason_text:'  '}),/اكتب السبب/);
  await api('pay_later',{visit_id:V2,reason_code:'insurance_pending'});
  await api('pay_later',{appointment_id:AP2,reason_code:'other',reason_text:'هيحوّل من موبايل ابنه'});
  b=await api('board',{appointment_ids:[AP2]});assert.equal(b.rows[0].state,'pay_later');assert.equal(b.rows[0].reason_text,'هيحوّل من موبايل ابنه');
  assert.equal((await q('select count(*)::int n from clinic_reception.arrival_pay_later')).rows[0].n,1,'one row per visit');
  await assert.rejects(()=>api('pay_later',{visit_id:'00000000-0000-0000-0000-000000000999',reason_code:'after_consult'}),/الزيارة غير موجودة/);
  assert.equal(+(await api('due',{visit_id:'00000000-0000-0000-0000-000000000999'})).to_collect,0);
  assert.deepEqual((await api('board',{appointment_ids:'nope'})).rows,[]);
  // closed visits are not on the board
  await q(`update clinic_reception.visits set status='completed' where id=$1`,[V2]);assert.equal((await api('board',{appointment_ids:[AP2]})).rows.length,0);
  // access
  await q("delete from perm where action='execute'");await api('due',{visit_id:V});await assert.rejects(()=>api('pay_later',{visit_id:V,reason_code:'after_consult'}),/صلاحية/);
  await q("delete from perm");await assert.rejects(()=>api('board',{appointment_ids:[AP]}),/صلاحية/);await assert.rejects(()=>api('x',{}),/غير معروف/);
  await db.exec(fs.readFileSync('supabase/rollbacks/20261205100000_collect_at_arrival.rollback.sql','utf8'));
  assert.equal((await one("select to_regclass('clinic_reception.arrival_pay_later') t")).t,null);
  assert.equal((await one("select to_regprocedure('clinic_reception.invoice_print_before_arrival(uuid,uuid)') t")).t,null,'print restored');
  assert.ok((await one('select public.clinic_reception_invoice_print($1,$2) r',[W,V])).r.payments.every(x=>!x.kind),'old paper back');
  console.log('collect-at-arrival-sql: OK');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}})();
