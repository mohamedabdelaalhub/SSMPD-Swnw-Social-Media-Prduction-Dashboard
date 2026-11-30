// 20261130300000: clinic_finance_doctor_contracts_all returns EVERY visible contract (no 500 cap) with server counts; same visibility
// as the snapshot (view access; reviewer sees all, others active + own); no access → refused; idempotent guard; rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID:id}=require('crypto');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const M=fs.readFileSync('supabase/migrations/20261130300000_doctor_contracts_all.sql','utf8'),R=fs.readFileSync('supabase/rollbacks/20261130300000_doctor_contracts_all.rollback.sql','utf8');
 const M2=fs.readFileSync('supabase/migrations/20261130310000_doctor_contracts_all_v2.sql','utf8'),R2=fs.readFileSync('supabase/rollbacks/20261130310000_doctor_contracts_all_v2.rollback.sql','utf8');
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
  create table admins(id uuid primary key,role text);create table perms(admin uuid,action text);
  create function my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('app.me',true),'')::uuid$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select exists(select 1 from perms where admin=my_admin_id() and action=p)$$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql as $$begin if not clinic_finance.allowed(p) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501';end if;return my_admin_id();end $$;
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,doctor_name text,status text,created_by uuid,created_at timestamptz default now(),valid_from date default '2026-01-01',valid_to date default '2099-12-31',ended_at timestamptz);
  create table clinic_finance.test_flags(id uuid primary key default gen_random_uuid(),record_type text,record_key text,unflagged_at timestamptz,deleted_at timestamptz);`);
 const FM=id(),ACC=id(),REC=id();await q("insert into admins values($1,'financial_manager'),($2,'accountant'),($3,'reception')",[FM,ACC,REC]);
 await q("insert into perms values($1,'view'),($1,'review'),($2,'view'),($2,'create')",[FM,ACC]);
 await q(`insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,status,created_by,created_at)
   select 'EMP-'||lpad((1+g%60)::text,3,'0'),'د. '||(1+g%60),'active',$1,timestamptz '2026-01-01'+g*interval '1 hour' from generate_series(0,539) g`,[FM]);
 await q("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,status,created_by) values('EMP-900','د. مرفوض','rejected',$1),('EMP-901','د. معلّق','pending',$2)",[FM,ACC]);
 // ending soon / expired / ended (all on doctor EMP-001), and the owner's test doctor (flagged) + an unflagged old flag
 await q("update clinic_finance.doctor_contracts set valid_to=(now() at time zone 'Africa/Cairo')::date+10 where id in (select id from clinic_finance.doctor_contracts where doctor_key='EMP-001' order by created_at limit 2)");
 await q("update clinic_finance.doctor_contracts set valid_to='2026-01-31' where id in (select id from clinic_finance.doctor_contracts where doctor_key='EMP-002' order by created_at limit 1)");
 await q("update clinic_finance.doctor_contracts set ended_at=now() where id in (select id from clinic_finance.doctor_contracts where doctor_key='EMP-003' order by created_at limit 1)");
 await q("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,status,created_by) values('EMP-000059','اختبار - طبيب تجربة','active',$1),('EMP-777','د. علامة اتشالت','active',$1)",[FM]);
 await q("insert into clinic_finance.test_flags(record_type,record_key) values('doctor_key','EMP-000059')");await q("insert into clinic_finance.test_flags(record_type,record_key,unflagged_at) values('doctor_key','EMP-777',now())");
 await assert.rejects(db.exec(M2),/طبّق 20261130300000/,'v2 needs 300000');
 await db.exec(M);
 const as=async who=>{await q("select set_config('app.me',$1,false)",[who]);return (await one("select public.clinic_finance_doctor_contracts_all() r")).r;};
 // 300000 (live): no cap, test doctor still listed
 let r0=await as(FM);assert.equal(r0.total,544);assert.ok(r0.contracts.some(c=>c.doctor_key==='EMP-000059'));assert.equal(r0.test_keys,undefined);
 await db.exec(M2);
 let r=await as(FM);assert.equal(r.total,543);assert.equal(r.contracts.length,543,'no 500 cap');assert.deepEqual(r.by_status,{active:541,rejected:1,pending:1});assert.equal(r.doctors,63);assert.equal(r.truncated,false);
 assert.ok(!r.contracts.some(c=>c.doctor_key==='EMP-000059'),'flagged test doctor hidden');assert.deepEqual(r.test_keys,['EMP-000059']);assert.ok(r.contracts.some(c=>c.doctor_key==='EMP-777'),'unflagged → shown');
 assert.equal(r.active_now,539,'541 active − 1 expired − 1 ended');assert.equal(r.ending_30,2);assert.equal(r.doctors_active,61,'60 + EMP-777');
 r=await as(ACC);assert.equal(r.total,542,'accountant: active + own pending');assert.equal(r.contracts.length,542);assert.ok(!r.contracts.some(c=>c.status==='rejected'));
 await assert.rejects(as(REC),/صلاحية/,'no finance view → refused');
 await assert.rejects(db.exec(M2),/تم تطبيق هذا الملف من قبل/);await assert.rejects(db.exec(M),/تم تطبيق هذا الملف من قبل/);
 // removing the flag brings the doctor back at once
 await q("update clinic_finance.test_flags set unflagged_at=now() where record_key='EMP-000059'");r=await as(FM);assert.ok(r.contracts.some(c=>c.doctor_key==='EMP-000059'));assert.deepEqual(r.test_keys,[]);
 await q("update clinic_finance.test_flags set unflagged_at=null where record_key='EMP-000059'");
 // v2 rollback → the 300000 body (test doctor shown, no extra keys); then 300000 rollback
 await db.exec(R2);r=await as(FM);assert.equal(r.test_keys,undefined);assert.equal(r.total,544);
 await db.exec(R);assert.equal((await one("select to_regprocedure('public.clinic_finance_doctor_contracts_all()') x")).x,null);
 console.log('PASS doctor contracts all SQL: every visible contract (543 reviewer / 542 accountant), server counts (status, doctors, active now, ending 30), test-flagged doctor hidden + back when unflagged, v2 on top of the live 300000 + its rollback, refused without view, idempotent, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
