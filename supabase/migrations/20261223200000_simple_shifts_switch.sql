-- Simple shifts, step 8 (owner 2026-12-23): the switch-over list, the ON/OFF switch, and the money on its way beside «النقدية في الخزائن».
--   public.clinic_finance_simple_shifts_switch(check | on | off)   super admin only.
--     check  read-only. What to look at before turning on, worked out from the live state each time it opens. «stop» lines refuse ON; «warn» lines don't.
--            Nothing is repaired here: no drawer is created, moved or closed.
--     on     refused while a branch with drawers has nobody valid to receive. Blind count goes ON with it (a trigger, so every path does the same).
--     off    always possible. Blind count goes back to what it was. Money already on its way is still received, counted and fixed as before.
--   public.clinic_finance_cash_on_way()   the total of 1119 for reviewers, so the safes' total doesn't look short while money moves between two people.
--     BLIND: whoever is about to count one of those amounts gets the number of handovers, never a figure.
-- Going back OFF: requests left on a shift that THIS system closed still move to the cashier's next shift. Any other shift: exactly as today.
-- No ledger entry, no amount changed. The 04:00 job is not created here (supabase/ops/20261223_simple_shifts_auto_close_job.sql).
-- Rollback: supabase/rollbacks/20261223200000_simple_shifts_switch.rollback.sql — live dry-run: tests/simple-shifts-switch-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_simple_shifts_switch(text)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.safe_counts') is null then raise exception 'طبّق ملف العدّ الأسبوعي (20261223190000) الأول'; end if;
  if to_regclass('clinic_finance.blind_count_settings') is null then raise exception 'إعداد العدّ من غير إظهار المتوقع مش موجود'; end if;
  if clinic_finance.simple_shifts_on() then raise exception 'المفتاح شغّال قبل ما القايمة تتطبّق — راجع الأول'; end if;
end $$;

-- ── blind count follows the switch ───────────────────────────────────────────────────────────────────────────────────────────────────
alter table clinic_finance.simple_shift_settings add column blind_before boolean;   -- what it was before ON; null while OFF
create function clinic_finance.simple_shifts_blind() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.enabled and not old.enabled then
    new.blind_before := coalesce((select b.enabled from clinic_finance.blind_count_settings b where b.id), false);
    update clinic_finance.blind_count_settings set enabled = true, updated_by = new.updated_by, updated_at = now() where id and not enabled;
  elsif old.enabled and not new.enabled then
    update clinic_finance.blind_count_settings set enabled = new.blind_before, updated_by = new.updated_by, updated_at = now() where id and enabled is distinct from new.blind_before and new.blind_before is not null;
    new.blind_before := null;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.simple_shifts_blind() from public, anon, authenticated;
create trigger simple_shifts_blind before update of enabled on clinic_finance.simple_shift_settings for each row execute function clinic_finance.simple_shifts_blind();

-- ── after OFF: requests on a shift this system closed are not left behind ────────────────────────────────────────────────────────────
do $$ declare d text := pg_get_functiondef('clinic_finance.requests_follow_shift()'::regprocedure);
  a constant text := 'or new.is_main or not clinic_finance.simple_shifts_on() or not';
  b constant text := 'and s.status <> ''open'' and clinic_finance.hand_in_drawer(s.register_id);';
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 or (length(d) - length(replace(d, b, ''))) / length(b) <> 1 then
    raise exception 'نقطة التعديل في requests_follow_shift اتغيرت — راجع'; end if;
  execute replace(replace(d, a, 'or new.is_main or not'), b, 'and s.status <> ''open'' and clinic_finance.hand_in_drawer(s.register_id)
     and (clinic_finance.simple_shifts_on() or exists (select 1 from clinic_finance.hand_ins h where h.shift_id = s.id) or exists (select 1 from clinic_finance.uncounted_closes u where u.shift_id = s.id));');
end $$;

-- ── the money on its way ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
create function public.clinic_finance_cash_on_way() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_finance.require_access('view'); n int; amt numeric; hid boolean;
begin
  if not clinic_finance.allowed('review') then return jsonb_build_object('enabled', false, 'count', 0); end if;
  select count(*), coalesce(sum(i.amount), 0), coalesce(bool_or(i.kind in ('hand_in', 'part') and me <> i.giver and (me is not distinct from i.receiver
           or exists (select 1 from clinic_finance.hand_in_receivers c where c.branch_id = i.branch_id and me in (c.receiver_admin, c.deputy_admin)))), false)
    into n, amt, hid from clinic_finance.hand_in_open_items() i
   where i.kind in ('hand_in', 'part', 'remainder', 'platform') and clinic_finance.branch_visible(i.branch_id);
  return jsonb_build_object('enabled', clinic_finance.simple_shifts_on(), 'count', n, 'amount', case when not hid then round(amt, 2) end);
end $$;

-- ── the list and the switch ──────────────────────────────────────────────────────────────────────────────────────────────────────────
create function clinic_finance.simple_shifts_checks() returns table(key text, level text, n bigint, names text[]) language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return query
  with dr as (select r.id, r.branch_id, r.assigned_to, coalesce(a.active, false) as active, r.operation_mode
                from clinic_finance.registers r left join public.admins a on a.id = r.assigned_to where clinic_finance.hand_in_drawer(r.id)),
  op as (select s.id, s.cashier_id, s.opened_at, s.ended_at, dr.active from clinic_finance.shifts s join dr on dr.id = s.register_id where s.status = 'open' and not s.is_main),
  br as (select b.id, b.name::text as name,
           exists (select 1 from clinic_finance.hand_in_receivers c join public.admins a on a.id = c.receiver_admin and a.active join clinic_finance.registers g on g.id = c.receiver_register
                    where c.branch_id = b.id and (g.treasury_kind = 'main' or g.assigned_to = c.receiver_admin)) as rec,
           exists (select 1 from clinic_finance.hand_in_receivers c join public.admins a on a.id = c.deputy_admin and a.active join clinic_finance.registers g on g.id = c.deputy_register
                    where c.branch_id = b.id and (g.treasury_kind = 'main' or g.assigned_to = c.deputy_admin)) as dep
         from public.inventory_branches b where b.active and exists (select 1 from dr where dr.branch_id = b.id and dr.active)),
  f(ord, k, lv, who) as (
    select 1, 'no_receiver', 'stop', br.name from br where not br.rec
    union all select 2, 'no_deputy', 'warn', br.name from br where br.rec and not br.dep
    union all select 3, 'many_drawers', 'warn', clinic_finance.hand_in_name(q.assigned_to) from (select dr.assigned_to from dr where dr.active and dr.operation_mode <> 'pay' group by dr.assigned_to having count(*) > 1) q
    union all select 4, 'inactive', 'warn', clinic_finance.hand_in_name(q.cashier_id) from (select distinct op.cashier_id from op where not op.active) q
    union all select 5, 'old_open', 'warn', clinic_finance.hand_in_name(q.cashier_id) from (select distinct op.cashier_id from op where op.active and op.ended_at is null and clinic_reception.business_day(op.opened_at) < clinic_reception.business_day(now())) q
    union all select 6, 'old_end', 'warn', clinic_finance.hand_in_name(q.cashier_id) from (select distinct op.cashier_id from op where op.ended_at is not null) q
    union all select 7, 'opening', 'warn', clinic_finance.hand_in_name(q.cashier_id) from (select distinct op.cashier_id from op join clinic_finance.requests x on x.shift_id = op.id where x.kind = 'opening' and x.status = 'pending') q
    union all select 8, 'no_drawer', 'warn', clinic_finance.hand_in_name(a.id) from public.admins a where a.active and a.role = 'reception' and not exists (select 1 from clinic_finance.registers r where r.assigned_to = a.id)
    union all select 9, 'safes', 'info', z.name from clinic_finance.safes_state() z)
  select f.k, min(f.lv), count(*), array_agg(f.who order by f.who) from f group by f.ord, f.k order by f.ord;
end $$;

create function public.clinic_finance_simple_shifts_switch(p_action text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); st clinic_finance.simple_shift_settings%rowtype; checks jsonb; stop boolean; led numeric; items numeric; plat numeric := 0; want boolean;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not public.has_role('super_admin') then raise exception 'تشغيل الورديات البسيطة للسوبر أدمن بس' using errcode = '42501'; end if;
  if p_action is null or p_action not in ('check', 'on', 'off') then raise exception 'إجراء غير معروف'; end if;
  if p_action <> 'check' then perform clinic_finance.lock_day(); end if;
  select * into st from clinic_finance.simple_shift_settings where id;
  select coalesce(jsonb_agg(jsonb_build_object('key', c.key, 'level', c.level, 'n', c.n, 'names', to_jsonb(c.names))), '[]'::jsonb), coalesce(bool_or(c.level = 'stop'), false)
    into checks, stop from clinic_finance.simple_shifts_checks() c;
  want := p_action = 'on';
  if p_action <> 'check' and st.enabled <> want then
    if want and stop then raise exception 'فيه فرع لسه محدش متحدد يستلم فيه — كمّل الإعداد الأول' using hint = 'not_ready'; end if;
    update clinic_finance.simple_shift_settings set enabled = want, updated_by = me, updated_at = now() where id returning * into st;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, case when want then 'simple_shifts_on' else 'simple_shifts_off' end, null, jsonb_build_object('checks', checks));
  end if;
  -- 1119 against the list of who holds it: anything else there is older than this system, or a mistake
  select coalesce(sum(l.debit - l.credit), 0) into led from clinic_finance.lines l where l.account = '1119';
  select coalesce(sum(i.amount), 0) into items from clinic_finance.hand_in_open_items() i where i.kind in ('hand_in', 'part', 'remainder');
  if to_regclass('clinic_finance.platform_handovers') is not null then execute 'select coalesce(sum(total), 0) from clinic_finance.platform_handovers where status = ''in_transit''' into plat; end if;
  return jsonb_build_object('enabled', st.enabled, 'changed_at', st.updated_at, 'can_turn_on', not st.enabled and not stop, 'checks', checks,
    'blind', coalesce((select b.enabled from clinic_finance.blind_count_settings b where b.id), false), 'auto_close_ran_at', st.auto_close_ran_at, 'unknown_on_way', round(led - items - plat, 2),
    'left', jsonb_build_object(
      'on_way', (select count(*) from clinic_finance.hand_in_open_items() i where i.kind in ('hand_in', 'part')),
      'uncounted', (select count(*) from clinic_finance.uncounted_closes u where u.settled_at is null),
      'safe_differences', (select count(*) from clinic_finance.safes_state() z where not z.main and z.last_status = 'waiting')));
end $$;

revoke all on function clinic_finance.simple_shifts_checks() from public, anon, authenticated;
revoke all on function public.clinic_finance_cash_on_way() from public, anon;
grant execute on function public.clinic_finance_cash_on_way() to authenticated;
revoke all on function public.clinic_finance_simple_shifts_switch(text) from public, anon;
grant execute on function public.clinic_finance_simple_shifts_switch(text) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
