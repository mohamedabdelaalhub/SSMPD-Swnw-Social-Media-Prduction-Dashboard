// ci:fast
// 20261219200000 «مهام الشيفت» wording fix (owner 2026-12-19): on top of 20261218900000 + 20261218910000 in PGlite (stand-ins shaped like
// live). The 'cases' task is «تسجيل وصول المرضى» in both lists; its sub-line says «لم يُسجَّل وصول أي مريض بعد — تُعلَّم تلقائيًا عند أول «وصل»»
// at 0 and «n مريض سُجِّل وصوله» after; the rule is unchanged (own visits, live non-training workspace, work day); promo and the other
// sources answer as before; a title a manager changed is left alone; grants; rollback brings the old sub-line back; dry-run body == body.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite');
const MIG1=fs.readFileSync('supabase/migrations/20261218900000_shift_checklist.sql','utf8'),MIG3=fs.readFileSync('supabase/migrations/20261218910000_shift_promo.sql','utf8');
const MIG=fs.readFileSync('supabase/migrations/20261219200000_shift_checklist_cases_wording.sql','utf8'),RB=fs.readFileSync('supabase/rollbacks/20261219200000_shift_checklist_cases_wording.rollback.sql','utf8');
{const L=fs.readFileSync('tests/shift-checklist-wording-live-rollback.sql','utf8');
 assert.equal(L.split('-- >>> body >>>\n')[1].split('\n-- <<< body <<<')[0],MIG.split('\nbegin;\n')[1].split('\ncommit;')[0],'live dry-run body == migration body');}
const u=n=>'30000000-0000-4000-8000-0000000000'+String(n).padStart(2,'0');
(async()=>{const db=new PGlite(),q=async(s,p)=>(await db.query(s,p)).rows,one=async(s,p)=>(await q(s,p))[0].r;
 const as=async(id,roles)=>{await db.query("select set_config('test.admin',$1,false),set_config('test.roles',$2,false)",[id||'',roles||'']);};
 await db.exec(`create role authenticated;create role anon;create schema clinic_reception;create schema clinic_finance;
  create table public.admins(id uuid primary key,name text);
  insert into public.admins values('${u(1)}','استقبال تجريبي 1'),('${u(2)}','استقبال تجريبي 2'),('${u(9)}','مدير تجريبي');
  create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('test.admin',true),'')::uuid$$;
  create function public.has_role(p text) returns boolean language sql stable as $$select p = any(string_to_array(coalesce(current_setting('test.roles',true),''),','))$$;
  create function clinic_reception.business_day(p_at timestamptz default now()) returns date language sql stable as $$select ((p_at at time zone 'Africa/Cairo')-interval '4 hours')::date$$;
  create table clinic_reception.workspaces(id uuid primary key,mode text,training boolean default false);
  insert into clinic_reception.workspaces values('${u(50)}','live',false),('${u(51)}','trial',false),('${u(52)}','live',true);
  create table clinic_reception.shifts(id uuid primary key default gen_random_uuid(),workspace_id uuid,cashier_id uuid,status text,opened_at timestamptz);
  create table clinic_reception.patients(id uuid primary key,workspace_id uuid,patient_id uuid,file_no text,name text,phone text,created_at timestamptz default now());
  create table clinic_reception.consents(workspace_id uuid,patient_id uuid,allowed boolean);
  create table public.leads(id uuid primary key default gen_random_uuid(),patient_id uuid,do_not_contact boolean default false);
  create table public.patient360_contacts(id uuid primary key default gen_random_uuid(),patient_id uuid,contact_consent text default 'unknown',do_not_contact boolean default false);
  create table clinic_reception.visits(id uuid primary key default gen_random_uuid(),workspace_id uuid,patient_id uuid,opened_by uuid,opened_at timestamptz);
  create table clinic_reception.appointments(id uuid primary key default gen_random_uuid(),workspace_id uuid,provider_id uuid,status text,starts_at timestamptz,created_at timestamptz,confirmed_at timestamptz);
  create table clinic_reception.doctor_sessions(workspace_id uuid,provider_id uuid,session_date date,status text,arrived_at timestamptz);
  create table clinic_reception.orders(id uuid primary key,visit_id uuid,status text);
  create table clinic_reception.visit_usage(order_id uuid);
  create table clinic_reception.movements(workspace_id uuid,source_id uuid,kind text);
  create function clinic_reception.visit_missing_billable(p uuid) returns jsonb language sql stable as $$select '[]'::jsonb$$;
  create table public.patient_files(id uuid primary key default gen_random_uuid(),uploaded_by uuid,uploaded_at timestamptz);
  create table clinic_finance.desk_payouts(workspace_id uuid,provider_id uuid,created_at timestamptz);
  create table clinic_finance.platform_handovers(id uuid primary key default gen_random_uuid(),created_at timestamptz);
  create table public.social_comments(id text primary key,status text,commented_at timestamptz);`);
 await assert.rejects(()=>db.exec(MIG),/أولًا/,'needs phases 1 and 3');await db.exec('rollback');
 await db.exec(MIG1);await db.exec(MIG3);
 // a manager had renamed the evening copy already → left alone
 await db.exec("update public.shift_checklist_tasks set title='وصول المرضى (مسائي)' where list='evening' and source='cases'");
 await db.exec(MIG);await db.exec(MIG);
 assert.deepEqual(await q("select list,title from public.shift_checklist_tasks where source='cases' order by list"),[{list:'evening',title:'وصول المرضى (مسائي)'},{list:'morning',title:'تسجيل وصول المرضى'}]);
 await db.exec(`insert into clinic_reception.shifts(workspace_id,cashier_id,status,opened_at) values('${u(50)}','${u(1)}','open',now()-interval '1 hour');update public.shift_checklist_settings set evening_from='23:59';`);
 await as(u(1),'reception');
 const task=async t=>(await one('select public.shift_checklist_mine() r')).tasks.find(k=>k.title===t);
 let k=await task('تسجيل وصول المرضى');assert.equal(k.state,'none');assert.equal(k.sub,'لم يُسجَّل وصول أي مريض بعد — تُعلَّم تلقائيًا عند أول «وصل»');
 await db.exec(`insert into clinic_reception.visits(workspace_id,patient_id,opened_by,opened_at) values('${u(52)}',null,'${u(1)}',now()),('${u(51)}',null,'${u(1)}',now()),('${u(50)}',null,'${u(2)}',now())`);
 k=await task('تسجيل وصول المرضى');assert.equal(k.state,'none','training / trial / another employee do not count');
 await db.exec(`insert into clinic_reception.visits(workspace_id,patient_id,opened_by,opened_at) values('${u(50)}',null,'${u(1)}',now()),('${u(50)}',null,'${u(1)}',now())`);
 k=await task('تسجيل وصول المرضى');assert.equal(k.state,'auto');assert.equal(k.sub,'2 مريض سُجِّل وصوله');
 assert.equal((await task('إرسال الرسائل الدعائية للمرضى')).sub,'لا توجد أرقام في قائمة اليوم','promo as before');
 assert.equal((await task('تسجيل الأرشيف')).state,'none','other sources as before');
 await assert.rejects(()=>db.query('select public.shift_checklist_tick($1,true,null)',[k.id]),/تلقائيًا/,'an automatic task cannot be ticked by hand');
 assert.equal((await q("select has_function_privilege('authenticated','public.shift_checklist_eval(text,date,uuid)','execute') x"))[0].x,false);
 await db.exec(RB);k=await task('تسجيل وصول المرضى');assert.equal(k.sub,'2 حالة مسجّلة','rollback: old sub-line');
 assert.equal((await q("select has_function_privilege('authenticated','public.shift_checklist_eval(text,date,uuid)','execute') x"))[0].x,false);
 console.log('PASS shift-checklist wording SQL: «تسجيل وصول المرضى» (manager titles kept), sub-lines 0 / n, rule unchanged (live non-training, own), promo + other sources as before, no hand tick, grants, rollback');
})().catch(e=>{console.error(e);process.exit(1);});
