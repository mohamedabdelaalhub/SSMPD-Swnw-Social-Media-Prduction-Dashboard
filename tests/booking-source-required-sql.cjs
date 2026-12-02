// ci:fast
// 20261202210000: a manual book / walk_in with no source is refused on the live workspace (not from inside another function, not for
// the auto-booking account, not on trial); «تصحيح المصدر» request → finance approve / reject / cancel changes appointments.source only;
// the finance inbox lists pending fixes; rollback restores the previous functions.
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
 const as=id=>db.exec(`select set_config('t.me','${id}',false)`);
 const cmd=(ws,action,payload)=>one('select public.clinic_reception_command($1,$2,$3::jsonb,gen_random_uuid()) r',[ws,action,JSON.stringify(payload)]);
 const fix=(action,payload,ws=LIVE)=>one('select public.clinic_reception_source_fix($1,$2,$3::jsonb) r',[ws,action,JSON.stringify(payload)]).then(x=>x.r);
 const M=fs.readFileSync('supabase/migrations/20261202210000_booking_source_required.sql','utf8');
 await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 // 1) manual booking
 await as(A.rec);
 await assert.rejects(()=>cmd(LIVE,'book',{}),/اختار مصدر الحجز الأول/);
 await assert.rejects(()=>cmd(LIVE,'book',{source:'unknown'}),/اختار مصدر الحجز الأول/);
 await assert.rejects(()=>cmd(LIVE,'walk_in',{source:' '}),/اختار مصدر الحجز الأول/);
 assert.ok((await cmd(LIVE,'book',{source:'vezeeta'})).r.id);
 assert.ok((await cmd(TRIAL,'book',{})).r.id,'trial unchanged');
 assert.deepEqual((await cmd(LIVE,'reschedule',{})).r,{ok:'reschedule'},'other actions unchanged');
 assert.ok((await one('select public.inner_caller($1) r',[LIVE])).r.id,'call from inside another function keeps working');
 await assert.rejects(()=>db.exec(`do $x$ begin perform public.clinic_reception_command('${LIVE}','book','{}'::jsonb,gen_random_uuid()); end $x$`),/اختار مصدر الحجز الأول/,'a DO block (dry-run) counts as the screen');
 await as(A.sys);assert.ok((await cmd(LIVE,'book',{source:'unknown'})).r.id,'auto-booking account');
 // 2) source fix
 const P=(await one("insert into clinic_reception.patients(name,file_no) values('مريض تجريبي','10452') returning id")).id;
 const mk=async(status='completed',visit=true)=>{const a=(await one('insert into clinic_reception.appointments(workspace_id,patient_id,status) values($1,$2,$3) returning id',[LIVE,P,status])).id;
   if(visit){const v=(await one('insert into clinic_reception.visits(appointment_id) values($1) returning id',[a])).id;await q('insert into clinic_reception.invoices(visit_id,amount) values($1,1000)',[v]);}return a;};
 const a1=await mk(),a2=await mk(),a3=await mk('booked',false),a4=await mk();
 await q("insert into clinic_reception.external_bookings(source,external_id,appointment_id) values('masa','M6',$1)",[a2]);await q("insert into clinic_reception.masa_bookings values('M6',11,null)");
 const v1=(await one('select id from clinic_reception.visits where appointment_id=$1',[a1])).id;
 await q("insert into clinic_reception.requests(workspace_id,kind,status,payload) values($1,'service_void','pending',$2)",[LIVE,JSON.stringify({visit_id:v1})]);
 await as(A.rec);
 let L=await fix('list',{});assert.deepEqual(L.counts,{total:3,suggested:1,pending:0});assert.equal(L.can_request,true);assert.equal(L.can_review,false);
 let r1=L.rows.find(r=>r.appointment_id===a1);assert.equal(r1.void_pending,true);assert.equal(+r1.amount,1000);assert.equal(r1.patient,'مريض تجريبي');
 assert.equal(L.rows.find(r=>r.appointment_id===a2).suggestion,'clinidu');assert.equal(L.rows.find(r=>r.appointment_id===a2).suggestion_label,'كلينيدو');
 assert.equal((await fix('list',{filter:'suggested'})).rows.length,1);assert.equal((await fix('list',{},null)).counts.total,3,'null workspace = live');assert.equal((await fix('list',{q:'10452'})).rows.length,3);
 await assert.rejects(()=>fix('request',{appointment_id:a1,source:'unknown',reason:'سبب'}),/اختار المصدر الصح/);
 await assert.rejects(()=>fix('request',{appointment_id:a1,source:'clinidu',reason:'x'}),/اكتب السبب/);
 await assert.rejects(()=>fix('request',{appointment_id:a3,source:'clinidu',reason:'سبب كامل'}),/لسه ما بقاش زيارة/);
 const f1=(await fix('request',{appointment_id:a1,source:'clinidu',reason:'المريض قال كلينيدو'})).id;
 await assert.rejects(()=>fix('request',{appointment_id:a1,source:'vezeeta',reason:'تاني'}),/مستني الاعتماد/);
 assert.deepEqual((await fix('list',{})).counts,{total:3,suggested:1,pending:1});
 await assert.rejects(()=>fix('approve',{id:f1}),/للمدير المالي/,'reception cannot approve');
 // inbox
 await as(A.fin);let I=(await one('select public.clinic_review_inbox() r')).r;
 const it=I.requests.find(x=>x.source==='source_fix');assert.equal(it.id,f1);assert.equal(it.to_label,'كلينيدو');assert.equal(it.void_pending,true);assert.equal(+it.amount,1000);
 assert.equal(I.counts.requests,2);assert.equal(I.counts.total,4);
 await as(A.rec);assert.equal((await one('select public.clinic_review_inbox() r')).r.counts.total,3,'non-reviewer inbox unchanged');
 // approve: source only
 await as(A.fin);assert.equal((await fix('approve',{id:f1})).status,'approved');
 assert.equal((await one('select source from clinic_reception.appointments where id=$1',[a1])).source,'clinidu');
 assert.equal((await one("select count(*)::int n from clinic_reception.invoices where amount=1000")).n,3,'money untouched');
 await assert.rejects(()=>fix('approve',{id:f1}),/اتقرر قبل كده/);
 // reject needs a note; maker ≠ checker
 await as(A.rec);const f2=(await fix('request',{appointment_id:a2,source:'clinidu',reason:'ماسا بتقول كلينيدو'})).id;
 await as(A.fin);await assert.rejects(()=>fix('reject',{id:f2}),/سبب الرفض/);assert.equal((await fix('reject',{id:f2,note:'مش مطابق'})).status,'rejected');
 assert.equal((await one('select source from clinic_reception.appointments where id=$1',[a2])).source,'unknown');
 // source changed since the request → approve refused
 await as(A.rec);const f3=(await fix('request',{appointment_id:a4,source:'akshef',reason:'كشف اكشف'})).id;
 await q("update clinic_reception.appointments set source='phone' where id=$1",[a4]);
 await as(A.fin);await assert.rejects(()=>fix('approve',{id:f3}),/اتغيّر من وقت الطلب/);
 await as(A.rec2);await assert.rejects(()=>fix('cancel',{id:f3}),/اللي طلب التصحيح بس/);
 await as(A.rec);assert.equal((await fix('cancel',{id:f3})).status,'cancelled');
 const au=(await q("select action from clinic_reception.audit order by id")).rows.map(r=>r.action);
 assert.deepEqual(au,['source_fix_requested','source_fix_approved','source_fix_requested','source_fix_rejected','source_fix_requested','source_fix_cancelled']);
 // rollback
 await db.exec(fs.readFileSync('supabase/rollbacks/20261202210000_booking_source_required.rollback.sql','utf8'));
 await as(A.rec);assert.ok((await cmd(LIVE,'book',{})).r.id,'refusal gone');
 assert.equal((await one("select to_regprocedure('public.clinic_reception_source_fix(uuid,text,jsonb)') r")).r,null);
 assert.equal((await one('select public.clinic_review_inbox() r')).r.counts.total,3);
 assert.equal((await one('select count(*)::int n from clinic_reception.source_fixes_rolled_back')).n,3,'requests kept as data');
 console.log('booking source required sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
