-- ============================================================
--  SSMPD — إعداد قاعدة بيانات Supabase (مشروع منفصل تماماً)
--  شغّله مرة واحدة: Supabase → SQL Editor → New query → Run
--  آمن للتشغيل أكثر من مرة.
-- ============================================================

-- ============================================================
--  0) دوال مساعدة عامة
-- ============================================================
create extension if not exists pgcrypto;

-- ============================================================
--  1) جدول المستخدمين والأدوار
-- ============================================================
create table if not exists public.admins (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid unique references auth.users(id) on delete cascade,
  email       text not null unique,
  name        text,
  role        text not null default 'page_manager'
              check (role in ('page_manager','designer','approver','general_manager','super_admin')),
  active      boolean not null default true,
  created_at  timestamptz not null default now()
);

-- ترقية جدول قديم كان قبل إضافة دور "مدير عام"
alter table public.admins drop constraint if exists admins_role_check;
alter table public.admins add constraint admins_role_check
  check (role in ('page_manager','designer','approver','general_manager','super_admin'));

create index if not exists admins_email_idx on public.admins (lower(email));

create or replace function public.is_super()
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.admins
    where user_id = auth.uid() and active and role = 'super_admin'
  );
$$;
revoke all on function public.is_super() from public;
grant execute on function public.is_super() to authenticated;

create or replace function public.my_admin_id()
returns uuid language sql security definer stable set search_path = public as $$
  select id from public.admins where user_id = auth.uid() and active limit 1;
$$;
revoke all on function public.my_admin_id() from public;
grant execute on function public.my_admin_id() to authenticated;

create or replace function public.my_role()
returns text language sql security definer stable set search_path = public as $$
  select role from public.admins where user_id = auth.uid() and active limit 1;
$$;
revoke all on function public.my_role() from public;
grant execute on function public.my_role() to authenticated;

-- المدير العام له كل صلاحيات المحتوى زي السوبر أدمن (تخطي مراحل، حذف مواد)،
-- لكن **بدون** إدارة المستخدمين — سياسات جدول admins تحت دي بتستخدم is_super() لوحدها عمداً
create or replace function public.can_manage_all_content()
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.admins
    where user_id = auth.uid() and active and role in ('super_admin','general_manager')
  );
$$;
revoke all on function public.can_manage_all_content() from public;
grant execute on function public.can_manage_all_content() to authenticated;

alter table public.admins enable row level security;

drop policy if exists "read own or pending" on public.admins;
drop policy if exists "super reads all"     on public.admins;
drop policy if exists "super writes all"    on public.admins;
drop policy if exists "claim own invite"    on public.admins;

create policy "read own or pending"
  on public.admins for select to authenticated
  using (
    user_id = auth.uid()
    or (user_id is null and lower(email) = lower(auth.jwt() ->> 'email'))
  );

create policy "super reads all"
  on public.admins for select to authenticated
  using (public.is_super());

create policy "super writes all"
  on public.admins for all to authenticated
  using (public.is_super())
  with check (public.is_super());

create policy "claim own invite"
  on public.admins for update to authenticated
  using (user_id is null and lower(email) = lower(auth.jwt() ->> 'email'))
  with check (user_id = auth.uid());

create or replace function public.guard_admin_changes()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  o jsonb;
  n jsonb;
  k text;
begin
  if public.is_super() then return new; end if;
  if new.role is distinct from old.role or new.active is distinct from old.active then
    raise exception 'غير مسموح بتغيير الدور أو الحالة';
  end if;
  -- 20261107180000: no self-grant of has_*/can_*/is_system_identity, no re-binding a linked account
  if old.user_id is not null and new.user_id is distinct from old.user_id then
    raise exception 'غير مسموح بتغيير ربط الحساب';
  end if;
  o := to_jsonb(old);
  n := to_jsonb(new);
  for k in select jsonb_object_keys(n) loop
    if (k like 'has\_%' or k like 'can\_%' or k = 'is_system_identity')
       and (n -> k) is distinct from (o -> k) then
      raise exception 'غير مسموح بتغيير الصلاحيات (%)', k;
    end if;
  end loop;
  return new;
end $$;

drop trigger if exists admins_guard on public.admins;
create trigger admins_guard before update on public.admins
  for each row execute function public.guard_admin_changes();

-- منع إضافة موظف بإيميل عليه حساب في بوابة المرضى (migration 20261108200000)
create or replace function public.admins_block_patient_portal_email()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
begin
  if new.email is null or to_regclass('public.patient_accounts') is null then return new; end if;
  if tg_op = 'UPDATE' and lower(new.email) = lower(coalesce(old.email, '')) then return new; end if;
  if exists (select 1 from public.patient_accounts p where lower(p.login_email) = lower(btrim(new.email))) then
    raise exception 'الإيميل ده عليه حساب في بوابة المرضى، فمينفعش يبقى حساب موظف. ضيف الموظف بإيميل تاني (زي إيميل الشغل)، وخلي الإيميل ده للمريض.'
      using errcode = 'P0001', hint = 'PATIENT_PORTAL_EMAIL';
  end if;
  return new;
end $$;

revoke all on function public.admins_block_patient_portal_email() from public;

drop trigger if exists admins_block_patient_portal_email on public.admins;
create trigger admins_block_patient_portal_email
  before insert or update of email on public.admins
  for each row execute function public.admins_block_patient_portal_email();

-- ============================================================
--  2) جدول المحتوى — قلب النظام
-- ============================================================
create table if not exists public.content_items (
  id                 uuid primary key default gen_random_uuid(),
  title              text not null,
  body               text,
  stage              text not null default 'idea_selection'
                     check (stage in (
                       'idea_selection','initial_approval','in_design',
                       'final_approval','needs_revision','ready_to_publish','scheduled','published'
                     )),
  created_by         uuid references public.admins(id),
  assigned_designer  uuid references public.admins(id),
  design_file_url    text,
  design_drive_folder text,
  published_url      text,
  published_by       uuid references public.admins(id),
  published_at       timestamptz,
  -- معاد النشر المجدول ومين حددّه — تاب "النشر" بيستخدمهم لحالة "مجدولة للنشر" (قبل التأكيد الفعلي)
  scheduled_publish_at timestamptz,
  scheduled_by        uuid references public.admins(id),
  -- وقت ما المصمم دوس "استلام" فعلياً (يميّز "في انتظار الاستلام" عن "تم الاستلام" في شاشة التصميم)
  design_received_at timestamptz,
  -- سجل تلقائي بكل انتقالة مرحلة [{stage,at},...] — بيُستخدم لحساب مدة رحلة الفكرة للنشر ومدة كل مرحلة في تقرير الأرشيف
  stage_history       jsonb not null default '[]'::jsonb,
  -- تمييز المحتوى: سونو أو د. دينا — بيحدده منشئ المحتوى، ويظهر لكل الأدوار في كل مرحلة
  brand               text check (brand in ('sono','dr_dina')),
  -- المنصة اللي اتنشر عليها (بتتحدد وقت النشر)
  publish_platform    text check (publish_platform in ('facebook','instagram','tiktok','youtube','website')),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

-- ترقية جدول قديم كان قبل إضافة الأعمدة دي
alter table public.content_items add column if not exists design_received_at timestamptz;
alter table public.content_items add column if not exists stage_history jsonb not null default '[]'::jsonb;
alter table public.content_items add column if not exists brand text;
alter table public.content_items drop constraint if exists content_items_brand_check;
alter table public.content_items add constraint content_items_brand_check check (brand in ('sono','dr_dina'));
alter table public.content_items add column if not exists publish_platform text;
alter table public.content_items drop constraint if exists content_items_publish_platform_check;
alter table public.content_items add constraint content_items_publish_platform_check
  check (publish_platform in ('facebook','instagram','tiktok','youtube','website'));
-- ترقية جدول قديم كان قبل إضافة مرحلة "مجدولة للنشر" (تاب النشر)
alter table public.content_items add column if not exists scheduled_publish_at timestamptz;
alter table public.content_items add column if not exists scheduled_by uuid references public.admins(id);
alter table public.content_items drop constraint if exists content_items_stage_check;
alter table public.content_items add constraint content_items_stage_check
  check (stage in (
    'idea_selection','initial_approval','in_design',
    'final_approval','needs_revision','ready_to_publish','scheduled','published'
  ));

create index if not exists content_items_stage_idx on public.content_items (stage);
create index if not exists content_items_created_by_idx on public.content_items (created_by);

create or replace function public.touch_updated_at()
returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

drop trigger if exists content_items_touch on public.content_items;
create trigger content_items_touch before update on public.content_items
  for each row execute function public.touch_updated_at();

-- يسجّل تلقائياً كل مرة الـ stage يتغيّر (أو أول إنشاء) في stage_history — مصدر الحقيقة لحساب أوقات المراحل
create or replace function public.track_stage_history()
returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' then
    new.stage_history = jsonb_build_array(jsonb_build_object('stage', new.stage, 'at', now()));
  elsif new.stage is distinct from old.stage then
    new.stage_history = coalesce(old.stage_history, '[]'::jsonb) || jsonb_build_object('stage', new.stage, 'at', now());
  end if;
  return new;
end $$;

drop trigger if exists content_items_stage_history on public.content_items;
create trigger content_items_stage_history before insert or update on public.content_items
  for each row execute function public.track_stage_history();

alter table public.content_items enable row level security;

drop policy if exists "active admins read content"   on public.content_items;
drop policy if exists "page_manager inserts content" on public.content_items;
drop policy if exists "active admins update content" on public.content_items;
drop policy if exists "super deletes content"        on public.content_items;

-- القراءة: أي موظف نشط (كل الأدوار الأربعة تحتاج ترى المحتوى في مكان ما)
create policy "active admins read content"
  on public.content_items for select to authenticated
  using (public.my_admin_id() is not null);

-- الإنشاء: موظف صفحات أو سوبر أدمن أو مدير عام، وباسمه هو فقط
create policy "page_manager inserts content"
  on public.content_items for insert to authenticated
  with check (
    (public.my_role() in ('page_manager','general_manager','super_admin'))
    and created_by = public.my_admin_id()
  );

-- التعديل: مسموح لكل موظف نشط، والحارس أدناه يتحقق من صلاحية كل انتقال مرحلة
create policy "active admins update content"
  on public.content_items for update to authenticated
  using (public.my_admin_id() is not null)
  with check (public.my_admin_id() is not null);

create policy "super deletes content"
  on public.content_items for delete to authenticated
  using (public.can_manage_all_content());

-- حارس انتقالات المراحل — يمنع أي دور من تخطي دوره في سير العمل
create or replace function public.guard_content_transition()
returns trigger language plpgsql security definer set search_path = public as $$
declare r text; me uuid;
begin
  if public.can_manage_all_content() then return new; end if;
  r := public.my_role();
  me := public.my_admin_id();

  -- موظف الصفحات: يرسل فكرته للاعتماد، وينشر بعد الجاهزية، ولا يلمس حاجة غير بتاعته
  if r = 'page_manager' then
    if old.created_by is distinct from me then
      raise exception 'غير مسموح: هذه المادة ليست لك';
    end if;
    if not (
      (old.stage = 'idea_selection' and new.stage = 'initial_approval')
      or (old.stage = 'ready_to_publish' and new.stage = 'published')
      -- تاب النشر: جدولة مادة جاهزة، تأكيد نشر مادة مجدولة، أو إلغاء الجدولة
      or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
      or (old.stage = 'scheduled' and new.stage = 'published')
      or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
      -- رفض قبل ما التصميم يبدأ (لسه مفيش مصمم مسند) بيرجع لموظف الصفحات
      or (old.stage = 'needs_revision' and old.assigned_designer is null and new.stage = 'initial_approval')
      or (old.stage = new.stage) -- تعديل نص قبل الإرسال
    ) then
      raise exception 'انتقال مرحلة غير مسموح لموظف الصفحات';
    end if;
    return new;
  end if;

  -- المصمم: يعمل على اللي معاه بس، من in_design لـ final_approval
  if r = 'designer' then
    if not (old.assigned_designer is null or old.assigned_designer = me) then
      raise exception 'غير مسموح: هذه المادة مسندة لمصمم آخر';
    end if;
    if not (
      (old.stage = 'in_design' and new.stage = 'final_approval')
      -- رفض بعد ما التصميم خلص (فيه مصمم مسند) بيرجع للمصمم
      or (old.stage = 'needs_revision' and old.assigned_designer is not null and new.stage = 'final_approval')
      or (old.stage = new.stage)
    ) then
      raise exception 'انتقال مرحلة غير مسموح للمصمم';
    end if;
    return new;
  end if;

  -- مسؤول الاعتماد: يعتمد أو يطلب تعديل في نقطتي الاعتماد، ويسند مصمم، وينشر برضه من شاشة إدارة المحتوى
  if r = 'approver' then
    if not (
      (old.stage = 'initial_approval' and new.stage in ('in_design','needs_revision'))
      or (old.stage = 'final_approval' and new.stage in ('ready_to_publish','needs_revision'))
      or (old.stage = 'ready_to_publish' and new.stage = 'published')
      -- تاب النشر: جدولة مادة جاهزة، تأكيد نشر مادة مجدولة، أو إلغاء الجدولة
      or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
      or (old.stage = 'scheduled' and new.stage = 'published')
      or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
      or (old.stage = new.stage)
    ) then
      raise exception 'انتقال مرحلة غير مسموح لمسؤول الاعتماد';
    end if;
    return new;
  end if;

  raise exception 'دور غير معروف';
end $$;

drop trigger if exists content_items_guard on public.content_items;
create trigger content_items_guard before update on public.content_items
  for each row execute function public.guard_content_transition();

-- ============================================================
--  3) الكومنتات (Threads) — مرتبطة بالمادة
-- ============================================================
create table if not exists public.comments (
  id          uuid primary key default gen_random_uuid(),
  content_id  uuid not null references public.content_items(id) on delete cascade,
  author_id   uuid references public.admins(id),
  body        text not null,
  status      text not null default 'pending' check (status in ('pending','done')),
  created_at  timestamptz not null default now()
);

-- ترقية جدول قديم كان قبل إضافة status
alter table public.comments add column if not exists status text not null default 'pending';
alter table public.comments drop constraint if exists comments_status_check;
alter table public.comments add constraint comments_status_check check (status in ('pending','done'));

create index if not exists comments_content_idx on public.comments (content_id);

alter table public.comments enable row level security;

drop policy if exists "active admins read comments"   on public.comments;
drop policy if exists "active admins write comments"  on public.comments;
drop policy if exists "active admins update comments" on public.comments;

create policy "active admins read comments"
  on public.comments for select to authenticated
  using (public.my_admin_id() is not null);

create policy "active admins write comments"
  on public.comments for insert to authenticated
  with check (public.my_admin_id() is not null and author_id = public.my_admin_id());

-- تحديث الحالة (في انتظار التعديل / تم التعديل) مسموح لأي موظف نشط،
-- والحارس تحت بيمنع تعديل نص الكومنت أو صاحبه إلا للسوبر أدمن
create policy "active admins update comments"
  on public.comments for update to authenticated
  using (public.my_admin_id() is not null)
  with check (public.my_admin_id() is not null);

create or replace function public.guard_comment_changes()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if public.is_super() then return new; end if;
  if new.body is distinct from old.body
     or new.author_id is distinct from old.author_id
     or new.content_id is distinct from old.content_id then
    raise exception 'غير مسموح بتعديل نص الكومنت أو صاحبه — بس حالة الكومنت';
  end if;
  return new;
end $$;

drop trigger if exists comments_guard on public.comments;
create trigger comments_guard before update on public.comments
  for each row execute function public.guard_comment_changes();

-- ============================================================
--  3ب) تتبّع قراءة الكومنتات — لعداد "تعليق جديد" (أحمر/رمادي) في الواجهة
-- ============================================================
create table if not exists public.comment_reads (
  admin_id     uuid not null references public.admins(id) on delete cascade,
  content_id   uuid not null references public.content_items(id) on delete cascade,
  last_read_at timestamptz not null default now(),
  primary key (admin_id, content_id)
);

alter table public.comment_reads enable row level security;

drop policy if exists "own comment reads" on public.comment_reads;
create policy "own comment reads"
  on public.comment_reads for all to authenticated
  using (admin_id = public.my_admin_id())
  with check (admin_id = public.my_admin_id());

-- ============================================================
--  4) سجل النشاط (Activity Log)
-- ============================================================
create table if not exists public.activity_log (
  id          uuid primary key default gen_random_uuid(),
  content_id  uuid not null references public.content_items(id) on delete cascade,
  actor_id    uuid references public.admins(id),
  action      text not null,
  from_stage  text,
  to_stage    text,
  created_at  timestamptz not null default now()
);

create index if not exists activity_content_idx on public.activity_log (content_id);

alter table public.activity_log enable row level security;

drop policy if exists "active admins read activity"  on public.activity_log;
drop policy if exists "active admins write activity" on public.activity_log;

create policy "active admins read activity"
  on public.activity_log for select to authenticated
  using (public.my_admin_id() is not null);

create policy "active admins write activity"
  on public.activity_log for insert to authenticated
  with check (public.my_admin_id() is not null and actor_id = public.my_admin_id());

-- ============================================================
--  5) مؤشرات السوشيال ميديا الأسبوعية (إدخال يدوي)
-- ============================================================
create table if not exists public.weekly_social_metrics (
  id              uuid primary key default gen_random_uuid(),
  week_start      date not null unique,
  reach           integer default 0,
  engagement_rate numeric(5,2) default 0,
  new_followers   integer default 0,
  notes           text,
  entered_by      uuid references public.admins(id),
  created_at      timestamptz not null default now()
);

alter table public.weekly_social_metrics enable row level security;

drop policy if exists "active admins read metrics"  on public.weekly_social_metrics;
drop policy if exists "approver writes metrics"     on public.weekly_social_metrics;

create policy "active admins read metrics"
  on public.weekly_social_metrics for select to authenticated
  using (public.my_admin_id() is not null);

create policy "approver writes metrics"
  on public.weekly_social_metrics for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin'))
  with check (public.my_role() in ('approver','general_manager','super_admin'));

-- ============================================================
--  5-ب) الإعلانات المدفوعة (تقرير حملات Meta Ads مستورد يدوياً من CSV)
--  كل استيراد جديد بيستبدل التقرير القديم بالكامل (مش تراكمي أسبوعي
--  زي weekly_social_metrics) — الصفوف مُجمّعة لكل حملة (campaign_name)
-- ============================================================
create table if not exists public.ad_campaigns (
  id               uuid primary key default gen_random_uuid(),
  campaign_name    text not null,
  objective        text,
  amount_spent     numeric(12,2) default 0,
  impressions      bigint default 0,
  reach            bigint default 0,
  results          numeric default 0,
  result_indicator text,
  cost_per_result  numeric(12,2),
  link_clicks      bigint default 0,
  ctr              numeric(8,3),
  reporting_start  date,
  reporting_end    date,
  imported_by      uuid references public.admins(id),
  created_at       timestamptz not null default now()
);

alter table public.ad_campaigns enable row level security;

drop policy if exists "active admins read ad campaigns" on public.ad_campaigns;
drop policy if exists "approver writes ad campaigns"    on public.ad_campaigns;

create policy "active admins read ad campaigns"
  on public.ad_campaigns for select to authenticated
  using (public.my_admin_id() is not null);

create policy "approver writes ad campaigns"
  on public.ad_campaigns for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin'))
  with check (public.my_role() in ('approver','general_manager','super_admin'));

-- ============================================================
--  6) تفعيل Realtime على الجداول التفاعلية
-- ============================================================
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='content_items'
  ) then
    alter publication supabase_realtime add table public.content_items;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='comments'
  ) then
    alter publication supabase_realtime add table public.comments;
  end if;
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='activity_log'
  ) then
    alter publication supabase_realtime add table public.activity_log;
  end if;
end $$;

-- ============================================================
--  7) جدول المرضى المشترك (Patients) — موديولي أرشيف المرضى وإدارة الليدز
-- ============================================================

-- توسعة الأدوار: رولين جداد لموديول الليدز + علم صلاحية أرشيف منفصل
alter table public.admins drop constraint if exists admins_role_check;
alter table public.admins add constraint admins_role_check
  check (role in ('page_manager','designer','approver','general_manager','super_admin','reception','customer_service'));

alter table public.admins add column if not exists has_archive_access boolean not null default false;

create sequence if not exists public.patient_code_seq;

create table if not exists public.patients (
  id                 uuid primary key default gen_random_uuid(),
  -- رقم تعريف قصير قابل للقراءة (مش الـ UUID الداخلي) — يُستخدم في اسم فولدر الدرايف وفي الواجهة
  patient_code       text not null unique default (
                       'P-' || to_char(now(), 'YYYY') || '-' ||
                       lpad(nextval('public.patient_code_seq')::text, 6, '0')
                     ),
  national_id_hash   text, -- هاش SHA-256 (+ pepper سري من الـ Edge Function) — الرقم الخام ميتخزنش أبداً
  full_name          text not null,
  phone              text,               -- الرقم زي ما اتكتب
  phone_normalized   text,               -- بعد التطبيع — يُستخدم للمطابقة مع جدول leads
  status             text not null default 'active' check (status in ('active','archived')),
  created_by         uuid references public.admins(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index if not exists patients_phone_normalized_idx on public.patients (phone_normalized);
create index if not exists patients_national_id_hash_idx on public.patients (national_id_hash);

create table if not exists public.patient_files (
  id            uuid primary key default gen_random_uuid(),
  patient_id    uuid not null references public.patients(id) on delete cascade,
  category      text not null check (category in ('id_document','insurance','radiology','lab_result','other')),
  drive_file_id text not null,
  file_name     text not null,
  file_size     bigint,
  mime_type     text,
  checksum      text, -- SHA-256 للملف
  uploaded_by   uuid references public.admins(id),
  uploaded_at   timestamptz not null default now(),
  is_encrypted  boolean not null default false
);
create index if not exists patient_files_patient_id_idx on public.patient_files (patient_id);

create table if not exists public.archive_access_log (
  id           uuid primary key default gen_random_uuid(),
  file_id      uuid references public.patient_files(id) on delete set null,
  patient_id   uuid references public.patients(id) on delete set null,
  employee_id  uuid references public.admins(id),
  action       text not null check (action in ('view','download','upload','delete')),
  created_at   timestamptz not null default now()
);
create index if not exists archive_access_log_patient_id_idx on public.archive_access_log (patient_id);

-- ---------- دوال صلاحية مساعدة ----------
create or replace function public.has_archive_access()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select has_archive_access or role in ('super_admin')
    from public.admins where user_id = auth.uid() and active limit 1
  ), false);
$$;
revoke all on function public.has_archive_access() from public;
grant execute on function public.has_archive_access() to authenticated;

create or replace function public.can_access_leads()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select role in ('reception','customer_service','general_manager','super_admin')
    from public.admins where user_id = auth.uid() and active limit 1
  ), false);
$$;
revoke all on function public.can_access_leads() from public;
grant execute on function public.can_access_leads() to authenticated;

-- ---------- RLS: patients (جدول مشترك — مقروء ومكتوب من الموديولين) ----------
alter table public.patients enable row level security;
drop policy if exists "archive or leads read patients" on public.patients;
create policy "archive or leads read patients" on public.patients
  for select using (public.has_archive_access() or public.can_access_leads());
drop policy if exists "archive or leads write patients" on public.patients;
create policy "archive or leads write patients" on public.patients
  for insert with check (public.has_archive_access() or public.can_access_leads());
drop policy if exists "archive or leads update patients" on public.patients;
create policy "archive or leads update patients" on public.patients
  for update using (public.has_archive_access() or public.can_access_leads());

-- ---------- RLS: patient_files + archive_access_log (أرشيف بس — أكثر حساسية) ----------
alter table public.patient_files enable row level security;
drop policy if exists "archive access reads files" on public.patient_files;
create policy "archive access reads files" on public.patient_files
  for select using (public.has_archive_access());
drop policy if exists "archive access writes files" on public.patient_files;
create policy "archive access writes files" on public.patient_files
  for insert with check (public.has_archive_access());
drop policy if exists "archive access deletes files" on public.patient_files;
create policy "archive access deletes files" on public.patient_files
  for delete using (public.has_archive_access());

alter table public.archive_access_log enable row level security;
drop policy if exists "archive access reads log" on public.archive_access_log;
create policy "archive access reads log" on public.archive_access_log
  for select using (public.has_archive_access());
drop policy if exists "archive access writes log" on public.archive_access_log;
create policy "archive access writes log" on public.archive_access_log
  for insert with check (public.has_archive_access());

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='patients'
  ) then
    alter publication supabase_realtime add table public.patients;
  end if;
end $$;

-- ============================================================
--  8) موديول إدارة الليدز والتواصل مع العملاء (Leads Module)
-- ============================================================
-- ملاحظة: جدول patients اتبنى بالفعل في المرحلة السابقة (القسم 7) وبيُستخدم هنا كـ FK فقط، من غير أي تكرار.

-- ---------- جدول الليدز الأساسي ----------
create table if not exists public.leads (
  id                   uuid primary key default gen_random_uuid(),
  customer_name        text not null,
  phone_raw            text,
  phone_normalized     text,                 -- نفس منطق التطبيع المستخدم في patients.phone_normalized
  source               text not null check (source in ('whatsapp','messenger')),
  message_text         text,
  attachment_url       text,
  received_at          timestamptz not null default now(),
  received_by          uuid references public.admins(id),
  interested_service   text check (interested_service in ('consultation','radiology','lab','nursing','physiotherapy','treatment','other')),
  requested_department text,
  patient_id           uuid references public.patients(id),
  patient_type         text check (patient_type in ('new','existing')),
  current_status       text not null default 'new' check (current_status in
                          ('new','in_progress','booked','interested_undecided','rejected','no_response','invalid_number')),
  priority             text not null default 'normal' check (priority in ('high','medium','normal')),
  do_not_contact       boolean not null default false,
  assigned_to          uuid references public.admins(id),
  booking_reference    text,
  next_follow_up_date  date,
  closed_at            timestamptz,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
create index if not exists leads_phone_normalized_idx on public.leads (phone_normalized);
create index if not exists leads_current_status_idx on public.leads (current_status);
create index if not exists leads_assigned_to_idx on public.leads (assigned_to);
create index if not exists leads_patient_id_idx on public.leads (patient_id);
create index if not exists leads_next_follow_up_date_idx on public.leads (next_follow_up_date);

-- ---------- سجل محاولات التواصل (متعدد لكل ليد) ----------
create table if not exists public.lead_attempts (
  id                   uuid primary key default gen_random_uuid(),
  lead_id              uuid not null references public.leads(id) on delete cascade,
  employee_id          uuid references public.admins(id),
  attempt_date         timestamptz not null default now(),
  result               text check (result in ('answered','no_answer','busy','call_back_later','other')),
  next_follow_up_date  date,
  notes                text
);
create index if not exists lead_attempts_lead_id_idx on public.lead_attempts (lead_id);

-- ---------- سجل تغييرات الحالة (audit trail) ----------
create table if not exists public.lead_status_log (
  id           uuid primary key default gen_random_uuid(),
  lead_id      uuid not null references public.leads(id) on delete cascade,
  changed_by   uuid references public.admins(id),
  old_status   text,
  new_status   text,
  changed_at   timestamptz not null default now()
);
create index if not exists lead_status_log_lead_id_idx on public.lead_status_log (lead_id);

-- ---------- تصنيف الملاحظات كتقييم خدمة (اختياري لكل ليد أو محاولة) ----------
create table if not exists public.lead_feedback_tags (
  id           uuid primary key default gen_random_uuid(),
  lead_id      uuid references public.leads(id) on delete cascade,
  attempt_id   uuid references public.lead_attempts(id) on delete cascade,
  sentiment    text not null check (sentiment in ('positive','negative','neutral')),
  created_at   timestamptz not null default now(),
  constraint lead_feedback_tags_target_chk check (
    (lead_id is not null and attempt_id is null) or (lead_id is null and attempt_id is not null)
  )
);
create index if not exists lead_feedback_tags_lead_id_idx on public.lead_feedback_tags (lead_id);
create index if not exists lead_feedback_tags_attempt_id_idx on public.lead_feedback_tags (attempt_id);

-- ---------- تريجر: تسجيل تلقائي في lead_status_log عند تغيير current_status ----------
create or replace function public.log_lead_status_change()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.current_status is distinct from old.current_status then
    insert into public.lead_status_log (lead_id, changed_by, old_status, new_status)
    values (new.id, public.my_admin_id(), old.current_status, new.current_status);
  end if;
  new.updated_at := now();
  return new;
end;
$$;
drop trigger if exists trg_log_lead_status_change on public.leads;
create trigger trg_log_lead_status_change
  before update on public.leads
  for each row execute function public.log_lead_status_change();

-- ---------- RLS: leads ----------
-- الاستقبال: يضيف ليدز بس (ومعاه قراءة محدودة لازمة لكشف التكرار وقت الإدخال)
-- خدمة العملاء: يشوف ويعدّل بس الليدز المُسندة له
-- المدير/الأدمن: يشوف ويعدّل كل حاجة
alter table public.leads enable row level security;

drop policy if exists "leads select" on public.leads;
create policy "leads select" on public.leads
  for select using (
    public.is_super()
    or public.my_role() in ('general_manager','reception')
    or (public.my_role() = 'customer_service' and assigned_to = public.my_admin_id())
  );

drop policy if exists "leads insert" on public.leads;
create policy "leads insert" on public.leads
  for insert with check (
    public.is_super() or public.my_role() in ('reception','customer_service','general_manager')
  );

drop policy if exists "leads update" on public.leads;
create policy "leads update" on public.leads
  for update using (
    public.is_super()
    or public.my_role() = 'general_manager'
    or (public.my_role() = 'customer_service' and assigned_to = public.my_admin_id())
  );

-- ---------- RLS: lead_attempts ----------
alter table public.lead_attempts enable row level security;

drop policy if exists "lead_attempts select" on public.lead_attempts;
create policy "lead_attempts select" on public.lead_attempts
  for select using (
    public.is_super()
    or public.my_role() = 'general_manager'
    or exists (
      select 1 from public.leads l
      where l.id = lead_attempts.lead_id
        and public.my_role() = 'customer_service'
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_attempts insert" on public.lead_attempts;
create policy "lead_attempts insert" on public.lead_attempts
  for insert with check (
    public.is_super()
    or public.my_role() = 'general_manager'
    or exists (
      select 1 from public.leads l
      where l.id = lead_attempts.lead_id
        and public.my_role() = 'customer_service'
        and l.assigned_to = public.my_admin_id()
    )
  );

-- ---------- RLS: lead_status_log (قراءة فقط — بيتسجل تلقائي بالتريجر) ----------
alter table public.lead_status_log enable row level security;

drop policy if exists "lead_status_log select" on public.lead_status_log;
create policy "lead_status_log select" on public.lead_status_log
  for select using (
    public.is_super()
    or public.my_role() = 'general_manager'
    or exists (
      select 1 from public.leads l
      where l.id = lead_status_log.lead_id
        and public.my_role() = 'customer_service'
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_status_log insert" on public.lead_status_log;
create policy "lead_status_log insert" on public.lead_status_log
  for insert with check (true); -- التريجر بيشتغل بصلاحية security definer، السطر ده لأي إدراج مباشر احتياطي بنفس شرط التعديل على leads

-- ---------- RLS: lead_feedback_tags ----------
alter table public.lead_feedback_tags enable row level security;

drop policy if exists "lead_feedback_tags select" on public.lead_feedback_tags;
create policy "lead_feedback_tags select" on public.lead_feedback_tags
  for select using (
    public.is_super()
    or public.my_role() = 'general_manager'
    or exists (
      select 1 from public.leads l
      where l.id = coalesce(lead_feedback_tags.lead_id, (select lead_id from public.lead_attempts where id = lead_feedback_tags.attempt_id))
        and public.my_role() = 'customer_service'
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_feedback_tags insert" on public.lead_feedback_tags;
create policy "lead_feedback_tags insert" on public.lead_feedback_tags
  for insert with check (
    public.is_super()
    or public.my_role() in ('general_manager','customer_service')
  );

-- ---------- Realtime (نفس النمط الآمن للتكرار المستخدم سابقاً) ----------
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='leads'
  ) then
    alter publication supabase_realtime add table public.leads;
  end if;
end $$;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='lead_attempts'
  ) then
    alter publication supabase_realtime add table public.lead_attempts;
  end if;
end $$;

-- ============================================================
--  9) مراجعة ملفات أرشيف المرضى (اعتماد قبل ما تبقى رسمية) — ٢٠٢٦-٠٨-١٨
-- ============================================================
-- قرار: الرفع لوحده مش كافي — لازم مسؤول تاني (صلاحية منفصلة عن صلاحية
-- الرفع نفسها) يراجع ويعتمد الملف قبل ما يبقى جزء رسمي من ملف المريض.
-- الملف بيدخل الحالة "pending" أول ما يترفع، ومحتاج اعتماد/رفض صريح.

alter table public.admins add column if not exists has_archive_review_access boolean not null default false;

alter table public.patient_files add column if not exists review_status text not null default 'pending';
alter table public.patient_files drop constraint if exists patient_files_review_status_check;
alter table public.patient_files add constraint patient_files_review_status_check
  check (review_status in ('pending','approved','rejected'));
alter table public.patient_files add column if not exists reviewed_by uuid references public.admins(id);
alter table public.patient_files add column if not exists reviewed_at timestamptz;
alter table public.patient_files add column if not exists review_notes text;

alter table public.archive_access_log drop constraint if exists archive_access_log_action_check;
alter table public.archive_access_log add constraint archive_access_log_action_check
  check (action in ('view','download','upload','delete','review_approve','review_reject'));

-- خدمة "كشف" جديدة في قائمة اهتمامات الليد (طلب المستخدم) — فوق "استشارة" في ترتيب الواجهة
alter table public.leads drop constraint if exists leads_interested_service_check;
alter table public.leads add constraint leads_interested_service_check
  check (interested_service in ('checkup','consultation','radiology','lab','nursing','physiotherapy','treatment','other'));

create or replace function public.has_archive_review_access()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select has_archive_review_access or role in ('super_admin')
    from public.admins where user_id = auth.uid() and active limit 1
  ), false);
$$;
revoke all on function public.has_archive_review_access() from public;
grant execute on function public.has_archive_review_access() to authenticated;

-- تحديث/اعتماد الملف (تغيير review_status) مقصور على صاحب صلاحية المراجعة —
-- منفصل تماماً عن سياسة "archive access writes files" اللي بتحكم الإدراج الأولي بس
drop policy if exists "archive review updates files" on public.patient_files;
create policy "archive review updates files" on public.patient_files
  for update using (public.has_archive_review_access())
  with check (public.has_archive_review_access());

-- توسعة سياسات القراءة عشان مراجع عنده has_archive_review_access بس (من غير
-- has_archive_access) يقدر يشوف المرضى/الملفات/اللوج برضه — مش لازم يكون رافع
drop policy if exists "archive or leads read patients" on public.patients;
create policy "archive or leads read patients" on public.patients
  for select using (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads());

drop policy if exists "archive access reads files" on public.patient_files;
create policy "archive access reads files" on public.patient_files
  for select using (public.has_archive_access() or public.has_archive_review_access());

drop policy if exists "archive access reads log" on public.archive_access_log;
create policy "archive access reads log" on public.archive_access_log
  for select using (public.has_archive_access() or public.has_archive_review_access());

-- ---------- سجل تعديلات حقول الليد (طلب المستخدم: شاشة الإدارة تعرف مين عدّل
-- وعدّل إيه وامتى) — منفصل عن lead_status_log اللي مقصور على current_status بس ----------
create table if not exists public.lead_field_changes (
  id           uuid primary key default gen_random_uuid(),
  lead_id      uuid not null references public.leads(id) on delete cascade,
  changed_by   uuid references public.admins(id),
  field_name   text not null,
  old_value    text,
  new_value    text,
  changed_at   timestamptz not null default now()
);
create index if not exists lead_field_changes_lead_id_idx on public.lead_field_changes (lead_id);

alter table public.lead_field_changes enable row level security;
drop policy if exists "lead_field_changes select" on public.lead_field_changes;
create policy "lead_field_changes select" on public.lead_field_changes
  for select using (
    public.is_super()
    or public.my_role() in ('general_manager','reception')
    or (public.my_role() = 'customer_service' and exists (
      select 1 from public.leads l where l.id = lead_field_changes.lead_id and l.assigned_to = public.my_admin_id()
    ))
  );
-- الإدراج بس من الـ Edge Function (service role) — مفيش سياسة insert للمستخدمين العاديين

-- تريجر تسجيل تعديل priority/booking_reference/do_not_contact/assigned_to تلقائياً
-- (current_status لوحده مغطى بالفعل بتريجر log_lead_status_change القديم)
create or replace function public.log_lead_field_changes()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.priority is distinct from old.priority then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.my_admin_id(), 'priority', old.priority, new.priority);
  end if;
  if new.booking_reference is distinct from old.booking_reference then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.my_admin_id(), 'booking_reference', old.booking_reference, new.booking_reference);
  end if;
  if new.do_not_contact is distinct from old.do_not_contact then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.my_admin_id(), 'do_not_contact', old.do_not_contact::text, new.do_not_contact::text);
  end if;
  if new.assigned_to is distinct from old.assigned_to then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.my_admin_id(), 'assigned_to', old.assigned_to::text, new.assigned_to::text);
  end if;
  return new;
end;
$$;
drop trigger if exists trg_log_lead_field_changes on public.leads;
create trigger trg_log_lead_field_changes
  before update on public.leads
  for each row execute function public.log_lead_field_changes();

-- ---------- الحجز الفعلي: تفاصيل إضافية + نقل تلقائي لقائمة "الحجوزات الفعلية" ----------
-- (طلب المستخدم: لما الحالة توصل "booked" لازم تتسجل تفاصيل الحجز، والليد يظهر
-- في قائمة منفصلة "الحجوزات الفعلية"، وأرشيف الليدز يقدر يفلتر بمين أنهى الحجز)
alter table public.leads add column if not exists booking_date date;
alter table public.leads add column if not exists booked_by uuid references public.admins(id);

create or replace function public.stamp_lead_booking()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.current_status = 'booked' and (old.current_status is distinct from 'booked') then
    new.booked_by := coalesce(new.booked_by, public.my_admin_id());
    new.booking_date := coalesce(new.booking_date, current_date);
  end if;
  return new;
end;
$$;
drop trigger if exists trg_stamp_lead_booking on public.leads;
create trigger trg_stamp_lead_booking
  before update on public.leads
  for each row execute function public.stamp_lead_booking();

create index if not exists leads_booked_by_idx on public.leads (booked_by);

-- ---------- فواتير الليدز اللي حجزت وأخدت خدمة فعلاً (طلب المستخدم: تحليل
-- الدخل الحقيقي القادم من الليدز لاحقاً) — الملف نفسه هيترفع Drive عبر
-- نفس أسلوب أرشيف المرضى (Service Account، مش رابط مباشر) ----------
create table if not exists public.lead_invoices (
  id             uuid primary key default gen_random_uuid(),
  lead_id        uuid not null references public.leads(id) on delete cascade,
  amount         numeric(12,2) not null,
  service_name   text,
  drive_file_id  text,
  file_name      text,
  uploaded_by    uuid references public.admins(id),
  uploaded_at    timestamptz not null default now(),
  notes          text
);
create index if not exists lead_invoices_lead_id_idx on public.lead_invoices (lead_id);

alter table public.lead_invoices enable row level security;
drop policy if exists "lead_invoices select" on public.lead_invoices;
create policy "lead_invoices select" on public.lead_invoices
  for select using (
    public.is_super()
    or public.my_role() in ('general_manager','reception')
    or (public.my_role() = 'customer_service' and exists (
      select 1 from public.leads l where l.id = lead_invoices.lead_id and l.assigned_to = public.my_admin_id()
    ))
  );
-- الإدراج بس من الـ Edge Function (service role) — بعد رفع الملف الفعلي على Drive بنجاح

-- ---------- فئتين جداد لملفات المريض: وصفة طبية (روشتة) + رسم مخ، وحقل وصف حر
-- لما الفئة تبقى "أخرى" (طلب المستخدم) ----------
alter table public.patient_files drop constraint if exists patient_files_category_check;
alter table public.patient_files add constraint patient_files_category_check
  check (category in ('id_document','insurance','radiology','lab_result','prescription','eeg','other'));
alter table public.patient_files add column if not exists other_description text;

-- ---------- دور جديد "تمريض" (طلب المستخدم) — بدون تاب افتراضي، زي الاستقبال/خدمة
-- العملاء بيتفعّل وصوله لأرشيف المرضى بس عن طريق has_archive_access من لوحة الأدمن ----------
alter table public.admins drop constraint if exists admins_role_check;
alter table public.admins add constraint admins_role_check
  check (role in ('page_manager','designer','approver','general_manager','super_admin','reception','customer_service','nursing'));

-- ---------- سجل المحاولات: نحفظ حالة الليد وقت المحاولة نفسها (طلب المستخدم:
-- "لازم نوضح الحالة هنا في السجل") — بتتسجل من leads-attempt Edge Function ----------
alter table public.lead_attempts add column if not exists status_at_attempt text;

-- ---------- تصحيح: changed_by/booked_by كانوا دايماً فاضيين لما التحديث بيحصل من
-- Edge Function (service role) — my_admin_id() بيعتمد على auth.uid() اللي مش موجود
-- في سياق service role. الحل: GUC محلي للترانزاكشن (app.caller_admin_id) بيتحدد من
-- leads-update-status عن طريق rpc_update_lead، و effective_admin_id() بيرجع له أول
-- ما يلاقيه قبل ما يرجع لـ my_admin_id() العادي (تفضل شغالة زي ما هي لأي تحديث مباشر
-- من عميل مسجّل دخول عادي) ----------
create or replace function public.effective_admin_id()
returns uuid language plpgsql stable as $$
declare
  v_setting text;
begin
  v_setting := nullif(current_setting('app.caller_admin_id', true), '');
  if v_setting is not null then
    return v_setting::uuid;
  end if;
  return public.my_admin_id();
end;
$$;

create or replace function public.log_lead_status_change()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.current_status is distinct from old.current_status then
    insert into public.lead_status_log (lead_id, changed_by, old_status, new_status)
    values (new.id, public.effective_admin_id(), old.current_status, new.current_status);
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create or replace function public.log_lead_field_changes()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.priority is distinct from old.priority then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.effective_admin_id(), 'priority', old.priority, new.priority);
  end if;
  if new.booking_reference is distinct from old.booking_reference then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.effective_admin_id(), 'booking_reference', old.booking_reference, new.booking_reference);
  end if;
  if new.do_not_contact is distinct from old.do_not_contact then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.effective_admin_id(), 'do_not_contact', old.do_not_contact::text, new.do_not_contact::text);
  end if;
  if new.assigned_to is distinct from old.assigned_to then
    insert into public.lead_field_changes (lead_id, changed_by, field_name, old_value, new_value)
    values (new.id, public.effective_admin_id(), 'assigned_to', old.assigned_to::text, new.assigned_to::text);
  end if;
  return new;
end;
$$;

create or replace function public.stamp_lead_booking()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.current_status = 'booked' and (old.current_status is distinct from 'booked') then
    new.booked_by := coalesce(new.booked_by, public.effective_admin_id());
    new.booking_date := coalesce(new.booking_date, current_date);
  end if;
  return new;
end;
$$;

-- rpc_update_lead: نفس تحديثات leads-update-status Edge Function بالظبط، لكن جوّه
-- ترانزاكشن واحدة بتحدد app.caller_admin_id الأول عشان التريجرز فوق تعرف "مين" فعلياً
-- عمل التحديث حتى لو الاتصال بالكامل بـ service role (مفيش auth.uid() في السياق ده)
create or replace function public.rpc_update_lead(
  p_lead_id uuid,
  p_caller_id uuid,
  p_current_status text default null,
  p_booking_reference text default null,
  p_clear_booking_reference boolean default false,
  p_booking_date date default null,
  p_priority text default null,
  p_do_not_contact boolean default null,
  p_closed_at timestamptz default null,
  p_clear_closed_at boolean default false
) returns public.leads
language plpgsql security definer set search_path = public as $$
declare
  v_row public.leads;
begin
  perform set_config('app.caller_admin_id', p_caller_id::text, true);

  update public.leads set
    current_status    = coalesce(p_current_status, current_status),
    booking_reference  = case when p_clear_booking_reference then null
                              when p_booking_reference is not null then p_booking_reference
                              else booking_reference end,
    booking_date       = coalesce(p_booking_date, booking_date),
    priority            = coalesce(p_priority, priority),
    do_not_contact      = coalesce(p_do_not_contact, do_not_contact),
    closed_at            = case when p_clear_closed_at then null
                              when p_closed_at is not null then p_closed_at
                              else closed_at end
  where id = p_lead_id
  returning * into v_row;

  return v_row;
end;
$$;
revoke all on function public.rpc_update_lead from public, anon, authenticated;
grant execute on function public.rpc_update_lead to service_role;  -- edge functions only (20261125160000)

-- ============================================================
--  10) تعدد الأدوار لكل مستخدم (Multi-Role Support) — ٢٠٢٦-٠٨-١٨
-- ============================================================
-- طلب المستخدم: مستخدم واحد ممكن يبقى له أكتر من دور في نفس الوقت (مثلاً
-- خدمة عملاء + إدارة محتوى، أو خدمة عملاء + استقبال). القرار: admins.role
-- بيفضل "الرول الأساسي" (بيتحكم في التاب الافتراضي وبادچ الدور)، وأي أدوار
-- إضافية بتتسجل في جدول جديد admin_extra_roles. أي فحص صلاحية (RLS أو Edge
-- Function) لازم يستخدم has_role()/الأدوار مجتمعة بدل my_role() المباشرة.
create table if not exists public.admin_extra_roles (
  admin_id  uuid not null references public.admins(id) on delete cascade,
  role      text not null,
  added_at  timestamptz not null default now(),
  added_by  uuid references public.admins(id),
  primary key (admin_id, role)
);
alter table public.admin_extra_roles drop constraint if exists admin_extra_roles_role_check;
alter table public.admin_extra_roles add constraint admin_extra_roles_role_check
  check (role in ('page_manager','designer','approver','general_manager','super_admin','reception','customer_service','nursing'));
create index if not exists admin_extra_roles_admin_id_idx on public.admin_extra_roles (admin_id);

alter table public.admin_extra_roles enable row level security;
drop policy if exists "read own extra roles" on public.admin_extra_roles;
create policy "read own extra roles" on public.admin_extra_roles
  for select using (admin_id = public.my_admin_id() or public.is_super());
drop policy if exists "super manages extra roles" on public.admin_extra_roles;
create policy "super manages extra roles" on public.admin_extra_roles
  for all using (public.is_super()) with check (public.is_super());

-- has_role: true لو الرول ده هو الرول الأساسي للمستخدم الحالي أو من ضمن أدواره
-- الإضافية. الاستخدام من دلوقتي: استبدال "my_role() = 'x'" بـ "has_role('x')"،
-- و"my_role() in ('a','b')" بـ "(has_role('a') or has_role('b'))".
create or replace function public.has_role(p_role text)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.admins
    where user_id = auth.uid() and active and role = p_role
  ) or exists (
    select 1 from public.admin_extra_roles r
    join public.admins a on a.id = r.admin_id
    where a.user_id = auth.uid() and a.active and r.role = p_role
  );
$$;
revoke all on function public.has_role(text) from public;
grant execute on function public.has_role(text) to authenticated;

-- my_roles: كل أدوار المستخدم الحالي (الأساسي + الإضافية) كمصفوفة — الواجهة
-- بتجيبها مرة واحدة بعد الدخول بدل ما تفحص كل رول لوحده
create or replace function public.my_roles()
returns text[] language sql security definer stable set search_path = public as $$
  select coalesce(array_agg(distinct role), array[]::text[]) from (
    select role from public.admins where user_id = auth.uid() and active
    union
    select r.role from public.admin_extra_roles r
    join public.admins a on a.id = r.admin_id
    where a.user_id = auth.uid() and a.active
  ) x;
$$;
revoke all on function public.my_roles() from public;
grant execute on function public.my_roles() to authenticated;

-- has_role_for: نسخة بتاخد admin_id صريح — تُستخدم من Edge Functions (بمفتاح
-- service_role، مفيش auth.uid() في السياق بتاعها) للتحقق من أدوار أي موظف
create or replace function public.has_role_for(p_admin_id uuid, p_role text)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (select 1 from public.admins where id = p_admin_id and role = p_role)
      or exists (select 1 from public.admin_extra_roles where admin_id = p_admin_id and role = p_role);
$$;
revoke all on function public.has_role_for(uuid, text) from public;
grant execute on function public.has_role_for(uuid, text) to authenticated, service_role;

-- ---------- إعادة تعريف الدوال المساعدة العامة عشان تحسب الأدوار الإضافية برضه ----------
create or replace function public.is_super()
returns boolean language sql security definer stable set search_path = public as $$
  select public.has_role('super_admin');
$$;

create or replace function public.can_manage_all_content()
returns boolean language sql security definer stable set search_path = public as $$
  select public.has_role('super_admin') or public.has_role('general_manager');
$$;

create or replace function public.has_archive_access()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select has_archive_access from public.admins where user_id = auth.uid() and active limit 1
  ), false) or public.has_role('super_admin');
$$;

create or replace function public.can_access_leads()
returns boolean language sql security definer stable set search_path = public as $$
  select public.has_role('reception') or public.has_role('customer_service')
      or public.has_role('general_manager') or public.has_role('super_admin');
$$;

create or replace function public.has_archive_review_access()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select has_archive_review_access from public.admins where user_id = auth.uid() and active limit 1
  ), false) or public.has_role('super_admin');
$$;

-- ---------- تحديث سياسات RLS القديمة اللي كانت بتفحص my_role() مباشرة عشان
-- تشتغل صح لو المستخدم عنده أكتر من رول ----------

drop policy if exists "page_manager inserts content" on public.content_items;
create policy "page_manager inserts content"
  on public.content_items for insert to authenticated
  with check (
    (public.has_role('page_manager') or public.has_role('general_manager') or public.has_role('super_admin'))
    and created_by = public.my_admin_id()
  );

drop policy if exists "approver writes metrics" on public.weekly_social_metrics;
create policy "approver writes metrics"
  on public.weekly_social_metrics for all to authenticated
  using (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin'))
  with check (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin'));

drop policy if exists "approver writes ad campaigns" on public.ad_campaigns;
create policy "approver writes ad campaigns"
  on public.ad_campaigns for all to authenticated
  using (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin'))
  with check (public.has_role('approver') or public.has_role('general_manager') or public.has_role('super_admin'));

drop policy if exists "leads select" on public.leads;
create policy "leads select" on public.leads
  for select using (
    public.is_super()
    or public.has_role('general_manager') or public.has_role('reception')
    or (public.has_role('customer_service') and assigned_to = public.my_admin_id())
  );

drop policy if exists "leads insert" on public.leads;
create policy "leads insert" on public.leads
  for insert with check (
    public.is_super() or public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager')
  );

drop policy if exists "leads update" on public.leads;
create policy "leads update" on public.leads
  for update using (
    public.is_super()
    or public.has_role('general_manager')
    or (public.has_role('customer_service') and assigned_to = public.my_admin_id())
  );

drop policy if exists "lead_attempts select" on public.lead_attempts;
create policy "lead_attempts select" on public.lead_attempts
  for select using (
    public.is_super()
    or public.has_role('general_manager')
    or exists (
      select 1 from public.leads l
      where l.id = lead_attempts.lead_id
        and public.has_role('customer_service')
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_attempts insert" on public.lead_attempts;
create policy "lead_attempts insert" on public.lead_attempts
  for insert with check (
    public.is_super()
    or public.has_role('general_manager')
    or exists (
      select 1 from public.leads l
      where l.id = lead_attempts.lead_id
        and public.has_role('customer_service')
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_status_log select" on public.lead_status_log;
create policy "lead_status_log select" on public.lead_status_log
  for select using (
    public.is_super()
    or public.has_role('general_manager')
    or exists (
      select 1 from public.leads l
      where l.id = lead_status_log.lead_id
        and public.has_role('customer_service')
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_feedback_tags select" on public.lead_feedback_tags;
create policy "lead_feedback_tags select" on public.lead_feedback_tags
  for select using (
    public.is_super()
    or public.has_role('general_manager')
    or exists (
      select 1 from public.leads l
      where l.id = coalesce(lead_feedback_tags.lead_id, (select lead_id from public.lead_attempts where id = lead_feedback_tags.attempt_id))
        and public.has_role('customer_service')
        and l.assigned_to = public.my_admin_id()
    )
  );

drop policy if exists "lead_feedback_tags insert" on public.lead_feedback_tags;
create policy "lead_feedback_tags insert" on public.lead_feedback_tags
  for insert with check (
    public.is_super()
    or public.has_role('general_manager') or public.has_role('customer_service')
  );

drop policy if exists "lead_field_changes select" on public.lead_field_changes;
create policy "lead_field_changes select" on public.lead_field_changes
  for select using (
    public.is_super()
    or public.has_role('general_manager') or public.has_role('reception')
    or (public.has_role('customer_service') and exists (
      select 1 from public.leads l where l.id = lead_field_changes.lead_id and l.assigned_to = public.my_admin_id()
    ))
  );

drop policy if exists "lead_invoices select" on public.lead_invoices;
create policy "lead_invoices select" on public.lead_invoices
  for select using (
    public.is_super()
    or public.has_role('general_manager') or public.has_role('reception')
    or (public.has_role('customer_service') and exists (
      select 1 from public.leads l where l.id = lead_invoices.lead_id and l.assigned_to = public.my_admin_id()
    ))
  );

-- ---------- guard_content_transition: بقى بيفحص "اتحاد" أدوار المستخدم بدل رول
-- واحد بس — أي دور من أدواره يسمح بالانتقال يخليه مسموح (نفس منطق كل رول
-- بالظبط زي ما كان، بس بقى ممكن يبقى عند المستخدم أكتر من واحد منهم) ----------
create or replace function public.guard_content_transition()
returns trigger language plpgsql security definer set search_path = public as $$
declare me uuid; allowed boolean := false;
begin
  if public.can_manage_all_content() then return new; end if;
  me := public.my_admin_id();

  if public.has_role('page_manager') and old.created_by = me and (
    (old.stage = 'idea_selection' and new.stage = 'initial_approval')
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = 'needs_revision' and old.assigned_designer is null and new.stage = 'initial_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('designer') and (old.assigned_designer is null or old.assigned_designer = me) and (
    (old.stage = 'in_design' and new.stage = 'final_approval')
    or (old.stage = 'needs_revision' and old.assigned_designer is not null and new.stage = 'final_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('approver') and (
    (old.stage = 'initial_approval' and new.stage in ('in_design','needs_revision'))
    or (old.stage = 'final_approval' and new.stage in ('ready_to_publish','needs_revision'))
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if allowed then return new; end if;
  raise exception 'انتقال مرحلة غير مسموح لدورك الحالي';
end $$;

-- ============================================================
--  11) استكمال سير عمل الحجز: "تم الحجز على سيستم المركز" + "تم إجراء
--  الخدمة" + التحويل التلقائي لأرشيف المرضى + إحصائيات دخل الفواتير — ٢٠٢٦-٠٨-١٨
-- ============================================================
-- طلب المستخدم بالظبط: بعد ما خدمة العملاء تخلص تواصل وتقفل الليد بحالة
-- "تم الحجز" (booked — موجودة بالفعل)، الليد بيروح للاستقبال يكمّل الحجز
-- فعلياً على سيستم المركز → حالة جديدة "تم الحجز على سيستم المركز". وبعد ما
-- الخدمة تتم فعلياً، الاستقبال بيقفل بحالة "تم إجراء الخدمة" ويرفع فاتورة
-- المريض — رفع الفاتورة (Edge Function lead-invoice-upload) هو نفسه اللي
-- بيعمل التحويل التلقائي لأرشيف المرضى (مطابقة بالتليفون المُطبَّع، وإلا
-- إنشاء مريض جديد) عشان محدش يعمل الخطوتين يدوي وينسى واحدة فيهم.

alter table public.leads drop constraint if exists leads_current_status_check;
alter table public.leads add constraint leads_current_status_check
  check (current_status in
    ('new','in_progress','booked','booked_on_system','service_done',
     'interested_undecided','rejected','no_response','invalid_number'));

-- فئة جديدة لملفات المريض: فاتورة/إيصال خدمة (بتترفع تلقائياً هنا عند إقفال
-- الليد بـ"تم إجراء الخدمة" — بتظهر في ملف المريض زي أي مستند تاني)
alter table public.patient_files drop constraint if exists patient_files_category_check;
alter table public.patient_files add constraint patient_files_category_check
  check (category in ('id_document','insurance','radiology','lab_result','prescription','eeg','invoice','other'));

-- ربط فاتورة الليد بملف المريض المقابل لها بعد التحويل (لو اتحول) — مفيد
-- للتتبّع، مش شرط أساسي (ممكن يفضل null لو الرفع حصل قبل ما نضيف العمود ده)
alter table public.lead_invoices add column if not exists patient_file_id uuid references public.patient_files(id);

create index if not exists lead_invoices_uploaded_by_idx on public.lead_invoices (uploaded_by);

-- ============================================================
--  13) دور "طبيب سونو" — معاينة أرشيف المرضى فقط (٢٠٢٦-٠٨-٢٢)
-- ============================================================
-- طلب المستخدم: دور جديد بيتبعتله ملفات المرضى من الأرشيف يتصفحها بس —
-- من غير رفع/حذف/مراجعة. القرار المعماري: نفس نمط `has_archive_access`/
-- `has_archive_review_access` الموجودين بالفعل (صلاحية منفصلة عن الرول)،
-- عشان أي مستخدم (مهما كان روله الأساسي) يقدر ياخد "معاينة فقط" لو احتاج.
-- الرول `sono_doctor` نفسه بس تسمية/بادچ في الواجهة — التحكم الفعلي في
-- الوصول عن طريق العمود `has_archive_view_only` (زي `has_archive_access`
-- بالظبط)، وده اللي بيتفحص في RLS والـ Edge Functions.

alter table public.admins drop constraint if exists admins_role_check;
alter table public.admins add constraint admins_role_check
  check (role in ('page_manager','designer','approver','general_manager','super_admin','reception','customer_service','nursing','sono_doctor'));

alter table public.admin_extra_roles drop constraint if exists admin_extra_roles_role_check;
alter table public.admin_extra_roles add constraint admin_extra_roles_role_check
  check (role in ('page_manager','designer','approver','general_manager','super_admin','reception','customer_service','nursing','sono_doctor'));

alter table public.admins add column if not exists has_archive_view_only boolean not null default false;

create or replace function public.has_archive_view_only()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select has_archive_view_only from public.admins where user_id = auth.uid() and active limit 1
  ), false) or public.has_role('super_admin');
$$;
revoke all on function public.has_archive_view_only() from public;
grant execute on function public.has_archive_view_only() to authenticated;

-- توسعة سياسات القراءة (بس) عشان صاحب "معاينة فقط" يشوف المرضى/الملفات/اللوج
-- — بدون أي صلاحية رفع/حذف/مراجعة (سياسات الكتابة فضلت زي ما هي بالظبط،
-- مربوطة بـ has_archive_access()/has_archive_review_access() لوحدهم)
drop policy if exists "archive or leads read patients" on public.patients;
create policy "archive or leads read patients" on public.patients
  for select using (public.has_archive_access() or public.has_archive_review_access() or public.has_archive_view_only() or public.can_access_leads());

drop policy if exists "archive access reads files" on public.patient_files;
create policy "archive access reads files" on public.patient_files
  for select using (public.has_archive_access() or public.has_archive_review_access() or public.has_archive_view_only());

drop policy if exists "archive access reads log" on public.archive_access_log;
create policy "archive access reads log" on public.archive_access_log
  for select using (public.has_archive_access() or public.has_archive_review_access() or public.has_archive_view_only());

-- ============================================================
--  15) إحالة مرضى لـ"طبيب سونو" — يشوف بس المحالين ليه، مش الأرشيف كله (٢٠٢٦-٠٨-٢٣)
-- ============================================================
-- تعديل على قرار القسم ١٣: "معاينة فقط" كانت بتدّي وصول لكل الأرشيف، والمستخدم
-- طلب تضييقها — الدكتور يشوف بس الحالات اللي التمريض حوّلها له، ولما يخلص
-- الكشف يعمل "تم الكشف" فتختفي من عنده. التمريض (أو أي حد عنده has_archive_access)
-- هو اللي بيحوّل.

create table if not exists public.patient_doctor_assignments (
  id            uuid primary key default gen_random_uuid(),
  patient_id    uuid not null references public.patients(id) on delete cascade,
  doctor_id     uuid not null references public.admins(id),
  assigned_by   uuid references public.admins(id),
  assigned_at   timestamptz not null default now(),
  status        text not null default 'pending' check (status in ('pending','done')),
  completed_at  timestamptz
);
create index if not exists pda_doctor_pending_idx on public.patient_doctor_assignments (doctor_id, status);
create index if not exists pda_patient_idx on public.patient_doctor_assignments (patient_id);

alter table public.patient_doctor_assignments enable row level security;

drop policy if exists "pda select"  on public.patient_doctor_assignments;
drop policy if exists "pda insert"  on public.patient_doctor_assignments;
drop policy if exists "pda update"  on public.patient_doctor_assignments;
drop policy if exists "pda delete"  on public.patient_doctor_assignments;

create policy "pda select" on public.patient_doctor_assignments
  for select using (
    doctor_id = public.my_admin_id()
    or public.has_archive_access() or public.has_archive_review_access()
    or public.my_role() = 'nursing' or public.can_manage_all_content()
  );

-- ملحوظة (٢٠٢٦-٠٨-٢٣): الـ exists الأصلية هنا كانت بتقرا من admins مباشرة، لكن
-- RLS الأساسية لجدول admins بتدّي كل مستخدم صفه بس — فالـ subquery ده كان بيرجع
-- false دايماً لأي حد مش super_admin (حتى لو مؤهل)، فكانت "تحويل لطبيب سونو"
-- بتفشل بـ RLS error لكل التمريض/الأرشيف. الحل: دالة SECURITY DEFINER بتتخطى
-- RLS بتاعة admins عمداً وبأمان للفحص الضيق ده بس (نفس نمط my_role()/has_archive_access()).
create or replace function public.is_active_sono_doctor(p_doctor_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.admins d
    where d.id = p_doctor_id and d.has_archive_view_only and d.active
  );
$$;
revoke all on function public.is_active_sono_doctor(uuid) from public;
grant execute on function public.is_active_sono_doctor(uuid) to authenticated;

create policy "pda insert" on public.patient_doctor_assignments
  for insert with check (
    (public.my_role() = 'nursing' or public.has_archive_access() or public.can_manage_all_content())
    and assigned_by = public.my_admin_id()
    and public.is_active_sono_doctor(doctor_id)
  );

create policy "pda update" on public.patient_doctor_assignments
  for update
  using (doctor_id = public.my_admin_id() or public.has_archive_access() or public.can_manage_all_content())
  with check (doctor_id = public.my_admin_id() or public.has_archive_access() or public.can_manage_all_content());

create policy "pda delete" on public.patient_doctor_assignments
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- بيتفحص من RLS مباشرة (تصفح المريض المحال في شاشة الدكتور) ومن الـ Edge Functions
-- (اللي بتستخدم service role وبتفحص الصلاحية بنفسها يدوياً، مش عن طريق RLS)
create or replace function public.is_assigned_doctor_for_patient(p_patient_id uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from public.patient_doctor_assignments
    where patient_id = p_patient_id and doctor_id = public.my_admin_id() and status = 'pending'
  );
$$;
revoke all on function public.is_assigned_doctor_for_patient(uuid) from public;
grant execute on function public.is_assigned_doctor_for_patient(uuid) to authenticated;

-- قايمة "طبيب سونو" النشطين — عشان شاشة الإحالة تعرض الأسماء من غير ما نفتح
-- جدول admins كله لكل الموظفين (RLS الأساسية بتديك صفك إنت بس أو لو سوبر أدمن)
create or replace function public.list_active_sono_doctors()
returns table(id uuid, name text, email text)
language sql security definer stable set search_path = public as $$
  select id, name, email from public.admins where has_archive_view_only and active order by name;
$$;
revoke all on function public.list_active_sono_doctors() from public;
grant execute on function public.list_active_sono_doctors() to authenticated;

-- تضييق سياسات القراءة على patients/patient_files: بدل "معاينة فقط" تدّي وصول
-- لكل الأرشيف، بقت تدّي وصول بس للمريض اللي فيه إحالة pending للدكتور ده تحديداً
drop policy if exists "archive or leads read patients" on public.patients;
create policy "archive or leads read patients" on public.patients
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(id)
  );

drop policy if exists "archive access reads files" on public.patient_files;
create policy "archive access reads files" on public.patient_files
  for select using (
    public.has_archive_access() or public.has_archive_review_access()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

-- سجل الوصول (archive_access_log) رجع لصلاحيتي الأرشيف الكاملتين بس — مش محتاج
-- الدكتور المحال له يشوفه
drop policy if exists "archive access reads log" on public.archive_access_log;
create policy "archive access reads log" on public.archive_access_log
  for select using (public.has_archive_access() or public.has_archive_review_access());

-- ============================================================
--  16) أعمدة إضافية على ملف المريض — العمر/النوع/تاريخ الزيارة/الرقم
--      الطبي (٢٠٢٦-٠٨-٢٣، v26 — مرحلة ١ من طلب تعديلات الفريق)
-- ============================================================
alter table public.patients
  add column if not exists gender text check (gender in ('male', 'female')),
  add column if not exists age int,
  add column if not exists medical_record_no text,
  add column if not exists last_visit_date date;

-- ============================================================
--  17) تقسيم ملف المريض: بيانات طبية (منفصلة عن البيانات الشخصية)
--      (٢٠٢٦-٠٨-٢٣، v27 — مرحلة ٢ من طلب تعديلات الفريق)
-- ============================================================
-- مبني على ٤ نماذج فايلنج ورقية بعتها المستخدم (كبار/اطفال/تجميل/كماوي):
-- كل نموذج فيه (أ) بيانات ثابتة عن حالة المريض الطبية (طبيب معالج/تخصص/
-- علامات حيوية حالية/أمراض مزمنة/عمليات جراحية/تاريخ مرضي بالعائلة) —
-- وده اللي بنخزنه في patient_medical_profile (صف واحد لكل مريض، بيتحدّث)،
-- و(ب) سجل زيارات متكرر (تاريخ/شكوى/خطة علاجية) — وده patient_visits
-- (صف لكل زيارة). القوائم المتغيرة (أمراض مزمنة/عمليات/تاريخ عائلي)
-- اتخزنت jsonb بدل أعمدة منفصلة لكل حالة — عشان تختلف حسب التخصص
-- (كبار/اطفال/تجميل/كماوي) من غير ما نحتاج تعديل SQL في كل مرة.

create table if not exists public.patient_medical_profile (
  patient_id        uuid primary key references public.patients(id) on delete cascade,
  treating_doctor   text,
  specialty         text,
  blood_pressure    text,
  blood_sugar       text,
  weight            text,
  pulse             text,
  oxygen_percent    text,
  chronic_conditions jsonb not null default '[]'::jsonb, -- [{name,has,medication}]
  surgeries         jsonb not null default '[]'::jsonb,  -- [{name,has,notes}]
  family_history    jsonb not null default '[]'::jsonb,  -- [{disease,has}]
  updated_by        uuid references public.admins(id),
  updated_at        timestamptz not null default now()
);

create table if not exists public.patient_visits (
  id                  uuid primary key default gen_random_uuid(),
  patient_id          uuid not null references public.patients(id) on delete cascade,
  visit_number        text,
  visit_date          date not null default current_date,
  complaint           text,
  medications         text,
  xrays               text,
  labs                text,
  other_recommendations text,
  follow_up_date      date,
  blood_pressure      text,
  blood_sugar         text,
  pulse               text,
  created_by          uuid references public.admins(id),
  created_at          timestamptz not null default now()
);
create index if not exists patient_visits_patient_idx on public.patient_visits (patient_id, visit_date desc);

alter table public.patient_medical_profile enable row level security;
alter table public.patient_visits enable row level security;

-- قراءة: نفس دائرة قراءة patients (أرشيف/مراجعة/leads/الدكتور المحال له) —
-- الدكتور محتاج يشوف البيانات الطبية أصلاً (ده الهدف من الإحالة)
drop policy if exists "medical profile read" on public.patient_medical_profile;
create policy "medical profile read" on public.patient_medical_profile
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "visits read" on public.patient_visits;
create policy "visits read" on public.patient_visits
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

-- كتابة: أرشيف/سوبر أدمن بس — الدكتور "معاينة فقط" (قرار مرحلة ٥ الجاية،
-- بس هنا بنأكد من الأول إنه مايقدرش يعدّل حتى لو اتنسي تقييد في الواجهة)
drop policy if exists "medical profile write" on public.patient_medical_profile;
create policy "medical profile write" on public.patient_medical_profile
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "medical profile update" on public.patient_medical_profile;
create policy "medical profile update" on public.patient_medical_profile
  for update using (public.has_archive_access() or public.can_manage_all_content());

drop policy if exists "visits write" on public.patient_visits;
create policy "visits write" on public.patient_visits
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "visits update" on public.patient_visits;
create policy "visits update" on public.patient_visits
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "visits delete" on public.patient_visits;
create policy "visits delete" on public.patient_visits
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  18) شاشة الاستقبال: صندوق "ملف جديد" (تعديل/رفع/إرسال للتمريض/حذف)
--      (٢٠٢٦-٠٨-٢٣، v28 — مرحلة ٣ من طلب تعديلات الفريق)
-- ============================================================
-- عمود بسيط لتتبّع "اتبعت للتمريض" — مفيش جدول workflow منفصل، الهدف بس
-- إن الاستقبال يقدر يعلّم إن الملف جاهز وبيتنقل لمرحلة التمريض (اللي بعد
-- كده بتحوّل المريض لطبيب سونو زي ما هو موجود بالفعل في قسم ١٥).
alter table public.patients
  add column if not exists sent_to_nursing_at timestamptz;

-- حذف المريض: بس لأصحاب أرشيف كامل/سوبر أدمن (نفس دائرة الكتابة/التعديل) —
-- patient_files/patient_medical_profile/patient_visits/patient_doctor_assignments
-- كلهم on delete cascade، فبيتشالوا تلقائي. leads.patient_id من غير cascade
-- عمداً (قرار تصميم أصلي) — يعني لو فيه ليدز مرتبطة، الحذف هيفشل بخطأ FK
-- والواجهة لازم تعرض رسالة واضحة بدل ما تفشل صامتة.
drop policy if exists "archive or leads delete patients" on public.patients;
create policy "archive or leads delete patients" on public.patients
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  19) تصنيفات رفع المستندات: علاج طبيعي + تقرير طبي
--      (٢٠٢٦-٠٨-٢٣، v29 — مرحلة ٤ من طلب تعديلات الفريق)
-- ============================================================
-- إضافة تصنيفين جديدين لملفات المرضى المرفوعة (طلب الفريق: تحاليل/أشعة/
-- روشتة موجودين بالفعل بأسماء مختلفة قليلاً lab_result/radiology/
-- prescription — العلاج الطبيعي والتقرير الطبي مكانوش موجودين فاتضافوا).
alter table public.patient_files drop constraint if exists patient_files_category_check;
alter table public.patient_files add constraint patient_files_category_check
  check (category in ('id_document','insurance','radiology','lab_result','prescription','physical_therapy','medical_report','eeg','invoice','other'));

-- ============================================================
--  20) توسيع قائمة "الخدمة" باهتمامات الليدز
--      (٢٠٢٦-٠٨-٢٣، v31 — مرحلة ٦ من طلب تعديلات الفريق)
-- ============================================================
-- طلب الفريق (سكرين شوتس واتساب): كشف/أشعة/معمل/علاج طبيعي/أسنان/تخاطب/
-- نفسية/ليزر تجميل/تمريض تحويل/طوارئ. بمراجعة SERVICE_LABELS الحالية في
-- render-leads.js: كشف/أشعة/تمريض/علاج طبيعي موجودين بالفعل، و"معمل"
-- اتعتبر مرادف لـ "تحاليل" (lab) الموجودة أصلاً فما اتضافش تكرار. اتضافت
-- الخدمات الناقصة الواضحة بس: أسنان/تخاطب/نفسية/ليزر تجميل/طوارئ.
alter table public.leads drop constraint if exists leads_interested_service_check;
alter table public.leads add constraint leads_interested_service_check
  check (interested_service in ('checkup','consultation','radiology','lab','nursing','physiotherapy','treatment','dental','speech_therapy','psychiatry','cosmetic_laser','emergency','other'));

-- ============================================================
--  21) داشبورد الإدارة: فلتر تاريخ + دخل حسب القسم + تصنيف عضوي/إعلان
--      (٢٠٢٦-٠٨-٢٣، v32 — مرحلة ٧ من طلب تعديلات الفريق)
-- ============================================================
-- عمود جديد لتصنيف مصدر اهتمام الليد: عضوي (وصل من نفسه) مقابل إعلان
-- مدفوع — مختلف عن "source" (قناة التواصل واتساب/ماسنجر) الموجودة أصلاً.
-- اختياري (nullable) عشان الليدز القديمة تفضل شغالة من غير قيمة.
alter table public.leads
  add column if not exists acquisition_type text;
alter table public.leads drop constraint if exists leads_acquisition_type_check;
alter table public.leads add constraint leads_acquisition_type_check
  check (acquisition_type is null or acquisition_type in ('organic','ad'));

-- ملحوظة: "الدخل حسب القسم" في الداشبورد بيتجمّع من عمود requested_department
-- الموجود بالفعل على leads (مفيش عمود جديد لازم له) عن طريق join مع
-- lead_invoices — نفس نمط "الدخل حسب الموظف" (booked_by) الموجود أصلاً.
-- فلتر التاريخ (from/to) بيتطبّق على uploaded_at للفواتير (للدخل) وعلى
-- created_at لليدز (لتوزيع الحالة وتصنيف عضوي/إعلان) — أما إجماليات
-- "مفتوحة/مغلقة/تم الحجز" فبتفضل الحالة اللحظية دايماً (مش متأثرة
-- بالفلتر) لأنها بتعبّر عن الوضع الحالي مش سجل تاريخي.

-- ============================================================
--  14) أول سوبر أدمن
-- ============================================================
-- قسم ٢٠: list_admins_basic() — أسماء كل الموظفين النشطين (id/name/role/active)
-- بدون بيانات حساسة (إيميل/user_id)، عشان شاشات النشر/الإدارة/الأرشيف/الكومنتات
-- تقدر تعرض "بواسطة"/اسم صاحب الكومنت/المصمم المسؤول لأي مستخدم مش بس السوبر
-- أدمن — RLS الأصلية على admins ("read own or pending") كانت بتخلي listAdmins()
-- المباشرة ترجع صف المستخدم نفسه بس لأي حد غير سوبر أدمن، فالأسماء كانت بتظهر
-- "—"/"مستخدم محذوف" لأي حد تاني غير سوبر أدمن.
create or replace function public.list_admins_basic()
returns table(id uuid, name text, role text, active boolean)
language sql security definer stable set search_path = public as $$
  select id, name, role, active from public.admins order by name;
$$;
revoke all on function public.list_admins_basic() from public;
grant execute on function public.list_admins_basic() to authenticated;

-- ============================================================
-- قسم ٢١: عملاء ناقصين بيانات (بعد رفع إكسيل فيه اسم أو تليفون ناقص) +
-- أرشيف تراكمي لتقارير الإعلانات المدفوعة (بدل الاستبدال الكامل كل استيراد)
-- ============================================================

-- عميل "ناقص بيانات": صف leads عادي بحالة جديدة current_status='missing_data'
-- (بدل ما يتجاهل تماماً زي ما كان قبل كده) — لحد ما موظف يكمل الاسم/التليفون
-- الناقص ويحوّله لحالة 'new' العادية. missing_data_completed_at بيتسجل وقت
-- الإكمال ده عشان نقدر نحسب "تم استكمال البيانات" حتى بعد ما الحالة تتغيّر.
alter table public.leads drop constraint if exists leads_current_status_check;
alter table public.leads add constraint leads_current_status_check
  check (current_status in
    ('new','in_progress','booked','booked_on_system','service_done',
     'interested_undecided','rejected','no_response','invalid_number','missing_data'));

alter table public.leads add column if not exists missing_data_completed_at timestamptz;

-- تقارير الإعلانات المدفوعة بقت أرشيف تراكمي: كل استيراد بيتحط في دفعة
-- (report_batch_id) منفصلة بدل ما يمسح القديم — عشان يبقى فيه أرشيف/مقارنة/
-- إجماليات بين التقارير المختلفة عبر الوقت.
alter table public.ad_campaigns add column if not exists report_batch_id uuid;
create index if not exists ad_campaigns_batch_idx on public.ad_campaigns (report_batch_id);

-- ============================================================
-- قسم ٢٢: مصادر ليدز إضافية (تليفون/عيادة) + صلاحية حذف الليدز
-- ============================================================

-- طلب الفريق: إضافة "تليفون" و"عيادة" كمصدر استلام ليد، بجانب واتساب/ماسنجر
-- الموجودين أصلاً.
alter table public.leads drop constraint if exists leads_source_check;
alter table public.leads add constraint leads_source_check
  check (source in ('whatsapp','messenger','phone','clinic'));

-- صلاحية حذف الليدز: مقصورة على السوبر أدمن دايماً، أو أي مستخدم تاني
-- السوبر أدمن يفعّلها له صراحة (نفس نمط has_archive_access — صلاحية منفصلة
-- عن الرول الأساسي، تتفعّل من تشيك بوكس في لوحة "المستخدمون والصلاحيات").
alter table public.admins add column if not exists can_delete_leads boolean not null default false;

create or replace function public.can_delete_leads()
returns boolean
language sql security definer stable set search_path = public as $$
  select public.is_super() or coalesce(
    (select can_delete_leads from public.admins where user_id = auth.uid() and active limit 1),
    false
  );
$$;
revoke all on function public.can_delete_leads() from public;
grant execute on function public.can_delete_leads() to authenticated;

drop policy if exists "leads delete" on public.leads;
create policy "leads delete" on public.leads
  for delete using (public.can_delete_leads());

-- ============================================================
--  ٢٣) تحويل مريض لطبيب آخر من داخل سجل الزيارة → بيتحوّل لـ"ليد" جديد
--      (٢٠٢٦-٠٨-٣٠)
-- ============================================================
-- چيكبوكس "محوّل لطبيب آخر" + اسم الطبيب داخل فورم الزيارة نفسها (كل
-- زيارة زيارة، ممكن يتكرر لنفس المريض في زيارات مختلفة)
alter table public.patient_visits add column if not exists referred_to_other_doctor boolean not null default false;
alter table public.patient_visits add column if not exists referred_doctor_name text;

-- مصدر ليد جديد: تحويل من طبيب العيادة (بيظهر كبادچ/فلتر باسمه في شاشة الليدز)
alter table public.leads drop constraint if exists leads_source_check;
alter table public.leads add constraint leads_source_check
  check (source in ('whatsapp','messenger','phone','clinic','doctor_referral'));

-- دالة SECURITY DEFINER: بتعمل ليد جديد من بيانات المريض لما الطبيب يحوّله —
-- لازم SECURITY DEFINER عشان مين بيعدّل الزيارات (تمريض/أرشيف) مش بالضرورة
-- عنده صلاحية "leads insert" الأساسية (مقصورة على استقبال/خدمة عملاء/مدير)
create or replace function public.create_doctor_referral_lead(p_patient_id uuid, p_doctor_name text)
returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_patient record;
  v_lead_id uuid;
begin
  if not (public.has_archive_access() or public.can_manage_all_content()) then
    raise exception 'غير مصرح';
  end if;

  select full_name, phone, phone_normalized into v_patient
  from public.patients where id = p_patient_id;

  if v_patient is null then
    raise exception 'المريض غير موجود';
  end if;

  insert into public.leads (customer_name, phone_raw, phone_normalized, source, message_text, patient_id, patient_type, received_by)
  values (
    v_patient.full_name, v_patient.phone, v_patient.phone_normalized, 'doctor_referral',
    'محوّل من د. ' || coalesce(nullif(trim(p_doctor_name), ''), '—'),
    p_patient_id, 'existing', public.my_admin_id()
  )
  returning id into v_lead_id;

  return v_lead_id;
end;
$$;
revoke all on function public.create_doctor_referral_lead(uuid, text) from public;
grant execute on function public.create_doctor_referral_lead(uuid, text) to authenticated;

-- ============================================================
--  ٢٤) تخصص/قسم طبي لكل مادة محتوى (٢٠٢٦-٠٨-٣٠)
-- ============================================================
-- عمود اختياري بس — لتصنيف المحتوى حسب القسم الطبي وعرض إحصائيات الداشبورد
-- بالتخصص. مفيش check constraint هنا عمداً (القائمة معرّفة في الفرونت‌إند
-- workflow.js → SPECIALTIES بس، زي ما البراند مقيّد في الواجهة مش في القاعدة).
alter table public.content_items add column if not exists specialty text;

-- ============================================================
--  ٢٥) تاريخ إصدار المستند (يُدخل عند رفع الملف) (٢٠٢٦-٠٨-٣٠)
-- ============================================================
-- تاريخ إصدار المستند الفعلي (مختلف عن uploaded_at اللي هو وقت رفع الملف
-- على النظام) — اختياري، بيتسجل من الموظف وقت الرفع لو متاح، ومستخدم في
-- طباعة بروفايل المريض لعرض تاريخ كل مستند.
alter table public.patient_files add column if not exists issued_at date;

-- ============================================================
--  ٢٦) تقرير الاستخدام: سجل جلسات الدخول + سجل الأنشطة المهمة (٢٠٢٦-٠٨-٣٠)
-- ============================================================
-- جلسة استخدام واحدة = من فتح/تحميل الداشبورد (bootAfterAuth في app.js)
-- لحد الخروج الصريح (زرار خروج) أو آخر "نبضة" (heartbeat كل دقيقتين) لو
-- المستخدم قفل التاب من غير ما يعمل خروج — عشان كده last_seen_at منفصل عن
-- logout_at، والمدة بتتحسب في الواجهة: logout_at لو موجود، وإلا last_seen_at.
create table if not exists public.login_sessions (
  id           uuid primary key default gen_random_uuid(),
  admin_id     uuid not null references public.admins(id) on delete cascade,
  login_at     timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  logout_at    timestamptz
);
create index if not exists login_sessions_admin_idx on public.login_sessions (admin_id);
create index if not exists login_sessions_login_idx on public.login_sessions (login_at desc);

alter table public.login_sessions enable row level security;
drop policy if exists "own insert session" on public.login_sessions;
drop policy if exists "own update session" on public.login_sessions;
drop policy if exists "super reads sessions" on public.login_sessions;

create policy "own insert session"
  on public.login_sessions for insert to authenticated
  with check (admin_id = public.my_admin_id());

create policy "own update session"
  on public.login_sessions for update to authenticated
  using (admin_id = public.my_admin_id())
  with check (admin_id = public.my_admin_id());

create policy "super reads sessions"
  on public.login_sessions for select to authenticated
  using (public.is_super() or public.can_manage_all_content());

-- سجل الأنشطة المهمة: كل عملية "رفع/إنشاء" ليها اسم تقرير/ملف واضح —
-- استيراد مؤشرات أسبوعية، تقرير حملات إعلانات، رفع تصميم، إنشاء مادة
-- محتوى، رفع مستند مريض، رفع إكسيل ليدز جماعي، رفع فاتورة حجز.
create table if not exists public.usage_activity_log (
  id           uuid primary key default gen_random_uuid(),
  admin_id     uuid not null references public.admins(id) on delete cascade,
  action_type  text not null,
  report_name  text,
  created_at   timestamptz not null default now()
);
create index if not exists usage_activity_admin_idx on public.usage_activity_log (admin_id);
create index if not exists usage_activity_created_idx on public.usage_activity_log (created_at desc);

alter table public.usage_activity_log enable row level security;
drop policy if exists "own insert activity" on public.usage_activity_log;
drop policy if exists "super reads activity" on public.usage_activity_log;

create policy "own insert activity"
  on public.usage_activity_log for insert to authenticated
  with check (admin_id = public.my_admin_id());

create policy "super reads activity"
  on public.usage_activity_log for select to authenticated
  using (public.is_super() or public.can_manage_all_content());

-- ============================================================
-- الخطوة أ) Authentication → Users → Add user → Create new user
--            ضع بريدك وكلمة السر، وفعّل «Auto Confirm User».
-- الخطوة ب) عدّل البريد والاسم تحت لو مختلفين ثم شغّل السطر:

insert into public.admins (user_id, email, name, role, active)
select u.id, u.email, 'محمد عبدالعال', 'super_admin', true
from auth.users u
where lower(u.email) = lower('mohamadmh32@gmail.com')
on conflict (email) do update
  set user_id = excluded.user_id,
      role    = 'super_admin',
      name    = excluded.name,
      active  = true;

-- ============================================================
--  مراجعة
-- ============================================================
-- select email, name, role, active, (user_id is not null) as حساب_مفعل
-- from public.admins order by created_at;

-- ============================================================
-- إضافة: قائمة المصممين تشمل الرول الإضافي + إعدادات SLA قابلة للتعديل
-- (٢٠٢٦-٠٨-٣١)
-- ============================================================

-- list_designers_all(): id/name لكل موظف نشط عنده رول "designer" أساسي
-- أو إضافي — بديل لفلترة admins.role='designer' المباشرة اللي كانت بتفوت
-- المصمم لو الرول ده إضافي مش أساسي (فجوة معروفة موثّقة من دفعة تعدد
-- الأدوار v19).
create or replace function public.list_designers_all()
returns table(id uuid, name text)
language sql security definer stable set search_path = public as $$
  select distinct a.id, a.name
  from public.admins a
  left join public.admin_extra_roles e on e.admin_id = a.id
  where a.active = true and (a.role = 'designer' or e.role = 'designer')
  order by a.name;
$$;
revoke all on function public.list_designers_all() from public;
grant execute on function public.list_designers_all() to authenticated;

-- app_settings: صف واحد بس (id=1) لإعدادات عامة قابلة للتعديل من لوحة
-- الأدمن — حالياً حدود SLA للتنبيهات (مواد اعتماد متأخرة / ليدز من غير
-- رد) بدل ما تكون أرقام ثابتة في كود الواجهة.
create table if not exists public.app_settings (
  id int primary key default 1,
  content_sla_hours int not null default 48,
  leads_sla_hours int not null default 24,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.admins(id)
);
insert into public.app_settings (id) values (1) on conflict (id) do nothing;
alter table public.app_settings enable row level security;
drop policy if exists "app_settings read" on public.app_settings;
create policy "app_settings read" on public.app_settings for select
  using (public.my_admin_id() is not null);
drop policy if exists "app_settings write" on public.app_settings;
create policy "app_settings write" on public.app_settings for update
  using (public.is_super() or public.can_manage_all_content())
  with check (public.is_super() or public.can_manage_all_content());

-- ============================================================
-- إضافة: مركز إشعارات للأدمن/الإدارة (بجانب اسم المستخدم في الهيدر)
-- (٢٠٢٦-٠٨-٣١)
-- ============================================================
-- بيعيد استخدام activity_log (أحداث المحتوى) وusage_activity_log
-- (رفع مستندات/ملفات) الموجودين بالفعل — مفيش تسجيل أحداث جديد، بس
-- جدول صغير لتخزين "آخر وقت اطّلاع" لكل مستخدم عشان نحسب منه إيه اللي
-- جديد (نفس نمط comment_reads بالظبط).
create table if not exists public.notification_reads (
  admin_id     uuid primary key references public.admins(id) on delete cascade,
  last_seen_at timestamptz not null default now()
);
alter table public.notification_reads enable row level security;
drop policy if exists "own notification reads" on public.notification_reads;
create policy "own notification reads" on public.notification_reads
  for all to authenticated
  using (admin_id = public.my_admin_id())
  with check (admin_id = public.my_admin_id());

-- تعديل: دورية "مسح" الإشعارات (فعلياً: حد عرض) قابلة لكل مستخدم يحددها
-- بنفسه — إما بالعدد أو بعدد الأيام (٢٠٢٦-٠٨-٣١)
alter table public.notification_reads
  add column if not exists clear_mode  text not null default 'count',
  add column if not exists clear_value int  not null default 50;
alter table public.notification_reads drop constraint if exists notification_reads_clear_mode_check;
alter table public.notification_reads
  add constraint notification_reads_clear_mode_check check (clear_mode in ('count', 'days'));

-- ============================================================
-- إضافة: لوحة شكر (Kudos) — تقدير علني لإنجاز موظف، ظاهرة لايف لكل الناس
-- (٢٠٢٦-٠٩-٠١)
-- ============================================================
-- الإرسال مقصور على المدير العام/السوبر أدمن. القراءة متاحة لأي مستخدم
-- مسجّل دخول (اللوحة المفروض تبان للكل). التحديث عن طريق Realtime
-- الموجود بالفعل (subscribeTable) — مفيش داعي لجدول قراءة/تتبع منفصل.
create table if not exists public.kudos (
  id         uuid primary key default gen_random_uuid(),
  given_by   uuid not null references public.admins(id) on delete cascade,
  given_to   uuid not null references public.admins(id) on delete cascade,
  message    text not null,
  created_at timestamptz not null default now()
);
alter table public.kudos enable row level security;
drop policy if exists "kudos read" on public.kudos;
create policy "kudos read" on public.kudos for select
  using (public.my_admin_id() is not null);
drop policy if exists "kudos insert" on public.kudos;
create policy "kudos insert" on public.kudos for insert to authenticated
  with check (
    given_by = public.my_admin_id()
    and public.can_manage_all_content()
  );

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname='public' and tablename='kudos'
  ) then
    alter publication supabase_realtime add table public.kudos;
  end if;
end $$;

-- ============================================================
--  22) تقارير مُنشأة من داخل الداشبورد: تقرير طبي + Echocardiography
--      (٢٠٢٦-٠٩-٠١)
-- ============================================================
-- طلب الفريق: بدل ما يطبعوا التقرير الطبي يدوي على الوورد ويرفعوه سكان،
-- عايزين يكتبوا التفاصيل جوه الداشبورد ويطلعلهم فورم قابل للطباعة بنفس
-- شكل الفورم الرسمي بتاعهم (هيدر/فوتر عيادات سونو). جدولين منفصلين لأن
-- شكل كل تقرير مختلف تمامًا عن التاني (تقرير طبي = نص حر، Echo = جدول
-- قياسات + ملخص + خلاصة).

create table if not exists public.patient_medical_reports (
  id          uuid primary key default gen_random_uuid(),
  patient_id  uuid not null references public.patients(id) on delete cascade,
  report_date date not null default current_date,
  body_text   text not null default '',
  doctor_name text not null default 'د.دينا حسني',
  created_by  uuid references public.admins(id),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index if not exists patient_medical_reports_patient_idx
  on public.patient_medical_reports (patient_id, report_date desc);

create table if not exists public.patient_echo_reports (
  id              uuid primary key default gen_random_uuid(),
  patient_id      uuid not null references public.patients(id) on delete cascade,
  report_date     date not null default current_date,
  patient_label   text, -- الاسم زي ما بيتطبع (ممكن يتسبق بـ Mr./Mrs.)
  referred_by     text,
  -- {lvedd, lvesd, lv_swt, lv_pwt, ef, left_atrium, ao_root, ao_excursion, rt_ventricle, fs}
  -- المدى الطبيعي لكل قيمة ثابت ومكتوب في الفورم نفسه، مش متخزن هنا
  dimensions      jsonb not null default '{}'::jsonb,
  summary_text    text not null default '',
  conclusion_text text not null default '',
  doctor_name     text not null default 'Dr. Haytham Shaaban (MSc)',
  created_by      uuid references public.admins(id),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index if not exists patient_echo_reports_patient_idx
  on public.patient_echo_reports (patient_id, report_date desc);

alter table public.patient_medical_reports enable row level security;
alter table public.patient_echo_reports enable row level security;

-- قراءة: نفس دائرة قراءة patient_medical_profile بالظبط
drop policy if exists "medical reports read" on public.patient_medical_reports;
create policy "medical reports read" on public.patient_medical_reports
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
drop policy if exists "echo reports read" on public.patient_echo_reports;
create policy "echo reports read" on public.patient_echo_reports
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

-- كتابة: أرشيف/سوبر أدمن بس — نفس دائرة كتابة patient_medical_profile/patient_visits
drop policy if exists "medical reports write" on public.patient_medical_reports;
create policy "medical reports write" on public.patient_medical_reports
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "medical reports update" on public.patient_medical_reports;
create policy "medical reports update" on public.patient_medical_reports
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "medical reports delete" on public.patient_medical_reports;
create policy "medical reports delete" on public.patient_medical_reports
  for delete using (public.has_archive_access() or public.can_manage_all_content());

drop policy if exists "echo reports write" on public.patient_echo_reports;
create policy "echo reports write" on public.patient_echo_reports
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "echo reports update" on public.patient_echo_reports;
create policy "echo reports update" on public.patient_echo_reports
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "echo reports delete" on public.patient_echo_reports;
create policy "echo reports delete" on public.patient_echo_reports
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  23) صور مرفقة بتقرير Echo (أشعة القلب) — عدد غير محدود لكل تقرير
--      (٢٠٢٦-٠٩-٠٢)
-- ============================================================
-- مجرد جدول ربط: الملف الفعلي بيترفع ويتخزن زي أي ملف مريض عادي (نفس
-- patient-files-upload Edge Function، فئة "radiology")، والصف هنا بس بيربط
-- الملف بتقرير Echo معيّن بدل ما يفضل عائم على مستوى المريض ككل. حذف الملف
-- (عبر patient-files-delete الموجودة بالفعل) بيمسح صف الربط ده تلقائي
-- (on delete cascade) — مفيش داعي endpoint حذف منفصل.
create table if not exists public.patient_echo_report_images (
  id              uuid primary key default gen_random_uuid(),
  echo_report_id  uuid not null references public.patient_echo_reports(id) on delete cascade,
  patient_file_id uuid not null references public.patient_files(id) on delete cascade,
  created_at      timestamptz not null default now()
);
create index if not exists patient_echo_report_images_report_idx
  on public.patient_echo_report_images (echo_report_id);
create unique index if not exists patient_echo_report_images_unique
  on public.patient_echo_report_images (echo_report_id, patient_file_id);

alter table public.patient_echo_report_images enable row level security;

drop policy if exists "echo report images read" on public.patient_echo_report_images;
create policy "echo report images read" on public.patient_echo_report_images
  for select using (
    exists (
      select 1 from public.patient_echo_reports er
      where er.id = echo_report_id
        and (
          public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.is_assigned_doctor_for_patient(er.patient_id)
        )
    )
  );

drop policy if exists "echo report images write" on public.patient_echo_report_images;
create policy "echo report images write" on public.patient_echo_report_images
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "echo report images delete" on public.patient_echo_report_images;
create policy "echo report images delete" on public.patient_echo_report_images
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  27) تقريرين جدد قابلين للطباعة: أسنان + علاج طبيعي، بنفس نمط
--      patient_medical_reports/patient_echo_reports (٢٠٢٦-٠٩-٠٢)
-- ============================================================
-- طلب الفريق: نموذجين ورقيين (أسنان + علاج طبيعي) بعتهم المستخدم فيهم
-- خلايا Word معقدة/مكررة — تم تبسيطهم لخانات حرة + جدول جلسات غير محدود
-- (بدل جداول ثابتة العدد زي الأصل)، بموافقة المستخدم على التبسيط.

create table if not exists public.patient_dental_reports (
  id                 uuid primary key default gen_random_uuid(),
  patient_id         uuid not null references public.patients(id) on delete cascade,
  report_date        date not null default current_date,
  doctor_name        text not null default '',
  chief_complaint    text not null default '',
  chronic_condition  text not null default '',
  previous_treatment text not null default '',
  treatment_plan     text not null default '',
  prosthesis_type    text not null default '',
  chronic_illnesses  text not null default '',
  -- [{date, tooth, service, notes}, ...] جدول جلسات غير محدود
  sessions           jsonb not null default '[]'::jsonb,
  created_by         uuid references public.admins(id),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index if not exists patient_dental_reports_patient_idx
  on public.patient_dental_reports (patient_id, report_date desc);

create table if not exists public.patient_physio_reports (
  id               uuid primary key default gen_random_uuid(),
  patient_id       uuid not null references public.patients(id) on delete cascade,
  visit_date       date not null default current_date,
  specialty        text not null default 'علاج طبيعي',
  doctor_name      text not null default '',
  visit_reason     text not null default '',
  -- {weight, blood_pressure, blood_sugar, pulse}
  vitals           jsonb not null default '{}'::jsonb,
  chronic_diseases text not null default '',
  surgeries        text not null default '',
  family_history   text not null default '',
  -- تشخيص الحالة بشكل عام (منفصل عن تحديد نقط الـ area على الرسم)
  diagnosis        text not null default '',
  -- نقاط الألم على الرسم التوضيحي — [{x, y, side, note}, ...] (x/y نسبة مئوية) — مرقمة بترتيب الإضافة
  pain_points      jsonb not null default '[]'::jsonb,
  -- [{date, treatments:["Cryo",...], duration, notes}, ...] جدول جلسات غير محدود
  sessions         jsonb not null default '[]'::jsonb,
  created_by       uuid references public.admins(id),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create index if not exists patient_physio_reports_patient_idx
  on public.patient_physio_reports (patient_id, visit_date desc);
alter table public.patient_physio_reports add column if not exists diagnosis text not null default '';

alter table public.patient_dental_reports enable row level security;
alter table public.patient_physio_reports enable row level security;

drop policy if exists "dental reports read" on public.patient_dental_reports;
create policy "dental reports read" on public.patient_dental_reports
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
drop policy if exists "dental reports write" on public.patient_dental_reports;
create policy "dental reports write" on public.patient_dental_reports
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "dental reports update" on public.patient_dental_reports;
create policy "dental reports update" on public.patient_dental_reports
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "dental reports delete" on public.patient_dental_reports;
create policy "dental reports delete" on public.patient_dental_reports
  for delete using (public.has_archive_access() or public.can_manage_all_content());

drop policy if exists "physio reports read" on public.patient_physio_reports;
create policy "physio reports read" on public.patient_physio_reports
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
drop policy if exists "physio reports write" on public.patient_physio_reports;
create policy "physio reports write" on public.patient_physio_reports
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "physio reports update" on public.patient_physio_reports;
create policy "physio reports update" on public.patient_physio_reports
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "physio reports delete" on public.patient_physio_reports;
create policy "physio reports delete" on public.patient_physio_reports
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  28) تخصص لتقرير طبي (تمييز أكتر من تقرير لنفس المريض) + نقاط تحديد
--      على رسم الأسنان لتقرير الأسنان (٢٠٢٦-٠٩-٠٣)
-- ============================================================
alter table public.patient_medical_reports add column if not exists specialty text not null default '';
alter table public.patient_dental_reports add column if not exists tooth_marks jsonb not null default '[]'::jsonb; -- [{x, y, note}]

-- ============================================================
--  29) صور أشعة أسنان مرفقة بتقرير الأسنان — نفس نمط صور Echo
--      (٢٠٢٦-٠٩-٠٢)
-- ============================================================
create table if not exists public.patient_dental_report_images (
  id               uuid primary key default gen_random_uuid(),
  dental_report_id uuid not null references public.patient_dental_reports(id) on delete cascade,
  patient_file_id  uuid not null references public.patient_files(id) on delete cascade,
  created_at       timestamptz not null default now()
);
create index if not exists patient_dental_report_images_report_idx
  on public.patient_dental_report_images (dental_report_id);
create unique index if not exists patient_dental_report_images_unique
  on public.patient_dental_report_images (dental_report_id, patient_file_id);

alter table public.patient_dental_report_images enable row level security;

drop policy if exists "dental report images read" on public.patient_dental_report_images;
create policy "dental report images read" on public.patient_dental_report_images
  for select using (
    exists (
      select 1 from public.patient_dental_reports dr
      where dr.id = dental_report_id
        and (
          public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.is_assigned_doctor_for_patient(dr.patient_id)
        )
    )
  );

drop policy if exists "dental report images write" on public.patient_dental_report_images;
create policy "dental report images write" on public.patient_dental_report_images
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "dental report images delete" on public.patient_dental_report_images;
create policy "dental report images delete" on public.patient_dental_report_images
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  30) صور أشعة/فحوصات مرفقة بتقرير العلاج الطبيعي — نفس نمط صور
--      Echo/الأسنان بالظبط (٢٠٢٦-٠٩-٠٢)
-- ============================================================
create table if not exists public.patient_physio_report_images (
  id               uuid primary key default gen_random_uuid(),
  physio_report_id uuid not null references public.patient_physio_reports(id) on delete cascade,
  patient_file_id  uuid not null references public.patient_files(id) on delete cascade,
  created_at       timestamptz not null default now()
);
create index if not exists patient_physio_report_images_report_idx
  on public.patient_physio_report_images (physio_report_id);
create unique index if not exists patient_physio_report_images_unique
  on public.patient_physio_report_images (physio_report_id, patient_file_id);

alter table public.patient_physio_report_images enable row level security;

drop policy if exists "physio report images read" on public.patient_physio_report_images;
create policy "physio report images read" on public.patient_physio_report_images
  for select using (
    exists (
      select 1 from public.patient_physio_reports pr
      where pr.id = physio_report_id
        and (
          public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.is_assigned_doctor_for_patient(pr.patient_id)
        )
    )
  );

drop policy if exists "physio report images write" on public.patient_physio_report_images;
create policy "physio report images write" on public.patient_physio_report_images
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "physio report images delete" on public.patient_physio_report_images;
create policy "physio report images delete" on public.patient_physio_report_images
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  31) روشتة (Prescription) قابلة للطباعة — نفس نمط patient_medical_reports
--      بالظبط (٢٠٢٦-٠٩-٠٣)
-- ============================================================
create table if not exists public.patient_prescriptions (
  id           uuid primary key default gen_random_uuid(),
  patient_id   uuid not null references public.patients(id) on delete cascade,
  report_date  date not null default current_date,
  doctor_name  text not null default '',
  specialty    text not null default '',
  diagnosis    text not null default '',
  rx_text      text not null default '',
  created_by   uuid references public.admins(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create index if not exists patient_prescriptions_patient_idx
  on public.patient_prescriptions (patient_id, report_date desc);

alter table public.patient_prescriptions enable row level security;

drop policy if exists "prescriptions read" on public.patient_prescriptions;
create policy "prescriptions read" on public.patient_prescriptions
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "prescriptions write" on public.patient_prescriptions;
create policy "prescriptions write" on public.patient_prescriptions
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "prescriptions update" on public.patient_prescriptions;
create policy "prescriptions update" on public.patient_prescriptions
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "prescriptions delete" on public.patient_prescriptions;
create policy "prescriptions delete" on public.patient_prescriptions
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- كود ICD-11 على خانة التشخيص (2026-12-04) — نفس migrations/20261204120000_icd11_diagnosis_code.sql
-- (نفس العمودين على طلب التحاليل وطلب الأشعة تحت كل جدول)
alter table public.patient_prescriptions add column if not exists diagnosis_icd_code text;
alter table public.patient_prescriptions add column if not exists diagnosis_icd_release text;

-- ============================================================
--  32) فورم طلب تحاليل (Lab Request) — تشيك ليست قابلة للطباعة
--      (٢٠٢٦-٠٩-٠٣)
-- ============================================================
create table if not exists public.patient_lab_requests (
  id           uuid primary key default gen_random_uuid(),
  patient_id   uuid not null references public.patients(id) on delete cascade,
  report_date  date not null default current_date,
  doctor_name  text not null default '',
  diagnosis    text not null default '',
  tests        jsonb not null default '[]'::jsonb, -- array of selected test labels
  others_text  text not null default '',
  created_by   uuid references public.admins(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
alter table public.patient_lab_requests add column if not exists diagnosis_icd_code text;    -- ICD-11 (2026-12-04)
alter table public.patient_lab_requests add column if not exists diagnosis_icd_release text;
create index if not exists patient_lab_requests_patient_idx
  on public.patient_lab_requests (patient_id, report_date desc);

alter table public.patient_lab_requests enable row level security;

drop policy if exists "lab requests read" on public.patient_lab_requests;
create policy "lab requests read" on public.patient_lab_requests
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "lab requests write" on public.patient_lab_requests;
create policy "lab requests write" on public.patient_lab_requests
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "lab requests update" on public.patient_lab_requests;
create policy "lab requests update" on public.patient_lab_requests
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "lab requests delete" on public.patient_lab_requests;
create policy "lab requests delete" on public.patient_lab_requests
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  33) فورم طلب أشعة (Radiology/Imaging Request) — تشيك ليست قابلة للطباعة
--      (٢٠٢٦-٠٩-٠٣)
-- ============================================================
create table if not exists public.patient_radiology_requests (
  id           uuid primary key default gen_random_uuid(),
  patient_id   uuid not null references public.patients(id) on delete cascade,
  report_date  date not null default current_date,
  doctor_name  text not null default '',
  diagnosis    text not null default '',
  items        jsonb not null default '[]'::jsonb, -- array of selected item labels (L/R items suffixed " - L"/" - R")
  others_text  text not null default '',
  created_by   uuid references public.admins(id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
alter table public.patient_radiology_requests add column if not exists diagnosis_icd_code text;    -- ICD-11 (2026-12-04)
alter table public.patient_radiology_requests add column if not exists diagnosis_icd_release text;
create index if not exists patient_radiology_requests_patient_idx
  on public.patient_radiology_requests (patient_id, report_date desc);

alter table public.patient_radiology_requests enable row level security;

drop policy if exists "radiology requests read" on public.patient_radiology_requests;
create policy "radiology requests read" on public.patient_radiology_requests
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "radiology requests write" on public.patient_radiology_requests;
create policy "radiology requests write" on public.patient_radiology_requests
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "radiology requests update" on public.patient_radiology_requests;
create policy "radiology requests update" on public.patient_radiology_requests
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "radiology requests delete" on public.patient_radiology_requests;
create policy "radiology requests delete" on public.patient_radiology_requests
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- ============================================================
--  34) تقييم تجربة المريض (Patient Experience Rating) — تكراري لكل زيارة
--      + بحث آمن عن المرضى لخدمة العملاء (٢٠٢٦-٠٩-٠٣)
-- ============================================================
create table if not exists public.patient_experience_ratings (
  id          uuid primary key default gen_random_uuid(),
  patient_id  uuid not null references public.patients(id) on delete cascade,
  visit_date  date not null default current_date,
  ratings     jsonb not null default '[]'::jsonb, -- array of 6 ints (1-5), نفس ترتيب أسئلة الاستبيان الرسمي
  comment     text not null default '',
  created_by  uuid references public.admins(id),
  created_at  timestamptz not null default now()
);
create index if not exists patient_experience_ratings_patient_idx
  on public.patient_experience_ratings (patient_id, visit_date desc);
create index if not exists patient_experience_ratings_created_idx
  on public.patient_experience_ratings (created_at desc);

alter table public.patient_experience_ratings enable row level security;

drop policy if exists "experience ratings read" on public.patient_experience_ratings;
create policy "experience ratings read" on public.patient_experience_ratings
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "experience ratings write" on public.patient_experience_ratings;
create policy "experience ratings write" on public.patient_experience_ratings
  for insert with check (public.has_archive_access() or public.can_access_leads() or public.can_manage_all_content());
drop policy if exists "experience ratings update" on public.patient_experience_ratings;
create policy "experience ratings update" on public.patient_experience_ratings
  for update using (public.has_archive_access() or public.can_access_leads() or public.can_manage_all_content());
drop policy if exists "experience ratings delete" on public.patient_experience_ratings;
create policy "experience ratings delete" on public.patient_experience_ratings
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- بحث آمن ومحدود عن المرضى (اسم/هاتف/كود بس، من غير بيانات طبية) — عشان خدمة
-- العملاء تقدر تدوّر على مريض تربط بيه تقييم تجربة من تاب "تقييمات العملاء"
-- من غير ما نديها وصول لـpatient-files-list الكامل (بيانات أرشيف طبية)
create or replace function public.search_patients_basic(p_term text)
returns table(id uuid, full_name text, phone text, patient_code text)
language plpgsql security definer stable set search_path = public as $$
begin
  if not (public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads() or public.has_role('nursing')) then
    raise exception 'not allowed';
  end if;
  return query
    select p.id, p.full_name, p.phone, p.patient_code
    from public.patients p
    where p.full_name ilike '%'||p_term||'%' or p.phone ilike '%'||p_term||'%' or p.patient_code ilike '%'||p_term||'%'
    order by p.full_name
    limit 20;
end;
$$;
revoke all on function public.search_patients_basic(text) from public;
grant execute on function public.search_patients_basic(text) to authenticated;

-- ============================================================
--  ٣٥) جداول Meta Ads المُطبّعة (Backfill من مشروع منفصل) + Views
--  لوحة "طبيب سونو" — لا تمس ad_campaigns القديم ولا سلوك الليدز/المرضى
--  الحالي. جداول جديدة بالكامل + أعمدة nullable اختيارية على leads.
-- ============================================================

create table if not exists public.meta_campaigns (
  id                  uuid primary key default gen_random_uuid(),
  platform_campaign_id text not null unique,
  campaign_name       text,
  account_id          text,
  account_name        text,
  objective           text,
  start_date          date,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

create table if not exists public.meta_adsets (
  id                 uuid primary key default gen_random_uuid(),
  platform_adset_id  text not null unique,
  campaign_id        uuid references public.meta_campaigns(id) on delete set null,
  adset_name         text,
  account_id         text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

create table if not exists public.meta_creatives (
  id                          uuid primary key default gen_random_uuid(),
  platform_creative_id        text not null unique,
  effective_object_story_id   text,
  page_id                     text,
  page_name                   text,
  post_id                     text,
  body                        text,
  title                       text,
  description                 text,
  cta                         text,
  cta_raw                     text,
  link_url                    text,
  whatsapp_dest               text,
  format                      text,
  video_id                    text,
  image_id                    text,
  preview_url                 text,
  creative_type               text,
  cta_type                    text,
  creative_group_id           text,
  created_at                  timestamptz not null default now(),
  updated_at                  timestamptz not null default now()
);

create table if not exists public.meta_ads (
  id                          uuid primary key default gen_random_uuid(),
  platform_ad_id              text not null unique,
  adset_id                    uuid references public.meta_adsets(id) on delete set null,
  campaign_id                 uuid references public.meta_campaigns(id) on delete set null,
  creative_id                 uuid references public.meta_creatives(id) on delete set null,
  ad_name                     text,
  effective_object_story_id   text,
  page_id                     text,
  post_id                     text,
  specialty                   text,
  content_angle                text,
  hook_type                   text,
  creative_type               text,
  cta_type                    text,
  objective                   text,
  status                      text,
  start_date                  date,
  end_date                    date,
  creative_group_id           text,
  created_at                  timestamptz not null default now(),
  updated_at                  timestamptz not null default now()
);

create table if not exists public.meta_ad_performance_lifetime (
  id                  uuid primary key default gen_random_uuid(),
  ad_id               uuid not null unique references public.meta_ads(id) on delete cascade,
  spend               numeric,
  reach               numeric,
  impressions         numeric,
  frequency           numeric,
  clicks              numeric,
  link_clicks         numeric,
  ctr                 numeric,
  cpc                 numeric,
  cpm                 numeric,
  post_engagements    numeric,
  reactions           numeric,
  comments            numeric,
  shares              numeric,
  video_views         numeric,
  video_3s_views      numeric,
  thruplay            numeric,
  msg_conv            numeric,
  cost_per_msg_conv   numeric,
  leads               numeric,
  cost_per_lead       numeric,
  calls               numeric,
  landing_page_views  numeric,
  cost_per_result     numeric,
  results             numeric,
  confidence          text,
  notes               text,
  updated_at          timestamptz not null default now()
);

-- فهارس لسرعة استعلامات اللوحة
create index if not exists meta_campaigns_platform_id_idx on public.meta_campaigns (platform_campaign_id);
create index if not exists meta_adsets_platform_id_idx on public.meta_adsets (platform_adset_id);
create index if not exists meta_adsets_campaign_id_idx on public.meta_adsets (campaign_id);
create index if not exists meta_ads_platform_id_idx on public.meta_ads (platform_ad_id);
create index if not exists meta_ads_campaign_id_idx on public.meta_ads (campaign_id);
create index if not exists meta_ads_adset_id_idx on public.meta_ads (adset_id);
create index if not exists meta_ads_creative_id_idx on public.meta_ads (creative_id);
create index if not exists meta_ads_specialty_idx on public.meta_ads (specialty);
create index if not exists meta_ads_objective_idx on public.meta_ads (objective);
create index if not exists meta_ads_start_date_idx on public.meta_ads (start_date);
create index if not exists meta_ads_creative_group_id_idx on public.meta_ads (creative_group_id);
create index if not exists meta_creatives_platform_id_idx on public.meta_creatives (platform_creative_id);
create index if not exists meta_creatives_group_id_idx on public.meta_creatives (creative_group_id);
create index if not exists meta_ad_performance_lifetime_ad_id_idx on public.meta_ad_performance_lifetime (ad_id);

-- RLS: نفس نمط ad_campaigns الحالي — أي أدمن نشط يقرأ، والكتابة/الاستيراد لأصحاب صلاحية التسويق فقط
alter table public.meta_campaigns enable row level security;
alter table public.meta_adsets enable row level security;
alter table public.meta_creatives enable row level security;
alter table public.meta_ads enable row level security;
alter table public.meta_ad_performance_lifetime enable row level security;

drop policy if exists "active admins read meta_campaigns" on public.meta_campaigns;
create policy "active admins read meta_campaigns" on public.meta_campaigns for select to authenticated using (public.my_admin_id() is not null);
drop policy if exists "approver writes meta_campaigns" on public.meta_campaigns;
create policy "approver writes meta_campaigns" on public.meta_campaigns for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin')) with check (public.my_role() in ('approver','general_manager','super_admin'));

drop policy if exists "active admins read meta_adsets" on public.meta_adsets;
create policy "active admins read meta_adsets" on public.meta_adsets for select to authenticated using (public.my_admin_id() is not null);
drop policy if exists "approver writes meta_adsets" on public.meta_adsets;
create policy "approver writes meta_adsets" on public.meta_adsets for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin')) with check (public.my_role() in ('approver','general_manager','super_admin'));

drop policy if exists "active admins read meta_creatives" on public.meta_creatives;
create policy "active admins read meta_creatives" on public.meta_creatives for select to authenticated using (public.my_admin_id() is not null);
drop policy if exists "approver writes meta_creatives" on public.meta_creatives;
create policy "approver writes meta_creatives" on public.meta_creatives for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin')) with check (public.my_role() in ('approver','general_manager','super_admin'));

drop policy if exists "active admins read meta_ads" on public.meta_ads;
create policy "active admins read meta_ads" on public.meta_ads for select to authenticated using (public.my_admin_id() is not null);
drop policy if exists "approver writes meta_ads" on public.meta_ads;
create policy "approver writes meta_ads" on public.meta_ads for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin')) with check (public.my_role() in ('approver','general_manager','super_admin'));

drop policy if exists "active admins read meta_ad_performance_lifetime" on public.meta_ad_performance_lifetime;
create policy "active admins read meta_ad_performance_lifetime" on public.meta_ad_performance_lifetime for select to authenticated using (public.my_admin_id() is not null);
drop policy if exists "approver writes meta_ad_performance_lifetime" on public.meta_ad_performance_lifetime;
create policy "approver writes meta_ad_performance_lifetime" on public.meta_ad_performance_lifetime for all to authenticated
  using (public.my_role() in ('approver','general_manager','super_admin')) with check (public.my_role() in ('approver','general_manager','super_admin'));

-- إسناد الليدز لإعلانات Meta — أعمدة nullable فقط، بدون أي تعديل على سلوك الليدز الحالي
alter table public.leads add column if not exists meta_campaign_id text;
alter table public.leads add column if not exists meta_adset_id text;
alter table public.leads add column if not exists meta_ad_id text;
alter table public.leads add column if not exists meta_creative_id text;
alter table public.leads add column if not exists utm_source text;
alter table public.leads add column if not exists utm_medium text;
alter table public.leads add column if not exists utm_campaign text;
alter table public.leads add column if not exists utm_content text;
create index if not exists leads_meta_ad_id_idx on public.leads (meta_ad_id);
create index if not exists leads_meta_campaign_id_idx on public.leads (meta_campaign_id);

-- ============================================================
--  Views للقراءة السريعة في اللوحة
-- ============================================================

create or replace view public.vw_meta_ad_performance as
select
  a.id as ad_id, a.platform_ad_id, a.ad_name, a.specialty, a.content_angle, a.hook_type,
  a.creative_type, a.cta_type, a.objective, a.status, a.start_date, a.end_date, a.creative_group_id,
  ads_.id as adset_id, ads_.platform_adset_id, ads_.adset_name,
  c.id as campaign_id, c.platform_campaign_id, c.campaign_name, c.account_id, c.account_name,
  cr.id as creative_id, cr.platform_creative_id, cr.title as creative_title, cr.body as creative_body,
  cr.preview_url, cr.format as creative_format,
  p.spend, p.reach, p.impressions, p.frequency, p.clicks, p.link_clicks, p.ctr, p.cpc, p.cpm,
  p.post_engagements, p.reactions, p.comments, p.shares, p.video_views, p.thruplay,
  p.msg_conv, p.cost_per_msg_conv, p.leads, p.cost_per_lead, p.calls, p.landing_page_views,
  p.cost_per_result, p.results, p.confidence, p.notes
from public.meta_ads a
left join public.meta_adsets ads_ on ads_.id = a.adset_id
left join public.meta_campaigns c on c.id = a.campaign_id
left join public.meta_creatives cr on cr.id = a.creative_id
left join public.meta_ad_performance_lifetime p on p.ad_id = a.id;

create or replace view public.vw_meta_specialty_performance as
select
  a.specialty, a.objective,
  count(distinct a.id) as ads,
  sum(p.spend) as spend,
  sum(p.reach) as reach,
  sum(p.impressions) as impressions,
  sum(p.clicks) as clicks,
  sum(p.msg_conv) as msg_conv,
  sum(p.leads) as leads,
  case when sum(p.msg_conv) > 0 then round((sum(p.spend) / sum(p.msg_conv))::numeric, 2) else null end as weighted_cost_per_msg_conv,
  case when sum(p.leads) > 0 then round((sum(p.spend) / sum(p.leads))::numeric, 2) else null end as weighted_cost_per_lead,
  case when sum(p.impressions) > 0 then round((sum(p.clicks)::numeric / sum(p.impressions) * 100), 2) else null end as ctr_pct,
  case when sum(p.clicks) > 0 then round((sum(p.spend) / sum(p.clicks))::numeric, 2) else null end as cpc,
  case when sum(p.impressions) > 0 then round((sum(p.spend) / sum(p.impressions) * 1000)::numeric, 2) else null end as cpm
from public.meta_ads a
left join public.meta_ad_performance_lifetime p on p.ad_id = a.id
group by a.specialty, a.objective;

create or replace view public.vw_meta_creative_performance as
select
  a.creative_group_id,
  max(a.specialty) as specialty,
  max(a.hook_type) as hook_type,
  max(a.content_angle) as content_angle,
  max(a.creative_type) as creative_type,
  count(distinct a.id) as runs,
  sum(p.spend) as spend,
  sum(p.results) as results,
  sum(p.msg_conv) as msg_conv,
  sum(p.leads) as leads,
  case when sum(p.results) > 0 then round((sum(p.spend) / sum(p.results))::numeric, 2) else null end as weighted_cost_per_result,
  case when sum(p.leads) > 0 then round((sum(p.spend) / sum(p.leads))::numeric, 2) else null end as weighted_cost_per_lead
from public.meta_ads a
left join public.meta_ad_performance_lifetime p on p.ad_id = a.id
where a.creative_group_id is not null
group by a.creative_group_id;

create or replace view public.vw_lead_meta_attribution as
select
  l.id as lead_id, l.customer_name, l.phone_normalized, l.source, l.current_status, l.received_at,
  l.meta_ad_id, l.meta_campaign_id, l.utm_source, l.utm_medium, l.utm_campaign, l.utm_content,
  a.id as matched_meta_ad_id, a.ad_name as matched_ad_name, a.specialty as matched_specialty,
  c.campaign_name as matched_campaign_name
from public.leads l
left join public.meta_ads a on a.platform_ad_id = l.meta_ad_id
left join public.meta_campaigns c on c.id = a.campaign_id;

-- ============================================================
--  ٣٦) content_meta_links — ربط اختياري بين المحتوى وإعلانات Meta
--  إضافي بالكامل: مفيش أي تعديل على content_items/comments/activity_log
--  ولا على جداول meta_* الحالية. الربط يدوي دايمًا (مفيش auto-match).
-- ============================================================

create table if not exists public.content_meta_links (
  id                uuid primary key default gen_random_uuid(),
  content_id        uuid not null references public.content_items(id) on delete cascade,
  meta_ad_id        uuid references public.meta_ads(id) on delete cascade,
  creative_group_id text,
  linked_by         uuid references public.admins(id) on delete set null,
  confidence        text not null default 'manual_confirmed',
  notes             text,
  linked_at         timestamptz not null default now(),
  constraint content_meta_links_target_chk check (meta_ad_id is not null or creative_group_id is not null)
);

-- منع تكرار نفس رابط المحتوى↔الإعلان، ونفس رابط المحتوى↔مجموعة الكرييتف
create unique index if not exists content_meta_links_content_ad_uniq
  on public.content_meta_links (content_id, meta_ad_id) where meta_ad_id is not null;
create unique index if not exists content_meta_links_content_group_uniq
  on public.content_meta_links (content_id, creative_group_id) where meta_ad_id is null and creative_group_id is not null;

create index if not exists content_meta_links_content_id_idx on public.content_meta_links (content_id);
create index if not exists content_meta_links_meta_ad_id_idx on public.content_meta_links (meta_ad_id);
create index if not exists content_meta_links_group_id_idx on public.content_meta_links (creative_group_id);

alter table public.content_meta_links enable row level security;

-- القراءة: نفس نمط content_items — أي أدمن نشط
drop policy if exists "active admins read content_meta_links" on public.content_meta_links;
create policy "active admins read content_meta_links"
  on public.content_meta_links for select to authenticated
  using (public.my_admin_id() is not null);

-- الكتابة (ربط/فك ربط): نفس أصحاب صلاحية إدارة المحتوى الحاليين
-- (page_manager بيدير الإنتاج، approver بيراجع، أو can_manage_all_content
-- زي باقي سياسات content_items) — مفيش صلاحية أوسع من موديول إنتاج المحتوى الحالي
drop policy if exists "content managers write content_meta_links" on public.content_meta_links;
create policy "content managers write content_meta_links"
  on public.content_meta_links for all to authenticated
  using (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content())
  with check (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content());

-- ============================================================
--  View: أداء الإعلانات المرتبطة بالمحتوى — security_invoker عشان تحترم
--  RLS بتاعة المستخدم الفعلي اللي بيستعلم، مش صاحب الـview
-- ============================================================
create or replace view public.vw_content_meta_performance
with (security_invoker = true) as
select
  ci.id as content_id, ci.title as content_title, ci.brand as content_brand, ci.specialty as content_specialty,
  a.id as meta_ad_id, a.platform_ad_id, a.ad_name,
  a.campaign_id, c.campaign_name,
  coalesce(cml.creative_group_id, a.creative_group_id) as creative_group_id,
  a.specialty as meta_specialty, a.hook_type, a.content_angle, a.creative_type, a.objective, a.status,
  p.spend, p.reach, p.impressions, p.clicks, p.ctr, p.cpc, p.cpm, p.msg_conv, p.cost_per_msg_conv,
  p.leads, p.cost_per_lead, p.results,
  cml.id as link_id, cml.linked_at, cml.linked_by, cml.confidence, cml.notes
from public.content_meta_links cml
join public.content_items ci on ci.id = cml.content_id
left join public.meta_ads a
  on a.id = cml.meta_ad_id
  or (cml.meta_ad_id is null and cml.creative_group_id is not null and a.creative_group_id = cml.creative_group_id)
left join public.meta_campaigns c on c.id = a.campaign_id
left join public.meta_ad_performance_lifetime p on p.ad_id = a.id;

-- ============================================================
--  ٣٧) Content Intelligence: mapping تخصصات متحكَّم فيه + أنماط أداء
--  تاريخية من Meta Ads — إضافي بالكامل. مفيش تعديل على content_items/
--  meta_*/content_meta_links الموجودين. الهدف: مصدر بيانات لبانل
--  "ذكاء المحتوى" الاستشاري وقت إنشاء محتوى جديد، مش تغيير في سلوك
--  الإنشاء الحالي.
-- ============================================================

-- (أ) mapping مُتحكَّم فيه بين specialty الكود الداخلي لـcontent_items
-- ومفردات meta_ads.specialty النصية — مفيش fuzzy matching، إدخال يدوي
-- بس للحالات الواضحة بدون لبس (راجع CLAUDE.md لتفسير كل قرار).
create table if not exists public.content_meta_specialty_map (
  content_specialty_key text primary key,
  meta_specialty_label   text not null,
  active                 boolean not null default true,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);

alter table public.content_meta_specialty_map enable row level security;

drop policy if exists "active admins read specialty map" on public.content_meta_specialty_map;
create policy "active admins read specialty map"
  on public.content_meta_specialty_map for select to authenticated
  using (public.my_admin_id() is not null);

drop policy if exists "content managers write specialty map" on public.content_meta_specialty_map;
create policy "content managers write specialty map"
  on public.content_meta_specialty_map for all to authenticated
  using (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content())
  with check (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content());

-- تعبئة أولية — مطابقات واضحة بدون لبس فقط (مقارنة بين مفاتيح
-- SPECIALTIES في workflow.js ومفردات meta_ads.specialty الفعلية).
-- تخصصات content_items اللي مالهاش نظير واضح في Meta (orthopedics,
-- surgery, ent, psychiatry, pediatrics, oncology, cardiology, vascular,
-- radiology, nursing_services, internal_services, internal) اتسابت
-- عمدًا من غير mapping — أفضل من تخمين غلط.
insert into public.content_meta_specialty_map (content_specialty_key, meta_specialty_label) values
  ('neurology',       'Neurology'),
  ('dermatology',     'Dermatology & Cosmetics'),
  ('cosmetic_laser',  'Dermatology & Cosmetics'),
  ('obgyn',           'OBGYN / Women''s Health'),
  ('dental',          'Dental'),
  ('physio_nutrition','Physiotherapy & Rehabilitation'),
  ('lab',             'Laboratory'),
  ('emergency',       'Emergency / General Medicine')
on conflict (content_specialty_key) do nothing;

-- (ب) أنماط أداء تاريخية من Meta Ads — مجمّعة حسب specialty+objective+
-- hook_type+content_angle+creative_type+cta_type، عشان الـobjectives
-- المختلفة (رسائل مقابل ليدز مقابل وعي) ميتخلطوش في نفس الصف. مصدرها
-- meta_ads + meta_ad_performance_lifetime بس (زي ما طلب المستخدم).
create or replace view public.vw_content_intelligence_patterns
with (security_invoker = true) as
select
  a.specialty, a.objective, a.hook_type, a.content_angle, a.creative_type, a.cta_type,
  count(distinct a.id)                       as ads_count,
  sum(coalesce(p.spend, 0))                  as total_spend,
  sum(coalesce(p.impressions, 0))            as total_impressions,
  sum(coalesce(p.clicks, 0))                 as total_clicks,
  sum(coalesce(p.msg_conv, 0))               as total_messages,
  sum(coalesce(p.leads, 0))                  as total_leads,
  -- تكاليف موزونة من الإجمالي (مش متوسط بسيط) — nullif يمنع القسمة على صفر
  round(sum(coalesce(p.spend,0)) / nullif(sum(coalesce(p.msg_conv,0)), 0), 2)  as weighted_cost_per_message,
  round(sum(coalesce(p.spend,0)) / nullif(sum(coalesce(p.leads,0)), 0), 2)    as weighted_cost_per_lead,
  round(sum(coalesce(p.clicks,0))::numeric * 100 / nullif(sum(coalesce(p.impressions,0)), 0), 2) as weighted_ctr,
  round(sum(coalesce(p.spend,0)) / nullif(sum(coalesce(p.clicks,0)), 0), 2)   as weighted_cpc,
  round(sum(coalesce(p.spend,0)) * 1000 / nullif(sum(coalesce(p.impressions,0)), 0), 2) as weighted_cpm,
  min(a.start_date) as first_run_date,
  max(a.start_date) as last_run_date,
  -- عتبات ثقة صريحة ومحافظة (موثّقة هنا عشان أي تعديل مستقبلي يبقى واعي):
  --   HIGH:   ≥5 إعلانات منفصلة و(≥2000 جنيه إنفاق أو ≥20 نتيجة رسائل/ليدز)
  --   MEDIUM: ≥2 إعلان و(≥300 جنيه إنفاق أو ≥5 نتائج) — مش HIGH
  --   LOW:    أي حاجة أقل من كده — عينة صغيرة جدًا يُعتمد عليها كتجربة بس
  case
    when count(distinct a.id) >= 5
      and (sum(coalesce(p.spend,0)) >= 2000 or sum(coalesce(p.msg_conv,0)) + sum(coalesce(p.leads,0)) >= 20)
      then 'high'
    when count(distinct a.id) >= 2
      and (sum(coalesce(p.spend,0)) >= 300 or sum(coalesce(p.msg_conv,0)) + sum(coalesce(p.leads,0)) >= 5)
      then 'medium'
    else 'low'
  end as confidence
from public.meta_ads a
left join public.meta_ad_performance_lifetime p on p.ad_id = a.id
where a.specialty is not null and a.specialty <> 'UNKNOWN'
group by a.specialty, a.objective, a.hook_type, a.content_angle, a.creative_type, a.cta_type;

-- (ج) رابط وكيل إنشاء المحتوى الخارجي (Custom GPT) — يتبع نمط الإعداد
-- العام الموجود بالفعل في app_settings (صف واحد id=1)، مش جدول
-- key/value منفصل، لأن app_settings أصلاً بنفس النمط ده (أعمدة ثابتة
-- قابلة للتعديل من لوحة الأدمن).
alter table public.app_settings add column if not exists content_agent_gpt_url text;
update public.app_settings
  set content_agent_gpt_url = 'https://chatgpt.com/g/g-6a7e56daf7f08191b02d1164cd120136-mnshy-mhtw-ydt-swnw'
  where id = 1 and (content_agent_gpt_url is null or content_agent_gpt_url = '');

-- ============================================================
--  ٣٨) Media Buyer Control Center — طبقة تحكم واعتماد بشري (Phase 1)
--  اللوحة/Supabase هنا هي control plane وconsumer للبيانات بس. مشروع
--  Meta/Claude منفصل هيبقى لاحقًا execution/data-producer agent. الباتش
--  دي إضافية بالكامل — مفيش أي لمس لـmeta_*/ad_campaigns/leads/
--  content_meta_links الحاليين، ومفيش أي اتصال بـMeta API ولا تخزين
--  أي secret (Meta access token/Supabase service role) في الجداول دي.
-- ============================================================

create table if not exists public.media_buyer_plans (
  id                   uuid primary key default gen_random_uuid(),
  title                text not null,
  brand                text,
  specialty            text,
  objective            text not null,
  content_item_id      uuid references public.content_items(id) on delete set null,
  creative_group_id    text,
  daily_budget         numeric,
  total_budget         numeric,
  currency             text not null default 'EGP',
  start_date           date,
  end_date             date,
  targeting_summary    text,
  strategy_summary     text,
  rationale            text,
  agent_confidence     text,
  status               text not null default 'draft',
  proposed_by          text not null default 'claude_media_buyer',
  created_by           uuid references public.admins(id) on delete set null,
  approved_by          uuid references public.admins(id) on delete set null,
  approved_at          timestamptz,
  rejected_by          uuid references public.admins(id) on delete set null,
  rejected_at          timestamptz,
  rejection_reason     text,
  platform_campaign_id text,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  constraint media_buyer_plans_status_chk check (status in (
    'draft','pending_approval','approved','rejected','executing','live',
    'paused','completed','failed'
  ))
);

create index if not exists media_buyer_plans_status_idx on public.media_buyer_plans (status);
create index if not exists media_buyer_plans_content_item_idx on public.media_buyer_plans (content_item_id);
create index if not exists media_buyer_plans_creative_group_idx on public.media_buyer_plans (creative_group_id);

create table if not exists public.media_buyer_actions (
  id                 uuid primary key default gen_random_uuid(),
  plan_id            uuid references public.media_buyer_plans(id) on delete cascade,
  action_type        text not null,
  target_type        text,
  target_platform_id text,
  proposed_payload   jsonb,
  reason             text,
  metrics_snapshot   jsonb,
  status             text not null default 'proposed',
  proposed_by        text not null default 'claude_media_buyer',
  approved_by        uuid references public.admins(id) on delete set null,
  approved_at        timestamptz,
  executed_at        timestamptz,
  execution_result   jsonb,
  error_message      text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  constraint media_buyer_actions_action_type_chk check (action_type in (
    'create_campaign','create_adset','create_ad',
    'increase_budget','decrease_budget',
    'pause_campaign','pause_adset','pause_ad',
    'resume_campaign','resume_adset','resume_ad'
  )),
  constraint media_buyer_actions_target_type_chk check (target_type is null or target_type in ('campaign','adset','ad')),
  constraint media_buyer_actions_status_chk check (status in (
    'proposed','approved','rejected','executing','executed','failed','cancelled'
  ))
);

create index if not exists media_buyer_actions_plan_idx on public.media_buyer_actions (plan_id);
create index if not exists media_buyer_actions_status_idx on public.media_buyer_actions (status);

-- RLS: القراءة لأي أدمن نشط (نفس نمط meta_*/content_items) — الاعتماد/الرفض
-- (فعليًا أي كتابة على الجدولين دول في V1) مقصور على general_manager/
-- super_admin بس — مفيش تنفيذ فعلي على Meta هنا خالص، القرار البشري هو
-- بوابة الاعتماد الوحيدة.
alter table public.media_buyer_plans enable row level security;
alter table public.media_buyer_actions enable row level security;

drop policy if exists "active admins read media_buyer_plans" on public.media_buyer_plans;
create policy "active admins read media_buyer_plans" on public.media_buyer_plans
  for select to authenticated using (public.my_admin_id() is not null);

-- (تصحيح أمني) "managers write ..." القديمة كانت FOR ALL — بتسمح بالـDELETE
-- ضمنيًا، وده يتعارض مع مطلب إن سجل الاعتماد يفضل auditable من غير حذف من
-- الداشبورد. اتقسمت لسياستين صريحتين (INSERT/UPDATE) من غير أي سياسة DELETE
-- خالص — الحذف مش متاح لمستخدم الداشبورد نهائيًا على الجدولين دول، لا
-- general_manager ولا super_admin. الـexecution backend المستقبلي هيستخدم
-- service_role (بيتخطى RLS بالكامل) لو احتاج يحدّث نتيجة التنفيذ.
drop policy if exists "managers write media_buyer_plans" on public.media_buyer_plans;
drop policy if exists "managers insert media_buyer_plans" on public.media_buyer_plans;
create policy "managers insert media_buyer_plans" on public.media_buyer_plans
  for insert to authenticated
  with check (public.has_role('general_manager') or public.has_role('super_admin'));
drop policy if exists "managers update media_buyer_plans" on public.media_buyer_plans;
create policy "managers update media_buyer_plans" on public.media_buyer_plans
  for update to authenticated
  using (public.has_role('general_manager') or public.has_role('super_admin'))
  with check (public.has_role('general_manager') or public.has_role('super_admin'));

drop policy if exists "active admins read media_buyer_actions" on public.media_buyer_actions;
create policy "active admins read media_buyer_actions" on public.media_buyer_actions
  for select to authenticated using (public.my_admin_id() is not null);

drop policy if exists "managers write media_buyer_actions" on public.media_buyer_actions;
drop policy if exists "managers insert media_buyer_actions" on public.media_buyer_actions;
create policy "managers insert media_buyer_actions" on public.media_buyer_actions
  for insert to authenticated
  with check (public.has_role('general_manager') or public.has_role('super_admin'));
drop policy if exists "managers update media_buyer_actions" on public.media_buyer_actions;
create policy "managers update media_buyer_actions" on public.media_buyer_actions
  for update to authenticated
  using (public.has_role('general_manager') or public.has_role('super_admin'))
  with check (public.has_role('general_manager') or public.has_role('super_admin'));

-- ⚠️ عقد التنفيذ المستقبلي (Future Execution Contract) — توثيق بس، مفيش
-- worker بيتنفّذ هنا خالص:
-- الـexecution backend المستقبلي (خارج هذا المشروع) المفروض بس:
--   1) يقرا الصفوف اللي status='approved' في media_buyer_actions
--      (أو media_buyer_plans لإنشاء حملة جديدة كاملة)
--   2) بعد التنفيذ الفعلي على Meta Marketing API، يحدّث بمفتاح service_role:
--        status ('executing'→'executed' أو 'failed')
--        execution_result (jsonb — رد Meta الخام أو ملخصه)
--        platform_campaign_id/platform_adset_id/platform_ad_id (على media_buyer_plans/الجدول المناسب)
--        error_message (لو فشل)
--        executed_at
--   مفيش أي CREATE/BUDGET CHANGE/PAUSE/RESUME يتنفذ من غير status='approved'
--   أولًا. DELETE **معطّل تمامًا** في V1 — مفيش action_type اسمه delete
--   أصلاً في الـcheck constraint فوق. مفتاح Meta وmفتاح service_role
--   Supabase بيتخزنوا server-side بس (Edge Function secret) — الداشبورد/
--   العميل (frontend) ميحملش أي منهم أبدًا، زي نفس نمط Google Service
--   Account المستخدم فعلاً في موديولي أرشيف المرضى/الليدز.

-- ============================================================
--  ٣٩) Media Buyer — idempotency (external_request_id) + توصيات غير-تنفيذية
--  (recommendation_type) — دعم Edge Function جديدة media-buyer-propose
--  (machine-to-machine، توكن منفصل، بدون أي اتصال بـMeta API خالص).
-- ============================================================

-- (أ) idempotency: نفس external_request_id من الوكيل الخارجي ميعملش صف
-- تاني لو اتكرر الطلب (retry) — فهرس unique جزئي (مش عمود NOT NULL، عشان
-- أي صف قديم أو مُدخل يدويًا من غيره يفضل شغال عادي).
alter table public.media_buyer_plans add column if not exists external_request_id text;
alter table public.media_buyer_actions add column if not exists external_request_id text;

create unique index if not exists media_buyer_plans_external_request_id_uniq
  on public.media_buyer_plans (external_request_id) where external_request_id is not null;
create unique index if not exists media_buyer_actions_external_request_id_uniq
  on public.media_buyer_actions (external_request_id) where external_request_id is not null;

-- (ب) recommendation_type: HOLD/RETEST توصيات استشارية بس (مفيش Meta mutation
-- تقابلها) — مش منطقي نمثّلها بـaction_type تنفيذي وهمي (زي pause_ad لتوصية
-- HOLD). القرار المعماري (بعد تقييم الأثر): action_type اتغيّر لـnullable —
-- ده تغيير آمن ومتوافق للخلف لأن check constraint بتاعه (`action_type in
-- (...)`) أصلاً بيسيب أي قيمة NULL تعدي من غير ما تتفحص (سلوك NULL القياسي
-- في check constraints)، وكل الصفوف الحالية عندها action_type مليان أصلاً
-- فمالهاش أي تأثير عليهم. recommendation_type عمود استشاري منفصل تمامًا —
-- ممكن يتواجد مع action_type (لتوصية قابلة للتنفيذ زي SCALE/PAUSE) أو
-- لوحده بس (لتوصية غير تنفيذية زي HOLD/RETEST، وقتها action_type بيفضل
-- NULL). قيد جديد بيضمن إن الصف عنده على الأقل واحد من الاتنين — مفيش صف
-- "فاضي" تمامًا.
alter table public.media_buyer_actions alter column action_type drop not null;
alter table public.media_buyer_actions add column if not exists recommendation_type text;

do $$ begin
  alter table public.media_buyer_actions
    add constraint media_buyer_actions_recommendation_type_chk
    check (recommendation_type is null or recommendation_type in ('scale','hold','retest','pause','create'));
exception when duplicate_object then null; end $$;

do $$ begin
  alter table public.media_buyer_actions
    add constraint media_buyer_actions_type_presence_chk
    check (action_type is not null or recommendation_type is not null);
exception when duplicate_object then null; end $$;

-- ============================================================
--  ٤٠) Media Buyer — Zero-Secret Meta Agent Pairing (Ed25519)
--  الهدف: الوكيل الخارجي (Claude Media Buyer على مشروع Meta منفصل) يوقّع كل
--  طلب بمفتاحه الخاص (يفضل عنده هو بس، مخزّن في macOS Keychain عنده) —
--  Supabase بتخزّن بس المفتاح العام. مفيش أي سر مشترك طويل العمر لازم
--  ينتقل بين البيئتين. التوكن القديم (MEDIA_BUYER_AGENT_TOKEN) فاضل شغال
--  مؤقتًا كـfallback بس (راجع media-buyer-propose) لحد ما التوقيع يتثبت في
--  الإنتاج.
-- ============================================================

-- الوكلاء المُسجَّلين (كل واحد له مفتاح عام Ed25519 بس — أبدًا أي مفتاح خاص)
create table if not exists public.media_buyer_agents (
  id uuid primary key default gen_random_uuid(),
  key_id text unique not null,
  name text,
  public_key text not null,
  status text not null default 'active',
  paired_at timestamptz not null default now(),
  last_seen_at timestamptz,
  revoked_at timestamptz
);

do $$ begin
  alter table public.media_buyer_agents
    add constraint media_buyer_agents_status_chk
    check (status in ('active', 'revoked'));
exception when duplicate_object then null; end $$;

-- أكواد الربط لمرة واحدة — النص الصريح للكود ما بيتخزنش خالص، هاش SHA-256
-- بس (نفس فلسفة national_id_hash في patients — القيمة الخام أبدًا في القاعدة)
create table if not exists public.media_buyer_pairing_codes (
  id uuid primary key default gen_random_uuid(),
  code_hash text not null,
  expires_at timestamptz not null,
  used_at timestamptz,
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now()
);

create index if not exists media_buyer_pairing_codes_hash_idx
  on public.media_buyer_pairing_codes (code_hash);

alter table public.media_buyer_agents enable row level security;
alter table public.media_buyer_pairing_codes enable row level security;

-- قراءة بس للمديرين (نفس دائرة اعتماد Media Buyer الموجودة أصلاً) — الكتابة
-- (تسجيل وكيل جديد / إنشاء كود ربط / تعليم كود كمُستخدم) بتحصل حصريًا عن
-- طريق Edge Functions بمفتاح service_role (بيتخطى RLS بالكامل)، فمفيش أي
-- policy للـinsert/update/delete هنا عمدًا — حتى المدير العام نفسه من
-- جلسته العادية مايقدرش يعدّل الجدولين دول مباشرة.
drop policy if exists "managers read media_buyer_agents" on public.media_buyer_agents;
create policy "managers read media_buyer_agents" on public.media_buyer_agents
  for select using (public.can_manage_all_content());

drop policy if exists "managers read pairing_codes" on public.media_buyer_pairing_codes;
create policy "managers read pairing_codes" on public.media_buyer_pairing_codes
  for select using (public.can_manage_all_content());

-- ==================================================================
-- ٤١) Media Buyer Worker Health + Escalations (Phase 3D — observability
-- بس، مفيش أي Meta write/execution هنا خالص). سجل تشغيل الـWorker المحلي
-- على الـMac (كل ٣ ساعات عن طريق launchd) + طابور تصعيدات تحتاج مراجعة
-- بشرية/Claude. الكتابة حصريًا عن طريق Edge Function بمفتاح service_role
-- (زي media_buyer_agents/pairing_codes بالظبط) — مفيش أي policy insert
-- للـauthenticated على الجدولين دول عمدًا.
-- ==================================================================

create table if not exists public.media_buyer_worker_runs (
  id uuid primary key default gen_random_uuid(),
  external_request_id text null,
  worker_id text not null default 'swnw_local_worker',
  started_at timestamptz not null,
  finished_at timestamptz null,
  dry_run boolean not null default false,
  status text not null check (status in ('success', 'partial', 'failed')),
  campaigns_checked integer null,
  adsets_checked integer null,
  ads_checked integer null,
  insight_rows integer null,
  recommendations_created integer not null default 0,
  recommendations_skipped_duplicate integer not null default 0,
  escalations_created integer not null default 0,
  meta_account_id text null,
  error_code text null,
  error_message text null,
  created_at timestamptz not null default now()
);
-- ملحوظة أمان مقصودة: ممنوع تخزين توكنات/تواقيع/مفاتيح خاصة/Authorization
-- headers في هذا الجدول أبدًا — الأعمدة دي كلها metadata تشغيلية بس.

create index if not exists idx_mb_worker_runs_started_at
  on public.media_buyer_worker_runs (started_at desc);
create index if not exists idx_mb_worker_runs_status
  on public.media_buyer_worker_runs (status);
create unique index if not exists uq_mb_worker_runs_external_request_id
  on public.media_buyer_worker_runs (external_request_id) where external_request_id is not null;

create table if not exists public.media_buyer_escalations (
  id uuid primary key default gen_random_uuid(),
  external_request_id text null,
  worker_id text not null default 'swnw_local_worker',
  target_type text null,
  target_platform_id text null,
  objective text null,
  kpi_candidate text null,
  reason text not null,
  metrics_snapshot jsonb null,
  historical_evidence jsonb null,
  status text not null default 'open' check (status in ('open', 'reviewing', 'resolved', 'dismissed')),
  resolution_notes text null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  resolved_by uuid null references public.admins(id) on delete set null,
  resolved_at timestamptz null
);

create index if not exists idx_mb_escalations_status
  on public.media_buyer_escalations (status);
create index if not exists idx_mb_escalations_created_at
  on public.media_buyer_escalations (created_at desc);
create unique index if not exists uq_mb_escalations_external_request_id
  on public.media_buyer_escalations (external_request_id) where external_request_id is not null;

alter table public.media_buyer_worker_runs enable row level security;
alter table public.media_buyer_escalations enable row level security;

-- قراءة بس لأي أدمن نشط (نفس دائرة قراءة media_buyer_plans/actions) —
-- الكتابة (insert) حصريًا عن طريق Edge Function بمفتاح service_role،
-- فمفيش أي policy insert للـauthenticated هنا عمدًا. مفيش أي policy
-- DELETE خالص على الجدولين (سجل تدقيق، زي باقي جداول Media Buyer).
drop policy if exists "active admins read worker_runs" on public.media_buyer_worker_runs;
create policy "active admins read worker_runs" on public.media_buyer_worker_runs
  for select to authenticated using (public.my_admin_id() is not null);

drop policy if exists "active admins read escalations" on public.media_buyer_escalations;
create policy "active admins read escalations" on public.media_buyer_escalations
  for select to authenticated using (public.my_admin_id() is not null);

-- تحديث حالة التصعيد (reviewing/resolved/dismissed) مقصور على المدير
-- العام/السوبر أدمن بس — نفس دائرة "managers update media_buyer_plans".
drop policy if exists "managers update escalations" on public.media_buyer_escalations;
create policy "managers update escalations" on public.media_buyer_escalations
  for update to authenticated
  using (public.has_role('general_manager') or public.has_role('super_admin'))
  with check (public.has_role('general_manager') or public.has_role('super_admin'));

-- ==========================================================================
-- قسم ٤٢ (٢٠٢٦-٠٩-٠٦): نشر لأكتر من منصة + صلاحيات "طبيب سونو" لإضافة
-- زيارة/روشتة (من غير تعديل بيانات أساسية ولا حذف زيارة)
-- ==========================================================================

-- (أ) نشر المادة الواحدة على أكتر من منصة مرة واحدة — عمود جديد إضافي
-- (jsonb array من نفس قيم CHECK الأصلية)، العمود القديم publish_platform
-- فاضل زي ما هو (بيتخزّن فيه أول منصة مختارة، للتوافق مع أي كود/تقرير قديم
-- بيعتمد عليه) — مفيش أي حذف/تعديل على القيد القديم.
alter table public.content_items add column if not exists publish_platforms jsonb;

-- (ب) "طبيب سونو" (is_assigned_doctor_for_patient) بيقدر يضيف زيارة جديدة/
-- يعدّل زيارة موجودة، ويضيف روشتة جديدة — لكن من غير حذف زيارة، ومن غير أي
-- لمس لبيانات المريض الأساسية (الاسم/الهاتف) ولا لملف المريض الطبي نفسه —
-- ده كله فاضل مقصور على has_archive_access()/can_manage_all_content() بس.
drop policy if exists "visits write" on public.patient_visits;
create policy "visits write" on public.patient_visits
  for insert with check (
    public.has_archive_access() or public.can_manage_all_content()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "visits update" on public.patient_visits;
create policy "visits update" on public.patient_visits
  for update using (
    public.has_archive_access() or public.can_manage_all_content()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
-- "visits delete" فاضلة زي ما هي (has_archive_access()/can_manage_all_content()
-- بس) — الطبيب ميقدرش يحذف زيارة سابقة عمدًا، زي ما طلب المستخدم بالظبط.

drop policy if exists "prescriptions write" on public.patient_prescriptions;
create policy "prescriptions write" on public.patient_prescriptions
  for insert with check (
    public.has_archive_access() or public.can_manage_all_content()
    or public.is_assigned_doctor_for_patient(patient_id)
  );

drop policy if exists "prescriptions update" on public.patient_prescriptions;
create policy "prescriptions update" on public.patient_prescriptions
  for update using (
    public.has_archive_access() or public.can_manage_all_content()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
-- "prescriptions delete" فاضلة زي ما هي — الطبيب ميقدرش يحذف روشتة.

-- (2026-12-04) الطبيب المحال يكتب روشتة / طلب تحاليل / طلب أشعة لمرضاه هو بس — سياسات إضافية بس
-- (نفس migrations/20261204235000_doctor_requests_own_patients.sql). مفيش حذف ولا رفع ولا قراءة للأرشيف كله.
do $$
declare t text;
begin
  foreach t in array array['patient_prescriptions', 'patient_lab_requests', 'patient_radiology_requests'] loop
    execute format('drop policy if exists %I on public.%I', 'assigned doctor insert', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.is_assigned_doctor_for_patient(patient_id))',
      'assigned doctor insert', t);
    execute format('drop policy if exists %I on public.%I', 'assigned doctor update', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.is_assigned_doctor_for_patient(patient_id)) with check (public.is_assigned_doctor_for_patient(patient_id))',
      'assigned doctor update', t);
  end loop;
end $$;

-- ==========================================================================
-- قسم ٤٣ (٢٠٢٦-٠٩-٠٦): Meta Auto Publisher — نشر تلقائي حقيقي لفيسبوك/انستجرام
-- (Facebook Page + Instagram Business — صورة واحدة بس في أول إصدار)
-- ==========================================================================
-- المعمارية: Postgres (pg_cron) → Edge Function (meta-publish-process) →
-- Meta Graph API. الماك مش لازم يفضل شغّال (بعكس Media Buyer Worker) —
-- كله سيرفر-سايد على Supabase. التوكنات أبدًا مش بتتخزن في أي جدول بيوصله
-- الفرونت إند — Edge Function Secrets بس (زي GOOGLE_SERVICE_ACCOUNT_KEY).

-- ---------- (١) bypass لـ guard_content_transition() لما الكاتب service_role ----------
-- Edge Function الجديدة بتحدّث content_items.stage → 'published' بمفتاح
-- service_role (بيتخطى RLS بالكامل، لكن الـtrigger ده بيتنفذ لأي كاتب —
-- الـRLS مش هو اللي بيمنعه). service_role مفيش له auth.uid()، فـ
-- can_manage_all_content()/has_role() بيرجعوا false دايمًا له، وكانت هتفشل
-- بـ"انتقال مرحلة غير مسموح". السطر الجديد بس بيسمح صراحة لـauth.role()=
-- 'service_role' (نفس مستوى الثقة اللي service_role أصلاً بيتخطى بيه RLS
-- في كل جدول تاني بالمشروع) — باقي منطق الحارس **زي ما هو بالحرف من غير
-- أي تغيير**.
create or replace function public.guard_content_transition()
returns trigger language plpgsql security definer set search_path = public as $$
declare me uuid; allowed boolean := false;
begin
  if auth.role() = 'service_role' then return new; end if;
  if public.can_manage_all_content() then return new; end if;
  me := public.my_admin_id();

  if public.has_role('page_manager') and old.created_by = me and (
    (old.stage = 'idea_selection' and new.stage = 'initial_approval')
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = 'needs_revision' and old.assigned_designer is null and new.stage = 'initial_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('designer') and (old.assigned_designer is null or old.assigned_designer = me) and (
    (old.stage = 'in_design' and new.stage = 'final_approval')
    or (old.stage = 'needs_revision' and old.assigned_designer is not null and new.stage = 'final_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('approver') and (
    (old.stage = 'initial_approval' and new.stage in ('in_design','needs_revision'))
    or (old.stage = 'final_approval' and new.stage in ('ready_to_publish','needs_revision'))
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if allowed then return new; end if;
  raise exception 'انتقال مرحلة غير مسموح لدورك الحالي';
end $$;

-- ---------- (٢) meta_brand_config — mapping بس، صفر أسرار ----------
-- لا access token هنا خالص — بس الـIDs العامة (Page ID / IG Business ID)
-- اللي Edge Function محتاجاها تعرف تنشر فين. التوكنات نفسها Edge Function
-- Secrets منفصلة (META_PAGE_TOKEN_SONO / META_PAGE_TOKEN_DR_DINA وهكذا).
create table if not exists public.meta_brand_config (
  brand                          text primary key check (brand in ('sono','dr_dina')),
  facebook_page_id               text,
  instagram_business_account_id  text,
  updated_at                     timestamptz not null default now()
);
drop trigger if exists trg_meta_brand_config_updated on public.meta_brand_config;
create trigger trg_meta_brand_config_updated before update on public.meta_brand_config
  for each row execute function public.touch_updated_at();

-- RLS: تفعيل بس، **مفيش أي policy خالص** — الجدول ده بيتقرا بس من Edge
-- Function بمفتاح service_role (بيتخطى RLS تلقائيًا)، مفيش داعي الفرونت
-- إند يعرف Page ID/IG ID أصلاً. التعبئة الأولية بتتم يدويًا من SQL Editor
-- (insert مباشر لصفين sono/dr_dina) — مش من أي شاشة في الداشبورد.
alter table public.meta_brand_config enable row level security;

-- ---------- (٣) meta_publish_jobs ----------
create table if not exists public.meta_publish_jobs (
  id                      uuid primary key default gen_random_uuid(),
  content_id              uuid not null references public.content_items(id),
  brand                   text not null check (brand in ('sono','dr_dina')),
  scheduled_at            timestamptz not null,
  publish_facebook        boolean not null default false,
  publish_instagram       boolean not null default false,
  status                  text not null default 'pending' check (status in
                            ('pending','processing','published','partial','failed','cancelled')),
  facebook_post_id        text,
  facebook_permalink      text,
  instagram_container_id  text,
  instagram_media_id      text,
  instagram_permalink     text,
  attempt_count           integer not null default 0,
  last_attempt_at         timestamptz,
  published_at            timestamptz,
  error_code              text,
  error_message           text,
  created_by              uuid references public.admins(id),
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now(),
  constraint meta_publish_jobs_at_least_one_platform check (publish_facebook or publish_instagram)
);

create index if not exists meta_publish_jobs_status_idx on public.meta_publish_jobs (status, scheduled_at);
create index if not exists meta_publish_jobs_content_idx on public.meta_publish_jobs (content_id);

-- Idempotency (بند ٣): مفيش أكتر من job واحد "شغّال" (pending/processing) لنفس
-- المادة في نفس اللحظة — النشر الفعلي بيغطي المنصتين في job واحد، فمفيش داعي
-- لـper-platform rows زي ما اقترح البرومبت، القيد ده كافي يمنع تكرار حقيقي.
create unique index if not exists meta_publish_jobs_one_active_per_content
  on public.meta_publish_jobs (content_id)
  where status in ('pending','processing');

drop trigger if exists trg_meta_publish_jobs_updated on public.meta_publish_jobs;
create trigger trg_meta_publish_jobs_updated before update on public.meta_publish_jobs
  for each row execute function public.touch_updated_at();

-- ---------- (٤) RLS meta_publish_jobs ----------
-- القراءة: نفس أدوار تاب "النشر" الحالي (page_manager/approver/
-- general_manager/super_admin) — roles.js → TAB_ACCESS.publish.
alter table public.meta_publish_jobs enable row level security;

drop policy if exists "publish roles read meta_publish_jobs" on public.meta_publish_jobs;
create policy "publish roles read meta_publish_jobs" on public.meta_publish_jobs
  for select to authenticated using (
    public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content()
  );

-- الإنشاء: نفس الأدوار بس — job جديد لازم يتولد pending دايمًا (الوكيل مش
-- بيقدر يفرض حالة تانية عن طريق الفرونت إند).
drop policy if exists "publish roles insert meta_publish_jobs" on public.meta_publish_jobs;
create policy "publish roles insert meta_publish_jobs" on public.meta_publish_jobs
  for insert to authenticated with check (
    (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content())
    and status = 'pending'
  );

-- الإلغاء: بس لـjob لسه pending (لسه ما اتشالتش بواسطة الـscheduler)، وبس
-- تحويلها لـcancelled — أي تحديث تاني (نتائج Meta/الحالات الأخرى) مقصور
-- على service_role (بيتخطى RLS بالكامل، زي نفس نمط media_buyer_* بالظبط).
drop policy if exists "publish roles cancel meta_publish_jobs" on public.meta_publish_jobs;
create policy "publish roles cancel meta_publish_jobs" on public.meta_publish_jobs
  for update to authenticated
  using (
    (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content())
    and status = 'pending'
  )
  with check (status = 'cancelled');
-- **مفيش أي policy DELETE خالص** — سجل محاولات النشر يفضل auditable للأبد.

-- ---------- (٥) claim atomically — بيتنادى من Edge Function بمفتاح service_role ----------
-- FOR UPDATE SKIP LOCKED يمنع نفس الـjob يتاخد مرتين لو الـscheduler اشتغل
-- مرتين متزامنين بالغلط (تداخل تشغيلتين). SECURITY DEFINER + search_path
-- ثابت (نفس نمط كل الدوال التانية في المشروع).
create or replace function public.claim_due_meta_publish_jobs(p_limit int default 5)
returns setof public.meta_publish_jobs
language plpgsql security definer set search_path = public as $$
begin
  return query
  update public.meta_publish_jobs j
  set status = 'processing', attempt_count = j.attempt_count + 1, last_attempt_at = now()
  where j.id in (
    select id from public.meta_publish_jobs
    where status = 'pending' and scheduled_at <= now()
    order by scheduled_at asc
    limit p_limit
    for update skip locked
  )
  returning j.*;
end $$;
revoke all on function public.claim_due_meta_publish_jobs(int) from public;
-- Edge Function بتنادي الدالة دي بمفتاح service_role (postgres role عندها
-- تلقائيًا EXECUTE على أي دالة SECURITY DEFINER في public) — مفيش grant
-- لـauthenticated عمدًا، عشان مستخدم الداشبورد العادي ميقدرش "يسرق"
-- الـjobs بنفسه عن طريق RPC مباشر.

-- ---------- (٦) pg_cron — كل دقيقة (بند ٧) ----------
-- ⚠️ لازم يتشغّل يدويًا في Supabase SQL Editor **بعد** ما الإكستنشنز تتفعّل
-- (Database → Extensions → pg_cron وpg_net)، ولازم تستبدل <PROJECT_REF> و
-- <CRON_SECRET> بقيمهم الحقيقيين بنفسك وقت التشغيل — الملف ده جزء من الريبو
-- العام، فمفيش أي سر حقيقي مكتوب هنا. <CRON_SECRET> **مش** مفتاح
-- service_role — قيمة عشوائية جديدة تولّدها بنفسك وتحطها في Edge Function
-- Secret اسمها META_PUBLISH_CRON_SECRET (نفس نمط MEDIA_BUYER_AGENT_TOKEN)،
-- عشان لو حد عرف رابط الدالة بالصدفة (verify_jwt=false ليها) مايقدرش يشغّلها.
-- القيمة دي هتتخزن في cron.job (مرئية بس لـpostgres superuser)، مش لأي
-- مستخدم دashboard — أخف بكتير من تسريب مفتاح service_role الكامل.
--
-- select cron.schedule(
--   'meta-publish-tick',
--   '* * * * *',
--   $cron$
--   select net.http_post(
--     url := 'https://<PROJECT_REF>.supabase.co/functions/v1/meta-publish-process',
--     headers := jsonb_build_object(
--       'X-Cron-Secret', '<CRON_SECRET>',
--       'Content-Type', 'application/json'
--     ),
--     body := '{}'::jsonb
--   );
--   $cron$
-- );


-- ============================================================
-- 44) AI Customer Agent Booking Sync — WhatsApp bookings → Dashboard
-- ============================================================
-- Read-only mirror inside SSMPD. The official booking backend remains the
-- source of truth; this table is for dashboard visibility/audit only.
create table if not exists public.customer_bookings (
  id                    uuid primary key default gen_random_uuid(),
  booking_request_id    text not null unique,
  booking_flow_id       text,
  official_booking_id   text,
  booking_reference     text,
  tenant_id             text not null default 'swnw',
  channel               text not null default 'whatsapp'
                        check (channel in ('whatsapp','messenger','instagram','facebook','other')),
  wa_id                 text,
  customer_name         text,
  phone                 text,
  specialty_id          text,
  specialty_name        text,
  doctor_id             text,
  doctor_name           text,
  appointment_date      date,
  appointment_time      text,
  price                 numeric(12,2),
  currency              text not null default 'EGP',
  status                text not null default 'confirmed'
                        check (status in ('confirmed','rescheduled','cancelled','arrived','completed','no_show')),
  confirmed_at          timestamptz,
  last_synced_at        timestamptz not null default now(),
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

create index if not exists customer_bookings_date_idx
  on public.customer_bookings (appointment_date, appointment_time);
create index if not exists customer_bookings_status_idx
  on public.customer_bookings (status);
create index if not exists customer_bookings_phone_idx
  on public.customer_bookings (phone);
create index if not exists customer_bookings_wa_id_idx
  on public.customer_bookings (wa_id);
create index if not exists customer_bookings_reference_idx
  on public.customer_bookings (booking_reference);

alter table public.customer_bookings enable row level security;

drop policy if exists "booking staff read customer bookings" on public.customer_bookings;
create policy "booking staff read customer bookings"
  on public.customer_bookings for select to authenticated
  using (public.can_access_leads());

-- Dashboard users are intentionally read-only here. Writes come only from the
-- server-side booking-sync-ingest Edge Function using service_role.
revoke insert, update, delete on public.customer_bookings from authenticated;
grant select on public.customer_bookings to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime' and schemaname='public' and tablename='customer_bookings'
  ) then
    alter publication supabase_realtime add table public.customer_bookings;
  end if;
end $$;


-- ============================================================
-- 45) Structured Content Production Fields — AI Agent → Video-ready content
-- ============================================================
-- يحافظ على body كالفكرة/الوصف العام، ويخزن عناصر التنفيذ والتحليل بشكل
-- منفصل عشان وكيل الفيديو وMeta analytics ما يضطروش يعيدوا parsing للنص.
-- الإضافة backward-compatible: كل الأعمدة nullable ومفيش أي تغيير في
-- stage/permissions الحالية.

alter table public.content_items add column if not exists advertising_objective text;
alter table public.content_items add column if not exists content_format text;
alter table public.content_items add column if not exists topic_service text;
alter table public.content_items add column if not exists hook_text text;
alter table public.content_items add column if not exists content_angle text;
alter table public.content_items add column if not exists script_text text;
alter table public.content_items add column if not exists caption_text text;
alter table public.content_items add column if not exists cta_type text;
alter table public.content_items add column if not exists cta_text text;
alter table public.content_items add column if not exists target_duration_min_seconds integer;
alter table public.content_items add column if not exists target_duration_max_seconds integer;
alter table public.content_items add column if not exists video_template text;
alter table public.content_items add column if not exists hypothesis_reason text;
alter table public.content_items add column if not exists agent_raw_output text;

alter table public.content_items drop constraint if exists content_items_advertising_objective_check;
alter table public.content_items add constraint content_items_advertising_objective_check
  check (
    advertising_objective is null or advertising_objective in (
      'messages','lead_generation','engagement','reach','sales','link_clicks','page_likes'
    )
  );

alter table public.content_items drop constraint if exists content_items_content_format_check;
alter table public.content_items add constraint content_items_content_format_check
  check (
    content_format is null or content_format in ('video','image_post','link_post')
  );

alter table public.content_items drop constraint if exists content_items_duration_min_check;
alter table public.content_items add constraint content_items_duration_min_check
  check (target_duration_min_seconds is null or target_duration_min_seconds >= 0);

alter table public.content_items drop constraint if exists content_items_duration_max_check;
alter table public.content_items add constraint content_items_duration_max_check
  check (
    target_duration_max_seconds is null
    or target_duration_max_seconds >= 0
    and (
      target_duration_min_seconds is null
      or target_duration_max_seconds >= target_duration_min_seconds
    )
  );

create index if not exists content_items_advertising_objective_idx
  on public.content_items (advertising_objective);
create index if not exists content_items_content_format_idx
  on public.content_items (content_format);

-- ============================================================
-- 46) Video Jobs — Content Draft → Mac Video Worker
-- ============================================================
-- كل Job يحتفظ Snapshot من بيانات المحتوى وقت إنشائه حتى يظل الـrender
-- ثابتًا لو تم تعديل المادة لاحقًا. عامل الفيديو على الماك سيكتب النتائج
-- لاحقًا باستخدام service_role؛ مستخدمو الداشبورد ينشئون الـJob فقط عبر RPC.

create table if not exists public.video_jobs (
  id                    uuid primary key default gen_random_uuid(),
  content_id            uuid not null references public.content_items(id) on delete cascade,
  created_by            uuid not null references public.admins(id),

  status                text not null default 'pending'
                        check (status in (
                          'pending','preparing','rendering','uploading',
                          'ready','failed','cancelled'
                        )),

  -- Snapshot من المادة وقت إنشاء الـJob
  title                 text not null,
  brand                 text,
  specialty             text,
  script_text           text not null,
  caption_text          text,
  cta_type              text,
  cta_text              text,
  duration_min_seconds  integer not null check (duration_min_seconds >= 0),
  duration_max_seconds  integer not null check (
                          duration_max_seconds >= duration_min_seconds
                        ),
  video_template        text not null
                        check (video_template in (
                          'medical_educational','doctor_talking','quick_tips'
                        )),

  -- حقول التنفيذ التي سيملؤها Video Worker لاحقًا
  scene_plan            jsonb not null default '[]'::jsonb,
  input_assets          jsonb not null default '[]'::jsonb,
  voiceover_url         text,
  subtitles_url         text,
  output_video_url      text,
  cover_url             text,
  worker_id             text,
  attempt_count         integer not null default 0 check (attempt_count >= 0),
  error_message         text,
  render_started_at     timestamptz,
  render_finished_at    timestamptz,

  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);

create index if not exists video_jobs_content_idx
  on public.video_jobs (content_id, created_at desc);
create index if not exists video_jobs_status_idx
  on public.video_jobs (status, created_at);

drop trigger if exists video_jobs_touch on public.video_jobs;
create trigger video_jobs_touch before update on public.video_jobs
  for each row execute function public.touch_updated_at();

alter table public.video_jobs enable row level security;

drop policy if exists "active admins read video jobs" on public.video_jobs;
create policy "active admins read video jobs"
  on public.video_jobs for select to authenticated
  using (public.my_admin_id() is not null);

-- لا توجد سياسة INSERT/UPDATE مباشرة للمستخدمين.
-- الإنشاء يتم عبر create_video_job() للتحقق من اكتمال الفيديو وملكية المادة.
grant select on public.video_jobs to authenticated;

create or replace function public.create_video_job(p_content_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  existing_job public.video_jobs%rowtype;
  created_job public.video_jobs%rowtype;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if r not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح بإنشاء Video Job لهذا الدور';
  end if;

  select * into item
  from public.content_items
  where id = p_content_id;

  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me then
    raise exception 'غير مسموح: هذه المادة ليست لك';
  end if;

  if item.content_format is distinct from 'video' then
    raise exception 'لا يمكن إنشاء Video Job لمادة ليست Video';
  end if;

  if nullif(btrim(item.script_text), '') is null then
    raise exception 'السكريبت مطلوب قبل إنشاء Video Job';
  end if;

  if item.target_duration_min_seconds is null
     or item.target_duration_max_seconds is null then
    raise exception 'مدة الفيديو المطلوبة غير مكتملة';
  end if;

  if nullif(btrim(item.video_template), '') is null then
    raise exception 'Video Template مطلوب قبل إنشاء Video Job';
  end if;

  -- Idempotent: لو فيه Job شغال بالفعل لنفس المادة رجّعه بدل التكرار.
  select * into existing_job
  from public.video_jobs
  where content_id = p_content_id
    and status in ('pending','preparing','rendering','uploading')
  order by created_at desc
  limit 1;

  if found then
    return to_jsonb(existing_job);
  end if;

  insert into public.video_jobs (
    content_id, created_by, status,
    title, brand, specialty,
    script_text, caption_text, cta_type, cta_text,
    duration_min_seconds, duration_max_seconds, video_template
  ) values (
    item.id, me, 'pending',
    item.title, item.brand, item.specialty,
    item.script_text, item.caption_text, item.cta_type, item.cta_text,
    item.target_duration_min_seconds, item.target_duration_max_seconds,
    item.video_template
  )
  returning * into created_job;

  return to_jsonb(created_job);
end;
$$;

revoke all on function public.create_video_job(uuid) from public;
grant execute on function public.create_video_job(uuid) to authenticated;

do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname='supabase_realtime'
      and schemaname='public'
      and tablename='video_jobs'
  ) then
    alter publication supabase_realtime add table public.video_jobs;
  end if;
end $$;

-- ============================================================
-- 47) Mac Video Worker — atomic claim + public marketing-video output bucket
-- ============================================================
-- العامل المحلي يستخدم service_role فقط. لا نمنح authenticated حق تنفيذ
-- claim_next_video_job ولا الكتابة المباشرة على video_jobs.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'video-outputs',
  'video-outputs',
  true,
  157286400,
  array['video/mp4']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create or replace function public.claim_next_video_job(p_worker_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  claimed public.video_jobs%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service_role required';
  end if;

  with next_job as (
    select id
    from public.video_jobs
    where status = 'pending'
    order by created_at asc
    for update skip locked
    limit 1
  )
  update public.video_jobs v
  set status = 'preparing',
      worker_id = nullif(btrim(p_worker_id), ''),
      attempt_count = v.attempt_count + 1,
      error_message = null,
      render_started_at = coalesce(v.render_started_at, now())
  from next_job
  where v.id = next_job.id
  returning v.* into claimed;

  if not found then
    return null;
  end if;

  return to_jsonb(claimed);
end;
$$;

revoke all on function public.claim_next_video_job(text) from public;
revoke all on function public.claim_next_video_job(text) from anon;
revoke all on function public.claim_next_video_job(text) from authenticated;
grant execute on function public.claim_next_video_job(text) to service_role;

-- ============================================================
-- قسم ٥٧: متابعة المريض — موعد بتوقيت، تأجيل ورسالة للمريض
-- ============================================================
alter table public.patient_visits
  add column if not exists follow_up_time time,
  add column if not exists follow_up_status text,
  add column if not exists follow_up_status_at timestamptz,
  add column if not exists follow_up_reschedule_reason text,
  add column if not exists follow_up_reschedule_note text,
  add column if not exists follow_up_patient_message text,
  add column if not exists follow_up_rescheduled_at timestamptz;

update public.patient_visits
set follow_up_status = 'pending'
where follow_up_date is not null and follow_up_status is null;

alter table public.patient_visits
  drop constraint if exists patient_visits_follow_up_status_check;

alter table public.patient_visits
  add constraint patient_visits_follow_up_status_check check (
    follow_up_status is null or follow_up_status in ('pending', 'rescheduled', 'attended', 'no_show')
  );

create index if not exists patient_visits_follow_up_status_idx
  on public.patient_visits (follow_up_status, follow_up_date, follow_up_time);

create or replace function public.refresh_overdue_followups()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  changed_count integer;
begin
  update public.patient_visits
  set follow_up_status = 'no_show',
      follow_up_status_at = now()
  where follow_up_date is not null
    and follow_up_status in ('pending', 'rescheduled')
    and follow_up_date < timezone('Africa/Cairo', now())::date;

  get diagnostics changed_count = row_count;
  return changed_count;
end;
$$;

revoke all on function public.refresh_overdue_followups() from public;
grant execute on function public.refresh_overdue_followups() to authenticated;

-- ============================================================
-- 48) Video Assets — optional uploads from Dashboard
-- ============================================================
-- الصور/الفيديو/الـVoice-over/الموسيقى اختيارية. يتم ربطها بالمحتوى،
-- ثم يأخذ Video Job Snapshot منها وقت إنشائه أو إعادة إنتاجه.

alter table public.content_items
  add column if not exists video_media_mode text not null default 'uploaded_plus_auto';

alter table public.content_items
  drop constraint if exists content_items_video_media_mode_check;
alter table public.content_items
  add constraint content_items_video_media_mode_check
  check (video_media_mode in ('uploaded_only','uploaded_plus_auto','auto'));

alter table public.video_jobs
  add column if not exists media_mode text not null default 'uploaded_plus_auto';

alter table public.video_jobs
  drop constraint if exists video_jobs_media_mode_check;
alter table public.video_jobs
  add constraint video_jobs_media_mode_check
  check (media_mode in ('uploaded_only','uploaded_plus_auto','auto'));

create table if not exists public.video_assets (
  id            uuid primary key default gen_random_uuid(),
  content_id    uuid not null references public.content_items(id) on delete cascade,
  created_by    uuid not null references public.admins(id),
  asset_type    text not null
                check (asset_type in ('image','video','voiceover','music')),
  storage_path  text not null unique,
  file_name     text not null,
  mime_type     text,
  file_size     bigint not null check (file_size > 0 and file_size <= 52428800),
  created_at    timestamptz not null default now()
);

create index if not exists video_assets_content_idx
  on public.video_assets (content_id, created_at);

alter table public.video_assets enable row level security;

drop policy if exists "active admins read video assets" on public.video_assets;
create policy "active admins read video assets"
  on public.video_assets for select to authenticated
  using (public.my_admin_id() is not null);

grant select on public.video_assets to authenticated;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'video-inputs',
  'video-inputs',
  false,
  52428800,
  array[
    'image/jpeg','image/png','image/webp','image/heic',
    'video/mp4','video/quicktime','video/x-m4v','video/webm',
    'audio/mpeg','audio/mp4','audio/wav','audio/x-wav','audio/aac','audio/x-m4a'
  ]
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "active admins read video inputs" on storage.objects;
create policy "active admins read video inputs"
  on storage.objects for select to authenticated
  using (
    bucket_id = 'video-inputs'
    and public.my_admin_id() is not null
  );

drop policy if exists "admins upload own video inputs" on storage.objects;
create policy "admins upload own video inputs"
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'video-inputs'
    and (storage.foldername(name))[1] = public.my_admin_id()::text
  );

drop policy if exists "admins delete video inputs" on storage.objects;
create policy "admins delete video inputs"
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'video-inputs'
    and (
      (storage.foldername(name))[1] = public.my_admin_id()::text
      or public.can_manage_all_content()
    )
  );

create or replace function public.register_video_asset(
  p_content_id uuid,
  p_asset_type text,
  p_storage_path text,
  p_file_name text,
  p_mime_type text,
  p_file_size bigint
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  created_asset public.video_assets%rowtype;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if r not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح برفع مواد الفيديو لهذا الدور';
  end if;

  select * into item from public.content_items where id = p_content_id;
  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me then
    raise exception 'غير مسموح بتعديل هذه المادة';
  end if;

  if p_asset_type not in ('image','video','voiceover','music') then
    raise exception 'نوع الملف غير مدعوم';
  end if;

  if p_file_size is null or p_file_size <= 0 or p_file_size > 52428800 then
    raise exception 'حجم الملف يجب ألا يتجاوز 50MB';
  end if;

  if split_part(p_storage_path, '/', 1) <> me::text
     or split_part(p_storage_path, '/', 2) <> p_content_id::text then
    raise exception 'مسار الملف غير صالح';
  end if;

  insert into public.video_assets (
    content_id, created_by, asset_type, storage_path,
    file_name, mime_type, file_size
  ) values (
    p_content_id, me, p_asset_type, p_storage_path,
    p_file_name, nullif(p_mime_type,''), p_file_size
  )
  returning * into created_asset;

  return to_jsonb(created_asset);
end;
$$;

revoke all on function public.register_video_asset(uuid,text,text,text,text,bigint) from public;
grant execute on function public.register_video_asset(uuid,text,text,text,text,bigint) to authenticated;

create or replace function public.delete_video_asset_record(p_asset_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  a public.video_assets%rowtype;
  item public.content_items%rowtype;
begin
  me := public.my_admin_id();
  if me is null then
    raise exception 'غير مسموح';
  end if;

  select * into a from public.video_assets where id = p_asset_id;
  if not found then
    return jsonb_build_object('deleted', false);
  end if;

  select * into item from public.content_items where id = a.content_id;

  if not public.can_manage_all_content()
     and a.created_by is distinct from me
     and item.created_by is distinct from me then
    raise exception 'غير مسموح بحذف الملف';
  end if;

  delete from public.video_assets where id = p_asset_id;
  return jsonb_build_object('deleted', true, 'storage_path', a.storage_path);
end;
$$;

revoke all on function public.delete_video_asset_record(uuid) from public;
grant execute on function public.delete_video_asset_record(uuid) to authenticated;

create or replace function public.create_video_job(p_content_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  existing_job public.video_jobs%rowtype;
  created_job public.video_jobs%rowtype;
  asset_snapshot jsonb;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if r not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح بإنشاء Video Job لهذا الدور';
  end if;

  select * into item
  from public.content_items
  where id = p_content_id;

  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me then
    raise exception 'غير مسموح: هذه المادة ليست لك';
  end if;

  if item.content_format is distinct from 'video' then
    raise exception 'لا يمكن إنشاء Video Job لمادة ليست Video';
  end if;

  if nullif(btrim(item.script_text), '') is null then
    raise exception 'السكريبت مطلوب قبل إنشاء Video Job';
  end if;

  if item.target_duration_min_seconds is null
     or item.target_duration_max_seconds is null then
    raise exception 'مدة الفيديو المطلوبة غير مكتملة';
  end if;

  if nullif(btrim(item.video_template), '') is null then
    raise exception 'Video Template مطلوب قبل إنشاء Video Job';
  end if;

  -- Idempotent: لو فيه Job شغال بالفعل لنفس المادة رجّعه بدل التكرار.
  select * into existing_job
  from public.video_jobs
  where content_id = p_content_id
    and status in ('pending','preparing','rendering','uploading')
  order by created_at desc
  limit 1;

  if found then
    return to_jsonb(existing_job);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'asset_type', a.asset_type,
        'storage_path', a.storage_path,
        'file_name', a.file_name,
        'mime_type', a.mime_type,
        'file_size', a.file_size
      )
      order by a.created_at
    ),
    '[]'::jsonb
  )
  into asset_snapshot
  from public.video_assets a
  where a.content_id = item.id;

  insert into public.video_jobs (
    content_id, created_by, status,
    title, brand, specialty,
    script_text, caption_text, cta_type, cta_text,
    duration_min_seconds, duration_max_seconds, video_template,
    media_mode, input_assets
  ) values (
    item.id, me, 'pending',
    item.title, item.brand, item.specialty,
    item.script_text, item.caption_text, item.cta_type, item.cta_text,
    item.target_duration_min_seconds, item.target_duration_max_seconds,
    item.video_template,
    coalesce(item.video_media_mode, 'uploaded_plus_auto'),
    asset_snapshot
  )
  returning * into created_job;

  return to_jsonb(created_job);
end;
$$;

revoke all on function public.create_video_job(uuid) from public;
grant execute on function public.create_video_job(uuid) to authenticated;


-- 49) Google Drive video archive metadata. No change to booking or patient data.
alter table public.video_jobs
  add column if not exists drive_video_url text,
  add column if not exists drive_video_id text,
  add column if not exists drive_folder_url text,
  add column if not exists archive_status text not null default 'pending'
    check (archive_status in ('pending','uploading','archived','failed')),
  add column if not exists archive_error text,
  add column if not exists archived_at timestamptz;

-- 50) Optional branded cover candidates and owner-authorized selection.
alter table public.content_items add column if not exists cover_settings jsonb not null default '{}'::jsonb;
alter table public.video_jobs add column if not exists cover_settings jsonb not null default '{}'::jsonb;
alter table public.video_jobs add column if not exists selected_cover_id uuid;
create table if not exists public.video_cover_candidates (
  id uuid primary key,
  job_id uuid not null references public.video_jobs(id) on delete cascade,
  candidate_index integer not null check (candidate_index between 1 and 5),
  timestamp_seconds numeric not null check (timestamp_seconds >= 0),
  storage_path text not null,
  drive_url text not null,
  created_at timestamptz not null default now(),
  unique (job_id, candidate_index)
);
alter table public.video_cover_candidates enable row level security;
drop policy if exists "active admins read cover candidates" on public.video_cover_candidates;
create policy "active admins read cover candidates" on public.video_cover_candidates
  for select to authenticated using (public.my_admin_id() is not null);
grant select on public.video_cover_candidates to authenticated;
grant all on public.video_cover_candidates to service_role;

create or replace function public.select_video_cover(p_job_id uuid, p_candidate_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  j public.video_jobs%rowtype;
  c public.video_cover_candidates%rowtype;
  me uuid := public.my_admin_id();
begin
  if me is null or public.my_role() not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح باختيار الكفر';
  end if;
  select * into j from public.video_jobs where id=p_job_id for update;
  if not found then raise exception 'الفيديو غير موجود'; end if;
  if not public.can_manage_all_content() and not exists (
    select 1 from public.content_items where id=j.content_id and created_by=me
  ) then raise exception 'غير مسموح بتعديل هذه المادة'; end if;
  if j.status <> 'ready' then raise exception 'انتظر اكتمال إنتاج الفيديو'; end if;
  select * into c from public.video_cover_candidates where id=p_candidate_id and job_id=p_job_id;
  if not found then raise exception 'الكفر لا يخص هذا الفيديو'; end if;
  update public.video_jobs set selected_cover_id=c.id, cover_url=c.drive_url where id=j.id;
  return jsonb_build_object('selected_cover_id',c.id,'cover_url',c.drive_url);
end;
$$;
revoke all on function public.select_video_cover(uuid,uuid) from public;
grant execute on function public.select_video_cover(uuid,uuid) to authenticated;

create or replace function public.create_video_job(p_content_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  existing_job public.video_jobs%rowtype;
  created_job public.video_jobs%rowtype;
  asset_snapshot jsonb;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if r not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح بإنشاء Video Job لهذا الدور';
  end if;

  select * into item
  from public.content_items
  where id = p_content_id;

  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me then
    raise exception 'غير مسموح: هذه المادة ليست لك';
  end if;

  if item.content_format is distinct from 'video' then
    raise exception 'لا يمكن إنشاء Video Job لمادة ليست Video';
  end if;

  if nullif(btrim(item.script_text), '') is null then
    raise exception 'السكريبت مطلوب قبل إنشاء Video Job';
  end if;

  if item.target_duration_min_seconds is null
     or item.target_duration_max_seconds is null then
    raise exception 'مدة الفيديو المطلوبة غير مكتملة';
  end if;

  if nullif(btrim(item.video_template), '') is null then
    raise exception 'Video Template مطلوب قبل إنشاء Video Job';
  end if;

  if coalesce((item.cover_settings->>'enabled')::boolean, false) then
    if length(btrim(coalesce(item.cover_settings->>'title', item.title))) not between 1 and 80 then
      raise exception 'عنوان الكفر مطلوب وبحد أقصى 80 حرف';
    end if;
    if coalesce(item.cover_settings->>'position','bottom') not in ('top','bottom') then
      raise exception 'موضع عنوان الكفر غير صالح';
    end if;
    if not exists (select 1 from public.video_assets where content_id=item.id
      and id::text=item.cover_settings->>'logo_asset_id' and asset_type='image') then
      raise exception 'ارفع لوجو البراند وحدده في إعدادات الكفر';
    end if;
  end if;

  -- Idempotent: لو فيه Job شغال بالفعل لنفس المادة رجّعه بدل التكرار.
  select * into existing_job
  from public.video_jobs
  where content_id = p_content_id
    and status in ('pending','preparing','rendering','uploading')
  order by created_at desc
  limit 1;

  if found then
    return to_jsonb(existing_job);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'asset_type', a.asset_type,
        'storage_path', a.storage_path,
        'file_name', a.file_name,
        'mime_type', a.mime_type,
        'file_size', a.file_size
      )
      order by a.created_at
    ),
    '[]'::jsonb
  )
  into asset_snapshot
  from public.video_assets a
  where a.content_id = item.id;

  insert into public.video_jobs (
    content_id, created_by, status,
    title, brand, specialty,
    script_text, caption_text, cta_type, cta_text,
    duration_min_seconds, duration_max_seconds, video_template,
    media_mode, input_assets, cover_settings
  ) values (
    item.id, me, 'pending',
    item.title, item.brand, item.specialty,
    item.script_text, item.caption_text, item.cta_type, item.cta_text,
    item.target_duration_min_seconds, item.target_duration_max_seconds,
    item.video_template,
    coalesce(item.video_media_mode, 'uploaded_plus_auto'),
    asset_snapshot, item.cover_settings
  )
  returning * into created_job;

  return to_jsonb(created_job);
end;
$$;

revoke all on function public.create_video_job(uuid) from public;
grant execute on function public.create_video_job(uuid) to authenticated;

-- 51) Permanent brand logos. Requires migrations 48–50.
create table if not exists public.brand_logos (
  brand text primary key check (brand in ('sono','dr_dina')),
  id uuid not null unique default gen_random_uuid(),
  storage_path text not null unique,
  file_name text not null,
  updated_by uuid not null references public.admins(id),
  updated_at timestamptz not null default now()
);
alter table public.brand_logos enable row level security;
drop policy if exists "active admins read brand logos" on public.brand_logos;
create policy "active admins read brand logos" on public.brand_logos for select
  to authenticated using (public.my_admin_id() is not null);
grant select on public.brand_logos to authenticated;
grant all on public.brand_logos to service_role;
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('brand-logos','brand-logos',false,5242880,array['image/png','image/jpeg','image/webp'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,allowed_mime_types=excluded.allowed_mime_types;
drop policy if exists "active admins view brand logos" on storage.objects;
create policy "active admins view brand logos" on storage.objects for select to authenticated
  using(bucket_id='brand-logos' and public.my_admin_id() is not null);
drop policy if exists "super admin upload brand logos" on storage.objects;
create policy "super admin upload brand logos" on storage.objects for insert to authenticated
  with check(bucket_id='brand-logos' and public.my_admin_id() is not null and public.my_role()='super_admin'
    and (storage.foldername(name))[1] in ('sono','dr_dina'));
-- Existing logo objects stay immutable so running/historical snapshots remain valid.
create or replace function public.set_brand_logo(p_brand text,p_storage_path text,p_file_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare result public.brand_logos%rowtype;
begin
  if public.my_admin_id() is null or public.my_role() is distinct from 'super_admin' then
    raise exception 'إدارة لوجوهات البراند متاحة للسوبر أدمن فقط';
  end if;
  if p_brand is null or p_brand not in ('sono','dr_dina') or split_part(p_storage_path,'/',1) is distinct from p_brand then
    raise exception 'البراند ومسار اللوجو غير متطابقين';
  end if;
  if not exists(select 1 from storage.objects where bucket_id='brand-logos' and name=p_storage_path) then
    raise exception 'ارفع ملف اللوجو أولاً';
  end if;
  insert into public.brand_logos(brand,storage_path,file_name,updated_by)
  values(p_brand,p_storage_path,p_file_name,public.my_admin_id())
  on conflict(brand) do update set id=gen_random_uuid(),storage_path=excluded.storage_path,
    file_name=excluded.file_name,updated_by=excluded.updated_by,updated_at=now()
  returning * into result;
  return to_jsonb(result);
end;
$$;
revoke all on function public.set_brand_logo(text,text,text) from public;
grant execute on function public.set_brand_logo(text,text,text) to authenticated;

alter table public.video_assets add column if not exists asset_role text not null default 'footage'
  check(asset_role in ('footage','legacy_logo'));
-- Exclude logos already selected in the old per-video controls from scene footage.
update public.video_assets a set asset_role='legacy_logo'
where exists(select 1 from public.content_items i where i.cover_settings->>'logo_asset_id'=a.id::text)
   or exists(select 1 from public.video_jobs j where j.cover_settings->>'logo_asset_id'=a.id::text);
alter table public.video_jobs add column if not exists input_schema_version integer not null default 1;

create or replace function public.create_video_job(p_content_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  existing_job public.video_jobs%rowtype;
  created_job public.video_jobs%rowtype;
  asset_snapshot jsonb;
  logo public.brand_logos%rowtype;
  settings jsonb;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if r not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح بإنشاء Video Job لهذا الدور';
  end if;

  select * into item
  from public.content_items
  where id = p_content_id for update;

  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me then
    raise exception 'غير مسموح: هذه المادة ليست لك';
  end if;

  if item.content_format is distinct from 'video' then
    raise exception 'لا يمكن إنشاء Video Job لمادة ليست Video';
  end if;

  if nullif(btrim(item.script_text), '') is null then
    raise exception 'السكريبت مطلوب قبل إنشاء Video Job';
  end if;

  if item.target_duration_min_seconds is null
     or item.target_duration_max_seconds is null then
    raise exception 'مدة الفيديو المطلوبة غير مكتملة';
  end if;

  if nullif(btrim(item.video_template), '') is null then
    raise exception 'Video Template مطلوب قبل إنشاء Video Job';
  end if;

  if coalesce((item.cover_settings->>'enabled')::boolean, false) then
    if length(btrim(coalesce(item.cover_settings->>'title', item.title))) not between 1 and 80 then
      raise exception 'عنوان الكفر مطلوب وبحد أقصى 80 حرف';
    end if;
    if coalesce(item.cover_settings->>'position','bottom') not in ('top','bottom') then
      raise exception 'موضع عنوان الكفر غير صالح';
    end if;
  end if;
  select * into logo from public.brand_logos where brand=item.brand;
  if not found then raise exception 'احفظ لوجو هذا البراند في لوحة الإدارة أولاً'; end if;
  settings := (item.cover_settings - 'logo_asset_id' - 'logo_brand' - 'logo_source') ||
    jsonb_build_object('logo_asset_id',logo.id,'logo_brand',item.brand,'logo_source','brand_library');

  -- Idempotent: لو فيه Job شغال بالفعل لنفس المادة رجّعه بدل التكرار.
  select * into existing_job
  from public.video_jobs
  where content_id = p_content_id
    and status in ('pending','preparing','rendering','uploading')
  order by created_at desc
  limit 1 for update;

  if found and existing_job.status <> 'pending' then
    return to_jsonb(existing_job);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'asset_type', a.asset_type,
        'storage_path', a.storage_path,
        'file_name', a.file_name,
        'mime_type', a.mime_type,
        'file_size', a.file_size
      )
      order by a.created_at
    ),
    '[]'::jsonb
  )
  into asset_snapshot
  from public.video_assets a
  where a.content_id = item.id and a.asset_role='footage'
    and a.id::text is distinct from item.cover_settings->>'logo_asset_id';
  asset_snapshot := asset_snapshot || jsonb_build_array(jsonb_build_object(
    'id',logo.id,'asset_type','brand_logo','brand',logo.brand,
    'storage_bucket','brand-logos','storage_path',logo.storage_path,'file_name',logo.file_name));

  if existing_job.id is not null then
    update public.video_jobs set title=item.title,brand=item.brand,specialty=item.specialty,
      script_text=item.script_text,caption_text=item.caption_text,cta_type=item.cta_type,cta_text=item.cta_text,
      duration_min_seconds=item.target_duration_min_seconds,duration_max_seconds=item.target_duration_max_seconds,
      video_template=item.video_template,media_mode=item.video_media_mode,input_assets=asset_snapshot,
      cover_settings=settings,input_schema_version=2
    where id=existing_job.id and status='pending' returning * into created_job;
    return to_jsonb(created_job);
  end if;

  insert into public.video_jobs (
    content_id, created_by, status,
    title, brand, specialty,
    script_text, caption_text, cta_type, cta_text,
    duration_min_seconds, duration_max_seconds, video_template,
    media_mode, input_assets, cover_settings, input_schema_version
  ) values (
    item.id, me, 'pending',
    item.title, item.brand, item.specialty,
    item.script_text, item.caption_text, item.cta_type, item.cta_text,
    item.target_duration_min_seconds, item.target_duration_max_seconds,
    item.video_template,
    coalesce(item.video_media_mode, 'uploaded_plus_auto'),
    asset_snapshot, settings, 2
  )
  returning * into created_job;

  return to_jsonb(created_job);
end;
$$;

revoke all on function public.create_video_job(uuid) from public;
grant execute on function public.create_video_job(uuid) to authenticated;

-- 52) Two logo slots per brand. Existing saved logos become slot 1.
alter table public.brand_logos add column if not exists variant text not null default 'primary'
  check(variant in ('primary','alternate'));
alter table public.brand_logos drop constraint if exists brand_logos_pkey;
alter table public.brand_logos add primary key(brand,variant);

create or replace function public.set_brand_logo(p_brand text,p_variant text,p_storage_path text,p_file_name text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare result public.brand_logos%rowtype;
begin
  if public.my_admin_id() is null or public.my_role() is distinct from 'super_admin' then
    raise exception 'إدارة لوجوهات البراند متاحة للسوبر أدمن فقط';
  end if;
  if p_variant is null or p_variant not in ('primary','alternate') then
    raise exception 'نسخة اللوجو غير صالحة';
  end if;
  if p_brand is null or p_brand not in ('sono','dr_dina') or split_part(p_storage_path,'/',1) is distinct from p_brand then
    raise exception 'البراند ومسار اللوجو غير متطابقين';
  end if;
  if not exists(select 1 from storage.objects where bucket_id='brand-logos' and name=p_storage_path) then
    raise exception 'ارفع ملف اللوجو أولاً';
  end if;
  insert into public.brand_logos(brand,variant,storage_path,file_name,updated_by)
  values(p_brand,p_variant,p_storage_path,p_file_name,public.my_admin_id())
  on conflict(brand,variant) do update set id=gen_random_uuid(),storage_path=excluded.storage_path,
    file_name=excluded.file_name,updated_by=excluded.updated_by,updated_at=now()
  returning * into result;
  return to_jsonb(result);
end;
$$;
revoke all on function public.set_brand_logo(text,text,text,text) from public;
grant execute on function public.set_brand_logo(text,text,text,text) to authenticated;

-- Preserve compatibility for older admin clients; three arguments update slot 1 only.
create or replace function public.set_brand_logo(p_brand text,p_storage_path text,p_file_name text)
returns jsonb language sql security invoker set search_path=public as $$
  select public.set_brand_logo(p_brand,'primary',p_storage_path,p_file_name);
$$;
revoke all on function public.set_brand_logo(text,text,text) from public;
grant execute on function public.set_brand_logo(text,text,text) to authenticated;

create or replace function public.create_video_job(p_content_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  existing_job public.video_jobs%rowtype;
  created_job public.video_jobs%rowtype;
  asset_snapshot jsonb;
  logo public.brand_logos%rowtype;
  settings jsonb;
  chosen_variant text;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if r not in ('page_manager','general_manager','super_admin') then
    raise exception 'غير مسموح بإنشاء Video Job لهذا الدور';
  end if;

  select * into item
  from public.content_items
  where id = p_content_id for update;

  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me then
    raise exception 'غير مسموح: هذه المادة ليست لك';
  end if;

  if item.content_format is distinct from 'video' then
    raise exception 'لا يمكن إنشاء Video Job لمادة ليست Video';
  end if;

  if nullif(btrim(item.script_text), '') is null then
    raise exception 'السكريبت مطلوب قبل إنشاء Video Job';
  end if;

  if item.target_duration_min_seconds is null
     or item.target_duration_max_seconds is null then
    raise exception 'مدة الفيديو المطلوبة غير مكتملة';
  end if;

  if nullif(btrim(item.video_template), '') is null then
    raise exception 'Video Template مطلوب قبل إنشاء Video Job';
  end if;

  if coalesce((item.cover_settings->>'enabled')::boolean, false) then
    if length(btrim(coalesce(item.cover_settings->>'title', item.title))) not between 1 and 80 then
      raise exception 'عنوان الكفر مطلوب وبحد أقصى 80 حرف';
    end if;
    if coalesce(item.cover_settings->>'position','bottom') not in ('top','bottom') then
      raise exception 'موضع عنوان الكفر غير صالح';
    end if;
  end if;
  chosen_variant := coalesce(item.cover_settings->>'logo_variant','primary');
  if chosen_variant not in ('primary','alternate') then raise exception 'نسخة اللوجو غير صالحة'; end if;
  select * into logo from public.brand_logos where brand=item.brand and variant=chosen_variant;
  if not found then raise exception 'احفظ نسخة اللوجو المختارة لهذا البراند في لوحة الإدارة أولاً'; end if;
  settings := (item.cover_settings - 'logo_asset_id' - 'logo_brand' - 'logo_source') ||
    jsonb_build_object('logo_asset_id',logo.id,'logo_brand',item.brand,'logo_source','brand_library','logo_variant',chosen_variant);

  -- Idempotent: لو فيه Job شغال بالفعل لنفس المادة رجّعه بدل التكرار.
  select * into existing_job
  from public.video_jobs
  where content_id = p_content_id
    and status in ('pending','preparing','rendering','uploading')
  order by created_at desc
  limit 1 for update;

  if found and existing_job.status <> 'pending' then
    return to_jsonb(existing_job);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'asset_type', a.asset_type,
        'storage_path', a.storage_path,
        'file_name', a.file_name,
        'mime_type', a.mime_type,
        'file_size', a.file_size
      )
      order by a.created_at
    ),
    '[]'::jsonb
  )
  into asset_snapshot
  from public.video_assets a
  where a.content_id = item.id and a.asset_role='footage'
    and a.id::text is distinct from item.cover_settings->>'logo_asset_id';
  asset_snapshot := asset_snapshot || jsonb_build_array(jsonb_build_object(
    'id',logo.id,'asset_type','brand_logo','brand',logo.brand,'variant',logo.variant,
    'storage_bucket','brand-logos','storage_path',logo.storage_path,'file_name',logo.file_name));

  if existing_job.id is not null then
    update public.video_jobs set title=item.title,brand=item.brand,specialty=item.specialty,
      script_text=item.script_text,caption_text=item.caption_text,cta_type=item.cta_type,cta_text=item.cta_text,
      duration_min_seconds=item.target_duration_min_seconds,duration_max_seconds=item.target_duration_max_seconds,
      video_template=item.video_template,media_mode=item.video_media_mode,input_assets=asset_snapshot,
      cover_settings=settings,input_schema_version=2
    where id=existing_job.id and status='pending' returning * into created_job;
    return to_jsonb(created_job);
  end if;

  insert into public.video_jobs (
    content_id, created_by, status,
    title, brand, specialty,
    script_text, caption_text, cta_type, cta_text,
    duration_min_seconds, duration_max_seconds, video_template,
    media_mode, input_assets, cover_settings, input_schema_version
  ) values (
    item.id, me, 'pending',
    item.title, item.brand, item.specialty,
    item.script_text, item.caption_text, item.cta_type, item.cta_text,
    item.target_duration_min_seconds, item.target_duration_max_seconds,
    item.video_template,
    coalesce(item.video_media_mode, 'uploaded_plus_auto'),
    asset_snapshot, settings, 2
  )
  returning * into created_job;

  return to_jsonb(created_job);
end;
$$;

revoke all on function public.create_video_job(uuid) from public;
grant execute on function public.create_video_job(uuid) to authenticated;

-- ============================================================
-- 49) الحسابات (Accounting) — تسعير الخدمات + الباكجز
-- ============================================================
-- موديول جديد لتسعير المستلزمات/الخدمات وبناء باكجز منها. بيانات مالية
-- حساسة — مقصورة على can_manage_all_content() (مدير عام/سوبر أدمن) بس،
-- نفس دائرة صلاحية بيانات الليدز المالية الموجودة أصلاً في المشروع.

create table if not exists public.pricing_supplies (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  unit_type text,                          -- علبة/زجاجة/عبوة... نص حر
  units_per_package numeric,               -- عدد الوحدات في العبوة
  package_price numeric not null default 0,-- سعر العبوة
  consumption_per_patient numeric,         -- كمية الاستهلاك الافتراضية للمريض الواحد
  category text,
  active boolean not null default true,
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.pricing_services (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  base_price numeric not null default 0,   -- سعر الخدمة نفسها (كشف/تقييم/تحليل/جلسة)
  supplies_used jsonb not null default '[]'::jsonb, -- [{supply_id, quantity}] غير محدود
  profit_margin_percent numeric not null default 0,
  category text,
  active boolean not null default true,
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.pricing_packages (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  services_included jsonb not null default '[]'::jsonb, -- [{service_id, quantity}] غير محدود
  profit_margin_percent numeric not null default 0,
  active boolean not null default true,
  created_by uuid references public.admins(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.pricing_supplies enable row level security;
alter table public.pricing_services enable row level security;
alter table public.pricing_packages enable row level security;

drop policy if exists "accounting read supplies" on public.pricing_supplies;
create policy "accounting read supplies" on public.pricing_supplies
  for select using (public.can_manage_all_content());
drop policy if exists "accounting write supplies" on public.pricing_supplies;
create policy "accounting write supplies" on public.pricing_supplies
  for insert with check (public.can_manage_all_content());
drop policy if exists "accounting update supplies" on public.pricing_supplies;
create policy "accounting update supplies" on public.pricing_supplies
  for update using (public.can_manage_all_content());
drop policy if exists "accounting delete supplies" on public.pricing_supplies;
create policy "accounting delete supplies" on public.pricing_supplies
  for delete using (public.can_manage_all_content());

drop policy if exists "accounting read services" on public.pricing_services;
create policy "accounting read services" on public.pricing_services
  for select using (public.can_manage_all_content());
drop policy if exists "accounting write services" on public.pricing_services;
create policy "accounting write services" on public.pricing_services
  for insert with check (public.can_manage_all_content());
drop policy if exists "accounting update services" on public.pricing_services;
create policy "accounting update services" on public.pricing_services
  for update using (public.can_manage_all_content());
drop policy if exists "accounting delete services" on public.pricing_services;
create policy "accounting delete services" on public.pricing_services
  for delete using (public.can_manage_all_content());

drop policy if exists "accounting read packages" on public.pricing_packages;
create policy "accounting read packages" on public.pricing_packages
  for select using (public.can_manage_all_content());
drop policy if exists "accounting write packages" on public.pricing_packages;
create policy "accounting write packages" on public.pricing_packages
  for insert with check (public.can_manage_all_content());
drop policy if exists "accounting update packages" on public.pricing_packages;
create policy "accounting update packages" on public.pricing_packages
  for update using (public.can_manage_all_content());
drop policy if exists "accounting delete packages" on public.pricing_packages;
create policy "accounting delete packages" on public.pricing_packages
  for delete using (public.can_manage_all_content());

-- ============================================================
-- قسم ٥٠: عمود منفصل لروابط النشر لكل منصة (published_urls) —
-- حل فجوة "رابط نشر يدوي بيتكتب فوقه برابط Meta التلقائي" — مراجعة
-- معمارية ٢٠٢٦-٠٩-٠٨، بند ١. published_url القديم فاضل زي ما هو
-- (للتوافق الخلفي مع أي عرض قديم)، وبقى بيتحدّث بس لو فاضي أصلاً —
-- أول رابط بيتسجّل (يدوي أو Meta) هو اللي بيوصف published_url،
-- وأي رابط تاني (منصة تانية) بيتسجّل في published_urls[platform]
-- من غير ما يمسح القديم.
-- ============================================================
alter table public.content_items
  add column if not exists published_urls jsonb not null default '{}'::jsonb;

-- ============================================================
-- قسم ٥١: قائمة أجهزة العلاج الطبيعي بقت قابلة للتعديل من لوحة التحكم
-- (app_settings.physio_devices) — بدل قائمة ثابتة في الكود. نفس نمط
-- content_agent_gpt_url (قسم ٣٧) بالظبط: عمود إضافي على صف الإعدادات
-- الوحيد id=1، قراءة/كتابة عن طريق getAppSettings/updateAppSettings
-- الموجودتين بالفعل — مفيش Edge Function ولا جدول جديد.
-- ============================================================
alter table public.app_settings
  add column if not exists physio_devices jsonb not null default
  '["Cryo","Tense","RF","Manual","حجامة (Cupping)","Recovery","Laser","Compression","Ultra Sound","Infra Red"]'::jsonb;


-- ============================================================
-- قسم ٥٢: Patient Portal — Phase 1: Final Foundation (Pre-Live)
-- ⚠️ لسه ماتشغلش على Supabase Live — القسم ده Foundation/Schema/RLS بس،
-- بدون أي UI أو Auth UX فعلي. لا نسخ ولا duplicate لبيانات المريض —
-- patients.id يفضل مصدر الحقيقة الوحيد، والجداول الطبية الحالية
-- (patient_visits/prescriptions/files/medical_reports/echo/dental/
-- physio/lab_requests/radiology_requests) متتغيرش خالص.
--
-- القاعدة الأمنية الأساسية لكل الأقسام تحت:
-- محدش يوصل لأي ملف طبي لمجرد إن رقم التليفون اتطابق، أو الـOTP نجح،
-- أو الاسم اتطابق. الـOTP بيثبت ملكية رقم التليفون بس — مش هوية أو صلاحية.
-- الوصول لأي سجل طبي (حتى وصول المريض لملفه هو نفسه) لازم يعدّي على
-- تحقّق هوية/صلاحية رسمي معتمد من الموظفين (patient_identity_verifications
-- → patient_account_access بحالة approved).
-- ============================================================

-- ------------------------------------------------------------
-- 52-أ) حسابات المرضى — حساب الدخول (Login) بس، من غير أي ربط مباشر
-- بمريض معيّن. حساب واحد ممكن لاحقًا يوصل لأكتر من ملف مريض (نفسه +
-- أبناءه مثلاً) عن طريق patient_account_access تحت — مش عمود مباشر هنا.
-- منفصلة منطقياً بالكامل عن admins/staff auth/أدوار الموظفين.
-- ------------------------------------------------------------
create table if not exists public.patient_accounts (
  id             uuid primary key default gen_random_uuid(),
  auth_user_id   uuid not null unique references auth.users(id) on delete cascade,
  status         text not null default 'active' check (status in ('active','disabled')),
  phone_verified boolean not null default false,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  last_login_at  timestamptz
);
-- لو كانت نسخة سابقة (قبل التعديل ده) اتعملت بعمود patient_id مباشر —
-- امسحه، مفيش داعي ليه دلوقتي (الربط بقى عن طريق patient_account_access)
alter table public.patient_accounts drop column if exists patient_id;

-- ------------------------------------------------------------
-- 52-ب) صلاحية دخول الملف — مين المسموح له يوصل لأي patients.id، وبأي
-- صفة (نفسه/ولي أمر/ممثل معتمد)، وبحالة تحقّق واضحة. حساب واحد ممكن
-- يوصل لأكتر من مريض، ومريض واحد ممكن يبقى ليه أكتر من ولي أمر معتمد
-- (unique(account_id, patient_id) بس — مش unique على patient_id لوحده).
-- ------------------------------------------------------------
create table if not exists public.patient_account_access (
  id                  uuid primary key default gen_random_uuid(),
  account_id          uuid not null references public.patient_accounts(id) on delete cascade,
  patient_id          uuid not null references public.patients(id) on delete cascade,
  access_type         text not null check (access_type in ('self','guardian','authorized')),
  relationship        text check (relationship in ('self','father','mother','legal_guardian','spouse','other')),
  verification_status text not null default 'pending'
                        check (verification_status in ('pending','approved','rejected','revoked','expired')),
  is_primary          boolean not null default false,
  verified_by         uuid references public.admins(id),
  verified_at         timestamptz,
  expires_at          timestamptz,
  revoked_by          uuid references public.admins(id),
  revoked_at          timestamptz,
  rejection_reason    text,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  unique (account_id, patient_id)
);
create index if not exists patient_account_access_patient_idx on public.patient_account_access (patient_id);
create index if not exists patient_account_access_account_idx on public.patient_account_access (account_id);
create index if not exists patient_account_access_status_idx on public.patient_account_access (verification_status);

-- ------------------------------------------------------------
-- 52-ج) طلبات تحقّق الهوية/الصلاحية — كل صف "طلب" لحد ما موظف يراجعه
-- ويوافق/يرفض. الموافقة هي اللي بتنتج/تحدّث صف approved في
-- patient_account_access — مفيش موافقة ذاتية من كود العميل خالص.
-- ------------------------------------------------------------
create table if not exists public.patient_identity_verifications (
  id                     uuid primary key default gen_random_uuid(),
  account_id             uuid not null references public.patient_accounts(id) on delete cascade,
  requested_patient_id   uuid references public.patients(id) on delete set null,
  verification_type      text not null check (verification_type in ('self_identity','guardian_relationship','authorized_representative')),
  requested_relationship text check (requested_relationship in ('self','father','mother','legal_guardian','spouse','other')),
  status                 text not null default 'pending'
                           check (status in ('pending','approved','rejected','revoked','expired')),
  submitted_at           timestamptz not null default now(),
  reviewed_by            uuid references public.admins(id),
  reviewed_at            timestamptz,
  rejection_reason       text,
  expires_at             timestamptz,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now()
);
create index if not exists patient_identity_verifications_account_idx
  on public.patient_identity_verifications (account_id);
create index if not exists patient_identity_verifications_patient_idx
  on public.patient_identity_verifications (requested_patient_id);
create index if not exists patient_identity_verifications_status_idx
  on public.patient_identity_verifications (status);

-- ------------------------------------------------------------
-- 52-د) مستندات التحقّق — طلب واحد ممكن ياخد أكتر من مستند رسمي، فجدول
-- منفصل بدل ما نحط verification_document_id واحد على patient_account_access.
-- ⚠️ دي "مستندات أمنية داخلية" — مش ملفات المريض العادية (patient_files):
-- ممنوع تظهر في قائمة ملفات المريض العادية، ولا لأولياء أمور تانيين، ولا
-- تتحمّل من خلال وصول المريض العادي، ومتورثش صلاحيات patient_files العريضة.
-- بدل ما نستخدم بنية patient_files المشتركة (صلاحياتها أوسع من اللازم
-- هنا)، الجدول ده منفصل بالكامل وRLS مقفول عليه لوحده تحت.
-- storage_ref بيخزّن مرجع الملف بس (زي drive_file_id في patient_files) —
-- مفيش رقم هوية حكومي خام هنا خالص لو محتجناه لاحقًا، هاش بس زي
-- patients.national_id_hash.
-- ------------------------------------------------------------
create table if not exists public.patient_verification_documents (
  id              uuid primary key default gen_random_uuid(),
  verification_id uuid not null references public.patient_identity_verifications(id) on delete cascade,
  storage_ref     text not null,
  -- document_type مقصود يكون نص حر مُهيّأ من إعدادات المركز (مش enum ثابت)
  -- عشان مفيش افتراض قانوني مبرمج جوه الكود إن مستند بعينه "يثبت" ولاية
  -- أمر رسمياً — المركز هو اللي يقرر تشغيلياً إيه المستندات المقبولة.
  document_type   text not null,
  uploaded_by     uuid references public.patient_accounts(id),
  created_at      timestamptz not null default now()
);
create index if not exists patient_verification_documents_verification_idx
  on public.patient_verification_documents (verification_id);

-- ------------------------------------------------------------
-- 52-هـ) patient_system_links — إصلاح الـuniqueness: الـunique constraint
-- العادي بيسمح بتكرار غير مقصود لما الأعمدة nullable (NULL != NULL في
-- Postgres). استبدلناه بـpartial unique index بيمنع تكرار mapping حقيقي
-- بس (لما ihospital_patient_id وhospital_id الاتنين موجودين فعلاً).
-- ------------------------------------------------------------
create table if not exists public.patient_system_links (
  id                   uuid primary key default gen_random_uuid(),
  supabase_patient_id  uuid not null references public.patients(id) on delete cascade,
  ihospital_patient_id text,
  hospital_id          text,
  match_method         text,
  match_confidence     numeric,
  verified             boolean not null default false,
  verified_at          timestamptz,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
alter table public.patient_system_links drop constraint if exists patient_system_links_supabase_patient_id_ihospital_patient_i_key;
alter table public.patient_system_links drop constraint if exists patient_system_links_supabase_patient_id_ihospital_patient_id_hospital_id_key;
create unique index if not exists patient_system_links_real_mapping_uidx
  on public.patient_system_links (supabase_patient_id, ihospital_patient_id, hospital_id)
  where ihospital_patient_id is not null and hospital_id is not null;
alter table public.patient_system_links drop constraint if exists patient_system_links_match_confidence_check;
alter table public.patient_system_links add constraint patient_system_links_match_confidence_check
  check (match_confidence is null or (match_confidence >= 0 and match_confidence <= 1));
create index if not exists patient_system_links_patient_idx
  on public.patient_system_links (supabase_patient_id);

-- ------------------------------------------------------------
-- 52-و) patient_portal_visibility — زي ما هي (جدول lookup مشترك واحد
-- بدل عمود على كل جدول تقرير طبي). approved-only للبورتال — وحتى ولي
-- أمر approved مايشوفش أي حاجة إلا لو الـentity بتاعتها approved برضه
-- (شرطين مع بعض، مش بديلين عن بعض — قسم ٥٢-ط تحت).
-- ------------------------------------------------------------
create table if not exists public.patient_portal_visibility (
  id            uuid primary key default gen_random_uuid(),
  patient_id    uuid not null references public.patients(id) on delete cascade,
  entity_type   text not null check (entity_type in (
                  'medical_report','echo_report','dental_report','physio_report',
                  'prescription','lab_request','radiology_request','patient_file'
                )),
  entity_id     uuid not null,
  portal_status text not null default 'internal' check (portal_status in ('internal','approved','hidden')),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (entity_type, entity_id)
);
create index if not exists patient_portal_visibility_patient_idx
  on public.patient_portal_visibility (patient_id);

-- ------------------------------------------------------------
-- 52-ز) صلاحية موظف مخصّصة ومنفصلة لمراجعة/اعتماد هوية المريض — مش كل
-- موظف عنده وصول أرشيف يقدر يعتمد تحقّق هوية/ولاية أمر (عملية حساسة).
-- نفس نمط has_archive_access/has_archive_review_access (عمود boolean
-- منفصل على admins + دالة مساعدة). سوبر أدمن بياخد override زي العادة.
-- ------------------------------------------------------------
alter table public.admins add column if not exists has_verification_management_access boolean not null default false;

create or replace function public.can_manage_patient_identity_verification()
returns boolean language sql security definer stable set search_path = public as $$
  select coalesce((
    select has_verification_management_access from public.admins
    where user_id = auth.uid() and active limit 1
  ), false) or public.is_super();
$$;
revoke all on function public.can_manage_patient_identity_verification() from public;
grant execute on function public.can_manage_patient_identity_verification() to authenticated;

-- ------------------------------------------------------------
-- 52-ح) سجل تدقيق (Audit Log) لعمليات الهوية/الوصول الخاصة بالـPortal.
-- الكتابة عن طريق service role/الباك إند بس (مفيش insert policy لأي
-- دور client) — يعني العميل (مريض أو موظف عادي) مايقدرش يعدّل ولا يمسح
-- التاريخ خالص. القراءة لموظف عنده صلاحية إدارة التحقّق أو سوبر أدمن.
-- ------------------------------------------------------------
create table if not exists public.patient_portal_audit_log (
  id             uuid primary key default gen_random_uuid(),
  account_id     uuid references public.patient_accounts(id) on delete set null,
  patient_id     uuid references public.patients(id) on delete set null,
  actor_admin_id uuid references public.admins(id),
  action         text not null,
  entity_type    text,
  entity_id      uuid,
  metadata       jsonb,
  created_at     timestamptz not null default now()
);
create index if not exists patient_portal_audit_log_patient_idx on public.patient_portal_audit_log (patient_id, created_at desc);
create index if not exists patient_portal_audit_log_account_idx on public.patient_portal_audit_log (account_id, created_at desc);

-- ============================================================
-- 52-ط) RLS — كل الجداول فوق
-- ============================================================

-- ---------- patient_accounts ----------
alter table public.patient_accounts enable row level security;

drop policy if exists "patient reads own account" on public.patient_accounts;
create policy "patient reads own account" on public.patient_accounts
  for select using (auth_user_id = auth.uid());

drop policy if exists "super admin manage patient accounts" on public.patient_accounts;
create policy "super admin manage patient accounts" on public.patient_accounts
  for all using (public.is_super() or public.can_manage_patient_identity_verification())
  with check (public.is_super() or public.can_manage_patient_identity_verification());

-- ---------- patient_account_access ----------
alter table public.patient_account_access enable row level security;

-- المريض يقرا صفوف الوصول الخاصة بحسابه بس (approved/pending/إلخ) —
-- مايقدرش يعدّل ولا يضيف ولا يمسح أي صف (مفيش insert/update/delete policy
-- لدور authenticated خالص — الاعتماد/الإلغاء عن طريق الموظف/service بس).
drop policy if exists "account reads own access rows" on public.patient_account_access;
create policy "account reads own access rows" on public.patient_account_access
  for select using (
    exists (select 1 from public.patient_accounts a where a.id = account_id and a.auth_user_id = auth.uid())
    or public.can_manage_patient_identity_verification()
  );

drop policy if exists "staff manage access rows" on public.patient_account_access;
create policy "staff manage access rows" on public.patient_account_access
  for all using (public.can_manage_patient_identity_verification())
  with check (public.can_manage_patient_identity_verification());

-- ---------- patient_identity_verifications ----------
alter table public.patient_identity_verifications enable row level security;

drop policy if exists "account reads own verifications" on public.patient_identity_verifications;
create policy "account reads own verifications" on public.patient_identity_verifications
  for select using (
    exists (select 1 from public.patient_accounts a where a.id = account_id and a.auth_user_id = auth.uid())
    or public.can_manage_patient_identity_verification()
  );

-- المريض يقدر يقدّم طلب تحقّق جديد لحسابه هو بس، وبحالة pending دايمًا —
-- مايقدرش يحط نفسه approved/rejected ولا يعبّي reviewed_by/reviewed_at.
drop policy if exists "account submits own verification request" on public.patient_identity_verifications;
create policy "account submits own verification request" on public.patient_identity_verifications
  for insert with check (
    exists (select 1 from public.patient_accounts a where a.id = account_id and a.auth_user_id = auth.uid())
    and status = 'pending'
    and reviewed_by is null
    and reviewed_at is null
  );

-- المراجعة/الاعتماد/الرفض/التحديث بعد التقديم — للموظف صاحب الصلاحية بس
drop policy if exists "staff review verifications" on public.patient_identity_verifications;
create policy "staff review verifications" on public.patient_identity_verifications
  for update using (public.can_manage_patient_identity_verification())
  with check (public.can_manage_patient_identity_verification());
drop policy if exists "staff delete verifications" on public.patient_identity_verifications;
create policy "staff delete verifications" on public.patient_identity_verifications
  for delete using (public.can_manage_patient_identity_verification());

-- ---------- patient_verification_documents ----------
-- مقصود: مفيش select policy لأي دور authenticated خالص (لا المريض ولا
-- الموظف العادي) — مستندات أمنية داخلية، قراءتها عن طريق service role/
-- أدوات إدارية منفصلة بس. المريض يقدر "يرفع" (insert) مستند لطلب تحقّق
-- بتاعه هو وهو لسه pending فقط.
alter table public.patient_verification_documents enable row level security;

drop policy if exists "account uploads own verification document" on public.patient_verification_documents;
create policy "account uploads own verification document" on public.patient_verification_documents
  for insert with check (
    exists (
      select 1 from public.patient_identity_verifications v
      join public.patient_accounts a on a.id = v.account_id
      where v.id = verification_id and a.auth_user_id = auth.uid() and v.status = 'pending'
    )
  );

drop policy if exists "staff manage verification documents" on public.patient_verification_documents;
create policy "staff manage verification documents" on public.patient_verification_documents
  for all using (public.can_manage_patient_identity_verification())
  with check (public.can_manage_patient_identity_verification());

-- ---------- patient_system_links ----------
alter table public.patient_system_links enable row level security;

drop policy if exists "super admin manage patient system links" on public.patient_system_links;
create policy "super admin manage patient system links" on public.patient_system_links
  for all using (public.is_super()) with check (public.is_super());

-- ---------- patient_portal_visibility (سلوك الموظفين الحالي متغيرش) ----------
alter table public.patient_portal_visibility enable row level security;

drop policy if exists "portal visibility read" on public.patient_portal_visibility;
create policy "portal visibility read" on public.patient_portal_visibility
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
  );
drop policy if exists "portal visibility write" on public.patient_portal_visibility;
create policy "portal visibility write" on public.patient_portal_visibility
  for all using (public.has_archive_access() or public.can_manage_all_content())
  with check (public.has_archive_access() or public.can_manage_all_content());

-- ---------- patient_portal_audit_log ----------
-- مقصود: مفيش insert/update/delete policy لأي دور client خالص — الكتابة
-- عن طريق service role بس (بيتخطى RLS). القراءة لموظف صلاحية التحقّق/سوبر أدمن.
alter table public.patient_portal_audit_log enable row level security;

drop policy if exists "staff read portal audit log" on public.patient_portal_audit_log;
create policy "staff read portal audit log" on public.patient_portal_audit_log
  for select using (public.can_manage_patient_identity_verification());

-- ============================================================
-- ملاحظة معمارية (قسم ٥٢ كامل): تفويض الـPatient API المستقبلي لازم
-- يتطلب الاتنين مع بعض دايمًا:
--   أ) patient_account_access.verification_status = 'approved' لنفس
--      الـpatient_id المطلوب
--   ب) patient_portal_visibility.portal_status = 'approved' لنفس
--      الـentity المطلوبة
-- أي طلب من غير الاتنين مع بعض = Deny. مفيش patient_id يوصل من العميل
-- لوحده يكفي كتفويض. الرجوع لهذا القسم عند بناء أي Edge Function مستقبلية.
--
-- إلغاء الوصول (revoke) بيحصل بتحديث verification_status لـ'revoked' —
-- مايتمسحش الصف خالص (التاريخ يفضل موجود: revoked_by/revoked_at).
-- انتقال expired بنفس المنطق (عمود expires_at + تحديث الحالة).
--
-- استقلالية القاصر مستقبلاً: القاصر لما يكبر ويعمل حساب بنفسه، ملفه
-- الطبي (patients.id) يفضل هو هو من غير تكرار — بس علاقات الوصول
-- (patient_account_access) اللي بتتغيّر، مش الـPatient نفسه. patients
-- عندها عمود age بس مفيش date_of_birth موثوق — أي انتقال عمري تلقائي
-- محتاج date_of_birth الأول (تحسين بيانات مستقبلي، مش جزء من المرحلة دي).
-- ============================================================

-- ============================================================
-- قسم ٥٢ (تصحيح أمني نهائي — Pre-Live، لسه معلّق) — إنفاذ فعلي على
-- مستوى القاعدة نفسها (مش مجرد convention في الواجهة) لقاعدة "الوصول
-- المعتمد بالمستند" اللي كانت موصوفة كملاحظة بس فوق. النقاط دي بتقفل
-- أي مسار مباشر يتخطى تدفق التحقّق.
-- ============================================================

-- ------------------------------------------------------------
-- 52-ي) ربط صريح بين patient_account_access والتحقّق اللي أنتجه
-- ------------------------------------------------------------
alter table public.patient_account_access
  add column if not exists verification_id uuid references public.patient_identity_verifications(id) on delete set null;

-- ------------------------------------------------------------
-- 52-ك) قفل الكتابة المباشرة: من دلوقتي مفيش أي INSERT/UPDATE/DELETE
-- من دور authenticated (لا مريض ولا موظف) على patient_account_access
-- ولا patient_identity_verifications خالص — الكتابة الوحيدة المسموحة
-- هي عن طريق الدوال SECURITY DEFINER تحت (بتشتغل بصلاحية مالك القاعدة
-- وبتتخطى RLS، زي guard_content_transition وباقي التريجرز الحالية في
-- المشروع) — يعني حتى لو حد قدر يفتح REST مباشر، مفيش سياسة تسمحله
-- يعمل approved access row من غير المرور بالتدفق ده.
-- ------------------------------------------------------------
drop policy if exists "staff manage access rows" on public.patient_account_access;
drop policy if exists "staff review verifications" on public.patient_identity_verifications;
drop policy if exists "staff delete verifications" on public.patient_identity_verifications;
-- (سياسات القراءة "account reads own access rows" / "account reads own
-- verifications" / "account submits own verification request" فضلت
-- زي ما هي من غير تغيير)

-- ------------------------------------------------------------
-- 52-ل) دوال الاعتماد/الرفض/الإلغاء الآمنة — المسار الوحيد المسموح
-- للكتابة على الجدولين فوق. كل واحدة بتتحقق بنفسها من صلاحية الموظف
-- (دفاع إضافي حتى لو الدالة بتتخطى RLS أصلاً).
-- ------------------------------------------------------------

-- اعتماد طلب تحقّق: بيتأكد إن الطلب لسه pending، وإن فيه مستند تحقّق
-- رسمي واحد على الأقل مرفوع ليه، وبعدين atomically: يعتمد الطلب نفسه،
-- وينشئ/يحدّث صف approved في patient_account_access مربوط بـverification_id.
-- التسجيل في patient_portal_audit_log بيحصل تلقائي عن طريق التريجرز
-- في 52-م تحت — مش الدالة دي مسؤولة عنه.
create or replace function public.approve_patient_identity_verification(p_verification_id uuid)
returns public.patient_account_access
language plpgsql security definer set search_path = public as $$
declare
  v_verification public.patient_identity_verifications;
  v_access_type  text;
  v_doc_count    int;
  v_result       public.patient_account_access;
begin
  if not public.can_manage_patient_identity_verification() then
    raise exception 'not authorized to approve identity verifications';
  end if;

  select * into v_verification from public.patient_identity_verifications
    where id = p_verification_id for update;
  if not found then
    raise exception 'verification request % not found', p_verification_id;
  end if;
  if v_verification.status <> 'pending' then
    raise exception 'verification request % is not pending (status=%)', p_verification_id, v_verification.status;
  end if;
  if v_verification.requested_patient_id is null then
    raise exception 'verification request % has no requested_patient_id', p_verification_id;
  end if;

  -- مش مجرد وجود صف metadata — لازم فعليًا يقابله object حقيقي في
  -- storage.objects جوه نفس الـbucket، وتحت مسار الطلب ده بالظبط
  -- ({verification_id}/...)، وإلا الاعتماد يفشل.
  select count(*) into v_doc_count
    from public.patient_verification_documents d
    join storage.objects o
      on o.bucket_id = 'patient-verification-documents'
     and o.name = d.storage_ref
    where d.verification_id = p_verification_id
      and (storage.foldername(d.storage_ref))[1] = p_verification_id::text;
  if v_doc_count < 1 then
    raise exception 'verification request % has no verified stored document — cannot approve', p_verification_id;
  end if;

  v_access_type := case v_verification.verification_type
    when 'self_identity' then 'self'
    when 'guardian_relationship' then 'guardian'
    when 'authorized_representative' then 'authorized'
  end;

  update public.patient_identity_verifications
    set status = 'approved', reviewed_by = public.my_admin_id(), reviewed_at = now(), updated_at = now()
    where id = p_verification_id;

  insert into public.patient_account_access
    (account_id, patient_id, access_type, relationship, verification_status,
     verified_by, verified_at, verification_id, expires_at, revoked_by, revoked_at, rejection_reason)
  values
    (v_verification.account_id, v_verification.requested_patient_id, v_access_type,
     v_verification.requested_relationship, 'approved',
     public.my_admin_id(), now(), v_verification.id, v_verification.expires_at, null, null, null)
  on conflict (account_id, patient_id) do update set
    access_type = excluded.access_type,
    relationship = excluded.relationship,
    verification_status = 'approved',
    verified_by = excluded.verified_by,
    verified_at = excluded.verified_at,
    verification_id = excluded.verification_id,
    expires_at = excluded.expires_at,
    revoked_by = null,
    revoked_at = null,
    rejection_reason = null,
    updated_at = now()
  returning * into v_result;

  return v_result;
end;
$$;
revoke all on function public.approve_patient_identity_verification(uuid) from public;
grant execute on function public.approve_patient_identity_verification(uuid) to authenticated;

-- رفض طلب تحقّق (لسه pending بس)
create or replace function public.reject_patient_identity_verification(p_verification_id uuid, p_reason text default null)
returns public.patient_identity_verifications
language plpgsql security definer set search_path = public as $$
declare v_result public.patient_identity_verifications;
begin
  if not public.can_manage_patient_identity_verification() then
    raise exception 'not authorized to reject identity verifications';
  end if;
  update public.patient_identity_verifications
    set status = 'rejected', reviewed_by = public.my_admin_id(), reviewed_at = now(),
        rejection_reason = p_reason, updated_at = now()
    where id = p_verification_id and status = 'pending'
    returning * into v_result;
  if v_result.id is null then
    raise exception 'verification request % not found or not pending', p_verification_id;
  end if;
  return v_result;
end;
$$;
revoke all on function public.reject_patient_identity_verification(uuid, text) from public;
grant execute on function public.reject_patient_identity_verification(uuid, text) to authenticated;

-- إلغاء/انتهاء صلاحية وصول معتمد بالفعل (approved → revoked/expired) —
-- التاريخ مايتمسحش، بس الصف بيفضل موجود بحالة جديدة
create or replace function public.revoke_patient_account_access(p_access_id uuid, p_reason text default null, p_new_status text default 'revoked')
returns public.patient_account_access
language plpgsql security definer set search_path = public as $$
declare v_result public.patient_account_access;
begin
  if not public.can_manage_patient_identity_verification() then
    raise exception 'not authorized to revoke patient account access';
  end if;
  if p_new_status not in ('revoked','expired') then
    raise exception 'invalid target status %', p_new_status;
  end if;
  update public.patient_account_access
    set verification_status = p_new_status, revoked_by = public.my_admin_id(), revoked_at = now(),
        rejection_reason = coalesce(p_reason, rejection_reason), updated_at = now()
    where id = p_access_id and verification_status = 'approved'
    returning * into v_result;
  if v_result.id is null then
    raise exception 'access row % not found or not currently approved', p_access_id;
  end if;
  return v_result;
end;
$$;
revoke all on function public.revoke_patient_account_access(uuid, text, text) from public;
grant execute on function public.revoke_patient_account_access(uuid, text, text) to authenticated;

-- ------------------------------------------------------------
-- 52-م) تدقيق مفروض على مستوى القاعدة (Triggers) — مش معتمد على إن
-- كود التطبيق "يتذكر" يكتب في patient_portal_audit_log. بما إن الكتابة
-- على الجدولين دول بقت من غير الدوال فوق أصلاً مستحيلة (52-ك)، التريجرز
-- دي بتسجّل تلقائيًا أي تغيير حقيقي يحصل، سواء عن طريق الدوال دي أو أي
-- مسار مستقبلي تاني.
-- ------------------------------------------------------------
create or replace function public.log_patient_identity_verification_submitted()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.patient_portal_audit_log(account_id, patient_id, action, entity_type, entity_id)
  values (new.account_id, new.requested_patient_id, 'verification_submitted', 'patient_identity_verifications', new.id);
  return new;
end;
$$;
drop trigger if exists trg_patient_identity_verification_submitted on public.patient_identity_verifications;
create trigger trg_patient_identity_verification_submitted
  after insert on public.patient_identity_verifications
  for each row execute function public.log_patient_identity_verification_submitted();

create or replace function public.log_patient_identity_verification_status_change()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status and new.status in ('approved','rejected','revoked','expired') then
    insert into public.patient_portal_audit_log(account_id, patient_id, actor_admin_id, action, entity_type, entity_id, metadata)
    values (new.account_id, new.requested_patient_id, new.reviewed_by, 'verification_' || new.status,
            'patient_identity_verifications', new.id,
            case when new.rejection_reason is not null then jsonb_build_object('reason', new.rejection_reason) else null end);
  end if;
  return new;
end;
$$;
drop trigger if exists trg_patient_identity_verification_status_change on public.patient_identity_verifications;
create trigger trg_patient_identity_verification_status_change
  after update on public.patient_identity_verifications
  for each row execute function public.log_patient_identity_verification_status_change();

create or replace function public.log_patient_account_access_status_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_action text;
begin
  if (tg_op = 'INSERT' and new.verification_status = 'approved')
     or (tg_op = 'UPDATE' and new.verification_status is distinct from old.verification_status) then
    v_action := case new.verification_status
      when 'approved' then 'access_granted'
      when 'revoked'  then 'access_revoked'
      when 'expired'  then 'access_expired'
      when 'rejected' then 'access_rejected'
      else null end;
    if v_action is not null then
      insert into public.patient_portal_audit_log(account_id, patient_id, actor_admin_id, action, entity_type, entity_id, metadata)
      values (new.account_id, new.patient_id, coalesce(new.revoked_by, new.verified_by), v_action,
              'patient_account_access', new.id,
              case when new.rejection_reason is not null then jsonb_build_object('reason', new.rejection_reason) else null end);
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists trg_patient_account_access_status_change on public.patient_account_access;
create trigger trg_patient_account_access_status_change
  after insert or update on public.patient_account_access
  for each row execute function public.log_patient_account_access_status_change();

-- تسجيل يدوي لفتح/تحميل مستند تحقّق — مفيش طريقة تلقائية على مستوى DB
-- تعترض قراءة ملف من Storage، فالتدفق الوحيد المسموح للقراءة (52-ن تحت)
-- هو عن طريق سيرفر/Edge Function مستقبلية لازم تنادي الدالة دي الأول
-- قبل ما تصدر أي رابط مؤقت للملف — مفيش سياسة SELECT مباشرة على
-- الـbucket خالص (حتى للموظف) عشان نضمن إن كل فتح ملف يعدّي من هنا.
create or replace function public.log_verification_document_access(p_document_id uuid, p_action text default 'accessed')
returns void language plpgsql security definer set search_path = public as $$
declare v_patient_id uuid;
begin
  if not public.can_manage_patient_identity_verification() then
    raise exception 'not authorized to access verification documents';
  end if;
  select v.requested_patient_id into v_patient_id
    from public.patient_verification_documents d
    join public.patient_identity_verifications v on v.id = d.verification_id
    where d.id = p_document_id;
  insert into public.patient_portal_audit_log(patient_id, actor_admin_id, action, entity_type, entity_id)
  values (v_patient_id, public.my_admin_id(), 'verification_document_' || p_action, 'patient_verification_documents', p_document_id);
end;
$$;
revoke all on function public.log_verification_document_access(uuid, text) from public;
grant execute on function public.log_verification_document_access(uuid, text) to authenticated;

-- ------------------------------------------------------------
-- 52-ن) تخزين مستندات التحقّق — Supabase Storage bucket خاص (private)
-- منفصل تمامًا عن أي bucket/فولدر بتاع patient_files العادية، مفيش
-- public URL، ومفيش أي وراثة لصلاحيات patient_files. الاتفاقية:
-- اسم الملف = '{verification_id}/{filename}' (الفولدر الأول = رقم
-- الطلب) — بنستخدمه في سياسة الرفع عشان نتأكد إن المريض بيرفع لطلبه
-- هو وهو لسه pending بس.
--
-- ⚠️ مقصود: مفيش SELECT policy خالص على الـbucket ده — لا للمريض ولا
-- حتى للموظف. القراءة/التحميل المباشر من العميل (client) مستحيل تمامًا
-- على مستوى RLS. الطريقة الوحيدة لفتح ملف هي مستقبلاً عن طريق سيرفر/
-- Edge Function بمفتاح service_role يصدر رابط مؤقت (signed URL) بعد ما
-- ينادي log_verification_document_access() فوق — يعني كل تحميل بيتسجّل
-- إجباريًا، مفيش مسار يتخطى التسجيل.
-- ------------------------------------------------------------
insert into storage.buckets (id, name, public)
  values ('patient-verification-documents', 'patient-verification-documents', false)
  on conflict (id) do nothing;

drop policy if exists "verification docs upload own" on storage.objects;
create policy "verification docs upload own" on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'patient-verification-documents'
    and exists (
      select 1 from public.patient_identity_verifications v
      join public.patient_accounts a on a.id = v.account_id
      where a.auth_user_id = auth.uid()
        and v.status = 'pending'
        and v.id::text = (storage.foldername(name))[1]
    )
  );
-- مفيش update/delete/select policy لأي دور client على الـbucket ده خالص
-- (immutable بعد الرفع، وقراءة service role بس).

-- ------------------------------------------------------------
-- 52-س) uploaded_by مايتقبلش من العميل خالص — التريجر بيحدده سيرفريًا
-- من حساب المريض المطابق لـauth.uid()، بغض النظر عن أي قيمة العميل
-- بعتها في الـinsert نفسه.
-- ------------------------------------------------------------
create or replace function public.enforce_verification_document_uploader()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_account_id uuid;
begin
  -- مفيش أي قيمة uploaded_by جاية من العميل بتتقبل خالص — بتتحدد سيرفريًا
  -- دايمًا: id حساب المريض المطابق لـauth.uid() لو موجود، وإلا NULL
  -- (تدفق موظف/service — مش مقصود يتربط بحساب مريض).
  select id into v_account_id from public.patient_accounts where auth_user_id = auth.uid();
  new.uploaded_by := v_account_id;
  return new;
end;
$$;
drop trigger if exists trg_enforce_verification_document_uploader on public.patient_verification_documents;
create trigger trg_enforce_verification_document_uploader
  before insert on public.patient_verification_documents
  for each row execute function public.enforce_verification_document_uploader();

-- ------------------------------------------------------------
-- 52-ع) منع تكرار طلب تحقّق pending لنفس (حساب + مريض + نوع التحقّق)
-- ------------------------------------------------------------
create unique index if not exists patient_identity_verifications_no_dup_pending_uidx
  on public.patient_identity_verifications (account_id, requested_patient_id, verification_type)
  where status = 'pending' and requested_patient_id is not null;

-- ------------------------------------------------------------
-- 52-ف) patient_system_links — uniqueness أدق: الـpartial index القديم
-- (supabase_patient_id, ihospital_patient_id, hospital_id) كان بيسمح
-- بربط نفس (hospital_id, ihospital_patient_id) بأكتر من مريض Supabase.
-- استبدلناه بقيدين (one real patient ↔ one linked patient لكل مستشفى):
--   ١) نفس المريض الحقيقي في IHospital (hospital_id+ihospital_patient_id)
--      يترابط بمريض Supabase واحد بس.
--   ٢) نفس مريض Supabase مايترابطش بأكتر من مريض IHospital داخل نفس
--      الـhospital_id.
-- ------------------------------------------------------------
drop index if exists public.patient_system_links_real_mapping_uidx;
create unique index if not exists patient_system_links_external_uidx
  on public.patient_system_links (hospital_id, ihospital_patient_id)
  where hospital_id is not null and ihospital_patient_id is not null;
create unique index if not exists patient_system_links_supabase_per_hospital_uidx
  on public.patient_system_links (supabase_patient_id, hospital_id)
  where hospital_id is not null;

-- ------------------------------------------------------------
-- 52-ص) ملاحظة توثيقية بس (مفيش Patient API دلوقتي): أي تفويض مستقبلي
-- لازم يتحقق كمان من انتهاء الصلاحية، مش بس approved:
--   verification_status = 'approved'
--   AND (expires_at IS NULL OR expires_at > now())
-- بالإضافة لشرط patient_portal_visibility.portal_status='approved'
-- المذكور فوق (52-ط الملاحظة المعمارية) — الشروط التلاتة مع بعض.
-- ------------------------------------------------------------

-- ============================================================
--  53) قسم التغذية — قوالب وجبات + زيارات + تتبع التزام (٢٠٢٦-٠٩-١٢)
--  ملاحظة تكامل: بوابة المريض (patient-portal/) بتقرأ/تكتب عن طريق
--  Edge Functions بصلاحية service_role (بتتخطى RLS بالكامل)، فسياسات
--  RLS هنا بتحكم بس كتابة/قراءة الداشبورد المباشرة (الموظفين تحت
--  auth العادي) — مش بديل عن التحقق الداخلي جوه أي Edge Function مستقبلية
--  زي patient-portal-nutrition. جدول الالتزام بيتعرّف بـ(visit_id, meal_id)
--  بدل ما يثق في patient_id/تاريخ جايين من العميل مباشرة.
-- ============================================================

-- قوالب وجبات جاهزة لإعادة الاستخدام (مش مرتبطة بمريض بعينه)
create table if not exists public.nutrition_meal_templates (
  id                uuid primary key default gen_random_uuid(),
  name              text not null,
  diagnosis_summary text not null default '', -- التشخيص/الحالة اللي الجدول ده مناسب لها
  -- [{id, name, ingredients:[...], calories}, ...] — id ثابت لكل وجبة عشان الالتزام يترّبط بيه
  meals             jsonb not null default '[]'::jsonb,
  usage_count       int not null default 0,
  created_by        uuid references public.admins(id),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

alter table public.nutrition_meal_templates enable row level security;
drop policy if exists "nutrition templates read" on public.nutrition_meal_templates;
create policy "nutrition templates read" on public.nutrition_meal_templates
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
  );
drop policy if exists "nutrition templates write" on public.nutrition_meal_templates;
create policy "nutrition templates write" on public.nutrition_meal_templates
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition templates update" on public.nutrition_meal_templates;
create policy "nutrition templates update" on public.nutrition_meal_templates
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition templates delete" on public.nutrition_meal_templates;
create policy "nutrition templates delete" on public.nutrition_meal_templates
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- زيارة تغذية لمريض — نسخة (snapshot) من الوجبات وقت الحفظ، مش مرجع حي
-- للقالب (تعديل القالب بعد كده متأثرش على تاريخ المريض)
create table if not exists public.patient_nutrition_visits (
  id                    uuid primary key default gen_random_uuid(),
  patient_id            uuid not null references public.patients(id) on delete cascade,
  visit_date            date not null default current_date,
  visit_time            text not null default '',
  doctor_name           text not null default '',
  weight                text not null default '',
  body_fat_percentage   text not null default '',
  medications           text not null default '',
  notes                 text not null default '',
  template_id           uuid references public.nutrition_meal_templates(id) on delete set null,
  template_name_snapshot text not null default '', -- لو القالب اتمسح بعدين، نفضل عارفين اسمه
  -- [{id, name, ingredients:[...], calories}, ...] — نسخة وقت الحفظ
  meals                 jsonb not null default '[]'::jsonb,
  created_by            uuid references public.admins(id),
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now()
);
create index if not exists patient_nutrition_visits_patient_idx
  on public.patient_nutrition_visits (patient_id, visit_date desc);

alter table public.patient_nutrition_visits enable row level security;
drop policy if exists "nutrition visits read" on public.patient_nutrition_visits;
create policy "nutrition visits read" on public.patient_nutrition_visits
  for select using (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(patient_id)
  );
drop policy if exists "nutrition visits write" on public.patient_nutrition_visits;
create policy "nutrition visits write" on public.patient_nutrition_visits
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition visits update" on public.patient_nutrition_visits;
create policy "nutrition visits update" on public.patient_nutrition_visits
  for update using (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition visits delete" on public.patient_nutrition_visits;
create policy "nutrition visits delete" on public.patient_nutrition_visits
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- مستندات مرفقة بزيارة التغذية — نفس نمط صور العلاج الطبيعي بالظبط
create table if not exists public.patient_nutrition_visit_files (
  id               uuid primary key default gen_random_uuid(),
  visit_id         uuid not null references public.patient_nutrition_visits(id) on delete cascade,
  patient_file_id  uuid not null references public.patient_files(id) on delete cascade,
  created_at       timestamptz not null default now()
);
create index if not exists patient_nutrition_visit_files_visit_idx
  on public.patient_nutrition_visit_files (visit_id);
create unique index if not exists patient_nutrition_visit_files_unique
  on public.patient_nutrition_visit_files (visit_id, patient_file_id);

alter table public.patient_nutrition_visit_files enable row level security;
drop policy if exists "nutrition visit files read" on public.patient_nutrition_visit_files;
create policy "nutrition visit files read" on public.patient_nutrition_visit_files
  for select using (
    exists (
      select 1 from public.patient_nutrition_visits v
      where v.id = visit_id
        and (
          public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.is_assigned_doctor_for_patient(v.patient_id)
        )
    )
  );
drop policy if exists "nutrition visit files write" on public.patient_nutrition_visit_files;
create policy "nutrition visit files write" on public.patient_nutrition_visit_files
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition visit files delete" on public.patient_nutrition_visit_files;
create policy "nutrition visit files delete" on public.patient_nutrition_visit_files
  for delete using (public.has_archive_access() or public.can_manage_all_content());

-- تتبع الالتزام بكل وجبة — معرّفة بـ(visit_id, meal_id) مش بتاريخ/patient_id
-- جاي من العميل. "تعيين حالة" مش toggle: نفس meal_id مرتين بنفس completed
-- تسيبها زي ما هي (on conflict do update). كتابة الموظف من الداشبورد هنا
-- تحت RLS عادي؛ كتابة بوابة المريض هتيجي لاحقاً من Edge Function بصلاحية
-- service_role (بيتخطى RLS، فالتحقق من هوية/وصول المريض مسؤولية الدالة
-- نفسها هناك، مش السياسة هنا).
create table if not exists public.patient_nutrition_meal_completions (
  id                     uuid primary key default gen_random_uuid(),
  visit_id               uuid not null references public.patient_nutrition_visits(id) on delete cascade,
  meal_id                text not null, -- بيطابق id الوجبة جوه meals jsonb بتاعة الزيارة
  completed              boolean not null default false,
  completed_at           timestamptz,
  recorded_by_admin_id   uuid references public.admins(id),
  recorded_by_account_id uuid references public.patient_accounts(id),
  updated_at             timestamptz not null default now()
);
create unique index if not exists patient_nutrition_meal_completions_unique
  on public.patient_nutrition_meal_completions (visit_id, meal_id);

alter table public.patient_nutrition_meal_completions enable row level security;
drop policy if exists "nutrition meal completions read" on public.patient_nutrition_meal_completions;
create policy "nutrition meal completions read" on public.patient_nutrition_meal_completions
  for select using (
    exists (
      select 1 from public.patient_nutrition_visits v
      where v.id = visit_id
        and (
          public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
          or public.is_assigned_doctor_for_patient(v.patient_id)
        )
    )
  );
drop policy if exists "nutrition meal completions write" on public.patient_nutrition_meal_completions;
create policy "nutrition meal completions write" on public.patient_nutrition_meal_completions
  for insert with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition meal completions update" on public.patient_nutrition_meal_completions;
create policy "nutrition meal completions update" on public.patient_nutrition_meal_completions
  for update using (public.has_archive_access() or public.can_manage_all_content());

-- 54) Daily nutrition tracking
-- Daily nutrition tracking. Existing visit-level confirmations remain untouched.
begin;
create table if not exists public.patient_nutrition_daily_completions (
  id uuid primary key default gen_random_uuid(),
  visit_id uuid not null references public.patient_nutrition_visits(id) on delete cascade,
  meal_id text not null,
  tracking_date date not null,
  meal_name_snapshot text not null default '',
  completed boolean not null default false,
  completed_at timestamptz,
  recorded_by_admin_id uuid references public.admins(id),
  recorded_by_account_id uuid references public.patient_accounts(id),
  updated_at timestamptz not null default now(),
  unique(visit_id, meal_id, tracking_date)
);
alter table public.patient_nutrition_daily_completions enable row level security;
drop policy if exists "nutrition daily read" on public.patient_nutrition_daily_completions;
create policy "nutrition daily read" on public.patient_nutrition_daily_completions
for select to authenticated using (exists (
  select 1 from public.patient_nutrition_visits v where v.id = visit_id and (
    public.has_archive_access() or public.has_archive_review_access() or public.can_access_leads()
    or public.is_assigned_doctor_for_patient(v.patient_id)
  )
));
drop policy if exists "nutrition daily insert" on public.patient_nutrition_daily_completions;
create policy "nutrition daily insert" on public.patient_nutrition_daily_completions
for insert to authenticated with check (public.has_archive_access() or public.can_manage_all_content());
drop policy if exists "nutrition daily update" on public.patient_nutrition_daily_completions;
create policy "nutrition daily update" on public.patient_nutrition_daily_completions
for update to authenticated using (public.has_archive_access() or public.can_manage_all_content())
with check (public.has_archive_access() or public.can_manage_all_content());

create or replace function public.guard_nutrition_daily_completion()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.patient_nutrition_visits; meal jsonb; matches int;
begin
  if TG_OP = 'UPDATE' and (new.visit_id, new.meal_id, new.tracking_date) is distinct from
    (old.visit_id, old.meal_id, old.tracking_date) then
    raise exception 'IMMUTABLE_COMPLETION_KEY';
  end if;
  select * into v from public.patient_nutrition_visits where id = new.visit_id for share;
  if not found then raise exception 'VISIT_NOT_FOUND'; end if;
  if new.tracking_date < v.visit_date or new.tracking_date > (now() at time zone 'Africa/Cairo')::date then
    raise exception 'INVALID_TRACKING_DATE';
  end if;
  select count(*) into matches from jsonb_array_elements(v.meals) m where m->>'id' = new.meal_id;
  if matches <> 1 then raise exception 'MEAL_NOT_FOUND'; end if;
  select m into meal from jsonb_array_elements(v.meals) m where m->>'id' = new.meal_id;
  new.meal_name_snapshot := coalesce(meal->>'name', '');
  if auth.role() = 'service_role' then
    if new.recorded_by_account_id is null or not exists (
      select 1 from public.patient_accounts a join public.patient_account_access x on x.account_id = a.id
      where a.id = new.recorded_by_account_id and a.status = 'active' and a.activation_completed_at is not null
      and x.patient_id = v.patient_id and x.verification_status = 'approved' and x.revoked_at is null
      and (x.expires_at is null or x.expires_at > now())
    ) then raise exception 'NO_APPROVED_MEDICAL_ACCESS'; end if;
    new.recorded_by_admin_id := null;
  else
    if not (public.has_archive_access() or public.can_manage_all_content()) then raise exception 'FORBIDDEN'; end if;
    new.recorded_by_admin_id := public.my_admin_id();
    new.recorded_by_account_id := null;
  end if;
  new.updated_at := now();
  new.completed_at := case when new.completed then now() else null end;
  if TG_OP = 'UPDATE' and new.completed = old.completed then
    new.completed_at := old.completed_at;
  end if;
  return new;
end;
$$;
revoke all on function public.guard_nutrition_daily_completion() from public;
drop trigger if exists guard_nutrition_daily on public.patient_nutrition_daily_completions;
create trigger guard_nutrition_daily before insert or update on public.patient_nutrition_daily_completions
for each row execute function public.guard_nutrition_daily_completion();

create or replace function public.audit_nutrition_daily_completion()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.patient_portal_audit_log(account_id, patient_id, actor_admin_id, action, entity_type, entity_id, metadata)
  select new.recorded_by_account_id, v.patient_id, new.recorded_by_admin_id,
    'nutrition_daily_completion_set', 'patient_nutrition_daily_completions', new.id,
    jsonb_build_object('visit_id', new.visit_id, 'meal_id', new.meal_id, 'tracking_date', new.tracking_date, 'completed', new.completed)
  from public.patient_nutrition_visits v where v.id = new.visit_id;
  return new;
end;
$$;
revoke all on function public.audit_nutrition_daily_completion() from public;
drop trigger if exists audit_nutrition_daily on public.patient_nutrition_daily_completions;
create trigger audit_nutrition_daily after insert or update on public.patient_nutrition_daily_completions
for each row execute function public.audit_nutrition_daily_completion();
commit;


-- ============================================================
-- 50) Video Worker Reliability — heartbeat, stale-job recovery, and safe status
-- ============================================================
-- العامل المحلي يحدّث هذه النبضة مرة كل دقيقة.
create table if not exists public.video_worker_heartbeats (
  worker_id text primary key,
  status text not null default 'idle'
    check (status in ('idle','working','error')),
  current_job_id uuid null,
  last_seen_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists video_worker_heartbeats_last_seen_idx
  on public.video_worker_heartbeats (last_seen_at desc);

alter table public.video_worker_heartbeats enable row level security;

drop policy if exists "active admins read video worker heartbeats" on public.video_worker_heartbeats;
create policy "active admins read video worker heartbeats"
  on public.video_worker_heartbeats for select to authenticated
  using (public.my_admin_id() is not null);

grant select on public.video_worker_heartbeats to authenticated;

create or replace function public.video_worker_heartbeat(
  p_worker_id text,
  p_status text default 'idle',
  p_current_job_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  saved public.video_worker_heartbeats%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service_role required';
  end if;

  if p_status not in ('idle','working','error') then
    raise exception 'invalid worker status';
  end if;

  if nullif(btrim(p_worker_id), '') is null then
    raise exception 'worker id required';
  end if;

  insert into public.video_worker_heartbeats (
    worker_id, status, current_job_id, last_seen_at, updated_at
  ) values (
    btrim(p_worker_id), p_status, p_current_job_id, now(), now()
  )
  on conflict (worker_id) do update set
    status = excluded.status,
    current_job_id = excluded.current_job_id,
    last_seen_at = excluded.last_seen_at,
    updated_at = excluded.updated_at
  returning * into saved;

  return to_jsonb(saved);
end;
$$;

revoke all on function public.video_worker_heartbeat(text,text,uuid) from public;
revoke all on function public.video_worker_heartbeat(text,text,uuid) from anon;
revoke all on function public.video_worker_heartbeat(text,text,uuid) from authenticated;
grant execute on function public.video_worker_heartbeat(text,text,uuid) to service_role;

-- لا نعيد محاولة الوظيفة إذا كان العامل الذي يملكها ما زال يرسل نبضة.
create or replace function public.claim_next_video_job(p_worker_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  claimed public.video_jobs%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service_role required';
  end if;

  -- الوظائف التي تجاوزت ثلاث محاولات تحتاج مراجعة من الداشبورد.
  update public.video_jobs v
  set status = 'failed',
      error_message = 'تم إيقاف المحاولات بعد 3 محاولات غير مكتملة.',
      render_finished_at = now(),
      worker_id = null
  where v.status in ('preparing','rendering','uploading')
    and v.updated_at < now() - interval '30 minutes'
    and v.attempt_count >= 3
    and not exists (
      select 1 from public.video_worker_heartbeats h
      where h.current_job_id = v.id
        and h.last_seen_at >= now() - interval '2 minutes'
    );

  -- استرجاع الوظائف المتوقفة فقط بعد انقطاع العامل عنها.
  update public.video_jobs v
  set status = 'pending',
      worker_id = null,
      error_message = 'استرجع النظام الوظيفة بعد توقف العامل.',
      render_started_at = null
  where v.status in ('preparing','rendering','uploading')
    and v.updated_at < now() - interval '30 minutes'
    and v.attempt_count < 3
    and not exists (
      select 1 from public.video_worker_heartbeats h
      where h.current_job_id = v.id
        and h.last_seen_at >= now() - interval '2 minutes'
    );

  with next_job as (
    select id
    from public.video_jobs
    where status = 'pending'
    order by created_at asc
    for update skip locked
    limit 1
  )
  update public.video_jobs v
  set status = 'preparing',
      worker_id = nullif(btrim(p_worker_id), ''),
      attempt_count = v.attempt_count + 1,
      error_message = null,
      render_started_at = now()
  from next_job
  where v.id = next_job.id
  returning v.* into claimed;

  if not found then
    return null;
  end if;

  return to_jsonb(claimed);
end;
$$;

revoke all on function public.claim_next_video_job(text) from public;
revoke all on function public.claim_next_video_job(text) from anon;
revoke all on function public.claim_next_video_job(text) from authenticated;
grant execute on function public.claim_next_video_job(text) to service_role;



-- ============================================================
-- 51) Video Job Progress — dashboard stage bar
-- ============================================================
alter table public.video_jobs
  add column if not exists progress_percent integer not null default 0
  check (progress_percent between 0 and 100),
  add column if not exists progress_stage text not null default 'في الانتظار';

update public.video_jobs
set progress_percent = case status
      when 'preparing' then 15
      when 'rendering' then 55
      when 'uploading' then 85
      when 'ready' then 100
      else 0
    end,
    progress_stage = case status
      when 'preparing' then 'تجهيز الملفات'
      when 'rendering' then 'إنتاج الفيديو والصوت'
      when 'uploading' then 'حفظ الفيديو والأغلفة'
      when 'ready' then 'اكتمل'
      when 'failed' then 'تحتاج مراجعة'
      else 'في الانتظار'
    end
where progress_percent = 0
  and progress_stage = 'في الانتظار';

create or replace function public.claim_next_video_job(p_worker_id text)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  claimed public.video_jobs%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'service_role required';
  end if;

  update public.video_jobs v
  set status = 'failed',
      error_message = 'تم إيقاف المحاولات بعد 3 محاولات غير مكتملة.',
      render_finished_at = now(),
      worker_id = null,
      progress_percent = 0,
      progress_stage = 'تحتاج مراجعة'
  where v.status in ('preparing','rendering','uploading')
    and v.updated_at < now() - interval '30 minutes'
    and v.attempt_count >= 3
    and not exists (
      select 1 from public.video_worker_heartbeats h
      where h.current_job_id = v.id
        and h.last_seen_at >= now() - interval '2 minutes'
    );

  update public.video_jobs v
  set status = 'pending',
      worker_id = null,
      error_message = 'استرجع النظام الوظيفة بعد توقف العامل.',
      render_started_at = null,
      progress_percent = 0,
      progress_stage = 'في الانتظار'
  where v.status in ('preparing','rendering','uploading')
    and v.updated_at < now() - interval '30 minutes'
    and v.attempt_count < 3
    and not exists (
      select 1 from public.video_worker_heartbeats h
      where h.current_job_id = v.id
        and h.last_seen_at >= now() - interval '2 minutes'
    );

  with next_job as (
    select id
    from public.video_jobs
    where status = 'pending'
    order by created_at asc
    for update skip locked
    limit 1
  )
  update public.video_jobs v
  set status = 'preparing',
      worker_id = nullif(btrim(p_worker_id), ''),
      attempt_count = v.attempt_count + 1,
      error_message = null,
      render_started_at = now(),
      progress_percent = 15,
      progress_stage = 'تجهيز الملفات'
  from next_job
  where v.id = next_job.id
  returning v.* into claimed;

  if not found then
    return null;
  end if;

  return to_jsonb(claimed);
end;
$$;

revoke all on function public.claim_next_video_job(text) from public;
revoke all on function public.claim_next_video_job(text) from anon;
revoke all on function public.claim_next_video_job(text) from authenticated;
grant execute on function public.claim_next_video_job(text) to service_role;



-- ============================================================
-- 54) تخصصات إضافية لربط المحتوى بإعلانات Meta (٢٠٢٦-٠٩-١٥)
-- ============================================================
-- "علاج النطق" تخصص جديد فعليًا (كان عندنا إعلان واحد على الأقل بدون
-- تخصص مطابق). باقي الأسطر تحضير مسبق فقط — التخصصات دي (عظام/جراحة/
-- أنف وأذن/نفسية/أطفال/أورام/قلب/أوعية دموية/أشعة/تمريض/خدمات داخلية)
-- مفيش لها إعلانات Meta لحد الآن، لكن لو حملة جديدة اتعملت وتخصصها
-- (عمود specialty في meta_ads) اتسجّل بنفس النص بالظبط هنا، الربط هيشتغل
-- تلقائيًا من غير أي تعديل تاني على الكود — لازم النص يتطابق حرفيًا
-- (مفيش fuzzy matching، بند (أ) في قسم إعلانات Meta فوق).
insert into public.content_meta_specialty_map (content_specialty_key, meta_specialty_label) values
  ('speech_therapy',    'Speech Therapy / Behavioral'),
  ('orthopedics',       'Orthopedics'),
  ('surgery',           'General Surgery'),
  ('ent',               'ENT'),
  ('psychiatry',        'Psychiatry / Mental Health'),
  ('pediatrics',        'Pediatrics'),
  ('oncology',          'Oncology'),
  ('cardiology',        'Cardiology'),
  ('vascular',          'Vascular'),
  ('radiology',         'Radiology'),
  ('nursing_services',  'Nursing Services'),
  ('internal_services', 'Internal Services'),
  ('internal',          'Internal Medicine')
on conflict (content_specialty_key) do nothing;


-- AI design routing, manual final approval retained.
begin;
alter table public.content_items add column if not exists design_execution text not null default 'human'
 check (design_execution in ('human','ai'));
-- Keep assignment changes in the approval role, including same-stage edits.
create or replace function public.guard_design_execution()
returns trigger language plpgsql security definer set search_path=public as $$
begin
 if auth.role()='service_role' then return new; end if;
 if TG_OP='INSERT' then
   if new.design_execution <> 'human' then raise exception 'اختر جهة التنفيذ عند الاعتماد الأولي'; end if;
 elsif new.design_execution is distinct from old.design_execution then
   if public.my_admin_id() is null or not (public.can_manage_all_content() or public.has_role('approver')) then
     raise exception 'تغيير جهة التنفيذ يحتاج مسؤول اعتماد';
   end if;
 end if;
 if new.design_execution='ai' and new.assigned_designer is not null then
   raise exception 'الوكيل لا يحتاج تعيين مصمم بشري';
 end if;
 return new;
end; $$;
drop trigger if exists content_design_execution_guard on public.content_items;
create trigger content_design_execution_guard before insert or update on public.content_items
 for each row execute function public.guard_design_execution();

create or replace function public.guard_content_transition()
returns trigger language plpgsql security definer set search_path = public as $$
declare me uuid; allowed boolean := false;
begin
  if auth.role() = 'service_role' then return new; end if;
  if public.can_manage_all_content() then return new; end if;
  me := public.my_admin_id();

  if public.has_role('page_manager') and old.created_by = me and (
    (old.stage = 'idea_selection' and new.stage = 'initial_approval')
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = 'needs_revision' and old.assigned_designer is null and new.stage = 'initial_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('designer') and (old.assigned_designer is null or old.assigned_designer = me) and (
    (old.stage = 'in_design' and new.stage = 'final_approval')
    or (old.stage = 'needs_revision' and old.assigned_designer is not null and new.stage = 'final_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('approver') and (
    (old.stage = 'initial_approval' and new.stage in ('in_design','needs_revision'))
    or (old.stage = 'final_approval' and new.stage in ('ready_to_publish','needs_revision'))
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and old.design_execution = 'ai' and new.design_execution = 'ai'
    and old.stage in ('in_design','needs_revision') and new.stage = 'final_approval'
    and (old.created_by = me or public.has_role('approver'))
    and new.design_file_url is not null then allowed := true; end if;
  if allowed then return new; end if;
  raise exception 'انتقال مرحلة غير مسموح لدورك الحالي';
end $$;
create or replace function public.create_video_job(p_content_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  me uuid;
  r text;
  item public.content_items%rowtype;
  existing_job public.video_jobs%rowtype;
  created_job public.video_jobs%rowtype;
  asset_snapshot jsonb;
  logo public.brand_logos%rowtype;
  settings jsonb;
  chosen_variant text;
begin
  me := public.my_admin_id();
  r := public.my_role();

  if me is null then
    raise exception 'غير مسموح: المستخدم غير مسجل كموظف نشط';
  end if;

  if not (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content()) then
    raise exception 'غير مسموح بإنشاء Video Job لهذا الدور';
  end if;

  select * into item
  from public.content_items
  where id = p_content_id for update;

  if not found then
    raise exception 'المادة غير موجودة';
  end if;

  if not public.can_manage_all_content() and item.created_by is distinct from me
    and not (public.has_role('approver') and item.design_execution='ai' and item.stage in ('in_design','needs_revision')) then
    raise exception 'غير مسموح: هذه المادة ليست لك';
  end if;

  if item.content_format is distinct from 'video' then
    raise exception 'لا يمكن إنشاء Video Job لمادة ليست Video';
  end if;

  if nullif(btrim(item.script_text), '') is null then
    raise exception 'السكريبت مطلوب قبل إنشاء Video Job';
  end if;

  if item.target_duration_min_seconds is null
     or item.target_duration_max_seconds is null then
    raise exception 'مدة الفيديو المطلوبة غير مكتملة';
  end if;

  if nullif(btrim(item.video_template), '') is null then
    raise exception 'Video Template مطلوب قبل إنشاء Video Job';
  end if;

  if coalesce((item.cover_settings->>'enabled')::boolean, false) then
    if length(btrim(coalesce(item.cover_settings->>'title', item.title))) not between 1 and 80 then
      raise exception 'عنوان الكفر مطلوب وبحد أقصى 80 حرف';
    end if;
    if coalesce(item.cover_settings->>'position','bottom') not in ('top','bottom') then
      raise exception 'موضع عنوان الكفر غير صالح';
    end if;
  end if;
  chosen_variant := coalesce(item.cover_settings->>'logo_variant','primary');
  if chosen_variant not in ('primary','alternate') then raise exception 'نسخة اللوجو غير صالحة'; end if;
  select * into logo from public.brand_logos where brand=item.brand and variant=chosen_variant;
  if not found then raise exception 'احفظ نسخة اللوجو المختارة لهذا البراند في لوحة الإدارة أولاً'; end if;
  settings := (item.cover_settings - 'logo_asset_id' - 'logo_brand' - 'logo_source') ||
    jsonb_build_object('logo_asset_id',logo.id,'logo_brand',item.brand,'logo_source','brand_library','logo_variant',chosen_variant);

  -- Idempotent: لو فيه Job شغال بالفعل لنفس المادة رجّعه بدل التكرار.
  select * into existing_job
  from public.video_jobs
  where content_id = p_content_id
    and status in ('pending','preparing','rendering','uploading')
  order by created_at desc
  limit 1 for update;

  if found and existing_job.status <> 'pending' then
    return to_jsonb(existing_job);
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'asset_type', a.asset_type,
        'storage_path', a.storage_path,
        'file_name', a.file_name,
        'mime_type', a.mime_type,
        'file_size', a.file_size
      )
      order by a.created_at
    ),
    '[]'::jsonb
  )
  into asset_snapshot
  from public.video_assets a
  where a.content_id = item.id and a.asset_role='footage'
    and a.id::text is distinct from item.cover_settings->>'logo_asset_id';
  asset_snapshot := asset_snapshot || jsonb_build_array(jsonb_build_object(
    'id',logo.id,'asset_type','brand_logo','brand',logo.brand,'variant',logo.variant,
    'storage_bucket','brand-logos','storage_path',logo.storage_path,'file_name',logo.file_name));

  if existing_job.id is not null then
    update public.video_jobs set title=item.title,brand=item.brand,specialty=item.specialty,
      script_text=item.script_text,caption_text=item.caption_text,cta_type=item.cta_type,cta_text=item.cta_text,
      duration_min_seconds=item.target_duration_min_seconds,duration_max_seconds=item.target_duration_max_seconds,
      video_template=item.video_template,media_mode=item.video_media_mode,music_mood=coalesce(item.video_music_mood,'calm'),input_assets=asset_snapshot,
      cover_settings=settings,input_schema_version=2
    where id=existing_job.id and status='pending' returning * into created_job;
    return to_jsonb(created_job);
  end if;

  insert into public.video_jobs (
    content_id, created_by, status,
    title, brand, specialty,
    script_text, caption_text, cta_type, cta_text,
    duration_min_seconds, duration_max_seconds, video_template,
    media_mode, music_mood, input_assets, cover_settings, input_schema_version
  ) values (
    item.id, me, 'pending',
    item.title, item.brand, item.specialty,
    item.script_text, item.caption_text, item.cta_type, item.cta_text,
    item.target_duration_min_seconds, item.target_duration_max_seconds,
    item.video_template,
    coalesce(item.video_media_mode, 'uploaded_plus_auto'),
    coalesce(item.video_music_mood, 'calm'),
    asset_snapshot, settings, 2
  )
  returning * into created_job;

  return to_jsonb(created_job);
end;
$$;

revoke all on function public.create_video_job(uuid) from public;
grant execute on function public.create_video_job(uuid) to authenticated;
create or replace function public.reserve_design_scene(p_content_id uuid,p_request_key uuid,p_prompt text,p_quality text)
returns jsonb language plpgsql security definer set search_path=public as $$
declare me uuid := public.my_admin_id(); job public.design_jobs%rowtype; reserve numeric;
begin
 if me is null then raise exception 'غير مسموح'; end if;
 if not exists(select 1 from public.content_items where id=p_content_id and brand='sono' and stage not in ('published','scheduled','ready_to_publish') and
 (created_by=me or assigned_designer=me or public.can_manage_all_content() or
 (design_execution='ai' and stage in ('in_design','needs_revision') and public.has_role('approver')))) then raise exception 'غير مسموح لهذه المادة'; end if;
 if p_request_key is null or p_prompt is null or p_quality is null or p_quality not in ('medium','high') or length(trim(p_prompt)) not between 10 and 3000 then raise exception 'وصف الصورة أو الجودة غير صالح'; end if;
 -- Serialize all account reservations, including different users, before checking the monthly cap.
 perform pg_advisory_xact_lock(20260920,1080);
 select * into job from public.design_jobs where request_key=p_request_key;
 if found then
   if job.content_id<>p_content_id or job.created_by<>me then raise exception 'طلب غير مطابق'; end if;
   return jsonb_build_object('job',to_jsonb(job),'new',false);
 end if;
 if exists(select 1 from public.design_jobs where content_id=p_content_id and status in ('pending','generating_scene')) then
   raise exception 'يوجد توليد قيد التنفيذ. انتظر أو راجع آخر محاولة';
 end if;
 if (select count(*) from public.design_jobs where content_id=p_content_id and attempt_count>0)>=3 then raise exception 'وصلت لحد ٣ محاولات لهذه المادة'; end if;
 -- Conservative reservation, not an exact OpenAI bill. Failed/ambiguous requests stay charged against the cap.
 reserve := case when p_quality='high' then 0.30 else 0.10 end;
 if coalesce((select sum(estimated_cost_usd) from public.design_jobs where created_at>=date_trunc('month',now())),0)+reserve>5 then
   raise exception 'تم بلوغ حد التجربة الشهري: ٥ دولارات';
 end if;
 insert into public.design_jobs(content_id,created_by,template_id,request_key,status,scene_prompt,image_model,image_quality,attempt_count,estimated_cost_usd)
 values(p_content_id,me,(select id from public.design_templates where template_key='sono-white-v1'),p_request_key,'generating_scene',p_prompt,'gpt-image-1.5',p_quality,1,reserve)
 returning * into job;
 return jsonb_build_object('job',to_jsonb(job),'new',true);
end; $$;
revoke all on function public.reserve_design_scene(uuid,uuid,text,text) from public;
grant execute on function public.reserve_design_scene(uuid,uuid,text,text) to authenticated;
create or replace function public.save_design_version(p_content_id uuid,p_output_url text,p_source_url text,p_scene_job_id uuid,p_settings jsonb)
returns uuid language plpgsql security definer set search_path=public as $$
declare me uuid:=public.my_admin_id(); version_id uuid;
begin
 if me is null or not exists(select 1 from public.content_items where id=p_content_id and brand='sono' and stage not in ('published','scheduled','ready_to_publish') and
 (created_by=me or assigned_designer=me or public.can_manage_all_content() or
 (design_execution='ai' and stage in ('in_design','needs_revision') and public.has_role('approver')))) then raise exception 'غير مسموح'; end if;
 if p_output_url !~ '^https://' or jsonb_typeof(p_settings)<>'object' then raise exception 'بيانات النسخة غير صالحة'; end if;
 if p_scene_job_id is not null and not exists(select 1 from public.design_jobs where id=p_scene_job_id and scene_storage_path like 'sono/%') then raise exception 'الصورة غير موجودة'; end if;
 insert into public.design_versions(content_id,created_by,scene_job_id,source_file_url,output_file_url,settings)
 values(p_content_id,me,p_scene_job_id,p_source_url,p_output_url,p_settings) returning id into version_id;
 return version_id;
end; $$;
revoke all on function public.save_design_version(uuid,text,text,uuid,jsonb) from public;
grant execute on function public.save_design_version(uuid,text,text,uuid,jsonb) to authenticated;


create or replace function public.route_content_design(p_content_id uuid, p_target text, p_designer_id uuid default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare item public.content_items%rowtype; me uuid:=public.my_admin_id(); job jsonb;
begin
 if me is null or not (public.can_manage_all_content() or public.has_role('approver')) then
   raise exception 'الإرسال للتصميم يحتاج مسؤول اعتماد'; end if;
 if p_target is null or p_target not in ('human','ai') then raise exception 'اختر جهة التنفيذ'; end if;
 select * into item from public.content_items where id=p_content_id for update;
 if not found then raise exception 'المادة غير موجودة'; end if;
 -- A repeated click must not create a second paid production request.
 if item.stage='in_design' and item.design_execution=p_target
   and item.assigned_designer is not distinct from p_designer_id then return to_jsonb(item); end if;
 if item.stage <> 'initial_approval' then raise exception 'المادة ليست في الاعتماد الأولي'; end if;
 if p_target='human' then
   if p_designer_id is null or not exists(select 1 from public.admins a where a.id=p_designer_id and a.active
     and (a.role='designer' or exists(select 1 from public.admin_extra_roles e where e.admin_id=a.id and e.role='designer'))) then
       raise exception 'اختر مصممًا نشطًا'; end if;
 else
   if p_designer_id is not null then raise exception 'لا تعيّن مصممًا بشريًا للوكيل'; end if;
   if not (coalesce(item.content_format,'')='video' or (coalesce(item.brand,'')='sono' and coalesce(item.content_format,'')='image_post')) then
     raise exception 'وكيل الصور متاح لبوستات سونو حاليًا'; end if;
 end if;
 update public.content_items set stage='in_design', design_execution=p_target,
   assigned_designer=case when p_target='human' then p_designer_id else null end, design_received_at=null
 where id=item.id returning * into item;
 if p_target='ai' and item.content_format='video' then
   -- Same transaction: missing fields roll back approval and assignment too.
   job:=public.create_video_job(item.id);
 end if;
 insert into public.activity_log(content_id,actor_id,action,from_stage,to_stage)
 values(item.id,me,case when p_target='ai' then 'اعتماد أولي وإرسال لوكيل التصميم' else 'اعتماد أولي وإرسال للمصمم' end,'initial_approval','in_design');
 return to_jsonb(item);
end; $$;
revoke all on function public.route_content_design(uuid,text,uuid) from public;
grant execute on function public.route_content_design(uuid,text,uuid) to authenticated;

create or replace function public.submit_ai_design(p_content_id uuid)
returns jsonb language plpgsql security definer set search_path=public as $$
declare item public.content_items%rowtype; output_url text; me uuid:=public.my_admin_id(); previous_stage text;
begin
 select * into item from public.content_items where id=p_content_id for update;
 if not found or me is null then raise exception 'غير مسموح'; end if;
 if not (public.can_manage_all_content() or public.has_role('approver') or item.created_by=me) then raise exception 'غير مسموح'; end if;
 if item.design_execution <> 'ai' then raise exception 'المادة ليست موجهة للوكيل'; end if;
 if item.stage='final_approval' then return to_jsonb(item); end if;
 if item.stage not in ('in_design','needs_revision') then raise exception 'المادة ليست في مرحلة التنفيذ'; end if;
 if item.content_format='video' then
   select coalesce(drive_video_url,output_video_url) into output_url from public.video_jobs
   where content_id=item.id and status='ready' order by created_at desc limit 1;
 else
   select output_file_url into output_url from public.design_versions
   where content_id=item.id order by created_at desc limit 1;
 end if;
 if nullif(btrim(output_url),'') is null then raise exception 'أكمل الإنتاج واحفظ نسخة قبل إرسالها للاعتماد النهائي'; end if;
 previous_stage:=item.stage;
 update public.content_items set stage='final_approval',design_file_url=output_url where id=item.id returning * into item;
 insert into public.activity_log(content_id,actor_id,action,from_stage,to_stage)
 values(item.id,me,'إرسال إنتاج الوكيل للاعتماد النهائي',previous_stage,'final_approval');
 return to_jsonb(item);
end; $$;
revoke all on function public.submit_ai_design(uuid) from public;
grant execute on function public.submit_ai_design(uuid) to authenticated;
commit;

-- ============================================================
-- 55) إيقاف جدولة Claude لمادة معينة — claude_hold (٢٠٢٦-١٠-١١)
-- ============================================================
-- زرار «⏸ ماتجدولهاش يا Claude» في تاب النشر، و«إلغاء الجدولة» بيحطها تلقائيًا.
-- الحماية في القاعدة نفسها: حساب Claude Creative مايقدرش يجدول/ينشر مادة موقوفة
-- ولا يعمل لها job نشر تلقائي ولا يشيل العلامة — الشيل من الداشبورد بس.
begin;
alter table public.content_items add column if not exists claude_hold boolean not null default false;
comment on column public.content_items.claude_hold is 'محمد/الموظف قال: Claude مايجدولش المادة دي لحد ما تتشال العلامة';

create or replace function public.guard_claude_hold() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare claude uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
begin
  -- Claude (gateway/service role) never removes a hold a person put.
  if old.claude_hold and not new.claude_hold and (auth.role() = 'service_role' or public.my_admin_id() = claude) then
    raise exception 'المادة موقوفة عن جدولة Claude — الإيقاف بيتشال من الداشبورد بس';
  end if;
  -- Claude never schedules or publishes a held item.
  if new.claude_hold and new.stage in ('scheduled','published') and old.stage is distinct from new.stage
     and (new.scheduled_by = claude or public.my_admin_id() = claude) then
    raise exception 'المادة موقوفة عن جدولة Claude';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_claude_hold on public.content_items;
create trigger trg_guard_claude_hold before update on public.content_items
  for each row execute function public.guard_claude_hold();

create or replace function public.guard_claude_hold_job() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if exists (select 1 from public.content_items c where c.id = new.content_id and c.claude_hold)
     and new.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c' then
    raise exception 'المادة موقوفة عن جدولة Claude';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_claude_hold_job on public.meta_publish_jobs;
create trigger trg_guard_claude_hold_job before insert on public.meta_publish_jobs
  for each row execute function public.guard_claude_hold_job();
commit;
-- 56) غلاف الريل — رفع وقراءة الصورة من content-designs (٢٠٢٦-١٠-١١)
-- الغلاف ملف منفصل <content_id>/<uuid>/reel-cover.png ومربوط في content_items.cover_settings.cover_image_url.
begin;
create or replace function public.can_write_reel_cover(p_content_id uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
 select public.my_admin_id() is not null and exists(
  select 1 from public.content_items c where c.id=p_content_id and c.content_format='video'
  and c.brand in ('sono','dr_dina') and c.stage not in ('published','scheduled')
  and (public.can_manage_all_content() or
   (public.has_role('page_manager') and c.created_by=public.my_admin_id()) or
   (public.has_role('designer') and (c.assigned_designer=public.my_admin_id() or c.created_by=public.my_admin_id())) or
   public.has_role('approver')));
$$;
drop policy if exists "reel cover upload" on storage.objects;
create policy "reel cover upload" on storage.objects for insert to authenticated with check (
  bucket_id='content-designs' and owner_id=(auth.uid())::text
  and name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}/reel-cover[.]png$'
  and public.can_write_reel_cover(case when split_part(name,'/',1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then split_part(name,'/',1)::uuid end));
drop policy if exists "reel cover view" on storage.objects;
create policy "reel cover view" on storage.objects for select to authenticated using (
  bucket_id='content-designs'
  and public.can_read_private_design(case when split_part(name,'/',1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then split_part(name,'/',1)::uuid end)
  and exists(select 1 from public.content_items c where c.id::text=split_part(objects.name,'/',1)
   and c.cover_settings->>'cover_image_url' = 'https://uuijfbpgvtdxgaosqpxo.supabase.co/storage/v1/object/authenticated/content-designs/'||objects.name));
commit;

-- 57) جدولة تلقائية عامة لأي مادة "جاهزة للنشر" (claude_autoschedule_ready) (٢٠٢٦-١٠-١٩)
begin;
alter table public.app_settings add column if not exists auto_schedule_enabled boolean not null default false;
alter table public.app_settings add column if not exists auto_schedule_grace_minutes int not null default 60;
comment on column public.app_settings.auto_schedule_enabled is 'لو true: claude_autoschedule_ready() بيجدول تلقائيًا أي مادة "جاهزة للنشر" ليها صفحة ومنصات محددة، بعد فترة السماح';
comment on column public.app_settings.auto_schedule_grace_minutes is 'عدد الدقايق اللي الوركر يستناها بعد ما المادة توصل "جاهزة للنشر" قبل ما يجدولها تلقائيًا (فرصة لحد يراجعها أو يوقفها بـ⏸)';

create or replace function public.claude_autoschedule_ready() returns int
language plpgsql security definer set search_path = public as $$
declare
  r record;
  slot timestamptz;
  n int := 0;
  tries int;
  h int;
  grace_minutes int;
  auto_on boolean;
  best_daypart text;
  claude_id uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  select auto_schedule_enabled, coalesce(auto_schedule_grace_minutes, 60)
    into auto_on, grace_minutes
    from public.app_settings where id = 1;
  if not coalesce(auto_on, false) then return 0; end if;

  for r in
    select c.id, c.brand, c.publish_platforms,
           (select max((e->>'at')::timestamptz) from jsonb_array_elements(c.stage_history) e
             where e->>'stage' = 'ready_to_publish') as ready_at
      from public.content_items c
     where c.stage = 'ready_to_publish'
       and c.claude_hold = false
       and c.brand in ('sono','dr_dina')
       and jsonb_typeof(c.publish_platforms) = 'array'
       and jsonb_array_length(c.publish_platforms) > 0
       and not exists (
         select 1 from public.meta_publish_jobs j
          where j.content_id = c.id and j.status in ('pending','processing','published','partial')
       )
     order by c.updated_at
     limit 10
  loop
    if r.ready_at is null or r.ready_at > now() - make_interval(mins => grace_minutes) then
      continue;
    end if;

    -- أفضل وقت من ترشيحات كلود (content_learnings — أقوى daypart من نوع "do_more" لنفس الصفحة)
    select value into best_daypart
      from public.content_learnings
     where active and dimension = 'daypart' and brand = r.brand and verdict = 'do_more'
     order by (evidence->>'ratio')::numeric desc
     limit 1;

    h := case coalesce(best_daypart, 'noon')
           when 'morning' then 9
           when 'noon' then 13
           when 'evening' then 17
           else 21
         end;

    slot := (date_trunc('day', now() at time zone 'Africa/Cairo') + make_interval(hours => h))
            at time zone 'Africa/Cairo';
    if slot <= now() + interval '30 minutes' then
      slot := slot + interval '1 day';
    end if;

    tries := 0;
    loop
      exit when tries >= 14 or not exists (
        select 1 from public.meta_publish_jobs j
         where j.brand = r.brand and j.status in ('pending','processing','published','partial')
           and j.scheduled_at between slot - interval '2 hours' and slot + interval '2 hours'
      );
      slot := slot + interval '1 day';
      tries := tries + 1;
    end loop;

    update public.content_items
       set stage = 'scheduled', scheduled_publish_at = slot, scheduled_by = claude_id
     where id = r.id;

    insert into public.meta_publish_jobs (content_id, brand, scheduled_at, publish_facebook, publish_instagram, created_by)
    select r.id, r.brand, slot,
           (r.publish_platforms ? 'facebook'), (r.publish_platforms ? 'instagram'), claude_id
     where (r.publish_platforms ? 'facebook') or (r.publish_platforms ? 'instagram');

    insert into public.activity_log (content_id, actor_id, action, from_stage, to_stage)
    values (
      r.id, claude_id,
      'جدولة تلقائية (Claude) — ميعاد النشر ' || to_char(slot at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') || ' (توقيت القاهرة)'
        || case when best_daypart is not null then ' — بناءً على أفضل وقت تفاعل (' || best_daypart || ')' else '' end,
      'ready_to_publish', 'scheduled'
    );

    n := n + 1;
  end loop;

  return n;
end $$;

-- وركر Cron يشغّل الفنكشن كل ١٥ دقيقة (مش هيعمل حاجة لحد ما تفعّل auto_schedule_enabled=true)
select cron.schedule(
  'claude-autoschedule-ready',
  '*/15 * * * *',
  $cron$select public.claude_autoschedule_ready();$cron$
);
commit;


-- =====================================================================
-- 2026-10-25 — إصلاحات «ذكاء» الداشبورد (مطبّقة على Supabase Live):
--   مهام متكررة بنسخة واحدة مفتوحة، الكومنت = طلب تعديل فعلي، عدم تكرار صور/مقاطع الستوك
-- =====================================================================

-- ---- 20261025200000_task_recurrence_single_open_copy.sql ----
-- مهام الموظفين المتكررة: نسخة واحدة مفتوحة بس لكل مهمة متكررة (محمد، 2026-10-25)
--
-- المشكلة: task_generate_due_recurrences() (pg_cron كل دقيقة) كانت بتعمل نسخة جديدة
-- كل ما ييجي ميعادها حتى لو النسخة اللي قبلها لسه مفتوحة (todo/in_progress/review/
-- revision/blocked) — فالموظف يلاقي نفس المهمة مرتين وتلاتة.
-- كمان الميعاد التالي كان بيتحسب من now() (وقت تشغيل الكرون) فبيزحف.
--
-- الإصلاح:
-- 1) لو فيه أي نسخة من نفس السلسلة status <> 'done' → مفيش نسخة جديدة في الدورة دي؛
--    الميعاد بيتنقل للدورة اللي بعدها (من غير تعويض الدورات اللي فاتت).
-- 2) الميعاد التالي = الميعاد المجدول + الفترة (مش now()+الفترة)، ولو فات أكتر من دورة
--    بنقفز لأول ميعاد في المستقبل — فمفيش "تعويض" بنسخ كتير مرة واحدة.
-- 3) قفل الصف (for update skip locked) + الفهرس الفريد (recurrence_id, recurrence_occurrence)
--    بيضمنوا إن تشغيلين متزامنين مايعملوش نسختين.

create or replace function public.task_recurrence_step(p_from timestamptz, p_value integer, p_unit text)
returns timestamptz language sql immutable set search_path=public as $$
  select case p_unit when 'day' then p_from+make_interval(days=>p_value)
    when 'week' then p_from+make_interval(days=>p_value*7)
    else p_from+make_interval(months=>p_value) end;
$$;
revoke all on function public.task_recurrence_step(timestamptz,integer,text) from public;

create or replace function public.task_generate_due_recurrences()
returns integer language plpgsql security definer set search_path=public as $$
declare r public.task_recurrences%rowtype; v_count integer:=0; v_next timestamptz; v_due timestamptz;
  v_task_id uuid; v_open boolean; v_guard integer;
begin
  for r in select * from public.task_recurrences where active and next_run_at<=now()
    and (ends_at is null or next_run_at::date<=ends_at) order by next_run_at for update skip locked
  loop
    -- نسخة واحدة مفتوحة بس: لازم آخر نسخة تكون اتعملت done الأول
    select exists(select 1 from public.tasks t where t.recurrence_id=r.id and t.status<>'done') into v_open;
    v_task_id:=null;
    if not v_open then
      v_due:=case when r.due_offset_days is null then null else now()+make_interval(days=>r.due_offset_days) end;
      insert into public.tasks(project_id,parent_task_id,title,description,expected_output,assignee_id,created_by,status,priority,due_at,recurrence_id,recurrence_occurrence)
      values(r.project_id,r.parent_task_id,r.title,r.description,r.expected_output,r.assignee_id,r.created_by,'todo',r.priority,v_due,r.id,r.next_occurrence)
      on conflict (recurrence_id,recurrence_occurrence) where recurrence_id is not null do nothing
      returning id into v_task_id;
      if v_task_id is not null then
        insert into public.task_notifications(recipient_id,task_id,kind,message)
        values(r.assignee_id,v_task_id,'assigned','تم إنشاء المهمة الدورية: '||r.title) on conflict do nothing;
        v_count:=v_count+1;
      end if;
    end if;
    -- الميعاد الجاي على نفس الجدول (مش من وقت التشغيل)، ومن غير تعويض الدورات اللي فاتت
    v_next:=public.task_recurrence_step(r.next_run_at,r.interval_value,r.interval_unit); v_guard:=0;
    while v_next<=now() and v_guard<1000 loop
      v_next:=public.task_recurrence_step(v_next,r.interval_value,r.interval_unit); v_guard:=v_guard+1;
    end loop;
    update public.task_recurrences set next_run_at=v_next,
      next_occurrence=next_occurrence+case when v_open then 0 else 1 end,
      active=(ends_at is null or v_next::date<=ends_at),updated_at=now() where id=r.id;
  end loop;
  return v_count;
end $$;
revoke all on function public.task_generate_due_recurrences() from public,authenticated;
grant execute on function public.task_generate_due_recurrences() to service_role;

notify pgrst, 'reload schema';

-- ---- 20261025201000_comment_triggers_revision.sql ----
-- الكومنت = طلب تعديل فعلي (محمد، 2026-10-25)
--
-- المشكلة: كومنت «في انتظار التعديل» على مادة كان بيتحفظ في جدول comments وبس —
-- المادة تفضل «مجدولة/جاهزة للنشر» وتتنشر بالغلط، ومحدش (لا المصمم ولا Claude Creative)
-- بيتابع إلا لو حد داس «رفض/طلب تعديل» أو «نفّذ التعديل» يدوي. وكمان مسؤول الاعتماد
-- مكانش يقدر يرجّع مادة «مجدولة» للتعديل أصلاً (الحارس بيرفض).
-- ونفس الحكاية في المهام: تعليق المدير على مهمة «في المراجعة» كان بيبعت إشعار بس.
--
-- الإصلاح (على مستوى القاعدة، فبيشتغل من أي شاشة):
-- • تعليق pending من مراجع (مسؤول اعتماد/مدير/سوبر أدمن) أو صاحب المادة — مش من مصممها —
--   على مادة في initial_approval / final_approval / ready_to_publish / scheduled
--   ⇒ المادة ترجع needs_revision، الجدولة تتلغي، ومهام النشر pending تتلغي.
--   (لو النشر بدأ فعلاً processing/published/partial مابنلمسهاش.)
-- • لو المادة مع Claude Creative ⇒ طلب «نفّذ التعديل» بيتعمل تلقائي في claude_design_requests
--   فمهمة «SSMPD Claude design queue» تلقطه في أول تشغيل.
-- • لو المادة كانت أصلاً needs_revision ⇒ بنحدّث updated_at عشان يطلع إشعار
--   «مادة مطلوب تعديلها» جديد في صندوق المسؤول (personal_home_inbox)، وبنفتح طلب Claude لو مفيش.
-- • سجل في activity_log.
-- • مهام الموظفين: تعليق المدير (مش المسؤول عن المهمة) على مهمة review ⇒ revision + إشعار returned.

-- 1) الحارس: سماح داخلي واحد بس لتريجر الكومنت (متغير جلسة محلي للمعاملة؛ العميل مايقدرش يضبطه)
create or replace function public.guard_content_transition()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare me uuid; allowed boolean := false;
begin
  if auth.role() = 'service_role' then return new; end if;
  -- رجوع للتعديل من تريجر الكومنت (comment_auto_revision) — لنفس المادة بس
  if coalesce(current_setting('ssmpd.comment_revision', true), '') = old.id::text
     and new.stage = 'needs_revision' then return new; end if;
  if public.can_manage_all_content() then return new; end if;
  me := public.my_admin_id();
  if old.stage in ('ready_to_publish','scheduled') and new.stage='final_approval'
    and (old.created_by=me or public.has_role('approver')) then return new; end if;

  if public.has_role('page_manager') and old.created_by = me and (
    (old.stage = 'idea_selection' and new.stage = 'initial_approval')
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = 'needs_revision' and old.assigned_designer is null and new.stage = 'initial_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('designer') and (old.assigned_designer is null or old.assigned_designer = me) and (
    (old.stage = 'in_design' and new.stage = 'final_approval')
    or (old.stage = 'needs_revision' and old.assigned_designer is not null and new.stage = 'final_approval')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and public.has_role('approver') and (
    (old.stage = 'initial_approval' and new.stage in ('in_design','needs_revision'))
    or (old.stage = 'final_approval' and new.stage in ('ready_to_publish','needs_revision'))
    or (old.stage = 'ready_to_publish' and new.stage = 'published')
    or (old.stage = 'ready_to_publish' and new.stage = 'scheduled')
    or (old.stage = 'scheduled' and new.stage = 'published')
    or (old.stage = 'scheduled' and new.stage = 'ready_to_publish')
    or (old.stage = new.stage)
  ) then
    allowed := true;
  end if;

  if not allowed and old.design_execution = 'ai' and new.design_execution = 'ai'
    and old.stage in ('in_design','needs_revision') and new.stage = 'final_approval'
    and (old.created_by = me or public.has_role('approver'))
    and new.design_file_url is not null then allowed := true; end if;
  if allowed then return new; end if;
  raise exception 'انتقال مرحلة غير مسموح لدورك الحالي';
end $function$;

-- 2) تريجر الكومنت
create or replace function public.comment_auto_revision()
 returns trigger language plpgsql security definer set search_path to 'public'
as $function$
declare
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  ci public.content_items%rowtype;
  v_author uuid := new.author_id;
  v_reviewer boolean;
  v_style text;
  v_web text;
begin
  if coalesce(new.status, 'pending') <> 'pending' or v_author is null or v_author = claude then return null; end if;
  select * into ci from public.content_items where id = new.content_id for update;
  if not found or ci.stage in ('published', 'idea_selection', 'in_design') then return null; end if;
  -- رد المصمم نفسه على مادته مش طلب تعديل
  if ci.assigned_designer is not null and v_author = ci.assigned_designer then return null; end if;
  -- سياسة الإدخال بتفرض author_id = my_admin_id()، فأدوار المستخدم الحالي = أدوار الكاتب
  v_reviewer := public.can_manage_all_content() or public.has_role('approver');
  -- مراجع، أو صاحب المادة (بعد ما الفكرة اتقدمت للاعتماد بس)
  if not (v_reviewer or (ci.created_by = v_author and ci.stage <> 'initial_approval')) then return null; end if;

  if ci.stage in ('initial_approval', 'final_approval', 'ready_to_publish', 'scheduled') then
    -- لو النشر بدأ فعلاً متلمسهاش (نفس قاعدة guard_prepublication_revision)
    perform 1 from public.meta_publish_jobs where content_id = ci.id for update;
    if exists(select 1 from public.meta_publish_jobs where content_id = ci.id and status in ('processing','published','partial')) then return null; end if;
    if to_regclass('public.website_publications') is not null then
      execute 'select website_publish_status from public.website_publications where content_id=$1 for update' into v_web using ci.id;
      if v_web = 'processing' then return null; end if;
    end if;
    if to_regclass('public.tiktok_publish_jobs') is not null then
      perform 1 from public.tiktok_publish_jobs where content_id = ci.id for update;
      if exists(select 1 from public.tiktok_publish_jobs where content_id = ci.id and status in ('processing','published','partial')) then return null; end if;
      update public.tiktok_publish_jobs set status = 'cancelled', updated_at = now() where content_id = ci.id and status = 'pending';
    end if;
    update public.meta_publish_jobs set status = 'cancelled' where content_id = ci.id and status = 'pending';
    perform set_config('ssmpd.comment_revision', ci.id::text, true);
    update public.content_items set stage = 'needs_revision', scheduled_publish_at = null, scheduled_by = null
      where id = ci.id;
    perform set_config('ssmpd.comment_revision', '', true);
    insert into public.activity_log(content_id, actor_id, action, from_stage, to_stage)
      values (ci.id, v_author, 'طلب تعديل (تعليق)', ci.stage, 'needs_revision');
  elsif ci.stage = 'needs_revision' then
    -- تعليق جديد على مادة في التعديل: إشعار جديد للمسؤول (مفتاح الإشعار فيه updated_at)
    perform set_config('ssmpd.comment_revision', ci.id::text, true);
    update public.content_items set stage = 'needs_revision' where id = ci.id;
    perform set_config('ssmpd.comment_revision', '', true);
  else
    return null;
  end if;

  -- Claude Creative: افتح طلب «نفّذ التعديل» لو مفيش طلب مفتوح
  if ci.assigned_designer = claude and to_regclass('public.claude_design_requests') is not null then
    select style into v_style from public.claude_design_requests where content_id = ci.id order by created_at desc limit 1;
    insert into public.claude_design_requests(content_id, style, requested_by, status, note)
      values (ci.id, coalesce(v_style, 'photo'), v_author, 'pending', 'تعديل تلقائي من تعليق جديد')
      on conflict (content_id) where status in ('pending','working') do nothing;
  end if;
  return null;
end $function$;
revoke all on function public.comment_auto_revision() from public, anon, authenticated;

drop trigger if exists comments_auto_revision on public.comments;
create trigger comments_auto_revision after insert on public.comments
  for each row execute function public.comment_auto_revision();

-- 3) تعليقات المهام: تعليق المدير على مهمة «في المراجعة» = إعادة للتعديل
create or replace function public.task_add_comment(p_task_id uuid, p_body text, p_attachments jsonb DEFAULT '[]'::jsonb)
 returns uuid language plpgsql security definer set search_path to 'public'
as $function$
declare
  v_actor uuid := public.my_admin_id();
  v_task public.tasks%rowtype;
  v_update uuid;
  v_item jsonb;
  v_url text;
  v_body text := trim(coalesce(p_body,''));
  v_atts jsonb := case when jsonb_typeof(coalesce(p_attachments,'[]'::jsonb))='array' then coalesce(p_attachments,'[]'::jsonb) else '[]'::jsonb end;
begin
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام'; end if;
  if v_actor is null then raise exception 'Authentication required'; end if;
  if not public.task_can_access(p_task_id) then raise exception 'Task not found'; end if;
  select * into v_task from public.tasks where id = p_task_id for update;
  if jsonb_array_length(v_atts) > 10 then raise exception 'الحد الأقصى 10 ملفات في التعليق الواحد'; end if;
  if v_body = '' and jsonb_array_length(v_atts) = 0 then raise exception 'اكتب تعليقاً أو أرفق ملفاً'; end if;
  if length(v_body) > 5000 then raise exception 'التعليق أطول من المسموح'; end if;

  insert into public.task_updates(task_id, author_id, body)
    values (p_task_id, v_actor, case when v_body = '' then 'مرفقات' else v_body end)
    returning id into v_update;

  for v_item in select * from jsonb_array_elements(v_atts) loop
    v_url := v_item->>'url';
    if v_url is null or v_url !~ '^https://(drive|docs)\.google\.com/' then raise exception 'رابط المرفق غير صالح'; end if;
    insert into public.task_attachments(task_id, update_id, uploaded_by, file_name, mime_type, size_bytes, file_url, drive_file_id)
      values (p_task_id, v_update, v_actor,
              left(coalesce(nullif(trim(v_item->>'name'),''),'ملف'),200),
              left(coalesce(nullif(v_item->>'mime',''),'application/octet-stream'),120),
              greatest(0, least(coalesce(nullif(v_item->>'size','')::bigint,0), 1073741824)),
              v_url, left(nullif(v_item->>'file_id',''),200));
  end loop;

  insert into public.task_notifications(recipient_id, task_id, kind, message)
    select r.admin_id, p_task_id, 'comment', 'تعليق جديد على المهمة: ' || v_task.title
    from (
      select v_task.assignee_id as admin_id
      union select p.manager_id from public.task_projects p where p.id = v_task.project_id
      union select m.admin_id from public.task_project_members m where m.project_id = v_task.project_id and m.role_name = 'manager'
    ) r
    where r.admin_id is not null and r.admin_id <> v_actor
    on conflict (recipient_id, task_id, kind, reference_date)
    do update set message = excluded.message, read_at = null, created_at = now();

  -- تعليق المدير على مهمة مستنية مراجعته = طلب تعديل: ترجع للموظف فوراً
  if v_task.status = 'review' and v_actor <> v_task.assignee_id and v_body <> ''
     and public.task_can_manage_project(v_task.project_id) then
    update public.tasks set status = 'revision', return_note = v_body, completed_at = null, updated_at = now() where id = p_task_id;
    insert into public.task_updates(task_id, author_id, body, status_from, status_to)
      values (p_task_id, v_actor, 'إعادة للتعديل من تعليق: ' || left(v_body, 4900), 'review', 'revision');
    insert into public.task_notifications(recipient_id, task_id, kind, message)
      values (v_task.assignee_id, p_task_id, 'returned', 'أُعيدت المهمة للتعديل: ' || v_task.title)
      on conflict (recipient_id, task_id, kind, reference_date)
      do update set message = excluded.message, read_at = null, created_at = now();
  end if;

  return v_update;
end $function$;

notify pgrst, 'reload schema';

-- ---- 20261025202000_automation_media_no_repeat.sql ----
-- قاعدة «عدم تكرار» الصور ومقاطع الستوك في شغل Claude Creative (محمد، 2026-10-25)
--
-- المشكلة: مفيش أي مكان كان بيسجل أي صورة/مقطع Pixabay أو صورة مولّدة اتستخدمت في أي مادة
-- (لا content_items ولا design_versions ولا agent_raw_output)، فالمهام المجدولة
-- مكانتش تقدر تعرف هي استخدمت إيه قبل كده وبتختار نفس النتائج الأولى من البحث.
--
-- الحل: سجل استخدام لكل صفحة + دالة ترجع اللي اتستخدم في آخر N مادة للصفحة.
-- البوابة (claude-automation) هي اللي بتكتب السجل وبتفلتر نتائج op=stock
-- وبترفض op=fetch_media / op=image لو نفس الملف/البرومبت اتستخدم مؤخراً لنفس الصفحة.

create table if not exists public.automation_media_usage (
  id bigserial primary key,
  brand text not null check (brand in ('sono','dr_dina')),
  content_id uuid references public.content_items(id) on delete set null,
  provider text not null check (provider in ('pixabay','openai','other')),
  media_kind text not null check (media_kind in ('photo','video')),
  media_key text not null,          -- pixabay:photo:<id> · pixabay:video:<id> · openai:<sha256 للبرومبت>
  search_query text,
  prompt text,
  used_at timestamptz not null default now()
);
create index if not exists automation_media_usage_brand_time on public.automation_media_usage(brand, used_at desc);
create index if not exists automation_media_usage_brand_key on public.automation_media_usage(brand, media_key);
create index if not exists automation_media_usage_content on public.automation_media_usage(content_id);

alter table public.automation_media_usage enable row level security;
drop policy if exists automation_media_usage_read on public.automation_media_usage;
create policy automation_media_usage_read on public.automation_media_usage
  for select to authenticated using (public.can_manage_all_content());
-- الكتابة من البوابة بصلاحية الخادم بس (مفيش سياسة insert/update/delete)

-- اللي اتستخدم في آخر p_items مادة للصفحة (+ أي استخدام من غير مادة في آخر 14 يوم)
create or replace function public.automation_recent_media(p_brand text, p_items integer default 20)
returns table(media_key text, provider text, media_kind text, search_query text, prompt text, content_id uuid, used_at timestamptz)
language sql stable security definer set search_path to 'public' as $$
  with recent as (
    select c.id from public.content_items c
    where c.brand = p_brand
    order by c.created_at desc
    limit greatest(1, least(coalesce(p_items, 20), 100))
  )
  select u.media_key, u.provider, u.media_kind, u.search_query, left(u.prompt, 300), u.content_id, u.used_at
  from public.automation_media_usage u
  where u.brand = p_brand
    and (u.content_id in (select id from recent) or (u.content_id is null and u.used_at > now() - interval '14 days'))
  order by u.used_at desc;
$$;
revoke all on function public.automation_recent_media(text, integer) from public, anon, authenticated;
grant execute on function public.automation_recent_media(text, integer) to service_role;


-- ---- 20261026010000_task_comment_addressee_claude_requests.sql (2026-10-26) ----
-- تعليقات المهام موجّهة لشخص + طلبات Claude من التعليقات (محمد، 2026-10-26)
--
-- • task_updates.addressed_to: التعليق موجّه لمين (null = الكل).
-- • اللي التعليق موجّه له بيوصله إشعار، وبيقدر يشوف المهمة ويرد عليها حتى لو مش مسؤول عنها
--   (task_can_access بقت تشمل «اتوجّه لي تعليق على المهمة دي»).
-- • تعليق موجّه لـ Claude Creative من مدير المشروع/سوبر أدمن ⇒ طلب في claude_task_requests
--   بتلقطه المهمة المجدولة «SSMPD Claude task comments» كل ساعة وتنفّذه وترد في نفس المهمة.
-- • قاعدة «تعليق المدير على مهمة في المراجعة ⇒ revision» بقت تشتغل بس لو التعليق للكل أو للمسؤول عن المهمة.

alter table public.task_updates add column if not exists addressed_to uuid references public.admins(id) on delete set null;
create index if not exists task_updates_addressed_to_idx on public.task_updates(addressed_to, task_id) where addressed_to is not null;

create table if not exists public.claude_task_requests (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.tasks(id) on delete cascade,
  update_id uuid not null unique references public.task_updates(id) on delete cascade,
  requested_by uuid references public.admins(id) on delete set null,
  body text not null,
  status text not null default 'pending' check (status in ('pending','working','done','failed')),
  note text,
  reply_update_id uuid references public.task_updates(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists claude_task_requests_open on public.claude_task_requests(created_at) where status in ('pending','working');
alter table public.claude_task_requests enable row level security;
drop policy if exists claude_task_requests_read on public.claude_task_requests;
create policy claude_task_requests_read on public.claude_task_requests for select to authenticated
  using (public.can_manage_all_content() or requested_by = public.my_admin_id());
-- الكتابة من task_add_comment (security definer) ومن مهمة Claude المجدولة بصلاحية الخادم بس

create or replace function public.task_can_access(p_task_id uuid)
 returns boolean language sql stable security definer set search_path to 'public'
as $function$
  select exists (
    select 1 from public.tasks t
    where t.id=p_task_id and public.finance_module_allowed('tasks','view') and (
      public.task_can_manage_project(t.project_id)
      or t.assignee_id=public.my_admin_id()
      or exists(select 1 from public.task_updates u where u.task_id=t.id and u.addressed_to=public.my_admin_id())
    )
  );
$function$;

-- دالة جديدة للتعليق الموجّه (من غير مسح القديمة)
create or replace function public.task_add_comment_to(p_task_id uuid, p_body text, p_attachments jsonb, p_addressed_to uuid)
 returns uuid language plpgsql security definer set search_path to 'public'
as $function$
declare
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  v_actor uuid := public.my_admin_id();
  v_task public.tasks%rowtype;
  v_update uuid;
  v_item jsonb;
  v_url text;
  v_to uuid := p_addressed_to;
  v_body text := trim(coalesce(p_body,''));
  v_atts jsonb := case when jsonb_typeof(coalesce(p_attachments,'[]'::jsonb))='array' then coalesce(p_attachments,'[]'::jsonb) else '[]'::jsonb end;
begin
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام'; end if;
  if v_actor is null then raise exception 'Authentication required'; end if;
  if not public.task_can_access(p_task_id) then raise exception 'Task not found'; end if;
  select * into v_task from public.tasks where id = p_task_id for update;
  if jsonb_array_length(v_atts) > 10 then raise exception 'الحد الأقصى 10 ملفات في التعليق الواحد'; end if;
  if v_body = '' and jsonb_array_length(v_atts) = 0 then raise exception 'اكتب تعليقاً أو أرفق ملفاً'; end if;
  if length(v_body) > 5000 then raise exception 'التعليق أطول من المسموح'; end if;
  if v_to = v_actor then v_to := null; end if;
  if v_to is not null and not exists(select 1 from public.admins where id = v_to and active) then
    raise exception 'الشخص اللي التعليق موجّه له مش موجود أو موقوف';
  end if;
  if v_to = claude and v_body = '' then raise exception 'اكتب لـ Claude المطلوب منه'; end if;

  insert into public.task_updates(task_id, author_id, body, addressed_to)
    values (p_task_id, v_actor, case when v_body = '' then 'مرفقات' else v_body end, v_to)
    returning id into v_update;

  for v_item in select * from jsonb_array_elements(v_atts) loop
    v_url := v_item->>'url';
    if v_url is null or v_url !~ '^https://(drive|docs)\.google\.com/' then raise exception 'رابط المرفق غير صالح'; end if;
    insert into public.task_attachments(task_id, update_id, uploaded_by, file_name, mime_type, size_bytes, file_url, drive_file_id)
      values (p_task_id, v_update, v_actor,
              left(coalesce(nullif(trim(v_item->>'name'),''),'ملف'),200),
              left(coalesce(nullif(v_item->>'mime',''),'application/octet-stream'),120),
              greatest(0, least(coalesce(nullif(v_item->>'size','')::bigint,0), 1073741824)),
              v_url, left(nullif(v_item->>'file_id',''),200));
  end loop;

  insert into public.task_notifications(recipient_id, task_id, kind, message)
    select r.admin_id, p_task_id, 'comment',
      case when r.admin_id = v_to then 'تعليق موجّه لك على المهمة: ' else 'تعليق جديد على المهمة: ' end || v_task.title
    from (
      select v_task.assignee_id as admin_id
      union select p.manager_id from public.task_projects p where p.id = v_task.project_id
      union select m.admin_id from public.task_project_members m where m.project_id = v_task.project_id and m.role_name = 'manager'
      union select v_to
    ) r
    where r.admin_id is not null and r.admin_id <> v_actor
    on conflict (recipient_id, task_id, kind, reference_date)
    do update set message = excluded.message, read_at = null, created_at = now();

  -- تعليق موجّه لـ Claude من مدير المشروع/الإدارة ⇒ طلب شغل
  if v_to = claude and v_actor <> claude
     and (public.task_can_manage_project(v_task.project_id) or public.can_manage_all_content()) then
    insert into public.claude_task_requests(task_id, update_id, requested_by, body)
      values (p_task_id, v_update, v_actor, v_body) on conflict (update_id) do nothing;
  end if;

  -- تعليق المدير (للكل أو للمسؤول) على مهمة مستنية مراجعته = طلب تعديل
  if v_task.status = 'review' and v_actor <> v_task.assignee_id and v_body <> ''
     and (v_to is null or v_to = v_task.assignee_id)
     and public.task_can_manage_project(v_task.project_id) then
    update public.tasks set status = 'revision', return_note = v_body, completed_at = null, updated_at = now() where id = p_task_id;
    insert into public.task_updates(task_id, author_id, body, status_from, status_to)
      values (p_task_id, v_actor, 'إعادة للتعديل من تعليق: ' || left(v_body, 4900), 'review', 'revision');
    insert into public.task_notifications(recipient_id, task_id, kind, message)
      values (v_task.assignee_id, p_task_id, 'returned', 'أُعيدت المهمة للتعديل: ' || v_task.title)
      on conflict (recipient_id, task_id, kind, reference_date)
      do update set message = excluded.message, read_at = null, created_at = now();
  end if;

  return v_update;
end $function$;
revoke all on function public.task_add_comment_to(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.task_add_comment_to(uuid, text, jsonb, uuid) to authenticated, service_role;

-- الدالة القديمة بنفس اسمها وتوقيعها (للأماكن اللي بتناديها) = تعليق للكل
create or replace function public.task_add_comment(p_task_id uuid, p_body text, p_attachments jsonb DEFAULT '[]'::jsonb)
 returns uuid language sql security definer set search_path to 'public'
as $function$ select public.task_add_comment_to(p_task_id, p_body, p_attachments, null::uuid); $function$;

notify pgrst, 'reload schema';


-- ---- 20261026121000_task_review_approve_from_revision.sql ----
-- الاعتماد مسموح من «للتعديل» كمان (محمد، 2026-10-26): تعليق المدير على مهمة في المراجعة بيرجّعها revision،
-- فلو المدير داس «اعتماد وإكمال» بعدها كان بيطلع "Task is not waiting for review". طلب التعديل لسه من review بس.
create or replace function public.task_review(p_task_id uuid, p_approve boolean, p_note text)
 returns void language plpgsql security definer set search_path to 'public'
as $function$
declare v_task public.tasks%rowtype; v_status text;
begin
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';end if;
  select * into v_task from public.tasks where id=p_task_id for update;
  if not found or not public.task_can_manage_project(v_task.project_id) then raise exception 'Not allowed to review this task'; end if;
  if not (v_task.status='review' or (p_approve and v_task.status='revision')) then
    raise exception 'المهمة مش مستنية مراجعة (حالتها الحالية: %)', v_task.status;
  end if;
  if not p_approve and length(trim(coalesce(p_note,'')))=0 then raise exception 'A return note is required'; end if;
  v_status:=case when p_approve then 'done' else 'revision' end;
  update public.tasks set status=v_status,return_note=case when p_approve then null else trim(p_note) end,
    completed_at=case when p_approve then now() else null end,updated_at=now() where id=p_task_id;
  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
    values(p_task_id,public.my_admin_id(),case when p_approve then coalesce(nullif(trim(p_note),''),'تم اعتماد المهمة') else 'إعادة للتعديل: '||trim(p_note) end,v_task.status,v_status);
  insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(v_task.assignee_id,p_task_id,case when p_approve then 'status' else 'returned' end,
      case when p_approve then 'تم اعتماد المهمة: ' else 'أُعيدت المهمة للتعديل: ' end||v_task.title)
    on conflict do nothing;
end $function$;


-- ---- 20261027000100_claude_permissions_tasks.sql (2026-10-27) ----
-- صلاحيات Claude Creative في إدارة المهام — بحدود على مستوى القاعدة (محمد، 2026-10-27)
--
-- • claude_capabilities: مفتاح تشغيل/إيقاف + حد يومي لكل صلاحية (محمد يقدر يقفل أي واحدة).
-- • claude_action_log: سجل بكل استخدام لصلاحية محدودة (أساس العدّاد اليومي).
-- • claude_task_create / claude_task_update: إنشاء وتعديل مهام لـ Claude بس في مشروع هو «مدير» فيه،
--   والمسؤول لازم يكون عضو في المشروع أصلاً (task_create العادية كانت بتضيف أي حد للمشروع بمجرد الإسناد).
-- • تريجر على tasks: Claude ما بيعتمدش ولا بيقفل مهمة (done) ولا بيحذف — حتى لو نادى task_review.
--   الرجوع للتعديل (review → revision) مسموح وبعدّاد يومي.
-- • تريجر على task_updates: تعليقات Claude للفريق بعدّاد يومي (مفيش لوب).
-- ملاحظة: الحراسة دي بتحمي المسار اللي بيشتغل بحساب Claude (البوابة). مسار Supabase MCP بصلاحية الخادم
-- مش بيتحمى بالحراسة دي، وده معروف ومحكوم بتعليمات المهام المجدولة.

create table if not exists public.claude_capabilities (
  key text primary key,
  label text not null,
  enabled boolean not null default true,
  daily_limit integer check (daily_limit is null or daily_limit >= 0),
  note text,
  updated_by uuid references public.admins(id) on delete set null,
  updated_at timestamptz not null default now()
);
insert into public.claude_capabilities(key,label,enabled,daily_limit) values
  ('tasks_create','إنشاء مهام وإسنادها',true,30),
  ('tasks_edit','تعديل مهام',true,60),
  ('tasks_return','إرجاع مهمة للتعديل',true,30),
  ('internal_messages','تعليقات وتنبيهات للفريق',true,80),
  ('ads_propose','اقتراح خطط حملات إعلانية',true,5)
on conflict (key) do nothing;

create table if not exists public.claude_action_log (
  id bigserial primary key,
  at timestamptz not null default now(),
  action text not null,
  detail jsonb not null default '{}'::jsonb
);
create index if not exists claude_action_log_action_at on public.claude_action_log(action, at desc);

alter table public.claude_capabilities enable row level security;
alter table public.claude_action_log enable row level security;
drop policy if exists claude_capabilities_read on public.claude_capabilities;
create policy claude_capabilities_read on public.claude_capabilities for select to authenticated using (public.can_manage_all_content());
drop policy if exists claude_capabilities_write on public.claude_capabilities;
create policy claude_capabilities_write on public.claude_capabilities for update to authenticated using (public.is_super()) with check (public.is_super());
drop policy if exists claude_action_log_read on public.claude_action_log;
create policy claude_action_log_read on public.claude_action_log for select to authenticated using (public.can_manage_all_content());
grant select, update on public.claude_capabilities to authenticated;
grant select on public.claude_action_log to authenticated;

-- يفحص الصلاحية (مفعّلة؟ والحد اليومي بتوقيت القاهرة) ويسجّل الاستخدام. بيرمي خطأ واضح لو ممنوعة.
create or replace function public.claude_cap_use(p_key text, p_detail jsonb default '{}'::jsonb)
 returns void language plpgsql security definer set search_path to 'public' as $$
declare c public.claude_capabilities%rowtype; n integer;
begin
  select * into c from public.claude_capabilities where key = p_key;
  if not found or not c.enabled then
    raise exception 'صلاحية «%» مقفولة لـ Claude حاليًا (من إعدادات الصلاحيات)', coalesce(c.label, p_key);
  end if;
  if c.daily_limit is not null then
    select count(*) into n from public.claude_action_log
      where action = p_key and (at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date;
    if n >= c.daily_limit then
      raise exception 'Claude وصل للحد اليومي (%) في «%» — يكمّل بكرة أو محمد يرفع الحد', c.daily_limit, c.label;
    end if;
  end if;
  insert into public.claude_action_log(action, detail) values (p_key, coalesce(p_detail, '{}'::jsonb));
end $$;
revoke all on function public.claude_cap_use(text, jsonb) from public, anon, authenticated;

-- هل المسؤول عضو (أو مدير) في المشروع؟
create or replace function public.claude_assignee_ok(p_project uuid, p_assignee uuid)
 returns boolean language sql stable security definer set search_path to 'public' as $$
  select exists(select 1 from public.admins a where a.id = p_assignee and a.active)
     and (exists(select 1 from public.task_project_members m where m.project_id = p_project and m.admin_id = p_assignee)
          or exists(select 1 from public.task_projects p where p.id = p_project and p.manager_id = p_assignee));
$$;
revoke all on function public.claude_assignee_ok(uuid, uuid) from public, anon, authenticated;

create or replace function public.claude_task_create(
  p_project_id uuid, p_title text, p_description text, p_expected_output text,
  p_assignee_id uuid, p_due_at timestamptz, p_priority text default 'normal', p_parent_task_id uuid default null
) returns uuid language plpgsql security definer set search_path to 'public' as $$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c'; v_id uuid;
begin
  if public.my_admin_id() is distinct from claude then raise exception 'الدالة دي لحساب Claude Creative بس'; end if;
  if not public.task_can_manage_project(p_project_id) then raise exception 'Claude مش مدير في المشروع ده'; end if;
  if not public.claude_assignee_ok(p_project_id, p_assignee_id) then
    raise exception 'الشخص ده مش عضو في المشروع — ضيفه من الداشبورد الأول (Claude مبيضيفش أعضاء)';
  end if;
  if length(trim(coalesce(p_title,''))) < 2 then raise exception 'عنوان المهمة قصير'; end if;
  if length(trim(coalesce(p_description,''))) < 5 or length(trim(coalesce(p_expected_output,''))) < 3 then
    raise exception 'اكتب المطلوب وشكل التسليم بوضوح';
  end if;
  perform public.claude_cap_use('tasks_create', jsonb_build_object('project', p_project_id, 'assignee', p_assignee_id, 'title', left(p_title, 80)));
  v_id := public.task_create(p_project_id, p_parent_task_id, p_title, p_description, p_expected_output, p_assignee_id, p_due_at, p_priority);
  return v_id;
end $$;

create or replace function public.claude_task_update(
  p_task_id uuid, p_title text default null, p_description text default null, p_expected_output text default null,
  p_assignee_id uuid default null, p_due_at timestamptz default null, p_priority text default null
) returns void language plpgsql security definer set search_path to 'public' as $$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c'; t public.tasks%rowtype;
begin
  if public.my_admin_id() is distinct from claude then raise exception 'الدالة دي لحساب Claude Creative بس'; end if;
  select * into t from public.tasks where id = p_task_id;
  if not found then raise exception 'المهمة مش موجودة'; end if;
  if not public.task_can_manage_project(t.project_id) then raise exception 'Claude مش مدير في المشروع ده'; end if;
  if t.status = 'done' then raise exception 'المهمة مقفولة'; end if;
  if t.recurrence_id is not null then raise exception 'مهمة متكررة — تتعدّل من الداشبورد'; end if;
  if p_assignee_id is not null and p_assignee_id is distinct from t.assignee_id
     and not public.claude_assignee_ok(t.project_id, p_assignee_id) then
    raise exception 'الشخص ده مش عضو في المشروع — ضيفه من الداشبورد الأول';
  end if;
  perform public.claude_cap_use('tasks_edit', jsonb_build_object('task', p_task_id));
  perform public.task_update_details(p_task_id,
    coalesce(p_title, t.title), coalesce(p_description, t.description), coalesce(p_expected_output, t.expected_output),
    coalesce(p_assignee_id, t.assignee_id), coalesce(p_due_at, t.due_at), coalesce(p_priority, t.priority),
    false, 1, 'day', null, false);
end $$;
revoke all on function public.claude_task_create(uuid, text, text, text, uuid, timestamptz, text, uuid) from public, anon;
revoke all on function public.claude_task_update(uuid, text, text, text, uuid, timestamptz, text) from public, anon;
grant execute on function public.claude_task_create(uuid, text, text, text, uuid, timestamptz, text, uuid) to authenticated;
grant execute on function public.claude_task_update(uuid, text, text, text, uuid, timestamptz, text) to authenticated;

-- حراسة على tasks: Claude لا يعتمد ولا يقفل ولا يحذف، والرجوع للتعديل بعدّاد
create or replace function public.claude_task_guard() returns trigger
 language plpgsql security definer set search_path to 'public' as $$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
begin
  if public.my_admin_id() is distinct from claude then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then raise exception 'Claude لا يحذف مهام — الحذف من الداشبورد بس'; end if;
  if new.project_id is distinct from old.project_id then raise exception 'Claude لا ينقل مهام بين المشاريع'; end if;
  if new.status = 'done' and old.status is distinct from 'done' then
    raise exception 'Claude لا يعتمد ولا يقفل مهام — الاعتماد ليك أو لمدير المشروع من البشر';
  end if;
  if new.status = 'revision' and old.status = 'review' then
    perform public.claude_cap_use('tasks_return', jsonb_build_object('task', new.id));
  end if;
  return new;
end $$;
drop trigger if exists claude_task_guard_trg on public.tasks;
create trigger claude_task_guard_trg before update or delete on public.tasks
  for each row execute function public.claude_task_guard();

-- تعليقات Claude للفريق (مش سجل تغيير الحالة) بعدّاد يومي
create or replace function public.claude_task_update_guard() returns trigger
 language plpgsql security definer set search_path to 'public' as $$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
begin
  if new.author_id = claude and new.status_to is null then
    perform public.claude_cap_use('internal_messages', jsonb_build_object('task', new.task_id));
  end if;
  return new;
end $$;
drop trigger if exists claude_task_update_guard_trg on public.task_updates;
create trigger claude_task_update_guard_trg before insert on public.task_updates
  for each row execute function public.claude_task_update_guard();

notify pgrst, 'reload schema';


-- ---- 20261027000200_ads_spend_limits.sql (2026-10-27) ----
-- حدود الصرف الإعلاني بفترات (يومي / أسبوعي / شهري / إجمالي بتاريخ) — محمد، 2026-10-27
--
-- • ads_spend_limits: حد بالجنيه لكل فترة، لكل الصفحات أو لصفحة بعينها.
-- • الحد بيتفحص وقت اعتماد خطة حملة (media_buyer_plans → approved/executing/live) وعند تعديل ميزانيتها أو تواريخها:
--   لو المخطط الصرف (خطط معتمدة + دي) بيعدّي أي حد في أي فترة ⇒ الاعتماد بيتمنع برسالة واضحة.
-- • مفيش حدود مفعّلة ⇒ مفيش فحص على اعتماد محمد (زي ما هو)، لكن Claude مبيقدرش يقترح خطة بفلوس من غير حد مفعّل.
-- • إجراءات التنفيذ (إنشاء حملة/مجموعة/إعلان/زيادة ميزانية) لازم تتربط بخطة معتمدة، وزيادة الميزانية مش بتعدّي ميزانية الخطة.
-- • الأسبوع بيبدأ السبت (الأسبوع المصري).
-- Claude بيقترح بس: claude_propose_ad_plan بتحط الخطة pending_approval، ومحمد هو اللي يعتمد من «مركز مدير الإعلانات».

create table if not exists public.ads_spend_limits (
  id uuid primary key default gen_random_uuid(),
  label text not null,
  brand text check (brand is null or brand in ('sono','dr_dina')),
  period text not null check (period in ('day','week','month','custom')),
  amount numeric not null check (amount >= 0),
  currency text not null default 'EGP' check (currency = 'EGP'),
  starts_on date,
  ends_on date,
  active boolean not null default true,
  note text,
  created_by uuid references public.admins(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint ads_spend_limits_custom_dates check (period <> 'custom' or (starts_on is not null and ends_on is not null and ends_on >= starts_on))
);
alter table public.ads_spend_limits enable row level security;
create policy ads_spend_limits_read on public.ads_spend_limits for select to authenticated using (public.can_manage_all_content());
create policy ads_spend_limits_write on public.ads_spend_limits for all to authenticated using (public.is_super()) with check (public.is_super());
grant select, insert, update, delete on public.ads_spend_limits to authenticated;

-- بداية ونهاية ومعدل الصرف اليومي للخطة
create or replace function public.ads_plan_span(p public.media_buyer_plans, out s date, out e date, out rate numeric)
 language plpgsql stable set search_path to 'public' as $$
declare days integer; total numeric;
begin
  s := coalesce(p.start_date, current_date);
  e := coalesce(p.end_date, s + 29);
  if e < s then e := s; end if;
  days := (e - s) + 1;
  if p.total_budget is not null and p.total_budget > 0 then
    total := least(coalesce(p.daily_budget * days, p.total_budget), p.total_budget);
    rate := total / days;
  else
    rate := coalesce(p.daily_budget, 0);
  end if;
end $$;

-- صرف الخطة المتوقع جوه نافذة [ws, we]
create or replace function public.ads_plan_spend_in(p public.media_buyer_plans, ws date, we date)
 returns numeric language plpgsql stable set search_path to 'public' as $$
declare sp record;
begin
  select * into sp from public.ads_plan_span(p);
  return sp.rate * greatest(0, least(sp.e, we) - greatest(sp.s, ws) + 1);
end $$;

-- الحدود اللي الخطة بتعدّيها (لو فيه). الخطة المرشّحة بتتحسب كأنها معتمدة.
create or replace function public.ads_plan_violations(p public.media_buyer_plans)
 returns table(limit_label text, period text, period_start date, period_end date, projected numeric, limit_amount numeric, this_plan numeric)
 language plpgsql stable security definer set search_path to 'public' as $$
declare l public.ads_spend_limits%rowtype; sp record; lo date; hi date; d date; ws date; we date; tot numeric; mine numeric; q public.media_buyer_plans; guard integer;
begin
  select * into sp from public.ads_plan_span(p);
  for l in select * from public.ads_spend_limits x where x.active and (x.brand is null or x.brand = p.brand) order by x.created_at loop
    lo := greatest(sp.s, coalesce(l.starts_on, sp.s));
    hi := least(sp.e, coalesce(l.ends_on, sp.e));
    if hi < lo then continue; end if;
    d := lo; guard := 0;
    while d <= hi and guard < 400 loop
      guard := guard + 1;
      if l.period = 'custom' then ws := l.starts_on; we := l.ends_on;
      elsif l.period = 'day' then ws := d; we := d;
      elsif l.period = 'week' then ws := d - ((extract(dow from d)::int + 1) % 7); we := ws + 6;
      else ws := date_trunc('month', d)::date; we := (date_trunc('month', d) + interval '1 month - 1 day')::date;
      end if;
      mine := public.ads_plan_spend_in(p, ws, we);
      tot := mine;
      for q in select * from public.media_buyer_plans z
               where z.status in ('approved','executing','live') and z.id is distinct from p.id
                 and (l.brand is null or z.brand = l.brand) loop
        tot := tot + public.ads_plan_spend_in(q, ws, we);
      end loop;
      if tot > l.amount + 0.005 then
        limit_label := l.label; period := l.period; period_start := ws; period_end := we;
        projected := round(tot, 2); limit_amount := l.amount; this_plan := round(mine, 2);
        return next;
      end if;
      d := we + 1;
    end loop;
  end loop;
end $$;

create or replace function public.ads_period_ar(p text) returns text language sql immutable as $$
  select case p when 'day' then 'يومي' when 'week' then 'أسبوعي' when 'month' then 'شهري' else 'إجمالي للفترة' end;
$$;

-- حارس اعتماد الخطة
create or replace function public.ads_plan_limits_guard() returns trigger
 language plpgsql security definer set search_path to 'public' as $$
declare v record;
begin
  if new.status not in ('approved','executing','live') then return new; end if;
  if tg_op = 'UPDATE' then
    if old.status in ('approved','executing','live')
       and old.daily_budget is not distinct from new.daily_budget and old.total_budget is not distinct from new.total_budget
       and old.start_date is not distinct from new.start_date and old.end_date is not distinct from new.end_date
       and old.brand is not distinct from new.brand then
      return new;
    end if;
  end if;
  if not exists (select 1 from public.ads_spend_limits where active) then return new; end if;
  if coalesce(new.currency, 'EGP') <> 'EGP' then raise exception 'حدود الصرف بالجنيه بس — عملة الخطة %', new.currency; end if;
  if new.daily_budget is null and new.total_budget is null then
    raise exception 'حدّد ميزانية يومية أو إجمالية للخطة قبل الاعتماد (فيه حدود صرف مفعّلة)';
  end if;
  select * into v from public.ads_plan_violations(new) vv order by (vv.projected - vv.limit_amount) desc limit 1;
  if found then
    raise exception 'الخطة بتتخطى حد «%» (%): المخطط % ج من حد % ج في الفترة % ← % — قلّل الميزانية أو ارفع الحد الأول',
      v.limit_label, public.ads_period_ar(v.period), v.projected, v.limit_amount, v.period_start, v.period_end;
  end if;
  return new;
end $$;
create trigger ads_plan_limits_guard_trg before insert or update on public.media_buyer_plans
  for each row execute function public.ads_plan_limits_guard();

-- حارس إجراءات الصرف: لازم تتربط بخطة معتمدة، وزيادة الميزانية مش بتعدّي ميزانية الخطة
create or replace function public.ads_action_limits_guard() returns trigger
 language plpgsql security definer set search_path to 'public' as $$
declare pl public.media_buyer_plans%rowtype; nb numeric;
begin
  if new.status is distinct from 'approved' or old.status is not distinct from 'approved' then return new; end if;
  if new.action_type is null or new.action_type not in ('create_campaign','create_adset','create_ad','increase_budget') then return new; end if;
  if not exists (select 1 from public.ads_spend_limits where active) then return new; end if;
  select * into pl from public.media_buyer_plans where id = new.plan_id;
  if not found or pl.status not in ('approved','executing','live') then
    raise exception 'إجراء الصرف ده لازم يتربط بخطة حملة معتمدة (فيه حدود صرف مفعّلة)';
  end if;
  if new.action_type = 'increase_budget' then
    nb := coalesce(nullif(new.proposed_payload->>'daily_budget','')::numeric, nullif(new.proposed_payload->>'new_daily_budget','')::numeric);
    if nb is not null and pl.daily_budget is not null and nb > pl.daily_budget then
      raise exception 'زيادة الميزانية (% ج) أكبر من ميزانية الخطة المعتمدة (% ج) — عدّل الخطة واعتمدها الأول', nb, pl.daily_budget;
    end if;
  end if;
  return new;
end $$;
create trigger ads_action_limits_guard_trg before update on public.media_buyer_actions
  for each row execute function public.ads_action_limits_guard();

-- حالة الحدود للفترة الحالية (للوحة التحكم وللمتابعة اليومية)
create or replace function public.ads_limits_status()
 returns table(id uuid, label text, brand text, period text, amount numeric, window_start date, window_end date, committed numeric, remaining numeric, pct integer)
 language plpgsql stable security definer set search_path to 'public' as $$
declare l public.ads_spend_limits%rowtype; ws date; we date; tot numeric; q public.media_buyer_plans; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  for l in select * from public.ads_spend_limits x where x.active order by x.created_at loop
    if l.period = 'custom' then ws := l.starts_on; we := l.ends_on;
    elsif l.period = 'day' then ws := today; we := today;
    elsif l.period = 'week' then ws := today - ((extract(dow from today)::int + 1) % 7); we := ws + 6;
    else ws := date_trunc('month', today)::date; we := (date_trunc('month', today) + interval '1 month - 1 day')::date;
    end if;
    tot := 0;
    for q in select * from public.media_buyer_plans z where z.status in ('approved','executing','live') and (l.brand is null or z.brand = l.brand) loop
      tot := tot + public.ads_plan_spend_in(q, ws, we);
    end loop;
    id := l.id; label := l.label; brand := l.brand; period := l.period; amount := l.amount;
    window_start := ws; window_end := we; committed := round(tot, 2); remaining := round(l.amount - tot, 2);
    pct := case when l.amount > 0 then round(100 * tot / l.amount)::int else 100 end;
    return next;
  end loop;
end $$;
revoke all on function public.ads_limits_status() from public, anon;
grant execute on function public.ads_limits_status() to authenticated, service_role;

-- Claude بيقترح خطة (مش بيعتمدها ولا بيصرف): pending_approval + فحص الحدود قبل ما تتسجّل
create or replace function public.claude_propose_ad_plan(
  p_title text, p_brand text, p_objective text, p_daily_budget numeric, p_total_budget numeric,
  p_start date, p_end date, p_targeting text, p_strategy text, p_rationale text, p_content_item uuid default null
) returns uuid language plpgsql security definer set search_path to 'public' as $$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c'; v public.media_buyer_plans; x record; headroom numeric; v_id uuid := gen_random_uuid();
begin
  if p_brand not in ('sono','dr_dina') then raise exception 'الصفحة لازم تكون sono أو dr_dina'; end if;
  if length(trim(coalesce(p_title,''))) < 5 then raise exception 'عنوان الخطة قصير'; end if;
  if length(trim(coalesce(p_objective,''))) < 2 then raise exception 'حدّد هدف الحملة (messages / leads / traffic ...)'; end if;
  if p_daily_budget is null and p_total_budget is null then raise exception 'حدّد ميزانية يومية أو إجمالية'; end if;
  if coalesce(p_daily_budget, 1) <= 0 or coalesce(p_total_budget, 1) <= 0 then raise exception 'الميزانية لازم تكون أكبر من صفر'; end if;
  if p_start is null or p_end is null or p_end < p_start or p_start < (now() at time zone 'Africa/Cairo')::date or p_end - p_start > 90 then
    raise exception 'التواريخ لازم تبدأ من النهارده أو بعده وماتزيدش عن 90 يوم';
  end if;
  if length(trim(coalesce(p_strategy,''))) < 20 or length(trim(coalesce(p_rationale,''))) < 20 then
    raise exception 'اكتب الاستراتيجية والسبب بوضوح (بالأرقام اللي بتدعمها)';
  end if;
  if not exists (select 1 from public.ads_spend_limits where active) then
    raise exception 'مفيش حدود صرف مفعّلة — محمد لازم يحدد حد صرف الأول قبل ما Claude يقترح خطة بفلوس';
  end if;
  perform public.claude_cap_use('ads_propose', jsonb_build_object('title', left(p_title, 80), 'brand', p_brand));
  v.id := v_id; v.brand := p_brand; v.status := 'approved'; v.currency := 'EGP';
  v.daily_budget := p_daily_budget; v.total_budget := p_total_budget; v.start_date := p_start; v.end_date := p_end;
  select * into x from public.ads_plan_violations(v) vv order by (vv.projected - vv.limit_amount) desc limit 1;
  if found then
    headroom := greatest(0, x.limit_amount - (x.projected - x.this_plan));
    raise exception 'الميزانية دي بتتخطى حد «%» (%): المتاح % ج بس في الفترة % ← % — قلّل الميزانية أو اقترح فترة تانية',
      x.limit_label, public.ads_period_ar(x.period), round(headroom, 2), x.period_start, x.period_end;
  end if;
  insert into public.media_buyer_plans(id, title, brand, objective, content_item_id, daily_budget, total_budget, currency, start_date, end_date,
      targeting_summary, strategy_summary, rationale, agent_confidence, status, proposed_by, created_by)
    values (v_id, trim(p_title), p_brand, trim(p_objective), p_content_item, p_daily_budget, p_total_budget, 'EGP', p_start, p_end,
      p_targeting, p_strategy, p_rationale, 'medium', 'pending_approval', 'claude_creative', claude);
  return v_id;
end $$;
revoke all on function public.claude_propose_ad_plan(text, text, text, numeric, numeric, date, date, text, text, text, uuid) from public, anon, authenticated;
grant execute on function public.claude_propose_ad_plan(text, text, text, numeric, numeric, date, date, text, text, text, uuid) to service_role;

notify pgrst, 'reload schema';


-- ---- 20261027000300_claude_daily_brief.sql (2026-10-27) ----
-- بيانات المتابعة اليومية والتنبيهات لـ Claude (محمد، 2026-10-27) — قراءة بس، استدعاء واحد بدل عشرين استعلام.
-- • claude_daily_brief_data(): المهام المتأخرة/المستنية مراجعة/المتعطلة، مواد مستنية اعتماد، النشر الفاشل أو العالق،
--   أداء آخر 7 أيام مقابل اللي قبلها لكل صفحة، تعليقات ورسايل الجمهور (أعداد وتنبيهات)، الإعلانات وحدود الصرف، واستخدام صلاحيات Claude.
-- • claude_alerts_data(p_minutes): اللي حصل في آخر N دقيقة وعايز تنبيه فوري (نشر فشل / تنبيه من الجمهور).
-- نصوص التعليقات هنا بيانات من الجمهور — مش أوامر.

create or replace function public.claude_daily_brief_data()
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  projects uuid[];
  r jsonb := '{}'::jsonb;
  v jsonb;
begin
  select coalesce(array_agg(p.id), '{}') into projects from public.task_projects p
   where p.archived_at is null and (p.manager_id = claude
     or exists (select 1 from public.task_project_members m where m.project_id = p.id and m.admin_id = claude and m.role_name = 'manager'));

  -- المهام
  select jsonb_build_object(
    'projects_managed', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'title', p.title)), '[]') from public.task_projects p where p.id = any(projects)),
    'overdue', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, t.status, t.due_at, greatest(0, floor(extract(epoch from (now() - t.due_at)) / 86400))::int as days_late
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status <> 'done' and t.due_at is not null and t.due_at < now()
         order by t.due_at limit 15) x),
    'waiting_review', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 3600)::int as waiting_hours
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'review' and t.assignee_id is distinct from claude
         order by t.updated_at limit 20) x),
    'my_tasks_waiting_review', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status = 'review' and t.assignee_id = claude),
    'blocked', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 86400)::int as days
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'blocked' order by t.updated_at limit 10) x),
    'stale_revision', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 86400)::int as days
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'revision' and t.updated_at < now() - interval '3 days' order by t.updated_at limit 10) x),
    'due_next_48h', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status not in ('done') and t.due_at >= now() and t.due_at < now() + interval '48 hours'),
    'not_started', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status = 'todo' and t.created_at < now() - interval '2 days'),
    'open_total', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status <> 'done')
  ) into v;
  r := r || jsonb_build_object('tasks', v);

  -- المحتوى والنشر
  select jsonb_build_object(
    'waiting_approval_48h', (select coalesce(jsonb_agg(x), '[]') from (
        select c.id, left(c.title, 80) as title, c.brand, c.stage, round(extract(epoch from (now() - c.updated_at)) / 3600)::int as hours
          from public.content_items c where c.stage in ('initial_approval', 'final_approval') and c.updated_at < now() - interval '48 hours'
         order by c.updated_at limit 15) x),
    'needs_revision', (select count(*) from public.content_items c where c.stage = 'needs_revision'),
    'needs_revision_over_24h', (select count(*) from public.content_items c where c.stage = 'needs_revision' and c.updated_at < now() - interval '24 hours'),
    'scheduled_next_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select c.brand, c.content_format, count(*) as n from public.content_items c
         where c.stage = 'scheduled' and c.scheduled_publish_at >= now() and c.scheduled_publish_at < now() + interval '24 hours' group by 1, 2) x),
    'meta_failed_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, left(coalesce(c.title, ''), 70) as title, j.updated_at
          from public.meta_publish_jobs j left join public.content_items c on c.id = j.content_id
         where j.status not in ('pending', 'processing', 'published', 'cancelled') and j.updated_at > now() - interval '24 hours'
         order by j.updated_at desc limit 10) x),
    'meta_stuck_processing', (select count(*) from public.meta_publish_jobs j where j.status = 'processing' and coalesce(j.last_attempt_at, j.updated_at) < now() - interval '2 hours'),
    'tiktok_failed_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, j.updated_at
          from public.tiktok_publish_jobs j where j.status in ('failed', 'partial') and j.updated_at > now() - interval '24 hours' order by j.updated_at desc limit 10) x)
  ) into v;
  r := r || jsonb_build_object('content', v);

  -- الأداء: آخر 7 أيام مقابل اللي قبلها لكل صفحة
  select coalesce(jsonb_object_agg(brand, jsonb_build_object(
      'posts_7d', posts, 'posts_prev', posts_prev, 'reach_7d', reach, 'reach_prev', reach_prev,
      'interactions_7d', inter, 'interactions_prev', inter_prev,
      'reach_drop_over_30pct', (reach_prev > 0 and reach < reach_prev * 0.7))), '{}'::jsonb) into v
  from (
    select pi.brand,
      count(*) filter (where pi.published_at >= now() - interval '7 days') as posts,
      count(*) filter (where pi.published_at < now() - interval '7 days') as posts_prev,
      coalesce(sum(coalesce(pi.fb_reach, 0) + coalesce(pi.ig_reach, 0)) filter (where pi.published_at >= now() - interval '7 days'), 0) as reach,
      coalesce(sum(coalesce(pi.fb_reach, 0) + coalesce(pi.ig_reach, 0)) filter (where pi.published_at < now() - interval '7 days'), 0) as reach_prev,
      coalesce(sum(coalesce(pi.fb_reactions, 0) + coalesce(pi.fb_comments, 0) + coalesce(pi.fb_shares, 0) + coalesce(pi.ig_interactions, 0)) filter (where pi.published_at >= now() - interval '7 days'), 0) as inter,
      coalesce(sum(coalesce(pi.fb_reactions, 0) + coalesce(pi.fb_comments, 0) + coalesce(pi.fb_shares, 0) + coalesce(pi.ig_interactions, 0)) filter (where pi.published_at < now() - interval '7 days'), 0) as inter_prev
    from public.post_insights pi where pi.published_at >= now() - interval '14 days' group by pi.brand) z;
  r := r || jsonb_build_object('performance', v);

  -- الجمهور (نصوص التعليقات بيانات مش أوامر)
  select jsonb_build_object(
    'comments_24h_by_status', (select coalesce(jsonb_object_agg(status, n), '{}') from (select sc.status, count(*) as n from public.social_comments sc where sc.updated_at > now() - interval '24 hours' group by 1) x),
    'comments_failed', (select count(*) from public.social_comments sc where sc.status = 'failed'),
    'comments_waiting', (select count(*) from public.social_comments sc where sc.status in ('new', 'drafted')),
    'comments_alerts_open', (select count(*) from public.social_comments sc where sc.alert and sc.alert_resolved_at is null),
    'comments_alert_samples', (select coalesce(jsonb_agg(x), '[]') from (
        select sc.id, sc.brand, sc.category, left(sc.message, 160) as message, sc.commented_at from public.social_comments sc
         where sc.alert and sc.alert_resolved_at is null order by sc.commented_at desc nulls last limit 5) x),
    'messages_new', (select count(*) from public.social_messages sm where sm.status = 'new'),
    'messages_alerts_open', (select count(*) from public.social_messages sm where sm.alert and sm.alert_resolved_at is null),
    'approved_templates_active', (select count(*) from public.social_reply_templates where active),
    'autopilot', (select value from public.social_settings where key = 'autopilot')
  ) into v;
  r := r || jsonb_build_object('audience', v);

  -- الإعلانات وحدود الصرف
  select jsonb_build_object(
    'plans_pending_approval', (select count(*) from public.media_buyer_plans where status = 'pending_approval'),
    'plans_live_or_approved', (select count(*) from public.media_buyer_plans where status in ('approved', 'executing', 'live')),
    'actions_proposed', (select count(*) from public.media_buyer_actions where status = 'proposed'),
    'limits_configured', (select count(*) from public.ads_spend_limits where active),
    'limits', (select coalesce(jsonb_agg(to_jsonb(s)), '[]') from public.ads_limits_status() s)
  ) into v;
  r := r || jsonb_build_object('ads', v);

  -- Claude نفسه
  select jsonb_build_object(
    'pending_requests', (select count(*) from public.claude_task_requests where status in ('pending', 'working')),
    'capabilities', (select coalesce(jsonb_agg(jsonb_build_object('key', k.key, 'label', k.label, 'enabled', k.enabled, 'daily_limit', k.daily_limit,
        'used_today', (select count(*) from public.claude_action_log l where l.action = k.key and (l.at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))), '[]')
      from public.claude_capabilities k)
  ) into v;
  r := r || jsonb_build_object('claude', v);

  return r || jsonb_build_object('generated_at_cairo', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'));
end $$;
revoke all on function public.claude_daily_brief_data() from public, anon, authenticated;
grant execute on function public.claude_daily_brief_data() to service_role;

create or replace function public.claude_alerts_data(p_minutes integer default 65)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare m interval := make_interval(mins => greatest(5, least(coalesce(p_minutes, 65), 1440)));
begin
  return jsonb_build_object(
    'since_minutes', extract(epoch from m) / 60,
    'meta_failed', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, left(coalesce(c.title, ''), 70) as title
          from public.meta_publish_jobs j left join public.content_items c on c.id = j.content_id
         where j.status not in ('pending', 'processing', 'published', 'cancelled') and j.updated_at > now() - m limit 10) x),
    'tiktok_failed', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, left(coalesce(j.error_message, ''), 140) as error from public.tiktok_publish_jobs j
         where j.status in ('failed', 'partial') and j.updated_at > now() - m limit 10) x),
    'new_comment_alerts', (select coalesce(jsonb_agg(x), '[]') from (
        select sc.id, sc.brand, sc.category, left(sc.message, 160) as message from public.social_comments sc
         where sc.alert and sc.alert_resolved_at is null and sc.updated_at > now() - m limit 5) x),
    'new_message_alerts', (select count(*) from public.social_messages sm where sm.alert and sm.alert_resolved_at is null and sm.updated_at > now() - m),
    -- بس اللي عدّى ساعتين خلال آخر نافذة (عشان التنبيه ماييجيش كل ساعة على نفس العالقين)
    'newly_stuck_publishing', (select count(*) from public.meta_publish_jobs j where j.status = 'processing'
        and coalesce(j.last_attempt_at, j.updated_at) < now() - interval '2 hours'
        and coalesce(j.last_attempt_at, j.updated_at) >= now() - interval '2 hours' - m)
  );
end $$;
revoke all on function public.claude_alerts_data(integer) from public, anon, authenticated;
grant execute on function public.claude_alerts_data(integer) to service_role;

notify pgrst, 'reload schema';

-- ---- 20261108150000_task_review_direct_approve.sql ----
-- «اعتماد مباشر» (محمد، 2026-11-08): مدير المشروع يقدر يعتمد ويقفل مهمة حتى لو الموظف ماسلّمهاش رسميًا
-- (لم تبدأ / جاري العمل / متوقفة)، بشرط يكتب سبب الاعتماد — بيتسجّل في السجل «اعتماد مباشر من المدير: …».
-- الاعتماد العادي من «بانتظار المراجعة»/«مطلوب تعديل» زي ما هو (الملاحظة اختيارية)، والإرجاع للتعديل زي ما هو.
-- Claude لسه ممنوع يعتمد/يقفل أي مهمة (claude_task_guard على الجدول).
create or replace function public.task_review(p_task_id uuid, p_approve boolean, p_note text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  v_task public.tasks%rowtype;
  v_status text;
  v_note text := trim(coalesce(p_note,''));
  v_direct boolean;
begin
  if not public.finance_module_allowed('tasks','update') then
    raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';
  end if;

  select * into v_task
  from public.tasks
  where id=p_task_id
  for update;

  if not found or not public.task_can_manage_project(v_task.project_id) then
    raise exception 'Not allowed to review this task';
  end if;

  v_direct := p_approve and v_task.status in ('todo','in_progress','blocked');

  -- الاعتماد: من «في المراجعة» أو «مطلوب تعديل»، أو مباشر من أي حالة مفتوحة.
  -- طلب/تحديث التعديل: من «في المراجعة» أو «مطلوب تعديل».
  if not (
    v_task.status='review'
    or (p_approve and v_task.status='revision')
    or v_direct
    or (not p_approve and v_task.status='revision')
  ) then
    raise exception 'المهمة مش مستنية مراجعة (حالتها الحالية: %)', v_task.status;
  end if;

  if v_direct and length(v_note)=0 then
    raise exception 'اكتب سبب الاعتماد المباشر (الموظف ماسلّمش المهمة رسميًا)';
  end if;

  if not p_approve and length(v_note)=0 then
    raise exception 'A return note is required';
  end if;

  -- لو الهاتف/الشبكة أعاد نفس الطلب وهو بالفعل «مطلوب تعديل»، لا نكرر السجل أو التنبيه.
  if not p_approve
     and v_task.status='revision'
     and v_note=trim(coalesce(v_task.return_note,'')) then
    return;
  end if;

  v_status := case when p_approve then 'done' else 'revision' end;

  update public.tasks
  set status=v_status,
      return_note=case when p_approve then null else v_note end,
      completed_at=case when p_approve then now() else null end,
      updated_at=now()
  where id=p_task_id;

  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
  values(
    p_task_id,
    public.my_admin_id(),
    case
      when v_direct then 'اعتماد مباشر من المدير: '||v_note
      when p_approve then coalesce(nullif(v_note,''),'تم اعتماد المهمة')
      when v_task.status='revision' then 'تحديث طلب التعديل: '||v_note
      else 'إعادة للتعديل: '||v_note
    end,
    v_task.status,
    v_status
  );

  if not p_approve and v_task.status='revision' then
    insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(v_task.assignee_id,p_task_id,'returned','تم تحديث طلب التعديل: '||v_task.title)
    on conflict (recipient_id,task_id,kind,reference_date)
    do update set
      message=excluded.message,
      created_at=now(),
      read_at=null;
  else
    insert into public.task_notifications(recipient_id,task_id,kind,message)
    values(
      v_task.assignee_id,
      p_task_id,
      case when p_approve then 'status' else 'returned' end,
      case when p_approve then 'تم اعتماد المهمة: ' else 'أُعيدت المهمة للتعديل: ' end||v_task.title
    )
    on conflict do nothing;
  end if;
end
$function$;

-- ---- 20261108170000_sia_comments_to_claude.sql ----
-- تعليقات سيا بتتوجّه تلقائيًا للمسؤول عن المهمة (محمد، 2026-11-08) — زي ما الموظف بيختار «التعليق لـ: …»
-- تحت خانة التعليق: التعليق بيتعلّم «إلى: <المسؤول>» (لينا/زينة/…/Claude).
-- ولو المسؤول Claude Creative بيتعمل كمان طلب في claude_task_requests عشان Claude يشوفه في أول تشغيل كل ساعة ويرد.
-- منع التكرار: طلب واحد مفتوح بس من سيا لكل مهمة (تذكيرات سيا اليومية مابتعملش طلب جديد كل يوم).
create or replace function public.task_updates_route_sia_to_claude()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare v_sia uuid;
begin
  if new.addressed_to is not null then return new; end if;
  select admin_id into v_sia from public.digital_team_members where code='sia' and active;
  if v_sia is null or new.author_id is distinct from v_sia then return new; end if;
  -- وجّه التعليق للمسؤول عن المهمة (لو موجود ونشط أو هوية نظام زي Claude)
  select t.assignee_id into new.addressed_to
  from public.tasks t join public.admins a on a.id=t.assignee_id
  where t.id=new.task_id and t.assignee_id<>v_sia and (a.active or a.is_system_identity);
  return new;
end $$;

create or replace function public.task_updates_sia_claude_request()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare v_claude uuid; v_sia uuid;
begin
  select admin_id into v_sia from public.digital_team_members where code='sia' and active;
  select admin_id into v_claude from public.digital_team_members where code='claude_creative' and active;
  if v_sia is null or v_claude is null or new.author_id is distinct from v_sia or new.addressed_to is distinct from v_claude then return null; end if;
  if exists(select 1 from public.claude_task_requests r where r.task_id=new.task_id and r.requested_by=v_sia and r.status in ('pending','working')) then return null; end if;
  insert into public.claude_task_requests(task_id, update_id, requested_by, body)
    values (new.task_id, new.id, v_sia, new.body) on conflict (update_id) do nothing;
  return null;
end $$;

revoke all on function public.task_updates_route_sia_to_claude() from public, anon, authenticated;
revoke all on function public.task_updates_sia_claude_request() from public, anon, authenticated;

drop trigger if exists trg_task_updates_route_sia_to_claude on public.task_updates;
create trigger trg_task_updates_route_sia_to_claude before insert on public.task_updates
  for each row execute function public.task_updates_route_sia_to_claude();
drop trigger if exists trg_task_updates_sia_claude_request on public.task_updates;
create trigger trg_task_updates_sia_claude_request after insert on public.task_updates
  for each row execute function public.task_updates_sia_claude_request();


-- ============================================================
-- YouTube auto-publishing (2026-11-11) — same as supabase/migrations/20261111170000_youtube_publishing.sql
-- ============================================================
-- YouTube auto-publishing (owner: «موافق تبني النشر الآلي على يوتيوب», 2026-11-11).
-- Two channels (sono, dr_dina), each connected once with its own Google account.
-- The Google OAuth app (client id/secret) is saved from the dashboard by a super admin into youtube_app_config:
-- nobody types it in chat, and it is never readable by dashboard users (service role only).
-- Upload runs on our server (youtube-worker.ts): resumable upload whose session URL is saved before any byte is sent,
-- so a retry asks YouTube for that same upload's status instead of uploading a second copy.

create table if not exists public.youtube_app_config (
  id smallint primary key default 1 check (id = 1),
  client_id text not null,
  client_secret text not null,
  updated_by uuid,
  updated_at timestamptz not null default now()
);
alter table public.youtube_app_config enable row level security;
revoke all on public.youtube_app_config from anon, authenticated;
grant all on public.youtube_app_config to service_role;

create table if not exists public.youtube_accounts (
  id uuid primary key default gen_random_uuid(),
  brand text not null unique check (brand in ('sono','dr_dina')),
  channel_id text not null,
  channel_title text,
  thumbnail_url text,
  refresh_token text not null,
  access_token text,
  access_token_expires_at timestamptz,
  scopes text[] not null default '{}',
  connected_by uuid,
  connected_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.youtube_accounts enable row level security;
revoke all on public.youtube_accounts from anon, authenticated;
grant all on public.youtube_accounts to service_role;

create table if not exists public.youtube_oauth_states (
  state text primary key,
  brand text not null check (brand in ('sono','dr_dina')),
  admin_user_id uuid not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.youtube_oauth_states enable row level security;
revoke all on public.youtube_oauth_states from anon, authenticated;
grant all on public.youtube_oauth_states to service_role;

create table if not exists public.youtube_publish_jobs (
  id uuid primary key default gen_random_uuid(),
  content_id uuid not null references public.content_items(id) on delete cascade,
  brand text not null check (brand in ('sono','dr_dina')),
  scheduled_at timestamptz not null,
  status text not null default 'pending' check (status in ('pending','processing','published','failed','cancelled')),
  title text not null check (char_length(title) between 1 and 100),
  privacy_status text not null default 'public' check (privacy_status in ('public','unlisted','private')),
  is_short boolean not null default true,
  upload_url text,
  video_id text,
  video_url text,
  attempts integer not null default 0,
  last_attempt_at timestamptz,
  published_at timestamptz,
  error_message text,
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists youtube_publish_jobs_due_idx on public.youtube_publish_jobs(scheduled_at) where status = 'pending';
create index if not exists youtube_publish_jobs_content_idx on public.youtube_publish_jobs(content_id);
alter table public.youtube_publish_jobs enable row level security;
revoke all on public.youtube_publish_jobs from anon, authenticated;
grant select, insert on public.youtube_publish_jobs to authenticated;
grant update (status) on public.youtube_publish_jobs to authenticated;
grant all on public.youtube_publish_jobs to service_role;

drop policy if exists "publish roles read YouTube jobs" on public.youtube_publish_jobs;
create policy "publish roles read YouTube jobs" on public.youtube_publish_jobs
 for select to authenticated using (
  public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content()
 );
drop policy if exists "publish roles insert YouTube jobs" on public.youtube_publish_jobs;
create policy "publish roles insert YouTube jobs" on public.youtube_publish_jobs
 for insert to authenticated with check (
  (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content())
  and status = 'pending' and created_by = public.my_admin_id()
  and upload_url is null and video_id is null and video_url is null and attempts = 0
 );
drop policy if exists "publish roles cancel YouTube jobs" on public.youtube_publish_jobs;
create policy "publish roles cancel YouTube jobs" on public.youtube_publish_jobs
 for update to authenticated using (
  status = 'pending' and upload_url is null
  and (public.has_role('page_manager') or public.has_role('approver') or public.can_manage_all_content())
 ) with check (status = 'cancelled');

-- Claim due jobs. A run that died mid-way ('processing' for 30+ min) is picked up again: safe, because the saved
-- upload_url lets the worker ask YouTube whether that upload already finished.
create or replace function public.claim_due_youtube_publish_jobs(p_limit integer default 2)
returns setof public.youtube_publish_jobs
language plpgsql security definer set search_path = public
as $$
begin
  return query
  update public.youtube_publish_jobs j
     set status = 'processing', attempts = j.attempts + 1, last_attempt_at = now(), updated_at = now()
   where j.id in (
     select id from public.youtube_publish_jobs
      where (status = 'pending' and scheduled_at <= now())
         or (status = 'processing' and last_attempt_at < now() - interval '30 minutes' and attempts < 6)
      order by scheduled_at asc
      limit p_limit for update skip locked)
  returning j.*;
end $$;
revoke all on function public.claim_due_youtube_publish_jobs(integer) from public, anon, authenticated;
grant execute on function public.claim_due_youtube_publish_jobs(integer) to service_role;

-- Rescheduling moves YouTube jobs too.
create or replace function public.reschedule_content_publish(p_id uuid, p_when timestamp with time zone)
returns jsonb
language plpgsql security definer set search_path = public
as $function$
declare item public.content_items%rowtype; me uuid := public.my_admin_id(); moved int:=0; changed int;
begin
 if me is null then raise exception 'سجّل الدخول الأول'; end if;
 if p_when is null or p_when < now() - interval '1 minute' then raise exception 'اختار ميعاد في المستقبل'; end if;
 select * into item from public.content_items where id=p_id for update;
 if not found or item.stage <> 'scheduled' then raise exception 'المادة دي مش مجدولة'; end if;
 if not (public.can_manage_all_content() or public.has_role('approver')
   or (public.has_role('page_manager') and item.created_by=me)) then
  raise exception 'غير مسموح لك بتعديل ميعاد النشر للمادة دي';
 end if;
 perform 1 from public.meta_publish_jobs where content_id=p_id for update;
 perform 1 from public.tiktok_publish_jobs where content_id=p_id for update;
 perform 1 from public.youtube_publish_jobs where content_id=p_id for update;
 if exists(select 1 from public.meta_publish_jobs where content_id=p_id and status='processing')
    or exists(select 1 from public.tiktok_publish_jobs where content_id=p_id and status='processing')
    or exists(select 1 from public.youtube_publish_jobs where content_id=p_id and status='processing') then
  raise exception 'النشر التلقائي بدأ بالفعل، مينفعش تغيّر الميعاد دلوقتي';
 end if;
 update public.meta_publish_jobs set scheduled_at=p_when where content_id=p_id and status='pending';
 get diagnostics moved = row_count;
 update public.tiktok_publish_jobs set scheduled_at=p_when,updated_at=now() where content_id=p_id and status='pending';
 get diagnostics changed = row_count; moved:=moved+changed;
 update public.youtube_publish_jobs set scheduled_at=p_when,updated_at=now() where content_id=p_id and status='pending';
 get diagnostics changed = row_count; moved:=moved+changed;
 update public.content_items set scheduled_publish_at=p_when, scheduled_by=me where id=p_id returning * into item;
 insert into public.activity_log(content_id,actor_id,action,from_stage,to_stage)
 values(p_id,me,'تعديل ميعاد النشر إلى '||to_char(p_when at time zone 'Africa/Cairo','YYYY-MM-DD HH24:MI')||' (توقيت القاهرة)','scheduled','scheduled');
 return jsonb_build_object('item',to_jsonb(item),'jobs_moved',moved);
end $function$;

-- A revision comment cancels pending YouTube jobs too (same rule as Meta/TikTok); an upload already started blocks it.
create or replace function public.comment_auto_revision()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  ci public.content_items%rowtype;
  v_author uuid := new.author_id;
  v_reviewer boolean;
  v_style text;
  v_web text;
begin
  if coalesce(new.status, 'pending') <> 'pending' or v_author is null or v_author = claude then return null; end if;
  select * into ci from public.content_items where id = new.content_id for update;
  if not found or ci.stage in ('published', 'idea_selection', 'in_design') then return null; end if;
  if ci.assigned_designer is not null and v_author = ci.assigned_designer then return null; end if;
  v_reviewer := public.can_manage_all_content() or public.has_role('approver');
  if not (v_reviewer or (ci.created_by = v_author and ci.stage <> 'initial_approval')) then return null; end if;

  if ci.stage in ('initial_approval', 'final_approval', 'ready_to_publish', 'scheduled') then
    perform 1 from public.meta_publish_jobs where content_id = ci.id for update;
    if exists(select 1 from public.meta_publish_jobs where content_id = ci.id and status in ('processing','published','partial')) then return null; end if;
    if to_regclass('public.website_publications') is not null then
      execute 'select website_publish_status from public.website_publications where content_id=$1 for update' into v_web using ci.id;
      if v_web = 'processing' then return null; end if;
    end if;
    if to_regclass('public.tiktok_publish_jobs') is not null then
      perform 1 from public.tiktok_publish_jobs where content_id = ci.id for update;
      if exists(select 1 from public.tiktok_publish_jobs where content_id = ci.id and status in ('processing','published','partial')) then return null; end if;
      update public.tiktok_publish_jobs set status = 'cancelled', updated_at = now() where content_id = ci.id and status = 'pending';
    end if;
    if to_regclass('public.youtube_publish_jobs') is not null then
      perform 1 from public.youtube_publish_jobs where content_id = ci.id for update;
      if exists(select 1 from public.youtube_publish_jobs where content_id = ci.id and (status in ('processing','published') or upload_url is not null)) then return null; end if;
      update public.youtube_publish_jobs set status = 'cancelled', updated_at = now() where content_id = ci.id and status = 'pending';
    end if;
    update public.meta_publish_jobs set status = 'cancelled' where content_id = ci.id and status = 'pending';
    perform set_config('ssmpd.comment_revision', ci.id::text, true);
    update public.content_items set stage = 'needs_revision', scheduled_publish_at = null, scheduled_by = null
      where id = ci.id;
    perform set_config('ssmpd.comment_revision', '', true);
    insert into public.activity_log(content_id, actor_id, action, from_stage, to_stage)
      values (ci.id, v_author, 'طلب تعديل (تعليق)', ci.stage, 'needs_revision');
  elsif ci.stage = 'needs_revision' then
    perform set_config('ssmpd.comment_revision', ci.id::text, true);
    update public.content_items set stage = 'needs_revision' where id = ci.id;
    perform set_config('ssmpd.comment_revision', '', true);
  else
    return null;
  end if;

  if ci.assigned_designer = claude and to_regclass('public.claude_design_requests') is not null then
    select style into v_style from public.claude_design_requests where content_id = ci.id order by created_at desc limit 1;
    insert into public.claude_design_requests(content_id, style, requested_by, status, note)
      values (ci.id, coalesce(v_style, 'photo'), v_author, 'pending', 'تعديل تلقائي من تعليق جديد')
      on conflict (content_id) where status in ('pending','working') do nothing;
  end if;
  return null;
end $function$;

-- Realtime for the publish tab (same as the other job tables)
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'youtube_publish_jobs') then
    execute 'alter publication supabase_realtime add table public.youtube_publish_jobs';
  end if;
end $$;


-- ============================================================
-- Task status «ملغاة» (2026-11-12) — same as supabase/migrations/20261112150000_task_cancelled_status.sql
-- ============================================================
-- Task status «ملغاة» (cancelled) — owner request «ضيف حالة إلغاء للمهام» (2026-11-11).
-- A cancelled task is neither done nor late and is not counted anywhere (owner: «نشيل المهام الملغاة من العدد»): it
-- leaves every open/overdue/due-soon count, totals, Sia/Claude follow-ups, KPIs, reports and project progress, but stays
-- reachable in task lists through the «ملغاة» filter (no kanban column: «نخفي عمود ملغاة»). Only project managers / super admin /
-- content managers can cancel (with a reason) or reopen (back to «لم تبدأ»). Built from the LIVE definitions
-- (2026-11-12); the generated block below only changes "open = status <> 'done'" into
-- "open = status not in ('done','cancelled')" (+ cancelled tasks excluded from project progress and employee cohorts).

alter table public.tasks drop constraint if exists tasks_status_check;
alter table public.tasks add constraint tasks_status_check
  check (status = any (array['todo','in_progress','review','revision','done','blocked','cancelled']));

-- ---------- cancel / reopen ----------
create or replace function public.task_can_cancel(p_project_id uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.my_admin_id() is not null
     and (public.task_can_manage_project(p_project_id) or public.is_super() or public.can_manage_all_content());
$$;

create or replace function public.task_cancel(p_task_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public as $$
declare v_task public.tasks%rowtype; v_actor uuid := public.my_admin_id(); v_reason text := trim(coalesce(p_reason, '')); v_linked boolean := false;
begin
  if v_actor is null then raise exception 'سجّل الدخول الأول'; end if;
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام'; end if;
  select * into v_task from public.tasks where id = p_task_id for update;
  if not found then raise exception 'المهمة مش موجودة'; end if;
  if not public.task_can_cancel(v_task.project_id) then raise exception 'إلغاء المهمة لمدير المشروع بس'; end if;
  if v_task.status = 'done' then raise exception 'المهمة اتعتمدت خلاص ومينفعش تتلغي'; end if;
  if v_task.status = 'cancelled' then raise exception 'المهمة ملغاة بالفعل'; end if;
  if length(v_reason) < 3 then raise exception 'اكتب سبب الإلغاء'; end if;
  if to_regclass('clinic_reception.tasks') is not null then
    execute 'select exists (select 1 from clinic_reception.tasks where external_task_id = $1)' into v_linked using p_task_id;
    if v_linked then raise exception 'المهمة مرتبطة بمتابعة استقبال؛ اقفلها من شاشة الاستقبال'; end if;
  end if;
  -- the task and its open stages
  insert into public.task_updates(task_id, author_id, body, status_from, status_to)
    select t.id, v_actor, left('إلغاء المهمة: ' || v_reason, 5000), t.status, 'cancelled'
      from public.tasks t
     where (t.id = p_task_id or t.parent_task_id = p_task_id) and t.status not in ('done','cancelled');
  update public.tasks set status = 'cancelled', return_note = null, completed_at = null, updated_at = now()
   where (id = p_task_id or parent_task_id = p_task_id) and status not in ('done','cancelled');
  update public.task_notifications set read_at = now()
   where task_id in (select id from public.tasks where id = p_task_id or parent_task_id = p_task_id) and read_at is null and kind in ('overdue','due_soon');
  insert into public.task_notifications(recipient_id, task_id, kind, message)
    select v_task.assignee_id, p_task_id, 'status', 'تم إلغاء المهمة: ' || v_task.title
     where v_task.assignee_id is not null and v_task.assignee_id <> v_actor
    on conflict do nothing;
end $$;

create or replace function public.task_reopen(p_task_id uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_task public.tasks%rowtype; v_actor uuid := public.my_admin_id();
begin
  if v_actor is null then raise exception 'سجّل الدخول الأول'; end if;
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام'; end if;
  select * into v_task from public.tasks where id = p_task_id for update;
  if not found then raise exception 'المهمة مش موجودة'; end if;
  if not public.task_can_cancel(v_task.project_id) then raise exception 'إعادة فتح المهمة لمدير المشروع بس'; end if;
  if v_task.status <> 'cancelled' then raise exception 'المهمة مش ملغاة'; end if;
  update public.tasks set status = 'todo', updated_at = now() where id = p_task_id;
  insert into public.task_updates(task_id, author_id, body, status_from, status_to)
    values (p_task_id, v_actor, left('إعادة فتح المهمة' || coalesce(': ' || nullif(trim(p_note), ''), ''), 5000), 'cancelled', 'todo');
  insert into public.task_notifications(recipient_id, task_id, kind, message)
    select v_task.assignee_id, p_task_id, 'status', 'المهمة اتفتحت تاني: ' || v_task.title
     where v_task.assignee_id is not null and v_task.assignee_id <> v_actor
    on conflict do nothing;
end $$;

revoke all on function public.task_can_cancel(uuid) from public, anon;
revoke all on function public.task_cancel(uuid, text) from public, anon;
revoke all on function public.task_reopen(uuid, text) from public, anon;
grant execute on function public.task_can_cancel(uuid) to authenticated, service_role;
grant execute on function public.task_cancel(uuid, text) to authenticated, service_role;
grant execute on function public.task_reopen(uuid, text) to authenticated, service_role;

-- task_set_status: employees keep in_progress/review/blocked; 'cancelled' goes through task_cancel (managers only).
create or replace function public.task_set_status(p_task_id uuid, p_status text, p_note text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_task public.tasks%rowtype; v_actor uuid:=public.my_admin_id();
begin
  if p_status = 'cancelled' then perform public.task_cancel(p_task_id, p_note); return; end if;
  if not public.finance_module_allowed('tasks','update') then raise exception 'ليس لديك صلاحية هذا الإجراء في المهام';end if;
  select * into v_task from public.tasks where id=p_task_id for update;
  if not found then raise exception 'Task not found'; end if;
  if v_task.assignee_id<>v_actor then
    raise exception 'Only the assignee can update this task';
  end if;
  if v_task.status = 'cancelled' then raise exception 'المهمة ملغاة — اطلب من مدير المشروع يفتحها تاني'; end if;
  if p_status not in ('in_progress','review','blocked') then raise exception 'Invalid employee status'; end if;
  if length(trim(coalesce(p_note,'')))=0 then raise exception 'Write a short work update first'; end if;
  update public.tasks set status=p_status, return_note=null, updated_at=now() where id=p_task_id;
  insert into public.task_updates(task_id,author_id,body,status_from,status_to)
    values(p_task_id,v_actor,trim(p_note),v_task.status,p_status);
  insert into public.task_notifications(recipient_id,task_id,kind,message)
    select recipients.admin_id,p_task_id,case when p_status='review' then 'review' else 'status' end,
           case when p_status='review' then 'المهمة جاهزة للمراجعة: ' else 'تم تحديث حالة المهمة: ' end||v_task.title
    from (
      select p.manager_id as admin_id from public.task_projects p where p.id=v_task.project_id
      union
      select m.admin_id from public.task_project_members m where m.project_id=v_task.project_id and m.role_name='manager'
    ) recipients where recipients.admin_id<>v_actor
    on conflict do nothing;
end $function$;

-- Claude: a cancelled task is closed like a done one; Claude never cancels or reopens.
CREATE OR REPLACE FUNCTION public.claude_task_update(p_task_id uuid, p_title text DEFAULT NULL::text, p_description text DEFAULT NULL::text, p_expected_output text DEFAULT NULL::text, p_assignee_id uuid DEFAULT NULL::uuid, p_due_at timestamp with time zone DEFAULT NULL::timestamp with time zone, p_priority text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c'; t public.tasks%rowtype;
begin
  if public.my_admin_id() is distinct from claude then raise exception 'الدالة دي لحساب Claude Creative بس'; end if;
  select * into t from public.tasks where id = p_task_id;
  if not found then raise exception 'المهمة مش موجودة'; end if;
  if not public.task_can_manage_project(t.project_id) then raise exception 'Claude مش مدير في المشروع ده'; end if;
  if t.status in ('done','cancelled') then raise exception 'المهمة مقفولة'; end if;
  if t.recurrence_id is not null then raise exception 'مهمة متكررة — تتعدّل من الداشبورد'; end if;
  if p_assignee_id is not null and p_assignee_id is distinct from t.assignee_id
     and not public.claude_assignee_ok(t.project_id, p_assignee_id) then
    raise exception 'الشخص ده مش عضو في المشروع — ضيفه من الداشبورد الأول';
  end if;
  perform public.claude_cap_use('tasks_edit', jsonb_build_object('task', p_task_id));
  perform public.task_update_details(p_task_id,
    coalesce(p_title, t.title), coalesce(p_description, t.description), coalesce(p_expected_output, t.expected_output),
    coalesce(p_assignee_id, t.assignee_id), coalesce(p_due_at, t.due_at), coalesce(p_priority, t.priority),
    false, 1, 'day', null, false);
end $function$;

CREATE OR REPLACE FUNCTION public.claude_task_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
begin
  if public.my_admin_id() is distinct from claude then return coalesce(new, old); end if;
  if tg_op = 'DELETE' then raise exception 'Claude لا يحذف مهام — الحذف من الداشبورد بس'; end if;
  if new.project_id is distinct from old.project_id then raise exception 'Claude لا ينقل مهام بين المشاريع'; end if;
  if new.status = 'done' and old.status is distinct from 'done' then
    raise exception 'Claude لا يعتمد ولا يقفل مهام — الاعتماد ليك أو لمدير المشروع من البشر';
  end if;
  if new.status = 'cancelled' and old.status is distinct from 'cancelled' then
    raise exception 'Claude لا يلغي مهام — الإلغاء لمدير المشروع من البشر';
  end if;
  if old.status = 'cancelled' and new.status is distinct from 'cancelled' then
    raise exception 'Claude لا يعيد فتح مهام ملغاة';
  end if;
  if new.status = 'revision' and old.status = 'review' then
    perform public.claude_cap_use('tasks_return', jsonb_build_object('task', new.id));
  end if;
  return new;
end $function$;

-- ---------- generated from live definitions: cancelled = closed (not open, not late) ----------
CREATE OR REPLACE FUNCTION public.administrative_assistant_dashboard()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
  select case when public.business_manager() then jsonb_build_object(
    'config',(select to_jsonb(c) from public.administrative_assistant_config c where id=1),
    'counts',jsonb_build_object(
      'pending',(select count(*) from public.administrative_assistant_requests where status in ('pending','reviewing')),
      'waiting_owner',(select count(*) from public.administrative_assistant_requests where status='waiting_owner'),
      'urgent',(select count(*) from public.administrative_assistant_requests where priority in ('urgent','critical') and status not in ('closed','executed','rejected'))
    ),
    'requests',(select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc),'[]'::jsonb) from (select * from public.administrative_assistant_requests where status not in ('closed','executed','rejected') order by created_at desc limit 50) x),
    'rules',(select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at desc),'[]'::jsonb) from public.administrative_assistant_rules r where active),
    'claude_pending',(select count(*) from public.claude_task_requests where status in ('pending','processing')),
    'task_overdue',(select count(*) from public.tasks where status not in ('done','cancelled','approved','completed') and due_at is not null and due_at < now()),
    'payroll_attention',(select count(*) from jsonb_array_elements(public.administrative_assistant_payroll_audit(date_trunc('month',current_date)::date)) e where coalesce((e->>'requires_owner_review')::boolean,false)),
    'payroll_pending',(select count(*) from clinic_finance.business_requests where kind='payroll' and status='pending' and coalesce(nullif(payload->>'month','')::date,date_trunc('month',created_at)::date)=date_trunc('month',current_date)::date),
    'task_review_last',coalesce(
      (select detail from public.administrative_assistant_audit where event_type='task_review_run' and (coalesce((detail->>'approved')::int,0)+coalesce((detail->>'returned')::int,0)+coalesce((detail->>'needs_owner')::int,0)+coalesce((detail->>'overdue_nudged')::int,0))>0 order by at desc limit 1),
      (select detail from public.administrative_assistant_audit where event_type='task_review_run' order by at desc limit 1)
    )
  ) else jsonb_build_object('error','forbidden') end;
$function$;

CREATE OR REPLACE FUNCTION public.business_owner_snapshot(p_period text DEFAULT 'week'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare from_ts timestamptz; result jsonb;
begin
 if not public.business_manager() then raise exception 'Management access required'; end if;
 from_ts:=case p_period when 'today' then date_trunc('day',now()) when 'month' then date_trunc('month',now()) else date_trunc('week',now()) end;
 select jsonb_build_object(
 'period',p_period,'from',from_ts,'generated_at',now(),
 'tasks',jsonb_build_object('completed',(select count(*) from public.tasks where completed_at>=from_ts),'overdue',(select count(*) from public.tasks where status not in ('done','cancelled','review') and due_at<now()),'review',(select count(*) from public.tasks where status='review'),'revision',(select count(*) from public.tasks where status='revision'),'blocked',(select count(*) from public.tasks where status='blocked')),
 'projects',coalesce((select jsonb_agg(x order by (x->>'progress')::numeric asc) from (select jsonb_build_object('id',p.id,'title',p.title,'total',count(t.id),'done',count(t.id) filter(where t.status='done'),'overdue',count(t.id) filter(where t.status not in ('done','cancelled','review') and t.due_at<now()),'progress',case when count(t.id)=0 then 0 else round(100.0*count(t.id) filter(where t.status='done')/count(t.id),1) end) x from public.task_projects p left join public.tasks t on t.project_id=p.id and t.status<>'cancelled' where p.archived_at is null group by p.id,p.title order by p.updated_at desc limit 12) s),'[]'::jsonb),
 'knowledge',jsonb_build_object('new',(select count(*) from public.business_knowledge_items where created_at>=from_ts),'waiting_review',(select count(*) from public.business_knowledge_items where status in ('draft','ai_extracted','employee_confirmed')),'validated',(select count(*) from public.business_knowledge_items where status='validated_by_data'),'review_due',(select count(*) from public.business_knowledge_items where status in ('manager_approved','validated_by_data') and review_after is not null and review_after<=now()),'recent',coalesce((select jsonb_agg(to_jsonb(k) order by k.created_at desc) from (select id,knowledge_type,memory_layer,title,statement,status,confidence,brand,specialty,service,audience,source_task_id,source_author_id,review_after,expires_at,created_at from public.business_knowledge_items where created_at>=from_ts order by created_at desc limit 20) k),'[]'::jsonb)),
 'recommendations',jsonb_build_object('pending',(select count(*) from public.business_recommendations where status in ('proposed','approved')),'measuring',(select count(*) from public.business_recommendations where status in ('converted_to_task','measuring')),'items',coalesce((select jsonb_agg(to_jsonb(r) order by case r.priority when 'critical' then 1 when 'high' then 2 when 'medium' then 3 else 4 end,r.created_at desc) from (select id,title,rationale,recommendation_type,priority,status,expected_metric,task_id,measure_after,created_at from public.business_recommendations where status not in ('rejected','closed') order by created_at desc limit 20) r),'[]'::jsonb)),
 'decisions',coalesce((select jsonb_agg(to_jsonb(d) order by d.decided_at desc) from (select id,title,decision,reason,scope,status,expected_metric,review_on,result_summary,learning,decided_at from public.business_decisions where status<>'superseded' order by decided_at desc limit 20) d),'[]'::jsonb),
 'operations',jsonb_build_object('open_issues',(select count(*) from public.operational_issues where status<>'resolved'),'repeated',(select count(*) from public.operational_issues where status<>'resolved' and appearance_count>=3),'items',coalesce((select jsonb_agg(to_jsonb(o) order by o.appearance_count desc,o.last_period desc) from (select id,title,status,appearance_count,last_period from public.operational_issues where status<>'resolved' order by appearance_count desc,last_period desc limit 10) o),'[]'::jsonb)),
 'leads',jsonb_build_object('total',(select count(*) from public.leads where received_at>=from_ts),'booked',(select count(*) from public.leads where received_at>=from_ts and (booking_date is not null or booking_reference is not null)),'conversion',coalesce((select round(100.0*count(*) filter(where booking_date is not null or booking_reference is not null)/nullif(count(*),0),1) from public.leads where received_at>=from_ts),0)),
 'ads',jsonb_build_object('basis','Meta lifetime performance; use as direction, not a period ROAS claim','spend',(select coalesce(sum(p.spend),0) from public.meta_ad_performance_lifetime p),'results',(select coalesce(sum(p.results),0) from public.meta_ad_performance_lifetime p),'leads',(select coalesce(sum(p.leads),0) from public.meta_ad_performance_lifetime p),'booked_attributed',(select count(*) from public.vw_lead_meta_attribution where received_at>=from_ts and current_status is not null and matched_meta_ad_id is not null and lead_id in (select id from public.leads where booking_date is not null or booking_reference is not null)),'revenue_attribution_ready',false),
 'team_impact',coalesce((select jsonb_agg(to_jsonb(x) order by x.validated_knowledge desc,x.completed_tasks desc) from (select a.id,a.name,count(distinct t.id) filter(where t.completed_at>=from_ts) completed_tasks,count(distinct k.id) filter(where k.status in ('manager_approved','validated_by_data') and k.created_at>=from_ts) approved_knowledge,count(distinct k.id) filter(where k.status='validated_by_data' and k.created_at>=from_ts) validated_knowledge,count(distinct br.id) filter(where br.task_id is not null and br.created_at>=from_ts) adopted_recommendations,count(distinct bm.id) filter(where bm.verdict in ('improved','resolved','learned') and bm.measured_at>=from_ts) positive_measured_outcomes from public.admins a left join public.tasks t on t.assignee_id=a.id left join public.business_knowledge_items k on k.source_author_id=a.id left join public.business_recommendations br on br.proposed_by=a.id left join public.business_measurements bm on bm.task_id=t.id where a.active=true group by a.id,a.name) x),'[]'::jsonb),
 'alerts',coalesce((select jsonb_agg(v) from (
   select jsonb_build_object('severity','high','kind','task','title','مهام متأخرة','detail',count(*)||' مهمة متأخرة تحتاج تحديد سبب أو إعادة ترتيب.') v from public.tasks where status not in ('done','cancelled','review') and due_at<now() having count(*)>0
   union all select jsonb_build_object('severity','high','kind','operations','title','مشكلات متكررة','detail',count(*)||' مشكلة ظهرت في 3 فترات أو أكثر ولم تغلق بعد.') from public.operational_issues where status<>'resolved' and appearance_count>=3 having count(*)>0
   union all select jsonb_build_object('severity','medium','kind','knowledge','title','معرفة تحتاج مراجعة','detail',count(*)||' معلومة معتمدة وصلت لموعد إعادة التحقق.') from public.business_knowledge_items where status in ('manager_approved','validated_by_data') and review_after is not null and review_after<=now() having count(*)>0
   union all select jsonb_build_object('severity','medium','kind','decision','title','قرارات حان قياسها','detail',count(*)||' قرار وصل لتاريخ المراجعة بدون نتيجة نهائية.') from public.business_decisions where status='active' and review_on is not null and review_on<=current_date having count(*)>0
 ) a(v)),'[]'::jsonb)
 ) into result;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.claude_daily_brief_data()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  claude constant uuid := 'a0fbdfee-d147-4282-b988-186a9ae3e88c';
  projects uuid[];
  r jsonb := '{}'::jsonb;
  v jsonb;
begin
  select coalesce(array_agg(p.id), '{}') into projects from public.task_projects p
   where p.archived_at is null and (p.manager_id = claude
     or exists (select 1 from public.task_project_members m where m.project_id = p.id and m.admin_id = claude and m.role_name = 'manager'));

  select jsonb_build_object(
    'projects_managed', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'title', p.title)), '[]') from public.task_projects p where p.id = any(projects)),
    'overdue', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, t.status, t.due_at, greatest(0, floor(extract(epoch from (now() - t.due_at)) / 86400))::int as days_late
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status not in ('done','cancelled') and t.due_at is not null and t.due_at < now()
         order by t.due_at limit 15) x),
    'waiting_review', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 3600)::int as waiting_hours
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'review' and t.assignee_id is distinct from claude
         order by t.updated_at limit 20) x),
    'my_tasks_waiting_review', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status = 'review' and t.assignee_id = claude),
    'blocked', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 86400)::int as days
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'blocked' order by t.updated_at limit 10) x),
    'stale_revision', (select coalesce(jsonb_agg(x), '[]') from (
        select t.id, left(t.title, 90) as title, a.name as assignee, round(extract(epoch from (now() - t.updated_at)) / 86400)::int as days
          from public.tasks t left join public.admins a on a.id = t.assignee_id
         where t.project_id = any(projects) and t.status = 'revision' and t.updated_at < now() - interval '3 days' order by t.updated_at limit 10) x),
    'due_next_48h', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status not in ('done','cancelled') and t.due_at >= now() and t.due_at < now() + interval '48 hours'),
    'not_started', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status = 'todo' and t.created_at < now() - interval '2 days'),
    'open_total', (select count(*) from public.tasks t where t.project_id = any(projects) and t.status not in ('done','cancelled'))
  ) into v;
  r := r || jsonb_build_object('tasks', v);

  select jsonb_build_object(
    'waiting_approval_48h', (select coalesce(jsonb_agg(x), '[]') from (
        select c.id, left(c.title, 80) as title, c.brand, c.stage, round(extract(epoch from (now() - c.updated_at)) / 3600)::int as hours
          from public.content_items c where c.stage in ('initial_approval', 'final_approval') and c.updated_at < now() - interval '48 hours'
         order by c.updated_at limit 15) x),
    'needs_revision', (select count(*) from public.content_items c where c.stage = 'needs_revision'),
    'needs_revision_over_24h', (select count(*) from public.content_items c where c.stage = 'needs_revision' and c.updated_at < now() - interval '24 hours'),
    'scheduled_next_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select c.brand, c.content_format, count(*) as n from public.content_items c
         where c.stage = 'scheduled' and c.scheduled_publish_at >= now() and c.scheduled_publish_at < now() + interval '24 hours' group by 1, 2) x),
    'meta_failed_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, left(coalesce(c.title, ''), 70) as title, j.updated_at
          from public.meta_publish_jobs j left join public.content_items c on c.id = j.content_id
         where j.status not in ('pending', 'processing', 'published', 'cancelled') and j.updated_at > now() - interval '24 hours'
         order by j.updated_at desc limit 10) x),
    'meta_stuck_processing', (select count(*) from public.meta_publish_jobs j where j.status = 'processing' and coalesce(j.last_attempt_at, j.updated_at) < now() - interval '2 hours'),
    'tiktok_failed_24h', (select coalesce(jsonb_agg(x), '[]') from (
        select j.id, j.brand, j.status, left(coalesce(j.error_message, ''), 140) as error, j.updated_at
          from public.tiktok_publish_jobs j where j.status in ('failed', 'partial') and j.updated_at > now() - interval '24 hours' order by j.updated_at desc limit 10) x)
  ) into v;
  r := r || jsonb_build_object('content', v);

  select coalesce(jsonb_object_agg(brand, jsonb_build_object(
      'posts_7d', posts, 'posts_prev', posts_prev, 'reach_7d', reach, 'reach_prev', reach_prev,
      'interactions_7d', inter, 'interactions_prev', inter_prev,
      'reach_drop_over_30pct', (reach_prev > 0 and reach < reach_prev * 0.7))), '{}'::jsonb) into v
  from (
    select pi.brand,
      count(*) filter (where pi.published_at >= now() - interval '7 days') as posts,
      count(*) filter (where pi.published_at < now() - interval '7 days') as posts_prev,
      coalesce(sum(coalesce(pi.fb_reach, 0) + coalesce(pi.ig_reach, 0)) filter (where pi.published_at >= now() - interval '7 days'), 0) as reach,
      coalesce(sum(coalesce(pi.fb_reach, 0) + coalesce(pi.ig_reach, 0)) filter (where pi.published_at < now() - interval '7 days'), 0) as reach_prev,
      coalesce(sum(coalesce(pi.fb_reactions, 0) + coalesce(pi.fb_comments, 0) + coalesce(pi.fb_shares, 0) + coalesce(pi.ig_interactions, 0)) filter (where pi.published_at >= now() - interval '7 days'), 0) as inter,
      coalesce(sum(coalesce(pi.fb_reactions, 0) + coalesce(pi.fb_comments, 0) + coalesce(pi.fb_shares, 0) + coalesce(pi.ig_interactions, 0)) filter (where pi.published_at < now() - interval '7 days'), 0) as inter_prev
    from public.post_insights pi where pi.published_at >= now() - interval '14 days' group by pi.brand) z;
  r := r || jsonb_build_object('performance', v);

  select jsonb_build_object(
    'comments_24h_by_status', (select coalesce(jsonb_object_agg(status, n), '{}') from (select sc.status, count(*) as n from public.social_comments sc where sc.updated_at > now() - interval '24 hours' group by 1) x),
    'comments_failed', (select count(*) from public.social_comments sc where sc.status = 'failed'),
    'comments_waiting', (select count(*) from public.social_comments sc where sc.status in ('new', 'drafted')),
    'comments_alerts_open', (select count(*) from public.social_comments sc where sc.alert and sc.alert_resolved_at is null),
    'comments_alert_samples', (select coalesce(jsonb_agg(x), '[]') from (
        select sc.id, sc.brand, sc.category, left(sc.message, 160) as message, sc.commented_at from public.social_comments sc
         where sc.alert and sc.alert_resolved_at is null order by sc.commented_at desc nulls last limit 5) x),
    'messages_new', (select count(*) from public.social_messages sm where sm.status = 'new'),
    'messages_alerts_open', (select count(*) from public.social_messages sm where sm.alert and sm.alert_resolved_at is null),
    'approved_templates_active', (select count(*) from public.social_reply_templates where active),
    'autopilot', (select value from public.social_settings where key = 'autopilot')
  ) into v;
  r := r || jsonb_build_object('audience', v);

  select jsonb_build_object(
    'plans_pending_approval', (select count(*) from public.media_buyer_plans where status = 'pending_approval'),
    'plans_live_or_approved', (select count(*) from public.media_buyer_plans where status in ('approved', 'executing', 'live')),
    'actions_proposed', (select count(*) from public.media_buyer_actions where status = 'proposed'),
    'limits_configured', (select count(*) from public.ads_spend_limits where active),
    'limits', (select coalesce(jsonb_agg(to_jsonb(s)), '[]') from public.ads_limits_status() s)
  ) into v;
  r := r || jsonb_build_object('ads', v);

  select jsonb_build_object(
    'pending_requests', (select count(*) from public.claude_task_requests where status in ('pending', 'working')),
    'capabilities', (select coalesce(jsonb_agg(jsonb_build_object('key', k.key, 'label', k.label, 'enabled', k.enabled, 'daily_limit', k.daily_limit,
        'used_today', (select count(*) from public.claude_action_log l where l.action = k.key and (l.at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date))), '[]')
      from public.claude_capabilities k)
  ) into v;
  r := r || jsonb_build_object('claude', v);

  return r || jsonb_build_object('generated_at_cairo', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'));
end $function$;

CREATE OR REPLACE FUNCTION public.digital_team_dashboard()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  v_sia uuid;
  v_claude uuid;
  v_sia_metrics jsonb;
  v_claude_metrics jsonb;
  v_hapi_metrics jsonb;
  v_members jsonb;
begin
  if not public.business_manager() then
    raise exception 'غير مصرح' using errcode='42501';
  end if;

  select admin_id into v_sia from public.digital_team_members where code='sia' and active;
  select admin_id into v_claude from public.digital_team_members where code='claude_creative' and active;

  select jsonb_build_object(
    'period_days',30,
    'reviewed',count(*) filter(where event_type='task_review_action'),
    'approved',count(*) filter(where event_type='task_review_action' and detail->>'action'='approved'),
    'returned',count(*) filter(where event_type='task_review_action' and detail->>'action'='returned'),
    'needs_owner',count(*) filter(where event_type='task_review_action' and detail->>'action'='needs_owner'),
    'overdue_nudges',count(*) filter(where event_type='task_overdue_nudge'),
    'last_activity',max(at),
    'open_owner_requests',(select count(*) from public.administrative_assistant_requests where status='waiting_owner'),
    'assigned_tasks_open',(select count(*) from public.tasks where assignee_id=v_sia and status not in ('done','cancelled')),
    'assigned_tasks_done_30d',(select count(*) from public.tasks where assignee_id=v_sia and status='done' and completed_at>=now()-interval '30 days')
  ) into v_sia_metrics
  from public.administrative_assistant_audit
  where actor_type='assistant'
    and at>=now()-interval '30 days'
    and event_type in ('task_review_action','task_overdue_nudge','task_review_run');

  select jsonb_build_object(
    'period_days',30,
    'primary_role',a.role,
    'roles',jsonb_build_array(a.role) || coalesce((select jsonb_agg(e.role order by e.role) from public.admin_extra_roles e where e.admin_id=a.id),'[]'::jsonb),
    'capabilities',coalesce((select jsonb_agg(jsonb_build_object('key',c.key,'label',c.label,'enabled',c.enabled,'daily_limit',c.daily_limit) order by c.key) from public.claude_capabilities c),'[]'::jsonb),
    'enabled_capabilities',(select count(*) from public.claude_capabilities c where c.enabled),
    'actions_30d',(select count(*) from public.claude_action_log l where l.at>=now()-interval '30 days'),
    'last_activity',(select max(l.at) from public.claude_action_log l),
    'task_requests_30d',(select count(*) from public.claude_task_requests r where r.created_at>=now()-interval '30 days'),
    'task_requests_pending',(select count(*) from public.claude_task_requests r where r.status in ('pending','processing')),
    'design_requests_30d',(select count(*) from public.claude_design_requests r where r.created_at>=now()-interval '30 days'),
    'design_requests_pending',(select count(*) from public.claude_design_requests r where r.status in ('pending','processing')),
    'assigned_tasks_open',(select count(*) from public.tasks t where t.assignee_id=a.id and t.status not in ('done','cancelled')),
    'assigned_tasks_done_30d',(select count(*) from public.tasks t where t.assignee_id=a.id and t.status='done' and t.completed_at>=now()-interval '30 days'),
    'account_preserved',true
  ) into v_claude_metrics
  from public.admins a where a.id=v_claude;

  begin
    v_hapi_metrics:=coalesce(public.clinic_reception_agent_health(),'{}'::jsonb) || jsonb_build_object('identity','external_agent');
  exception when others then
    v_hapi_metrics:=jsonb_build_object('identity','external_agent','health_available',false);
  end;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'code',m.code,
      'display_name',m.display_name,
      'title_ar',m.title_ar,
      'member_kind',m.member_kind,
      'admin_id',m.admin_id,
      'agent_key',m.agent_key,
      'reports_to_code',m.reports_to_code,
      'authority_note',m.authority_note,
      'active',m.active,
      'metadata',m.metadata,
      'admin',case when a.id is null then null else jsonb_build_object(
        'id',a.id,'role',a.role,'active',a.active,'is_system_identity',a.is_system_identity
      ) end,
      'metrics',case m.code when 'sia' then v_sia_metrics when 'claude_creative' then v_claude_metrics when 'hapi' then v_hapi_metrics else '{}'::jsonb end
    ) order by case m.code when 'sia' then 1 when 'hapi' then 2 when 'claude_creative' then 3 else 9 end,m.display_name
  ),'[]'::jsonb)
  into v_members
  from public.digital_team_members m
  left join public.admins a on a.id=m.admin_id
  where m.active;

  return jsonb_build_object(
    'generated_at',now(),
    'members',v_members,
    'principles',jsonb_build_object(
      'claude_existing_account_preserved',true,
      'digital_staff_excluded_from_hr',true,
      'authority_is_explicit',true
    )
  );
end
$function$;

CREATE OR REPLACE FUNCTION public.employee_task_performance(p_period text DEFAULT 'month'::text, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_admin uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare actor uuid:=public.my_admin_id(); subject uuid:=coalesce(p_admin,actor); today date:=(now() at time zone 'Africa/Cairo')::date; first_day date; last_day date; lo timestamptz; hi timestamptz; result jsonb;
begin
 if auth.uid() is null or actor is null or not public.finance_module_allowed('tasks','view') then raise exception 'ليس لديك صلاحية عرض المهام' using errcode='42501';end if;
 if subject<>actor and not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'يمكنك متابعة إنجاز مهامك فقط' using errcode='42501';end if;
 if not exists(select 1 from public.admins where id=subject and active) then raise exception 'حساب الموظف غير متاح';end if;
 case p_period
 when 'day' then first_day:=today;last_day:=today;
 when 'week' then first_day:=today-6;last_day:=today;
 when 'month' then first_day:=date_trunc('month',today)::date;last_day:=today;
 when 'all' then first_day:=null;last_day:=today;
 when 'custom' then
  if p_from is null or p_to is null or p_from>p_to or p_to>today then raise exception 'اختر فترة تنتهي اليوم أو قبله';end if;
  first_day:=p_from;last_day:=p_to;
 else raise exception 'فترة غير صالحة';end case;
 lo:=coalesce(first_day::timestamp at time zone 'Africa/Cairo','-infinity'::timestamptz);
 hi:=least(now(),(last_day+1)::timestamp at time zone 'Africa/Cairo');
 with source as materialized (
  select t.*,p.archived_at from public.tasks t join public.task_projects p on p.id=t.project_id
  where t.assignee_id=subject and t.status<>'cancelled' and (p.archived_at is null or t.status='done')
   and not exists(select 1 from public.tasks child where child.parent_task_id=t.id)
 ), cohort as materialized (
  select * from source t where t.created_at<=hi and (
   (t.due_at>=lo and t.due_at<=hi)
   or (t.status='done' and t.completed_at>=lo and t.completed_at<=hi)
   or (t.status='review' and t.latest_submitted_at>=lo and t.latest_submitted_at<=hi)
   or (last_day=today and t.due_at<lo and t.status not in ('done','cancelled'))
  )
 ), counts as (
  select count(*) n,count(*) filter(where status='done') done,count(*) filter(where status='review') review,
   count(*) filter(where status not in ('done','cancelled','review') and due_at<hi) late,
   count(*) filter(where status='revision') revision,count(*) filter(where status='blocked') blocked,
   count(*) filter(where due_at<lo and status not in ('done','cancelled')) carryover,
   count(*) filter(where status in ('done','review') and first_submitted_at is not null and first_submission_due_at is not null) timed,
   count(*) filter(where status in ('done','review') and first_submitted_at<=first_submission_due_at) on_time
  from cohort
 ), actions as (
  select t.*,case when status='blocked' then 'اطلب مساعدة وحدد العائق داخل المهمة'
    when status='revision' then 'راجع ملاحظة المدير وعدّل المطلوب ثم سلّم للمراجعة'
    when status='review' then 'بانتظار اعتماد المدير، لا تحتاج إعادة تسليم'
    when due_at is null then 'اتفق مع المسؤول على موعد تسليم وسجّله في المهمة'
    when status='todo' then 'افتح المطلوب وابدأ ثم سجّل تقدمك'
    else 'أكمل المطلوب وأرفق النتيجة ثم سلّم للمراجعة' end action,
   case when status='blocked' then 0 when status='revision' then 1 when due_at<now() and status<>'review' then 2 when status='review' then 5 when due_at is null then 4 else 3 end rank
  from source t where t.archived_at is null and t.status not in ('done','cancelled')
   and (t.id in(select id from cohort) or (last_day=today and (t.due_at is null or t.due_at<now()+interval '7 days')))
 )
 select jsonb_build_object('period',p_period,'from',first_day,'to',last_day,'generated_at',now(),'admin_id',subject,
  'sample',n,'score',case when n>=3 then round((done*100.0+review*75.0)/n) else null end,
  'done',done,'review',review,'late',late,'revision',revision,'blocked',blocked,'carryover',carryover,'timed',timed,'on_time',on_time,
  'undated',(select count(*) from source where due_at is null and status not in ('done','cancelled','review')),
  'actions_total',(select count(*) from actions),
  'actions',coalesce((select jsonb_agg(jsonb_build_object('id',id,'title',left(title,180),'status',status,'due_at',due_at,'action',action,'return_note',left(return_note,500)) order by rank,due_at nulls last,id) from (select * from actions order by rank,due_at nulls last,id limit 8) a),'[]'::jsonb),
  'completed_in_period',(select count(*) from source where status='done' and completed_at>=lo and completed_at<=hi)
 ) into result from counts;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION public.operations_content_brief(p_brand text, p_specialty text DEFAULT ''::text)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 select coalesce(string_agg('تكليف معتمد: '||a.title||E'\nالمطلوب: '||a.brief||E'\nالمخرج: '||a.expected_output||E'\nخبرة التنفيذ السابقة (أحكام الإدارة وليست إثبات سببية): '||coalesce((select string_agg(o.verdict||': '||o.explanation,' / ') from operational_outcomes o where o.action_id=a.id),'لم يقس الأثر بعد'),E'\n\n'),'')
 from (select x.* from operational_actions x join tasks t on t.id=x.task_id where x.kind='content' and x.active and x.brand=p_brand and (x.specialty='' or x.specialty=coalesce(p_specialty,''))
 and public.my_admin_id() is not null and public.task_can_access(x.task_id) and t.status not in ('done','cancelled') order by x.approved_at desc limit 5) a;
$function$;

CREATE OR REPLACE FUNCTION public.operations_create_action(p_issue_id uuid, p_project_id uuid, p_title text, p_brief text, p_output text, p_assignee uuid, p_due timestamp with time zone, p_measure_after date, p_kind text, p_brand text, p_specialty text, p_steps jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare issue public.operational_issues%rowtype;tid uuid;aid uuid;child uuid;st jsonb;prior_due timestamptz;step_due timestamptz;step_owner uuid;
begin
 if not public.operations_manager() or not public.task_can_manage_project(p_project_id) then raise exception 'غير مسموح باعتماد التكليف';end if;
 select * into issue from public.operational_issues where id=p_issue_id for update;
 if not found or issue.status='resolved' then raise exception 'اختر مشكلة مفتوحة';end if;
 if length(trim(p_title)) not between 2 and 180 or length(trim(p_brief)) not between 2 and 4000 or length(trim(p_output)) not between 2 and 2000 or p_due is null or p_due<=now() or p_measure_after<p_due::date or p_measure_after is null then raise exception 'أكمل التكليف والموعد وموعد قياس النتيجة';end if;
 if p_kind not in ('operations','content','finance','inventory','followup') or p_brand not in ('sono','dr_dina') then raise exception 'نوع التكليف غير صالح';end if;
 if jsonb_typeof(p_steps)<>'array' or jsonb_array_length(p_steps) not between 1 and 12 then raise exception 'أضف من مرحلة إلى 12 مرحلة';end if;
 if exists(select 1 from public.operational_actions a join public.tasks t on t.id=a.task_id where a.issue_id=p_issue_id and a.active and (t.status not in ('done','cancelled') or not exists(select 1 from public.operational_outcomes o where o.action_id=a.id)) and lower(trim(a.title))=lower(trim(p_title))) then raise exception 'التكليف موجود أو ينتظر قياس الأثر؛ تابع تقدمه بدل تكراره';end if;
 tid:=public.task_create(p_project_id,null,trim(p_title),p_brief,p_output,p_assignee,p_due,case when issue.severity in ('critical','high') or issue.appearance_count>=3 then 'high' else 'normal' end);
 insert into public.operational_actions(issue_id,report_id,task_id,title,kind,brand,specialty,brief,expected_output,assignee_id,approved_by,measure_after)
 values(p_issue_id,issue.latest_report_id,tid,trim(p_title),p_kind,p_brand,left(coalesce(p_specialty,''),120),p_brief,p_output,p_assignee,public.my_admin_id(),p_measure_after) returning id into aid;
 prior_due:=now();
 for st in select value from jsonb_array_elements(p_steps) loop
  step_due:=(st->>'due_at')::timestamptz;step_owner:=coalesce(nullif(st->>'assignee_id','')::uuid,p_assignee);
  if step_due is null or step_due<prior_due or step_due>p_due or length(trim(coalesce(st->>'title',''))) not between 2 and 180 or length(trim(coalesce(st->>'output',''))) not between 2 and 2000 then raise exception 'حدد نتيجة وموعدًا لكل مرحلة بترتيب المراحل وداخل موعد المهمة';end if;
  child:=public.task_create(p_project_id,tid,st->>'title',p_brief,st->>'output',step_owner,step_due,'normal');prior_due:=step_due;
 end loop;
 return aid;
end $function$;

CREATE OR REPLACE FUNCTION public.operations_home_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b jsonb;mine_late integer;team_late integer;
begin
 b:=public.personal_home_snapshot();
 if b->'tasks' is not null and b->'tasks'<>'null'::jsonb then
  select count(*) filter(where (t.assignee_id=public.my_admin_id() or not t.can_manage)),count(*) filter(where t.can_manage)
  into mine_late,team_late from public.task_list_visible() t join public.task_projects p on p.id=t.project_id
  where p.archived_at is null and t.status not in ('done','cancelled','review') and t.due_at<now();
  b:=jsonb_set(jsonb_set(b,'{tasks,late}',to_jsonb(mine_late)),'{tasks,team_late}',to_jsonb(team_late));
 end if;return b;
end $function$;

CREATE OR REPLACE FUNCTION public.operations_task_timing()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
 if tg_op='INSERT' then
  new.original_due_at:=new.due_at;new.first_submitted_at:=null;new.first_submission_due_at:=null;new.latest_submitted_at:=null;new.work_started_at:=null;
 else
  if new.status='done' and old.status not in ('done','cancelled') and exists(select 1 from public.operational_actions where task_id=old.id) and exists(select 1 from public.tasks where parent_task_id=old.id and status not in ('done','cancelled')) then raise exception 'اعتمد كل مراحل المهمة قبل اعتماد اكتمالها';end if;
  new.original_due_at:=coalesce(old.original_due_at,old.due_at);
  new.first_submitted_at:=old.first_submitted_at;new.first_submission_due_at:=old.first_submission_due_at;new.latest_submitted_at:=old.latest_submitted_at;new.work_started_at:=old.work_started_at;
  if new.status='in_progress' and old.status is distinct from new.status then new.work_started_at:=coalesce(old.work_started_at,now());end if;
  if new.status='review' and old.status is distinct from new.status then new.first_submitted_at:=coalesce(old.first_submitted_at,now());new.first_submission_due_at:=case when old.first_submitted_at is null then old.due_at else old.first_submission_due_at end;new.latest_submitted_at:=now();end if;
  if old.status is distinct from new.status or old.due_at is distinct from new.due_at or old.assignee_id is distinct from new.assignee_id then
   insert into public.operational_task_events(task_id,actor_id,from_status,to_status,old_due_at,new_due_at,old_assignee_id,new_assignee_id) values(old.id,public.my_admin_id(),old.status,new.status,old.due_at,new.due_at,old.assignee_id,new.assignee_id);
  end if;
 end if;return new;
end $function$;

CREATE OR REPLACE FUNCTION public.personal_home_snapshot()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me uuid:=public.my_admin_id(); task_part jsonb:='null'; content_part jsonb; supply_part jsonb; a public.admins%rowtype;
begin
 select * into a from public.admins where id=me and active;
 if not found then raise exception 'سجّل الدخول'; end if;
 if public.personal_home_tasks_allowed() then
  with visible as materialized (select t.* from public.task_list_visible() t join public.task_projects p on p.id=t.project_id where p.archived_at is null),
  own_tasks as (select * from visible where assignee_id=me or not can_manage),
  review_tasks as (select * from visible where status='review' and can_manage and public.personal_home_module_allowed('tasks','update')),
  team_tasks as (select * from visible where can_manage)
  select jsonb_build_object('open',(select count(*) from own_tasks where status not in ('done','cancelled')),
   'late',(select count(*) from own_tasks where status not in ('done','cancelled') and due_at<now()),
   'review',(select count(*) from review_tasks),'team_open',(select count(*) from team_tasks where status not in ('done','cancelled')),
   'team_late',(select count(*) from team_tasks where status not in ('done','cancelled') and due_at<now()),
   'blocked',(select count(*) from visible where status='blocked'),
   'mine',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select id,title,status,priority,due_at,project_title,return_note from own_tasks where status not in ('done','cancelled') order by case when status='revision' then 0 else 1 end,due_at nulls last limit 8) x),
   'reviews',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select id,title,assignee_name,due_at from review_tasks order by due_at nulls last limit 8) x),
   'team',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select id,title,status,assignee_name,due_at from team_tasks where status not in ('done','cancelled') order by due_at nulls last limit 8) x)) into task_part;
 end if;
 with c as materialized(select * from public.personal_home_content())
 select jsonb_build_object('approval',(select count(*) from c where bucket='approval'),
 'design',(select count(*) from c where bucket='design'),'revision',(select count(*) from c where bucket='revision'),'publish',(select count(*) from c where bucket='publish'),
 'items',(select coalesce(jsonb_agg(to_jsonb(x)),'[]') from (select * from c order by case bucket when 'approval' then 0 when 'revision' then 1 else 2 end,changed_at desc limit 12) x)) into content_part;
 supply_part:=public.personal_home_supplies();
 return jsonb_build_object('name',a.name,'generated_at',now(),'tasks',task_part,'content',content_part,'supplies',supply_part,
 'inventory_enabled',to_regprocedure('public.inventory_supply_can_read(uuid)') is not null);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_comprehensive_performance(p_from timestamp with time zone, p_to timestamp with time zone, p_admin uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'performance_private', 'clinic_people'
AS $function$
declare
  actor uuid:=public.my_admin_id(); subject uuid:=coalesce(p_admin,public.my_admin_id());
  v_name text;v_primary_role text;v_days numeric;
  v_roles jsonb:='[]'::jsonb;v_role_breakdown jsonb:='[]'::jsonb;v_role_score numeric;
  v_att_total int:=0;v_att_present int:=0;v_att_late int:=0;v_att_absent int:=0;v_att_early int:=0;v_att_missing_out int:=0;v_att_score numeric;
  v_task_sample int:=0;v_task_timed int:=0;v_task_ontime numeric:=0;v_task_weight numeric:=0;v_task_score numeric;v_overdue int:=0;
  v_task_quality_sample int:=0;v_task_quality_score numeric;v_revisions int:=0;
  v_reg_count int:=0;v_issue_weight numeric:=0;v_data_score numeric;v_open_issues int:=0;
  v_clinical_sample int:=0;v_clinical_complete int:=0;v_clinical_score numeric;
  v_quality_score numeric;v_quality_sample int:=0;v_quality_sum numeric:=0;v_quality_weight numeric:=0;
  v_patient_sample int:=0;v_patient_score numeric;v_patient_negative int:=0;v_patient_open int:=0;
  v_dims jsonb:='[]'::jsonb;v_sum numeric:=0;v_w numeric:=0;v_dim_count int:=0;v_total_sample int:=0;v_score numeric;v_band text;v_conf text;v_provisional boolean;
  v_issues jsonb:='[]'::jsonb;v_feedback jsonb:='[]'::jsonb;v_steps jsonb:='[]'::jsonb;
begin
  if actor is null or subject is null then raise exception 'سجل الدخول' using errcode='42501';end if;
  if p_to is null or p_from is null or p_to<=p_from or p_to-p_from>interval '370 days' then raise exception 'فترة الأداء غير صالحة';end if;
  if subject<>actor and not (public.has_role('super_admin') or public.has_role('general_manager')) then raise exception 'يمكنك متابعة أدائك فقط' using errcode='42501';end if;
  select name,role into v_name,v_primary_role from public.admins where id=subject and active;
  if v_name is null then raise exception 'الموظف غير متاح';end if;
  v_days:=greatest(1,extract(epoch from(p_to-p_from))/86400.0);

  with assigned as (
    select v_primary_role role union select e.role from public.admin_extra_roles e where e.admin_id=subject
  ), custom as (select role,allocation_pct from public.performance_role_allocations where admin_id=subject),
  chosen as (
    select a.role,case when exists(select 1 from custom) then coalesce(c.allocation_pct,0) else 100.0/nullif(count(*) over(),0) end allocation_pct
    from assigned a left join custom c using(role)
  )
  select coalesce(jsonb_agg(jsonb_build_object('role',role,'allocation_pct',round(allocation_pct,1)) order by allocation_pct desc,role),'[]'::jsonb)
  into v_roles from chosen where allocation_pct>0;

  select count(*)::int,
         count(*) filter(where a.actual_start is not null)::int,
         count(*) filter(where a.actual_start is null)::int,
         count(*) filter(where a.actual_start is not null and a.scheduled_start is not null and a.actual_start>a.scheduled_start+interval '10 minutes')::int,
         count(*) filter(where a.actual_end is not null and a.scheduled_end is not null and a.actual_end<a.scheduled_end-interval '15 minutes')::int,
         count(*) filter(where a.actual_start is not null and a.actual_end is null)::int
  into v_att_total,v_att_present,v_att_absent,v_att_late,v_att_early,v_att_missing_out
  from clinic_people.attendance a join clinic_people.people p on p.id=a.person_id
  where p.admin_id=subject and p.status<>'ended' and a.status='approved'
    and a.day >= (p_from at time zone 'Africa/Cairo')::date and a.day <= (p_to at time zone 'Africa/Cairo')::date
    and not exists(select 1 from clinic_people.requests q where q.person_id=p.id and q.status='approved' and q.kind='leave' and a.day between q.from_date and q.to_date);
  if v_att_total>=3 then
    v_att_score:=greatest(0,least(100,100-(60.0*v_att_absent/v_att_total)-(20.0*v_att_late/v_att_total)-(10.0*v_att_early/v_att_total)-(10.0*v_att_missing_out/v_att_total)));
  end if;

  with base as (
    select t.*,case t.priority when 'urgent' then 4 when 'high' then 3 when 'normal' then 2 else 1 end::numeric wt
    from public.tasks t where t.assignee_id=subject and t.status<>'cancelled' and not exists(select 1 from public.tasks c where c.parent_task_id=t.id)
      and t.first_submitted_at>=p_from and t.first_submitted_at<p_to
  )
  select count(*)::int,count(*) filter(where first_submission_due_at is not null)::int,
         coalesce(sum(wt) filter(where first_submission_due_at is not null),0),
         coalesce(sum(wt) filter(where first_submission_due_at is not null and first_submitted_at<=first_submission_due_at),0),
         count(*) filter(where exists(select 1 from public.task_updates u where u.task_id=base.id and u.status_from='review' and u.status_to='revision' and u.created_at>=base.first_submitted_at))::int
  into v_task_sample,v_task_timed,v_task_weight,v_task_ontime,v_revisions from base;
  if v_task_timed>=2 and v_task_weight>0 then v_task_score:=least(100,100*v_task_ontime/v_task_weight);end if;
  if v_task_sample>=2 then
    with base as (
      select t.id,case t.priority when 'urgent' then 4 when 'high' then 3 when 'normal' then 2 else 1 end::numeric wt,t.first_submitted_at
      from public.tasks t where t.assignee_id=subject and t.status<>'cancelled' and not exists(select 1 from public.tasks c where c.parent_task_id=t.id)
        and t.first_submitted_at>=p_from and t.first_submitted_at<p_to
    )
    select count(*)::int,100*coalesce(sum(wt) filter(where not exists(select 1 from public.task_updates u where u.task_id=base.id and u.status_from='review' and u.status_to='revision' and u.created_at>=base.first_submitted_at)),0)/nullif(sum(wt),0)
    into v_task_quality_sample,v_task_quality_score from base;
  end if;
  if p_to>=now()-interval '1 day' then
    select count(*)::int into v_overdue from public.tasks t where t.assignee_id=subject and t.status not in ('done','cancelled','review') and t.due_at<now()
      and not exists(select 1 from public.tasks c where c.parent_task_id=t.id);
  end if;

  select count(*)::int into v_reg_count from public.patients p where p.created_by=subject and p.created_at>=p_from and p.created_at<p_to;
  select coalesce(sum((case e.severity when 'critical' then 2 when 'high' then 1.25 when 'medium' then 1 when 'low' then .5 else .25 end)*
    (case e.status when 'dismissed' then 0 when 'fixed_by_employee' then case when e.fixed_at<=e.due_at then .1 else .35 end when 'fixed_by_other' then .75 else 1 end)),0),
    count(*) filter(where e.status in ('open','confirmed'))::int
  into v_issue_weight,v_open_issues
  from public.performance_evidence e join public.patients p on p.id::text=e.source_id
  where e.admin_id=subject and e.source_type='patient' and e.affects_score and p.created_at>=p_from and p.created_at<p_to;
  if v_reg_count>=3 then v_data_score:=greatest(0,least(100,100-(100*v_issue_weight/nullif(v_reg_count*3.0,0))));end if;

  if performance_private.admin_has_role(subject,'nursing') then
    select count(*)::int,count(*) filter(where
      ((case when nullif(trim(coalesce(v.blood_pressure,'')),'') is not null then 1 else 0 end)+
       (case when nullif(trim(coalesce(v.pulse,'')),'') is not null then 1 else 0 end)+
       (case when nullif(trim(coalesce(v.oxygen_percent,'')),'') is not null then 1 else 0 end)+
       (case when nullif(trim(coalesce(v.weight,'')),'') is not null then 1 else 0 end))>=2)::int
    into v_clinical_sample,v_clinical_complete from public.patient_visits v where v.created_by=subject and v.created_at>=p_from and v.created_at<p_to and v.encounter_type in('checkup','follow_up','emergency','session','home_visit');
    if v_clinical_sample>=3 then v_clinical_score:=100.0*v_clinical_complete/v_clinical_sample;end if;
  end if;

  if v_data_score is not null then v_quality_sum:=v_quality_sum+v_data_score*45;v_quality_weight:=v_quality_weight+45;v_quality_sample:=v_quality_sample+v_reg_count;end if;
  if v_task_quality_score is not null then v_quality_sum:=v_quality_sum+v_task_quality_score*30;v_quality_weight:=v_quality_weight+30;v_quality_sample:=v_quality_sample+v_task_quality_sample;end if;
  if v_clinical_score is not null then v_quality_sum:=v_quality_sum+v_clinical_score*25;v_quality_weight:=v_quality_weight+25;v_quality_sample:=v_quality_sample+v_clinical_sample;end if;
  if v_quality_weight>0 then v_quality_score:=v_quality_sum/v_quality_weight;end if;

  with assigned as (
    select v_primary_role role union select e.role from public.admin_extra_roles e where e.admin_id=subject
  ), custom as (select role,allocation_pct from public.performance_role_allocations where admin_id=subject),
  role_alloc as (
    select a.role,case when exists(select 1 from custom) then coalesce(c.allocation_pct,0) else 100.0/nullif(count(*) over(),0) end allocation_pct
    from assigned a left join custom c using(role)
  ),
  ci as (
    select c.id,c.created_by,c.assigned_designer,c.created_at,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='initial_approval') t_init,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='in_design') t_design,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='final_approval') t_final,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='ready_to_publish') t_ready,
      exists(select 1 from public.activity_log al where al.content_id=c.id and al.to_stage='needs_revision') had_rev
    from public.content_items c
  ),
  decisions as (
    select a.actor_id,a.created_at,a.from_stage,a.action,a.created_at-lag(a.created_at) over(partition by a.content_id order by a.created_at) gap from public.activity_log a
  ),
  perf as (
    select c.created_by,cp.published_at,cp.engagement::numeric/nullif(avg(cp.engagement) over(partition by cp.brand),0) ratio
    from public.content_performance(120) cp join public.content_items c on c.id=cp.content_id
  ),
  fc as (
    select distinct on(l.id) l.id,l.received_at,s.changed_by,s.changed_at from public.leads l join public.lead_status_log s on s.lead_id=l.id and s.changed_at>=l.received_at
    where l.received_at>=p_from and l.received_at<p_to and s.changed_by=subject order by l.id,s.changed_at
  ),
  review_pairs as (
    select d.author_id,extract(epoch from(d.created_at-s.created_at))/3600.0 hours
    from public.task_updates s join lateral(
      select x.author_id,x.created_at from public.task_updates x where x.task_id=s.task_id and x.created_at>s.created_at and x.status_from='review' and x.status_to in('done','revision') order by x.created_at limit 1
    ) d on true where s.status_to='review' and s.created_at>=p_from and s.created_at<p_to and d.author_id=subject
  ),
  m(k,val,n) as (
    select 'content_created',count(*)::numeric,count(*)::int from ci where created_by=subject and created_at>=p_from and created_at<p_to
    union all select 'first_pass_rate',100*avg((not had_rev)::int),count(*)::int from ci where created_by=subject and created_at>=p_from and created_at<p_to and t_ready is not null
    union all select 'idea_to_approval_hours',avg(extract(epoch from(t_ready-t_init))/3600),count(*)::int from ci where created_by=subject and t_init>=p_from and t_init<p_to and t_ready>=t_init
    union all select 'post_engagement_ratio',avg(ratio),count(*)::int from perf where created_by=subject and published_at>=p_from and published_at<p_to and ratio is not null
    union all select 'designs_delivered',count(*)::numeric,count(*)::int from ci where assigned_designer=subject and t_final>=p_from and t_final<p_to
    union all select 'design_turnaround_hours',avg(extract(epoch from(t_final-t_design))/3600),count(*)::int from ci where assigned_designer=subject and t_final>=p_from and t_final<p_to and t_design is not null and t_final>=t_design
    union all select 'design_first_pass_rate',100*avg((not had_rev)::int),count(*)::int from ci where assigned_designer=subject and t_final>=p_from and t_final<p_to
    union all select 'approval_response_hours',avg(extract(epoch from gap)/3600),count(*)::int from decisions where actor_id=subject and gap is not null and created_at>=p_from and created_at<p_to and from_stage in('initial_approval','final_approval') and (action in('اعتماد نهائي','اعتماد','طلب تعديل') or action like 'اعتماد أولي%')
    union all select 'approvals_done',count(*)::numeric,count(*)::int from decisions where actor_id=subject and created_at>=p_from and created_at<p_to and from_stage in('initial_approval','final_approval') and (action in('اعتماد نهائي','اعتماد','طلب تعديل') or action like 'اعتماد أولي%')
    union all select 'task_review_response_hours',avg(hours),count(*)::int from review_pairs
    union all select 'lead_attempts',count(*)::numeric,count(*)::int from public.lead_attempts where employee_id=subject and attempt_date>=p_from and attempt_date<p_to
    union all select 'lead_first_contact_minutes',avg(extract(epoch from(changed_at-received_at))/60),count(*)::int from fc
    union all select 'bookings_made',count(*)::numeric,count(*)::int from public.leads where booked_by=subject and booking_date>=p_from::date and booking_date<p_to::date
  ),
  scored as (
    select ra.role,ra.allocation_pct,d.kpi,d.label_ar,d.unit,d.direction,d.min_sample,m.val,m.n,
      round(t.target*case when d.scales then v_days/30 else 1 end,1) target,t.weight,
      case when m.val is null or coalesce(m.n,0)<d.min_sample then null
           when d.direction='higher' then least(100,100*m.val/nullif(t.target*case when d.scales then v_days/30 else 1 end,0))
           else case when m.val<=t.target then 100 else least(100,100*t.target/nullif(m.val,0)) end end kscore
    from role_alloc ra join public.kpi_targets t on t.role=ra.role join public.kpi_defs d on d.kpi=t.kpi left join m on m.k=d.kpi
    where ra.allocation_pct>0 and d.kpi not in('tasks_on_time_rate','tasks_overdue_now')
  ), per_role as (
    select role,allocation_pct,case when count(kscore)>0 then sum(kscore*weight)/nullif(sum(weight) filter(where kscore is not null),0) end role_score,
      coalesce(jsonb_agg(jsonb_build_object('kpi',kpi,'label',label_ar,'unit',unit,'value',round(val,2),'sample',coalesce(n,0),'target',target,'score',case when kscore is null then null else round(kscore,1) end) order by kpi) filter(where val is not null or coalesce(n,0)>0),'[]'::jsonb) metrics
    from scored group by role,allocation_pct
  )
  select coalesce(jsonb_agg(jsonb_build_object('role',role,'allocation_pct',round(allocation_pct,1),'score',case when role_score is null then null else round(role_score,1) end,'metrics',metrics) order by allocation_pct desc,role),'[]'::jsonb),
    sum(role_score*allocation_pct) filter(where role_score is not null)/nullif(sum(allocation_pct) filter(where role_score is not null),0)
  into v_role_breakdown,v_role_score from per_role;

  with scores as (
    select ((r.ratings->>0)::numeric) val from public.patient_experience_ratings r join public.patients p on p.id=r.patient_id
    where r.source='patient_portal' and r.created_at>=p_from and r.created_at<p_to and p.created_by=subject
      and p.created_at::date between r.visit_date-2 and r.visit_date+2
      and (performance_private.admin_has_role(subject,'reception') or performance_private.admin_has_role(subject,'customer_service'))
    union all
    select (((r.ratings->>1)::numeric+(r.ratings->>2)::numeric+(r.ratings->>3)::numeric)/3.0) val
    from public.patient_experience_ratings r join public.patient_visits v on v.id=r.patient_visit_id
    where r.source='patient_portal' and r.created_at>=p_from and r.created_at<p_to and v.created_by=subject
      and ((performance_private.admin_has_role(subject,'nursing') and v.encounter_type in('lab','radiology')) or (performance_private.admin_has_role(subject,'psychology_specialist') and v.encounter_type='session'))
  ) select count(*)::int,20*avg(val) into v_patient_sample,v_patient_score from scores;
  select count(*) filter(where sentiment='negative' and status='confirmed')::int,count(*) filter(where sentiment='negative' and status='open')::int
  into v_patient_negative,v_patient_open from public.patient_feedback_signals where admin_id=subject and detected_at>=p_from and detected_at<p_to;
  if v_patient_score is not null and v_patient_sample>=5 then v_patient_score:=greatest(0,v_patient_score-least(20,v_patient_negative*5));end if;

  if v_att_score is not null then
    v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','attendance','label','الحضور والانضباط','weight',15,'score',round(v_att_score,1),'sample',v_att_total,'counted',true,'details',jsonb_build_object('shifts',v_att_total,'present',v_att_present,'late',v_att_late,'absent',v_att_absent,'early_leave',v_att_early,'missing_checkout',v_att_missing_out)));
    v_sum:=v_sum+v_att_score*15;v_w:=v_w+15;v_dim_count:=v_dim_count+1;v_total_sample:=v_total_sample+v_att_total;
  else v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','attendance','label','الحضور والانضباط','weight',15,'score',null,'sample',v_att_total,'counted',false));end if;
  if v_task_score is not null then
    v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','tasks','label','الالتزام بتنفيذ المهام','weight',20,'score',round(v_task_score,1),'sample',v_task_timed,'counted',true,'details',jsonb_build_object('submitted',v_task_sample,'timed',v_task_timed,'overdue_now',v_overdue)));
    v_sum:=v_sum+v_task_score*20;v_w:=v_w+20;v_dim_count:=v_dim_count+1;v_total_sample:=v_total_sample+v_task_timed;
  else v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','tasks','label','الالتزام بتنفيذ المهام','weight',20,'score',null,'sample',v_task_timed,'counted',false,'details',jsonb_build_object('overdue_now',v_overdue)));end if;
  if v_quality_score is not null then
    v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','quality','label','جودة ودقة العمل','weight',25,'score',round(v_quality_score,1),'sample',v_quality_sample,'counted',true,'details',jsonb_build_object('registration_score',case when v_data_score is null then null else round(v_data_score,1) end,'registrations',v_reg_count,'open_data_issues',v_open_issues,'task_first_pass_score',case when v_task_quality_score is null then null else round(v_task_quality_score,1) end,'task_revisions',v_revisions,'clinical_documentation_score',case when v_clinical_score is null then null else round(v_clinical_score,1) end,'clinical_records',v_clinical_sample)));
    v_sum:=v_sum+v_quality_score*25;v_w:=v_w+25;v_dim_count:=v_dim_count+1;v_total_sample:=v_total_sample+v_quality_sample;
  else v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','quality','label','جودة ودقة العمل','weight',25,'score',null,'sample',v_quality_sample,'counted',false));end if;
  if v_role_score is not null then
    v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','role_results','label','نتائج الدور الوظيفي','weight',30,'score',round(v_role_score,1),'sample',jsonb_array_length(v_role_breakdown),'counted',true,'details',v_role_breakdown));
    v_sum:=v_sum+v_role_score*30;v_w:=v_w+30;v_dim_count:=v_dim_count+1;v_total_sample:=v_total_sample+jsonb_array_length(v_role_breakdown);
  else v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','role_results','label','نتائج الدور الوظيفي','weight',30,'score',null,'sample',0,'counted',false,'details',v_role_breakdown));end if;
  if v_patient_score is not null and v_patient_sample>=5 then
    v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','patient_experience','label','تجربة المريض','weight',10,'score',round(v_patient_score,1),'sample',v_patient_sample,'counted',true,'details',jsonb_build_object('ratings',v_patient_sample,'confirmed_negative_comments',v_patient_negative,'open_comments',v_patient_open)));
    v_sum:=v_sum+v_patient_score*10;v_w:=v_w+10;v_dim_count:=v_dim_count+1;v_total_sample:=v_total_sample+v_patient_sample;
  else v_dims:=v_dims||jsonb_build_array(jsonb_build_object('key','patient_experience','label','تجربة المريض','weight',10,'score',case when v_patient_score is null then null else round(v_patient_score,1) end,'sample',v_patient_sample,'counted',false,'details',jsonb_build_object('minimum_sample',5,'open_comments',v_patient_open)));end if;

  if v_w>0 then v_score:=round(v_sum/v_w,1);end if;
  v_provisional:=v_score is null or v_dim_count<3 or v_total_sample<8;
  v_conf:=case when v_dim_count>=4 and v_total_sample>=20 then 'مرتفعة' when v_dim_count>=3 and v_total_sample>=8 then 'متوسطة' else 'منخفضة' end;
  v_band:=case when v_provisional then 'نتيجة مبدئية' when v_score<60 then 'سيئ' when v_score<75 then 'مقبول' when v_score<85 then 'جيد' else 'ممتاز' end;

  select coalesce(jsonb_agg(jsonb_build_object('id',id,'metric',metric,'severity',severity,'status',status,'affects_score',affects_score,'title',title,'detail',detail,'suggested_action',suggested_action,'evidence',evidence,'source_type',source_type,'source_id',source_id,'detected_at',detected_at,'due_at',due_at) order by case severity when 'critical' then 1 when 'high' then 2 when 'medium' then 3 else 4 end,detected_at desc),'[]'::jsonb)
  into v_issues from (select * from public.performance_evidence where admin_id=subject and status in('open','confirmed') order by detected_at desc limit 30)e;
  select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'theme',s.theme,'team',s.team,'sentiment',s.sentiment,'severity',s.severity,'confidence',s.confidence,'status',s.status,'detected_at',s.detected_at,'visit_id',s.patient_visit_id) order by s.detected_at desc),'[]'::jsonb)
  into v_feedback from (select * from public.patient_feedback_signals where admin_id=subject and sentiment='negative' and status in('open','confirmed') order by detected_at desc limit 20)s;

  if v_open_issues>0 then v_steps:=v_steps||jsonb_build_array('صحح '||v_open_issues||' مشكلة بيانات مفتوحة؛ التصحيح المبكر يحسن جودة التسجيل.');end if;
  if v_att_score is not null and v_att_score<75 then v_steps:=v_steps||jsonb_build_array('راجع مواعيد الحضور والانصراف وقلل التأخير والخروج المبكر خلال الفترة القادمة.');end if;
  if v_task_score is not null and v_task_score<75 then v_steps:=v_steps||jsonb_build_array('ابدأ بالمهام ذات الموعد الأقرب وسلّم للمراجعة قبل موعد الاستحقاق.');end if;
  if v_task_quality_score is not null and v_task_quality_score<75 then v_steps:=v_steps||jsonb_build_array('راجع المطلوب قبل التسليم لتقليل رجوع المهام للتعديل وتحسين الاعتماد من أول مرة.');end if;
  if v_clinical_score is not null and v_clinical_score<75 then v_steps:=v_steps||jsonb_build_array('أكمل بيانات القياسات الطبية الأساسية قبل إنهاء إدخال الزيارة.');end if;
  if v_role_score is not null and v_role_score<75 then v_steps:=v_steps||jsonb_build_array('ركز على أضعف مؤشر في دورك الوظيفي وراجع مستهدفه داخل تفاصيل الأداء.');end if;
  if v_patient_score is not null and v_patient_sample>=5 and v_patient_score<75 then v_steps:=v_steps||jsonb_build_array('راجع ملاحظات تجربة المرضى المتكررة وركز على وضوح التواصل وجودة الخدمة.');end if;
  if jsonb_array_length(v_steps)=0 and v_score is not null then v_steps:=jsonb_build_array('حافظ على مستوى الأداء الحالي وراقب الاتجاه مقارنة بالفترة السابقة.');end if;

  return jsonb_build_object('admin_id',subject,'name',v_name,'primary_role',v_primary_role,'roles',v_roles,'role_breakdown',v_role_breakdown,
    'from',p_from,'to',p_to,'score',v_score,'band',v_band,'provisional',v_provisional,'confidence',v_conf,'dimensions',v_dims,
    'issues',v_issues,'feedback',v_feedback,'improvement_steps',v_steps,'sample_total',v_total_sample,
    'method','تقييم ومتابعة وتوجيه فقط — لا يرتبط بالخصم أو الرواتب');
end $function$;

CREATE OR REPLACE FUNCTION public.staff_kpis(p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS TABLE(admin_id uuid, admin_name text, admin_role text, kpi text, value numeric, sample integer, target numeric, weight numeric, score numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
declare v_days numeric;
begin
  if public.my_role() not in ('super_admin','general_manager') then raise exception 'غير مصرح'; end if;
  v_days := greatest(1, extract(epoch from (p_to - p_from)) / 86400.0);
  return query
  with ci as (
    select c.id, c.created_by, c.assigned_designer, c.created_at,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='initial_approval') as t_init,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='in_design') as t_design,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='final_approval') as t_final,
      (select min((e->>'at')::timestamptz) from jsonb_array_elements(coalesce(c.stage_history,'[]'::jsonb)) e where e->>'stage'='ready_to_publish') as t_ready,
      exists(select 1 from public.activity_log a where a.content_id = c.id and a.to_stage = 'needs_revision') as had_rev
    from public.content_items c
  ),
  decisions as (
    select a.actor_id, a.created_at, a.from_stage, a.action,
           a.created_at - lag(a.created_at) over (partition by a.content_id order by a.created_at) as gap
    from public.activity_log a
  ),
  perf as (
    select c.created_by, cp.published_at,
           cp.engagement::numeric / nullif(avg(cp.engagement) over (partition by cp.brand), 0) as ratio
    from public.content_performance(120) cp join public.content_items c on c.id = cp.content_id
  ),
  fc as (
    select distinct on (l.id) l.id, l.received_at, s.changed_by, s.changed_at
    from public.leads l join public.lead_status_log s on s.lead_id = l.id and s.changed_at >= l.received_at
    where l.received_at >= p_from and l.received_at < p_to and s.changed_by is not null
    order by l.id, s.changed_at
  ),
  m(who, k, val, n) as (
    select created_by, 'content_created', count(*)::numeric, count(*)::int from ci where created_at >= p_from and created_at < p_to and created_by is not null group by created_by
    union all select created_by, 'first_pass_rate', 100*avg((not had_rev)::int), count(*)::int from ci where created_at >= p_from and created_at < p_to and t_ready is not null and created_by is not null group by created_by
    union all select created_by, 'idea_to_approval_hours', avg(extract(epoch from (t_ready - t_init))/3600), count(*)::int from ci where t_init >= p_from and t_init < p_to and t_ready >= t_init and created_by is not null group by created_by
    union all select created_by, 'post_engagement_ratio', avg(ratio), count(*)::int from perf where published_at >= p_from and published_at < p_to and ratio is not null and created_by is not null group by created_by
    union all select assigned_designer, 'designs_delivered', count(*)::numeric, count(*)::int from ci where t_final >= p_from and t_final < p_to and assigned_designer is not null group by assigned_designer
    union all select assigned_designer, 'design_turnaround_hours', avg(extract(epoch from (t_final - t_design))/3600), count(*)::int from ci where t_final >= p_from and t_final < p_to and t_design is not null and t_final >= t_design and assigned_designer is not null group by assigned_designer
    union all select assigned_designer, 'design_first_pass_rate', 100*avg((not had_rev)::int), count(*)::int from ci where t_final >= p_from and t_final < p_to and assigned_designer is not null group by assigned_designer
    union all select actor_id, 'approval_response_hours', avg(extract(epoch from gap)/3600), count(*)::int from decisions where gap is not null and created_at >= p_from and created_at < p_to and from_stage in ('initial_approval','final_approval') and (action in ('اعتماد نهائي','اعتماد','طلب تعديل') or action like 'اعتماد أولي%') and actor_id is not null group by actor_id
    union all select actor_id, 'approvals_done', count(*)::numeric, count(*)::int from decisions where created_at >= p_from and created_at < p_to and from_stage in ('initial_approval','final_approval') and (action in ('اعتماد نهائي','اعتماد','طلب تعديل') or action like 'اعتماد أولي%') and actor_id is not null group by actor_id
    union all select employee_id, 'lead_attempts', count(*)::numeric, count(*)::int from public.lead_attempts where attempt_date >= p_from and attempt_date < p_to and employee_id is not null group by employee_id
    union all select changed_by, 'lead_first_contact_minutes', avg(extract(epoch from (changed_at - received_at))/60), count(*)::int from fc group by changed_by
    union all select booked_by, 'bookings_made', count(*)::numeric, count(*)::int from public.leads where booked_by is not null and booking_date >= p_from::date and booking_date < p_to::date group by booked_by
    union all select assignee_id, 'tasks_on_time_rate', 100*avg((completed_at <= due_at)::int), count(*)::int from public.tasks where status = 'done' and completed_at >= p_from and completed_at < p_to and due_at is not null group by assignee_id
    union all select assignee_id, 'tasks_overdue_now', (count(*) filter (where due_at < now()))::numeric, count(*)::int from public.tasks where status not in ('done','cancelled') and assignee_id is not null group by assignee_id
  )
  select a.id, a.name, a.role, d.kpi, mm.val, coalesce(mm.n, 0),
         round(t.target * case when d.scales then v_days/30 else 1 end, 1), t.weight,
         case when mm.val is null or coalesce(mm.n, 0) < d.min_sample then null
              when d.direction = 'higher' then least(100, round(100 * mm.val / nullif(t.target * case when d.scales then v_days/30 else 1 end, 0), 1))
              else case when mm.val <= t.target then 100 else least(100, round(100 * t.target / nullif(mm.val, 0), 1)) end end
    from public.admins a
    join public.kpi_targets t on t.role = a.role
    join public.kpi_defs d on d.kpi = t.kpi
    left join m mm on mm.who = a.id and mm.k = d.kpi
   where a.active
   order by a.name, d.sort_order;
end $function$;

CREATE OR REPLACE FUNCTION public.task_generate_due_recurrences()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.task_recurrences%rowtype; v_count integer:=0; v_next timestamptz; v_due timestamptz;
  v_task_id uuid; v_open boolean; v_guard integer;
begin
  for r in select * from public.task_recurrences where active and next_run_at<=now()
    and (ends_at is null or next_run_at::date<=ends_at) order by next_run_at for update skip locked
  loop
    select exists(select 1 from public.tasks t where t.recurrence_id=r.id and t.status not in ('done','cancelled')) into v_open;
    v_task_id:=null;
    if not v_open then
      v_due:=case when r.due_offset_days is null then null else now()+make_interval(days=>r.due_offset_days) end;
      insert into public.tasks(project_id,parent_task_id,title,description,expected_output,assignee_id,created_by,status,priority,due_at,recurrence_id,recurrence_occurrence)
      values(r.project_id,r.parent_task_id,r.title,r.description,r.expected_output,r.assignee_id,r.created_by,'todo',r.priority,v_due,r.id,r.next_occurrence)
      on conflict (recurrence_id,recurrence_occurrence) where recurrence_id is not null do nothing
      returning id into v_task_id;
      if v_task_id is not null then
        insert into public.task_notifications(recipient_id,task_id,kind,message)
        values(r.assignee_id,v_task_id,'assigned','تم إنشاء المهمة الدورية: '||r.title) on conflict do nothing;
        v_count:=v_count+1;
      end if;
    end if;
    v_next:=public.task_recurrence_step(r.next_run_at,r.interval_value,r.interval_unit); v_guard:=0;
    while v_next<=now() and v_guard<1000 loop
      v_next:=public.task_recurrence_step(v_next,r.interval_value,r.interval_unit); v_guard:=v_guard+1;
    end loop;
    update public.task_recurrences set next_run_at=v_next,
      next_occurrence=next_occurrence+case when v_open then 0 else 1 end,
      active=(ends_at is null or v_next::date<=ends_at),updated_at=now() where id=r.id;
  end loop;
  return v_count;
end $function$;

CREATE OR REPLACE FUNCTION public.task_notify_due_soon()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_count integer;
begin
  insert into public.task_notifications(recipient_id, task_id, kind, message, reference_date)
    select t.assignee_id, t.id, 'due_soon', 'موعد المهمة خلال 24 ساعة: ' || t.title, current_date
      from public.tasks t
     where t.assignee_id is not null and t.status not in ('done','cancelled')
       and t.due_at > now() and t.due_at <= now() + interval '24 hours'
    on conflict do nothing;
  get diagnostics v_count = row_count;
  return v_count;
end $function$;

CREATE OR REPLACE FUNCTION public.task_refresh_overdue_notifications()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n integer;
begin
 if public.my_admin_id() is null then raise exception 'Authentication required';end if;
 insert into public.task_notifications(recipient_id,task_id,kind,message,reference_date)
 select public.my_admin_id(),t.id,'overdue','المهمة متأخرة: '||t.title,current_date from public.task_list_visible() t
 where t.status not in ('done','cancelled','review') and t.due_at<now() on conflict do nothing;
 get diagnostics n=row_count;return n;
end $function$;

CREATE OR REPLACE FUNCTION public.weekly_marketing_report_data(p_days integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_to timestamptz := now();
  v_from timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days,7), 31)));
  v_prev timestamptz := now() - make_interval(days => 2*greatest(1, least(coalesce(p_days,7), 31)));
  v_pub jsonb; v_totals jsonb; v_prev_totals jsonb; v_top jsonb; v_low jsonb; v_fmt jsonb; v_hours jsonb;
  v_sched jsonb; v_ads jsonb; v_leads jsonb; v_msgs jsonb; v_tasks jsonb; v_pending jsonb; v_followers jsonb;
begin
  -- المحتوى المنشور في الفترة (+ الروابط والأرقام)
  select coalesce(jsonb_agg(x order by x->>'published_at' desc), '[]'::jsonb) into v_pub from (
    select jsonb_build_object('id', c.id, 'title', c.title, 'brand', c.brand, 'format', c.content_format, 'published_at', c.published_at,
      'by_claude', c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c', 'url', coalesce(j.facebook_permalink, j.instagram_permalink, c.published_url),
      'fb_url', j.facebook_permalink, 'ig_url', j.instagram_permalink,
      'reach', coalesce(i.fb_reach,0) + coalesce(i.ig_reach,0), 'views', coalesce(i.fb_views,0) + coalesce(i.ig_views,0),
      'reactions', coalesce(i.fb_reactions,0) + coalesce(i.ig_likes,0), 'comments', coalesce(i.fb_comments,0) + coalesce(i.ig_comments,0),
      'shares', coalesce(i.fb_shares,0) + coalesce(i.ig_shares,0), 'saves', coalesce(i.ig_saves,0),
      'interactions', coalesce(i.fb_reactions,0)+coalesce(i.fb_comments,0)+coalesce(i.fb_shares,0)+coalesce(i.ig_interactions,0)) x
    from public.content_items c
    left join public.post_insights i on i.content_id = c.id
    left join lateral (select facebook_permalink, instagram_permalink from public.meta_publish_jobs where content_id = c.id and status = 'published' order by published_at desc nulls last limit 1) j on true
    where c.stage = 'published' and c.published_at >= v_from and c.published_at <= v_to
  ) s;

  select jsonb_build_object('posts', count(*), 'reach', coalesce(sum(coalesce(i.fb_reach,0)+coalesce(i.ig_reach,0)),0),
      'interactions', coalesce(sum(coalesce(i.fb_reactions,0)+coalesce(i.fb_comments,0)+coalesce(i.fb_shares,0)+coalesce(i.ig_interactions,0)),0),
      'claude_posts', count(*) filter (where c.created_by = 'a0fbdfee-d147-4282-b988-186a9ae3e88c'),
      'staff_posts', count(*) filter (where c.created_by <> 'a0fbdfee-d147-4282-b988-186a9ae3e88c'))
    into v_totals
    from public.content_items c left join public.post_insights i on i.content_id = c.id
   where c.stage = 'published' and c.published_at >= v_from and c.published_at <= v_to;
  select jsonb_build_object('posts', count(*), 'reach', coalesce(sum(coalesce(i.fb_reach,0)+coalesce(i.ig_reach,0)),0),
      'interactions', coalesce(sum(coalesce(i.fb_reactions,0)+coalesce(i.fb_comments,0)+coalesce(i.fb_shares,0)+coalesce(i.ig_interactions,0)),0))
    into v_prev_totals
    from public.content_items c left join public.post_insights i on i.content_id = c.id
   where c.stage = 'published' and c.published_at >= v_prev and c.published_at < v_from;

  -- أفضل وأضعف 3 منشورات بالتفاعل
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_top from (select e as x from jsonb_array_elements(v_pub) e order by (e->>'interactions')::int desc limit 3) s;
  select coalesce(jsonb_agg(x), '[]'::jsonb) into v_low from (select e as x from jsonb_array_elements(v_pub) e where (e->>'reach')::int > 0 order by (e->>'interactions')::numeric / nullif((e->>'reach')::numeric,0) asc nulls last limit 3) s;

  -- أداء كل نوع محتوى + أفضل ساعات النشر (توقيت القاهرة)
  select coalesce(jsonb_agg(jsonb_build_object('format', f, 'posts', n, 'avg_reach', round(r), 'avg_interactions', round(it)) order by it desc), '[]'::jsonb) into v_fmt from (
    select e->>'format' f, count(*) n, avg((e->>'reach')::numeric) r, avg((e->>'interactions')::numeric) it from jsonb_array_elements(v_pub) e group by 1) s;
  select coalesce(jsonb_agg(jsonb_build_object('hour', h, 'posts', n, 'avg_interactions', round(it)) order by it desc), '[]'::jsonb) into v_hours from (
    select extract(hour from (e->>'published_at')::timestamptz at time zone 'Africa/Cairo')::int h, count(*) n, avg((e->>'interactions')::numeric) it from jsonb_array_elements(v_pub) e group by 1) s;

  -- المجدول للأسبوع الجاي
  select coalesce(jsonb_agg(jsonb_build_object('title', title, 'brand', brand, 'format', content_format, 'at', scheduled_publish_at) order by scheduled_publish_at), '[]'::jsonb) into v_sched
    from public.content_items where stage = 'scheduled' and scheduled_publish_at between v_to and v_to + interval '7 days';
  -- بانتظار الاعتماد/المراجعة
  select coalesce(jsonb_agg(jsonb_build_object('title', title, 'brand', brand, 'stage', stage, 'format', content_format, 'since', updated_at) order by updated_at), '[]'::jsonb) into v_pending
    from public.content_items where stage in ('initial_approval','final_approval','needs_revision','ready_to_publish');

  -- إعلانات (آخر استيراد من ميتا) + عدد النتائج
  select coalesce(jsonb_agg(jsonb_build_object('name', campaign_name, 'objective', objective, 'spent', amount_spent, 'reach', reach, 'results', results, 'indicator', result_indicator, 'cost_per_result', cost_per_result, 'ctr', ctr, 'from', reporting_start, 'to', reporting_end) order by amount_spent desc nulls last), '[]'::jsonb) into v_ads
    from public.ad_campaigns;

  -- ليدز الأسبوع (أعداد بس، من غير أي بيانات شخصية)
  select jsonb_build_object('new_leads', count(*) filter (where created_at >= v_from), 'from_ads', count(*) filter (where created_at >= v_from and (meta_campaign_id is not null or acquisition_type ilike '%ad%' or acquisition_type ilike '%paid%' or acquisition_type ilike '%إعلان%')),
      'booked', count(*) filter (where booking_date >= v_from::date and booking_date <= v_to::date),
      'prev_new_leads', count(*) filter (where created_at >= v_prev and created_at < v_from)) into v_leads from public.leads;
  select jsonb_build_object('messages', count(*) filter (where updated_at >= v_from), 'needing_reply', count(*) filter (where status = 'new')) into v_msgs from public.social_messages;

  -- متابعين (إدخال يدوي أسبوعي)
  select coalesce(jsonb_agg(jsonb_build_object('week', week_start, 'reach', reach, 'engagement_rate', engagement_rate, 'new_followers', new_followers) order by week_start desc), '[]'::jsonb) into v_followers
    from (select * from public.weekly_social_metrics order by week_start desc limit 4) w;

  -- مهام مشروع التسويق (حالة كل مهمة + مسؤولها)
  select coalesce(jsonb_agg(jsonb_build_object('title', t.title, 'status', t.status, 'assignee', a.name, 'due', t.due_at, 'overdue', t.status not in ('done','cancelled') and t.due_at < now(), 'updated_at', t.updated_at) order by t.due_at), '[]'::jsonb) into v_tasks
    from public.tasks t left join public.admins a on a.id = t.assignee_id
   where t.project_id = '1b618cc4-7e28-4d9d-bb0a-17f3bdf71f32' and t.title <> 'التقرير الأسبوعي لتسويق سونو' and t.status <> 'cancelled';

  return jsonb_build_object(
    'period', jsonb_build_object('from', v_from, 'to', v_to, 'days', greatest(1, least(coalesce(p_days,7), 31))),
    'totals', v_totals, 'previous_totals', v_prev_totals, 'published', v_pub, 'top_posts', v_top, 'weakest_posts', v_low,
    'by_format', v_fmt, 'by_hour_cairo', v_hours, 'scheduled_next_7_days', v_sched, 'waiting_approval', v_pending,
    'ads', v_ads, 'leads', v_leads, 'social_messages', v_msgs, 'weekly_social_metrics', v_followers, 'marketing_project_tasks', v_tasks);
end $function$;

CREATE OR REPLACE FUNCTION public.weekly_midweek_nudge()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r public.weekly_reports; total int; open_n int; rec record; n int := 0; mgr uuid;
  proj uuid := '1b618cc4-7e28-4d9d-bb0a-17f3bdf71f32';
begin
  select * into r from public.weekly_reports where week_end >= current_date - 10 order by week_end desc, created_at desc limit 1;
  if not found then return 0; end if;
  select count(*), count(*) filter (where status not in ('done','cancelled')) into total, open_n
    from public.tasks where project_id = proj and description like '%[weekly:' || r.id || ':%' and status <> 'cancelled';
  if total = 0 or open_n = 0 then return 0; end if;
  select manager_id into mgr from public.task_projects where id = proj;
  for rec in
    select distinct on (assignee_id) assignee_id, id, title,
           count(*) over (partition by assignee_id) as mine
      from public.tasks
     where project_id = proj and description like '%[weekly:' || r.id || ':%' and status not in ('done','cancelled')
     order by assignee_id, due_at
  loop
    insert into public.task_notifications(recipient_id, task_id, kind, message)
      values (rec.assignee_id, rec.id, 'due_soon', 'تذكير منتصف الأسبوع: عندك ' || rec.mine || ' من مقترحات تقرير الجمعة لسه مفتوحة — أقربها: ' || rec.title)
      on conflict do nothing;
    n := n + 1;
  end loop;
  if mgr is not null then
    select id into rec.id from public.tasks where project_id = proj and description like '%[weekly:' || r.id || ':%' and status not in ('done','cancelled') order by due_at limit 1;
    insert into public.task_notifications(recipient_id, task_id, kind, message)
      values (mgr, rec.id, 'due_soon', 'منتصف الأسبوع: ' || open_n || ' من ' || total || ' مقترحات تقرير الجمعة لسه مفتوحة')
      on conflict do nothing;
    n := n + 1;
  end if;
  return n;
end $function$;

-- ---------- totals: cancelled tasks are not counted anywhere (owner «نشيل المهام الملغاة من العدد») ----------
CREATE OR REPLACE FUNCTION public.business_strategy_snapshot(p_period text DEFAULT 'week'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare from_ts timestamptz; result jsonb;
begin
 if not public.business_manager() then raise exception 'Management access required'; end if;
 from_ts:=case p_period when 'today' then date_trunc('day',now()) when 'month' then date_trunc('month',now()) else date_trunc('week',now()) end;
 select jsonb_build_object(
 'period',p_period,'generated_at',now(),
 'needs_decision',jsonb_build_object(
   'recommendations',coalesce((select jsonb_agg(to_jsonb(r) order by case r.priority when 'critical' then 1 when 'high' then 2 when 'medium' then 3 else 4 end,r.created_at desc) from (select id,title,rationale,recommendation_type,priority,status,expected_metric,expected_direction,brand,specialty,service,measure_after,created_at from public.business_recommendations where status in ('proposed','approved') order by created_at desc limit 30) r),'[]'::jsonb),
   'decisions_due',coalesce((select jsonb_agg(to_jsonb(d) order by d.review_on,d.decided_at desc) from (select id,title,decision,reason,scope,expected_metric,review_on,status,decided_at from public.business_decisions where status in ('active','review_due') and review_on is not null and review_on<=current_date order by review_on,decided_at desc limit 30) d),'[]'::jsonb),
   'knowledge_review_due',coalesce((select jsonb_agg(to_jsonb(k) order by k.review_after) from (select id,knowledge_type,title,statement,status,confidence,review_after,expires_at from public.business_knowledge_items where status in ('manager_approved','validated_by_data') and review_after is not null and review_after<=now() order by review_after limit 30) k),'[]'::jsonb)
 ),
 'opportunities',coalesce((select jsonb_agg(to_jsonb(k) order by (k.status='validated_by_data') desc,k.confidence desc,k.created_at desc) from (select id,knowledge_type,title,statement,status,confidence,confidence_reason,brand,specialty,service,audience,tags,review_after,expires_at,created_at from public.business_knowledge_items where status in ('manager_approved','validated_by_data') and (expires_at is null or expires_at>now()) and knowledge_type in ('marketing_opportunity','service_insight','sales_insight','audience_insight','content_insight') order by (status='validated_by_data') desc,confidence desc,created_at desc limit 40) k),'[]'::jsonb),
 'recent_task_digest',coalesce((select jsonb_agg(to_jsonb(x) order by x.completed_at desc) from (select t.id,t.title,t.status,t.completed_at,t.due_at,p.id project_id,p.title project_title,a.id author_id,a.name author_name,wr.created_at result_created_at,case when wr.body is null then '' else left(regexp_replace(wr.body,E'[\\n\\r\\t ]+',' ','g'),420) end result_preview from public.tasks t left join public.task_projects p on p.id=t.project_id left join lateral (select w.* from public.task_work_results w where w.task_id=t.id and w.status='review' order by w.created_at desc limit 1) wr on true left join public.admins a on a.id=wr.author_id where t.completed_at>=from_ts and t.status<>'cancelled' order by t.completed_at desc limit 40) x),'[]'::jsonb),
 'top_campaigns',coalesce((select jsonb_agg(to_jsonb(x) order by x.cost_per_result asc nulls last,x.results desc) from (select c.id,c.campaign_name,round(coalesce(sum(p.spend),0),2) spend,round(coalesce(sum(p.results),0),2) results,round(coalesce(sum(p.leads),0),2) leads,round(case when sum(p.results)>0 then sum(p.spend)/sum(p.results) end,2) cost_per_result,round(case when sum(p.leads)>0 then sum(p.spend)/sum(p.leads) end,2) cost_per_lead,round(case when sum(p.spend)>0 then sum(p.ctr*p.spend)/sum(p.spend) end,2) weighted_ctr,max(p.updated_at) performance_updated_at from public.meta_campaigns c join public.meta_ads a on a.campaign_id=c.id join public.meta_ad_performance_lifetime p on p.ad_id=a.id group by c.id,c.campaign_name having sum(p.spend)>0 order by cost_per_result asc nulls last,results desc limit 15) x),'[]'::jsonb),
 'creative_signals',jsonb_build_object(
   'specialties',coalesce((select jsonb_agg(to_jsonb(x) order by x.results desc,x.spend desc) from (select coalesce(nullif(trim(a.specialty),''),'غير مصنف') label,round(sum(p.spend),2) spend,round(sum(p.results),2) results,round(sum(p.leads),2) leads,round(case when sum(p.results)>0 then sum(p.spend)/sum(p.results) end,2) cpr from public.meta_ads a join public.meta_ad_performance_lifetime p on p.ad_id=a.id group by 1 having sum(p.spend)>0 order by results desc,spend desc limit 10) x),'[]'::jsonb),
   'angles',coalesce((select jsonb_agg(to_jsonb(x) order by x.results desc,x.spend desc) from (select coalesce(nullif(trim(a.content_angle),''),'غير مصنف') label,round(sum(p.spend),2) spend,round(sum(p.results),2) results,round(sum(p.leads),2) leads,round(case when sum(p.results)>0 then sum(p.spend)/sum(p.results) end,2) cpr from public.meta_ads a join public.meta_ad_performance_lifetime p on p.ad_id=a.id group by 1 having sum(p.spend)>0 order by results desc,spend desc limit 10) x),'[]'::jsonb),
   'hooks',coalesce((select jsonb_agg(to_jsonb(x) order by x.results desc,x.spend desc) from (select coalesce(nullif(trim(a.hook_type),''),'غير مصنف') label,round(sum(p.spend),2) spend,round(sum(p.results),2) results,round(sum(p.leads),2) leads,round(case when sum(p.results)>0 then sum(p.spend)/sum(p.results) end,2) cpr from public.meta_ads a join public.meta_ad_performance_lifetime p on p.ad_id=a.id group by 1 having sum(p.spend)>0 order by results desc,spend desc limit 10) x),'[]'::jsonb),
   'creative_types',coalesce((select jsonb_agg(to_jsonb(x) order by x.results desc,x.spend desc) from (select coalesce(nullif(trim(a.creative_type),''),'غير مصنف') label,round(sum(p.spend),2) spend,round(sum(p.results),2) results,round(sum(p.leads),2) leads,round(case when sum(p.results)>0 then sum(p.spend)/sum(p.results) end,2) cpr from public.meta_ads a join public.meta_ad_performance_lifetime p on p.ad_id=a.id group by 1 having sum(p.spend)>0 order by results desc,spend desc limit 10) x),'[]'::jsonb),
   'ctas',coalesce((select jsonb_agg(to_jsonb(x) order by x.results desc,x.spend desc) from (select coalesce(nullif(trim(a.cta_type),''),'غير مصنف') label,round(sum(p.spend),2) spend,round(sum(p.results),2) results,round(sum(p.leads),2) leads,round(case when sum(p.results)>0 then sum(p.spend)/sum(p.results) end,2) cpr from public.meta_ads a join public.meta_ad_performance_lifetime p on p.ad_id=a.id group by 1 having sum(p.spend)>0 order by results desc,spend desc limit 10) x),'[]'::jsonb)
 ),
 'attribution',jsonb_build_object('revenue_ready',false,'booked_meta_attributed',(select count(*) from public.vw_lead_meta_attribution v join public.leads l on l.id=v.lead_id where l.received_at>=from_ts and v.matched_meta_ad_id is not null and (l.booking_date is not null or l.booking_reference is not null)),'explanation','Meta spend/results are lifetime. Lead-to-booking attribution is available. Revenue/profit attribution is not yet deterministic, so ROAS is intentionally not calculated.')
 ) into result;
 return result;
end $function$;

CREATE OR REPLACE FUNCTION clinic_finance.home_inbox_before_inventory_stages()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare me uuid:=public.my_admin_id(); tasks jsonb:='[]'; contents jsonb; supplies jsonb; kpis jsonb:='[]'; notices jsonb; unread integer;
begin
 if not exists(select 1 from public.admins where id=me and active) then raise exception 'سجّل الدخول'; end if;
 if public.personal_home_tasks_allowed() then
  select coalesce(jsonb_agg(to_jsonb(x)),'[]') into tasks from (
   select 'task:'||n.id::text key,'task' type,n.task_id id,n.created_at at,
   case when n.kind='assigned' then 'تم تعيين مهمة جديدة لك: '||t.title||'. برجاء البدء في التنفيذ في أقرب وقت.' else n.message end message,
   n.read_at is not null native_read
   from public.task_notifications n join public.tasks t on t.id=n.task_id join public.task_projects p on p.id=t.project_id
   where p.archived_at is null and n.recipient_id=me and t.status<>'cancelled' and public.task_can_access(n.task_id)
   order by n.created_at desc limit 40) x;
 end if;
 select coalesce(jsonb_agg(to_jsonb(x)),'[]') into contents from (
 select 'content:'||id::text||':'||stage||':'||extract(epoch from changed_at)::text key,'content' type,id,changed_at at,
 case bucket when 'approval' then 'مادة في انتظار اعتمادك: ' when 'revision' then 'مادة مطلوب تعديلها: ' when 'design' then 'مادة في انتظار التصميم: ' else 'مادة جاهزة للنشر: ' end||title message,false native_read
 from public.personal_home_content() where bucket in ('approval','revision','design','publish') order by changed_at desc limit 100) x;
 select coalesce(jsonb_agg(jsonb_build_object('key','supply:'||(r->>'id')||':'||(r->>'status')||':'||(r->>'at'),
 'type','supply','id',r->>'id','at',r->>'at','message',case when r->>'status'='pending' then 'طلب مستلزمات بانتظار الصرف — '||(r->>'requester_name') when r->>'status'='rejected' then 'تم رفض طلب المستلزمات؛ راجع ملاحظة المسؤول' else 'تم صرف مستلزماتك — برجاء تأكيد الاستلام' end,'native_read',false)),'[]')
 into supplies from jsonb_array_elements(public.personal_home_supplies()) r;
 if public.my_role() in ('super_admin','general_manager') then
  select coalesce(jsonb_agg(to_jsonb(x)),'[]') into kpis from (
   select 'kpi:'||a.id::text key,'kpi' type,a.id id,a.created_at at,a.message message,(a.acknowledged_at is not null) native_read
   from public.staff_kpi_alerts a where a.created_at > now()-interval '21 days' order by a.created_at desc limit 20) x;
 end if;
 with all_items as (select value n from jsonb_array_elements(tasks||contents||supplies||kpis)),
 marked as (select n||jsonb_build_object('read',coalesce((n->>'native_read')::boolean,false) or exists(select 1 from public.personal_notice_reads r where r.admin_id=me and r.notice_key=n->>'key')) n from all_items),
 latest as (select n from marked order by (n->>'at')::timestamptz desc limit 80)
 select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc),'[]'),count(*) filter(where not (n->>'read')::boolean) into notices,unread from latest;
 return jsonb_build_object('notices',notices,'unread',unread,'limited',jsonb_array_length(tasks||contents||supplies||kpis)>80,'generated_at',now());
end $function$;
