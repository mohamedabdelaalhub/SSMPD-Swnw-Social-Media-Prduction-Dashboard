-- Live dry-run of 20261220030000_inbox_hr_5b (HR money items in «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK: nothing kept.
-- Actors are THROWAWAY rows (rolled back): a super_admin (checker), a financial_manager (maker) and a page_manager.
-- 00 the body applies · 01 as the super admin every pending row of the five sources the RPCs let him decide is listed (per source = the
-- table's pending count) with source, id, rpc, action · 02 the orange count grows by exactly the not-mine new rows · 03 nothing new for the
-- page_manager · 04 the previous body still answers the same · 05 the rollback block (verbatim) restores the previous inbox.
-- 06–10 five THROWAWAY pending rows dated 2099 made by the throwaway financial_manager on existing active employees used only as foreign keys
-- (a bonus, a pay rule, an approved leave with an early return waiting, a final-settlement sheet ready, a proposed commitment deduction): the
-- super admin sees each with the right rpc/action, the maker never as decidable (the deduction has no maker), the page_manager never; then the
-- super admin decides each with exactly the arguments the button sends — the pay rule is APPROVED unless the inbox says approval is blocked,
-- the bonus, the early return, the settlement («إعادة الكشف») and the deduction are REJECTED — all leave the list and the count drops.
begin;
set local statement_timeout = '60s';
create temp table h6_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table h6_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare su uuid := gen_random_uuid(); pu uuid := gen_random_uuid(); mu uuid := gen_random_uuid();
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su, 'authenticated', 'authenticated', 'h6-su-dryrun-' || left(su::text, 8) || '@invalid.test', now(), now()),
    (pu, 'authenticated', 'authenticated', 'h6-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', now(), now()),
    (mu, 'authenticated', 'authenticated', 'h6-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su, 'h6-su-dryrun-' || left(su::text, 8) || '@invalid.test', 'تجربة مراجعة (rollback)', 'super_admin', true),
    (pu, 'h6-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true),
    (mu, 'h6-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', 'تجربة مالية (rollback)', 'financial_manager', true);
  insert into h6_ctx values ('su', su), ('pu', pu), ('mu', mu), ('ma', (select id from public.admins where user_id = mu)),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
do $old$
declare v jsonb; su text := (select vv from h6_ctx where kk = 'su');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  insert into h6_ctx values ('old_v', v::text);
end $old$;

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
insert into h6_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_hr5b()') is not null, '');
do $chk$
declare su text := (select vv from h6_ctx where kk = 'su'); pu text := (select vv from h6_ctx where kk = 'pu'); old jsonb := (select vv::jsonb from h6_ctx where kk = 'old_v');
  v jsonb; vp jsonb; vb jsonb; src text; got int; want int; ok_all boolean := true; det text := ''; n_new int; mine_n int; bad int;
  srcs text[] := array['hr_pay_adjustment', 'hr_pay_rule', 'hr_leave_return', 'hr_offboarding', 'staff_commit'];
  q text[] := array[
    'select count(*) from clinic_people.pay_adjustments a join clinic_people.people p on p.id = a.person_id where a.status = ''pending''',
    'select count(*) from clinic_people.pay_rules r join clinic_people.people p on p.id = r.person_id where r.status = ''pending''',
    'select count(*) from clinic_people.requests q join clinic_people.people p on p.id = q.person_id where q.kind = ''leave'' and q.status = ''approved'' and q.return_status = ''pending''',
    'select count(*) from clinic_people.offboarding_cases c join clinic_people.people p on p.id = c.person_id where c.status = ''sheet_ready''',
    'select count(*) from public.staff_commitment_events e join clinic_people.people p on p.id = e.person_id where e.action = ''deduction'' and e.status = ''proposed'''];
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  vb := clinic_finance.review_inbox_before_hr5b();   -- same claims, as the owner (authenticated has no USAGE on clinic_finance)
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
   where e->>'source' = any(srcs) and (e->>'id' is null or e->>'rpc' is null or e->>'action' is null or e->>'mine' is null);
  insert into h6_res(chk, ok, detail) values ('01 super admin sees every pending row of the five (rpc, action)', ok_all and bad = 0, det || bad || ' bad');
  select count(*), count(*) filter (where (e->>'mine')::boolean) into n_new, mine_n
    from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into h6_res(chk, ok, detail) values ('02 list and orange count grow by the new rows',
    jsonb_array_length(coalesce(v->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb)) + n_new
    and coalesce((v#>>'{counts,requests}')::int, 0) = coalesce((old#>>'{counts,requests}')::int, 0) + n_new - mine_n,
    'new=' || n_new || ' mine=' || mine_n);
  select count(*) into bad from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into h6_res(chk, ok, detail) values ('03 nothing new for the page_manager', bad = 0, bad || ' rows');
  insert into h6_res(chk, ok, detail) values ('04 the previous body answers as before (same rows, same count)',
    jsonb_array_length(coalesce(vb->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb))
    and vb#>>'{counts,requests}' is not distinct from old#>>'{counts,requests}', '');
end $chk$;
-- ===== seeded rows (dated 2099, on existing active employees used only as foreign keys)
do $seed$
declare ma uuid := (select vv::uuid from h6_ctx where kk = 'ma'); p1 uuid; p2 uuid; p3 uuid; x uuid; k text; note text := ''; n_ok int := 0;
begin
  select id into p1 from clinic_people.people where status = 'active' order by created_at limit 1;
  select p.id into p2 from clinic_people.people p where p.status = 'active'
     and not exists (select 1 from clinic_people.offboarding_cases c where c.person_id = p.id and c.status not in ('completed', 'cancelled')) order by p.created_at limit 1;
  select p.id into p3 from clinic_people.people p join public.admins a on a.id = p.admin_id where p.status = 'active' order by p.created_at limit 1;
  foreach k in array array['adjustment', 'rule', 'leave_return', 'offboarding', 'commit'] loop
    begin
      x := null;
      if p1 is null then raise exception 'no active employee'; end if;
      if k = 'adjustment' then
        insert into clinic_people.pay_adjustments(person_id, month, kind, amount, reference, note, created_by)
          values (p1, date '2099-01-01', 'bonus', 1, 'h6-dryrun-' || gen_random_uuid(), 'تجربة اختبار (rollback)', ma) returning id into x;
      elsif k = 'rule' then
        insert into clinic_people.pay_rules(person_id, valid_from, valid_to, note, created_by)
          values (p1, date '2099-01-01', date '2099-12-31', 'تجربة اختبار (rollback)', ma) returning id into x;
      elsif k = 'leave_return' then
        insert into clinic_people.requests(person_id, kind, leave_type, from_date, to_date, units, note, status, created_by, notice_reason)
          values (p1, 'leave', 'annual', date '2099-02-01', date '2099-02-05', 5, 'تجربة اختبار (rollback)', 'approved', ma, 'تجربة اختبار (rollback)') returning id into x;
        update clinic_people.requests set return_date = date '2099-02-03', return_units_back = 3, return_reason = 'تجربة اختبار (rollback)',
               return_status = 'pending', return_by = ma, return_at = now() where id = x;
      elsif k = 'offboarding' then
        if p2 is null then raise exception 'no employee without an open case'; end if;
        insert into clinic_people.offboarding_cases(person_id, last_day, reason, reason_note, status, sheet_by, sheet_at, created_by)
          values (p2, date '2099-01-31', 'other', 'تجربة اختبار (rollback)', 'sheet_ready', ma, now(), ma) returning id into x;
      else
        if p3 is null then raise exception 'no active employee with a login'; end if;
        insert into public.staff_commitment_events(person_id, admin_id, dept, quarter_start, streak_start, from_day, to_day, work_days, occurrence, kind, action, days, status)
          select p3, p.admin_id, 'reception', date '2099-01-01', date '2099-01-04', date '2099-01-04', date '2099-01-06', 3, 1, 'streak', 'deduction', 1, 'proposed'
            from clinic_people.people p where p.id = p3 returning id into x;
      end if;
      insert into h6_ctx values ('id_' || k, x); n_ok := n_ok + 1;
    exception when others then note := note || k || ': ' || left(sqlerrm, 90) || '; '; end;
  end loop;
  insert into h6_res(chk, ok, detail) values ('06 five throwaway pending rows seeded (maker = throwaway financial_manager)', n_ok = 5,
    n_ok || '/5 ' || coalesce(nullif(note, ''), 'ok'));
end $seed$;
do $seen$
declare su text := (select vv from h6_ctx where kk = 'su'); mu text := (select vv from h6_ctx where kk = 'mu'); pu text := (select vv from h6_ctx where kk = 'pu');
  v jsonb; vm jsonb; vp jsonb; e jsonb; k text; ok1 boolean := true; ok2 boolean := true; ok3 boolean := true; d1 text := ''; d2 text := ''; d3 text := '';
  ks text[] := array['adjustment', 'rule', 'leave_return', 'offboarding', 'commit'];
  srcs text[] := array['hr_pay_adjustment', 'hr_pay_rule', 'hr_leave_return', 'hr_offboarding', 'staff_commit'];
  rpcs text[] := array['hr_payroll_command', 'hr_payroll_command', 'hr_leave_return', 'hr_offboarding_command', 'staff_commitment_decide'];
  acts text[] := array['adjustment_review', 'rule_review', 'review', 'approve', 'approve'];
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from h6_ctx where kk like 'id\_%');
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
  for i in 1 .. 5 loop
    k := ks[i];
    if ids->>k is null then continue; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'source' = srcs[i] and q->>'id' = ids->>k;
    if e is null or e->>'rpc' <> rpcs[i] or e->>'action' <> acts[i] or coalesce((e->>'mine')::boolean, true)
       or (k = 'adjustment' and (e->>'amount')::numeric is distinct from 1) or (k = 'offboarding' and e->>'revision' is null) then
      ok1 := false; d1 := d1 || k || ' ' || coalesce(e->>'rpc', 'missing') || '/' || coalesce(e->>'action', '-') || ' mine=' || coalesce(e->>'mine', '-') || '; ';
    else d1 := d1 || k || ' ok' || case when e->>'approve_blocked' is not null then ' (blocked)' else '' end || '; '; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(vm->'requests', '[]'::jsonb)) q where q->>'source' = srcs[i] and q->>'id' = ids->>k;
    if k <> 'commit' and e is not null and not coalesce((e->>'mine')::boolean, false) then ok2 := false; d2 := d2 || k || ' decidable by maker; '; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) q where q->>'id' = ids->>k) then
      ok3 := false; d3 := d3 || k || '; '; end if;
  end loop;
  insert into h6_ctx values ('c_chk', coalesce(v#>>'{counts,requests}', '0'));
  insert into h6_res(chk, ok, detail) values ('07 checker sees each seeded row, not mine, with the right rpc/action (bonus amount, settlement revision)', ok1, d1);
  insert into h6_res(chk, ok, detail) values ('08 maker never gets a decidable seeded row', ok2, coalesce(nullif(d2, ''), 'ok'));
  insert into h6_res(chk, ok, detail) values ('09 page_manager sees none of the seeded rows', ok3, coalesce(nullif(d3, ''), 'ok'));
end $seen$;
do $decide$
declare su text := (select vv from h6_ctx where kk = 'su'); v jsonb; e jsonb; r text; det text := ''; ok_all boolean := true; n_dec int := 0; gone int; n_after int;
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from h6_ctx where kk like 'id\_%'); rows jsonb; ok_dec boolean;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  select coalesce(jsonb_agg(q), '[]'::jsonb) into rows from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q
   where q->>'id' in (select value from jsonb_each_text(ids))
     and q->>'source' in ('hr_pay_adjustment', 'hr_pay_rule', 'hr_leave_return', 'hr_offboarding', 'staff_commit');
  for e in select * from jsonb_array_elements(rows) loop
    begin
      ok_dec := e->>'approve_blocked' is null;
      execute 'set local role authenticated';
      if e->>'source' = 'hr_pay_adjustment' then
        perform public.hr_payroll_command('adjustment_review', jsonb_build_object('id', e->>'id', 'decision', 'rejected', 'review_note', 'اختبار رفض (rollback)')); r := 'rejected';
      elsif e->>'source' = 'hr_pay_rule' then
        perform public.hr_payroll_command('rule_review', jsonb_build_object('id', e->>'id', 'decision', case when ok_dec then 'approved' else 'rejected' end,
          'review_note', 'اختبار (rollback)'));
        r := case when ok_dec then 'approved' else 'rejected' end;
      elsif e->>'source' = 'hr_leave_return' then
        perform public.hr_leave_return('review', jsonb_build_object('id', e->>'id', 'decision', 'rejected', 'note', 'اختبار رفض (rollback)')); r := 'rejected';
      elsif e->>'source' = 'hr_offboarding' then
        perform public.hr_offboarding_command('return_sheet', jsonb_build_object('id', e->>'id', 'note', 'اختبار إعادة (rollback)')); r := 'returned';
      else
        perform public.staff_commitment_decide((e->>'id')::uuid, 'reject', jsonb_build_object('note', 'اختبار رفض (rollback)', 'confirm_over_cap', coalesce((e->>'over_cap')::boolean, false)));
        r := 'rejected';
      end if;
      execute 'reset role';
      n_dec := n_dec + 1;
    exception when others then r := 'refused: ' || left(sqlerrm, 90); ok_all := false; end;
    execute 'reset role';
    det := det || (e->>'source') || ' ' || r || '; ';
  end loop;
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  select count(*) into gone from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'id' in (select value from jsonb_each_text(ids));
  n_after := coalesce((v#>>'{counts,requests}')::int, 0);
  insert into h6_res(chk, ok, detail) values ('10 each seeded row decided by its listed rpc as the checker; all gone, count drops by that many',
    ok_all and n_dec = jsonb_array_length(rows) and n_dec = 5 and gone = 0 and n_after = (select vv::int from h6_ctx where kk = 'c_chk') - n_dec,
    det || 'decided ' || n_dec || ' count ' || (select vv from h6_ctx where kk = 'c_chk') || '→' || n_after);
end $decide$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
drop function clinic_finance.inbox5b_block(text, uuid);
alter function clinic_finance.review_inbox_before_hr5b() set schema public;
alter function public.review_inbox_before_hr5b() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
insert into h6_res(chk, ok, detail) values ('05 rollback block restores the previous inbox exactly',
  to_regprocedure('clinic_finance.review_inbox_before_hr5b()') is null and to_regprocedure('clinic_finance.inbox5b_block(text,uuid)') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from h6_ctx where kk = 'inbox_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute'), '');
select chk, ok, detail from h6_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from h6_res
order by 1;
rollback;
