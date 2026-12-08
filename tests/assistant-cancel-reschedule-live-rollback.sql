-- Live dry-run of 20261208100000_assistant_cancel_reschedule.sql. ONE transaction ending in ROLLBACK, run as postgres. Nothing is kept
-- (the cancelled / moved appointments, the actions, the audit and any queued message are rolled back). Output: ONE table. No patient names.
-- Every assistant call runs AS a PLAIN reception account (xr_a / xr_e pick).
--   C1 can: cancel / reschedule = book
--   C2 hold_cancel on a real future «booked» appointment → pending, the appointment unchanged («سجّل» changes nothing)
--   C3 confirm → the real cancel: status cancelled, cancel_reason = the reason
--   R1 hold_reschedule of another real future booking to a free slot of the same doctor → pending, unchanged; R2 confirm → moved
--   R3 the reception account books another patient on the same doctor (in this transaction); moving onto that slot → refused (no skip)
--   X1 an «arrived» appointment → refused «المريض وصل خلاص — ده بقى «إلغاء خدمة»» (or skipped)
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<
-- «✦ مساعد الاستقبال» also cancels and reschedules a booking (owner 2026-12-08 via main chat 7: «اشتغل على اللي ما بيعملوش ده وخليه يعمله»).
-- Same model as booking / collection (20261207700000): the sentence → the bullets (the right booking, before → after, the reason) → «سجّل»
-- holds the action for 15 minutes → «أكّد» runs it. Nothing changes before «أكّد».
--   * hold_cancel {appointment_id, reason}: a «booked» appointment of this workspace, reason ≥ 3 letters. The hold is VALIDATED by running
--     the real public.clinic_reception_command('cancel') as this member inside a savepoint that is rolled back (same permissions, same
--     checks, same messages); nothing is kept.
--   * hold_reschedule {appointment_id, booking:{starts_at, provider_id?, service_id?}}: the booking's own fields + the change (so its
--     package / discount / payer / source stay), validated the same way with clinic_reception_command('reschedule').
--   * confirm (only the member who asked): runs public.clinic_reception_command('cancel' | 'reschedule') as this member, token = the
--     action id (a double click cannot run it twice). cancel (by the member or the general manager): the hold just ends.
--   * can: + cancel / reschedule (= access 'book', what the commands themselves require).
--   * every hold / confirm / cancel writes the same assistant audit rows (✦, who asked, who confirmed).
-- No direct write to appointments; only assistant_actions (the assistant's own log) and the audit. Rename-wrap: the previous body is kept as
-- clinic_reception.assistant_before_cancel_reschedule (revoked). Nothing removed.
-- Rollback: supabase/rollbacks/20261208100000_assistant_cancel_reschedule.rollback.sql
-- Live dry-run (rolled back): tests/assistant-cancel-reschedule-live-rollback.sql
do $$ begin
  if to_regprocedure('public.clinic_reception_assistant(uuid,text,jsonb)') is null or to_regclass('clinic_reception.assistant_actions') is null then
    raise exception 'طبّق مساعد الاستقبال (20261207700000) الأول'; end if;
  if to_regprocedure('clinic_reception.assistant_before_cancel_reschedule(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- the two kinds (the checks are rebuilt from the live definitions, by name)
do $$ declare c record; begin
  for c in select conname, pg_get_constraintdef(oid) d from pg_constraint where conrelid = 'clinic_reception.assistant_actions'::regclass and contype = 'c'
            and pg_get_constraintdef(oid) like '%kind%' loop
    execute format('alter table clinic_reception.assistant_actions drop constraint %I', c.conname);
  end loop;
end $$;
alter table clinic_reception.assistant_actions add constraint assistant_actions_kind_check
  check (kind in ('book', 'collect', 'cancel', 'reschedule'));
alter table clinic_reception.assistant_actions add constraint assistant_actions_target_check
  check ((kind in ('book', 'cancel', 'reschedule') and appointment_id is not null) or (kind = 'collect' and invoice_id is not null));

-- one assistant booking per appointment stays unique (the booking hold's same-token answer reads it); a booking can now also have
-- cancel / reschedule actions, one PENDING at a time
drop index clinic_reception.assistant_actions_appt_idx;
create unique index assistant_actions_appt_idx on clinic_reception.assistant_actions (appointment_id) where appointment_id is not null and kind = 'book';
create unique index assistant_actions_appt_change_idx on clinic_reception.assistant_actions (appointment_id)
  where kind in ('cancel', 'reschedule') and state = 'pending';

-- runs the real command inside a savepoint and rolls it back: the same permissions / checks / messages, nothing kept
create function clinic_reception.assistant_try(p_ws uuid, p_action text, p_payload jsonb) returns void
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  begin
    perform public.clinic_reception_command(p_ws, p_action, p_payload, gen_random_uuid());
    raise exception '__assistant_dry_ok__';
  exception when others then
    if sqlerrm <> '__assistant_dry_ok__' then raise; end if;
  end;
end $$;
revoke all on function clinic_reception.assistant_try(uuid, text, jsonb) from public, anon, authenticated;

alter function public.clinic_reception_assistant(uuid, text, jsonb) rename to assistant_before_cancel_reschedule;
alter function public.assistant_before_cancel_reschedule(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.assistant_before_cancel_reschedule(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_assistant(p_workspace uuid, p_action text, p_payload jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); a clinic_reception.assistant_actions%rowtype; ap clinic_reception.appointments%rowtype;
  pl jsonb; why text; bk jsonb; r jsonb; kind text; boss boolean;
begin
  if p_action in ('hold_cancel', 'hold_reschedule') then
    begin perform clinic_reception.assistant_sweep(); exception when others then null; end;
    if me is null then raise exception 'سجّل دخولك الأول'; end if;
    if p_workspace is null or jsonb_typeof(coalesce(p_payload, '{}')) <> 'object' or octet_length(coalesce(p_payload, '{}')::text) > 40000 then
      raise exception 'طلب غير صالح'; end if;
    perform clinic_reception.access(p_workspace, 'book');
    begin
      select * into ap from clinic_reception.appointments where id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace;
    exception when others then ap := null; end;
    if ap.id is null then raise exception 'الحجز مش موجود'; end if;
    if ap.status <> 'booked' then
      raise exception '%', case when ap.status = 'arrived' then 'المريض وصل خلاص — ده بقى «إلغاء خدمة» مش إلغاء حجز'
                                when ap.status = 'cancelled' then 'الحجز ده متلغي قبل كده' else 'الحجز ده مبقاش متاح للتعديل' end; end if;
    if exists (select 1 from clinic_reception.assistant_actions x where x.appointment_id = ap.id and x.state = 'pending' and x.kind in ('cancel', 'reschedule')) then
      raise exception 'فيه طلب مستني تأكيد على الحجز ده — أكّده أو ألغيه الأول'; end if;
    if p_action = 'hold_cancel' then
      kind := 'cancel'; why := btrim(coalesce(p_payload->>'reason', ''));
      if length(why) < 3 then raise exception 'اكتب سبب الإلغاء' using hint = 'reason_required'; end if;
      pl := jsonb_build_object('id', ap.id, 'reason', left(why, 300));
    else
      kind := 'reschedule'; bk := coalesce(p_payload->'booking', '{}');
      if jsonb_typeof(bk) <> 'object' or nullif(bk->>'starts_at', '') is null then raise exception 'الميعاد الجديد إمتى؟'; end if;
      -- the booking's own fields + the change, so package / discount / payer / source stay as they are
      pl := jsonb_strip_nulls(to_jsonb(ap) - array['workspace_id', 'status', 'created_at', 'created_by', 'ends_at', 'arrived_at', 'cancel_reason',
              'confirmed_at', 'confirmed_by', 'assistant_action_id', 'assistant_pending', 'assistant_confirmed_by', 'no_answer_count', 'last_no_answer_at', 'last_no_answer_by'])
            || jsonb_strip_nulls(jsonb_build_object('starts_at', bk->>'starts_at', 'provider_id', nullif(bk->>'provider_id', ''), 'service_id', nullif(bk->>'service_id', '')))
            || jsonb_build_object('confirm_duplicate', true, 'same_day_ok', true);
    end if;
    perform clinic_reception.assistant_try(p_workspace, kind, pl);   -- the real command, rolled back
    insert into clinic_reception.assistant_actions (workspace_id, kind, requested_by, appointment_id, payload, summary, conversation_id, expires_at)
      values (p_workspace, kind, me, ap.id, pl, coalesce(p_payload->'summary', '{}') || jsonb_build_object('before', jsonb_build_object('starts_at', ap.starts_at,
              'provider_id', ap.provider_id, 'service_id', ap.service_id)), left(nullif(p_payload->>'conversation_id', ''), 120), now() + interval '15 minutes')
      returning * into a;
    insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'assistant_hold', ap.id, jsonb_build_object('action_id', a.id, 'kind', kind, 'by', 'claude'));
    return jsonb_build_object('id', a.id, 'kind', kind, 'state', 'pending', 'appointment_id', ap.id, 'expires_at', a.expires_at);
  end if;

  if p_action in ('confirm', 'cancel') then
    begin
      select * into a from clinic_reception.assistant_actions where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
    exception when others then a := null; end;
    if a.id is not null and a.kind in ('cancel', 'reschedule') then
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
        r := public.clinic_reception_command(p_workspace, a.kind, a.payload, a.id);   -- the real command, as this member
        update clinic_reception.assistant_actions set state = 'confirmed', decided_by = me, decided_at = now() where id = a.id;
      else
        if a.requested_by <> me and not boss then raise exception 'الإلغاء للي طلب العملية أو المدير العام'; end if;
        update clinic_reception.assistant_actions set state = 'cancelled', decided_by = me, decided_at = now() where id = a.id;
      end if;
      insert into clinic_reception.audit (workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'assistant_' || p_action, a.appointment_id, jsonb_build_object('action_id', a.id, 'kind', a.kind, 'requested_by', a.requested_by));
      return jsonb_build_object('id', a.id, 'kind', a.kind, 'state', case when p_action = 'confirm' then 'confirmed' else 'cancelled' end, 'appointment_id', a.appointment_id);
    end if;
  end if;

  r := clinic_reception.assistant_before_cancel_reschedule(p_workspace, p_action, p_payload);
  if p_action = 'can' and jsonb_typeof(r) = 'object' then
    r := r || jsonb_build_object('cancel', coalesce((r->>'book')::boolean, false), 'reschedule', coalesce((r->>'book')::boolean, false));
  end if;
  return r;
end $$;
revoke all on function public.clinic_reception_assistant(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_assistant(uuid, text, jsonb) to authenticated;
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare ws uuid; rec_uid uuid; r jsonb; c jsonb; nb jsonb; a1 record; a2 record; ar record; t timestamptz; t2 timestamptz; other_pat uuid; mins int; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select xr_a.user_id into rec_uid from public.admins xr_a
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
  insert into dry values ('C1 can', 'cancel = reschedule = book', c::text, (c->>'cancel') = (c->>'book') and (c->>'reschedule') = (c->>'book'));
  select * into a1 from clinic_reception.appointments where workspace_id = ws and status = 'booked' and starts_at > now() + interval '2 hours' order by starts_at desc limit 1;
  if a1.id is null then insert into dry values ('C2 / C3 cancel', 'a future booked appointment', 'none — skipped', null);
  else
    set local role authenticated;
    begin r := public.clinic_reception_assistant(ws, 'hold_cancel', jsonb_build_object('appointment_id', a1.id, 'reason', 'تجربة — dry run')); err := null;
    exception when others then r := null; err := sqlerrm; end;
    reset role;
    insert into dry values ('C2 hold_cancel', 'pending / still booked', coalesce(r->>'state', err) || ' / ' || (select status from clinic_reception.appointments where id = a1.id),
      r->>'state' = 'pending' and (select status from clinic_reception.appointments where id = a1.id) = 'booked');
    if r is not null then
      set local role authenticated;
      begin c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
      exception when others then c := null; err := sqlerrm; end;
      reset role;
      insert into dry values ('C3 confirm', 'cancelled with the reason', coalesce(c->>'state', err) || ' / ' || (select status || ' / ' || coalesce(cancel_reason, '') from clinic_reception.appointments where id = a1.id),
        (select status = 'cancelled' and cancel_reason = 'تجربة — dry run' from clinic_reception.appointments where id = a1.id));
    end if;
  end if;
  -- R1 / R2: another future booking moved to a free slot of the same doctor
  select * into a2 from clinic_reception.appointments where workspace_id = ws and status = 'booked' and starts_at > now() + interval '2 hours' and id is distinct from a1.id order by starts_at limit 1;
  if a2.id is null then insert into dry values ('R1 / R2 reschedule', 'a second future booked appointment', 'none — skipped', null);
  else
    mins := greatest(5, (extract(epoch from a2.ends_at - a2.starts_at) / 60)::int);
    select g into t from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => mins), interval '15 minutes') g
     where v.workspace_id = ws and v.provider_id = a2.provider_id and v.starts_at > now() and g > now() + interval '1 hour' and g <> a2.starts_at
       and not exists (select 1 from clinic_reception.appointments x where x.provider_id = a2.provider_id and x.status not in ('cancelled','no_show') and x.id <> a2.id
                         and x.starts_at < g + make_interval(mins => mins) and x.ends_at > g)
       and not exists (select 1 from clinic_reception.appointments x where x.patient_id = a2.patient_id and x.status not in ('cancelled','no_show') and x.id <> a2.id
                         and x.starts_at < g + make_interval(mins => mins) and x.ends_at > g)
     order by abs(extract(epoch from g - a2.starts_at)) limit 1;
    if t is null then insert into dry values ('R1 / R2 reschedule', 'a free slot of the same doctor', 'none — skipped', null);
    else
      set local role authenticated;
      begin r := public.clinic_reception_assistant(ws, 'hold_reschedule', jsonb_build_object('appointment_id', a2.id, 'booking', jsonb_build_object('starts_at', t))); err := null;
      exception when others then r := null; err := sqlerrm; end;
      reset role;
      insert into dry values ('R1 hold_reschedule', 'pending / unchanged', coalesce(r->>'state', err) || ' / ' || ((select starts_at from clinic_reception.appointments where id = a2.id) = a2.starts_at),
        r->>'state' = 'pending' and (select starts_at from clinic_reception.appointments where id = a2.id) = a2.starts_at);
      if r is not null then
        set local role authenticated;
        begin c := public.clinic_reception_assistant(ws, 'confirm', jsonb_build_object('id', r->>'id')); err := null;
        exception when others then c := null; err := sqlerrm; end;
        reset role;
        insert into dry values ('R2 confirm', 'moved, still booked, same source', coalesce(c->>'state', err),
          (select starts_at = t and status = 'booked' and source is not distinct from a2.source from clinic_reception.appointments where id = a2.id));
      end if;
    end if;
    -- R3: the real reception account books ANOTHER patient on the same doctor at a free slot (inside this transaction), then moving a2
    --     onto that slot must be refused by the real command
    select g into t2 from clinic_reception.availability v, generate_series(v.starts_at, v.ends_at - make_interval(mins => mins), interval '15 minutes') g
     where v.workspace_id = ws and v.provider_id = a2.provider_id and g > now() + interval '1 hour'
       and not exists (select 1 from clinic_reception.appointments x where x.provider_id = a2.provider_id and x.status not in ('cancelled','no_show')
                         and x.starts_at < g + make_interval(mins => mins) and x.ends_at > g)
     order by g limit 1;
    select p.id into other_pat from clinic_reception.patients p where p.workspace_id = ws and p.id <> a2.patient_id
       and not exists (select 1 from clinic_reception.appointments x where x.patient_id = p.id and x.status not in ('cancelled','no_show') and x.starts_at < t2 + make_interval(mins => mins) and x.ends_at > t2)
     order by p.created_at desc limit 1;
    if t2 is null or other_pat is null then raise exception 'dry-run R3: no free slot (%) or other patient (%) for the doctor', t2, other_pat; end if;
    set local role authenticated;
    nb := public.clinic_reception_command(ws, 'book', jsonb_build_object('patient_id', other_pat, 'provider_id', a2.provider_id, 'service_id', a2.service_id,
            'starts_at', t2, 'source', 'phone', 'source_evidence', 'patient', 'same_day_ok', true, 'confirm_duplicate', true), gen_random_uuid());
    begin r := public.clinic_reception_assistant(ws, 'hold_reschedule', jsonb_build_object('appointment_id', a2.id, 'booking', jsonb_build_object('starts_at', t2))); err := 'accepted';
    exception when others then err := sqlerrm; end;
    reset role;
    insert into dry values ('R3 overlap refused', 'refused by the real command', 'booked ' || coalesce(nb->>'id', '?') || ' at the slot → ' || err, nb->>'id' is not null and err <> 'accepted');
  end if;
  -- X1 arrived
  select * into ar from clinic_reception.appointments where workspace_id = ws and status = 'arrived' order by starts_at desc limit 1;
  if ar.id is null then insert into dry values ('X1 arrived refused', 'an arrived appointment', 'none — skipped', null);
  else
    set local role authenticated;
    begin r := public.clinic_reception_assistant(ws, 'hold_cancel', jsonb_build_object('appointment_id', ar.id, 'reason', 'تجربة')); err := 'accepted';
    exception when others then err := sqlerrm; end;
    reset role;
    insert into dry values ('X1 arrived refused', '«إلغاء خدمة»', err, err like '%إلغاء خدمة%');
  end if;
end $t$;
select * from dry;
rollback;
