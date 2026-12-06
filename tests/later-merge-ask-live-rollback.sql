-- Live dry-run (rolled back) for «اسأل الموظف قبل ما يتقفل» (assets/js/reception/reception-later-merge.js, no migration):
-- the two RPCs the window uses, as a PLAIN reception account on the live workspace:
--   1. clinic_reception_snapshot(ws, today, today) — the read that finds the auto-booking;
--   2. «أيوه نفس الزيارة — اقفله» = clinic_reception_command(ws, 'cancel', {id, reason:'اتدمج مع زيارة الوصول'}) on a booked
--      «الخدمة تتحدد عند الحضور» booking (service_later or a LATER-… service) → status cancelled with that reason, its reminders cancelled.
-- Nothing stays: ROLLBACK at the end.
begin;
create temp table lmv(step text, ok boolean, detail text) on commit drop;
do $$
declare rec_admin uuid; rec_uid uuid; ws uuid; ap clinic_reception.appointments%rowtype; r jsonb; st text; why text; pend int;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  r := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
  execute 'reset role';
  insert into lmv values ('1 snapshot read', jsonb_typeof(r->'appointments') = 'array' and jsonb_typeof(r->'services') = 'array',
    'appointments ' || coalesce(jsonb_array_length(r->'appointments'), -1));
  select a.* into ap from clinic_reception.appointments a join clinic_reception.services s on s.id = a.service_id
   where a.workspace_id = ws and a.status = 'booked' and (a.service_later or s.code like 'LATER-%')
   order by a.starts_at desc limit 1;
  if ap.id is null then insert into lmv values ('2 cancel the auto-booking', true, 'no booked «الخدمة تتحدد عند الحضور» booking — skipped'); return; end if;
  execute 'set local role authenticated';
  r := public.clinic_reception_command(ws, 'cancel', jsonb_build_object('id', ap.id, 'reason', 'اتدمج مع زيارة الوصول'), gen_random_uuid());
  execute 'reset role';
  select status, cancel_reason into st, why from clinic_reception.appointments where id = ap.id;
  select count(*) into pend from clinic_reception.outbox where appointment_id = ap.id and status not in ('cancelled', 'sent', 'failed');
  insert into lmv values ('2 cancel the auto-booking', st = 'cancelled' and why = 'اتدمج مع زيارة الوصول' and pend = 0,
    'status ' || st || ' · reason ' || coalesce(why, '-') || ' · open reminders ' || pend);
end $$;
select step, ok, detail from lmv order by step;
do $$ begin if exists (select 1 from lmv where not ok) then raise exception 'later_merge live check failed'; end if; end $$;
rollback;
