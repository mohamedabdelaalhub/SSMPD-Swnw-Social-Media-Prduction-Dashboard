-- Simple shifts, step 6 (owner 2026-12-23): «مين لسه عنده فلوس», the 12:00 alert, reminders, and the settings choices.
--   hand_in_open_items()   one read-only list of money that has a name on it and is not in a safe yet:
--     uncounted  a shift that ended by itself, not counted yet          (its book)
--     blocked    an older shift the 04:00 close had to leave open       (its book + why)
--     hand_in    «سلّمت الفلوس», not received yet                        (what the giver counted)
--     part       a mid-shift handover on its way                        (what the giver wrote)
--     remainder  a received part that arrived with a difference, waiting for the giver's next shift. Never late, nobody is charged
--     platform   a platform share not received yet: same deadline. Only while the switch is ON, so today's screens don't change
--   The deadline alert has NO job: the bell works it out when it loads, so from 12:00 Cairo every active super admin sees one line per late
--   item, and it goes away by itself when the money is received or counted. Nothing to miss, nothing to clean.
--   public.clinic_finance_money_holders(action, p)
--     list    super admin / financial manager / general manager, inside the branches they see. BLIND: whoever is part of an item, or is the
--             receiver or deputy of its branch, gets no amount for what they (or the cashier) have yet to count, and then no total either.
--     remind  a line in the bell of the person each item waits for. No amount in it. At most once an hour per item.
--     options super admin: branches, safes and people to choose the receiver and deputy from. Saving stays in clinic_finance_hand_in('settings_save').
-- Reads only, except reminders. No ledger entry, no existing table changed. The bell is wrapped as in 20261215700000.
-- Rollback: supabase/rollbacks/20261223180000_simple_shifts_who_holds.rollback.sql — live dry-run: tests/simple-shifts-who-holds-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_finance.hand_in_reminders') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.uncounted_closes') is null then raise exception 'طبّق ملف القفل التلقائي (20261223170000) الأول'; end if;
  if to_regprocedure('clinic_finance.branch_visible(uuid)') is null or to_regclass('public.personal_notice_reads') is null or to_regprocedure('public.personal_home_inbox()') is null then
    raise exception 'مكونات الفروع أو الجرس مش موجودة'; end if;
end $$;

create table clinic_finance.hand_in_reminders (
  id uuid primary key default gen_random_uuid(),
  kind text not null, item_id uuid not null,
  target_admin uuid not null references public.admins(id) on delete cascade,
  asked_by uuid not null references public.admins(id),
  at timestamptz not null default clock_timestamp());
create index hand_in_reminders_target on clinic_finance.hand_in_reminders(target_admin, at desc);
create index hand_in_reminders_item on clinic_finance.hand_in_reminders(item_id, at desc);
alter table clinic_finance.hand_in_reminders enable row level security;
revoke all on clinic_finance.hand_in_reminders from public, anon, authenticated;

create function clinic_finance.hand_in_open_items() returns table(kind text, id uuid, giver uuid, receiver uuid, amount numeric, at timestamptz, due_at timestamptz, branch_id uuid, why text)
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return query
    select 'uncounted'::text, u.shift_id, u.cashier_id, null::uuid, clinic_finance.shift_cash(u.shift_id), s.opened_at, u.due_at, u.branch_id, null::text
      from clinic_finance.uncounted_closes u join clinic_finance.shifts s on s.id = u.shift_id where u.settled_at is null
    union all select 'blocked', s.id, s.cashier_id, null, clinic_finance.shift_cash(s.id), s.opened_at, clinic_finance.hand_in_due(s.opened_at), s.branch_id, b.reason
      from clinic_finance.auto_close_blocked b join clinic_finance.shifts s on s.id = b.shift_id where s.status = 'open' and s.ended_at is null
    union all select 'hand_in', h.id, h.giver_id, h.to_admin, h.sent_amount, h.sent_at, h.due_at, h.branch_id, null from clinic_finance.hand_ins h where h.status = 'waiting'
    union all select 'part', y.id, y.giver_id, y.to_admin, y.sent_amount, y.sent_at, y.due_at, y.branch_id, null from clinic_finance.hand_in_parts y where y.status = 'waiting'
    union all select 'remainder', y.id, y.giver_id, null, y.remainder, y.received_at, null, y.branch_id, null from clinic_finance.hand_in_parts y where y.remainder <> 0 and y.remainder_shift is null;
  if clinic_finance.simple_shifts_on() and to_regclass('clinic_finance.platform_handovers') is not null then
    return query execute 'select ''platform''::text, h.id, h.created_by, (select c.holder_id from clinic_finance.platform_custody c where c.active limit 1), h.total::numeric, h.created_at,
        clinic_finance.hand_in_due(h.created_at), s.branch_id, null::text from clinic_finance.platform_handovers h join clinic_finance.shifts s on s.id = h.from_shift where h.status = ''in_transit''';
  end if;
end $$;

create function public.clinic_finance_money_holders(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); boss boolean; st clinic_finance.simple_shift_settings%rowtype; counter uuid[]; items jsonb; working jsonb; hidden boolean; tot numeric; ppl int; x record; names text[] := '{}';
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  boss := public.has_role('super_admin');
  if not (boss or public.has_role('financial_manager') or public.has_role('general_manager')) then raise exception 'الشاشة دي للإدارة بس' using errcode = '42501'; end if;
  select * into st from clinic_finance.simple_shift_settings where id;
  p := coalesce(p, '{}'::jsonb);

  if p_action = 'list' then
    -- branches where the caller is the one who counts
    select coalesce(array_agg(c.branch_id), '{}') into counter from clinic_finance.hand_in_receivers c where me in (c.receiver_admin, c.deputy_admin);
    with m as (
      select false as work, i.giver as who, i.at, coalesce(i.due_at <= now(), false) as late, i.amount as amt,
             i.kind not in ('platform', 'remainder') and (me = i.giver or me is not distinct from i.receiver or i.branch_id = any(counter)) as hid,
             jsonb_build_object('kind', i.kind, 'id', i.id, 'name', clinic_finance.hand_in_name(i.giver), 'to_name', clinic_finance.hand_in_name(i.receiver), 'at', i.at, 'due_at', i.due_at,
               'late', coalesce(i.due_at <= now(), false), 'why', i.why, 'reminded_at', (select max(r.at) from clinic_finance.hand_in_reminders r where r.item_id = i.id)) as j
        from clinic_finance.hand_in_open_items() i where clinic_finance.branch_visible(i.branch_id)
      union all
      select true, s.cashier_id, s.opened_at, false, clinic_finance.shift_cash(s.id), me = s.cashier_id or s.branch_id = any(counter),
             jsonb_build_object('id', s.id, 'name', clinic_finance.hand_in_name(s.cashier_id), 'at', s.opened_at)
        from clinic_finance.shifts s where st.enabled and s.status = 'open' and s.ended_at is null and not s.is_main and clinic_finance.hand_in_drawer(s.register_id) and clinic_finance.branch_visible(s.branch_id)
         and not exists (select 1 from clinic_finance.auto_close_blocked b where b.shift_id = s.id))
    select coalesce(jsonb_agg(m.j || jsonb_build_object('amount', case when not m.hid then m.amt end) order by m.late desc, m.at) filter (where not m.work), '[]'::jsonb),
           coalesce(jsonb_agg(m.j || jsonb_build_object('amount', case when not m.hid then m.amt end) order by m.at) filter (where m.work), '[]'::jsonb),
           coalesce(bool_or(m.hid), false), coalesce(sum(m.amt), 0), count(distinct m.who)
      into items, working, hidden, tot, ppl from m;
    return jsonb_build_object('enabled', st.enabled, 'can_setup', boss, 'items', items, 'working', working, 'total', case when not hidden then tot end, 'people', ppl,
      'late', (select count(*) from jsonb_array_elements(items) z where (z->>'late')::boolean), 'auto_close_ran_at', st.auto_close_ran_at,
      'differences', (select count(*) from clinic_finance.cash_cases k join clinic_finance.shifts s on s.id = k.shift_id where k.status <> 'decided' and clinic_finance.branch_visible(s.branch_id)));

  elsif p_action = 'remind' then
    for x in select i.*, coalesce(i.receiver, i.giver) target from clinic_finance.hand_in_open_items() i
              where i.kind <> 'remainder' and clinic_finance.branch_visible(i.branch_id) and (p->>'id' is null or i.id::text = p->>'id') order by i.at loop
      if x.target = me or exists (select 1 from clinic_finance.hand_in_reminders r where r.item_id = x.id and r.at > now() - interval '1 hour') then continue; end if;
      insert into clinic_finance.hand_in_reminders(kind, item_id, target_admin, asked_by) values (x.kind, x.id, x.target, me);
      names := names || clinic_finance.hand_in_name(x.target);
    end loop;
    return jsonb_build_object('reminded', coalesce((select jsonb_agg(distinct n) from unnest(names) n), '[]'::jsonb));

  elsif p_action = 'options' then
    if not boss then raise exception 'الإعدادات للسوبر أدمن بس' using errcode = '42501'; end if;
    return jsonb_build_object('enabled', st.enabled, 'deadline_time', to_char(st.deadline_time, 'HH24:MI'),
      'branches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name,
          'current', (select to_jsonb(c) - 'updated_by' - 'updated_at' from clinic_finance.hand_in_receivers c where c.branch_id = b.id),
          'registers', (select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'main', r.treasury_kind = 'main', 'admin_id', case when r.treasury_kind = 'collection' then r.assigned_to end,
                 'admin_name', case when r.treasury_kind = 'collection' then clinic_finance.hand_in_name(r.assigned_to) end) order by r.treasury_kind = 'main' desc, r.name)
               from clinic_finance.registers r where r.branch_id = b.id and (r.treasury_kind = 'main' or r.treasury_kind = 'collection' and exists (select 1 from public.admins a where a.id = r.assigned_to and a.active)))) order by b.name)
        from public.inventory_branches b where b.active and exists (select 1 from clinic_finance.registers r where r.branch_id = b.id and clinic_finance.hand_in_drawer(r.id))), '[]'::jsonb),
      'people', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', clinic_finance.hand_in_name(a.id)) order by a.name) from public.admins a where a.active and a.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant')), '[]'::jsonb));
  end if;
  raise exception 'إجراء غير معروف';
end $$;

-- the bell. Never an amount: a phone's notification can be seen by anyone
create function clinic_finance.money_notices_feed() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); out_rows jsonb;
begin
  if me is null then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', z.key, 'type', z.type, 'id', z.id, 'at', z.at, 'native_read', false, 'message', z.message,
      'read', exists (select 1 from public.personal_notice_reads r where r.admin_id = me and r.notice_key = z.key)) order by z.at desc), '[]'::jsonb) into out_rows
  from (
    select 'money_late:' || i.id as key, 'money_late' as type, i.id::text as id, i.due_at as at,
        case i.kind when 'uncounted' then 'فلوس متأخرة: وردية ' || clinic_finance.hand_in_name(i.giver) || ' اتقفلت من غير عدّ ولسه ما اتعدّتش'
                    when 'blocked' then 'وردية قديمة لسه مفتوحة باسم ' || clinic_finance.hand_in_name(i.giver)
                    when 'platform' then 'نسبة منصات متأخرة: ' || coalesce(clinic_finance.hand_in_name(i.receiver), 'صاحب العهدة') || ' لسه ما أكّدش الاستلام من ' || clinic_finance.hand_in_name(i.giver)
                    else 'فلوس متأخرة: ' || clinic_finance.hand_in_name(i.giver) || ' سلّم، و' || clinic_finance.hand_in_name(i.receiver) || ' لسه ما أكّدش الاستلام' end as message
      from clinic_finance.hand_in_open_items() i where i.due_at <= now() and public.has_role('super_admin')
    union all
    select 'money_ask:' || r.id, 'money_ask', r.kind, r.at, clinic_finance.hand_in_name(r.asked_by) || ' بيفكّرك: ' ||
        case r.kind when 'uncounted' then 'عدّ فلوس ورديتك اللي اتقفلت من غير عدّ، من كارت «درجي»'
                    when 'blocked' then 'ورديتك القديمة لسه مفتوحة. سلّم فلوسها من كارت «درجي»'
                    when 'platform' then 'أكّد استلام نسبة المنصات من ' || clinic_finance.hand_in_name(i.giver)
                    else 'أكّد استلام الفلوس من ' || clinic_finance.hand_in_name(i.giver) end
      from (select distinct on (q.item_id) q.* from clinic_finance.hand_in_reminders q where q.target_admin = me order by q.item_id, q.at desc) r join clinic_finance.hand_in_open_items() i on i.id = r.item_id and i.kind = r.kind
    order by 4 desc limit 30) z;
  return out_rows;
end $$;
create function clinic_finance.money_inbox_merge(base jsonb) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_finance.money_notices_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
do $$ begin
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_money;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_finance.money_inbox_merge(clinic_finance.home_inbox_before_money())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily() from public, anon, authenticated;
  else
    alter function public.personal_home_inbox() rename to home_inbox_before_money;
    alter function public.home_inbox_before_money() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_finance.money_inbox_merge(clinic_finance.home_inbox_before_money())'$f$;
    revoke all on function public.personal_home_inbox() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  end if;
end $$;

revoke all on function clinic_finance.home_inbox_before_money() from public, anon, authenticated;
revoke all on function clinic_finance.hand_in_open_items() from public, anon, authenticated;
revoke all on function clinic_finance.money_notices_feed() from public, anon, authenticated;
revoke all on function clinic_finance.money_inbox_merge(jsonb) from public, anon, authenticated;
revoke all on function public.clinic_finance_money_holders(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_money_holders(text, jsonb) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
