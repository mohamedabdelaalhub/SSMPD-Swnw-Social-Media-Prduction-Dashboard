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
