-- Live dry-run of 20261220020000_inbox_hr_5a (HR in «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK: nothing kept.
-- Actors are THROWAWAY rows (rolled back): a super_admin (checker), a financial_manager (maker) and a page_manager.
-- 00 the body applies · 01 as the super admin every pending HR row the RPCs let him decide is listed (per source = the table's pending count
-- with the RPC's own filters; imported attendance = one row per file) with source, id, rpc, action · 02 the orange count grows by exactly the
-- not-mine new rows · 03 nothing new for the page_manager · 04 the previous body still answers the same · 05 the rollback block (verbatim)
-- restores the previous inbox. 06–10 six THROWAWAY pending rows dated 2099 made by the throwaway financial_manager on existing active
-- employees used only as foreign keys (a training request, an external mission, a manual attendance line, an imported attendance file with one
-- line, an overtime request, a same-day shift swap already accepted by the colleague): the super admin sees each with the right rpc/action,
-- the maker never as decidable, the page_manager never; then the super admin decides each with exactly the arguments the button sends — the
-- training request and the manual attendance are APPROVED (no balance, no stock, no money), the mission, the imported file, the overtime and
-- the swap are REJECTED (approving would change the schedule / payroll) — all leave the list and the count drops. No names printed.
begin;
set local statement_timeout = '60s';
create temp table h5_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table h5_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare su uuid := gen_random_uuid(); pu uuid := gen_random_uuid(); mu uuid := gen_random_uuid();
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su, 'authenticated', 'authenticated', 'h5-su-dryrun-' || left(su::text, 8) || '@invalid.test', now(), now()),
    (pu, 'authenticated', 'authenticated', 'h5-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', now(), now()),
    (mu, 'authenticated', 'authenticated', 'h5-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su, 'h5-su-dryrun-' || left(su::text, 8) || '@invalid.test', 'تجربة مراجعة (rollback)', 'super_admin', true),
    (pu, 'h5-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true),
    (mu, 'h5-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', 'تجربة مالية (rollback)', 'financial_manager', true);
  insert into h5_ctx values ('su', su), ('pu', pu), ('mu', mu), ('ma', (select id from public.admins where user_id = mu)),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
do $old$
declare v jsonb; su text := (select vv from h5_ctx where kk = 'su');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  insert into h5_ctx values ('old_v', v::text);
end $old$;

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
insert into h5_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_hr5a()') is not null, '');
do $chk$
declare su text := (select vv from h5_ctx where kk = 'su'); pu text := (select vv from h5_ctx where kk = 'pu'); old jsonb := (select vv::jsonb from h5_ctx where kk = 'old_v');
  v jsonb; vp jsonb; vb jsonb; src text; got int; want int; ok_all boolean := true; det text := ''; n_new int; mine_n int; bad int;
  srcs text[] := array['hr_request', 'hr_mission', 'hr_attendance', 'hr_overtime', 'hr_swap'];
  q text[] := array[
    'select count(*) from clinic_people.requests q join clinic_people.people p on p.id = q.person_id where q.status = ''pending'' and q.kind <> ''mission''',
    'select count(*) from clinic_people.requests q join clinic_people.people p on p.id = q.person_id where q.kind = ''mission'' and (q.status = ''pending'' or (q.status = ''approved'' and q.travel_status = ''pending''))',
    'select (select count(*) from clinic_people.attendance t join clinic_people.people p on p.id = t.person_id where t.status = ''pending'' and t.source_import_id is null)
          + (select count(distinct t.source_import_id) from clinic_people.attendance t join clinic_people.imports i on i.id = t.source_import_id where t.status = ''pending'')',
    'select count(*) from clinic_people.overtime_requests o join clinic_people.people p on p.id = o.person_id where o.status = ''pending''',
    'select count(*) from clinic_people.shift_swaps s join clinic_people.people p on p.id = s.requester_id where s.status = ''pending_manager'''];
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  vb := clinic_finance.review_inbox_before_hr5a();   -- same claims, as the owner (authenticated has no USAGE on clinic_finance)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. 5 loop
    src := srcs[i];
    begin execute q[i] into want; exception when others then want := -1; end;
    select count(*) into got from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = src;
    det := det || src || ' ' || got || '/' || want || '; ';
    if got <> want then ok_all := false; end if;
  end loop;
  select count(*) into bad from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e
   where e->>'source' = any(srcs) and (e->>'id' is null or e->>'rpc' is null or e->>'action' is null or e->>'mine' is null or e->>'amount' is not null);
  insert into h5_res(chk, ok, detail) values ('01 super admin sees every pending row of the five (rpc, action, no amount)', ok_all and bad = 0, det || bad || ' bad');
  select count(*), count(*) filter (where (e->>'mine')::boolean) into n_new, mine_n
    from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into h5_res(chk, ok, detail) values ('02 list and orange count grow by the new rows',
    jsonb_array_length(coalesce(v->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb)) + n_new
    and coalesce((v#>>'{counts,requests}')::int, 0) = coalesce((old#>>'{counts,requests}')::int, 0) + n_new - mine_n,
    'new=' || n_new || ' mine=' || mine_n);
  select count(*) into bad from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into h5_res(chk, ok, detail) values ('03 nothing new for the page_manager', bad = 0, bad || ' rows');
  insert into h5_res(chk, ok, detail) values ('04 the previous body answers as before (same rows, same count)',
    jsonb_array_length(coalesce(vb->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb))
    and vb#>>'{counts,requests}' is not distinct from old#>>'{counts,requests}', '');
end $chk$;
-- ===== seeded rows (dated 2099, on existing active employees used only as foreign keys)
do $seed$
declare ma uuid := (select vv::uuid from h5_ctx where kk = 'ma'); p1 uuid; p2 uuid; x uuid; imp uuid; k text; note text := ''; n_ok int := 0;
begin
  select id into p1 from clinic_people.people where status = 'active' order by created_at limit 1;
  select id into p2 from clinic_people.people where status = 'active' and id <> p1 order by created_at limit 1;
  foreach k in array array['request', 'mission', 'att_manual', 'att_import', 'overtime', 'swap'] loop
    begin
      x := null;
      if p1 is null then raise exception 'no active employee'; end if;
      if k = 'request' then
        insert into clinic_people.requests(person_id, kind, from_date, to_date, units, note, created_by)
          values (p1, 'training', date '2099-01-05', date '2099-01-05', 1, 'تجربة اختبار (rollback)', ma) returning id into x;
      elsif k = 'mission' then
        insert into clinic_people.requests(person_id, kind, from_date, to_date, units, note, place, created_by)
          values (p1, 'mission', date '2099-01-07', date '2099-01-07', 1, 'تجربة اختبار (rollback)', 'تجربة (rollback)', ma) returning id into x;
      elsif k = 'att_manual' then
        insert into clinic_people.attendance(person_id, day, scheduled_start, scheduled_end, actual_start, actual_end, note, created_by)
          values (p1, date '2099-01-05', timestamptz '2099-01-05 09:00+02', timestamptz '2099-01-05 17:00+02',
                  timestamptz '2099-01-05 09:00+02', timestamptz '2099-01-05 17:00+02', 'تجربة اختبار (rollback)', ma) returning id into x;
      elsif k = 'att_import' then
        insert into clinic_people.imports(checksum, filename, rows_count, created_by)
          values ('h5-dryrun-' || gen_random_uuid(), 'dryrun.xlsx', 1, ma) returning id into imp;
        insert into clinic_people.attendance(person_id, day, scheduled_start, scheduled_end, actual_start, actual_end, note, created_by, source_import_id)
          values (p1, date '2099-01-06', timestamptz '2099-01-06 09:00+02', timestamptz '2099-01-06 17:00+02',
                  timestamptz '2099-01-06 09:00+02', timestamptz '2099-01-06 17:00+02', 'تجربة اختبار (rollback)', ma, imp);
        x := imp;
      elsif k = 'overtime' then
        insert into clinic_people.overtime_requests(person_id, day, minutes, reason, created_by)
          values (p1, date '2099-01-05', 60, 'تجربة اختبار (rollback)', ma) returning id into x;
      else
        if p2 is null then raise exception 'no second active employee'; end if;
        insert into clinic_people.shift_swaps(kind, requester_id, partner_id, day_a, note, status, created_by, partner_at, partner_note)
          values ('same_day', p1, p2, date '2099-01-08', 'تجربة اختبار (rollback)', 'pending_manager', ma, now(), 'تجربة (rollback)') returning id into x;
      end if;
      insert into h5_ctx values ('id_' || k, x); n_ok := n_ok + 1;
    exception when others then note := note || k || ': ' || left(sqlerrm, 90) || '; '; end;
  end loop;
  insert into h5_res(chk, ok, detail) values ('06 six throwaway pending rows seeded (maker = throwaway financial_manager)', n_ok = 6,
    n_ok || '/6 ' || coalesce(nullif(note, ''), 'ok'));
end $seed$;
do $seen$
declare su text := (select vv from h5_ctx where kk = 'su'); mu text := (select vv from h5_ctx where kk = 'mu'); pu text := (select vv from h5_ctx where kk = 'pu');
  v jsonb; vm jsonb; vp jsonb; e jsonb; k text; ok1 boolean := true; ok2 boolean := true; ok3 boolean := true; d1 text := ''; d2 text := ''; d3 text := '';
  ks text[] := array['request', 'mission', 'att_manual', 'att_import', 'overtime', 'swap'];
  srcs text[] := array['hr_request', 'hr_mission', 'hr_attendance', 'hr_attendance', 'hr_overtime', 'hr_swap'];
  rpcs text[] := array['hr_command', 'hr_mission', 'hr_command', 'hr_payroll_command', 'hr_overtime', 'hr_shift_swap_command'];
  acts text[] := array['request_review', 'review', 'attendance_review', 'attendance_import_review', 'review', 'approve'];
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from h5_ctx where kk like 'id\_%');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mu, true);
  execute 'set local role authenticated';
  vm := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. 6 loop
    k := ks[i];
    if ids->>k is null then continue; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'source' = srcs[i] and q->>'id' = ids->>k;
    if e is null or e->>'rpc' <> rpcs[i] or e->>'action' <> acts[i] or coalesce((e->>'mine')::boolean, true) or e->>'amount' is not null then
      ok1 := false; d1 := d1 || k || ' ' || coalesce(e->>'rpc', 'missing') || '/' || coalesce(e->>'action', '-') || ' mine=' || coalesce(e->>'mine', '-') || '; ';
    else d1 := d1 || k || ' ok' || case when e->>'approve_blocked' is not null then ' (blocked)' else '' end || '; '; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(vm->'requests', '[]'::jsonb)) q where q->>'source' = srcs[i] and q->>'id' = ids->>k;
    if e is not null and not coalesce((e->>'mine')::boolean, false) then ok2 := false; d2 := d2 || k || ' decidable by maker; '; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) q where q->>'id' = ids->>k) then
      ok3 := false; d3 := d3 || k || '; '; end if;
  end loop;
  insert into h5_ctx values ('c_chk', coalesce(v#>>'{counts,requests}', '0'));
  insert into h5_res(chk, ok, detail) values ('07 checker sees each seeded row, not mine, no amount, with the right rpc/action', ok1, d1);
  insert into h5_res(chk, ok, detail) values ('08 maker never gets a decidable seeded row', ok2, coalesce(nullif(d2, ''), 'ok'));
  insert into h5_res(chk, ok, detail) values ('09 page_manager sees none of the seeded rows', ok3, coalesce(nullif(d3, ''), 'ok'));
end $seen$;
do $decide$
declare su text := (select vv from h5_ctx where kk = 'su'); v jsonb; e jsonb; r text; det text := ''; ok_all boolean := true; n_dec int := 0; gone int; n_after int;
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from h5_ctx where kk like 'id\_%'); rows jsonb; ok_dec boolean;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  select coalesce(jsonb_agg(q), '[]'::jsonb) into rows from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q
   where q->>'id' in (select value from jsonb_each_text(ids)) and q->>'source' like 'hr\_%';
  for e in select * from jsonb_array_elements(rows) loop
    begin
      ok_dec := e->>'approve_blocked' is null;
      execute 'set local role authenticated';
      if e->>'source' = 'hr_request' then
        perform public.hr_command('request_review', jsonb_build_object('id', e->>'id', 'decision', case when ok_dec then 'approved' else 'rejected' end,
          'review_note', 'اختبار (rollback)'));
        r := case when ok_dec then 'approved' else 'rejected' end;
      elsif e->>'source' = 'hr_mission' then
        perform public.hr_mission(case when e->>'kind' = 'travel' then 'travel_review' else 'review' end,
          jsonb_build_object('id', e->>'id', 'decision', 'rejected', 'note', 'اختبار رفض (rollback)')); r := 'rejected';
      elsif e->>'source' = 'hr_attendance' and e->>'kind' = 'import' then
        perform public.hr_payroll_command('attendance_import_review', jsonb_build_object('id', e->>'id', 'decision', 'rejected', 'review_note', 'اختبار رفض (rollback)'));
        r := 'rejected';
      elsif e->>'source' = 'hr_attendance' then
        perform public.hr_command('attendance_review', jsonb_build_object('id', e->>'id', 'decision', 'approved', 'review_note', 'اختبار (rollback)')); r := 'approved';
      elsif e->>'source' = 'hr_overtime' then
        perform public.hr_overtime('review', jsonb_build_object('id', e->>'id', 'approve', false, 'note', 'اختبار رفض (rollback)')); r := 'rejected';
      else
        perform public.hr_shift_swap_command('reject', jsonb_build_object('id', e->>'id', 'note', 'اختبار رفض (rollback)')); r := 'rejected';
      end if;
      execute 'reset role';
      n_dec := n_dec + 1;
    exception when others then r := 'refused: ' || left(sqlerrm, 90); ok_all := false; end;
    execute 'reset role';
    det := det || (e->>'source') || '/' || (e->>'kind') || ' ' || r || '; ';
  end loop;
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select count(*) into gone from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'id' in (select value from jsonb_each_text(ids));
  n_after := coalesce((v#>>'{counts,requests}')::int, 0);
  insert into h5_res(chk, ok, detail) values ('10 each seeded row decided by its listed rpc as the checker; all gone, count drops by that many',
    ok_all and n_dec = jsonb_array_length(rows) and n_dec = 6 and gone = 0 and n_after = (select vv::int from h5_ctx where kk = 'c_chk') - n_dec,
    det || 'decided ' || n_dec || ' count ' || (select vv from h5_ctx where kk = 'c_chk') || '→' || n_after);
end $decide$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
drop function clinic_finance.inbox5a_block(text, uuid);
alter function clinic_finance.review_inbox_before_hr5a() set schema public;
alter function public.review_inbox_before_hr5a() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
insert into h5_res(chk, ok, detail) values ('05 rollback block restores the previous inbox exactly',
  to_regprocedure('clinic_finance.review_inbox_before_hr5a()') is null and to_regprocedure('clinic_finance.inbox5a_block(text,uuid)') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from h5_ctx where kk = 'inbox_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute'), '');
select chk, ok, detail from h5_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from h5_res
order by 1;
rollback;
