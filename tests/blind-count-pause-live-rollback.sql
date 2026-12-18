-- LIVE DRY-RUN of 20261218440000_blind_count_pause.sql (pause the blind count) — run the WHOLE file; everything ROLLS BACK.
-- No fixture rows: real staff are impersonated (claims + role authenticated) and only READ; the switch is flipped inside the transaction.
--   01 body applied (setting paused, previous value saved) · 02 blind_mask paused vs ON · 03 the seven wrappers + grants · 04 a real cashier:
--   colleague inbox + «تسليمات هذه الوردية» paused vs ON · 05 the financial manager: «للمراجعة النهاردة» / custody card / count status ·
--   06 the intermediate holder sees in_drawer · 07 the existing switch RPC on/off (audited), a cashier refused · 08 the rollback body.
-- Steps 04–06 say «skipped» when nobody is in that state right now. Results are collected in variables and written after «reset role».
do $g$ begin
  if to_regclass('clinic_finance.blind_count_pause_saved') is not null then raise exception '20261218440000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.blind_count_pause_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.blind_count_settings') is null or to_regprocedure('public.clinic_finance_blind_count(text,boolean)') is null
     or to_regprocedure('clinic_finance.blind_mask(jsonb)') is null
     or to_regprocedure('public.clinic_finance_peer_handover(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_treasury_command(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_main_custody(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_main_count_status()') is null
     or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('public.clinic_reception_shift_handovers(uuid[])') is null
     or to_regprocedure('public.clinic_finance_intermediate(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.main_custody_before_receipt(text,jsonb,uuid)') is null
     or to_regprocedure('clinic_finance.intermediate_available(uuid)') is null then
    raise exception 'المكونات المطلوبة مش موجودة (إعداد العدّ الأعمى / الاستلام بالعدّ 20261218180000 و20261218220000 / تسليمات الوردية / الخزينة الوسيطة)'; end if;
end $$;

-- the setting's value before this file (exact rollback)
create table clinic_finance.blind_count_pause_saved(id boolean primary key default true check (id), had_row boolean not null, enabled boolean,
  updated_by uuid, updated_at timestamptz);
alter table clinic_finance.blind_count_pause_saved enable row level security;
revoke all on clinic_finance.blind_count_pause_saved from public, anon, authenticated;
insert into clinic_finance.blind_count_pause_saved(id, had_row, enabled, updated_by, updated_at)
select true, s.id is not null, s.enabled, s.updated_by, s.updated_at
  from (select 1) one left join clinic_finance.blind_count_settings s on s.id;

-- is the blind count ON? (no row = ON: the safe side)
create function clinic_finance.blind_on() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select enabled from clinic_finance.blind_count_settings where id), true);
$$;
create function clinic_finance.blind_paused_caps() returns jsonb
language sql immutable set search_path = pg_catalog, public as $$
  select '{"accept_counted": false, "blind_receipt": false, "blind_paused": true}'::jsonb;
$$;
revoke all on function clinic_finance.blind_on(), clinic_finance.blind_paused_caps() from public, anon, authenticated;

-- 1. blind_mask follows the switch (its old body's recursion calls the new name: same rule at every depth)
alter function clinic_finance.blind_mask(jsonb) rename to blind_mask_before_switch;
revoke all on function clinic_finance.blind_mask_before_switch(jsonb) from public, anon, authenticated;
create function clinic_finance.blind_mask(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if p is null or not clinic_finance.blind_on() then return p; end if;
  return clinic_finance.blind_mask_before_switch(p);
end $$;
revoke all on function clinic_finance.blind_mask(jsonb) from public, anon, authenticated;

-- 2. colleague handover: inbox / accept
alter function public.clinic_finance_peer_handover(text, jsonb, uuid) rename to peer_handover_before_switch;
alter function public.peer_handover_before_switch(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.peer_handover_before_switch(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_peer_handover(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.peer_handover_before_switch(p_action, p_payload, p_token);
begin
  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  if p_action = 'inbox' then
    if v ? 'caps' then v := v || jsonb_build_object('caps', (v->'caps') || clinic_finance.blind_paused_caps()); end if;
    if jsonb_typeof(v->'incoming') = 'array' then
      v := jsonb_set(v, '{incoming}', coalesce((select jsonb_agg(case when e ? 'amount' then e
               else e || coalesce((select jsonb_build_object('amount', h.amount, 'counts', to_jsonb(h)->'counts', 'sent_amount', to_jsonb(h)->'sent_amount')
                                     from clinic_finance.peer_handovers h where h.id = nullif(e->>'id', '')::uuid), '{}'::jsonb) end order by o)
             from jsonb_array_elements(v->'incoming') with ordinality x(e, o)), '[]'::jsonb));
    end if;
  elsif p_action = 'accept' and v ? 'id' and not v ? 'amount' then
    v := v || coalesce((select jsonb_build_object('amount', h.amount, 'counts', to_jsonb(h)->'counts', 'sent_amount', to_jsonb(h)->'sent_amount')
                          from clinic_finance.peer_handovers h where h.id = nullif(v->>'id', '')::uuid), '{}'::jsonb);
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;

-- 3. «استلم بالعدّ» in the main treasury
alter function public.clinic_finance_treasury_command(text, jsonb, uuid) rename to treasury_command_before_switch;
alter function public.treasury_command_before_switch(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.treasury_command_before_switch(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_treasury_command(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.treasury_command_before_switch(p_action, p_payload, p_token);
begin
  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' or p_action is distinct from 'transfer_review' or not v ? 'id' or v ? 'amount' then return v; end if;
  return v || coalesce((select jsonb_build_object('amount', t.amount, 'counts', to_jsonb(t)->'counts', 'sent_amount', to_jsonb(t)->'sent_amount',
                                                  'difference', to_jsonb(t)->'difference', 'expected_amount', to_jsonb(t)->'expected_amount')
                          from clinic_finance.treasury_transfers t where t.id = nullif(v->>'id', '')::uuid), '{}'::jsonb);
end $$;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

-- 4. main custody «تسليمات مستنية استلامك»
alter function public.clinic_finance_main_custody(text, jsonb, uuid) rename to main_custody_before_switch;
alter function public.main_custody_before_switch(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.main_custody_before_switch(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_main_custody(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.main_custody_before_switch(p_action, p, p_token);
begin
  if clinic_finance.blind_on() or p_action is distinct from 'status' or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  if v ? 'caps' then v := v || jsonb_build_object('caps', (v->'caps') || clinic_finance.blind_paused_caps()); end if;
  if jsonb_typeof(v->'pending') = 'array' then
    v := jsonb_set(v, '{pending}', coalesce((select jsonb_agg(case when e ? 'amount' then e
             else e || coalesce((select jsonb_build_object('amount', t.amount) from clinic_finance.treasury_transfers t where t.id = nullif(e->>'id', '')::uuid), '{}'::jsonb) end
             order by o) from jsonb_array_elements(v->'pending') with ordinality x(e, o)), '[]'::jsonb));
  end if;
  return v;
end $$;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;

-- 5. main count status: caps only
alter function public.clinic_finance_main_count_status() rename to main_count_status_before_switch;
alter function public.main_count_status_before_switch() set schema clinic_finance;
revoke all on function clinic_finance.main_count_status_before_switch() from public, anon, authenticated;
create function public.clinic_finance_main_count_status() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.main_count_status_before_switch();
begin
  if not clinic_finance.blind_on() and jsonb_typeof(v) = 'object' and v ? 'caps' then
    v := v || jsonb_build_object('caps', (v->'caps') || clinic_finance.blind_paused_caps()); end if;
  return v;
end $$;
revoke all on function public.clinic_finance_main_count_status() from public, anon;
grant execute on function public.clinic_finance_main_count_status() to authenticated;

-- 6. «للمراجعة النهاردة»
alter function public.clinic_review_inbox() rename to review_inbox_before_switch;
alter function public.review_inbox_before_switch() set schema clinic_finance;
revoke all on function clinic_finance.review_inbox_before_switch() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.review_inbox_before_switch();
begin
  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'object' then return v; end if;
  if jsonb_typeof(v->'handovers') = 'array' then
    v := jsonb_set(v, '{handovers}', coalesce((select jsonb_agg(case when coalesce((e->>'blind_receipt')::boolean, false) or not e ? 'amount'
             then e || jsonb_build_object('blind_receipt', false) || coalesce((select jsonb_build_object('amount', t.amount)
                    from clinic_finance.treasury_transfers t where t.id = nullif(e->>'id', '')::uuid), '{}'::jsonb)
             else e end order by o) from jsonb_array_elements(v->'handovers') with ordinality x(e, o)), '[]'::jsonb));
  end if;
  if v ? 'handover_caps' then v := v || jsonb_build_object('handover_caps', (v->'handover_caps') || clinic_finance.blind_paused_caps()); end if;
  if jsonb_typeof(v->'requests') = 'array' then
    v := jsonb_set(v, '{requests}', coalesce((select jsonb_agg(case when e->>'source' = 'late_handover' and jsonb_typeof(e->'amount') is distinct from 'number'
             then e || coalesce((select jsonb_build_object('amount', h.amount) from clinic_finance.peer_handovers h where h.id = nullif(e->>'id', '')::uuid), '{}'::jsonb)
             else e end order by o) from jsonb_array_elements(v->'requests') with ordinality x(e, o)), '[]'::jsonb));
  end if;
  return v;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

-- 7. «تسليمات هذه الوردية»: the cashier's own unreviewed shift gets its differences back
alter function public.clinic_reception_shift_handovers(uuid[]) rename to shift_handovers_before_switch;
alter function public.shift_handovers_before_switch(uuid[]) set schema clinic_finance;
revoke all on function clinic_finance.shift_handovers_before_switch(uuid[]) from public, anon, authenticated;
create function public.clinic_reception_shift_handovers(p_shifts uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.shift_handovers_before_switch(p_shifts); s jsonb; items jsonb; out jsonb := '[]'::jsonb;
begin
  if clinic_finance.blind_on() or jsonb_typeof(v) is distinct from 'array' then return v; end if;
  for s in select e from jsonb_array_elements(v) with ordinality x(e, o) order by o loop
    if jsonb_typeof(s->'items') = 'array' then
      select coalesce(jsonb_agg(case when i ? 'difference' then i else i || coalesce(case i->>'kind'
               when 'peer' then (select jsonb_build_object('difference', to_jsonb(h)->'difference', 'expected', to_jsonb(h)->'expected_amount')
                                   from clinic_finance.peer_handovers h where h.id = nullif(i->>'id', '')::uuid)
               when 'main' then (select jsonb_build_object('difference', to_jsonb(t)->'difference', 'expected', to_jsonb(t)->'expected_amount')
                                   from clinic_finance.treasury_transfers t where t.id = nullif(i->>'id', '')::uuid) end, '{}'::jsonb) end order by o), '[]'::jsonb)
        into items from jsonb_array_elements(s->'items') with ordinality y(i, o);
      s := s || jsonb_build_object('items', items);
      if jsonb_typeof(s->'net_difference') is distinct from 'number' then
        s := s || jsonb_build_object('net_difference', coalesce((select sum((i->>'difference')::numeric) from jsonb_array_elements(items) i
               where i->>'status' in ('accepted', 'approved') and jsonb_typeof(i->'difference') = 'number'), 0));
      end if;
    end if;
    out := out || jsonb_build_array(s);
  end loop;
  return out;
end $$;
revoke all on function public.clinic_reception_shift_handovers(uuid[]) from public, anon;
grant execute on function public.clinic_reception_shift_handovers(uuid[]) to authenticated;

-- 8. intermediate treasury 'status': the holder sees in_drawer / available / incoming_amount too
alter function public.clinic_finance_intermediate(text, jsonb, uuid) rename to intermediate_before_switch;
alter function public.intermediate_before_switch(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.intermediate_before_switch(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_intermediate(p_action text, p jsonb default '{}'::jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb := clinic_finance.intermediate_before_switch(p_action, p, p_token); sid uuid;
begin
  if clinic_finance.blind_on() or p_action is distinct from 'status' or jsonb_typeof(v->'shift') is distinct from 'object' or (v->'shift') ? 'in_drawer' then return v; end if;
  sid := nullif(v->'shift'->>'id', '')::uuid;
  if sid is null then return v; end if;
  return jsonb_set(v, '{shift}', (v->'shift') || jsonb_build_object(
    'in_drawer', clinic_finance.shift_available(sid),
    'available', clinic_finance.intermediate_available(sid),
    'incoming_amount', (select coalesce(sum(h.amount), 0) from clinic_finance.peer_handovers h where h.to_shift = sid and h.status = 'pending')));
end $$;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;

-- pause it now (the super admin / financial manager turns it back on with clinic_finance_blind_count('set', true))
insert into clinic_finance.blind_count_settings(id, enabled) values (true, false) on conflict (id) do update set enabled = false, updated_at = now();
-- <<< body <<<

do $t$
declare st clinic_finance.blind_count_settings%rowtype; sv clinic_finance.blind_count_pause_saved%rowtype; m1 jsonb; m2 jsonb; f text; bad text := '';
  c_id uuid; c_u uuid; fm_id uuid; fm_u uuid; su_u uuid; ih_u uuid; ok boolean;
  ib_p jsonb; ib_o jsonb; sh_p jsonb; sh_o jsonb; e_p text; e_o text; e2_p text; e2_o text;
  ri_p jsonb; ri_o jsonb; cu_p jsonb; cu_o jsonb; mc_p jsonb; mc_o jsonb; er text; eo text; ec text; eco text; emc text; emco text;
  it_p jsonb; eit text; set_on jsonb; set_off jsonb; e_set text; e_rec text; n_aud int;
begin
  -- 01 body applied: paused, previous value saved, helpers there
  select * into st from clinic_finance.blind_count_settings where id;
  select * into sv from clinic_finance.blind_count_pause_saved where id;
  insert into _r(step, ok, detail) values ('01 body applied: setting paused, previous value saved',
    st.enabled = false and sv.id and to_regprocedure('clinic_finance.blind_on()') is not null and to_regprocedure('clinic_finance.blind_mask_before_switch(jsonb)') is not null,
    'enabled now=' || coalesce(st.enabled::text, 'null') || ' · saved: row=' || coalesce(sv.had_row::text, 'null') || ' enabled=' || coalesce(sv.enabled::text, 'null'));

  -- 02 blind_mask follows the switch (no login here = not a reviewer)
  m1 := clinic_finance.blind_mask('{"a":1,"available":5,"x":[{"expected":2,"b":3}]}'::jsonb);
  update clinic_finance.blind_count_settings set enabled = true where id;
  m2 := clinic_finance.blind_mask('{"a":1,"available":5,"x":[{"expected":2,"b":3}]}'::jsonb);
  update clinic_finance.blind_count_settings set enabled = false where id;
  insert into _r(step, ok, detail) values ('02 blind_mask: paused = untouched, ON = stripped as before',
    m1 = '{"a":1,"available":5,"x":[{"expected":2,"b":3}]}'::jsonb and m2 = '{"a":1,"x":[{"b":3}]}'::jsonb, 'paused=' || m1::text || ' · on=' || coalesce(m2::text, 'null'));

  -- 03 the seven public RPCs are the wrappers, executable by authenticated only
  foreach f in array array['public.clinic_finance_peer_handover(text,jsonb,uuid)', 'public.clinic_finance_treasury_command(text,jsonb,uuid)',
      'public.clinic_finance_main_custody(text,jsonb,uuid)', 'public.clinic_finance_main_count_status()', 'public.clinic_review_inbox()',
      'public.clinic_reception_shift_handovers(uuid[])', 'public.clinic_finance_intermediate(text,jsonb,uuid)'] loop
    if not exists (select 1 from pg_proc where oid = f::regprocedure and prosrc like '%_before_switch(%') or not has_function_privilege('authenticated', f, 'execute')
       or has_function_privilege('anon', f, 'execute') then bad := bad || f || ' '; end if;
  end loop;
  insert into _r(step, ok, detail) values ('03 seven wrappers + grants', bad = '', coalesce(nullif(bad, ''), 'all 7 ok'));

  -- 04 a real cashier with an unreviewed collection shift: inbox + «تسليمات هذه الوردية», paused vs ON
  select a.id, a.user_id into c_id, c_u from public.admins a join clinic_finance.shifts s on s.cashier_id = a.id and s.status <> 'reviewed' and not coalesce(s.is_main, false)
   where a.active and a.user_id is not null order by s.opened_at desc limit 1;
  if c_u is null then
    insert into _r(step, ok, detail) values ('04 cashier: inbox + shift handovers', true, 'skipped: no cashier with an unreviewed shift right now');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', c_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', c_u::text, true);
    execute 'set local role authenticated';
    begin ib_p := public.clinic_finance_peer_handover('inbox', '{}'::jsonb, null); exception when others then e_p := sqlerrm; end;
    begin sh_p := public.clinic_reception_shift_handovers(null); exception when others then e2_p := sqlerrm; end;
    execute 'reset role';
    update clinic_finance.blind_count_settings set enabled = true where id;
    execute 'set local role authenticated';
    begin ib_o := public.clinic_finance_peer_handover('inbox', '{}'::jsonb, null); exception when others then e_o := sqlerrm; end;
    begin sh_o := public.clinic_reception_shift_handovers(null); exception when others then e2_o := sqlerrm; end;
    execute 'reset role';
    update clinic_finance.blind_count_settings set enabled = false where id;
    ok := (e_p is null or e_o is not null) and (e2_p is null or e2_o is not null)
      and (ib_p is null or not ib_p ? 'caps' or (ib_p->'caps'->>'blind_receipt') = 'false')
      and (ib_o is null or not ib_o ? 'caps' or (ib_o->'caps'->>'blind_receipt') = 'true')
      and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(ib_p->'incoming') = 'array' then ib_p->'incoming' else '[]' end) e where not e ? 'amount')
      and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(sh_p) = 'array' then sh_p else '[]' end) s,
                        jsonb_array_elements(case when jsonb_typeof(s->'items') = 'array' then s->'items' else '[]' end) i where not i ? 'difference');
    insert into _r(step, ok, detail) values ('04 cashier: inbox + shift handovers', ok,
      'incoming=' || coalesce(jsonb_array_length(ib_p->'incoming'), 0) || ' caps paused/on=' || coalesce(ib_p->'caps'->>'blind_receipt', '-') || '/' || coalesce(ib_o->'caps'->>'blind_receipt', '-')
      || ' · shifts=' || coalesce(jsonb_array_length(sh_p), 0) || ' items paused with difference=' ||
      (select count(*) from jsonb_array_elements(case when jsonb_typeof(sh_p) = 'array' then sh_p else '[]' end) s, jsonb_array_elements(case when jsonb_typeof(s->'items') = 'array' then s->'items' else '[]' end) i where i ? 'difference')
      || ' on=' || (select count(*) from jsonb_array_elements(case when jsonb_typeof(sh_o) = 'array' then sh_o else '[]' end) s, jsonb_array_elements(case when jsonb_typeof(s->'items') = 'array' then s->'items' else '[]' end) i where i ? 'difference')
      || coalesce(' · err paused: ' || e_p, '') || coalesce(' · err paused (handovers): ' || e2_p, ''));
  end if;

  -- 05 the financial manager: «للمراجعة النهاردة», custody card, main count status
  select a.id, a.user_id into fm_id, fm_u from public.admins a where a.active and a.user_id is not null and a.role = 'financial_manager' order by a.created_at limit 1;
  if fm_u is null then
    insert into _r(step, ok, detail) values ('05 FM: inbox / custody / count status', true, 'skipped: no active financial manager with a login');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm_u::text, true);
    execute 'set local role authenticated';
    begin ri_p := public.clinic_review_inbox(); exception when others then er := sqlerrm; end;
    begin cu_p := public.clinic_finance_main_custody('status', '{}'::jsonb, null); exception when others then ec := sqlerrm; end;
    begin mc_p := public.clinic_finance_main_count_status(); exception when others then emc := sqlerrm; end;
    execute 'reset role';
    update clinic_finance.blind_count_settings set enabled = true where id;
    execute 'set local role authenticated';
    begin ri_o := public.clinic_review_inbox(); exception when others then eo := sqlerrm; end;
    begin cu_o := public.clinic_finance_main_custody('status', '{}'::jsonb, null); exception when others then eco := sqlerrm; end;
    begin mc_o := public.clinic_finance_main_count_status(); exception when others then emco := sqlerrm; end;
    execute 'reset role';
    update clinic_finance.blind_count_settings set enabled = false where id;
    ok := (er is null or eo is not null) and (ec is null or eco is not null) and (emc is null or emco is not null)
      and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(ri_p->'handovers') = 'array' then ri_p->'handovers' else '[]' end) e
                       where not e ? 'amount' or coalesce((e->>'blind_receipt')::boolean, false))
      and (ri_p is null or not ri_p ? 'handover_caps' or (ri_p->'handover_caps'->>'blind_receipt') = 'false')
      and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(cu_p->'pending') = 'array' then cu_p->'pending' else '[]' end) e where not e ? 'amount')
      and (cu_p is null or not cu_p ? 'caps' or (cu_p->'caps'->>'blind_receipt') = 'false')
      and (mc_p is null or not mc_p ? 'caps' or (mc_p->'caps'->>'blind_receipt') = 'false')
      and (mc_o is null or not mc_o ? 'caps' or (mc_o->'caps'->>'blind_receipt') = 'true');
    insert into _r(step, ok, detail) values ('05 FM: inbox / custody / count status', ok,
      'handovers=' || coalesce(jsonb_array_length(ri_p->'handovers'), 0) || ' (on, without amount: '
      || (select count(*) from jsonb_array_elements(case when jsonb_typeof(ri_o->'handovers') = 'array' then ri_o->'handovers' else '[]' end) e where not e ? 'amount')
      || ') · custody pending=' || coalesce(jsonb_array_length(cu_p->'pending'), 0) || ' · count caps paused/on=' || coalesce(mc_p->'caps'->>'blind_receipt', '-') || '/' || coalesce(mc_o->'caps'->>'blind_receipt', '-')
      || coalesce(' · err paused inbox: ' || er, '') || coalesce(' · err paused custody: ' || ec, '') || coalesce(' · err paused count: ' || emc, ''));
  end if;

  -- 06 the intermediate treasury holder sees «في الدرج» while paused
  select a.user_id into ih_u from public.admins a join clinic_finance.shifts s on s.cashier_id = a.id and s.status = 'open' and s.ended_at is null
    join clinic_finance.intermediate_registers ir on ir.register_id = s.register_id and ir.active
   where a.active and a.user_id is not null order by s.opened_at desc limit 1;
  if ih_u is null then
    insert into _r(step, ok, detail) values ('06 intermediate holder: in_drawer while paused', true, 'skipped: no open intermediate shift right now');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', ih_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', ih_u::text, true);
    execute 'set local role authenticated';
    begin it_p := public.clinic_finance_intermediate('status', '{}'::jsonb, null); exception when others then eit := sqlerrm; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('06 intermediate holder: in_drawer while paused',
      eit is null and (jsonb_typeof(it_p->'shift') is distinct from 'object' or ((it_p->'shift') ? 'in_drawer' and (it_p->'shift') ? 'available' and (it_p->'shift') ? 'incoming_amount')),
      coalesce('error: ' || eit, 'shift keys: ' || coalesce((select string_agg(k, ',' order by k) from jsonb_object_keys(case when jsonb_typeof(it_p->'shift') = 'object' then it_p->'shift' else '{}' end) k), '-')));
  end if;

  -- 07 the existing switch RPC: the super admin turns it on / off (audited), a cashier cannot
  select a.user_id into su_u from public.admins a where a.active and a.user_id is not null and a.role in ('super_admin', 'financial_manager') order by a.role = 'super_admin' desc, a.created_at limit 1;
  if su_u is null then
    insert into _r(step, ok, detail) values ('07 switch RPC', false, 'no active super admin / financial manager with a login');
  else
    select count(*) into n_aud from clinic_finance.audit where action = 'blind_count_setting';
    perform set_config('request.jwt.claims', jsonb_build_object('sub', su_u, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', su_u::text, true);
    execute 'set local role authenticated';
    begin set_on := public.clinic_finance_blind_count('set', true); set_off := public.clinic_finance_blind_count('set', false); exception when others then e_set := sqlerrm; end;
    execute 'reset role';
    if c_u is not null and not exists (select 1 from public.admins a where a.user_id = c_u and a.role in ('super_admin', 'financial_manager')) then
      perform set_config('request.jwt.claims', jsonb_build_object('sub', c_u, 'role', 'authenticated')::text, true);
      perform set_config('request.jwt.claim.sub', c_u::text, true);
      execute 'set local role authenticated';
      begin perform public.clinic_finance_blind_count('set', true); exception when others then e_rec := sqlerrm; end;
      execute 'reset role';
    end if;
    select * into st from clinic_finance.blind_count_settings where id;
    insert into _r(step, ok, detail) values ('07 switch RPC: on / off audited, a cashier refused',
      e_set is null and (set_on->>'enabled') = 'true' and (set_off->>'enabled') = 'false' and st.enabled = false
      and (select count(*) from clinic_finance.audit where action = 'blind_count_setting') = n_aud + 2 and (c_u is null or e_rec is not null or exists (select 1 from public.admins a where a.user_id = c_u and a.role in ('super_admin', 'financial_manager'))),
      coalesce('error: ' || e_set, 'on=' || coalesce(set_on::text, '-') || ' off=' || coalesce(set_off::text, '-')) || coalesce(' · cashier: ' || e_rec, ''));
  end if;
end $t$;
create temp table _saved on commit drop as select * from clinic_finance.blind_count_pause_saved;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.blind_count_pause_saved') is null then raise exception 'الملف ده مش متطبّق'; end if;
end $$;

drop function public.clinic_finance_intermediate(text, jsonb, uuid);
alter function clinic_finance.intermediate_before_switch(text, jsonb, uuid) set schema public;
alter function public.intermediate_before_switch(text, jsonb, uuid) rename to clinic_finance_intermediate;
revoke all on function public.clinic_finance_intermediate(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_intermediate(text, jsonb, uuid) to authenticated;

drop function public.clinic_reception_shift_handovers(uuid[]);
alter function clinic_finance.shift_handovers_before_switch(uuid[]) set schema public;
alter function public.shift_handovers_before_switch(uuid[]) rename to clinic_reception_shift_handovers;
revoke all on function public.clinic_reception_shift_handovers(uuid[]) from public, anon;
grant execute on function public.clinic_reception_shift_handovers(uuid[]) to authenticated;

drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_switch() set schema public;
alter function public.review_inbox_before_switch() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

drop function public.clinic_finance_main_count_status();
alter function clinic_finance.main_count_status_before_switch() set schema public;
alter function public.main_count_status_before_switch() rename to clinic_finance_main_count_status;
revoke all on function public.clinic_finance_main_count_status() from public, anon;
grant execute on function public.clinic_finance_main_count_status() to authenticated;

drop function public.clinic_finance_main_custody(text, jsonb, uuid);
alter function clinic_finance.main_custody_before_switch(text, jsonb, uuid) set schema public;
alter function public.main_custody_before_switch(text, jsonb, uuid) rename to clinic_finance_main_custody;
revoke all on function public.clinic_finance_main_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_main_custody(text, jsonb, uuid) to authenticated;

drop function public.clinic_finance_treasury_command(text, jsonb, uuid);
alter function clinic_finance.treasury_command_before_switch(text, jsonb, uuid) set schema public;
alter function public.treasury_command_before_switch(text, jsonb, uuid) rename to clinic_finance_treasury_command;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

drop function public.clinic_finance_peer_handover(text, jsonb, uuid);
alter function clinic_finance.peer_handover_before_switch(text, jsonb, uuid) set schema public;
alter function public.peer_handover_before_switch(text, jsonb, uuid) rename to clinic_finance_peer_handover;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;

drop function clinic_finance.blind_mask(jsonb);
alter function clinic_finance.blind_mask_before_switch(jsonb) rename to blind_mask;
revoke all on function clinic_finance.blind_mask(jsonb) from public, anon, authenticated;

drop function clinic_finance.blind_on();
drop function clinic_finance.blind_paused_caps();

-- the setting as it was
delete from clinic_finance.blind_count_settings where id and not (select had_row from clinic_finance.blind_count_pause_saved where id);
update clinic_finance.blind_count_settings s set enabled = b.enabled, updated_by = b.updated_by, updated_at = b.updated_at
  from clinic_finance.blind_count_pause_saved b where s.id and b.id and b.had_row;
drop table clinic_finance.blind_count_pause_saved;
-- <<< rollback <<<

do $t$
declare st clinic_finance.blind_count_settings%rowtype; sv record; bad text := ''; f text;
begin
  select * into st from clinic_finance.blind_count_settings where id;
  select * into sv from _saved;
  foreach f in array array['public.clinic_finance_peer_handover(text,jsonb,uuid)', 'public.clinic_finance_treasury_command(text,jsonb,uuid)',
      'public.clinic_finance_main_custody(text,jsonb,uuid)', 'public.clinic_finance_main_count_status()', 'public.clinic_review_inbox()',
      'public.clinic_reception_shift_handovers(uuid[])', 'public.clinic_finance_intermediate(text,jsonb,uuid)', 'clinic_finance.blind_mask(jsonb)'] loop
    if to_regprocedure(f) is null or exists (select 1 from pg_proc where oid = f::regprocedure and (prosrc like '%_before_switch(%' or prosrc like '%blind_on()%')) then bad := bad || f || ' '; end if;
  end loop;
  insert into _r(step, ok, detail) values ('08 rollback body: old functions back, setting as saved',
    bad = '' and to_regprocedure('clinic_finance.blind_on()') is null and to_regclass('clinic_finance.blind_count_pause_saved') is null
    and ((sv.had_row and st.id and st.enabled is not distinct from sv.enabled and st.updated_at is not distinct from sv.updated_at) or (not sv.had_row and st.id is null)),
    coalesce(nullif(bad, ''), 'functions ok') || ' · setting enabled=' || coalesce(st.enabled::text, 'no row') || ' (saved ' || coalesce(sv.enabled::text, 'no row') || ')');
end $t$;

select step, ok, detail from _r order by n;
rollback;
