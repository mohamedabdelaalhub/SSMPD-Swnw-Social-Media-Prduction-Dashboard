// ci:fast
// «مصدر الحجز إجباري» caller check (mig 20261206660000). PGlite, the real 20261202210000 check + a later pass-through wrapper (like
// own_patient / booking_nurse / center_nurse on live). Before the fix a screen call with no source passes (the bug); after: refused,
// while a call from another database function, the auto-booking account and the trial workspace still pass; a DO block counts as the
// screen; re-apply refused; rollback brings the old check back.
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

 await db.exec(fs.readFileSync('supabase/migrations/20261202210000_booking_source_required.sql','utf8'));
 await db.exec(`create table clinic_reception.auto_time_saved_defs(name text primary key, def text not null);
  alter function public.clinic_reception_command(uuid,text,jsonb,uuid) rename to command_before_later;
  alter function public.command_before_later(uuid,text,jsonb,uuid) set schema clinic_reception;
  create function public.clinic_reception_command(p_workspace uuid,p_action text,p_payload jsonb,p_token uuid) returns jsonb language plpgsql security definer as $$
   declare r jsonb; begin r := clinic_reception.command_before_later(p_workspace,p_action,p_payload,p_token); return r; end $$;
  grant execute on function public.clinic_reception_command(uuid,text,jsonb,uuid) to authenticated;`);
 await as(A.rec);
 assert.ok((await cmd(LIVE,'book',{})).r.id,'the bug: behind a later wrapper a screen call with no source passes');
 const M=fs.readFileSync('supabase/migrations/20261206660000_source_required_caller_check.sql','utf8');
 await db.exec("select set_config('t.me','',false)");await db.exec(M);await assert.rejects(()=>db.exec(M),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
 await as(A.rec);
 await assert.rejects(()=>cmd(LIVE,'book',{}),/اختار مصدر الحجز الأول/,'screen call refused again');
 await assert.rejects(()=>cmd(LIVE,'walk_in',{source:'unknown'}),/اختار مصدر الحجز الأول/);
 assert.ok((await cmd(LIVE,'book',{source:'vezeeta'})).r.id,'with a source → fine');
 assert.ok((await cmd(TRIAL,'book',{})).r.id,'trial unchanged');
 assert.ok((await one('select public.inner_caller($1) r',[LIVE])).r.id,'a call from another database function keeps working');
 await assert.rejects(()=>db.exec(`do $x$ begin perform public.clinic_reception_command('${LIVE}','book','{}'::jsonb,gen_random_uuid()); end $x$`),/اختار مصدر الحجز الأول/,'a DO block (dry-run) counts as the screen');
 await as(A.sys);assert.ok((await cmd(LIVE,'book',{source:'unknown'})).r.id,'auto-booking account');
 // rollback
 await db.exec(fs.readFileSync('supabase/rollbacks/20261206660000_source_required_caller_check.rollback.sql','utf8'));
 await as(A.rec);assert.ok((await cmd(LIVE,'book',{})).r.id,'rollback = the old frame count');
 assert.equal((await one("select count(*)::int n from clinic_reception.auto_time_saved_defs")).n,0);
 const LIVEF=fs.readFileSync('tests/source-required-caller-check-live-rollback.sql','utf8');
 assert.ok(LIVEF.includes(M.slice(M.indexOf('begin;\n')+7,M.lastIndexOf('commit;')).trim()));assert.match(LIVEF.trim(),/rollback;$/);
 console.log('PASS source required caller check: the bug reproduced behind a later wrapper; fixed: screen + DO block refused, inner function / auto-booking account / trial pass; re-apply refused; rollback.');
 process.exit(0);
})().catch(e=>{console.error(e);process.exit(1);});
