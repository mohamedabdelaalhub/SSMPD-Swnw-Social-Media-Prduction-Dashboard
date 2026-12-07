-- «عهدة المنصات» is its OWN register (owner 2026-12-07: «ازاي عهدة شروق هتبقى في خزنة مريم؟», then «الخزنة اسمها عهدة المنصات بس …
-- المسؤول عنها بيتحدد من الإعداد وبيتغيّر في أي وقت»).
-- The setup no longer picks an existing collection register. It takes the person in charge + the start day only. The system creates ONE
-- fixed register «عهدة المنصات» (collection / receive-only, its own asset account under the same parent as the main treasury's account)
-- the first time, and from then on only changes who is in charge of it (assigned_to + holder on the SAME register, never a new one).
-- Database guards (not just the screen):
--   • clinic_finance.platform_custody can only point to that system register (platform_custody_registers), never the main treasury or an
--     employee's register, and its holder must be the register's person in charge;
--   • the RPC refuses any register_id sent from outside;
--   • the register's person in charge / kind cannot be changed from the treasury settings, only from «عهدة المنصات» → «الإعداد»;
--   • only the current person in charge can open a shift on it (the existing shift guard: cashier = assigned_to); old shifts stay as they are;
--   • changing the person in charge is refused while any shift on it is not closed and reviewed («اقفل وردية <الاسم> الأول»), or while
--     the custody still holds / waits for money («عهدة المنصات مع <الاسم> لسه فيها فلوس») — the cash is counted and handed over first.
-- Everything else in public.clinic_finance_platform_custody is the previous function, unchanged (saved as
-- clinic_finance.platform_custody_before_own_register); 'status' no longer returns the register list (the picker is gone).
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.clinic_finance_platform_custody(text,jsonb,uuid)') is null or to_regclass('clinic_finance.platform_custody') is null then
    raise exception '20261207100000 (عهدة المنصات) مش متطبّق'; end if;
  if to_regprocedure('clinic_finance.platform_custody_before_own_register(text,jsonb,uuid)') is not null then raise exception '20261207300000 متطبّق قبل كده'; end if;
end $$;

-- the ONE register the system created for the custody
create table clinic_finance.platform_custody_registers(
  register_id uuid primary key references clinic_finance.registers(id),
  created_by uuid not null,
  created_at timestamptz not null default now());
create unique index platform_custody_registers_one on clinic_finance.platform_custody_registers((true));
alter table clinic_finance.platform_custody_registers enable row level security;
revoke all on clinic_finance.platform_custody_registers from public, anon, authenticated;

-- guard: the custody points only to the system register, run by its current person in charge
create function clinic_finance.platform_custody_register_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare r clinic_finance.registers%rowtype;
begin
  if not new.active then return new; end if;
  select * into r from clinic_finance.registers where id = new.register_id;
  if not found then raise exception 'الخزنة مش موجودة'; end if;
  if r.treasury_kind = 'main' then raise exception 'عهدة المنصات ماتتربطش بالخزينة الرئيسية'; end if;
  if not exists (select 1 from clinic_finance.platform_custody_registers d where d.register_id = new.register_id) then
    raise exception 'عهدة المنصات لازم تبقى خزنة «عهدة المنصات» المنفصلة — مينفعش تتربط بخزنة موظف'; end if;
  if r.treasury_kind <> 'collection' or r.assigned_to is distinct from new.holder_id then raise exception 'المسؤول عن العهدة لازم يبقى المسؤول عن خزنة «عهدة المنصات»'; end if;
  return new;
end $$;
revoke all on function clinic_finance.platform_custody_register_guard() from public, anon, authenticated;
create trigger platform_custody_register_guard before insert or update on clinic_finance.platform_custody
  for each row execute function clinic_finance.platform_custody_register_guard();

-- guard: the person in charge of the custody register changes only through «عهدة المنصات» → «الإعداد»
create function clinic_finance.platform_custody_register_lock() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if (new.assigned_to, new.treasury_kind, new.parent_register_id) is distinct from (old.assigned_to, old.treasury_kind, old.parent_register_id)
     and exists (select 1 from clinic_finance.platform_custody_registers d where d.register_id = old.id)
     and coalesce(current_setting('ssmpd.platform_custody_setup', true), '') <> 'on' then
    raise exception 'دي خزنة «عهدة المنصات» — المسؤول عنها بيتغيّر من شاشة «عهدة المنصات» → «الإعداد» بس'; end if;
  return new;
end $$;
revoke all on function clinic_finance.platform_custody_register_lock() from public, anon, authenticated;
create trigger zz_platform_custody_register_lock before update on clinic_finance.registers
  for each row execute function clinic_finance.platform_custody_register_lock();

-- the ONE custody register: created the first time, afterwards only its person in charge changes (same register)
create function clinic_finance.platform_custody_ensure_register(p_holder uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); reg uuid; g clinic_finance.registers%rowtype; mainr clinic_finance.registers%rowtype; parent text; v_code text; n int; who text; busy numeric;
begin
  if not exists (select 1 from public.admins a where a.id = p_holder and a.active) then raise exception 'اختار المسؤول عن العهدة'; end if;
  select d.register_id into reg from clinic_finance.platform_custody_registers d;
  if reg is not null then
    select * into g from clinic_finance.registers where id = reg for update;
    if g.assigned_to is distinct from p_holder then
      select a.name into who from clinic_finance.shifts s join public.admins a on a.id = s.cashier_id
       where s.register_id = reg and s.status <> 'reviewed' order by s.opened_at desc limit 1;
      if found then raise exception 'اقفل وردية % على «عهدة المنصات» الأول (تتقفل وتتراجع) — بعدها غيّر المسؤول', who; end if;
      select coalesce(sum(h.held + h.in_transit + h.pending_pay + h.returning_), 0) into busy from clinic_finance.platform_custody_held() h;
      if busy <> 0 then
        raise exception 'عهدة المنصات مع % لسه فيها فلوس أو حاجة مستنية (%) — تتسلّم أو تتسدّد الأول، بعدها غيّر المسؤول',
          (select a.name from public.admins a where a.id = g.assigned_to), busy; end if;
      perform set_config('ssmpd.platform_custody_setup', 'on', true);
      update clinic_finance.registers set assigned_to = p_holder where id = reg;
      perform set_config('ssmpd.platform_custody_setup', '', true);
      insert into clinic_finance.audit(actor, action, entity_id, detail)
        values (me, 'platform_custody_holder_changed', reg, jsonb_build_object('from', g.assigned_to, 'to', p_holder));
    end if;
    return reg;
  end if;
  select * into mainr from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
  if not found then raise exception 'مفيش خزينة رئيسية'; end if;
  select c.parent_code into parent from clinic_finance.account_config c where c.code = mainr.account_code;
  if parent is null then raise exception 'حساب الخزينة الرئيسية مش تحت حساب تجميع — راجع شجرة الحسابات'; end if;
  for n in 1 .. 99 loop
    v_code := parent || lpad(n::text, 2, '0');
    exit when not exists (select 1 from clinic_finance.accounts a where a.code = v_code);
    v_code := null;
  end loop;
  if v_code is null then raise exception 'مفيش كود حساب فاضي تحت %', parent; end if;
  insert into clinic_finance.accounts(code, name, kind) values (v_code, 'عهدة المنصات', 'asset');
  insert into clinic_finance.account_config(code, parent_code, is_system) values (v_code, parent, false);
  insert into clinic_finance.registers(name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id)
    values ('عهدة المنصات', 0, me, 'collection', v_code, p_holder, mainr.id) returning id into reg;
  insert into clinic_finance.platform_custody_registers(register_id, created_by) values (reg, me);
  insert into clinic_finance.audit(actor, action, entity_id, detail)
    values (me, 'platform_custody_register_created', reg, jsonb_build_object('account', v_code, 'holder', p_holder));
  return reg;
end $$;
revoke all on function clinic_finance.platform_custody_ensure_register(uuid) from public, anon, authenticated;

-- the RPC: 'settings' is new (holder + start day, no register); every other action is the previous function
alter function public.clinic_finance_platform_custody(text, jsonb, uuid) rename to platform_custody_before_own_register;
alter function public.platform_custody_before_own_register(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.platform_custody_before_own_register(text, jsonb, uuid) from public, anon, authenticated;

create function public.clinic_finance_platform_custody(p_action text, p jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); v jsonb; hid uuid; reg uuid; c clinic_finance.platform_custody%rowtype;
begin
  if p_action is distinct from 'settings' then
    v := clinic_finance.platform_custody_before_own_register(p_action, p, p_token);
    if p_action = 'status' and jsonb_typeof(v) = 'object' then v := v - 'registers'; end if;
    return v;
  end if;
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('financial_manager') or public.has_role('super_admin')) then raise exception 'الإعداد للمدير المالي أو السوبر أدمن' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if nullif(p->>'register_id', '') is not null then raise exception 'خزنة «عهدة المنصات» بتتعمل لوحدها — مينفعش تختار خزنة'; end if;
  hid := nullif(p->>'holder_id', '')::uuid;
  if hid is null or not exists (select 1 from public.admins a where a.id = hid and a.active) then raise exception 'اختار المسؤول عن العهدة'; end if;
  perform 1 from clinic_finance.platform_custody where active for update;
  reg := clinic_finance.platform_custody_ensure_register(hid);
  update clinic_finance.platform_custody set active = false, updated_by = me, updated_at = now() where active and register_id <> reg;
  insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active, updated_by)
    values (reg, hid, coalesce(nullif(p->>'start_date', '')::date, clinic_reception.cairo_day(now())), true, me)
    on conflict (register_id) do update set holder_id = excluded.holder_id, start_date = excluded.start_date, active = true, updated_by = me, updated_at = now()
    returning * into c;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'platform_custody_settings', reg, to_jsonb(c));
  return to_jsonb(c) || jsonb_build_object('register', (select name from clinic_finance.registers where id = reg));
end $$;
revoke all on function public.clinic_finance_platform_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_platform_custody(text, jsonb, uuid) to authenticated;

commit;
