-- LIVE PROBE (rolled back entirely; nothing stays), main chat 10 2026-12-19: (A) can the intermediate holder open a NEW shift on her
-- intermediate register now, while her previous intermediate shift is ended and still waits for the main holder's receipt? (B) then, in the
-- same transaction, does a never-collected reception drawer end its shift with 0 to that new intermediate shift, and does her «استلمت 0»
-- close it? Run as the DB owner. Every RPC runs as the real user (JWT claims + role authenticated); each step's result or error is
-- reported; a failing step is undone by its own sub-transaction and the next steps say they were not reached.
-- Open path: as the screen «الخزائن والورديات → فتح وردية» does — public.clinic_finance_open_shift(register, token); if that refuses, the
-- reception path public.clinic_booking_shift('open', {register_id}, token) is tried too and both answers are shown.
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;

create function pg_temp.as_user(p_uid uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  execute 'set local role authenticated';
end $f$;

do $t$
declare reg uuid; regname text; hold uuid; huid uuid; prev text; sid uuid; giver uuid; guid uuid; ish uuid; e1 text; e2 text; v uuid;
  h jsonb; hid uuid; ea text; st text; rby uuid; act uuid; hst text; amt numeric; ended timestamptz; o jsonb; seen boolean;
begin
  select ir.register_id, g.name, g.assigned_to into reg, regname, hold from clinic_finance.intermediate_registers ir join clinic_finance.registers g on g.id = ir.register_id
   where ir.active order by ir.register_id limit 1;
  select a.user_id into huid from public.admins a where a.id = hold;
  select string_agg(s.id || ' ' || s.status || case when s.ended_at is not null then ' ended ' || to_char(s.ended_at at time zone 'Africa/Cairo', 'DD/MM HH24:MI') else ' running' end, ' | ' order by s.opened_at desc)
    into prev from (select * from clinic_finance.shifts where register_id = reg and status <> 'reviewed' order by opened_at desc limit 3) s;
  insert into _r(step, ok, detail) values ('00 intermediate register', reg is not null and huid is not null,
    coalesce(reg::text || ' «' || regname || '» · holder (assigned_to) ' || hold || ' · its non-reviewed shifts: ' || coalesce(prev, 'none'), 'none active'));
  if reg is null or huid is null then return; end if;
  select s.id into ish from clinic_finance.shifts s where s.register_id = reg and s.status = 'open' and s.ended_at is null and not coalesce(s.is_main, false);
  if ish is not null then
    insert into _r(step, ok, detail) values ('01 open a new intermediate shift', true, 'SKIPPED: an intermediate shift is already running (' || ish || ') — B uses it');
  else
    -- (A) open as the holder, the finance screen's path first
    begin
      perform pg_temp.as_user(huid);
      v := public.clinic_finance_open_shift(reg, gen_random_uuid());
      execute 'reset role';
    exception when others then get stacked diagnostics e1 = message_text; execute 'reset role'; v := null;
    end;
    if v is null then
      begin
        perform pg_temp.as_user(huid);
        v := public.clinic_booking_shift('open', jsonb_build_object('register_id', reg), gen_random_uuid());
        execute 'reset role';
      exception when others then get stacked diagnostics e2 = message_text; execute 'reset role'; v := null;
      end;
    end if;
    ish := v;
    insert into _r(step, ok, detail) values ('01 open a new intermediate shift as the holder', v is not null,
      case when v is null then 'REFUSED — clinic_finance_open_shift: ' || coalesce(e1, '-') || ' · clinic_booking_shift: ' || coalesce(e2, '-')
           else 'opened ' || v || case when e1 is not null then ' (by clinic_booking_shift; clinic_finance_open_shift said: ' || e1 || ')' else ' (clinic_finance_open_shift)' end
                || ' · opening_book ' || (select opening_book from clinic_finance.shifts where id = v) end);
    if v is null then return; end if;
  end if;
  -- (B) the never-collected 0 drawer (ed16f92d first if still open)
  select s.id, s.cashier_id into sid, giver from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id
   where s.status = 'open' and s.ended_at is null and not coalesce(s.is_main, false) and g.treasury_kind = 'collection' and coalesce(s.opening_book, 0) = 0
     and s.cashier_id <> hold and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = g.id)
     and not exists (select 1 from clinic_finance.entries e where e.shift_id = s.id)
     and not exists (select 1 from clinic_finance.peer_handovers x where x.from_shift = s.id and x.status = 'pending')
     and not exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending')
   order by (s.id::text like 'ed16f92d%') desc, s.opened_at limit 1;
  select a.user_id into guid from public.admins a where a.id = giver;
  insert into _r(step, ok, detail) values ('02 never-collected 0 drawer', sid is not null, coalesce(sid::text, 'none open'));
  if sid is null then return; end if;
  begin
    perform pg_temp.as_user(guid);
    o := public.clinic_finance_peer_handover('options', '{}'::jsonb, null);
    execute 'reset role';
  exception when others then get stacked diagnostics ea = message_text; execute 'reset role';
  end;
  seen := exists (select 1 from jsonb_array_elements(coalesce(o->'colleagues', '[]')) c where (c->>'shift_id')::uuid = ish and coalesce((c->>'intermediate')::boolean, false));
  insert into _r(step, ok, detail) values ('03 the cashier now sees the intermediate ★', seen, coalesce('error: ' || ea, case when seen then 'offered' else 'NOT offered' end)); ea := null;
  begin
    perform pg_temp.as_user(guid);
    h := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', sid, 'to_shift', ish, 'end_shift', true, 'note', 'لا يوجد تحصيل اليوم',
           'counts', jsonb_build_object('200', 0, '100', 0, '50', 0, '20', 0, '10', 0, '5', 0, '1', 0, '0.5', 0, '0.25', 0)), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics ea = message_text; execute 'reset role';
  end;
  select x.id, x.status, x.amount into hid, hst, amt from clinic_finance.peer_handovers x where x.from_shift = sid order by x.created_at desc limit 1;
  insert into _r(step, ok, detail) values ('04 the cashier: end-of-shift hand-over of 0 to the intermediate', ea is null and hid is not null,
    coalesce('REFUSED: ' || ea, 'handover ' || hid || ' ' || hst || ' amount ' || amt)); 
  if ea is not null or hid is null then return; end if;
  begin
    perform pg_temp.as_user(huid);
    perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', hid, 'counted', 0), gen_random_uuid());
    execute 'reset role';
  exception when others then get stacked diagnostics ea = message_text; execute 'reset role';
  end;
  select s.status, s.reviewed_by, s.ended_at into st, rby, ended from clinic_finance.shifts s where s.id = sid;
  select x.status into hst from clinic_finance.peer_handovers x where x.id = hid;
  select a.actor into act from clinic_finance.audit a where a.entity_id = sid and a.action = 'shift_reviewed' order by a.id desc limit 1;
  insert into _r(step, ok, detail) values ('05 the holder: «استلمت 0»', ea is null and hst = 'accepted', coalesce('REFUSED: ' || ea, 'handover ' || hst));
  insert into _r(step, ok, detail) values ('06 the cashier''s shift at the end', st = 'reviewed',
    'status ' || st || ' · reviewed_by ' || coalesce(rby::text, 'null') || ' · audit actor ' || coalesce(act::text, 'none') || ' · ended ' || coalesce(to_char(ended at time zone 'Africa/Cairo', 'HH24:MI'), '-'));
end $t$;
select step, ok, detail from _r order by n;
rollback;
