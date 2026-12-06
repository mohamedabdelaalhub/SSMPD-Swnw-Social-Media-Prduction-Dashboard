-- «رسايل الحجز» — فيزيتا + اكشف + كلينيدو from the same center phone (owner 2026-12-06, via main chat 7: «نفس الكلام لاكشف وكلينيدو»).
-- The phone app («SMS to URL Forwarder», docs/VEZEETA-SMS.md) gets ONE rule per platform sender, all to the same URL; the rule's URL
-- carries the platform: …/vezeeta-sms-ingest?src=vezeeta | akshef | clinidu (no src = vezeeta, as today). Same key for all three.
-- 1. public.vezeeta_sms.source: 'vezeeta' (default, every row so far) / 'akshef' / 'clinidu'.
-- 2. public.vezeeta_sms_ingest(key, sender, body, sent_at, source): service role only, the 4-argument one is kept unchanged.
-- 3. public.vezeeta_sms_list(...) also returns 'source' (the rest unchanged).
-- Still no parser and no automatic booking (each platform's real samples first). Rollback:
-- supabase/rollbacks/20261206450000_booking_sms_sources.rollback.sql · Live dry-run: tests/booking-sms-sources-live-rollback.sql
begin;

do $$ begin
  if to_regclass('public.vezeeta_sms') is null then raise exception 'طبّق 20261206100000 الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vezeeta_sms' and column_name = 'source') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.vezeeta_sms add column source text not null default 'vezeeta' check (source in ('vezeeta', 'akshef', 'clinidu'));

create function public.vezeeta_sms_ingest(p_key text, p_sender text, p_body text, p_sent_at timestamptz, p_source text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; src text := coalesce(nullif(btrim(lower(coalesce(p_source, ''))), ''), 'vezeeta');
begin
  if src not in ('vezeeta', 'akshef', 'clinidu') then return jsonb_build_object('ok', false, 'error', 'invalid_source'); end if;
  r := public.vezeeta_sms_ingest(p_key, p_sender, p_body, p_sent_at);
  if (r->>'ok')::boolean and (r->>'created')::boolean then
    update public.vezeeta_sms set source = src where id = (r->>'id')::uuid;
  end if;
  return r || jsonb_build_object('source', src);
end $$;
revoke all on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) to service_role;

create or replace function public.vezeeta_sms_list(p_workspace uuid, p_status text default null, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('new', 'done', 'ignored') then raise exception 'حالة غير صحيحة'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.received_at desc) from (
    select v.id, v.source, v.sender, v.body, v.sent_at, v.received_at, v.kind, v.parsed, v.status, v.note, v.reviewed_at,
           (select a.name from public.admins a where a.id = v.reviewed_by) as reviewed_by_name
      from public.vezeeta_sms v
     where p_status is null or v.status = p_status
     order by v.received_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x), '[]'::jsonb);
end $$;
revoke all on function public.vezeeta_sms_list(uuid, text, integer) from public, anon;
grant execute on function public.vezeeta_sms_list(uuid, text, integer) to authenticated;

commit;
