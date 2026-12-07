-- Live dry-run of 20261207300000_platform_custody_own_register — the migration body verbatim (no begin/commit), checks with the
-- real roles (FM, accountant Mariam, Shorouk), then ROLLBACK: nothing stays.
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


-- ===== checks (real roles, real data; everything below is rolled back) =====
create temp table po_result(step text, ok boolean, detail text) on commit drop;
do $$
declare fm uuid; fm_u uuid; h2 uuid; h2_u uuid; h2_n text; sho uuid := '7dafdfc2-0f6a-4f67-bc52-848f4e75ac09'; sho_u uuid; mar_u uuid;
  other_reg uuid; main_reg uuid; main_acct text; x jsonb; y jsonb; reg uuid; rr record; sh uuid;
begin
  select id, user_id into fm, fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at, id limit 1;
  select user_id into sho_u from public.admins where id = sho and active;
  select user_id into mar_u from public.admins where id = '55b4f324-bb44-4890-9a4c-e5b4fcb1f750' and active;
  if fm_u is null or sho_u is null or mar_u is null then raise exception 'FM / Shorouk / Mariam account missing'; end if;
  -- the next person in charge: a management / finance login with no shift that is not reviewed (so it can open one here)
  select xr_a.id, xr_a.user_id, xr_a.name into h2, h2_u, h2_n from public.admins xr_a
   where xr_a.active and xr_a.user_id is not null and xr_a.id <> sho and xr_a.role in ('general_manager', 'financial_manager', 'accountant', 'super_admin')
     and not exists (select 1 from clinic_finance.shifts s where s.cashier_id = xr_a.id and s.status <> 'reviewed')
   order by xr_a.created_at, xr_a.id limit 1;
  if h2 is null then raise exception 'no second finance / management login without an open shift'; end if;
  -- another employee's collection register (Manar's when it exists)
  select g.id into other_reg from clinic_finance.registers g where g.treasury_kind = 'collection' and g.assigned_to is distinct from sho
   order by (g.name like '%منار%') desc, g.created_at limit 1;
  select g.id, g.account_code into main_reg, main_acct from clinic_finance.registers g where g.treasury_kind = 'main' order by g.created_at limit 1;
  if other_reg is null or main_reg is null then raise exception 'need the main register and an employee collection register'; end if;
  insert into po_result values ('00 fixture', true, 'other ' || (select name from clinic_finance.registers where id = other_reg));

  -- 01 accountant refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin perform public.clinic_finance_platform_custody('settings', jsonb_build_object('holder_id', sho, 'start_date', current_date), null);
    insert into po_result values ('01 accountant cannot set it up', false, 'NOT refused');
  exception when others then insert into po_result values ('01 accountant cannot set it up', sqlerrm like '%للمدير المالي أو السوبر أدمن%', sqlerrm); end;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  -- 02 a register sent from outside (Manar's) is refused
  begin perform public.clinic_finance_platform_custody('settings', jsonb_build_object('register_id', other_reg, 'holder_id', sho, 'start_date', current_date), null);
    insert into po_result values ('02 FM: an employee register sent in is refused', false, 'NOT refused');
  exception when others then insert into po_result values ('02 FM: an employee register sent in is refused', sqlerrm like '%مينفعش تختار خزنة%', sqlerrm); end;
  -- 03 / 04 the database guard: direct link to an employee register / the main treasury refused
  begin insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active, updated_by)
          values (other_reg, (select assigned_to from clinic_finance.registers where id = other_reg), current_date, true, fm);
    insert into po_result values ('03 guard: link to Manar''s register refused', false, 'NOT refused');
  exception when others then insert into po_result values ('03 guard: link to Manar''s register refused', sqlerrm like '%مينفعش تتربط بخزنة موظف%', sqlerrm); end;
  begin insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active, updated_by) values (main_reg, sho, current_date, true, fm);
    insert into po_result values ('04 guard: link to the main treasury refused', false, 'NOT refused');
  exception when others then insert into po_result values ('04 guard: link to the main treasury refused', sqlerrm like '%الخزينة الرئيسية%', sqlerrm); end;

  -- 05 first setup: the system creates ONE register «عهدة المنصات» (no person's name), Shorouk in charge
  begin
    x := public.clinic_finance_platform_custody('settings', jsonb_build_object('holder_id', sho, 'start_date', current_date), null);
    reg := (x->>'register_id')::uuid;
    select g.name, g.treasury_kind, g.operation_mode, g.assigned_to, g.parent_register_id, g.account_code, c.parent_code, c.active, c.is_postable, a.kind
      into rr from clinic_finance.registers g join clinic_finance.account_config c on c.code = g.account_code join clinic_finance.accounts a on a.code = g.account_code where g.id = reg;
    insert into po_result values ('05 first setup creates «عهدة المنصات» with Shorouk in charge',
      reg is not null and reg <> other_reg and rr.name = 'عهدة المنصات' and rr.treasury_kind = 'collection' and rr.operation_mode = 'receive'
      and rr.assigned_to = sho and rr.parent_register_id = main_reg and rr.kind = 'asset' and rr.active and rr.is_postable
      and rr.parent_code = (select parent_code from clinic_finance.account_config where code = main_acct)
      and exists (select 1 from clinic_finance.cash_accounts k where k.code = rr.account_code)
      and (select count(*) from clinic_finance.platform_custody_registers) = 1
      and (select count(*) from clinic_finance.platform_custody where active) = 1 and (select register_id from clinic_finance.platform_custody where active) = reg,
      x::text || ' / ' || row_to_json(rr)::text);
  exception when others then insert into po_result values ('05 first setup', false, sqlerrm); end;
  -- 06 status: configured on it, no register list
  begin x := public.clinic_finance_platform_custody('status', '{}'::jsonb, null);
    insert into po_result values ('06 status: «عهدة المنصات», no picker list', (x->>'configured')::boolean and (x->'custody'->>'register_id')::uuid = reg
      and x->'custody'->>'register' = 'عهدة المنصات' and not (x ? 'registers'), (x->'custody')::text);
  exception when others then insert into po_result values ('06 status', false, sqlerrm); end;
  -- 07 the person in charge cannot be changed from the treasury settings
  begin update clinic_finance.registers set assigned_to = fm where id = reg;
    insert into po_result values ('07 treasury settings cannot change who runs it', false, 'NOT refused');
  exception when others then insert into po_result values ('07 treasury settings cannot change who runs it', sqlerrm like '%بيتغيّر من شاشة «عهدة المنصات»%', sqlerrm); end;
  -- 08 another person cannot open a shift on it
  begin sh := (public.clinic_finance_open_shift(reg, gen_random_uuid()))::uuid;
    insert into po_result values ('08 FM (not in charge) cannot open a shift', false, 'NOT refused');
  exception when others then insert into po_result values ('08 FM (not in charge) cannot open a shift', sqlerrm like '%مخصصة لموظف آخر%', sqlerrm); end;
  -- 09 change who is in charge → the SAME register, no new one
  begin
    y := public.clinic_finance_platform_custody('settings', jsonb_build_object('holder_id', h2, 'start_date', current_date), null);
    insert into po_result values ('09 change the person in charge on the same register', (y->>'register_id')::uuid = reg and (y->>'holder_id')::uuid = h2
      and (select assigned_to from clinic_finance.registers where id = reg) = h2 and (select count(*) from clinic_finance.platform_custody_registers) = 1
      and (select count(*) from clinic_finance.registers where name = 'عهدة المنصات') = 1, y::text);
  exception when others then insert into po_result values ('09 change the person in charge', false, sqlerrm); end;
  -- 10 now Shorouk (no longer in charge) cannot open a shift; the new person in charge can
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sho_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sho_u::text, true);
  begin sh := (public.clinic_finance_open_shift(reg, gen_random_uuid()))::uuid;
    insert into po_result values ('10 former holder cannot open a shift', false, 'NOT refused');
  exception when others then insert into po_result values ('10 former holder cannot open a shift', sqlerrm like '%مخصصة لموظف آخر%', sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', h2_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', h2_u::text, true);
  begin sh := (public.clinic_finance_open_shift(reg, gen_random_uuid()))::uuid;
    insert into po_result values ('11 current person in charge opens the shift', sh is not null, sh::text);
  exception when others then insert into po_result values ('11 current person in charge opens the shift', false, sqlerrm); sh := null; end;
  -- 12 changing who is in charge while that shift is open → «اقفل وردية <name> الأول» (the FM sets it up)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin perform public.clinic_finance_platform_custody('settings', jsonb_build_object('holder_id', sho, 'start_date', current_date), null);
    insert into po_result values ('12 change refused while the current shift is open', false, 'NOT refused');
  exception when others then insert into po_result values ('12 change refused while the current shift is open', sh is not null and sqlerrm like '%اقفل وردية ' || h2_n || '%', sqlerrm); end;
  insert into po_result values ('13 nothing removed: previous RPC saved', to_regprocedure('clinic_finance.platform_custody_before_own_register(text,jsonb,uuid)') is not null, 'ok');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from po_result order by step;
do $$ begin if exists (select 1 from po_result where not ok) then raise exception 'platform custody own register live check failed'; end if; end $$;
rollback;
