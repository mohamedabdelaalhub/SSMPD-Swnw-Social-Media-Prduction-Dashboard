-- «الرسائل الدعائية» — shift checklist phase 3 (owner 2026-12-18 via main 10: «موافق» on the text and the daily count as proposed in
-- docs/ui-references/mockup 20261218-shift-checklist pages 5–6). Needs 20261218900000_shift_checklist first.
--
-- A daily list of patient files for the reception to message BY HAND: «افتح واتساب» opens wa.me with the ready text on the clinic
-- phone, nothing is sent by the system, no paid templates. «اتبعتت ✓» records the send. A phone number gets at most one promotional
-- message in 30 days (checked on the server under a lock), and a number that refused («المريض لا يريد رسائل») never comes back.
-- A number is also left out when the clinic already holds a refusal for that patient: clinic_reception.consents.allowed = false,
-- public.leads.do_not_contact, public.patient360_contacts (do_not_contact or opt_out).
-- Daily count = ceil(eligible numbers / 26 working days), so every number is reached about once a month and never more.
-- The message text is written by the owner / GM / super admin. While it still holds «...» (the offer not filled in) the list
-- is read-only and «اتبعتت» is refused.
-- Phone numbers are not copied: sends and refusals keep md5(normalised number) only, so a refusal follows the number across files.
--
-- New: public.promo_settings / promo_sends / promo_optouts (RLS on, no client grants);
--   internal public.promo_phone(text), public.promo_pool(), public.promo_counts(date);
--   public.promo_today()                      today's list (reception / customer service / managers)
--   public.promo_mark(patient, action)        sent / undo (own, today) / optout
--   public.promo_admin(action, payload)       managers: get / text
-- Shift checklist: new automatic source 'promo' and «افتح» target 'promo'; the seeded morning task «إرسال الرسائل الدعائية للمرضى»
-- turns automatic (done when today's count is reached). shift_checklist_eval is kept as shift_checklist_eval_p1 and wrapped.
-- Rollback: supabase/rollbacks/20261218910000_shift_promo.rollback.sql · Live dry-run: tests/shift-promo-live-rollback.sql

begin;
do $g$ begin
  if to_regclass('public.shift_checklist_tasks') is null then raise exception 'طبّق 20261218900000_shift_checklist أولًا'; end if;
  if to_regclass('public.promo_sends') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $g$;

create table public.promo_settings(
  id boolean primary key default true check (id),
  message_text text not null check (length(btrim(message_text)) between 10 and 1000),
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now());
insert into public.promo_settings(id, message_text) values (true,
  'مرحبًا، يسعد مركز عيادات سونو التخصصية تذكيركم بعرض هذا الشهر على ... للحجز ردّ على هذه الرسالة.');

create table public.promo_sends(
  id uuid primary key default gen_random_uuid(),
  patient_id uuid not null references clinic_reception.patients(id),
  phone_key text not null check (phone_key ~ '^[0-9a-f]{32}$'),
  work_day date not null,
  sent_by uuid not null references public.admins(id),
  sent_at timestamptz not null default now());
create index promo_sends_key on public.promo_sends(phone_key, sent_at desc);
create index promo_sends_day on public.promo_sends(work_day);

create table public.promo_optouts(
  phone_key text primary key check (phone_key ~ '^[0-9a-f]{32}$'),
  patient_id uuid not null references clinic_reception.patients(id),
  recorded_by uuid not null references public.admins(id),
  recorded_at timestamptz not null default now());

alter table public.promo_settings enable row level security;
alter table public.promo_sends enable row level security;
alter table public.promo_optouts enable row level security;
revoke all on public.promo_settings, public.promo_sends, public.promo_optouts from public, anon, authenticated;

-- ---------- internal ----------
-- '01xxxxxxxxx' / '+20 1x…' / '00201…' / Arabic-Indic digits → '201xxxxxxxxx'; anything else → null (not messaged)
create function public.promo_phone(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select case when x ~ '^01[0-9]{9}$' then '2' || x when x ~ '^201[0-9]{9}$' then x end
    from (select regexp_replace(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[^0-9]', '', 'g'), '^00', '') x) s $$;

-- one file per eligible number (live, non-training workspaces; refusals left out)
create function public.promo_pool() returns table(patient_id uuid, phone text, phone_key text, file_no text, name text, created_at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  with f as (
    select p.id, p.patient_id as pub_id, p.file_no, p.name, p.created_at, public.promo_phone(p.phone) as ph
      from clinic_reception.patients p
      join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' and not coalesce(w.training, false)),
  k as (select f.*, md5(f.ph) as key from f where f.ph is not null),
  blocked as (
    select o.phone_key as key from public.promo_optouts o
    union select k.key from k join clinic_reception.consents c on c.patient_id = k.id and not c.allowed
    union select k.key from k join public.leads l on k.pub_id is not null and l.patient_id = k.pub_id and l.do_not_contact
    union select k.key from k join public.patient360_contacts pc on k.pub_id is not null and pc.patient_id = k.pub_id
                               and (pc.do_not_contact or pc.contact_consent = 'opt_out'))
  select distinct on (k.key) k.id, k.ph, k.key, k.file_no, k.name, k.created_at
    from k where not exists (select 1 from blocked b where b.key = k.key)
   order by k.key, k.created_at, k.id $$;

-- {base, n, sent, ready} for one work day
create function public.promo_counts(p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare b int; s int; t text;
begin
  select count(*) into b from public.promo_pool();
  select count(*) into s from public.promo_sends where work_day = p_day;
  select message_text into t from public.promo_settings;
  return jsonb_build_object('base', b, 'n', case when b = 0 then 0 else ceil(b / 26.0)::int end, 'sent', s,
    'ready', t is not null and position('...' in t) = 0 and position('…' in t) = 0);
end $$;

-- ---------- public ----------
create function public.promo_today() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d date := clinic_reception.business_day(now()); c jsonb; t text; rows jsonb;
  mgr boolean := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('owner');
begin
  if me is null or not (mgr or public.has_role('reception') or public.has_role('customer_service')) then
    raise exception 'قائمة الرسائل الدعائية لموظفي الاستقبال وخدمة العملاء' using errcode = '42501'; end if;
  c := public.promo_counts(d);
  select message_text into t from public.promo_settings;
  with sent as (
    select s.patient_id, s.sent_at, s.sent_by, p.file_no, p.name, public.promo_phone(p.phone) as phone
      from public.promo_sends s join clinic_reception.patients p on p.id = s.patient_id where s.work_day = d),
  nxt as (
    select q.patient_id, q.file_no, q.name, q.phone,
           (select max(s.sent_at) from public.promo_sends s where s.phone_key = q.phone_key) as last_sent
      from public.promo_pool() q
     where not exists (select 1 from public.promo_sends s where s.phone_key = q.phone_key and s.sent_at > now() - interval '30 days')
     order by 5 asc nulls first, q.created_at, q.patient_id
     limit greatest((c->>'n')::int - (c->>'sent')::int, 0))
  select coalesce(jsonb_agg(r order by r.ord, r.at nulls last, r.file_no), '[]') into rows from (
    select 0 as ord, s.sent_at as at, s.patient_id as id, s.file_no, s.name, s.phone, true as sent,
           s.sent_by = me as mine, s.sent_at,
           (select max(v.opened_at) from clinic_reception.visits v where v.patient_id = s.patient_id) as last_visit
      from sent s
    union all
    select 1, null, n.patient_id, n.file_no, n.name, n.phone, false, false, null,
           (select max(v.opened_at) from clinic_reception.visits v where v.patient_id = n.patient_id)
      from nxt n) r;
  return c || jsonb_build_object('day', d, 'text', t, 'manager', mgr, 'rows', rows);
end $$;

create function public.promo_mark(p_patient uuid, p_action text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); d date := clinic_reception.business_day(now()); q record; c jsonb; k text;
begin
  if me is null or not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('super_admin')
                        or public.has_role('general_manager') or public.has_role('owner')) then
    raise exception 'قائمة الرسائل الدعائية لموظفي الاستقبال وخدمة العملاء' using errcode = '42501'; end if;
  if p_action = 'undo' then
    delete from public.promo_sends where patient_id = p_patient and work_day = d and sent_by = me;
    if not found then raise exception 'لا يوجد إرسال لك اليوم لهذا الملف' using hint = 'stale'; end if;
  elsif p_action = 'optout' then
    select p.id, public.promo_phone(p.phone) ph into q from clinic_reception.patients p
      join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' and not coalesce(w.training, false)
     where p.id = p_patient;
    if q.id is null or q.ph is null then raise exception 'الملف غير موجود' using hint = 'stale'; end if;
    insert into public.promo_optouts(phone_key, patient_id, recorded_by) values (md5(q.ph), q.id, me) on conflict (phone_key) do nothing;
  elsif p_action = 'sent' then
    select * into q from public.promo_pool() x where x.patient_id = p_patient;
    if q.patient_id is null then raise exception 'هذا الملف ليس في قائمة الرسائل (رفض الرسائل أو لا يوجد رقم صحيح)' using hint = 'stale'; end if;
    k := q.phone_key;
    perform pg_advisory_xact_lock(hashtext('promo_send:' || k));
    perform pg_advisory_xact_lock(hashtext('promo_day:' || d));
    if exists (select 1 from public.promo_sends s where s.phone_key = k and s.sent_at > now() - interval '30 days') then
      raise exception 'وصلت رسالة دعائية لهذا الرقم خلال آخر 30 يومًا' using hint = 'stale'; end if;
    c := public.promo_counts(d);
    if not (c->>'ready')::boolean then raise exception 'نص الرسالة لم يكتمل بعد — يكمله المدير أولًا' using hint = 'stale'; end if;
    if (c->>'sent')::int >= (c->>'n')::int then raise exception 'اكتملت قائمة اليوم' using hint = 'stale'; end if;
    insert into public.promo_sends(patient_id, phone_key, work_day, sent_by) values (q.patient_id, k, d, me);
  else
    raise exception 'إجراء غير معروف';
  end if;
  return public.promo_today();
end $$;

create function public.promo_admin(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); t text; c jsonb; d date := clinic_reception.business_day(now());
begin
  if me is null or not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('owner')) then
    raise exception 'ليس لديك صلاحية تعديل الرسائل الدعائية' using errcode = '42501'; end if;
  if p_action = 'text' then
    t := btrim(coalesce(p->>'text', ''));
    if length(t) not between 10 and 1000 then raise exception 'النص بين 10 و1000 حرف'; end if;
    update public.promo_settings set message_text = t, updated_by = me, updated_at = now();
  elsif p_action <> 'get' then
    raise exception 'إجراء غير معروف';
  end if;
  c := public.promo_counts(d);
  select message_text into t from public.promo_settings;
  return c || jsonb_build_object('text', t,
    'optouts', (select count(*) from public.promo_optouts),
    'sent_30', (select count(*) from public.promo_sends where sent_at > now() - interval '30 days'),
    'updated_at', (select updated_at from public.promo_settings));
end $$;

-- ---------- shift checklist: source 'promo' and «افتح» target 'promo' ----------
alter table public.shift_checklist_tasks drop constraint shift_checklist_tasks_source_check;
alter table public.shift_checklist_tasks add constraint shift_checklist_tasks_source_check check (source in ('cases','doctors_arrived',
  'confirm_today','confirm_tomorrow','archive','usage_yesterday','supplies_today','doctor_accounts','platforms','day_closed','social_replies','promo'));
alter table public.shift_checklist_tasks drop constraint shift_checklist_tasks_open_target_check;
alter table public.shift_checklist_tasks add constraint shift_checklist_tasks_open_target_check check (open_target in ('journey','appointments',
  'patients','visits','operations','leads','comments','archive','accounting','promo'));

alter function public.shift_checklist_eval(text, date, uuid) rename to shift_checklist_eval_p1;
create function public.shift_checklist_eval(p_source text, p_day date, p_admin uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c jsonb; n int; s int;
begin
  if p_source <> 'promo' then return public.shift_checklist_eval_p1(p_source, p_day, p_admin); end if;
  c := public.promo_counts(p_day); n := (c->>'n')::int; s := (c->>'sent')::int;
  return jsonb_build_object('done', n = 0 or s >= n,
    'sub', case when n = 0 then 'لا توجد أرقام في قائمة اليوم'
                when not (c->>'ready')::boolean and s < n then 'نص الرسالة لم يكتمل بعد'
                else s || ' من ' || n || ' رسالة اليوم' end);
end $$;

update public.shift_checklist_tasks set mode = 'auto', source = 'promo', open_target = 'promo', updated_at = now()
 where list = 'morning' and title = 'إرسال الرسائل الدعائية للمرضى' and mode = 'manual' and created_by is null;

revoke all on function public.promo_phone(text) from public, anon, authenticated;
revoke all on function public.promo_pool() from public, anon, authenticated;
revoke all on function public.promo_counts(date) from public, anon, authenticated;
revoke all on function public.shift_checklist_eval(text, date, uuid) from public, anon, authenticated;
revoke all on function public.shift_checklist_eval_p1(text, date, uuid) from public, anon, authenticated;
revoke all on function public.promo_today() from public, anon;
revoke all on function public.promo_mark(uuid, text) from public, anon;
revoke all on function public.promo_admin(text, jsonb) from public, anon;
grant execute on function public.promo_today() to authenticated;
grant execute on function public.promo_mark(uuid, text) to authenticated;
grant execute on function public.promo_admin(text, jsonb) to authenticated;
commit;
