-- Live dry-run of 20270103810000_post_at_finish_ready.sql and of turning on «التسجيل عند إنهاء الزيارة». ONE transaction ending in ROLLBACK, run as postgres; nothing is kept.
-- Invented only: staff accounts, patients, a doctor and his contract, services, a supply with its stock, two drawers. No real person, price or figure is read or printed.
-- It shows: at «تنفيذ» no drawer, entry, invoice or stock moves; at «إنهاء» everything moves exactly once, and the same as it does today (each case runs twice, switch off and switch on, and the entries are compared).
-- The switch is turned on inside this transaction only. Needs one live store the general section may issue from. Takes a few seconds here; on the server run it when the desks are quiet (it holds the day lock of the accounts until its rollback, and stops by itself after 48 seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table dry(n int generated always as identity, step text, ok boolean, actual text) on commit drop;
create temp table k(k text primary key, id uuid) on commit drop;
create function pg_temp.g(p text) returns uuid language sql as $f$ select id from k where k = p $f$;
create function pg_temp.put(p text, p_id uuid) returns void language sql as $f$ insert into k values (p, p_id) on conflict (k) do update set id = excluded.id $f$;
create function pg_temp.fh(o oid) returns text language sql as $f$ select md5(pg_get_functiondef(o)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from pg_proc p, aclexplode(p.proacl) a where p.oid = o), '') $f$;
create temp table defs on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text f from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('public', 'clinic_reception', 'clinic_finance', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
-- the books as they were before this run
create function pg_temp.books() returns text language sql as $f$ select concat_ws(' | ',
  (select count(*) || ' ' || coalesce(sum(l.debit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id where e.created_at < now()),
  (select count(*) || ' ' || coalesce(sum(l.debit), 0) from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id where j.created_at < now()),
  (select count(*) || ' ' || md5(coalesce(string_agg(to_jsonb(s)::text, ',' order by s.id), '')) from clinic_finance.shifts s where s.status = 'open' and s.opened_at < now())) $f$;
create temp table books on commit drop as select pg_temp.books() b;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ declare z record; begin
  if to_regclass('clinic_reception.post_at_finish_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if clinic_reception.post_at_finish_on() then raise exception 'المفتاح مفتوح — اقفله قبل التطبيق'; end if;
  if exists (select 1 from clinic_reception.order_done where replayed_at is null) then raise exception 'توجد خدمات محفوظة تنتظر الإنهاء — لم يُطبَّق أي شيء'; end if;
  for z in select * from (values
      ('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)', '064d45f3bcdc55bd9849c9023e833094'), ('clinic_reception.order_done_follow()', '563810530028f5ea3e32f7c12e4a0831'),
      ('public.clinic_reception_journey_prepare_finish(uuid,uuid,uuid)', 'e94346fc1b503a20d32e6e3a13f32aff'), ('public.clinic_reception_performer(uuid,text,jsonb)', 'ca294f0a5579857292e729fd3121ee24'),
      ('clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)', 'd6a6ee8401280f1db975856764ac51b9'), ('clinic_reception.supply_warnings(uuid,uuid)', '546aeb47856b33b5780b0f1972ecd114'),
      ('clinic_reception.visit_missing_billable_before_supplies_mode(uuid)', '347daa2e29a8dc56b8ad639b98c9737d'), ('public.clinic_reception_device_last_reading(uuid,uuid)', '0c6459b54a049cdc5826f37279ba3b68'),
      ('public.clinic_reception_open_waiting_visits(uuid)', 'd8427e6f193a5645de272b7f47398f20'), ('clinic_finance.doctor_payout_before_waivers(text,jsonb,uuid)', 'b9f4617ccc912c5616ea9bc960a0fe6f')) y(sig, h) loop
    if to_regprocedure(z.sig) is null or md5(pg_get_functiondef(z.sig::regprocedure)) <> z.h then raise exception 'نص الدالة % مختلف عن المتوقع — لم يُطبَّق أي شيء', z.sig; end if;
  end loop;
end $$;

create table clinic_reception.post_at_finish_saved_defs(sig text primary key, def text not null, new_def text);
alter table clinic_reception.post_at_finish_saved_defs enable row level security;
revoke all on clinic_reception.post_at_finish_saved_defs from public, anon, authenticated;
-- the reading the session left on its device (the next patient starts from it)
alter table clinic_reception.order_done add column device_id uuid, add column meter_after numeric;

-- recorded, and waiting for «إنهاء الزيارة»
create function clinic_reception.order_kept(p_order uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.order_done d where d.order_id = p_order and d.replayed_at is null) $$;
-- what was recorded with it: the sent list, or the list of the service itself when none was sent
create function clinic_reception.order_kept_materials(p_order uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when jsonb_typeof(d.payload->'materials') = 'array' then d.payload->'materials'
              else coalesce((select jsonb_agg(jsonb_build_object('item_id', x->>'item_id', 'quantity', (x->>'quantity')::numeric * o.quantity)) from jsonb_array_elements(coalesce(o.snapshot->'bom', '[]')) x), '[]') end
    from clinic_reception.order_done d join clinic_reception.orders o on o.id = d.order_id where d.order_id = p_order and d.replayed_at is null $$;
-- the services of a doctor that are recorded and not in the accounts yet (the desk sees them before it pays him)
create function clinic_reception.doctor_not_finished(p_doctor text, p_workspace uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('order_id', o.id, 'visit_id', o.visit_id, 'visit_no', v.visit_no, 'service', o.snapshot->>'name', 'file_no', p.file_no, 'at', d.recorded_at) order by d.recorded_at), '[]')
    from clinic_reception.order_done d join clinic_reception.orders o on o.id = d.order_id and o.status = 'ordered' join clinic_reception.visits v on v.id = o.visit_id and v.status = 'open'
    join clinic_reception.patients p on p.id = v.patient_id join clinic_reception.providers r on r.id = o.provider_id
   where d.replayed_at is null and d.workspace_id = p_workspace and r.doctor_key = p_doctor $$;

-- «إضافة مستلزم» on a recorded service: it joins what was recorded and is posted with it. The real «تنفيذ» is tried with the new list and undone, so every refusal comes now
create function clinic_reception.order_done_add(p_workspace uuid, p_order uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); o clinic_reception.orders%rowtype; d clinic_reception.order_done%rowtype; it clinic_reception.items%rowtype; q numeric; loc uuid; old_loc uuid; w jsonb; mats jsonb; pl jsonb; res numeric[] := '{}'; try_ jsonb; was text; was_r text; got text; out jsonb;
begin
  select * into o from clinic_reception.orders where id = p_order and workspace_id = p_workspace for update;
  select * into d from clinic_reception.order_done where order_id = p_order and replayed_at is null for update;
  if o.id is null or d.order_id is null or o.status <> 'ordered' then raise exception 'تغيّرت حالة الخدمة. حدّث الصفحة.'; end if;
  if not exists (select 1 from clinic_reception.visits v where v.id = o.visit_id and v.status = 'open') then raise exception 'الزيارة اتقفلت — اضغط «تعديل قبل التحصيل» الأول'; end if;
  select * into it from clinic_reception.items where workspace_id = p_workspace and id = nullif(p->>'item_id', '')::uuid;
  if it.id is null then raise exception 'المستلزم غير متاح'; end if;
  q := clinic_reception.number(p->>'quantity', 3); loc := nullif(p->>'location_id', '')::uuid;
  if loc is null then raise exception 'اختار المخزن اللي هيتصرف منه'; end if;
  if not clinic_reception.consume_location_ok(p_workspace, o.snapshot->>'department', loc) then raise exception 'المخزن ده مش مسموح يتصرف منه لخدمات القسم ده — اختار مخزن القسم'; end if;
  w := clinic_reception.supply_warnings(o.id, it.id);
  if jsonb_typeof(w->'duplicate') = 'object' and not coalesce((p->>'confirm_duplicate')::boolean, false) then raise exception 'المستلزم ده متسجّل قبل كده على الخدمة — أكد إنك عايز تضيفه تاني' using hint = 'supplies_duplicate'; end if;
  if (w->>'included')::boolean and not coalesce((p->>'confirm_included')::boolean, false) then raise exception 'المستلزم ده في سعر الخدمة — أكد إنك عايز تضيفه' using hint = 'supplies_included'; end if;
  mats := clinic_reception.order_kept_materials(o.id); old_loc := nullif(d.payload->>'location_id', '')::uuid;
  if old_loc is distinct from loc and exists (select 1 from jsonb_array_elements(mats) x where coalesce((x->>'quantity')::numeric, 0) > 0) then
    raise exception 'مستلزمات هذه الخدمة مسجلة من مخزن «%». اختر نفس المخزن، أو أضف المستلزم بعد «إنهاء الزيارة» من «تعديل قبل التحصيل».', coalesce((select l.name from clinic_reception.locations l where l.id = old_loc), 'آخر'); end if;
  mats := case when exists (select 1 from jsonb_array_elements(mats) x where x->>'item_id' = it.id::text)
    then (select jsonb_agg(case when x->>'item_id' = it.id::text then jsonb_set(x, '{quantity}', to_jsonb(coalesce((x->>'quantity')::numeric, 0) + q)) else x end order by n) from jsonb_array_elements(mats) with ordinality y(x, n))
    else mats || jsonb_build_array(jsonb_build_object('item_id', it.id, 'quantity', q)) end;
  pl := d.payload || jsonb_build_object('materials', mats, 'location_id', loc, 'additional_confirmed', true);
  was := current_setting('clinic_reception.performer_exec', true); was_r := current_setting('clinic_reception.paf_replay', true);
  foreach try_ in array array[d.payload, pl] loop
    begin
      perform set_config('clinic_reception.paf_replay', '1', true); perform set_config('clinic_reception.performer_exec', p_workspace::text, true);
      perform clinic_reception.command_before_post_at_finish(p_workspace, d.action, try_, gen_random_uuid());
      select i.amount::text into got from clinic_reception.invoices i where i.order_id = o.id;
      raise exception using errcode = 'P0PAF', message = coalesce(got, '0');
    exception when sqlstate 'P0PAF' then res := res || sqlerrm::numeric; end;
  end loop;
  perform set_config('clinic_reception.performer_exec', coalesce(was, ''), true); perform set_config('clinic_reception.paf_replay', coalesce(was_r, ''), true);
  update clinic_reception.order_done set payload = pl where order_id = o.id;
  out := jsonb_build_object('id', o.id, 'billable', res[2] > res[1], 'amount', res[2] - res[1], 'deferred', true);
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail) values (p_workspace, me, 'visit_supply_add', o.id, out || jsonb_build_object('item', it.name, 'quantity', q));
  if nullif(p->>'token', '') is not null then
    insert into clinic_reception.commands(workspace_id, actor_id, token, action, payload, response) values (p_workspace, me, (p->>'token')::uuid, 'visit_supply_add', p, out); end if;
  return out;
end $$;

do $$
declare z record; f regprocedure; d text; c int;
begin
  for z in select * from (values
    -- 1) the switch goes off while services wait: they are not recorded again, and «إنهاء» still posts them
    ('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)', 1, $a$  if p_action not in ('execute', 'execute_many', 'visit_close') or not clinic_reception.post_at_finish_on()
     or coalesce($a$, $b$  if p_action in ('execute', 'execute_many') and coalesce(current_setting('clinic_reception.paf_replay', true), '') <> '1' and not clinic_reception.post_at_finish_on()
     and exists (select 1 from clinic_reception.order_done d where d.workspace_id = p_workspace and d.replayed_at is null
                  and (d.order_id::text = p_payload->>'id' or p_action = 'execute_many' and p_payload->'orders' @> jsonb_build_array(jsonb_build_object('id', d.order_id)))) then
    raise exception 'الخدمة دي اتسجّل تنفيذها خلاص — هتتسجل في الحساب عند «إنهاء الزيارة»'; end if;
  if p_action not in ('execute', 'execute_many', 'visit_close')
     or not clinic_reception.post_at_finish_on() and not (p_action = 'visit_close' and exists (select 1 from clinic_reception.order_done d where d.replayed_at is null and d.workspace_id = p_workspace and d.visit_id::text = p_payload->>'id'))
     or coalesce($b$),
    -- 2) «تنفيذ الكل»: each service is kept as its own «تنفيذ» (the joint call refuses a single service, so the finish would refuse)
    ('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)', 1, $a$        pl := (p_payload - 'orders') || jsonb_build_object('orders', jsonb_build_array(item));$a$,
      $b$        pl := (p_payload - 'orders' - 'visit_id') || (jsonb_strip_nulls(item) - 'own_meter');$b$),
    ('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)', 1, $a$'by', o.executed_by, 'name', o.snapshot->>'name'))$a$,
      $b$'by', o.executed_by, 'name', o.snapshot->>'name',
               'device', (select u.device_id from clinic_reception.device_uses u where u.order_id = o.id limit 1), 'meter', (select u.meter_after from clinic_reception.device_uses u where u.order_id = o.id and not u.no_meter limit 1)))$b$),
    ('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)', 1, $a$payload, token, provider_id, performed_by, recorded_by)
        values (oid_, p_workspace, vs.id, p_action, pl,$a$, $b$payload, token, device_id, meter_after, provider_id, performed_by, recorded_by)
        values (oid_, p_workspace, vs.id, 'execute', pl,$b$),
    ('clinic_reception.command_before_ortho_finish(uuid,text,jsonb,uuid)', 1, $a$ p_token, nullif(got->(oid_::text)->>'provider', '')::uuid,
                nullif(got->(oid_::text)->>'performer', '')::uuid, me);$a$, $b$ p_token, nullif(got->(oid_::text)->>'device', '')::uuid, (got->(oid_::text)->>'meter')::numeric, nullif(got->(oid_::text)->>'provider', '')::uuid,
                nullif(got->(oid_::text)->>'performer', '')::uuid, me) on conflict (order_id) do nothing;
      if not found then raise exception 'الخدمة دي اتسجّل تنفيذها خلاص — هتتسجل في الحساب عند «إنهاء الزيارة»'; end if;$b$),
    -- 3) a recorded service that is cancelled or exchanged leaves a trace
    ('clinic_reception.order_done_follow()', 1, $a$    delete from clinic_reception.order_done where order_id = new.id and replayed_at is null;$a$, $b$    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      select d.workspace_id, coalesce(public.my_admin_id(), d.recorded_by), 'execute_deferred_dropped', d.order_id,
             jsonb_build_object('visit_id', d.visit_id, 'service', old.snapshot->>'name', 'recorded_by', d.recorded_by, 'recorded_at', d.recorded_at, 'why', case when new.status = 'cancelled' then 'cancelled' else 'service_changed' end)
        from clinic_reception.order_done d where d.order_id = new.id and d.replayed_at is null;
    delete from clinic_reception.order_done where order_id = new.id and replayed_at is null;$b$),
    -- 4) «تشغيل اليوم»: a recorded service does not stop the finish and is not recorded again
    ('public.clinic_reception_journey_prepare_finish(uuid,uuid,uuid)', 2, $a$from clinic_reception.orders where visit_id=v.id and status='ordered'$a$, $b$from clinic_reception.orders where visit_id=v.id and status='ordered' and not clinic_reception.order_kept(orders.id)$b$),
    ('public.clinic_reception_journey_prepare_finish(uuid,uuid,uuid)', 1, $a$where x.visit_id=v.id and x.status='ordered'$a$, $b$where x.visit_id=v.id and x.status='ordered' and not clinic_reception.order_kept(x.id)$b$),
    -- 5) the performer's screen: a recorded service is done
    ('public.clinic_reception_performer(uuid,text,jsonb)', 1, $a$'visit_id', v2.id, 'status', o2.status,$a$, $b$'visit_id', v2.id, 'kept', clinic_reception.order_kept(o2.id), 'status', case when clinic_reception.order_kept(o2.id) then 'completed' else o2.status end,$b$),
    ('public.clinic_reception_performer(uuid,text,jsonb)', 1, $a$'completed_at', o2.completed_at, 'can_execute', o2.status = 'ordered' and v2.status = 'open',$a$,
      $b$'completed_at', coalesce(o2.completed_at, (select d.recorded_at from clinic_reception.order_done d where d.order_id = o2.id)), 'can_execute', o2.status = 'ordered' and v2.status = 'open' and not clinic_reception.order_kept(o2.id),$b$),
    -- 6) «مستلزمات الزيارة» and the window of «إنهاء الزيارة»: a recorded service is done, its supplies are listed, and one can be added to it
    ('clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)', 1, $a$'name', o2.snapshot->>'name', 'status', o2.status,$a$, $b$'name', o2.snapshot->>'name', 'kept', clinic_reception.order_kept(o2.id), 'status', case when clinic_reception.order_kept(o2.id) then 'completed' else o2.status end,$b$),
    ('clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)', 1, $a$                from clinic_reception.visit_supply_adds a join clinic_reception.items i on i.id = a.item_id where a.order_id = o2.id) s))$a$,
      $b$                from clinic_reception.visit_supply_adds a join clinic_reception.items i on i.id = a.item_id where a.order_id = o2.id
              union all
              select jsonb_build_object('item_id', i.id, 'item', i.name, 'quantity', (x->>'quantity')::numeric, 'billed', clinic_reception.item_billable(o2.service_id, i.id),
                       'at', d.recorded_at, 'by', clinic_reception.admin_name(d.recorded_by), 'source', 'execute')
                from clinic_reception.order_done d cross join lateral jsonb_array_elements(clinic_reception.order_kept_materials(d.order_id)) x join clinic_reception.items i on i.id::text = x->>'item_id'
               where d.order_id = o2.id and d.replayed_at is null and (x->>'quantity')::numeric > 0) s))$b$),
    ('clinic_reception.visit_supplies_before_money_scope(uuid,text,jsonb)', 1, $a$    if not found or o.status <> 'completed' then raise$a$, $b$    if found and o.status = 'ordered' and clinic_reception.order_kept(o.id) then return clinic_reception.order_done_add(p_workspace, o.id, p_payload); end if;
    if not found or o.status <> 'completed' then raise$b$),
    ('clinic_reception.supply_warnings(uuid,uuid)', 1, $a$         where a.order_id = p_order and a.item_id = p_item group by a.created_by$a$, $b$         where a.order_id = p_order and a.item_id = p_item group by a.created_by
        union all
        select d2.recorded_by, d2.recorded_at, (x->>'quantity')::numeric from clinic_reception.order_done d2 cross join lateral jsonb_array_elements(clinic_reception.order_kept_materials(d2.order_id)) x
         where d2.order_id = p_order and d2.replayed_at is null and x->>'item_id' = p_item::text and (x->>'quantity')::numeric > 0$b$),
    -- 7) a charged supply that was not recorded is announced before the finish (the finish asks for the confirmation)
    ('clinic_reception.visit_missing_billable_before_supplies_mode(uuid)', 1, $a$ where a.order_id = o.id and a.item_id = i.id and a.billable), 0) used$a$, $b$ where a.order_id = o.id and a.item_id = i.id and a.billable), 0)
         + coalesce((select sum((m->>'quantity')::numeric) from jsonb_array_elements(clinic_reception.order_kept_materials(o.id)) m where m->>'item_id' = i.id::text), 0) used$b$),
    ('clinic_reception.visit_missing_billable_before_supplies_mode(uuid)', 1, $a$and o.status = 'completed' and$a$, $b$and (o.status = 'completed' or o.status = 'ordered' and clinic_reception.order_kept(o.id)) and$b$),
    -- 8) the last reading of a device, also of a session that waits for its finish
    ('public.clinic_reception_device_last_reading(uuid,uuid)', 1, $a$  select count(*) into nm from$a$, $b$  select k.meter_after, k.recorded_at, k.recorded_by into v_after, v_at, v_by from (
    select v_after meter_after, v_at recorded_at, v_by recorded_by where v_after is not null
    union all select d.meter_after, d.recorded_at, d.recorded_by from clinic_reception.order_done d where d.workspace_id = p_workspace and d.device_id = p_device and d.replayed_at is null and d.meter_after is not null) k
   order by k.recorded_at desc nulls last, k.meter_after desc limit 1;
  select count(*) into nm from$b$),
    -- 9) «زيارات مفتوحة»: what was done and only needs the finish says so
    ('public.clinic_reception_open_waiting_visits(uuid)', 1, $a$'name', coalesce(o.snapshot->>'name', 'خدمة'))$a$, $b$'kept', clinic_reception.order_kept(o.id), 'name', coalesce(o.snapshot->>'name', 'خدمة') || case when clinic_reception.order_kept(o.id) then ' (نُفّذت، باقي «إنهاء الزيارة»)' else '' end)$b$),
    -- 10) the doctor's window at the desk names what is not finished yet
    ('clinic_finance.doctor_payout_before_waivers(text,jsonb,uuid)', 1, $a$      out := out || jsonb_build_object('held_cases', clinic_finance.desk_held_cases(k),$a$, $b$      out := out || jsonb_build_object('not_finished', clinic_reception.doctor_not_finished(k, nullif(p_payload->>'workspace_id', '')::uuid));
      out := out || jsonb_build_object('held_cases', clinic_finance.desk_held_cases(k),$b$)) v(sig, n, a, b) loop
    f := z.sig::regprocedure; d := pg_get_functiondef(f);
    c := (length(d) - length(replace(d, z.a, ''))) / length(z.a);
    if c <> z.n then raise exception 'نقطة التعديل في % موجودة % مرة — لم يُطبَّق أي شيء', z.sig, c; end if;
    insert into clinic_reception.post_at_finish_saved_defs(sig, def) values (z.sig, d) on conflict (sig) do nothing;
    execute replace(d, z.a, z.b);
  end loop;
  update clinic_reception.post_at_finish_saved_defs s set new_def = pg_get_functiondef(s.sig::regprocedure);
end $$;
revoke all on function clinic_reception.order_kept(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.order_kept_materials(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.doctor_not_finished(text, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.order_done_add(uuid, uuid, jsonb) from public, anon, authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create temp table tm(ms int) on commit drop;
create function pg_temp.rpc(p_who text, p_sql text, p jsonb default '{}', p_token uuid default gen_random_uuid()) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; t0 timestamptz := clock_timestamp(); begin
  if t0 > now() + interval '48 seconds' then raise exception 'stopped after 48 seconds so that nobody waits'; end if;
  select user_id::text into u from public.admins where id = pg_temp.g(p_who);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p, p_token; execute 'set constraints all immediate'; execute 'set constraints all deferred';
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into tm values ((extract(epoch from clock_timestamp() - t0) * 1000)::int);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.cmd(p_who text, p_action text, p jsonb, p_token uuid default gen_random_uuid()) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.clinic_reception_command(%L, %L, $1, $2)', pg_temp.g('ws'), p_action), p, p_token) $f$;
create function pg_temp.say(p_who text, p_fn text, p_action text, p jsonb) returns jsonb language sql as $f$
  select pg_temp.rpc(p_who, format('select public.%I(%L, %L, $1)', p_fn, pg_temp.g('ws'), p_action), p) $f$;
create function pg_temp.sw(p_on boolean) returns void language plpgsql as $f$ begin
  execute format('create or replace function clinic_reception.post_at_finish_on() returns boolean language sql stable as $b$ select %L::boolean $b$', p_on); end $f$;
-- everything one visit wrote: the reception journal by source and account, the invoice, the share of the doctor, the stock, the claims
create function pg_temp.fp(p text) returns text language sql as $f$ select concat_ws(' ; ',
  (select string_agg(z.source || ' ' || z.account || ' ' || z.a, ', ' order by z.source, z.account) from (select j.source, l.account, sum(l.debit - l.credit) a from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id where j.dimensions->>'visit_id' = pg_temp.g(p || '.v')::text or j.dimensions->>'invoice_id' in (select i.id::text from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v')) group by 1, 2) z),
  (select 'inv ' || count(*) || ' ' || coalesce(sum(i.amount), 0) || ' due ' || coalesce(sum(clinic_reception.due(i.id)), 0) from clinic_reception.invoices i where i.visit_id = pg_temp.g(p || '.v')),
  (select 'orders ' || string_agg(o.status || ' ' || o.quantity || ' fee ' || coalesce(o.doctor_fee, 0) || ' cost ' || coalesce(o.cost, 0) || ' net ' || coalesce(o.net_revenue, 0), ' + ' order by o.snapshot->>'name') from clinic_reception.orders o where o.visit_id = pg_temp.g(p || '.v')),
  (select 'stock ' || coalesce(sum(m.quantity), 0) from clinic_reception.movements m join clinic_reception.orders o on o.id = m.source_id where o.visit_id = pg_temp.g(p || '.v')),
  (select 'claims ' || coalesce(sum(c.amount), 0) from clinic_reception.claims c join clinic_reception.invoices i on i.id = c.invoice_id where i.visit_id = pg_temp.g(p || '.v'))) $f$;
create function pg_temp.moved() returns text language sql as $f$ select concat_ws(' ', (select count(*) from clinic_finance.entries where created_at >= now()), (select count(*) from clinic_reception.journal where created_at >= now()),
  (select count(*) from clinic_reception.invoices where created_at >= now()), (select count(*) from clinic_reception.movements where created_at >= now()), (select count(*) from public.inventory_movements where created_at >= now()), (select count(*) from clinic_reception.device_uses where created_at >= now()),
  (select coalesce(sum(l.debit - l.credit), 0) from clinic_finance.lines l join clinic_finance.entries e on e.id = l.entry_id join clinic_finance.registers g on g.account_code = l.account where g.id in (pg_temp.g('reg1'), pg_temp.g('reg2')))) $f$;
create function pg_temp.drawer(p text) returns numeric language sql as $f$ select clinic_finance.shift_cash(pg_temp.g(p)) $f$;

-- an invented patient with an open visit and its waiting services; p_svcs names them
create function pg_temp.visit(p text, p_svcs text[], p_opt jsonb default '{}') returns void language plpgsql as $f$
declare pt uuid := gen_random_uuid(); ap uuid := gen_random_uuid(); vi uuid := gen_random_uuid(); o uuid; s text; i int := 0; t timestamptz := coalesce((p_opt->>'at')::timestamptz, now() - interval '1 hour'); begin
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.patients(id, workspace_id, file_no, name, phone, created_by) values (pt, pg_temp.g('ws'), 'ZZ-PAF-' || left(pt::text, 8), 'زمردة تجربة إنهاء', '010' || lpad((floor(random() * 100000000))::bigint::text, 8, '0'), pg_temp.g('desk1'));
  insert into clinic_reception.appointments(id, workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, source, created_by, referrer_kind, referrer_provider_id, arrived_at)
    values (ap, pg_temp.g('ws'), pt, pg_temp.g('doc'), pg_temp.g('s.' || p_svcs[1]), t, t + interval '10 minutes', 'arrived', coalesce(p_opt->>'source', 'reception'), pg_temp.g('desk1'), case when p_opt ? 'ref' then 'internal' end, case when p_opt ? 'ref' then pg_temp.g('doc2') end, t);
  insert into clinic_reception.visits(id, workspace_id, appointment_id, patient_id, opened_by, opened_at) values (vi, pg_temp.g('ws'), ap, pt, pg_temp.g('desk1'), t);
  insert into clinic_reception.queue_entries(workspace_id, appointment_id, visit_id, patient_id, provider_id, status, scheduled_at, queued_at) values (pg_temp.g('ws'), ap, vi, pt, pg_temp.g('doc'), 'in_service', t, t);
  foreach s in array p_svcs loop
    i := i + 1; o := gen_random_uuid();
    insert into clinic_reception.orders(id, workspace_id, visit_id, service_id, provider_id, price, discount, snapshot, created_by, created_at) select o, x.workspace_id, vi, x.id, pg_temp.g('doc'), x.price, coalesce((p_opt->>'discount')::numeric, 0), to_jsonb(x), pg_temp.g('desk1'), t + i * interval '1 second' from clinic_reception.services x where x.id = pg_temp.g('s.' || s);
    perform pg_temp.put(p || '.o' || i, o);
  end loop;
  if p_opt ? 'cover' then insert into clinic_reception.order_quotes(order_id, workspace_id, contract_id, snapshot, authorization_ref, quoted_by)
    values (pg_temp.g(p || '.o1'), pg_temp.g('ws'), pg_temp.g('contract'), (select to_jsonb(c) || jsonb_build_object('entity_name', 'شركة تجربة إنهاء', 'entity_kind', 'insurer') from clinic_reception.entity_contracts c where c.id = pg_temp.g('contract')), 'خطاب تجربة', pg_temp.g('desk1')); end if;
  if p_opt ? 'pack' then
    insert into clinic_reception.packages(workspace_id, patient_id, template_id, name, contract_price, visits, expires_on, terms, funded, created_by) values (pg_temp.g('ws'), pt, pg_temp.g('tpl'), 'باكيدج تجربة', 900, 3, current_date + 90, 'تجربة', 900, pg_temp.g('desk1')) returning id into ap;
    insert into clinic_reception.entitlements(package_id, visit_no, service_id, quantity, allocated_value, snapshot) values (ap, 1, pg_temp.g('s.' || p_svcs[1]), 1, 300, '{}') returning id into ap;
    update clinic_reception.orders set entitlement_id = ap where id = pg_temp.g(p || '.o1'); perform pg_temp.put(p || '.en', ap);
  end if;
  execute 'set local session_replication_role = origin';
  perform pg_temp.put(p || '.v', vi); perform pg_temp.put(p || '.p', pt); perform pg_temp.put(p || '.a', (select appointment_id from clinic_reception.visits where id = vi));
end $f$;
create function pg_temp.exec(p_who text, p text, p_n int default 1, p_more jsonb default '{}') returns jsonb language sql as $f$
  select pg_temp.cmd(p_who, 'execute', jsonb_build_object('id', pg_temp.g(p || '.o' || p_n), 'provider_id', pg_temp.g('doc'), 'materials', '[]'::jsonb) || p_more) $f$;
create function pg_temp.fin(p_who text, p text, p_more jsonb default '{}') returns jsonb language sql as $f$ select pg_temp.cmd(p_who, 'visit_close', jsonb_build_object('id', pg_temp.g(p || '.v')) || p_more) $f$;
create function pg_temp.pay(p_who text, p text, p_amount numeric, p_shift text) returns jsonb language sql as $f$
  select pg_temp.cmd(p_who, 'collect', jsonb_build_object('patient_id', pg_temp.g(p || '.p'), 'visit_id', pg_temp.g(p || '.v'), 'method', 'cash', 'amount', p_amount::text, 'reference', 'ZZ-PAF-' || p, 'shift_id', pg_temp.g(p_shift))) $f$;

do $$
declare at text := 'fixture'; ws uuid; br uuid; main uuid; u uuid; g uuid; x uuid; i int; acct text; st uuid; ist uuid; it uuid; iv uuid; lt uuid; d date := (now() at time zone 'Africa/Cairo')::date; dk text := 'zz-paf-' || left(gen_random_uuid()::text, 8); dk2 text := 'zz-pag-' || left(gen_random_uuid()::text, 8);
  nm constant text[] := array['استقبال تجربة أول', 'استقبال تجربة ثانٍ', 'ممرضة تجربة إنهاء', 'مديرة تجربة إنهاء']; rl constant text[] := array['reception', 'reception', 'nursing', 'super_admin']; kk constant text[] := array['desk1', 'desk2', 'nurse', 'boss'];
  r jsonb; r2 jsonb; w jsonb; m0 text; m1 text; t text; a text; b text; n int; mats jsonb; q record; cash1 numeric; day0 date;
begin
begin
  select y.id, coalesce(y.branch_id, public.default_branch_id()) into ws, br from clinic_reception.workspaces y where y.mode = 'live' and y.branch_id is not distinct from coalesce((select z.branch_id from clinic_reception.workspaces z where z.mode = 'live' and z.branch_id = public.default_branch_id() limit 1), y.branch_id) order by y.created_at limit 1;
  perform pg_temp.put('ws', ws);
  select y.id into main from clinic_finance.registers y where y.treasury_kind = 'main' and y.branch_id = br order by y.created_at limit 1;
  for i in 1..4 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'paf-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'paf-' || left(u::text, 8) || '@invalid.test', nm[i], rl[i], true) returning id into g; perform pg_temp.put(kk[i], g);
    insert into public.admin_branches(admin_id, branch_id) values (g, br) on conflict do nothing;
    insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, g, case when i <= 2 then array['view', 'book', 'execute', 'collect'] when i = 3 then array['view', 'execute'] else array['view', 'manage', 'execute', 'collect', 'review'] end) on conflict do nothing;
  end loop;
  at := 'drawers';
  for i in 1..2 loop
    loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts y where y.code = acct); end loop;
    insert into clinic_finance.accounts(code, name, kind) values (acct, 'PAF dry-run ' || i, 'asset'); insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
    g := gen_random_uuid(); perform pg_temp.put('reg' || i, g);
    insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id) values (g, 'PAF dry-run ' || g, 0, pg_temp.g('boss'), 'collection', acct, pg_temp.g('desk' || i), main, br);
    r := pg_temp.rpc('desk' || i, 'select to_jsonb(public.clinic_booking_shift(''open'', $1, $2))', jsonb_build_object('register_id', g)); if r ? 'error' then raise exception 'open: %', r->>'error'; end if;
  end loop;
  perform clinic_reception.sync_native_links(ws);
  for i in 1..2 loop
    select y.id into x from clinic_finance.shifts y where y.register_id = pg_temp.g('reg' || i); perform pg_temp.put('fs' || i, x);
    select y.id into x from clinic_reception.shifts y where y.finance_shift_id = x; perform pg_temp.put('sh' || i, x);
  end loop;
  at := 'doctor, services and stock';
  st := (clinic_reception.dept_locations(ws, 'قسم تجربة'))[1]; select l.inventory_location_id into ist from clinic_reception.locations l where l.id = st; if ist is null then raise exception 'no store of the general section'; end if;
  perform pg_temp.put('st', st);
  execute 'set local session_replication_role = replica';
  insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (ws, 'طبيب تجربة إنهاء', 'قسم تجربة', 'تجربة', dk) returning id into x; perform pg_temp.put('doc', x);
  insert into clinic_reception.providers(workspace_id, name, department, branch, doctor_key) values (ws, 'طبيب تجربة بديل', 'قسم تجربة', 'تجربة', dk2) returning id into x; perform pg_temp.put('doc2', x);
  insert into public.inventory_items(name, category, base_unit, markup_percent, current_sale_price, track_lots, created_by) values ('شاش تجربة إنهاء', 'عام', 'قطعة', 50, 30, true, pg_temp.g('boss')) returning id into iv;
  insert into public.inventory_lots(item_id, lot_number, expiry_date, received_quantity, unit_cost, created_by) values (iv, 'ZZ-PAF', d + 300, 20, 20, pg_temp.g('boss')) returning id into lt;
  insert into public.inventory_movements(item_id, location_id, lot_id, movement_type, quantity_delta, unit_cost, reference_type, note, created_by, created_at) values (iv, ist, lt, 'opening_balance', 20, 20, 'import', 'تجربة', pg_temp.g('boss'), now() - interval '1 day');
  insert into clinic_reception.items(workspace_id, code, name, unit, markup, sale_price, highest_cost, track_expiry, inventory_item_id, patient_billable) values (ws, 'ZZ-PAF-' || left(iv::text, 8), 'شاش تجربة إنهاء', 'قطعة', 50, 30, 20, true, iv, true) returning id into it; perform pg_temp.put('it', it); perform pg_temp.put('iv', iv);
  for q in select * from (values ('A', 'كشف تجربة', 400, '[]'::jsonb), ('B', 'جلسة تجربة', 250, '[]'), ('C', 'غيار تجربة', 200, jsonb_build_array(jsonb_build_object('item_id', it, 'quantity', 1, 'included', true))), ('L', 'ليزر تجربة', 10, '[]'), ('X', 'خدمة عقدها انتهى', 100, '[]')) y(c, nm, price, bom) loop
    insert into clinic_reception.services select (jsonb_populate_record(null::clinic_reception.services, to_jsonb(y) || jsonb_build_object('id', gen_random_uuid(), 'code', 'ZZPAF-' || q.c || '-' || left(iv::text, 8), 'name', q.nm, 'department', 'قسم تجربة', 'bom', q.bom, 'price', q.price, 'requires_device', q.c = 'L', 'nursing', false, 'supplies_included', false, 'pricing_service_id', null, 'active', true))).*
      from (select * from clinic_reception.services z where z.workspace_id = ws order by z.id limit 1) y returning id into x;
    perform pg_temp.put('s.' || q.c, x);
    insert into clinic_finance.doctor_contracts(doctor_key, doctor_name, service_scope, valid_from, valid_to, rate, basis, base_scope, deduction, refund_policy, reference, status, payload, created_by, token, reviewed_by)
      select y.k, 'طبيب تجربة', 'ZZPAF-' || q.c || '-' || left(iv::text, 8), d - 60, d + 60, y.r, 'performed', 'service', 'none', 'proportional_revenue', 'ZZ-PAF-' || q.c || y.r, 'active', '{}', pg_temp.g('boss'), gen_random_uuid(), pg_temp.g('boss') from (values (dk, 50), (dk2, 30)) y(k, r);
  end loop;
  insert into clinic_reception.laser_pulse_services(service_code) select code from clinic_reception.services where id = pg_temp.g('s.L');
  insert into clinic_reception.devices(workspace_id, code, name, meter_kind) values (ws, 'ZZ-PAF-' || left(iv::text, 8), 'جهاز تجربة', 'shots') returning id into x; perform pg_temp.put('dev', x);
  insert into clinic_reception.package_templates(workspace_id, code, name, version, price, visits, validity_days, terms) values (ws, 'ZZ-PAF-' || left(iv::text, 8), 'باكيدج تجربة', 1, 900, 3, 90, 'تجربة') returning id into x; perform pg_temp.put('tpl', x);
  insert into clinic_reception.entities(workspace_id, name, kind) values (ws, 'شركة تجربة إنهاء', 'insurer') returning id into x; perform pg_temp.put('entity', x);
  insert into clinic_reception.entity_contracts(workspace_id, entity_id, service_code, price, coverage, valid_from, valid_to, reference, terms, status, created_by, reviewed_by)
    select ws, x, y.code, 400, 80, d - 30, d + 30, 'عقد تجربة', 'شروط تجربة', 'active', pg_temp.g('boss'), pg_temp.g('desk2') from clinic_reception.services y where y.id = pg_temp.g('s.A') returning id into x; perform pg_temp.put('contract', x);
  execute 'set local session_replication_role = origin';
  insert into dry(step, ok, actual) values ('01 invented people, doctor, services, stock and two drawers', true, null);
exception when others then
  execute 'set local session_replication_role = origin';
  insert into dry(step, ok, actual) values ('XX fixture stopped at: ' || at, false, sqlstate || ' ' || sqlerrm);
end;
end $$;

insert into dry(step, ok, actual) select '02 ten functions changed, with the same owner and rights; the switch is still off', count(*) = 10 and bool_and(substr(b.h, 33) = substr(pg_temp.fh(b.oid), 33)) and not clinic_reception.post_at_finish_on(), count(*)::text from defs b where pg_temp.fh(b.oid) <> b.h;
insert into dry(step, ok, actual) select '03 the new helpers and the table are closed', count(*) = 4 and not bool_or(has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')) and not has_table_privilege('authenticated', 'clinic_reception.post_at_finish_saved_defs', 'select'), count(*)::text
  from pg_proc p where p.pronamespace = 'clinic_reception'::regnamespace and p.proname in ('order_kept', 'order_kept_materials', 'doctor_not_finished', 'order_done_add');

do $$
declare at text := 'start'; r jsonb; r2 jsonb; w jsonb; m0 text; m1 text; a text; b text; n int; mats jsonb; q record; cash1 numeric; day0 date; h0 numeric; ws uuid := pg_temp.g('ws'); z text;
begin
if exists (select 1 from dry where not ok) then return; end if;
begin
  mats := jsonb_build_object('location_id', pg_temp.g('st'), 'materials', jsonb_build_array(jsonb_build_object('item_id', pg_temp.g('it'), 'quantity', 3)), 'additional_confirmed', true);
  -- ---------- each kind of case, today's way and the new way: the same entries
  for q in select * from (values ('plain', array['A'], '{}'::jsonb, '{}'::jsonb), ('offer', array['B'], '{"discount": 15}', '{}'), ('vezeeta', array['A'], '{"source": "vezeeta"}', '{}'), ('referral', array['A'], '{"source": "doctor_referral", "ref": true}', '{}'),
      ('supply', array['C'], '{}', mats), ('package', array['B'], '{"pack": true}', '{}'), ('entity', array['A'], '{"cover": 80}', '{}'),
      ('laser', array['L'], '{}', jsonb_build_object('device_id', pg_temp.g('dev'), 'minutes', 10, 'meter_before', 1000, 'meter_after', 1250))) y(c, s, o, e) loop
    at := '10 ' || q.c;
    perform pg_temp.sw(false); perform pg_temp.visit(q.c || '0', q.s, q.o); r := pg_temp.exec('desk1', q.c || '0', 1, q.e); r2 := pg_temp.fin('desk1', q.c || '0', '{"missing_ack": true}');
    perform pg_temp.sw(true); perform pg_temp.visit(q.c || '1', q.s, q.o); m0 := pg_temp.moved(); w := pg_temp.exec('desk1', q.c || '1', 1, q.e); m1 := pg_temp.moved();
    z := coalesce(r->>'error', r2->>'error', w->>'error'); r2 := pg_temp.fin('desk1', q.c || '1', '{"missing_ack": true}');
    execute 'set constraints all immediate'; execute 'set constraints all deferred';
    a := pg_temp.fp(q.c || '0'); b := pg_temp.fp(q.c || '1');
    insert into dry(step, ok, actual) values ('10 ' || q.c || ': nothing moves at «تنفيذ»; after «إنهاء» the same entries, invoice, doctor share and stock as today', z is null and not r2 ? 'error' and m0 = m1 and (w->>'deferred')::boolean and a = b and a not like '%inv 0 %', coalesce(z, r2->>'error', case when a = b then left(b, 400) else a || ' <> ' || b end));
  end loop;
  perform pg_temp.sw(true);

  at := '11 recorded together';
  -- «تنفيذ الكل»: an examination with a supply and a laser session with its own reading, in one press
  for i in 0..1 loop
    perform pg_temp.sw(i = 1); perform pg_temp.visit('all' || i, array['C', 'L']);
    w := jsonb_build_object('visit_id', pg_temp.g('all' || i || '.v'), 'provider_id', pg_temp.g('doc'), 'location_id', pg_temp.g('st'), 'device_id', pg_temp.g('dev'), 'additional_confirmed', true, 'orders', jsonb_build_array(
      jsonb_build_object('id', pg_temp.g('all' || i || '.o1'), 'minutes', 5, 'materials', jsonb_build_array(jsonb_build_object('item_id', pg_temp.g('it'), 'quantity', 2)), 'meter_before', 1250, 'meter_after', 1250),
      jsonb_build_object('id', pg_temp.g('all' || i || '.o2'), 'minutes', 10, 'own_meter', true, 'meter_before', 1250, 'meter_after', 1300, 'materials', '[]'::jsonb)));
    m0 := pg_temp.moved(); r := pg_temp.cmd('desk1', 'execute_many', w); m1 := pg_temp.moved(); r2 := pg_temp.fin('desk1', 'all' || i); z := coalesce(z, r->>'error', r2->>'error'); end loop;
  a := pg_temp.fp('all0'); b := pg_temp.fp('all1');
  insert into dry(step, ok, actual) values ('11 «تنفيذ الكل»: two services in one press, nothing moves, and the finish posts both as today', z is null and m0 = m1 and a = b, coalesce(z, case when a = b then left(b, 300) else a || ' <> ' || b end));

  at := '20 money before the finish';
  -- the patient arrived yesterday at noon; he pays in advance to one employee, the nurse records, another employee finishes
  perform pg_temp.visit('m', array['A', 'C'], jsonb_build_object('at', ((clinic_reception.business_day(now()) - 1) + time '12:00') at time zone 'Africa/Cairo')); day0 := clinic_reception.business_day((select opened_at from clinic_reception.visits where id = pg_temp.g('m.v')));
  cash1 := pg_temp.drawer('fs1'); r := pg_temp.pay('desk1', 'm', 600, 'sh1');
  insert into dry(step, ok, actual) values ('20 paid in advance: a receipt, the drawer of the one who took it has it, once', not r ? 'error' and pg_temp.drawer('fs1') = cash1 + 600 and (select count(*) = 1 and sum(p.amount) = 600 from clinic_reception.payments p where p.patient_id = pg_temp.g('m.p')), coalesce(r->>'error', (pg_temp.drawer('fs1') - cash1)::text));
  m0 := pg_temp.moved();
  r := pg_temp.say('nurse', 'clinic_reception_performer', 'execute', jsonb_build_object('order_id', pg_temp.g('m.o2'), 'location_id', pg_temp.g('st'), 'materials', mats->'materials', 'patient_agreed', true));
  r2 := pg_temp.exec('desk2', 'm', 1);
  insert into dry(step, ok, actual) values ('21 the nurse and the desk record: no drawer, entry, invoice or stock moves', not r ? 'error' and not r2 ? 'error' and pg_temp.moved() = m0 and (select count(*) = 2 from clinic_reception.order_done d where d.visit_id = pg_temp.g('m.v') and d.replayed_at is null), coalesce(r->>'error', r2->>'error', m0 || ' / ' || pg_temp.moved()));
  r := pg_temp.exec('desk1', 'm', 1); insert into dry(step, ok, actual) values ('22 recording it a second time is refused', r->>'error' like '%اتسجّل تنفيذها خلاص%', r->>'error');

  at := '23 screens';
  perform pg_temp.visit('n', array['C']); r := pg_temp.say('nurse', 'clinic_reception_performer', 'execute', jsonb_build_object('order_id', pg_temp.g('n.o1'), 'materials', '[]'::jsonb, 'no_materials', true, 'material_note', 'لم يُستخدم'));
  w := pg_temp.say('nurse', 'clinic_reception_performer', 'today', '{}'); select x into r2 from jsonb_array_elements(w->'orders') x where x->>'id' = pg_temp.g('n.o1')::text;
  insert into dry(step, ok, actual) values ('23 on the screen of the nurse a recorded service is done, not offered again', not r ? 'error' and r2->>'status' = 'completed' and r2->>'can_execute' = 'false', coalesce(r->>'error', w->>'error', r2->>'status' || ' ' || (r2->>'can_execute')));
  w := pg_temp.say('desk1', 'clinic_reception_visit_supplies', 'list', jsonb_build_object('visit_id', pg_temp.g('n.v')));
  insert into dry(step, ok, actual) values ('24 «إنهاء الزيارة» does not call a recorded service «لم تُنفذ» (the window that offers to cancel it)', w->'orders'->0->>'status' = 'completed', coalesce(w->>'error', w->'orders'->0->>'status'));
  w := pg_temp.rpc('desk1', format('select public.clinic_reception_finish_check(%L, $1)', ws), jsonb_build_object('visit_id', pg_temp.g('n.v')));
  insert into dry(step, ok, actual) values ('25 a charged supply the nurse did not record is announced before the finish, so it can be confirmed', jsonb_array_length(w->'missing') = 1, coalesce(w->>'error', w::text));
  r := pg_temp.fin('desk1', 'n'); r2 := pg_temp.fin('desk1', 'n', '{"missing_ack": true}');
  insert into dry(step, ok, actual) values ('26 without the confirmation it stops as today, with it the visit is finished', r->>'hint' = 'supplies_missing' and not r2 ? 'error' and (select status = 'completed' from clinic_reception.visits where id = pg_temp.g('n.v')), coalesce(r2->>'error', r->>'error'));
  perform pg_temp.visit('j', array['A']); r := pg_temp.exec('desk1', 'j'); 
  w := pg_temp.rpc('desk1', format('select public.clinic_reception_journey_prepare_finish(%L, %L, $2)', ws, pg_temp.g('j.a')));
  insert into dry(step, ok, actual) values ('27 «تشغيل اليوم»: a visit whose services are all recorded is ready to finish', not r ? 'error' and w->>'ready' = 'true', coalesce(w->>'error', w::text));
  r := pg_temp.rpc('desk1', format('select public.clinic_reception_journey_command(%L, ''visit_complete'', $1, $2)', ws), jsonb_build_object('appointment_id', pg_temp.g('j.a')));
  insert into dry(step, ok, actual) values ('28 finishing from «تشغيل اليوم» posts it once', not r ? 'error' and (select count(*) = 1 from clinic_reception.invoices where visit_id = pg_temp.g('j.v')) and (select status = 'completed' from clinic_reception.orders where id = pg_temp.g('j.o1')), coalesce(r->>'error', 'ok'));
  perform pg_temp.visit('i', array['A']); w := pg_temp.rpc('desk1', format('select public.clinic_reception_journey_prepare_finish(%L, %L, $2)', ws, pg_temp.g('i.a'))); r := pg_temp.rpc('desk1', format('select public.clinic_reception_journey_command(%L, ''visit_complete'', $1, $2)', ws), jsonb_build_object('appointment_id', pg_temp.g('i.a')));
  insert into dry(step, ok, actual) values ('29 a single simple examination is still recorded by «إنهاء» itself, once', w->>'auto_executed' = 'true' and not r ? 'error' and (select count(*) = 1 from clinic_reception.invoices where visit_id = pg_temp.g('i.v')), coalesce(w->>'error', r->>'error'));

  at := '30 the doctor leaves before the finish';
  w := pg_temp.rpc('desk1', 'select public.clinic_reception_doctor_payout(''detail'', $1)', jsonb_build_object('workspace_id', ws, 'provider_id', pg_temp.g('doc')));
  insert into dry(step, ok, actual) values ('30 his window names the services that wait for the finish; they are not in what is paid', jsonb_array_length(w->'not_finished') >= 2 and (w->'not_finished')::text like '%كشف تجربة%' and not coalesce((w->'invoices')::text, '') like '%' || pg_temp.g('m.p')::text || '%', coalesce(w->>'error', w->>'payable', left(w::text, 200)));
  w := pg_temp.rpc('desk1', format('select public.clinic_reception_open_waiting_visits(%L)', ws)); select x into r from jsonb_array_elements(case when jsonb_typeof(w) = 'array' then w else '[]' end) x where x->>'visit_id' = pg_temp.g('m.v')::text;
  insert into dry(step, ok, actual) values ('31 the visit left open overnight is in «زيارات مفتوحة», before today, and says it only needs the finish', r->>'before_today' = 'true' and r->>'services' like '%باقي%إنهاء الزيارة%', coalesce(w->>'error', r->>'services'));

  at := '32 finish by another employee, next day';
  cash1 := pg_temp.drawer('fs1'); r := pg_temp.fin('desk2', 'm'); execute 'set constraints all immediate'; execute 'set constraints all deferred';
  insert into dry(step, ok, actual) select '32 finished: each service posted once, on the day the patient arrived; who did it and when are kept', not r ? 'error' and (r->>'posted_at_finish')::int = 2 and count(*) = 2 and count(distinct i.order_id) = 2
     and (select bool_and(j.business_date = day0) and count(*) filter (where j.source = 'service') = 2 from clinic_reception.journal j where j.source in ('service', 'doctor_fee', 'extra_material') and j.dimensions->>'visit_id' = pg_temp.g('m.v')::text)
     and (select bool_and(o.executed_by = case when o.id = pg_temp.g('m.o2') then pg_temp.g('nurse') else pg_temp.g('desk2') end and o.completed_at = d.recorded_at) from clinic_reception.orders o join clinic_reception.order_done d on d.order_id = o.id where o.visit_id = pg_temp.g('m.v')), coalesce(r->>'error', sum(i.amount)::text || ' on ' || day0)
    from clinic_reception.invoices i where i.visit_id = pg_temp.g('m.v');
  insert into dry(step, ok, actual) select '33 the advance is used by itself, no drawer moves, the rest stays due', pg_temp.drawer('fs1') = cash1 and sum(clinic_reception.due(i.id)) = sum(i.amount) - 600 and (select count(*) = 1 from clinic_reception.payments p where p.patient_id = pg_temp.g('m.p')), sum(i.amount) || ' less 600 = ' || sum(clinic_reception.due(i.id)) from clinic_reception.invoices i where i.visit_id = pg_temp.g('m.v');
  insert into dry(step, ok, actual) select '34 the stock fell once, by what was recorded', sum(x.quantity_delta) = -3, sum(x.quantity_delta)::text from public.inventory_movements x where x.id in (select y.inventory_movement_id from clinic_reception.movements y where y.source_id = pg_temp.g('m.o2'));
  m0 := pg_temp.moved(); r := pg_temp.fin('desk1', 'm'); insert into dry(step, ok, actual) values ('35 a second finish posts nothing', r ? 'error' and pg_temp.moved() = m0, r->>'error');

  at := '40 before the finish';
  perform pg_temp.visit('c', array['A', 'B', 'C']); r := pg_temp.exec('desk1', 'c', 1); r := pg_temp.exec('desk1', 'c', 2); r := pg_temp.exec('desk1', 'c', 3, jsonb_build_object('location_id', pg_temp.g('st'), 'materials', '[]'::jsonb, 'material_note', 'بدون مستلزمات'));
  r2 := pg_temp.cmd('desk1', 'order_provider', jsonb_build_object('order_id', pg_temp.g('c.o1'), 'provider_id', pg_temp.g('doc2')));
  w := pg_temp.cmd('desk1', 'order_cancel', jsonb_build_object('id', pg_temp.g('c.o2'), 'reason', 'تجربة إلغاء'));
  insert into dry(step, ok, actual) values ('40 another doctor and a cancellation before the finish; the cancelled record leaves a trace', not r ? 'error' and not r2 ? 'error' and not w ? 'error' and (select provider_id = pg_temp.g('doc2') from clinic_reception.order_done where order_id = pg_temp.g('c.o1')) and not exists (select 1 from clinic_reception.order_done where order_id = pg_temp.g('c.o2'))
     and exists (select 1 from clinic_reception.audit x where x.entity_id = pg_temp.g('c.o2') and x.action = 'execute_deferred_dropped'), coalesce(r->>'error', r2->>'error', w->>'error'));
  m0 := pg_temp.moved(); w := jsonb_build_object('order_id', pg_temp.g('c.o3'), 'item_id', pg_temp.g('it'), 'location_id', pg_temp.g('st'), 'quantity', 2, 'token', gen_random_uuid(), 'confirm_included', true, 'confirm_duplicate', true);
  r := pg_temp.say('desk1', 'clinic_reception_visit_supplies', 'add', w); r2 := pg_temp.say('desk1', 'clinic_reception_visit_supplies', 'add', w);
  insert into dry(step, ok, actual) values ('41 reception adds a supply to a recorded service: kept with it, nothing moves, the same press twice adds once', not r ? 'error' and not r2 ? 'error' and pg_temp.moved() = m0 and (select payload->'materials'->0->>'quantity' from clinic_reception.order_done where order_id = pg_temp.g('c.o3'))::numeric = 2, coalesce(r->>'error', r2->>'error', r::text));
  r := pg_temp.fin('desk1', 'c', '{"missing_ack": true}');
  insert into dry(step, ok, actual) select '42 after the finish: the share is the second doctor''s at his own rate, the cancelled one is nowhere, the added supply is charged and left the store', not r ? 'error' and count(*) = 2 and (select doctor_fee = 120 and provider_id = pg_temp.g('doc2') from clinic_reception.orders where id = pg_temp.g('c.o1'))
     and (select sum(-quantity) = 2 from clinic_reception.movements where source_id = pg_temp.g('c.o3')) and (select amount = 260 from clinic_reception.invoices where order_id = pg_temp.g('c.o3')), coalesce(r->>'error', string_agg(i.amount::text, ' ')) from clinic_reception.invoices i where i.visit_id = pg_temp.g('c.v');
  perform pg_temp.visit('e', array['A', 'X']); r := pg_temp.exec('desk1', 'e', 1); r2 := pg_temp.exec('desk1', 'e', 2); execute 'set local session_replication_role = replica'; update clinic_finance.doctor_contracts set valid_to = valid_from where service_scope = (select code from clinic_reception.services where id = pg_temp.g('s.X')); execute 'set local session_replication_role = origin';
  m0 := pg_temp.moved(); r := pg_temp.fin('desk1', 'e');
  insert into dry(step, ok, actual) values ('43 one line refuses: the finish stops and names it, nothing of the visit is posted', not r2 ? 'error' and r->>'error' like 'الخدمة «خدمة عقدها انتهى»:%' and pg_temp.moved() = m0 and (select status = 'open' from clinic_reception.visits where id = pg_temp.g('e.v')) and (select bool_and(status = 'ordered') from clinic_reception.orders where visit_id = pg_temp.g('e.v')), r->>'error');

  at := '50 laser';
  perform pg_temp.visit('l', array['L']); r := pg_temp.exec('desk1', 'l', 1, jsonb_build_object('device_id', pg_temp.g('dev'), 'minutes', 10, 'meter_before', 1250, 'meter_after', 1400));
  w := pg_temp.rpc('desk1', format('select public.clinic_reception_device_last_reading(%L, %L)', ws, pg_temp.g('dev')));
  insert into dry(step, ok, actual) values ('50 the next laser patient starts from the last reading, also of a session that waits for its finish', not r ? 'error' and (w->>'meter_after')::numeric = 1400, coalesce(r->>'error', w->>'error', w->>'meter_after'));

  at := '60 the moment of the switch';
  perform pg_temp.sw(false); perform pg_temp.visit('o', array['A', 'B']); r := pg_temp.exec('desk1', 'o', 1); perform pg_temp.sw(true); r2 := pg_temp.exec('desk1', 'o', 2); w := pg_temp.fin('desk1', 'o');
  insert into dry(step, ok, actual) select '60 a visit already open at the switch, one service posted the old way: each is posted once', not r ? 'error' and not r2 ? 'error' and not w ? 'error' and count(*) = 2 and sum(i.amount) = 650, coalesce(r->>'error', r2->>'error', w->>'error', sum(i.amount)::text) from clinic_reception.invoices i where i.visit_id = pg_temp.g('o.v');
  perform pg_temp.visit('f', array['A', 'B']); r := pg_temp.exec('desk1', 'f', 1); perform pg_temp.sw(false); r2 := pg_temp.exec('desk1', 'f', 1); m1 := r2->>'error'; r2 := pg_temp.exec('desk1', 'f', 2); w := pg_temp.fin('desk1', 'f');
  insert into dry(step, ok, actual) select '61 the switch goes off while a service waits: it is not recorded twice, and «إنهاء» still posts it', not r ? 'error' and m1 is not null and not r2 ? 'error' and not w ? 'error' and count(*) = 2 and sum(i.amount) = 650, coalesce(r->>'error', r2->>'error', w->>'error', sum(i.amount)::text) from clinic_reception.invoices i where i.visit_id = pg_temp.g('f.v');
  perform pg_temp.sw(true);

  at := '62 the shift ends while a visit is open';
  cash1 := pg_temp.drawer('fs1'); perform pg_temp.visit('s', array['A']); r := pg_temp.pay('desk1', 's', 400, 'sh1'); r2 := pg_temp.exec('desk1', 's');
  w := pg_temp.rpc('desk1', 'select to_jsonb(public.clinic_finance_treasury_command(''end_shift'', $1, $2))', jsonb_build_object('shift_id', pg_temp.g('fs1'), 'counts', jsonb_build_object('200', ((cash1 + 400) / 200)::int), 'note', 'تجربة'));
  insert into dry(step, ok, actual) select '62 his shift closes with the visit still open: the count equals what he took, the advance included', not r ? 'error' and not r2 ? 'error' and not w ? 'error' and x.ended_at is not null and x.end_counted = cash1 + 400 and x.end_expected = x.end_counted and pg_temp.drawer('fs1') = cash1 + 400, coalesce(r->>'error', r2->>'error', w->>'error', x.end_expected || ' expected, ' || x.end_counted || ' counted') from clinic_finance.shifts x where x.id = pg_temp.g('fs1');
  h0 := pg_temp.drawer('fs2'); r := pg_temp.fin('desk2', 's');
  insert into dry(step, ok, actual) select '63 a colleague finishes it after that: posted once, nothing due, the closed shift and his own drawer stay as they are', not r ? 'error' and count(*) = 1 and sum(clinic_reception.due(i.id)) = 0 and pg_temp.drawer('fs1') = cash1 + 400 and pg_temp.drawer('fs2') = h0, coalesce(r->>'error', sum(i.amount)::text) from clinic_reception.invoices i where i.visit_id = pg_temp.g('s.v');

  at := '64 cash held before the service';
  perform pg_temp.visit('h', array['A']); r := pg_temp.rpc('desk2', format('select public.clinic_reception_holds(%L, ''take'', $1, $2)', ws), jsonb_build_object('patient_id', pg_temp.g('h.p'), 'visit_id', pg_temp.g('h.v'), 'amount', 500));
  r2 := pg_temp.exec('desk2', 'h'); h0 := pg_temp.drawer('fs2'); w := pg_temp.fin('desk2', 'h');
  insert into dry(step, ok, actual) select '64 cash held without a receipt becomes one receipt of exactly the price at the finish, the rest stays with the employee to return', not r ? 'error' and not r2 ? 'error' and not w ? 'error' and pg_temp.drawer('fs2') = h0 + 400 and (w->'holds'->>'rest')::numeric = 100 and count(*) = 1 and sum(p.amount) = 400, coalesce(r->>'error', r2->>'error', w->>'error', (w->'holds')::text) from clinic_reception.payments p where p.patient_id = pg_temp.g('h.p');

  at := '65 after midnight';
  perform pg_temp.visit('t', array['A'], jsonb_build_object('at', ((clinic_reception.business_day(now()) - 1) + time '01:30') at time zone 'Africa/Cairo')); r := pg_temp.exec('desk2', 't'); r2 := pg_temp.fin('desk2', 't');
  insert into dry(step, ok, actual) select '65 arrived at 01:30: posted on the work day that had not ended yet', not r ? 'error' and not r2 ? 'error' and count(*) = 2 and bool_and(j.business_date = clinic_reception.business_day(now()) - 2), coalesce(r->>'error', r2->>'error', min(j.business_date)::text) from clinic_reception.journal j where j.dimensions->>'visit_id' = pg_temp.g('t.v')::text;
  perform pg_temp.visit('u', array['A'], jsonb_build_object('at', now() - interval '40 days')); r := pg_temp.exec('desk2', 'u'); r2 := pg_temp.fin('desk2', 'u');
  insert into dry(step, ok, actual) select '66 a visit left open for weeks: it can still be finished, and it is posted today, never inside an old month', not r ? 'error' and not r2 ? 'error' and count(*) = 2 and bool_and(j.business_date = clinic_reception.business_day(now())), coalesce(r->>'error', r2->>'error', min(j.business_date)::text) from clinic_reception.journal j where j.dimensions->>'visit_id' = pg_temp.g('u.v')::text;

  at := '67 cancelled after the finish';
  foreach z in array array['referral0', 'referral1', 'supply0', 'supply1'] loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = pg_temp.g('desk2')), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.g('desk2')), true);
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by) select ws, 'service_void', i.id, 0, '{}', 'تجربة إلغاء بعد الإنهاء', 'تجربة', pg_temp.g('desk2') from clinic_reception.invoices i where i.visit_id = pg_temp.g(z || '.v') returning id into q;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', (select user_id from public.admins where id = pg_temp.g('boss')), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (select user_id::text from public.admins where id = pg_temp.g('boss')), true);
    perform clinic_reception.review_operation_before_conditional(ws, jsonb_build_object('id', q.id, 'approve', true, 'note', 'تجربة'), pg_temp.g('boss'));
  end loop; perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into dry(step, ok, actual) values ('67 cancelled after the finish: the doctor, the referrer and the money go back exactly as today', pg_temp.fp('referral0') = pg_temp.fp('referral1') and pg_temp.fp('supply0') = pg_temp.fp('supply1') and pg_temp.fp('referral1') like '%cancelled%', left(pg_temp.fp('referral1'), 300));
  insert into dry(step, ok, actual) select '70 every entry of this run balances', count(*) = 0, count(*)::text from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_at >= now() group by 1 having sum(l.debit) <> sum(l.credit)) y;
exception when others then execute 'set local session_replication_role = origin'; insert into dry(step, ok, actual) values ('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm); end;
end $$;
-- the way back: refused while the switch is on; then, with nothing waiting, every body is exactly the one before
do $zz$ begin
  perform pg_temp.sw(true);
  begin execute $r$do $$ declare z record; begin
  if to_regclass('clinic_reception.post_at_finish_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  if clinic_reception.post_at_finish_on() then raise exception 'اقفل «التسجيل عند إنهاء الزيارة» أولًا'; end if;
  if exists (select 1 from clinic_reception.order_done where replayed_at is null) then raise exception 'توجد خدمات نُفّذت وتنتظر «إنهاء الزيارة». أنهِ زياراتها أولًا'; end if;
  for z in select * from clinic_reception.post_at_finish_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;$r$; raise exception 'accepted'; exception when others then insert into dry(step, ok, actual) values ('80 the rollback is refused while the switch is on', sqlerrm like 'اقفل «التسجيل عند إنهاء الزيارة»%', sqlerrm); end;
  perform pg_temp.sw(false); delete from clinic_reception.order_done where replayed_at is null and recorded_at >= now();
end $zz$;
-- >>> rollback >>>
do $$ declare z record; begin
  if to_regclass('clinic_reception.post_at_finish_saved_defs') is null then raise exception 'هذا الملف غير مطبّق'; end if;
  if clinic_reception.post_at_finish_on() then raise exception 'اقفل «التسجيل عند إنهاء الزيارة» أولًا'; end if;
  if exists (select 1 from clinic_reception.order_done where replayed_at is null) then raise exception 'توجد خدمات نُفّذت وتنتظر «إنهاء الزيارة». أنهِ زياراتها أولًا'; end if;
  for z in select * from clinic_reception.post_at_finish_saved_defs loop
    if pg_get_functiondef(z.sig::regprocedure) is distinct from z.new_def then raise exception '% تغيّرت بعد هذا الملف. تراجع عن الأحدث أولًا', z.sig; end if;
    execute z.def;
  end loop;
end $$;
drop function clinic_reception.order_done_add(uuid, uuid, jsonb);
drop function clinic_reception.doctor_not_finished(text, uuid);
drop function clinic_reception.order_kept_materials(uuid);
drop function clinic_reception.order_kept(uuid);
alter table clinic_reception.order_done drop column device_id, drop column meter_after;
drop table clinic_reception.post_at_finish_saved_defs;
-- <<< rollback <<<
insert into dry(step, ok, actual) select '81 after the rollback every function is exactly as before', count(*) = 0, string_agg(b.f, ', ') from defs b where pg_temp.fh(b.oid) is distinct from b.h and b.f <> 'clinic_reception.post_at_finish_on()';
insert into dry(step, ok, actual) select '90 the slowest single press took less than 8 seconds', max(ms) < 8000, 'slowest ' || max(ms) || ' ms, average ' || round(avg(ms)) || ' ms, presses ' || count(*) from tm;
insert into dry(step, ok, actual) select '98 what was in the books before this run is as it was', b = pg_temp.books(), null from books;
insert into dry(step, ok, actual) select '999 all', bool_and(coalesce(ok, false)), count(*) filter (where ok) || ' of ' || count(*) || ' in ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s' from dry;
select n, case when ok then 'PASS' else 'FAIL' end, step, actual from dry order by n;
rollback;
