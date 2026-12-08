-- «✦ مساعد الاستقبال» records a refund that already left (owner 2026-12-08 via main chat 7; PR C after 20261208110000 — the last of
-- «اشتغل على اللي ما بيعملوش ده وخليه يعمله»: cancel + reschedule → report + void → refund).
-- Same model: the sentence → the bullets (the case, the amount, when / who / from where it was paid, the reason, «الأتعاب على مين؟»,
-- what happens on approval) → «سجّل» (nothing filed; the real call is tried inside a rolled-back savepoint) → «ابعت للاعتماد» runs the
-- SAME call the screen «فلوس رجعت لمريض خلاص — سجّلها» makes, as this member:
--   * hold_refund {invoice_id, amount, paid_at, paid_by, channel shift|instapay|bank|pocket, shift_id, reference, reason_kind, reason,
--     fee_policy center|doctor} → «أكّد» = public.clinic_reception_refund_settlement('file', payload, token = the action id)
--     (20261207850000, #1270): an ordinary «إشعار دائن» request that waits for the financial manager (maker ≠ checker). Nothing posts
--     before that approval; the assistant approves nothing.
--   * can: + refund (= the screen's own gate: clinic_reception_refund_settlement('options') answers for this member).
-- No direct write to business tables; only assistant_actions (its own log) and the ✦ audit. Rename-wrap: the previous body is kept as
-- clinic_reception.assistant_before_refund (revoked). Nothing removed.
-- Rollback: supabase/rollbacks/20261208120000_assistant_refund.rollback.sql
-- Live dry-run (rolled back): tests/assistant-refund-live-rollback.sql
do $$ begin
  if to_regprocedure('clinic_reception.assistant_before_report_void(uuid,text,jsonb)') is null then raise exception 'طبّق 20261208110000 الأول'; end if;
  if to_regprocedure('public.clinic_reception_refund_settlement(uuid,text,jsonb,uuid)') is null then raise exception 'طبّق تسوية الاسترداد (20261207850000) الأول'; end if;
  if to_regprocedure('clinic_reception.assistant_before_refund(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_reception.assistant_actions drop constraint assistant_actions_kind_check;
alter table clinic_reception.assistant_actions add constraint assistant_actions_kind_check
  check (kind in ('book', 'collect', 'cancel', 'reschedule', 'report', 'void', 'refund'));
alter table clinic_reception.assistant_actions drop constraint assistant_actions_target_check;
alter table clinic_reception.assistant_actions add constraint assistant_actions_target_check
  check ((kind in ('book', 'cancel', 'reschedule', 'report', 'void') and appointment_id is not null) or (kind in ('collect', 'refund') and invoice_id is not null));

-- the screen's «ابعت للاعتماد», tried inside a savepoint and rolled back (same checks / messages)
create function clinic_reception.assistant_try_refund(p_workspace uuid, p jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  begin
    perform public.clinic_reception_refund_settlement(p_workspace, 'file', p, gen_random_uuid());
    raise exception '__assistant_dry_ok__';
  exception when others then
    if sqlerrm <> '__assistant_dry_ok__' then raise; end if;
  end;
end $$;
revoke all on function clinic_reception.assistant_try_refund(uuid, jsonb) from public, anon, authenticated;

alter function public.clinic_reception_assistant(uuid, text, jsonb) rename to assistant_before_refund;
alter function public.assistant_before_refund(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.assistant_before_refund(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_assistant(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a clinic_reception.assistant_actions%rowtype; inv clinic_reception.invoices%rowtype;
  pl jsonb; r jsonb; boss boolean; ok boolean;
begin
  if p_action = 'hold_refund' then
    begin perform clinic_reception.assistant_sweep(); exception when others then null; end;
    if me is null then raise exception 'سجّل دخولك الأول'; end if;
    if p_workspace is null or jsonb_typeof(coalesce(p_payload, '{}')) <> 'object' or octet_length(coalesce(p_payload, '{}')::text) > 40000 then
      raise exception 'طلب غير صالح'; end if;
    begin
      select * into inv from clinic_reception.invoices where id = nullif(p_payload->>'invoice_id', '')::uuid and workspace_id = p_workspace and kind = 'service';
    exception when others then inv := null; end;
    if inv.id is null then raise exception 'اختار الحالة (فاتورة خدمة اتنفذت)'; end if;
    pl := jsonb_build_object('invoice_id', inv.id, 'amount', p_payload->>'amount', 'paid_at', p_payload->>'paid_at',
            'paid_by', coalesce(nullif(p_payload->>'paid_by', ''), me::text), 'channel', p_payload->>'channel', 'shift_id', nullif(p_payload->>'shift_id', ''),
            'reference', nullif(btrim(coalesce(p_payload->>'reference', '')), ''), 'reason_kind', p_payload->>'reason_kind',
            'reason', left(btrim(coalesce(p_payload->>'reason', '')), 500), 'fee_policy', p_payload->>'fee_policy');
    perform clinic_reception.assistant_try_refund(p_workspace, pl);      -- every check of the screen, as this member; nothing kept
    if exists (select 1 from clinic_reception.assistant_actions x where x.invoice_id = inv.id and x.kind = 'refund' and x.state = 'pending') then
      raise exception 'فيه استرداد على نفس الحالة مستني تأكيد — أكّده أو ألغيه الأول'; end if;
    insert into clinic_reception.assistant_actions (workspace_id, kind, requested_by, invoice_id, payload, summary, conversation_id, expires_at)
      values (p_workspace, 'refund', me, inv.id, pl, coalesce(p_payload->'summary', '{}'), left(nullif(p_payload->>'conversation_id', ''), 120),
              now() + interval '15 minutes')
      returning * into a;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'assistant_hold', inv.id, jsonb_build_object('action_id', a.id, 'kind', 'refund', 'by', 'claude'));
    return jsonb_build_object('id', a.id, 'kind', 'refund', 'state', 'pending', 'invoice_id', inv.id, 'expires_at', a.expires_at);
  end if;

  if p_action in ('confirm', 'cancel') then
    begin
      select * into a from clinic_reception.assistant_actions where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
    exception when others then a := null; end;
    if a.id is not null and a.kind = 'refund' then
      begin perform clinic_reception.assistant_sweep(); exception when others then null; end;
      if me is null then raise exception 'سجّل دخولك الأول'; end if;
      select * into a from clinic_reception.assistant_actions where id = a.id for update;
      if a.state <> 'pending' or a.expires_at < now() then
        return jsonb_build_object('id', a.id, 'kind', a.kind, 'state', case when a.state = 'pending' then 'expired' else a.state end, 'invoice_id', a.invoice_id,
          'message', case when a.state in ('expired', 'pending') then 'المهلة خلصت (15 دقيقة) — اطلبها تاني' else 'العملية دي خلصت قبل كده' end);
      end if;
      boss := coalesce(public.has_role('super_admin'), false) or coalesce(public.has_role('general_manager'), false);
      if p_action = 'confirm' then
        if a.requested_by <> me then raise exception 'التأكيد للي طلب العملية بس'; end if;
        r := public.clinic_reception_refund_settlement(p_workspace, 'file', a.payload, a.id);   -- the screen's «ابعت للاعتماد», as this member
        update clinic_reception.assistant_actions set state = 'confirmed', decided_by = me, decided_at = now(),
          summary = summary || jsonb_build_object('result', r) where id = a.id;
      else
        if a.requested_by <> me and not boss then raise exception 'الإلغاء للي طلب العملية أو المدير العام'; end if;
        update clinic_reception.assistant_actions set state = 'cancelled', decided_by = me, decided_at = now() where id = a.id;
      end if;
      insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'assistant_' || p_action, a.invoice_id, jsonb_build_object('action_id', a.id, 'kind', 'refund', 'requested_by', a.requested_by));
      return jsonb_build_object('id', a.id, 'kind', 'refund', 'state', case when p_action = 'confirm' then 'confirmed' else 'cancelled' end,
        'invoice_id', a.invoice_id, 'awaiting_approval', p_action = 'confirm', 'result', r);
    end if;
  end if;

  r := clinic_reception.assistant_before_refund(p_workspace, p_action, p_payload);
  if p_action = 'can' and jsonb_typeof(r) = 'object' then
    begin perform public.clinic_reception_refund_settlement(p_workspace, 'options', '{}'::jsonb, null); ok := true;
    exception when others then ok := false; end;
    r := r || jsonb_build_object('refund', ok);
  end if;
  return r;
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
