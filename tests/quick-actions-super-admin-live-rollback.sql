-- Live dry-run for «⚡ إجراءات سريعة» for the super admin / general manager (owner 2026-11-30 «ازاي سوبر ادمن ومالك ماليش صلاحية علي
-- حاجة في الداشبورد»). Client-only PR (reception-drawer.js / quick-actions-fab.js) — NO migration. This proves, row by row of the sheet,
-- that the server accepts the action FOR THE SUPER ADMIN (admins.id or auth user id starting bd5a528f) on the live workspace (dc6e99a1…).
-- Run the WHOLE file as postgres. ONE transaction, ends with ROLLBACK; every write step is also undone by its own savepoint right after it
-- succeeds (raise → caught), except the shift opened for the drawer chain (gone with the final ROLLBACK). Output: ONE table
-- (step, ok, detail) — counts / codes / error texts only, no patient names.
-- Steps:
--   0  context: SA found (roles), workspace live + live_enabled, SA open shift now?, collection registers assigned to SA, main register exists
--   1  capabilities: clinic_reception.access(ws, view/book/collect/execute) evaluated with the SA identity
--   2  «مريض عايز يدفع»: clinic_reception_command collect, instapay 1 ج.م, no drawer → success (undone)
--   3  «في غلط في زيارة…»: receipt_fix_context (read) + visit_void_request (undone) on today's latest visit, if any
--   4  «مريض جاي متابعة»: clinic_reception_follow_up 'board' (read) + access(ws,'book')
--   5  «مريض عايز فلوسه ترجع»: clinic_booking_command is NOT called (the row only opens the advances list); booking_access('view') checked
--   6  drawer status: clinic_finance_drawer_request 'status' → shift_id (what the sheet uses to show the drawer rows)
--   7  drawer chain — only if SA has (or can open) his OWN collection shift: uses an open one, else opens one on a collection register
--      assigned to him (clinic_finance_open_shift); if none is assigned, a collection register is created FOR THIS TRANSACTION ONLY to prove
--      the chain (detail says so). Then: advance cash 1 (kept for the chain), shift expense tips 1 (undone), drawer request status,
--      peer handover options (+ a real request of 1 to another open shift if one exists, undone), end_shift counts 1 (undone),
--      «تحصيلاتي بالتفصيل» clinic_finance_day_movements().
--   8  same capability + collect check for the first active general_manager (if any)
--   9  «افتح ورديتي» stays hidden for managers: shows whether a collection register is assigned to SA on live
do $$ begin
  if not exists (select 1 from public.admins where (id::text like 'bd5a528f%' or user_id::text like 'bd5a528f%') and active) then raise exception 'super admin bd5a528f not found / inactive'; end if;
  if not exists (select 1 from clinic_reception.workspaces where id::text like 'dc6e99a1%' and mode = 'live') then raise exception 'live workspace dc6e99a1 not found'; end if;
end $$;

begin;
create temp table qa_live(n serial, step text, ok boolean, detail text);

create function pg_temp.qa_as(p_user uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_user::text, true);
end $f$;

do $$
declare sa uuid; sub uuid; gm uuid; gm_sub uuid; ws uuid; pt uuid; ap uuid; vis uuid; s uuid; reg uuid; created_reg boolean := false; other uuid;
  r jsonb; t text; ok boolean; ret uuid; cnt int; mainreg boolean; emp text;
begin
  select id, user_id into sa, sub from public.admins where (id::text like 'bd5a528f%' or user_id::text like 'bd5a528f%') and active limit 1;
  select id into ws from clinic_reception.workspaces where id::text like 'dc6e99a1%' and mode = 'live';
  select id, user_id into gm, gm_sub from public.admins where active and user_id is not null and (role = 'general_manager') and id <> sa order by id limit 1;
  mainreg := exists (select 1 from clinic_finance.registers where treasury_kind = 'main');

  -- 0 context
  perform pg_temp.qa_as(sub);
  insert into qa_live(step, ok, detail) values ('0 context', public.has_role('super_admin'),
    'super_admin=' || public.has_role('super_admin') || ' reception=' || public.has_role('reception') || ' gm=' || public.has_role('general_manager')
    || ' · live_enabled=' || coalesce((select live_enabled::text from clinic_reception.settings where id), '?')
    || ' · SA open collection shifts=' || (select count(*) from clinic_finance.shifts where cashier_id = sa and status = 'open' and ended_at is null and not is_main)
    || ' · collection registers assigned to SA=' || (select count(*) from clinic_finance.registers where treasury_kind = 'collection' and assigned_to = sa)
    || ' · main register=' || mainreg || ' · GM found=' || (gm is not null));

  -- 1 capabilities
  foreach t in array array['view','book','collect','execute'] loop
    begin ret := clinic_reception.access(ws, t); insert into qa_live(step, ok, detail) values ('1 access ' || t, ret = sa, 'ok');
    exception when others then insert into qa_live(step, ok, detail) values ('1 access ' || t, false, sqlerrm); end;
  end loop;

  -- 2 collect instapay, no drawer
  select p.id into pt from clinic_reception.patients p where p.workspace_id = ws order by p.created_at desc limit 1;
  begin
    execute 'set local role authenticated';
    r := public.clinic_reception_command(ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', '1', 'method', 'instapay',
           'reference', 'DRY-SA-' || substr(md5(random()::text), 1, 10)), gen_random_uuid());
    execute 'reset role';
    raise exception 'QA_OK:%', left(coalesce(r::text, 'ok'), 60);
  exception when others then
    insert into qa_live(step, ok, detail) values ('2 «مريض عايز يدفع» collect instapay 1 (no drawer)', sqlerrm like 'QA_OK:%', sqlerrm);
  end;
  execute 'reset role';

  -- 3 fix visit: receipt fix context + visit void request on today's latest visit
  select a.id, v.id into ap, vis from clinic_reception.visits v join clinic_reception.appointments a on a.id = v.appointment_id
   where v.workspace_id = ws and (v.opened_at at time zone 'Africa/Cairo')::date = (now() at time zone 'Africa/Cairo')::date order by v.opened_at desc limit 1;
  if ap is null then insert into qa_live(step, ok, detail) values ('3 «في غلط في زيارة…»', null, 'no visit today — skipped');
  else
    begin execute 'set local role authenticated'; r := public.clinic_reception_receipt_fix_context(ws, ap); execute 'reset role';
      insert into qa_live(step, ok, detail) values ('3a receipt_fix_context (read)', true, 'keys=' || (select string_agg(k, ',') from jsonb_object_keys(r) k));
    exception when others then insert into qa_live(step, ok, detail) values ('3a receipt_fix_context (read)', false, sqlerrm); end;
    execute 'reset role';
    begin execute 'set local role authenticated';
      r := to_jsonb(public.clinic_reception_visit_void_request(ws, ap, 'تجربة صلاحية السوبر أدمن', gen_random_uuid())); execute 'reset role';
      raise exception 'QA_OK:void request created';
    exception when others then
      insert into qa_live(step, ok, detail) values ('3b visit_void_request (undone)', sqlerrm like 'QA_OK:%' or sqlerrm !~* 'صلاحي|permission|غير مصرح|42501', sqlerrm);
    end;
    execute 'reset role';
  end if;

  -- 4 follow-up
  begin execute 'set local role authenticated'; r := public.clinic_reception_follow_up(ws, 'board', '{}'::jsonb); execute 'reset role';
    insert into qa_live(step, ok, detail) values ('4 «مريض جاي متابعة» board (read) + access book', clinic_reception.access(ws, 'book') = sa, 'ok');
  exception when others then insert into qa_live(step, ok, detail) values ('4 «مريض جاي متابعة»', false, sqlerrm); end;
  execute 'reset role';

  -- 5 refund row = advances list (view)
  begin perform clinic_finance.booking_access('view'); insert into qa_live(step, ok, detail) values ('5 «مريض عايز فلوسه ترجع» booking_access view', true, 'ok');
  exception when others then insert into qa_live(step, ok, detail) values ('5 «مريض عايز فلوسه ترجع»', false, sqlerrm); end;

  -- 6 drawer status (what the sheet reads)
  begin execute 'set local role authenticated'; r := public.clinic_finance_drawer_request('status', '{}'::jsonb); execute 'reset role';
    insert into qa_live(step, ok, detail) values ('6 drawer status', true, 'shift_id ' || case when r->>'shift_id' is null then 'null → drawer rows hidden' else 'set → drawer rows shown' end);
  exception when others then insert into qa_live(step, ok, detail) values ('6 drawer status', false, sqlerrm); end;
  execute 'reset role';

  -- 7 drawer chain on SA's own shift
  select id into s from clinic_finance.shifts where cashier_id = sa and status = 'open' and ended_at is null and not is_main order by opened_at desc limit 1;
  if s is null then
    select id into reg from clinic_finance.registers r2 where treasury_kind = 'collection' and assigned_to = sa
      and not exists (select 1 from clinic_finance.shifts x where x.register_id = r2.id and x.status = 'open' and x.ended_at is null) limit 1;
    if reg is null then
      begin
        insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, assigned_to)
          values ('QA dry-run SA drawer ' || substr(md5(random()::text), 1, 6), 0, sa, 'collection', sa) returning id into reg;
        created_reg := true;
      exception when others then insert into qa_live(step, ok, detail) values ('7 temp register for SA', false, sqlerrm); end;
    end if;
    if reg is not null then
      begin execute 'set local role authenticated'; s := public.clinic_finance_open_shift(reg, gen_random_uuid()); execute 'reset role';
        insert into qa_live(step, ok, detail) values ('7a open own shift' || case when created_reg then ' (register created in this txn only)' else ' (assigned register)' end, s is not null, 'ok');
      exception when others then insert into qa_live(step, ok, detail) values ('7a open own shift', false, sqlerrm); s := null; end;
      execute 'reset role';
    end if;
  else insert into qa_live(step, ok, detail) values ('7a own shift', true, 'SA already has an open shift — used as is');
  end if;

  if s is not null then
    -- advance cash 1 (kept for the chain)
    begin execute 'set local role authenticated';
      ret := public.clinic_booking_command('receive', jsonb_build_object('booking_id', null, 'patient_ref', 'DRY-SA', 'reference', 'DRY-ADV-' || substr(md5(random()::text), 1, 10),
               'amount', '1', 'method', 'cash', 'shift_id', s, 'legacy', false), gen_random_uuid()); execute 'reset role';
      insert into qa_live(step, ok, detail) values ('7b «مريض بيحجز ودافع عربون» advance cash 1', ret is not null, 'ok');
    exception when others then insert into qa_live(step, ok, detail) values ('7b advance cash 1', false, sqlerrm); end;
    execute 'reset role';
    -- shift expense tips 1 (undone)
    begin execute 'set local role authenticated';
      r := public.clinic_finance_shift_expense('spend', jsonb_build_object('shift_id', s, 'item', 'tips', 'amount', 1, 'vendor', '', 'reason', 'تجربة السوبر أدمن', 'receipt_path', '', 'token', gen_random_uuid()));
      execute 'reset role'; raise exception 'QA_OK:spent';
    exception when others then insert into qa_live(step, ok, detail) values ('7c «اشتريت حاجة للعيادة» expense tips 1 (undone)', sqlerrm like 'QA_OK:%', sqlerrm); end;
    execute 'reset role';
    -- drawer request
    begin execute 'set local role authenticated'; r := public.clinic_finance_drawer_request('status', '{}'::jsonb);
      emp := r->'employees'->0->>'subject';
      if emp is not null then
        r := public.clinic_finance_drawer_request('request', jsonb_build_object('kind', 'advance', 'amount', 1, 'reason', 'تجربة السوبر أدمن', 'token', gen_random_uuid(), 'subject', emp));
        execute 'reset role'; raise exception 'QA_OK:request created';
      end if;
      execute 'reset role';
      insert into qa_live(step, ok, detail) values ('7d «حد طالب فلوس من الدرج»', (r->>'can_request')::boolean, 'can_request=' || coalesce(r->>'can_request', '?') || ' (no approved employee subject → real request not tried)');
    exception when others then insert into qa_live(step, ok, detail) values ('7d «حد طالب فلوس من الدرج» request (undone)', sqlerrm like 'QA_OK:%', sqlerrm); end;
    execute 'reset role';
    -- peer handover
    select x.id into other from clinic_finance.shifts x where x.cashier_id <> sa and x.status = 'open' and x.ended_at is null and not x.is_main order by x.opened_at desc limit 1;
    begin execute 'set local role authenticated'; r := public.clinic_finance_peer_handover('options', '{}'::jsonb, null);
      if other is not null then
        r := public.clinic_finance_peer_handover('request', jsonb_build_object('from_shift', s, 'to_shift', other, 'note', 'تجربة', 'amount', 1), gen_random_uuid());
        execute 'reset role'; raise exception 'QA_OK:peer request created';
      end if;
      execute 'reset role'; insert into qa_live(step, ok, detail) values ('7e «هسلّم كاش لزميل» options', true, 'no other open shift → real request not tried');
    exception when others then insert into qa_live(step, ok, detail) values ('7e «هسلّم كاش لزميل» request 1 (undone)', sqlerrm like 'QA_OK:%', sqlerrm); end;
    execute 'reset role';
    -- end shift (undone)
    begin execute 'set local role authenticated';
      r := public.clinic_finance_treasury_command('end_shift', jsonb_build_object('shift_id', s, 'counts', jsonb_build_object('200',0,'100',0,'50',0,'20',0,'10',0,'5',0,'1',1,'0.5',0,'0.25',0), 'note', 'تجربة'), gen_random_uuid());
      execute 'reset role'; raise exception 'QA_OK:ended';
    exception when others then insert into qa_live(step, ok, detail) values ('7f «خلصت ورديتي» end_shift counts 1 (undone)', sqlerrm like 'QA_OK:%', sqlerrm); end;
    execute 'reset role';
    -- my detail
    begin execute 'set local role authenticated'; r := public.clinic_finance_day_movements(); execute 'reset role';
      insert into qa_live(step, ok, detail) values ('7g «تحصيلاتي بالتفصيل» day_movements', jsonb_array_length(r->'shifts') >= 1, 'own shifts=' || jsonb_array_length(r->'shifts'));
    exception when others then insert into qa_live(step, ok, detail) values ('7g «تحصيلاتي بالتفصيل»', false, sqlerrm); end;
    execute 'reset role';
  end if;

  -- 8 general manager
  if gm is not null then
    perform pg_temp.qa_as(gm_sub);
    begin insert into qa_live(step, ok, detail) values ('8 GM access view/book/collect/execute',
      clinic_reception.access(ws,'view') = gm and clinic_reception.access(ws,'book') = gm and clinic_reception.access(ws,'collect') = gm and clinic_reception.access(ws,'execute') = gm, 'ok');
    exception when others then insert into qa_live(step, ok, detail) values ('8 GM access', false, sqlerrm); end;
    begin execute 'set local role authenticated';
      r := public.clinic_reception_command(ws, 'collect', jsonb_build_object('patient_id', pt, 'amount', '1', 'method', 'instapay', 'reference', 'DRY-GM-' || substr(md5(random()::text), 1, 10)), gen_random_uuid());
      execute 'reset role'; raise exception 'QA_OK:gm collected';
    exception when others then insert into qa_live(step, ok, detail) values ('8 GM collect instapay 1 (undone)', sqlerrm like 'QA_OK:%', sqlerrm); end;
    execute 'reset role';
  else insert into qa_live(step, ok, detail) values ('8 GM', null, 'no active general_manager — skipped');
  end if;

  -- 9 open shift row (hidden for managers)
  insert into qa_live(step, ok, detail) values ('9 «افتح ورديتي» for SA (hidden in UI)', null,
    'collection registers assigned to SA on live=' || (select count(*) from clinic_finance.registers where treasury_kind = 'collection' and assigned_to = sa)
    || case when created_reg then ' · the chain above used a register created in this txn only' else '' end);
end $$;

select step, ok, detail from qa_live order by n;
rollback;
