-- LIVE dry-run of 20261223320000_reception_message_expiry (ends in ROLLBACK). Reads only counts per kind; no message is taken, sent or
-- changed, no names, phones or message texts. It replaces two functions nobody calls yet (no sender), so it can run at any time.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';
create temp table mx_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table mx_old on commit drop as
  select 'claim' f, md5(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure)) d,
         (select p.proacl::text from pg_proc p where p.oid = 'public.clinic_reception_message_claim(integer)'::regprocedure) a
  union all
  select 'validate', md5(pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure)),
         (select p.proacl::text from pg_proc p where p.oid = 'public.clinic_reception_message_validate(uuid,uuid)'::regprocedure);
create temp table mx_rows on commit drop as select md5(coalesce(string_agg(o.id::text || o.status || o.attempts, ',' order by o.id), '')) h, count(*) n from clinic_reception.outbox o;
-- migration body, verbatim: supabase/migrations/20261223320000_reception_message_expiry.sql
-- >>> body >>>
do $$ declare d text; begin
  if to_regprocedure('clinic_reception.message_still_useful(text,timestamptz,timestamptz)') is not null then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_message_claim(integer)') is null
     or to_regprocedure('public.clinic_reception_message_validate(uuid,uuid)') is null then
    raise exception 'دوال رسائل الاستقبال غير موجودة'; end if;
  d := pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure);
  if (length(d) - length(replace(d, 'o.attempts<5 and ', ''))) / length('o.attempts<5 and ') <> 2 then
    raise exception 'clinic_reception_message_claim اتغيّرت (md5 %)', md5(d); end if;
  d := pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure);
  if (length(d) - length(replace(d, 'o.delivered_at is null and ', ''))) / length('o.delivered_at is null and ') <> 1 then
    raise exception 'clinic_reception_message_validate اتغيّرت (md5 %)', md5(d); end if;
end $$;

create function clinic_reception.message_still_useful(p_kind text, p_written timestamptz, p_visit timestamptz) returns boolean
language sql stable set search_path = pg_catalog, public as $$
  select coalesce(case
    when p_kind = 'queue_called' then p_written > now() - interval '30 minutes'
    when p_kind in ('journey_arrived', 'doctor_arrival') then p_written > now() - interval '2 hours'
    when p_kind in ('doctor_delay', 'help_ack') then
      (p_written at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date
    when p_kind in ('feedback_request', 'result_ready', 'followup_reminder', 'followup_booking_offer', 'money_returned') then
      p_written > now() - interval '2 days'
    when p_kind in ('confirmation', 'reminder', 'reschedule', 'doctor_booking') then p_visit > now()
    when p_kind = 'cancellation' then
      (p_visit at time zone 'Africa/Cairo')::date >= (now() at time zone 'Africa/Cairo')::date
    else false end, false)
$$;
revoke all on function clinic_reception.message_still_useful(text, timestamptz, timestamptz) from public, anon, authenticated;

do $$ begin
  execute replace(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure),
    'o.attempts<5 and ', 'o.attempts<5 and clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ');
  execute replace(pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure),
    'o.delivered_at is null and ', 'o.delivered_at is null and clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ');
end $$;
-- <<< body <<<
insert into mx_out select 1, 'both functions ask the rule', bool_and(x.c = x.w), string_agg(x.f || '=' || x.c, ' ') from (
  select 'claim' f, (length(d) - length(replace(d, 'message_still_useful(', ''))) / length('message_still_useful(') c, 2 w from pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure) d
  union all select 'validate', (length(d) - length(replace(d, 'message_still_useful(', ''))) / length('message_still_useful('), 1 from pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure) d) x;
insert into mx_out select 2, 'same rights as before; the rule itself is closed to users',
  bool_and(p.proacl::text is not distinct from o.a) and not has_function_privilege('authenticated', 'clinic_reception.message_still_useful(text,timestamptz,timestamptz)', 'execute'), null
  from mx_old o join pg_proc p on p.oid = case o.f when 'claim' then 'public.clinic_reception_message_claim(integer)'::regprocedure else 'public.clinic_reception_message_validate(uuid,uuid)'::regprocedure end;
insert into mx_out select 3, 'every kind the table allows has a limit', count(*) = 0, 'kinds without a limit: ' || coalesce(string_agg(k, ', '), 'none') from (
  select m[1] k from pg_constraint c, regexp_matches(pg_get_constraintdef(c.oid), '''([a-z_]+)''', 'g') m
   where c.conrelid = 'clinic_reception.outbox'::regclass and c.conname = 'outbox_kind_check') x
  where not clinic_reception.message_still_useful(k, now(), now() + interval '1 hour');
insert into mx_out select 4, 'nothing about a day that is over is left to send (except the 2-day kinds)', count(*) = 0, count(*)::text || ' left'
  from clinic_reception.outbox o join clinic_reception.appointments a on a.id = o.appointment_id
  where o.status = 'approved' and o.delivered_at is null and clinic_reception.message_still_useful(o.kind, o.created_at, a.starts_at)
    and (a.starts_at at time zone 'Africa/Cairo')::date < clinic_reception.today()
    and o.kind in ('confirmation', 'reminder', 'reschedule', 'cancellation', 'doctor_booking')
     or o.status = 'approved' and o.delivered_at is null and o.created_at < now() - interval '2 days' and clinic_reception.message_still_useful(o.kind, o.created_at, a.starts_at)
    and o.kind not in ('confirmation', 'reminder', 'reschedule', 'cancellation', 'doctor_booking');
insert into mx_out select 5, 'info: waiting messages per kind, all → still useful now', null, string_agg(kind || ' ' || n || '→' || u, ' · ' order by n desc) from (
  select o.kind, count(*) n, count(*) filter (where clinic_reception.message_still_useful(o.kind, o.created_at, a.starts_at)) u
    from clinic_reception.outbox o join clinic_reception.appointments a on a.id = o.appointment_id where o.status = 'approved' and o.delivered_at is null group by 1) x;
insert into mx_out select 6, 'no message row changed', r.h = md5(coalesce(string_agg(o.id::text || o.status || o.attempts, ',' order by o.id), '')), r.n || ' rows' from mx_rows r left join clinic_reception.outbox o on true group by r.h, r.n;
do $$ begin
  execute replace(pg_get_functiondef('public.clinic_reception_message_claim(integer)'::regprocedure), 'clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ', '');
  execute replace(pg_get_functiondef('public.clinic_reception_message_validate(uuid,uuid)'::regprocedure), 'clinic_reception.message_still_useful(o.kind,o.created_at,a.starts_at) and ', '');
end $$;
insert into mx_out select 7, 'the rollback puts both back byte for byte', bool_and(o.d = md5(pg_get_functiondef(case o.f when 'claim' then 'public.clinic_reception_message_claim(integer)'::regprocedure else 'public.clinic_reception_message_validate(uuid,uuid)'::regprocedure end))), null from mx_old o;
select * from mx_out order by n;
rollback;
