-- Live dry-run for «وضع التجربة» P2 — ONE transaction ending in ROLLBACK (nothing kept, nothing sent). No migration: it proves on the
-- live server that a plain NON-reception employee (docs/LIVE-TESTS.md pick) can run a whole reception day inside the training space
-- through the real public RPCs the screen calls (open → snapshot → book → arrive → execute → collect InstaPay → finish the visit), and
-- that NOTHING lands anywhere outside the training workspace: every table in public / clinic_finance / clinic_reception / clinic_people
-- that has a workspace_id column is counted for the training id (only clinic_reception may have rows), and the staff notifications,
-- the outbox-like tables and the finance journal row counts are compared before / after. Output: table + «999».
begin isolation level repeatable read;   -- one snapshot: other people's work during the run does not show as a change
set local statement_timeout = '120s';
create temp table pm_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table pm_cnt(t text primary key, n0 bigint, n1 bigint) on commit drop;

do $pre$
declare r record; n bigint;
begin
  -- row counts of every non-reception table that could receive a side effect (notifications, outbox, journal, approvals …)
  for r in select table_schema s, table_name t from information_schema.tables
            where table_type = 'BASE TABLE' and table_schema in ('public', 'clinic_finance', 'clinic_people')
              and (table_name ~ '(notif|outbox|journal|posting|approval|request|ledger|movement|receipt|bell|notice|message)')
  loop
    execute format('select count(*) from %I.%I', r.s, r.t) into n;
    insert into pm_cnt values (r.s || '.' || r.t, n, null);
  end loop;
end $pre$;

do $post$
declare oth_admin uuid; oth_uid uuid; t uuid; r jsonb; err text; pr uuid; sv uuid; pt uuid; ap uuid; vi uuid; od uuid; inv record; k int := 0; leak text; x record; n bigint;
  day date := (now() at time zone 'Africa/Cairo')::date;
begin
  select xr_a.id, xr_a.user_id into oth_admin, oth_uid
    from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null
     and xr_a.role not in ('reception','customer_service','super_admin','general_manager','financial_manager','head_nursing','accountant','owner')
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner','reception','customer_service'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if oth_admin is null then raise exception 'no plain non-reception account to test with'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', oth_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', oth_uid::text, true);

  begin r := public.clinic_reception_training('open'); t := (r->>'workspace_id')::uuid; err := null; exception when others then err := left(sqlerrm, 200); end;
  insert into pm_res(chk, ok, detail) values ('01 open the training space', t is not null, coalesce(err, 'ok'));
  if t is null then return; end if;
  begin r := public.clinic_reception_snapshot(t, day, day); err := null; exception when others then err := left(sqlerrm, 200); r := null; end;
  insert into pm_res(chk, ok, detail) values ('02 the reception screen loads (snapshot)', r is not null, coalesce(err, 'ok'));

  -- a doctor + a non-nursing service of his department with an active agreement, and the first demo patient
  select tp.id, ts.id into pr, sv from clinic_reception.providers tp
    join clinic_reception.doctor_agreements a on a.provider_id = tp.id and a.status = 'active'
    join clinic_reception.services ts on ts.workspace_id = t and ts.code = a.service_code and ts.active and not ts.nursing
   where tp.workspace_id = t order by ts.price desc, tp.name limit 1;
  select id into pt from clinic_reception.patients where workspace_id = t and file_no = 'TRN-001';
  begin
    r := public.clinic_reception_command(t, 'book', jsonb_build_object('patient_id', pt, 'provider_id', pr, 'service_id', sv,
           'starts_at', to_char(date_trunc('hour', now()) + interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')), gen_random_uuid());
    ap := (r->>'id')::uuid; err := null;
  exception when others then err := left(sqlerrm, 200); end;
  insert into pm_res(chk, ok, detail) values ('03 book', ap is not null, coalesce(err, 'ok'));
  begin r := public.clinic_reception_command(t, 'arrive', jsonb_build_object('id', ap), gen_random_uuid()); err := null;
  exception when others then err := left(sqlerrm, 200); end;
  select v.id into vi from clinic_reception.visits v where v.appointment_id = ap;
  select o.id into od from clinic_reception.orders o where o.visit_id = vi order by o.created_at limit 1;
  insert into pm_res(chk, ok, detail) values ('04 arrive (visit + waiting service)', vi is not null and od is not null, coalesce(err, 'ok'));
  begin r := public.clinic_reception_command(t, 'execute', jsonb_build_object('id', od, 'provider_id', pr, 'materials', '[]'::jsonb), gen_random_uuid()); err := null;
  exception when others then err := left(sqlerrm, 200); end;
  select * into inv from clinic_reception.invoices where order_id = od;
  insert into pm_res(chk, ok, detail) values ('05 execute (or the finish posts it — post at finish switch)', err is null, coalesce(err, 'ok'));
  if inv.id is null then
    begin r := public.clinic_reception_command(t, 'visit_close', jsonb_build_object('id', vi), gen_random_uuid()); err := null;
    exception when others then err := left(sqlerrm, 200); end;
    select * into inv from clinic_reception.invoices where order_id = od;
  end if;
  begin
    if inv.id is not null then
      r := public.clinic_reception_command(t, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', inv.id, 'amount', inv.amount - inv.payer_amount,
             'method', 'instapay', 'reference', 'TRN-' || left(gen_random_uuid()::text, 8)), gen_random_uuid());
    end if;
    err := null;
  exception when others then err := left(sqlerrm, 200); end;
  insert into pm_res(chk, ok, detail) values ('06 collect InstaPay', inv.id is not null and err is null, coalesce(err, case when inv.id is null then 'no invoice' else 'ok' end));
  begin r := public.clinic_reception_command(t, 'visit_close', jsonb_build_object('id', vi), gen_random_uuid()); err := null;
  exception when others then err := left(sqlerrm, 200); end;
  insert into pm_res(chk, ok, detail) values ('07 finish the visit', (select status from clinic_reception.visits where id = vi) = 'completed', coalesce(err, 'ok'));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);

  -- nothing outside clinic_reception carries the training workspace id
  leak := null;
  for x in select c.table_schema s, c.table_name tb from information_schema.columns c join information_schema.tables tt
             on tt.table_schema = c.table_schema and tt.table_name = c.table_name and tt.table_type = 'BASE TABLE'
            where c.column_name = 'workspace_id' and c.table_schema in ('public', 'clinic_finance', 'clinic_people') loop
    execute format('select count(*) from %I.%I where workspace_id = $1', x.s, x.tb) into n using t;
    if n > 0 then leak := coalesce(leak || ', ', '') || x.s || '.' || x.tb || '=' || n; end if;
  end loop;
  insert into pm_res(chk, ok, detail) values ('08 no row outside reception carries the training workspace', leak is null, coalesce(leak, 'none'));
end $post$;

do $cmp$
declare r record; n bigint; ch text;
begin
  for r in select * from pm_cnt loop
    execute format('select count(*) from %s', (select string_agg(quote_ident(p), '.') from unnest(string_to_array(r.t, '.')) p)) into n;
    update pm_cnt set n1 = n where t = r.t;
  end loop;
  select string_agg(t || ' +' || (n1 - n0), ', ') into ch from pm_cnt where n1 <> n0;
  insert into pm_res(chk, ok, detail) values ('09 no new notification / outbox / journal / approval / request row anywhere', ch is null,
    coalesce(ch, (select count(*) from pm_cnt) || ' tables unchanged'));
end $cmp$;

insert into pm_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 9, count(*) filter (where ok) || '/' || count(*) from pm_res;
select n, chk, ok, detail from pm_res order by n;
rollback;
