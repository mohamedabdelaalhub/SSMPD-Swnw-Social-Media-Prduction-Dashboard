-- «التسجيل عند إنهاء الزيارة» — option Y (owner's workflow 2026-12-14 via main chat 9: the patient pays, sees the doctor, comes out,
-- THEN reception adds extras and closes the account — nothing should post before «إنهاء»). Agreed with Finance 4 (#1442 holds).
-- SWITCH: clinic_reception.post_at_finish_on() — FALSE at apply. While false NOTHING changes (every call goes to the previous body).
-- When true (live and trial workspaces alike, so training matches real work):
--   1) «تنفيذ» of a waiting service on an OPEN visit (command 'execute' / 'execute_many' — the reception window, «تنفيذ الكل», the
--      performer screen and the journey auto-execute all go through it) runs the REAL execute inside a savepoint and rolls it back on
--      purpose: every existing guard (stock, scope, device, pulses, package, shift, supplies) still refuses AT «تنفيذ» with today's
--      message, but nothing is invoiced / posted / consumed. The call (payload + resolved doctor / performer + who + when) is kept in
--      clinic_reception.order_done; the service stays 'ordered' («اتعملت — لسه ما اتقفلتش») so «غيّر الخدمة» / «دكتور تاني» /
--      «إلغاء الطلب» still work before «إنهاء» with no approval (a cancel / service change drops the record; a doctor change updates it).
--   2) «إنهاء الزيارة» ('visit_close', also reached by the journey «إنهاء») replays every kept call through the SAME real execute in
--      the same transaction (performer_exec flag: the finisher's own shift is not needed for the replay), puts back who did it and
--      when (executed_by / performed_by / completed_at), then runs the normal close, then Finance 4's
--      clinic_reception.pre_service_holds_convert(ws, visit, me) when it exists (own holds; never raises). One failing line rolls the
--      whole finish back: «الخدمة X: السبب». Re-finishing after «تعديل قبل التحصيل» replays only what is not replayed yet.
--      The replay runs with clinic_finance.posting_day = the visit's work day (owner: the day the patient ARRIVED,
--      clinic_reception.business_day(visits.opened_at)); Finance 4's ledger stamp reads it. Reset before the close and the holds.
--   3) clinic_reception_snapshot gains orders_done (the kept, not yet posted services) for the screens.
-- Not changed: execute's own body, posting rules, after-finish approvals (#1440 / #1441). Nothing removed.
-- Rollback: supabase/rollbacks/20261214210000_post_at_finish.rollback.sql (refused while a kept service waits for «إنهاء»).
-- Live dry-run: tests/post-at-finish-live-rollback.sql (switch turned on inside the rolled-back transaction only).
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.command_before_open_visit_change(uuid,text,jsonb,uuid)') is null then raise exception 'طبّق 20261214200000 (غيّر الخدمة) الأول'; end if;
  if to_regprocedure('clinic_reception.command_before_post_at_finish(uuid,text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_snapshot(uuid,date,date)') is null then raise exception 'clinic_reception_snapshot غير موجودة'; end if;
  if to_regprocedure('clinic_reception.business_day(timestamptz)') is null then raise exception 'طبّق 20261127340000 (يوم العمل) الأول'; end if;
end $$;

create function clinic_reception.post_at_finish_on() returns boolean language sql stable as $$ select false $$;
revoke all on function clinic_reception.post_at_finish_on() from public, anon;
grant execute on function clinic_reception.post_at_finish_on() to authenticated;

create table clinic_reception.order_done(
  order_id uuid primary key references clinic_reception.orders(id),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id),
  action text not null check (action in ('execute', 'execute_many')),
  payload jsonb not null,
  token uuid not null,
  provider_id uuid, performed_by uuid,
  recorded_by uuid not null references public.admins(id), recorded_at timestamptz not null default now(),
  replayed_at timestamptz, replayed_by uuid references public.admins(id));
create index order_done_visit on clinic_reception.order_done(visit_id) where replayed_at is null;
alter table clinic_reception.order_done enable row level security;
revoke all on clinic_reception.order_done from public, anon, authenticated;

-- a cancelled / re-serviced order drops its kept call; a doctor change follows into the kept call
create function clinic_reception.order_done_follow() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'cancelled' or new.service_id is distinct from old.service_id then
    delete from clinic_reception.order_done where order_id = new.id and replayed_at is null;
  elsif new.provider_id is distinct from old.provider_id then
    update clinic_reception.order_done d
       set provider_id = new.provider_id,
           payload = case when d.action = 'execute' then case when d.payload ? 'provider_id' then jsonb_set(d.payload, '{provider_id}', to_jsonb(new.provider_id::text)) else d.payload end
                          else jsonb_set(case when d.payload ? 'provider_id' then jsonb_set(d.payload, '{provider_id}', to_jsonb(new.provider_id::text)) else d.payload end,
                                         '{orders,0,provider_id}', to_jsonb(new.provider_id::text)) end
     where d.order_id = new.id and d.replayed_at is null;
  end if;
  return null;
end $$;
revoke all on function clinic_reception.order_done_follow() from public, anon, authenticated;
create trigger trg_order_done_follow after update of status, service_id, provider_id on clinic_reception.orders
  for each row when (old.status = 'ordered') execute function clinic_reception.order_done_follow();

do $$ begin
  alter function public.clinic_reception_command(uuid, text, jsonb, uuid) rename to command_before_post_at_finish;
  alter function public.command_before_post_at_finish(uuid, text, jsonb, uuid) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.command_before_post_at_finish(uuid, text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_reception_command(p_workspace uuid, p_action text, p_payload jsonb, p_token uuid)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- post_at_finish wrapper
declare me uuid; ids uuid[]; oid_ uuid; vs clinic_reception.visits%rowtype; r jsonb; got jsonb; k clinic_reception.order_done%rowtype;
  item jsonb; pl jsonb; nm text; n int := 0; conv jsonb;
begin
  if p_action not in ('execute', 'execute_many', 'visit_close') or not clinic_reception.post_at_finish_on()
     or coalesce(current_setting('clinic_reception.paf_replay', true), '') = '1' then
    return clinic_reception.command_before_post_at_finish(p_workspace, p_action, p_payload, p_token);
  end if;

  if p_action in ('execute', 'execute_many') then
    -- which orders, on which visit
    begin
      if p_action = 'execute' then ids := array[nullif(p_payload->>'id', '')::uuid];
      else select array_agg(nullif(x->>'id', '')::uuid) into ids from jsonb_array_elements(coalesce(p_payload->'orders', '[]'::jsonb)) x; end if;
    exception when invalid_text_representation then ids := null; end;
    if ids is null or array_length(ids, 1) is null then return clinic_reception.command_before_post_at_finish(p_workspace, p_action, p_payload, p_token); end if;
    select v.* into vs from clinic_reception.visits v join clinic_reception.orders o on o.visit_id = v.id where o.id = ids[1] and o.workspace_id = p_workspace;
    if vs.id is null or vs.status <> 'open' then return clinic_reception.command_before_post_at_finish(p_workspace, p_action, p_payload, p_token); end if;
    -- a replayed «تنفيذ» (same token) answers again
    select * into k from clinic_reception.order_done where order_id = ids[1] and token = p_token;
    if found then return jsonb_build_object('id', ids[1], 'deferred', true, 'replayed', true); end if;
    if exists (select 1 from clinic_reception.order_done d where d.order_id = any(ids) and d.replayed_at is null) then
      raise exception 'الخدمة دي اتسجّل تنفيذها خلاص — هتتسجل في الحساب عند «إنهاء الزيارة»'; end if;
    -- the REAL execute, rolled back on purpose: every guard refuses here with today's message; what it resolved is kept
    begin
      r := clinic_reception.command_before_post_at_finish(p_workspace, p_action, p_payload, p_token);
      select jsonb_object_agg(o.id::text, jsonb_build_object('provider', o.provider_id, 'performer', to_jsonb(o)->>'performed_by', 'by', o.executed_by, 'name', o.snapshot->>'name'))
        into got from clinic_reception.orders o where o.id = any(ids);
      raise exception using errcode = 'P0PAF', message = jsonb_build_object('r', r, 'got', got)::text;
    exception when sqlstate 'P0PAF' then
      got := sqlerrm::jsonb; r := got->'r'; got := got->'got';
    end;
    me := coalesce(nullif(got->(ids[1]::text)->>'by', '')::uuid, public.my_admin_id());
    foreach oid_ in array ids loop
      if p_action = 'execute' then pl := p_payload;
      else
        select x into item from jsonb_array_elements(p_payload->'orders') x where x->>'id' = oid_::text limit 1;
        pl := (p_payload - 'orders') || jsonb_build_object('orders', jsonb_build_array(item));
      end if;
      -- pin who did it (the performer the real execute resolved now, not the finisher later)
      if nullif(got->(oid_::text)->>'performer', '') is not null and not (pl ? 'performer_id') then
        pl := pl || jsonb_build_object('performer_id', got->(oid_::text)->>'performer');
      end if;
      insert into clinic_reception.order_done(order_id, workspace_id, visit_id, action, payload, token, provider_id, performed_by, recorded_by)
        values (oid_, p_workspace, vs.id, p_action, pl, p_token, nullif(got->(oid_::text)->>'provider', '')::uuid,
                nullif(got->(oid_::text)->>'performer', '')::uuid, me);
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'execute_deferred', oid_, jsonb_build_object('visit_id', vs.id, 'service', got->(oid_::text)->>'name'));
    end loop;
    return coalesce(r, '{}'::jsonb) || jsonb_build_object('deferred', true, 'note', 'اتسجّل التنفيذ — الحساب بيتسجل عند «إنهاء الزيارة»');
  end if;

  -- 'visit_close': post every kept «تنفيذ» of this visit through the real execute, then the normal close, then the holds
  begin select * into vs from clinic_reception.visits where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
  exception when invalid_text_representation then vs := null; end;
  if vs.id is not null and vs.status = 'open' then
    me := clinic_reception.access(p_workspace, 'execute');
    perform set_config('clinic_reception.paf_replay', '1', true);
    perform set_config('clinic_reception.performer_exec', p_workspace::text, true);
    -- owner 2026-12-14: revenue / fees sit on the visit's WORK day (the day the patient arrived, business-day cutoff), not on the
    -- clock time of «إنهاء». Read by Finance 4's ledger stamp (clinic_finance.posting_day) — set ONLY around the replay below and
    -- reset before the close / the holds conversion, so receipts and cash stay on the holding shift's day.
    perform set_config('clinic_finance.posting_day', clinic_reception.business_day(vs.opened_at)::text, true);
    for k in select d.* from clinic_reception.order_done d join clinic_reception.orders o on o.id = d.order_id
              where d.visit_id = vs.id and d.replayed_at is null and o.status = 'ordered' order by d.recorded_at loop
      select snapshot->>'name' into nm from clinic_reception.orders where id = k.order_id;
      begin
        perform clinic_reception.command_before_post_at_finish(p_workspace, k.action, k.payload, md5(k.token::text || ':' || k.order_id::text || ':finish')::uuid);
      exception when others then
        perform set_config('clinic_reception.paf_replay', '', true); perform set_config('clinic_reception.performer_exec', '', true); perform set_config('clinic_finance.posting_day', '', true);
        raise exception 'الخدمة «%»: %', coalesce(nm, '—'), sqlerrm;
      end;
      update clinic_reception.orders set executed_by = k.recorded_by, completed_at = k.recorded_at where id = k.order_id and status = 'completed';
      if k.performed_by is not null then
        execute 'update clinic_reception.orders set performed_by = $1 where id = $2 and status = ''completed''' using k.performed_by, k.order_id;
      end if;
      update clinic_reception.order_done set replayed_at = now(), replayed_by = me where order_id = k.order_id;
      n := n + 1;
    end loop;
    perform set_config('clinic_reception.paf_replay', '', true);
    perform set_config('clinic_reception.performer_exec', '', true);
    perform set_config('clinic_finance.posting_day', '', true);
  end if;
  r := clinic_reception.command_before_post_at_finish(p_workspace, p_action, p_payload, p_token);
  -- live workspaces only: nothing from a trial / training workspace may reach the cash (practice-mode rule, owner 2026-12-14)
  if vs.id is not null and to_regprocedure('clinic_reception.pre_service_holds_convert(uuid,uuid,uuid)') is not null
     and exists (select 1 from clinic_reception.workspaces w where w.id = p_workspace and w.mode = 'live') then
    -- its own sub-block (Finance 4): a hold problem never undoes a good finish — the holds stay pending, «حوّل لإيصال» later
    begin
      execute 'select clinic_reception.pre_service_holds_convert($1, $2, $3)' into conv using p_workspace, vs.id, coalesce(me, public.my_admin_id());
    exception when others then conv := jsonb_build_object('error', left(sqlerrm, 300));
    end;
  end if;
  return coalesce(r, '{}'::jsonb) || jsonb_build_object('posted_at_finish', n) || case when conv is null then '{}'::jsonb else jsonb_build_object('holds', conv) end;
end $$;
revoke all on function public.clinic_reception_command(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_command(uuid, text, jsonb, uuid) to authenticated;

-- the screens: which waiting services are already done (kept, not posted yet)
do $$ begin
  alter function public.clinic_reception_snapshot(uuid, date, date) rename to snapshot_before_post_at_finish;
  alter function public.snapshot_before_post_at_finish(uuid, date, date) set schema clinic_reception;
end $$;
revoke all on function clinic_reception.snapshot_before_post_at_finish(uuid, date, date) from public, anon, authenticated;
create function public.clinic_reception_snapshot(p_workspace uuid, p_from date default current_date, p_to date default current_date)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
-- post_at_finish wrapper
declare r jsonb := clinic_reception.snapshot_before_post_at_finish(p_workspace, p_from, p_to);
begin
  if r is null or jsonb_typeof(r) <> 'object' then return r; end if;
  return r || jsonb_build_object('post_at_finish', clinic_reception.post_at_finish_on(),
    'orders_done', coalesce((select jsonb_agg(jsonb_build_object('order_id', d.order_id, 'at', d.recorded_at, 'by', d.recorded_by, 'performed_by', d.performed_by))
       from clinic_reception.order_done d join clinic_reception.visits v on v.id = d.visit_id
      where d.workspace_id = p_workspace and d.replayed_at is null and v.status = 'open'), '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_snapshot(uuid, date, date) from public, anon;
grant execute on function public.clinic_reception_snapshot(uuid, date, date) to authenticated;
do $$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then grant execute on function public.clinic_reception_snapshot(uuid, date, date) to service_role; end if; end $$;

notify pgrst, 'reload schema';
commit;
