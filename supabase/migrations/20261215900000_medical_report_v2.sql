-- «التقرير الطبي» v2 (owner 2026-12-15, sample approved + main chat: «الريسبشن يقدر يكتب التقرير من ورقة الدكتور، بس قبل ما يطلع للمريض
-- لازم اعتماد من الدكتور أو السوبر أدمن أو المدير — واحد بس يكفي»):
--   * public.patient_medical_reports gets: language ('ar' | 'en' | 'both', default 'ar'), body_text_en, doctor_name_en, specialty_en,
--     doctor_key (the center's doctor: clinic_reception.providers.doctor_key — the same key clinic_people.people links to a login),
--     status ('pending' | 'approved', default 'approved' so every existing report stays as it is), approved_by, approved_at.
--     created_by already exists.
--   * Who writes (RLS insert / update): full archive (has_archive_access), super admin / general manager (can_manage_all_content),
--     reception (role) and archive-reception accounts (has_archive_reception_access), «طبيب سونو» accounts and any login linked to a
--     doctor key. Inserts also need the patient to be one the writer can open (archive / leads / archive reception / assigned doctor).
--   * Who approves (any one is enough): the report's own doctor (doctor_key ∈ public.report_my_doctor_keys()), the general manager,
--     the super admin. public.medical_report_can_approve(doctor_key).
--   * Trigger public.medical_report_guard() (client writes only — current_user = 'authenticated'):
--       insert by an approver → approved (approved_by / approved_at = the writer); by anyone else → ALWAYS pending (forced);
--       created_by is always the writer;
--       update by a non-approver: only a pending report, only their own unless they have the full archive, and it stays pending
--       (asking for «approved» is refused); update by an approver: «approved» stamps approved_by / approved_at.
--   * public.medical_report_approve(p_id) — the «اعتماد» button (approver only, stamps who and when).
--   * public.medical_report_context() — the form's data: the center's doctors (live reception workspace, active, with a doctor key;
--     specialty = the provider's department), the caller's doctor keys, can_write / approve_all / full_archive, and the last English
--     doctor name / specialty written for each doctor key (to prefill the English fields).
--   * Read policy: + archive-reception accounts and the report's own doctor (so the doctor can see and approve a pending report).
-- Idempotent (if not exists / create or replace / drop … if exists). No money, no existing report changes.
-- The patient portal shows approved reports only (supabase/functions/patient-portal-documents — redeploy that function).
-- Rollback: supabase/rollbacks/20261215900000_medical_report_v2.rollback.sql
begin;

do $$ begin
  if to_regclass('public.patient_medical_reports') is null then raise exception 'جدول التقارير الطبية مش موجود'; end if;
  if to_regprocedure('public.has_archive_access()') is null or to_regprocedure('public.can_manage_all_content()') is null
     or to_regprocedure('public.has_archive_reception_access()') is null or to_regprocedure('public.has_role(text)') is null
     or to_regprocedure('public.can_access_leads()') is null or to_regprocedure('public.has_archive_review_access()') is null
     or to_regprocedure('public.is_assigned_doctor_for_patient(uuid)') is null or to_regprocedure('public.my_admin_id()') is null
     or to_regprocedure('public.report_my_doctor_keys()') is null then
    raise exception 'دوال الصلاحيات المطلوبة مش موجودة (الأرشيف / استقبال الأرشيف / مفاتيح الطبيب)';
  end if;
end $$;

alter table public.patient_medical_reports add column if not exists language text not null default 'ar'
  constraint patient_medical_reports_language_check check (language in ('ar', 'en', 'both'));
alter table public.patient_medical_reports add column if not exists body_text_en text not null default '';
alter table public.patient_medical_reports add column if not exists doctor_name_en text not null default '';
alter table public.patient_medical_reports add column if not exists specialty_en text not null default '';
alter table public.patient_medical_reports add column if not exists doctor_key text;
alter table public.patient_medical_reports add column if not exists status text not null default 'approved'
  constraint patient_medical_reports_status_check check (status in ('pending', 'approved'));
alter table public.patient_medical_reports add column if not exists approved_by uuid references public.admins(id);
alter table public.patient_medical_reports add column if not exists approved_at timestamptz;
create index if not exists patient_medical_reports_pending_idx on public.patient_medical_reports (doctor_key) where status = 'pending';

-- ---------- helpers ----------
create or replace function public.medical_report_is_my_doctor(p_key text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select nullif(btrim(coalesce(p_key, '')), '') is not null and p_key in (select k from public.report_my_doctor_keys() k)
$$;
revoke all on function public.medical_report_is_my_doctor(text) from public, anon;
grant execute on function public.medical_report_is_my_doctor(text) to authenticated;

create or replace function public.medical_report_can_approve(p_key text) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null
     and (public.has_role('super_admin') or public.has_role('general_manager') or public.medical_report_is_my_doctor(p_key))
$$;
revoke all on function public.medical_report_can_approve(text) from public, anon;
grant execute on function public.medical_report_can_approve(text) to authenticated;

create or replace function public.medical_report_can_write() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (
    public.has_archive_access() or public.can_manage_all_content() or public.has_role('reception')
    or public.has_archive_reception_access() or public.has_role('sono_doctor')
    or exists (select 1 from public.report_my_doctor_keys()))
$$;
revoke all on function public.medical_report_can_write() from public, anon;
grant execute on function public.medical_report_can_write() to authenticated;

-- ---------- RLS ----------
drop policy if exists "medical reports read" on public.patient_medical_reports;
create policy "medical reports read" on public.patient_medical_reports
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
    or public.has_archive_reception_access() or public.medical_report_is_my_doctor(doctor_key)
  );
drop policy if exists "medical reports write" on public.patient_medical_reports;
create policy "medical reports write" on public.patient_medical_reports
  for insert with check (
    public.medical_report_can_write() and (
      public.has_archive_access() or public.can_manage_all_content() or public.can_access_leads()
      or public.has_archive_reception_access() or public.is_assigned_doctor_for_patient(patient_id)
      or public.medical_report_is_my_doctor(doctor_key))
  );
drop policy if exists "medical reports update" on public.patient_medical_reports;
create policy "medical reports update" on public.patient_medical_reports
  for update using (public.medical_report_can_write() or public.medical_report_is_my_doctor(doctor_key))
  with check (public.medical_report_can_write() or public.medical_report_is_my_doctor(doctor_key));
-- «medical reports delete» stays as it was (full archive / super admin / general manager).

-- ---------- the guard ----------
create or replace function public.medical_report_guard() returns trigger
language plpgsql set search_path = pg_catalog, public as $$
declare me uuid; appr boolean;
begin
  if current_user <> 'authenticated' then return new; end if;   -- server-side paths (approve RPC, service role) check themselves
  me := public.my_admin_id();
  if me is null then raise exception 'سجّل الدخول الأول' using errcode = '42501'; end if;
  new.language := coalesce(nullif(btrim(coalesce(new.language, '')), ''), 'ar');
  if new.language in ('ar', 'both') and btrim(coalesce(new.body_text, '')) = '' then raise exception 'اكتب نص التقرير بالعربي'; end if;
  if new.language in ('en', 'both') and btrim(coalesce(new.body_text_en, '')) = '' then raise exception 'اكتب نص التقرير بالإنجليزي'; end if;
  if tg_op = 'INSERT' then
    new.created_by := me;
    if public.medical_report_can_approve(new.doctor_key) then
      new.status := coalesce(nullif(new.status, ''), 'approved');
    else
      new.status := 'pending';                                     -- reception / anyone else: waits for one approval
    end if;
    if new.status = 'approved' then new.approved_by := me; new.approved_at := now();
    else new.approved_by := null; new.approved_at := null; end if;
    return new;
  end if;
  -- UPDATE
  new.created_by := old.created_by; new.created_at := old.created_at; new.patient_id := old.patient_id;
  appr := public.medical_report_can_approve(old.doctor_key) and public.medical_report_can_approve(new.doctor_key);
  if not appr then
    if old.status <> 'pending' then
      raise exception 'التقرير اتعتمد خلاص — التعديل للطبيب صاحب التقرير أو المدير أو السوبر أدمن بس' using errcode = '42501';
    end if;
    if old.created_by is distinct from me and not public.has_archive_access() and not public.can_manage_all_content() then
      raise exception 'تقدر تعدّل التقارير اللي انت كتبتها بس' using errcode = '42501';
    end if;
    if new.status = 'approved' then
      raise exception 'الاعتماد للطبيب صاحب التقرير أو المدير أو السوبر أدمن بس' using errcode = '42501';
    end if;
    new.status := 'pending'; new.approved_by := null; new.approved_at := null;
    return new;
  end if;
  if new.status = 'approved' then
    if old.status is distinct from 'approved' or new.approved_by is null
       or (new.body_text, new.body_text_en, new.language, new.doctor_key, new.doctor_name, new.doctor_name_en, new.specialty, new.specialty_en, new.report_date)
          is distinct from
          (old.body_text, old.body_text_en, old.language, old.doctor_key, old.doctor_name, old.doctor_name_en, old.specialty, old.specialty_en, old.report_date) then
      new.approved_by := me; new.approved_at := now();
    else
      new.approved_by := old.approved_by; new.approved_at := old.approved_at;
    end if;
  else
    new.approved_by := null; new.approved_at := null;
  end if;
  return new;
end $$;
drop trigger if exists medical_report_guard on public.patient_medical_reports;
create trigger medical_report_guard before insert or update on public.patient_medical_reports
  for each row execute function public.medical_report_guard();

-- ---------- «اعتماد» ----------
create or replace function public.medical_report_approve(p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r public.patient_medical_reports%rowtype;
begin
  if me is null then raise exception 'سجّل الدخول الأول' using errcode = '42501'; end if;
  select * into r from public.patient_medical_reports where id = p_id for update;
  if not found then raise exception 'التقرير مش موجود'; end if;
  if not public.medical_report_can_approve(r.doctor_key) then
    raise exception 'الاعتماد للطبيب صاحب التقرير أو المدير أو السوبر أدمن بس' using errcode = '42501';
  end if;
  if r.status <> 'approved' then
    update public.patient_medical_reports set status = 'approved', approved_by = me, approved_at = now(), updated_at = now()
     where id = p_id returning * into r;
  end if;
  return to_jsonb(r);
end $$;
revoke all on function public.medical_report_approve(uuid) from public, anon;
grant execute on function public.medical_report_approve(uuid) to authenticated;

-- ---------- the form's data ----------
create or replace function public.medical_report_context() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare docs jsonb := '[]'::jsonb; en jsonb := '{}'::jsonb; keys jsonb := '[]'::jsonb; can_w boolean := public.medical_report_can_write();
begin
  if public.my_admin_id() is null then raise exception 'سجّل الدخول الأول' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(k order by k), '[]'::jsonb) into keys from (select distinct k from public.report_my_doctor_keys() k) x;
  if can_w then
    if to_regclass('clinic_reception.providers') is not null and to_regclass('clinic_reception.workspaces') is not null then
      execute $q$
        select coalesce(jsonb_agg(jsonb_build_object('key', d.doctor_key, 'name', d.name, 'specialty', d.department) order by d.name), '[]'::jsonb)
          from (select distinct on (btrim(p.doctor_key)) btrim(p.doctor_key) doctor_key, p.name, p.department
                  from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
                 where w.mode = 'live' and p.active and nullif(btrim(coalesce(p.doctor_key, '')), '') is not null
                 order by btrim(p.doctor_key), p.name) d $q$ into docs;
    end if;
    select coalesce(jsonb_object_agg(x.doctor_key, jsonb_build_object('name_en', x.doctor_name_en, 'specialty_en', x.specialty_en)), '{}'::jsonb) into en
      from (select distinct on (doctor_key) doctor_key, doctor_name_en, specialty_en from public.patient_medical_reports
             where doctor_key is not null and (doctor_name_en <> '' or specialty_en <> '')
             order by doctor_key, coalesce(updated_at, created_at) desc) x;
  end if;
  return jsonb_build_object('can_write', can_w,
    'approve_all', public.has_role('super_admin') or public.has_role('general_manager'),
    'full_archive', public.has_archive_access() or public.can_manage_all_content(),
    'my_doctor_keys', keys, 'doctors', docs, 'en', en);
end $$;
revoke all on function public.medical_report_context() from public, anon;
grant execute on function public.medical_report_context() to authenticated;

commit;
