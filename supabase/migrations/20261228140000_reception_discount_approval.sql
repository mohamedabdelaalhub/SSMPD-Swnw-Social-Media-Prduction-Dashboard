-- Reception discount from the booking screen, 31–50 % with one approval (owner 2026-12-29).
-- Owner's rule: up to 30 % the reception alone; above 30 % up to 50 % needs ONE of: the reception employee's direct manager, a super admin,
-- the financial manager — whoever is at work. Above 50 %: as today (super admin only, from the open visit).
-- Today: «خصم خاص» in a booking stops at clinic_reception.booking_discount_max() (30); above it only «خصم استثنائي» on an OPEN VISIT
-- (clinic_reception.line_reliefs, 20261214170000), approved by GM / FM / super admin. This file lets the SAME request start from the booking:
--   1. line_reliefs may wait on a booking: order_id becomes nullable, + appointment_id + service_id. One live request per booking.
--   2. clinic_reception.set_booking_discount: «خصم خاص» above the ceiling and up to line_relief_limits().manager_max (50) → the booking is saved with
--      NO discount and a pending request is filed in the same transaction (reason 5+ characters). Every other kind and any percent ≤ 30: unchanged.
--   3. arrival (trigger booking_relief_on_order): the request moves onto the visit's line. Approved → applied through the existing line_relief_apply;
--      still pending → an ordinary exceptional request of an open visit. The price is the line's own price that day.
--   4. a change that makes the request meaningless (booking cancelled / no-show, another service, a payer, a package) closes it by itself with the
--      reason, and the asker is told. Another discount on the same booking is refused while the request is live (one discount per visit).
--   5. who decides: clinic_reception.line_relief_can_approve(percent, requester) = today's answer OR (≤ 50 % AND the caller is the requester's direct
--      manager in HR: clinic_people.people.manager_id through clinic_people.direct_manager_admin). No person and no role is written here. Never the asker.
--   6. the approver's inbox row carries the price before and after; the direct manager gets these rows too; the asker is told by the existing
--      decision notice; «راجع قبل ما تحصّل» shows a pending exceptional discount like any other pending discount.
-- Unchanged: family card, staff, union, Vezeeta, offers, the doctor waiver, the > 50 % band, what the doctor is paid on, every posted figure.
-- Patched in place, exact anchors counted, old text saved in clinic_reception.booking_relief_saved_defs: clinic_reception_line_relief,
-- clinic_reception_collect_review (public or its ro_inner body), clinic_reception.request_decision_notify.
-- Wrapped by rename: clinic_reception.set_booking_discount, public.clinic_review_inbox.
-- Rollback: supabase/rollbacks/20261228140000_reception_discount_approval.rollback.sql — live dry-run: tests/reception-discount-approval-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.booking_relief_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.line_relief_can_approve(numeric)') is null or to_regprocedure('clinic_reception.line_relief_apply(uuid)') is null
     or to_regprocedure('clinic_reception.line_relief_block(uuid)') is null or to_regprocedure('clinic_reception.set_booking_discount(uuid,uuid,jsonb,uuid)') is null
     or to_regprocedure('clinic_reception.unit_after_discount(uuid,numeric,numeric)') is null or to_regprocedure('clinic_reception.request_decision_notify()') is null
     or to_regprocedure('clinic_people.direct_manager_admin(uuid)') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('clinic_reception.service_is_offer(uuid)') is null then
    raise exception 'المتطلبات ناقصة: الخصم الاستثنائي / خصم الحجز / إشعار القرار / المدير المباشر / صندوق المراجعة'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.booking_relief_saved_defs(name text primary key, def text not null);
alter table clinic_reception.booking_relief_saved_defs enable row level security;
revoke all on clinic_reception.booking_relief_saved_defs from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 1. a request may wait on a booking
alter table clinic_reception.line_reliefs alter column order_id drop not null;
alter table clinic_reception.line_reliefs add column if not exists appointment_id uuid references clinic_reception.appointments(id),
  add column if not exists service_id uuid references clinic_reception.services(id);
alter table clinic_reception.line_reliefs add constraint line_reliefs_target_check
  check (order_id is not null or (kind = 'discount' and appointment_id is not null and service_id is not null));
create unique index line_reliefs_one_live_booking on clinic_reception.line_reliefs(appointment_id) where appointment_id is not null and status in ('pending', 'approved');

-- ------------------------------------------------------------------------------------------------ 2. who decides (the ONE check)
create function clinic_reception.line_relief_can_approve(p_percent numeric, p_requester uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and public.my_admin_id() is distinct from p_requester
     and (clinic_reception.line_relief_can_approve(p_percent)
          or (p_percent <= (clinic_reception.line_relief_limits()->>'manager_max')::numeric
              and exists (select 1 from clinic_people.people p where p.admin_id = p_requester and p.status <> 'ended'
                             and clinic_people.direct_manager_admin(p.id) = public.my_admin_id()))) $$;
revoke all on function clinic_reception.line_relief_can_approve(numeric, uuid) from public, anon, authenticated;

-- why a booking cannot take an exceptional discount (null = it can)
create function clinic_reception.booking_relief_block(p_appointment uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare a jsonb; s record;
begin
  select to_jsonb(x) into a from clinic_reception.appointments x where x.id = p_appointment;
  if a is null then return 'الحجز غير موجود'; end if;
  if a->>'status' <> 'booked' then return 'الحجز لم يعد في انتظار وصول المريض'; end if;
  if a->>'package_id' is not null then return 'حجز الباقة بسعره المتعاقد عليه ولا يقبل خصمًا'; end if;
  if coalesce(a->>'payer_kind', 'cash') <> 'cash' then return 'الخصم الاستثنائي للحجز النقدي فقط، ولا يُجمع مع جهة أو تأمين'; end if;
  if a->>'discount_kind' is not null then return 'على الحجز خصم مسجل بالفعل. يُسمح بخصم واحد فقط لكل زيارة'; end if;
  select id, price into s from clinic_reception.services where id = (a->>'service_id')::uuid;
  if not found or coalesce(s.price, 0) <= 0 then return 'الخدمة ليس لها سعر محدد'; end if;
  if clinic_reception.service_is_offer(s.id) then return 'سعر الخدمة عرض، ولا يُجمع معه خصم آخر'; end if;
  return null;
end $$;
revoke all on function clinic_reception.booking_relief_block(uuid) from public, anon, authenticated;

-- the price before and after of one request (a booking: today's service price × the booked quantity; a visit line: its own price), rounded the way a line is
create function clinic_reception.line_relief_prices(r clinic_reception.line_reliefs) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('price_before', round(x.price * x.quantity, 2),
      'price_after', round(x.quantity * clinic_reception.unit_after_discount(x.service_id, x.price, least(100, r.percent + x.waived)), 2))
    from (select o.service_id, o.price, o.quantity::numeric quantity,
                 coalesce((select sum(w.percent) from clinic_reception.line_reliefs w where w.order_id = o.id and w.id <> r.id and w.status = 'approved'), 0) waived
            from clinic_reception.orders o where o.id = r.order_id
          union all
          select a.service_id, s.price, coalesce((to_jsonb(a)->>'quantity')::numeric, 1), 0
            from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id where r.order_id is null and a.id = r.appointment_id) x $$;
revoke all on function clinic_reception.line_relief_prices(clinic_reception.line_reliefs) from public, anon, authenticated;

create function clinic_reception.booking_relief_json(r clinic_reception.line_reliefs, p_me uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.line_relief_json(r, p_me) || coalesce(clinic_reception.line_relief_prices(r), '{}'::jsonb)
      || jsonb_build_object('for_booking', r.order_id is null, 'appointment_id', r.appointment_id) $$;
revoke all on function clinic_reception.booking_relief_json(clinic_reception.line_reliefs, uuid) from public, anon, authenticated;

create function clinic_reception.booking_relief_audit(r clinic_reception.line_reliefs, p_actor uuid, p_what text) returns void
language sql security definer set search_path = pg_catalog, public as $$
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (r.workspace_id, coalesce(p_actor, r.created_by), 'line_relief_discount_' || p_what, r.id, to_jsonb(r) - 'token') $$;
revoke all on function clinic_reception.booking_relief_audit(clinic_reception.line_reliefs, uuid, text) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 3. the request (inside the booking's own transaction)
create function clinic_reception.booking_relief_request(p_workspace uuid, p_appointment uuid, p_percent numeric, p_reason text, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record; r clinic_reception.line_reliefs%rowtype; why text := btrim(coalesce(p_reason, '')); mx numeric := (clinic_reception.line_relief_limits()->>'manager_max')::numeric;
  pr numeric; blk text;
begin
  select a.id, a.service_id, coalesce((to_jsonb(a)->>'quantity')::numeric, 1) q into ap from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = p_workspace for update;
  if not found then raise exception 'الحجز غير موجود'; end if;
  if p_percent > mx then
    raise exception 'أقصى نسبة يمكن طلبها من الحجز % ٪. النسبة الأعلى تُطلب بعد وصول المريض من «خصم استثنائي» وتعتمدها الإدارة العليا', trim_scale(mx); end if;
  if length(why) < 5 then raise exception 'اكتب سبب الخصم (5 أحرف على الأقل)'; end if;
  if length(why) > 300 then raise exception 'السبب طويل. الحد الأقصى 300 حرف'; end if;
  select * into r from clinic_reception.line_reliefs x where x.appointment_id = ap.id and x.status in ('pending', 'approved');
  if found then
    -- one save of the booking may reach this function twice (discount, then payer): the same request is kept
    if r.created_by = p_me and r.percent = round(p_percent, 2) and r.reason = why then return; end if;
    raise exception 'على هذا الحجز طلب خصم قائم بنسبة % ٪. اسحب الطلب أولًا', trim_scale(r.percent);
  end if;
  blk := clinic_reception.booking_relief_block(ap.id);
  if blk is not null then raise exception '%', blk; end if;
  select s.price into pr from clinic_reception.services s where s.id = ap.service_id;
  insert into clinic_reception.line_reliefs(workspace_id, appointment_id, service_id, kind, percent, amount, gross, band, reason, created_by, token)
    values (p_workspace, ap.id, ap.service_id, 'discount', round(p_percent, 2), round(pr * ap.q * p_percent / 100, 2), round(pr * ap.q, 2), 'manager', why, p_me, gen_random_uuid())
    returning * into r;
  perform clinic_reception.booking_relief_audit(r, p_me, 'request');
end $$;
revoke all on function clinic_reception.booking_relief_request(uuid, uuid, numeric, text, uuid) from public, anon, authenticated;

alter function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) rename to set_booking_discount_before_approval;
revoke all on function clinic_reception.set_booking_discount_before_approval(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_booking_discount(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pct numeric;
begin
  if btrim(coalesce(p->>'discount_kind', '')) = 'special' then
    begin pct := nullif(btrim(coalesce(p->>'discount_percent', '')), '')::numeric; exception when others then pct := null; end;
    if pct > clinic_reception.booking_discount_max() then
      perform clinic_reception.booking_relief_request(p_workspace, p_appointment, pct, p->>'discount_reason', p_me);
      return;
    end if;
  end if;
  perform clinic_reception.set_booking_discount_before_approval(p_workspace, p_appointment, p, p_me);
end $$;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 4. decide / withdraw while the patient has not arrived
create function clinic_reception.booking_relief_decide(p_id uuid, p_action text, p jsonb, p_me uuid, p_can_book boolean) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r clinic_reception.line_reliefs%rowtype; ok boolean := coalesce((p->>'approve')::boolean, false); note text := nullif(left(btrim(coalesce(p->>'note', '')), 300), ''); blk text;
begin
  select * into r from clinic_reception.line_reliefs where id = p_id for update;
  if p_action = 'cancel' then
    if r.status not in ('pending', 'approved') then return clinic_reception.booking_relief_json(r, p_me); end if;
    -- a waiting request: its owner; an approved one that is not used yet: any booking employee, like removing any booking discount
    if r.created_by <> p_me and not (r.status = 'approved' and p_can_book) then raise exception 'يسحب الطلب من أرسله فقط' using errcode = '42501'; end if;
    update clinic_reception.line_reliefs set status = 'cancelled', decided_at = now() where id = r.id returning * into r;
    perform clinic_reception.booking_relief_audit(r, p_me, 'cancelled');
    return clinic_reception.booking_relief_json(r, p_me);
  end if;
  if r.status <> 'pending' then return clinic_reception.booking_relief_json(r, p_me); end if;   -- the first decision counts
  if r.created_by = p_me then raise exception 'لا يمكنك اعتماد طلب أرسلته بنفسك'; end if;
  if not clinic_reception.line_relief_can_approve(r.percent, r.created_by) then
    raise exception 'الموافقة للمدير المباشر لمقدم الطلب أو المدير المالي أو المدير العام أو السوبر أدمن' using errcode = '42501'; end if;
  if ok then
    blk := clinic_reception.booking_relief_block(r.appointment_id);
    if blk is not null then raise exception '%', blk; end if;
    update clinic_reception.line_reliefs set status = 'approved', decided_by = p_me, decided_at = now(), decision_note = note where id = r.id returning * into r;
  else
    if length(coalesce(note, '')) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    update clinic_reception.line_reliefs set status = 'rejected', decided_by = p_me, decided_at = now(), decision_note = note where id = r.id returning * into r;
  end if;
  perform clinic_reception.booking_relief_audit(r, p_me, r.status);
  return clinic_reception.booking_relief_json(r, p_me);
end $$;
revoke all on function clinic_reception.booking_relief_decide(uuid, text, jsonb, uuid, boolean) from public, anon, authenticated;

-- the booking rows of «مستني قرار» (the visit rows stay in the RPC itself)
create function clinic_reception.booking_relief_pending(p_workspace uuid, p_me uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(clinic_reception.booking_relief_json(rr, p_me) || jsonb_build_object('patient', pt.name, 'file_no', pt.file_no, 'service', s.name,
           'visit_day', (a.starts_at at time zone 'Africa/Cairo')::date, 'as_doctor', false,
           'can_decide', clinic_reception.line_relief_can_approve(rr.percent, rr.created_by)) order by rr.created_at), '[]'::jsonb)
    from clinic_reception.line_reliefs rr join clinic_reception.appointments a on a.id = rr.appointment_id
    join clinic_reception.patients pt on pt.id = a.patient_id join clinic_reception.services s on s.id = a.service_id
   where rr.workspace_id = p_workspace and rr.order_id is null and rr.status = 'pending'
     and (rr.created_by = p_me or clinic_reception.line_relief_can_approve(rr.percent, rr.created_by)) $$;
revoke all on function clinic_reception.booking_relief_pending(uuid, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ 5. arrival, and changes to the booking
create function clinic_reception.booking_relief_close(p_id uuid, p_why text) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r clinic_reception.line_reliefs%rowtype;
begin
  update clinic_reception.line_reliefs set status = 'rejected', decided_by = null, decided_at = now(), decision_note = 'أُغلق الطلب تلقائيًا: ' || p_why
   where id = p_id and status in ('pending', 'approved') returning * into r;
  if found then perform clinic_reception.booking_relief_audit(r, public.my_admin_id(), 'closed'); end if;
end $$;
revoke all on function clinic_reception.booking_relief_close(uuid, text) from public, anon, authenticated;

-- runs after booking_discount_apply and before line_relief_term_on_order (triggers run by name)
create function clinic_reception.booking_relief_on_order() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r clinic_reception.line_reliefs%rowtype; blk text;
begin
  if new.entitlement_id is not null then return new; end if;
  select x.* into r from clinic_reception.line_reliefs x join clinic_reception.visits v on v.appointment_id = x.appointment_id and v.id = new.visit_id
   where x.kind = 'discount' and x.status in ('pending', 'approved')
     and (x.order_id is null or exists (select 1 from clinic_reception.orders o where o.id = x.order_id and o.status = 'cancelled'))
     and (select s.code from clinic_reception.services s where s.id = x.service_id) = (select s.code from clinic_reception.services s where s.id = new.service_id)
   for update of x;
  if not found then return new; end if;
  blk := clinic_reception.line_relief_block(new.id);
  if blk is not null then perform clinic_reception.booking_relief_close(r.id, blk); return new; end if;
  update clinic_reception.line_reliefs set order_id = o.id, gross = round(o.price * o.quantity, 2), amount = round(o.price * o.quantity * r.percent / 100, 2)
    from clinic_reception.orders o where o.id = new.id and line_reliefs.id = r.id;
  if r.status = 'approved' then perform clinic_reception.line_relief_apply(new.id); end if;
  return new;
end $$;
revoke all on function clinic_reception.booking_relief_on_order() from public, anon, authenticated;
create trigger booking_relief_on_order after insert on clinic_reception.orders for each row execute function clinic_reception.booking_relief_on_order();

create function clinic_reception.booking_relief_follow() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r record; why text;
begin
  for r in select x.id, x.percent, x.service_id from clinic_reception.line_reliefs x where x.appointment_id = new.id and x.order_id is null and x.status in ('pending', 'approved') loop
    why := case when new.status in ('cancelled', 'no_show') then 'لم يعد الحجز قائمًا'
                when (select s.code from clinic_reception.services s where s.id = new.service_id) is distinct from (select s.code from clinic_reception.services s where s.id = r.service_id)
                  then 'تغيّرت الخدمة في الحجز، ويلزم طلب جديد'
                when to_jsonb(new)->>'package_id' is not null then 'أصبح الحجز ضمن باقة'
                when coalesce(to_jsonb(new)->>'payer_kind', 'cash') <> 'cash' then 'أصبح الحجز على جهة أو تأمين' end;
    if why is not null then perform clinic_reception.booking_relief_close(r.id, why);
    elsif new.discount_kind is not null and old.discount_kind is null then
      raise exception 'على هذا الحجز طلب خصم قائم بنسبة % ٪. اسحب الطلب أولًا ثم سجّل الخصم الآخر', trim_scale(r.percent);
    end if;
  end loop;
  return new;
end $$;
revoke all on function clinic_reception.booking_relief_follow() from public, anon, authenticated;
create trigger booking_relief_follow after update on clinic_reception.appointments for each row
  when (old.status is distinct from new.status or old.service_id is distinct from new.service_id or old.package_id is distinct from new.package_id
        or old.payer_kind is distinct from new.payer_kind or old.discount_kind is distinct from new.discount_kind)
  execute function clinic_reception.booking_relief_follow();

-- ------------------------------------------------------------------------------------------------ 6. patches in place
do $patch$
declare a record; fn regprocedure; d text; prev regprocedure; bare text;
begin
  for a in select * from (values
    (1, 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$  if p_action = 'visit_split' then$q$,
     $q$  if p_action = 'booking' then
    if not can_book and not money_all then raise exception 'مش متاح' using errcode = '42501'; end if;
    return jsonb_build_object('relief', (select clinic_reception.booking_relief_json(rr, me) || jsonb_build_object('can_withdraw',
        rr.order_id is null and (rr.status = 'pending' and rr.created_by = me or rr.status = 'approved' and can_book))
      from clinic_reception.line_reliefs rr where rr.workspace_id = p_workspace and rr.appointment_id = nullif(p->>'appointment_id', '')::uuid order by rr.created_at desc limit 1));
  end if;

  if p_action = 'visit_split' then$q$, 1),
    (2, 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$return jsonb_build_object('items', coalesce((select jsonb_agg($q$,
     $q$return jsonb_build_object('items', clinic_reception.booking_relief_pending(p_workspace, me) || coalesce((select jsonb_agg($q$, 1),
    (3, 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$clinic_reception.line_relief_can_approve(rr.percent)$q$, $q$clinic_reception.line_relief_can_approve(rr.percent, rr.created_by)$q$, 2),
    (4, 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$clinic_reception.line_relief_can_approve(r.percent)$q$, $q$clinic_reception.line_relief_can_approve(r.percent, r.created_by)$q$, 1),
    (5, 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$    if r.status <> 'pending' then return clinic_reception.line_relief_json(r, me); end if;$q$,
     $q$    if r.order_id is null then return clinic_reception.booking_relief_decide(r.id, p_action, p, me, can_book); end if;
    if r.status <> 'pending' then return clinic_reception.line_relief_json(r, me); end if;$q$, 1),
    (6, 'public.clinic_reception_line_relief(uuid,text,jsonb,uuid)', $q$else 'الموافقة للسوبر أدمن أو المدير العام أو المدير المالي' end$q$,
     $q$else 'الموافقة للسوبر أدمن أو المدير العام أو المدير المالي أو المدير المباشر لمقدم الطلب' end$q$, 1),
    (7, 'public.clinic_reception_collect_review(uuid,uuid)', $q$from clinic_reception.discount_requests d where d.order_id = o.id and d.status = 'pending' order by d.percent desc limit 1)$q$,
     $q$from (select q.order_id, q.percent, q.reason, q.created_by from clinic_reception.discount_requests q where q.order_id = o.id and q.status = 'pending'
                               union all select q.order_id, q.percent, q.reason, q.created_by from clinic_reception.line_reliefs q where q.order_id = o.id and q.kind = 'discount' and q.status = 'pending') d
                         where d.order_id = o.id order by d.percent desc limit 1)$q$, 1),
    (8, 'clinic_reception.request_decision_notify()', $q$    else
      return new;
    end if;
    if who is null or who = dec then return new; end if;$q$, $q$    elsif tbl = 'clinic_reception.line_reliefs' then
      if r->>'kind' <> 'discount' then return new; end if;
      who := nullif(r->>'created_by', '')::uuid;
      label := 'خصم استثنائي ' || coalesce(to_char((r->>'percent')::numeric, 'FM990.##'), '') || '%';
      v_appt := nullif(r->>'appointment_id', '')::uuid;
      if r->>'order_id' is not null then
        select o2.snapshot->>'name', o2.visit_id into subj, v_visit from clinic_reception.orders o2 where o2.id = (r->>'order_id')::uuid;
      else
        select s2.name || case when st = 'approved' then ' (يُطبَّق عند وصول المريض)' else '' end into subj from clinic_reception.services s2 where s2.id = nullif(r->>'service_id', '')::uuid;
      end if;
    else
      return new;
    end if;
    if who is null or who = dec then return new; end if;$q$, 1)) x(i, f, e, r, n) order by i loop
    bare := regexp_replace(a.f, '^public\.', '');
    fn := case when a.f like 'public.%' then coalesce(to_regprocedure('ro_inner.' || bare), to_regprocedure(a.f)) else to_regprocedure(a.f) end;
    if fn is null then raise exception 'الدالة % مش موجودة', a.f; end if;
    if fn is distinct from prev then
      insert into clinic_reception.booking_relief_saved_defs values (fn::text, pg_get_functiondef(fn)); prev := fn;
    end if;
    d := pg_get_functiondef(fn);
    if (length(d) - length(replace(d, a.e, ''))) / length(a.e) <> a.n then raise exception 'السطر المتوقع في % اتغيّر (رقم %, md5 %)', fn, a.i, md5(d); end if;
    execute replace(d, a.e, a.r);
  end loop;
end $patch$;
-- the asker is told: the existing decision notice, now also for this table
create trigger trg_request_decision_notify after update of status on clinic_reception.line_reliefs for each row execute function clinic_reception.request_decision_notify();

-- ------------------------------------------------------------------------------------------------ 7. the approver's inbox
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_desk_discount;
revoke all on function clinic_finance.review_inbox_before_desk_discount() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- reception_discount_approval wrapper: the exceptional-discount rows are read again here, with the bookings, the direct manager and the two prices
declare r jsonb := clinic_finance.review_inbox_before_desk_discount(); me uuid := public.my_admin_id(); sup boolean := false; x jsonb; keep jsonb; was int; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'line_relief', 'kind', 'discount', 'id', rr.id, 'workspace_id', rr.workspace_id,
             'amount', rr.amount, 'percent', rr.percent, 'gross', rr.gross, 'service', coalesce(oo.snapshot->>'name', sv.name), 'doctor', null,
             'file_no', pa.file_no, 'reason', rr.reason, 'at', rr.created_at, 'by', (select a.name from public.admins a where a.id = rr.created_by),
             'mine', rr.created_by = me, 'confirm_ref_required', false, 'for_booking', rr.order_id is null,
             'visit_day', case when rr.order_id is null then (ap.starts_at at time zone 'Africa/Cairo')::date end,
             'approve_blocked', case when rr.order_id is null then clinic_reception.booking_relief_block(rr.appointment_id) else clinic_finance.inbox3_relief_block(rr.order_id, false) end,
             'note_required', true, 'rpc', 'clinic_reception_line_relief', 'action', 'decide') || coalesce(clinic_reception.line_relief_prices(rr), '{}'::jsonb) order by rr.created_at), '[]'::jsonb),
           count(*) filter (where rr.created_by <> me)
      into x, n
      from clinic_reception.line_reliefs rr join clinic_reception.workspaces w on w.id = rr.workspace_id and w.mode = 'live'
      left join clinic_reception.orders oo on oo.id = rr.order_id left join clinic_reception.visits v on v.id = oo.visit_id
      left join clinic_reception.appointments ap on ap.id = coalesce(v.appointment_id, rr.appointment_id)
      left join clinic_reception.patients pa on pa.id = coalesce(v.patient_id, ap.patient_id)
      left join clinic_reception.services sv on sv.id = coalesce(oo.service_id, ap.service_id)
     where rr.status = 'pending' and rr.kind = 'discount'
       and (clinic_reception.line_relief_can_approve(rr.percent, rr.created_by) or (rr.created_by = me and clinic_reception.line_relief_can_approve(rr.percent)));
    select coalesce(jsonb_agg(e order by o) filter (where not d), '[]'::jsonb), count(*) filter (where d and not coalesce((e->>'mine')::boolean, false))
      into keep, was
      from (select e, o, e->>'source' = 'line_relief' and e->>'kind' = 'discount' d from jsonb_array_elements(coalesce(r->'requests', '[]'::jsonb)) with ordinality t(e, o)) y;
    r := jsonb_set(r, '{requests}', keep || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(greatest(0, coalesce((r#>>'{counts,requests}')::int, 0) - was + n)));
    r := jsonb_set(r, '{counts,total}', to_jsonb(greatest(0, coalesce((r#>>'{counts,total}')::int, 0) - was + n)));
  exception when others then raise warning 'reception_discount_approval inbox: %', sqlerrm;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

notify pgrst, 'reload schema';
commit;
