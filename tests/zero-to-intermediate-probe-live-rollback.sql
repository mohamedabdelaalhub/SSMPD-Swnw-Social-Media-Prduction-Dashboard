-- LIVE read-only PROBE (rolled back entirely; nothing stays): can a never-collected reception drawer end its shift with 0 to the INTERMEDIATE
-- treasury today, end to end? (owner's rule «كل الخزن حتى لو صفر تسلّم للخزنة الوسيطة», main chat 10, 2026-12-19). Run as the DB owner.
-- 1. lists the intermediate registers: active flag, open shift and its holder;
-- 2. picks an open never-collected 0 collection shift (not an intermediate holder's; 'ed16f92d…' first if it is still open);
-- 3. as that cashier: 'options' — is the intermediate offered (colleagues[].intermediate = true)?;
-- 4. PROBE A (each probe is undone by its own sub-transaction): as the cashier, 'request' end_shift with counts all 0 + the reason
--    «لا يوجد تحصيل اليوم» to the intermediate shift; then as the holder, 'accept' {counted: 0}; reports the giver shift's status /
--    reviewed_by / audit actor, the handover status, and any error with the step it came from;
-- 5. PROBE B: the same with NO reason (to show whether the 5-character reason rule still refuses).
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _p(k text primary key, v text) on commit drop;

create function pg_temp.as_user(p_uid uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true);
  execute 'set local role authenticated';
end $f$;

create function pg_temp.probe(p_from uuid, p_giver uuid, p_to uuid, p_holder uuid, p_note text) returns text language plpgsql as $f$
declare err text; stage text := 'request'; h jsonb; hid uuid; st text; rby uuid; act uuid; hst text; amt numeric;
begin
  begin
    perform pg_temp.as_user(p_giver);
    h := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', p_from, 'to_shift', p_to, 'end_shift', true, 'note', p_note,
           'counts', jsonb_build_object('200', 0, '100', 0, '50', 0, '20', 0, '10', 0, '5', 0, '1', 0, '0.5', 0, '0.25', 0)), gen_random_uuid());
    execute 'reset role';
    hid := nullif(h->>'id', '')::uuid;
    if hid is null then select x.id into hid from clinic_finance.peer_handovers x where x.from_shift = p_from and x.status = 'pending' order by x.created_at desc limit 1; end if;
    stage := 'accept';
    perform pg_temp.as_user(p_holder);
    perform public.clinic_finance_peer_handover('accept', jsonb_build_object('id', hid, 'counted', 0), gen_random_uuid());
    execute 'reset role';
    select s.status, s.reviewed_by into st, rby from clinic_finance.shifts s where s.id = p_from;
    select x.status, x.amount into hst, amt from clinic_finance.peer_handovers x where x.id = hid;
    select a.actor into act from clinic_finance.audit a where a.entity_id = p_from and a.action = 'shift_reviewed' order by a.id desc limit 1;
    raise exception 'PROBE|giver shift %|reviewed_by %|audit actor %|handover % amount %', st, coalesce(rby::text, 'null'), coalesce(act::text, 'none'), hst, amt;
  exception when others then
    get stacked diagnostics err = message_text;
    execute 'reset role';
  end;
  return case when err like 'PROBE|%' then 'OK end to end: ' || substr(err, 7) else 'FAILED at ' || stage || ': ' || err end;
end $f$;

do $t$
declare r record; sid uuid; giver uuid; guid uuid; ish uuid; hold uuid; huid uuid; o jsonb; lst text := '';
begin
  for r in select ir.register_id, ir.active, g.name reg, s.id sid, s.cashier_id, ad.name holder, s.opened_at
             from clinic_finance.intermediate_registers ir join clinic_finance.registers g on g.id = ir.register_id
             left join clinic_finance.shifts s on s.register_id = ir.register_id and s.status = 'open' and s.ended_at is null
             left join public.admins ad on ad.id = s.cashier_id order by ir.register_id loop
    lst := lst || r.register_id || ' «' || r.reg || '» active ' || r.active || ' · open shift ' || coalesce(r.sid::text || ' (' || r.holder || ', since ' || to_char(r.opened_at at time zone 'Africa/Cairo', 'HH24:MI') || ' Cairo)', 'NONE') || ' | ';
    if ish is null and r.active and r.sid is not null then ish := r.sid; hold := r.cashier_id; end if;
  end loop;
  insert into _r(step, ok, detail) values ('01 intermediate registers', ish is not null, coalesce(nullif(lst, ''), 'none flagged'));
  select a.user_id into huid from public.admins a where a.id = hold;
  select s.id, s.cashier_id into sid, giver from clinic_finance.shifts s join clinic_finance.registers g on g.id = s.register_id
   where s.status = 'open' and s.ended_at is null and not coalesce(s.is_main, false) and g.treasury_kind = 'collection' and coalesce(s.opening_book, 0) = 0
     and not exists (select 1 from clinic_finance.intermediate_registers ir where ir.register_id = g.id)
     and not exists (select 1 from clinic_finance.entries e where e.shift_id = s.id)
     and not exists (select 1 from clinic_finance.peer_handovers x where x.from_shift = s.id and x.status = 'pending')
     and not exists (select 1 from clinic_finance.treasury_transfers t where t.from_shift = s.id and t.status = 'pending')
   order by (s.id::text like 'ed16f92d%') desc, s.opened_at limit 1;
  select a.user_id into guid from public.admins a where a.id = giver;
  insert into _r(step, ok, detail) values ('02 never-collected 0 shift', sid is not null, coalesce(sid::text, 'none open'));
  if sid is null or ish is null then return; end if;
  perform pg_temp.as_user(guid);
  o := public.clinic_finance_peer_handover('options', '{}'::jsonb, null);
  execute 'reset role';
  insert into _r(step, ok, detail) values ('03 the cashier''s options offer the intermediate',
    exists (select 1 from jsonb_array_elements(coalesce(o->'colleagues', '[]')) c where (c->>'shift_id')::uuid = ish and coalesce((c->>'intermediate')::boolean, false)),
    'colleagues: ' || coalesce((select string_agg(coalesce(c->>'name', '?') || case when coalesce((c->>'intermediate')::boolean, false) then ' ★' else '' end, ', ') from jsonb_array_elements(coalesce(o->'colleagues', '[]')) c), 'none')
      || ' · main offered ' || (o->'main' is not null and o->'main' <> 'null'::jsonb));
  insert into _p values ('a', pg_temp.probe(sid, guid, ish, huid, 'لا يوجد تحصيل اليوم')), ('b', pg_temp.probe(sid, guid, ish, huid, ''));
  insert into _r(step, ok, detail) select '04 PROBE A: 0 → intermediate with a reason, then «استلمت 0»', v like 'OK%', v from _p where k = 'a';
  insert into _r(step, ok, detail) select '05 PROBE B: 0 → intermediate WITHOUT a reason (info)', true, v from _p where k = 'b';
  insert into _r(step, ok, detail) select '06 nothing changed', s.status = 'open' and s.ended_at is null
     and not exists (select 1 from clinic_finance.peer_handovers x where x.from_shift = sid), s.status from clinic_finance.shifts s where s.id = sid;
end $t$;
select step, ok, detail from _r order by n;
rollback;
