// ci:fast
// «مشي من غير كشف — رجّع فلوسه» (20261218473000, PGlite, real roles through request.jwt claims): the REAL migration and rollback over
// stand-ins of the live pieces — the REAL cash_line_guard (20261018205000 + the refund-settlement door, as live), the REAL
// clinic_reception_message_claim (20261103), the REAL credit_free (20261204090000), a clinic_reception.post that does what event_post
// does (journal + unique source, finance entry 'reception_'||source on the finance shift, cash check), and a review-inbox base.
//   - within the bounds: 300 cash at arrival → Dr 2150 / Cr 1111 on the cashier's own shift (drawer −300, credit 0), receipts kept,
//     visit closed, the not-executed order cancelled, appointment no_show, «تم رد مبلغ» queued and claimable, audit; replay; a 2nd refused;
//   - refusals with hints: other cashier, executed service, kept «تنفيذ» call, invoice, card receipt, pending hold, nothing paid, no shift,
//     reason missing / «other» without text;
//   - threshold: the 3rd return in a shift and a single 1,200 → needs_approval, nothing posted, visit open; maker ≠ checker, accountant
//     cannot approve, reject needs a note; FM approves → the same posting on the cashier's shift + close; approve after the shift closed
//     is refused;
//   - the guard: a drawer credit with source 'reception_arrival_void' outside a void being posted is refused;
//   - inbox: done-not-reviewed + waiting rows for finance, nothing for reception; «راجعت» by the accountant, never by the cashier;
//     the per-cashier read;
//   - apply twice refused; rollback refused while returns exist, exact (every saved body / constraint back) once none, re-apply works.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID}=require('crypto');
const MIG=fs.readFileSync('supabase/migrations/20261218473000_arrival_void.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261218473000_arrival_void.rollback.sql','utf8');
{const L=fs.readFileSync('tests/arrival-void-live-rollback.sql','utf8');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('-- >>> body (copied verbatim into tests/arrival-void-live-rollback.sql) >>>\n')[1].split('\n-- <<< body <<<')[0],'live dry-run body == migration body');
 assert.equal(L.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],RB.split('-- >>> rollback >>>\n')[1].split('\n-- <<< rollback <<<')[0],'live dry-run rollback == rollback file');}
const tr=fs.readFileSync('supabase/migrations/20261018205000_accountant_chart_treasury.sql','utf8');
const GUARD=tr.slice(tr.indexOf('create function clinic_finance.cash_line_guard()'),tr.indexOf('create trigger treasury_cash_line'));
const nt=fs.readFileSync('supabase/migrations/20261103_reception_doctor_and_booking_notifications.sql','utf8');
const CLAIM=nt.slice(nt.indexOf('create or replace function public.clinic_reception_message_claim'),nt.indexOf('$$;',nt.indexOf('create or replace function public.clinic_reception_message_claim'))+3);
const KINDS=nt.slice(nt.indexOf('alter table clinic_reception.outbox add constraint outbox_kind_check'),nt.indexOf(';',nt.indexOf('alter table clinic_reception.outbox add constraint outbox_kind_check'))+1);
const pb=fs.readFileSync('supabase/migrations/20261204090000_pay_before_after_service.sql','utf8');
const FREE=pb.slice(pb.indexOf('create function clinic_reception.credit_free'),pb.indexOf('$$;',pb.indexOf('create function clinic_reception.credit_free'))+3);
const BASE=`create role authenticated;create role anon;create schema auth;create schema clinic_finance;create schema clinic_reception;
  create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
  create table public.admins(id uuid primary key,user_id uuid,name text,role text,active boolean default true);create table public.admin_extra_roles(admin_id uuid,role text);
  create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid()$$;
  create function public.my_role() returns text language sql stable security definer as $$select role from public.admins where user_id=auth.uid()$$;
  create function public.has_role(r text) returns boolean language sql stable security definer as $$select public.my_role()=r$$;
  create function clinic_finance.allowed(a text) returns boolean language sql stable security definer as $$select case when a='review' then public.my_role() in ('accountant','financial_manager','super_admin') else public.my_role() is not null end$$;
  create table clinic_finance.account_config(code text primary key,is_system boolean default false,active boolean default true,archived boolean default false,is_postable boolean default true);
  create table clinic_finance.cash_accounts(code text primary key);insert into clinic_finance.cash_accounts values('1111'),('1131');
  create function clinic_finance.is_cash_account(c text) returns boolean language sql stable as $$select exists(select 1 from clinic_finance.cash_accounts where code=c)$$;
  create table clinic_finance.registers(id uuid primary key default gen_random_uuid(),name text,treasury_kind text,account_code text);
  create table clinic_finance.shifts(id uuid primary key default gen_random_uuid(),register_id uuid,cashier_id uuid,status text default 'open',ended_at timestamptz,opening_book numeric default 0);
  create table clinic_finance.entries(id uuid primary key default gen_random_uuid(),source text,source_id uuid,description text,shift_id uuid,created_by uuid not null);
  create table clinic_finance.lines(id uuid primary key default gen_random_uuid(),entry_id uuid,account text,debit numeric default 0,credit numeric default 0);
  create function clinic_finance.cash_limit(p uuid) returns numeric language sql stable security definer as $$select coalesce((select opening_book from clinic_finance.shifts where id=p),0)+coalesce((select sum(l.debit-l.credit) from clinic_finance.lines l join clinic_finance.entries e on e.id=l.entry_id where e.shift_id=p and clinic_finance.is_cash_account(l.account)),0)$$;
  ${GUARD}
  create trigger treasury_cash_line before insert on clinic_finance.lines for each row execute function clinic_finance.cash_line_guard();
  create function clinic_reception.refund_drawer_ok(p_journal uuid,p_fin_shift uuid,p_amount numeric) returns boolean language sql stable as $$select false$$;
  do $d$ begin execute replace(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure),$a$and e.source<>'treasury_transfer_out'$a$,
    $b$and e.source<>'treasury_transfer_out' and not (e.source='reception_refund_settlement' and clinic_reception.refund_drawer_ok(e.source_id,e.shift_id,new.credit))$b$); end $d$;
  create table clinic_reception.settings(id boolean primary key,live_enabled boolean,communications_enabled boolean);insert into clinic_reception.settings values(true,true,true);
  create table clinic_reception.workspaces(id uuid primary key,name text,mode text);
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,phone text,patient_id uuid);
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid());
  create table clinic_reception.consents(workspace_id uuid,patient_id uuid,allowed boolean);
  create table public.leads(patient_id uuid,do_not_contact boolean default false);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,status text default 'arrived',starts_at timestamptz default now());
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid not null,patient_id uuid not null,status text not null default 'open' check(status in ('open','completed')),opened_at timestamptz not null default now()-interval '1 hour',closed_at timestamptz,close_note text);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),visit_id uuid,status text default 'ordered');
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid);
  create table clinic_reception.order_done(order_id uuid primary key,visit_id uuid);
  create table clinic_reception.pre_service_holds(id uuid primary key default gen_random_uuid(),visit_id uuid,status text default 'pending');
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,register_id uuid,cashier_id uuid,status text default 'open',opened_at timestamptz default now()-interval '2 hours',finance_shift_id uuid);
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,method text,shift_id uuid,amount numeric,credit_amount numeric default 0,created_by uuid not null,created_at timestamptz default now());
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,subject_id uuid,amount numeric,status text default 'pending');
  create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,source text not null,source_id uuid not null,description text,dimensions jsonb default '{}',actor_id uuid not null,finance_entry_id uuid,unique(workspace_id,source,source_id));
  create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric,credit numeric);
  create table clinic_reception.audit(id bigserial,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.outbox(id uuid primary key default gen_random_uuid(),workspace_id uuid not null,appointment_id uuid not null,kind text not null,version text not null,body text not null,status text not null default 'draft' check(status in ('draft','approved','cancelled')),created_by uuid not null,approved_by uuid,created_at timestamptz not null default now(),lease_token uuid,lease_until timestamptz,attempts integer not null default 0,delivered_at timestamptz,payload jsonb not null default '{}',unique(appointment_id,kind,version));
  ${KINDS}
  create function clinic_reception.access(w uuid,a text) returns uuid language plpgsql security definer as $f$begin if public.my_role() in ('reception','super_admin','financial_manager') or (a='view' and public.my_role() is not null) then return public.my_admin_id();end if;raise exception 'لا توجد صلاحية %',a using errcode='42501';end$f$;
  create function clinic_reception.balance(w uuid,acc text,dim text,val text) returns numeric language sql stable security definer as $$select coalesce(sum(l.debit-l.credit),0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.workspace_id=w and l.account=acc and j.dimensions->>dim=val$$;
  ${FREE}
  create function clinic_reception.post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid language plpgsql security definer as $f$
  declare v uuid;entry uuid;sh clinic_reception.shifts%rowtype;begin
   perform clinic_reception.access(p_workspace,'view');
   if nullif(p_dimensions->>'shift_id','') is not null then select * into sh from clinic_reception.shifts where id=(p_dimensions->>'shift_id')::uuid and workspace_id=p_workspace;if not found then raise exception 'الوردية خارج المساحة';end if;p_dimensions:=p_dimensions||jsonb_build_object('register_id',sh.register_id);end if;
   if p_debit='1111' or p_credit='1111' then
    if sh.finance_shift_id is null or sh.status<>'open' then raise exception 'الوردية الفعلية غير مربوطة';end if;
    if p_credit='1111' and p_amount>clinic_finance.cash_limit(sh.finance_shift_id) then raise exception 'الكاش الفعلي لا يكفي؛ لا يسمح برصيد سالب';end if;
   end if;
   insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values(p_workspace,p_source,p_id,p_description,p_dimensions,public.my_admin_id()) returning id into v;
   insert into clinic_reception.journal_lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);
   insert into clinic_finance.entries(source,source_id,description,shift_id,created_by) values('reception_'||p_source,v,p_description,sh.finance_shift_id,public.my_admin_id()) returning id into entry;
   insert into clinic_finance.lines(entry_id,account,debit,credit) values(entry,p_debit,p_amount,0),(entry,p_credit,0,p_amount);
   update clinic_reception.journal set finance_entry_id=entry where id=v;return v;end$f$;
  ${CLAIM}
  create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer as $f$begin
   if not coalesce(clinic_finance.allowed('review'),false) then return jsonb_build_object('visible',false);end if;
   return jsonb_build_object('visible',true,'requests','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0));end$f$;
  grant usage on schema clinic_reception, clinic_finance to authenticated;`;
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows,one=async(s,p)=>(await q(s,p))[0];
 const P={z:randomUUID(),m:randomUUID(),fm:randomUUID(),acc:randomUUID(),sa:randomUUID(),nos:randomUUID()};const U={};for(const k in P)U[k]=randomUUID();
 const W=randomUUID();
 await db.exec(BASE);
 for(const [k,role,name] of [['z','reception','زينة'],['m','reception','مريم'],['fm','financial_manager','المدير المالي'],['acc','accountant','محاسب'],['sa','super_admin','سوبر'],['nos','reception','بدون وردية']])
  await q('insert into public.admins values($1,$2,$3,$4,true)',[P[k],U[k],name,role]);
 await q("insert into clinic_reception.workspaces values($1,'live','live')",[W]);
 const main=(await one("insert into clinic_finance.registers(name,treasury_kind) values('الرئيسية','main') returning id")).id;
 const drawer=async k=>{const r=(await one("insert into clinic_finance.registers(name,treasury_kind) values('درج','reception') returning id")).id;
  const f=(await one('insert into clinic_finance.shifts(register_id,cashier_id) values($1,$2) returning id',[r,P[k]])).id;
  const s=(await one('insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,finance_shift_id) values($1,$2,$3,$4) returning id',[W,randomUUID(),P[k],f])).id;return {f,s};};
 const DZ=await drawer('z'),DM=await drawer('m');
 const prov=(await one('insert into clinic_reception.providers default values returning id')).id;
 const reset=async()=>{await db.exec('reset role');await db.exec("select set_config('request.jwt.claim.sub','',false)");};
 const as=async k=>{await db.exec('reset role');await q("select set_config('request.jwt.claim.sub',$1,false)",[U[k]]);await db.exec('set role authenticated');};
 const visit=async(order='ordered')=>{await reset();const p=(await one("insert into clinic_reception.patients(workspace_id,name,phone,patient_id) values($1,'مريض تجربة','01000000000',gen_random_uuid()) returning id",[W])).id;
  await q('insert into clinic_reception.consents values($1,$2,true)',[W,p]);
  const a=(await one('insert into clinic_reception.appointments(workspace_id,patient_id,provider_id) values($1,$2,$3) returning id',[W,p,prov])).id;
  const v=(await one('insert into clinic_reception.visits(workspace_id,appointment_id,patient_id) values($1,$2,$3) returning id',[W,a,p])).id;
  let o=null;if(order)o=(await one('insert into clinic_reception.orders(visit_id,status) values($1,$2) returning id',[v,order])).id;return {p,a,v,o};};
 // a real «تحصيل» stand-in: the receipt + Dr 1111 / Cr 2150 on the collector's shift, as the collector
 const collect=async(k,x,amount,method='cash',D=DZ)=>{await reset();await q("select set_config('request.jwt.claim.sub',$1,false)",[U[k]]);
  const pay=(await one('insert into clinic_reception.payments(workspace_id,patient_id,method,shift_id,amount,credit_amount,created_by) values($1,$2,$3,$4,$5,$5,$6) returning id',[W,x.p,method,D.s,amount,P[k]])).id;
  await q("select clinic_reception.post($1,'collect',$2,'تحصيل',$3,'2150',$4,$5)",[W,pay,method==='cash'?'1111':'1114',amount,JSON.stringify({patient_id:x.p,shift_id:D.s})]);await reset();return pay;};
 const chk=async(k,x)=>{await as(k);const r=(await one('select public.clinic_reception_arrival_void_check($1,$2) r',[W,x.v])).r;await reset();return r;};
 const avoid=async(k,x,code='doctor_late',text=null,tok=randomUUID())=>{await as(k);try{return (await one('select public.clinic_reception_arrival_void($1,$2,$3,$4,$5) r',[W,x.v,code,text,tok])).r;}finally{await reset();}};
 const rev=async(k,action,payload)=>{await as(k);try{return (await one('select public.clinic_finance_arrival_void_review($1,$2,$3) r',[action,JSON.stringify(payload),randomUUID()])).r;}finally{await reset();}};
 const inbox=async k=>{await as(k);try{return (await one('select public.clinic_review_inbox() r')).r;}finally{await reset();}};
 const cash=async D=>+(await one('select clinic_finance.cash_limit($1) c',[D.f])).c;
 const credit=async x=>+(await one("select -clinic_reception.balance($1,'2150','patient_id',$2) c",[W,x.p])).c;
 const defs=async()=>({g:(await one("select pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure) d")).d,
  c:(await one("select pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure) d")).d,
  i:(await one("select pg_get_functiondef('public.clinic_review_inbox()'::regprocedure) d")).d,
  k:(await one("select pg_get_constraintdef(oid) d from pg_constraint where conname='outbox_kind_check'")).d});
 try{
  const before=await defs();
  await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
  // ---- within the bounds
  const A=await visit();const payA=await collect('z',A,300);assert.equal(await cash(DZ),300);assert.equal(await credit(A),300);
  let c=await chk('z',A);assert.equal(c.ok,true);assert.equal(+c.amount,300);assert.equal(c.needs_approval,false);assert.deepEqual(c.payment_ids,[payA]);
  assert.equal((await chk('m',A)).hint,'other_shift','another cashier');
  await assert.rejects(()=>avoid('z',A,null),/اختار سبب/);await assert.rejects(()=>avoid('z',A,'other','  a '),/اكتب السبب/);
  await assert.rejects(()=>avoid('acc',A),/لا توجد صلاحية/,'no collect right');
  const tokA=randomUUID();const rA=await avoid('z',A,'doctor_late',null,tokA);
  assert.equal(rA.status,'done');assert.equal(+rA.amount,300);assert.equal(rA.message_queued,true);assert.equal(rA.orders_cancelled,1);
  assert.equal(await cash(DZ),0,'drawer −300 on her own shift');assert.equal(await credit(A),0,'patient credit back to 0');
  const jl=await q("select l.account,l.debit::numeric d,l.credit::numeric c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.source='arrival_void' order by l.debit desc");
  assert.deepEqual(jl.map(r=>[r.account,+r.d,+r.c]),[['2150',300,0],['1111',0,300]]);
  const fe=await one("select e.shift_id,e.source from clinic_finance.entries e where e.source='reception_arrival_void'");assert.equal(fe.shift_id,DZ.f);
  assert.equal((await one('select count(*)::int n from clinic_reception.payments where id=$1',[payA])).n,1,'receipt kept');
  const vA=await one('select v.status,v.close_note,a.status ap,o.status os from clinic_reception.visits v join clinic_reception.appointments a on a.id=v.appointment_id join clinic_reception.orders o on o.visit_id=v.id where v.id=$1',[A.v]);
  assert.equal(vA.status,'completed');assert.equal(vA.ap,'no_show');assert.equal(vA.os,'cancelled');assert.match(vA.close_note,/مشي من غير كشف — الدكتور اتأخر — رُدّ 300/);
  const ob=await one("select status,body,version from clinic_reception.outbox where kind='money_returned' and appointment_id=$1",[A.a]);
  assert.equal(ob.status,'approved');assert.match(ob.body,/^تم رد مبلغ 300 ج\.م/);
  assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='arrival_void' and entity_id=$1",[A.v])).n,1);
  const claimed=(await one('select public.clinic_reception_message_claim(10) r')).r;assert.equal(claimed.length,1);assert.equal(claimed[0].kind,'money_returned');assert.equal(claimed[0].phone,'01000000000');
  const rep=await avoid('z',A,'doctor_late',null,tokA);assert.equal(rep.replayed,true);assert.equal(rep.status,'done');
  await assert.rejects(()=>avoid('z',A),/الزيارة غير مفتوحة/,'second void');
  // ---- refusals
  const hint=async(k,x,h)=>{assert.equal((await chk(k,x)).hint,h);await assert.rejects(()=>avoid(k,x),e=>{assert.equal(e.hint,h);return true;});};
  const B=await visit('completed');await collect('z',B,200);await hint('z',B,'service_started');
  const C=await visit();await collect('z',C,200);await q('insert into clinic_reception.order_done values($1,$2)',[C.o,C.v]);await hint('z',C,'service_started');
  const C2=await visit();await collect('z',C2,200);await q('insert into clinic_reception.invoices(workspace_id,visit_id) values($1,$2)',[W,C2.v]);await hint('z',C2,'service_started');
  const D=await visit();await collect('z',D,200,'pos');await hint('z',D,'not_cash');
  const E=await visit();await collect('m',E,200,'cash',DM);await hint('z',E,'other_shift');
  const F=await visit();await collect('z',F,200);await q('insert into clinic_reception.pre_service_holds(visit_id) values($1)',[F.v]);await hint('z',F,'hold_pending');
  const G=await visit();await hint('z',G,'nothing_paid');
  const H=await visit();await collect('z',H,200);await hint('nos',H,'no_shift');
  const Rq=await visit();const payR=await collect('z',Rq,200);await q("insert into clinic_reception.requests(workspace_id,kind,subject_id,amount) values($1,'refund',$2,50)",[W,payR]);await hint('z',Rq,'refund_pending');
  assert.equal(await one("select count(*)::int n from clinic_reception.journal where source='arrival_void'").then(r=>r.n),1,'no refusal posted');
  // ---- threshold: 2nd done, 3rd waits
  const I=await visit();await collect('z',I,200);assert.equal((await avoid('z',I,'could_not_wait')).status,'done');
  const J=await visit();await collect('z',J,100);const cJ=await chk('z',J);assert.equal(cJ.needs_approval,true);assert.equal(cJ.count_in_shift,2);
  const rJ=await avoid('z',J,'changed_mind');assert.equal(rJ.status,'needs_approval');
  assert.equal((await one('select status from clinic_reception.visits where id=$1',[J.v])).status,'open','visit stays open');
  assert.equal(await cash(DZ),1300,'nothing posted while waiting (1,200 of the refusal fixtures + 100)');assert.equal((await chk('z',J)).hint,'already');
  const K=await visit();await collect('m',K,1200,'cash',DM);const rK=await avoid('m',K,'other','الدكتور اعتذر');assert.equal(rK.status,'needs_approval','above 1,000');
  await assert.rejects(()=>rev('z','approve',{id:rJ.id}),/المراجعة للحسابات فقط/,'a plain cashier has no review right');
  await q("update public.admins set role='financial_manager' where id=$1",[P.z]);await assert.rejects(()=>rev('z','approve',{id:rJ.id}),/لا يراجع الموظف عمليته/,'maker ≠ checker');await q("update public.admins set role='reception' where id=$1",[P.z]);
  await assert.rejects(()=>rev('acc','approve',{id:rJ.id}),/الموافقة للمدير المالي/);
  await assert.rejects(()=>rev('m','approve',{id:rJ.id}),/المراجعة للحسابات فقط/);
  await assert.rejects(()=>rev('fm','reject',{id:rK.id}),/اكتب سبب الرفض/);
  assert.equal((await rev('fm','reject',{id:rK.id,note:'نتأكد الأول'})).status,'rejected');assert.equal(await cash(DM),1400,'rejected: nothing moved (200 + 1,200)');
  // inbox before the approval
  let ib=await inbox('fm');let av=ib.requests.filter(r=>r.source==='arrival_void');
  assert.deepEqual(av.map(r=>r.status).sort(),['done','done','pending']);assert.equal(ib.counts.requests,3);
  assert.equal(av.find(r=>r.status==='pending').action,'approve');assert.equal(av.find(r=>r.status==='done').cashier_today.count,2);
  assert.equal((await inbox('z')).visible,false,'reception sees no inbox');
  const ibAcc=await inbox('acc');assert.equal(ibAcc.requests.find(r=>r.status==='pending').mine,true,'accountant cannot approve → no buttons');
  const ap=await rev('fm','approve',{id:rJ.id,note:'تمام'});assert.equal(ap.status,'done');assert.equal(ap.approved,true);
  assert.equal(await cash(DZ),1200,'−100 on her shift');assert.equal((await one('select status from clinic_reception.visits where id=$1',[J.v])).status,'completed');
  assert.equal((await rev('fm','approve',{id:rJ.id})).replayed,true);
  // approve after the cashier's shift closed is refused
  const L2=await visit();await collect('m',L2,1100,'cash',DM);const rL=await avoid('m',L2);assert.equal(rL.status,'needs_approval');
  await q("update clinic_reception.shifts set status='submitted' where id=$1",[DM.s]);
  assert.equal((await inbox('fm')).requests.find(r=>r.id===rL.id).approve_blocked,'وردية الموظف اتقفلت — ارفض الطلب');
  await assert.rejects(()=>rev('fm','approve',{id:rL.id}),/لا توجد وردية مفتوحة/);
  await q("update clinic_reception.shifts set status='open' where id=$1",[DM.s]);
  // the guard: a drawer credit under this source that is not a void being posted
  const fakeJ=(await one("select id from clinic_reception.journal where source='arrival_void' limit 1")).id;
  const fakeE=(await one("insert into clinic_finance.entries(source,source_id,shift_id,created_by) values('reception_arrival_void',$1,$2,$3) returning id",[fakeJ,DZ.f,P.z])).id;
  await assert.rejects(()=>q("insert into clinic_finance.lines(entry_id,account,credit) values($1,'1111',10)",[fakeE]),/الصرف من الخزينة الرئيسية فقط/);
  // «راجعت» + per-cashier
  const done=av.filter(r=>r.status==='done');
  await q("update public.admins set role='accountant' where id=$1",[P.z]);await assert.rejects(()=>rev('z','reviewed',{id:done[0].id}),/لا يراجع الموظف عمليته/);await q("update public.admins set role='reception' where id=$1",[P.z]);
  assert.equal((await rev('acc','reviewed',{id:done[0].id,note:'تمام'})).status,'reviewed');
  assert.equal((await rev('acc','reviewed',{id:done[0].id})).replayed,true);
  ib=await inbox('fm');av=ib.requests.filter(r=>r.source==='arrival_void');assert.equal(av.filter(r=>r.status==='done').length,1,'reviewed leaves; approved counts as reviewed');
  const cs=await rev('fm','cashiers',{days:1});const zr=cs.cashiers.find(r=>r.cashier_id===P.z);
  assert.equal(zr.returns,3);assert.equal(+zr.amount,600);assert.equal(zr.cash_receipts,9,'her 9 cash receipts today (the card one is not counted)');
  assert.equal(cs.cashiers.find(r=>r.cashier_id===P.m).waiting,1);
  await assert.rejects(()=>rev('fm','cashiers',{days:3}),/المدة/);
  // ---- rollback: refused while returns exist; exact once none
  await assert.rejects(()=>db.exec(RB),/فيه عمليات رد فلوس/);await db.exec('rollback');
  await db.exec("delete from clinic_reception.arrival_voids");
  await assert.rejects(()=>db.exec(RB),/رسائل «تم رد مبلغ»/);await db.exec('rollback');
  await db.exec("delete from clinic_reception.outbox where kind='money_returned'");
  await db.exec(RB);assert.deepEqual(await defs(),before,'every saved body / constraint back');
  assert.equal((await one("select to_regclass('clinic_reception.arrival_voids') r")).r,null);
  assert.equal((await one("select to_regprocedure('public.clinic_reception_arrival_void(uuid,uuid,text,text,uuid)') r")).r,null);
  await db.exec(MIG);
  // ---- phase 2: the WHOLE live dry-run file, as written, on a fresh copy of the stand-ins (+ the live-only pieces it uses)
  const live=new PGlite();try{await live.exec(BASE);
   await live.exec(`alter table clinic_reception.providers add column workspace_id uuid, add column department text, add column active boolean default true;
    create table clinic_reception.services(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,department text,active boolean default true,price numeric);
    alter table clinic_reception.patients add column file_no text, add column created_by uuid not null;
    alter table clinic_reception.appointments add column service_id uuid not null, add column ends_at timestamptz not null, add column source text not null, add column created_by uuid not null;
    alter table clinic_reception.visits add column opened_by uuid not null;
    alter table clinic_reception.orders add column workspace_id uuid not null, add column service_id uuid not null, add column provider_id uuid not null, add column price numeric not null, add column snapshot jsonb not null, add column created_by uuid not null;
    create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $f$
    declare me uuid:=clinic_reception.access(p_workspace,'collect');v uuid;begin
     if p_action<>'collect' or p_payload->>'method'<>'cash' or length(coalesce(p_payload->>'reference',''))<2 then raise exception 'stand-in: collect cash only';end if;
     if not exists(select 1 from clinic_reception.shifts where id=(p_payload->>'shift_id')::uuid and cashier_id=me and status='open') then raise exception 'اختر وردية مفتوحة تخصك';end if;
     insert into clinic_reception.payments(workspace_id,patient_id,method,shift_id,amount,credit_amount,created_by) values(p_workspace,(p_payload->>'patient_id')::uuid,'cash',(p_payload->>'shift_id')::uuid,(p_payload->>'amount')::numeric,(p_payload->>'amount')::numeric,me) returning id into v;
     perform clinic_reception.post(p_workspace,'collect',v,'تحصيل','1111','2150',(p_payload->>'amount')::numeric,jsonb_build_object('patient_id',p_payload->>'patient_id','shift_id',p_payload->>'shift_id'));
     return jsonb_build_object('id',v);end$f$;
    grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
   const W2=randomUUID(),ids={c:[randomUUID(),randomUUID(),'reception'],o:[randomUUID(),randomUUID(),'reception'],f:[randomUUID(),randomUUID(),'financial_manager']};
   for(const k in ids)await live.query("insert into public.admins values($1,$2,'موظف',$3,true)",ids[k]);
   await live.query("insert into clinic_reception.workspaces values($1,'live','live')",[W2]);
   await live.query("insert into clinic_finance.registers(name,treasury_kind) values('الرئيسية','main')");
   const reg=(await live.query("insert into clinic_finance.registers(name,treasury_kind) values('درج','reception') returning id")).rows[0].id;
   const fs2=(await live.query('insert into clinic_finance.shifts(register_id,cashier_id,opening_book) values($1,$2,50) returning id',[reg,ids.c[0]])).rows[0].id;
   await live.query('insert into clinic_reception.shifts(workspace_id,register_id,cashier_id,finance_shift_id) values($1,$2,$3,$4)',[W2,randomUUID(),ids.c[0],fs2]);
   await live.query("insert into clinic_reception.providers(workspace_id,department,active) values($1,'عيادة',true)",[W2]);
   await live.query("insert into clinic_reception.services(workspace_id,name,department,active,price) values($1,'كشف','عيادة',true,300)",[W2]);
   const res=await live.exec(fs.readFileSync('tests/arrival-void-live-rollback.sql','utf8'));
   const rows=res.filter(r=>r.rows&&r.rows.length&&'step' in r.rows[0]).pop().rows;
   const bad=rows.filter(r=>!r.ok);assert.equal(bad.length,0,'live dry-run in PGlite: '+JSON.stringify(bad));
   assert(rows.length>=20,'every live step ran ('+rows.length+')');
   assert.equal((await live.query("select to_regclass('clinic_reception.arrival_voids') r")).rows[0].r,null,'the live file rolls everything back');
  }finally{await live.close();}
  console.log('arrival-void-sql: PASS');
 }catch(e){console.error(e);process.exitCode=1;}finally{await db.close();}
})();
