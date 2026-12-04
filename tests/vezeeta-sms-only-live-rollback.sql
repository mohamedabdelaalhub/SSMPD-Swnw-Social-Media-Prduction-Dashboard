-- Live rollback test for 20261203100000_vezeeta_sms_only.sql («فيزيتا شامل» = رسالة فيزيتا بس — no card on any path).
-- Run the WHOLE file as postgres. ONE transaction, ends with ROLLBACK — nothing is kept. Acts as Mazen (reception, auth sub
-- f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb, mapped through public.admins.user_id) in the LIVE workspace dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3.
-- Fixture: 3 real live patients without a booking today; inside the txn their phones (archive public.patients AND the reception file)
-- are set to test numbers. A provider with a doctor_key + a priced non-offer service (temp availability block if nobody is on shift;
-- the unrelated cash-shift guard stubbed if Mazen has no open shift). Output: one table (step, expected, actual, ok) — no names or phones.
do $$ begin
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms(uuid,uuid,jsonb,uuid)') is null then
    raise exception '20261126190000 (رسالة فيزيتا) is not applied — apply it first'; end if;
  if to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is not null then
    raise exception '20261203100000 already applied — this dry-run is for before the apply'; end if;
end $$;

begin;
create temp table vzs_live(n serial, step text, expected text, actual text, ok boolean);
create temp table vzs_fx(w uuid, me uuid, sub uuid, prov uuid, svc uuid, p1 uuid, p2 uuid, p3 uuid);

-- >>> MIGRATION BODY: supabase/migrations/20261203100000_vezeeta_sms_only.sql (between its begin; / commit;) >>>

alter table clinic_reception.appointments drop constraint appointments_discount_complete;
alter table clinic_reception.appointments add constraint appointments_discount_complete check (
  discount_kind is null
  or (discount_kind = 'syndicate' and discount_percent is not null and discount_org_type is not null
      and length(btrim(coalesce(discount_org_name, ''))) >= 2 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and length(coalesce(discount_card_path, '')) > 3)
  or (discount_kind = 'special' and discount_percent is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'vezeeta' and discount_percent = 40
      and (length(btrim(coalesce(discount_proof_text, ''))) >= 20
           or (length(btrim(coalesce(discount_card_no, ''))) >= 2 and discount_card_expiry is not null
               and length(coalesce(discount_card_path, '')) > 3)))
  or (discount_kind = 'family' and discount_percent between 10 and 50)
  or (discount_kind = 'staff' and discount_percent is not null and discount_staff_id is not null and length(btrim(coalesce(discount_reason, ''))) >= 3));

-- booking side: book / walk-in / reschedule / «خصم على الحجز»
alter function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) rename to set_booking_discount_before_vezeeta_sms_only;
revoke all on function clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.set_booking_discount(p_workspace uuid, p_appointment uuid, p jsonb, p_me uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
declare ap record;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'vezeeta'
     or nullif(btrim(coalesce(p->>'discount_proof_text', '')), '') is not null
     or length(btrim(coalesce(p->>'discount_card_no', ''))) >= 2 then
    perform clinic_reception.set_booking_discount_before_vezeeta_sms_only(p_workspace, p_appointment, p, p_me);
    return;
  end if;
  -- «فيزيتا شامل» with neither the message nor a card
  select a.status, a.discount_kind into ap from clinic_reception.appointments a where a.id = p_appointment and a.workspace_id = p_workspace;
  if not found then raise exception 'الحجز مش موجود'; end if;
  if ap.discount_kind = 'vezeeta' then
    if ap.status <> 'booked' then raise exception 'الخصم بيتعدّل قبل وصول المريض بس'; end if;
    return;   -- editing the booking keeps its saved «فيزيتا شامل» proof (message or an old card) as it is
  end if;
  raise exception 'الصق رسالة فيزيتا (SMS) — «فيزيتا شامل» مالوش كارت، الإثبات هو الرسالة';
end $$;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

-- visit side: «خصم على الزيارة» (after arrival, before execution / collection)
alter function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) rename to order_discount_before_vezeeta_sms_only;
revoke all on function clinic_reception.order_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.order_discount(p_workspace uuid, p_order uuid, p jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare o record; t text; res jsonb; od record;
begin
  if nullif(btrim(coalesce(p->>'discount_kind', '')), '') is distinct from 'vezeeta'
     or length(btrim(coalesce(p->>'discount_card_no', ''))) >= 2 then
    return clinic_reception.order_discount_before_vezeeta_sms_only(p_workspace, p_order, p, p_me);
  end if;
  if nullif(btrim(coalesce(p->>'discount_proof_text', '')), '') is null then
    raise exception 'الصق رسالة فيزيتا (SMS) — «فيزيتا شامل» مالوش كارت، الإثبات هو الرسالة'; end if;
  select ord.id, v.patient_id, v.appointment_id into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
   where ord.id = p_order and ord.workspace_id = p_workspace;
  if not found then raise exception 'الخدمة مش موجودة'; end if;
  t := clinic_reception.vezeeta_sms_ok(p->>'discount_proof_text', o.patient_id);
  -- the existing path (one discount per visit, ordered only, no package / offer, shift guard via the command) as a 30% «خاص»,
  -- then relabelled «فيزيتا شامل» 40% — the same pattern as «خصم العاملين» (20261126170000)
  res := clinic_reception.order_discount_before_vezeeta_sms_only(p_workspace, p_order,
    (p - 'discount_proof_text' - 'discount_card_no' - 'discount_card_expiry' - 'discount_card_path')
      || jsonb_build_object('discount_kind', 'special', 'discount_reason', 'فيزيتا شامل — رسالة فيزيتا', 'discount_percent', '30'), p_me);
  if o.appointment_id is not null then
    update clinic_reception.appointments set discount_kind = 'vezeeta', discount_percent = 40, discount_reason = null,
        discount_org_type = null, discount_org_name = null, discount_card_no = 'رسالة فيزيتا', discount_card_expiry = date '9999-12-31',
        discount_card_path = null, discount_staff_id = null, discount_proof_text = t, discount_proof_by = p_me, discount_proof_at = now()
     where id = o.appointment_id;
  end if;
  update clinic_reception.discount_requests set reason = replace(reason, 'خصم الحجز: خصم خاص — فيزيتا شامل', 'خصم الحجز: فيزيتا شامل'), percent = 40
   where order_id = p_order and reason like 'خصم الحجز: خصم خاص — فيزيتا شامل — رسالة فيزيتا%';
  update clinic_reception.orders set discount = 40 where id = p_order and (res->>'status') = 'approved';
  select price, quantity into od from clinic_reception.orders where id = p_order;
  return res || jsonb_build_object('percent', 40, 'net', round(od.price * od.quantity * 0.6, 2));
end $$;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;

notify pgrst, 'reload schema';
-- <<< END MIGRATION BODY <<<
insert into vzs_live(step, expected, actual, ok) select '0 applied', 'wrappers in place, existing rows fit the new check',
  coalesce(to_regprocedure('clinic_reception.order_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)')::text, 'missing'),
  to_regprocedure('clinic_reception.order_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is not null;

do $$
declare sub uuid := 'f0891d2c-44b5-4dd8-80e0-8035f2e4b5eb'; me uuid; w uuid; prov uuid; svc uuid; p1 uuid; p2 uuid; p3 uuid; pids uuid[]; g jsonb;
  d date := (now() at time zone 'Africa/Cairo')::date;
begin
  select id into w from clinic_reception.workspaces where id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3' and mode = 'live';
  if w is null then select id into w from clinic_reception.workspaces where mode = 'live' order by created_at limit 1; end if;
  select id into me from public.admins where user_id = sub;
  if w is null or me is null then raise exception 'live workspace % / admin for sub % missing', w, sub; end if;
  perform clinic_reception.sync_catalog(w); perform clinic_reception.sync_catalog(w);
  select av.provider_id, s.id into prov, svc
    from clinic_reception.availability av join clinic_reception.providers pr2 on pr2.id = av.provider_id
    join clinic_reception.services s on s.workspace_id = w and s.department = pr2.department and s.active and s.price > 0
     and to_jsonb(s)->>'pricing_service_id' is not null and coalesce((to_jsonb(s)->>'is_home')::boolean, false) = false
     and not clinic_reception.service_is_offer(s.id)
     and not exists (select 1 from public.pricing_services ps where ps.active and ps.booking_enabled and btrim(ps.booking_code) = s.code
                       and ps.id <> (to_jsonb(s)->>'pricing_service_id')::uuid)
   where av.workspace_id = w and now() between av.starts_at and av.ends_at - interval '2 hours' and pr2.active and nullif(btrim(coalesce(pr2.doctor_key,'')),'') is not null
   order by s.price limit 1;
  if prov is null then
    select pr2.id, s.id into prov, svc from clinic_reception.providers pr2
      join clinic_reception.services s on s.workspace_id = w and s.department = pr2.department and s.active and s.price > 0
       and to_jsonb(s)->>'pricing_service_id' is not null and coalesce((to_jsonb(s)->>'is_home')::boolean, false) = false
       and not clinic_reception.service_is_offer(s.id)
       and not exists (select 1 from public.pricing_services ps where ps.active and ps.booking_enabled and btrim(ps.booking_code) = s.code
                         and ps.id <> (to_jsonb(s)->>'pricing_service_id')::uuid)
     where pr2.workspace_id = w and pr2.active and nullif(btrim(coalesce(pr2.doctor_key,'')),'') is not null
     order by s.price, pr2.name limit 1;
    insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at)
      values (w, prov, date_trunc('minute', now()) - interval '7 minutes', date_trunc('minute', now()) + interval '3 hours');
    insert into vzs_live(step, expected, actual, ok) values ('0a provider on shift', 'working now or a temp block', 'temp availability block (rolled back)', true);
  end if;
  select array_agg(id order by created_at desc) into pids from (select p.id, p.created_at from clinic_reception.patients p where p.workspace_id = w and p.patient_id is not null
     and not exists (select 1 from clinic_reception.appointments x where x.patient_id = p.id and (x.starts_at at time zone 'Africa/Cairo')::date = d)
   order by p.created_at desc limit 3) z;
  p1 := pids[1]; p2 := pids[2]; p3 := pids[3];
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', sub::text, true);
  update clinic_reception.patients set phone = '01999000911' where id = p1;
  update public.patients set phone = '01999000911' where id = (select patient_id from clinic_reception.patients where id = p1);
  update clinic_reception.patients set phone = '01999000912' where id = p2;
  update public.patients set phone = '01999000912' where id = (select patient_id from clinic_reception.patients where id = p2);
  update clinic_reception.patients set phone = '01999000913' where id = p3;
  update public.patients set phone = '01999000913' where id = (select patient_id from clinic_reception.patients where id = p3);
  insert into vzs_fx values (w, me, sub, prov, svc, p1, p2, p3);
  insert into vzs_live(step, expected, actual, ok) values ('fixture', '3 patients + provider/service', 'ok', p3 is not null and svc is not null);
  if to_regprocedure('clinic_reception.shift_guard_check(uuid)') is not null then
    begin g := clinic_reception.shift_guard_state();
      if coalesce((g->>'locked')::boolean, false) then
        execute 'create or replace function clinic_reception.shift_guard_check(p_workspace uuid) returns void language plpgsql as $f$ begin return; end $f$';
        insert into vzs_live(step, expected, actual, ok) values ('shift guard (unrelated)', 'open shift, or stubbed in this txn', 'stubbed (Mazen had no open shift)', true);
      end if;
    exception when others then insert into vzs_live(step, expected, actual, ok) values ('shift guard (unrelated)', 'state readable', sqlerrm, true); end;
  end if;
end $$;

do $$ declare f vzs_fx; r jsonb; err text; ap record; o record; id1 uuid; id2 uuid; id3 uuid; oid uuid;
  dd text := to_char((now() at time zone 'Africa/Cairo')::date, 'DD/MM');
  sms1 text := 'Dear Doctor Test Doctor, You received a new Shamel booking Test One - 01999000911 Today ' || dd || ' - Hadayek El-Ahram';
  sms2 text := 'Dear Doctor Test Doctor, You received a new Shamel booking Test Two - 01999000912 Today ' || dd || ' - Hadayek El-Ahram';
  sms3 text := 'Dear Doctor Test Doctor, You received a new Shamel booking Test Three - 01999000913 Today ' || dd || ' - Hadayek El-Ahram';
begin select * into f from vzs_fx;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', f.sub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', f.sub::text, true);
  -- 1) «فيزيتا شامل» with neither the SMS nor a card on a new walk-in → the new message (not «رقم كارت فيزيتا شامل إجباري»)
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p1, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true,
      'source', 'vezeeta', 'discount_kind', 'vezeeta', 'discount_percent', '40'), gen_random_uuid()); execute 'reset role'; err := 'accepted';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into vzs_live(step, expected, actual, ok) values ('1 walk-in vezeeta, no SMS', 'refused «الصق رسالة فيزيتا (SMS)»', err, err like '%الصق رسالة فيزيتا (SMS)%');
  -- 2) walk-in with the SMS only → saved
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p1, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true,
      'source', 'vezeeta', 'discount_kind', 'vezeeta', 'discount_percent', '40', 'discount_proof_text', sms1), gen_random_uuid()); execute 'reset role'; err := 'ok'; id1 := (r->>'id')::uuid;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select * into ap from clinic_reception.appointments where id = id1;
  insert into vzs_live(step, expected, actual, ok) values ('2 Mazen walk-in «فيزيتا شامل» with the SMS', 'saved · vezeeta 40 · proof by Mazen · no card photo',
    err || ' · ' || coalesce(ap.discount_kind, '-') || ' ' || coalesce(ap.discount_percent::text, '-') || ' · proof by Mazen ' || coalesce((ap.discount_proof_by = f.me)::text, '-') || ' · photo ' || coalesce(ap.discount_card_path, 'none'),
    err = 'ok' and ap.discount_kind = 'vezeeta' and ap.discount_percent = 40 and ap.discount_proof_text = sms1 and ap.discount_proof_by = f.me and ap.discount_card_path is null);
  -- 3) an OLD card row: «تعديل الحجز» / «خصم على الحجز» sends vezeeta without SMS / card → kept as it is
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p2, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true, 'source', 'vezeeta'), gen_random_uuid());
    execute 'reset role'; err := 'ok'; id2 := (r->>'id')::uuid;
  exception when others then execute 'reset role'; err := sqlerrm; end;
  update clinic_reception.appointments set discount_kind = 'vezeeta', discount_percent = 40, discount_card_no = 'VZ-TEST-1', discount_card_expiry = current_date + 365,
    discount_card_path = 'test/old-card.jpg' where id = id2;
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'booking_discount', jsonb_build_object('id', id2, 'discount_kind', 'vezeeta', 'discount_percent', '40'), gen_random_uuid()); execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select * into ap from clinic_reception.appointments where id = id2;
  insert into vzs_live(step, expected, actual, ok) values ('3 old card row edited without SMS', 'accepted · card kept', err || ' · ' || coalesce(ap.discount_card_no, '-') || ' · ' || coalesce(ap.discount_card_path, '-'),
    err = 'ok' and ap.discount_kind = 'vezeeta' and ap.discount_card_no = 'VZ-TEST-1' and ap.discount_card_path = 'test/old-card.jpg');
  -- 4) the same booking, SMS pasted → the message replaces the card
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'booking_discount', jsonb_build_object('id', id2, 'discount_kind', 'vezeeta', 'discount_percent', '40', 'discount_proof_text', sms2), gen_random_uuid()); execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select * into ap from clinic_reception.appointments where id = id2;
  insert into vzs_live(step, expected, actual, ok) values ('4 «خصم على الحجز» SMS on the old card row', 'proof = SMS · photo none', err || ' · proof ' || coalesce((ap.discount_proof_text = sms2)::text, '-') || ' · photo ' || coalesce(ap.discount_card_path, 'none'),
    err = 'ok' and ap.discount_proof_text = sms2 and ap.discount_card_path is null);
  -- 5) arrival of the SMS booking → 40% approved
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'arrive', jsonb_build_object('id', id1), gen_random_uuid()); execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select ord.discount, dr.status into o from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id
    left join clinic_reception.discount_requests dr on dr.order_id = ord.id where v.appointment_id = id1 order by ord.created_at limit 1;
  insert into vzs_live(step, expected, actual, ok) values ('5 Mazen «وصل» (SMS booking)', 'order 40% · approved', err || ' · ' || coalesce(o.discount::text, '-') || ' · ' || coalesce(o.status, '-'),
    err = 'ok' and o.discount = 40 and o.status = 'approved');
  -- 6) «خصم على الزيارة» (order_discount) on a visit without a discount: no SMS → refused; another phone → refused; own SMS → 40%
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(f.w, 'walk_in', jsonb_build_object('patient_id', f.p3, 'provider_id', f.prov, 'service_id', f.svc, 'same_day_ok', true, 'source', 'vezeeta'), gen_random_uuid());
    id3 := (r->>'id')::uuid;
    perform public.clinic_reception_command(f.w, 'arrive', jsonb_build_object('id', id3), gen_random_uuid()); execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select ord.id into oid from clinic_reception.orders ord join clinic_reception.visits v on v.id = ord.visit_id where v.appointment_id = id3 and ord.status = 'ordered' order by ord.created_at limit 1;
  insert into vzs_live(step, expected, actual, ok) values ('6a walk-in + arrive (no discount)', 'ordered service', err || ' · order ' || (oid is not null)::text, err = 'ok' and oid is not null);
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'order_discount', jsonb_build_object('order_id', oid, 'discount_kind', 'vezeeta'), gen_random_uuid()); execute 'reset role'; err := 'accepted';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into vzs_live(step, expected, actual, ok) values ('6b «خصم على الزيارة» vezeeta, no SMS', 'refused «الصق رسالة فيزيتا (SMS)»', err, err like '%الصق رسالة فيزيتا (SMS)%');
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'order_discount', jsonb_build_object('order_id', oid, 'discount_kind', 'vezeeta', 'discount_proof_text', sms1), gen_random_uuid()); execute 'reset role'; err := 'accepted';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  insert into vzs_live(step, expected, actual, ok) values ('6c «خصم على الزيارة» SMS of another phone', 'refused «رقم تليفون المريض»', err, err like '%رقم تليفون المريض مش هو اللي في رسالة فيزيتا%');
  begin execute 'set local role authenticated';
    r := public.clinic_reception_command(f.w, 'order_discount', jsonb_build_object('order_id', oid, 'discount_kind', 'vezeeta', 'discount_proof_text', sms3), gen_random_uuid()); execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select ord.discount, dr.status, dr.percent, dr.reason, a.discount_kind, a.discount_proof_by into o from clinic_reception.orders ord
    join clinic_reception.visits v on v.id = ord.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
    left join clinic_reception.discount_requests dr on dr.order_id = ord.id where ord.id = oid limit 1;
  insert into vzs_live(step, expected, actual, ok) values ('6d «خصم على الزيارة» own Shamel SMS', 'order 40 · approved · «فيزيتا شامل — رسالة فيزيتا» · booking vezeeta by Mazen',
    err || ' · ' || coalesce(o.discount::text, '-') || ' · ' || coalesce(o.status, '-') || ' · ' || coalesce(o.reason, '-') || ' · ' || coalesce(o.discount_kind, '-'),
    err = 'ok' and o.discount = 40 and o.status = 'approved' and o.percent = 40 and o.reason like 'خصم الحجز: فيزيتا شامل — رسالة فيزيتا%' and o.discount_kind = 'vezeeta' and o.discount_proof_by = f.me);
  -- 7) other kinds unchanged: «خاص» 10% on step 3's booking replaces «فيزيتا شامل» and drops the SMS proof
  begin execute 'set local role authenticated';
    perform public.clinic_reception_command(f.w, 'booking_discount', jsonb_build_object('id', id2, 'discount_kind', 'special', 'discount_percent', '10', 'discount_reason', 'اختبار'), gen_random_uuid()); execute 'reset role'; err := 'ok';
  exception when others then execute 'reset role'; err := sqlerrm; end;
  select * into ap from clinic_reception.appointments where id = id2;
  insert into vzs_live(step, expected, actual, ok) values ('7 other kind (خاص 10%) on that booking', 'special 10 · SMS proof dropped', err || ' · ' || coalesce(ap.discount_kind, '-') || ' ' || coalesce(ap.discount_percent::text, '-') || ' · proof ' || coalesce((ap.discount_proof_text is not null)::text, '-'),
    err = 'ok' and ap.discount_kind = 'special' and ap.discount_percent = 10 and ap.discount_proof_text is null);
end $$;

-- >>> ROLLBACK BODY: supabase/rollbacks/20261203100000_vezeeta_sms_only.rollback.sql >>>
drop function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) rename to set_booking_discount;
revoke all on function clinic_reception.set_booking_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
drop function clinic_reception.order_discount(uuid, uuid, jsonb, uuid);
alter function clinic_reception.order_discount_before_vezeeta_sms_only(uuid, uuid, jsonb, uuid) rename to order_discount;
revoke all on function clinic_reception.order_discount(uuid, uuid, jsonb, uuid) from public, anon, authenticated;
alter table clinic_reception.appointments drop constraint appointments_discount_complete;
alter table clinic_reception.appointments add constraint appointments_discount_complete check (
  discount_kind is null
  or (discount_kind = 'syndicate' and discount_percent is not null and discount_org_type is not null
      and length(btrim(coalesce(discount_org_name, ''))) >= 2 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and length(coalesce(discount_card_path, '')) > 3)
  or (discount_kind = 'special' and discount_percent is not null and length(btrim(coalesce(discount_reason, ''))) >= 3)
  or (discount_kind = 'vezeeta' and discount_percent = 40 and length(btrim(coalesce(discount_card_no, ''))) >= 2
      and discount_card_expiry is not null and (length(coalesce(discount_card_path, '')) > 3 or length(coalesce(discount_proof_text, '')) >= 20))
  or (discount_kind = 'family' and discount_percent between 10 and 50)
  or (discount_kind = 'staff' and discount_percent is not null and discount_staff_id is not null and length(btrim(coalesce(discount_reason, ''))) >= 3));
notify pgrst, 'reload schema';
-- <<< END ROLLBACK BODY <<<
insert into vzs_live(step, expected, actual, ok) select '8 rollback body', 'wrappers gone',
  coalesce(to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)')::text, 'gone') || ' / '
  || coalesce(to_regprocedure('clinic_reception.order_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)')::text, 'gone'),
  to_regprocedure('clinic_reception.set_booking_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is null
  and to_regprocedure('clinic_reception.order_discount_before_vezeeta_sms_only(uuid,uuid,jsonb,uuid)') is null;

select step, expected, actual, ok from vzs_live order by n;
rollback;
