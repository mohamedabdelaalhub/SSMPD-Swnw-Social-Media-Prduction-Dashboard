// ci:fast
// 20261218310000 single source, STEP 1 (read-only): shift_difference / drawer_cash / visit_owed_view. PGlite with the REAL bodies of the
// finance helpers they read (shift_own_difference 20261206300000; shift_in_transit / shift_handover_diff / shift_available 20261218160000)
// on small tables; the reception helpers and cash_limit / intermediate_pending are stubs with the live formulas. Checks: the numbers
// (open shift with a pending + a short handover, ended shift with its own difference, intermediate reserve, visit with invoice / estimate /
// credit / held), no grant to the app, the live dry-run body == migration body and its check block runs here (01-07 ok, old-vs-new rows
// listed), the live rollback block == the rollback file, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const fn=(file,name)=>{const t=fs.readFileSync('supabase/migrations/'+file,'utf8'),i=t.indexOf('create function '+name+'(');assert.ok(i>=0,name);const a=t.indexOf('$$',i),b=t.indexOf('$$;',a+2);return t.slice(i,b+3);};
(async()=>{const db=new PGlite(),one=async(s,p)=>(await db.query(s,p)).rows[0];
 const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
 const M=fs.readFileSync('supabase/migrations/20261218310000_single_source_read.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218310000_single_source_read.rollback.sql','utf8');
 const L=fs.readFileSync('tests/single-source-read-live-rollback.sql','utf8');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
 assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
 assert.match(L,/\nrollback;\s*$/);
 try{await db.exec(`create role authenticated;create role anon;create schema clinic_finance;create schema clinic_reception;
  create table clinic_finance.registers(id uuid primary key,treasury_kind text);
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,status text,is_main boolean default false,counted numeric,end_counted numeric,ended_at timestamptz,closed_at timestamptz,opened_at timestamptz default now());
  create table clinic_finance.entries(id uuid primary key,shift_id uuid,created_at timestamptz default now());
  create table clinic_finance.lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create table clinic_finance.cash_cases(shift_id uuid unique,difference numeric);
  create table clinic_finance.peer_handovers(id uuid primary key,from_shift uuid,status text,amount numeric,expected_amount numeric,difference numeric default 0,end_of_shift boolean default false,created_at timestamptz default now());
  create table clinic_finance.treasury_transfers(id uuid primary key,from_shift uuid,status text,amount numeric,expected_amount numeric,difference numeric default 0,created_at timestamptz default now());
  create table clinic_finance.int_reserve(shift_id uuid,amount numeric);
  create function clinic_finance.is_cash_account(p text) returns boolean language sql stable as $$select p='1111'$$;
  create function clinic_finance.shift_cash(p_shift uuid) returns numeric language sql stable as $$select coalesce(sum(l.debit-l.credit),0) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.shift_id=p_shift and l.account='1111'$$;
  create function clinic_finance.cash_limit(p_shift uuid) returns numeric language sql stable as $$select clinic_finance.shift_cash(p_shift)$$;
  create function clinic_finance.treasury_balance(p uuid) returns numeric language sql stable as $$select 0::numeric$$;
  create function clinic_finance.intermediate_pending(p_shift uuid, p_except uuid default null) returns numeric language sql stable as $$select coalesce(sum(amount),0) from clinic_finance.int_reserve where shift_id=p_shift$$;
  ${fn('20261206300000_cash_case_new_difference.sql','clinic_finance.shift_own_difference')}
  ${fn('20261218160000_handover_available.sql','clinic_finance.shift_in_transit')}
  ${fn('20261218160000_handover_available.sql','clinic_finance.shift_handover_diff')}
  ${fn('20261218160000_handover_available.sql','clinic_finance.shift_available')}
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),finance_shift_id uuid,difference numeric,opened_at timestamptz default now());
  create table clinic_reception.visits(id uuid primary key,workspace_id uuid,patient_id uuid,opened_at timestamptz default now());
  create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text,est numeric);
  create table clinic_reception.invoices(id uuid primary key,visit_id uuid,due numeric);
  create table clinic_reception.credit(patient_id uuid,amount numeric);
  create table clinic_reception.holds(visit_id uuid,amount numeric);
  create function clinic_reception.due(p uuid) returns numeric language sql stable as $$select due from clinic_reception.invoices where id=p$$;
  create function clinic_reception.order_patient_estimate(p_order uuid) returns numeric language sql stable as $$select est from clinic_reception.orders where id=p_order$$;
  create function clinic_reception.credit_free(p_workspace uuid,p_patient uuid) returns numeric language sql stable as $$select coalesce(sum(amount),0) from clinic_reception.credit where patient_id=p_patient$$;
  create function clinic_reception.visit_owed(p_visit uuid) returns numeric language sql stable as $$select coalesce(sum(greatest(clinic_reception.due(i.id),0)),0) from clinic_reception.invoices i where i.visit_id=p_visit$$;
  create function clinic_reception.visit_held(p_visit uuid) returns numeric language sql stable as $$select coalesce(sum(amount),0) from clinic_reception.holds where visit_id=p_visit$$;
  -- the live composition (20261205100000 then 20261218230000)
  create function clinic_reception.visit_to_collect(p_visit uuid) returns numeric language sql stable as $$
    select greatest(0, round(greatest(0, round(coalesce((select sum(clinic_reception.order_patient_estimate(o.id)) from clinic_reception.orders o where o.visit_id=v.id and o.status='ordered'),0)
      + clinic_reception.visit_owed(v.id) - clinic_reception.credit_free(v.workspace_id,v.patient_id),2)) - clinic_reception.visit_held(v.id),2)) from clinic_reception.visits v where v.id=p_visit$$;
  insert into clinic_finance.registers values('${U(1)}','collection'),('${U(2)}','collection');
  -- S1 open: 1000 cash, a pending peer handover 300 and an accepted one counted 20 short; S2 ended: counted 480 of a 500 book (−20 own)
  insert into clinic_finance.shifts(id,register_id,status) values('${U(11)}','${U(1)}','open');
  insert into clinic_finance.shifts(id,register_id,status,end_counted,ended_at,closed_at) values('${U(12)}','${U(2)}','submitted',480,now(),now());
  insert into clinic_finance.entries(id,shift_id,created_at) values('${U(21)}','${U(11)}',now()-interval '1 hour'),('${U(22)}','${U(12)}',now()-interval '2 hours');
  insert into clinic_finance.lines values('${U(21)}','1111',1000,0),('${U(21)}','4110',0,1000),('${U(22)}','1111',500,0);
  insert into clinic_finance.peer_handovers(id,from_shift,status,amount,expected_amount,difference) values('${U(31)}','${U(11)}','pending',300,300,0),('${U(32)}','${U(11)}','accepted',180,200,-20),('${U(33)}','${U(11)}','rejected',50,50,-50);
  insert into clinic_finance.int_reserve values('${U(11)}',100);
  insert into clinic_finance.cash_cases values('${U(12)}',-20);
  insert into clinic_reception.shifts(finance_shift_id,difference) values('${U(12)}',-25);
  insert into clinic_reception.visits(id,patient_id) values('${U(41)}','${U(51)}');
  insert into clinic_reception.invoices values('${U(42)}','${U(41)}',200),('${U(43)}','${U(41)}',-30);
  insert into clinic_reception.orders values('${U(44)}','${U(41)}','ordered',150),('${U(45)}','${U(41)}','cancelled',999);
  insert into clinic_reception.credit values('${U(51)}',50);insert into clinic_reception.holds values('${U(41)}',120);`);
  const snap=async()=>(await one("select string_agg(n.nspname||'.'||p.proname||':'||md5(pg_get_functiondef(p.oid))||':'||coalesce(p.proacl::text,''),' ' order by n.nspname,p.proname) s from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('clinic_finance','clinic_reception')")).s;
  const before=await snap();
  // ---- the LIVE block first (before the apply)
  {const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
   for(const r of out)assert.equal(r.ok,true,r.step+' — '+r.detail);
   const steps=out.map(r=>r.step.slice(0,2));for(const s of ['01','02','04','05','07'])assert.ok(steps.includes(s),s+' '+JSON.stringify(steps));
   assert.ok(out.some(r=>r.step.startsWith('03 shift 00000000')&&/NEW «الفرق» -20/.test(r.detail)&&/reception mirror -25/.test(r.detail)),'the mirror disagreement is listed');
   assert.ok(out.some(r=>r.step.startsWith('04 drawer')&&/NEW «المتاح للصرف» 580/.test(r.detail)&&/cash_limit 1000/.test(r.detail)),'drawer old vs new listed');
   assert.ok(out.some(r=>r.step.startsWith('06 visit')&&/«المطلوب على الزيارة» 180/.test(r.detail)),'visit listed');}
  assert.equal(await snap(),before,'the live block left nothing');
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق/);await db.exec('rollback');
  // ---- the numbers
  const sd=async s=>(await one('select clinic_finance.shift_difference($1) j',[s])).j,dc=async s=>(await one('select clinic_finance.drawer_cash($1) j',[s])).j;
  {const d=await sd(U(11));assert.equal(Number(d.book),1000);assert.equal(d.own_difference,null);assert.equal(Number(d.handover_total),-20);assert.equal(Number(d.difference),-20);assert.equal(d.end_piece,null);
   assert.deepEqual(d.handovers.map(h=>h.id).sort(),[U(31),U(32)],'pending + accepted only');}
  {const d=await sd(U(12));assert.equal(Number(d.counted),480);assert.equal(Number(d.own_difference),-20);assert.equal(Number(d.difference),-20);assert.equal(Number(d.end_piece),-20);assert.equal(d.ended,true);}
  {const c=await dc(U(11));// 1000 − 300 in transit + (−20) = 680 available; − 100 reserved = 580 spendable
   assert.deepEqual([c.book,c.in_transit_out,c.handover_difference,c.available,c.reserved,c.spendable].map(Number),[1000,300,-20,680,100,580]);}
  {await db.exec(`insert into clinic_finance.int_reserve values('${U(11)}',900)`);assert.equal(Number((await dc(U(11))).spendable),0,'floored at 0');}
  {const o=(await one('select clinic_reception.visit_owed_view($1) j',[U(41)])).j;// invoiced 200 (−30 ignored) + estimate 150 − credit 50 − held 120 = 180
   assert.deepEqual([o.invoiced_due,o.estimate_due,o.credit,o.held,o.to_collect].map(Number),[200,150,50,120,180]);}
  assert.equal((await one('select clinic_finance.shift_difference($1) j',[U(99)])).j,null,'unknown shift → null');
  for(const f of ['clinic_finance.shift_difference(uuid)','clinic_finance.drawer_cash(uuid)','clinic_reception.visit_owed_view(uuid)'])
   assert.equal((await one(`select has_function_privilege('authenticated','${f}','execute') x`)).x,false,f+' not callable by the app');
  // ---- exact rollback
  await db.exec(RB);assert.equal(await snap(),before,'exact rollback');
  console.log('PASS single source step 1 (read-only): «الفرق» = handovers + end piece = cash-case number, «المتاح للصرف» = available − reserved floored 0, «المطلوب على الزيارة» = invoiced + estimate − credit − held, not callable by the app, live block lists old vs new, exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
