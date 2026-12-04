-- Live dry-run of 20261205340000_lead_card_facts.sql in ONE transaction that ends in ROLLBACK (nothing persists).
-- Migration body copied verbatim (tests/lead-card-facts-sql.cjs checks it). As the real roles on the live server, on the 25 newest
-- open leads: general_manager sees all of them (prints how many have no real attempt, how many have a passed follow-up, and how many
-- system lines were left out of the attempt counts); a plain customer_service user sees only leads assigned to them; a designer is
-- refused (42501).
-- Run: psql -v ON_ERROR_STOP=1 -f tests/lead-card-facts-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('public.can_access_leads()') is null or to_regprocedure('public.has_leads_archive_grant()') is null
     or to_regprocedure('public.has_role_for(uuid,text)') is null or to_regprocedure('public.my_admin_id()') is null then
    raise exception 'دوال صلاحيات الليدز غير موجودة'; end if;
  if to_regprocedure('public.lead_card_facts(uuid[])') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.lead_card_facts(p_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); wide boolean; out jsonb;
begin
  if me is null or not (public.can_access_leads() or public.has_leads_archive_grant()) then
    raise exception 'مفيش صلاحية موديول الليدز' using errcode = '42501';
  end if;
  if p_ids is null or cardinality(p_ids) = 0 then return '[]'::jsonb; end if;
  if cardinality(p_ids) > 200 then raise exception 'too many leads' using errcode = '22023'; end if;
  wide := public.has_role_for(me, 'super_admin') or public.has_role_for(me, 'general_manager')
       or public.has_role_for(me, 'reception') or public.has_leads_archive_grant();
  with l as (
    select x.id, x.assigned_to, x.current_status, coalesce(x.received_at, x.created_at) received_at
      from public.leads x where x.id = any(p_ids) and (wide or x.assigned_to = me)),
  a as (
    select t.lead_id, t.result, t.notes, t.attempt_date, t.next_follow_up_date, t.employee_id,
           row_number() over (partition by t.lead_id order by t.attempt_date desc) rn, count(*) over (partition by t.lead_id) n
      from public.lead_attempts t join l on l.id = t.lead_id
     where t.employee_id is not null
       and coalesce(t.notes, '') not like 'حجز: %' and coalesce(t.notes, '') not like 'حجز تلقائي من الاستقبال%'
       and coalesce(t.notes, '') not like 'الاستقبال اتصل%' and coalesce(t.notes, '') not like 'تمت الخدمة في الاستقبال%'
       and coalesce(t.notes, '') not like '[ملخص آلي%')
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', l.id,
      'status', l.current_status,
      'attempts', coalesce(a.n, 0),
      'last_result', a.result,
      'last_note', case when length(trim(coalesce(a.notes, ''))) between 1 and 60 then trim(a.notes) end,
      'last_at', a.attempt_date,
      'last_by', (select ad.name from public.admins ad where ad.id = a.employee_id),
      'next_follow_up', a.next_follow_up_date,
      'assigned_name', (select ad.name from public.admins ad where ad.id = l.assigned_to),
      'received_at', l.received_at)), '[]'::jsonb)
    into out
    from l left join a on a.lead_id = l.id and a.rn = 1;
  return out;
end $$;
revoke all on function public.lead_card_facts(uuid[]) from public, anon;
grant execute on function public.lead_card_facts(uuid[]) to authenticated;

notify pgrst, 'reload schema';

create temp table lcf(step text, ok boolean, detail text) on commit drop;
grant all on lcf to authenticated;
do $$ declare gm uuid; cs uuid; cs_admin uuid; dz uuid; ids uuid[]; r jsonb; n int;
begin
  select array_agg(id) into ids from (select id from public.leads where current_status not in ('service_done','rejected','no_response','invalid_number') order by created_at desc limit 25) x;
  select coalesce(user_id, id) into gm from public.admins where active and role in ('general_manager','super_admin') order by (role = 'general_manager') desc, id limit 1;
  select coalesce(user_id, id), id into cs, cs_admin from public.admins a where active and role = 'customer_service' and has_leads_archive_access is not true order by id limit 1;
  select coalesce(user_id, id) into dz from public.admins a where active and role = 'designer' and not exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id) and has_leads_archive_access is not true order by id limit 1;
  if gm is null or ids is null then raise exception 'manager / open leads missing'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', gm::text, true);
  execute 'set local role authenticated';
  r := public.lead_card_facts(ids);
  execute 'reset role';
  insert into lcf values ('1 manager sees all', jsonb_array_length(r) = cardinality(ids),
    format('leads=%s no_attempt=%s follow_up_passed=%s system_lines_left_out=%s', jsonb_array_length(r),
      (select count(*) from jsonb_array_elements(r) e where (e->>'attempts')::int = 0),
      (select count(*) from jsonb_array_elements(r) e where (e->>'next_follow_up')::date < (now() at time zone 'Africa/Cairo')::date),
      (select count(*) from public.lead_attempts t where t.lead_id = any(ids) and (t.employee_id is null or t.notes like 'حجز: %' or t.notes like 'حجز تلقائي من الاستقبال%'
         or t.notes like 'الاستقبال اتصل%' or t.notes like 'تمت الخدمة في الاستقبال%' or t.notes like '[ملخص آلي%'))));
  if cs is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', cs, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', cs::text, true);
    execute 'set local role authenticated';
    r := public.lead_card_facts(ids);
    execute 'reset role';
    select count(*) into n from public.leads where id = any(ids) and assigned_to = cs_admin;
    insert into lcf values ('2 plain customer_service = assigned only', jsonb_array_length(r) = n, format('visible=%s assigned=%s', jsonb_array_length(r), n));
  else insert into lcf values ('2 plain customer_service = assigned only', true, 'no plain CS user — skipped'); end if;
  if dz is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', dz, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', dz::text, true);
    begin
      execute 'set local role authenticated'; r := public.lead_card_facts(ids); execute 'reset role';
      insert into lcf values ('3 designer refused', false, 'NOT refused');
    exception when insufficient_privilege then execute 'reset role'; insert into lcf values ('3 designer refused', true, sqlerrm);
    end;
  else insert into lcf values ('3 designer refused', true, 'no plain designer — skipped'); end if;
end $$;
select step, ok, detail from lcf order by step;
do $$ begin if exists (select 1 from lcf where not ok) then raise exception 'lead_card_facts live check failed'; end if; end $$;
rollback;
