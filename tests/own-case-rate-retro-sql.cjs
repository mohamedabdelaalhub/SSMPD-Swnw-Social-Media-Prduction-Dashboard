// ci:fast
// 20261210910000 «تطبيق نسبة حالة الدكتور بأثر رجعي» (owner 2026-12-10, option ج). PGlite with the REAL «تصحيح المصدر» base / refee,
// the REAL fee_rate + 20261210900000, then this migration. Her contract (60%, no own rate), this month: 457 session net 1,000 fee 600 and
// 464 net 800 fee 480 (PAID OUT), both «تحويل من دكتور» with her as referrer; 456 walk-in 600. Checks the request guards, the preview,
// maker ≠ checker, the approval re-fee (600→700, 480→560, paid-out listed apart), nothing else touched, the debt pattern for a lower
// rate on a paid-out case, the md5 guard, exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const A={acc:'00000000-0000-0000-0000-0000000000a1',fin:'00000000-0000-0000-0000-0000000000f1',sys:'00000000-0000-0000-0000-0000000000c1',gm:'00000000-0000-0000-0000-0000000000b1',own:'00000000-0000-0000-0000-0000000000e1'};
 const LIVE='11111111-1111-1111-1111-111111111111';
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,email text,active boolean default true);
  insert into public.admins(id,name) values('${A.acc}','المحاسب'),('${A.fin}','المدير المالي'),('${A.sys}','الحجز التلقائي'),('${A.gm}','المدير العام'),('${A.own}','المالك');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable as $$select false$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select case when p='review' then current_setting('t.me',true) in ('${A.fin}','${A.gm}','${A.own}') else current_setting('t.me',true)<>'' end$$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql as $$begin if not clinic_finance.allowed(p) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501';end if;return public.my_admin_id();end$$;
  create function clinic_finance.is_owner_override() returns boolean language sql stable as $$select current_setting('t.me',true)='${A.own}'$$;
  create table clinic_finance.audit(id bigint generated always as identity,actor uuid,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${LIVE}','live');
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin return public.my_admin_id();end$$;
  create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$select (t at time zone 'Africa/Cairo')::date$$;
  create table clinic_reception.auto_book_settings(id boolean primary key default true,system_admin_id uuid);insert into clinic_reception.auto_book_settings values(true,'${A.sys}');
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),name text,file_no text,phone text default '');
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),workspace_id uuid,name text,department text default 'نفسية',active boolean default true);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz default '2026-12-01 10:00+02',
    status text default 'completed',source text not null default 'unknown',source_evidence text default 'unknown',patient_owner_provider_id uuid references clinic_reception.providers(id),
    referrer_kind text check (referrer_kind in ('internal','external')),referrer_provider_id uuid references clinic_reception.providers(id),referrer_name text,referrer_specialty text,referrer_clinic text,referrer_phone text,referrer_by uuid,referrer_at timestamptz,
    constraint appointments_referrer_shape check ((referrer_kind is null and referrer_provider_id is null and referrer_name is null) or (referrer_kind='internal' and referrer_provider_id is not null) or (referrer_kind='external' and length(btrim(coalesce(referrer_name,'')))>=3)));
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid unique,visit_no bigint generated always as identity);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),visit_id uuid,amount numeric,order_id uuid,finance_invoice_id uuid);
  create table clinic_finance.doctor_payouts(id uuid primary key default gen_random_uuid(),status text);
  create table clinic_finance.desk_payout_rx(payout_id uuid,doctor_key text,rx_invoice_id uuid,fee numeric);
  create table clinic_finance.doctor_payout_invoices(payout_id uuid,invoice_id uuid,doctor_key text,fee numeric);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,status text,payload jsonb);
  create table clinic_reception.attributions(appointment_id uuid primary key,source text);
  create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text,external_id text,official_booking_id text,appointment_id uuid,updated_at timestamptz default now());
  create table clinic_reception.masa_bookings(official_booking_id text primary key,booking_method_id int,source_kind text);
  create function clinic_reception.masa_source_group(p_id int,p_kind text) returns text language sql immutable as $$select coalesce(p_kind,'unknown')$$;
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$begin return jsonb_build_object('ok',p_action);end$$;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$select jsonb_build_object('visible',true,'requests','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0))$$;
  create table clinic_finance.month_end_parties(key text primary key,percent numeric);insert into clinic_finance.month_end_parties values('vezeeta',25);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text default 'EMP-1',rate numeric,fee_kind text not null default 'percent',own_patient_rate numeric,status text default 'active',valid_from date default '2026-01-01',valid_to date default '2027-12-31');
  create table clinic_reception.doctor_agreements(id uuid primary key default gen_random_uuid(),rate numeric,finance_contract_id uuid,provider_id uuid);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,price numeric,quantity numeric default 1,discount numeric default 0,
    net_revenue numeric,doctor_fee numeric,agreement_id uuid,provider_id uuid,completed_at timestamptz,snapshot jsonb);
  create table clinic_reception.order_ext(order_id uuid primary key,priced jsonb);
  create table clinic_reception.journal(id uuid primary key default gen_random_uuid(),workspace_id uuid,source text,source_id uuid,description text,dimensions jsonb,actor_id uuid,unique(workspace_id,source,source_id));
  create table clinic_reception.journal_lines(entry_id uuid,account text,debit numeric,credit numeric);
  create function clinic_reception.event_post(p_workspace uuid,p_source text,p_id uuid,p_description text,p_debit text,p_credit text,p_amount numeric,p_dimensions jsonb default '{}') returns uuid language plpgsql as $$declare v uuid;begin
   insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions,actor_id) values(p_workspace,p_source,p_id,p_description,p_dimensions,public.my_admin_id()) returning id into v;
   insert into clinic_reception.journal_lines values(v,p_debit,p_amount,0),(v,p_credit,0,p_amount);return v;end$$;
  create function clinic_reception.balance(p_workspace uuid,p_account text,p_dimension text default null,p_value text default null) returns numeric language sql stable as $$
   select coalesce(sum(l.debit-l.credit),0) from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.workspace_id=p_workspace and l.account=p_account and (p_dimension is null or j.dimensions->>p_dimension=p_value)$$;
  create function clinic_reception.platform_cut(p_order uuid,p_net numeric) returns numeric language sql stable as $$select 0::numeric$$;`);
 const cut=(f,a,b)=>{const t=fs.readFileSync('supabase/migrations/'+f,'utf8'),i=t.indexOf(a);assert.ok(i>=0,a);return t.slice(i,t.indexOf(b,i)+b.length);};
 await db.exec(cut('20261124210000_auto_book_consult_only.sql','create function clinic_reception.consult_kind(p_text text)','$$;'));
 await db.exec(cut('20261202230000_own_patient_rate.sql','create function clinic_reception.fee_rate(','$$;'));
 await db.exec(fs.readFileSync('supabase/migrations/20261202210000_booking_source_required.sql','utf8'));
 await db.exec(`create or replace function clinic_reception.source_fix_allowed(p text) returns boolean language sql immutable as $$
  select p in ('vezeeta','akshef','clinidu','kafaret','facebook','instagram','whatsapp','phone','walk_in','referral','doctor_referral','website','club','syndicate') $$;`);
 await db.exec(fs.readFileSync('supabase/migrations/20261206560000_source_fix_any_visit_refee.sql','utf8'));
 // stand-in for 20261206700000: the age-gate rename-wrap (pass-through) + a small «تعديلات الحسابات»
 await db.exec(`alter function public.clinic_reception_source_fix(uuid,text,jsonb) rename to source_fix_before_age_gate;
  alter function public.source_fix_before_age_gate(uuid,text,jsonb) set schema clinic_reception;
  create function public.clinic_reception_source_fix(p_workspace uuid,p_action text,p_payload jsonb default '{}') returns jsonb language plpgsql security definer as $$
   begin return clinic_reception.source_fix_before_age_gate(p_workspace,p_action,p_payload);end$$;
  create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,status text default 'open',correction_kind text,correction_id uuid,
    settle text,reason text,impact jsonb,needs_owner boolean default false,handled_by uuid,handled_at timestamptz,history jsonb not null default '[]');
  create function clinic_reception.correction_staff() returns boolean language sql stable as $$select public.my_admin_id() is not null$$;
  create function clinic_reception.correction_age_days(p_kind text,p_subject uuid) returns int language sql stable as $$select 9$$;
  create function clinic_reception.correction_impact(p_workspace uuid,p_kind text,p_subject uuid,p jsonb) returns jsonb language sql stable as $$
   select jsonb_build_object('kind',p_kind,'credit',0,'lines',jsonb_build_array(jsonb_build_object('key','source','after',p->>'source')))$$;
  create function public.clinic_finance_corrections(p_action text,p_payload jsonb default '{}',p_token uuid default null) returns jsonb language plpgsql security definer as $$
   declare e clinic_reception.error_reports%rowtype;ap clinic_reception.appointments%rowtype;rid uuid;begin
   if p_action='impact' then return clinic_reception.correction_impact(null,p_payload->>'correction',null,p_payload);end if;
   if p_action='context' then return jsonb_build_object('id',p_payload->>'id','source','x');end if;
   if p_action='prepare' then select * into e from clinic_reception.error_reports where id=(p_payload->>'id')::uuid;select * into ap from clinic_reception.appointments where id=e.appointment_id;
     if ap.source=p_payload->>'source' then raise exception 'المصدر ده هو نفس المصدر الحالي';end if;
     insert into clinic_reception.source_fixes(workspace_id,appointment_id,visit_id,old_source,new_source,reason,requested_by) values(e.workspace_id,ap.id,e.visit_id,ap.source,p_payload->>'source',p_payload->>'reason',public.my_admin_id()) returning id into rid;
     update clinic_reception.error_reports set status='sent',correction_kind='source_fix',correction_id=rid where id=e.id;
     return jsonb_build_object('id',e.id,'status','sent','correction_id',rid);end if;
   return jsonb_build_object('passthrough',p_action);end$$;`);
 const as=id=>db.exec(`select set_config('t.me','${id}',false)`);
 const fix=(action,payload)=>one('select public.clinic_reception_source_fix($1,$2,$3::jsonb) r',[LIVE,action,JSON.stringify(payload)]).then(x=>x.r);
 const ret=(action,payload,tok=null)=>one('select public.clinic_finance_own_case_retro($1,$2::jsonb,$3) r',[action,JSON.stringify(payload),tok]).then(x=>x.r);
 const rate=(o,c,r)=>one('select clinic_reception.fee_rate($1,$2,$3) r',[o,c,r]).then(x=>+x.r);
 const today=(await one("select (now() at time zone 'Africa/Cairo')::date::text d, date_trunc('month',(now() at time zone 'Africa/Cairo')::date)::date::text m, (date_trunc('month',(now() at time zone 'Africa/Cairo')::date)::date-1)::text l")); 
 const P=(await one("insert into clinic_reception.patients(name,file_no) values('مريضة تجربة','30111') returning id")).id;
 const prov=async n=>(await one('insert into clinic_reception.providers(workspace_id,name) values($1,$2) returning id',[LIVE,n])).id;
 const DR=await prov('د. نفسية'),DR2=await prov('د. تاني');
 const svc=async n=>(await one('insert into clinic_reception.services(name) values($1) returning id',[n])).id;
 const SESSION=await svc('جلسة علاج نفسي'),ESTE=await svc('استشارة'),KASHF=await svc('كشف استشاري');
 const C=(await one("insert into clinic_finance.doctor_contracts(rate,valid_from) values(60,'2026-11-09') returning id")).id;
 const C2=(await one("insert into clinic_finance.doctor_contracts(doctor_key,rate) values('EMP-2',60) returning id")).id;
 const C3=(await one("insert into clinic_finance.doctor_contracts(doctor_key,rate) values('EMP-3',60) returning id")).id;
 const CF=(await one("insert into clinic_finance.doctor_contracts(doctor_key,rate,fee_kind) values('EMP-4',0,'fixed') returning id")).id;
 const CO=(await one("insert into clinic_finance.doctor_contracts(doctor_key,rate,own_patient_rate) values('EMP-5',60,70) returning id")).id;
 const ag=async c=>(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id,provider_id) values(60,$1,$2) returning id',[c,DR])).id;
 const AG=await ag(C),AG2=await ag(C2);
 const mk=async({src,sv=SESSION,net=1000,a=AG,performer=DR,ref=null,at='now()',paid=null})=>{
   const ap=(await one('insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,source) values($1,$2,$3,$4,$5) returning id',[LIVE,P,performer,sv,src])).id;
   if(ref)await q("update clinic_reception.appointments set referrer_kind='internal',referrer_provider_id=$2,referrer_name='x' where id=$1",[ap,ref]);
   const v=(await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[ap])).id;
   const o=(await one(`insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,price,net_revenue,doctor_fee,agreement_id,provider_id,completed_at) values($1,$2,$3,'completed',$4,$4,$5,$6,$7,${at}) returning id`,[LIVE,v,sv,net,net*0.6,a,performer])).id;
   const inv=(await one('insert into clinic_reception.invoices(visit_id,amount,order_id) values($1,$2,$3) returning id',[v,net,o])).id;
   const j=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'doctor_fee',$2,'استحقاق طبيب',$3) returning id",[LIVE,o,JSON.stringify({provider_id:performer,order_id:o,invoice_id:inv})])).id;
   await q("insert into clinic_reception.journal_lines values($1,'5111',$2,0),($1,'2120',0,$2)",[j,net*0.6]);
   if(paid){const po=(await one('insert into clinic_finance.doctor_payouts(status) values($1) returning id',[paid])).id;await q("insert into clinic_finance.desk_payout_rx values($1,'EMP-1',$2,$3)",[po,inv,net*0.6]);
     if(paid==='approved'){const pj=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'doctor_payout',$2,'صرف',$3) returning id",[LIVE,po,JSON.stringify({provider_id:performer})])).id;
       await q("insert into clinic_reception.journal_lines values($1,'2120',$2,0),($1,'1111',0,$2)",[pj,net*0.6]);}}
   return {a:ap,v,o,inv};};
 const bal=async acc=>+(await one("select clinic_reception.balance($1,$2,'provider_id',$3) b",[LIVE,acc,DR])).b;
 const fee=async o=>+(await one('select doctor_fee f from clinic_reception.orders where id=$1',[o])).f;
 // her cases this month: 457 (session, whatsapp → doctor_referral), 464 (session, already PAID OUT), 456 walk-in
 const v457=await mk({src:'doctor_referral'}),v464=await mk({src:'doctor_referral',net:800,paid:'approved'}),v456=await mk({src:'walk_in'});   // like live: doctor_referral, NO referrer
 const vOld=await mk({src:'doctor_referral',ref:DR,at:`'${today.l} 12:00+02'`});                 // last month — never touched
 const vEste=await mk({src:'doctor_referral',ref:DR,sv:ESTE});                                      // استشارة — normal rate
 const vDr2=await mk({src:'doctor_referral',ref:DR2});                                              // referred by another doctor
 const vOtherC=await mk({src:'doctor_referral',ref:DR,a:AG2});                                      // another contract
 const M1=fs.readFileSync('supabase/migrations/20261210900000_doctor_own_case_rate.sql','utf8'),M2=fs.readFileSync('supabase/migrations/20261210910000_own_case_rate_retro.sql','utf8');
 // the md5 guard needs 20261210900000 first
 await assert.rejects(()=>db.exec(M2),/طبّق 20261210900000/);await db.exec('rollback');
 await db.exec(M1);
 const mid=(await one("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).d;
 assert.equal((await one('select left(md5($1),8) m',[mid])).m,'30c7653c','the fee_rate 20261210900000 leaves');
 await db.exec("create or replace function clinic_reception.fee_rate(p_order uuid,p_contract uuid,p_rate numeric) returns numeric language sql stable as $$select p_rate$$");
 await assert.rejects(()=>db.exec(M2),/fee_rate اتغيرت على السيرفر/);await db.exec('rollback');await db.exec(mid);
 // the referrer first, the normal way (#1361 «تصحيح المصدر» same source path is covered there; here: whatsapp → doctor_referral + doctor)
 assert.deepEqual([await fee(v457.o),await fee(v464.o)],[600,480],'before');
 await db.exec(M2);await assert.rejects(()=>db.exec(M2),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const all0=(await q('select id,doctor_fee from clinic_reception.orders order by id')).rows;
 const j0=+(await one('select count(*) n from clinic_reception.journal')).n;
 // request (accountant)
 await as(A.acc);
 let L=await ret('list',{contract_id:C});assert.equal(L.can_request,true);assert.equal(L.pending,null);assert.equal(L.min_from,today.m);
 assert.deepEqual(L.candidates.map(x=>x.order_id).sort(),[v457.o,v464.o].sort(),'checkboxes: her doctor_referral cases with no referrer (not the walk-in, not one with a referrer)');
 assert.equal((await ret('preview',{contract_id:C,rate:70,effective_from:today.m})).orders.length,0,'no case marked → nothing is her own case yet');
 const OWN=[v457.o,v464.o];
 const bad=async(list,re,msg)=>assert.rejects(()=>ret('preview',{contract_id:C,rate:70,effective_from:today.m,own_case_orders:list}),re,msg);
 await bad([v456.o],/مصدرها مش «تحويل من دكتور»/,'the walk-in cannot be marked (source unchanged by this path)');
 await bad([vDr2.o],/محوِّل تاني/,'another referrer refused');
 await bad([vOtherC.o],/مش من حالات العقد ده/,'another contract refused');
 await bad([vOld.o],/مش من حالات العقد ده/,'last month refused');
 await bad([v457.o,v457.o],/متكررة/,'duplicate refused');
 await bad(['x'],/من القايمة/,'not an id');
 const pv=(await ret('preview',{contract_id:C,rate:70,effective_from:today.m,own_case_orders:OWN})).orders;
 assert.ok(pv.every(x=>x.marked===true),'marked in the preview');
 assert.equal(+(await one("select count(*) n from clinic_reception.appointments where id=any($1) and referrer_kind is not null",[[v457.a,v464.a]])).n,0,'the preview marks nothing for real');
 assert.deepEqual(pv.map(x=>[x.order_id,+x.old_fee,+x.new_fee,x.paid_out]).sort(),[[v457.o,600,700,null],[v464.o,480,560,'approved']].sort(),'preview: only her 2 own cases, 464 flagged paid out');
 assert.equal(+(await one("select count(*) n from clinic_finance.own_case_rate_retro")).n,0,'preview leaves nothing');
 await assert.rejects(()=>ret('request',{contract_id:C,rate:70,effective_from:today.l,reason:'نسبة حالة الدكتورة'}),/من أول الشهر ده بس/);
 await assert.rejects(()=>ret('request',{contract_id:C,rate:70,effective_from:'2099-01-01',reason:'نسبة حالة الدكتورة'}),/لسه ما جاش/);
 await assert.rejects(()=>ret('request',{contract_id:C,rate:150,effective_from:today.m,reason:'نسبة حالة الدكتورة'}),/من 0 لـ 100/);
 await assert.rejects(()=>ret('request',{contract_id:C,rate:70,effective_from:today.m,reason:'لا'}),/اكتب السبب/);
 await assert.rejects(()=>ret('request',{contract_id:CF,rate:70,effective_from:today.m,reason:'نسبة حالة الدكتورة'}),/بالنسبة المئوية بس/);
 await assert.rejects(()=>ret('request',{contract_id:CO,rate:75,effective_from:today.m,reason:'نسبة حالة الدكتورة'}),/فيه نسبة حالة الدكتور بالفعل/);
 const tok='99999999-0000-4000-8000-000000000001';
 const R1=await ret('request',{contract_id:C,rate:70,effective_from:today.m,reason:'قرار المالك: 70% بأثر رجعي',own_case_orders:OWN},tok);assert.equal(R1.status,'pending');
 assert.equal((await ret('request',{contract_id:C,rate:70,effective_from:today.m,reason:'قرار المالك: 70% بأثر رجعي',own_case_orders:OWN},tok)).id,R1.id,'same token = same request');
 assert.deepEqual((await one('select own_case_orders o from clinic_finance.own_case_rate_retro where id=$1',[R1.id])).o.sort(),OWN.slice().sort(),'stored');
 await assert.rejects(()=>ret('request',{contract_id:C,rate:70,effective_from:today.m,reason:'طلب تاني للعقد'}),/فيه طلب أثر رجعي/);
 assert.equal(await rate(v457.o,C,60),60,'pending → still 60');
 await assert.rejects(()=>ret('review',{id:R1.id,approve:true,note:'موافق'}),/ليس لديك صلاحية/,'the accountant cannot review');
 // maker ≠ checker: the financial manager files on C2 and cannot approve it; the owner can approve his own (existing contracts exception)
 await as(A.fin);const R2=await ret('request',{contract_id:C2,rate:70,effective_from:today.m,reason:'طلب للتجربة'});
 await assert.rejects(()=>ret('review',{id:R2.id,approve:true,note:'موافق'}),/إنت اللي طلبته/);
 await assert.rejects(()=>ret('review',{id:R2.id,approve:false,note:'مش مطلوب'}),/إنت اللي طلبته/,'rejecting own refused too');
 await as(A.gm);assert.equal((await ret('review',{id:R2.id,approve:false,note:'مش مطلوب'})).status,'rejected');
 await as(A.own);const R3=await ret('request',{contract_id:C3,rate:70,effective_from:today.m,reason:'المالك بنفسه'});
 assert.equal((await ret('review',{id:R3.id,approve:false,note:'تجربة'})).status,'rejected','owner reviews his own (existing exception)');
 assert.match((await one('select review_note n from clinic_finance.own_case_rate_retro where id=$1',[R3.id])).n,/^اعتماد استثنائي من المالك/);
 assert.equal(+(await one("select count(*) n from clinic_finance.audit where action='own_case_retro_owner_self_review'")).n,1);
 // the cancel path
 await as(A.acc);const RC=await ret('request',{contract_id:C3,rate:70,effective_from:today.m,reason:'هسحبه تاني'});
 await as(A.fin);await assert.rejects(()=>ret('cancel',{id:RC.id}),/اللي طلب بس/);await as(A.acc);assert.equal((await ret('cancel',{id:RC.id})).status,'cancelled');
 // the financial manager sees the pending one with its orders and approves
 await as(A.fin);L=await ret('list',{contract_id:C});assert.equal(L.pending.id,R1.id);assert.equal(L.pending.orders.length,2);assert.equal(L.can_request,false);
 const AP=await ret('review',{id:R1.id,approve:true,note:'قرار المالك'});
 assert.deepEqual(AP.marked.map(x=>x.order_id).sort(),OWN.slice().sort(),'both bookings marked on approval');
 assert.equal(+(await one("select count(*) n from clinic_reception.appointments where id=any($1) and referrer_kind='internal' and referrer_provider_id=$2 and referrer_by=$3",[[v457.a,v464.a],DR,A.fin])).n,2);
 assert.equal(+(await one("select count(*) n from clinic_reception.audit where action='own_case_retro_referrer' and actor_id=$1 and detail->>'retro'=$2",[A.fin,R1.id])).n,2,'audited under the request');
 assert.equal((await one('select referrer_kind k from clinic_reception.appointments where id=$1',[v456.a])).k,null,'walk-in untouched');
 assert.equal(AP.status,'approved');assert.equal(+AP.total_diff,180);
 assert.deepEqual(AP.fees.map(x=>[x.order_id,+x.old_fee,+x.new_fee]),[[v457.o,600,700]]);
 assert.deepEqual(AP.paid_out.map(x=>[x.order_id,+x.old_fee,+x.new_fee,x.payout]),[[v464.o,480,560,'approved']]);assert.match(AP.paid_out[0].note,/يتصرف في الصرف الجاي/);
 assert.deepEqual([await fee(v457.o),await fee(v464.o),await fee(v456.o)],[700,560,600],'457 / 464 up, walk-in 456 unchanged');
 const all1=(await q('select id,doctor_fee from clinic_reception.orders order by id')).rows;
 assert.deepEqual(all1.filter((r,i)=>+r.doctor_fee!==+all0[i].doctor_fee).map(r=>r.id).sort(),[v457.o,v464.o].sort(),'exactly 2 orders changed');
 const jl=(await q("select f.order_id,sum(l.debit) filter (where l.account='5111') d,sum(l.credit) filter (where l.account='2120') c,min(j.dimensions::text) dims from clinic_reception.own_case_retro_fees f join clinic_reception.journal j on j.source='doctor_fee_retro_rate' and j.source_id=f.id join clinic_reception.journal_lines l on l.entry_id=j.id group by f.order_id")).rows;
 assert.deepEqual(jl.map(r=>[r.order_id,+r.d,+r.c]).sort(),[[v457.o,100,100],[v464.o,80,80]].sort(),'Dr 5111 / Cr 2120 per order');
 assert.ok(jl.every(r=>JSON.parse(r.dims).invoice_id),'original dimensions (invoice) kept');
 assert.deepEqual((await q('select order_id,paid_out from clinic_reception.own_case_retro_fees order by paid_out nulls first')).rows.map(r=>r.paid_out),[null,'approved']);
 assert.equal(+(await one("select count(*) n from clinic_reception.audit where action='own_case_retro_fee'")).n,2);
 // the rate from now on: own case 70, walk-in / استشارة / another doctor / last month / other contract 60
 assert.deepEqual([await rate(v456.o,C,60),await rate(vEste.o,C,60),await rate(vDr2.o,C,60),await rate(vOtherC.o,C2,60),await fee(vOld.o)],[60,60,60,60,600]);
 assert.equal(await rate(vOld.o,C,60),60,'executed before effective_from → 60');
 const vNew=await mk({src:'doctor_referral',ref:DR});assert.equal(await rate(vNew.o,C,60),70,'a new own case of the contract → 70');
 await assert.rejects(()=>ret('review',{id:R1.id,approve:true,note:'تاني'}),/مش مستني/,'once');
 // a LOWER retro rate on an already paid-out case → the debt pattern (2120 then 1194)
 const C9=(await one("insert into clinic_finance.doctor_contracts(doctor_key,rate) values('EMP-9',60) returning id")).id,AG9=await ag(C9);
 const vLow=await mk({src:'doctor_referral',a:AG9,paid:'approved'});
 const owed=-(await bal('2120'));
 // … filed AND approved by the owner alone (the existing contracts exception), marking the case on the request
 await as(A.own);const RL=await ret('request',{contract_id:C9,rate:50,effective_from:today.m,reason:'نسبة أقل للتجربة',own_case_orders:[vLow.o]});
 const ALw=await ret('review',{id:RL.id,approve:true,note:'موافق'});
 const rl=await one('select requested_by,reviewed_by,review_note from clinic_finance.own_case_rate_retro where id=$1',[RL.id]);
 assert.deepEqual([rl.requested_by,rl.reviewed_by],[A.own,A.own]);assert.match(rl.review_note,/^اعتماد استثنائي من المالك/);
 assert.equal((await one("select referrer_by b from clinic_reception.appointments where id=$1",[vLow.a])).b,A.own,'marked by the owner');
 assert.equal(+ALw.paid_out[0].new_fee,500);assert.equal(+ALw.paid_out[0].diff,-100);assert.match(ALw.paid_out[0].note,/يتخصم من صرفه الجاي/);
 assert.equal(+ALw.paid_out[0].receivable,Math.max(0,100-Math.max(owed,0)),'what is not owed any more → 1194');
 // live test + ops dry-run carry both bodies verbatim; exact rollback; re-apply
 const body=t=>t.slice(t.indexOf('begin;\n')+7,t.lastIndexOf('commit;')).trim();
 const LT=fs.readFileSync('tests/own-case-rate-retro-live-rollback.sql','utf8');
 assert.ok(!LT.includes('>>> prerequisite'),'live test: 20261210900000 is live, no prerequisite body');assert.equal(LT.slice(LT.indexOf('-- >>> body >>>')+15,LT.indexOf('-- <<< body <<<')).trim(),body(M2),'live body verbatim');assert.match(LT.trim(),/rollback;$/);
 const OD=fs.readFileSync('supabase/ops/20261210_dr_case_rate_retro2_dryrun.sql','utf8');
 assert.equal(OD.slice(OD.indexOf('-- >>> body 1 >>>')+17,OD.indexOf('-- <<< body 1 <<<')).trim(),body(M1),'ops body 1');
 assert.equal(OD.slice(OD.indexOf('-- >>> body 2 >>>')+17,OD.indexOf('-- <<< body 2 <<<')).trim(),body(M2),'ops body 2');assert.match(OD.trim(),/rollback;$/);
 assert.match(fs.readFileSync('supabase/ops/20261210_dr_case_rate_retro2_apply.sql','utf8'),/DO NOT RUN/);
 for(const f of ['supabase/ops/20261210_dr_case_rate_retro_owner_dryrun.sql']){const t=fs.readFileSync(f,'utf8');
   assert.ok(!t.includes('-- >>> body 1 >>>')&&t.includes("طبّق 20261210900000_doctor_own_case_rate الأول"),f+': 20261210900000 is live — no body 1, refuse if missing');
   assert.equal(t.slice(t.indexOf('-- >>> body 2 >>>')+17,t.indexOf('-- <<< body 2 <<<')).trim(),body(M2),f+' body 2');assert.match(t.trim(),/rollback;$/);}
 {const t=fs.readFileSync('supabase/ops/20261210_dr_case_rate_retro_owner_apply.sql','utf8');assert.match(t,/DO NOT RUN/);assert.match(t,/ssmpd\.owner_confirmed/);assert.match(t.trim(),/commit;$/);
  assert.ok(!/-- >>> body/.test(t),'apply needs the migrations applied, carries no body');}
 await db.exec(fs.readFileSync('supabase/rollbacks/20261210910000_own_case_rate_retro.rollback.sql','utf8'));
 assert.equal((await one("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).d,mid,'fee_rate byte-for-byte');
 assert.equal((await one("select to_regprocedure('public.clinic_finance_own_case_retro(text,jsonb,uuid)') r")).r,null);
 assert.equal(await rate(vNew.o,C,60),60);
 assert.equal(+(await one('select count(*) n from clinic_finance.own_case_rate_retro')).n>0,true,'records kept');
 await db.exec(M2);assert.equal(await rate(vNew.o,C,60),70,'re-apply (approved row kept)');
 console.log('PASS own case rate retro: candidates + own_case_orders marking (walk-in / other referrer / other contract / last month / duplicate refused, preview marks nothing, approval marks + audits), request (accountant) with month / future / rate / reason / contract guards, preview rolled back, token idempotent, maker ≠ checker (owner exception only), cancel, FM approves → only her 2 own cases this month re-feed 600→700 and 480→560 (paid-out one listed apart), Dr 5111 / Cr 2120, exactly 2 orders changed, walk-in / استشارة / other doctor / last month / other contract untouched, lower rate on a paid-out case → 1194 debt, md5 guard, exact rollback + re-apply.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});