-- HR «رجع بدري من الإجازة» — cut an APPROVED leave short (owner 2026-12-06: «لو عندي موظف كان اجازه ورجع قبل مده الاجازه
-- ما تخلص … ازاي ارجعه عمل ثاني»; mockup docs/ui-references/mockups/hr-leave-early-return.html «موافق، وحد تاني يعتمد، لكن اعمل
-- استثناء للسوبر أدمن يقدر يعتمد لوحده»).
--
-- * clinic_people.requests gets the return columns (pending return on the leave itself, so hr_workspace shows it):
--     return_date, return_units_back, return_reason, return_status ('pending' | 'approved' | 'rejected'), return_by, return_at,
--     return_reviewed_by, return_review_note, return_refund_id, original_to_date, original_units.
-- * public.hr_leave_return(p_action, p_payload) — the only writer (HR = clinic_people.manage()):
--     'list'    approved leaves of visible people still running or ended in the last 31 days + every pending return;
--     'request' {id, return_date, reason, units_back?}: pending until ANOTHER HR user approves; a super admin's request is
--               applied at once (owner's exception);
--     'review'  {id, decision 'approved' | 'rejected', note}: not by the one who asked (a super admin may);
--     'cancel'  {id}: the one who asked (or a super admin) withdraws a pending return.
--   Apply (approved): to_date = return_date − 1, units = units − units_back (default min(units, to_date − return_date + 1)),
--   the first original to_date / units are kept; audit row 'leave_return' with before / after / reason. Because the balance,
--   attendance_eval (leave days) and hr_payroll_calculate (unpaid leave days, 20261117020000) all read the approved request,
--   the days from the return on become ordinary work days with no other change.
--   If the salary of a month in [return_date, old to_date] was already sent to finance, the unpaid-leave deduction that is no
--   longer due (old − new, same formula as hr_payroll_calculate, closures excluded) comes back as a PENDING bonus
--   (pay_adjustments 'LEAVE-RETURN-<request>-<return_date>'), reviewed by HR like any adjustment. Excused leave is never
--   deducted, so it has no refund.
-- Rollback: supabase/rollbacks/20261206400000_hr_leave_early_return.rollback.sql
begin;
do $g$ begin
  if to_regprocedure('public.hr_leave_return(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_people.day_wage(uuid,date)') is null or to_regprocedure('clinic_people.center_closed_on(date)') is null then
    raise exception 'طبّق 20261117020000 و center closures الأول'; end if;
end $g$;

alter table clinic_people.requests
  add column return_date date,
  add column return_units_back numeric,
  add column return_reason text,
  add column return_status text check (return_status in ('pending', 'approved', 'rejected')),
  add column return_by uuid references public.admins(id),
  add column return_at timestamptz,
  add column return_reviewed_by uuid references public.admins(id),
  add column return_review_note text,
  add column return_refund_id uuid,
  add column original_to_date date,
  add column original_units numeric;

-- unpaid-leave days a request (from, to, units) charges inside one month — the hr_payroll_calculate formula
create function clinic_people.leave_unpaid_days(p_from date, p_to date, p_units numeric, p_month date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_to < p_from then 0 else
    p_units / (p_to - p_from + 1)::numeric * (select count(*) from generate_series(greatest(p_from, p_month),
      least(p_to, (p_month + interval '1 month' - interval '1 day')::date), interval '1 day') g where not clinic_people.center_closed_on(g::date)) end
$$;

create function clinic_people.leave_return_apply(p_id uuid, p_actor uuid, p_note text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r clinic_people.requests%rowtype; a clinic_people.requests%rowtype; p clinic_people.people%rowtype;
        new_to date; new_units numeric; m date; amt numeric := 0; n_months int := 0; adj uuid;
begin
  select * into r from clinic_people.requests where id = p_id for update;
  if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
  if r.status <> 'approved' or r.kind <> 'leave' then raise exception 'الإجازة مش معتمدة'; end if;
  if r.return_date <= r.from_date or r.return_date > r.to_date then raise exception 'يوم الرجوع لازم يكون بعد أول يوم في الإجازة ولحد آخر يوم فيها'; end if;
  new_to := r.return_date - 1; new_units := r.units - r.return_units_back;
  if new_units < 0 or new_units > new_to - r.from_date + 1 then raise exception 'عدد الأيام اللي هترجع للرصيد مش مظبوط'; end if;
  select * into p from clinic_people.people where id = r.person_id;
  -- salary already sent to finance for an affected month → refund the unpaid-leave deduction that is no longer due
  if r.leave_type <> 'excused' and p.finance_subject is not null then
    m := date_trunc('month', r.return_date)::date;
    while m <= r.to_date loop
      if exists (select 1 from clinic_finance.business_requests b where b.kind = 'payroll' and b.subject = p.finance_subject
                  and b.status in ('pending', 'approved') and (b.payload->>'month')::date = m) then
        amt := amt + (clinic_people.leave_unpaid_days(r.from_date, r.to_date, r.units, m) - clinic_people.leave_unpaid_days(r.from_date, new_to, new_units, m))
                     * clinic_people.day_wage(r.person_id, m);
        n_months := n_months + 1;
      end if;
      m := (m + interval '1 month')::date;
    end loop;
    if round(amt, 2) > 0 then
      insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, created_by)
      values (r.person_id, date_trunc('month', now() at time zone 'Africa/Cairo')::date, 'bonus', round(amt, 2),
              'LEAVE-RETURN-' || r.id || '-' || r.return_date,
              'رد خصم إجازة بدون أجر بعد الرجوع بدري يوم ' || r.return_date || ' (الإجازة كانت لحد ' || r.to_date || ')؛ مرتب الشهر كان اتبعت للحسابات', p_actor)
      returning id into adj;
    end if;
  end if;
  update clinic_people.requests set to_date = new_to, units = new_units,
         original_to_date = coalesce(original_to_date, r.to_date), original_units = coalesce(original_units, r.units),
         return_status = 'approved', return_reviewed_by = p_actor, return_review_note = p_note, return_refund_id = adj
   where id = r.id returning * into a;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (p_actor, 'leave_return', r.id, to_jsonb(r), to_jsonb(a) || jsonb_build_object('refund', round(amt, 2), 'refund_adjustment_id', adj));
  return jsonb_build_object('id', r.id, 'to_date', new_to, 'units', new_units, 'units_back', r.return_units_back, 'refund', round(amt, 2), 'refund_months', n_months);
end $$;

create function public.hr_leave_return(p_action text, p_payload jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); sup boolean := coalesce(public.is_super(), false); r clinic_people.requests%rowtype;
        today date := (now() at time zone 'Africa/Cairo')::date; v_ret date; v_back numeric; v_max numeric; v_note text; res jsonb;
begin
  if me is null then raise exception 'سجّل دخولك الأول' using errcode = '42501'; end if;
  if not clinic_people.manage() then raise exception 'قطع الإجازة للموارد البشرية' using errcode = '42501'; end if;
  v_note := btrim(coalesce(p_payload->>'note', p_payload->>'reason', ''));
  if p_action = 'list' then
    return jsonb_build_object('can_manage', true, 'is_super', sup, 'me', me, 'today', today,
      'leaves', coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'person_id', q.person_id, 'name', pe.full_name, 'code', pe.code,
          'department', pe.department, 'leave_type', q.leave_type, 'from_date', q.from_date, 'to_date', q.to_date, 'units', q.units, 'note', q.note,
          'return_date', q.return_date, 'return_units_back', q.return_units_back, 'return_reason', q.return_reason, 'return_status', q.return_status,
          'return_by', q.return_by, 'return_by_name', (select name from public.admins where id = q.return_by), 'return_at', q.return_at,
          'return_review_note', q.return_review_note, 'original_to_date', q.original_to_date, 'original_units', q.original_units,
          'can_review', q.return_status = 'pending' and (q.return_by <> me or sup), 'can_cancel', q.return_status = 'pending' and (q.return_by = me or sup))
          order by (q.return_status = 'pending') desc, q.to_date desc)
        from clinic_people.requests q join clinic_people.people pe on pe.id = q.person_id
       where q.kind = 'leave' and q.status = 'approved' and clinic_people.visible(q.person_id)
         and (q.return_status = 'pending' or q.to_date >= today - 31)), '[]'::jsonb));
  end if;

  select * into r from clinic_people.requests where id = nullif(p_payload->>'id', '')::uuid for update;
  if not found or r.kind <> 'leave' or not clinic_people.visible(r.person_id) then raise exception 'الإجازة مش موجودة'; end if;

  if p_action = 'request' then
    if r.status <> 'approved' then raise exception 'رجع بدري بيتسجل على إجازة معتمدة بس'; end if;
    if r.return_status = 'pending' then raise exception 'فيه طلب رجوع مستني على الإجازة دي'; end if;
    v_ret := nullif(p_payload->>'return_date', '')::date;
    if v_ret is null or v_ret <= r.from_date or v_ret > r.to_date then
      raise exception 'يوم الرجوع لازم يكون بعد أول يوم في الإجازة (%) ولحد آخر يوم فيها (%)', r.from_date, r.to_date; end if;
    if length(v_note) < 3 then raise exception 'اكتب سبب الرجوع'; end if;
    v_max := least(r.units, (r.to_date - v_ret + 1)::numeric);
    v_back := coalesce(nullif(p_payload->>'units_back', '')::numeric, v_max);
    if v_back < 0 or v_back > v_max or r.units - v_back > (v_ret - r.from_date)::numeric then
      raise exception 'الأيام اللي ترجع للرصيد من % لـ %', greatest(r.units - (v_ret - r.from_date), 0), v_max; end if;
    update clinic_people.requests set return_date = v_ret, return_units_back = v_back, return_reason = left(v_note, 500), return_status = 'pending',
           return_by = me, return_at = now(), return_reviewed_by = null, return_review_note = null, return_refund_id = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_request', r.id, jsonb_build_object('to_date', r.to_date, 'units', r.units),
            jsonb_build_object('return_date', v_ret, 'units_back', v_back, 'reason', left(v_note, 500), 'super_admin', sup));
    if sup then
      res := clinic_people.leave_return_apply(r.id, me, 'سوبر أدمن — اعتماد مباشر');
      return res || jsonb_build_object('status', 'approved');
    end if;
    return jsonb_build_object('id', r.id, 'status', 'pending', 'return_date', v_ret, 'units_back', v_back);

  elsif p_action = 'review' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by = me and not sup then raise exception 'طلب الرجوع محتاج حد تاني من الموارد البشرية يعتمده'; end if;
    if p_payload->>'decision' not in ('approved', 'rejected') then raise exception 'اختار اعتماد أو رفض'; end if;
    if p_payload->>'decision' = 'rejected' and length(v_note) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if p_payload->>'decision' = 'approved' then
      return clinic_people.leave_return_apply(r.id, me, nullif(left(v_note, 500), '')) || jsonb_build_object('status', 'approved');
    end if;
    update clinic_people.requests set return_status = 'rejected', return_reviewed_by = me, return_review_note = left(v_note, 500) where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_reject', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back), jsonb_build_object('note', left(v_note, 500)));
    return jsonb_build_object('id', r.id, 'status', 'rejected');

  elsif p_action = 'cancel' then
    if r.return_status is distinct from 'pending' then raise exception 'مفيش طلب رجوع مستني على الإجازة دي'; end if;
    if r.return_by <> me and not sup then raise exception 'اللي سجّل طلب الرجوع بس اللي يلغيه'; end if;
    update clinic_people.requests set return_date = null, return_units_back = null, return_reason = null, return_status = null, return_by = null, return_at = null
     where id = r.id;
    insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
    values (me, 'leave_return_cancel', r.id, jsonb_build_object('return_date', r.return_date, 'units_back', r.return_units_back, 'reason', r.return_reason), '{}'::jsonb);
    return jsonb_build_object('id', r.id, 'status', 'cancelled');
  end if;
  raise exception 'إجراء غير معروف';
end $$;

revoke all on function clinic_people.leave_unpaid_days(date, date, numeric, date), clinic_people.leave_return_apply(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.hr_leave_return(text, jsonb) from public, anon;
grant execute on function public.hr_leave_return(text, jsonb) to authenticated;
commit;
