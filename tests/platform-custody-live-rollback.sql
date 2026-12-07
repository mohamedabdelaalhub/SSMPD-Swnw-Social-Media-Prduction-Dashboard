-- Live dry-run for 20261207100000_platform_custody.sql («عهدة المنصات — شروق شلتوت») — self-contained: the migration body verbatim (without
-- begin/commit), then the whole cycle with REAL people (the financial manager, Shorouk, Mariam, the main custodian) on a REAL cash payment of a
-- platform visit, then ROLLBACK. Inside the transaction only: the owner's empty collection register becomes the custody (Shorouk), another empty
-- collection register is opened by the FM as a test drawer with test cash, the payment's reception shift points to it, an approved «مراجعة
-- الفترة» balance is added for the payment test. Nothing stays.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261207100000 body (verbatim, without begin/commit) =====
-- «عهدة المنصات — شروق شلتوت» (owner 2026-12-07 via main chat 7: approved the mockup docs/ui-references/mockups/platform-custody.html and
-- answered «نفذ كل ده»: 1 cash only, the rest paid from the main treasury / bank at settlement; 2 Shorouk presses «استلمت»; 3 once a day;
-- 4 the excess returns to the main treasury at month end; Shorouk is general manager → her payment is approved by the FM or the owner).
--   * a «platform custody» register (clinic_finance.platform_custody: register, holder, start date) — set up by the FM / super admin on an
--     existing receive-only collection register; the holder keeps an open shift on it (like «الخزينة الوسيطة»).
--   * the share: per reception drawer, the platform cut (clinic_reception.platform_cut — the same 25 % of the executed «كشف» after discount,
--     «فيزيتا شامل» 0) of the CASH that drawer collected on platform visits (month = Cairo day of the VISIT), from the start date on.
--     Card / InstaPay / wallet collections give nothing from the drawer (owner 1).
--   * once a day per drawer (owner 3): when the drawer ends its day — «إنهاء الوردية» (to the main treasury), «سلّم آخر الوردية» (to a colleague)
--     or «قفل الوردية» — the system first takes what is due for that drawer (cumulative: computed share − already handed, per platform and
--     month; never more than the cash in the drawer) out of the drawer into transit (Dr 1119 / Cr drawer cash, source platform_share_out), so
--     the employee's expected cash already excludes it; a drawer that closes twice a day only hands the new part. A visit whose source is
--     corrected after its share was handed is fixed by the same comparison on the next handover (or shows as excess at the custody).
--   * Shorouk (or the FM / super admin in her place) presses «استلمت»: Dr her custody cash / Cr 1119 (source platform_share_in) on her open
--     custody shift; the amounts stay split per platform.
--   * payment (owner 1, 4): «حسابات آخر الشهر» ← «طلب سداد» from her custody shift (method cash: كاش لمندوب or تحويل بنكي from the custody,
--     reference required) — capped by the platform's approved «مراجعة الفترة» balance (existing check) AND what she holds for that platform;
--     approved ONLY by the financial manager or a super admin who did not file it (clinic_finance.platform_custody_pay_ok); never by her.
--   * excess (audit deduction / source correction): «رجّع الزيادة للرئيسية» → the existing transfer to the main treasury (the custodian
--     confirms); the held balance per platform drops when it is confirmed.
-- Patches (exact anchors, saved for rollback): clinic_finance.post / clinic_finance.cash_line_guard (one narrow exemption for these two
-- sources), public.clinic_finance_month_end (the holder may file a platform request from her custody shift). Wraps (saved, nothing removed):
-- public.clinic_finance_treasury_command, public.clinic_finance_peer_handover, public.clinic_finance_close_shift.
-- Rollback: supabase/rollbacks/20261207100000_platform_custody.rollback.sql — Live dry-run: tests/platform-custody-live-rollback.sql

do $$ begin
  if to_regprocedure('clinic_reception.platform_cut(uuid,numeric)') is null or to_regprocedure('clinic_finance.platform_balances()') is null
     or to_regprocedure('public.clinic_finance_month_end(text,jsonb)') is null or to_regprocedure('public.clinic_finance_treasury_command(text,jsonb,uuid)') is null
     or to_regprocedure('public.clinic_finance_peer_handover(text,jsonb,uuid)') is null or to_regprocedure('public.clinic_finance_close_shift(uuid,jsonb,text)') is null
     or to_regprocedure('clinic_finance.cash_limit(uuid)') is null or to_regprocedure('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)') is null then
    raise exception 'مكونات الخزينة / حسابات آخر الشهر غير موجودة'; end if;
  if to_regclass('clinic_finance.platform_custody') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.platform_custody_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_finance.platform_custody_saved_defs enable row level security;
revoke all on clinic_finance.platform_custody_saved_defs from public, anon, authenticated;
insert into clinic_finance.platform_custody_saved_defs(name, def) values
  ('post', pg_get_functiondef('clinic_finance.post(text,uuid,text,uuid,text,text,numeric)'::regprocedure)),
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('clinic_finance_month_end', pg_get_functiondef('public.clinic_finance_month_end(text,jsonb)'::regprocedure));

-- ------------------------------------------------------------------------------------------------------------------ tables
create table clinic_finance.platform_custody (
  register_id uuid primary key references clinic_finance.registers(id),
  holder_id uuid not null references public.admins(id),
  start_date date not null,
  active boolean not null default true,
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
create unique index platform_custody_one_active on clinic_finance.platform_custody((true)) where active;

create table clinic_finance.platform_handovers (
  id uuid primary key default gen_random_uuid(),
  register_id uuid not null references clinic_finance.registers(id),
  from_shift uuid not null references clinic_finance.shifts(id),
  total numeric(14,2) not null check (total > 0),
  status text not null default 'in_transit' check (status in ('in_transit', 'received')),
  out_entry uuid, in_entry uuid, to_shift uuid references clinic_finance.shifts(id),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  received_by uuid references public.admins(id), received_at timestamptz);
create index platform_handovers_reg on clinic_finance.platform_handovers(register_id, created_at desc);
create table clinic_finance.platform_handover_lines (
  handover_id uuid not null references clinic_finance.platform_handovers(id),
  platform text not null check (platform in ('vezeeta', 'clinidu', 'akshef', 'kafaret')),
  month date not null check (month = date_trunc('month', month)::date),
  amount numeric(14,2) not null check (amount > 0),
  primary key (handover_id, platform, month));
create table clinic_finance.platform_custody_returns (
  id uuid primary key default gen_random_uuid(),
  transfer_id uuid not null references clinic_finance.treasury_transfers(id),
  platform text not null check (platform in ('vezeeta', 'clinidu', 'akshef', 'kafaret')),
  amount numeric(14,2) not null check (amount > 0),
  note text, created_by uuid not null references public.admins(id), created_at timestamptz not null default now());
alter table clinic_finance.platform_custody enable row level security;
alter table clinic_finance.platform_handovers enable row level security;
alter table clinic_finance.platform_handover_lines enable row level security;
alter table clinic_finance.platform_custody_returns enable row level security;
revoke all on clinic_finance.platform_custody, clinic_finance.platform_handovers, clinic_finance.platform_handover_lines, clinic_finance.platform_custody_returns
  from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------------ helpers
create function clinic_finance.platform_custody_register() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select register_id from clinic_finance.platform_custody where active limit 1
$$;
create function clinic_finance.platform_custody_open_shift(p_shift uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_shift is not null and exists (select 1 from clinic_finance.shifts s join clinic_finance.platform_custody c on c.register_id = s.register_id and c.active
                                           where s.id = p_shift and s.status = 'open' and s.ended_at is null and not s.is_main)
$$;
create function clinic_finance.platform_custody_own_shift(p_shift uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.platform_custody_open_shift(p_shift) and exists (select 1 from clinic_finance.shifts s where s.id = p_shift and s.cashier_id = public.my_admin_id())
$$;
-- the custody's open shift (the holder's, else any open one on the register)
create function clinic_finance.platform_custody_shift() returns uuid language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id from clinic_finance.shifts s join clinic_finance.platform_custody c on c.register_id = s.register_id and c.active
   where s.status = 'open' and s.ended_at is null and not s.is_main order by (s.cashier_id = c.holder_id) desc, s.opened_at desc limit 1
$$;
-- the payment approver: financial manager or super admin (the holder is general manager — never her own request)
create function clinic_finance.platform_custody_approver() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('financial_manager') or public.has_role('super_admin'))
$$;

-- every cash allocation a reception drawer collected on a platform visit, with its share of the platform cut (cash only)
create function clinic_finance.platform_share_rows(p_register uuid, p_from date)
returns table(payment_id uuid, invoice_id uuid, appointment_id uuid, platform text, month date, alloc numeric, share numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select pp.id, i.id, a.id, a.source, date_trunc('month', clinic_reception.cairo_day(a.starts_at))::date, al.amount,
         round(clinic_reception.platform_cut(o.id, coalesce(o.net_revenue, round(o.price * o.quantity * (1 - o.discount / 100), 2)))
               * least(al.amount / nullif(i.amount - coalesce(i.payer_amount, 0), 0), 1), 2)
    from clinic_reception.payments pp
    join clinic_reception.shifts rs on rs.id = pp.shift_id
    join clinic_finance.shifts fs on fs.id = rs.finance_shift_id and fs.register_id = p_register
    join clinic_reception.allocations al on al.payment_id = pp.id
    join clinic_reception.invoices i on i.id = al.invoice_id and i.kind = 'service'
    join clinic_reception.orders o on o.id = i.order_id and o.status = 'completed'
    join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.appointments a on a.id = v.appointment_id
   where pp.method = 'cash' and a.source in ('vezeeta', 'clinidu', 'akshef', 'kafaret')
     and clinic_reception.cairo_day(a.starts_at) >= p_from and clinic_reception.cairo_day(pp.created_at) >= p_from
$$;
-- per platform and month for one drawer: computed share − already handed (never below 0)
create function clinic_finance.platform_share_due(p_register uuid)
returns table(platform text, month date, share numeric, handed numeric, due numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with c as (select start_date from clinic_finance.platform_custody where active limit 1),
  s as (select r.platform, r.month, sum(r.share) share from c, clinic_finance.platform_share_rows(p_register, c.start_date) r where r.share > 0 group by 1, 2),
  h as (select l.platform, l.month, sum(l.amount) handed from clinic_finance.platform_handovers x join clinic_finance.platform_handover_lines l on l.handover_id = x.id
         where x.register_id = p_register group by 1, 2)
  select coalesce(s.platform, h.platform), coalesce(s.month, h.month), coalesce(s.share, 0), coalesce(h.handed, 0), greatest(coalesce(s.share, 0) - coalesce(h.handed, 0), 0)
    from s full join h on h.platform = s.platform and h.month = s.month
$$;
-- what the custody holds per platform
create function clinic_finance.platform_custody_held()
returns table(platform text, received numeric, in_transit numeric, paid numeric, pending_pay numeric, returned numeric, returning_ numeric, held numeric, free numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  with reg as (select clinic_finance.platform_custody_register() r),
  p as (select unnest(array['vezeeta', 'clinidu', 'akshef', 'kafaret']) platform),
  rc as (select l.platform, sum(l.amount) filter (where x.status = 'received') received, sum(l.amount) filter (where x.status = 'in_transit') transit
           from clinic_finance.platform_handovers x join clinic_finance.platform_handover_lines l on l.handover_id = x.id group by 1),
  st as (select z.party platform, sum(z.amount) filter (where z.status = 'approved') paid, sum(z.amount) filter (where z.status = 'pending') pend
           from clinic_finance.month_end_settlements z join clinic_finance.shifts s on s.id = z.shift_id, reg where s.register_id = reg.r group by 1),
  rt as (select q.platform, sum(q.amount) filter (where t.status = 'approved') ret, sum(q.amount) filter (where t.status = 'pending') retp
           from clinic_finance.platform_custody_returns q join clinic_finance.treasury_transfers t on t.id = q.transfer_id group by 1)
  select p.platform, coalesce(rc.received, 0), coalesce(rc.transit, 0), coalesce(st.paid, 0), coalesce(st.pend, 0), coalesce(rt.ret, 0), coalesce(rt.retp, 0),
         coalesce(rc.received, 0) - coalesce(st.paid, 0) - coalesce(rt.ret, 0),
         coalesce(rc.received, 0) - coalesce(st.paid, 0) - coalesce(rt.ret, 0) - coalesce(st.pend, 0) - coalesce(rt.retp, 0)
    from p left join rc on rc.platform = p.platform left join st on st.platform = p.platform left join rt on rt.platform = p.platform
$$;
-- the ONE posting exemption: our two cash movements, and a custody payment approved by the FM / super admin who did not file it
create function clinic_finance.platform_custody_pay_ok(p_source text, p_id uuid, p_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(case p_source
    when 'platform_share_out' then exists (select 1 from clinic_finance.platform_handovers h where h.id = p_id and h.from_shift = p_shift and h.out_entry is null
                                              and (p_amount is null or h.total = p_amount))
    when 'month_end_settlement' then clinic_finance.platform_custody_open_shift(p_shift) and clinic_finance.platform_custody_approver()
      and exists (select 1 from clinic_finance.month_end_settlements st where st.id = p_id and st.shift_id = p_shift and st.status = 'pending' and st.method = 'cash'
                    and st.party = any (array['vezeeta', 'clinidu', 'akshef', 'kafaret']) and st.created_by is distinct from public.my_admin_id()
                    and (p_amount is null or st.amount = p_amount)
                    and st.amount <= (select h.held from clinic_finance.platform_custody_held() h where h.platform = st.party))
    -- the excess going back to the main treasury: only its own pending return transfer, from the custody shift
    when 'treasury_transfer_out' then exists (select 1 from clinic_finance.platform_custody_returns q join clinic_finance.treasury_transfers t on t.id = q.transfer_id
                                                 where t.from_shift = p_shift and t.status = 'pending' and (p_id is null or t.id = p_id or p_id = q.id))
    else false end, false)
$$;
revoke all on function clinic_finance.platform_custody_register(), clinic_finance.platform_custody_open_shift(uuid), clinic_finance.platform_custody_own_shift(uuid),
  clinic_finance.platform_custody_shift(), clinic_finance.platform_custody_approver(), clinic_finance.platform_share_rows(uuid, date), clinic_finance.platform_share_due(uuid),
  clinic_finance.platform_custody_held(), clinic_finance.platform_custody_pay_ok(text, uuid, uuid, numeric) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------------ anchor patches
do $$
declare d text; n int;
  pairs text[][] := array[
    array['clinic_finance.post(text,uuid,text,uuid,text,text,numeric)',
          $a$and p_source<>'shift_expense'$a$,
          $b$and not clinic_finance.platform_custody_pay_ok(p_source,p_source_id,p_shift,p_amount) and p_source<>'shift_expense'$b$],
    array['clinic_finance.cash_line_guard()',
          $a$and e.source<>'shift_expense'$a$,
          $b$and not clinic_finance.platform_custody_pay_ok(e.source,e.source_id,e.shift_id,new.credit) and e.source<>'shift_expense'$b$],
    array['public.clinic_finance_month_end(text,jsonb)',
          $a$if not reqr then raise exception 'طلب السداد للمحاسب أو المدير المالي' using errcode = '42501'; end if;$a$,
          $b$if not (reqr or clinic_finance.platform_custody_own_shift(nullif(p->>'shift_id', '')::uuid)) then raise exception 'طلب السداد للمحاسب أو المدير المالي' using errcode = '42501'; end if;$b$],
    array['public.clinic_finance_month_end(text,jsonb)',
          $a$if not clinic_finance.intermediate_own_shift((p->>'shift_id')::uuid) then raise exception$a$,
          $b$if not (clinic_finance.intermediate_own_shift((p->>'shift_id')::uuid) or clinic_finance.platform_custody_own_shift((p->>'shift_id')::uuid)) then raise exception$b$]];
  i int;
begin
  for i in 1 .. array_length(pairs, 1) loop
    d := pg_get_functiondef(pairs[i][1]::regprocedure);
    n := (length(d) - length(replace(d, pairs[i][2], ''))) / length(pairs[i][2]);
    if n <> 1 then raise exception 'نقطة الربط في % اتغيّرت (لقيتها % مرة، md5 %)', pairs[i][1], n, md5(d); end if;
    execute replace(d, pairs[i][2], pairs[i][3]);
  end loop;
end $$;

-- a custody payment request: a platform only, not more than she holds for it (minus what is already waiting)
create function clinic_finance.platform_custody_settle_check() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare f numeric;
begin
  if new.shift_id is null or not clinic_finance.platform_custody_open_shift(new.shift_id) then return new; end if;
  if new.party is null or new.party <> all (array['vezeeta', 'clinidu', 'akshef', 'kafaret']) or new.method <> 'cash' then
    raise exception 'عهدة المنصات بتسدد للمنصات بس'; end if;
  if length(btrim(coalesce(new.reference, ''))) < 2 then raise exception 'اكتب اسم المندوب ورقم إيصاله، أو رقم التحويل البنكي'; end if;
  select h.free into f from clinic_finance.platform_custody_held() h where h.platform = new.party;
  if new.amount > coalesce(f, 0) then raise exception 'المبلغ أكبر من اللي معاكي للمنصة دي (%) — الباقي يتدفع من الخزينة الرئيسية أو البنك', coalesce(f, 0); end if;
  return new;
end $$;
revoke all on function clinic_finance.platform_custody_settle_check() from public, anon, authenticated;
create trigger platform_custody_settle_check before insert on clinic_finance.month_end_settlements for each row execute function clinic_finance.platform_custody_settle_check();

-- ------------------------------------------------------------------------------------------------------------------ the daily handover
-- takes the drawer's due share out of its OPEN shift into transit; returns the handover id (null when nothing is due / not a drawer)
create function clinic_finance.platform_share_out(p_shift uuid) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare s clinic_finance.shifts%rowtype; r clinic_finance.registers%rowtype; d record; cap numeric; tot numeric := 0; take numeric; hid uuid; e uuid; lines jsonb := '[]'::jsonb; l jsonb;
begin
  if clinic_finance.platform_custody_register() is null then return null; end if;
  select * into s from clinic_finance.shifts where id = p_shift for update;
  if not found or s.status <> 'open' or s.ended_at is not null or s.is_main then return null; end if;
  select * into r from clinic_finance.registers where id = s.register_id;
  if r.treasury_kind <> 'collection' or r.id = clinic_finance.platform_custody_register() then return null; end if;
  perform 1 from clinic_finance.platform_custody where active for update;     -- one handover computation at a time
  cap := clinic_finance.cash_limit(s.id);
  for d in select * from clinic_finance.platform_share_due(r.id) x where x.due > 0 order by x.month, x.platform loop
    take := least(d.due, cap - tot);
    exit when take <= 0;
    lines := lines || jsonb_build_object('platform', d.platform, 'month', d.month, 'amount', take);
    tot := tot + take;
  end loop;
  if tot <= 0 then return null; end if;
  insert into clinic_finance.platform_handovers(register_id, from_shift, total, created_by) values (r.id, s.id, tot, public.my_admin_id()) returning id into hid;
  for l in select x from jsonb_array_elements(lines) x loop
    insert into clinic_finance.platform_handover_lines(handover_id, platform, month, amount) values (hid, l->>'platform', (l->>'month')::date, (l->>'amount')::numeric);
  end loop;
  e := clinic_finance.post('platform_share_out', hid, 'نسبة المنصات — اتسلّمت لعهدة المنصات', s.id, '1119', '1111', tot);
  update clinic_finance.platform_handovers set out_entry = e where id = hid;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (public.my_admin_id(), 'platform_share_out', hid, jsonb_build_object('shift', s.id, 'total', tot, 'lines', lines));
  return hid;
end $$;
revoke all on function clinic_finance.platform_share_out(uuid) from public, anon, authenticated;

-- the three «end of the drawer's day» paths take the share first (wraps; previous kept)
alter function public.clinic_finance_treasury_command(text, jsonb, uuid) rename to treasury_command_before_platform;
alter function public.treasury_command_before_platform(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.treasury_command_before_platform(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_treasury_command(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; hid uuid;
begin
  if p_action = 'end_shift' and jsonb_typeof(p_payload) = 'object' and nullif(p_payload->>'shift_id', '') is not null
     and exists (select 1 from clinic_finance.shifts where id = (p_payload->>'shift_id')::uuid and cashier_id = public.my_admin_id())
     and not exists (select 1 from clinic_finance.journal_operations where actor = public.my_admin_id() and token = p_token) then
    hid := clinic_finance.platform_share_out((p_payload->>'shift_id')::uuid);
  end if;
  v := clinic_finance.treasury_command_before_platform(p_action, p_payload, p_token);
  if hid is not null and jsonb_typeof(v) = 'object' then v := v || jsonb_build_object('platform_handover', (select to_jsonb(h) from clinic_finance.platform_handovers h where h.id = hid)); end if;
  return v;
end $$;
revoke all on function public.clinic_finance_treasury_command(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_treasury_command(text, jsonb, uuid) to authenticated;

alter function public.clinic_finance_peer_handover(text, jsonb, uuid) rename to peer_handover_before_platform;
alter function public.peer_handover_before_platform(text, jsonb, uuid) set schema clinic_finance;
revoke all on function clinic_finance.peer_handover_before_platform(text, jsonb, uuid) from public, anon, authenticated;
create function public.clinic_finance_peer_handover(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; hid uuid;
begin
  if p_action = 'request' and jsonb_typeof(p_payload) = 'object' and coalesce((p_payload->>'end_shift')::boolean, false) and nullif(p_payload->>'from_shift', '') is not null
     and exists (select 1 from clinic_finance.shifts where id = (p_payload->>'from_shift')::uuid and cashier_id = public.my_admin_id())
     and not exists (select 1 from clinic_finance.peer_handovers where created_by = public.my_admin_id() and token = p_token) then
    hid := clinic_finance.platform_share_out((p_payload->>'from_shift')::uuid);
  end if;
  v := clinic_finance.peer_handover_before_platform(p_action, p_payload, p_token);
  if hid is not null and jsonb_typeof(v) = 'object' then v := v || jsonb_build_object('platform_handover', (select to_jsonb(h) from clinic_finance.platform_handovers h where h.id = hid)); end if;
  return v;
end $$;
revoke all on function public.clinic_finance_peer_handover(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_peer_handover(text, jsonb, uuid) to authenticated;

alter function public.clinic_finance_close_shift(uuid, jsonb, text) rename to close_shift_before_platform;
alter function public.close_shift_before_platform(uuid, jsonb, text) set schema clinic_finance;
revoke all on function clinic_finance.close_shift_before_platform(uuid, jsonb, text) from public, anon, authenticated;
create function public.clinic_finance_close_shift(p_shift uuid, p_counts jsonb, p_note text) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.shifts where id = p_shift and cashier_id = public.my_admin_id() and status = 'open') then
    perform clinic_finance.platform_share_out(p_shift);
  end if;
  return clinic_finance.close_shift_before_platform(p_shift, p_counts, p_note);
end $$;
revoke all on function public.clinic_finance_close_shift(uuid, jsonb, text) from public, anon;
grant execute on function public.clinic_finance_close_shift(uuid, jsonb, text) to authenticated;

-- ------------------------------------------------------------------------------------------------------------------ the RPC
create function public.clinic_finance_platform_custody(p_action text, p jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); c clinic_finance.platform_custody%rowtype; h clinic_finance.platform_handovers%rowtype; sh uuid; e uuid;
  mgr boolean; holder boolean; amt numeric; pl text; mainreg uuid; tr clinic_finance.treasury_transfers%rowtype; x jsonb; reg uuid;
begin
  if me is null then raise exception 'سجل الدخول' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  select * into c from clinic_finance.platform_custody where active limit 1;
  mgr := public.has_role('financial_manager') or public.has_role('super_admin');
  holder := c.holder_id is not null and c.holder_id = me;

  if p_action = 'preview' then            -- the drawer close screen: what will go to the custody from MY open shift
    if c.register_id is null then return jsonb_build_object('configured', false); end if;
    select s.id, s.register_id into sh, reg from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id
     where s.id = coalesce(nullif(p->>'shift_id', '')::uuid, s.id) and s.cashier_id = me and s.status = 'open' and s.ended_at is null and not s.is_main
       and r.treasury_kind = 'collection' and r.id <> c.register_id order by s.opened_at desc limit 1;
    if sh is null then return jsonb_build_object('configured', true, 'shift_id', null, 'total', 0, 'lines', '[]'::jsonb); end if;
    select coalesce(jsonb_agg(jsonb_build_object('platform', d.platform, 'label', (select name from clinic_finance.month_end_parties where key = d.platform),
             'month', d.month, 'share', d.share, 'handed', d.handed, 'due', d.due) order by d.month, d.platform), '[]'::jsonb) into x
      from clinic_finance.platform_share_due(reg) d where d.due > 0;
    return jsonb_build_object('configured', true, 'shift_id', sh, 'holder', (select name from public.admins where id = c.holder_id),
      'total', (select coalesce(sum((v->>'due')::numeric), 0) from jsonb_array_elements(x) v), 'cash', clinic_finance.cash_limit(sh), 'lines', x,
      'mine_today', coalesce((select jsonb_agg(jsonb_build_object('id', hh.id, 'total', hh.total, 'status', hh.status, 'at', hh.created_at) order by hh.created_at desc)
                                from clinic_finance.platform_handovers hh where hh.from_shift = sh), '[]'::jsonb));

  elsif p_action = 'hand' then               -- the drawer's own «end of day» screen: take the share out NOW, before the count
    select s.id into sh from clinic_finance.shifts s where s.id = nullif(p->>'shift_id', '')::uuid and s.cashier_id = me and s.status = 'open' and s.ended_at is null;
    if sh is null then raise exception 'اختار ورديتك المفتوحة'; end if;
    perform clinic_finance.lock_day();
    e := clinic_finance.platform_share_out(sh);
    return jsonb_build_object('handover', (select to_jsonb(hh) || jsonb_build_object('lines', (select jsonb_agg(jsonb_build_object('platform', l.platform, 'amount', l.amount))
                                                  from clinic_finance.platform_handover_lines l where l.handover_id = hh.id))
                                            from clinic_finance.platform_handovers hh where hh.id = e),
                              'cash', clinic_finance.shift_cash(sh), 'holder', (select name from public.admins where id = c.holder_id));

  elsif p_action = 'status' then
    if not (mgr or holder or public.has_role('general_manager') or clinic_finance.allowed('view')) then raise exception 'الشاشة دي للمدير المالي وصاحبة العهدة' using errcode = '42501'; end if;
    sh := clinic_finance.platform_custody_shift();
    return jsonb_build_object('configured', c.register_id is not null,
      'custody', case when c.register_id is not null then jsonb_build_object('register_id', c.register_id, 'register', (select name from clinic_finance.registers where id = c.register_id),
        'holder_id', c.holder_id, 'holder', (select name from public.admins where id = c.holder_id), 'start_date', c.start_date) end,
      'me', jsonb_build_object('holder', holder, 'manager', mgr),
      'shift', case when sh is not null then (select jsonb_build_object('id', s.id, 'opened_at', s.opened_at, 'mine', s.cashier_id = me, 'cash', clinic_finance.shift_cash(s.id))
                                               from clinic_finance.shifts s where s.id = sh) end,
      'held', coalesce((select jsonb_agg(jsonb_build_object('platform', hd.platform, 'label', (select name from clinic_finance.month_end_parties where key = hd.platform),
                 'received', hd.received, 'in_transit', hd.in_transit, 'paid', hd.paid, 'pending_pay', hd.pending_pay, 'returned', hd.returned, 'returning', hd.returning_,
                 'held', hd.held, 'free', hd.free,
                 'due_after_audit', (select greatest(b.balance - b.pending, 0) from clinic_finance.platform_balances() b where b.party = hd.platform),
                 'computed', coalesce(cp.share, 0), 'handed', coalesce(cp.handed, 0), 'excess', greatest(coalesce(cp.handed, 0) - coalesce(cp.share, 0), 0)) order by hd.platform)
               from clinic_finance.platform_custody_held() hd
               left join (select z.platform, sum(z.share) share, sum(z.handed) handed from clinic_finance.registers g
                            cross join lateral clinic_finance.platform_share_due(g.id) z where g.treasury_kind = 'collection' group by 1) cp on cp.platform = hd.platform), '[]'::jsonb),
      'in_transit', coalesce((select jsonb_agg(jsonb_build_object('id', hh.id, 'total', hh.total, 'at', hh.created_at, 'from', (select name from public.admins where id = hh.created_by),
                 'register', (select name from clinic_finance.registers where id = hh.register_id),
                 'lines', (select jsonb_agg(jsonb_build_object('platform', l.platform, 'month', l.month, 'amount', l.amount)) from clinic_finance.platform_handover_lines l where l.handover_id = hh.id))
                 order by hh.created_at)
               from clinic_finance.platform_handovers hh where hh.status = 'in_transit'), '[]'::jsonb),
      'recent', coalesce((select jsonb_agg(z order by (z->>'at') desc) from (
                 select jsonb_build_object('kind', 'in', 'id', hh.id, 'at', hh.received_at, 'amount', hh.total, 'by', (select name from public.admins where id = hh.received_by),
                        'from', (select name from public.admins where id = hh.created_by)) z
                   from clinic_finance.platform_handovers hh where hh.status = 'received' and hh.received_at > now() - interval '45 days'
                 union all
                 select jsonb_build_object('kind', 'pay', 'id', z2.id, 'at', z2.created_at, 'amount', z2.amount, 'platform', z2.party, 'status', z2.status, 'reference', z2.reference,
                        'by', (select name from public.admins where id = z2.created_by), 'reviewed_by', (select name from public.admins where id = z2.reviewed_by))
                   from clinic_finance.month_end_settlements z2 join clinic_finance.shifts s2 on s2.id = z2.shift_id where s2.register_id = c.register_id and z2.created_at > now() - interval '45 days'
                 union all
                 select jsonb_build_object('kind', 'return', 'id', q.id, 'at', q.created_at, 'amount', q.amount, 'platform', q.platform, 'status', t.status)
                   from clinic_finance.platform_custody_returns q join clinic_finance.treasury_transfers t on t.id = q.transfer_id where q.created_at > now() - interval '45 days') zz), '[]'::jsonb),
      'can_receive', (holder or mgr) and sh is not null, 'can_settings', mgr, 'can_return', (holder or mgr) and sh is not null,
      'registers', case when mgr then (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name) order by r.name), '[]'::jsonb) from clinic_finance.registers r
                                        where r.treasury_kind = 'collection' and r.operation_mode = 'receive') end,
      'people', case when mgr then (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name) order by a.name), '[]'::jsonb) from public.admins a
                                     where a.active and a.role in ('general_manager', 'financial_manager', 'accountant', 'super_admin')) end);

  elsif p_action = 'receive' then           -- «استلمت»
    if not (holder or mgr) then raise exception 'الاستلام لصاحبة العهدة أو المدير المالي' using errcode = '42501'; end if;
    select * into h from clinic_finance.platform_handovers where id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'التسليم مش موجود'; end if;
    if h.status = 'received' then return to_jsonb(h); end if;
    sh := clinic_finance.platform_custody_shift();
    if sh is null then raise exception 'افتحي وردية على عهدة المنصات الأول'; end if;
    e := clinic_finance.post('platform_share_in', h.id, 'نسبة المنصات — استلام في العهدة', sh, '1111', '1119', h.total);
    update clinic_finance.platform_handovers set status = 'received', in_entry = e, to_shift = sh, received_by = me, received_at = now() where id = h.id returning * into h;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'platform_share_in', h.id, jsonb_build_object('total', h.total, 'shift', sh));
    return to_jsonb(h);

  elsif p_action = 'return' then            -- «رجّع الزيادة للرئيسية»: the existing transfer to the main treasury (the custodian confirms)
    if not (holder or mgr) then raise exception 'للصاحبة العهدة أو المدير المالي' using errcode = '42501'; end if;
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    pl := p->>'platform'; amt := nullif(p->>'amount', '')::numeric;
    if pl is null or pl <> all (array['vezeeta', 'clinidu', 'akshef', 'kafaret']) then raise exception 'اختار المنصة'; end if;
    if amt is null or amt <= 0 or amt <> round(amt, 2) then raise exception 'المبلغ غير صالح'; end if;
    if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرجوع (مثلاً: خصم مراجعة الفترة)'; end if;
    if amt > (select h2.free from clinic_finance.platform_custody_held() h2 where h2.platform = pl) then raise exception 'المبلغ أكبر من اللي في العهدة للمنصة دي'; end if;
    sh := clinic_finance.platform_custody_shift();
    if sh is null then raise exception 'مفيش وردية مفتوحة على العهدة'; end if;
    select id into mainreg from clinic_finance.registers where treasury_kind = 'main' order by created_at limit 1;
    select * into tr from clinic_finance.treasury_transfers where reference = 'PLAT-' || p_token::text;
    if found then return to_jsonb(tr); end if;
    insert into clinic_finance.treasury_transfers(from_shift, to_register, amount, reference, reason, created_by, branch_id)
      values (sh, mainreg, amt, 'PLAT-' || p_token::text, 'رجوع زيادة عهدة المنصات — ' || btrim(p->>'note'), me, (select branch_id from clinic_finance.shifts where id = sh))
      returning * into tr;
    insert into clinic_finance.platform_custody_returns(transfer_id, platform, amount, note, created_by) values (tr.id, pl, amt, btrim(p->>'note'), me);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'platform_custody_return', tr.id, jsonb_build_object('platform', pl, 'amount', amt));
    return to_jsonb(tr);

  elsif p_action = 'settings' then          -- the FM / super admin: which register, whose custody, from which day
    if not mgr then raise exception 'الإعداد للمدير المالي أو السوبر أدمن' using errcode = '42501'; end if;
    reg := nullif(p->>'register_id', '')::uuid;
    if not exists (select 1 from clinic_finance.registers r where r.id = reg and r.treasury_kind = 'collection' and r.operation_mode = 'receive') then
      raise exception 'اختار خزينة تحصيل «استلام فقط» للعهدة'; end if;
    if not exists (select 1 from public.admins a where a.id = nullif(p->>'holder_id', '')::uuid and a.active) then raise exception 'اختار صاحبة العهدة'; end if;
    update clinic_finance.platform_custody set active = false, updated_by = me, updated_at = now() where active and register_id <> reg;
    insert into clinic_finance.platform_custody(register_id, holder_id, start_date, active, updated_by)
      values (reg, (p->>'holder_id')::uuid, coalesce(nullif(p->>'start_date', '')::date, clinic_reception.cairo_day(now())), true, me)
      on conflict (register_id) do update set holder_id = excluded.holder_id, start_date = excluded.start_date, active = true, updated_by = me, updated_at = now()
      returning * into c;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'platform_custody_settings', reg, to_jsonb(c));
    return to_jsonb(c);
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_finance_platform_custody(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_platform_custody(text, jsonb, uuid) to authenticated;
-- ===== checks (real roles, real data; everything below is rolled back) =====
create temp table pc_result(step text, ok boolean, detail text) on commit drop;
do $$
declare fm uuid; fm_u uuid; own_u uuid; sho uuid := '7dafdfc2-0f6a-4f67-bc52-848f4e75ac09'; sho_u uuid; mar_u uuid; main_u uuid;
  cust uuid; dreg uuid; dsh uuid; csh uuid; rs uuid; pp uuid; ap uuid; plat text; d0 date; expct numeric; cash0 numeric; x jsonb; y jsonb; hid uuid; h record;
  heldp numeric; st jsonb; tok uuid; n int; src0 text; tr jsonb;
begin
  select id, user_id into fm, fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  select user_id into own_u from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92';
  select user_id into sho_u from public.admins where id = sho and active;
  select user_id into mar_u from public.admins where id = '55b4f324-bb44-4890-9a4c-e5b4fcb1f750';
  if fm_u is null or own_u is null or sho_u is null or mar_u is null then raise exception 'FM / owner / Shorouk / Mariam account missing'; end if;

  -- a real cash payment on a platform visit with a platform cut (last 40 days)
  select p.id, p.shift_id, a.id, a.source, clinic_reception.cairo_day(a.starts_at) into pp, rs, ap, plat, d0
    from clinic_reception.payments p join clinic_reception.allocations al on al.payment_id = p.id
    join clinic_reception.invoices i on i.id = al.invoice_id and i.kind = 'service' join clinic_reception.orders o on o.id = i.order_id and o.status = 'completed'
    join clinic_reception.visits v on v.id = o.visit_id join clinic_reception.appointments a on a.id = v.appointment_id
   where p.method = 'cash' and p.created_at > now() - interval '40 days' and a.source in ('vezeeta', 'clinidu', 'akshef', 'kafaret')
     and clinic_reception.platform_cut(o.id, coalesce(o.net_revenue, round(o.price * o.quantity * (1 - o.discount / 100), 2))) > 0
     and clinic_reception.cairo_day(p.created_at) >= clinic_reception.cairo_day(a.starts_at)
   order by p.created_at desc limit 1;
  if pp is null then raise exception 'no cash payment on a platform visit with a cut in the last 40 days'; end if;
  insert into pc_result values ('00 fixture', true, 'payment ' || pp || ' platform ' || plat || ' day ' || d0);

  -- the custody register: the owner's own collection register (receive-only, nothing open on it) — inside this transaction only
  select r.id into cust from clinic_finance.registers r where r.treasury_kind = 'collection' and r.operation_mode = 'receive'
     and not exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open') order by (r.name like '%محمد عبدالعال%') desc, r.created_at limit 1;
  -- a test drawer: another free collection register, opened by the FM inside this transaction, the payment's reception shift points to it
  select r.id into dreg from clinic_finance.registers r where r.treasury_kind = 'collection' and r.id <> cust
     and not exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open') order by r.created_at limit 1;
  if cust is null or dreg is null then raise exception 'need two collection registers with nothing open'; end if;
  begin
    update clinic_finance.registers set assigned_to = sho where id = cust;
    update clinic_finance.registers set assigned_to = fm where id = dreg;
  exception when others then insert into pc_result values ('00b registers assigned (setup)', false, sqlerrm); end;

  -- 01 settings: FM yes, Mariam no
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin perform public.clinic_finance_platform_custody('settings', jsonb_build_object('register_id', cust, 'holder_id', sho, 'start_date', d0), null);
    insert into pc_result values ('01 settings: accountant refused', false, 'NOT refused');
  exception when others then insert into pc_result values ('01 settings: accountant refused', true, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin x := public.clinic_finance_platform_custody('settings', jsonb_build_object('register_id', cust, 'holder_id', sho, 'start_date', d0), null);
    insert into pc_result values ('02 settings: FM sets register + Shorouk + start day', (x->>'register_id')::uuid = cust and (x->>'holder_id')::uuid = sho, x::text);
  exception when others then insert into pc_result values ('02 settings', false, sqlerrm); end;

  -- the test drawer shift (FM) with cash, the payment's reception shift moved onto it
  begin
    dsh := (public.clinic_finance_open_shift(dreg, gen_random_uuid()))::uuid;
  exception when others then insert into pc_result values ('03a open test drawer', false, sqlerrm); end;
  begin
    perform clinic_finance.post('fund', gen_random_uuid(), 'تجربة: كاش في درج الاختبار (rollback)', dsh, '1111', '1119', 50000);
    update clinic_reception.shifts set finance_shift_id = dsh where id = rs;
  exception when others then insert into pc_result values ('03b test drawer cash (setup)', false, sqlerrm); end;
  select coalesce(sum(share), 0) into expct from clinic_finance.platform_share_rows(dreg, d0);
  -- 03 preview on the drawer: the cash share only
  begin x := public.clinic_finance_platform_custody('preview', jsonb_build_object('shift_id', dsh), null);
    insert into pc_result values ('03 preview = cash share of the drawer', (x->>'total')::numeric = expct and expct > 0
      and not exists (select 1 from clinic_finance.platform_share_rows(dreg, d0) r join clinic_reception.payments q on q.id = r.payment_id where q.method <> 'cash'), x::text);
  exception when others then insert into pc_result values ('03 preview', false, sqlerrm); end;
  -- 04 «فيزيتا شامل» and non-kashf give nothing
  insert into pc_result values ('04 فيزيتا شامل = 0', not exists (
    select 1 from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id join clinic_reception.orders o on o.visit_id = v.id
     where coalesce(a.discount_kind, '') = 'vezeeta' and a.created_at > now() - interval '60 days'
       and clinic_reception.platform_cut(o.id, coalesce(o.net_revenue, round(o.price * o.quantity * (1 - o.discount / 100), 2))) > 0), 'platform_cut');

  -- 05 end of the drawer's day — the real path the drawer uses («إنهاء الوردية وتسليم النقد» = treasury_command 'end_shift' with the count):
  --    the wrap takes the share out of the drawer FIRST (Dr 1119 / Cr drawer), then the existing end_shift runs on the lower cash
  begin cash0 := clinic_finance.shift_cash(dsh); expct := least(expct, clinic_finance.cash_limit(dsh));
  exception when others then insert into pc_result values ('04b drawer cash (setup)', false, sqlerrm); end;
  begin
    x := public.clinic_finance_treasury_command('end_shift', jsonb_build_object('shift_id', dsh,
           'counts', jsonb_build_object('1', greatest(floor(coalesce(cash0, 0) - coalesce(expct, 0)), 0)), 'note', 'تجربة إنهاء وردية (rollback)'), gen_random_uuid());
    select * into h from clinic_finance.platform_handovers where from_shift = dsh;
    insert into pc_result values ('05 end_shift: share handed to transit BEFORE the count, in the response', h.id is not null and h.total = expct and h.status = 'in_transit'
      and (x->'platform_handover'->>'id')::uuid = h.id
      and exists (select 1 from clinic_finance.lines l where l.entry_id = h.out_entry and l.account = '1119' and l.debit = h.total)
      and exists (select 1 from clinic_finance.shifts s where s.id = dsh and s.ended_at is not null)
      and (select coalesce(sum(amount), 0) from clinic_finance.platform_handover_lines where handover_id = h.id) = h.total,
      'handed ' || coalesce(h.total::text, 'null') || ' of cash ' || coalesce(cash0::text, 'null') || ' expected ' || coalesce(expct::text, 'null'));
  exception when others then insert into pc_result values ('05 end_shift', false, sqlerrm); end;
  insert into pc_result values ('06 nothing due twice', (select coalesce(sum(due), 0) from clinic_finance.platform_share_due(dreg)) = 0, 'due 0');

  -- 07 Shorouk: opens her custody shift, sees it in transit, «استلمت»
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sho_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sho_u::text, true);
  begin
    csh := (public.clinic_finance_open_shift(cust, gen_random_uuid()))::uuid;
  exception when others then insert into pc_result values ('07a Shorouk opens her custody shift (setup)', false, sqlerrm); csh := null; end;
  begin
    if h.id is null then raise exception 'no handover from step 05'; end if;
    x := public.clinic_finance_platform_custody('status', '{}'::jsonb, null);
    y := public.clinic_finance_platform_custody('receive', jsonb_build_object('id', h.id), null);
    select held into heldp from clinic_finance.platform_custody_held() where platform = plat;
    insert into pc_result values ('07 Shorouk receives into her custody', jsonb_array_length(x->'in_transit') >= 1 and (x->>'can_receive')::boolean and y->>'status' = 'received'
      and heldp >= (select coalesce(sum(amount), 0) from clinic_finance.platform_handover_lines where handover_id = h.id and platform = plat)
      and exists (select 1 from clinic_finance.lines l where l.entry_id = (y->>'in_entry')::uuid and l.account = '1119' and l.credit = h.total), 'held ' || plat || ' ' || heldp);
  exception when others then insert into pc_result values ('07 Shorouk receives', false, sqlerrm); end;
  select held into heldp from clinic_finance.platform_custody_held() where platform = plat;

  -- 08 a source correction after the handover: the platform shows the excess, nothing more is due from the drawer
  select source into src0 from clinic_reception.appointments where id = ap;
  begin
    update clinic_reception.appointments set source = 'phone' where id = ap;
    x := public.clinic_finance_platform_custody('status', '{}'::jsonb, null);
    insert into pc_result values ('08 source fix after handover → excess at the custody, drawer due 0',
      exists (select 1 from jsonb_array_elements(x->'held') e where e->>'platform' = plat and (e->>'excess')::numeric > 0)
      and (select coalesce(sum(due), 0) from clinic_finance.platform_share_due(dreg)) = 0, (select e::text from jsonb_array_elements(x->'held') e where e->>'platform' = plat));
    update clinic_reception.appointments set source = src0 where id = ap;
  exception when others then insert into pc_result values ('08 source fix after handover', false, sqlerrm); end;

  -- 09 payment from the custody: an approved «مراجعة الفترة» balance exists (in this transaction), Shorouk files it, more than held refused
  heldp := coalesce(heldp, 0);
  begin
    if heldp <= 0 then raise exception 'nothing held for % (step 07 failed?)', plat; end if;
    insert into clinic_finance.platform_audits(party, from_month, to_month, ours, theirs, theirs_ref, agreed_mode, agreed_value, agreed, reason, created_by, token, status, reviewed_by, reviewed_at)
      values (plat, date_trunc('month', d0)::date, date_trunc('month', d0)::date, heldp + 1000, heldp + 1000, 'تجربة', 'amount', heldp + 1000, heldp + 1000, 'تجربة (rollback)', fm, gen_random_uuid(), 'approved', fm, now());
  exception when others then insert into pc_result values ('08b in-txn approved audit (setup)', false, sqlerrm); end;
  begin
    perform public.clinic_finance_month_end('settle_request', jsonb_build_object('party', plat, 'amount', heldp + 100, 'method', 'cash', 'shift_id', csh, 'reference', 'مندوب — تجربة', 'month', d0, 'token', gen_random_uuid()));
    insert into pc_result values ('09 more than she holds refused', false, 'NOT refused');
  exception when others then insert into pc_result values ('09 more than she holds refused (by the custody check)', sqlerrm like '%أكبر من اللي معاكي%', sqlerrm); end;
  begin
    st := public.clinic_finance_month_end('settle_request', jsonb_build_object('party', plat, 'amount', heldp - least(10, round(heldp / 2, 2)), 'method', 'cash', 'shift_id', csh, 'reference', 'مندوب أحمد — إيصال 7781 (تجربة)', 'month', d0, 'token', gen_random_uuid()));
    insert into pc_result values ('10 Shorouk files «طلب سداد» from her custody (cash to the rep)', st->>'status' = 'pending' and (st->>'shift_id')::uuid = csh, st::text);
  exception when others then insert into pc_result values ('10 Shorouk files the payment', false, sqlerrm); st := null; end;
  begin
    perform public.clinic_finance_month_end('settle_review', jsonb_build_object('id', st->>'id', 'ok', true, 'note', 'تجربة'));
    insert into pc_result values ('11 Shorouk cannot approve her own', false, 'NOT refused');
  exception when others then insert into pc_result values ('11 Shorouk cannot approve her own (maker ≠ checker)', st is not null and sqlerrm like '%مينفعش تعتمد طلب انت عامله%', sqlerrm); end;
  -- 12 Mariam cannot pay from Shorouk's custody
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    perform public.clinic_finance_month_end('settle_request', jsonb_build_object('party', plat, 'amount', 1, 'method', 'cash', 'shift_id', csh, 'reference', 'تجربة', 'month', d0, 'token', gen_random_uuid()));
    insert into pc_result values ('12 another person cannot pay from the custody', false, 'NOT refused');
  exception when others then insert into pc_result values ('12 another person cannot pay from the custody (not her shift)', csh is not null and sqlerrm like '%السداد النقدي يا من الخزينة الرئيسية%', sqlerrm); end;
  -- 13 the FM approves → paid from the custody, the platform's remaining drops
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    x := public.clinic_finance_month_end('settle_review', jsonb_build_object('id', st->>'id', 'ok', true, 'note', 'تجربة اعتماد'));
    insert into pc_result values ('13 FM approves: posted from the custody shift', x->>'status' = 'approved'
      and exists (select 1 from clinic_finance.entries e where e.id = (x->>'entry_id')::uuid and e.shift_id = csh)
      and (select held from clinic_finance.platform_custody_held() where platform = plat) = heldp - (st->>'amount')::numeric, x::text);
  exception when others then insert into pc_result values ('13 FM approves', false, sqlerrm); end;
  -- 14 the excess back to the main treasury (Shorouk asks, the main custodian confirms)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', sho_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sho_u::text, true);
  begin
    tr := public.clinic_finance_platform_custody('return', jsonb_build_object('platform', plat, 'amount', (select free from clinic_finance.platform_custody_held() where platform = plat), 'note', 'خصم مراجعة الفترة (تجربة)'), gen_random_uuid());
    insert into pc_result values ('14 return of the excess filed', tr->>'status' = 'pending', tr::text);
  exception when others then insert into pc_result values ('14 return filed', false, sqlerrm); tr := null; end;
  begin select a.user_id into main_u from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id and r.treasury_kind = 'main' join public.admins a on a.id = s.cashier_id
   where s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;
  exception when others then main_u := null; end;
  if main_u is not null and tr is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', main_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', main_u::text, true);
    begin
      perform public.clinic_finance_treasury_command('transfer_review', jsonb_build_object('id', tr->>'id', 'approve', true, 'note', 'استلمت (تجربة)'), gen_random_uuid());
      insert into pc_result values ('15 main custodian confirms → custody back to 0 for the platform', (select held from clinic_finance.platform_custody_held() where platform = plat) = 0,
        (select row_to_json(z)::text from clinic_finance.platform_custody_held() z where z.platform = plat));
    exception when others then insert into pc_result values ('15 main custodian confirms', false, sqlerrm); end;
  else insert into pc_result values ('15 main custodian confirms', false, case when tr is null then 'no return filed (step 14)' else 'no open main shift with a login' end); end if;
  -- 16 who may see the screen
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin x := public.clinic_finance_platform_custody('status', '{}'::jsonb, null);
    insert into pc_result values ('16 accountant sees it read-only', not (x->>'can_receive')::boolean and not (x->>'can_settings')::boolean, 'ok');
  exception when others then insert into pc_result values ('16 accountant sees it', false, sqlerrm); end;
  insert into pc_result values ('17 nothing removed: saved functions kept', to_regprocedure('clinic_finance.treasury_command_before_platform(text,jsonb,uuid)') is not null
    and to_regprocedure('clinic_finance.peer_handover_before_platform(text,jsonb,uuid)') is not null and to_regprocedure('clinic_finance.close_shift_before_platform(uuid,jsonb,text)') is not null, 'ok');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from pc_result order by step;
do $$ begin if exists (select 1 from pc_result where not ok) then raise exception 'platform custody live check failed'; end if; end $$;
rollback;
