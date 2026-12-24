-- The letter / coupon and the waiting approval case follow the booking to the new version of its service (Main 10, 2026-12-24; read in the code after
-- 20261223330000, live has 0 rows in this state today).
-- Cause: a booking moves to the new active version of its service (same code, same price), but its letter / coupon (entity_letters.service_id) and its
-- waiting approval case (approval_cases.service_id) stayed on the old id, and they are matched by id. Then the arrival was refused
-- («الجواب / الكوبون متسجل على خدمة تانية»), and the waiting case was not tied to the visit's line (a second case could be made).
-- Now, by code (same code = same service, owner 2026-12-05, clinic_reception.same_service_code):
--   1. booking_follow_service moves the booking's letter and waiting case with it, in the same step: all or nothing. If one of them is being edited at that
--      moment, or a case already waits on the new version, the booking stays as it was. Dropped letters, letters / cases tied to a line, and closed cases stay.
--      A waiting extra service that moves takes the letter / case that sits on it (never the ones of the booked service); if they cannot move they stay.
--   2. payer_quote, approval_case_start and approval_case_order also accept another version of the same code; the very same version always wins, and a line
--      never takes the case of another line of the visit. This also serves bookings that moved before this file.
-- No amount, price rule or status changes; a letter on a really different service is refused with the same message. No row is touched by applying it.
-- The four functions are patched in place on their LIVE text (each anchor exactly once, else nothing is applied); the old texts are kept in
-- clinic_reception.letters_follow_saved_defs. All four are internal (no read-only-wall wrapper in ro_inner), their rights stay as they are.
-- Rollback: supabase/rollbacks/20261224100000_letters_follow_service.rollback.sql — live dry-run: tests/letters-follow-service-live-rollback.sql
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $$ begin
  if to_regclass('clinic_reception.letters_follow_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.booking_follow_service(uuid,text,uuid)') is null then raise exception 'طبّق 20261223330000 الأول'; end if;
  if to_regprocedure('clinic_reception.same_service_code(uuid,uuid)') is null or to_regprocedure('clinic_reception.payer_quote(uuid,uuid)') is null
     or to_regprocedure('clinic_reception.approval_case_start(uuid,uuid,uuid,text)') is null or to_regprocedure('clinic_reception.approval_case_order(uuid)') is null
     or to_regclass('clinic_reception.entity_letters') is null or to_regclass('clinic_reception.approval_cases') is null then raise exception 'دوال الجوابات / الموافقات ناقصة'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.letters_follow_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.letters_follow_saved_defs enable row level security;
revoke all on clinic_reception.letters_follow_saved_defs from public, anon, authenticated;

-- the letter / coupon and the waiting case of one booking, from one version to another. It never waits for a row someone is editing (a price update calls it):
-- it raises, and the caller undoes this one step
create function clinic_reception.booking_papers_follow(p_appointment uuid, p_old uuid, p_new uuid) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform 1 from clinic_reception.entity_letters l where l.appointment_id = p_appointment and l.service_id = p_old and l.order_id is null and l.dropped_at is null for update nowait;
  update clinic_reception.entity_letters l set service_id = p_new
   where l.appointment_id = p_appointment and l.service_id = p_old and l.order_id is null and l.dropped_at is null;
  perform 1 from clinic_reception.approval_cases c where c.appointment_id = p_appointment and c.service_id = p_old and c.order_id is null
     and c.status in ('cash_temporary', 'recorded', 'confirmed') for update nowait;
  update clinic_reception.approval_cases c set service_id = p_new
   where c.appointment_id = p_appointment and c.service_id = p_old and c.order_id is null and c.status in ('cash_temporary', 'recorded', 'confirmed');
end $$;
revoke all on function clinic_reception.booking_papers_follow(uuid, uuid, uuid) from public, anon, authenticated;

do $do$
declare i int; n int; d text; fn regprocedure;
  p constant text[] := array[
    -- 1. the move takes the letter and the case with it, inside the booking's own step
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$for r in select a.id, v.id new_id from clinic_reception.services o$a$,
    $b$for r in select a.id, o.id old_id, v.id new_id from clinic_reception.services o$b$,
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$      update clinic_reception.appointments set service_id = r.new_id where id = r.id;
$a$,
    $b$      update clinic_reception.appointments set service_id = r.new_id where id = r.id;
      perform clinic_reception.booking_papers_follow(r.id, r.old_id, r.new_id);   -- its letter / coupon and its waiting approval case: all or nothing
$b$,
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$  update clinic_reception.appointment_extra_lines x set service_id = v.id
$a$,
    $b$  for r in update clinic_reception.appointment_extra_lines x set service_id = v.id
$b$,
    'clinic_reception.booking_follow_service(uuid,text,uuid)',
    $a$ else a.id = p_appointment end;
$a$,
    $b$ else a.id = p_appointment end
  returning a.id, a.service_id booked_id, o.id old_id, v.id new_id loop
    begin   -- what sits on this extra service goes with it; what belongs to the booked service stays with the booking
      if r.booked_id is distinct from r.old_id then perform clinic_reception.booking_papers_follow(r.id, r.old_id, r.new_id); end if;
    exception when others then null;   -- it stays on its version and is still found by code
    end;
  end loop;
$b$,
    -- 2. the letter of the line
    'clinic_reception.payer_quote(uuid,uuid)',
    $a$(x.order_id is null and x.service_id = o.service_id)) order by (x.order_id = p_order) desc nulls last limit 1;$a$,
    $b$(x.order_id is null and clinic_reception.same_service_code(x.service_id, o.service_id)))
     order by (x.order_id = p_order) desc nulls last, (x.service_id = o.service_id) desc limit 1;$b$,
    -- 3. the case waiting for this line …
    'clinic_reception.approval_case_start(uuid,uuid,uuid,text)',
    $a$where c2.appointment_id = ap.id and c2.service_id = svc and c2.order_id is null
                     and c2.status in ('cash_temporary', 'recorded', 'confirmed') limit 1)$a$,
    $b$where c2.appointment_id = ap.id and c2.order_id is null
                     and c2.status in ('cash_temporary', 'recorded', 'confirmed')
                     and (c2.service_id = svc or clinic_reception.same_service_code(c2.service_id, svc)
                          -- another version of the same code, unless the visit has the case's own line
                          and not exists (select 1 from clinic_reception.orders o2 where o2.visit_id = vid and o2.id <> p_order and o2.service_id = c2.service_id and o2.status <> 'cancelled'))
                   order by (c2.service_id = svc) desc limit 1)$b$,
    -- … or for this booking
    'clinic_reception.approval_case_start(uuid,uuid,uuid,text)',
    $a$where c.appointment_id = ap.id and c.service_id = svc and c.status in ('cash_temporary', 'recorded', 'confirmed') limit 1;$a$,
    $b$where c.appointment_id = ap.id and c.status in ('cash_temporary', 'recorded', 'confirmed')
       and (c.service_id = svc or clinic_reception.same_service_code(c.service_id, svc)
            and (c.order_id is null or exists (select 1 from clinic_reception.orders o2 where o2.id = c.order_id and o2.service_id = svc)))
     order by (c.service_id = svc) desc limit 1;$b$,
    -- 4. the line of a case that is not tied yet
    'clinic_reception.approval_case_order(uuid)',
    $a$ and o.service_id = c.service_id and o.status <> 'cancelled'$a$,
    $b$ and o.status <> 'cancelled'
       and (o.service_id = c.service_id or clinic_reception.same_service_code(o.service_id, c.service_id)
            -- another version of the same code, unless another case waits on this very version
            and not exists (select 1 from clinic_reception.approval_cases c3 where c3.appointment_id = c.appointment_id and c3.id <> c.id and c3.order_id is null
                              and c3.service_id = o.service_id and c3.status not in ('cancelled', 'rejected_cash')))$b$,
    'clinic_reception.approval_case_order(uuid)',
    $a$     order by o.created_at, o.id limit 1$a$,
    $b$     order by (o.service_id = c.service_id) desc, o.created_at, o.id limit 1$b$];
begin
  -- the points of one function come together; it is written once, after its last point
  for i in 1 .. array_length(p, 1) / 3 loop
    if i = 1 or p[3 * i - 2] <> p[3 * i - 5] then
      fn := p[3 * i - 2]::regprocedure; d := pg_get_functiondef(fn);
      insert into clinic_reception.letters_follow_saved_defs(name, def) values (p[3 * i - 2], d);
    end if;
    n := (length(d) - length(replace(d, p[3 * i - 1], ''))) / length(p[3 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, p[3 * i - 2], n; end if;
    d := replace(d, p[3 * i - 1], p[3 * i]);
    if p[3 * i + 1] is distinct from p[3 * i - 2] then execute d; end if;
  end loop;
  update clinic_reception.letters_follow_saved_defs s set new_md5 = (select md5(prosrc) from pg_proc where oid = s.name::regprocedure);
end $do$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
