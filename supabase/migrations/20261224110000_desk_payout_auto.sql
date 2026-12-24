-- Owner 2026-12-24: «عايز كمان موظف الاستقبال يقدر يصرف مستحقات الطبيب بدون طلب اعتماد صرف … طالما المبلغ اللي هيصرفه للطبيب مظبوط زي ما
-- السيستم بيقول … لكن لو في غلط وهو عايز يصلحه، عايز يعدل في نسبة تحصيل الطبيب، يبقى ده بطلب اعتماد».
-- For the reception desk payout only, replaces the approval of 2026-11-27 / 2026-12-14.
--   1. public.clinic_reception_doctor_payout 'request' carrying payload.expected (the amount the button showed):
--        * expected <> the amount the server computes now → refused, nothing saved («المبلغ اتغيّر»): what is shown = what is paid;
--        * nothing removed, no typed amount, and the desk's figure = the accounts' figure (doctor_payable_now) → approved and posted in the
--          SAME transaction, the same entry 'doctor_payment' 2120 → the drawer (or the drawer float) an approval posts;
--        * anything else → the pending request + approval exactly as before (auto_reason says why: edited / figures).
--      A request without payload.expected (a screen opened before the release) behaves exactly as before.
--   2. Recorded as it happened: created_by = the employee, reviewed_by stays empty, desk_payouts.auto = true, review_note and the entry text
--      say «صُرف تلقائي — مطابق للسيستم», audit 'desk_payout_auto'. Never another person's name.
--   3. Every refusal stays (own open shift of the branch, payable cap, pending request of the same doctor, workspace not live, end of
--      service …). Cash: least(shift cash, cash limit) minus the cash already sent and not received yet; when it is short the drawer float
--      pays as today, else the message says how much is missing and nothing is saved. lock_day() is taken first, so two people or two
--      presses at the same moment pay once.
--   4. clinic_finance.doctor_accounts(): «يتصرف له دلوقتي» / «مستني فلوس» counted the accounting invoices still waiting only, not the
--      reception cases still waiting; both now read the payout's own figure (doctor_held_fees), so the list = the payout limit.
--   5. The «طلب صرف … مستني اعتمادك» alert of the intermediate treasury is sent only when the request really waits.
-- clinic_finance.desk_auto_whole_days(): true = leaving out whole work days, as the day picker does, is still the system's amount (the server
-- re-checks every case against the days; one case of a chosen day removed, or a lower amount → approval). false = any left-out case waits.
-- Rename-wrap + anchored patches (old bodies in clinic_finance.desk_auto_saved_defs). Nothing removed.
-- Rollback: supabase/rollbacks/20261224110000_desk_payout_auto.rollback.sql · Live dry-run: tests/desk-payout-auto-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_reception_doctor_payout(text,jsonb,uuid)') is null or to_regprocedure('clinic_finance.desk_payout_from_collection(uuid,uuid)') is null
     or to_regprocedure('clinic_finance.float_doctor_pay(uuid)') is null or to_regprocedure('clinic_finance.shift_in_transit(uuid)') is null
     or to_regprocedure('clinic_finance.doctor_payable_now(text,uuid[])') is null or to_regprocedure('clinic_finance.desk_payable(text,uuid[])') is null
     or to_regprocedure('clinic_finance.workday_case(uuid)') is null or to_regclass('clinic_finance.desk_payout_review') is null
     or to_regprocedure('clinic_finance.intermediate_alert()') is null or not exists (select 1 from pg_trigger where tgname = 'intermediate_alert_doctor' and tgrelid = 'clinic_finance.doctor_payouts'::regclass) then
    raise exception 'مكونات صرف حساب الطبيب من الاستقبال غير موجودة'; end if;
  if to_regclass('clinic_finance.desk_auto_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.desk_auto_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.desk_auto_saved_defs enable row level security;
revoke all on clinic_finance.desk_auto_saved_defs from public, anon, authenticated;

alter table clinic_finance.desk_payouts add column auto boolean not null default false;

create function clinic_finance.desk_auto_whole_days() returns boolean language sql immutable set search_path = pg_catalog as $$ select true $$;
revoke all on function clinic_finance.desk_auto_whole_days() from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches
create function pg_temp.dpa_sub(d text, a text, b text, w text) returns text language plpgsql as $$
declare n int := (length(d) - length(replace(d, a, ''))) / length(a);
begin
  if n <> 1 then raise exception '%: الجملة المتوقعة موجودة % مرة بدل مرة واحدة (md5 %)', w, n, md5(d); end if;
  return replace(d, a, b);
end $$;

-- entry_people: since 20261218610000 the public name is a thin read-only shell and the body sits in ro_inner → the body is the one patched
insert into clinic_finance.desk_auto_saved_defs(sig, def)
select s, pg_get_functiondef(s::regprocedure) from unnest(array[
  'clinic_finance.desk_payout_from_collection(uuid,uuid)', 'clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)',
  'public.clinic_finance_doctor_payout_receipt(uuid)', case when to_regprocedure('ro_inner.clinic_finance_entry_people(uuid[])') is not null then 'ro_inner.clinic_finance_entry_people(uuid[])'
    else 'public.clinic_finance_entry_people(uuid[])' end, 'clinic_finance.doctor_accounts()']) s;

do $$
declare d text; w text;
begin
  -- a collection drawer pays a desk payout inside its approval — or inside the automatic one, for the employee's own request
  w := 'clinic_finance.desk_payout_from_collection(uuid,uuid)'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, 'and p_shift is not null and clinic_finance.desk_approver() and exists (', 'and p_shift is not null and exists (', w);
  d := pg_temp.dpa_sub(d, 'and q.created_by is distinct from public.my_admin_id())',
    'and ((clinic_finance.desk_approver() and q.created_by is distinct from public.my_admin_id()) or (d.auto and q.created_by = public.my_admin_id())))', w);
  execute d;

  w := 'clinic_finance.desk_payout_json(clinic_finance.doctor_payouts)'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, '''reviewed_by'', (select coalesce(nullif(a.name, ''''), a.email) from public.admins a where a.id = q.reviewed_by),',
    '''auto'', d.auto, ''reviewed_by'', case when d.auto then ''السيستم — المبلغ مطابق'' else (select coalesce(nullif(a.name, ''''), a.email) from public.admins a where a.id = q.reviewed_by) end,', w);
  execute d;

  w := 'public.clinic_finance_doctor_payout_receipt(uuid)'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, '''reviewed_by_name'', (select a.name from public.admins a where a.id = q.reviewed_by),',
    '''reviewed_by_name'', case when exists (select 1 from clinic_finance.desk_payouts da where da.payout_id = q.id and da.auto) then ''السيستم — المبلغ مطابق'' else (select a.name from public.admins a where a.id = q.reviewed_by) end,', w);
  execute d;

  select sig, def into w, d from clinic_finance.desk_auto_saved_defs where sig like '%.clinic_finance_entry_people(uuid[])';
  d := pg_temp.dpa_sub(d, '''approved_by'', case when o.ap is not null',
    '''approved_by'', case when exists (select 1 from clinic_finance.desk_payouts da where da.payout_id = e.source_id and da.auto) then ''السيستم — المبلغ مطابق''
                                 when o.ap is not null', w);
  execute d;

  w := 'clinic_finance.doctor_accounts()'; select def into d from clinic_finance.desk_auto_saved_defs where sig = w;
  d := pg_temp.dpa_sub(d, 'clinic_finance.doctor_balance(k.doctor_key, clinic_finance.doctor_view_branches()) balance,',
    'clinic_finance.doctor_balance(k.doctor_key, clinic_finance.doctor_view_branches()) balance,
      clinic_finance.doctor_held_fees_before_rx(k.doctor_key, clinic_finance.doctor_view_branches()) + rxw.fees held, rxw.n rx_waiting,', w);
  d := pg_temp.dpa_sub(d, 'left join pay on pay.doctor_key = k.doctor_key)',
    'left join pay on pay.doctor_key = k.doctor_key
    left join lateral (select coalesce(sum(rr.fee), 0) fees, count(*) filter (where rr.fee > 0) n
                         from clinic_finance.desk_rx_fees(k.doctor_key, clinic_finance.doctor_view_branches()) rr where not rr.paid) rxw on true)', w);
  d := pg_temp.dpa_sub(d, '''waiting'', round(r.waiting, 2), ''waiting_invoices'', r.waiting_invoices,', '''waiting'', round(r.held, 2), ''waiting_invoices'', r.waiting_invoices + r.rx_waiting,', w);
  d := pg_temp.dpa_sub(d, 'round(greatest(0, r.balance - r.waiting), 2)', 'round(greatest(0, r.balance - r.held), 2)', w);
  d := pg_temp.dpa_sub(d, 'order by greatest(0, r.balance - r.waiting) desc', 'order by greatest(0, r.balance - r.held) desc', w);
  execute d;
end $$;

-- ------------------------------------------------------------------------------------------------ the alert only when it waits
-- the setting is '1' while a request that may pay itself is being saved, '2' when that request turned out to wait (then the same alert is sent)
drop trigger intermediate_alert_doctor on clinic_finance.doctor_payouts;
create trigger intermediate_alert_doctor after insert on clinic_finance.doctor_payouts for each row
  when (coalesce(current_setting('swnw.desk_payout_auto', true), '') <> '1') execute function clinic_finance.intermediate_alert();
create trigger intermediate_alert_doctor_waits after update of status on clinic_finance.doctor_payouts for each row
  when (coalesce(current_setting('swnw.desk_payout_auto', true), '') = '2' and new.status = 'pending') execute function clinic_finance.intermediate_alert();

-- ------------------------------------------------------------------------------------------------ the request that pays
alter function public.clinic_reception_doctor_payout(text, jsonb, uuid) rename to doctor_payout_before_auto;
alter function public.doctor_payout_before_auto(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.doctor_payout_before_auto(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_doctor_payout(p_action text, p_payload jsonb, p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- automatic desk payout (20261224110000)
declare me uuid := public.my_admin_id(); out jsonb; q clinic_finance.doctor_payouts%rowtype; rv clinic_finance.desk_payout_review%rowtype;
  v_expected numeric; v_from date; v_to date; v_key text; v_branch uuid; v_desk numeric; v_cap numeric; v_why text; v_whole boolean; v_net numeric; v_have numeric;
  v_mark constant text := 'صُرف تلقائي — مطابق للسيستم';
begin
  if p_action is distinct from 'request' or jsonb_typeof(p_payload) is distinct from 'object' or nullif(p_payload->>'expected', '') is null then
    return clinic_finance.doctor_payout_before_auto(p_action, p_payload, p_token);
  end if;
  if me is null then raise exception 'سجل الدخول'; end if;
  begin
    v_expected := (p_payload->>'expected')::numeric;
    v_from := nullif(p_payload->>'work_from', '')::date; v_to := nullif(p_payload->>'work_to', '')::date;
  exception when others then raise exception 'راجع المبلغ أو يوم الشغل'; end;
  p_payload := p_payload - 'expected' - 'work_from' - 'work_to';
  perform clinic_finance.lock_day();   -- one payout at a time: a second press or a second person waits here, then sees the first one
  if p_token is not null and exists (select 1 from clinic_finance.doctor_payouts x where x.created_by = me and x.token = p_token) then
    return clinic_finance.doctor_payout_before_auto(p_action, p_payload, p_token);   -- same press again: the first answer
  end if;
  select nullif(btrim(pr.doctor_key), ''), clinic_finance.ws_branch(pr.workspace_id) into v_key, v_branch from clinic_reception.providers pr
   where pr.id = clinic_finance.uuid_or_null(p_payload->>'provider_id') and pr.workspace_id = clinic_finance.uuid_or_null(p_payload->>'workspace_id');
  if v_key is not null then
    select coalesce(sum(x.fee), 0) into v_desk from clinic_finance.desk_payable(v_key, array[v_branch]) x;
    v_cap := clinic_finance.doctor_payable_now(v_key, array[v_branch]);
  end if;

  perform set_config('swnw.desk_payout_auto', '1', true);
  out := clinic_finance.doctor_payout_before_auto(p_action, p_payload, p_token);   -- every check as before; the request is saved pending
  perform set_config('swnw.desk_payout_auto', '', true);
  select * into q from clinic_finance.doctor_payouts x where x.id = (out->>'id')::uuid for update;
  if not found or q.status <> 'pending' or q.created_by <> me then return out; end if;
  if v_expected is distinct from q.gross then
    raise exception 'المبلغ اتغيّر من وقت ما فتحت الشاشة (كان % وبقى %) — راجع الحالات واضغط تاني', trim_scale(v_expected), trim_scale(q.gross) using hint = 'amount_changed'; end if;

  select * into rv from clinic_finance.desk_payout_review x where x.payout_id = q.id;
  if found then
    v_whole := clinic_finance.desk_auto_whole_days() and v_from is not null and v_to is not null and rv.requested_gross = rv.kept
      and not exists (select 1 from jsonb_array_elements(rv.removed) e
                       where coalesce(((clinic_finance.workday_case((e->>'invoice_id')::uuid))->>'work_day')::date between v_from and v_to, true))
      and not exists (select 1 from (select k.invoice_id inv from clinic_finance.doctor_payout_invoices k where k.payout_id = q.id
                                     union all select k.rx_invoice_id from clinic_finance.desk_payout_rx k where k.payout_id = q.id) c
                       where ((clinic_finance.workday_case(c.inv))->>'work_day')::date not between v_from and v_to);
    if not v_whole then v_why := 'edited'; end if;
  end if;
  if v_why is null and v_desk is distinct from v_cap then v_why := 'figures'; end if;
  if v_why is not null then
    perform set_config('swnw.desk_payout_auto', '2', true);
    update clinic_finance.doctor_payouts set status = status where id = q.id;   -- sends the alert the insert held back
    perform set_config('swnw.desk_payout_auto', '', true);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_needs_approval', q.id,
      jsonb_build_object('why', v_why, 'desk', v_desk, 'accounts', v_cap, 'gross', q.gross));
    return out || jsonb_build_object('auto', false, 'auto_reason', v_why);
  end if;

  v_net := q.gross - q.withheld;
  v_have := least(clinic_finance.shift_cash(q.shift_id), clinic_finance.cash_limit(q.shift_id)) - clinic_finance.shift_in_transit(q.shift_id);
  update clinic_finance.desk_payouts set auto = true where payout_id = q.id;
  if v_have >= v_net then
    perform clinic_finance.post('doctor_payment', q.id, 'صرف مستحقات طبيب — ' || q.reference || ' — ' || v_mark, q.shift_id, '2120', '1111', v_net);
  else
    begin
      perform clinic_finance.float_doctor_pay(q.id);
    exception when raise_exception then
      raise exception 'الكاش اللي معاك في الدرج % والمطلوب للدكتور % — ناقص %، والعهدة مش مغطياه. كمّل الكاش وبعدين اصرف',
        trim_scale(greatest(v_have, 0)), trim_scale(v_net), trim_scale(v_net - greatest(v_have, 0)) using hint = 'cash_short', detail = sqlerrm;
    end;
    update clinic_finance.float_moves set reviewed_by = null, review_note = v_mark where payout_id = q.id;
  end if;
  update clinic_finance.doctor_payouts set status = 'approved', reviewed_by = null, reviewed_at = now(), review_note = v_mark where id = q.id returning * into q;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'desk_payout_auto', q.id,
    jsonb_build_object('gross', q.gross, 'expected', v_expected, 'accounts', v_cap, 'shift_id', q.shift_id, 'work_from', v_from, 'work_to', v_to));
  return out || clinic_finance.desk_review_merge(clinic_finance.desk_payout_json(q));
end $$;
revoke all on function public.clinic_reception_doctor_payout(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_doctor_payout(text, jsonb, uuid) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
