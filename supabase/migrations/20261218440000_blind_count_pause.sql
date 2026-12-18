-- 20261218440000 — pause the blind count for now (owner via Main 10, 2026-12-18: «مش قولنا نوقف العد الأعمي دا مؤقتا»).
-- The smallest reversible switch: the EXISTING setting clinic_finance.blind_count_settings (20261126220000, changed only by the super
-- admin / financial manager through public.clinic_finance_blind_count('set', true|false), audited 'blind_count_setting') now governs
-- EVERY masking site, not only «حركات اليوم» and the close-shift snapshot. This file turns it OFF (= paused); turning it back ON with
-- the same RPC restores today's blind behaviour exactly, with no new release.
--
-- Masking sites (all of them, as of origin/main 2026-12-18) and what «paused» does:
--   1. clinic_finance.blind_mask (20261218160000) — strips expected_amount / difference / available / handover_difference / expected for
--      non-reviewers from clinic_finance_peer_handover, clinic_finance_treasury_command, clinic_finance_end_empty.
--      → renamed blind_mask_before_switch; the new blind_mask returns its input untouched while paused (the cashier sees «المتاح في الدرج»).
--   2. clinic_finance_peer_handover 'inbox' / 'accept' (20261218180000) — blind receipt: the receiver's incoming[] / accept answer lose
--      amount / counts / sent_amount; caps {accept_counted, blind_receipt}.
--      → outer wrapper: while paused the rows get them back from clinic_finance.peer_handovers, caps become
--        {accept_counted:false, blind_receipt:false, blind_paused:true} so the screens use their existing pre-blind path (amount,
--        «استلمت», «رفض»). A counted 'accept' is still accepted by the server (unchanged).
--   3. clinic_finance_treasury_command 'transfer_review' with counted (20261218220000) — strips amount / counts / sent_amount /
--      difference / expected_amount. → restored from clinic_finance.treasury_transfers while paused.
--   4. clinic_finance_main_custody 'status' (20261218220000) — pending[].amount stripped for the holder; caps. → restored; caps as in 2.
--   5. clinic_finance_main_count_status (20261218220000) — caps only. → caps as in 2.
--   6. clinic_review_inbox (20261218220000 / 20261218290000) — handovers[] rows with blind_receipt lose amount; late_handover rows have
--      amount null for their receiver. → restored from the tables; blind_receipt false; handover_caps as in 2.
--   7. clinic_reception_shift_handovers (20261218170000) — the cashier's own unreviewed shift loses items[].difference / expected and
--      net_difference. → restored from the rows while paused.
--   8. clinic_finance_intermediate 'status' (20261218210000) — in_drawer / available / incoming_amount only for reviewers / approvers.
--      → added for the holder too while paused.
--   Already following the switch (untouched): 20261127020000 close-shift snapshot (blind_reveal), 20261126220000 «حركات اليوم».
--   Left as is: public.clinic_finance_shift_available (a reviewers-only RPC; the cashier gets «available» from site 1 while paused).
-- Unchanged: the count / difference logic, handover differences, shift_available, cash cases, ledger, audit. Only what the RPCs RETURN.
-- Wrappers by rename (bodies untouched, still called first): public.X → clinic_finance.<x>_before_switch. The setting's previous value is
-- saved in clinic_finance.blind_count_pause_saved for the exact rollback.
-- Rollback: supabase/rollbacks/20261218440000_blind_count_pause.rollback.sql — live dry-run: tests/blind-count-pause-live-rollback.sql
-- grant-decision: clinic_finance.blind_on (revoked in the multi-function «revoke all on function …» list below)
-- grant-decision: clinic_finance.blind_paused_caps (revoked in the multi-function «revoke all on function …» list below)
begin;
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
commit;
