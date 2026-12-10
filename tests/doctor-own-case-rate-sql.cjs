// ci:fast
// 20261210900000 «نسبة حالة الدكتور نفسه» على الجلسات + «الدكتور صاحب الحالة» في «تصحيح المصدر» (owner 2026-12-10).
// PGlite with the REAL «تصحيح المصدر» base (20261202210000), the REAL refee (20261206560000), the REAL fee_rate (20261202230000),
// a pass-through stand-in for the age-gate wrapper (20261206700000) and a small stand-in of clinic_finance_corrections.
// Checks: a «كشف» own_patient case unchanged (70) and a center case unchanged (60) before/after; a doctor_referral SESSION whose center
// referrer = the performer → own rate; another doctor's referral / an external referrer / a contract without own rate / استشارة / متابعة
// → normal; «تصحيح المصدر» → doctor_referral needs the doctor; a different user approves → the booking's referrer is the doctor, the fee
// is recalculated (Dr 5111 / Cr 2120 + source_fix_fees); a request that KEEPS doctor_referral and only sets the doctor; the accountant's
// corrections path (different + same source); the md5 guard refuses a drifted fee_rate; exact rollback + re-apply.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const A={acc:'00000000-0000-0000-0000-0000000000a1',fin:'00000000-0000-0000-0000-0000000000f1',sys:'00000000-0000-0000-0000-0000000000c1'};
 const LIVE='11111111-1111-1111-1111-111111111111';
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,email text,active boolean default true);
  insert into public.admins(id,name) values('${A.acc}','المحاسب'),('${A.fin}','المدير المالي'),('${A.sys}','الحجز التلقائي');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable as $$select false$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select case when p='review' then current_setting('t.me',true)='${A.fin}' else true end$$;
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
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),visit_id uuid,amount numeric);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,status text,payload jsonb);
  create table clinic_reception.attributions(appointment_id uuid primary key,source text);
  create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text,external_id text,official_booking_id text,appointment_id uuid,updated_at timestamptz default now());
  create table clinic_reception.masa_bookings(official_booking_id text primary key,booking_method_id int,source_kind text);
  create function clinic_reception.masa_source_group(p_id int,p_kind text) returns text language sql immutable as $$select coalesce(p_kind,'unknown')$$;
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$begin return jsonb_build_object('ok',p_action);end$$;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$select jsonb_build_object('visible',true,'requests','[]'::jsonb,'counts',jsonb_build_object('requests',0,'total',0))$$;
  create table clinic_finance.month_end_parties(key text primary key,percent numeric);insert into clinic_finance.month_end_parties values('vezeeta',25);
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),rate numeric,fee_kind text not null default 'percent',own_patient_rate numeric);
  create table clinic_reception.doctor_agreements(id uuid primary key default gen_random_uuid(),rate numeric,finance_contract_id uuid);
  create table clinic_reception.orders(id uuid primary key default gen_random_uuid(),workspace_id uuid,visit_id uuid,service_id uuid,status text,price numeric,quantity numeric default 1,discount numeric default 0,
    net_revenue numeric,doctor_fee numeric,agreement_id uuid,provider_id uuid);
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
 const cor=(action,payload)=>one('select public.clinic_finance_corrections($1,$2::jsonb,null) r',[action,JSON.stringify(payload)]).then(x=>x.r);
 const rate=(o,c,r)=>one('select clinic_reception.fee_rate($1,$2,$3) r',[o,c,r]).then(x=>+x.r);
 const P=(await one("insert into clinic_reception.patients(name,file_no) values('مريضة تجربة','30111') returning id")).id;
 const prov=async n=>(await one('insert into clinic_reception.providers(workspace_id,name) values($1,$2) returning id',[LIVE,n])).id;
 const DR=await prov('د. نفسية'),DR2=await prov('د. تاني');
 const svc=async n=>(await one('insert into clinic_reception.services(name) values($1) returning id',[n])).id;
 const KASHF=await svc('كشف استشاري'),SESSION=await svc('جلسة علاج نفسي'),ESTE=await svc('استشارة'),FOLLOW=await svc('متابعة'),SFOLLOW=await svc('جلسة متابعة');
 const C70=(await one("insert into clinic_finance.doctor_contracts(rate,own_patient_rate) values(60,70) returning id")).id,CN=(await one("insert into clinic_finance.doctor_contracts(rate) values(60) returning id")).id;
 const AG=(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id) values(60,$1) returning id',[C70])).id,AGN=(await one('insert into clinic_reception.doctor_agreements(rate,finance_contract_id) values(60,$1) returning id',[CN])).id;
 // an executed visit: net 1000 (or 800), fee 60% posted 5111 → 2120
 const mk=async({src,sv=SESSION,net=1000,ag=AG,performer=DR,owner=null,ref=null,ext=false})=>{
   const a=(await one('insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,source,patient_owner_provider_id) values($1,$2,$3,$4,$5,$6) returning id',[LIVE,P,performer,sv,src,owner])).id;
   if(ref)await q("update clinic_reception.appointments set referrer_kind='internal',referrer_provider_id=$2,referrer_name='x' where id=$1",[a,ref]);
   if(ext)await q("update clinic_reception.appointments set referrer_kind='external',referrer_name='دكتور من بره' where id=$1",[a]);
   const v=(await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[a])).id;await q('insert into clinic_reception.invoices(visit_id,amount) values($1,$2)',[v,net]);
   const o=(await one("insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,price,net_revenue,doctor_fee,agreement_id,provider_id) values($1,$2,$3,'completed',$4,$4,$5,$6,$7) returning id",[LIVE,v,sv,net,net*0.6,ag,performer])).id;
   const j=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'doctor_fee',$2,'استحقاق طبيب',$3) returning id",[LIVE,o,JSON.stringify({provider_id:performer,order_id:o})])).id;
   await q("insert into clinic_reception.journal_lines values($1,'5111',$2,0),($1,'2120',0,$2)",[j,net*0.6]);return {a,v,o};};
 const bal=async acc=>+(await one("select clinic_reception.balance($1,$2,'provider_id',$3) b",[LIVE,acc,DR])).b;
 const xOwnK=await mk({src:'own_patient',sv:KASHF,owner:DR}),xCtr=await mk({src:'phone',sv:KASHF});
 const xRefS=await mk({src:'doctor_referral',ref:DR}),xRefOther=await mk({src:'doctor_referral',ref:DR2}),xExt=await mk({src:'doctor_referral',ext:true});
 const xRefNoRate=await mk({src:'doctor_referral',ref:DR,ag:AGN}),xRefEste=await mk({src:'doctor_referral',ref:DR,sv:ESTE}),xRefFol=await mk({src:'doctor_referral',ref:DR,sv:FOLLOW}),xRefSF=await mk({src:'doctor_referral',ref:DR,sv:SFOLLOW});
 const xOwnS=await mk({src:'own_patient',owner:DR});
 // BEFORE: own كشف 70, center 60, a doctor_referral session 60, an own_patient session 60 (كشف فقط)
 assert.deepEqual([await rate(xOwnK.o,C70,60),await rate(xCtr.o,C70,60),await rate(xRefS.o,C70,60),await rate(xOwnS.o,C70,60)],[70,60,60,60],'before');
 // the md5 guard: a drifted fee_rate is refused, nothing changes
 const M=fs.readFileSync('supabase/migrations/20261210900000_doctor_own_case_rate.sql','utf8');
 const live=(await one("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).d;
 await db.exec("create or replace function clinic_reception.fee_rate(p_order uuid,p_contract uuid,p_rate numeric) returns numeric language sql stable as $$select p_rate$$");
 await assert.rejects(()=>db.exec(M),/fee_rate اتغيرت على السيرفر/);await db.exec('rollback');
 await db.exec(live);assert.equal((await one("select left(md5(pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure)),8) m")).m,'77ee88f7','PGlite hashes the 20261202230000 body like the live server');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // AFTER
 assert.equal(await rate(xOwnK.o,C70,60),70,'own_patient كشف unchanged (70)');
 assert.equal(await rate(xCtr.o,C70,60),60,'center case unchanged (60)');
 assert.equal(await rate(xRefS.o,C70,60),70,'doctor_referral session, referrer = performer → own rate');
 assert.equal(await rate(xOwnS.o,C70,60),70,'own_patient session → own rate too («الجلسات كمان»)');
 assert.equal(await rate(xRefOther.o,C70,60),60,'referral by ANOTHER doctor → normal');
 assert.equal(await rate(xExt.o,C70,60),60,'external referrer → normal');
 assert.equal(await rate(xRefNoRate.o,CN,60),60,'contract without own_patient_rate → normal');
 assert.deepEqual([await rate(xRefEste.o,C70,60),await rate(xRefFol.o,C70,60),await rate(xRefSF.o,C70,60)],[60,60,60],'استشارة / متابعة / «جلسة متابعة» → normal');

 // «تصحيح المصدر»: whatsapp → doctor_referral (net 1000, fee 600 → 700) and a second (net 800, 480 → 560)
 const v1=await mk({src:'whatsapp'}),v2=await mk({src:'whatsapp',net:800});
 await as(A.acc);
 assert.deepEqual((await fix('case_doctors',{})).doctors.map(x=>x.name).sort(),['د. تاني','د. نفسية'].sort(),'the searchable list');
 await assert.rejects(()=>fix('request',{appointment_id:v1.a,source:'doctor_referral',reason:'حالة الدكتورة'}),/اختار الدكتور صاحب الحالة/,'doctor required');
 await assert.rejects(()=>fix('request',{appointment_id:v1.a,source:'doctor_referral',reason:'حالة الدكتورة',case_provider_id:'99999999-9999-9999-9999-999999999999'}),/من القايمة/);
 const f1=(await fix('request',{appointment_id:v1.a,source:'doctor_referral',reason:'حالة الدكتورة',case_provider_id:DR})).id;
 const s1=await one('select case_provider_id,reason from clinic_reception.source_fixes where id=$1',[f1]);
 assert.equal(s1.case_provider_id,DR);assert.match(s1.reason,/الدكتور صاحب الحالة: د. نفسية/,'the approver sees the doctor');
 const fw=(await fix('request',{appointment_id:xCtr.a,source:'walk_in',reason:'حضور',case_provider_id:DR})).id;
 assert.equal((await one('select case_provider_id from clinic_reception.source_fixes where id=$1',[fw])).case_provider_id,null,'ignored for other sources');
 await assert.rejects(()=>fix('approve',{id:f1}),/مينفعش تعتمد طلب إنت اللي طلبته|للمدير المالي/,'maker ≠ checker');
 const owedBefore=await bal('2120');
 await as(A.fin);let R=await fix('approve',{id:f1});
 assert.equal(R.status,'approved');assert.equal(R.case_provider_id,DR);
 assert.deepEqual([+R.fees[0].old_fee,+R.fees[0].new_fee],[600,700],'600 → 700');
 const ap1=await one('select source,referrer_kind,referrer_provider_id,referrer_name,referrer_by from clinic_reception.appointments where id=$1',[v1.a]);
 assert.deepEqual([ap1.source,ap1.referrer_kind,ap1.referrer_provider_id,ap1.referrer_name,ap1.referrer_by],['doctor_referral','internal',DR,'د. نفسية',A.fin]);
 const jr=await one("select sum(l.debit) filter (where l.account='5111') d,sum(l.credit) filter (where l.account='2120') c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id join clinic_reception.source_fix_fees f on f.id=j.source_id where j.source='doctor_fee_source_fix' and f.fix_id=$1",[f1]);
 assert.deepEqual([+jr.d,+jr.c],[100,100],'Dr 5111 / Cr 2120 100');
 assert.equal(await bal('2120'),owedBefore-100,'owed to the doctor +100');
 const sf=await one('select old_rate,new_rate,old_source,new_source from clinic_reception.source_fix_fees where fix_id=$1',[f1]);assert.deepEqual([+sf.old_rate,+sf.new_rate,sf.old_source,sf.new_source],[60,70,'whatsapp','doctor_referral']);
 assert.ok((await q("select 1 from clinic_reception.audit where action='source_fix_case_doctor' and entity_id=$1",[v1.a])).rows.length===1,'audited');
 // already doctor_referral (approved earlier without a doctor): a request that only sets the doctor → 480 → 560
 await as(A.acc);const f0=(await fix('request',{appointment_id:v2.a,source:'doctor_referral',reason:'المصدر بس',case_provider_id:DR2})).id;
 await as(A.fin);await fix('approve',{id:f0});   // referrer = another doctor: fee stays 480
 assert.equal(+(await one('select doctor_fee f from clinic_reception.orders where id=$1',[v2.o])).f,480,'another doctor → no change');
 await as(A.acc);
 await assert.rejects(()=>fix('request',{appointment_id:v2.a,source:'doctor_referral',reason:'نفس الدكتور',case_provider_id:DR2}),/متسجل عليها بالفعل/,'same doctor again refused');
 const f2=(await fix('request',{appointment_id:v2.a,source:'doctor_referral',reason:'الحالة حالتها هي',case_provider_id:DR})).id;
 await assert.rejects(()=>fix('request',{appointment_id:v2.a,source:'doctor_referral',reason:'تاني',case_provider_id:DR}),/مستني الاعتماد/);
 await as(A.fin);R=await fix('approve',{id:f2});assert.deepEqual([+R.fees[0].old_fee,+R.fees[0].new_fee],[480,560],'same source, doctor set → 480 → 560');
 // a fix without a doctor (filed before this file) still approves; reject / cancel unchanged
 await as(A.acc);const fz=(await fix('request',{appointment_id:xExt.a,source:'phone',reason:'تليفون'})).id;await as(A.fin);assert.equal((await fix('reject',{id:fz,note:'لأ مش كده'})).status,'rejected');

 // the accountant's corrections: impact + prepare need the doctor; different source and same source
 const v3=await mk({src:'whatsapp'}),v4=await mk({src:'doctor_referral'});
 const rep=async x=>(await one("insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id) values($1,$2,$3) returning id",[LIVE,x.a,x.v])).id;
 const e3=await rep(v3),e4=await rep(v4);
 await as(A.acc);
 const ctx=await cor('context',{id:e3});assert.equal(ctx.case_doctors.length,2);assert.equal(ctx.case_provider_id,null);
 await assert.rejects(()=>cor('impact',{id:e3,correction:'source_fix',source:'doctor_referral',subject_id:v3.a}),/اختار الدكتور صاحب الحالة/);
 const imp=await cor('impact',{id:e3,correction:'source_fix',source:'doctor_referral',subject_id:v3.a,case_provider_id:DR});
 assert.ok(imp.lines.some(l=>l.key==='case_doctor'&&l.after==='د. نفسية'),'impact shows the doctor');
 assert.deepEqual(await cor('impact',{correction:'service_void',subject_id:v3.a}),{kind:'service_void',credit:0,lines:[{key:'source',after:null}]},'other corrections untouched');
 await assert.rejects(()=>cor('prepare',{id:e3,correction:'source_fix',source:'doctor_referral',reason:'حالة الدكتورة'}),/اختار الدكتور صاحب الحالة/);
 const p3=await cor('prepare',{id:e3,correction:'source_fix',source:'doctor_referral',reason:'حالة الدكتورة',case_provider_id:DR});
 assert.equal((await one('select case_provider_id from clinic_reception.source_fixes where id=$1',[p3.correction_id])).case_provider_id,DR);
 const p4=await cor('prepare',{id:e4,correction:'source_fix',source:'doctor_referral',reason:'الحالة حالتها هي',case_provider_id:DR});
 assert.equal(p4.status,'sent');const e4r=await one('select status,correction_id,correction_kind,history from clinic_reception.error_reports where id=$1',[e4]);
 assert.deepEqual([e4r.status,e4r.correction_id,e4r.correction_kind,e4r.history.length],['sent',p4.correction_id,'source_fix',1],'same source filed through the report');
 await as(A.fin);R=await fix('approve',{id:p4.correction_id});assert.deepEqual([+R.fees[0].old_fee,+R.fees[0].new_fee],[600,700]);
 assert.deepEqual(await cor('log',{}),{passthrough:'log'},'other actions pass through');

 // the live test carries the body verbatim; exact rollback; re-apply
 const LIVEF=fs.readFileSync('tests/doctor-own-case-rate-live-rollback.sql','utf8'),body=M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim();
 for(const f of ['tests/doctor-own-case-rate-live-rollback.sql','supabase/ops/20261210_dr_case_rate_retro_dryrun.sql']){const t=fs.readFileSync(f,'utf8');assert.equal(t.slice(t.indexOf('-- >>> body >>>')+15,t.indexOf('-- <<< body <<<')).trim(),body,f+' body verbatim');assert.match(t.trim(),/rollback;$/);}
 const lb=LIVEF.slice(LIVEF.indexOf('-- >>> body >>>')+15,LIVEF.indexOf('-- <<< body <<<')).trim();assert.equal(lb,body,'live body verbatim');assert.match(LIVEF.trim(),/rollback;$/);
 await db.exec(fs.readFileSync('supabase/rollbacks/20261210900000_doctor_own_case_rate.rollback.sql','utf8'));
 assert.equal((await one("select pg_get_functiondef('clinic_reception.fee_rate(uuid,uuid,numeric)'::regprocedure) d")).d,live,'fee_rate byte-for-byte');
 assert.equal(await rate(xRefS.o,C70,60),60);
 assert.equal((await one("select to_regprocedure('clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)') r")).r,null);
 assert.equal((await one("select to_regprocedure('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)') r")).r,null);
 assert.equal((await one("select count(*)::int n from pg_proc where proname='clinic_finance_corrections'")).n,1);
 await as(A.acc);await assert.rejects(()=>fix('request',{appointment_id:v4.a,source:'doctor_referral',reason:'نفس المصدر'}),/نفس المصدر الحالي/,'base behaviour back');
 await db.exec(M);assert.equal(await rate(xRefS.o,C70,60),70,'re-apply');
 console.log('PASS doctor own case rate: كشف own/center unchanged, doctor_referral session → own rate, other doctor / external / no own rate / استشارة / متابعة normal, source fix doctor field (required, stored, approved by another user → referrer + refee 600→700 Dr 5111/Cr 2120 + source_fix_fees), same-source doctor-only request 480→560, corrections path, md5 guard, exact rollback + re-apply.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
