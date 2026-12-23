// ci:fast
// 20261223235000 — a decided cash case never asks for a decision again (owner 2026-12-23). PGlite over the REAL bodies of the case steps, the
// settlement (+ cap), case_decide and the inbox part (20261218290000, renamed as on live by 20261218440000); the accounts home and «مين لسه
// عنده فلوس» are stand-ins carrying the live lines, and the anchors are checked on their real texts. The live dry-run file runs here too.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const R=f=>fs.readFileSync(f,'utf8'),mg=n=>R('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)));
const M=mg('20261223235000'),RB=R('supabase/rollbacks/20261223235000_cash_case_decided_stays.rollback.sql'),L=R('tests/cash-case-decided-live-rollback.sql');
const body=t=>t.split('\nbegin;\n')[1].split('\ncommit;')[0],n=(t,a)=>t.split(a).length-1;
assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],body(M),'live dry-run body == migration body');
assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],body(RB),'live rollback block == rollback file');
// the two counters: the anchors sit exactly once in the live accounts home and in the who-holds body
const OV=R('tests/fixtures/finance-home-tiles-overview-live.sql'),MH=mg('20261223180000');
assert.equal(n(OV,"from clinic_finance.cash_cases cc where cc.status <> 'decided' and"),1);assert.equal(n(OV,"'فروق جرد لسه ماتقفلش قرارها'"),1);
assert.equal(n(MH,"where k.status <> 'decided' and clinic_finance.branch_visible(s.branch_id)"),1);
const STEP=mg('20261017004849').split('\n'),s0=STEP.findIndex(l=>l.startsWith('create or replace function public.clinic_finance_case_step('));
const stepFn=STEP.slice(s0,STEP.findIndex((l,i)=>i>s0&&/end \$\$;\s*$/.test(l))+1).join('\n');
const SET=mg('20261124190000'),settleFn=SET.slice(SET.indexOf('create function public.clinic_finance_case_settle('),SET.indexOf('revoke all on function public.clinic_finance_case_settle'));
// the real access rule: a financial manager / accountant needs the accounting permission row
const PERM=R('supabase/migrations/202610130002_financial_roles_permissions.sql'),CASH=R('supabase/migrations/20261017003349_clinic_cash_control.sql');
const fnOf=(s,a,z)=>{const i=s.indexOf('create or replace function '+a),j=s.indexOf(z,i);assert.ok(i>=0&&j>i,a);return s.slice(i,j);};
const ACCESS=fnOf(PERM,'public.is_controlled_finance()','revoke all')+fnOf(CASH,'clinic_finance.allowed(','create or replace function clinic_finance.lock_day');
const U=k=>'00000000-0000-0000-0000-'+String(k).padStart(12,'0'),BR='00000000-0000-4000-8000-000000000002';
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 try{
  await db.exec(`create role authenticated;create role anon;create role service_role;create schema auth;create schema clinic_finance;create schema ro_inner;
   create table auth.users(id uuid primary key,aud text,role text,email text,created_at timestamptz,updated_at timestamptz);
   create table public.admins(id uuid primary key default gen_random_uuid(),user_id uuid,email text,name text,role text,active boolean default true,created_at timestamptz default now());
   insert into public.admins(id,user_id,name,role) values('${U(1)}','${U(901)}','المدير المالي','financial_manager'),('${U(2)}','${U(902)}','المحاسب','accountant'),('${U(3)}','${U(903)}','كاشير أ','reception'),('${U(4)}','${U(904)}','مدير مالي ٢','financial_manager');
   create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
   create function public.has_role(p text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=p)$$;
   create table public.admin_module_permissions(admin_id uuid,module_key text,can_view boolean,can_create boolean,can_update boolean,can_delete boolean,primary key(admin_id,module_key));
   insert into public.admin_module_permissions select id,'accounting',true,true,true,false from public.admins where role in ('financial_manager','accountant');
   ${ACCESS}
   create function clinic_finance.lock_day() returns void language sql as $$select$$;
   create function clinic_finance.branch_visible(p uuid) returns boolean language sql stable as $$select true$$;create function clinic_finance.in_branches(p uuid,bv uuid[]) returns boolean language sql stable as $$select true$$;
   create table clinic_finance.audit(id bigint generated always as identity primary key,actor uuid not null,action text not null,entity_id uuid,detail jsonb not null default '{}',created_at timestamptz not null default clock_timestamp());
   create table clinic_finance.journal_operations(actor uuid,token uuid,action text,payload jsonb,result jsonb,created_at timestamptz,primary key(actor,token));
   create table clinic_finance.registers(id uuid primary key,name text,treasury_kind text default 'collection',account_code text,assigned_to uuid,branch_id uuid not null default '${BR}');
   create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,token uuid,status text,ended_at timestamptz,closed_at timestamptz,opened_at timestamptz default now(),counted numeric,branch_id uuid not null default '${BR}');
   create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid,branch_id uuid not null default '${BR}');
   create table clinic_finance.lines(entry_id uuid,account text,debit numeric default 0,credit numeric default 0,branch_id uuid not null default '${BR}');
   create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select c='1111'$$;
   create function clinic_finance.treasury_balance(r uuid) returns numeric language sql stable as $$select 0::numeric$$;
   create table clinic_finance.cash_cases(id uuid primary key default gen_random_uuid(),shift_id uuid not null unique,difference numeric(14,2) not null,status text not null default 'recorded',review_note text,
     responsibility text,responsible_id uuid,responsibility_note text,decision text,decision_note text,updated_by uuid,updated_at timestamptz not null default now(),
     settle_status text,settle_kind text,settle_note text,settle_by uuid,settle_at timestamptz,settle_reviewed_by uuid,settle_reviewed_at timestamptz,settle_review_note text,settle_entry_id uuid,
     original_difference numeric(14,2),carried_duplicate boolean not null default false);
   create table clinic_finance.peer_handovers(id uuid primary key default gen_random_uuid(),from_shift uuid,to_shift uuid,amount numeric,end_of_shift boolean default false,status text default 'pending',created_by uuid,created_at timestamptz default now());
   create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
     if not clinic_finance.allowed('view') then return jsonb_build_object('visible',false,'requests','[]'::jsonb,'counts',jsonb_build_object('total',0));end if;
     return jsonb_build_object('visible',true,'requests','[]'::jsonb,'handovers','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0));end$$;
   create function ro_inner.clinic_finance_overview() returns jsonb language plpgsql stable security definer as $$declare n int;amt numeric;bv uuid[];v_needs jsonb:='[]'::jsonb;begin
    select count(*), coalesce(sum(abs(difference)), 0) into n, amt from clinic_finance.cash_cases cc where cc.status <> 'decided' and clinic_finance.in_branches((select x.branch_id from clinic_finance.shifts x where x.id = cc.shift_id), bv);
    if n > 0 then
      v_needs := v_needs || jsonb_build_object('kind', 'cash_cases', 'section', 'cases', 'count', n, 'amount', round(amt, 2),
        'label', 'فروق خزينة مفتوحة', 'detail', 'فروق جرد لسه ماتقفلش قرارها');
    end if;return jsonb_build_object('needs',v_needs);end$$;
   create function public.clinic_finance_overview() returns jsonb language sql stable security definer as $$select ro_inner.clinic_finance_overview()$$;
   create function public.clinic_finance_money_holders(p_action text,p jsonb default '{}') returns jsonb language plpgsql security definer as $$begin
    return jsonb_build_object(
      'differences', (select count(*) from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id = k.shift_id where k.status <> 'decided' and clinic_finance.branch_visible(s.branch_id)));end$$;`);
  await db.exec(stepFn);await db.exec(settleFn);await db.exec(mg('20261125050000'));await db.exec(mg('20261218290000'));
  await db.exec(`alter function public.clinic_review_inbox() rename to review_inbox_before_switch;alter function public.review_inbox_before_switch() set schema clinic_finance;
   create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$declare v jsonb:=clinic_finance.review_inbox_before_switch();begin return v;end$$;`);
  // drawer A: +300 decided (levelled the next day), then +1, +125 decided, all level again; today a new +200. Drawer B: a decided one still off.
  let k=0;const shift=async(reg,day,net,who=3,counted=0)=>{const id=U(3000+ ++k),e=U(4000+k);await q('insert into clinic_finance.shifts(id,register_id,cashier_id,status,opened_at,closed_at,counted) values($1,$2,$3,$4,$5::timestamptz,$5::timestamptz+interval \'8 hours\',$6)',[id,reg,U(who),'reviewed','2026-11-'+String(day).padStart(2,'0')+' 08:00+02',counted]);
    await q("insert into clinic_finance.entries(id,source,shift_id,created_by) values($1,'x',$2,$3)",[e,id,U(1)]);await q("insert into clinic_finance.lines(entry_id,account,debit,credit) values($1,'1111',$2,$3)",[e,Math.max(net,0),Math.max(-net,0)]);return id;};
  const kase=async(sh,diff,o={})=>(await one('insert into clinic_finance.cash_cases(shift_id,difference,status,responsibility,responsible_id,decision,decision_note,settle_status,settle_review_note) values($1,$2,$3,$4,$5,$6,$7,$8,$9) returning id',[sh,diff,o.decision?'decided':'recorded',o.resp||(o.decision?'process_error':null),o.person||null,o.decision||null,o.note||null,o.settle||null,o.why||null])).id;
  for(const i of [11,12,13,14,15])await q("insert into clinic_finance.registers(id,name) values($1,$2)",[U(i),'خزنة '+i]);
  const A=U(11),B=U(12),C=U(13),D=U(14),E=U(15);
  const a1=await kase(await shift(A,1,-300),300,{decision:'no_employee_charge',note:'مشكلة تسجيل'});await shift(A,2,300);
  const a2=await kase(await shift(A,3,-125),125,{decision:'correct_records',note:'خطأ في التسجيل'});await shift(A,4,500,3,375); // money left in the drawer: says nothing
  await shift(A,5,-375);const aN=await kase(await shift(A,20,-200),200);
  const b1=await kase(await shift(B,6,-90),90,{decision:'no_employee_charge',note:'زيادة من غير مسؤول'});
  const c1=await kase(await shift(C,6,-60),60,{decision:'correct_records',note:'اتسجّل التسليم قبل التحصيل'});
  const d1=await kase(await shift(D,6,80),-80,{decision:'refer_management',resp:'employee',person:U(3),note:'عجز مؤكد',settle:'rejected',why:'الإيصال ناقص'});await shift(D,7,40);
  const e1=await kase(await shift(E,6,50),-50,{decision:'further_investigation',note:'محتاج كاميرات'});
  const snap=async()=>JSON.stringify((await q(`select p.oid::regprocedure::text s,md5(pg_get_functiondef(p.oid)) m,coalesce(p.proacl::text,'') a from pg_proc p join pg_namespace x on x.oid=p.pronamespace where x.nspname in ('public','clinic_finance','ro_inner') order by 1`)).rows);
  const call=async(who,sql,p=[])=>{await q("select set_config('request.jwt.claim.sub',$1,false)",[U(900+who)]);await db.exec('set role authenticated');try{return (await one(sql,p)).v;}finally{await db.exec('reset role');}};
  const inbox=w=>call(w,'select public.clinic_review_inbox() v'),cs=v=>v.requests.filter(r=>r.source==='cash_case');
  const num=async()=>[(await call(1,'select public.clinic_finance_overview() v')).needs.find(x=>x.kind==='cash_cases')?.count||0,(await call(1,"select public.clinic_finance_money_holders('list') v")).differences];
  // the bug: decided cases (levelled ones and «طلب تصحيح السجلات» included) come back; the counters say 1
  assert.deepEqual(cs(await inbox(1)).map(r=>r.id).sort(),[a1,a2,aN,b1,c1,d1,e1].sort());assert.deepEqual(await num(),[1,1]);
  const s1=await snap();await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');await db.exec(RB);assert.equal(await snap(),s1,'exact rollback');await db.exec(M);
  // now: the new one asks for a decision; the decided ones that are still off say «settle» with their decision; the rest are gone
  let v=await inbox(1),by=Object.fromEntries(cs(v).map(r=>[r.id,r]));
  assert.deepEqual(Object.fromEntries(Object.entries(by).map(([i,r])=>[i,[r.todo,r.action,+r.amount]])),{[aN]:['decide','decide',200],[b1]:['settle','settle',90],[d1]:['settle','settle',80],[e1]:['settle','settle',50]});
  assert.deepEqual([by[b1].decision,by[b1].decision_note,by[d1].settle_review_note],['no_employee_charge','زيادة من غير مسؤول','الإيصال ناقص']);
  assert.deepEqual([by[b1].kinds,by[d1].kinds,by[e1].kinds],[['surplus_income'],['shortage_expense','shortage_employee'],['shortage_expense']]);
  assert.equal(v.counts.requests,4);assert.deepEqual(await num(),[4,4],'list = both counters');
  // the amount: an older case cannot use up the new one (screen list and settlement request)
  const amt=async i=>+(await one('select clinic_finance.case_settle_amount($1) v',[i])).v;assert.deepEqual([await amt(a1),await amt(a2),await amt(aN),await amt(c1)],[0,0,200,60]);
  const settle=(w,a,p,t)=>call(w,'select public.clinic_finance_case_settle($1,$2,$3) v',[a,p,t]),decide=(w,i,c,nt,t)=>call(w,'select public.clinic_finance_case_decide($1,$2,$3,null,$4) v',[i,c,nt,t]),reopen=(w,i,nt)=>call(w,'select public.clinic_finance_case_reopen($1,$2) v',[i,nt]);
  await assert.rejects(()=>settle(2,'request',{id:a1,kind:'surplus_income',note:'تسوية قديمة'},U(7001)),/متظبطة بالفعل/);
  // correct_records = finished: decide (any choice) and settle refuse with the earlier note
  for(const c of ['center','needs_review'])await assert.rejects(()=>decide(1,c1,c,'قرار تاني',U(7002)),e=>/اتسجّل التسليم قبل التحصيل/.test(e.message)&&e.hint==='case_settled');
  await assert.rejects(()=>settle(2,'request',{id:c1,kind:'surplus_income',note:'تسوية'},U(7003)),/اتسجّل التسليم قبل التحصيل/);
  // reopening: a separate act — not reception, not the cashier himself, reason needed, not an undecided case
  await assert.rejects(()=>reopen(3,c1,'لازم يتفتح'),/صلاحية/);await assert.rejects(()=>reopen(1,c1,'x'),/3 حروف/);await assert.rejects(()=>reopen(1,aN,'لازم يتفتح'),/لسه ما اتقررش/);
  await q("update public.admins set role='super_admin' where id=$1",[U(3)]);await assert.rejects(()=>reopen(3,c1,'لازم يتفتح'),/فرق ورديتك/);await q("update public.admins set role='reception' where id=$1",[U(3)]);
  assert.equal((await reopen(1,c1,'ظهر مستند جديد')).status,'reviewed');
  const au=await one("select detail from clinic_finance.audit where action='cash_case_reopen'");assert.deepEqual([au.detail.note,au.detail.before.decision,au.detail.before.decision_note],['ظهر مستند جديد','correct_records','اتسجّل التسليم قبل التحصيل']);
  by=Object.fromEntries(cs(await inbox(1)).map(r=>[r.id,r]));assert.deepEqual([by[c1].todo,by[c1].last_note],['decide','ظهر مستند جديد']);
  // «اطلب التسوية» on a decided case: the request goes to the second person, the decision stays; then it leaves the list
  assert.equal((await decide(1,b1,'center','قيد الزيادة',U(7004))).settle_status,'pending');
  assert.deepEqual(await one('select decision_note,settle_status,settle_kind from clinic_finance.cash_cases where id=$1',[b1]),{decision_note:'زيادة من غير مسؤول',settle_status:'pending',settle_kind:'surplus_income'});
  assert.ok(!cs(await inbox(1)).some(r=>r.id===b1));await assert.rejects(()=>reopen(1,b1,'لازم يتفتح'),/عليه تسوية/);
  assert.equal((await settle(4,'review',{id:b1,approve:true,note:'موافق'},U(7005))).settle_status,'approved');assert.equal(await amt(b1),0);
  // deciding a new one still works end to end, and a decision of «طلب تصحيح السجلات» through the steps closes it
  await call(1,"select public.clinic_finance_case_step($1,'review','راجعت') v",[aN]);await call(1,"select public.clinic_finance_case_step($1,'responsibility','خطأ','process_error') v",[aN]);
  await call(1,"select public.clinic_finance_case_step($1,'decision','اتصلّح في السجلات',null,null,'correct_records') v",[aN]);
  assert.ok(!cs(await inbox(1)).some(r=>r.id===aN));
  // a carried duplicate is never listed nor reopened
  await q('update clinic_finance.cash_cases set carried_duplicate=true where id=$1',[e1]);assert.ok(!cs(await inbox(1)).some(r=>r.id===e1));await assert.rejects(()=>reopen(1,e1,'لازم يتفتح'),/مكرر/);
  const last=cs(await inbox(1)).length;assert.deepEqual(await num(),[last,last]);
  for(const f of ['clinic_finance.case_todo(uuid)','clinic_finance.case_settle_left(uuid)','clinic_finance.case_settle_amount(uuid)','clinic_finance.case_settle_amount_before_left(uuid)'])assert.equal((await one("select has_function_privilege('authenticated',$1,'execute') g",[f])).g,false,f);
  // the live dry-run file, as sent
  await q("select set_config('request.jwt.claim.sub','',false)");await db.exec(RB);assert.equal(await snap(),s1,'exact rollback after use');
  const res=await db.exec(L.replace(/\nrollback;\s*$/,'\n')),out=res[res.length-1].rows;await db.exec('rollback');for(const o of out)assert.equal(o.ok,true,o.step+' — '+o.detail);assert.equal(out.length,13);
  // the first live run stopped on an actor without the permission row: now it prints the rows before it and says where it stopped
  {const cut=L.replace(/\n  insert into public\.admin_module_permissions[^\n]*/,'').replace(/\nrollback;\s*$/,'\n');assert.notEqual(cut.length,L.length);const r=(await db.exec(cut)).pop().rows;await db.exec('rollback');assert.ok(r.some(o=>o.ok===false)&&r.some(o=>o.ok&&/^06 /.test(o.step)),'rows before a failure still print');}
  console.log('PASS decided cash cases stay decided: one rule for the list and both counters; correct_records finished (decide / settle refused with the earlier note); decided-but-off shown as settle; an old levelled case no longer revived by a new one; reopen is separate, audited; live file runs; exact rollback');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
