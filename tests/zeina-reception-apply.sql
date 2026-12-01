-- «زينة هتنضم لفريق الاستقبال من اليوم وهتعمل نفس شغلهم» (owner 2026-12-01, relayed by main chat 7). DATA, not a migration.
-- Run as postgres. As written it ENDS WITH ROLLBACK (dry-run). For the real apply, change the LAST line to  commit;
-- (the trial flow in part B is always undone inside its own block — raise-to-undo — even on commit).
-- A) apply, exactly like Mazen (f81b3cf7) / Manar / Maryam:
--   1. public.admin_extra_roles: + 'reception' for Zeina (29652669…); her current roles (page_manager / customer_service) stay.
--   2. live reception workspace (dc6e99a1…): member with {book, collect, execute, reception, view} — the same command the
--      «الأعضاء» screen uses, run as the owner (bd5a528f…).
--   3. finance: a new asset account beside Mazen's (0102010104 → next free code under the same parent) + a collection register
--      «خزينة زينة» assigned to her, parent = the main treasury (055cee1f…), operation_mode 'receive', same notes / limits
--      (500 / 300 column defaults) — through clinic_finance_ledger_command / clinic_finance_treasury_command as the owner.
--   4. reception: the drawer «خزينة زينة» (receive) mirrored from that finance register by clinic_reception.sync_native_links (as Mazen's).
-- B) trial as Zeina (ALWAYS undone: raise-to-undo inside its block, only the result rows survive): money_scope() = 'reception'; open a shift on her register;
--    book + «تسجيل حضور» a patient on a temporary availability window; collect 1 EGP cash on her shift; close the shift;
--    she sees her own shift and no other employee's open shift; the other receptionists' registers are not hers.
-- Output: ONE table (step, ok, detail). No patient data.
begin;
set local lock_timeout = '5s';
create temp table zr_out(n serial, step text, ok boolean, detail text) on commit drop;
grant insert, select on zr_out to authenticated; grant usage on sequence zr_out_n_seq to authenticated;

do $$
declare zeina uuid; zsub uuid; owner_id uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; osub uuid; ws uuid; main_id uuid;
  mazen_acc text; parent text; v_code text; acc jsonb; reg jsonb; fin_id uuid; rx_id uuid; m jsonb;
begin
  select id, user_id into zeina, zsub from public.admins where id::text like '29652669%' and active;
  select user_id into osub from public.admins where id = owner_id and active;
  select id into ws from clinic_reception.workspaces where id::text like 'dc6e99a1%' and mode = 'live';
  select id into main_id from clinic_finance.registers where id::text like '055cee1f%' and treasury_kind = 'main';
  select account_code into mazen_acc from clinic_finance.registers where id::text like '3b39cfc5%';
  if zeina is null or zsub is null or osub is null or ws is null or main_id is null or mazen_acc is null then
    raise exception 'missing: zeina % / login % / owner % / workspace % / main % / mazen account %', zeina, zsub, osub, ws, main_id, mazen_acc; end if;

  -- 1. extra role
  if exists (select 1 from public.admin_extra_roles where admin_id = zeina and role = 'reception') then
    insert into zr_out(step, ok, detail) values ('A1 extra role reception', true, 'already there');
  else
    insert into public.admin_extra_roles(admin_id, role, added_at, added_by) values (zeina, 'reception', now(), owner_id);
    insert into zr_out(step, ok, detail) values ('A1 extra role reception', true, 'added (primary role and other extra roles kept)');
  end if;

  -- 2..4 as the owner (the same commands the screens use)
  perform set_config('request.jwt.claims', json_build_object('sub', osub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', osub::text, true);
  execute 'set local role authenticated';
  -- the «الأعضاء» command accepts view/book/execute/collect/… but not 'reception'; the other receptionists carry it too, so it is
  -- added right after, exactly as their rows have it ({book,collect,execute,reception,view})
  m := public.clinic_reception_command(ws, 'member', jsonb_build_object('admin_id', zeina, 'capabilities', jsonb_build_array('book', 'collect', 'execute', 'view')), gen_random_uuid());
  execute 'reset role';
  update clinic_reception.members set capabilities = (select array_agg(distinct c order by c) from unnest(capabilities || array['reception']::text[]) c)
   where workspace_id = ws and admin_id = zeina;
  insert into zr_out(step, ok, detail)
  select 'A2 live workspace member', to_jsonb(x)->'capabilities' @> '["book","collect","execute","reception","view"]'::jsonb, coalesce(to_jsonb(x)->>'capabilities', 'none')
    from clinic_reception.members x where x.workspace_id = ws and x.admin_id = zeina;

  if exists (select 1 from clinic_finance.registers where assigned_to = zeina and treasury_kind = 'collection') then
    select id into fin_id from clinic_finance.registers where assigned_to = zeina and treasury_kind = 'collection' order by created_at limit 1;
    insert into zr_out(step, ok, detail) values ('A3 finance register', true, 'already there');
  else
    select c.parent_code into parent from clinic_finance.account_config c where c.code = mazen_acc;
    select lpad((max(c.code)::numeric + 1)::text, length(max(c.code)), '0') into v_code from clinic_finance.account_config c where c.parent_code = parent and c.code ~ '^[0-9]+$';
    while v_code is null or exists (select 1 from clinic_finance.accounts a2 where a2.code = v_code) or exists (select 1 from clinic_finance.account_config c2 where c2.code = v_code) loop
      v_code := lpad((coalesce(v_code, parent || '00')::numeric + 1)::text, length(coalesce(v_code, parent || '00')), '0');
    end loop;
    perform set_config('test.admin', osub::text, true);
    execute 'set local role authenticated';
    acc := public.clinic_finance_ledger_command('account_create', jsonb_build_object('code', v_code, 'parent_code', parent, 'name', 'خزينة زينة',
             'kind', 'asset', 'is_postable', true, 'active', true), gen_random_uuid());
    reg := public.clinic_finance_treasury_command('register_save', jsonb_build_object('name', 'خزينة زينة', 'treasury_kind', 'collection', 'account_code', v_code,
             'assigned_to', zeina, 'parent_register_id', main_id, 'limit', 0, 'notes', 'خزينة تحصيل فرعية. تسليم النقد للرئيسية عند انتهاء الوردية.'), gen_random_uuid());
    execute 'reset role';
    fin_id := (reg->>'id')::uuid;
    update clinic_finance.registers set operation_mode = 'receive' where id = fin_id and operation_mode <> 'receive';  -- like Mazen / Manar / Maryam
    insert into zr_out(step, ok, detail)
    select 'A3 finance account + collection register', r.treasury_kind = 'collection' and r.assigned_to = zeina and r.parent_register_id = main_id and r.operation_mode = 'receive'
           and exists (select 1 from clinic_finance.cash_accounts x where x.code = r.account_code),
           'account ' || v_code || ' under ' || parent || ' · ' || r.name || ' · limits ' || coalesce(to_jsonb(r)->>'shift_expense_allowance', '-') || ' / ' || coalesce(to_jsonb(r)->>'shift_expense_max', '-')
      from clinic_finance.registers r where r.id = fin_id;
  end if;

  -- the reception drawer is NOT created in the reception screen (its 'register' command refuses: «استخدم النموذج الموجود في الحسابات»):
  -- clinic_reception.sync_native_links(workspace) mirrors every finance register into clinic_reception.registers (name, direction =
  -- operation_mode, finance_register_id) — the same path that made Mazen's 6a38da7a from 3b39cfc5 (it runs on every snapshot / command)
  select id into rx_id from clinic_reception.registers where workspace_id = ws and finance_register_id = fin_id;
  if rx_id is null then
    perform clinic_reception.sync_native_links(ws);
    select id into rx_id from clinic_reception.registers where workspace_id = ws and finance_register_id = fin_id;
  end if;
  insert into zr_out(step, ok, detail)
  select 'A4 reception register linked', r.direction = 'receive' and r.finance_register_id = fin_id, r.name || ' · ' || r.direction
    from clinic_reception.registers r where r.id = rx_id;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('zr.zeina', zeina::text, true); perform set_config('zr.zsub', zsub::text, true);
  perform set_config('zr.ws', ws::text, true); perform set_config('zr.rx', rx_id::text, true); perform set_config('zr.fin', fin_id::text, true);
end $$;

-- B) the trial as Zeina — always undone
do $$
declare zeina uuid := current_setting('zr.zeina')::uuid; zsub uuid := current_setting('zr.zsub')::uuid; ws uuid := current_setting('zr.ws')::uuid;
  rx uuid := current_setting('zr.rx')::uuid; fin uuid := current_setting('zr.fin')::uuid; res jsonb := '[]'::jsonb; sc text; sh uuid; pr record; svc uuid; pat uuid; st timestamptz; ap uuid; err text; snap jsonb; n int; others int; js jsonb; tr uuid; rcv record;
begin
 begin  -- everything below is undone by the final raise (raise-to-undo); only the result list survives
  perform set_config('request.jwt.claims', json_build_object('sub', zsub, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', zsub::text, true);
  perform set_config('test.admin', zsub::text, true);
  execute 'set local role authenticated';
  begin sc := public.money_scope(); exception when others then sc := 'ERROR ' || sqlerrm; end;
  res := res || jsonb_build_array(jsonb_build_array('B1 money_scope() as Zeina', sc = 'reception', sc));
  -- same RPC the receptionist's «فتح وردية استقبال» uses (finance-advances.js booking-open → db.bookingShift →
  -- clinic_booking_shift('open', {register_id})); clinic_finance_open_shift is the accountant's path (refused for reception).
  -- The reception shift is the mirror made by sync_native_links (same id), exactly as for Mazen's shifts
  begin
    sh := public.clinic_booking_shift('open', jsonb_build_object('register_id', fin), gen_random_uuid());
    execute 'reset role'; perform clinic_reception.sync_native_links(ws);
    err := case when exists (select 1 from clinic_reception.shifts r where r.id = sh) then 'opened (finance + reception mirror)' else 'opened (finance only — no reception mirror)' end;
    execute 'set local role authenticated';
  exception when others then err := 'ERROR ' || sqlerrm; execute 'set local role authenticated'; end;
  res := res || jsonb_build_array(jsonb_build_array('B2 Zeina opens a shift on «خزينة زينة» (clinic_booking_shift open)', err = 'opened (finance + reception mirror)', err));
  -- a booking to arrive: a live doctor free for 4 h, a temporary availability window (fixture, undone)
  execute 'reset role';
  select p.id, p.department into pr from clinic_reception.providers p
   where p.workspace_id = ws and p.active
     and exists (select 1 from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.department = p.department and s.minutes <= 60)
     and not exists (select 1 from clinic_reception.appointments a where a.provider_id = p.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at < now() + interval '4 hours' and a.ends_at > now() - interval '10 minutes')
   order by p.name limit 1;
  select s.id into svc from clinic_reception.services s where s.workspace_id = ws and s.active and not coalesce(s.placeholder, false) and s.department = pr.department and s.minutes <= 60 order by s.minutes, s.name limit 1;
  select x.id into pat from clinic_reception.patients x where x.workspace_id = ws
     and not exists (select 1 from clinic_reception.appointments a where a.patient_id = x.id and a.status not in ('cancelled', 'no_show')
                      and a.starts_at > now() - interval '1 day' and a.starts_at < now() + interval '2 days')
   order by x.created_at desc limit 1;
  st := date_trunc('minute', now()) + make_interval(mins => 10 + (5 - extract(minute from now())::int % 5) % 5);
  if pr.id is not null then insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at, source) values (ws, pr.id, st - interval '5 minutes', st + interval '3 hours', 'manual'); end if;
  execute 'set local role authenticated';
  begin
    ap := (public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', pat, 'provider_id', pr.id, 'service_id', svc, 'starts_at', st, 'same_day_ok', true,
            'source', 'unknown', 'source_evidence', 'unknown'), gen_random_uuid())->>'id')::uuid;
    perform public.clinic_reception_command(ws, 'arrive', jsonb_build_object('id', ap, 'encounter_type', 'checkup'), gen_random_uuid()); err := 'booked + arrived';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  res := res || jsonb_build_array(jsonb_build_array('B3 Zeina books + «تسجيل حضور»', err = 'booked + arrived', err));
  begin
    perform public.clinic_reception_command(ws, 'collect', jsonb_build_object('patient_id', pat, 'amount', 1, 'method', 'cash', 'shift_id', sh, 'reference', 'ZR-TRIAL'), gen_random_uuid()); err := 'collected 1 cash';
  exception when others then err := 'ERROR ' || sqlerrm; end;
  res := res || jsonb_build_array(jsonb_build_array('B4 Zeina collects on her shift', err = 'collected 1 cash', err));
  begin
    snap := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
    select count(*) filter (where (x->>'cashier_id')::uuid = zeina), count(*) filter (where (x->>'cashier_id')::uuid <> zeina and x->>'status' = 'open')
      into n, others from jsonb_array_elements(coalesce(snap->'shifts', '[]'::jsonb)) x;
    err := n || ' own · ' || others || ' other open';
  exception when others then err := 'ERROR ' || sqlerrm; n := 0; others := -1; end;
  res := res || jsonb_build_array(jsonb_build_array('B5 what Zeina sees in «الحجز والاستقبال» (shifts)', n >= 1, err || ' (info: other open shifts listed)'));
  -- B6: what «جرد وتسليم الوردية» / «خلصت ورديتي» does for a collection shift (accountant-workspace.js: booking-close on a
  -- treasury shift → 'treasury-end'): clinic_finance_treasury_command('end_shift', {shift_id, counts, note}) as Zeina
  -- (booking_access: reception). It freezes the shift and creates a pending handover to the main treasury.
  begin
    js := public.clinic_finance_treasury_command('end_shift', jsonb_build_object('shift_id', sh,
            'counts', jsonb_build_object('200',0,'100',0,'50',0,'20',0,'10',0,'5',0,'1',1,'0.5',0,'0.25',0), 'note', 'تجربة زينة — تتلغي'), gen_random_uuid());
    tr := (js->>'transfer_id')::uuid; err := 'ended · ' || coalesce(js->>'status', '?') || ' · counted ' || coalesce(js->>'counted', '?') || ' / expected ' || coalesce(js->>'expected', '?');
  exception when others then err := 'ERROR ' || sqlerrm; end;
  res := res || jsonb_build_array(jsonb_build_array('B6 Zeina ends her shift + hands the cash to the main treasury (end_shift)', tr is not null, err));
  -- B7: the other side — the person whose MAIN shift is open receives it, with his own identity (transfer_review needs the
  -- receiver's open main shift + review permission; maker ≠ checker). Same RPC «📥 استلام» calls in the review inbox.
  execute 'reset role';
  select a.id, a.user_id, a.name into rcv from clinic_finance.shifts m join public.admins a on a.id = m.cashier_id
   where m.is_main and m.status = 'open' and m.ended_at is null order by m.opened_at desc limit 1;
  if tr is null then err := 'skipped — no handover';
  elsif rcv.user_id is null then err := 'skipped — no open main shift';
  else
    perform set_config('request.jwt.claims', json_build_object('sub', rcv.user_id, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', rcv.user_id::text, true);
    perform set_config('test.admin', rcv.user_id::text, true);
    execute 'set local role authenticated';
    begin
      perform public.clinic_finance_treasury_command('transfer_review', jsonb_build_object('id', tr, 'approve', true, 'note', 'استلام تجربة زينة — تتلغي'), gen_random_uuid());
      err := 'received by ' || rcv.name;
    exception when others then err := 'ERROR (' || rcv.name || ') ' || sqlerrm; end;
    execute 'reset role';
    select err || ' → shift ' || x.status into err from clinic_finance.shifts x where x.id = sh;
  end if;
  res := res || jsonb_build_array(jsonb_build_array('B7 main-treasury holder receives it → Zeina''s shift submitted (closed)', err like 'received by % → shift submitted', err));
  execute 'reset role';
  raise exception 'zr-undo';
 exception when others then
  if sqlerrm <> 'zr-undo' then res := res || jsonb_build_array(jsonb_build_array('B? trial stopped', false, sqlerrm)); end if;
 end;
 execute 'reset role';
 perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
 insert into zr_out(step, ok, detail) select x->>0, (x->>1)::boolean, x->>2 from jsonb_array_elements(res) x;
 insert into zr_out(step, ok, detail) values ('C trial undone (shift / booking / visit / receipt / availability)', true, 'raise-to-undo — only part A remains');
end $$;
select step, ok, detail from zr_out order by n;
rollback;
