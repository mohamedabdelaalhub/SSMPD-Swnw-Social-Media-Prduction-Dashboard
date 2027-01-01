-- «ورق الحجز»: which documents a booking needs, which are there, which are missing (behind its own switch, OFF: until it is on, nothing is asked for and no arrival is stopped).
--   1. clinic_reception.booking_documents: an uploaded patient file (public.patient_files) is linked to a booking with a FIXED type: national_id,
--      birth_certificate, coverage_card (its expiry + entity), approval_letter, coupon. The link is a person confirming the type: the old files carry
--      only a text label, so they count after one link and not before.
--   2. What is needed comes from the booking's own row and its live letters, never from the screen:
--        an entity bears a share (letter; the old contract way with a coverage percent) → national_id (birth_certificate under 16) + coverage_card + approval_letter
--        coupon → the same with the coupon photo instead of the letter · approval still waiting (payer_pending) → national_id + coverage_card
--        cash, entity_cash, direct discount, discount card, package → nothing
--      A linked national ID / birth certificate counts for later visits; a coverage card while valid on the visit day and for the same entity (a card linked
--      without a date counts for its own booking only); the letter and the coupon only for the booking they were linked to. A file rejected in review never counts.
--      The old contract way keeps its approval photo in the private bucket booking-discount-cards (appointments.payer_proof_path): it counts as the
--      approval_letter of its own booking when the file is really there. The bucket and its files are not touched.
--   3. Link / unlink (with a reason) for whoever books or marks arrival; a repeated press keeps one row; every change has an audit row.
--   4. The exception: somebody asks with a reason, ANOTHER person who may review reception requests (access 'review', the desk-corrections check) decides with
--      a written reason. It covers only the documents and the payer it was given for.
--   5. The switch: off / warn / refuse + a start date, for the people named in only_users first (20270103400000_booking_switches). One row, off.
--   6. The arrival: public.clinic_reception_command asks clinic_reception.booking_documents_gate() before «تسجيل حضور» of a booking that is still waiting (every
--      staff door goes through it: the reception screen, the day board, the queue). refuse → the arrival stops and says what is missing and what to do; warn → it
--      goes on and the answer carries documents_warning. Booking is never stopped (a phone booking brings its papers on the day), the patient's own QR check-in
--      neither. Off → one tiny read.
-- Rollback: supabase/rollbacks/20270103410000_booking_documents.rollback.sql · Live dry-run: tests/booking-documents-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regclass('public.patient_files') is null or to_regclass('clinic_reception.entity_letters') is null or to_regclass('public.contracting_entity_contracts') is null
     or to_regprocedure('clinic_reception.access(uuid,text)') is null or to_regprocedure('clinic_reception.is_consultation(uuid)') is null
     or to_regprocedure('clinic_reception.booking_switch_mine(uuid[])') is null or to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null
     or to_regprocedure('public.ro_shape(text,jsonb)') is null or to_regprocedure('public.ro_is_sup_user()') is null then
    raise exception 'مكونات الحجز أو ملفات المرضى غير موجودة — طبّق 20270103400000 الأول'; end if;
  if to_regclass('clinic_reception.booking_documents') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.booking_mix_settings') is not null then raise exception 'الملف ده قبل 20270103420000 — ارجع عنه الأول'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ tables
create table clinic_reception.booking_documents(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  file_id uuid not null references public.patient_files(id) on delete cascade,
  doc_type text not null check (doc_type in ('national_id', 'birth_certificate', 'coverage_card', 'approval_letter', 'coupon')),
  entity_id uuid references public.contracting_entities(id),
  card_expiry date,
  linked_by uuid not null references public.admins(id),
  linked_at timestamptz not null default now(),
  unlinked_by uuid references public.admins(id),
  unlinked_at timestamptz,
  unlink_reason text,
  check (doc_type = 'coverage_card' or card_expiry is null),
  check ((doc_type in ('national_id', 'birth_certificate')) = (entity_id is null)),
  check ((unlinked_at is null and unlinked_by is null and unlink_reason is null) or (unlinked_at is not null and unlinked_by is not null and length(btrim(unlink_reason)) >= 3))
);
create unique index booking_documents_one on clinic_reception.booking_documents(appointment_id, doc_type, file_id) where unlinked_at is null;
create index booking_documents_file on clinic_reception.booking_documents(file_id) where unlinked_at is null;

create table clinic_reception.booking_document_exceptions(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  need_key text not null,                 -- the payer it was asked for; another payer needs a new exception
  missing text[] not null check (cardinality(missing) > 0),
  status text not null default 'pending' check (status in ('pending', 'allowed', 'refused', 'replaced')),
  asked_by uuid not null references public.admins(id),
  asked_at timestamptz not null default now(),
  ask_reason text not null check (length(btrim(ask_reason)) >= 5),
  decided_by uuid references public.admins(id),
  decided_at timestamptz,
  decide_reason text,
  check (decided_by is distinct from asked_by),
  check (status not in ('allowed', 'refused') or (decided_by is not null and decided_at is not null and length(btrim(coalesce(decide_reason, ''))) >= 5))
);
create unique index booking_document_exceptions_one on clinic_reception.booking_document_exceptions(appointment_id) where status = 'pending';
create index booking_document_exceptions_booking on clinic_reception.booking_document_exceptions(appointment_id, asked_at desc);
create index booking_document_exceptions_waiting on clinic_reception.booking_document_exceptions(workspace_id) where status = 'pending';

create table clinic_reception.booking_document_settings(
  id boolean primary key default true check (id),
  mode text not null default 'off' check (mode in ('off', 'warn', 'refuse')),
  starts_on date,                                            -- bookings whose visit day is on or after it
  only_users uuid[] default '{}',                            -- whose arrivals: '{}' = nobody, null = everyone
  consult_needs_approval boolean not null default true,      -- the approval letter for a CONSULTATION paid the old contract way
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (mode = 'off' or starts_on is not null and (only_users is null or cardinality(only_users) > 0))
);
insert into clinic_reception.booking_document_settings default values;

alter table clinic_reception.booking_documents enable row level security;
alter table clinic_reception.booking_document_exceptions enable row level security;
alter table clinic_reception.booking_document_settings enable row level security;
revoke all on clinic_reception.booking_documents, clinic_reception.booking_document_exceptions, clinic_reception.booking_document_settings from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ small pieces
create function clinic_reception.booking_document_label(p_type text) returns text language sql immutable set search_path = pg_catalog as $$
  select case p_type when 'national_id' then 'صورة البطاقة' when 'birth_certificate' then 'شهادة الميلاد' when 'coverage_card' then 'كارنيه الجهة'
                     when 'approval_letter' then 'جواب الموافقة' when 'coupon' then 'صورة الكوبون' end $$;
revoke all on function clinic_reception.booking_document_label(text) from public, anon, authenticated;

create function clinic_reception.booking_document_labels(p_types text[]) returns text language sql immutable set search_path = pg_catalog as $$
  select string_agg(clinic_reception.booking_document_label(t), '، ' order by i) from unnest(p_types) with ordinality u(t, i) $$;
revoke all on function clinic_reception.booking_document_labels(text[]) from public, anon, authenticated;

-- a duplicate entity that was merged is the same entity as the one it went into
create function clinic_reception.booking_document_entity(p_entity uuid) returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(e.merged_into, e.id) from public.contracting_entities e where e.id = p_entity $$;
revoke all on function clinic_reception.booking_document_entity(uuid) from public, anon, authenticated;

-- whoever books (reception, customer service) or marks arrival (reception, nursing, doctor assistant, head nursing)
create function clinic_reception.booking_documents_writer(p_workspace uuid) returns uuid language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  begin return clinic_reception.access(p_workspace, 'book'); exception when insufficient_privilege then null; end;
  return clinic_reception.access(p_workspace, 'execute');
end $$;
revoke all on function clinic_reception.booking_documents_writer(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ what the booking needs and what is missing
create function clinic_reception.booking_documents_state(p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare ap clinic_reception.appointments%rowtype; pt clinic_reception.patients%rowtype; st clinic_reception.booking_document_settings%rowtype;
  d date; letter boolean; coupon boolean; ent uuid; ent_name text; reason text; needs text[] := '{}'; child boolean; age_known boolean := true; live boolean;
  t text; r record; item jsonb; items jsonb := '[]'; miss text[] := '{}'; k text; proof boolean; ok_ex boolean; active boolean; msg text;
begin
  select * into ap from clinic_reception.appointments where id = p_appointment;
  if not found then raise exception 'الحجز مش موجود'; end if;
  select * into st from clinic_reception.booking_document_settings;
  d := (ap.starts_at at time zone 'Africa/Cairo')::date;
  active := coalesce(st.mode <> 'off' and d >= st.starts_on and clinic_reception.booking_switch_mine(st.only_users), false);

  select coalesce(bool_or(l.mode = 'letter'), false), coalesce(bool_or(l.mode = 'coupon'), false), (array_agg(l.entity_id order by l.created_at desc, l.id))[1]
    into letter, coupon, ent from clinic_reception.entity_letters l where l.appointment_id = ap.id and l.dropped_at is null;
  letter := letter or coalesce(ap.payer_mode = 'letter', false); coupon := coupon or coalesce(ap.payer_mode = 'coupon', false);
  if letter or coupon then
    reason := case when letter then 'letter' else 'coupon' end;
    needs := array['identity', 'coverage_card'] || case when letter then array['approval_letter'] else '{}'::text[] end || case when coupon then array['coupon'] else '{}'::text[] end;
  elsif ap.package_id is not null then reason := 'package';
  elsif ap.payer_kind = 'contract' and ap.payer_pending then reason := 'waiting_approval'; needs := array['identity', 'coverage_card'];
  elsif ap.payer_kind = 'contract' and ap.payer_mode is null and ap.payer_coverage_percent > 0 then
    reason := 'contract'; needs := array['identity', 'coverage_card'];
    if st.consult_needs_approval or not clinic_reception.is_consultation(ap.service_id) then needs := needs || 'approval_letter'::text; end if;
  elsif ap.payer_mode in ('direct', 'card', 'entity_cash') then reason := 'entity_discount';
  elsif ap.payer_kind = 'contract' then reason := 'contract_no_share';
  else reason := 'cash'; end if;

  if cardinality(needs) > 0 then
    ent := clinic_reception.booking_document_entity(coalesce(ent, ap.payer_entity_id, (select c.entity_id from public.contracting_entity_contracts c where c.id = ap.payer_contract_id)));
    select e.name into ent_name from public.contracting_entities e where e.id = ent;
    select * into pt from clinic_reception.patients where id = ap.patient_id;
    if pt.birth_date is not null then child := pt.birth_date > (d - interval '16 years')::date;
    else select p.age < 16 into child from public.patients p where p.id = pt.patient_id; end if;
    age_known := child is not null;
    needs := array_replace(needs, 'identity', case when child then 'birth_certificate' else 'national_id' end);
    live := exists (select 1 from clinic_reception.workspaces w where w.id = ap.workspace_id and w.mode = 'live');

    foreach t in array needs loop
      -- the best link of this type: usable first, then this booking's own, then the newest
      select x.*, x.problem is null usable into r from (
        select l.id, l.file_id, l.card_expiry, l.linked_at, l.appointment_id = ap.id own, f.review_status,
               case when f.review_status = 'rejected' then 'rejected'
                    when t in ('coverage_card', 'approval_letter', 'coupon') and clinic_reception.booking_document_entity(l.entity_id) is distinct from ent then 'other_entity'
                    when t = 'coverage_card' and l.card_expiry < d then 'expired'
                    when t = 'coverage_card' and l.card_expiry is null and l.appointment_id <> ap.id then 'no_expiry' end problem
          from public.patient_files f join clinic_reception.booking_documents l on l.file_id = f.id and l.unlinked_at is null
         where f.patient_id = pt.patient_id and l.doc_type = t
           and (l.workspace_id = ap.workspace_id or live and exists (select 1 from clinic_reception.workspaces w where w.id = l.workspace_id and w.mode = 'live'))
           and (t not in ('approval_letter', 'coupon') or l.appointment_id = ap.id)) x
       order by (x.problem is null) desc, x.own desc, x.linked_at desc, x.id limit 1;
      item := jsonb_build_object('type', t, 'label', clinic_reception.booking_document_label(t), 'ok', coalesce(r.usable, false), 'state', case when r.usable then 'ok' else coalesce(r.problem, 'missing') end,
        'source', case when r.id is null then null when r.own then 'booking' else 'stored' end, 'link_id', r.id, 'file_id', r.file_id, 'review_status', r.review_status,
        'card_expiry', r.card_expiry, 'linked_at', r.linked_at);
      if t = 'approval_letter' and not coalesce(r.usable, false) and reason = 'contract' and length(coalesce(ap.payer_proof_path, '')) > 3 then
        proof := false;
        if to_regclass('storage.objects') is not null then
          execute 'select exists (select 1 from storage.objects o where o.bucket_id = ''booking-discount-cards'' and o.name = $1)' into proof using ap.payer_proof_path;
        end if;
        if proof then item := item || jsonb_build_object('ok', true, 'state', 'ok', 'source', 'payer_proof', 'link_id', null, 'file_id', null, 'review_status', null, 'linked_at', ap.payer_at); end if;
      end if;
      items := items || jsonb_build_array(item);
      if not (item->>'ok')::boolean then miss := miss || t; end if;
    end loop;
  end if;

  k := reason || ':' || coalesce(ent::text, '');
  ok_ex := cardinality(miss) > 0 and exists (select 1 from clinic_reception.booking_document_exceptions x
                                                 where x.appointment_id = ap.id and x.status = 'allowed' and x.need_key = k and x.missing @> miss);
  if cardinality(miss) > 0 then msg := 'ناقص: ' || clinic_reception.booking_document_labels(miss); end if;
  return jsonb_build_object('appointment_id', ap.id, 'visit_day', d, 'reason', reason, 'need_key', k, 'entity_id', ent, 'entity_name', ent_name,
    'required', items, 'missing', to_jsonb(miss), 'complete', cardinality(miss) = 0, 'excepted', ok_ex, 'message', msg,
    'age_known', age_known, 'archive_linked', cardinality(needs) = 0 or pt.patient_id is not null,
    'setting', jsonb_build_object('mode', coalesce(st.mode, 'off'), 'starts_on', st.starts_on, 'active', active),
    'arrival', case when cardinality(miss) = 0 or ok_ex or not active then 'ok' else st.mode end);
end $$;
revoke all on function clinic_reception.booking_documents_state(uuid) from public, anon, authenticated;

-- {arrival: ok | warn | refuse, missing, message}. While the setting is off it reads one row and leaves.
create function clinic_reception.booking_documents_arrival(p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare s jsonb;
begin
  if not exists (select 1 from clinic_reception.booking_document_settings where mode <> 'off') then return jsonb_build_object('arrival', 'ok', 'missing', '[]'::jsonb, 'message', null); end if;
  s := clinic_reception.booking_documents_state(p_appointment);
  return jsonb_build_object('arrival', s->'arrival', 'missing', s->'missing', 'message', s->'message');
end $$;
revoke all on function clinic_reception.booking_documents_arrival(uuid) from public, anon, authenticated;

-- «تسجيل حضور»: null = go on · a text = go on and say it · refuse → the arrival stops here. Only a live booking that is still waiting: a repeated press gets its saved answer
create function clinic_reception.booking_documents_gate(p_workspace uuid, p_payload jsonb) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a uuid; s jsonb;
begin
  if not exists (select 1 from clinic_reception.booking_document_settings where mode <> 'off') then return null; end if;
  begin
    select x.id into a from clinic_reception.appointments x join clinic_reception.workspaces w on w.id = x.workspace_id and w.mode = 'live'
     where x.workspace_id = p_workspace and x.id = nullif(p_payload->>'id', '')::uuid and x.status = 'booked';
  exception when invalid_text_representation then return null; end;             -- the action itself says what is wrong
  if a is null then return null; end if;
  s := clinic_reception.booking_documents_arrival(a);
  if s->>'arrival' = 'refuse' then
    raise exception '% — ارفع المستندات من كارت الحجز في «المواعيد»، أو اطلب من هناك موافقة المدير على الحضور من غيرها', s->>'message' using hint = 'booking_documents';
  end if;
  return case when s->>'arrival' = 'warn' then s->>'message' end;
end $$;
revoke all on function clinic_reception.booking_documents_gate(uuid, jsonb) from public, anon, authenticated;

-- what the screen of the caller shows: off, warn or refuse. Whoever may allow an exception sees the papers too, so the named person's requests get an answer
create function clinic_reception.booking_documents_shown(p_workspace uuid) returns text language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare st clinic_reception.booking_document_settings%rowtype;
begin
  select * into st from clinic_reception.booking_document_settings;
  if st.mode = 'off' or clinic_reception.booking_switch_mine(st.only_users) then return st.mode; end if;
  begin perform clinic_reception.access(p_workspace, 'review'); return st.mode; exception when insufficient_privilege then return 'off'; end;
end $$;
revoke all on function clinic_reception.booking_documents_shown(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the read
create function clinic_reception.booking_documents_read(p_workspace uuid, p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid; ap clinic_reception.appointments%rowtype; s jsonb; arch uuid; can_link boolean := true; can_review boolean := true; sup boolean := public.ro_is_sup_user(); ex jsonb; links jsonb; old jsonb;
begin
  me := clinic_reception.access(p_workspace, 'view');
  select * into ap from clinic_reception.appointments where id = p_appointment and workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  s := clinic_reception.booking_documents_state(ap.id);
  begin perform clinic_reception.booking_documents_writer(p_workspace); exception when others then can_link := false; end;
  begin perform clinic_reception.access(p_workspace, 'review'); exception when others then can_review := false; end;
  select p.patient_id into arch from clinic_reception.patients p where p.id = ap.patient_id;

  select coalesce(jsonb_agg(jsonb_build_object('link_id', l.id, 'type', l.doc_type, 'label', clinic_reception.booking_document_label(l.doc_type), 'file_id', l.file_id,
           'review_status', f.review_status, 'card_expiry', l.card_expiry, 'linked_at', l.linked_at, 'linked_by_name', a.name) order by l.linked_at, l.id), '[]')
    into links from clinic_reception.booking_documents l join public.patient_files f on f.id = l.file_id left join public.admins a on a.id = l.linked_by
   where l.appointment_id = ap.id and l.unlinked_at is null;

  -- the patient's files nobody confirmed the type of yet: a guess from the upload screen's own label (never the free text itself), counted only after a link
  select coalesce(jsonb_agg(jsonb_build_object('file_id', y.id, 'category', y.category, 'guess', y.guess, 'guess_label', clinic_reception.booking_document_label(y.guess),
           'review_status', y.review_status, 'uploaded_at', y.uploaded_at) order by y.uploaded_at desc, y.id), '[]') into old
    from (select f.id, f.category, f.review_status, f.uploaded_at,
                 case when f.other_description like 'صورة شهادة ميلاد الطفل%' then 'birth_certificate' when f.other_description like 'صورة البطاقة%' then 'national_id'
                      when f.other_description like 'صورة كارنيه العلاج%' then 'coverage_card' when f.other_description like 'صورة الموافقة%' then 'approval_letter'
                      when f.other_description like 'صورة الكوبون%' then 'coupon' end guess
            from public.patient_files f
           where f.patient_id = arch and f.category in ('id_document', 'insurance') and f.review_status <> 'rejected'
             and not exists (select 1 from clinic_reception.booking_documents l where l.file_id = f.id and l.unlinked_at is null)
           order by f.uploaded_at desc, f.id limit 30) y;

  select jsonb_build_object('id', x.id, 'status', x.status, 'missing', to_jsonb(x.missing), 'missing_labels', clinic_reception.booking_document_labels(x.missing),
           'asked_by_name', a.name, 'asked_at', x.asked_at, 'ask_reason', x.ask_reason, 'decided_by_name', b.name, 'decided_at', x.decided_at, 'decide_reason', x.decide_reason,
           'covers_now', x.status = 'allowed' and x.need_key = s->>'need_key' and to_jsonb(x.missing) @> (s->'missing'))
    into ex from clinic_reception.booking_document_exceptions x left join public.admins a on a.id = x.asked_by left join public.admins b on b.id = x.decided_by
   where x.appointment_id = ap.id and x.status <> 'replaced' order by x.asked_at desc, x.id limit 1;

  return s || jsonb_build_object('links', links, 'unconfirmed', old, 'exception', ex, 'archive_patient_id', arch, 'can_link', can_link and not sup,
    'can_ask', can_link and not sup and ap.status = 'booked' and not (s->>'complete')::boolean and not (s->>'excepted')::boolean and coalesce(ex->>'status', '') <> 'pending',
    'can_decide', can_review and not sup and ap.status = 'booked' and coalesce(ex->>'status', '') = 'pending'
                  and not exists (select 1 from clinic_reception.booking_document_exceptions x where x.appointment_id = ap.id and x.asked_by = me));
end $$;
revoke all on function clinic_reception.booking_documents_read(uuid, uuid) from public, anon, authenticated;

create function public.clinic_reception_booking_documents(p_workspace uuid, p_appointment uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin return public.ro_shape('patients', clinic_reception.booking_documents_read(p_workspace, p_appointment)); end $$;
revoke all on function public.clinic_reception_booking_documents(uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_booking_documents(uuid, uuid) to authenticated;

-- the exceptions waiting for a manager
create function public.clinic_reception_booking_documents_waiting(p_workspace uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid; v jsonb;
begin
  me := clinic_reception.access(p_workspace, 'review');
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'appointment_id', x.appointment_id, 'starts_at', ap.starts_at, 'patient', jsonb_build_object('name', p.name, 'file_no', p.file_no),
           'missing', to_jsonb(x.missing), 'missing_labels', clinic_reception.booking_document_labels(x.missing), 'asked_by_name', a.name, 'asked_at', x.asked_at, 'ask_reason', x.ask_reason,
           'can_decide', not public.ro_is_sup_user() and not exists (select 1 from clinic_reception.booking_document_exceptions y where y.appointment_id = x.appointment_id and y.asked_by = me))
           order by ap.starts_at, x.id), '[]') into v
    from clinic_reception.booking_document_exceptions x join clinic_reception.appointments ap on ap.id = x.appointment_id and ap.status = 'booked'
    join clinic_reception.patients p on p.id = ap.patient_id left join public.admins a on a.id = x.asked_by
   where x.workspace_id = p_workspace and x.status = 'pending';
  return public.ro_shape('patients', jsonb_build_object('rows', v));
end $$;
revoke all on function public.clinic_reception_booking_documents_waiting(uuid) from public, anon;
grant execute on function public.clinic_reception_booking_documents_waiting(uuid) to authenticated;

-- ------------------------------------------------------------------------------------------------ the actions
create function public.clinic_reception_booking_documents_command(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); ap clinic_reception.appointments%rowtype; f public.patient_files%rowtype; l clinic_reception.booking_documents%rowtype;
  x clinic_reception.booking_document_exceptions%rowtype; s jsonb; who uuid[]; aid uuid; fid uuid; lid uuid; xid uuid; t text; why text; exp date; ent uuid; arch uuid; miss text[]; yes boolean; day date;
begin
  if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
  begin
    aid := nullif(p->>'appointment_id', '')::uuid; fid := nullif(p->>'file_id', '')::uuid; lid := nullif(p->>'link_id', '')::uuid; xid := nullif(p->>'exception_id', '')::uuid;
  exception when others then raise exception 'طلب غير صالح'; end;
  why := left(btrim(coalesce(p->>'reason', '')), 500);

  if p_action = 'setting' then                                                   -- the owner's switch
    me := clinic_reception.access(p_workspace, 'view');
    if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
    t := p->>'mode';
    if t is null or t not in ('off', 'warn', 'refuse') then raise exception 'اختار: مقفول أو تنبيه أو منع'; end if;
    begin day := nullif(p->>'starts_on', '')::date; exception when others then raise exception 'راجع تاريخ البداية'; end;
    if t <> 'off' and day is null then raise exception 'اختار تاريخ البداية'; end if;
    who := case when t = 'off' then '{}'::uuid[] else clinic_reception.booking_switch_users(p) end;
    update clinic_reception.booking_document_settings set mode = t, starts_on = day, only_users = who, updated_by = me, updated_at = now(),
           consult_needs_approval = case when p ? 'consult_needs_approval' then clinic_reception.rcm_truthy(p->>'consult_needs_approval') else consult_needs_approval end;
    insert into clinic_reception.audit(workspace_id, actor_id, action, detail)
      select p_workspace, me, 'booking_documents_setting', jsonb_build_object('mode', mode, 'starts_on', starts_on, 'everyone', only_users is null, 'only_users', to_jsonb(only_users), 'consult_needs_approval', consult_needs_approval) from clinic_reception.booking_document_settings;
    return (select jsonb_build_object('mode', mode, 'starts_on', starts_on, 'everyone', only_users is null, 'only_users', to_jsonb(only_users), 'consult_needs_approval', consult_needs_approval) from clinic_reception.booking_document_settings);

  elsif p_action = 'link' then
    me := clinic_reception.booking_documents_writer(p_workspace);
    select * into ap from clinic_reception.appointments where id = aid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحجز مش موجود'; end if;
    if ap.status in ('cancelled', 'no_show') then raise exception 'الحجز ده ملغي'; end if;
    t := p->>'type';
    if t is null or clinic_reception.booking_document_label(t) is null then raise exception 'اختار نوع الورقة'; end if;
    select r.patient_id into arch from clinic_reception.patients r where r.id = ap.patient_id;
    if arch is null then raise exception 'ملف المريض مش مربوط بأرشيف المرضى'; end if;
    perform pg_advisory_xact_lock(hashtextextended('booking_documents:' || arch::text, 0));
    select * into f from public.patient_files where id = fid;
    if not found or f.patient_id <> arch then raise exception 'الملف ده مش بتاع المريض ده'; end if;
    if f.review_status = 'rejected' then raise exception 'الملف ده اترفض في المراجعة — ارفع صورة تانية'; end if;
    if f.category not in ('id_document', 'insurance', 'other') then raise exception 'الملف ده مش بطاقة ولا ورق جهة'; end if;
    if t in ('coverage_card', 'approval_letter', 'coupon') then
      s := clinic_reception.booking_documents_state(ap.id); ent := (s->>'entity_id')::uuid;
      if ent is null then raise exception 'الحجز ده مش على جهة — سجّل طريقة الدفع الأول'; end if;
    end if;
    if t = 'coverage_card' then
      begin exp := nullif(btrim(coalesce(p->>'card_expiry', '')), '')::date; exception when others then raise exception 'راجع تاريخ انتهاء الكارنيه'; end;
      if exp < (ap.starts_at at time zone 'Africa/Cairo')::date then raise exception 'الكارنيه منتهي قبل يوم الزيارة'; end if;
    elsif t in ('approval_letter', 'coupon') and exists (
        select 1 from public.patient_files f2 join clinic_reception.booking_documents l2 on l2.file_id = f2.id and l2.unlinked_at is null and l2.doc_type = t and l2.appointment_id <> ap.id
          join clinic_reception.appointments a2 on a2.id = l2.appointment_id and a2.status not in ('cancelled', 'no_show')
         where f2.patient_id = arch and (f2.id = f.id or f2.checksum = f.checksum)) then
      raise exception '%', case when t = 'coupon' then 'صورة الكوبون دي متسجلة على زيارة تانية — كل زيارة ليها كوبون جديد' else 'جواب الموافقة ده متسجل على زيارة تانية — كل زيارة ليها جواب جديد' end;
    end if;
    select * into l from clinic_reception.booking_documents where appointment_id = ap.id and doc_type = t and file_id = f.id and unlinked_at is null;
    if l.id is null then
      insert into clinic_reception.booking_documents(workspace_id, appointment_id, file_id, doc_type, entity_id, card_expiry, linked_by) values (p_workspace, ap.id, f.id, t, ent, exp, me) returning * into l;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_link', ap.id, jsonb_build_object('link', l.id, 'file', f.id, 'type', t, 'entity', ent, 'card_expiry', exp));
    elsif l.entity_id is distinct from ent or coalesce(exp, l.card_expiry) is distinct from l.card_expiry then   -- the same press again with a corrected date / another payer
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_update', ap.id, jsonb_build_object('link', l.id, 'from', jsonb_build_object('entity', l.entity_id, 'card_expiry', l.card_expiry),
                'to', jsonb_build_object('entity', ent, 'card_expiry', coalesce(exp, l.card_expiry))));
      update clinic_reception.booking_documents set entity_id = ent, card_expiry = coalesce(exp, card_expiry) where id = l.id;
    end if;
    return jsonb_build_object('link_id', l.id, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id));

  elsif p_action = 'unlink' then
    me := clinic_reception.booking_documents_writer(p_workspace);
    if length(why) < 3 then raise exception 'اكتب سبب الشيل'; end if;
    select * into l from clinic_reception.booking_documents where id = lid and workspace_id = p_workspace for update;
    if not found then raise exception 'الورقة دي مش مربوطة'; end if;
    if l.unlinked_at is null then
      update clinic_reception.booking_documents set unlinked_by = me, unlinked_at = now(), unlink_reason = why where id = l.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_unlink', l.appointment_id, jsonb_build_object('link', l.id, 'file', l.file_id, 'type', l.doc_type, 'reason', why));
    end if;
    return jsonb_build_object('link_id', l.id, 'documents', public.clinic_reception_booking_documents(p_workspace, coalesce(aid, l.appointment_id)));

  elsif p_action = 'exception_ask' then
    me := clinic_reception.booking_documents_writer(p_workspace);
    select * into ap from clinic_reception.appointments where id = aid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحجز مش موجود'; end if;
    if ap.status <> 'booked' then raise exception 'الاستثناء بيتطلب قبل وصول المريض'; end if;
    if length(why) < 5 then raise exception 'اكتب سبب الاستثناء (5 حروف على الأقل)'; end if;
    s := clinic_reception.booking_documents_state(ap.id);
    if (s->>'complete')::boolean then raise exception 'مفيش ورق ناقص للحجز ده'; end if;
    if (s->>'excepted')::boolean then raise exception 'الحجز ده عليه استثناء موافق عليه'; end if;
    miss := array(select jsonb_array_elements_text(s->'missing'));
    select * into x from clinic_reception.booking_document_exceptions where appointment_id = ap.id and status = 'pending' for update;
    if x.id is null or x.need_key <> s->>'need_key' or not (x.missing @> miss) then
      if x.id is not null then update clinic_reception.booking_document_exceptions set status = 'replaced' where id = x.id; end if;
      insert into clinic_reception.booking_document_exceptions(workspace_id, appointment_id, need_key, missing, asked_by, ask_reason) values (p_workspace, ap.id, s->>'need_key', miss, me, why) returning * into x;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'booking_document_exception_ask', ap.id, jsonb_build_object('exception', x.id, 'missing', to_jsonb(miss), 'reason', why));
    end if;
    return jsonb_build_object('exception_id', x.id, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id));

  elsif p_action = 'exception_decide' then
    me := clinic_reception.access(p_workspace, 'review');
    if p->>'approve' is null or lower(p->>'approve') not in ('true', 'false') then raise exception 'اختار: موافقة أو رفض'; end if;
    yes := lower(p->>'approve') = 'true';
    if length(why) < 5 then raise exception 'اكتب سبب القرار (5 حروف على الأقل)'; end if;
    select * into ap from clinic_reception.appointments where id = (select e.appointment_id from clinic_reception.booking_document_exceptions e where e.id = xid and e.workspace_id = p_workspace) for update;
    if not found then raise exception 'الطلب ده مش موجود'; end if;
    select * into x from clinic_reception.booking_document_exceptions where id = xid for update;
    if x.status = (case when yes then 'allowed' else 'refused' end) and x.decided_by = me then
      return jsonb_build_object('exception_id', x.id, 'status', x.status, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id)); end if;
    if x.status <> 'pending' then raise exception 'الطلب ده اترد عليه قبل كده'; end if;
    if exists (select 1 from clinic_reception.booking_document_exceptions y where y.appointment_id = ap.id and y.asked_by = me) then
      raise exception 'اللي طلب الاستثناء ما ينفعش يوافق عليه — لازم حد تاني' using errcode = '42501'; end if;
    if ap.status <> 'booked' then raise exception 'الحجز ده مابقاش مستني وصول'; end if;
    if yes then
      s := clinic_reception.booking_documents_state(ap.id);
      if s->>'need_key' <> x.need_key or not (to_jsonb(x.missing) @> (s->'missing')) then raise exception 'الورق المطلوب اتغيّر بعد الطلب — اطلب استثناء جديد'; end if;
    end if;
    update clinic_reception.booking_document_exceptions set status = case when yes then 'allowed' else 'refused' end, decided_by = me, decided_at = now(), decide_reason = why where id = x.id returning * into x;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, case when yes then 'booking_document_exception_allow' else 'booking_document_exception_refuse' end, ap.id, jsonb_build_object('exception', x.id, 'missing', to_jsonb(x.missing), 'reason', why));
    return jsonb_build_object('exception_id', x.id, 'status', x.status, 'documents', public.clinic_reception_booking_documents(p_workspace, ap.id));
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_reception_booking_documents_command(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_documents_command(uuid, text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ «تسجيل حضور» asks (three anchors, each exactly once)
do $patch$
declare sig text := case when to_regprocedure('ro_inner.clinic_reception_command(uuid,text,jsonb,uuid)') is not null then 'ro_inner' else 'public' end || '.clinic_reception_command(uuid,text,jsonb,uuid)';
  d text := pg_get_functiondef(sig::regprocedure); i int; n int;
  p text[] := array[
    $a$declare ap record; old_s record;$a$, $b$declare docs_warn text; ap record; old_s record;$b$,
    $a$  select a.id, a.service_id, a.status into ap from clinic_reception.appointments a where$a$,
    $b$  if p_action = 'arrive' then docs_warn := clinic_reception.booking_documents_gate(p_workspace, p_payload); end if;   -- booking_documents: null while its switch is off
  select a.id, a.service_id, a.status into ap from clinic_reception.appointments a where$b$,
    $a$  return out;
end $a$, $b$  if docs_warn is not null and jsonb_typeof(out) = 'object' then out := out || jsonb_build_object('documents_warning', docs_warn); end if;
  return out;
end $b$];
begin
  for i in 1 .. array_length(p, 1) / 2 loop
    n := (length(d) - length(replace(d, p[2 * i - 1], ''))) / length(p[2 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, sig, n; end if;
    d := replace(d, p[2 * i - 1], p[2 * i]);
  end loop;
  execute d;
end $patch$;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
