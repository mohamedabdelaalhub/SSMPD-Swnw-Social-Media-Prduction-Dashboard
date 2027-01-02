-- «مصدر الحجز والصفة ما يتخلطوش»: the server refuses the mixes the new booking screen refuses (owner 2026-12-24, docs/owner-decisions/02-work-and-accounts/
-- 2026-12-24-booking-order-five-steps.md). Same rules as assets/js/reception/reception-booking-wizard.js (srcOk / kindOk). OFF until the owner says, then for the people named in only_users first.
--   platform_entity / platform_package  فيزيتا، اكشف، كلينيدو، كفارة with an entity, a discount card or a package
--   platform_discount                   a platform with any discount or offer, but «فيزيتا شامل» with فيزيتا
--   shamel_source                       «فيزيتا شامل» with a source that is not فيزيتا (an unknown source is not judged)
--   source_entity                       «نقابة» / «نادي» as the source while the entity itself is not one
--   source_discount                     «نقابة» / «نادي» as the source with another discount on top of the entity's own
-- PART 2, its own rule under the same setting — letter_quantity: a booking by letter or coupon with more than one of the service. Until now the booking was
-- accepted and only the arrival refused it («الجواب / الكوبون لخدمة واحدة — خلي العدد 1»), so the patient got stuck at the desk. Same message, at booking and at
-- edit, only when the quantity or the way of payment changed (clinic_reception.booking_letter_quantity_verdict).
-- One verdict (clinic_reception.booking_mix_verdict), one setting off / warn / refuse + a start date. The verdict is on what the booking really became,
-- after the action, and only when its source, payer type, package or kind of discount is not what it was before: an old mixed booking still moves, arrives, is
-- executed and collected. A refusal undoes the whole action.
-- Doors: public.clinic_reception_command (book, walk_in, overbook, reschedule, booking_discount, set_payer, attribution, lead_link and, after the arrival, order_payer,
-- order_discount, discount) · «تصحيح المصدر» (request, approval and the direct fix) and the accounts' correction that files it · the ad code.
-- Never refused, only written in clinic_reception.booking_mix_reviews: website / WhatsApp / Masa / platform messages — every call of the command from inside a
-- function that is not a staff screen's, and the two functions that put a source on a booking by themselves.
-- «جاي من <المنصة>» stays in payer_note when the booking moves from a platform to an entity, also when the payer is changed again without the note.
-- Six bodies get exactly-once anchored patches; the old ones are in clinic_reception.booking_mix_saved_defs.
-- Rollback: supabase/rollbacks/20270103420000_booking_mix.rollback.sql · Live dry-run: tests/booking-mix-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$
declare f text;
begin
  if to_regclass('clinic_reception.booking_mix_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['public.clinic_reception_command(uuid,text,jsonb,uuid)', 'clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)',
      'clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', 'clinic_reception.ad_code_apply(uuid,uuid,text,text,text,boolean,boolean,boolean)',
      'clinic_reception.masa_apply_source(uuid,boolean)', 'clinic_reception.bsms_match(uuid)',
      'clinic_reception.booking_switch_mine(uuid[])', 'clinic_reception.booking_documents_gate(uuid,jsonb)', 'clinic_reception.source_fix_label(text)', 'clinic_reception.access(uuid,text)', 'public.ro_shape(text,jsonb)'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
end $$;

-- ------------------------------------------------------------------------------------------------ tables
create table clinic_reception.booking_mix_settings(
  id boolean primary key default true check (id),
  mode text not null default 'off' check (mode in ('off', 'warn', 'refuse')),
  starts_on date,                                            -- changes made on or after this day
  only_users uuid[] default '{}',                            -- whose presses: '{}' = nobody, null = everyone (and then the imports are written down too)
  updated_by uuid references public.admins(id),
  updated_at timestamptz not null default now(),
  check (mode = 'off' or starts_on is not null and (only_users is null or cardinality(only_users) > 0))
);
insert into clinic_reception.booking_mix_settings default values;
create table clinic_reception.booking_mix_reviews(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  rule text not null,
  door text not null,
  source text,
  payer_type text,
  discount_kind text,
  by_staff boolean not null,
  actor_id uuid references public.admins(id),
  created_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  check ((reviewed_at is null) = (reviewed_by is null))
);
create unique index booking_mix_reviews_open on clinic_reception.booking_mix_reviews(appointment_id, rule) where reviewed_at is null;
create index booking_mix_reviews_list on clinic_reception.booking_mix_reviews(workspace_id, created_at) where reviewed_at is null;
create table clinic_reception.booking_mix_saved_defs(sig text primary key, def text not null, new_def text not null);
alter table clinic_reception.booking_mix_settings enable row level security;
alter table clinic_reception.booking_mix_reviews enable row level security;
alter table clinic_reception.booking_mix_saved_defs enable row level security;
revoke all on clinic_reception.booking_mix_settings, clinic_reception.booking_mix_reviews, clinic_reception.booking_mix_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the verdict
-- p_type: cash | contract | direct | card | package · p_etype: union | club | any (typed by name) | other. null = nothing wrong
create function clinic_reception.booking_mix_verdict(p_source text, p_type text, p_etype text, p_discount text) returns jsonb
language sql immutable set search_path = pg_catalog as $$
  select case when x.rule is null then null else jsonb_build_object('rule', x.rule, 'message', case x.rule
      when 'platform_entity' then '«' || x.name || '» مع الكاش بس — غيّر المصدر أو الصفة، واكتب في الملاحظة إنه جاي من ' || x.name
      when 'platform_package' then '«' || x.name || '» مع الكاش بس، والحجز ده باكج — غيّر المصدر، واكتب في الملاحظة إنه جاي من ' || x.name
      when 'platform_discount' then case when p_source = 'vezeeta' then 'المصدر «فيزيتا» مالوش خصم غير «فيزيتا شامل» — شيل الخصم أو غيّر المصدر'
                                         else 'المصدر «' || x.name || '» مالوش خصم تاني — شيل الخصم أو غيّر المصدر' end
      when 'shamel_source' then '«فيزيتا شامل» لما المصدر فيزيتا بس — غيّر المصدر أو شيل الخصم'
      when 'source_entity' then '«' || x.name || '» محتاج الجهة نفسها تبقى ' || x.name || ' — غيّر المصدر أو الصفة'
      else 'المصدر «' || x.name || '» خصمه من الجهة نفسها — مفيش خصم تاني معاه' end) end
    from (select clinic_reception.source_fix_label(p_source) as name, case
      when p_source in ('vezeeta', 'akshef', 'clinidu', 'kafaret') then case
        when p_type = 'package' then 'platform_package' when p_type <> 'cash' then 'platform_entity'
        when p_discount is not null and not (p_source = 'vezeeta' and p_discount = 'vezeeta') then 'platform_discount' end
      when p_discount = 'vezeeta' and coalesce(p_source, 'unknown') <> 'unknown' then 'shamel_source'
      when p_source = 'syndicate' and coalesce(p_etype, '') not in ('union', 'any') or p_source = 'club' and coalesce(p_etype, '') not in ('club', 'any') then 'source_entity'
      when p_source in ('syndicate', 'club') and p_discount is not null and p_discount not in ('entity', 'syndicate') then 'source_discount' end as rule) x $$;
revoke all on function clinic_reception.booking_mix_verdict(text, text, text, text) from public, anon, authenticated;

-- PART 2: letter / coupon for more than one — judged while the booking waits for the patient; after the arrival the line's own check stays as it is
create function clinic_reception.booking_letter_quantity_verdict(p_state jsonb) returns jsonb language sql immutable set search_path = pg_catalog as $$
  select case when p_state->>'status' = 'booked' and p_state->>'mode' in ('letter', 'coupon') and (p_state->>'quantity')::int <> 1
    then jsonb_build_object('rule', 'letter_quantity', 'message', 'الجواب / الكوبون لخدمة واحدة — خلي العدد 1') end $$;
revoke all on function clinic_reception.booking_letter_quantity_verdict(jsonb) from public, anon, authenticated;

-- what the booking is now
create function clinic_reception.booking_mix_state(p_appointment uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('source', coalesce(a.source, 'unknown'), 'type', t.type, 'discount', a.discount_kind, 'mode', a.payer_mode, 'quantity', a.quantity, 'status', a.status, 'etype', case
      when t.type in ('cash', 'direct') and a.payer_mode is null then case when a.payer_kind = 'union' then 'any' when a.discount_kind = 'syndicate' then case a.discount_org_type when 'syndicate' then 'union' when 'club' then 'club' end end
      when t.type = 'contract' and a.payer_entity_id is null then
        (select case when e.entity_type in ('union', 'club') then e.entity_type when e.category = 'unions' then 'union' else e.entity_type end
           from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where c.id = a.payer_contract_id)
      when t.type in ('contract', 'direct') then (select e.entity_type from public.contracting_entities e where e.id = a.payer_entity_id) end)
    from clinic_reception.appointments a cross join lateral (select case when a.package_id is not null then 'package' when a.payer_mode in ('entity_cash', 'letter', 'coupon') or a.payer_kind = 'contract' then 'contract'
      when a.payer_mode = 'card' then 'card' when a.payer_mode = 'direct' or a.payer_kind = 'union' then 'direct' else 'cash' end as type) t where a.id = p_appointment $$;
revoke all on function clinic_reception.booking_mix_state(uuid) from public, anon, authenticated;

-- the setting as it applies today to the person signed in: null (off / not started / not one of the named), warn, refuse
create function clinic_reception.booking_mix_mode() returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select s.mode from clinic_reception.booking_mix_settings s where s.mode <> 'off' and s.starts_on <= (now() at time zone 'Africa/Cairo')::date and clinic_reception.booking_switch_mine(s.only_users) $$;
revoke all on function clinic_reception.booking_mix_mode() from public, anon, authenticated;

-- one open row per booking and rule; it must never stop what it records
create function clinic_reception.booking_mix_record(p_appointment uuid, p_state jsonb, p_rule text, p_door text, p_staff boolean) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into clinic_reception.booking_mix_reviews(workspace_id, appointment_id, rule, door, source, payer_type, discount_kind, by_staff, actor_id)
    select a.workspace_id, a.id, p_rule, p_door, p_state->>'source', p_state->>'type', p_state->>'discount', p_staff, public.my_admin_id() from clinic_reception.appointments a where a.id = p_appointment
    on conflict (appointment_id, rule) where reviewed_at is null do nothing;
exception when others then null;
end $$;
revoke all on function clinic_reception.booking_mix_record(uuid, jsonb, text, text, boolean) from public, anon, authenticated;

-- a source written by an import function itself (Masa, platform messages): recorded, never refused
create function clinic_reception.booking_mix_import(p_appointment uuid, p_door text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare s jsonb; v jsonb;
begin
  if clinic_reception.booking_mix_mode() is null then return; end if;
  s := clinic_reception.booking_mix_state(p_appointment);
  v := clinic_reception.booking_mix_verdict(s->>'source', s->>'type', s->>'etype', s->>'discount');
  if v is not null then perform clinic_reception.booking_mix_record(p_appointment, s, v->>'rule', p_door, false); end if;
exception when others then null;
end $$;
revoke all on function clinic_reception.booking_mix_import(uuid, text) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the command: before and after
create function clinic_reception.booking_mix_before(p_workspace uuid, p_action text, p_payload jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare aid uuid; note text;
begin
  if p_action is null or p_action not in ('book', 'walk_in', 'overbook', 'reschedule', 'booking_discount', 'set_payer', 'attribution', 'lead_link', 'order_payer', 'order_discount', 'discount')
     or jsonb_typeof(p_payload) is distinct from 'object' or clinic_reception.booking_mix_mode() is null then return null; end if;
  if p_action in ('book', 'walk_in', 'overbook') then return '{}'::jsonb; end if;
  begin
    if p_action in ('order_payer', 'order_discount', 'discount') then
      select v.appointment_id into aid from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where o.id = nullif(case when p_action = 'discount' then p_payload->>'id' else p_payload->>'order_id' end, '')::uuid and o.workspace_id = p_workspace;
    else
      select a.id into aid from clinic_reception.appointments a where a.workspace_id = p_workspace
         and a.id = nullif(case when p_action in ('attribution', 'lead_link') then p_payload->>'appointment_id' else p_payload->>'id' end, '')::uuid;
    end if;
  exception when invalid_text_representation then return null; end;   -- the action itself says what is wrong
  if aid is null then return null; end if;
  select a.payer_note into note from clinic_reception.appointments a where a.id = aid;
  return jsonb_build_object('id', aid, 'state', clinic_reception.booking_mix_state(aid), 'from', substring(note from 'جاي من (فيزيتا|اكشف|كلينيدو|كفارة وسلامتك)'));
end $$;
revoke all on function clinic_reception.booking_mix_before(uuid, text, jsonb) from public, anon, authenticated;

-- is it a person at a reception screen? Any function on the call stack that is not one of the screens' own → an import, never refused
create function clinic_reception.booking_mix_by_staff(p_stack text) returns boolean language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or exists (select 1 from clinic_reception.auto_book_settings s where s.system_admin_id = me) then return false; end if;
  return not exists (select 1 from regexp_matches(coalesce(p_stack, ''), '(?:^|\n)(?:PL/pgSQL|SQL) function "?([A-Za-z0-9_.]+)', 'g') m
    where m[1] !~ '^(public\.|clinic_reception\.|ro_inner\.)?(clinic_reception_command|command_before_[a-z_]+|booking_mix_[a-z_]+|clinic_reception_journey_reschedule|clinic_reception_sandbox_command|clinic_reception_assistant|assistant_before_[a-z_]+|assistant_try|clinic_reception_follow_up|inline_code_block)$'
      and m[1] !~ '^pg_temp');
end $$;
revoke all on function clinic_reception.booking_mix_by_staff(text) from public, anon, authenticated;

create function clinic_reception.booking_mix_after(p_action text, p_before jsonb, p_out jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare aid uuid; was jsonb := p_before->'state'; s jsonb; v jsonb; q jsonb; ctx text; staff boolean; m text := clinic_reception.booking_mix_mode(); came text; note text;
begin
  if p_before is null or m is null then return p_out; end if;
  if p_before ? 'id' then aid := (p_before->>'id')::uuid;
  else   -- a new booking: only the one made by THIS call (a repeated press gets the saved answer of an old one)
    begin select a.id into aid from clinic_reception.appointments a where a.id = nullif(p_out->>'id', '')::uuid and a.created_at = now(); exception when invalid_text_representation then return p_out; end;
  end if;
  if aid is null then return p_out; end if;
  s := clinic_reception.booking_mix_state(aid);
  -- 1. source × payer × discount. A discount asked for on one service ('discount') is not on the booking's own row
  if p_action = 'discount' then v := clinic_reception.booking_mix_verdict(s->>'source', s->>'type', s->>'etype', 'request');
  elsif was is null or (was->'source', was->'type', was->'discount', was->'etype') is distinct from (s->'source', s->'type', s->'discount', s->'etype') then
    v := clinic_reception.booking_mix_verdict(s->>'source', s->>'type', s->>'etype', s->>'discount'); end if;
  -- 2. letter / coupon with a quantity
  if was is null or (was->'mode', was->'quantity') is distinct from (s->'mode', s->'quantity') then q := clinic_reception.booking_letter_quantity_verdict(s); end if;
  if v is not null or q is not null then
    get diagnostics ctx = pg_context;
    staff := clinic_reception.booking_mix_by_staff(ctx);
    if staff and m = 'refuse' then raise exception '%', coalesce(v, q)->>'message' using hint = 'booking_mix'; end if;
    if v is not null then perform clinic_reception.booking_mix_record(aid, s, v->>'rule', p_action, staff); end if;
    if q is not null then perform clinic_reception.booking_mix_record(aid, s, q->>'rule', p_action, staff); end if;
    if staff and jsonb_typeof(p_out) = 'object' then p_out := p_out || jsonb_build_object('mix_warning', concat_ws(' · ', v->>'message', q->>'message')); end if;
  end if;
  -- the entity's patient came from a platform: the note stays with the booking
  came := case when was->>'source' in ('vezeeta', 'akshef', 'clinidu', 'kafaret') then clinic_reception.source_fix_label(was->>'source') else p_before->>'from' end;
  if came is not null then
    select a.payer_note into note from clinic_reception.appointments a where a.id = aid and a.payer_mode is not null and a.source not in ('vezeeta', 'akshef', 'clinidu', 'kafaret') for update;
    if found and position('جاي من ' in coalesce(note, '')) = 0 then
      update clinic_reception.appointments set payer_note = left(coalesce(nullif(btrim(note), '') || ' — ', ''), 280 - length(came)) || 'جاي من ' || came where id = aid;
    end if;
  end if;
  return p_out;
end $$;
revoke all on function clinic_reception.booking_mix_after(text, jsonb, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ a source about to be corrected
-- {mode, rule, message} when the booking would be a mix with that source; null otherwise
create function clinic_reception.booking_mix_source(p_appointment uuid, p_source text) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare m text := clinic_reception.booking_mix_mode(); s jsonb;
begin
  if m is null then return null; end if;
  s := clinic_reception.booking_mix_state(p_appointment);
  if s is null or s->>'source' = p_source then return null; end if;
  return clinic_reception.booking_mix_verdict(p_source, s->>'type', s->>'etype', s->>'discount') || jsonb_build_object('mode', m, 'state', s || jsonb_build_object('source', p_source));
end $$;
revoke all on function clinic_reception.booking_mix_source(uuid, text) from public, anon, authenticated;

-- refuses, or answers the piece that is added to the screen's answer ({} = nothing to say)
create function clinic_reception.booking_mix_source_door(p_appointment uuid, p_source text, p_door text, p_record boolean) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_reception.booking_mix_source(p_appointment, p_source);
begin
  if v is null then return '{}'::jsonb; end if;
  if v->>'mode' = 'refuse' then raise exception '%', v->>'message' using hint = 'booking_mix'; end if;
  if p_record then perform clinic_reception.booking_mix_record(p_appointment, v->'state', v->>'rule', p_door, true); end if;
  return jsonb_build_object('mix_warning', v->>'message');
end $$;
revoke all on function clinic_reception.booking_mix_source_door(uuid, text, text, boolean) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the setting and the list
create function public.clinic_reception_booking_mix(p_workspace uuid, p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'::jsonb); m text; d date; u uuid[]; r clinic_reception.booking_mix_reviews%rowtype; v jsonb; i uuid;
begin
  if jsonb_typeof(p) <> 'object' then raise exception 'طلب غير صالح'; end if;
  if p_action = 'setting' then
    me := clinic_reception.access(p_workspace, 'view');
    if p ? 'mode' then
      if not public.has_role('super_admin') then raise exception 'الإعداد ده للسوبر أدمن بس' using errcode = '42501'; end if;
      m := p->>'mode';
      if m is null or m not in ('off', 'warn', 'refuse') then raise exception 'اختار: مقفول أو تنبيه أو منع'; end if;
      begin d := nullif(p->>'starts_on', '')::date; exception when others then raise exception 'راجع تاريخ البداية'; end;
      if m <> 'off' and d is null then raise exception 'اختار تاريخ البداية'; end if;
      u := case when m = 'off' then '{}'::uuid[] else clinic_reception.booking_switch_users(p) end;
      update clinic_reception.booking_mix_settings set mode = m, starts_on = d, only_users = u, updated_by = me, updated_at = now();
      insert into clinic_reception.audit(workspace_id, actor_id, action, detail) values (p_workspace, me, 'booking_mix_setting', jsonb_build_object('mode', m, 'starts_on', d, 'everyone', u is null, 'only_users', to_jsonb(u)));
    end if;
    return (select jsonb_build_object('mode', s.mode, 'starts_on', s.starts_on, 'everyone', s.only_users is null, 'only_users', case when public.has_role('super_admin') then to_jsonb(s.only_users) end, 'active', clinic_reception.booking_mix_mode() is not null, 'can_set', public.has_role('super_admin')) from clinic_reception.booking_mix_settings s);
  elsif p_action = 'list' then
    me := clinic_reception.access(p_workspace, 'review');
    -- a booking that is no longer mixed leaves the list by itself
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'appointment_id', x.appointment_id, 'rule', x.rule, 'message', y.now->>'message', 'door', x.door, 'by_staff', x.by_staff, 'by_name', x.by_name,
             'at', x.created_at, 'starts_at', x.starts_at, 'source', x.source_now, 'source_label', clinic_reception.source_fix_label(x.source_now), 'patient', jsonb_build_object('name', x.pname, 'file_no', x.file_no)) order by x.created_at, x.id), '[]') into v
      from (select w.*, ad.name by_name, a.starts_at, a.source source_now, pt.name pname, pt.file_no, clinic_reception.booking_mix_state(a.id) s from clinic_reception.booking_mix_reviews w join clinic_reception.appointments a on a.id = w.appointment_id and a.status not in ('cancelled', 'no_show')
              join clinic_reception.patients pt on pt.id = a.patient_id left join public.admins ad on ad.id = w.actor_id
             where w.workspace_id = p_workspace and w.reviewed_at is null order by w.created_at limit 500) x
      cross join lateral (select case when x.rule = 'letter_quantity' then clinic_reception.booking_letter_quantity_verdict(x.s) else clinic_reception.booking_mix_verdict(x.s->>'source', x.s->>'type', x.s->>'etype', coalesce(x.s->>'discount', case when x.door = 'discount' then 'request' end)) end as now) y
     where y.now is not null;
    return public.ro_shape('patients', jsonb_build_object('rows', v));
  elsif p_action = 'reviewed' then
    me := clinic_reception.access(p_workspace, 'review');
    begin i := nullif(p->>'id', '')::uuid; exception when others then raise exception 'طلب غير صالح'; end;
    select * into r from clinic_reception.booking_mix_reviews where id = i and workspace_id = p_workspace for update;
    if not found then raise exception 'السطر ده مش موجود'; end if;
    if r.reviewed_at is null then
      update clinic_reception.booking_mix_reviews set reviewed_by = me, reviewed_at = now(), review_note = left(nullif(btrim(coalesce(p->>'note', '')), ''), 300) where id = r.id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'booking_mix_reviewed', r.appointment_id, jsonb_build_object('review', r.id, 'rule', r.rule));
    end if;
    return jsonb_build_object('id', r.id, 'reviewed', true);
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_reception_booking_mix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_booking_mix(uuid, text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches (each anchor exactly once)
do $patch$
declare g record; old text; d text; i int; n int; sig text;
begin
  for g in select * from (values
    ('public.clinic_reception_command(uuid,text,jsonb,uuid)', array[
      $a$keep boolean := false; out jsonb;
begin
$a$, $b$keep boolean := false; out jsonb; mix jsonb := clinic_reception.booking_mix_before(p_workspace, p_action, p_payload);   -- booking_mix: null while its setting is off
begin
$b$,
      $a$    return clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token);$a$,
      $b$    if mix is null then return clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token); end if;
    out := clinic_reception.command_before_service_follow(p_workspace, p_action, p_payload, p_token);
    return clinic_reception.booking_mix_after(p_action, mix, out);$b$,
      $a$  return out;
end $a$, $b$  if mix is not null then out := clinic_reception.booking_mix_after(p_action, mix, out); end if;
  return out;
end $b$]),
    ('clinic_reception.source_fix_before_case_doctor(uuid,text,jsonb)', array[
      $a$sug text; new_id uuid;$a$, $b$sug text; new_id uuid; mix jsonb := '{}';$b$,
      $a$    sug := clinic_reception.source_fix_suggest(ap.id);$a$,
      $b$    mix := clinic_reception.booking_mix_source_door(ap.id, src, 'source_fix', false);
    sug := clinic_reception.source_fix_suggest(ap.id);$b$,
      $a$    return jsonb_build_object('id', new_id, 'status', 'pending');$a$, $b$    return jsonb_build_object('id', new_id, 'status', 'pending') || mix;$b$,
      $a$        update clinic_reception.appointments set source = fx.new_source where id = ap.id;$a$,
      $b$        mix := clinic_reception.booking_mix_source_door(ap.id, fx.new_source, 'source_fix', true);
        update clinic_reception.appointments set source = fx.new_source where id = ap.id;$b$,
      $a$when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end);$a$, $b$when 'approve' then 'approved' when 'reject' then 'rejected' else 'cancelled' end) || mix;$b$]),
    ('clinic_reception.corrections_before_case_doctor(text,jsonb,uuid)', array[
      $a$      if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;$a$,
      $b$      if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;
      perform clinic_reception.booking_mix_source_door(ap.id, src, 'source_fix', false);$b$]),
    ('clinic_reception.ad_code_apply(uuid,uuid,text,text,text,boolean,boolean,boolean)', array[
      $a$  if blk is not null then return$a$, $b$  blk := coalesce(blk, (select x.v->>'message' from (select clinic_reception.booking_mix_source(a.id, 'ad') v) x where x.v->>'mode' = 'refuse'));
  if blk is not null then return$b$,
      $a$  update clinic_reception.appointments set source = 'ad' where id = p_appointment and source is distinct from 'ad';$a$,
      $b$  perform clinic_reception.booking_mix_source_door(p_appointment, 'ad', 'ad_code', true);
  update clinic_reception.appointments set source = 'ad' where id = p_appointment and source is distinct from 'ad';$b$]),
    ('clinic_reception.masa_apply_source(uuid,boolean)', array[
      $a$  update clinic_reception.appointments set source = src where id = a.id;$a$,
      $b$  update clinic_reception.appointments set source = src where id = a.id;
  perform clinic_reception.booking_mix_import(a.id, 'masa');$b$]),
    ('clinic_reception.bsms_match(uuid)', array[
      $a$    update clinic_reception.appointments set source = v.source where id = aid and source = 'unknown';$a$,
      $b$    update clinic_reception.appointments set source = v.source where id = aid and source = 'unknown';
    if found then perform clinic_reception.booking_mix_import(aid, 'platform_message'); end if;$b$])) v(sig, p) loop
    sig := case when to_regprocedure(replace(g.sig, 'public.', 'ro_inner.')) is not null then replace(g.sig, 'public.', 'ro_inner.') else g.sig end;
    old := pg_get_functiondef(sig::regprocedure); d := old;
    for i in 1 .. array_length(g.p, 1) / 2 loop
      n := (length(d) - length(replace(d, g.p[2 * i - 1], ''))) / length(g.p[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, sig, n; end if;
      d := replace(d, g.p[2 * i - 1], g.p[2 * i]);
    end loop;
    execute d;
    insert into clinic_reception.booking_mix_saved_defs(sig, def, new_def) values (sig, old, pg_get_functiondef(sig::regprocedure));
  end loop;
end $patch$;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
