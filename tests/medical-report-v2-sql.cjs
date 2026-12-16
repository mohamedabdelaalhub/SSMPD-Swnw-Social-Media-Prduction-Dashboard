// ci:fast
// «التقرير الطبي» v2 (20261215900000): reception writes → always «مستني اعتماد»; one approval from the report's own doctor, the general
// manager or the super admin; non-approvers edit only a pending report (reception: their own); the doctors list and the caller's keys;
// the doctor reads his pending report; existing reports stay approved; the migration runs twice; the rollback restores the old policies.
const fs = require('fs'), assert = require('node:assert/strict'), { PGlite } = require('@electric-sql/pglite'), { randomUUID } = require('crypto');
const MIG = 'supabase/migrations/20261215900000_medical_report_v2.sql', RB = 'supabase/rollbacks/20261215900000_medical_report_v2.rollback.sql';
(async () => {
  const db = new PGlite(), id = () => randomUUID();
  const rec = id(), rec2 = id(), d1 = id(), d2 = id(), gm = id(), sup = id(), arc = id(), cs = id(), p = id(), legacy = id(), ws = id(), wsTrial = id();
  try {
    await db.exec(`create role authenticated; create role anon; create schema auth;
      create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.user',true),'')::uuid$$;
      create table public.admins(id uuid primary key, user_id uuid, name text, role text, active boolean default true,
        has_archive_access boolean default false, has_archive_reception_access boolean default false);
      create function public.has_role(r text) returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where user_id=auth.uid() and active and role=r)$$;
      create function public.has_archive_access() returns boolean language sql stable security definer as $$select coalesce((select has_archive_access from public.admins where user_id=auth.uid() and active),false) or public.has_role('super_admin')$$;
      create function public.has_archive_reception_access() returns boolean language sql stable security definer as $$select coalesce((select has_archive_reception_access from public.admins where user_id=auth.uid() and active),false)$$;
      create function public.has_archive_review_access() returns boolean language sql stable security definer as $$select public.has_role('super_admin')$$;
      create function public.can_manage_all_content() returns boolean language sql stable security definer as $$select exists(select 1 from public.admins where user_id=auth.uid() and active and role in ('super_admin','general_manager'))$$;
      create function public.can_access_leads() returns boolean language sql stable security definer as $$select public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')$$;
      create function public.my_admin_id() returns uuid language sql stable security definer as $$select id from public.admins where user_id=auth.uid() and active$$;
      create table public.assigned(admin_id uuid, patient_id uuid);
      create function public.is_assigned_doctor_for_patient(p uuid) returns boolean language sql stable security definer as $$select exists(select 1 from public.assigned a join public.admins m on m.id=a.admin_id where m.user_id=auth.uid() and a.patient_id=p)$$;
      create schema clinic_people; create table clinic_people.people(admin_id uuid, doctor_key text);
      create function public.report_my_doctor_keys() returns setof text language sql stable security definer as $$select distinct p.doctor_key from clinic_people.people p where p.admin_id=public.my_admin_id() and nullif(btrim(p.doctor_key),'') is not null$$;
      revoke all on function public.report_my_doctor_keys() from public, anon, authenticated;
      create schema clinic_reception; create table clinic_reception.workspaces(id uuid primary key, mode text);
      create table clinic_reception.providers(id uuid primary key default gen_random_uuid(), workspace_id uuid, name text, doctor_key text, department text, active boolean default true);
      create table public.patients(id uuid primary key, full_name text);
      create table public.patient_medical_reports(id uuid primary key default gen_random_uuid(), patient_id uuid not null references public.patients(id) on delete cascade,
        report_date date not null default current_date, body_text text not null default '', doctor_name text not null default 'د.دينا حسني',
        created_by uuid references public.admins(id), created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
        specialty text not null default '');
      alter table public.patients enable row level security; create policy pr on public.patients for select using (public.has_archive_access() or public.can_access_leads());
      alter table public.patient_medical_reports enable row level security;
      create policy "medical reports read" on public.patient_medical_reports for select using (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.is_assigned_doctor_for_patient(patient_id));
      create policy "medical reports write" on public.patient_medical_reports for insert with check (public.has_archive_access() or public.can_manage_all_content());
      create policy "medical reports update" on public.patient_medical_reports for update using (public.has_archive_access() or public.can_manage_all_content());
      create policy "medical reports delete" on public.patient_medical_reports for delete using (public.has_archive_access() or public.can_manage_all_content());
      grant usage on schema public, auth to authenticated; grant select, insert, update, delete on public.patient_medical_reports to authenticated; grant select on public.patients to authenticated;`);
    await db.query(`insert into public.admins(id,user_id,name,role) values ($1,$1,'مازن','reception'),($2,$2,'زينة','reception'),($3,$3,'د. يحيى','sono_doctor'),
      ($4,$4,'د. دينا','sono_doctor'),($5,$5,'المدير','general_manager'),($6,$6,'سوبر','super_admin'),($7,$7,'أرشيف','nursing'),($8,$8,'خدمة','customer_service')`, [rec, rec2, d1, d2, gm, sup, arc, cs]);
    await db.query('update public.admins set has_archive_access=true where id=$1', [arc]);
    await db.query('update public.admins set has_archive_reception_access=true where id=$1', [cs]);
    await db.query("insert into clinic_people.people values ($1,'DR-1'),($2,'DR-2')", [d1, d2]);
    await db.query("insert into clinic_reception.workspaces values ($1,'live'),($2,'trial')", [ws, wsTrial]);
    await db.query(`insert into clinic_reception.providers(workspace_id,name,doctor_key,department,active) values
      ($1,'د. يحيى زكريا','DR-1','مخ وأعصاب',true),($1,'د. دينا حسني','DR-2','جلدية',true),($1,'التمريض',null,'التمريض',true),
      ($1,'د. قديم','DR-9','باطنة',false),($2,'طبيب تجربة','DR-T','تجربة',true)`, [ws, wsTrial]);
    await db.query("insert into public.patients values ($1,'مريض تجربة')", [p]);
    await db.query('insert into public.assigned values ($1,$2)', [d1, p]); // d1 follows the patient; d2 does not
    await db.query("insert into public.patient_medical_reports(id,patient_id,body_text) values ($1,$2,'تقرير قديم')", [legacy, p]);

    const M = fs.readFileSync(MIG, 'utf8');
    assert.match(M, /^-- [\s\S]*Rollback: supabase\/rollbacks\/20261215900000_medical_report_v2\.rollback\.sql/m, 'header names the rollback');
    assert(fs.existsSync(RB), 'rollback file exists');
    await db.exec(M); await db.exec(M); // idempotent

    const as = async u => { await db.exec('reset role'); await db.query("select set_config('test.user',$1,false)", [u]); await db.exec('set role authenticated'); };
    const row = async r => { await db.exec('reset role'); return (await db.query('select * from public.patient_medical_reports where id=$1', [r])).rows[0]; };
    const ins = async (who, extra) => { await as(who); const cols = Object.assign({ patient_id: p, body_text: 'نص', doctor_name: 'د. يحيى زكريا', doctor_key: 'DR-1' }, extra || {});
      const k = Object.keys(cols).filter(x => cols[x] !== undefined); return (await db.query(`insert into public.patient_medical_reports(${k.join(',')}) values (${k.map((_, i) => '$' + (i + 1)).join(',')}) returning id`, k.map(x => cols[x]))).rows[0].id; };

    // existing reports stay approved
    let L = await row(legacy); assert.equal(L.status, 'approved'); assert.equal(L.language, 'ar'); assert.equal(L.body_text_en, '');

    // reception: always pending, even when asking for «approved»; created_by = the writer
    const r1 = await ins(rec, { status: 'approved', created_by: sup, approved_by: sup });
    let R = await row(r1); assert.equal(R.status, 'pending'); assert.equal(R.created_by, rec); assert.equal(R.approved_by, null); assert.equal(R.approved_at, null);
    // archive-reception account (customer service + flag) writes too → pending
    const r2 = await ins(cs, { doctor_key: 'DR-2', doctor_name: 'د. دينا حسني' }); assert.equal((await row(r2)).status, 'pending');
    // reception edits own pending report; it stays pending; cannot approve; cannot touch someone else's
    await as(rec); await db.query("update public.patient_medical_reports set body_text='نص معدل', language='both', body_text_en='Edited' where id=$1", [r1]);
    R = await row(r1); assert.equal(R.body_text, 'نص معدل'); assert.equal(R.status, 'pending'); assert.equal(R.language, 'both');
    await as(rec); await assert.rejects(() => db.query("update public.patient_medical_reports set status='approved' where id=$1", [r1]), /الاعتماد للطبيب/);
    await as(rec2); await assert.rejects(() => db.query("update public.patient_medical_reports set body_text='x' where id=$1", [r1]), /كتبتها بس/);
    await as(rec); await assert.rejects(() => db.query('select public.medical_report_approve($1)', [r1]), /الاعتماد للطبيب/);
    // another doctor cannot approve; the report's own doctor can (RPC), stamping who and when
    await as(d2); await assert.rejects(() => db.query('select public.medical_report_approve($1)', [r1]), /الاعتماد للطبيب/);
    await as(d1); const ap = (await db.query('select public.medical_report_approve($1) r', [r1])).rows[0].r; assert.equal(ap.status, 'approved');
    R = await row(r1); assert.equal(R.status, 'approved'); assert.equal(R.approved_by, d1); assert(R.approved_at);
    // after approval reception cannot edit it any more
    await as(rec); await assert.rejects(() => db.query("update public.patient_medical_reports set body_text='y' where id=$1", [r1]), /اتعتمد خلاص/);
    // general manager approves the other one by a plain update; approved_by stamped
    await as(gm); await db.query("update public.patient_medical_reports set status='approved' where id=$1", [r2]);
    R = await row(r2); assert.equal(R.status, 'approved'); assert.equal(R.approved_by, gm);
    // approvers' own reports are approved at once
    const r3 = await ins(gm); R = await row(r3); assert.equal(R.status, 'approved'); assert.equal(R.approved_by, gm); assert(R.approved_at);
    const r4 = await ins(sup, { doctor_key: null }); assert.equal((await row(r4)).status, 'approved');
    const r5 = await ins(d1); assert.equal((await row(r5)).status, 'approved', 'a doctor\'s own report');
    const r6 = await ins(d1, { doctor_key: 'DR-2' }); assert.equal((await row(r6)).status, 'pending', 'a doctor writing for another doctor waits for that doctor');
    // full archive (not an approver): writes pending, may fix any pending report, not an approved one
    const r7 = await ins(arc); assert.equal((await row(r7)).status, 'pending');
    await as(arc); await db.query("update public.patient_medical_reports set specialty='عظام' where id=$1", [r6]); assert.equal((await row(r6)).specialty, 'عظام');
    await as(arc); await assert.rejects(() => db.query("update public.patient_medical_reports set body_text='z' where id=$1", [r3]), /اتعتمد خلاص/);
    // an approver editing an approved report keeps it approved (stamped by the editor)
    await as(sup); await db.query("update public.patient_medical_reports set body_text='تصحيح' where id=$1", [r1]);
    R = await row(r1); assert.equal(R.status, 'approved'); assert.equal(R.approved_by, sup);
    // language needs its text
    await assert.rejects(() => ins(gm, { language: 'en', body_text: '' }), /بالإنجليزي/);
    await assert.rejects(() => ins(gm, { language: 'both', body_text_en: 'x', body_text: ' ' }), /بالعربي/);
    const r8 = await ins(gm, { language: 'en', body_text: '', body_text_en: 'Report', doctor_name_en: 'Dr. Yehia Zakaria', specialty_en: 'Neurology' });
    assert.equal((await row(r8)).language, 'en');
    // reads: a doctor who does not follow the patient (no archive, no leads) still sees the reports written in his name — to approve them
    await as(d2); assert.equal((await db.query('select id from public.patient_medical_reports where id=$1', [r5])).rows.length, 0);
    await as(d2); assert.equal((await db.query('select id from public.patient_medical_reports where id=$1', [r6])).rows.length, 1);
    await as(d2); await db.query('select public.medical_report_approve($1)', [r6]); assert.equal((await row(r6)).status, 'approved');
    // writers only: a customer-service account without the archive flag cannot write
    await db.exec('reset role'); await db.query('update public.admins set has_archive_reception_access=false where id=$1', [cs]);
    await assert.rejects(() => ins(cs), /row-level security|policy/i);
    await db.exec('reset role'); await db.query('update public.admins set has_archive_reception_access=true where id=$1', [cs]);
    // the form's data
    await as(rec); let C = (await db.query('select public.medical_report_context() c')).rows[0].c;
    assert.equal(C.can_write, true); assert.equal(C.approve_all, false); assert.equal(C.full_archive, false); assert.deepEqual(C.my_doctor_keys, []);
    assert.deepEqual(C.doctors.map(d => d.key + ':' + d.specialty).sort(), ['DR-1:مخ وأعصاب', 'DR-2:جلدية'], 'live, active, with a doctor key only');
    assert.deepEqual(C.en['DR-1'], { name_en: 'Dr. Yehia Zakaria', specialty_en: 'Neurology' }, 'last English name per doctor');
    await as(d1); C = (await db.query('select public.medical_report_context() c')).rows[0].c; assert.deepEqual(C.my_doctor_keys, ['DR-1']);
    await as(gm); C = (await db.query('select public.medical_report_context() c')).rows[0].c; assert.equal(C.approve_all, true); assert.equal(C.full_archive, true);
    // a direct status flip by a server path is untouched by the guard (service role / definer); old deletes unchanged
    await as(rec); await assert.rejects(async () => { const n = (await db.query('delete from public.patient_medical_reports where id=$1 returning id', [r7])).rows.length; if (!n) throw new Error('row-level security'); }, /row-level security/);

    // rollback restores the old shape and policies
    await db.exec('reset role'); await db.exec(fs.readFileSync(RB, 'utf8'));
    const cols = (await db.query("select column_name from information_schema.columns where table_name='patient_medical_reports'")).rows.map(r => r.column_name);
    for (const c of ['status', 'language', 'body_text_en', 'doctor_key', 'approved_by']) assert(!cols.includes(c), c + ' dropped');
    await assert.rejects(() => ins(rec, { doctor_key: undefined }), /row-level security|policy/i, 'reception cannot write after rollback');
    await ins(arc, { doctor_key: undefined });
    await db.exec('reset role'); assert.equal((await db.query("select count(*)::int n from pg_proc where proname like 'medical_report%'")).rows[0].n, 0, 'functions dropped');
    console.log('medical report v2 sql: ok');
  } catch (e) { console.error(e); process.exitCode = 1; } finally { await db.close(); }
})();
