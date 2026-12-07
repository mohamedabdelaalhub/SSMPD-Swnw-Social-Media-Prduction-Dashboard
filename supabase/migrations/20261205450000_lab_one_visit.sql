-- «التحاليل في نفس الحجز وتتحاسب مرة واحدة» (owner 2026-12-05: «لما بنضيف على حجز خدمات معمل بتطلع برّه في تشغيل اليوم كأنهم حجزين
-- لخدمتين منفصلتين. المفروض إن التحاليل كلها تبقى في نفس الحجز مع بعض وتتحاسب مرة واحدة»; plan approved «go» on 1–5 and 7).
-- Lojain 2026-12-05: «حجز» with 2 «خدمة إضافية» rows booked each extra as its own appointment (+15 min) → 3 visits, 3 collections.
-- 1. clinic_reception.appointment_extra_lines: services waiting on ONE booking (same doctor / جهة, same day). Kept on the server, so any
--    computer sees them (the walk-in extras were kept in one browser only).
-- 2. public.clinic_reception_appointment_extra_lines(ws, action, payload): 'add' (access 'book'; booked / arrived appointment of the
--    workspace; on an arrived appointment with an open visit the lines are added to that visit at once), 'list' (access 'view'; by
--    appointment ids or by Cairo day), 'remove' (access 'book'; a line not added yet).
-- 3. AFTER INSERT on clinic_reception.visits (deferred to the end of the arrival's transaction): when a visit opens for an appointment with waiting extras, each line goes onto that
--    visit with the SAME public.clinic_reception_command('order_add') a person uses (same user, same rules and prices; the duplicate
--    warning is already answered because the service was chosen on purpose). A refused line keeps its reason (add_error) and never
--    blocks the arrival. Works for every arrival path (reception, today board, journey).
-- 4. Item 6 (OFF until the owner says yes): clinic_reception.lab_merge_later_on() returns false. When true, the arrival also closes
--    the same patient's auto-booking «الخدمة تتحدد عند الحضور» (service code LATER-…) with the same doctor / جهة the same Cairo day
--    («اتدمج مع زيارة الوصول», audited). Turning it on is ONE line: create or replace function … select true.
-- No change to any existing function, price or permission. Rollback: supabase/rollbacks/20261205450000_lab_one_visit.rollback.sql
-- Live dry-run (rolled back): tests/lab-one-visit-live-rollback.sql

begin;

do $$ begin
  if to_regclass('clinic_reception.appointment_extra_lines') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_command(uuid,text,jsonb,uuid)') is null or to_regprocedure('clinic_reception.access(uuid,text)') is null then
    raise exception 'دوال الاستقبال مش موجودة — راجع الترتيب'; end if;
end $$;

create table clinic_reception.appointment_extra_lines (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id) on delete cascade,
  service_id uuid not null references clinic_reception.services(id),
  provider_id uuid references clinic_reception.providers(id),
  quantity numeric(14,3) not null default 1 check (quantity > 0 and quantity <= 99),
  created_by uuid references public.admins(id),
  created_at timestamptz not null default clock_timestamp(),   -- the order the lines were chosen in
  added_order_id uuid references clinic_reception.orders(id),
  added_at timestamptz,
  add_error text
);
create index appointment_extra_lines_appt on clinic_reception.appointment_extra_lines (appointment_id);
alter table clinic_reception.appointment_extra_lines enable row level security;
revoke all on clinic_reception.appointment_extra_lines from public, anon, authenticated;

-- item 6 switch — OFF until the owner says yes
create function clinic_reception.lab_merge_later_on() returns boolean language sql stable as $$ select false $$;

-- add the waiting lines of one appointment to its open visit (never raises)
create function clinic_reception.appointment_extra_lines_apply(p_appointment uuid, p_visit uuid) returns integer
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.appointment_extra_lines%rowtype; ws uuid; res jsonb; n integer := 0; oid uuid;
begin
  select workspace_id into ws from clinic_reception.visits where id = p_visit and status = 'open';
  if ws is null then return 0; end if;
  for x in select * from clinic_reception.appointment_extra_lines where appointment_id = p_appointment and added_order_id is null order by created_at, id loop
    begin
      res := public.clinic_reception_command(ws, 'order_add',
               jsonb_build_object('visit_id', p_visit, 'service_id', x.service_id, 'provider_id', x.provider_id, 'quantity', x.quantity,
                                  'confirm_duplicate', true), gen_random_uuid());
      oid := nullif(res->>'id', '')::uuid;
      if oid is null then
        select o.id into oid from clinic_reception.orders o where o.visit_id = p_visit and o.service_id = x.service_id
         and not exists (select 1 from clinic_reception.appointment_extra_lines e where e.added_order_id = o.id) order by o.created_at desc limit 1;
      end if;
      update clinic_reception.appointment_extra_lines set added_order_id = oid, added_at = now(), add_error = null where id = x.id;
      n := n + 1;
    exception when others then
      update clinic_reception.appointment_extra_lines set add_error = left(sqlerrm, 300) where id = x.id;
    end;
  end loop;
  return n;
end $$;
revoke all on function clinic_reception.appointment_extra_lines_apply(uuid, uuid) from public, anon, authenticated;

create function clinic_reception.visit_opened_extras() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare a clinic_reception.appointments%rowtype; n integer := 0; me uuid := public.my_admin_id();
begin
  begin
    if new.appointment_id is null then return new; end if;
    if exists (select 1 from clinic_reception.appointment_extra_lines where appointment_id = new.appointment_id and added_order_id is null) then
      n := clinic_reception.appointment_extra_lines_apply(new.appointment_id, new.id);
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (new.workspace_id, me, 'appointment_extras_added', new.id, jsonb_build_object('appointment_id', new.appointment_id, 'added', n));
    end if;
    if clinic_reception.lab_merge_later_on() then
      select * into a from clinic_reception.appointments where id = new.appointment_id;
      with merged as (
        update clinic_reception.appointments p set status = 'cancelled', cancel_reason = 'اتدمج مع زيارة الوصول'
          from clinic_reception.services s
         where s.id = p.service_id and s.code like 'LATER-%' and p.status = 'booked' and p.id <> a.id
           and p.workspace_id = a.workspace_id and p.patient_id = a.patient_id and p.provider_id = a.provider_id
           and (p.starts_at at time zone 'Africa/Cairo')::date = (a.starts_at at time zone 'Africa/Cairo')::date
        returning p.id)
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        select a.workspace_id, me, 'later_booking_merged', m.id, jsonb_build_object('into_appointment', a.id, 'visit_id', new.id) from merged m;
    end if;
  exception when others then
    raise warning 'visit_opened_extras skipped: %', sqlerrm;
  end;
  return new;
end $$;
revoke all on function clinic_reception.visit_opened_extras() from public, anon, authenticated;
-- deferred to the end of the arrival's transaction: the booked service is on the visit first, the extras after it
create constraint trigger trg_visit_opened_extras after insert on clinic_reception.visits deferrable initially deferred
  for each row execute function clinic_reception.visit_opened_extras();

create function public.clinic_reception_appointment_extra_lines(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; a clinic_reception.appointments%rowtype; it jsonb; sv clinic_reception.services%rowtype; v uuid; n integer := 0;
  ids uuid[]; d date; out jsonb;
begin
  if p_action = 'add' then
    me := clinic_reception.access(p_workspace, 'book');
    select * into a from clinic_reception.appointments where id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'الحجز مش موجود'; end if;
    if a.status not in ('booked', 'arrived') then raise exception 'الحجز ده مش مفتوح — ضيف الخدمات على حجز محجوز أو المريض وصل'; end if;
    if jsonb_typeof(p_payload->'items') <> 'array' or jsonb_array_length(p_payload->'items') = 0 then raise exception 'اختار خدمة واحدة على الأقل'; end if;
    if jsonb_array_length(p_payload->'items') > 30 then raise exception 'أكتر من 30 خدمة في مرة واحدة'; end if;
    for it in select * from jsonb_array_elements(p_payload->'items') loop
      select * into sv from clinic_reception.services where id = nullif(it->>'service_id', '')::uuid and workspace_id = p_workspace and active;
      if not found then raise exception 'خدمة مش موجودة أو مش متاحة'; end if;
      insert into clinic_reception.appointment_extra_lines(workspace_id, appointment_id, service_id, provider_id, quantity, created_by)
        values (p_workspace, a.id, sv.id, coalesce(nullif(it->>'provider_id', '')::uuid, a.provider_id),
                coalesce(nullif(it->>'quantity', '')::numeric, 1), me);
      n := n + 1;
    end loop;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'appointment_extra_lines', a.id, jsonb_build_object('count', n, 'items', p_payload->'items'));
    -- already arrived → straight onto the open visit
    select id into v from clinic_reception.visits where appointment_id = a.id and status = 'open';
    if v is not null then perform clinic_reception.appointment_extra_lines_apply(a.id, v); end if;
    return public.clinic_reception_appointment_extra_lines(p_workspace, 'list', jsonb_build_object('appointment_ids', jsonb_build_array(a.id)));
  elsif p_action = 'list' then
    perform clinic_reception.access(p_workspace, 'view');
    if jsonb_typeof(p_payload->'appointment_ids') = 'array' then
      select coalesce(array_agg(x::uuid), '{}') into ids from jsonb_array_elements_text(p_payload->'appointment_ids') x;
    else
      d := coalesce(nullif(p_payload->>'day', '')::date, (now() at time zone 'Africa/Cairo')::date);
      select coalesce(array_agg(ap.id), '{}') into ids from clinic_reception.appointments ap
       where ap.workspace_id = p_workspace and (ap.starts_at at time zone 'Africa/Cairo')::date = d;
    end if;
    select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'appointment_id', e.appointment_id, 'service_id', e.service_id, 'name', s.name,
             'code', s.code, 'price', s.price, 'quantity', e.quantity, 'provider_id', e.provider_id, 'added', e.added_order_id is not null,
             'order_id', e.added_order_id, 'error', e.add_error) order by e.created_at, e.id), '[]'::jsonb)
      into out
      from clinic_reception.appointment_extra_lines e join clinic_reception.services s on s.id = e.service_id
     where e.workspace_id = p_workspace and e.appointment_id = any(ids);
    return jsonb_build_object('rows', out);
  elsif p_action = 'remove' then
    me := clinic_reception.access(p_workspace, 'book');
    delete from clinic_reception.appointment_extra_lines where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace and added_order_id is null
      returning appointment_id into v;
    if v is null then raise exception 'الخدمة دي اتضافت على الزيارة بالفعل أو مش موجودة — شيلها من الزيارة نفسها'; end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'appointment_extra_removed', v, jsonb_build_object('id', p_payload->>'id'));
    return jsonb_build_object('ok', true);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_appointment_extra_lines(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_appointment_extra_lines(uuid, text, jsonb) to authenticated;

commit;
