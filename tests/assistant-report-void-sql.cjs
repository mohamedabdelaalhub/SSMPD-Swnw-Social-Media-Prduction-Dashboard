// ci:fast
// «✦ مساعد الاستقبال» — mistake report + service cancel (owner 2026-12-08, mig 20261208110000). PGlite, reception bridge boot, the real
// 20261207700000 + 20261208100000 first; public.clinic_finance_corrections('report') is a stand-in with the SAME checks as the live
// «في غلطة» branch (20261206700000 needs the whole accounts stack; the live dry-run uses the real one).
//   report: «سجّل» = nothing filed (tried + rolled back, same messages); «أكّد» = the report filed AS THE MEMBER, awaiting the accounts.
//   void: a service not executed → «أكّد» = the real order_cancel (reason); executed → the «في غلطة» report kind 'service'
//   («إلغاء خدمة «…»: …»); reason required; cancelled refused; only the asker confirms; expiry / drop change nothing; can; audit; rollback.
const boot=require('./helpers/reception-bridge.cjs'),assert=require('node:assert/strict'),fs=require('fs');
const MIGS=['supabase/migrations/20261207700000_reception_assistant_pending.sql','supabase/migrations/20261208100000_assistant_cancel_reschedule.sql'];
const MIG='supabase/migrations/20261208110000_assistant_report_void.sql',RB='supabase/rollbacks/20261208110000_assistant_report_void.rollback.sql';
(async()=>{const {db,as,call,key,id}=await boot();
 await db.exec('reset role');await db.exec('alter table admins add column if not exists user_id uuid;update admins set user_id=id');
 await db.exec(`create table if not exists public.staff_notifications(id uuid primary key default gen_random_uuid(),recipient_admin_id uuid not null,kind text not null constraint staff_notifications_kind_check check (kind in ('booking_today','arrived')),title text not null,created_at timestamptz default now(),read_at timestamptz);
   create table if not exists public.admin_extra_roles(admin_id uuid,role text);`);
 for(const f of MIGS)await db.exec(fs.readFileSync(f,'utf8'));
 // stand-in of the live «في غلطة» report (the same checks, in the same order, as 20261206700000 'report')
 await db.exec(`create table clinic_reception.error_reports(id uuid primary key default gen_random_uuid(),workspace_id uuid,appointment_id uuid,visit_id uuid,kind text,description text,reported_by uuid,status text default 'open',history jsonb,created_at timestamptz default now());
  create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb language plpgsql security definer set search_path=pg_catalog,public as $f$
  declare p jsonb:=coalesce(p_payload,'{}'); ws uuid:=nullif(p->>'workspace_id','')::uuid; me uuid; k text; why text; ap clinic_reception.appointments%rowtype; v uuid; e clinic_reception.error_reports%rowtype;
  begin
   if p_action<>'report' then raise exception 'stand-in: report only'; end if;
   me:=clinic_reception.access(ws,'view'); k:=p->>'kind'; why:=btrim(coalesce(p->>'description',''));
   if k is null or k not in ('service','medicine','price','source','other') then raise exception 'اختار نوع الغلطة'; end if;
   if length(why)<5 then raise exception 'اكتب اللي حصل (5 حروف على الأقل)'; end if;
   select * into ap from clinic_reception.appointments where id=nullif(p->>'appointment_id','')::uuid and workspace_id=ws;
   if not found then raise exception 'الزيارة مش موجودة'; end if;
   if ap.status in ('cancelled','no_show') then raise exception 'الحجز ده ملغي'; end if;
   select id into v from clinic_reception.visits where appointment_id=ap.id;
   if v is null then raise exception 'الحجز ده لسه ما بقاش زيارة — عدّله من «تعديل الحجز»'; end if;
   if exists(select 1 from clinic_reception.error_reports x where x.appointment_id=ap.id and x.kind=k and x.status in ('open','sent')) then raise exception 'فيه بلاغ مفتوح بنفس النوع على الزيارة دي — الحسابات شغالة عليه'; end if;
   insert into clinic_reception.error_reports(workspace_id,appointment_id,visit_id,kind,description,reported_by,history) values(ws,ap.id,v,k,left(why,500),me,'[]') returning * into e;
   return jsonb_build_object('id',e.id,'status',e.status);
  end $f$; grant execute on function public.clinic_finance_corrections(text,jsonb,uuid) to authenticated;`);
 const M=fs.readFileSync(MIG,'utf8');await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback').catch(()=>{});
 await as(1);const w=await call('clinic_reception_bootstrap'),day=new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(Date.now()+86400000));
 const cmd=(a,p,k=key())=>call('clinic_reception_command',[w,a,p,k]),asst=(a,p)=>call('clinic_reception_assistant',[w,a,p]);
 const owner=async(q,v)=>{await db.exec('reset role');return (await db.query(q,v)).rows;};
 let s=await call('clinic_reception_snapshot',[w,day,day]);const pat=s.patients[0].id,pro=s.providers[0].id,svc=s.services[0];
 await cmd('member',{admin_id:id(4),capabilities:['view','book','execute']});await cmd('member',{admin_id:id(2),capabilities:['view','book','execute','review']});
 const ag=(await cmd('agreement',{provider_id:pro,service_code:svc.code,rate:40,deduct_material_cost:false,from:'2020-01-01',to:'2030-01-01',reference:'AG-RV'})).id;await as(2);await cmd('agreement_review',{id:ag,approve:true});await as(1);
 await cmd('availability',{provider_id:pro,starts_at:new Date(Date.now()-3600e3).toISOString(),ends_at:new Date(Date.now()+8*3600e3).toISOString()});
 const nowSlot=k=>new Date(Math.ceil(Date.now()/900e3)*900e3+k*1800e3).toISOString();
 await as(4);
 const b1=(await cmd('book',{patient_id:pat,provider_id:pro,service_id:svc.id,starts_at:nowSlot(0),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
 const v1=(await cmd('arrive',{id:b1})).id;
 const o1=(await owner('select id from clinic_reception.orders where visit_id=$1',[v1]))[0].id;
 const b2=(await cmd('book',{patient_id:s.patients[1].id,provider_id:pro,service_id:svc.id,starts_at:nowSlot(2),source:'phone',same_day_ok:true,confirm_duplicate:true})).id;
 await as(4);
 // can
 const can=await asst('can',{});assert.deepEqual([can.report,can.void],[true,true]);
 // ── report
 await assert.rejects(()=>asst('hold_report',{appointment_id:b1,kind:'price',description:'غلط'}),/اكتب اللي حصل/,'same message as the screen');
 await assert.rejects(()=>asst('hold_report',{appointment_id:b2,kind:'price',description:'الخصم ناقص نقابة'}),/لسه ما بقاش زيارة/);
 const h1=await asst('hold_report',{appointment_id:b1,kind:'price',description:'الخصم ناقص — نقابة تجربة 20%'});
 assert.deepEqual([h1.kind,h1.mode,h1.state],['report','report','pending']);
 assert.equal((await owner('select count(*)::int n from clinic_reception.error_reports'))[0].n,0,'«سجّل» files nothing');
 await as(2);await assert.rejects(()=>asst('confirm',{id:h1.id}),/للي طلب العملية بس/);
 await as(4);const c1=await asst('confirm',{id:h1.id});assert.equal(c1.state,'confirmed');assert.equal(c1.awaiting_approval,true);
 let R=await owner('select kind,description,reported_by,status from clinic_reception.error_reports');assert.deepEqual(R.map(r=>[r.kind,r.status,r.reported_by]),[['price','open',id(4)]],'filed as the member, at the accounts');
 await assert.rejects(()=>asst('hold_report',{appointment_id:b1,kind:'price',description:'تاني نفس النوع'}),/فيه بلاغ مفتوح بنفس النوع/);
 // ── void: not executed → the real order_cancel
 await assert.rejects(()=>asst('hold_void',{order_id:o1,reason:' '}),/اكتب سبب إلغاء الخدمة/);
 const h2=await asst('hold_void',{order_id:o1,reason:'المريض ماعملهاش'});assert.equal(h2.mode,'order_cancel');
 assert.equal((await owner('select status from clinic_reception.orders where id=$1',[o1]))[0].status,'ordered','«سجّل» changes nothing');
 assert.equal((await asst('confirm',{id:h2.id})).state,'confirmed');
 assert.equal((await owner('select status from clinic_reception.orders where id=$1',[o1]))[0].status,'cancelled','the real «إلغاء الطلب»');
 await assert.rejects(()=>asst('hold_void',{order_id:o1,reason:'تاني'}),/متلغية قبل كده/);
 // ── void: executed → «في غلطة» kind service
 await cmd('order_add',{visit_id:v1,service_id:svc.id,provider_id:pro,quantity:1});
 const o2=(await owner("select id from clinic_reception.orders where visit_id=$1 and status='ordered'",[v1]))[0].id;await cmd('execute',{id:o2});
 const h3=await asst('hold_void',{order_id:o2,reason:'اتسجلت بالغلط'});assert.equal(h3.mode,'report');
 const c3=await asst('confirm',{id:h3.id});assert.equal(c3.awaiting_approval,true);
 R=await owner("select kind,description from clinic_reception.error_reports where kind='service'");assert.equal(R.length,1);assert.match(R[0].description,/^إلغاء خدمة «.+»: اتسجلت بالغلط$/);
 assert.equal((await owner('select status from clinic_reception.orders where id=$1',[o2]))[0].status,'completed','the order itself untouched — the accounts fix it');
 // drop / expiry change nothing
 const h4=await asst('hold_report',{appointment_id:b1,kind:'source',description:'المصدر غلط — كان فيسبوك'});assert.equal((await asst('cancel',{id:h4.id})).state,'cancelled');
 const h5=await asst('hold_report',{appointment_id:b1,kind:'source',description:'المصدر غلط — كان فيسبوك'});await owner(`update clinic_reception.assistant_actions set expires_at=now()-interval '1 second' where id=$1`,[h5.id]);
 await as(4);assert.equal((await asst('confirm',{id:h5.id})).state,'expired');assert.equal((await owner("select count(*)::int n from clinic_reception.error_reports where kind='source'"))[0].n,0);
 // earlier kinds still answer
 const hc=await asst('hold_cancel',{appointment_id:b2,reason:'اعتذر'});assert.equal(hc.kind,'cancel');await asst('cancel',{id:hc.id});
 // audit
 const au=await owner(`select count(*)::int n from clinic_reception.audit where action='assistant_confirm' and detail->>'kind' in ('report','void')`);assert.equal(au[0].n,3);
 // rollback
 await db.exec('reset role');await db.exec(fs.readFileSync(RB,'utf8'));
 await as(4);await assert.rejects(()=>asst('hold_report',{appointment_id:b1,kind:'other',description:'تجربة بعد الرجوع'}),/إجراء غير معروف/);
 assert.equal((await asst('hold_cancel',{appointment_id:b2,reason:'اعتذر'})).kind,'cancel','PR A intact after the rollback');
 console.log('PASS assistant report / void (mig 20261208110000): can, report «سجّل» files nothing (same messages), «أكّد» files it as the member awaiting the accounts, one open per kind, void not executed = real order_cancel, executed = «في غلطة» kind service (order untouched), reason required, cancelled refused, drop / expiry change nothing, PR A intact, audit, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
