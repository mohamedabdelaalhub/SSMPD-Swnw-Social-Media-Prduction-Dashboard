// ci:fast
// 20261202220000: «تحويل من دكتور» needs the referring doctor on a manual live booking; Masa «تحويلات أطباء» → doctor_referral (relabel of
// the Masa-set rows only); «تصحيح المصدر» accepts it; rollback restores the saved definitions and the relabelled rows.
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
 await db.exec(M);
 // the pieces of 20261202200000 / 20261123120000 this file needs
 await db.exec(`create table clinic_reception.auto_time_saved_defs(name text primary key,def text not null);
  alter table clinic_reception.appointments add column referrer_kind text, add column referrer_provider_id uuid, add column referrer_name text;
  create function clinic_reception.masa_appointment_source(p_group text) returns text language sql immutable as $$select case p_group when 'vezeeta' then 'vezeeta' when 'doctor_referral' then 'referral' end$$;`);
 const N=fs.readFileSync('supabase/migrations/20261202220000_doctor_referral_source.sql','utf8');
 // a Masa-set 'referral' row (from the 20261202200000 trigger) and a staff-set one
 const ws=LIVE,mk=async(src)=>(await one('insert into clinic_reception.appointments(workspace_id,status,source) values($1,$2,$3) returning id',[ws,'booked',src])).id;
 const m1=await mk('referral'),s1=await mk('referral'),m2=await mk('phone');
 await q("insert into clinic_reception.audit(workspace_id,actor_id,action,entity_id,detail) values($1,$2,'masa_source_applied',$3,'{\"to\":\"referral\"}'),($1,$2,'masa_source_applied',$4,'{\"to\":\"referral\"}')",[ws,A.sys,m1,m2]);
 await db.exec(N);
 await assert.rejects(()=>db.exec(N),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 const src_=async id=>(await one('select source from clinic_reception.appointments where id=$1',[id])).source;
 assert.equal(await src_(m1),'doctor_referral','Masa-set referral relabelled');assert.equal(await src_(s1),'referral','staff «ترشيح» untouched');assert.equal(await src_(m2),'phone','changed since → untouched');
 assert.equal((await one("select count(*)::int n from clinic_reception.audit where action='masa_source_relabeled'")).n,1);
 assert.equal((await one("select clinic_reception.masa_appointment_source('doctor_referral') r")).r,'doctor_referral');
 assert.equal((await one("select clinic_reception.source_fix_allowed('doctor_referral') r")).r,true);
 assert.equal((await one("select clinic_reception.source_fix_label('doctor_referral') r")).r,'تحويل من دكتور');
 // booking from the screen
 await as(A.rec);
 await assert.rejects(()=>cmd(LIVE,'book',{source:'doctor_referral'}),/اختار الدكتور المحوِّل/);
 await assert.rejects(()=>cmd(LIVE,'walk_in',{source:'doctor_referral',referrer_kind:' '}),/اختار الدكتور المحوِّل/);
 await assert.rejects(()=>cmd(LIVE,'book',{}),/اختار مصدر الحجز الأول/,'source still required');
 assert.ok((await cmd(LIVE,'book',{source:'doctor_referral',referrer_kind:'internal'})).r.id);
 assert.ok((await cmd(LIVE,'book',{source:'doctor_referral',referrer_kind:'external'})).r.id);
 assert.ok((await cmd(LIVE,'book',{source:'vezeeta'})).r.id,'other sources need no referrer');
 assert.ok((await cmd(TRIAL,'book',{source:'doctor_referral'})).r.id,'trial unchanged');
 await db.exec(`create function public.inner_dr(p_ws uuid) returns jsonb language plpgsql as $$begin return public.clinic_reception_command(p_ws,'book','{"source":"doctor_referral"}'::jsonb,gen_random_uuid());end$$;`);
 assert.ok((await one('select public.inner_dr($1) r',[LIVE])).r.id,'internal callers unchanged');
 await assert.rejects(()=>db.exec(`do $x$ begin perform public.clinic_reception_command('${LIVE}','book','{"source":"doctor_referral"}'::jsonb,gen_random_uuid()); end $x$`),/اختار الدكتور المحوِّل/,'a DO block counts as the screen');
 // «تعديل الحجز» now saves the source it sends (booked only), needs the doctor for doctor_referral, logs it
 const r1=await mk('unknown');
 await assert.rejects(()=>cmd(LIVE,'reschedule',{id:r1,source:'doctor_referral'}),/اختار الدكتور المحوِّل/);
 await cmd(LIVE,'reschedule',{id:r1,source:'doctor_referral',referrer_kind:'internal'});assert.equal(await src_(r1),'doctor_referral');
 assert.deepEqual((await one("select detail from clinic_reception.audit where action='booking_source_changed' and entity_id=$1",[r1])).detail,{from:'unknown',to:'doctor_referral'});
 await cmd(LIVE,'reschedule',{id:r1});assert.equal(await src_(r1),'doctor_referral','no source sent → kept');
 await cmd(LIVE,'reschedule',{id:r1,source:'unknown'});assert.equal(await src_(r1),'doctor_referral','unknown never overwrites');
 await q("update clinic_reception.appointments set status='arrived' where id=$1",[r1]);await cmd(LIVE,'reschedule',{id:r1,source:'phone'});assert.equal(await src_(r1),'doctor_referral','only while booked');
 // «تصحيح المصدر» to doctor_referral
 const P=(await one("insert into clinic_reception.patients(name,file_no) values('مريض','1') returning id")).id;
 const a=(await one('insert into clinic_reception.appointments(workspace_id,patient_id,status) values($1,$2,$3) returning id',[LIVE,P,'completed'])).id;await q('insert into clinic_reception.visits(appointment_id) values($1)',[a]);
 const f=(await one("select public.clinic_reception_source_fix($1,'request',$2::jsonb) r",[LIVE,JSON.stringify({appointment_id:a,source:'doctor_referral',reason:'دكتور المركز حوّله'})])).r;assert.equal(f.status,'pending');
 // rollback
 await db.exec('select set_config(\'t.me\',\'\',false)');
 await db.exec(fs.readFileSync('supabase/rollbacks/20261202220000_doctor_referral_source.rollback.sql','utf8'));
 assert.equal(await src_(m1),'referral','relabel undone');assert.equal((await one("select clinic_reception.masa_appointment_source('doctor_referral') r")).r,'referral');
 assert.equal((await one("select clinic_reception.source_fix_allowed('doctor_referral') r")).r,false);
 await as(A.rec);assert.ok((await cmd(LIVE,'book',{source:'doctor_referral'})).r.id,'referrer check gone');
 const r2=await mk('unknown');await cmd(LIVE,'reschedule',{id:r2,source:'phone'});assert.equal(await src_(r2),'unknown','rollback: reschedule back to time/service/doctor only');
 await assert.rejects(()=>cmd(LIVE,'book',{}),/اختار مصدر الحجز الأول/,'20261202210000 still in place');
 await db.exec(N);assert.equal((await one("select clinic_reception.masa_appointment_source('doctor_referral') r")).r,'doctor_referral','re-apply works');
 console.log('doctor referral source sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
