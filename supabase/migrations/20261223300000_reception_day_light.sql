-- Light reception screen (owner 2026-12-23 «موافق على الشكل، ابدأ البناء»), step 1b: the «today» switch INSIDE the existing snapshot. NOBODY USES IT YET.
-- Five layers of the snapshot get one condition each: when the transaction carries a list of ids, send only those rows. With no list (every caller of
-- today) the result is the same. So there is no second snapshot and no second formula for a balance, a due or a hidden amount.
--   clinic_reception_day(workspace, from, to)          → the opening: the period, its patients with ALL their invoices and packages, its services
--   clinic_reception_patients_money(workspace, …)      → the same rows for asked patients, or for the tabs الأرصدة / الباكجز;
--                                                         with service_id also the packages for sale that hold that service
-- Rollback: supabase/rollbacks/20261223300000_reception_day_light.rollback.sql — live dry-run: tests/reception-day-light-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ begin
  if to_regclass('clinic_reception.day_light_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.snapshot_before_new_year(uuid,date,date)') is null or to_regprocedure('clinic_reception.clinic_reception_snapshot_before_catalog(uuid,date,date)') is null then raise exception 'طبقات شاشة الاستقبال ناقصة — راجع الترتيب'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.day_light_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.day_light_saved_defs enable row level security;
revoke all on clinic_reception.day_light_saved_defs from public, anon, authenticated;

-- the light mode of this transaction: null = off (every caller of today); else the ids to send for that list (nothing asked = nothing sent)
create function clinic_reception.light_ids(p_key text) returns uuid[] language sql stable set search_path = pg_catalog as $$
  select case when nullif(current_setting('rx.light', true), '') is not null then
    array(select x::uuid from jsonb_array_elements_text(coalesce(current_setting('rx.light', true)::jsonb->p_key, '[]'::jsonb)) x) end
$$;
-- no message goes with the light day: only the tab «المتابعة» lists them, and it loads the full data; «تشغيل اليوم» has its own call for its counts
revoke all on function clinic_reception.light_ids(text) from public, anon, authenticated;

do $do$
declare r record; d text; n int; i int;
begin
  for r in select * from (values
    ('clinic_reception.workspace_snapshot(uuid,date,date)', array[
$a$from clinic_reception.services x where workspace_id=p_workspace and active)$a$, $b$from clinic_reception.services x where workspace_id=p_workspace and active and ((select clinic_reception.light_ids('services')) is null or x.id=any((select clinic_reception.light_ids('services'))::uuid[])))$b$]),
    ('clinic_reception.packages_snapshot(uuid,date,date)', array[
$a$from clinic_reception.patients x where workspace_id=p_workspace)$a$, $b$from clinic_reception.patients x where workspace_id=p_workspace and ((select clinic_reception.light_ids('patients')) is null or x.id=any((select clinic_reception.light_ids('patients'))::uuid[])))$b$,
$a$from clinic_reception.package_templates x where workspace_id=p_workspace and active)$a$, $b$from clinic_reception.package_templates x where workspace_id=p_workspace and active and ((select clinic_reception.light_ids('templates')) is null or x.id=any((select clinic_reception.light_ids('templates'))::uuid[])))$b$,
$a$from clinic_reception.packages x where workspace_id=p_workspace)$a$, $b$from clinic_reception.packages x where workspace_id=p_workspace and ((select clinic_reception.light_ids('patients')) is null or x.patient_id=any((select clinic_reception.light_ids('patients'))::uuid[])))$b$,
$a$from clinic_reception.invoices x where workspace_id=p_workspace)$a$, $b$from clinic_reception.invoices x where workspace_id=p_workspace and ((select clinic_reception.light_ids('patients')) is null or x.patient_id=any((select clinic_reception.light_ids('patients'))::uuid[])))$b$]),
    ('clinic_reception.controls_snapshot(uuid,date,date)', array[
$a$and clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to)),'outbox_older'$a$, $b$and clinic_reception.outbox_in_snapshot(p_workspace,x.status,x.created_at,x.appointment_id,p_from,p_to) and (select clinic_reception.light_ids('patients')) is null),'outbox_older'$b$]),
    ('clinic_reception.snapshot_before_closures(uuid,date,date)', array[
$a$ if result#>>'{workspace,mode}'<>'live' then return result; end if;$a$, $b$ if result#>>'{workspace,mode}'<>'live' or clinic_reception.light_ids('patients') is not null then return result; end if;$b$]),
    ('clinic_reception.snapshot_before_money_scope(uuid,date,date)', array[
$a$  result := clinic_reception.snapshot_before_er_nursing(p_workspace, p_from, p_to);$a$, $b$  if current_setting('rx.light_money', true) = 'on' then   -- only the patients' money: the layers above still apply their own rules to it
    return (select jsonb_object_agg(e.key, e.value) from jsonb_each(clinic_reception.clinic_reception_snapshot_before_catalog(p_workspace, p_from, p_to)) e where e.key in ('workspace', 'patients', 'invoices', 'packages', 'templates'));
  end if;
  result := clinic_reception.snapshot_before_er_nursing(p_workspace, p_from, p_to);$b$])) x(fn, pairs)
  loop
    if to_regprocedure(r.fn) is null then raise exception 'مش موجودة: %', r.fn; end if;
    d := pg_get_functiondef(r.fn::regprocedure);
    insert into clinic_reception.day_light_saved_defs(name, def) values (r.fn, d);
    for i in 1 .. array_length(r.pairs, 1) / 2 loop
      n := (length(d) - length(replace(d, r.pairs[2 * i - 1], ''))) / length(r.pairs[2 * i - 1]);
      if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, r.fn, n; end if;
      d := replace(d, r.pairs[2 * i - 1], r.pairs[2 * i]);
    end loop;
    execute d;
    update clinic_reception.day_light_saved_defs set new_md5 = (select md5(prosrc) from pg_proc where oid = r.fn::regprocedure) where name = r.fn;
  end loop;
end $do$;

-- the opening: the same snapshot for the same period. For every patient it mentions, ALL his invoices and packages; no patient is half loaded
create function public.clinic_reception_day(p_workspace uuid, p_from date, p_to date) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pats uuid[]; svcs uuid[]; r jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then raise exception 'اختر فترة حتى 93 يوم'; end if;
  select coalesce(array_agg(distinct q.id), '{}') into pats from (
    select a.patient_id id from clinic_reception.appointments a where a.workspace_id = p_workspace and (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select v.patient_id from clinic_reception.visits v where v.workspace_id = p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select y.patient_id from clinic_reception.payments y where y.workspace_id = p_workspace and (y.created_at at time zone 'Africa/Cairo')::date between p_from and p_to
    -- a request still waiting names its patient through his invoice, receipt or package
    union all select coalesce(i.patient_id, y.patient_id, k.patient_id) from clinic_reception.requests q left join clinic_reception.invoices i on i.id = q.subject_id left join clinic_reception.payments y on y.id = q.subject_id
      left join clinic_reception.packages k on k.id = q.subject_id where q.workspace_id = p_workspace and q.status = 'pending') q where q.id is not null;
  select coalesce(array_agg(distinct q.id), '{}') into svcs from (
    select a.service_id id from clinic_reception.appointments a where a.workspace_id = p_workspace and (a.starts_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select o.service_id from clinic_reception.orders o join clinic_reception.visits v on v.id = o.visit_id where v.workspace_id = p_workspace and (v.opened_at at time zone 'Africa/Cairo')::date between p_from and p_to
    union all select s.id from clinic_reception.services s where s.workspace_id = p_workspace and s.active and s.placeholder) q where q.id is not null;
  perform set_config('rx.light', jsonb_build_object('patients', to_jsonb(pats), 'services', to_jsonb(svcs))::text, true);
  r := public.clinic_reception_snapshot(p_workspace, p_from, p_to);
  perform set_config('rx.light', '', true);
  -- the doctors' lists are not here: who does what is asked for one doctor (clinic_reception_need)
  return r - 'provider_service_scopes' || jsonb_build_object('light', true);
end $$;

-- the money of asked patients, or of a tab: 'balances' = everyone who owes, has credit or has an unpaid invoice · 'packages' = everyone with a package
create function public.clinic_reception_patients_money(p_workspace uuid, p_payload jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare pats uuid[]; r jsonb; s text := p_payload->>'set'; svc uuid := nullif(p_payload->>'service_id', '')::uuid; tpl uuid[] := '{}';
begin
  perform clinic_reception.access(p_workspace, 'view');
  if s = 'balances' then
    select coalesce(array_agg(x.id), '{}') into pats from clinic_reception.patients x where x.workspace_id = p_workspace and (clinic_reception.balance(p_workspace, '1122', 'patient_id', x.id::text) <> 0
      or clinic_reception.balance(p_workspace, '2150', 'patient_id', x.id::text) <> 0 or exists (select 1 from clinic_reception.invoices i where i.patient_id = x.id and clinic_reception.due(i.id) > 0));
  elsif s = 'packages' then select coalesce(array_agg(distinct k.patient_id), '{}') into pats from clinic_reception.packages k where k.workspace_id = p_workspace;
  elsif s is null and jsonb_typeof(p_payload->'ids') = 'array' and jsonb_array_length(p_payload->'ids') between 1 and 200 then select array_agg(x::uuid) into pats from jsonb_array_elements_text(p_payload->'ids') x;
  elsif s is null and svc is not null and not (p_payload ? 'ids') then pats := '{}';
  else raise exception 'اختار المريض'; end if;
  -- the packages for sale that hold this service (same code), for the hint in the booking window
  if svc is not null then
    select coalesce(array_agg(distinct t.id), '{}') into tpl from clinic_reception.services c join clinic_reception.package_templates t on t.workspace_id = c.workspace_id and t.active
      join clinic_reception.template_lines l on l.template_id = t.id where c.id = svc and c.workspace_id = p_workspace and l.service_snapshot->>'code' = c.code;
  end if;
  perform set_config('rx.light', jsonb_build_object('patients', to_jsonb(pats), 'templates', to_jsonb(tpl))::text, true), set_config('rx.light_money', 'on', true);
  r := clinic_reception.snapshot_before_new_year(p_workspace, date '2000-01-01', date '2000-01-01');
  perform set_config('rx.light', '', true), set_config('rx.light_money', '', true);
  return jsonb_build_object('patients', r->'patients', 'invoices', r->'invoices', 'packages', r->'packages') || case when svc is not null then jsonb_build_object('templates', r->'templates') else '{}' end;
end $$;
revoke all on function public.clinic_reception_day(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_day(uuid, date, date) to authenticated;
revoke all on function public.clinic_reception_patients_money(uuid, jsonb) from public, anon;
grant execute on function public.clinic_reception_patients_money(uuid, jsonb) to authenticated;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
