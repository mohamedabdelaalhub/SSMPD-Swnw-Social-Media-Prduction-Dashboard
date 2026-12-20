-- 20261220020000 — «للمراجعة النهاردة» (orange button), batch 5a (HR). Owner standing rule 2026-12-19 (typed in the main chat, relayed by
-- Main 10): «الاورنج انا عايز اي طلب يتعمل يوصل للي المفروض يعتمده في الزرار الاورنج». Five HR requests that wait for an approver are added to
-- the «requests» group, each decided by its EXISTING RPC (no new write path), visible only to the people that RPC lets decide:
--   hr_request    — clinic_people.requests pending (leave / permission / training / advance note / overtime note / holiday_comp / leave_credit)
--                   → hr_command('request_review', {id, decision, review_note}); clinic_people.manage() (HR / super / GM), maker ≠ checker
--   hr_mission    — external missions: pending (kind 'mission') → hr_mission('review'), and approved missions whose travel hours wait
--                   (kind 'travel') → hr_mission('travel_review'); clinic_people.overtime_can_review(person) (HR or the direct manager)
--   hr_attendance — attendance waiting for review: one row per manual line → hr_command('attendance_review'), one row per imported file
--                   → hr_payroll_command('attendance_import_review', {id: import}); clinic_people.manage()
--   hr_overtime   — clinic_people.overtime_requests pending → hr_overtime('review', {id, approve, note}); overtime_can_review(person)
--   hr_swap       — clinic_people.shift_swaps pending_manager → hr_shift_swap_command('approve'|'reject', {id, note}); manage(), not the
--                   requester nor the colleague who accepted
-- mine = the maker or the employee himself → no buttons, not counted. approve_blocked = the RPC would refuse approval (overlapping approved
-- leave, a leave over balance / out of rule for a non-owner-level reviewer, a swap conflict or no valid credit day, overtime tied to a task
-- that needs the expected time from its own screen) → only «رفض». No money here (salary items come in 5b).
-- Same audience as the rest of the inbox (the base gate is unchanged). Each part sits in its own begin … exception block. Wrapper by rename
-- (old body → clinic_finance.review_inbox_before_hr5a, still called first) + one read-only helper. Read-only; no data touched.
-- Rollback: supabase/rollbacks/20261220020000_inbox_hr_5a.rollback.sql — Live dry-run: tests/inbox-hr-5a-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_hr5a()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null then raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_hr5a;
revoke all on function clinic_finance.review_inbox_before_hr5a() from public, anon, authenticated;

-- why approving would be refused (the RPC's own checks), never raising
create function clinic_finance.inbox5a_block(p_source text, p_id uuid) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text; q clinic_people.requests; s clinic_people.shift_swaps; bal numeric; owner boolean;
begin
  begin
    if p_source in ('hr_request', 'hr_mission') then
      select * into q from clinic_people.requests where id = p_id;
      if not found then return null; end if;
      if q.kind in ('leave', 'mission') and q.status = 'pending' and exists (select 1 from clinic_people.requests x where x.person_id = q.person_id and x.kind = 'leave'
           and x.status = 'approved' and x.id <> q.id and daterange(x.from_date, x.to_date, '[]') && daterange(q.from_date, q.to_date, '[]')) then
        return case when q.kind = 'mission' then 'الموظف عنده إجازة معتمدة في الفترة دي' else 'توجد إجازة متداخلة' end;
      end if;
      if q.kind = 'leave' and q.status = 'pending' then
        owner := clinic_people.is_owner_level();
        if not owner and (q.rule_breaks && array['sick_retroactive', 'no_certificate', 'excused']
             or (q.leave_type = 'sick' and (q.certificate_url is null or q.certificate_at > q.created_at + interval '48 hours'))) then
          return 'طلب خارج القواعد — محتاج اعتماد المدير العام أو السوبر أدمن';
        end if;
        if q.leave_type <> 'excused' then
          select clinic_people.leave_allowance(extract(year from q.from_date)::int)
                 + coalesce(sum(case when x.kind = 'leave_credit' then x.units when x.kind = 'leave' and x.leave_type <> 'excused' then -x.units else 0 end), 0)
            into bal from clinic_people.requests x
           where x.person_id = q.person_id and x.status = 'approved' and extract(year from x.from_date) = extract(year from q.from_date);
          if bal < q.units and not owner then return 'الطلب أكتر من رصيد الإجازات — محتاج اعتماد المدير العام أو السوبر أدمن'; end if;
        end if;
      end if;
    elsif p_source = 'hr_swap' then
      select * into s from clinic_people.shift_swaps where id = p_id;
      if not found then return null; end if;
      if clinic_people.swap_conflict(s) then return 'يوجد تبديل آخر لنفس الشخص في نفس اليوم — راجعه من شاشة التبديلات'; end if;
      if s.kind = 'credit_use' and clinic_people.credit_available(s.requester_id, s.day_a) is null then return 'لا يوجد يوم بديل صالح لهذا التاريخ'; end if;
      perform 1 from clinic_people.swap_plan(s);
    elsif p_source = 'hr_overtime' then
      select case when o.task_id is not null then 'مرتبطة بمهمة — حدّد الوقت المتوقع من شاشة الساعات الإضافية' end into t
        from clinic_people.overtime_requests o where o.id = p_id;
    end if;
  exception when others then
    t := case when p_source = 'hr_swap' then 'جدول الورديات اتغيّر — راجع الطلب من شاشة التبديلات' end;
  end;
  return t;
end $$;
revoke all on function clinic_finance.inbox5a_block(text, uuid) from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_hr_5a wrapper
declare r jsonb := clinic_finance.review_inbox_before_hr5a(); me uuid := public.my_admin_id();
  sup boolean := false; hr boolean := false; part jsonb := '[]'::jsonb; x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  begin execute 'select clinic_people.manage()' into hr; exception when others then hr := false; end;
  hr := coalesce(hr, false);
  -- leave / permission / other HR requests (single HR review)
  begin
    if hr then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_request', 'kind', q.kind, 'id', q.id, 'amount', null,
               'person', p.full_name, 'department', nullif(p.department, ''), 'leave_type', q.leave_type,
               'from', q.from_date, 'to', q.to_date, 'units', q.units, 'rule_breaks', to_jsonb(q.rule_breaks),
               'by', (select a.name from public.admins a where a.id = q.created_by), 'at', q.created_at, 'reason', q.note,
               'mine', q.created_by = me or p.admin_id is not distinct from me, 'approve_blocked', clinic_finance.inbox5a_block('hr_request', q.id),
               'note_required', true, 'rpc', 'hr_command', 'action', 'request_review') order by q.created_at), '[]'::jsonb)
        into x
        from clinic_people.requests q join clinic_people.people p on p.id = q.person_id
       where q.status = 'pending' and q.kind <> 'mission';
      part := part || x;
    end if;
  exception when others then null; end;
  -- external missions and their travel hours (HR or the direct manager)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_mission', 'kind', case when q.status = 'pending' then 'mission' else 'travel' end, 'id', q.id, 'amount', null,
             'person', p.full_name, 'department', nullif(p.department, ''), 'from', q.from_date, 'to', q.to_date,
             'from_time', q.from_time, 'to_time', q.to_time, 'place', q.place, 'travel_minutes', q.travel_minutes,
             'by', (select a.name from public.admins a where a.id = q.created_by), 'at', q.created_at,
             'reason', case when q.status = 'pending' then q.note else coalesce(q.travel_note, q.note) end,
             'mine', p.admin_id is not distinct from me or (q.status = 'pending' and q.created_by = me),
             'approve_blocked', case when q.status = 'pending' then clinic_finance.inbox5a_block('hr_mission', q.id) end,
             'note_required', true, 'rpc', 'hr_mission', 'action', case when q.status = 'pending' then 'review' else 'travel_review' end) order by q.created_at), '[]'::jsonb)
      into x
      from clinic_people.requests q join clinic_people.people p on p.id = q.person_id
     where q.kind = 'mission' and (q.status = 'pending' or (q.status = 'approved' and q.travel_status = 'pending'))
       and clinic_people.overtime_can_review(q.person_id);
    part := part || x;
  exception when others then null; end;
  -- attendance waiting for review: manual lines one by one, imported files as one row each
  begin
    if hr then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_attendance', 'kind', 'manual', 'id', t.id, 'amount', null,
               'person', p.full_name, 'department', nullif(p.department, ''), 'day', t.day,
               'scheduled_start', t.scheduled_start, 'scheduled_end', t.scheduled_end, 'actual_start', t.actual_start, 'actual_end', t.actual_end,
               'by', (select a.name from public.admins a where a.id = t.created_by), 'at', t.day, 'reason', nullif(t.note, ''),
               'mine', t.created_by = me or p.admin_id is not distinct from me, 'approve_blocked', null,
               'note_required', true, 'rpc', 'hr_command', 'action', 'attendance_review') order by t.day), '[]'::jsonb)
        into x
        from clinic_people.attendance t join clinic_people.people p on p.id = t.person_id
       where t.status = 'pending' and t.source_import_id is null;
      part := part || x;
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_attendance', 'kind', 'import', 'id', i.id, 'amount', null,
               'file', i.filename, 'rows', g.n, 'people', g.people, 'absent', g.absent, 'from', g.d1, 'to', g.d2,
               'by', (select a.name from public.admins a where a.id = i.created_by), 'at', i.created_at, 'reason', null,
               'mine', i.created_by = me or g.mine_rows > 0, 'approve_blocked', null,
               'note_required', true, 'rpc', 'hr_payroll_command', 'action', 'attendance_import_review') order by i.created_at), '[]'::jsonb)
        into x
        from clinic_people.imports i
        join (select t.source_import_id, count(*) n, count(distinct t.person_id) people, count(*) filter (where t.actual_start is null) absent,
                     min(t.day) d1, max(t.day) d2, count(*) filter (where t.created_by = me) mine_rows
                from clinic_people.attendance t where t.status = 'pending' and t.source_import_id is not null group by t.source_import_id) g
          on g.source_import_id = i.id;
      part := part || x;
    end if;
  exception when others then null; end;
  -- overtime (HR or the direct manager, never the employee himself)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_overtime', 'kind', 'overtime', 'id', o.id, 'amount', null,
             'person', p.full_name, 'department', nullif(p.department, ''), 'day', o.day, 'minutes', o.minutes,
             'task', (select k.title from public.tasks k where k.id = o.task_id),
             'by', (select a.name from public.admins a where a.id = o.created_by), 'at', o.created_at, 'reason', o.reason,
             'mine', o.created_by = me or p.admin_id is not distinct from me, 'approve_blocked', clinic_finance.inbox5a_block('hr_overtime', o.id),
             'note_required', true, 'rpc', 'hr_overtime', 'action', 'review') order by o.created_at), '[]'::jsonb)
      into x
      from clinic_people.overtime_requests o join clinic_people.people p on p.id = o.person_id
     where o.status = 'pending' and clinic_people.overtime_can_review(o.person_id);
    part := part || x;
  exception when others then null; end;
  -- shift swaps waiting for the HR decision (after the colleague accepted)
  begin
    if hr then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'hr_swap', 'kind', s.kind, 'id', s.id, 'amount', null,
               'person', rq.full_name, 'partner', pa.full_name, 'department', nullif(rq.department, ''), 'day_a', s.day_a, 'day_b', s.day_b,
               'emergency', s.emergency, 'partner_note', nullif(s.partner_note, ''),
               'by', (select a.name from public.admins a where a.id = s.created_by), 'at', coalesce(s.partner_at, s.created_at), 'reason', nullif(s.note, ''),
               'mine', s.created_by = me or s.partner_by is not distinct from me or rq.admin_id is not distinct from me or pa.admin_id is not distinct from me,
               'approve_blocked', clinic_finance.inbox5a_block('hr_swap', s.id),
               'note_required', true, 'rpc', 'hr_shift_swap_command', 'action', 'approve') order by s.created_at), '[]'::jsonb)
        into x
        from clinic_people.shift_swaps s join clinic_people.people rq on rq.id = s.requester_id left join clinic_people.people pa on pa.id = s.partner_id
       where s.status = 'pending_manager';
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
