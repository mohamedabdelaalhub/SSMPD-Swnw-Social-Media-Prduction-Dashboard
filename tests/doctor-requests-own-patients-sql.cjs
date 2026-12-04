// ci:fast
// 20261204130000_doctor_requests_own_patients on PGlite with the real policy shapes: a referred doctor (pending
// patient_doctor_assignments row, has_archive_view_only, NO archive access) inserts + updates prescriptions / lab /
// radiology requests for his assigned patient; refused for another patient (insert, update, moving a row to him);
// cannot delete; cannot read the other patient's rows; an assignment that is no longer pending stops the access;
// archive users unchanged; rollback drops only the two new policies per table.
const fs=require('fs'),assert=require('node:assert/strict');
const {PGlite}=require(require.resolve('@electric-sql/pglite',{paths:[process.env.SSMPD_TEST_MODULES||process.cwd()]}));
const MIG='supabase/migrations/20261204130000_doctor_requests_own_patients.sql',RB='supabase/rollbacks/20261204130000_doctor_requests_own_patients.rollback.sql';
const T=['patient_prescriptions','patient_lab_requests','patient_radiology_requests'];
const U={doc:'00000000-0000-0000-0000-0000000000d1',arch:'00000000-0000-0000-0000-0000000000a1'};
(async()=>{const db=new PGlite();
 await db.exec(`create role authenticated; create schema auth;
  create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
  grant usage on schema auth to authenticated;
  create table public.admins(id uuid primary key default gen_random_uuid(), user_id uuid, role text, active boolean default true,
    has_archive_access boolean default false, has_archive_view_only boolean default false);
  create table public.patients(id uuid primary key default gen_random_uuid());
  create table public.patient_doctor_assignments(patient_id uuid, doctor_id uuid, status text);
  create function public.my_admin_id() returns uuid language sql security definer stable as $$ select id from public.admins where user_id=auth.uid() and active limit 1 $$;
  create function public.has_archive_access() returns boolean language sql security definer stable as $$ select coalesce((select has_archive_access or role='super_admin' from public.admins where user_id=auth.uid() and active limit 1),false) $$;
  create function public.has_archive_review_access() returns boolean language sql stable as $$ select false $$;
  create function public.can_access_leads() returns boolean language sql stable as $$ select false $$;
  create function public.can_manage_all_content() returns boolean language sql stable as $$ select false $$;
  create function public.is_assigned_doctor_for_patient(p_patient_id uuid) returns boolean language sql security definer stable as $$
    select exists (select 1 from public.patient_doctor_assignments where patient_id=p_patient_id and doctor_id=public.my_admin_id() and status='pending') $$;
  insert into public.admins(user_id,role,has_archive_view_only) values ('${U.doc}','sono_doctor',true);
  insert into public.admins(user_id,role,has_archive_access) values ('${U.arch}','general_manager',true);
  insert into public.patients(id) values ('00000000-0000-0000-0000-00000000aaa1'),('00000000-0000-0000-0000-00000000aaa2');
  insert into public.patient_doctor_assignments select '00000000-0000-0000-0000-00000000aaa1', id, 'pending' from public.admins where role='sono_doctor';`);
 // the existing policies (setup.sql shape, lab/radiology without the doctor), RLS on
 for(const t of T){
  await db.exec(`create table public.${t}(id uuid primary key default gen_random_uuid(), patient_id uuid, diagnosis text not null default '');
   alter table public.${t} enable row level security; grant select,insert,update,delete on public.${t} to authenticated;
   create policy "read" on public.${t} for select using (public.has_archive_access() or public.is_assigned_doctor_for_patient(patient_id));
   create policy "write" on public.${t} for insert with check (public.has_archive_access() or public.can_manage_all_content());
   create policy "update" on public.${t} for update using (public.has_archive_access() or public.can_manage_all_content());
   create policy "delete" on public.${t} for delete using (public.has_archive_access() or public.can_manage_all_content());
   insert into public.${t}(patient_id,diagnosis) values ('00000000-0000-0000-0000-00000000aaa1','old mine'),('00000000-0000-0000-0000-00000000aaa2','old other');`);
 }
 const A1='00000000-0000-0000-0000-00000000aaa1',A2='00000000-0000-0000-0000-00000000aaa2';
 const as=async u=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claim.sub',$1,false)",[u]);await db.exec('set role authenticated');};
 const refused=async(sql,a)=>{try{await db.query(sql,a);}catch(e){return e;}throw Error('expected refusal: '+sql);};
 const count=async(t,p)=>(await db.query(`select count(*)::int n from public.${t} where patient_id=$1`,[p])).rows[0].n;

 // before: the doctor cannot write lab / radiology requests at all
 await as(U.doc);
 await refused(`insert into public.patient_lab_requests(patient_id) values ($1)`,[A1]);
 await db.exec('reset role');await db.exec(fs.readFileSync(MIG,'utf8'));await db.exec(fs.readFileSync(MIG,'utf8'));

 for(const t of T){
  await as(U.doc);
  await db.query(`insert into public.${t}(patient_id,diagnosis) values ($1,'new mine')`,[A1]);
  const up=await db.query(`update public.${t} set diagnosis='edited' where patient_id=$1 and diagnosis='new mine'`,[A1]);assert.equal(up.affectedRows,1,t+': doctor updates his row');
  await refused(`insert into public.${t}(patient_id) values ($1)`,[A2]);
  assert.equal((await db.query(`update public.${t} set diagnosis='x' where patient_id=$1`,[A2])).affectedRows,0,t+': no update on another patient');
  await refused(`update public.${t} set patient_id=$1 where patient_id=$2 and diagnosis='edited'`,[A2,A1]);
  assert.equal((await db.query(`delete from public.${t} where patient_id=$1`,[A1])).affectedRows,0,t+': doctor cannot delete');
  assert.equal(await count(t,A2),0,t+': doctor cannot read another patient');
  assert.equal(await count(t,A1),2,t+': doctor reads his patient');
  await as(U.arch);
  await db.query(`insert into public.${t}(patient_id) values ($1)`,[A2]);assert.equal(await count(t,A2),2,t+': archive user unchanged');
 }
 // assignment closed → access gone
 await db.exec('reset role');await db.exec("update public.patient_doctor_assignments set status='done'");
 await as(U.doc);await refused(`insert into public.patient_prescriptions(patient_id) values ($1)`,[A1]);assert.equal(await count('patient_prescriptions',A1),0);
 await db.exec('reset role');await db.exec("update public.patient_doctor_assignments set status='pending'");

 await db.exec(fs.readFileSync(RB,'utf8'));
 const pol=(await db.query(`select tablename,policyname from pg_policies where policyname like 'assigned doctor%'`)).rows;assert.equal(pol.length,0,'rollback drops the 6 policies');
 assert.equal((await db.query(`select count(*)::int n from pg_policies where tablename = any($1)`,[T])).rows[0].n,12,'existing policies untouched');
 await as(U.doc);await refused(`insert into public.patient_radiology_requests(patient_id) values ($1)`,[A1]);
 console.log('doctor-requests-own-patients-sql: ok');
})().catch(e=>{console.error(e);process.exit(1);});
