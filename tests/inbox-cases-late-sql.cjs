// ci:fast
// 20261218290000 P5 (server) — «للمراجعة النهاردة»: (a) cash cases nobody settled yet as source 'cash_case', decided through ONE call
// clinic_finance_case_decide (center / employee / needs_review) that runs the REMAINING EXISTING steps (real clinic_finance_case_step of
// 20261017004849) and files the EXISTING settle request (real clinic_finance_case_settle of 20261124190000 + its cap of 20261125050000) —
// the settlement stays two-person; (b) handovers > 12 h: late flag on transfers to the main + read-only 'late_handover' rows for colleague
// handovers (blind for the receiver). PGlite over stand-ins of the live tables; the live dry-run check block runs here; exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const M=fs.readFileSync('supabase/migrations/20261218290000_inbox_cases_late.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218290000_inbox_cases_late.rollback.sql','utf8');
const L=fs.readFileSync('tests/inbox-cases-late-live-rollback.sql','utf8');
assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],M.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('\nbegin;\n')[1].split('\ncommit;')[0],'live rollback block == rollback file');
const STEP=fs.readFileSync('supabase/migrations/20261017004849_clinic_stock_insurance_controls.sql','utf8').split('\n');
const s0=STEP.findIndex(l=>l.startsWith('create or replace function public.clinic_finance_case_step('));assert(s0>0);
const stepFn=STEP.slice(s0,STEP.findIndex((l,i)=>i>s0&&/end \$\$;\s*$/.test(l))+1).join('\n');
const SET=fs.readFileSync('supabase/migrations/20261124190000_cash_case_settlement.sql','utf8');
const settleFn=SET.slice(SET.indexOf('create function public.clinic_finance_case_settle('),SET.indexOf('revoke all on function public.clinic_finance_case_settle'));
const CAP=fs.readFileSync('supabase/migrations/20261125050000_cash_case_settle_cap.sql','utf8');
const U=n=>'00000000-0000-0000-0000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{
  await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
   create table public.admins(id uuid primary key,user_id uuid,name text,role text,active boolean default true,created_at timestamptz default now());
   insert into public.admins values('${U(1)}','${U(901)}','المدير المالي','financial_manager',true,'2026-01-01'),('${U(2)}','${U(902)}','المحاسب','accountant',true,'2026-01-02'),
     ('${U(3)}','${U(903)}','مازن','reception',true,'2026-01-03'),('${U(4)}','${U(904)}','مريم','reception',true,'2026-01-04');
   create function public.my_admin_id() returns uuid language sql stable as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
   create function public.has_role(p text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
   create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role in ('financial_manager','accountant'))$$;
   create function clinic_finance.require_access(p text) returns uuid language plpgsql as $$begin if not clinic_finance.allowed(p) then raise exception 'ليس لديك صلاحية' using errcode='42501';end if;return public.my_admin_id();end$$;
   create function clinic_finance.lock_day() returns void language sql as $$select$$;
   create table clinic_finance.audit(id bigint generated always as identity primary key,actor uuid not null,action text not null,entity_id uuid,detail jsonb not null default '{}',created_at timestamptz not null default now());
   create table clinic_finance.journal_operations(actor uuid,token uuid,action text,payload jsonb,result jsonb,created_at timestamptz,primary key(actor,token));
   create table clinic_finance.registers(id uuid primary key,name text);insert into clinic_finance.registers values('${U(21)}','خزنة الاستقبال'),('${U(22)}','الخزينة الرئيسية');
   create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text,ended_at timestamptz,closed_at timestamptz,opened_at timestamptz default now(),branch_id uuid not null default '00000000-0000-4000-8000-000000000002');
   insert into clinic_finance.shifts values('${U(31)}','${U(21)}','${U(3)}','reviewed','2026-12-17 20:00','2026-12-17 20:00','2026-12-17 08:00'),
     ('${U(32)}','${U(21)}','${U(4)}','reviewed','2026-12-16 20:00','2026-12-16 20:00','2026-12-16 08:00'),('${U(33)}','${U(22)}','${U(4)}','open',null,null,now()),
     ('${U(34)}','${U(21)}','${U(3)}','reviewed','2026-12-15 20:00','2026-12-15 20:00','2026-12-15 08:00'),('${U(35)}','${U(21)}','${U(3)}','open',null,null,now());
   create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid,branch_id uuid not null);
   create table clinic_finance.lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0,branch_id uuid not null);
   -- as live (20261204230000): branch_id has NO default, a BEFORE INSERT trigger stamps it — skipped under session_replication_role = replica
   create function clinic_finance.stamp_branch() returns trigger language plpgsql as $sb$ begin if new.branch_id is null then new.branch_id := '00000000-0000-4000-8000-000000000002'; end if; return new; end $sb$;
   create trigger aa_stamp_branch before insert on clinic_finance.entries for each row execute function clinic_finance.stamp_branch();
   create trigger aa_stamp_branch before insert on clinic_finance.lines for each row execute function clinic_finance.stamp_branch();
   create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select c='1111'$$;
   create function clinic_finance.treasury_balance(r uuid) returns numeric language sql stable as $$select 0::numeric$$;
   -- the drawer book of closed shifts on «خزنة الاستقبال»: 500 (so a shortage settles up to 500)
   insert into clinic_finance.entries(id,source,shift_id,created_by) values('${U(41)}','x','${U(32)}','${U(1)}');insert into clinic_finance.lines values('${U(41)}','1111',500,0);
   create table clinic_finance.cash_cases(id uuid primary key default gen_random_uuid(),shift_id uuid not null unique,difference numeric(14,2) not null,status text not null default 'recorded',review_note text,
     responsibility text,responsible_id uuid,responsibility_note text,decision text,decision_note text,updated_by uuid,updated_at timestamptz not null default now(),
     settle_status text,settle_kind text,settle_note text,settle_by uuid,settle_at timestamptz,settle_reviewed_by uuid,settle_reviewed_at timestamptz,settle_review_note text,settle_entry_id uuid);
   insert into clinic_finance.cash_cases(id,shift_id,difference) values('${U(51)}','${U(31)}',-80),('${U(52)}','${U(32)}',-120),('${U(53)}','${U(34)}',-30);
   update clinic_finance.cash_cases set status='decided',responsibility='no_employee_fault',decision='no_employee_charge',settle_status='pending',settle_kind='shortage_expense',settle_by='${U(2)}' where id='${U(53)}';
   create table clinic_finance.peer_handovers(id uuid primary key default gen_random_uuid(),from_shift uuid,to_shift uuid,amount numeric,end_of_shift boolean default false,status text default 'pending',created_by uuid,created_at timestamptz default now());
   insert into clinic_finance.peer_handovers(id,from_shift,to_shift,amount,created_at) values('${U(61)}','${U(35)}','${U(33)}',900,now()-interval '20 hours'),('${U(62)}','${U(35)}','${U(33)}',100,now()-interval '2 hours');
   create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
     if not clinic_finance.allowed('view') then return jsonb_build_object('visible',false,'requests','[]'::jsonb,'counts',jsonb_build_object('total',0));end if;
     return jsonb_build_object('visible',true,'requests',jsonb_build_array(jsonb_build_object('source','fin_request','id','x','mine',false)),
       'handovers',jsonb_build_array(jsonb_build_object('id','t1','amount',300,'at',now()-interval '13 hours','mine',false),jsonb_build_object('id','t2','amount',50,'at',now()-interval '1 hour','mine',false)),
       'counts',jsonb_build_object('requests',1,'handovers',2,'total',3));end$$;
   revoke all on function public.clinic_review_inbox() from public,anon;grant execute on function public.clinic_review_inbox() to authenticated;`);
  await db.exec(stepFn);await db.exec(settleFn);await db.exec(CAP);
  const def=async()=>(await q(`select n.nspname,p.proname,pg_get_functiondef(p.oid) d,coalesce(p.proacl::text,'') a from pg_proc p join pg_namespace n on n.oid=p.pronamespace where p.proname in ('clinic_review_inbox','review_inbox_before_cases','clinic_finance_case_decide') order by 1,2`)).rows;
  const before=await def();
  await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const as=async n=>{await q("select set_config('request.jwt.claim.sub',$1,false)",[U(900+n)]);};
  const inbox=async n=>{await as(n);await db.exec('set role authenticated');try{return (await one('select public.clinic_review_inbox() v')).v;}finally{await db.exec('reset role');}};
  const decide=async(n,c,ch,note,person,tok)=>{await as(n);await db.exec('set role authenticated');try{return (await one('select public.clinic_finance_case_decide($1,$2,$3,$4,$5) v',[c,ch,note,person||null,tok||null])).v;}finally{await db.exec('reset role');}};
  const hintOf=async f=>{try{await f();return null;}catch(e){return e.hint||('msg: '+e.message);}};
  const cs=v=>v.requests.filter(e=>e.source==='cash_case');
  // FM inbox: two undecided cases (the pending settlement is not a cash_case row), amounts capped by the book (80, 120), kinds, cashier
  let v=await inbox(1);
  assert.deepEqual(cs(v).map(e=>[e.id,+e.amount,+e.difference,e.status,e.mine,e.by]),[[U(52),120,-120,'recorded',false,'مريم'],[U(51),80,-80,'recorded',false,'مازن']]);
  assert.deepEqual(cs(v)[0].kinds,['shortage_expense','shortage_employee']);assert.equal(cs(v)[0].rpc,'clinic_finance_case_decide');
  // (b) late flags + read-only late colleague handover, blind for the receiver
  assert.deepEqual(v.handovers.map(h=>[h.id,h.late]),[['t1',true],['t2',false]]);
  const lh=v.requests.filter(e=>e.source==='late_handover');assert.deepEqual(lh.map(e=>[e.id,+e.amount,e.readonly,e.to,e.from]),[[U(61),900,true,'مريم','مازن']]);
  assert.deepEqual([v.counts.requests,v.counts.total,v.counts.late_handovers],[3,5,2]);
  // the receiver (Mariam, made a finance reviewer for this check) sees no amount on her own incoming late handover, and her own case is «mine»
  await q("update public.admins set role='accountant' where id=$1",[U(4)]);v=await inbox(4);
  assert.equal(v.requests.find(e=>e.source==='late_handover').amount,null,'blind for the receiver');assert.equal(cs(v).find(e=>e.id===U(52)).mine,true);
  await assert.rejects(()=>decide(4,U(52),'center','مراجعة',null,U(7001)),/فرق ورديتك/);
  await q("update public.admins set role='reception' where id=$1",[U(4)]);
  // reception: nothing
  await assert.rejects(()=>decide(3,U(51),'center','مراجعة',null,U(7002)),/صلاحية/);
  // needs_review: nothing moves, the note comes back as last_note
  let r=await decide(1,U(51),'needs_review','محتاج نراجع الكاميرات');assert.equal(r.status,'recorded');
  assert.equal((await one("select status,settle_status from clinic_finance.cash_cases where id=$1",[U(51)])).status,'recorded');
  v=await inbox(1);assert.equal(cs(v).find(e=>e.id===U(51)).last_note,'محتاج نراجع الكاميرات');
  // bad choice / short note / surplus on an employee
  assert.equal(await hintOf(()=>decide(1,U(51),'x','ملاحظة',null,U(7003))),'case_choice');await assert.rejects(()=>decide(1,U(51),'center','ok',null,U(7003)),/3 حروف/);
  // center: recorded → reviewed → responsibility → decided → settle request shortage_expense, pending for the 2nd person
  r=await decide(1,U(52),'center','عجز بسيط على المركز',null,U(7004));assert.deepEqual([r.kind,r.settle_status],['shortage_expense','pending']);
  let c=await one("select * from clinic_finance.cash_cases where id=$1",[U(52)]);
  assert.deepEqual([c.status,c.responsibility,c.decision,c.settle_status,c.settle_kind,c.settle_by],['decided','no_employee_fault','no_employee_charge','pending','shortage_expense',U(1)]);
  assert.equal(await hintOf(()=>decide(1,U(52),'center','تاني مرة',null,U(7005))),'case_settled');
  // employee: on the shift's cashier by default
  r=await decide(1,U(51),'employee','العجز على الكاشير بعد التحقيق',null,U(7006));assert.equal(r.kind,'shortage_employee');
  c=await one("select * from clinic_finance.cash_cases where id=$1",[U(51)]);
  assert.deepEqual([c.status,c.responsibility,c.responsible_id,c.decision,c.settle_status,c.settle_kind],['decided','employee',U(3),'refer_management','pending','shortage_employee']);
  // both now wait as settlements (two-person) — no longer cash_case rows
  v=await inbox(1);assert.equal(cs(v).length,0);
  // a rejected settlement brings the case back
  await q("update clinic_finance.cash_cases set settle_status='rejected' where id=$1",[U(52)]);v=await inbox(1);assert.deepEqual(cs(v).map(e=>[e.id,e.status]),[[U(52),'decided']]);
  // surplus may not go on an employee
  await q(`insert into clinic_finance.cash_cases(id,shift_id,difference) values('${U(54)}','${U(33)}',40)`);
  assert.equal(await hintOf(()=>decide(1,U(54),'employee','زيادة',null,U(7007))),'case_choice');
  // grants
  assert.equal((await one("select has_function_privilege('authenticated','public.clinic_finance_case_decide(uuid,text,text,uuid,uuid)','execute') g")).g,true);
  assert.equal((await one("select has_function_privilege('authenticated','clinic_finance.review_inbox_before_cases()','execute') g")).g,false);
  // ---- the LIVE dry-run check block, unchanged, before the apply
  await q("select set_config('request.jwt.claim.sub','',false)");await db.exec(RB);
  const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n'));const out=res[res.length-1].rows;await db.exec('rollback');
  for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);
  assert.deepEqual(out.map(o=>o.step.slice(0,2)),['01','02','03','04','05','06'],JSON.stringify(out));
  // ---- exact rollback
  assert.deepEqual(await def(),before,'rollback restored the exact body and grants');
  await db.exec(M);await db.exec(RB);assert.deepEqual(await def(),before);
  console.log('PASS inbox cases + late handovers (P5 server): cash_case rows (settle amount, kinds, cashier, mine for the cashier), case_decide center / employee run the remaining real case steps and file the real settle request (two-person kept), needs_review stores the note only, refusals (choice / note / own shift / reception / already settled / surplus on employee), rejected settlement returns the case, late flag on transfers + read-only late colleague handovers (blind for the receiver), counts, live check block runs, exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
