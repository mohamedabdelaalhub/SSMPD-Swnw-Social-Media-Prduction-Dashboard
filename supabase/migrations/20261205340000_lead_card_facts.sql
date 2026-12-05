-- Lead cards say what happened (owner 2026-12-04 «ليه كل الحالات دي مش واضح حصل فيها ايه» → mockup
-- docs/ui-references/mockups/lead-card-last-action.html → «موافق على شكل كارت الليد»).
-- public.lead_card_facts(p_ids uuid[]) → one row per lead the caller may see:
--   attempts        = real contact attempts (an employee logged it, and it is not a line the system writes itself: «حجز: …»,
--                     «حجز تلقائي من الاستقبال…», «الاستقبال اتصل…», «تمت الخدمة في الاستقبال…», messenger summaries «[ملخص آلي…»);
--   last_*          = the latest real attempt: result, short note, time, employee name;
--   next_follow_up  = the follow-up date of the latest real attempt (null if it set none);
--   assigned_name   = the lead's assigned employee (null = «مش متوزّع»);
--   received_at     = when the lead came in (received_at, else created_at).
-- Visibility = the leads list: super_admin / general_manager / reception / the leads grant see every lead; plain customer_service
-- only leads assigned to them (others are silently left out); no leads access → 42501. Read-only, at most 200 ids per call.
-- Rollback: supabase/rollbacks/20261205340000_lead_card_facts.rollback.sql
begin;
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
commit;
