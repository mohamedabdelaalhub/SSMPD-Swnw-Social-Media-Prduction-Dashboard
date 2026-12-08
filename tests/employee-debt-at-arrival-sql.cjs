// «على حساب الموظف — يتخصم من المرتب» at «تحصيل عند الوصول» (20261208150000; owner report 2026-12-08, visit 445: an employee with
// «خصم العاملين 40%», 100 → 60, and no «يتخصم من المرتب» at arrival). PGlite: the REAL employee-debt migration (20261126210000) with
// the stubs of tests/employee-debt-sql.cjs + visits / appointments / visit_to_collect / the arrival function; then this migration:
// visit_options; a request on the VISIT before «تنفيذ» (same checks: eligible employee, not a package, an amount, live, open, not
// executed, once, idempotent); board / due show it; approval before «تنفيذ» refused; «تنفيذ» → the invoice → options ties it →
// the base approval posts it (allocation 'employee' = the due, no payment); a changed amount / two invoices refused; reject works;
// the rollback refuses while one is pending, and restores the previous functions.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
(async()=>{const id=()=>randomUUID();
 const M=fs.readFileSync('supabase/migrations/20261126210000_employee_debt.sql','utf8');
 const MV=fs.readFileSync('supabase/migrations/20261208150000_employee_debt_at_arrival.sql','utf8'),RV=fs.readFileSync('supabase/rollbacks/20261208150000_employee_debt_at_arrival.rollback.sql','utf8');
 const tr=fs.readFileSync('supabase/migrations/20261018205000_accountant_chart_treasury.sql','utf8');
 const guard=tr.slice(tr.indexOf('create function clinic_finance.cash_line_guard()'),tr.indexOf('create trigger treasury_cash_line'));
 const ho=fs.readFileSync('supabase/migrations/20261019001000_treasury_shift_handover.sql','utf8');
 const ended=ho.slice(ho.indexOf('create function clinic_finance.ended_shift_entry_guard()'),ho.indexOf('create trigger treasury_ended_entry'))
   .replace("new.source not in('treasury_transfer_out','treasury_binding')","new.source not in('treasury_transfer_out','treasury_binding','cash_case_settlement')");
 const P={mazen:[id(),id(),'reception'],nada:[id(),id(),'reception'],fm:[id(),id(),'financial_manager'],sa:[id(),id(),'super_admin'],acc:[id(),id(),'accountant'],gm:[id(),id(),'general_manager']};
 async function setup(){const db=new PGlite(),q=(s,p)=>db.query(s,p);
  await db.exec(`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema clinic_reception;create schema clinic_people;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table admins(id uuid primary key,user_id uuid,name text,role text,active boolean default true);
  create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
  create function my_role() returns text language sql stable security definer as $$select role from admins where user_id=auth.uid()$$;
  create function has_role(r text) returns boolean language sql stable security definer as $$select my_role()=r$$;
  create function clinic_finance.allowed(a text) returns boolean language sql stable security definer as $$select my_role() in ('accountant','financial_manager','super_admin')$$;
  create function clinic_finance.require_access(a text) returns uuid language plpgsql security definer as $f$begin if not clinic_finance.allowed(a) then raise exception 'no access';end if;return my_admin_id();end$f$;
  create function clinic_finance.lock_day() returns void language sql as $$select$$;
  create table clinic_finance.audit(id bigserial,actor uuid,action text,entity_id uuid,detail jsonb);
  create table clinic_finance.accounts(code text primary key,name text,kind text);insert into clinic_finance.accounts values('1142','سلف العاملين','asset'),('1122','مدينو المرضى','asset'),('1111','الخزنة','asset');
  create table clinic_finance.account_config(code text primary key,is_system boolean default false,active boolean default true,archived boolean default false,is_postable boolean default true);
  create table clinic_finance.cash_accounts(code text primary key);insert into clinic_finance.cash_accounts values('1111'),('1131');
  create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select exists(select 1 from clinic_finance.cash_accounts where code=c)$$;
  create table clinic_finance.registers(id uuid primary key,name text,treasury_kind text,account_code text);
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text default 'open',ended_at timestamptz,is_main boolean default false,opening_book numeric default 0);
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid not null,business_date date default current_date);
  create table clinic_finance.lines(id uuid primary key default gen_random_uuid(),entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),kind text,subject text,reference text unique,amount numeric,payload jsonb,created_by uuid,token uuid,created_at timestamptz default now(),status text default 'pending',reviewed_by uuid,review_note text);
  create function clinic_finance.employee_advance(p text) returns numeric language sql stable as $$select coalesce(sum(case when kind='advance' then amount when kind='payroll' then -coalesce((payload->>'recovery')::numeric,0) else 0 end),0) from clinic_finance.business_requests where subject=p and status='approved'$$;
  create function public.clinic_finance_business_command(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql security definer as $f$declare v uuid;r clinic_finance.business_requests%rowtype;begin
   if p_action='request' then select id into v from clinic_finance.business_requests where token=p_token and created_by=my_admin_id();if found then return v;end if;
    insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token) values(p_payload->>'kind',p_payload->>'subject',p_payload->>'reference',5000,p_payload,my_admin_id(),p_token) returning id into v;return v;end if;
   select * into r from clinic_finance.business_requests where id=(p_payload->>'id')::uuid;
   if (p_payload->>'approve')::boolean then if coalesce((r.payload->>'recovery')::numeric,0)>clinic_finance.employee_advance(r.subject) then raise exception 'استرداد السلفة يتجاوز رصيد الموظف';end if;
    update clinic_finance.business_requests set status='approved' where id=r.id;else update clinic_finance.business_requests set status='rejected' where id=r.id;end if;return r.id;end$f$;
  create table clinic_people.people(id uuid primary key,full_name text,code text,finance_subject text unique);
  create table clinic_reception.workspaces(id uuid primary key,mode text);
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,name text);
  create table clinic_reception.appointments(id uuid primary key,discount_staff_id uuid);
  create table clinic_reception.visits(id uuid primary key,appointment_id uuid,visit_no bigint);
  create table clinic_reception.invoices(id uuid primary key,workspace_id uuid,patient_id uuid,visit_id uuid,package_id uuid,amount numeric,payer_amount numeric default 0,credit_amount numeric default 0,invoice_no bigint generated always as identity);
  create table clinic_reception.registers(id uuid primary key,finance_register_id uuid);
  create table clinic_reception.shifts(id uuid primary key,workspace_id uuid,register_id uuid,cashier_id uuid,status text default 'open',finance_shift_id uuid);
  create table clinic_reception.payments(id uuid primary key,workspace_id uuid,patient_id uuid,method text,shift_id uuid,amount numeric,receipt_no text,created_at timestamptz default now());
  create table clinic_reception.allocations(id uuid primary key default gen_random_uuid(),workspace_id uuid,invoice_id uuid,payment_id uuid,source text not null check(source in ('payment','package','credit')),amount numeric,created_at timestamptz default now());
  create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid,description text,dimensions jsonb default '{}',actor_id uuid not null,created_at timestamptz default now(),finance_entry_id uuid,event_no bigint generated always as identity,unique(workspace_id,source,source_id));
  create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric,credit numeric);
  create function clinic_reception.account(p_code text) returns text language sql immutable as $$select case p_code when '1123' then '1121' else p_code end$$;
  create function clinic_reception.due(p_invoice uuid) returns numeric language sql stable as $$select i.amount-i.payer_amount-i.credit_amount-coalesce((select sum(amount) from clinic_reception.allocations where invoice_id=i.id),0) from clinic_reception.invoices i where i.id=p_invoice$$;
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql security definer as $f$begin if my_role() not in ('reception','super_admin') then raise exception 'مش مسموح';end if;return my_admin_id();end$f$;
  create table clinic_reception.staff_map(patient_id uuid,person_id uuid,relation text);
  create function clinic_reception.staff_for_patient(p_patient uuid,p_day date) returns table(person_id uuid,name text,code text,relation text) language sql stable as $$select p.id,p.full_name,p.code,m.relation from clinic_reception.staff_map m join clinic_people.people p on p.id=m.person_id where m.patient_id=p_patient$$;`);
  await db.exec(guard+';create trigger treasury_cash_line before insert on clinic_finance.lines for each row execute function clinic_finance.cash_line_guard();');
  await db.exec(ended+';create trigger treasury_ended_entry before insert on clinic_finance.entries for each row execute function clinic_finance.ended_shift_entry_guard();');
  for(const [k,[a,u,r]] of Object.entries(P))await q("insert into admins(id,user_id,name,role) values($1,$2,$3,$4)",[a,u,k,r]);
  return {db,q,one:async(s,p)=>(await q(s,p)).rows[0]};}
 const {db,q,one}=await setup();
 const as=async k=>{await db.exec('reset role');await q("select set_config('request.jwt.claim.sub',$1,false)",[P[k][1]]);};
 const err=async f=>{try{await f();return 'accepted';}catch(e){return e.message;}};
 // the visit side of the reception (as the arrival migrations have it)
 await db.exec(`alter table clinic_reception.visits add column workspace_id uuid, add column patient_id uuid, add column status text default 'open';
  alter table clinic_reception.appointments add column package_id uuid;
  alter table clinic_reception.invoices add column kind text default 'service', add column created_at timestamptz default now();
  create table clinic_reception.to_collect(visit_id uuid primary key,amount numeric);
  create function clinic_reception.visit_to_collect(p_visit uuid) returns numeric language sql stable as $$select coalesce((select amount from clinic_reception.to_collect where visit_id=p_visit),0)+coalesce((select sum(greatest(clinic_reception.due(i.id),0)) from clinic_reception.invoices i where i.visit_id=p_visit),0)$$;
  create function public.clinic_reception_arrival(p_workspace uuid,p_action text,p_payload jsonb default '{}') returns jsonb language plpgsql security definer as $f$begin
   if p_action='board' then return jsonb_build_object('rows',coalesce((select jsonb_agg(jsonb_build_object('appointment_id',v.appointment_id,'visit_id',v.id,'state',case when clinic_reception.visit_to_collect(v.id)>0 then 'waiting' else 'paid' end)) from clinic_reception.visits v where v.appointment_id in (select x::uuid from jsonb_array_elements_text(p_payload->'appointment_ids') x)),'[]'));end if;
   if p_action='due' then return (select jsonb_build_object('visit_id',v.id,'to_collect',clinic_reception.visit_to_collect(v.id)) from clinic_reception.visits v where v.id=(p_payload->>'visit_id')::uuid);end if;
   raise exception 'إجراء غير معروف';end$f$;
  grant execute on function public.clinic_reception_arrival(uuid,text,jsonb) to authenticated;`);
 await db.exec(M);await db.exec(MV);
 assert.match(await err(()=>db.exec(MV)),/تم تطبيق هذا الملف من قبل/,'once');
 const W=id(),PT=id(),PT2=id(),EMP=id(),AP=id(),V=id(),AP2=id(),V2=id(),AP3=id(),V3=id(),APK=id(),VK=id(),V4=id(),AP4=id();
 await q("insert into clinic_reception.workspaces values($1,'live')",[W]);
 await q("insert into clinic_people.people(id,full_name,code,finance_subject) values($1,'موظفة تجربة','EMP-000007','emp7')",[EMP]);
 await q("insert into clinic_reception.patients values($1,$3,'موظفة تجربة'),($2,$3,'مريض عادي')",[PT,PT2,W]);
 await q("insert into clinic_reception.staff_map values($1,$2,'self')",[PT,EMP]);
 for(const [ap,v,no,pt,pkg] of [[AP,V,445,PT,null],[AP2,V2,446,PT,null],[AP3,V3,447,PT,null],[APK,VK,448,PT,id()],[AP4,V4,449,PT2,null]]){
  await q("insert into clinic_reception.appointments(id,discount_staff_id,package_id) values($1,$2,$3)",[ap,EMP,pkg]);
  await q("insert into clinic_reception.visits(id,appointment_id,visit_no,workspace_id,patient_id,status) values($1,$2,$3,$4,$5,'open')",[v,ap,no,W,pt]);
  await q("insert into clinic_reception.to_collect values($1,60)",[v]);}
 const C=(a,p)=>q('select public.clinic_finance_employee_debt($1,$2) r',[a,p]).then(r=>r.rows[0].r);
 await db.exec('set role authenticated');await as('mazen');await db.exec('set role authenticated');
 // visit_options — what «تحصيل عند الوصول» shows
 let o=await C('visit_options',{visit_id:V});
 assert.deepEqual([o.live,o.executed,o.package,+o.amount,o.staff.length,o.staff[0].code,o.default_person,o.open],[true,false,false,60,1,'EMP-000007',EMP,null]);
 // the request on the visit
 const tok=id(),req={kind:'service',visit_id:V,person_id:EMP,months:1,reason:'كشف الموظفة — يتخصم من المرتب',token:tok};
 let r=await C('request',req);
 assert.deepEqual([r.status,+r.amount,r.invoice_id,r.visit_id,r.at_arrival,String(r.visit_no)],['pending',60,null,V,true,'445'],'pending on the visit, 60');
 assert.equal((await C('request',req)).id,r.id,'idempotent per token');
 assert.match(await err(()=>C('request',{...req,token:id()})),/عليه طلب بالفعل/);
 assert.match(await err(()=>C('request',{...req,visit_id:V4,token:id()})),/للموظفين الشغالين وقرايبهم/,'not an employee → refused');
 assert.match(await err(()=>C('request',{...req,visit_id:VK,token:id()})),/الباكدج/,'package → refused');
 assert.match(await err(()=>C('request',{...req,visit_id:V2,reason:'x',token:id()})),/اكتب السبب/);
 assert.match(await err(()=>C('request',{...req,visit_id:V2,months:13,token:id()})),/عدد الشهور/);
 await db.exec('reset role');await q("update clinic_reception.to_collect set amount=0 where visit_id=$1",[V2]);await as('mazen');await db.exec('set role authenticated');
 assert.match(await err(()=>C('request',{...req,visit_id:V2,token:id()})),/مفيش عليها مبلغ/);
 await db.exec('reset role');await q("update clinic_reception.to_collect set amount=60 where visit_id=$1",[V2]);await as('mazen');await db.exec('set role authenticated');
 await db.exec('reset role');assert.equal(+(await one("select count(*) n from clinic_reception.payments")).n,0,'no money moved');await as('mazen');await db.exec('set role authenticated');
 // board / due
 const B=await q("select public.clinic_reception_arrival($1,'board',$2) r",[W,{appointment_ids:[AP,AP2]}]).then(x=>x.rows[0].r.rows);
 assert.equal(B.find(x=>x.visit_id===V).state,'employee');assert.equal(B.find(x=>x.visit_id===V).employee_debt.status,'pending');assert.equal(B.find(x=>x.visit_id===V2).state,'waiting');
 const D=await q("select public.clinic_reception_arrival($1,'due',$2) r",[W,{visit_id:V}]).then(x=>x.rows[0].r);assert.equal(D.employee_debt.status,'pending');
 // approval before «تنفيذ»
 await as('fm');await db.exec('set role authenticated');
 assert.match(await err(()=>C('review',{id:r.id,ok:true})),/الزيارة لسه ما اتنفذتش/,'not before «تنفيذ»');
 await as('mazen');await db.exec('set role authenticated');
 assert.match(await err(()=>C('review',{id:r.id,ok:true})),/الموافقة للمدير المالي أو المالك بس/);
 // «تنفيذ»: the service invoice (100 − 40% = 60) → options ties the request to it
 await db.exec('reset role');await q("delete from clinic_reception.to_collect where visit_id=$1",[V]);
 const I=(await one("insert into clinic_reception.invoices(id,workspace_id,patient_id,visit_id,amount) values($1,$2,$3,$4,60) returning id",[id(),W,PT,V])).id;
 assert.match(await err(()=>C('request',{...req,visit_id:V,token:id()})),/عليه طلب بالفعل|اتنفذت/);
 await as('mazen');await db.exec('set role authenticated');
 o=await C('options',{workspace_id:W,invoice_id:I});assert.equal(o.open&&o.open.id,r.id,'«تسجيل تحصيل» shows it as this invoice\'s request');
 await db.exec('reset role');
 assert.equal((await one("select invoice_id from clinic_finance.employee_debts where id=$1",[r.id])).invoice_id,I,'tied to the invoice');
 assert.equal(+(await one("select count(*) n from clinic_finance.audit where action='employee_debt_link' and entity_id=$1",[r.id])).n,1,'audited');
 // the base approval, unchanged
 await as('fm');await db.exec('set role authenticated');
 r=await C('review',{id:r.id,ok:true});assert.equal(r.status,'approved');
 await db.exec('reset role');
 assert.equal(+(await one("select clinic_reception.due($1) d",[I])).d,0,'the invoice is settled by the employee allocation');
 assert.deepEqual((await q("select source,amount::numeric a from clinic_reception.allocations where invoice_id=$1",[I])).rows.map(x=>[x.source,+x.a]),[['employee',60]]);
 assert.equal(+(await one("select count(*) n from clinic_reception.payments")).n,0,'no cash into the drawer');
 assert.equal(+(await one("select count(*) n from clinic_finance.employee_debt_installments i join clinic_finance.employee_debts d on d.id=i.debt_id where d.id=$1",[r.id])).n,1);
 // a changed amount after «تنفيذ» → refused; two invoices → refused; reject before «تنفيذ» works
 await as('mazen');await db.exec('set role authenticated');
 const r2=await C('request',{...req,visit_id:V2,token:id()}),r3=await C('request',{...req,visit_id:V3,token:id()});
 await db.exec('reset role');await q("delete from clinic_reception.to_collect where visit_id in ($1,$2)",[V2,V3]);
 await q("insert into clinic_reception.invoices(id,workspace_id,patient_id,visit_id,amount) values($1,$2,$3,$4,80)",[id(),W,PT,V2]);
 await q("insert into clinic_reception.invoices(id,workspace_id,patient_id,visit_id,amount) values($1,$2,$3,$4,30),($5,$2,$3,$4,30)",[id(),W,PT,V3,id()]);
 await as('fm');await db.exec('set role authenticated');
 assert.match(await err(()=>C('review',{id:r2.id,ok:true})),/المطلوب على الفاتورة اتغيّر/,'a changed amount → «ارفضه واطلب تاني»');
 assert.match(await err(()=>C('review',{id:r3.id,ok:true})),/أكتر من فاتورة/,'two invoices → refused');
 assert.equal((await C('review',{id:r3.id,ok:false,note:'فاتورتين — من تسجيل تحصيل'})).status,'rejected','reject works');
 // rollback: refused while a visit request is pending without an invoice
 await db.exec('reset role');
 const r5=id();await as('mazen');await db.exec('set role authenticated');
 await db.exec('reset role');await q("insert into clinic_reception.to_collect values($1,60) on conflict (visit_id) do update set amount=60",[VK]);
 await q("update clinic_reception.appointments set package_id=null where id=$1",[APK]);await as('mazen');await db.exec('set role authenticated');
 const r4=await C('request',{...req,visit_id:VK,token:r5});
 await db.exec('reset role');assert.match(await err(()=>db.exec(RV)),/مستنية ولسه من غير فاتورة/,'rollback refused while one is pending');await db.exec('rollback').catch(()=>{});
 await as('mazen');await db.exec('set role authenticated');await C('cancel',{id:r4.id});await C('cancel',{id:r2.id});await db.exec('reset role');   // every pending visit request is cancelled (or rejected) first
 await db.exec(RV);
 assert.equal((await one("select to_regprocedure('clinic_finance.employee_debt_before_arrival(text,jsonb)') x")).x,null,'the previous RPC is back');
 assert.equal((await one("select to_regprocedure('clinic_reception.arrival_before_employee_debt(uuid,text,jsonb)') x")).x,null,'the previous arrival is back');
 assert.equal((await one("select count(*) n from information_schema.columns where table_schema='clinic_finance' and table_name='employee_debts' and column_name='visit_id'")).n>0,true,'history kept (rejected / cancelled visit requests)');
 console.log('PASS employee debt at arrival (20261208150000): visit_options; a request on the VISIT before «تنفيذ» (eligible employee, not a package, an amount, once, idempotent; refusals with the screen\'s words); board / due «على حساب الموظف»; approval refused before «تنفيذ» and for the requester; «تنفيذ» → options ties it to the invoice (audited) → the base approval posts it (allocation employee 60, due 0, no payment, installment); a changed amount / two invoices refused; reject works; rollback refused while pending, then restores.');
})().catch(e=>{console.error(e);process.exit(1);});
