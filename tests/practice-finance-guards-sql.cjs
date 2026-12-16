// ci:fast
// 20261215140000 «وضع التجربة» finance guards (f1–f5b). PGlite: the REAL last-effective bodies are taken from their migration files
// (line_relief = 20261214170000 + the 20261214220000 in-place patch, run as written; bank command / refund / case start = 20261213100000;
// instapay_ref_used = 20261205470000; holds convert + holds RPC = 20261214180000; desk payout wrapper = 20261214240000; retro scans =
// 20261210910000; ws_is_live = 20261214280000), so the anchors are the real ones. Everything they call beyond the guard is a small stub.
// Per item: a TRIAL row → refused / skipped; a LIVE row → passes the guard and reaches the original next step unchanged.
// Also: double apply refused; the live dry-run body == the migration body; the rollback restores every body exactly.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG=fs.readFileSync('supabase/migrations/20261215140000_practice_finance_guards.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261215140000_practice_finance_guards.rollback.sql','utf8');
{const L=fs.readFileSync('tests/practice-finance-guards-live-rollback.sql','utf8');assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const rd=f=>fs.readFileSync('supabase/migrations/'+f,'utf8');
const src=(file,start)=>{const t=rd(file),i=t.indexOf(start);assert(i>=0,start);const j=t.indexOf('$$;',t.indexOf('$$',t.indexOf('$$',i)+2)-1);return t.slice(i,t.indexOf('\n',j)+1);};
const block=(file,start)=>{const t=rd(file),i=t.indexOf(start);assert(i>=0,start);const j=t.indexOf('\nend $$;',i);assert(j>i);return t.slice(i,j+'\nend $$;'.length)+'\n';};
const SIGS=['public.clinic_reception_line_relief(uuid,text,jsonb,uuid)','public.clinic_finance_patient_bank_command(text,jsonb)','clinic_reception.approval_pay_refund(uuid,jsonb,uuid)',
 'clinic_reception.approval_case_start(uuid,uuid,uuid,text)','clinic_finance.instapay_ref_used(text)','clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)',
 'public.clinic_reception_holds(uuid,text,jsonb,uuid)','public.clinic_reception_doctor_payout(text,jsonb,uuid)','clinic_finance.own_case_retro_orders(uuid,date)',
 'clinic_finance.own_case_retro_check_orders(uuid,date,uuid[])','clinic_finance.own_case_retro_candidates(uuid,date)'];
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const err=async(s,p)=>{try{await q(s,p);return null;}catch(e){return e.message;}};
 const LIVE='11111111-1111-4111-8111-111111111111',TRIAL='22222222-2222-4222-8222-222222222222',ME='33333333-3333-4333-8333-333333333333',
  HIDDEN='00000000-0000-4000-8000-0000000000ff',C='44444444-4444-4444-8444-444444444444';
 await db.exec(`set check_function_bodies = off;create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.t_flags(k text primary key, v boolean not null);insert into public.t_flags values('finance',false);
  create function public.my_admin_id() returns uuid language sql stable as $$select '${ME}'::uuid$$;
  create function public.has_role(text) returns boolean language sql stable as $$select true$$;
  create function public.money_scope() returns text language sql stable as $$select 'all'$$;
  create function public.can_see_branch(p uuid) returns boolean language sql stable as $$select p is distinct from '${HIDDEN}'::uuid$$;
  create function clinic_reception.access(uuid,text) returns void language sql as $$select$$;
  create function clinic_reception.booking_discount_max() returns numeric language sql stable as $$select 10::numeric$$;
  create function clinic_reception.line_relief_finance(boolean) returns boolean language sql stable as $$select v from public.t_flags where k='finance'$$;
  create function clinic_reception.business_day(timestamptz) returns date language sql stable as $$select current_date$$;
  create function clinic_finance.doctor_payout_before_business_date(p_action text,p_payload jsonb,p_token uuid) returns jsonb language sql as $$select jsonb_build_object('inner',p_action)$$;
  create function clinic_reception.fee_rate(uuid,uuid,numeric) returns numeric language sql stable as $$select 50::numeric$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text,branch_id uuid);insert into clinic_reception.workspaces values('${LIVE}','live','${HIDDEN}'),('${TRIAL}','trial',null);
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),workspace_id uuid);
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,status text,opened_at timestamptz,finance_shift_id uuid);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,service_id uuid,payer_kind text,payer_pending boolean default false,
    source text,referrer_kind text,referrer_provider_id uuid);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,patient_id uuid,visit_no text,status text);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,provider_id uuid,agreement_id uuid,status text,
    completed_at timestamptz,doctor_fee numeric,snapshot jsonb default '{}');
  create table clinic_reception.doctor_agreements(id uuid primary key default gen_random_uuid(),provider_id uuid,rate numeric,finance_contract_id uuid);
  create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid);
  create table clinic_reception.payments(id uuid primary key default gen_random_uuid(),workspace_id uuid,method text,reference text);
  create table clinic_reception.line_reliefs(id uuid primary key default gen_random_uuid());
  create table clinic_reception.waiver_followup_saved_defs(name text primary key,def text not null);
  create table clinic_reception.approval_cases(id uuid primary key default gen_random_uuid());
  create table clinic_reception.approval_case_refunds(id uuid primary key default gen_random_uuid(),workspace_id uuid,case_id uuid,status text,requested_at timestamptz default now());
  create table clinic_reception.pre_service_holds(id uuid primary key default gen_random_uuid(),workspace_id uuid,status text,holder_id uuid,handover_to uuid);
  create function clinic_reception.holds_of(uuid) returns numeric language sql stable as $$select 0::numeric$$;
  create table clinic_finance.doctor_fee_waiver_terms(id uuid primary key default gen_random_uuid());
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid());
  create table clinic_finance.patient_bank_accounts(id uuid primary key default gen_random_uuid(),workspace_id uuid,branch_id uuid,patient_id uuid,status text,created_by uuid);
  create table clinic_finance.instapay_deposits(id uuid primary key default gen_random_uuid(),ref_key text);
  create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(),method text,reference text);`);
 // the real bodies
 await db.exec(src('20261214280000_practice_leak_guards.sql','create function clinic_reception.ws_is_live('));
 await db.exec(src('20261214240000_business_date.sql','create function clinic_finance.uuid_or_null('));
 await db.exec(src('20261214170000_exceptional_discount_doctor_waiver.sql','create function public.clinic_reception_line_relief('));
 await db.exec(block('20261214220000_doctor_waiver_followup.sql',"do $$\ndeclare d text := pg_get_functiondef('public.clinic_reception_line_relief"));
 for(const s of ['create function clinic_reception.rcm_ws_branch(','create function clinic_reception.approval_case_start(','create function clinic_reception.approval_pay_refund(','create function public.clinic_finance_patient_bank_command('])
  await db.exec(src('20261213100000_rcm_approval_cases.sql',s));
 for(const s of ['create function clinic_finance.instapay_ref_key(','create function clinic_finance.instapay_ref_used('])await db.exec(src('20261205470000_instapay_shift_deposit.sql',s));
 for(const s of ['create function clinic_reception.pre_service_holds_convert(','create function public.clinic_reception_holds('])await db.exec(src('20261214180000_pre_service_holds.sql',s));
 await db.exec(src('20261214240000_business_date.sql','create function public.clinic_reception_doctor_payout('));
 for(const s of ['create function clinic_finance.own_case_retro_orders(','create function clinic_finance.own_case_retro_check_orders(','create function clinic_finance.own_case_retro_candidates('])
  await db.exec(src('20261210910000_own_case_rate_retro.sql',s));
 assert.match((await one("select pg_get_functiondef('public.clinic_reception_line_relief(uuid,text,jsonb,uuid)'::regprocedure) d")).d,/تنازل دائم في العقد/,'the 20261214220000 patch is in the base body');
 const defs=async()=>{const o={};for(const s of SIGS)o[s]=(await one('select pg_get_functiondef($1::regprocedure) d',[s])).d;return o;};
 const before=await defs();
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/تم تطبيق/);await db.exec('rollback');
 assert.equal(Number((await one('select count(*) n from clinic_finance.practice_finance_guard_saved_defs')).n),SIGS.length,'every function saved once');
 const tok='55555555-5555-4555-8555-555555555555';
 // f1
 for(const a of ['term_request','term_decide','term_cancel','term_end'])
  assert.match(await err('select public.clinic_reception_line_relief($1,$2,$3,$4)',[TRIAL,a,'{}',tok]),/شروط التنازل للمساحة الحقيقية بس/,'f1 trial '+a);
 assert.match(await err('select public.clinic_reception_line_relief($1,$2,$3,$4)',[LIVE,'term_request','{}',tok]),/التنازل الدائم بتطلبه الحسابات/,'f1 live: original next check');
 assert.match(await err('select public.clinic_reception_line_relief($1,$2,$3,$4)',[LIVE,'term_decide','{"id":"'+tok+'"}',null]),/الطلب مش موجود/,'f1 live decide: original');
 assert.match(await err('select public.clinic_reception_line_relief($1,$2,$3,$4)',[TRIAL,'nope','{}',null]),/إجراء غير معروف/,'f1 other actions untouched in trial');
 // f2 propose / approve
 const pT=(await one('insert into clinic_reception.patients(workspace_id) values($1) returning id',[TRIAL])).id,pL=(await one('insert into clinic_reception.patients(workspace_id) values($1) returning id',[LIVE])).id;
 assert.match(await err("select public.clinic_finance_patient_bank_command('propose',$1)",[{patient_id:pT}]),/حساب البنك لمريض المساحة الحقيقية بس/,'f2 trial propose');
 assert.match(await err("select public.clinic_finance_patient_bank_command('propose',$1)",[{patient_id:pL}]),/الفرع ده مش من فروعك/,'f2 live propose: original next check');
 const aT=(await one("insert into clinic_finance.patient_bank_accounts(workspace_id,branch_id,patient_id,status,created_by) values($1,gen_random_uuid(),$2,'pending',$3) returning id",[TRIAL,pT,ME])).id;
 const aL=(await one("insert into clinic_finance.patient_bank_accounts(workspace_id,branch_id,patient_id,status,created_by) values($1,gen_random_uuid(),$2,'pending',$3) returning id",[LIVE,pL,ME])).id;
 assert.match(await err("select public.clinic_finance_patient_bank_command('approve',$1)",[{id:aT}]),/حساب البنك لمريض المساحة الحقيقية بس/,'f2 trial approve');
 assert.match(await err("select public.clinic_finance_patient_bank_command('approve',$1)",[{id:aL}]),/لازم شخص تاني يعتمد الحساب/,'f2 live approve: original');
 assert.match(await err("select public.clinic_finance_patient_bank_command('reject',$1)",[{id:aT}]),/لازم شخص تاني يعتمد الحساب/,'f2 reject of a trial row is not blocked (cleanup)');
 // f2 refund
 assert.match(await err('select clinic_reception.approval_pay_refund($1,$2,$3)',[TRIAL,'{}',ME]),/رد فرق الموافقة للمساحة الحقيقية بس/,'f2 trial refund');
 assert.match(await err('select clinic_reception.approval_pay_refund($1,$2,$3)',[LIVE,'{}',ME]),/طلب الرد مش موجود/,'f2 live refund: original');
 // f2b
 const apT=(await one("insert into clinic_reception.appointments(workspace_id,payer_kind,payer_pending) values($1,'contract',true) returning id",[TRIAL])).id;
 const apL=(await one("insert into clinic_reception.appointments(workspace_id,payer_kind,payer_pending) values($1,'cash',false) returning id",[LIVE])).id;
 assert.match(await err("select clinic_reception.approval_case_start($1,null,$2,'t')",[apT,ME]),/موافقة التأمين المستنية للمساحة الحقيقية بس/,'f2b trial');
 assert.match(await err("select clinic_reception.approval_case_start($1,null,$2,'t')",[apL,ME]),/الحجز ده مش «تأمين — الموافقة مستنية»/,'f2b live: original');
 assert.match(await err("select clinic_reception.approval_case_start(gen_random_uuid(),null,$1,'t')",[ME]),/الحجز مش موجود/,'f2b missing: original');
 // f3
 await q("insert into clinic_reception.payments(workspace_id,method,reference) values($1,'instapay','TR-123'),($2,'instapay','LV-456')",[TRIAL,LIVE]);
 assert.equal((await one("select clinic_finance.instapay_ref_used(clinic_finance.instapay_ref_key('TR-123')) r")).r,false,'f3 a trial reference blocks nothing');
 assert.equal((await one("select clinic_finance.instapay_ref_used(clinic_finance.instapay_ref_key('lv 456')) r")).r,true,'f3 a live reference still counts');
 // f4
 assert.deepEqual((await one('select clinic_reception.pre_service_holds_convert($1,gen_random_uuid(),gen_random_uuid()) r',[TRIAL])).r,{skipped:'not_live'},'f4 trial convert skipped');
 assert.match(await err('select clinic_reception.pre_service_holds_convert($1,gen_random_uuid(),gen_random_uuid())',[LIVE]),/التحويل لإيصال بيتعمل باسم اللي معاه الفلوس بس/,'f4 live convert: original');
 assert.match(await err("select public.clinic_reception_holds($1,'take','{}',$2)",[TRIAL,tok]),/فلوس قبل الخدمة للمساحة الحقيقية بس/,'f4 trial take');
 assert.match(await err("select public.clinic_reception_holds($1,'take','{}',null)",[LIVE]),/مفتاح العملية مطلوب/,'f4 live take: original');
 assert.equal((await one("select public.clinic_reception_holds($1,'access','{}',null) r",[TRIAL])).r.live,false,'f4 other actions untouched');
 // f5a
 assert.match(await err("select public.clinic_reception_doctor_payout('request',$1,$2)",[{workspace_id:TRIAL},tok]),/صرف حساب الطبيب للمساحة الحقيقية بس/,'f5a trial');
 assert.match(await err("select public.clinic_reception_doctor_payout('request',$1,$2)",[{},tok]),/صرف حساب الطبيب للمساحة الحقيقية بس/,'f5a no workspace');
 assert.deepEqual((await one("select public.clinic_reception_doctor_payout('request',$1,$2) r",[{workspace_id:LIVE},tok])).r,{inner:'request'},'f5a live: inner layers run');
 assert.deepEqual((await one("select public.clinic_reception_doctor_payout('board',$1,null) r",[{workspace_id:TRIAL}])).r,{inner:'board'},'f5a other actions untouched');
 // f5b
 const ag=(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id,provider_id) values(30,$1,$2) returning id',[C,ME])).id;
 const ord={};
 for(const [k,ws] of [['T',TRIAL],['L',LIVE]]){
  const ap=(await one("insert into clinic_reception.appointments(workspace_id,source) values($1,'doctor_referral') returning id",[ws])).id;
  const v=(await one('insert into clinic_reception.visits(workspace_id,appointment_id) values($1,$2) returning id',[ws,ap])).id;
  ord[k]=(await one("insert into clinic_reception.orders(workspace_id,visit_id,agreement_id,provider_id,status,completed_at,doctor_fee) values($1,$2,$3,$4,'completed',now(),10) returning id",[ws,v,ag,ME])).id;
  await q("insert into clinic_reception.journal(workspace_id,source,source_id) values($1,'doctor_fee',$2)",[ws,ord[k]]);
 }
 assert.deepEqual((await q('select order_id from clinic_finance.own_case_retro_orders($1,current_date)',[C])).rows.map(r=>r.order_id),[ord.L],'f5b retro scan: live orders only');
 assert.deepEqual((await one('select clinic_finance.own_case_retro_candidates($1,current_date) r',[C])).r.map(x=>x.order_id),[ord.L],'f5b candidates: live only');
 assert.match(await err('select clinic_finance.own_case_retro_check_orders($1,current_date,$2)',[C,[ord.T]]),/مش من حالات العقد ده/,'f5b a trial order is refused');
 assert.equal(await err('select clinic_finance.own_case_retro_check_orders($1,current_date,$2)',[C,[ord.L]]),null,'f5b a live order passes');
 // rollback exact (and refused when a body moved on)
 await q("update clinic_finance.practice_finance_guard_saved_defs set patched = patched || ' ' where sig = 'clinic_finance.instapay_ref_used(text)'");
 await assert.rejects(()=>db.exec(RB),/اتعدّلت بعد الملف ده/);await db.exec('rollback');
 await q("update clinic_finance.practice_finance_guard_saved_defs set patched = rtrim(patched, ' ') where sig = 'clinic_finance.instapay_ref_used(text)'");
 await db.exec(RB);const after=await defs();
 for(const k of SIGS)assert.equal(after[k],before[k],k+' restored');
 assert.equal((await one("select to_regclass('clinic_finance.practice_finance_guard_saved_defs') r")).r,null);
 assert.notEqual((await one("select to_regprocedure('clinic_reception.ws_is_live(uuid)') r")).r,null,'ws_is_live kept');
 assert.equal((await one("select clinic_finance.instapay_ref_used(clinic_finance.instapay_ref_key('TR-123')) r")).r,true,'after rollback the old behaviour is back');
 console.log('PASS «وضع التجربة» finance guards: f1 waiver terms, f2 bank account + bank refund, f2b approval case, f3 InstaPay reference, f4 holds take/convert, f5a desk payout request, f5b retro scans — trial refused/skipped, live unchanged; double apply refused; rollback restores all '+SIGS.length+' bodies');
})().catch(e=>{console.error(e);process.exit(1);});
