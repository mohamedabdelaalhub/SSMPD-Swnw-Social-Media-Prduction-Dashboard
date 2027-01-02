-- When a patient leaves, what was only asked for him does not stay open behind him (check I-F13, and the room that stayed booked in I-F01).
-- Before: after the gate a kitchen order that was never delivered stayed «مسموح» and its amount stayed on the bill, his booked operation kept the room, and his tests waited for a sample for ever.
-- Now, whoever ends the stay (the gate, and the death in 20270104465000): an undelivered kitchen order is cancelled with its charge, his undelivered meals are marked cancelled and leave the list (the rows stay), an operation he did not enter is
--   cancelled, and a test without a sample is closed: each with the reason «انتهت إقامة المريض», and the people who wait for it are told. The account then withdraws those lines by itself, as it does today.
-- Kept open: an order that was already paid (the hotel accounts are told that money is due back), and everything that started: an operation inside, a sample that was taken, an exam on the machine.
-- One trigger on inpatient.stays, when its end is written. Nothing else changes, and stays that ended before are not touched.
-- Rollback: supabase/rollbacks/20270104460000_stay_end_closes_open_work.rollback.sql · PGlite: tests/stay-end-closes-open-work-sql.cjs
begin;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin if to_regprocedure('hospital.stay_ended()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;

-- a meal that will not be delivered any more: the row stays, with its reason; no list and no count reads it
do $c$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'hospital.meal_lines'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%postponed%' and pg_get_constraintdef(oid) like '%waiting%';
  if c is null then raise exception 'شرط حالة الوجبة غير متوقع — لم يُطبَّق أي شيء'; end if;
  execute format('alter table hospital.meal_lines drop constraint %I', c);
  alter table hospital.meal_lines add constraint meal_lines_state_check check (state in ('waiting', 'delivered', 'postponed', 'cancelled'));
end $c$;
do $m$
declare g regprocedure; n int; d text; r record;
begin
  -- f = the function, by name (any layer that holds the text); each place must be there exactly once, or nothing is applied
  for r in select * from (values
      (1, '^hospital\.kitchen_board$',
       $a$where h.branch_id = p_branch and h.day = today and h.meal = m))) from unnest($a$,
       $b$where h.branch_id = p_branch and h.day = today and h.meal = m and x.state <> 'cancelled'))) from unnest($b$),
      (2, '^public\.hospital_kitchen_act$',
       $a$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state <> 'delivered' and ($a$,
       $b$delete from hospital.meal_lines z where z.sheet_id = h.id and z.state not in ('delivered', 'cancelled') and ($b$),
      (3, '^public\.hospital_kitchen_act$',
       $a$    if not found then raise exception 'الوجبة غير موجودة'; end if;
$a$,
       $b$    if not found then raise exception 'الوجبة غير موجودة'; end if;
    if x.state = 'cancelled' then raise exception 'أُلغيت الوجبة: %', x.note; end if;
$b$)) v(k, f, a, b) order by k loop
    select count(*), min(p.oid) into n, g from pg_proc p join pg_namespace s on s.oid = p.pronamespace
     where p.prokind = 'f' and s.nspname || '.' || p.proname ~ r.f and position(r.a in p.prosrc) > 0;
    if n <> 1 then raise exception 'موضع التعديل رقم % موجود في % دالة (المتوقع واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    d := pg_get_functiondef(g);
    n := (length(d) - length(replace(d, r.a, ''))) / length(r.a);
    if n <> 1 or (position(r.b in r.a) = 0 and position(r.b in d) > 0) then raise exception 'موضع التعديل رقم % موجود % مرة (المتوقع مرة واحدة) — لم يُطبَّق أي شيء', r.k, n; end if;
    execute replace(d, r.a, r.b);
  end loop;
end $m$;

create function hospital.stay_ended() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); why constant text := 'انتهت إقامة المريض'; r record; who_ text := (select full_name from public.patients where id = new.patient_id);
begin
  for r in select o.* from hospital.operations o where o.stay_id = new.id and o.in_at is null and o.cancelled_at is null for update loop
    update hospital.operations set cancelled_at = now(), cancelled_by = coalesce(me, r.created_by), cancel_reason = why where id = r.id;
    perform hospital.notify(new.branch_id, 'operations', 'theatre_manager', 'إلغاء عملية: ' || why, r.no || ' · ' || inpatient.hm(r.starts_at));
    perform hospital.log(new.branch_id, 'operations', me, 'cancelled', r.id::text, null, null, why);
  end loop;
  for r in select o.*, exists (select 1 from hospital.charges c where c.service = 'kitchen' and c.source = o.id::text and c.paid_at is not null) paid from hospital.hotel_orders o where o.stay_id = new.id and o.state in ('doctor', 'open') for update of o loop
    if r.paid then perform hospital.notify(new.branch_id, 'kitchen', 'hotel_accounts', 'طلب مسدد لم يُسلَّم والمريض خرج', r.name || ' · ' || r.place || ' · ' || who_, true); continue; end if;
    update hospital.hotel_orders set state = 'cancelled', close_note = why where id = r.id;
    update hospital.charges set cancelled_at = now() where service = 'kitchen' and source = r.id::text and cancelled_at is null;
    perform hospital.log(new.branch_id, 'kitchen', me, 'order_cancel', r.id::text, null, jsonb_build_object('name', r.name), why);
  end loop;
  update hospital.meal_lines l set state = 'cancelled', reason = null, note = left(concat_ws(' · ', nullif(l.note, ''), why), 500) from hospital.meal_sheets h where h.id = l.sheet_id and h.day >= hospital.day(now()) and l.stay_id = new.id and l.state in ('waiting', 'postponed');
  for r in select o.id, o.status, o.created_by from lab_rad.orders o where o.branch_id = new.branch_id and o.patient_id = new.patient_id and o.source <> 'clinics' and o.status in ('waiting', 'rejected') and o.created_at >= new.started_at for update loop
    update lab_rad.orders set status = 'closed', close_reason = why where id = r.id;
    perform lab_rad.log(new.branch_id, coalesce(me, r.created_by), 'order_closed', r.id::text, jsonb_build_object('status', r.status), null, why);
  end loop;
  return null;
end $$;
revoke all on function hospital.stay_ended() from public, anon, authenticated;
-- grant-decision: hospital.stay_ended
create trigger stay_ended after update of ended_at on inpatient.stays for each row when (old.ended_at is null and new.ended_at is not null) execute function hospital.stay_ended();
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
