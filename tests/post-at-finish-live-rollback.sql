-- Live dry-run of 20261214210000_post_at_finish — ONE transaction ending in ROLLBACK (nothing kept, nothing posted for real).
-- Prerequisite: 20261214200000 (غيّر الخدمة). The switch is turned ON inside this transaction only. Fixture inside the transaction: a
-- THROWAWAY patient + an OPEN visit (today) with ONE waiting service — a live doctor / service pair that was executed on the live
-- workspace in the last 60 days (so its doctor agreement exists), with no stock items and no device (nothing to consume).
-- Calls run as a plain reception member (docs/LIVE-TESTS.md snippet, own JWT, 'execute' right). order_add / execute need an open cash
-- shift for desk roles (existing guard): the dry-run sets the transaction-local flag clinic_reception.performer_exec (the one the
-- performer screen uses) so no real shift is opened or touched. Output: one table + «999».
begin;
set local statement_timeout = '120s';
create temp table pf_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table pf_ctx(k text primary key, v uuid) on commit drop;
create function pg_temp.pf_as(u uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true); end $f$;
create function pg_temp.pf_cmd(ws uuid, a text, p jsonb, t uuid default gen_random_uuid()) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_command(ws, a, p, t);
  perform set_config('role', 'postgres', true); return coalesce(r, '{}'::jsonb);
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 200)); end $f$;
do $pre$
declare ws uuid; ra uuid; ru uuid; pr uuid; sv uuid; pt uuid; ap uuid; vi uuid; od uuid; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  select xr_a.id, xr_a.user_id into ra, ru from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
     and exists (select 1 from clinic_reception.members m where m.workspace_id = ws and m.admin_id = xr_a.id and 'execute' = any(m.capabilities))
   order by xr_a.created_at limit 1;
  select o.provider_id, o.service_id into pr, sv from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id
   where o.workspace_id = ws and o.status = 'completed' and o.completed_at > now() - interval '60 days' and s.active
     and coalesce(jsonb_array_length(s.bom), 0) = 0 and not s.requires_device and o.entitlement_id is null
     and not coalesce((to_jsonb(s)->>'nursing')::boolean, false)   -- a nursing service needs «مين نفّذ الخدمة؟» (20261202110000); not what this checks
   order by o.completed_at desc limit 1;
  begin
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
      values (ws, 'ZZ-DRY-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', ra) returning id into pt;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, pt, pr, sv, now() - interval '20 minutes', now() + interval '10 minutes', 'arrived', ra) returning id into ap;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at)
      values (ws, ap, pt, 'open', ra, now() - interval '15 minutes') returning id into vi;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, status, created_by)
      select ws, vi, s.id, pr, s.price, to_jsonb(s), 'ordered', ra from clinic_reception.services s where s.id = sv returning id into od;
  exception when others then err := left(sqlstate || ' ' || sqlerrm, 200); end;
  insert into pf_res(chk, ok, detail) values ('00 fixture (throwaway patient / open visit / one waiting service with no stock / a reception member)',
    err is null and od is not null and ru is not null, coalesce(err, 'rx ' || left(coalesce(ru::text, '-'), 8)));
  if od is null or ru is null then return; end if;
  insert into pf_ctx values ('ws', ws), ('ru', ru), ('ra', ra), ('od', od), ('vi', vi), ('pr', pr);
  insert into pf_res(chk, ok, detail) values ('01 before: no switch', to_regprocedure('clinic_reception.post_at_finish_on()') is null, 'absent');
end $pre$;

-- >>> body >>>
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
-- <<< body <<<

do $post$
declare ws uuid; ru uuid; ra uuid; od uuid; vi uuid; pr uuid; r jsonb; s jsonb;
begin
  select v into ws from pf_ctx where k = 'ws'; select v into ru from pf_ctx where k = 'ru'; select v into ra from pf_ctx where k = 'ra';
  select v into od from pf_ctx where k = 'od'; select v into vi from pf_ctx where k = 'vi'; select v into pr from pf_ctx where k = 'pr';
  if od is null then return; end if;
  insert into pf_res(chk, ok, detail) values ('02 the switch ships OFF', not clinic_reception.post_at_finish_on(), 'off');
  create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $f$ select true $f$;   -- this transaction only
  perform set_config('clinic_reception.performer_exec', ws::text, true);   -- test only: no real shift (see header)
  perform pg_temp.pf_as(ru);
  r := pg_temp.pf_cmd(ws, 'execute', jsonb_build_object('id', od, 'provider_id', pr, 'materials', '[]'::jsonb));
  insert into pf_res(chk, ok, detail) values ('03 «تنفيذ» is kept: still waiting, nothing invoiced or posted',
    coalesce((r->>'deferred')::boolean, false) and (select status from clinic_reception.orders where id = od) = 'ordered'
    and not exists (select 1 from clinic_reception.invoices where order_id = od)
    and exists (select 1 from clinic_reception.order_done where order_id = od and recorded_by = ra), coalesce(r->>'error', 'kept'));
  r := pg_temp.pf_cmd(ws, 'execute', jsonb_build_object('id', od, 'provider_id', pr, 'materials', '[]'::jsonb));
  insert into pf_res(chk, ok, detail) values ('04 a second «تنفيذ» is refused', coalesce(r->>'error', '') like '%اتسجّل تنفيذها خلاص%', coalesce(r->>'error', 'accepted?!'));
  perform set_config('role', 'authenticated', true);
  s := public.clinic_reception_snapshot(ws, (now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date);
  perform set_config('role', 'postgres', true);
  insert into pf_res(chk, ok, detail) values ('05 the screens see it (snapshot orders_done)',
    coalesce(s->'orders_done' @> jsonb_build_array(jsonb_build_object('order_id', od)), false), 'listed');
  r := pg_temp.pf_cmd(ws, 'visit_close', jsonb_build_object('id', vi));
  insert into pf_res(chk, ok, detail) values ('06 «إنهاء الزيارة» posts it through the real execute (invoice, completed, who did it kept) and closes',
    coalesce((r->>'posted_at_finish')::int, 0) = 1 and (select status = 'completed' and executed_by = ra from clinic_reception.orders where id = od)
    and exists (select 1 from clinic_reception.invoices where order_id = od) and (select status from clinic_reception.visits where id = vi) = 'completed'
    and (select replayed_at is not null from clinic_reception.order_done where order_id = od), coalesce(r->>'error', r::text));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
end $post$;

insert into pf_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 7, count(*) filter (where ok) || '/' || count(*) from pf_res;
select n, chk, ok, detail from pf_res order by n;
rollback;
