// ci:fast
// 20261218175000 (P1, owner-approved cashier-flow plan 2026-12-18): «على الموظف» settlement → a real employee debt.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');

(async()=>{const id=()=>randomUUID();
 const M=fs.readFileSync('supabase/migrations/20261126210000_employee_debt.sql','utf8');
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
 const C=fs.readFileSync('supabase/migrations/20261218175000_case_debt.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218175000_case_debt.rollback.sql','utf8');
 const prep=async db=>{await db.exec(M);
   await db.exec(`alter table clinic_people.people add column admin_id uuid unique;
    create table clinic_finance.cash_cases(id uuid primary key default gen_random_uuid(),shift_id uuid unique,difference numeric,status text default 'recorded',responsibility text,responsible_id uuid,decision text,
      settle_status text,settle_kind text,settle_note text,settle_by uuid,settle_at timestamptz,settle_reviewed_by uuid,settle_reviewed_at timestamptz,settle_review_note text,settle_entry_id uuid);
    alter table clinic_finance.employee_debts add column visit_id uuid references clinic_reception.visits(id);
    alter table clinic_finance.employee_debts alter column invoice_id drop not null;
    alter table clinic_finance.employee_debts add constraint employee_debts_invoice_or_visit check (invoice_id is not null or (kind = 'service' and visit_id is not null));`);};
 // ---- main run
 {const {db,q,one}=await setup();await prep(db);
  const kindBefore=(await one("select string_agg(pg_get_constraintdef(oid),' | ' order by conname) d from pg_constraint where conrelid='clinic_finance.employee_debts'::regclass and contype='c'")).d;
  {const L=fs.readFileSync('tests/case-debt-live-rollback.sql','utf8');const lb=L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
   assert.equal(lb,C.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L,/\nrollback;\s*$/);}
  await db.exec(C);await assert.rejects(()=>db.exec(C),/تم تطبيق/);await db.exec('rollback');
  const person=id(),reg=id(),sh=id();
  await q("insert into clinic_people.people(id,full_name,code,finance_subject,admin_id) values($1,'مازن','E1','EMP-1',$2)",[person,P.mazen[0]]);
  await q("insert into clinic_finance.registers values($1,'خزينة مازن','collection','0101')",[reg]);
  await q("insert into clinic_finance.shifts(id,register_id,cashier_id,status) values($1,$2,$3,'reviewed')",[sh,reg,P.mazen[0]]);
  const e=(await one("insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('cash_case_settlement',gen_random_uuid(),'تسوية',null,$1) returning id",[P.fm[0]])).id;
  await q("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1142',60,0),($1,'1111',0,60)",[e]);
  const cs=(await one("insert into clinic_finance.cash_cases(shift_id,difference,status,responsibility,responsible_id,decision,settle_status,settle_kind,settle_by,settle_reviewed_by,settle_entry_id) values($1,-60,'decided','employee',$2,'refer_management','pending','shortage_employee',$3,$4,$5) returning id",[sh,P.mazen[0],P.acc[0],P.fm[0],e])).id;
  const lines0=Number((await one('select count(*) n from clinic_finance.lines')).n);
  await q("update clinic_finance.cash_cases set settle_status='approved',settle_reviewed_at=now() where id=$1",[cs]);
  const d=await one("select * from clinic_finance.employee_debts where cash_case_id=$1",[cs]);
  assert.ok(d,'a debt row exists');assert.equal(d.kind,'shortage');assert.equal(Number(d.amount),60);assert.equal(d.status,'approved');assert.equal(d.person_id,person);
  assert.equal(d.requested_by,P.acc[0]);assert.equal(d.reviewed_by,P.fm[0],'the two people of the settlement');
  assert.equal(Number((await one('select count(*) n from clinic_finance.employee_debt_installments where debt_id=$1',[d.id])).n),1);
  const br=await one("select * from clinic_finance.business_requests where id=$1",[ (await one('select advance_id from clinic_finance.employee_debts where id=$1',[d.id])).advance_id ]);
  assert.equal(br.kind,'advance');assert.equal(br.status,'approved');assert.equal(br.subject,'EMP-1');assert.equal(Number(br.amount),60);
  assert.equal(Number((await one('select count(*) n from clinic_finance.lines')).n),lines0,'no new ledger line (1142 already debited by the settlement)');
  await q("update clinic_finance.cash_cases set settle_note='x' where id=$1",[cs]);
  assert.equal(Number((await one('select count(*) n from clinic_finance.employee_debts where cash_case_id=$1',[cs])).n),1,'once');
  // a person not in HR → no row (listed for the owner by the backfill script)
  const sh2=id();await q("insert into clinic_finance.shifts(id,register_id,cashier_id,status) values($1,$2,$3,'reviewed')",[sh2,reg,P.nada[0]]);
  const cs2=(await one("insert into clinic_finance.cash_cases(shift_id,difference,status,responsible_id,settle_status,settle_kind,settle_entry_id) values($1,-5,'decided',$2,'pending','shortage_employee',$3) returning id",[sh2,P.nada[0],e])).id;
  await q("update clinic_finance.cash_cases set settle_status='approved' where id=$1",[cs2]);
  assert.equal(Number((await one('select count(*) n from clinic_finance.employee_debts where cash_case_id=$1',[cs2])).n),0);
  // service / convert still need their invoice
  await assert.rejects(()=>q("insert into clinic_finance.employee_debts(kind,person_id,person_name,relation,amount,months,first_month,reason,requested_by,token) values('service',$1,'x','x',1,1,date_trunc('month',now())::date,'xxx',$2,gen_random_uuid())",[person,P.fm[0]]),/shortage_shape|invoice_or_visit|check/i,'a service debt still needs its workspace/patient/invoice-or-visit');
  // the ops backfill: dry-run lists, a commit run creates the missing one (simulated: a past settlement approved before the trigger)
  await q('alter table clinic_finance.cash_cases disable trigger zz_cash_case_debt');
  const sh3=id();await q("insert into clinic_finance.shifts(id,register_id,cashier_id,status) values($1,$2,$3,'reviewed')",[sh3,reg,P.mazen[0]]);
  const cs3=(await one("insert into clinic_finance.cash_cases(shift_id,difference,status,responsible_id,settle_status,settle_kind,settle_by,settle_reviewed_by,settle_entry_id) values($1,-60,'decided',$2,'approved','shortage_employee',$3,$4,$5) returning id",[sh3,P.mazen[0],P.acc[0],P.fm[0],e])).id;
  await q('alter table clinic_finance.cash_cases enable trigger zz_cash_case_debt');
  const O=fs.readFileSync('docs/ops/2026-12-18-case-debts-backfill.sql','utf8');assert.match(O,/\nrollback;[^\n]*\n?$/);
  await db.exec(O);assert.equal(Number((await one('select count(*) n from clinic_finance.employee_debts where cash_case_id=$1',[cs3])).n),0,'dry-run changes nothing');
  await db.exec(O.replace(/\nrollback;[^\n]*\n?$/,'\ncommit;\n'));assert.equal(Number((await one('select count(*) n from clinic_finance.employee_debts where cash_case_id=$1',[cs3])).n),1,'backfill creates it');
  await assert.rejects(()=>db.exec(RB),/مديونيات عجز/,'rollback refused while shortage debts exist');await db.exec('rollback');
  await db.close();
  // ---- exact rollback on a clean DB
  const z=await setup();await prep(z.db);const k0=(await z.one("select string_agg(pg_get_constraintdef(oid),' | ' order by conname) d from pg_constraint where conrelid='clinic_finance.employee_debts'::regclass and contype='c'")).d;
  const nn0=(await z.one("select string_agg(column_name||':'||is_nullable,',' order by column_name) s from information_schema.columns where table_schema='clinic_finance' and table_name='employee_debts'")).s;
  await z.db.exec(C);await z.db.exec(RB);
  assert.equal((await z.one("select string_agg(pg_get_constraintdef(oid),' | ' order by conname) d from pg_constraint where conrelid='clinic_finance.employee_debts'::regclass and contype='c'")).d,k0,'checks back');
  assert.equal((await z.one("select string_agg(column_name||':'||is_nullable,',' order by column_name) s from information_schema.columns where table_schema='clinic_finance' and table_name='employee_debts'")).s,nn0,'columns / nullability back');
  await z.db.close();}
 console.log('PASS case debt: approving «على الموظف» creates ONE approved shortage debt (two people kept, 1 installment, payroll advance, no new ledger line), not in HR → none, service/convert still need an invoice, backfill dry-run/commit, rollback refused with debts, exact rollback');
})().catch(e=>{console.error(e);process.exit(1);});
