-- «رسايل فيزيتا» (owner 2026-12-06 via main chat 7: «اعمل البرنامج اللي اتكلمنا عنه»). Vezeeta has no export, API or e-mail: it
-- sends an SMS for every booking to the center's Android phone. An SMS forwarder app on that phone («SMS to URL Forwarder»,
-- docs/VEZEETA-SMS.md) posts each Vezeeta SMS to the edge function vezeeta-sms-ingest (secret header X-Vezeeta-Sms-Secret).
-- This file keeps every SMS AS IT CAME (no parsing yet: the automatic parser is added when the owner sends real samples) and
-- shows it to reception as «حجز فيزيتا جديد — راجعه».
--   * public.vezeeta_sms: the raw messages. msg_key unique (sha-256 of sender | text | sent time, computed by the function) →
--     a re-sent SMS is stored once. status new / done / ignored. kind / parsed are empty until the parser exists.
--     RLS on, no direct access for anon / authenticated (the text can carry a patient's name / phone: it stays in the database).
--   * public.vezeeta_sms_ingest(...): service role only. Validates sizes, rate limits (300 per hour), idempotent.
--   * public.vezeeta_sms_list(workspace, status, limit) / vezeeta_sms_mark(workspace, id, status, note): through
--     clinic_reception.access ('view' to read, 'book' to mark) AND the same role gate as «طلبات الموقع»: reception / customer
--     service / general manager / super admin.
-- Nothing is booked automatically and nothing is sent. Rollback: supabase/rollbacks/20261206100000_vezeeta_sms_inbox.rollback.sql
-- Live dry-run (rolled back): tests/vezeeta-sms-inbox-live-rollback.sql
begin;

do $$ begin
  if to_regprocedure('clinic_reception.access(uuid,text)') is null then raise exception 'مكونات الاستقبال غير موجودة'; end if;
  if to_regclass('public.vezeeta_sms') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.vezeeta_sms (
  id uuid primary key default gen_random_uuid(),
  msg_key text not null unique check (msg_key ~ '^[0-9a-f]{64}$'),
  sender text not null check (length(sender) between 1 and 60),
  body text not null check (length(body) between 1 and 2000),
  sent_at timestamptz,
  received_at timestamptz not null default now(),
  kind text check (kind is null or kind in ('booking', 'cancel', 'change', 'other')),
  parsed jsonb check (parsed is null or jsonb_typeof(parsed) = 'object'),
  status text not null default 'new' check (status in ('new', 'done', 'ignored')),
  note text check (note is null or length(note) <= 300),
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);
create index vezeeta_sms_status_created on public.vezeeta_sms (status, created_at desc);
alter table public.vezeeta_sms enable row level security;
revoke all on public.vezeeta_sms from public, anon, authenticated;

create function public.vezeeta_sms_ingest(p_key text, p_sender text, p_body text, p_sent_at timestamptz default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare existing uuid; new_id uuid; s text := btrim(coalesce(p_sender, '')); b text := btrim(coalesce(p_body, ''));
begin
  if p_key is null or p_key !~ '^[0-9a-f]{64}$' then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  if s = '' or length(s) > 60 or b = '' then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  if length(b) > 2000 then return jsonb_build_object('ok', false, 'error', 'too_long'); end if;
  select id into existing from public.vezeeta_sms where msg_key = p_key;
  if existing is not null then return jsonb_build_object('ok', true, 'id', existing, 'created', false); end if;
  if (select count(*) from public.vezeeta_sms where created_at > now() - interval '1 hour') >= 300 then
    return jsonb_build_object('ok', false, 'error', 'rate_limited'); end if;
  insert into public.vezeeta_sms (msg_key, sender, body, sent_at)
    values (p_key, s, b, case when p_sent_at between now() - interval '30 days' and now() + interval '1 day' then p_sent_at end)
    on conflict (msg_key) do nothing returning id into new_id;
  if new_id is null then
    select id into existing from public.vezeeta_sms where msg_key = p_key;
    return jsonb_build_object('ok', true, 'id', existing, 'created', false);
  end if;
  return jsonb_build_object('ok', true, 'id', new_id, 'created', true);
end $$;
revoke all on function public.vezeeta_sms_ingest(text, text, text, timestamptz) from public, anon, authenticated;
grant execute on function public.vezeeta_sms_ingest(text, text, text, timestamptz) to service_role;

create function public.vezeeta_sms_list(p_workspace uuid, p_status text default null, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل فيزيتا' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('new', 'done', 'ignored') then raise exception 'حالة غير صحيحة'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.received_at desc) from (
    select v.id, v.sender, v.body, v.sent_at, v.received_at, v.kind, v.parsed, v.status, v.note, v.reviewed_at,
           (select a.name from public.admins a where a.id = v.reviewed_by) as reviewed_by_name
      from public.vezeeta_sms v
     where p_status is null or v.status = p_status
     order by v.received_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x), '[]'::jsonb);
end $$;
revoke all on function public.vezeeta_sms_list(uuid, text, integer) from public, anon;
grant execute on function public.vezeeta_sms_list(uuid, text, integer) to authenticated;

create function public.vezeeta_sms_mark(p_workspace uuid, p_id uuid, p_status text, p_note text default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'book'); n integer;
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل فيزيتا' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('new', 'done', 'ignored') then raise exception 'حالة غير صحيحة'; end if;
  update public.vezeeta_sms set status = p_status,
    note = case when p_status = 'new' then null else left(nullif(btrim(coalesce(p_note, '')), ''), 300) end,
    reviewed_by = case when p_status = 'new' then null else me end,
    reviewed_at = case when p_status = 'new' then null else now() end
   where id = p_id;
  get diagnostics n = row_count;
  if n = 0 then raise exception 'الرسالة غير موجودة'; end if;
  return jsonb_build_object('ok', true, 'id', p_id, 'status', p_status);
end $$;
revoke all on function public.vezeeta_sms_mark(uuid, uuid, text, text) from public, anon;
grant execute on function public.vezeeta_sms_mark(uuid, uuid, text, text) to authenticated;

commit;
