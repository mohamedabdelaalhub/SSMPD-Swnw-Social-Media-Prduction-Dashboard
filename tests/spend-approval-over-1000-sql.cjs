// ci:fast
// 20261214230000 (owner 2026-12-14): a shift expense OVER the approval threshold (default 1000, super-admin setting) waits for «اعتماد صرف»
// by another person with the review right before anything is posted; ≤ threshold unchanged; the approval makes the SAME posting; the
// existing review RPC / inbox route it; a trigger refuses any other decision path; the float refuses above the threshold; exact rollback.
// Harness from intermediate-open-shift-expense-sql.cjs (real 20261120230000 + 20261126010000 + 20261213930000 bodies).
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
(async()=>{const db=new PGlite(),id=()=>randomUUID(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const U1=id(),A1=id(),U2=id(),A2=id(),U3=id(),A3=id(),U4=id(),A4=id(),U5=id(),A5=id(),RM=id(),RR=id(),RI=id(),S1=id(),SI=id(),SM=id();
 const mig=n=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(f=>f.startsWith(n)),'utf8');
 const tr=fs.readFileSync('supabase/migrations/20261018205000_accountant_chart_treasury.sql','utf8');
 const guard=tr.slice(tr.indexOf('create function clinic_finance.cash_line_guard()'),tr.indexOf('create trigger treasury_cash_line'));
 const code=(c,re)=>e=>{assert.equal(e.code,c,e.message);if(re)assert.match(e.message,re);return true;};
 try{await db.exec(`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema storage;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table admins(id uuid primary key,user_id uuid,name text,reviewer boolean default false,sup boolean default false);
  create function my_admin_id() returns uuid language sql stable security definer as $$select id from admins where user_id=auth.uid()$$;
  create function is_super() returns boolean language sql stable security definer as $$select coalesce((select sup from admins where id=my_admin_id()),false)$$;
  create table storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);
  create table storage.objects(id uuid default gen_random_uuid(),bucket_id text,name text);alter table storage.objects enable row level security;
  create function storage.foldername(n text) returns text[] language sql as $$select string_to_array(n,'/')$$;
  create function clinic_finance.allowed(a text) returns boolean language sql stable security definer as $$select my_admin_id() is not null and (a<>'review' or (select reviewer from admins where id=my_admin_id()))$$;
  create function clinic_finance.lock_day() returns void language sql as $$select$$;
  create table clinic_finance.audit(id bigserial,actor uuid,action text,entity_id uuid,detail jsonb);
  create table clinic_finance.account_config(code text primary key,active boolean default true,archived boolean default false,is_postable boolean default true);
  create table clinic_finance.cash_accounts(code text primary key);insert into clinic_finance.cash_accounts values('1111'),('1131'),('1132');
  create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select exists(select 1 from clinic_finance.cash_accounts where code=c)$$;
  create table clinic_finance.registers(id uuid primary key,name text,treasury_kind text,account_code text);
  create table clinic_finance.shifts(id uuid primary key,register_id uuid,cashier_id uuid,status text default 'open',opened_at timestamptz default now(),opening_book numeric default 0);
  create table clinic_finance.requests(id uuid primary key default gen_random_uuid(),kind text not null,shift_id uuid,payment_id uuid,invoice_id uuid,amount numeric(14,2) not null check(amount>0),reason text not null check(length(trim(reason)) between 3 and 1000),evidence text not null check(length(trim(evidence)) between 2 and 200),payload jsonb not null,created_by uuid not null,token uuid not null,created_at timestamptz not null default now(),status text not null default 'pending' check(status in ('pending','approved','rejected')),reviewed_by uuid,reviewed_at timestamptz,review_note text,unique(created_by,token));
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid);
  create table clinic_finance.lines(id uuid primary key default gen_random_uuid(),entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create function clinic_finance.register_direction(p_shift uuid,p_direction text) returns void language plpgsql as $$begin end$$;
  create function clinic_finance.post(p_source text,p_source_id uuid,p_description text,p_shift uuid,p_debit text,p_credit text,p_amount numeric) returns uuid language plpgsql security definer as $$declare v_id uuid;begin
   if p_shift is not null then
   if p_credit='1111' and p_source<>'deposit' and not (p_source='doctor_payment' and false) then perform clinic_finance.register_direction(p_shift,'pay');end if;end if;
   insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values(p_source,p_source_id,p_description,p_shift,my_admin_id()) returning id into v_id;
   insert into clinic_finance.lines(entry_id,account,debit,credit) values(v_id,p_debit,p_amount,0),(v_id,p_credit,0,p_amount);return v_id;end $$;
  create function clinic_finance.shift_cash(p uuid) returns numeric language sql stable as $$select s.opening_book+coalesce((select sum(l.debit-l.credit) from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.shift_id=s.id and clinic_finance.is_cash_account(l.account)),0) from clinic_finance.shifts s where s.id=p$$;
  -- the generic review (shape of review_request_base: an 'expense' request posts 5216 / 1111 with source 'expense')
  create function public.clinic_finance_review_request(p_id uuid,p_approve boolean,p_note text) returns uuid language plpgsql security definer as $$declare r clinic_finance.requests%rowtype;begin
   if not clinic_finance.allowed('review') then raise exception 'review only' using errcode='42501';end if;
   select * into r from clinic_finance.requests where id=p_id for update;if r.created_by=my_admin_id() then raise exception 'لا يمكن اعتماد أو رفض طلبك بنفسك';end if;
   if p_approve is null or length(trim(coalesce(p_note,'')))<3 then raise exception 'أدخل نتيجة المراجعة وسبب القرار';end if;
   if p_approve then perform clinic_finance.post(r.kind,r.id,r.reason,r.shift_id,'5216','1111',r.amount);end if;
   update clinic_finance.requests set status=case when p_approve then 'approved' else 'rejected' end,reviewed_by=my_admin_id(),reviewed_at=now(),review_note=trim(p_note) where id=r.id;return r.id;end $$;
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $$begin
   return jsonb_build_object('visible',true,'requests',coalesce((select jsonb_agg(jsonb_build_object('source','fin_request','id',q.id,'kind',q.kind,'amount',q.amount,'mine',q.created_by=my_admin_id()) order by q.created_at) from clinic_finance.requests q where q.status='pending' and clinic_finance.allowed('review')),'[]'::jsonb));end $$;
  -- the float spend / status shape around the two anchors of public.clinic_finance_drawer_float
  create function public.clinic_finance_drawer_float(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
  language plpgsql security definer set search_path = pg_catalog, public as $$
  declare f record; amt numeric; begin
    select 300::numeric as per_spend_max into f;
    if p_action = 'status' then
      return jsonb_build_object('shift', (select jsonb_build_object('shift_id', s.id, 'spent', clinic_finance.shift_expense_spent(s.id)) from clinic_finance.shifts s where s.cashier_id = public.my_admin_id() and s.status = 'open' limit 1));
    end if;
    amt := round(coalesce(nullif(p->>'amount', '')::numeric, 0), 2);
    if amt > f.per_spend_max then raise exception 'المبلغ أكبر من حد الصرف من العهدة (% جنيه) — اطلبه من الحسابات', f.per_spend_max using hint = 'over_max'; end if;
    return jsonb_build_object('amount', amt);
  end $$;`);
  await db.exec(guard+';create trigger treasury_cash_line before insert on clinic_finance.lines for each row execute function clinic_finance.cash_line_guard();');
  await q("insert into admins(id,user_id,name,reviewer,sup) values($1,$2,'كاشير',false,false),($3,$4,'المدير المالي',true,false),($5,$6,'مريم',false,false),($7,$8,'المالك',true,true),($9,$10,'استقبال',false,false)",[A1,U1,A2,U2,A3,U3,A4,U4,A5,U5]);
  await q("insert into clinic_finance.registers values($1,'الخزينة الرئيسية','main','1111'),($2,'خزينة الاستقبال','collection','1131'),($3,'خزينة مريم','collection','1132')",[RM,RR,RI]);
  await q("alter table clinic_finance.shifts add column is_main boolean not null default false");
  await q("insert into clinic_finance.shifts(id,register_id,cashier_id,opening_book) values($1,$2,$3,0),($4,$5,$6,0)",[S1,RR,A1,SI,RI,A3]);
  const as=u=>db.exec(`select set_config('request.jwt.claim.sub','${u}',false)`);
  await db.exec(mig('20261120230000_'));await db.exec(mig('20261126010000'));
  await db.exec(`create table clinic_finance.intermediate_registers(register_id uuid primary key, active boolean not null default true);
   create function clinic_finance.intermediate_register_of(p_shift uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
    select s.register_id from clinic_finance.shifts s join clinic_finance.intermediate_registers i on i.register_id = s.register_id and i.active where s.id = p_shift and not s.is_main $$;`);
  await q("insert into clinic_finance.intermediate_registers values($1,true)",[RI]);
  await db.exec(mig('20261213930000'));
  // the cashier drawer today: per-spend 2000 (owner context), allowance 5000; 5000 cash on both shifts
  await q("update clinic_finance.registers set shift_expense_allowance=5000, shift_expense_max=2000 where id=$1",[RR]);
  await as(U1);await q("select clinic_finance.post('payment',gen_random_uuid(),'تحصيل',$1,'1111','4110',20000)",[S1]);
  await as(U3);await q("select clinic_finance.post('payment',gen_random_uuid(),'استلام',$1,'1111','4110',5000)",[SI]);
  const def=s=>one(`select pg_get_functiondef('${s}'::regprocedure) d`).then(x=>x.d);
  const SIGS=['public.clinic_finance_shift_expense(text,jsonb)','public.clinic_finance_drawer_float(text,jsonb,uuid)','public.clinic_finance_review_request(uuid,boolean,text)','public.clinic_review_inbox()'];
  const before={};for(const s of SIGS)before[s]=await def(s);
  const call=(a,p)=>one("select clinic_finance_shift_expense($1,$2) r",[a,p]).then(x=>x.r);
  const sa=(a,p)=>one("select clinic_finance_spend_approval($1,$2) r",[a,p]).then(x=>x.r);
  const gen=(i,ok,n)=>one("select clinic_finance_review_request($1,$2,$3) r",[i,ok,n]).then(x=>x.r);
  const recR=U1+'/d.jpg',recI=U3+'/m.jpg';await q("insert into storage.objects(bucket_id,name) values('shift-expense-receipts',$1),('shift-expense-receipts',$2)",[recR,recI]);
  const spendR=x=>call('spend',{shift_id:S1,item:'hospitality',amount:'100',reason:'ضيافة للمرضى',receipt_path:recR,token:randomUUID(),...x});
  const spendI=x=>call('spend',{shift_id:SI,item:'cleaning',amount:'100',reason:'مصروف خزينة مريم',receipt_path:recI,token:randomUUID(),...x});
  const entries=rid=>q("select e.source,e.description,e.shift_id,e.created_by,l.account,l.debit,l.credit from clinic_finance.entries e join clinic_finance.lines l on l.entry_id=e.id where e.source_id=$1 order by l.debit desc",[rid]).then(r=>r.rows);
  // before: 1500 leaves the drawer at once (no approval)
  await as(U1);let r0=await spendR({amount:'1500'});assert.equal((await entries(r0.id)).length,2,'before: posted at once');

  // the migration body == the live dry-run body; re-apply refused
  const MIG=mig('20261214230000');
  {const L=fs.readFileSync('tests/spend-approval-over-1000-live-rollback.sql','utf8');const lb=L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0];
   assert.equal(lb,MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');assert.match(L,/\nrollback;\s*$/);}
  await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  const thr=+(await one("select clinic_finance.spend_approval_threshold() t")).t;assert.equal(thr,1000,'default threshold 1000');

  // ≤ threshold: unchanged (posted at once, auto-approved, post-review pending)
  await as(U1);let st=await call('status',{});assert.equal(+st.approval_threshold,thr);assert.equal(+st.pending_total,0);
  const cash0=+(await one("select clinic_finance.shift_cash($1) c",[S1])).c;
  const d1=await spendR({amount:String(thr)});const e1=await entries(d1.id);
  assert.equal(e1.length,2);assert.equal(e1[0].source,'shift_expense');assert.equal(d1.pending,undefined);
  assert.equal((await one("select status,post_review from clinic_finance.requests where id=$1",[d1.id])).status,'approved');
  // > threshold: saved pending, nothing posted, cash untouched
  const tok=randomUUID();const p1=await spendR({amount:String(thr+0.01),token:tok});assert.equal(p1.pending,true);assert.equal(+p1.threshold,thr);
  assert.equal((await entries(p1.id)).length,0,'nothing posted before approval');
  assert.equal(+(await one("select clinic_finance.shift_cash($1) c",[S1])).c,cash0-thr,'cash untouched by the pending spend');
  let rq=await one("select * from clinic_finance.requests where id=$1",[p1.id]);assert.equal(rq.status,'pending');assert.equal(rq.post_review,null);assert.equal(rq.reviewed_at,null);
  assert.equal((await spendR({amount:String(thr+0.01),token:tok})).pending,true,'duplicate token says pending');
  st=await call('status',{});assert.equal(+st.pending_total,thr+0.01);assert.equal(st.expenses.find(x=>x.id===p1.id).status,'pending');
  // pending is reserved in the allowance (5000 − 1500 − 1000 − 1000.01 = 1499.99)
  const p2=await spendR({amount:'1400'});assert.equal(p2.pending,true);
  await assert.rejects(()=>spendR({amount:'200'}),/الباقي من مصروفات الوردية \(99\.99/);
  await q("update clinic_finance.registers set shift_expense_allowance=20000 where id=$1",[RR]);
  // maker ≠ checker; review right only; post-review not on a pending row
  await assert.rejects(()=>sa('approve',{id:p1.id}),code('42501',/للمدير المالي أو الإدارة/));
  await q("update admins set reviewer=true where id=$1",[A1]);await assert.rejects(()=>sa('approve',{id:p1.id}),code('42501',/طلبته بنفسك/));
  await assert.rejects(()=>gen(p1.id,true,'موافق تمام'),code('42501',/طلبته بنفسك/));await q("update admins set reviewer=false where id=$1",[A1]);
  await as(U5);await assert.rejects(()=>sa('approve',{id:p1.id}),code('42501'));
  await as(U2);await assert.rejects(()=>call('review',{id:p1.id,ok:true}),/لسه مستني اعتماد الصرف/);
  // the inbox tags it for reviewers only
  let ib=await one("select clinic_review_inbox() r").then(x=>x.r);let it=ib.requests.find(x=>x.id===p1.id);
  assert.equal(it.spend_approval,true);assert.equal(it.register,'خزينة الاستقبال');assert.equal(it.cashier,'كاشير');assert.equal(it.receipt,recR);assert.equal(+it.threshold,thr);
  await as(U5);assert.equal((await one("select clinic_review_inbox() r")).r.requests.length,0);
  // FM approves → the SAME posting shape as the direct spend, on the cashier's shift; post-review ok
  await as(U2);const ap=await sa('approve',{id:p1.id});assert.equal(ap.status,'approved');
  const e2=await entries(p1.id);assert.equal(e2.length,2);
  assert.deepEqual(e2.map(x=>[x.source,x.account,+x.debit,+x.credit,x.shift_id]),e1.map(x=>[x.source,x.account,+x.debit?thr+0.01:0,+x.credit?thr+0.01:0,x.shift_id]),'same accounts / source / shift as a direct spend');
  assert.equal(e2[0].description,e1[0].description);assert.equal(e2[0].created_by,A2);
  rq=await one("select * from clinic_finance.requests where id=$1",[p1.id]);assert.equal(rq.reviewed_by,A2);assert.equal(rq.post_review,'ok');assert.equal(rq.post_reviewed_by,A2);
  assert.equal(+(await one("select clinic_finance.shift_cash($1) c",[S1])).c,cash0-thr-(thr+0.01));
  assert.equal((await sa('approve',{id:p1.id})).duplicate,true);await as(U4);await assert.rejects(()=>sa('reject',{id:p1.id,note:'متأخر'}),/سبق اتخاذ قرار/);
  // the EXISTING review RPC (inbox / requests list «اعتماد») routes a pending spend here — never the generic 5216 posting
  await as(U4);assert.equal(await gen(p2.id,true,'موافق — الإيصال واضح'),p2.id);
  assert.deepEqual((await entries(p2.id)).map(x=>x.source),['shift_expense','shift_expense']);
  assert.equal((await one("select count(*)::int n from clinic_finance.entries where source='expense'")).n,0);
  // any other request still goes to the unchanged body
  const other=(await one("insert into clinic_finance.requests(kind,shift_id,amount,reason,evidence,payload,created_by,token) values('expense',null,50,'طلب عادي','ref','{}',$1,gen_random_uuid()) returning id",[A1])).id;
  await gen(other,true,'موافق عادي');assert.equal((await entries(other))[0].source,'expense');
  // reject (reason required) / cancel (own only); nothing posted
  await as(U1);const p3=await spendR({amount:'1100'});const p4=await spendR({amount:'1050'});
  await as(U2);await assert.rejects(()=>sa('reject',{id:p3.id}),/اكتب سبب الرفض/);await assert.rejects(()=>gen(p3.id,false,'لا'),/اكتب سبب الرفض/);
  await gen(p3.id,false,'الإيصال مش واضح');rq=await one("select * from clinic_finance.requests where id=$1",[p3.id]);assert.equal(rq.status,'rejected');assert.equal(rq.review_note,'الإيصال مش واضح');
  assert.equal((await entries(p3.id)).length,0);
  await assert.rejects(()=>sa('cancel',{id:p4.id}),code('42501',/لصاحبه/));
  await as(U1);assert.equal((await sa('cancel',{id:p4.id})).status,'cancelled');assert.match((await one("select review_note from clinic_finance.requests where id=$1",[p4.id])).review_note,/ألغاه صاحب الطلب/);
  await assert.rejects(()=>sa('cancel',{id:p4.id}),/اتاخد فيه قرار/);
  // no other path decides a pending spend (the trigger)
  const p5=await spendR({amount:'1001'});await db.exec("select set_config('request.jwt.claim.sub','',false)");
  await assert.rejects(()=>q("update clinic_finance.requests set status='approved' where id=$1",[p5.id]),code('42501',/اعتماد الصرف/));
  await q("update clinic_finance.requests set review_note='ملاحظة' where id=$1",[p5.id]);   // other columns untouched by the guard
  // re-checks at approval: the shift's cash (a big hand-over meanwhile) and a closed shift
  await as(U1);await q("select clinic_finance.post('treasury_transfer_out',gen_random_uuid(),'تسليم',$1,'1119','1111',$2)",[S1,+(await one("select clinic_finance.shift_cash($1) c",[S1])).c-500]);
  await as(U2);await assert.rejects(()=>sa('approve',{id:p5.id}),/النقدية اللي في الوردية \(500/);
  await q("update clinic_finance.shifts set status='closed' where id=$1",[S1]);await assert.rejects(()=>sa('approve',{id:p5.id}),/الوردية اتقفلت/);
  await q("update clinic_finance.shifts set status='open' where id=$1",[S1]);await as(U1);await sa('cancel',{id:p5.id});
  // the intermediate register (no max, no allowance) also waits above the threshold, then posts on approval
  await as(U3);const i1=await spendI({amount:'2500'});assert.equal(i1.pending,true);assert.equal((await entries(i1.id)).length,0);
  const i0=await spendI({amount:'900'});assert.equal((await entries(i0.id)).length,2,'≤ threshold still direct on the intermediate register');
  await as(U2);await sa('approve',{id:i1.id});assert.deepEqual((await entries(i1.id)).map(x=>[x.account,+x.debit,+x.credit]),[['5216',2500,0],['1132',0,2500]]);
  // list for finance: status / decision note / threshold; only the super admin may change the threshold
  let ls=await call('list',{});assert.equal(+ls.approval_threshold,thr);assert.equal(ls.can_set_threshold,false);
  assert.equal(ls.expenses.find(x=>x.id===p3.id).status,'rejected');assert.equal(ls.expenses.find(x=>x.id===p3.id).decision_note,'الإيصال مش واضح');
  await assert.rejects(()=>sa('set_threshold',{threshold:1500}),code('42501',/السوبر أدمن/));
  await as(U4);assert.equal((await call('list',{})).can_set_threshold,true);await assert.rejects(()=>sa('set_threshold',{threshold:0}),/أكبر من صفر/);
  assert.equal(+(await sa('set_threshold',{threshold:1500})).threshold,1500);assert.equal(+(await sa('settings',{})).threshold,1500);
  await as(U3);assert.equal((await spendI({amount:'1200'})).pending,undefined,'the setting moves the line');
  await as(U4);await sa('set_threshold',{threshold:1000});
  // the float: above the threshold refused, below it unchanged (its own 300 max); status carries the threshold
  await as(U1);await assert.rejects(()=>one("select clinic_finance_drawer_float('spend',$1,gen_random_uuid())",[{amount:1500}]),/محتاج اعتماد صرف/);
  await assert.rejects(()=>one("select clinic_finance_drawer_float('spend',$1,gen_random_uuid())",[{amount:400}]),/حد الصرف من العهدة \(300/);
  assert.equal(+(await one("select clinic_finance_drawer_float('status','{}'::jsonb) r")).r.shift.approval_threshold,1000);
  // rollback: refused while a spend waits; then the exact bodies come back and every new object is gone
  await as(U1);await q("select clinic_finance.post('payment',gen_random_uuid(),'تحصيل',$1,'1111','4110',5000)",[S1]);const p6=await spendR({amount:'1300'});await db.exec("select set_config('request.jwt.claim.sub','',false)");
  const RB=fs.readFileSync('supabase/rollbacks/20261214230000_spend_approval_over_1000.rollback.sql','utf8');
  await assert.rejects(()=>db.exec(RB),/لسه مستنية/);await db.exec('rollback');
  await as(U1);await sa('cancel',{id:p6.id});await db.exec("select set_config('request.jwt.claim.sub','',false)");
  await db.exec(RB);
  for(const s of SIGS)assert.equal(await def(s),before[s],'exact body back: '+s);
  for(const o of ['clinic_finance.spend_approval_settings','clinic_finance.spend_approval_saved_defs'])assert.equal((await one("select to_regclass($1) r",[o])).r,null);
  for(const f of ['public.clinic_finance_spend_approval(text,jsonb)','clinic_finance.spend_approval_threshold()','clinic_finance.shift_expense_pending(uuid)','clinic_finance.spend_approval_guard()','clinic_finance.review_request_before_spend_approval(uuid,boolean,text)','clinic_finance.review_inbox_before_spend_approval()'])
   assert.equal((await one("select to_regprocedure($1) r",[f])).r,null,f);
  assert.equal((await one("select count(*)::int n from pg_trigger where tgname='zz_spend_approval_guard'")).n,0);
  await db.exec(MIG);   // and it applies again cleanly
  console.log('PASS spend approval over 1000: ≤1000 unchanged, >1000 pending (nothing posted, allowance reserved), maker≠checker + review right, same posting on approval, existing review RPC + inbox routed, reject/cancel, guard trigger, re-checks, intermediate, super-admin threshold, float cap, exact rollback');
 }finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
