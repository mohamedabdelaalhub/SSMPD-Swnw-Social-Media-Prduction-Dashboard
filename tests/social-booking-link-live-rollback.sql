-- Live dry-run of 20261207710000_social_booking_link.sql (Messenger / Instagram link). ONE transaction ending in ROLLBACK, run as postgres.
-- Nothing is kept, nothing is sent. Output: ONE table (step, expected, actual, ok) — no customer names.
--   L0 the agent's call (as service_role) for a request that has not reached the queue yet → 'received'
--   L1 the agent's call for a REAL external booking already in the queue (the newest booked one) → 'confirmed' + booking number + doctor
--   L2 the same for the newest booking waiting for reception (review / needs_time), if any → 'waiting_reception' + reason
--   R1 a PLAIN reception account lists the links (both rows, channel, 24-hour window); R2 «تمت المتابعة» saved once
--   A0 authenticated cannot call the agent's RPC
--   D0 INFO: which live doctor(s) count as د. دينا حسني (name match); D1 a booking from Dr. Dina's page (page_id) for ANOTHER doctor
--      (a dry-run pending row, rolled back) → waiting_reception «صفحة دينا لحجز د. دينا بس», queue row moved to review (never booked by itself)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- Booking inside a Messenger / Instagram conversation (owner 2026-12-07 «موافق على شكل المساعد وحجز ماسنجر», mockup
-- docs/ui-references/mockups/messenger-booking.html). Contract agreed with the WhatsApp-agent chat (option A, main chat 7):
--   the agent books on Masa exactly like WhatsApp (or booking-fallback when Masa is down); the booking reaches reception through
--   the existing auto-book queue (booking-sync-ingest → auto_book_enqueue → auto_book_one). Then the agent calls
--   public.clinic_reception_social_booking_link (service role, through the clinic-reception-agent edge allowlist) with the
--   conversation: channel, conversation id, transcript, last customer message.
-- What this adds:
--   clinic_reception.social_booking_links  one row per agent booking request (booking_request_id), attached to its external booking
--                                          as soon as that exists (on the call, or by trigger when it arrives later).
--   the call runs the SAME auto-book step right away for a pending booking (system account, same chain as the 5-minute cron), so a
--   clear booking (known file, free slot, known service) is answered 'confirmed' in the same call and is on «تشغيل اليوم»;
--   anything unclear stays in the auto-book review for reception ('waiting_reception').
--   public.clinic_reception_social_links  reception: list (badge ماسنجر / إنستجرام, status, the conversation, Meta's 24-hour window)
--                                          and «تمت المتابعة».
-- Dr. Dina's page (owner 2026-12-07 via main chat 7): bookings from her Messenger / Instagram page (page id 351361291398271 / Instagram
-- 17841468013973493, or brand 'dr_dina') are for د. دينا حسني only — any other doctor is never confirmed by itself: it goes to the
-- reception review «صفحة دينا لحجز د. دينا بس» (on the call, and when the booking reaches the queue later, before the cron books it).
-- No message is sent from here; prices / discounts / medical words are the agent's rules. Rollback:
-- supabase/rollbacks/20261207710000_social_booking_link.rollback.sql
do $$ begin
  if to_regclass('clinic_reception.external_bookings') is null or to_regprocedure('clinic_reception.auto_book_one(uuid)') is null then
    raise exception 'طبّق الحجز التلقائي (20261120130000) الأول'; end if;
  if to_regclass('clinic_reception.social_booking_links') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_reception.social_booking_links (
  booking_request_id text primary key check (length(booking_request_id) between 1 and 200),
  channel text not null check (channel in ('messenger', 'instagram')),
  conversation_id text not null check (length(conversation_id) between 3 and 120),
  official_booking_id text check (official_booking_id is null or length(official_booking_id) <= 200),
  customer_name text check (customer_name is null or length(customer_name) <= 180),
  phone text check (phone is null or length(phone) <= 40),
  for_whom text check (for_whom is null or for_whom in ('self', 'child', 'other')),
  page_id text check (page_id is null or length(page_id) <= 40),
  brand text check (brand is null or brand in ('sono', 'dr_dina')),
  transcript jsonb not null default '[]' check (jsonb_typeof(transcript) = 'array' and octet_length(transcript::text) <= 60000),
  last_customer_message_at timestamptz,
  external_booking_id uuid references clinic_reception.external_bookings(id),
  followed_up_by uuid references public.admins(id),
  followed_up_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index social_booking_links_eb_idx on clinic_reception.social_booking_links (external_booking_id);
create index social_booking_links_created_idx on clinic_reception.social_booking_links (created_at desc);
alter table clinic_reception.social_booking_links enable row level security;
revoke all on clinic_reception.social_booking_links from public, anon, authenticated;

-- the external booking of a link: the agent's request id (= external_id for agent / fallback bookings) or the Masa booking number
create function clinic_reception.social_link_booking(p_request text, p_official text) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select b.id from clinic_reception.external_bookings b
   where b.external_id = p_request or (p_official is not null and (b.official_booking_id = p_official or b.external_id = p_official))
   order by (b.state in ('booked', 'merged')) desc, b.updated_at desc limit 1
$$;
revoke all on function clinic_reception.social_link_booking(text, text) from public, anon, authenticated;

-- Dr. Dina's page books Dr. Dina only: true when the link comes from her page
create function clinic_reception.social_is_dina_page(l clinic_reception.social_booking_links) returns boolean
language sql immutable set search_path = pg_catalog, public as $$
  select coalesce(l.brand = 'dr_dina', false) or coalesce(l.page_id in ('351361291398271', '17841468013973493'), false)
$$;
-- the doctor is د. دينا حسني (by name; ي / ى and the «د.» are ignored)
create function clinic_reception.social_is_dina_doctor(p_provider uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select translate(p.name, 'ىأإآ', 'يااا') like '%دينا%حسني%' from clinic_reception.providers p where p.id = p_provider), false)
$$;
-- a waiting booking from Dr. Dina's page for another doctor goes to reception instead of being booked by itself
create function clinic_reception.social_dina_guard(l clinic_reception.social_booking_links, p_eb uuid) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare b clinic_reception.external_bookings%rowtype;
begin
  if p_eb is null or not clinic_reception.social_is_dina_page(l) then return false; end if;
  select * into b from clinic_reception.external_bookings where id = p_eb;
  if not found or b.provider_id is null or clinic_reception.social_is_dina_doctor(b.provider_id) then return false; end if;
  if b.state in ('pending', 'failed') then
    update clinic_reception.external_bookings set state = 'review', review_kind = 'doctor', reason = 'صفحة دينا لحجز د. دينا بس', updated_at = now()
     where id = p_eb;
  end if;
  return true;
end $$;
revoke all on function clinic_reception.social_dina_guard(clinic_reception.social_booking_links, uuid) from public, anon, authenticated;

-- an external booking that arrives AFTER the agent's call finds its link (never blocks the queue)
create function clinic_reception.social_link_on_booking() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare l clinic_reception.social_booking_links%rowtype;
begin
  update clinic_reception.social_booking_links s set external_booking_id = new.id, updated_at = now()
   where s.external_booking_id is null
     and (s.booking_request_id = new.external_id or (s.official_booking_id is not null and s.official_booking_id in (new.official_booking_id, new.external_id)))
  returning * into l;
  if found then perform clinic_reception.social_dina_guard(l, new.id); end if;
  return new;
exception when others then
  raise warning 'social link skipped: %', sqlerrm;
  return new;
end $$;
create trigger social_link_on_booking after insert or update of official_booking_id on clinic_reception.external_bookings
  for each row execute function clinic_reception.social_link_on_booking();

-- the auto-book step for ONE booking, now, as the system account (same as auto_book_run; claims restored on every path)
create function clinic_reception.social_book_now(p_id uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare sys uuid; on_ boolean; oc text := current_setting('request.jwt.claims', true); os text := current_setting('request.jwt.claim.sub', true);
begin
  select s.enabled, a.user_id into on_, sys from clinic_reception.auto_book_settings s join public.admins a on a.id = s.system_admin_id and a.active where s.id;
  if not coalesce(on_, false) or sys is null then return; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sys, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sys::text, true);
  begin
    perform clinic_reception.auto_book_one(p_id);
  exception when others then
    update clinic_reception.external_bookings set state = 'failed', reason = left(sqlerrm, 300), attempts = attempts + 1, updated_at = now() where id = p_id;
  end;
  perform set_config('request.jwt.claims', coalesce(oc, ''), true); perform set_config('request.jwt.claim.sub', coalesce(os, ''), true);
end $$;
revoke all on function clinic_reception.social_book_now(uuid) from public, anon, authenticated;

-- one link as the answer the agent / the screen use
create function clinic_reception.social_link_view(l clinic_reception.social_booking_links) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object(
    'status', case when b.id is null or b.state = 'pending' then 'received'
                   when b.state in ('booked', 'merged') and a.status <> 'cancelled' then 'confirmed'
                   when b.state = 'cancelled' or b.ext_status = 'cancelled' or a.status = 'cancelled' then 'cancelled'
                   else 'waiting_reception' end,
    'appointment_id', a.id, 'starts_at', coalesce(a.starts_at, b.starts_at), 'doctor', p.name,
    'booking_no', case when a.id is null then null else coalesce(nullif(b.official_booking_id, ''), 'B-' || upper(substr(replace(a.id::text, '-', ''), 1, 6))) end,
    'reason', case when b.state in ('review', 'needs_time', 'failed', 'skipped') then b.reason end,
    'state', b.state, 'review_kind', b.review_kind)
  from (select (l).*) x
  left join clinic_reception.external_bookings b on b.id = x.external_booking_id
  left join clinic_reception.appointments a on a.id = b.appointment_id
  left join clinic_reception.providers p on p.id = coalesce(a.provider_id, b.provider_id)
$$;
revoke all on function clinic_reception.social_link_view(clinic_reception.social_booking_links) from public, anon, authenticated;

-- the agent (service role, through clinic-reception-agent): link the conversation to its booking; book now when it is waiting
create function public.clinic_reception_social_booking_link(p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare req text := btrim(coalesce(p->>'booking_request_id', '')); ch text := p->>'channel'; conv text := btrim(coalesce(p->>'conversation_id', ''));
  tr jsonb := coalesce(p->'transcript', '[]'::jsonb); clean jsonb; l clinic_reception.social_booking_links%rowtype; eb uuid; st text;
begin
  if jsonb_typeof(coalesce(p, 'null'::jsonb)) <> 'object' then return jsonb_build_object('ok', false, 'error', 'bad_request'); end if;
  if ch is null or ch not in ('messenger', 'instagram') then return jsonb_build_object('ok', false, 'error', 'bad_channel'); end if;
  if length(req) < 1 or length(req) > 200 or length(conv) < 3 or length(conv) > 120 then return jsonb_build_object('ok', false, 'error', 'missing_key'); end if;
  if jsonb_typeof(tr) <> 'array' then return jsonb_build_object('ok', false, 'error', 'bad_transcript'); end if;
  -- the last 20 messages, text only, each at most 1000 characters
  select coalesce(jsonb_agg(m order by n), '[]'::jsonb) into clean from (
    select n, jsonb_build_object('from', case when e->>'from' = 'customer' then 'customer' else 'agent' end,
                                 'text', left(coalesce(e->>'text', ''), 1000), 'at', e->>'at') m
      from jsonb_array_elements(tr) with ordinality as t(e, n)
     where jsonb_typeof(e) = 'object' order by n desc limit 20) z;
  insert into clinic_reception.social_booking_links as s (booking_request_id, channel, conversation_id, official_booking_id, customer_name, phone, for_whom,
      transcript, last_customer_message_at, page_id, brand)
    values (req, ch, conv, nullif(btrim(coalesce(p->>'official_booking_id', '')), ''), left(nullif(btrim(coalesce(p->>'customer_name', '')), ''), 180),
            left(nullif(btrim(coalesce(p->>'phone', '')), ''), 40), case when p->>'for_whom' in ('self', 'child', 'other') then p->>'for_whom' end,
            clean, nullif(p->>'last_customer_message_at', '')::timestamptz, left(nullif(btrim(coalesce(p->>'page_id', '')), ''), 40),
            case when p->>'brand' in ('sono', 'dr_dina') then p->>'brand' end)
  on conflict (booking_request_id) do update set
    channel = excluded.channel, conversation_id = excluded.conversation_id,
    official_booking_id = coalesce(excluded.official_booking_id, s.official_booking_id),
    customer_name = coalesce(excluded.customer_name, s.customer_name), phone = coalesce(excluded.phone, s.phone),
    for_whom = coalesce(excluded.for_whom, s.for_whom),
    transcript = case when jsonb_array_length(excluded.transcript) > 0 then excluded.transcript else s.transcript end,
    last_customer_message_at = greatest(excluded.last_customer_message_at, s.last_customer_message_at),
    page_id = coalesce(excluded.page_id, s.page_id), brand = coalesce(excluded.brand, s.brand), updated_at = now()
  returning * into l;
  eb := coalesce(l.external_booking_id, clinic_reception.social_link_booking(l.booking_request_id, l.official_booking_id));
  if eb is not null then
    update clinic_reception.social_booking_links set external_booking_id = eb where booking_request_id = req and external_booking_id is distinct from eb;
    select * into l from clinic_reception.social_booking_links where booking_request_id = req;
    select state into st from clinic_reception.external_bookings where id = eb;
    if not clinic_reception.social_dina_guard(l, eb) and st in ('pending', 'failed') then perform clinic_reception.social_book_now(eb); end if;
  end if;
  select * into l from clinic_reception.social_booking_links where booking_request_id = req;
  return jsonb_build_object('ok', true) || (clinic_reception.social_link_view(l) - 'state' - 'review_kind');
end $$;
revoke all on function public.clinic_reception_social_booking_link(jsonb) from public, anon, authenticated;
grant execute on function public.clinic_reception_social_booking_link(jsonb) to service_role;

-- reception: the list (ماسنجر / إنستجرام) and «تمت المتابعة»
create function public.clinic_reception_social_links(p_workspace uuid, p_action text default 'list', p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view'); req text;
begin
  if p_action = 'list' then
    return jsonb_build_object('links', coalesce((select jsonb_agg(v order by (v->>'created_at') desc) from (
      select clinic_reception.social_link_view(l) || jsonb_build_object('booking_request_id', l.booking_request_id, 'channel', l.channel,
               'conversation_id', l.conversation_id, 'brand', case when clinic_reception.social_is_dina_page(l) then 'dr_dina' else coalesce(l.brand, 'sono') end, 'customer_name', l.customer_name, 'phone', l.phone, 'for_whom', l.for_whom,
               'transcript', l.transcript, 'last_customer_message_at', l.last_customer_message_at,
               'window_ends_at', l.last_customer_message_at + interval '24 hours',
               'followed_up_at', l.followed_up_at, 'followed_up_by_name', fa.name, 'created_at', l.created_at) v
        from clinic_reception.social_booking_links l
        left join clinic_reception.external_bookings b on b.id = l.external_booking_id
        left join clinic_reception.appointments a on a.id = b.appointment_id
        left join public.admins fa on fa.id = l.followed_up_by
       where (a.id is null or a.workspace_id = p_workspace)
         and (l.created_at > now() - interval '3 days' or coalesce(a.starts_at, b.starts_at) >= now() - interval '1 day')
       order by l.created_at desc limit 200) z), '[]'::jsonb));
  elsif p_action = 'followed' then
    req := nullif(btrim(coalesce(p_payload->>'booking_request_id', '')), '');
    update clinic_reception.social_booking_links set followed_up_by = me, followed_up_at = now(), updated_at = now()
     where booking_request_id = req and followed_up_at is null;
    if not found then raise exception 'الطلب مش موجود أو اتعلّم قبل كده'; end if;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'social_followed', null, jsonb_build_object('booking_request_id', req));
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_social_links(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_social_links(uuid, text, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; r jsonb; b record; c record; now_ text := now()::text; other uuid; eb record;
  tr constant jsonb := '[{"from":"customer","text":"تجربة — dry run","at":"2026-12-07T10:00:00Z"}]';
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id into rec_uid from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  -- L0: not in the queue yet
  set local role service_role;
  r := public.clinic_reception_social_booking_link(jsonb_build_object('channel', 'messenger', 'conversation_id', 'fb:dry-run-0', 'booking_request_id', 'DRY-RUN-' || md5(now_),
         'customer_name', 'تجربة', 'phone', '+201000000000', 'for_whom', 'self', 'transcript', tr, 'last_customer_message_at', now()));
  reset role;
  insert into dry values ('L0 not in the queue yet', 'received', r->>'status', r->>'status' = 'received');
  -- L1: a real booked external booking
  select e.id, e.external_id, e.official_booking_id into b from clinic_reception.external_bookings e
   where e.state in ('booked', 'merged') and e.appointment_id is not null order by e.updated_at desc limit 1;
  if b.id is not null then
    set local role service_role;
    r := public.clinic_reception_social_booking_link(jsonb_build_object('channel', 'instagram', 'conversation_id', 'ig:dry-run-1', 'booking_request_id', b.external_id,
           'official_booking_id', b.official_booking_id, 'transcript', tr, 'last_customer_message_at', now()));
    reset role;
    insert into dry values ('L1 real booked booking', 'confirmed + booking_no + doctor', concat_ws(' / ', r->>'status', r->>'booking_no' is not null, r->>'doctor' is not null),
                            r->>'status' in ('confirmed', 'cancelled') and r->>'booking_no' is not null);
  else insert into dry values ('L1 real booked booking', 'a booked external booking', 'none — skipped', null); end if;
  -- L2: a real booking waiting for reception
  select e.id, e.external_id into c from clinic_reception.external_bookings e where e.state in ('review', 'needs_time') order by e.updated_at desc limit 1;
  if c.id is not null then
    set local role service_role;
    r := public.clinic_reception_social_booking_link(jsonb_build_object('channel', 'messenger', 'conversation_id', 'fb:dry-run-2', 'booking_request_id', c.external_id,
           'transcript', tr, 'last_customer_message_at', now()));
    reset role;
    insert into dry values ('L2 real booking waiting', 'waiting_reception + reason', concat_ws(' / ', r->>'status', r->>'reason' is not null), r->>'status' = 'waiting_reception');
  else insert into dry values ('L2 real booking waiting', 'a booking in review', 'none — skipped', null); end if;
  -- D0 / D1: Dr. Dina's page books Dr. Dina only
  insert into dry values ('D0 INFO د. دينا حسني', 'the doctor(s) matched by name', coalesce((select string_agg(p.name, ' · ') from clinic_reception.providers p
     where p.workspace_id = ws and p.active and clinic_reception.social_is_dina_doctor(p.id)), '(none matched — check the name)'), null);
  select p.id into other from clinic_reception.providers p where p.workspace_id = ws and p.active and not clinic_reception.social_is_dina_doctor(p.id) order by p.name limit 1;
  if other is not null then
    insert into clinic_reception.external_bookings(source, external_id, provider_id, day, starts_at, customer_name)
      values ('whatsapp', 'DRY-DINA-' || md5(now_), other, (now() + interval '2 days')::date, now() + interval '2 days', 'تجربة');
    set local role service_role;
    r := public.clinic_reception_social_booking_link(jsonb_build_object('channel', 'messenger', 'conversation_id', 'fb:dry-run-dina', 'booking_request_id', 'DRY-DINA-' || md5(now_),
           'page_id', '351361291398271', 'transcript', tr, 'last_customer_message_at', now()));
    reset role;
    select state, reason, appointment_id into eb from clinic_reception.external_bookings where external_id = 'DRY-DINA-' || md5(now_);
    insert into dry values ('D1 Dina page → other doctor', 'waiting_reception / review / no appointment', concat_ws(' / ', r->>'status', eb.state, eb.appointment_id is null, r->>'reason'),
                            r->>'status' = 'waiting_reception' and eb.state = 'review' and eb.appointment_id is null and r->>'reason' = 'صفحة دينا لحجز د. دينا بس');
  else insert into dry values ('D1 Dina page → other doctor', 'another active doctor', 'none — skipped', null); end if;
  -- A0: not callable by a signed-in account
  if rec_uid is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rec_uid::text, true);
    set local role authenticated;
    begin
      perform public.clinic_reception_social_booking_link('{}'::jsonb);
      insert into dry values ('A0 authenticated → agent RPC', 'permission denied', 'accepted', false);
    exception when insufficient_privilege then insert into dry values ('A0 authenticated → agent RPC', 'permission denied', 'denied', true);
    end;
    -- R1 / R2 as the plain reception account
    r := public.clinic_reception_social_links(ws, 'list', '{}');
    insert into dry values ('R1 reception list', 'the dry-run links (with 24h window)', concat_ws(' / ', jsonb_array_length(r->'links'),
        (select count(*) from jsonb_array_elements(r->'links') x where x->>'conversation_id' like '%dry-run%'),
        (select bool_and(x->>'window_ends_at' is not null) from jsonb_array_elements(r->'links') x where x->>'conversation_id' like '%dry-run%')),
        (select count(*) from jsonb_array_elements(r->'links') x where x->>'conversation_id' like '%dry-run%') >= 1);
    r := public.clinic_reception_social_links(ws, 'followed', jsonb_build_object('booking_request_id', 'DRY-RUN-' || md5(now_)));
    begin
      perform public.clinic_reception_social_links(ws, 'followed', jsonb_build_object('booking_request_id', 'DRY-RUN-' || md5(now_)));
      insert into dry values ('R2 «تمت المتابعة»', 'saved once', 'twice', false);
    exception when others then insert into dry values ('R2 «تمت المتابعة»', 'saved once', 'once: ' || sqlerrm, true);
    end;
    reset role;
  else insert into dry values ('R1 reception list', 'a plain reception account', 'none — skipped', null); end if;
end $t$;
select * from dry;
rollback;
