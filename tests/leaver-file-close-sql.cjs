// ci:fast
// 20270104408000: closing the file of a person who left. PGlite, the REAL guard_admin_changes / hr_offboarding_command / hr_offboarding_lock_due
// (old bodies from the rollback) over a small schema:
//  - HR closes a file on its last day and the account goes off; the automatic lock works for HR and for the accounts; before, both were refused;
//  - the guard still refuses everything else: another person's account, a leaver whose day has not come, switching on, a role with it, an owner's account;
//  - the file is not closed while he owes (reference of the collection first) or holds an item the statement does not have (named in the message).
const {PGlite}=require('@electric-sql/pglite'),fs=require('fs'),path=require('path'),assert=require('node:assert/strict');
const root=path.resolve(__dirname,'..'),N='20270104408000_leaver_file_close',RULES=fs.readFileSync(path.join(root,'supabase/migrations/20270104400000_staff_rule_switches.sql'),'utf8'),MIG=fs.readFileSync(path.join(root,'supabase/migrations',N+'.sql'),'utf8'),RB=fs.readFileSync(path.join(root,'supabase/rollbacks',N+'.rollback.sql'),'utf8');
const OLD=RB.slice(RB.indexOf('-- grant-decision'),RB.indexOf('drop function clinic_people.leaver_account')),id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
(async()=>{const db=new PGlite();try{
 await db.exec(`create role anon;create role authenticated;create role service_role;create schema clinic_people;create schema clinic_finance;
 create table public.admins(id uuid primary key,name text,role text,active boolean default true,user_id uuid,has_hr_access boolean default false);create table public.admin_extra_roles(admin_id uuid,role text);
 insert into public.admins(id,name,role) values('${id(1)}','owner','super_admin'),('${id(2)}','hr','general_manager'),('${id(3)}','acc','accountant'),('${id(4)}','leaver','reception'),('${id(5)}','other','reception'),('${id(6)}','owner two','reception');insert into public.admin_extra_roles values('${id(6)}','super_admin');
 create function public.my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('t.me',true),'')::uuid$$;
 create function public.has_role(r text) returns boolean language sql stable as $$select exists(select 1 from public.admins where id=public.my_admin_id() and role=r)$$;create function public.is_super() returns boolean language sql stable as $$select public.has_role('super_admin')$$;
 create function clinic_people.manage() returns boolean language sql stable as $$select public.has_role('super_admin') or public.has_role('general_manager')$$;create function clinic_finance.allowed(a text) returns boolean language sql stable as $$select public.has_role('super_admin') or public.has_role('accountant')$$;
 create function clinic_finance.require_access(a text) returns void language plpgsql as $$begin if not clinic_finance.allowed(a) then raise exception 'ليس لديك صلاحية';end if;end$$;
 create function clinic_people.offboarding_view() returns boolean language sql stable as $$select public.my_admin_id() is not null and (clinic_people.manage() or clinic_finance.allowed('create'))$$;
 create table clinic_people.people(id uuid primary key,admin_id uuid,full_name text,code text,status text default 'active',doctor_key text,finance_subject text,end_date date);
 insert into clinic_people.people(id,admin_id,full_name,code) select ('00000000-0000-4000-9000-'||right(id::text,12))::uuid,id,name,right(id::text,2) from public.admins;
 create table clinic_people.offboarding_cases(id uuid primary key default gen_random_uuid(),request_id uuid,person_id uuid,last_day date,reason text,reason_note text,status text default 'signed',signed_url text default 'https://x/y',signed_by uuid,signed_at timestamptz,net_to_him numeric,net_on_him numeric,net_amount numeric,paid_on date,paid_by uuid,payment_reference text default '',cert_override_reason text,cert_override_by uuid,cert_issued_at timestamptz,cert_issued_by uuid,cert_template_id uuid,settlement_template_id uuid,sheet_by uuid,sheet_at timestamptz,return_note text,approved_by uuid,approved_at timestamptz,cancel_reason text,insurance_stopped_on date,insurance_reference text,insurance_deadline date,completed_at timestamptz,completed_by uuid,revision int default 1,created_by uuid,updated_at timestamptz);
 create table clinic_people.offboarding_lines(id uuid primary key default gen_random_uuid(),case_id uuid,kind text,source text,label text,amount numeric,ref_id uuid,resolution text,resolution_note text,created_by uuid);create table clinic_people.offboarding_templates(id uuid,kind text,status text);
 create table clinic_people.custody_items(id uuid primary key default gen_random_uuid(),code text,item_name text,value numeric,status text,holder_id uuid);create table clinic_people.insurance_enrollments(person_id uuid,status text,stopped_on date,started_on date,stop_reference text,notification_deadline date,revision int,updated_at timestamptz);
 create table clinic_finance.doctor_contracts(doctor_key text,status text,valid_from date,valid_to date);create table clinic_people.audit(actor_id uuid,action text,record_id uuid,before_data jsonb,after_data jsonb);`);
 await db.exec(RULES);await db.exec(OLD);await db.exec('create trigger admins_guard before update on public.admins for each row execute function public.guard_admin_changes()');
 const v=async(q,a)=>Object.values((await db.query(q,a)).rows[0]||{x:null})[0],as=n=>db.query("select set_config('t.me',$1,false)",[id(n)]),on=n=>v('select active from public.admins where id=$1',[id(n)]);
 const mk=async(n,days,net=0)=>v("insert into clinic_people.offboarding_cases(person_id,last_day,net_amount) values($1,(now() at time zone 'Africa/Cairo')::date+$2::int,$3) returning id",['00000000-0000-4000-9000-'+id(n).slice(-12),days,net]);
 const go=(a,c,o={})=>v('select public.hr_offboarding_command($1,$2::jsonb)',[a,JSON.stringify({id:c,...o})]),lock=()=>v('select public.hr_offboarding_lock_due()');
 const back=async f=>{await db.exec('begin');try{await f();}finally{await db.exec('rollback');}};
 // ---- the faults
 await as(2);let c=await mk(4,0);await assert.rejects(()=>go('complete',c),/غير مسموح بتغيير الدور أو الحالة/,'the fault: HR refused');
 await as(1);await back(async()=>{const d=await mk(5,3,-8000);await go('complete',d);assert.equal(await v('select status from clinic_people.offboarding_cases where id=$1',[d]),'completed','the fault: closed while he owes 8,000');});
 await db.exec(MIG);await assert.rejects(()=>db.exec(MIG),/مختلف عن المتوقع/);await db.exec('rollback');
 // ---- both switches off = as today: HR closes, the sign-in waits for the super admin, what he owed is written in the log
 await as(2);await back(async()=>{await db.query('update clinic_people.offboarding_cases set net_amount=-8000 where id=$1',[c]);await go('complete',c);assert.equal(await on(4),true);assert.equal(await lock(),0,'HR opening the screen changes nothing');
  assert.equal(Number(await v("select after_data->>'owed_at_closing' from clinic_people.audit where action='offboarding_complete'")),8000);await assert.rejects(()=>db.query('update public.admins set active=false where id=$1',[id(4)]),/غير مسموح بتغيير/);});
 await as(2);await back(async()=>{await go('complete',c);await as(1);assert.equal(await lock(),1,'the super admin opening the screen');assert.equal(await on(4),false);});
 // ---- he came back to work after an old closed file: nobody's visit switches him off
 await back(async()=>{await as(2);await go('complete',c);await db.query("update clinic_people.people set status='active' where admin_id=$1",[id(4)]);await as(1);assert.equal(await lock(),0,'the fault: the rehired one went off at each visit');
  await db.exec('update public.staff_rule_switches set leaver_lock_by_hr=true');await as(2);assert.equal(await lock(),0);assert.equal(await on(4),true);await assert.rejects(()=>db.query('update public.admins set active=false where id=$1',[id(4)]),/غير مسموح بتغيير/);});
 await db.exec('update public.staff_rule_switches set leaver_lock_by_hr=true,leaver_collect_first=true');
 // ---- what the guard still refuses to HR
 await as(2);const set=(n,s)=>db.query('update public.admins set '+s+' where id=$1',[id(n)]),no=/غير مسموح بتغيير/;
 await assert.rejects(()=>set(4,'active=false'),no,'the file is not closed yet');await assert.rejects(()=>set(5,'active=false'),no);await assert.rejects(()=>set(5,"role='super_admin'"),no);
 // ---- HR closes on the last day
 await go('complete',c);assert.equal(await on(4),false);assert.equal(await v("select count(*)::int from clinic_people.audit where action='offboarding_lock_account'"),1);
 await assert.rejects(()=>set(4,'active=true'),no,'never switched on again by HR');await as(1);await set(4,'active=true');await as(2);await assert.rejects(()=>set(4,"active=false,role='accountant'"),no,'nothing else with it');await assert.rejects(()=>set(4,'active=false,has_hr_access=true'),no);
 assert.equal(await lock(),1);assert.equal(await on(4),false);assert.equal(await lock(),0,'once');
 // ---- a coming last day, then the automatic lock by the accounts
 c=await mk(5,2);await go('complete',c);assert.equal(await on(5),true);await assert.rejects(()=>set(5,'active=false'),no,'his day has not come');assert.equal(await lock(),0);
 await db.query("update clinic_people.offboarding_cases set last_day=last_day-3 where id=$1",[c]);await as(3);assert.equal(await lock(),1);assert.equal(await on(5),false);
 // ---- an owner who left: HR cannot switch him off, and he does not stop the lock of the others
 await as(2);c=await mk(6,1);await go('complete',c);await db.query("update clinic_people.offboarding_cases set last_day=last_day-3 where id=$1",[c]);assert.equal(await lock(),0);assert.equal(await on(6),true);await as(1);assert.equal(await lock(),1);
 // ---- owes / holds an item
 await as(2);await db.query("delete from clinic_people.offboarding_cases");await db.query('update clinic_people.people set status=$1',['active']);await as(1);await set(5,'active=true');await as(2);c=await mk(5,0,-8000.5);await assert.rejects(()=>go('complete',c),/عليه 8,000\.50 ج\.م/);assert.equal(await on(5),true);
 await as(3);await go('record_payment',c,{reference:'RC-1'});await as(2);const pid=await v('select person_id from clinic_people.offboarding_cases where id=$1',[c]);
 const a=await v("insert into clinic_people.custody_items(code,item_name,value,status,holder_id) values('CUS-1','لابتوب',8000,'with_holder',$1) returning id",[pid]);await db.query("insert into clinic_people.offboarding_lines(case_id,kind,ref_id,resolution) values($1,'custody',$2,'deducted')",[c,a]);
 const b=await v("insert into clinic_people.custody_items(code,item_name,value,status,holder_id) values('CUS-2','تابلت',4000,'with_holder',$1) returning id",[pid]);
 await assert.rejects(()=>go('complete',c),e=>/تابلت \(CUS-2\)/.test(e.message)&&!/لابتوب/.test(e.message),'only the item the statement never saw');await db.query("update clinic_people.custody_items set holder_id=null,status='in_store' where id=$1",[b]);await go('complete',c);assert.equal(await on(5),false);
 c=await mk(4,0,500);await assert.rejects(()=>go('complete',c),/سجّل صرف صافي المخالصة/,'owed to him: as before');
 await db.exec(RB);assert.equal(await v("select to_regprocedure('clinic_people.leaver_account(uuid)')::text"),null);await assert.rejects(()=>set(1,'active=false'),no);
 console.log('PASS HR closes a leaver’s file and his account goes off (never an owner’s, never another person’s); not while he owes or holds a new item; rollback.');
}finally{await db.close();}})().catch(e=>{console.error(e);process.exit(1);});
