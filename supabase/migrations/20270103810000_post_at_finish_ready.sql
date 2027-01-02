-- «التسجيل عند إنهاء الزيارة»: what the December build (20261214210000) still needs before it can be turned on. The switch clinic_reception.post_at_finish_on() stays OFF here; nothing changes on any screen until it is on.
-- Found by trying the switch on with everything that was added since December (tests/post-at-finish-live-rollback.sql):
--   1) «تنفيذ الكل» was kept as the joint call, which refuses a single service: the finish refused every such visit. Each service is now kept as its own «تنفيذ».
--   2) the finish window and «تشغيل اليوم» called a recorded service «لم تُنفذ»: the visit could only be closed by cancelling it. Now it is done, and the visit is ready to finish.
--   3) a charged supply that was not recorded was only found inside the finish, with no window to confirm it. It is announced before, as today.
--   4) the performer's screen offered the same service again; the last reading of a laser device skipped the sessions that wait (the next patient would start from an old reading).
--   5) a supply could not be added to a recorded service before the finish.
--   6) the switch turned off while services wait left their visits stuck: «إنهاء» posts them in any case, and they are never recorded twice.
--   7) a recorded service that is cancelled or exchanged leaves a trace; «زيارات مفتوحة» and the doctor's window at the desk name what only needs the finish.
-- Ten functions are patched in place (md5 checked, old bodies saved in clinic_reception.post_at_finish_saved_defs), four helpers, two columns. No amount, entry, price or right changes.
-- Rollback: supabase/rollbacks/20270103810000_post_at_finish_ready.rollback.sql (refused while the switch is on or a service waits).
begin;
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
notify pgrst, 'reload schema';
commit;
