-- Live dry-run of 20261219390000_inbox_finance_3 (finance batch 3 — pricing — in «للمراجعة النهاردة») — ONE transaction ending in ROLLBACK:
-- nothing kept. Actors are THROWAWAY rows (rolled back): a super_admin (checker), a financial_manager (maker) and a page_manager.
-- 00 the body applies · 01 as the super admin every pending row of the four tables is listed (count per source = the table's pending
-- count with the RPC's own filters) with source, id, rpc, action · 02 the orange count grows by exactly the not-mine new rows · 03 nothing
-- new for the page_manager · 04 the previous body still answers the same · 05 the rollback block (verbatim) restores the previous inbox.
-- 06–10 one THROWAWAY pending row of each kind (price list, custom package, line discount, waiver term) made by the throwaway
-- financial_manager on existing rows used only as foreign keys (a live workspace's patient / provider / service / open order, a doctor
-- contract): the super admin sees each with the right rpc/action, the maker never as decidable (a price list has one approver by design,
-- so it is never «mine»), the page_manager never; then the super admin decides each with exactly the arguments the button sends — the
-- price list and the other three are all REJECTED (the seeded 2099 fixed-price offer list has no items, and the server refuses to approve an empty list; approving a package / discount / waiver term
-- would create a template / change a live line / change a contract) — all leave the list and the count drops. No names printed.
begin;
set local statement_timeout = '60s';
create temp table f4_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table f4_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare su uuid := gen_random_uuid(); pu uuid := gen_random_uuid(); mu uuid := gen_random_uuid();
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (su, 'authenticated', 'authenticated', 'f4-su-dryrun-' || left(su::text, 8) || '@invalid.test', now(), now()),
    (pu, 'authenticated', 'authenticated', 'f4-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', now(), now()),
    (mu, 'authenticated', 'authenticated', 'f4-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (su, 'f4-su-dryrun-' || left(su::text, 8) || '@invalid.test', 'تجربة مراجعة (rollback)', 'super_admin', true),
    (pu, 'f4-pg-dryrun-' || left(pu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true),
    (mu, 'f4-fm-dryrun-' || left(mu::text, 8) || '@invalid.test', 'تجربة مالية (rollback)', 'financial_manager', true);
  insert into f4_ctx values ('su', su), ('pu', pu), ('mu', mu), ('ma', (select id from public.admins where user_id = mu)),
    ('live', (select w.id from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1)),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
end $pre$;
do $old$
declare v jsonb; su text := (select vv from f4_ctx where kk = 'su');
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  insert into f4_ctx values ('old_v', v::text);
end $old$;
-- >>> body >>>
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_fin3;
revoke all on function clinic_finance.review_inbox_before_fin3() from public, anon, authenticated;

-- the reception's own «why approval would be refused» for one line, never raising (a helper missing on a database → null)
create function clinic_finance.inbox3_relief_block(p_order uuid, p_waiver boolean) returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare t text;
begin
  begin
    if p_waiver then execute 'select clinic_reception.line_relief_waiver_block($1)' into t using p_order;
    else execute 'select clinic_reception.line_relief_block($1)' into t using p_order; end if;
  exception when others then t := null; end;
  return t;
end $$;
revoke all on function clinic_finance.inbox3_relief_block(uuid, boolean) from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_finance_3 wrapper
declare r jsonb := clinic_finance.review_inbox_before_fin3(); me uuid := public.my_admin_id();
  sup boolean := false; ok boolean; part jsonb := '[]'::jsonb; x jsonb; n int; live uuid; wsx uuid; acc uuid[] := '{}';
  super boolean := public.has_role('super_admin');
  today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  select w.id into live from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  -- price lists (single approver)
  begin
    ok := false; execute 'select public.can_approve_contracts()' into ok;
    if coalesce(ok, false) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'price_list', 'kind', l.list_kind, 'id', l.id,
               'amount', null, 'name', l.name, 'version', l.version, 'entity', ce.name, 'contract', l.contract_id is not null,
               'valid_from', l.valid_from, 'valid_to', l.valid_to, 'items', (select count(*) from clinic_prices.items i where i.list_id = l.id),
               'reason', nullif(l.notes, ''),
               'at', coalesce((select max(a.created_at) from clinic_prices.audit a where a.list_id = l.id and a.action = 'submit'), l.created_at),
               'by', (select a.name from public.admins a where a.id = l.created_by), 'mine', false,
               'approve_blocked', case
                 when exists (select 1 from clinic_prices.batches b where b.list_id = l.id and b.status = 'draft')
                   then 'دفعات استيراد لسه مسودة — ضمها أو استبعدها من شاشة اللائحة الأول'
                 when l.list_kind = 'center' and l.contract_id is null and exists (select 1 from clinic_prices.lists o where o.id <> l.id and o.status = 'active'
                        and o.deleted_at is null and o.list_kind = 'center' and o.contract_id is null
                        and daterange(o.valid_from, o.valid_to, '[]') && daterange(l.valid_from, l.valid_to, '[]'))
                   then 'فترة اللائحة تتداخل مع لائحة مركز معتمدة — ارفضها أو عدّل الفترة' end,
               'note_required', true, 'rpc', 'price_lists_command', 'action', 'review') order by l.created_at), '[]'::jsonb)
        into x
        from clinic_prices.lists l
        left join public.contracting_entity_contracts cc on cc.id = l.contract_id
        left join public.contracting_entities ce on ce.id = cc.entity_id
       where l.status = 'pending' and l.deleted_at is null;
      part := part || x;
    end if;
  exception when others then null; end;
  -- custom packages (live workspaces the caller can open)
  begin
    if clinic_reception.custom_package_approver() then
      for wsx in select distinct q.workspace_id from clinic_reception.custom_package_requests q
                  join clinic_reception.workspaces w on w.id = q.workspace_id and w.mode = 'live' where q.status = 'pending' loop
        begin perform clinic_reception.access(wsx, 'view'); acc := acc || wsx; exception when others then null; end;
      end loop;
      select coalesce(jsonb_agg(jsonb_build_object('source', 'custom_package', 'kind', 'custom_package', 'id', q.id, 'workspace_id', q.workspace_id,
               'amount', round(q.price_per_visit * q.visits * (1 - q.upfront_discount / 100), 2), 'service', sv.name, 'doctor', pv.name, 'file_no', pa.file_no,
               'visits', q.visits, 'price_per_visit', q.price_per_visit, 'list_price', q.list_price,
               'off_percent', round(100 - 100 * q.price_per_visit / q.list_price, 1), 'first_percent', q.first_percent,
               'upfront_discount', q.upfront_discount, 'validity_days', q.validity_days, 'reason', nullif(q.note, ''),
               'at', q.requested_at, 'by', (select a.name from public.admins a where a.id = q.requested_by), 'mine', q.requested_by = me,
               'approve_blocked', null, 'note_required', true, 'rpc', 'clinic_reception_custom_package', 'action', 'review') order by q.requested_at), '[]'::jsonb)
        into x
        from clinic_reception.custom_package_requests q
        left join clinic_reception.patients pa on pa.id = q.patient_id
        left join clinic_reception.providers pv on pv.id = q.provider_id left join clinic_reception.services sv on sv.id = q.service_id
       where q.status = 'pending' and q.workspace_id = any(acc);
      part := part || x;
    end if;
  exception when others then null; end;
  -- exceptional discount / doctor waiver on a line (live workspaces)
  begin
    select coalesce(jsonb_agg(jsonb_build_object('source', 'line_relief', 'kind', rr.kind, 'id', rr.id, 'workspace_id', rr.workspace_id,
             'amount', rr.amount, 'percent', rr.percent, 'gross', rr.gross,
             'service', coalesce(oo.snapshot->>'name', sv.name), 'doctor', (select pr.name from clinic_reception.providers pr where pr.id = rr.provider_id),
             'file_no', pa.file_no, 'reason', rr.reason,
             'at', rr.created_at, 'by', (select a.name from public.admins a where a.id = rr.created_by), 'mine', rr.created_by = me,
             'confirm_ref_required', rr.kind = 'waiver' and not clinic_reception.line_relief_is_doctor(rr.provider_id),
             'approve_blocked', clinic_finance.inbox3_relief_block(rr.order_id, rr.kind = 'waiver'),
             'note_required', true, 'rpc', 'clinic_reception_line_relief', 'action', 'decide') order by rr.created_at), '[]'::jsonb)
      into x
      from clinic_reception.line_reliefs rr
      join clinic_reception.workspaces w on w.id = rr.workspace_id and w.mode = 'live'
      left join clinic_reception.orders oo on oo.id = rr.order_id
      left join clinic_reception.services sv on sv.id = oo.service_id
      left join clinic_reception.visits v on v.id = oo.visit_id left join clinic_reception.patients pa on pa.id = v.patient_id
     where rr.status = 'pending'
       and ((rr.kind = 'discount' and clinic_reception.line_relief_can_approve(rr.percent))
         or (rr.kind = 'waiver' and (clinic_reception.line_relief_is_doctor(rr.provider_id) or super)));
    part := part || x;
  exception when others then null; end;
  -- permanent waiver terms in a doctor contract (decided against the live workspace)
  begin
    if live is not null and clinic_reception.line_relief_finance(true) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'waiver_term', 'kind', 'waiver_term', 'id', t.id, 'workspace_id', live,
               'amount', null, 'doctor', coalesce((select pr.name from clinic_reception.providers pr where pr.doctor_key = t.doctor_key order by pr.active desc limit 1), c.doctor_name),
               'service', coalesce((select s.name from clinic_reception.services s where s.workspace_id = live and s.code = t.service_code limit 1), t.service_code),
               'valid_from', t.valid_from, 'reason', t.reason,
               'at', t.created_at, 'by', (select a.name from public.admins a where a.id = t.created_by), 'mine', t.created_by = me,
               'approve_blocked', null, 'note_required', true, 'rpc', 'clinic_reception_line_relief', 'action', 'term_decide') order by t.created_at), '[]'::jsonb)
        into x
        from clinic_finance.doctor_fee_waiver_terms t left join clinic_finance.doctor_contracts c on c.id = t.contract_id
       where t.status = 'pending';
      part := part || x;
    end if;
  exception when others then null; end;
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
insert into f4_res(chk, ok, detail) values ('00 body applied', to_regprocedure('clinic_finance.review_inbox_before_fin3()') is not null, '');
do $chk$
declare su text := (select vv from f4_ctx where kk = 'su'); pu text := (select vv from f4_ctx where kk = 'pu'); old jsonb := (select vv::jsonb from f4_ctx where kk = 'old_v');
  v jsonb; vp jsonb; vb jsonb; src text; got int; want int; ok_all boolean := true; det text := ''; n_new int; mine_n int; bad int;
  srcs text[] := array['price_list', 'custom_package', 'line_relief', 'waiver_term'];
  q text[] := array[
    'select count(*) from clinic_prices.lists where status = ''pending'' and deleted_at is null',
    'select count(*) from clinic_reception.custom_package_requests r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = ''live'' where r.status = ''pending''',
    'select count(*) from clinic_reception.line_reliefs r join clinic_reception.workspaces w on w.id = r.workspace_id and w.mode = ''live'' where r.status = ''pending''',
    'select count(*) from clinic_finance.doctor_fee_waiver_terms where status = ''pending'''];
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  vb := clinic_finance.review_inbox_before_fin3();   -- same claims, as the owner (authenticated has no USAGE on clinic_finance)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', pu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pu, true);
  execute 'set local role authenticated';
  vp := public.clinic_review_inbox();
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  for i in 1 .. 4 loop
    src := srcs[i];
    begin execute q[i] into want; exception when others then want := 0; end;
    select count(*) into got from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = src;
    det := det || src || ' ' || got || '/' || want || '; ';
    -- custom packages: only workspaces the super admin can open; line reliefs: only those the super admin may decide (all, as super)
    if (src = 'custom_package' and got > want) or (src <> 'custom_package' and got <> want) then ok_all := false; end if;
  end loop;
  select count(*) into bad from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e
   where e->>'source' = any(srcs) and (e->>'id' is null or e->>'rpc' is null or e->>'action' is null or e->>'mine' is null
         or (e->>'source' <> 'price_list' and e->>'workspace_id' is null));
  insert into f4_res(chk, ok, detail) values ('01 super admin sees every pending row of the four (rpc, action, workspace)', ok_all and bad = 0, det || bad || ' bad');
  select count(*), count(*) filter (where (e->>'mine')::boolean) into n_new, mine_n
    from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into f4_res(chk, ok, detail) values ('02 list and orange count grow by the new rows',
    jsonb_array_length(coalesce(v->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb)) + n_new
    and coalesce((v#>>'{counts,requests}')::int, 0) = coalesce((old#>>'{counts,requests}')::int, 0) + n_new - mine_n,
    'new=' || n_new || ' mine=' || mine_n);
  select count(*) into bad from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) e where e->>'source' = any(srcs);
  insert into f4_res(chk, ok, detail) values ('03 nothing new for the page_manager', bad = 0, bad || ' rows');
  insert into f4_res(chk, ok, detail) values ('04 the previous body answers as before (same rows, same count)',
    jsonb_array_length(coalesce(vb->'requests', '[]'::jsonb)) = jsonb_array_length(coalesce(old->'requests', '[]'::jsonb))
    and vb#>>'{counts,requests}' is not distinct from old#>>'{counts,requests}', '');
end $chk$;
-- ===== seeded rows
do $seed$
declare ma uuid := (select vv::uuid from f4_ctx where kk = 'ma'); live uuid := (select vv::uuid from f4_ctx where kk = 'live');
  x uuid; y record; k text; note text := ''; n_ok int := 0;
begin
  foreach k in array array['price_list', 'custom_package', 'line_relief', 'waiver_term'] loop
    begin
      x := null;
      if k = 'price_list' then
        insert into clinic_prices.lists(name, version, mode, fallback, valid_from, valid_to, notes, status, created_by, list_kind)
          values ('f4 dryrun ' || left(gen_random_uuid()::text, 8), 1, 'fixed', 'base', date '2099-01-01', date '2099-01-31', 'تجربة اختبار (rollback)',
                  'pending', ma, 'offer') returning id into x;
      elsif k = 'custom_package' then
        if live is null then raise exception 'no live workspace'; end if;
        select p.id pid, pr.id prid, s.id sid, s.price into y
          from clinic_reception.patients p, clinic_reception.providers pr, clinic_reception.services s
         where p.workspace_id = live and pr.workspace_id = live and s.workspace_id = live and s.active and s.price > 0 limit 1;
        if y.pid is null then raise exception 'no patient / provider / service in the live workspace'; end if;
        insert into clinic_reception.custom_package_requests(workspace_id, patient_id, provider_id, service_id, visits, price_per_visit, list_price, note, requested_by, token)
          values (live, y.pid, y.prid, y.sid, 1, y.price, y.price, 'تجربة اختبار (rollback)', ma, gen_random_uuid()) returning id into x;
      elsif k = 'line_relief' then
        if live is null then raise exception 'no live workspace'; end if;
        select o.id into y from clinic_reception.orders o
         where o.workspace_id = live and o.status = 'ordered'
           and not exists (select 1 from clinic_reception.line_reliefs r where r.order_id = o.id and r.kind = 'discount' and r.status in ('pending', 'approved'))
         order by o.created_at desc limit 1;
        if y.id is null then raise exception 'no open order in the live workspace'; end if;
        insert into clinic_reception.line_reliefs(workspace_id, order_id, kind, percent, amount, gross, band, reason, created_by, token)
          values (live, y.id, 'discount', 10, 1, 10, 'manager', 'تجربة اختبار (rollback)', ma, gen_random_uuid()) returning id into x;
      else
        select c.id into y from clinic_finance.doctor_contracts c order by (c.status = 'active') desc, c.created_at desc limit 1;
        if y.id is null then raise exception 'no doctor contract'; end if;
        insert into clinic_finance.doctor_fee_waiver_terms(contract_id, doctor_key, service_code, valid_from, reason, created_by, token)
          select y.id, c.doctor_key, 'F4-DRYRUN', date '2099-01-01', 'تجربة اختبار (rollback)', ma, gen_random_uuid()
            from clinic_finance.doctor_contracts c where c.id = y.id returning id into x;
      end if;
      insert into f4_ctx values ('id_' || k, x); n_ok := n_ok + 1;
    exception when others then note := note || k || ': ' || left(sqlerrm, 90) || '; '; end;
  end loop;
  insert into f4_res(chk, ok, detail) values ('06 four throwaway pending rows seeded (maker = throwaway financial_manager)', n_ok = 4,
    n_ok || '/4 ' || coalesce(nullif(note, ''), 'ok'));
end $seed$;
do $seen$
declare su text := (select vv from f4_ctx where kk = 'su'); mu text := (select vv from f4_ctx where kk = 'mu'); pu text := (select vv from f4_ctx where kk = 'pu');
  v jsonb; vm jsonb; vp jsonb; e jsonb; k text; ok1 boolean := true; ok2 boolean := true; ok3 boolean := true; d1 text := ''; d2 text := ''; d3 text := '';
  ks text[] := array['price_list', 'custom_package', 'line_relief', 'waiver_term'];
  rpcs text[] := array['price_lists_command', 'clinic_reception_custom_package', 'clinic_reception_line_relief', 'clinic_reception_line_relief'];
  acts text[] := array['review', 'review', 'decide', 'term_decide'];
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from f4_ctx where kk like 'id\_%');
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
  for i in 1 .. 4 loop
    k := ks[i];
    if ids->>k is null then continue; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q where q->>'source' = k and q->>'id' = ids->>k;
    if e is null or e->>'rpc' <> rpcs[i] or e->>'action' <> acts[i] or coalesce((e->>'mine')::boolean, true)
       or (k <> 'price_list' and e->>'workspace_id' is null) or (k = 'price_list' and e->>'approve_blocked' is not null) then
      ok1 := false; d1 := d1 || k || ' ' || coalesce(e->>'rpc', 'missing') || '/' || coalesce(e->>'action', '-') || ' mine=' || coalesce(e->>'mine', '-')
                       || ' blocked=' || coalesce(e->>'approve_blocked', '-') || '; ';
    else d1 := d1 || k || ' ok; '; end if;
    e := null;
    select q into e from jsonb_array_elements(coalesce(vm->'requests', '[]'::jsonb)) q where q->>'source' = k and q->>'id' = ids->>k;
    if k <> 'price_list' and e is not null and not coalesce((e->>'mine')::boolean, false) then ok2 := false; d2 := d2 || k || ' decidable by maker; '; end if;
    if exists (select 1 from jsonb_array_elements(coalesce(vp->'requests', '[]'::jsonb)) q where q->>'id' = ids->>k) then
      ok3 := false; d3 := d3 || k || '; '; end if;
  end loop;
  insert into f4_ctx values ('c_chk', coalesce(v#>>'{counts,requests}', '0'));
  insert into f4_res(chk, ok, detail) values ('07 checker sees each seeded row, not mine, with the right rpc/action/workspace', ok1, d1);
  insert into f4_res(chk, ok, detail) values ('08 maker never gets a decidable seeded row (price list: one approver by design)', ok2, coalesce(nullif(d2, ''), 'ok'));
  insert into f4_res(chk, ok, detail) values ('09 page_manager sees none of the seeded rows', ok3, coalesce(nullif(d3, ''), 'ok'));
end $seen$;
do $decide$
declare su text := (select vv from f4_ctx where kk = 'su'); v jsonb; e jsonb; r text; det text := ''; ok_all boolean := true; n_dec int := 0; gone int; n_after int;
  ids jsonb := (select coalesce(jsonb_object_agg(substr(kk, 4), vv), '{}'::jsonb) from f4_ctx where kk like 'id\_%'); rows jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', su, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', su, true);
  execute 'set local role authenticated';
  v := public.clinic_review_inbox();
  execute 'reset role';
  select coalesce(jsonb_agg(q), '[]'::jsonb) into rows from jsonb_array_elements(coalesce(v->'requests', '[]'::jsonb)) q
   where q->>'id' in (select value from jsonb_each_text(ids)) and q->>'source' in (select key from jsonb_each_text(ids));
  for e in select * from jsonb_array_elements(rows) loop
    begin
      execute 'set local role authenticated';
      if e->>'source' = 'price_list' then
        perform public.price_lists_command(p_action => 'review', p_payload => jsonb_build_object('id', e->>'id', 'decision', 'rejected', 'review_note', 'اختبار رفض (rollback)'));
        r := 'rejected';
      elsif e->>'source' = 'custom_package' then
        perform public.clinic_reception_custom_package(p_workspace => (e->>'workspace_id')::uuid, p_action => 'review',
          p_payload => jsonb_build_object('id', e->>'id', 'approve', false, 'note', 'اختبار رفض (rollback)'));
        r := 'rejected';
      else
        perform public.clinic_reception_line_relief(p_workspace => (e->>'workspace_id')::uuid, p_action => e->>'action',
          p_payload => jsonb_build_object('id', e->>'id', 'approve', false, 'note', 'اختبار رفض (rollback)'), p_token => null);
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
  insert into f4_res(chk, ok, detail) values ('10 each seeded row decided by its listed rpc as the checker; all gone, count drops by that many',
    ok_all and n_dec = jsonb_array_length(rows) and gone = 0 and n_after = (select vv::int from f4_ctx where kk = 'c_chk') - n_dec,
    det || 'decided ' || n_dec || ' count ' || (select vv from f4_ctx where kk = 'c_chk') || '→' || n_after);
end $decide$;
-- >>> rollback >>>
drop function public.clinic_review_inbox();
drop function clinic_finance.inbox3_relief_block(uuid, boolean);
alter function clinic_finance.review_inbox_before_fin3() set schema public;
alter function public.review_inbox_before_fin3() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< rollback <<<
insert into f4_res(chk, ok, detail) values ('05 rollback block restores the previous inbox exactly',
  to_regprocedure('clinic_finance.review_inbox_before_fin3()') is null and to_regprocedure('clinic_finance.inbox3_relief_block(uuid,boolean)') is null
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from f4_ctx where kk = 'inbox_md5')
  and has_function_privilege('authenticated', 'public.clinic_review_inbox()', 'execute')
  and not has_function_privilege('anon', 'public.clinic_review_inbox()', 'execute'), '');
select chk, ok, detail from f4_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from f4_res
order by 1;
rollback;
