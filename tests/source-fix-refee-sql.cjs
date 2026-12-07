// ci:fast
// «صلّح تصحيح المصدر» (owner 2026-12-06; mig 20261206560000). PGlite with the 20261202210000 function (real) + stubs of the fee pieces.
// Checks: scope 'all' lists a visit of ANY source (search required) with its current source; the default list is unchanged; approve on an
// EXECUTED visit «كلينك»(walk_in) → فيزيتا: fee 300 → 225 (600, 25% platform share off the كشف, 50%) through the journal
// (Dr 2120 / Cr 5111), the part already paid out → Dr 1194; فيزيتا → walk_in raises it back (Dr 5111 / Cr 2120); non-executed visit:
// source only; a posted hand-typed referral blocks a move TO a platform; the platform audit flag; reception cannot approve; rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const A={rec:'00000000-0000-0000-0000-0000000000a1',rec2:'00000000-0000-0000-0000-0000000000a2',fin:'00000000-0000-0000-0000-0000000000f1',sys:'00000000-0000-0000-0000-0000000000c1'};
 const LIVE='11111111-1111-1111-1111-111111111111',TRIAL='22222222-2222-2222-2222-222222222222';
 await db.exec(`create role authenticated;create role anon;create role service_role;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text,email text,active boolean default true);
  insert into public.admins(id,name) values('${A.rec}','مازن'),('${A.rec2}','سارة'),('${A.fin}','المدير المالي'),('${A.sys}','الحجز التلقائي');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select current_setting('t.me',true)='${A.fin}'$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text);insert into clinic_reception.workspaces values('${LIVE}','live'),('${TRIAL}','trial');
  create function clinic_reception.access(p_workspace uuid,p_action text) returns uuid language plpgsql as $$begin
    if current_setting('t.me',true)='${A.fin}' and p_action='book' then raise exception 'ليس لديك صلاحية';end if;return public.my_admin_id();end$$;
  create function clinic_reception.cairo_day(t timestamptz) returns date language sql immutable as $$select (t at time zone 'Africa/Cairo')::date$$;
  create table clinic_reception.auto_book_settings(id boolean primary key default true,system_admin_id uuid);insert into clinic_reception.auto_book_settings values(true,'${A.sys}');
  create table clinic_reception.patients(id uuid primary key default gen_random_uuid(),name text,file_no text,phone text default '');
  create table clinic_reception.providers(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.services(id uuid primary key default gen_random_uuid(),name text);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,provider_id uuid,service_id uuid,starts_at timestamptz default '2026-11-20 10:00+02',status text default 'completed',source text not null default 'unknown',source_evidence text default 'unknown');
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),appointment_id uuid unique,visit_no bigint generated always as identity);
  create table clinic_reception.invoices(id uuid primary key default gen_random_uuid(),visit_id uuid,amount numeric);
  create table clinic_reception.requests(id uuid primary key default gen_random_uuid(),workspace_id uuid,kind text,status text,payload jsonb);
  create table clinic_reception.attributions(appointment_id uuid primary key,source text);
  create table clinic_reception.audit(id bigint generated always as identity,workspace_id uuid,actor_id uuid not null,action text,entity_id uuid,detail jsonb);
  create table clinic_reception.external_bookings(id uuid primary key default gen_random_uuid(),source text,external_id text,official_booking_id text,appointment_id uuid,updated_at timestamptz default now());
  create table clinic_reception.masa_bookings(official_booking_id text primary key,booking_method_id int,source_kind text);
  create function clinic_reception.masa_source_group(p_id int,p_kind text) returns text language sql immutable as $$select coalesce(p_kind,case p_id when 6 then 'vezeeta' when 11 then 'clinido' end,'unknown')$$;
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$
   declare v uuid;begin if p_action in ('book','walk_in') then insert into clinic_reception.appointments(workspace_id,status,source) values(p_workspace,'booked',coalesce(p_payload->>'source','unknown')) returning id into v;return jsonb_build_object('id',v);end if;
   return jsonb_build_object('ok',p_action);end$$;
  grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;
  create function public.clinic_review_inbox() returns jsonb language sql stable as $$select jsonb_build_object('visible',true,'requests','[{"source":"rx_request","id":"x","mine":false}]'::jsonb,'counts',jsonb_build_object('requests',1,'total',3))$$;
  grant execute on function public.clinic_review_inbox() to authenticated;
  create function public.inner_caller(p_ws uuid) returns jsonb language plpgsql as $$begin return public.clinic_reception_command(p_ws,'book','{}'::jsonb,gen_random_uuid());end$$;`);

 await db.exec(`create table clinic_finance.month_end_parties(key text primary key,percent numeric);insert into clinic_finance.month_end_parties values('vezeeta',25),('clinidu',25),('akshef',25),('kafaret',25);
  create table clinic_finance.platform_audits(id uuid primary key default gen_random_uuid(),party text,from_month date,to_month date,status text);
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
  -- stub of the production rule (20261126200000 + 20261202250000): the platform's share of its own booked كشف
  create function clinic_reception.platform_cut(p_order uuid,p_net numeric) returns numeric language sql stable as $$
   select coalesce((select round(p_net*q.percent/100,2) from clinic_reception.orders o join clinic_reception.visits v on v.id=o.visit_id join clinic_reception.appointments a on a.id=v.appointment_id
     join clinic_reception.services s on s.id=o.service_id join clinic_finance.month_end_parties q on q.key=a.source and q.percent is not null
     where o.id=p_order and o.service_id=a.service_id and s.name like 'كشف%'),0)$$;
  create function clinic_reception.fee_rate(p_order uuid,p_contract uuid,p_rate numeric) returns numeric language sql stable as $$select p_rate$$;`);
 const as=id=>db.exec(`select set_config('t.me','${id}',false)`);
 const fix=(action,payload,ws=LIVE)=>one('select public.clinic_reception_source_fix($1,$2,$3::jsonb) r',[ws,action,JSON.stringify(payload)]).then(x=>x.r);
 await db.exec(fs.readFileSync('supabase/migrations/20261202210000_booking_source_required.sql','utf8'));
 const M=fs.readFileSync('supabase/migrations/20261206560000_source_fix_any_visit_refee.sql','utf8');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const P=(await one("insert into clinic_reception.patients(name,file_no) values('عزة تجربة','20777') returning id")).id;
 const PR=(await one("insert into clinic_reception.providers(name) values('د. تجربة') returning id")).id;
 const K=(await one("insert into clinic_reception.services(name) values('كشف الاستشاري') returning id")).id;
 const AG=(await one('insert into clinic_reception.doctor_agreements(rate) values(50) returning id')).id;
 // an executed visit: كشف 600, fee 300 posted (5111 → 2120)
 const mk=async(src,exec=true)=>{const a=(await one('insert into clinic_reception.appointments(workspace_id,patient_id,provider_id,service_id,source) values($1,$2,$3,$4,$5) returning id',[LIVE,P,PR,K,src])).id;
   const v=(await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[a])).id;await q('insert into clinic_reception.invoices(visit_id,amount) values($1,600)',[v]);
   const o=(await one("insert into clinic_reception.orders(workspace_id,visit_id,service_id,status,price,net_revenue,doctor_fee,agreement_id,provider_id) values($1,$2,$3,$4,600,600,$5,$6,$7) returning id",[LIVE,v,K,exec?'completed':'ordered',exec?300:0,AG,PR])).id;
   if(exec){const j=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'doctor_fee',$2,'استحقاق طبيب',$3) returning id",[LIVE,o,JSON.stringify({provider_id:PR,order_id:o})])).id;
     await q("insert into clinic_reception.journal_lines values($1,'5111',300,0),($1,'2120',0,300)",[j]);}return {a,v,o};};
 const bal=async acc=>+(await one("select clinic_reception.balance($1,$2,'provider_id',$3) b",[LIVE,acc,PR])).b;
 const x1=await mk('walk_in');
 // 1) any visit: scope 'all' (search required), default list unchanged
 await as(A.rec);
 assert.equal((await fix('list',{})).rows.length,0,'default list = «غير معروف» only (unchanged)');
 let L=await fix('list',{scope:'all'});assert.equal(L.need_q,true);assert.equal(L.rows.length,0,'search required');
 L=await fix('list',{scope:'all',q:'عزة'});assert.equal(L.rows.length,1);assert.deepEqual([L.rows[0].source,L.rows[0].source_label,L.rows[0].appointment_id],['walk_in','حضور مباشر',x1.a]);
 // 2) walk_in → vezeeta on an EXECUTED visit: 300 → 225; 50 already paid out → 25 back to 2120 is enough? (liability 300 → 75 needed)
 const f1=(await fix('request',{appointment_id:x1.a,source:'vezeeta',reason:'المريضة حجزت من فيزيتا'})).id;
 await assert.rejects(()=>fix('approve',{id:f1}),/للمدير المالي/,'reception cannot approve');
 await as(A.fin);let R=await fix('approve',{id:f1});
 assert.equal(R.status,'approved');assert.equal(R.fees.length,1);assert.deepEqual([+R.fees[0].old_fee,+R.fees[0].new_fee,+R.fees[0].receivable],[300,225,0]);assert.equal(R.platform_audit_closed,false);
 assert.equal(+(await one('select doctor_fee f from clinic_reception.orders where id=$1',[x1.o])).f,225);
 assert.equal(await bal('2120'),-225,'performer owed 225 now');
 const jr=(await one("select j.actor_id,j.dimensions,sum(l.debit) filter (where l.account='2120') d,sum(l.credit) filter (where l.account='5111') c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id where j.source='doctor_fee_source_fix' group by j.id"));
 assert.deepEqual([jr.actor_id,+jr.d,+jr.c,jr.dimensions.order_id],[A.fin,75,75,x1.o],'Dr 2120 / Cr 5111 75 with the original dimensions, by the approver');
 const ff=(await one('select * from clinic_reception.source_fix_fees where order_id=$1',[x1.o]));assert.deepEqual([+ff.old_cut,+ff.new_cut,+ff.old_fee,+ff.new_fee],[0,150,300,225]);
 assert.ok((await q("select 1 from clinic_reception.audit where action='source_fix_fee' and entity_id=$1",[x1.o])).rows.length===1);
 // 3) already paid out: vezeeta → walk_in raises the fee (Dr 5111 / Cr 2120), then a lowering with nothing left owed → 1194
 const x2=await mk('walk_in');
 const pj=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'doctor_payout',gen_random_uuid(),'صرف',$2) returning id",[LIVE,JSON.stringify({provider_id:PR})])).id;
 await q("insert into clinic_reception.journal_lines values($1,'2120',525,0),($1,'1111',0,525)",[pj]);   // everything owed paid out (225 + 300)
 await as(A.rec);const f2=(await fix('request',{appointment_id:x2.a,source:'clinidu',reason:'حجز كلينيدو'})).id;
 await as(A.fin);R=await fix('approve',{id:f2});assert.deepEqual([+R.fees[0].new_fee,+R.fees[0].receivable],[225,75],'nothing left owed → all 75 to 1194');
 assert.equal(await bal('1194'),75);
 await as(A.rec);const f3=(await fix('request',{appointment_id:x1.a,source:'walk_in',reason:'رجعت حضور مباشر'})).id;
 await as(A.fin);R=await fix('approve',{id:f3});assert.deepEqual([+R.fees[0].old_fee,+R.fees[0].new_fee],[225,300],'back to the full base');
 const up=(await one("select sum(l.debit) filter (where l.account='5111') d,sum(l.credit) filter (where l.account='2120') c from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id=j.id join clinic_reception.source_fix_fees f on f.id=j.source_id where j.source='doctor_fee_source_fix' and f.fix_id=$1",[f3]));
 assert.deepEqual([+up.d,+up.c],[75,75],'Dr 5111 / Cr 2120');
 // 4) not executed yet → source only
 const x3=await mk('walk_in',false);
 await as(A.rec);const f4=(await fix('request',{appointment_id:x3.a,source:'vezeeta',reason:'فيزيتا'})).id;
 await as(A.fin);R=await fix('approve',{id:f4});assert.equal(R.status,'approved');assert.equal(R.fees,undefined,'nothing executed → no fee change');
 // 5) a posted hand-typed referral blocks a move TO a platform; an approved platform audit is flagged
 const x4=await mk('phone');
 const rj=(await one("insert into clinic_reception.journal(workspace_id,source,source_id,description,dimensions) values($1,'referral_fee',$2,'إحالة','{}') returning id",[LIVE,x4.o])).id;
 await as(A.rec);const f5=(await fix('request',{appointment_id:x4.a,source:'vezeeta',reason:'فيزيتا'})).id;
 await as(A.fin);await assert.rejects(()=>fix('approve',{id:f5}),/عمولة إحالة متسجلة/);
 assert.equal((await one('select source from clinic_reception.appointments where id=$1',[x4.a])).source,'phone','nothing changed');
 await q("insert into clinic_finance.platform_audits(party,from_month,to_month,status) values('akshef','2026-11-01','2026-11-01','approved')");
 const x5=await mk('walk_in');
 await as(A.rec);const f6=(await fix('request',{appointment_id:x5.a,source:'akshef',reason:'اكشف'})).id;
 await as(A.fin);R=await fix('approve',{id:f6});assert.equal(R.platform_audit_closed,true,'that month is already closed with akshef');
 // reject / cancel pass through unchanged
 await as(A.rec);assert.equal((await fix('cancel',{id:f5})).status,'cancelled','the blocked request can be withdrawn');
 // live test carries the body; rollback
 const LIVEF=fs.readFileSync('tests/source-fix-refee-live-rollback.sql','utf8');
 assert.ok(LIVEF.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()));assert.match(LIVEF.trim(),/rollback;$/);
 await db.exec(fs.readFileSync('supabase/rollbacks/20261206560000_source_fix_any_visit_refee.rollback.sql','utf8'));
 await as(A.rec);assert.equal((await fix('list',{scope:'all',q:'عزة'})).rows.length,0,'back to unknown-only');
 assert.equal((await one("select to_regprocedure('clinic_reception.source_fix_before_refee(uuid,text,jsonb)') r")).r,null);
 await db.exec(M);await db.exec('select 1');
 console.log('PASS source fix any visit + refee: any-visit list (search), executed visit fee 300→225 via 2120/5111, paid-out part → 1194, raise back via 5111/2120, not executed = source only, referral guard, platform audit flag, rollback + re-apply.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
