-- 20261220030000 — «للمراجعة النهاردة» (orange button), batch 5b (HR money items). Owner standing rule 2026-12-19 (typed in the main chat,
-- relayed by Main 10): «الاورنج انا عايز اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار الاورنج». Five HR items that wait for an approver are
-- added to the «requests» group, each decided by its EXISTING RPC (no new write path), visible only to the people that RPC lets decide:
--   hr_pay_adjustment — clinic_people.pay_adjustments pending (bonus / deduction / commission) → hr_payroll_command('adjustment_review',
--                       {id, decision, review_note}); clinic_people.manage(), maker ≠ checker. amount = the item.
--   hr_pay_rule       — clinic_people.pay_rules pending → hr_payroll_command('rule_review', {id, decision, review_note}); manage(), maker ≠ checker
--   hr_leave_return   — approved leaves with a pending early return → hr_leave_return('review', {id, decision, note}); manage() + visible(person),
--                       not the one who asked (a super admin may)
--   hr_offboarding    — final settlements with the sheet ready → hr_offboarding_command('approve', {id, revision}) / ('return_sheet', {id, note});
--                       clinic_finance.allowed('review'), not the one who opened the case nor the one who prepared the sheet. amount = net.
--   staff_commit      — proposed commitment deductions (public.staff_commitment_events) → staff_commitment_decide(event, 'approve'|'reject',
--                       {note, confirm_over_cap}); staff_targets_can_manage(), not the employee himself. amount = days × the day value;
--                       over_cap = the month's cap would be passed (the button then confirms it, as the targets screen does).
-- mine = the maker / the employee himself → no buttons, not counted. approve_blocked = the RPC would refuse approval (replaced rule no longer
-- approved, overlapping approved rule, unresolved custody / no published settlement text, no day value in the pay rule) → only «رفض».
-- Same audience as the rest of the inbox (the base gate is unchanged). Each part sits in its own begin … exception block. Wrapper by rename
-- (old body → clinic_finance.review_inbox_before_hr5b, still called first) + one read-only helper. Read-only; no data touched.
-- Rollback: supabase/rollbacks/20261220030000_inbox_hr_5b.rollback.sql — Live dry-run: tests/inbox-hr-5b-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_hr5b()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_hr5b;
revoke all on function clinic_finance.review_inbox_before_hr5b() from public, anon, authenticated;

-- why approving would be refused (the RPC's own checks), never raising
create function clinic_finance.inbox5b_block(p_source text, p_id uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text; r clinic_people.pay_rules; o clinic_people.pay_rules; e public.staff_commitment_events; val numeric;
begin
  begin
    if p_source = 'hr_pay_rule' then
      select * into r from clinic_people.pay_rules where id = p_id;
      if not found then return null; end if;
      if r.supersedes is not null then
        select * into o from clinic_people.pay_rules where id = r.supersedes;
        if not found or o.status <> 'approved' or o.person_id <> r.person_id then return 'القاعدة المستبدلة لم تعد معتمدة — أعد إنشاء القاعدة'; end if;
      end if;
      if exists (select 1 from clinic_people.pay_rules x where x.person_id = r.person_id and x.status = 'approved' and x.id is distinct from r.supersedes
                   and daterange(x.valid_from, x.valid_to, '[]') && daterange(r.valid_from, r.valid_to, '[]')) then
        return 'توجد قواعد أجر متداخلة — راجع فترات السريان';
      end if;
    elsif p_source = 'hr_offboarding' then
      if exists (select 1 from clinic_people.offboarding_lines where case_id = p_id and resolution = 'pending') then
        return 'عالج كل العهد والمستندات (تسليم أو خصم أو تنازل) قبل الاعتماد';
      end if;
      if not exists (select 1 from clinic_people.offboarding_templates where kind = 'settlement' and status = 'published') then
        return 'لا يوجد نص منشور للمخالصة';
      end if;
    elsif p_source = 'staff_commit' then
      select * into e from public.staff_commitment_events where id = p_id;
      if not found then return null; end if;
      val := public.staff_day_deduction_value(e.person_id, e.to_day);
      if coalesce(val, 0) <= 0 then return 'الموظف ليس له قيمة يوم غياب في قاعدة الأجر — حددها من الموارد البشرية أولًا'; end if;
    end if;
  exception when others then t := null; end;
  return t;
end $$;
revoke all on function clinic_finance.inbox5b_block(text, uuid) from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_hr_5b wrapper
declare r jsonb := clinic_finance.review_inbox_before_hr5b(); me uuid := public.my_admin_id();
  sup boolean := false; hr boolean := false; su boolean := false; rev boolean := false; tgt boolean := false; part jsonb := '[]'::jsonb; x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  begin execute 'select clinic_people.manage()' into hr; exception when others then hr := false; end;
  begin execute 'select public.is_super()' into su; exception when others then su := false; end;
  begin execute 'select clinic_finance.allowed(''review'')' into rev; exception when others then rev := false; end;
  begin execute 'select public.staff_targets_can_manage()' into tgt; exception when others then tgt := false; end;
  hr := coalesce(hr, false); su := coalesce(su, false); rev := coalesce(rev, false); tgt := coalesce(tgt, false);
  -- salary items (bonus / deduction / commission)
  begin
    if hr then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_pay_adjustment', 'kind', a.kind, 'id', a.id, 'amount', a.amount,
               'person', p.full_name, 'department', nullif(p.department, ''), 'month', a.month, 'reference', a.reference,
               'by', (select ad.name from public.admins ad where ad.id = a.created_by), 'at', null, 'reason', a.note,
               'mine', a.created_by = me or p.admin_id is not distinct from me, 'approve_blocked', null,
               'note_required', true, 'rpc', 'hr_payroll_command', 'action', 'adjustment_review') order by a.month, a.reference), '[]'::jsonb)
        into x
        from clinic_people.pay_adjustments a join clinic_people.people p on p.id = a.person_id
       where a.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
  -- pay rules (late minute, absence day, overtime hour)
  begin
    if hr then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_pay_rule', 'kind', case when q.supersedes is null then 'new' else 'replace' end, 'id', q.id, 'amount', null,
               'person', p.full_name, 'department', nullif(p.department, ''), 'from', q.valid_from, 'to', q.valid_to,
               'late_grace', q.late_grace, 'late_minute', q.late_minute, 'absence_day', q.absence_day, 'overtime_hour', q.overtime_hour,
               'guaranteed_minimum', q.guaranteed_minimum,
               'by', (select ad.name from public.admins ad where ad.id = q.created_by), 'at', null, 'reason', q.note,
               'mine', q.created_by = me or p.admin_id is not distinct from me, 'approve_blocked', clinic_finance.inbox5b_block('hr_pay_rule', q.id),
               'note_required', true, 'rpc', 'hr_payroll_command', 'action', 'rule_review') order by q.valid_from), '[]'::jsonb)
        into x
        from clinic_people.pay_rules q join clinic_people.people p on p.id = q.person_id
       where q.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
  -- early return from an approved leave
  begin
    if hr then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_leave_return', 'kind', q.leave_type, 'id', q.id, 'amount', null,
               'person', p.full_name, 'department', nullif(p.department, ''), 'from', q.from_date, 'to', q.to_date,
               'return_date', q.return_date, 'units_back', q.return_units_back,
               'by', (select ad.name from public.admins ad where ad.id = q.return_by), 'at', q.return_at, 'reason', q.return_reason,
               'mine', (q.return_by = me and not su) or p.admin_id is not distinct from me, 'approve_blocked', null,
               'note_required', true, 'rpc', 'hr_leave_return', 'action', 'review') order by q.return_at), '[]'::jsonb)
        into x
        from clinic_people.requests q join clinic_people.people p on p.id = q.person_id
       where q.kind = 'leave' and q.status = 'approved' and q.return_status = 'pending' and clinic_people.visible(q.person_id);
      part := part || x;
    end if;
  exception when others then null; end;
  -- final settlement sheets ready for the finance review
  begin
    if rev then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_offboarding', 'kind', c.reason, 'id', c.id, 'amount', (clinic_people.offboarding_net(c.id)->>'net')::numeric,
               'person', p.full_name, 'department', nullif(p.department, ''), 'last_day', c.last_day, 'revision', c.revision,
               'to_him', (clinic_people.offboarding_net(c.id)->>'to_him')::numeric, 'on_him', (clinic_people.offboarding_net(c.id)->>'on_him')::numeric,
               'by', (select ad.name from public.admins ad where ad.id = c.sheet_by), 'at', c.sheet_at, 'reason', nullif(c.reason_note, ''),
               'mine', c.created_by = me or c.sheet_by is not distinct from me or p.admin_id is not distinct from me,
               'approve_blocked', clinic_finance.inbox5b_block('hr_offboarding', c.id),
               'note_required', true, 'rpc', 'hr_offboarding_command', 'action', 'approve') order by c.sheet_at), '[]'::jsonb)
        into x
        from clinic_people.offboarding_cases c join clinic_people.people p on p.id = c.person_id
       where c.status = 'sheet_ready';
      part := part || x;
    end if;
  exception when others then null; end;
  -- proposed commitment deductions
  begin
    if tgt then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'staff_commit', 'kind', e.kind, 'id', e.id,
               'amount', case when coalesce(v.val, 0) > 0 then round(e.days * v.val, 2) end,
               'person', p.full_name, 'department', nullif(p.department, ''), 'from', e.from_day, 'to', e.to_day, 'days', e.days, 'work_days', e.work_days,
               'over_cap', s.cap is not null and coalesce(u.used, 0) + e.days > s.cap,
               'by', 'الحساب التلقائي للالتزام', 'at', e.created_at, 'reason', null,
               'mine', e.admin_id = me, 'approve_blocked', clinic_finance.inbox5b_block('staff_commit', e.id),
               'note_required', true, 'rpc', 'staff_commitment_decide', 'action', 'approve') order by e.created_at), '[]'::jsonb)
        into x
        from public.staff_commitment_events e join clinic_people.people p on p.id = e.person_id
        cross join lateral (select public.staff_day_deduction_value(e.person_id, e.to_day) val) v
        cross join lateral (select (select st.deduction_cap_days from public.staff_commitment_settings st where st.id) cap) s
        cross join lateral (select sum(o.days) used from public.staff_commitment_events o where o.person_id = e.person_id and o.status = 'approved'
                              and date_trunc('month', o.to_day) = date_trunc('month', e.to_day)) u
       where e.action = 'deduction' and e.status = 'proposed';
      part := part || x;
    end if;
  exception when others then null; end;
  if jsonb_array_length(part) = 0 then return r; end if;
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
commit;
