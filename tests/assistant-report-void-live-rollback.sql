-- Live dry-run of 20261208110000_assistant_report_void.sql (needs 20261208100000 — PR #1274 — applied first). ONE transaction ending in
-- ROLLBACK, run as postgres. Nothing is kept (the reports, the cancelled service, the actions and the audit are rolled back). Output: ONE
-- table. No patient names. Every assistant call runs AS a PLAIN reception account (xr_a / xr_e pick).
--   C1 can: report / void = true
--   P1 hold_report («في غلطة», kind price) on a real visit → pending, NO report filed («سجّل» changes nothing)
--   P2 confirm → the real clinic_finance_corrections('report'): one open report, by this member; «مستني الاعتماد»
--   P3 the same kind again → refused by the real function («فيه بلاغ مفتوح بنفس النوع»)
--   V1 hold_void on a not-executed service («ordered»; if none, the account adds one to an open visit in this transaction) → pending, unchanged
--   V2 confirm → the real «إلغاء الطلب»: the service is cancelled
--   V3 the same service again → refused («متلغية قبل كده»)
--   V4 hold_void on an executed service → mode report; confirm → a «service» report «إلغاء خدمة «…»: …», nothing cancelled directly
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «✦ مساعد الاستقبال» files a mistake report and cancels a service (owner 2026-12-08 via main chat 7; PR B after 20261208100000).
-- Same model: the sentence → the bullets (the right visit / service, what happens, the reason, who approves) → «سجّل» (nothing changes;
-- the real call is tried inside a rolled-back savepoint) → «أكّد» runs the SAME call the screen makes, as this member:
--   * hold_report {appointment_id, kind service|medicine|price|source|other, description} → «أكّد» = public.clinic_finance_corrections
--     ('report') — the reception's «في غلطة» report (20261206700000). The accounts fix it and the financial manager approves, as today.
--   * hold_void {order_id, reason}: a service of a visit —
--       not executed yet («ordered») → «أكّد» = clinic_reception_command('order_cancel', {id, reason}) — the visit card's «إلغاء الطلب»;
--       executed («completed»)      → «أكّد» = the same «في غلطة» report, kind 'service' («إلغاء خدمة «…»: السبب») → accounts → approval.
--     The assistant approves nothing; a request stays «مستني الاعتماد».
--   * can: + report (access 'view', as the report) / void (the same).
-- No direct write to business tables; only assistant_actions (its own log) and the ✦ audit. Rename-wrap: the previous body is kept as
-- clinic_reception.assistant_before_report_void (revoked). Nothing removed.
-- Rollback: supabase/rollbacks/20261208110000_assistant_report_void.rollback.sql
-- Live dry-run (rolled back): tests/assistant-report-void-live-rollback.sql
do $$ begin
  if to_regprocedure('clinic_reception.assistant_before_cancel_reschedule(uuid,text,jsonb)') is null or to_regprocedure('clinic_reception.assistant_try(uuid,text,jsonb)') is null then
    raise exception 'طبّق 20261208100000 الأول'; end if;
  if to_regprocedure('public.clinic_finance_corrections(text,jsonb,uuid)') is null then raise exception 'طبّق بلاغات الغلطات (20261206700000) الأول'; end if;
  if to_regprocedure('clinic_reception.assistant_before_report_void(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.assistant_actions drop constraint assistant_actions_kind_check;
alter table clinic_reception.assistant_actions add constraint assistant_actions_kind_check check (kind in ('book', 'collect', 'cancel', 'reschedule', 'report', 'void'));
alter table clinic_reception.assistant_actions drop constraint assistant_actions_target_check;
alter table clinic_reception.assistant_actions add constraint assistant_actions_target_check
  check ((kind in ('book', 'cancel', 'reschedule', 'report', 'void') and appointment_id is not null) or (kind = 'collect' and invoice_id is not null));

-- «في غلطة» tried inside a savepoint and rolled back (same checks / messages as the screen)
create function clinic_reception.assistant_try_report(p jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  begin
    perform public.clinic_finance_corrections('report', p, null);
    raise exception '__assistant_dry_ok__';
  exception when others then
    if sqlerrm <> '__assistant_dry_ok__' then raise; end if;
  end;
end $$;
revoke all on function clinic_reception.assistant_try_report(jsonb) from public, anon, authenticated;

alter function public.clinic_reception_assistant(uuid, text, jsonb) rename to assistant_before_report_void;
alter function public.assistant_before_report_void(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.assistant_before_report_void(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_assistant(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a clinic_reception.assistant_actions%rowtype; ap clinic_reception.appointments%rowtype;
  o clinic_reception.orders%rowtype; pl jsonb; why text; k text; nm text; r jsonb; boss boolean; ap_id uuid;
begin
  if p_action in ('hold_report', 'hold_void') then
    begin perform clinic_reception.assistant_sweep(); exception when others then null; end;
    if me is null then raise exception 'سجّل دخولك الأول'; end if;
    if p_workspace is null or jsonb_typeof(coalesce(p_payload, '{}')) <> 'object' or octet_length(coalesce(p_payload, '{}')::text) > 40000 then
      raise exception 'طلب غير صالح'; end if;
    perform clinic_reception.access(p_workspace, 'view');
    why := btrim(coalesce(p_payload->>(case when p_action = 'hold_report' then 'description' else 'reason' end), ''));
    if p_action = 'hold_report' then
      k := p_payload->>'kind';
      begin ap_id := nullif(p_payload->>'appointment_id', '')::uuid; exception when others then ap_id := null; end;
      pl := jsonb_build_object('mode', 'report', 'workspace_id', p_workspace, 'appointment_id', ap_id, 'kind', k, 'description', left(why, 500));
      perform clinic_reception.assistant_try_report(pl - 'mode');
    else
      begin
        select * into o from clinic_reception.orders where id = nullif(p_payload->>'order_id', '')::uuid and workspace_id = p_workspace;
      exception when others then o := null; end;
      if o.id is null then raise exception 'الخدمة مش موجودة'; end if;
      select v.appointment_id into ap_id from clinic_reception.visits v where v.id = o.visit_id;
      if ap_id is null then raise exception 'الخدمة دي مش على حجز'; end if;
      if length(why) < 3 then raise exception 'اكتب سبب إلغاء الخدمة' using hint = 'reason_required'; end if;
      nm := coalesce(o.snapshot->>'name', (select s.name from clinic_reception.services s where s.id = o.service_id), 'خدمة');
      if o.status = 'ordered' then
        pl := jsonb_build_object('mode', 'order_cancel', 'id', o.id, 'reason', left(why, 300));
        perform clinic_reception.assistant_try(p_workspace, 'order_cancel', pl - 'mode');
      elsif o.status = 'completed' then
        pl := jsonb_build_object('mode', 'report', 'workspace_id', p_workspace, 'appointment_id', ap_id, 'kind', 'service',
                'description', left('إلغاء خدمة «' || nm || '»: ' || why, 500), 'order_id', o.id);
        perform clinic_reception.assistant_try_report(pl - 'mode' - 'order_id');
      else raise exception 'الخدمة دي متلغية قبل كده'; end if;
    end if;
    if exists (select 1 from clinic_reception.assistant_actions x where x.appointment_id = coalesce(ap_id, '00000000-0000-0000-0000-000000000000'::uuid)
                 and x.state = 'pending' and x.kind in ('report', 'void') and x.payload = pl) then
      raise exception 'نفس الطلب مستني تأكيد — أكّده أو ألغيه الأول'; end if;
    insert into clinic_reception.assistant_actions (workspace_id, kind, requested_by, appointment_id, payload, summary, conversation_id, expires_at)
      values (p_workspace, case when p_action = 'hold_report' then 'report' else 'void' end, me, ap_id, pl, coalesce(p_payload->'summary', '{}'),
              left(nullif(p_payload->>'conversation_id', ''), 120), now() + interval '15 minutes')
      returning * into a;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'assistant_hold', ap_id, jsonb_build_object('action_id', a.id, 'kind', a.kind, 'mode', pl->>'mode', 'by', 'claude'));
    return jsonb_build_object('id', a.id, 'kind', a.kind, 'mode', pl->>'mode', 'state', 'pending', 'appointment_id', ap_id, 'expires_at', a.expires_at);
  end if;

  if p_action in ('confirm', 'cancel') then
    begin
      select * into a from clinic_reception.assistant_actions where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
    exception when others then a := null; end;
    if a.id is not null and a.kind in ('report', 'void') then
      begin perform clinic_reception.assistant_sweep(); exception when others then null; end;
      if me is null then raise exception 'سجّل دخولك الأول'; end if;
      select * into a from clinic_reception.assistant_actions where id = a.id for update;
      if a.state <> 'pending' or a.expires_at < now() then
        return jsonb_build_object('id', a.id, 'kind', a.kind, 'state', case when a.state = 'pending' then 'expired' else a.state end, 'appointment_id', a.appointment_id,
          'message', case when a.state in ('expired', 'pending') then 'المهلة خلصت (15 دقيقة) — اطلبها تاني' else 'العملية دي خلصت قبل كده' end);
      end if;
      boss := coalesce(public.has_role('super_admin'), false) or coalesce(public.has_role('general_manager'), false);
      if p_action = 'confirm' then
        if a.requested_by <> me then raise exception 'التأكيد للي طلب العملية بس'; end if;
        if a.payload->>'mode' = 'order_cancel' then
          r := public.clinic_reception_command(p_workspace, 'order_cancel', a.payload - 'mode', a.id);
        else
          r := public.clinic_finance_corrections('report', a.payload - 'mode' - 'order_id', null);   -- «في غلطة», as this member
        end if;
        update clinic_reception.assistant_actions set state = 'confirmed', decided_by = me, decided_at = now(),
          summary = summary || jsonb_build_object('result', r) where id = a.id;
      else
        if a.requested_by <> me and not boss then raise exception 'الإلغاء للي طلب العملية أو المدير العام'; end if;
        update clinic_reception.assistant_actions set state = 'cancelled', decided_by = me, decided_at = now() where id = a.id;
      end if;
      insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'assistant_' || p_action, a.appointment_id, jsonb_build_object('action_id', a.id, 'kind', a.kind, 'mode', a.payload->>'mode', 'requested_by', a.requested_by));
      return jsonb_build_object('id', a.id, 'kind', a.kind, 'mode', a.payload->>'mode', 'state', case when p_action = 'confirm' then 'confirmed' else 'cancelled' end,
        'appointment_id', a.appointment_id, 'awaiting_approval', p_action = 'confirm' and a.payload->>'mode' = 'report', 'result', r);
    end if;
  end if;

  r := clinic_reception.assistant_before_report_void(p_workspace, p_action, p_payload);
  if p_action = 'can' and jsonb_typeof(r) = 'object' then
    r := r || jsonb_build_object('report', clinic_reception.assistant_can(p_workspace, 'view'), 'void', clinic_reception.assistant_can(p_workspace, 'view'));
  end if;
  return r;
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; rec_id uuid; r jsonb; c jsonb; ap uuid; n0 int; o record; ov record; oc record; err text; nid uuid;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id, xr_a.id into rec_uid, rec_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                       and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id limit 1;
  if ws is null or rec_uid is null then raise exception 'dry-run: no live workspace or plain reception account'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  -- C1
  set local role authenticated;
  c := public.clinic_reception_assistant(ws, 'can', '{}');
  reset role;
  insert into dry values ('C1 can', 'report = void = true', c::text, (c->>'report')::boolean and (c->>'void')::boolean);

  -- P1 / P2 / P3: «في غلطة» on a real visit
  select a.id into ap from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
   where a.workspace_id = ws and a.status not in ('cancelled', 'no_show')
     and not exists (select 1 from clinic_reception.error_reports x where x.appointment_id = a.id and x.kind = 'price' and x.status in ('open', 'sent'))
   order by v.opened_at desc limit 1;
  if ap is null then raise exception 'dry-run P1: no visit without an open price report'; end if;
  select count(*) into n0 from clinic_reception.error_reports where appointment_id = ap;
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_report', jsonb_build_object('appointment_id', ap, 'kind', 'price', 'description', 'تجربة — dry run: خصم ناقص')); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('P1 hold_report', 'pending / no report yet', coalesce(r->>'state', err) || ' / reports ' || (select count(*) from clinic_reception.error_reports where appointment_id = ap) || ' (was ' || n0 || ')',
    r->>'state' = 'pending' and (select count(*) from clinic_reception.error_reports where appointment_id = ap) = n0);
  if r is not null then
    set local role authenticated;
    begin c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
    exception when others then c := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('P2 confirm', 'one open price report by the member, awaiting approval',
      coalesce(c->>'state', err) || ' / awaiting ' || coalesce(c->>'awaiting_approval', '?') || ' / ' ||
        coalesce((select string_agg(status || ' ' || kind || ' by_member=' || (reported_by = rec_id), ', ') from clinic_reception.error_reports where appointment_id = ap and kind = 'price' and status in ('open', 'sent')), 'none'),
      (c->>'awaiting_approval')::boolean and exists (select 1 from clinic_reception.error_reports where appointment_id = ap and kind = 'price' and status = 'open'
                                                       and reported_by = rec_id and description like 'تجربة — dry run%'));
    set local role authenticated;
    begin r := public.clinic_reception_assistant(ws, 'hold_report', jsonb_build_object('appointment_id', ap, 'kind', 'price', 'description', 'تجربة — مرة تانية')); err := 'accepted';
    exception when others then err := sqlerrm; end;
    reset role;
    insert into dry values ('P3 same kind again', 'refused «بلاغ مفتوح»', err, err like '%بلاغ مفتوح%');
  end if;

  -- V1 / V2 / V3: a not-executed service
  select o2.* into o from clinic_reception.orders o2 join clinic_reception.visits v on v.id = o2.visit_id
   where o2.workspace_id = ws and o2.status = 'ordered' and v.appointment_id is not null and v.status = 'open' order by o2.created_at desc limit 1;
  if o.id is null then
    select o2.* into ov from clinic_reception.orders o2 join clinic_reception.visits v on v.id = o2.visit_id
     where o2.workspace_id = ws and v.appointment_id is not null and v.status = 'open' and o2.provider_id is not null order by v.opened_at desc limit 1;
    if ov.id is null then raise exception 'dry-run V1: no open visit today — run it during clinic hours'; end if;
    set local role authenticated;
    r := public.clinic_reception_command(ws, 'order_add', jsonb_build_object('visit_id', ov.visit_id, 'service_id', ov.service_id, 'provider_id', ov.provider_id,
           'quantity', 1, 'confirm_duplicate', true), gen_random_uuid());
    reset role;
    select * into o from clinic_reception.orders where visit_id = ov.visit_id and status = 'ordered' order by created_at desc limit 1;
    if o.id is null then raise exception 'dry-run V1: order_add made no «ordered» service (%)', r; end if;
  end if;
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_void', jsonb_build_object('order_id', o.id, 'reason', 'تجربة — ما اتعملتش')); err := null;
  exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('V1 hold_void (ordered)', 'pending order_cancel / still ordered', coalesce(r->>'state' || ' ' || (r->>'mode'), err) || ' / ' || (select status from clinic_reception.orders where id = o.id),
    r->>'state' = 'pending' and r->>'mode' = 'order_cancel' and (select status from clinic_reception.orders where id = o.id) = 'ordered');
  if r is not null then
    set local role authenticated;
    begin c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
    exception when others then c := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('V2 confirm', 'the service is cancelled (real «إلغاء الطلب»)', coalesce(c->>'state', err) || ' / ' || (select status from clinic_reception.orders where id = o.id),
      c->>'state' = 'confirmed' and (select status from clinic_reception.orders where id = o.id) = 'cancelled');
  end if;
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_void', jsonb_build_object('order_id', o.id, 'reason', 'تجربة — تاني')); err := 'accepted';
  exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('V3 cancelled again', 'refused «متلغية قبل كده»', err, err like '%متلغية قبل كده%');

  -- V4: an executed service → a «service» report, nothing cancelled directly
  select o2.* into oc from clinic_reception.orders o2 join clinic_reception.visits v on v.id = o2.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
   where o2.workspace_id = ws and o2.status = 'completed' and a.status not in ('cancelled', 'no_show')
     and not exists (select 1 from clinic_reception.error_reports x where x.appointment_id = a.id and x.kind = 'service' and x.status in ('open', 'sent'))
   order by o2.completed_at desc nulls last limit 1;
  if oc.id is null then raise exception 'dry-run V4: no executed service without an open service report'; end if;
  set local role authenticated;
  begin r := public.clinic_reception_assistant(ws, 'hold_void', jsonb_build_object('order_id', oc.id, 'reason', 'تجربة — dry run')); err := null;
  exception when others then r := null; err := sqlerrm; end;
  if r is not null then
    begin c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
    exception when others then c := null; err := sqlerrm; end;
  end if;
  reset role;
  insert into dry values ('V4 executed → report', 'mode report / service report filed / order still completed',
    coalesce(r->>'mode', err) || ' / ' || coalesce(c->>'state', err, '?') || ' / ' || (select status from clinic_reception.orders where id = oc.id),
    r->>'mode' = 'report' and (c->>'awaiting_approval')::boolean and (select status from clinic_reception.orders where id = oc.id) = 'completed'
      and exists (select 1 from clinic_reception.error_reports x join clinic_reception.visits v on v.appointment_id = x.appointment_id
                   where v.id = oc.visit_id and x.kind = 'service' and x.status = 'open' and x.reported_by = rec_id and x.description like 'إلغاء خدمة «%: تجربة — dry run'));
end $t$;
select * from dry;
rollback;
