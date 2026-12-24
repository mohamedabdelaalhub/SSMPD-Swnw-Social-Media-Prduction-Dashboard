// ci:fast
// 20261218260000 D3 — the typed advance recovery may not include the automatic «على حساب الموظف» debt (finance audit 2026-12-18 #7).
// PGlite: the REAL employee_advance (20261017013144), employee_debt_materialize and the debt wrapper of the business command
// (20261126210000) over a stand-in base command (insert / token replay / review cap = employee_advance, like the live base).
// Read RPC (debt_due / debt_open / advance / typed_max, access), refusal past typed_max (hint payroll_debt_auto, nothing inserted),
// typed_max accepted (the debt part still added automatically), a pending payroll keeps its claimed installment counted, after approval the
// cap follows, no debt → unchanged, replay unchanged. Live dry-run body / rollback block == the files, the live check block runs here.
process.env.FIXED_DAY_NOW=process.env.FIXED_DAY_NOW||'2026-12-20T10:00:00Z';require('./helpers/fixed-day.cjs'); // the test files January payrolls; the live check needs an employee with none this month
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
const fnText=(t,name)=>{const a=t.indexOf('create function '+name+'(')>=0?t.indexOf('create function '+name+'('):t.indexOf('create or replace function '+name+'(');assert(a>=0,name);const o=t.indexOf('$$',a);return t.slice(a,t.indexOf('$$',o+2)+2)+';';};
const M=mig('20261218260000'),RB=fs.readFileSync('supabase/rollbacks/20261218260000_payroll_debt_typed.rollback.sql','utf8'),DEBT=mig('20261126210000'),OPEN=mig('20261017013144');
const L=fs.readFileSync('tests/payroll-debt-typed-live-rollback.sql','utf8');
assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{
  await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_people;create schema clinic_reception;
   create table public.admins(id uuid primary key,user_id uuid,role text,active boolean default true,created_at timestamptz default now());
   insert into public.admins values('${U(1)}','${U(901)}','financial_manager',true,'2026-01-01'),('${U(2)}','${U(902)}','accountant',true,'2026-01-02'),('${U(3)}','${U(903)}','reception',true,'2026-01-03');
   create function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
   create function clinic_finance.require_access(p text) returns uuid language plpgsql as $$begin
     if not exists(select 1 from public.admins where id=public.my_admin_id() and role in ('financial_manager','accountant')) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501';end if;
     return public.my_admin_id();end$$;
   create table clinic_people.people(id uuid primary key,finance_subject text);
   insert into clinic_people.people values('${U(51)}','EMP-7'),('${U(52)}','EMP-8');
   create table clinic_reception.invoices(id uuid primary key,workspace_id uuid,patient_id uuid,created_at timestamptz default now());
   insert into clinic_reception.invoices values('${U(61)}','${U(71)}','${U(81)}','2026-12-01'),('${U(62)}','${U(71)}','${U(81)}','2026-12-02');
   create table clinic_finance.business_requests(id uuid primary key default gen_random_uuid(),kind text,subject text,reference text,amount numeric,payload jsonb,
     created_by uuid,token uuid,status text default 'pending',reviewed_by uuid,review_note text,created_at timestamptz default now());
   create table clinic_finance.opening_details(account text,subject text,debit numeric,credit numeric);
   create table clinic_finance.employee_debts(id uuid primary key default gen_random_uuid(),kind text,workspace_id uuid,patient_id uuid,invoice_id uuid,payment_id uuid,
     person_id uuid,person_name text,relation text,amount numeric,months int,first_month date,reason text,status text,requested_by uuid,token uuid default gen_random_uuid(),
     reviewed_by uuid,reviewed_at timestamptz,review_note text,advance_id uuid);
   create table clinic_finance.employee_debt_installments(id uuid primary key default gen_random_uuid(),debt_id uuid,month date,amount numeric,payroll_id uuid,unique(debt_id,month));
   -- stand-in base (live: payroll checks + the review cap «استرداد السلفة يتجاوز رصيد الموظف»)
   create function clinic_finance.business_command_before_employee_debt(p_action text,p_payload jsonb,p_token uuid) returns uuid language plpgsql as $$
   declare v uuid;me uuid:=clinic_finance.require_access(case when p_action='review' then 'review' else 'create' end);r clinic_finance.business_requests%rowtype;begin
     if p_action='request' then
       select id into v from clinic_finance.business_requests where token=p_token and created_by=me;if found then return v;end if;
       insert into clinic_finance.business_requests(kind,subject,reference,amount,payload,created_by,token) values(p_payload->>'kind',p_payload->>'subject',p_payload->>'reference',(p_payload->>'amount')::numeric,p_payload,me,p_token) returning id into v;return v;
     end if;
     select * into r from clinic_finance.business_requests where id=(p_payload->>'id')::uuid for update;
     if (p_payload->>'approve')::boolean then
       if coalesce((r.payload->>'recovery')::numeric,0)>clinic_finance.employee_advance(r.subject) then raise exception 'استرداد السلفة يتجاوز رصيد الموظف';end if;
       update clinic_finance.business_requests set status='approved',reviewed_by=me where id=r.id;
     else update clinic_finance.business_requests set status='rejected',reviewed_by=me where id=r.id;end if;
     return r.id;end$$;`);
  await db.exec(fnText(OPEN,'clinic_finance.employee_advance'));
  await db.exec(fnText(DEBT,'clinic_finance.employee_debt_materialize'));
  await db.exec(fnText(DEBT,'public.clinic_finance_business_command'));
  await db.exec('revoke all on function public.clinic_finance_business_command(text,jsonb,uuid) from public, anon;grant execute on function public.clinic_finance_business_command(text,jsonb,uuid) to authenticated');
  const def=async()=>(await q(`select pg_get_functiondef(p.oid) d,coalesce(p.proacl::text,'') a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='clinic_finance_business_command'`)).rows;
  const before=await def();
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const asA=async n=>q("select set_config('request.jwt.claim.sub',$1,false)",[U(900+n)]);
  const read=async(s,m)=>(await one('select public.clinic_finance_payroll_debt($1,$2) r',[s,m])).r;
  const cmd=async(a,p,t)=>(await one('select public.clinic_finance_business_command($1,$2,$3) v',[a,p,t||U(Math.floor(Math.random()*1e9)+2000)])).v;
  const hintOf=async f=>{try{await f();return null;}catch(e){return e.hint||('no hint: '+e.message);}};
  // advance 500 (approved, other) + an approved debt 300 in 3 installments from December, not materialised yet
  await q("insert into clinic_finance.business_requests(kind,subject,amount,payload,status) values('advance','EMP-7',500,'{}','approved')");
  await q(`insert into clinic_finance.employee_debts(id,kind,person_id,person_name,amount,months,first_month,reason,status,requested_by,reviewed_by,invoice_id) values('${U(91)}','service','${U(51)}','موظف تجربة',300,3,'2026-12-01','تجربة','approved','${U(2)}','${U(1)}','${U(61)}')`);
  await q(`insert into clinic_finance.employee_debt_installments(debt_id,month,amount) values('${U(91)}','2026-12-01',100),('${U(91)}','2027-01-01',100),('${U(91)}','2027-02-01',100)`);
  await asA(3);await assert.rejects(()=>read('EMP-7','2026-12-01'),/صلاحية/,'reception: no access');
  await asA(2);let x=await read('EMP-7','2026-12-15');
  assert.deepEqual([+x.advance,+x.debt_open,+x.debt_due,+x.typed_max,x.month],[800,300,100,500,'2026-12-01']);
  // typing more than the other advances → refused, nothing inserted
  const pay=(rec,m='2026-12-01')=>({kind:'payroll',subject:'EMP-7',month:m,reference:'PR-'+rec,amount:5000,recovery:rec});
  const n0=+(await one("select count(*) n from clinic_finance.business_requests where kind='payroll'")).n;
  assert.equal(await hintOf(()=>cmd('request',pay(600))),'payroll_debt_auto');
  assert.equal(+(await one("select count(*) n from clinic_finance.business_requests where kind='payroll'")).n,n0,'nothing inserted');
  // typing the other advances exactly → accepted; the debt part is still added automatically
  const p1=await cmd('request',pay(500));let r=(await one('select payload from clinic_finance.business_requests where id=$1',[p1])).payload;
  assert.equal(+r.recovery,600);assert.equal(+r.employee_debt,100);
  assert.equal((await one(`select payroll_id from clinic_finance.employee_debt_installments where debt_id='${U(91)}' and month='2026-12-01'`)).payroll_id,p1);
  x=await read('EMP-7','2027-01-01');assert.deepEqual([+x.advance,+x.debt_open,+x.debt_due,+x.typed_max],[800,300,100,500],'the pending payroll keeps its installment counted');
  // approve (accountant files, FM reviews) → the cap follows
  await asA(1);await cmd('review',{id:p1,approve:true,note:'موافق'});await asA(2);
  x=await read('EMP-7','2027-01-01');assert.deepEqual([+x.advance,+x.debt_open,+x.debt_due,+x.typed_max],[200,200,100,0]);
  assert.equal(await hintOf(()=>cmd('request',pay(1,'2027-01-01'))),'payroll_debt_auto');
  const p2=await cmd('request',pay(0,'2027-01-01'));assert.equal(+(await one('select payload from clinic_finance.business_requests where id=$1',[p2])).payload.recovery,100,'debt only');
  // replay of the same token is not re-checked; no debt → unchanged; non-payroll unchanged
  const tok=U(5555);const p3=await cmd('request',{kind:'payroll',subject:'EMP-8',month:'2027-01-01',reference:'X',amount:10,recovery:999},tok);
  assert.equal(await cmd('request',{kind:'payroll',subject:'EMP-8',month:'2027-01-01',reference:'X',amount:10,recovery:999},tok),p3);
  await cmd('request',{kind:'advance',subject:'EMP-7',reference:'A',amount:50,recovery:99999});
  // grants
  for(const [f,g] of [['public.clinic_finance_payroll_debt(text,date)',true],['public.clinic_finance_business_command(text,jsonb,uuid)',true],['clinic_finance.payroll_debt_open(uuid)',false],['clinic_finance.business_command_before_debt_typed(text,jsonb,uuid)',false]])
    assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') g",[f])).g,g,f);
  // ---- the LIVE dry-run check block, unchanged, before the apply
  await q("select set_config('request.jwt.claim.sub','',false)");
  await db.exec(RB);
  const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
  for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);
  assert.deepEqual(out.map(o=>o.step.slice(0,2)),['01','02','03','04','05','06'],JSON.stringify(out));
  assert.match(out[1].step,/approved debt of 10 due this month \+ an approved advance of 50/,'step 02 really built the fixture');assert.match(out[4].detail,/^typed_max /,'step 05 really ran');
  // ---- exact rollback
  assert.deepEqual(await def(),before,'rollback restored the exact body and grants');
  await db.exec(M);await db.exec(RB);assert.deepEqual(await def(),before);
  assert.equal((await one("select to_regprocedure('public.clinic_finance_payroll_debt(text,date)') p")).p,null);
  console.log('PASS payroll debt typed (D3): read RPC (due / open / advance / typed_max, finance access only), typed recovery past the other advances refused (payroll_debt_auto) with nothing inserted, typed_max accepted and the debt still added automatically, a pending payroll keeps its claimed installment counted, cap follows approval, replay / no debt / other kinds unchanged, live check block runs, exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
