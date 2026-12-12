-- «اطلب تسليم الوردية» (owner 2026-12-12 via main chat: «ورديات محتاجة متابعة، عايز اطلب منه يسلم تبقى زرار ادوس عليه يروح له طلب
-- تسليم الوردية»; sample approved: «نفّذ»). On «تشغيل اليوم» → «ورديات محتاجة متابعة», a manager (super admin / general manager /
-- financial manager) presses «اطلب تسليم الوردية» on a stale shift or a shift still open after the HR shift end; the employee gets it in
-- the 🔔 bell and as an orange card «مطلوب منك تسلّم ورديتك» on the reception / today screens with «سلّم الوردية» (the existing handover).
-- 1. clinic_reception.handover_asks: one row per press (shift, employee, who asked + name, register + expected cash at that moment, when,
--    when the employee first saw it). No grants: read and written only through the functions below.
-- 2. public.clinic_reception_handover_ask(p_admin): managers only, not to oneself; the employee must have an OPEN collection shift; the
--    same shift can be asked again only after 15 minutes («فكّره تاني»).
-- 3. public.clinic_reception_shift_watch(): the 20261123100000 list, each stale / after_end row now carries `ask` (the latest ask on that
--    still-open shift: asked_at, seen_at, by) so the card shows «طلب التسليم اتبعت HH:MM» / «شافه HH:MM · لسه مسلّمش».
-- 4. public.clinic_reception_shift_guard(): the employee's own state, now with `ask` (the latest ask on an own still-open shift).
-- 5. public.clinic_reception_handover_ask_open(p_id): own only; marks it seen and read in the bell; says whether the shift is still open.
-- 6. The bell: clinic_reception.handover_ask_inbox_merge() wraps the inbox chain like 20261210950000 (key «hoask:<id>», type 'ho_ask').
-- Nothing is closed, handed over or moved: the employee still does the handover with the existing «تسليم» window, and the asked
-- employee can keep working. Outer wrappers only (old bodies renamed into clinic_reception.*_before_handover_ask).
-- Rollback: supabase/rollbacks/20261212700000_shift_handover_ask.rollback.sql
-- Live dry-run (rolled back): tests/shift-handover-ask-live-rollback.sql
begin;

do $$ begin
  if to_regclass('clinic_reception.handover_asks') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_reception_shift_watch()') is null or to_regprocedure('public.clinic_reception_shift_guard()') is null then
    raise exception 'طبّق قفل وردية الخزينة أولًا (20261123100000)'; end if;
end $$;

create table clinic_reception.handover_asks (
  id uuid primary key default gen_random_uuid(),
  shift_id uuid not null references clinic_finance.shifts(id) on delete cascade,
  target_admin_id uuid not null references public.admins(id) on delete cascade,
  asked_by uuid references public.admins(id) on delete set null,
  asked_by_name text not null,
  register text,
  expected numeric,
  asked_at timestamptz not null default now(),
  seen_at timestamptz
);
create index handover_asks_target on clinic_reception.handover_asks (target_admin_id, asked_at desc);
create index handover_asks_shift on clinic_reception.handover_asks (shift_id, asked_at desc);
alter table clinic_reception.handover_asks enable row level security;
revoke all on clinic_reception.handover_asks from public, anon, authenticated;

-- the latest ask on this employee's still-open collection shift (null when none)
create function clinic_reception.handover_ask_current(p_admin uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', k.id, 'asked_at', k.asked_at, 'seen_at', k.seen_at, 'by', k.asked_by_name, 'register', k.register,
           'expected', k.expected)
    from clinic_reception.handover_asks k join clinic_finance.shifts sh on sh.id = k.shift_id
   where k.target_admin_id = p_admin and sh.cashier_id = p_admin and sh.status = 'open' and sh.ended_at is null
     and not coalesce(sh.is_main, false)
   order by k.asked_at desc limit 1
$$;
revoke all on function clinic_reception.handover_ask_current(uuid) from public, anon, authenticated;

-- the manager's button
create function public.clinic_reception_handover_ask(p_admin uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); my_name text; t_name text; s record; k clinic_reception.handover_asks;
begin
  if me is null or not (public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager')) then
    raise exception 'طلب تسليم الوردية للمدير العام والمدير المالي بس' using errcode = '42501';
  end if;
  if p_admin is null or p_admin = me then raise exception 'اختار موظف تاني تطلب منه التسليم' using errcode = 'P0001'; end if;
  select coalesce(nullif(trim(x.name), ''), 'الموظف') into t_name from public.admins x where x.id = p_admin and x.active;
  if not found then raise exception 'الحساب ده مش موجود أو موقوف' using errcode = 'P0001'; end if;
  select sh.id, clinic_finance.shift_cash(sh.id) as expected, r.name as register into s
    from clinic_finance.shifts sh left join clinic_finance.registers r on r.id = sh.register_id
   where sh.cashier_id = p_admin and sh.status = 'open' and sh.ended_at is null and not coalesce(sh.is_main, false)
   order by sh.opened_at desc limit 1;
  if not found then
    raise exception 'مفيش وردية مفتوحة باسم % دلوقتي — غالبًا اتسلّمت خلاص', t_name using errcode = 'P0001';
  end if;
  perform pg_advisory_xact_lock(hashtext('handover_ask:' || s.id::text));
  if exists (select 1 from clinic_reception.handover_asks a where a.shift_id = s.id and a.asked_at > now() - interval '15 minutes') then
    raise exception 'اتبعت طلب تسليم للوردية دي من أقل من 15 دقيقة — تقدر تفكّره تاني بعدها' using errcode = 'P0001';
  end if;
  select coalesce(nullif(trim(x.name), ''), 'المدير') into my_name from public.admins x where x.id = me;
  insert into clinic_reception.handover_asks(shift_id, target_admin_id, asked_by, asked_by_name, register, expected)
  values (s.id, p_admin, me, coalesce(my_name, 'المدير'), s.register, s.expected) returning * into k;
  return jsonb_build_object('id', k.id, 'asked_at', k.asked_at, 'name', t_name, 'register', k.register, 'expected', k.expected);
end $$;
revoke all on function public.clinic_reception_handover_ask(uuid) from public, anon;
grant execute on function public.clinic_reception_handover_ask(uuid) to authenticated;

-- the manager list: each stale / after_end row carries its latest ask
do $$ begin
  alter function public.clinic_reception_shift_watch() rename to shift_watch_before_handover_ask;
  alter function public.shift_watch_before_handover_ask() set schema clinic_reception;
end $$;
revoke all on function clinic_reception.shift_watch_before_handover_ask() from public, anon, authenticated;
create function public.clinic_reception_shift_watch() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare w jsonb := clinic_reception.shift_watch_before_handover_ask(); items jsonb;
begin
  if w is null or not coalesce((w->>'visible')::boolean, false) or jsonb_typeof(w->'items') is distinct from 'array' then return w; end if;
  select coalesce(jsonb_agg(case when x.value->>'kind' in ('stale', 'after_end') and coalesce(x.value->>'admin_id', '') <> ''
                                 then x.value || jsonb_build_object('ask', clinic_reception.handover_ask_current((x.value->>'admin_id')::uuid))
                                 else x.value end order by x.n), '[]'::jsonb)
    into items from jsonb_array_elements(w->'items') with ordinality as x(value, n);
  return w || jsonb_build_object('items', items);
end $$;
revoke all on function public.clinic_reception_shift_watch() from public, anon;
grant execute on function public.clinic_reception_shift_watch() to authenticated;

-- the employee's own state: + the open ask
do $$ begin
  alter function public.clinic_reception_shift_guard() rename to shift_guard_before_handover_ask;
  alter function public.shift_guard_before_handover_ask() set schema clinic_reception;
end $$;
revoke all on function clinic_reception.shift_guard_before_handover_ask() from public, anon, authenticated;
create function public.clinic_reception_shift_guard() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare g jsonb := clinic_reception.shift_guard_before_handover_ask(); me uuid := public.my_admin_id(); k jsonb;
begin
  if me is null then return g; end if;
  k := clinic_reception.handover_ask_current(me);
  if k is null then return g; end if;
  return coalesce(g, '{}'::jsonb) || jsonb_build_object('ask', k);
end $$;
revoke all on function public.clinic_reception_shift_guard() from public, anon;
grant execute on function public.clinic_reception_shift_guard() to authenticated;

-- the employee opens the ask (card shown or bell notice pressed): own only, marks it seen and read
create function public.clinic_reception_handover_ask_open(p_id uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); k clinic_reception.handover_asks; still_open boolean;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  update clinic_reception.handover_asks set seen_at = coalesce(seen_at, now()) where id = p_id and target_admin_id = me returning * into k;
  if not found then raise exception 'الطلب ده مش ليك أو مش موجود' using errcode = '42501'; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'insert into public.personal_notice_reads(admin_id, notice_key) values ($1, $2) on conflict do nothing' using me, 'hoask:' || k.id;
  end if;
  select exists (select 1 from clinic_finance.shifts sh where sh.id = k.shift_id and sh.status = 'open' and sh.ended_at is null) into still_open;
  return jsonb_build_object('id', k.id, 'open', still_open, 'by', k.asked_by_name, 'asked_at', k.asked_at, 'seen_at', k.seen_at,
    'register', k.register, 'expected', k.expected);
end $$;
revoke all on function public.clinic_reception_handover_ask_open(uuid) from public, anon;
grant execute on function public.clinic_reception_handover_ask_open(uuid) to authenticated;

-- the bell
create function clinic_reception.handover_ask_feed() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); out_rows jsonb; rd text[] := '{}';
begin
  if me is null then return '[]'::jsonb; end if;
  if to_regclass('public.personal_notice_reads') is not null then
    execute 'select coalesce(array_agg(notice_key), ''{}'') from public.personal_notice_reads where admin_id = $1 and notice_key like ''hoask:%''' into rd using me;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('key', 'hoask:' || k.id, 'type', 'ho_ask', 'id', k.id::text, 'at', k.asked_at,
           'native_read', false,
           'message', 'طلب تسليم الوردية من ' || k.asked_by_name || ': ' || coalesce(nullif(k.register, ''), 'الخزينة') || '، المتوقع '
             || case when coalesce(k.expected, 0) = trunc(coalesce(k.expected, 0)) then to_char(coalesce(k.expected, 0), 'FM999,999,999,990')
                     else to_char(k.expected, 'FM999,999,999,990.00') end || ' ج',
           'read', k.seen_at is not null or ('hoask:' || k.id) = any(rd)) order by k.asked_at desc), '[]'::jsonb)
    into out_rows
    from (select * from clinic_reception.handover_asks where target_admin_id = me and asked_at > now() - interval '14 days'
           order by asked_at desc limit 30) k;
  return out_rows;
end $$;
create function clinic_reception.handover_ask_inbox_merge(base jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare extra jsonb; all_rows jsonb; unread integer;
begin
  begin extra := clinic_reception.handover_ask_feed(); exception when others then return base; end;
  if base is null or jsonb_typeof(base->'notices') <> 'array' or extra is null or jsonb_array_length(extra) = 0 then return base; end if;
  with all_notices as (select value n from jsonb_array_elements(base->'notices') union all select value from jsonb_array_elements(extra)),
  latest as (select n from all_notices order by (n->>'at')::timestamptz desc limit 80)
  select coalesce(jsonb_agg(n order by (n->>'at')::timestamptz desc), '[]'), count(*) filter (where not coalesce((n->>'read')::boolean, false)) into all_rows, unread from latest;
  return base || jsonb_build_object('notices', all_rows, 'unread', unread,
    'limited', coalesce((base->>'limited')::boolean, false) or jsonb_array_length(base->'notices') + jsonb_array_length(extra) > 80);
end $$;
revoke all on function clinic_reception.handover_ask_feed(), clinic_reception.handover_ask_inbox_merge(jsonb) from public, anon, authenticated;
do $$ begin
  if to_regclass('public.personal_notice_reads') is null then raise notice 'personal home inbox not installed: no handover asks in the bell'; return; end if;
  if to_regprocedure('clinic_finance.home_inbox_before_unread_daily()') is not null then
    alter function clinic_finance.home_inbox_before_unread_daily() rename to home_inbox_before_handover_ask;
    execute $f$create function clinic_finance.home_inbox_before_unread_daily() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_reception.handover_ask_inbox_merge(clinic_finance.home_inbox_before_handover_ask())'$f$;
    revoke all on function clinic_finance.home_inbox_before_unread_daily(), clinic_finance.home_inbox_before_handover_ask() from public, anon, authenticated;
  elsif to_regprocedure('public.personal_home_inbox()') is not null then
    alter function public.personal_home_inbox() rename to home_inbox_before_handover_ask;
    alter function public.home_inbox_before_handover_ask() set schema clinic_finance;
    execute $f$create function public.personal_home_inbox() returns jsonb language sql stable security definer set search_path = pg_catalog, public as
      'select clinic_reception.handover_ask_inbox_merge(clinic_finance.home_inbox_before_handover_ask())'$f$;
    revoke all on function public.personal_home_inbox(), clinic_finance.home_inbox_before_handover_ask() from public, anon, authenticated;
    grant execute on function public.personal_home_inbox() to authenticated;
  else raise notice 'personal home inbox not installed: no handover asks in the bell'; end if;
end $$;

commit;
