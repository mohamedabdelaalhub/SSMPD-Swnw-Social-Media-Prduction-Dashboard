// ci:fast
// 20261213930000 (owner 2026-12-13 «وردية مريم مفتوحة»): «مصروف وردية» on an INTERMEDIATE register has no per-spend max and no
// per-shift allowance — only the shift's proven cash; collection drawers keep their limits; exact rollback. Harness from reception-shift-expenses-sql.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
(async()=>{const db=new PGlite(),id=()=>randomUUID(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const U1=id(),A1=id(),U2=id(),A2=id(),RM=id(),RR=id(),S1=id(),U3=id(),A3=id(),RI=id(),SI=id();
 const M='supabase/migrations/'+fs.readdirSync('supabase/migrations').find(x=>x.includes('_reception_shift_expenses.sql'));
 const R='supabase/rollbacks/'+fs.readdirSync('supabase/rollbacks').find(x=>x.includes('_reception_shift_expenses.'));
 const tr=fs.readFileSync('supabase/migrations/20261018205000_accountant_chart_treasury.sql','utf8');
 const guard=tr.slice(tr.indexOf('create function clinic_finance.cash_line_guard()'),tr.indexOf('create trigger treasury_cash_line'));
 try{await db.exec(`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema storage;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table admins(id uuid primary key,user_id uuid,name text,reviewer boolean default false);
  create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
  create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(id uuid default gen_random_uuid(),bucket_id text,name text);alter table storage.objects enable row level security;
  create function storage.foldername(n text) returns text[] language sql as $$select string_to_array(n,'/')$$;
  create function clinic_finance.allowed(a text) returns boolean language sql stable security definer as $$select my_admin_id() is not null and (a<>'review' or (select reviewer from admins where id=my_admin_id()))$$;
  create function clinic_finance.lock_day() returns void language sql as $$select$$;
  create table clinic_finance.audit(id bigserial,actor uuid,action text,entity_id uuid,detail jsonb);
  create table clinic_finance.account_config(code text primary key,active boolean default true,archived boolean default false,is_postable boolean default true);
  create table clinic_finance.cash_accounts(code text primary key);insert into clinic_finance.cash_accounts values('1111'),('1131');
  create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select exists(select 1 from clinic_finance.cash_accounts where code=c)$$;
  create table clinic_finance.registers(id uuid primary key,name text,treasury_kind text,account_code text);
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text default 'open',opened_at timestamptz default now(),opening_book numeric default 0);
  create table clinic_finance.requests(id uuid primary key default gen_random_uuid(),kind text not null,shift_id uuid,payment_id uuid,invoice_id uuid,amount numeric(14,2) not null check(amount>0),reason text not null check(length(trim(reason)) between 3 and 1000),evidence text not null check(length(trim(evidence)) between 2 and 200),payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),status text not null default 'pending',reviewed_by uuid,reviewed_at timestamptz,review_note text,unique(created_by,token));
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid);
  create table clinic_finance.lines(id uuid primary key default gen_random_uuid(),entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create function clinic_finance.register_direction(p_shift uuid,p_direction text) returns void language plpgsql as $$begin end$$;
  create function clinic_finance.post(p_source text,p_source_id uuid,p_description text,p_shift uuid,p_debit text,p_credit text,p_amount numeric) returns uuid language plpgsql security definer as $$declare v_id uuid;begin
   if p_shift is not null then
   if p_credit='1111' and p_source<>'deposit' and not (p_source='doctor_payment' and false) then perform clinic_finance.register_direction(p_shift,'pay');end if;end if;
   insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values(p_source,p_source_id,p_description,p_shift,my_admin_id()) returning id into v_id;
   insert into clinic_finance.lines(entry_id,account,debit,credit) values(v_id,p_debit,p_amount,0),(v_id,p_credit,0,p_amount);return v_id;end $$;
  create function clinic_finance.shift_cash(p uuid) returns numeric language sql stable as $$select s.opening_book+coalesce((select sum(l.debit-l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.shift_id=s.id and clinic_finance.is_cash_account(l.account)),0) from clinic_finance.shifts s where s.id=p$$;`);
  await db.exec(guard+';create trigger treasury_cash_line before insert on clinic_finance.lines for each row execute function clinic_finance.cash_line_guard();');
  await q("insert into admins values($1,$2,'دينا',false),($3,$4,'محاسب',true),($5,$6,'مريم',false)",[A1,U1,A2,U2,A3,U3]);
  await q("insert into clinic_finance.registers values($1,'الخزينة الرئيسية','main','1111'),($2,'خزينة الاستقبال','collection','1131'),($3,'خزينة مريم','collection','1131')",[RM,RR,RI]);
  await q("alter table clinic_finance.shifts add column is_main boolean not null default false");
  await q("insert into clinic_finance.shifts(id,register_id,cashier_id,opening_book) values($1,$2,$3,0),($4,$5,$6,0)",[S1,RR,A1,SI,RI,A3]);
  const as=u=>db.exec(`select set_config('request.jwt.claim.sub','${u}',false)`);
  const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
  await db.exec(fs.readFileSync(M,'utf8'));await db.exec(mig('20261126010000'));
  await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key, active boolean not null default true);
   create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
    select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
  await q("insert into clinic_finance.intermediate_registers values($1,true)",[RI]);
  // both registers share the live collection limits (allowance 2000 / max 1000)
  await q("update clinic_finance.registers set shift_expense_allowance=2000, shift_expense_max=1000 where id in ($1,$2)",[RR,RI]);
  await as(U1);await q("select clinic_finance.post('payment',gen_random_uuid(),'تحصيل',$1,'1111','4110',5000)",[S1]);
  await as(U3);await q("select clinic_finance.post('payment',gen_random_uuid(),'استلام',$1,'1111','4110',5000)",[SI]);
  const before=(await one("select pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure) d")).d;
  const call=(a,p)=>one("select clinic_finance_shift_expense($1,$2) r",[a,p]).then(x=>x.r);
  const recI=U3+'/m.jpg',recR=U1+'/d.jpg';await q("insert into storage.objects(bucket_id,name) values('shift-expense-receipts',$1),('shift-expense-receipts',$2)",[recI,recR]);
  const spendI=x=>call('spend',{shift_id:SI,item:'cleaning',amount:'100',reason:'مصروف خزينة مريم',receipt_path:recI,token:randomUUID(),...x});
  const spendR=x=>call('spend',{shift_id:S1,item:'cleaning',amount:'100',reason:'مصروف درج',receipt_path:recR,token:randomUUID(),...x});
  // before: Mariam is capped like any drawer
  await as(U3);await assert.rejects(()=>spendI({amount:'1500'}),/حد المصروف الواحد/);
  // the migration (body equal to the live dry-run), idempotence guard
  const MIG=mig('20261213930000');
  {const L=fs.readFileSync('tests/intermediate-open-shift-expense-live-rollback.sql','utf8');const lb=L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
   assert.equal(lb,MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L,/\nrollback;\s*$/);}
  await db.exec('reset role');await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  // Mariam: status says open; above the max and above the allowance → accepted; above proven cash → refused
  await as(U3);let st=await call('status',{});assert.equal(st.open_limits,true);
  let r=await spendI({amount:'1500'});assert.equal(r.left,null);
  r=await spendI({amount:'1600'});assert.equal(+(await call('status',{})).spent,3100,'past the 2000 allowance');
  await assert.rejects(()=>spendI({amount:'2000'}),/النقدية اللي في الوردية \(1900/);
  // receipt, reason and item rules unchanged
  await assert.rejects(()=>spendI({receipt_path:''}),/صوّر الإيصال/);await assert.rejects(()=>spendI({reason:'x'}),/السبب/);
  const req=await one("select * from clinic_finance.requests where id=$1",[r.id]);assert.equal(req.post_review,'pending','finance post-review still mandatory');
  // with both limits 0 the intermediate register still spends (no «مش مفعّلة»)
  await q("update clinic_finance.registers set shift_expense_allowance=0, shift_expense_max=0 where id=$1",[RI]);await spendI({amount:'50'});
  // a collection drawer keeps its limits
  await as(U1);st=await call('status',{});assert.equal(st.open_limits,false);
  await assert.rejects(()=>spendR({amount:'1001'}),/حد المصروف الواحد \(1000/);
  await spendR({amount:'1000'});await spendR({amount:'1000'});await assert.rejects(()=>spendR({amount:'10'}),/الباقي من مصروفات الوردية/);
  // an inactive intermediate register is a normal drawer again
  await q("update clinic_finance.intermediate_registers set active=false");await as(U3);await assert.rejects(()=>spendI({amount:'10'}),/مش مفعّلة/);
  // rollback → exact body
  await db.exec('reset role');await db.exec(fs.readFileSync('supabase/rollbacks/20261213930000_intermediate_open_shift_expense.rollback.sql','utf8'));
  assert.equal((await one("select pg_get_functiondef('public.clinic_finance_shift_expense(text,jsonb)'::regprocedure) d")).d,before,'exact body back');
  console.log('PASS intermediate open shift expense: open_limits flag, no max/allowance on the intermediate register (still proven cash, receipt, post-review), drawers keep 1000/2000, inactive → normal, exact rollback');
 }finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
