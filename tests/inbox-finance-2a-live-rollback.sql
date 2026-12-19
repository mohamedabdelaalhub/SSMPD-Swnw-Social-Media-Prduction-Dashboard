-- Live dry-run of 20261219370000_inbox_finance_2a (finance batch 2a in «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK: nothing kept.
-- Actors are THROWAWAY rows (rolled back): a super_admin (decides every one of the seven) and a page_manager (no finance access). Nothing
-- else is written. Checks: the body applies; as the super admin every pending row of the seven tables is listed with its source, id, rpc and
-- action (count per source = the table's pending count; inter-branch ≤, it also needs both branches visible); no row is the super admin's
-- own; the orange count grows by exactly the new rows; nothing new for the page_manager; the previous body still answers the same as before;
-- the rollback block (verbatim) restores the previous inbox. No names printed.
begin;
set local statement_timeout = '60s';
create temp table f2_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table f2_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare su uuid := gen_random_uuid(); pu uuid := gen_random_uuid(); sa uuid; pa uuid;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su, 'authenticated', 'authenticated', 'f2-su-dryrun-' || left(su::text, 8) || '@invalid.test', now(), now()),
    (pu, 'authenticated', 'authenticated', 'f2-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su, 'f2-su-dryrun-' || left(su::text, 8) || '@invalid.test', 'تجربة مراجعة (rollback)', 'super_admin', true),
    (pu, 'f2-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true);
  select id into sa from public.admins where user_id = su;
  select id into pa from public.admins where user_id = pu;
  insert into f2_ctx values ('sa', sa), ('su', su), ('pa', pa), ('pu', pu),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
-- the old inbox as the super admin, before the change (claims set as the owner, then role authenticated)
do $old$
declare v jsonb; su text := (select vv from f2_ctx where kk = 'su');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  insert into f2_ctx values ('old_n', jsonb_array_length(coalesce(v->'requests', '[]'::jsonb))), ('old_c', coalesce(v#>>'{counts,requests}', '0'));
end $old$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_fin2a;
revoke all on function clinic_finance.review_inbox_before_fin2a() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_finance_2a wrapper
declare r jsonb := clinic_finance.review_inbox_before_fin2a(); me uuid := public.my_admin_id();
  sup boolean := false; rev boolean; fm boolean; mgr boolean; part jsonb := '[]'::jsonb; x jsonb; n int;
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  rev := coalesce(clinic_finance.allowed('review'), false);
  fm  := public.has_role('financial_manager') or public.has_role('super_admin');
  mgr := fm or public.has_role('general_manager');
  if rev then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'supplier_discount', 'kind', 'supplier_discount', 'id', d.id,
               'amount', d.amount, 'supplier', s.name, 'month', d.month, 'percent', d.percent, 'basis', d.basis, 'reason', nullif(d.note, ''),
               'document_url', nullif(d.document_url, ''), 'at', d.created_at, 'by', (select a.name from public.admins a where a.id = d.created_by),
               'mine', d.created_by = me, 'approve_blocked', null, 'note_required', false,
               'rpc', 'clinic_finance_supplier_discount', 'action', 'review') order by d.created_at), '[]'::jsonb)
        into x
        from clinic_finance.supplier_month_discounts d left join public.inventory_suppliers s on s.id = d.supplier_id
       where d.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'interbranch', 'kind', 'interbranch', 'id', m.id,
               'amount', m.amount, 'from', fb.name, 'to', tb.name, 'from_account', m.from_account, 'to_account', m.to_account,
               'reason', m.reason, 'evidence', m.evidence, 'at', m.requested_at, 'by', (select a.name from public.admins a where a.id = m.requested_by),
               'mine', m.requested_by = me, 'approve_blocked', null, 'note_required', false,
               'rpc', 'clinic_finance_interbranch', 'action', 'approve') order by m.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.interbranch_moves m
        left join public.inventory_branches fb on fb.id = m.from_branch left join public.inventory_branches tb on tb.id = m.to_branch
       where m.status = 'pending' and public.can_see_branch(m.from_branch) and public.can_see_branch(m.to_branch);
      part := part || x;
    exception when others then null; end;
  end if;
  begin
    if coalesce(clinic_finance.float_refill_approver(), false) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'float_refill', 'kind', m.source, 'id', m.id,
               'amount', m.amount, 'float', f.name, 'reason', nullif(m.reason, ''), 'register', rg.name, 'account', m.credit_account,
               'at', m.created_at, 'by', (select a.name from public.admins a where a.id = m.created_by), 'mine', m.created_by = me,
               'approve_blocked', case
                 when m.amount <> f0.target - clinic_finance.float_balance(f0.id) then 'رصيد العهدة اتغيّر من وقت الطلب — اعمل طلب جديد'
                 when m.source in ('shift', 'main') and not exists (select 1 from clinic_finance.shifts s2 where s2.id = m.source_shift_id
                        and s2.status = 'open' and s2.ended_at is null) then 'الوردية اللي هيطلع منها المبلغ اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_drawer_float', 'action', 'refill_decide') order by m.created_at), '[]'::jsonb)
        into x
        from clinic_finance.float_moves m
        join clinic_finance.drawer_floats f on f.id = m.float_id
        cross join lateral (select ff.id, ff.target from clinic_finance.drawer_floats ff where ff.active order by ff.created_at limit 1) f0
        left join clinic_finance.shifts sh on sh.id = m.source_shift_id left join clinic_finance.registers rg on rg.id = sh.register_id
       where m.kind = 'refill' and m.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
  if mgr then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'platform_audit', 'kind', 'platform_audit', 'id', au.id,
               'amount', au.agreed, 'party', coalesce(pt.name, au.party), 'from_month', au.from_month, 'to_month', au.to_month,
               'ours', au.ours, 'theirs', au.theirs, 'theirs_ref', au.theirs_ref, 'cases', au.cases, 'reason', au.reason,
               'at', au.created_at, 'by', (select a.name from public.admins a where a.id = au.created_by), 'mine', au.created_by = me,
               'approve_blocked', null, 'note_required', false, 'rpc', 'clinic_finance_month_end', 'action', 'audit_review') order by au.created_at), '[]'::jsonb)
        into x
        from clinic_finance.platform_audits au left join clinic_finance.month_end_parties pt on pt.key = au.party
       where au.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'partner_move', 'kind', mv.kind, 'id', mv.id,
               'amount', mv.amount, 'partner', p.name, 'method', mv.method, 'reference', mv.reference, 'reason', mv.reason,
               'at', mv.created_at, 'by', (select a.name from public.admins a where a.id = mv.created_by), 'mine', mv.created_by = me,
               'approve_blocked', case when mv.method = 'cash' and not exists (select 1 from clinic_finance.shifts s2 where s2.id = mv.shift_id
                                         and s2.status = 'open' and s2.ended_at is null)
                                       then 'وردية الخزينة الرئيسية اتقفلت — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_partner', 'action', 'review') order by mv.created_at), '[]'::jsonb)
        into x
        from clinic_finance.partner_moves mv left join clinic_finance.partners p on p.id = mv.partner_id
       where mv.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if fm then
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'employee_debt', 'kind', e.kind, 'id', e.id,
               'amount', e.amount, 'employee', e.person_name, 'months', e.months, 'first_month', e.first_month, 'reason', e.reason,
               'at', e.requested_at, 'by', (select a.name from public.admins a where a.id = e.requested_by), 'mine', e.requested_by = me,
               'approve_blocked', case when e.invoice_id is null and e.visit_id is not null and not exists (select 1 from clinic_reception.invoices i
                                         where i.visit_id = e.visit_id and i.kind = 'service')
                                       then 'الزيارة لسه ما اتنفذتش — الموافقة بعد «تنفيذ»' end,
               'note_required', false, 'rpc', 'clinic_finance_employee_debt', 'action', 'review') order by e.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.employee_debts e
       where e.status = 'pending';
      part := part || x;
    exception when others then null; end;
    begin
      select coalesce(jsonb_agg(jsonb_build_object('source', 'debt_change', 'kind', c.kind, 'id', c.id,
               'amount', e.amount, 'employee', e.person_name, 'before', c.before_schedule, 'after', c.after_schedule, 'reason', c.reason,
               'at', c.requested_at, 'by', (select a.name from public.admins a where a.id = c.requested_by), 'mine', c.requested_by = me,
               'approve_blocked', case when clinic_finance.employee_debt_open_schedule(c.debt_id) is distinct from c.before_schedule
                                       then 'جدول الأقساط اتغيّر من وقت الطلب — ارفضه واعمل طلب جديد' end,
               'note_required', false, 'rpc', 'clinic_finance_employee_debt_change', 'action', 'review') order by c.requested_at), '[]'::jsonb)
        into x
        from clinic_finance.employee_debt_changes c join clinic_finance.employee_debts e on e.id = c.debt_id
       where c.status = 'pending';
      part := part || x;
    exception when others then null; end;
  end if;
  if jsonb_array_length(part) = 0 then return r; end if;
  select count(*) into n from jsonb_array_elements(part) e where not coalesce((e->>'mine')::boolean, false);
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || part);
  r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
  r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
insert into f2_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_fin2a()') is not null, '');
do $chk$
declare su text := (select vv from f2_ctx where kk = 'su'); pu text := (select vv from f2_ctx where kk = 'pu');
  v jsonb; vp jsonb; src text; got int; want int; bad int; ok_all boolean := true; det text := ''; n_new int; mine_n int; c_new int;
  srcs text[] := array['supplier_discount', 'float_refill', 'platform_audit', 'partner_move', 'employee_debt', 'debt_change', 'interbranch'];
  q text[] := array[
    'select count(*) from clinic_finance.supplier_month_discounts where status = ''pending''',
    'select count(*) from clinic_finance.float_moves where kind = ''refill'' and status = ''pending''',
    'select count(*) from clinic_finance.platform_audits where status = ''pending''',
    'select count(*) from clinic_finance.partner_moves where status = ''pending''',
    'select count(*) from clinic_finance.employee_debts where status = ''pending''',
    'select count(*) from clinic_finance.employee_debt_changes c join clinic_finance.employee_debts e on e.id = c.debt_id where c.status = ''pending''',
    'select count(*) from clinic_finance.interbranch_moves where status = ''pending'''];
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. array_length(srcs, 1) loop
    src := srcs[i];
    begin execute q[i] into want; exception when others then want := 0; end;
    select count(*) into got from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = src;
    det := det || src || ' ' || got || '/' || want || '; ';
    if (src = 'interbranch' and got > want) or (src <> 'interbranch' and got <> want) then ok_all := false; end if;
  end loop;
  insert into f2_res(chk, ok, detail) values ('01 super admin sees every pending row of the seven', ok_all, det);
  select count(*) into bad from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e
   where e->>'source' = any(srcs) and (e->>'id' is null or e->>'rpc' is null or e->>'action' is null or e->>'mine' is null);
  insert into f2_res(chk, ok, detail) values ('02 every new row carries id + rpc + action + mine', bad = 0, bad || ' bad');
  select count(*), count(*) filter (where (e->>'mine')::boolean) into n_new, mine_n
    from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  c_new := coalesce((v#>>'{counts,requests}')::int, 0);
  insert into f2_res(chk, ok, detail) values ('03 list and orange count grow by the new rows',
    jsonb_array_length(coalesce(v->'requests', '[]'::jsonb)) = (select vv::int from f2_ctx where kk = 'old_n') + n_new
    and c_new = (select vv::int from f2_ctx where kk = 'old_c') + n_new - mine_n and mine_n = 0,
    'new=' || n_new || ' mine=' || mine_n || ' count ' || (select vv from f2_ctx where kk = 'old_c') || '→' || c_new);
  select count(*) into bad from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into f2_res(chk, ok, detail) values ('04 nothing new for the page_manager', bad = 0, bad || ' rows');
end $chk$;
savepoint rb;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_fin2a() set schema public;
alter function public.review_inbox_before_fin2a() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
insert into f2_res(chk, ok, detail) values ('05 rollback block restores the previous inbox exactly',
  to_regprocedure('clinic_finance.review_inbox_before_fin2a()') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from f2_ctx where kk = 'inbox_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute'), '');
rollback to savepoint rb;
select chk, ok, detail from f2_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from f2_res
order by 1;
rollback;
