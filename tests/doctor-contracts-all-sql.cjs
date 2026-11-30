// 20261130300000: clinic_finance_doctor_contracts_all returns EVERY visible contract (no 500 cap) with server counts; same visibility
// as the snapshot (view access; reviewer sees all, others active + own); no access → refused; idempotent guard; rollback.
const fs=require('fs'),assert=require('node:assert/strict'),{PGlite}=require('@electric-sql/pglite'),{randomUUID:id}=require('crypto');
(async()=>{const db=new PGlite(),q=(s,p)=>db.query(s,p),one=async(s,p)=>(await q(s,p)).rows[0];
 const M=fs.readFileSync('supabase/migrations/20261130300000_doctor_contracts_all.sql','utf8'),R=fs.readFileSync('supabase/rollbacks/20261130300000_doctor_contracts_all.rollback.sql','utf8');
 await db.exec(`create role authenticated;create role anon;create schema clinic_finance;
  create table admins(id uuid primary key,role text);create table perms(admin uuid,action text);
  create function my_admin_id() returns uuid language sql stable as $$select nullif(current_setting('app.me',true),'')::uuid$$;
  create function clinic_finance.allowed(p text) returns boolean language sql stable as $$select exists(select 1 from perms where admin=my_admin_id() and action=p)$$;
  create function clinic_finance.require_access(p text) returns uuid language plpgsql as $$begin if not clinic_finance.allowed(p) then raise exception 'ليس لديك صلاحية لهذه العملية المالية' using errcode='42501';end if;return my_admin_id();end $$;
  create table clinic_finance.doctor_contracts(id uuid primary key default gen_random_uuid(),doctor_key text,doctor_name text,status text,created_by uuid,created_at timestamptz default now());`);
 const FM=id(),ACC=id(),REC=id();await q("insert into admins values($1,'financial_manager'),($2,'accountant'),($3,'reception')",[FM,ACC,REC]);
 await q("insert into perms values($1,'view'),($1,'review'),($2,'view'),($2,'create')",[FM,ACC]);
 await q(`insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,status,created_by,created_at)
   select 'EMP-'||lpad((1+g%60)::text,3,'0'),'د. '||(1+g%60),'active',$1,timestamptz '2026-01-01'+g*interval '1 hour' from generate_series(0,539) g`,[FM]);
 await q("insert into clinic_finance.doctor_contracts(doctor_key,doctor_name,status,created_by) values('EMP-900','د. مرفوض','rejected',$1),('EMP-901','د. معلّق','pending',$2)",[FM,ACC]);
 await db.exec(M);
 const as=async who=>{await q("select set_config('app.me',$1,false)",[who]);return (await one("select public.clinic_finance_doctor_contracts_all() r")).r;};
 let r=await as(FM);assert.equal(r.total,542);assert.equal(r.contracts.length,542,'no 500 cap');assert.deepEqual(r.by_status,{active:540,rejected:1,pending:1});assert.equal(r.doctors,62);assert.equal(r.truncated,false);
 r=await as(ACC);assert.equal(r.total,541,'accountant: active + own pending');assert.equal(r.contracts.length,541);assert.ok(!r.contracts.some(c=>c.status==='rejected'));
 await assert.rejects(as(REC),/صلاحية/,'no finance view → refused');
 await assert.rejects(db.exec(M),/تم تطبيق هذا الملف من قبل/);
 await db.exec(R);assert.equal((await one("select to_regprocedure('public.clinic_finance_doctor_contracts_all()') x")).x,null);
 console.log('PASS doctor contracts all SQL: every visible contract (542 for reviewer, 541 for accountant), server counts by status + doctors, refused without view, idempotent, rollback.');
})().catch(e=>{console.error(e);process.exit(1);});
