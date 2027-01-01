-- Live dry-run of 20261228140000_reception_discount_approval — ONE transaction ending in ROLLBACK (nothing kept).
-- Throwaway accounts (reception, a colleague, their direct manager, FM, GM, super admin), HR people, patient and bookings; the live Sono workspace, one active
-- provider and one priced service are only borrowed (read). No execution, no collection, no ledger line. The last SELECT is the result: every ok must be true.
begin;
set local statement_timeout = '120s';
set local lock_timeout = '5s';
create temp table _r(n int, ok boolean, what text) on commit drop;
create temp table _c(k text primary key, v uuid) on commit drop;
create temp table _was(k text primary key, v text) on commit drop;
create function pg_temp.v(p text) returns uuid language sql as $f$ select _c.v from _c where _c.k = p $f$;
create function pg_temp.be(p text) returns void language sql as $f$
  select set_config('request.jwt.claims', jsonb_build_object('sub', pg_temp.v(p || '_u'), 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', pg_temp.v(p || '_u')::text, true),
         set_config('test.admin', pg_temp.v(p)::text, true), set_config('ssmpd.ro', '', true) $f$;
-- one call as the browser makes it; {"error": …} when it is refused
create function pg_temp.call(who text, q text) returns jsonb language plpgsql as $f$ declare r jsonb; begin
  perform pg_temp.be(who); perform set_config('role', 'authenticated', true); execute q into r; perform set_config('role', 'postgres', true); return coalesce(r, '{}');
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
create function pg_temp.lr(who text, a text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.call(who, format('select public.clinic_reception_line_relief(%L::uuid, %L, %L::jsonb, gen_random_uuid())', pg_temp.v('ws'), a, p::text)) $f$;
create function pg_temp.disc(who text, ap uuid, pct numeric, kind text default 'special') returns jsonb language sql as $f$
  select pg_temp.call(who, format('select public.clinic_reception_command(%L::uuid, ''booking_discount'', %L::jsonb, gen_random_uuid())', pg_temp.v('ws'),
    jsonb_build_object('id', ap, 'discount_kind', kind, 'discount_percent', pct::text, 'discount_reason', 'تجربة تُلغى')::text)) $f$;
create function pg_temp.book(k text) returns uuid language plpgsql as $f$ declare a uuid; begin
  insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
    values (pg_temp.v('ws'), pg_temp.v('pt'), pg_temp.v('prov'), pg_temp.v('svc'), date_trunc('day', now()) + interval '400 days' + (select count(*) from _c) * interval '20 minutes',
            date_trunc('day', now()) + interval '400 days' + (select count(*) from _c) * interval '20 minutes' + interval '10 minutes', 'booked', pg_temp.v('r')) returning id into a;
  insert into _c values (k, a); return a; end $f$;
create function pg_temp.arrive(ap uuid) returns uuid language plpgsql as $f$ declare vi uuid; o uuid; begin
  update clinic_reception.appointments set status = 'arrived' where id = ap;
  insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (pg_temp.v('ws'), ap, pg_temp.v('pt'), 'open', pg_temp.v('r'), now()) returning id into vi;
  insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
    select pg_temp.v('ws'), vi, s.id, pg_temp.v('prov'), s.price, jsonb_build_object('code', s.code, 'name', s.name, 'department', s.department, 'bom', '[]'::jsonb), 'ordered', pg_temp.v('r')
      from clinic_reception.services s where s.id = pg_temp.v('svc') returning id into o;
  return o; end $f$;
create function pg_temp.defs() returns text language sql as $f$
  select md5(string_agg(pg_get_functiondef(p.oid) || coalesce((select string_agg(x::text, ',' order by x::text) from unnest(p.proacl) x), ''), '' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'clinic_reception', 'clinic_finance', 'clinic_people', 'ro_inner') and p.prokind = 'f' $f$;
do $pre$
declare w uuid; k text; u uuid; a uuid; h uuid; g jsonb;
begin
  insert into _was values ('defs', pg_temp.defs()), ('rows', (select md5(coalesce(string_agg((to_jsonb(x) - 'appointment_id' - 'service_id')::text, '|' order by x.id), '')) from clinic_reception.line_reliefs x)),
    ('orders', (select count(*) || ':' || coalesce(sum(discount), 0) from clinic_reception.orders where discount > 0));
  select id into w from clinic_reception.workspaces x where x.mode = 'live' order by (to_jsonb(x)->>'branch_id') is not distinct from public.default_branch_id()::text desc, x.id limit 1;
  insert into _c values ('ws', w);
  foreach k in array array['r:reception', 'c:reception', 'm:reception', 'f:financial_manager', 'g:general_manager', 's:super_admin'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'rda-dryrun-' || u || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'rda-dryrun-' || u || '@invalid.test', 'تجربة ' || split_part(k, ':', 1), split_part(k, ':', 2), true) returning id into a;
    insert into _c values (split_part(k, ':', 1), a), (split_part(k, ':', 1) || '_u', u);
    if split_part(k, ':', 1) in ('r', 'c') then insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, a, array['view', 'book']); end if;
  end loop;
  insert into clinic_people.people(admin_id, code, full_name, created_by) values (pg_temp.v('m'), 'RDA-M', 'مدير تجربة', pg_temp.v('s')) returning id into h;
  insert into clinic_people.people(admin_id, code, full_name, manager_id, created_by) values (pg_temp.v('r'), 'RDA-R', 'موظف تجربة', h, pg_temp.v('s'));
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (w, 'ZZ-RDA-' || left(gen_random_uuid()::text, 6), 'مريض تجربة يُلغى', '', pg_temp.v('r')) returning id into a;
  insert into _c values ('pt', a);
  insert into _c select 'svc', s.id from clinic_reception.services s where s.workspace_id = w and s.active and s.price >= 100 and not coalesce((to_jsonb(s)->>'placeholder')::boolean, false)
     and not clinic_reception.service_is_offer(s.id) order by s.price, s.code limit 1;
  insert into _c select 'prov', p.id from clinic_reception.providers p where p.workspace_id = w and p.active order by p.name limit 1;
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $s$ begin return; end $s$';   -- these accounts have no shift
    update _was set v = pg_temp.defs() where _was.k = 'defs';
  end if;
  insert into _r values (0, (select count(*) = 3 from _c where _c.k in ('svc', 'prov', 'pt') and _c.v is not null) and w is not null, 'fixture');
end $pre$;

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

do $t$
declare j jsonb; a uuid; o uuid; id1 uuid; pr numeric := (select price from clinic_reception.services where id = pg_temp.v('svc')); n int;
begin
  a := pg_temp.book('b1'); j := pg_temp.disc('r', a, 30);
  insert into _r select 1, not (j ? 'error') and x.discount_kind = 'special' and x.discount_percent = 30 and not exists (select 1 from clinic_reception.line_reliefs where appointment_id = a), '30% alone, no request ' || coalesce(j->>'error', '') from clinic_reception.appointments x where x.id = a;
  a := pg_temp.book('b2'); j := pg_temp.disc('r', a, 40);
  select id into id1 from clinic_reception.line_reliefs where appointment_id = a and status = 'pending';
  insert into _r select 2, not (j ? 'error') and x.discount_kind is null and id1 is not null, '40%: booking without a discount + a pending request ' || coalesce(j->>'error', '') from clinic_reception.appointments x where x.id = a;
  insert into _r values (3, pg_temp.disc('r', a, 0, 'family')->>'error' like '%اسحب الطلب%', 'another discount refused while the request is live');
  j := pg_temp.disc('r', pg_temp.book('b3'), 51); insert into _r values (4, j->>'error' like '%أقصى نسبة%', '51% refused from the booking');
  insert into _r values (5, pg_temp.lr('r', 'decide', jsonb_build_object('id', id1, 'approve', true))->>'error' like '%بنفسك%', 'never the asker');
  insert into _r values (6, pg_temp.lr('c', 'decide', jsonb_build_object('id', id1, 'approve', true))->>'error' like '%للمدير المباشر%', 'a colleague cannot');
  insert into _r select 7, bool_and(e is not null and (e->>'price_before')::numeric = round(pr, 2) and (e->>'price_after')::numeric < pr and e->>'approve_blocked' is null and not (e->>'mine')::boolean),
    'the inbox of the direct manager, FM, GM, super admin: ' || string_agg(who || case when e is null then ' missing' else ' ok' end, ', ')
    from unnest(array['m', 'f', 'g', 's']) who left join lateral (select e from jsonb_array_elements(pg_temp.call(who, 'select public.clinic_review_inbox()')->'requests') e where e->>'id' = id1::text) z on true;
  insert into _r select 8, not exists (select 1 from jsonb_array_elements(coalesce(pg_temp.call('c', 'select public.clinic_review_inbox()')->'requests', '[]')) e where e->>'id' = id1::text), 'not in a colleague''s inbox';
  j := pg_temp.lr('m', 'decide', jsonb_build_object('id', id1, 'approve', true)); insert into _r values (9, j->>'status' = 'approved', 'the direct manager approves ' || coalesce(j->>'error', ''));
  j := pg_temp.lr('f', 'decide', jsonb_build_object('id', id1, 'approve', false, 'note', 'متأخر')); insert into _r values (10, j->>'status' = 'approved', 'the first decision counts');
  insert into _r select 11, count(*) = 1, 'the asker is told' from public.request_decision_notices where source_id = id1 and recipient_admin_id = pg_temp.v('r') and decision = 'approved';
  o := pg_temp.arrive(a);
  insert into _r select 12, coalesce((to_jsonb(x)->>'discount_granted')::numeric, x.discount) = 40 and r.order_id = o, 'arrival: 40% on the line' from clinic_reception.orders x, clinic_reception.line_reliefs r where x.id = o and r.id = id1;
  a := pg_temp.book('b4'); perform pg_temp.disc('r', a, 35); o := pg_temp.arrive(a);
  select id into id1 from clinic_reception.line_reliefs where appointment_id = a and order_id = o and status = 'pending';
  insert into _r select 13, x.discount = 0 and id1 is not null, 'pending at arrival: full price' from clinic_reception.orders x where x.id = o;
  j := pg_temp.lr('m', 'decide', jsonb_build_object('id', id1, 'approve', true));
  insert into _r select 14, coalesce((to_jsonb(x)->>'discount_granted')::numeric, x.discount) = 35, 'approved on the open visit ' || coalesce(j->>'error', '') from clinic_reception.orders x where x.id = o;
  a := pg_temp.book('b5'); perform pg_temp.disc('r', a, 50); update clinic_reception.appointments set status = 'cancelled' where id = a;
  insert into _r select 15, status = 'rejected' and decision_note like '%لم يعد الحجز قائمًا%', 'a cancelled booking closes it' from clinic_reception.line_reliefs where appointment_id = a;
  insert into _r select 16, not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute') and not has_table_privilege('authenticated', 'clinic_reception.booking_relief_saved_defs', 'select'), 'privileges';
  insert into _r select 17, (select v from _was where k = 'orders') = (select count(*) || ':' || coalesce(sum(discount), 0) from clinic_reception.orders x where x.discount > 0 and x.created_by <> pg_temp.v('r')), 'no real line moved';
end $t$;

-- >>> rollback >>>
drop trigger trg_request_decision_notify on clinic_reception.line_reliefs;
drop trigger booking_relief_follow on clinic_reception.appointments;
drop trigger booking_relief_on_order on clinic_reception.orders;
update clinic_reception.line_reliefs set status = 'cancelled', decided_at = now(), decision_note = 'أُوقف طلب الخصم من الحجز'
 where order_id is null and status in ('pending', 'approved');
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_desk_discount() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ declare r record; begin
  for r in select * from clinic_reception.booking_relief_saved_defs loop execute r.def; end loop;
end $$;
drop function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_booking_discount_before_approval(uuid, uuid, jsonb, uuid) rename to set_booking_discount;
drop function clinic_reception.booking_relief_follow();
drop function clinic_reception.booking_relief_on_order();
drop function clinic_reception.booking_relief_close(uuid, text);
drop function clinic_reception.booking_relief_pending(uuid, uuid);
drop function clinic_reception.booking_relief_decide(uuid, text, jsonb, uuid, boolean);
drop function clinic_reception.booking_relief_request(uuid, uuid, numeric, text, uuid);
drop function clinic_reception.booking_relief_audit(clinic_reception.line_reliefs, uuid, text);
drop function clinic_reception.booking_relief_json(clinic_reception.line_reliefs, uuid);
drop function clinic_reception.line_relief_prices(clinic_reception.line_reliefs);
drop function clinic_reception.booking_relief_block(uuid);
drop function clinic_reception.line_relief_can_approve(numeric, uuid);
drop index clinic_reception.line_reliefs_one_live_booking;
alter table clinic_reception.line_reliefs drop constraint line_reliefs_target_check;
do $$ begin
  if not exists (select 1 from clinic_reception.line_reliefs where order_id is null) then
    alter table clinic_reception.line_reliefs alter column order_id set not null, drop column appointment_id, drop column service_id;
  end if;
end $$;
drop table clinic_reception.booking_relief_saved_defs;
-- <<< rollback <<<
insert into _r select 18, pg_temp.defs() = v, 'exact rollback of every function and grant' from _was where k = 'defs';
insert into _r select 19, (select md5(coalesce(string_agg((to_jsonb(x) - 'appointment_id' - 'service_id')::text, '|' order by x.id), '')) from clinic_reception.line_reliefs x where x.created_by <> pg_temp.v('r')) = v, 'the older requests are untouched' from _was where k = 'rows';
select n, ok, what from _r order by ok, n;
rollback;
