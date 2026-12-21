-- LIVE dry-run of 20261222110000_cancel_refund.sql («إلغاء واسترداد»). ONE transaction, everything is rolled back; nothing is sent.
-- Fixture (needs nobody's open shift): a THROWAWAY reception cashier (view / book / collect) on an idle real COLLECTION drawer — its shift is
-- opened under the drawer's own cashier (the assignment guard) and handed to her, with her reception shift on that drawer's register; five throwaway
-- patients / visits (no real patient data) on a real doctor + service, each with one waiting order. She collects through the REAL
-- clinic_reception_command('collect'), then cancels and returns through the new RPC.
-- Checks: cash back with no approval (posting pair, drawer, order, visit), replay, a shift over 2 returns / 1,000 still goes through and the
-- manager is notified without patient data, Visa waits for the machine number and its money is reserved, another reception user cannot take the
-- cash, one approval for a performed service (when the real «تنفيذ» accepts the fixture), the review inbox + «راجعت», the drawer guard, and the
-- rollback body puts every function back. Output: step / ok / detail rows only (no names, no phones).
do $g$ begin
  if to_regclass('clinic_reception.cancel_refunds') is not null then raise exception 'already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create temp table _md5(name text primary key, h text) on commit drop;
create function pg_temp.sign_in(p_uid uuid) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', p_uid::text, true); end $f$;
-- a refund entry nobody made, on that shift: the guard's message, or null when it was let through. Always undone.
create function pg_temp.stray(p_shift uuid, p_by uuid) returns text language plpgsql as $f$ declare e uuid; begin
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('reception_refund', gen_random_uuid(), 'dry-run stray', p_shift, p_by) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '2150', 1, 0), (e, '1111', 0, 1);
  raise exception 'LET_THROUGH';
exception when others then return nullif(sqlerrm, 'LET_THROUGH'); end $f$;
create function pg_temp.can(p_ws uuid, p_action text) returns boolean language plpgsql as $f$ begin
  perform clinic_reception.access(p_ws, p_action); return true; exception when others then return false; end $f$;
-- the throwaway cashier, her drawer and her two shifts
create temp table _fx(c_id uuid, c_uid uuid, rs uuid, why text) on commit drop;
do $x$ declare w uuid; u uuid := gen_random_uuid(); a uuid; g record; fs uuid; rr uuid; rsh uuid; why text := 'no idle collection drawer with an active cashier'; m text := 'crt-dryrun-' || left(u::text, 8) || '@invalid.test'; begin
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if to_regclass('auth.users') is not null then
    execute 'insert into auth.users(id, aud, role, email, created_at, updated_at) values ($1, ''authenticated'', ''authenticated'', $2, now(), now())' using u, m; end if;
  insert into public.admins(user_id, email, name, role, active) values (u, m, 'تجربة (rollback) استقبال', 'reception', true) returning id into a;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (w, a, array['view', 'book', 'collect'])
    on conflict (workspace_id, admin_id) do update set capabilities = excluded.capabilities;
  for g in select r.id, r.assigned_to from clinic_finance.registers r join public.admins x on x.id = r.assigned_to and x.active
            where r.treasury_kind = 'collection' and not exists (select 1 from clinic_finance.shifts s where (s.register_id = r.id or s.cashier_id = r.assigned_to) and s.status = 'open' and s.ended_at is null and not s.is_main)
            order by r.name loop
    begin
      insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (g.id, g.assigned_to, gen_random_uuid(), 0) returning id into fs;
      update clinic_finance.shifts set cashier_id = a where id = fs;
      -- the drawer's own mapped register: sync_native_links names every mapped register after the finance one, so a second would collide
      select x.id into rr from clinic_reception.registers x where x.workspace_id = w and x.finance_register_id = g.id order by x.id limit 1;
      if rr is null then insert into clinic_reception.registers(workspace_id, name, direction, finance_register_id) select w, f.name, 'both', f.id from clinic_finance.registers f where f.id = g.id returning id into rr; end if;
      insert into clinic_reception.shifts(id, workspace_id, register_id, cashier_id, finance_shift_id) values (fs, w, rr, a, fs) returning id into rsh;
      exit;
    exception when others then why := sqlerrm; rsh := null; end;
  end loop;
  insert into _fx values (a, u, rsh, why);
end $x$;
-- BEFORE the migration: the same stray refund on every open drawer, so step 18 can prove the guard is unchanged
create temp table _stray(shift uuid primary key, cashier uuid, kind text, msg text) on commit drop;
do $s$ declare r record; begin
  for r in select f.id, f.cashier_id, g.treasury_kind, a.user_id from clinic_finance.shifts f join clinic_finance.registers g on g.id = f.register_id
             join public.admins a on a.id = f.cashier_id where f.status = 'open' and f.ended_at is null loop
    perform pg_temp.sign_in(r.user_id); insert into _stray values (r.id, r.cashier_id, r.treasury_kind, pg_temp.stray(r.id, r.cashier_id)); end loop;
end $s$;
insert into _md5 select x, md5(pg_get_functiondef(x::regprocedure)) from unnest(array['clinic_finance.cash_line_guard()',
  'clinic_reception.arrival_void_state(uuid,uuid,uuid,uuid)', 'clinic_reception.credit_free(uuid,uuid)', 'public.clinic_review_inbox()']) x;

-- >>> body >>>
set local lock_timeout = '5s';

do $$
declare d text; x text;
begin
  if to_regclass('clinic_reception.cancel_refunds') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach x in array array['clinic_reception.access(uuid,text)', 'clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)',
      'clinic_reception.credit_free(uuid,uuid)', 'clinic_reception.order_patient_estimate(uuid)', 'clinic_reception.due(uuid)',
      'clinic_reception.method_account(text)', 'clinic_reception.check_money_reference(uuid,text,text,text,uuid)',
      'clinic_reception.arrival_void_state(uuid,uuid,uuid,uuid)', 'clinic_finance.cash_limit(uuid)', 'clinic_finance.cash_line_guard()',
      'clinic_finance.allowed(text)', 'public.has_role(text)', 'public.clinic_review_inbox()',
      'public.clinic_reception_command(uuid,text,jsonb,uuid)', 'public.clinic_reception_holds(uuid,text,jsonb,uuid)'] loop
    if to_regprocedure(x) is null then raise exception 'مش موجودة: %', x; end if;
  end loop;
  if to_regclass('clinic_reception.arrival_voids') is null or to_regclass('clinic_reception.pre_service_holds') is null
     or to_regclass('public.task_notifications') is null then raise exception 'جداول رد الفلوس / الإشعارات مش موجودة'; end if;
  d := pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure);
  x := $a$and e.source<>'treasury_transfer_out'$a$;
  if (length(d) - length(replace(d, x, ''))) / length(x) <> 1 then raise exception 'نقطة الربط في cash_line_guard اتغيّرت (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.cancel_refund_saved(name text primary key, def text not null);
alter table clinic_reception.cancel_refund_saved enable row level security;
revoke all on clinic_reception.cancel_refund_saved from public, anon, authenticated;
insert into clinic_reception.cancel_refund_saved values
  ('cash_line_guard', pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure)),
  ('arrival_void_state', pg_get_functiondef('clinic_reception.arrival_void_state(uuid,uuid,uuid,uuid)'::regprocedure));

create table clinic_reception.cancel_refunds(
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  visit_id uuid not null references clinic_reception.visits(id),
  appointment_id uuid references clinic_reception.appointments(id),
  patient_id uuid not null references clinic_reception.patients(id),
  order_ids uuid[] not null check (cardinality(order_ids) > 0),
  performed boolean not null,
  request_id uuid references clinic_reception.requests(id),
  settle text not null check (settle in ('none', 'credit', 'cash', 'pos', 'instapay', 'bank', 'wallet')),
  amount numeric(14,2) not null check (amount >= 0),
  hold_returned numeric(14,2) not null default 0,
  legs jsonb not null default '[]'::jsonb,
  shift_id uuid references clinic_reception.shifts(id),
  created_by uuid not null references public.admins(id),
  reason_code text not null check (reason_code in ('changed_mind', 'wrong_service', 'doctor_excused', 'other')),
  reason_text text check (reason_text is null or length(reason_text) <= 300),
  status text not null check (status in ('waiting_approval', 'awaiting_machine', 'posting', 'done', 'rejected', 'kept_credit')),
  machine_op text check (machine_op in ('void', 'refund', 'transfer')),
  reference text,
  over_cap boolean not null default false,
  token uuid not null,
  journal_id uuid,
  created_at timestamptz not null default now(),
  decided_by uuid references public.admins(id), decided_at timestamptz, decide_note text,
  done_by uuid references public.admins(id), done_at timestamptz,
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  unique (created_by, token),
  check (settle not in ('cash') or shift_id is not null),
  check (performed or request_id is null));
create index cancel_refunds_visit on clinic_reception.cancel_refunds(visit_id, created_at desc);
create index cancel_refunds_shift on clinic_reception.cancel_refunds(shift_id, created_by);
create index cancel_refunds_open on clinic_reception.cancel_refunds(patient_id) where status in ('waiting_approval', 'awaiting_machine');
create unique index cancel_refunds_request on clinic_reception.cancel_refunds(request_id) where request_id is not null;
alter table clinic_reception.cancel_refunds enable row level security;
revoke all on clinic_reception.cancel_refunds from public, anon, authenticated;

-- ---------------------------------------------------------------- the drawer door + the reserved money
create function clinic_reception.cancel_refund_drawer_ok(p_journal uuid, p_fin_shift uuid, p_amount numeric) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.journal j
                   join clinic_reception.requests r on r.id = j.source_id and r.workspace_id = j.workspace_id and r.kind = 'refund' and r.status = 'approved'
                   join clinic_reception.cancel_refunds x on x.id::text = r.payload->>'cancel_refund' and x.workspace_id = j.workspace_id
                   join clinic_reception.shifts rs on rs.id = x.shift_id
                  where j.id = p_journal and j.source = 'refund' and x.status = 'posting' and x.settle = 'cash'
                    and rs.finance_shift_id = p_fin_shift and rs.status = 'open' and (p_amount is null or p_amount <= r.amount))
$$;
revoke all on function clinic_reception.cancel_refund_drawer_ok(uuid, uuid, numeric) from public, anon, authenticated;

alter function clinic_reception.credit_free(uuid, uuid) rename to credit_free_before_cancel_refund;
create function clinic_reception.credit_free(p_workspace uuid, p_patient uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(clinic_reception.credit_free_before_cancel_refund(p_workspace, p_patient)
    - coalesce((select sum(x.amount) from clinic_reception.cancel_refunds x where x.workspace_id = p_workspace and x.patient_id = p_patient
                  and x.status = 'awaiting_machine'), 0), 2))
$$;
revoke all on function clinic_reception.credit_free(uuid, uuid) from public, anon, authenticated;

-- the cashier's returns without approval in this shift, both kinds — the 2 / 1,000 numbers are an ALERT now
create function clinic_reception.shift_returns(p_shift uuid, p_cashier uuid, p_skip uuid default null, out n int, out total numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select count(*)::int, coalesce(sum(amount), 0) from (
    select id, amount from clinic_reception.arrival_voids where shift_id = p_shift and cashier_id = p_cashier and status in ('pending', 'posting', 'done')
    union all
    select id, amount from clinic_reception.cancel_refunds where shift_id = p_shift and created_by = p_cashier and not performed
       and settle not in ('none', 'credit') and status in ('awaiting_machine', 'posting', 'done')) q
   where id is distinct from p_skip
$$;
revoke all on function clinic_reception.shift_returns(uuid, uuid, uuid) from public, anon, authenticated;

do $$
declare d text; o text; nw text; i int;
  a constant text[] := array[
    $q$select count(*), coalesce(sum(amount), 0) into cnt, tot from clinic_reception.arrival_voids
   where shift_id = rs.id and cashier_id = p_cashier and status in ('pending', 'posting', 'done') and id is distinct from p_skip;$q$,
    $q$if amt > lim and p_skip is null and not (cnt >= 2 or tot + amt > 1000) then$q$,
    $q$'needs_approval', (cnt >= 2 or tot + amt > 1000)$q$];
  b constant text[] := array[
    $q$select t.n, t.total into cnt, tot from clinic_reception.shift_returns(rs.id, p_cashier, p_skip) t;$q$,
    $q$if amt > lim then$q$,
    $q$'needs_approval', false, 'over_cap', (cnt >= 2 or tot + amt > 1000)$q$];
begin
  execute replace(pg_get_functiondef('clinic_finance.cash_line_guard()'::regprocedure),
    $a$and e.source<>'treasury_transfer_out'$a$,
    $b$and e.source<>'treasury_transfer_out' and not (e.source='reception_refund' and clinic_reception.cancel_refund_drawer_ok(e.source_id,e.shift_id,new.credit))$b$);
  d := pg_get_functiondef('clinic_reception.arrival_void_state(uuid,uuid,uuid,uuid)'::regprocedure);
  for i in 1..3 loop
    o := a[i]; nw := b[i];
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'نقطة الربط % في arrival_void_state اتغيّرت (md5 %)', i, md5(d); end if;
    d := replace(d, o, nw);
  end loop;
  execute d;
end $$;

-- the notification: amount, count, shift and the cashier — never a patient name or phone. A failure never stops the money.
create function clinic_reception.shift_returns_alert(p_shift uuid, p_cashier uuid, p_amount numeric) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare t record; msg text; roles text[] := array['financial_manager'];
begin
  select * into t from clinic_reception.shift_returns(p_shift, p_cashier);
  if not (t.n > 2 or t.total > 1000) then return false; end if;
  begin
    msg := 'تنبيه للمراجعة: رد فلوس خدمة ما اتعملتش ' || trim(to_char(p_amount, 'FM999999990.00')) || ' ج.م · ' ||
           coalesce((select name from public.admins where id = p_cashier), 'موظف') || ' · ده الرد رقم ' || t.n || ' في الوردية، والإجمالي ' ||
           trim(to_char(t.total, 'FM999999990.00')) || ' ج.م · وردية ' ||
           coalesce((select r.name || ' — فتحت ' || to_char(s.opened_at at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI') from clinic_reception.shifts s
                       left join clinic_reception.registers r on r.id = s.register_id where s.id = p_shift), '');
    if not exists (select 1 from public.admins a where a.active and a.id <> p_cashier and (a.role = 'financial_manager'
                     or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = 'financial_manager'))) then
      roles := array['general_manager', 'super_admin']; end if;
    insert into public.task_notifications(recipient_id, task_id, kind, message)
      select a.id, null, 'review', left(msg, 1000) from public.admins a where a.active and a.id <> p_cashier
         and (a.role = any(roles) or exists (select 1 from public.admin_extra_roles e where e.admin_id = a.id and e.role = any(roles)));
  exception when others then null;
  end;
  return true;
end $$;
revoke all on function clinic_reception.shift_returns_alert(uuid, uuid, numeric) from public, anon, authenticated;

create function clinic_reception.arrival_void_alert() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'done' and old.status is distinct from 'done' and new.decided_by is null then
    perform clinic_reception.shift_returns_alert(new.shift_id, new.cashier_id, new.amount); end if;
  return new;
end $$;
revoke all on function clinic_reception.arrival_void_alert() from public, anon, authenticated;
create trigger trg_arrival_void_alert after update of status on clinic_reception.arrival_voids for each row execute function clinic_reception.arrival_void_alert();

-- ---------------------------------------------------------------- what can be cancelled, and where its money can go (read only)
-- the visit's receipts that still have something to return
create function clinic_reception.cancel_refund_receipts(p_workspace uuid, p_visit uuid, p_me uuid, p_shift uuid)
returns table(payment_id uuid, method text, left_amount numeric, own boolean, at timestamptz)
language sql stable security definer set search_path = pg_catalog, public as $$
  select q.id, q.method, q.l, q.method <> 'cash' or (q.created_by = p_me and q.shift_id is not distinct from p_shift and p_shift is not null), q.created_at
    from (select p.id, p.method, p.created_by, p.shift_id, p.created_at,
                 p.amount - coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = p_workspace and r.kind = 'refund'
                                        and r.subject_id = p.id and r.status in ('pending', 'approved')), 0)
                          - coalesce((select sum((g->>'amount')::numeric) from clinic_reception.cancel_refunds x, jsonb_array_elements(x.legs) g
                                        where x.patient_id = p.patient_id and x.status in ('waiting_approval', 'awaiting_machine')
                                          and (g->>'payment_id')::uuid = p.id), 0) l
            from clinic_reception.payments p join clinic_reception.visits v on v.id = p_visit and v.patient_id = p.patient_id
           where p.workspace_id = p_workspace and p.package_id is null
             and (p.created_at >= v.opened_at or exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id
                                                           where al.payment_id = p.id and i.visit_id = v.id))) q
   where q.l > 0
$$;
revoke all on function clinic_reception.cancel_refund_receipts(uuid, uuid, uuid, uuid) from public, anon, authenticated;


create function clinic_reception.cancel_refund_state(p_workspace uuid, p_visit uuid, p_me uuid, p_orders uuid[] default null) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare v clinic_reception.visits%rowtype; w clinic_reception.workspaces%rowtype; rs clinic_reception.shifts%rowtype; o record; i clinic_reception.invoices%rowtype;
  started boolean := false; kept uuid[] := '{}'; svcs jsonb := '[]'; st text; why text; share numeric; paid numeric; req numeric; pend text;
  picked int := 0; n_free int := 0; n_done int := 0; sel numeric := 0; sel_due numeric := 0; rest numeric := 0; owed numeric := 0; amt numeric := 0; free numeric;
  hold numeric; hold_mine numeric; hold_who text; opts jsonb := '[]'; q jsonb := null; m record; lim numeric; closes boolean; note text; blocked text;
begin
  select * into w from clinic_reception.workspaces where id = p_workspace;
  select * into v from clinic_reception.visits where id = p_visit and workspace_id = p_workspace;
  if not found then raise exception 'الزيارة مش موجودة'; end if;
  select s.* into rs from clinic_reception.shifts s where s.workspace_id = p_workspace and s.cashier_id = p_me and s.status = 'open'
     and (w.mode <> 'live' or exists (select 1 from clinic_finance.shifts f where f.id = s.finance_shift_id and f.status = 'open' and f.ended_at is null))
   order by s.opened_at desc limit 1;
  if to_regclass('clinic_reception.queue_entries') is not null then
    execute 'select exists (select 1 from clinic_reception.queue_entries q where q.appointment_id = $1 and q.status = ''in_service'')' into started using v.appointment_id; end if;
  if to_regclass('clinic_reception.order_done') is not null then
    execute 'select coalesce(array_agg(d.order_id), ''{}'') from clinic_reception.order_done d where d.visit_id = $1 and d.replayed_at is null' into kept using v.id; end if;
  free := clinic_reception.credit_free(p_workspace, v.patient_id);
  select coalesce(sum(greatest(clinic_reception.due(x.id), 0)), 0) into owed from clinic_reception.invoices x where x.visit_id = v.id;
  select coalesce(sum(h.amount), 0), coalesce(sum(h.amount) filter (where h.holder_id = p_me), 0),
         max((select a.name from public.admins a where a.id = h.holder_id)) filter (where h.holder_id <> p_me)
    into hold, hold_mine, hold_who from clinic_reception.pre_service_holds h where h.workspace_id = p_workspace and h.status = 'pending'
     and (h.visit_id = v.id or (h.visit_id is null and h.appointment_id = v.appointment_id));

  for o in select x.*, coalesce(x.snapshot->>'name', s.name, 'خدمة') as sname from clinic_reception.orders x left join clinic_reception.services s on s.id = x.service_id
            where x.visit_id = v.id and x.status in ('ordered', 'completed') order by x.created_at, x.id loop
    why := null; share := 0; paid := 0; i := null;
    if o.status = 'ordered' then
      share := coalesce(clinic_reception.order_patient_estimate(o.id), 0);
      st := case when o.id = any(kept) then 'kept' when started then 'started' when v.status <> 'open' then 'closed' else 'free' end;
      why := case st when 'kept' then 'اتعملت ومستنية «إنهاء الزيارة» — خلّص الزيارة الأول'
                     when 'started' then 'المريض دخل للدكتور — خلّص الخدمة، أو خلّي الدكتور يرجّعه الأول' when 'closed' then 'الزيارة مقفولة' end;
    else
      select * into i from clinic_reception.invoices x where x.order_id = o.id and x.kind = 'service';
      st := 'performed';
      -- a used package session: its void gives credit but does not return the session to the package (owner's decision pending) → never from here
      if o.entitlement_id is not null then st := 'blocked'; why := 'دي جلسة من باكج — كلّم الحسابات';
      elsif i.id is null then st := 'blocked'; why := 'مفيش فاتورة للخدمة — كلّم الحسابات';
      else
        req := i.amount - coalesce(i.payer_amount, 0) - coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = p_workspace
                 and r.kind in ('credit_note', 'service_void') and r.subject_id = i.id and r.status = 'approved'), 0);
        select r.kind into pend from clinic_reception.requests r where r.workspace_id = p_workspace and r.kind in ('credit_note', 'service_void')
           and r.subject_id = i.id and r.status = 'pending' limit 1;
        share := greatest(req, 0); paid := greatest(share - least(greatest(clinic_reception.due(i.id), 0), share), 0);
        if exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id) then st := 'blocked'; why := 'عليها مطالبة لجهة تعاقد — كلّم الحسابات';
        elsif pend is not null then st := 'pending'; why := 'فيه طلب على نفس الخدمة مستني المدير المالي';
        elsif req <= 0 then st := 'blocked'; why := 'قيمتها اتلغت قبل كده'; end if;
      end if;
    end if;
    svcs := svcs || jsonb_build_object('order_id', o.id, 'invoice_id', i.id, 'name', o.sname, 'state', st, 'why', why, 'amount', share, 'paid', paid,
                                       'package', o.entitlement_id is not null);
    if o.id = any(coalesce(p_orders, '{}')) then
      picked := picked + 1; sel := sel + share;
      if st = 'free' then n_free := n_free + 1; elsif st = 'performed' then n_done := n_done + 1; amt := amt + paid; sel_due := sel_due + share - paid;
      else blocked := coalesce(blocked, o.sname || ': ' || why); end if;
    elsif o.status = 'ordered' then rest := rest + share; end if;
  end loop;

  if p_orders is not null then
    if picked = 0 or picked <> cardinality(p_orders) then blocked := coalesce(blocked, 'اختار الخدمة من الزيارة');
    elsif blocked is null and n_done > 1 then blocked := 'الخدمة اللي اتعملت بتتبعت لوحدها — اختار خدمة واحدة';
    elsif blocked is null and n_done = 1 and n_free > 0 then blocked := 'اختار اللي اتعملت لوحدها، واللي ما اتعملتش لوحدها'; end if;
    if blocked is null then
      -- not performed: only what the patient paid ABOVE what he still owes on the visit comes back
      if n_done = 0 then amt := least(sel, greatest(free - rest - owed, 0));
      -- performed and still due while his money sits as credit: that money comes back too
      else amt := amt + least(sel_due, greatest(free - rest - greatest(owed - sel_due, 0), 0)); end if;
      closes := n_done = 0 and v.status = 'open' and picked = jsonb_array_length(svcs)
                and not exists (select 1 from clinic_reception.invoices x where x.visit_id = v.id);
      if hold > 0 and n_done = 0 and rest <= 0 and hold_mine < hold then
        blocked := 'الكاش اللي اتاخد قبل الخدمة مع ' || coalesce(hold_who, 'زميلك') || ' — هو اللي يرجّعه من «كاش قبل الخدمة»'; end if;
    end if;
    if blocked is null and amt > 0 then
      opts := jsonb_build_array(jsonb_build_object('settle', 'credit', 'ok', true));
      for m in select c.method, sum(c.left_amount) total, sum(c.left_amount) filter (where c.own) usable
                 from clinic_reception.cancel_refund_receipts(p_workspace, v.id, p_me, rs.id) c group by c.method order by (c.method = 'cash') desc, 1 loop
        note := null;
        if rs.id is null then note := 'افتح ورديتك الأول';
        elsif m.method = 'cash' and n_done = 0 and coalesce(m.usable, 0) < amt then
          if m.total >= amt then note := 'الكاش ده اتحصّل في وردية تانية — خليه رصيد أو كلّم الحسابات'; else continue; end if;
        elsif m.total < amt then continue;
        elsif m.method = 'cash' and w.mode = 'live' then
          lim := clinic_finance.cash_limit(rs.finance_shift_id);
          if amt > lim then note := 'الكاش اللي في درجك مش مكفّي'; end if;
        end if;
        opts := opts || jsonb_build_object('settle', m.method, 'ok', note is null, 'why', note);
      end loop;
    end if;
    q := jsonb_build_object('ok', blocked is null, 'why', blocked, 'performed', n_done > 0, 'amount', amt, 'options', opts, 'closes_visit', coalesce(closes, false),
           'other_money', amt > 0 and jsonb_array_length(opts) < 2,
           'keeps_for_rest', case when n_done = 0 and amt < sel and free > 0 and rest + owed > 0 then least(free, rest + owed) else 0 end,
           'hold_return', case when n_done = 0 and rest <= 0 and blocked is null then hold_mine else 0 end, 'hold_stays', case when n_done = 0 and rest > 0 then hold else 0 end);
  end if;
  return jsonb_build_object('visit_id', v.id, 'appointment_id', v.appointment_id, 'patient_id', v.patient_id, 'visit_status', v.status, 'services', svcs,
    'credit', free, 'shift_id', rs.id, 'hold', hold, 'hold_mine', hold_mine, 'quote', q);
end $$;
revoke all on function clinic_reception.cancel_refund_state(uuid, uuid, uuid, uuid[]) from public, anon, authenticated;

-- which receipts the money comes from, newest first
create function clinic_reception.cancel_refund_legs(p_workspace uuid, p_visit uuid, p_me uuid, p_shift uuid, p_method text, p_amount numeric, p_own boolean)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c record; rest numeric := p_amount; r jsonb := '[]'; t numeric;
begin
  for c in select * from clinic_reception.cancel_refund_receipts(p_workspace, p_visit, p_me, p_shift) x where x.method = p_method and (x.own or not p_own)
            order by x.own desc, x.at desc, x.payment_id loop
    exit when rest <= 0; t := least(rest, c.left_amount); rest := rest - t;
    r := r || jsonb_build_object('payment_id', c.payment_id, 'amount', t);
  end loop;
  if rest > 0 then raise exception 'المبلغ أكبر من اللي اتدفع بالطريقة دي' using hint = 'amount_changed'; end if;
  return r;
end $$;
revoke all on function clinic_reception.cancel_refund_legs(uuid, uuid, uuid, uuid, text, numeric, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------- posting: Dr 2150 / Cr the method account
create function clinic_reception.cancel_refund_apply(p_id uuid, p_actor uuid, p_op text, p_reference text) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.cancel_refunds%rowtype; j uuid; j1 uuid; q uuid; g jsonb; ref text := btrim(coalesce(p_reference, '')); over_ boolean := false; sh uuid; rs clinic_reception.shifts%rowtype;
begin
  select * into x from clinic_reception.cancel_refunds where id = p_id for update;
  sh := x.shift_id;
  if x.settle = 'cash' then
    select * into rs from clinic_reception.shifts where id = x.shift_id for update;
    if rs.id is null or rs.status <> 'open' then raise exception 'وردية الموظف اللي هيرجّع الكاش اتقفلت — ارفض الطلب، ويتعمل من جديد' using hint = 'other_shift'; end if;
    ref := 'رد كاش ' || upper(left(x.id::text, 8));
  else
    perform clinic_reception.check_money_reference(x.workspace_id, x.settle, ref, 'out');
    select s.id into sh from clinic_reception.shifts s where s.workspace_id = x.workspace_id and s.cashier_id = p_actor and s.status = 'open' order by s.opened_at desc limit 1;
  end if;
  update clinic_reception.cancel_refunds set status = 'posting' where id = x.id;     -- its own reserved money is free again from here
  if x.amount > clinic_reception.credit_free(x.workspace_id, x.patient_id) then
    raise exception 'رصيد المريض بقى أقل من المبلغ — كلّم الحسابات' using hint = 'credit_used'; end if;
  for g in select * from jsonb_array_elements(x.legs) loop
    insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, status, created_by, reviewed_by, review_note)
    values (x.workspace_id, 'refund', (g->>'payment_id')::uuid, (g->>'amount')::numeric,
            jsonb_build_object('reference', ref, 'shift_id', sh, 'patient_id', x.patient_id, 'cancel_refund', x.id, 'method', x.settle),
            'إلغاء واسترداد — ' || coalesce(nullif(x.reason_text, ''), x.reason_code), 'كارت الزيارة', 'approved', x.created_by, x.decided_by,
            case when x.performed then coalesce(x.decide_note, 'اعتماد واحد للإلغاء والاسترداد') else 'من غير اعتماد — الخدمة ما اتعملتش' end) returning id into q;
    j := clinic_reception.post(x.workspace_id, 'refund', q, 'إلغاء واسترداد — رد فلوس للمريض', '2150', clinic_reception.method_account(x.settle), (g->>'amount')::numeric,
           jsonb_build_object('patient_id', x.patient_id, 'payment_id', g->>'payment_id', 'visit_id', x.visit_id, 'shift_id', sh, 'request_id', q,
                              'method', x.settle, 'reference', ref, 'cancel_refund', x.id));
    j1 := coalesce(j1, j);
  end loop;
  if not x.performed then over_ := clinic_reception.shift_returns_alert(x.shift_id, x.created_by, x.amount); end if;
  update clinic_reception.cancel_refunds set status = 'done', journal_id = j1, reference = ref, machine_op = case when x.settle = 'cash' then null else p_op end,
         over_cap = over_, done_by = p_actor, done_at = now() where id = x.id;
  insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
  values (x.workspace_id, p_actor, 'cancel_refund_paid', x.visit_id, jsonb_build_object('cancel_refund', x.id, 'amount', x.amount, 'method', x.settle, 'op', p_op,
          'reference', ref, 'journal_id', j1, 'over_cap', over_));
  return jsonb_build_object('id', x.id, 'status', 'done', 'amount', x.amount, 'settle', x.settle, 'over_cap', over_);
end $$;
revoke all on function clinic_reception.cancel_refund_apply(uuid, uuid, text, text) from public, anon, authenticated;

-- the ONE approval of a performed service: when its void is approved the money follows in the same transaction; a refusal leaves everything
create function clinic_reception.cancel_refund_after_review() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x clinic_reception.cancel_refunds%rowtype;
begin
  if new.kind <> 'service_void' or not (coalesce(new.payload, '{}'::jsonb) ? 'cancel_refund') or old.status <> 'pending' or new.status = 'pending' then return new; end if;
  select * into x from clinic_reception.cancel_refunds where id = (new.payload->>'cancel_refund')::uuid and status = 'waiting_approval' for update;
  if not found then return new; end if;
  update clinic_reception.cancel_refunds set decided_by = new.reviewed_by, decided_at = now(), decide_note = left(new.review_note, 300),
         status = case when new.status = 'rejected' then 'rejected' when settle in ('none', 'credit') then 'done' when settle = 'cash' then status else 'awaiting_machine' end,
         done_at = case when new.status = 'approved' and settle in ('none', 'credit') then now() end where id = x.id;
  if new.status = 'approved' and x.settle = 'cash' then perform clinic_reception.cancel_refund_apply(x.id, coalesce(new.reviewed_by, public.my_admin_id()), null, null);
  elsif new.status = 'approved' and x.settle not in ('none', 'credit')
        and x.amount > clinic_reception.credit_free_before_cancel_refund(x.workspace_id, x.patient_id) then
    raise exception 'رصيد المريض أقل من المبلغ المطلوب — ارفض الطلب، ويتعمل من جديد' using hint = 'credit_used'; end if;
  return new;
end $$;
revoke all on function clinic_reception.cancel_refund_after_review() from public, anon, authenticated;
create trigger trg_cancel_refund_after_review after update of status on clinic_reception.requests for each row execute function clinic_reception.cancel_refund_after_review();

create function clinic_reception.cancel_refund_json(x clinic_reception.cancel_refunds) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', x.id, 'visit_id', x.visit_id, 'appointment_id', x.appointment_id, 'status', x.status, 'performed', x.performed, 'settle', x.settle,
    'amount', x.amount, 'reason_code', x.reason_code, 'at', x.created_at, 'done_at', x.done_at, 'note', x.decide_note, 'over_cap', x.over_cap,
    'pay_day', (select max(p.created_at) from clinic_reception.payments p where p.id in (select (g->>'payment_id')::uuid from jsonb_array_elements(x.legs) g)),
    'services', (select string_agg(coalesce(o.snapshot->>'name', 'خدمة'), ' + ' order by o.created_at) from clinic_reception.orders o where o.id = any(x.order_ids)))
$$;
revoke all on function clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds) from public, anon, authenticated;

-- ---------------------------------------------------------------- the one RPC of the visit card
-- who may use it: the person who collects AND books. One check for the button, the sheet and the submit, so a button never ends in a refusal.
-- «تنفيذ» is not asked for: nothing is performed here. clinic_reception.access itself is untouched.
create function clinic_reception.cancel_refund_access(p_workspace uuid) returns uuid
language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_reception.access(p_workspace, 'book');
  return clinic_reception.access(p_workspace, 'collect');
end $$;
revoke all on function clinic_reception.cancel_refund_access(uuid) from public, anon, authenticated;

create function public.clinic_reception_cancel_refund(p_workspace uuid, p_action text, p_payload jsonb default '{}', p_token uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; p jsonb := coalesce(p_payload, '{}'); v clinic_reception.visits%rowtype; x clinic_reception.cancel_refunds%rowtype; s jsonb; q jsonb; ids uuid[]; aps uuid[];
  pick text; code text; why text; label text; o uuid; h record; r uuid; can boolean := false; amt numeric; ref text; op text; hret numeric := 0;
begin
  if p_action = 'board' then
    perform clinic_reception.access(p_workspace, 'view');
    begin perform clinic_reception.cancel_refund_access(p_workspace); can := true;
    exception when others then can := false; end;
    begin select array_agg(t::uuid) into aps from jsonb_array_elements_text(coalesce(p->'appointment_ids', '[]'::jsonb)) t; exception when others then aps := null; end;
    return jsonb_build_object('can', can, 'rows', coalesce((select jsonb_agg(jsonb_build_object('appointment_id', y.appointment_id, 'visit_id', y.id,
        'can', can and exists (select 1 from clinic_reception.orders z where z.visit_id = y.id and ((z.status = 'ordered' and y.status = 'open')
                 or (z.status = 'completed' and z.entitlement_id is null and exists (select 1 from clinic_reception.invoices i where i.order_id = z.id and i.kind = 'service')))),
        'items', coalesce((select jsonb_agg(clinic_reception.cancel_refund_json(c) order by c.created_at desc) from (select * from clinic_reception.cancel_refunds k
                   where k.visit_id = y.id and (k.settle <> 'none' or k.performed) order by k.created_at desc limit 3) c), '[]'::jsonb)))
      from clinic_reception.visits y where y.workspace_id = p_workspace and y.appointment_id = any(aps[1:300])), '[]'::jsonb));
  end if;

  me := clinic_reception.cancel_refund_access(p_workspace);
  if p_action in ('context', 'submit') then
    select * into v from clinic_reception.visits t where t.workspace_id = p_workspace
       and case when nullif(p->>'visit_id', '') is not null then t.id = (p->>'visit_id')::uuid else t.appointment_id = nullif(p->>'appointment_id', '')::uuid end;
    if v.id is null then raise exception 'الزيارة مش موجودة'; end if;
    if jsonb_typeof(p->'order_ids') = 'array' then select coalesce(array_agg(distinct t::uuid), '{}') into ids from jsonb_array_elements_text(p->'order_ids') t; end if;
  end if;

  if p_action = 'context' then
    return clinic_reception.cancel_refund_state(p_workspace, v.id, me, ids);

  elsif p_action = 'submit' then
    if p_token is null then raise exception 'مفتاح العملية مطلوب'; end if;
    select * into x from clinic_reception.cancel_refunds where created_by = me and token = p_token;
    if found then
      if x.visit_id <> v.id then raise exception 'مفتاح مستخدم لعملية أخرى'; end if;
      return clinic_reception.cancel_refund_json(x) || '{"replayed": true}';
    end if;
    code := p->>'reason_code'; why := nullif(btrim(coalesce(p->>'reason_text', '')), ''); pick := coalesce(nullif(p->>'settle', ''), 'none');
    if code is null or code not in ('changed_mind', 'wrong_service', 'doctor_excused', 'other') then raise exception 'اختار السبب' using hint = 'reason'; end if;
    if code = 'other' and length(coalesce(why, '')) < 3 then raise exception 'اكتب السبب' using hint = 'reason'; end if;
    if length(coalesce(why, '')) > 300 then raise exception 'السبب طويل' using hint = 'reason'; end if;
    if ids is null or cardinality(ids) = 0 then raise exception 'اختار الخدمة اللي هتتلغي' using hint = 'services'; end if;
    label := case code when 'changed_mind' then 'المريض مش عايز يكمّل' when 'wrong_service' then 'الخدمة اتسجلت غلط' when 'doctor_excused' then 'الدكتور اعتذر' else 'سبب تاني' end
             || coalesce(' — ' || why, '');
    perform 1 from clinic_reception.visits where id = v.id for update;
    perform 1 from clinic_reception.shifts where workspace_id = p_workspace and cashier_id = me and status = 'open' for update;
    perform 1 from clinic_reception.orders where id = any(ids) for update;
    s := clinic_reception.cancel_refund_state(p_workspace, v.id, me, ids); q := s->'quote';
    if not (q->>'ok')::boolean then raise exception '%', q->>'why' using hint = 'not_allowed'; end if;
    amt := (q->>'amount')::numeric;
    if nullif(p->>'expect_amount', '') is not null and (p->>'expect_amount')::numeric <> amt then
      raise exception 'المبلغ اتغيّر من وقت ما فتحت الشاشة — راجعه تاني' using hint = 'amount_changed'; end if;
    if amt = 0 then pick := 'none';
    elsif pick = 'none' then raise exception 'اختار الفلوس تروح فين' using hint = 'settle';
    elsif not exists (select 1 from jsonb_array_elements(q->'options') t where t->>'settle' = pick and (t->>'ok')::boolean) then
      raise exception '%', coalesce((select t->>'why' from jsonb_array_elements(q->'options') t where t->>'settle' = pick), 'الطريقة دي مش متاحة للمبلغ ده') using hint = 'settle'; end if;

    insert into clinic_reception.cancel_refunds(workspace_id, visit_id, appointment_id, patient_id, order_ids, performed, settle, amount, legs, shift_id, created_by,
                                                reason_code, reason_text, status, token)
    values (p_workspace, v.id, v.appointment_id, v.patient_id, ids, (q->>'performed')::boolean, pick, amt,
            case when pick in ('none', 'credit') then '[]'::jsonb
                 else clinic_reception.cancel_refund_legs(p_workspace, v.id, me, (s->>'shift_id')::uuid, pick, amt, not (q->>'performed')::boolean) end,
            case when pick in ('none', 'credit') then null else (s->>'shift_id')::uuid end, me, code, why,
            case when (q->>'performed')::boolean then 'waiting_approval' when pick in ('none', 'credit') then 'done' when pick = 'cash' then 'posting' else 'awaiting_machine' end, p_token)
    returning * into x;

    if x.performed then
      insert into clinic_reception.requests(workspace_id, kind, subject_id, amount, payload, reason, evidence, created_by)
      select p_workspace, 'service_void', i.id, 0, jsonb_build_object('kind', 'service_void', 'subject_id', i.id, 'cancel_refund', x.id, 'refund_settle', x.settle,
               'refund_amount', x.amount, 'visit_id', v.id, 'appointment_id', v.appointment_id), label, 'كارت الزيارة — إلغاء واسترداد', me
        from clinic_reception.invoices i where i.order_id = ids[1] and i.kind = 'service' returning id into r;
      update clinic_reception.cancel_refunds set request_id = r where id = x.id;
    else
      -- cash that never became a receipt goes back first, then the orders, then the posted money
      if (q->>'hold_return')::numeric > 0 then
        for h in select t.id, t.amount from clinic_reception.pre_service_holds t where t.workspace_id = p_workspace and t.status = 'pending' and t.holder_id = me
                    and (t.visit_id = v.id or (t.visit_id is null and t.appointment_id = v.appointment_id)) loop
          perform public.clinic_reception_holds(p_workspace, 'return', jsonb_build_object('id', h.id, 'reason', label), md5(p_token::text || h.id::text)::uuid);
          hret := hret + h.amount;
        end loop;
      end if;
      foreach o in array ids loop
        -- the same update + audit row as the command 'order_cancel' (which asks for «تنفيذ»); the triggers on orders run as usual
        update clinic_reception.orders set status = 'cancelled' where workspace_id = p_workspace and id = o and visit_id = v.id and status = 'ordered';
        if not found then raise exception 'لا يمكن إلغاء خدمة منفذة' using hint = 'not_allowed'; end if;
        insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, me, 'order_cancel', o, jsonb_build_object('reason', label, 'cancel_refund', x.id));
      end loop;
      if pick = 'cash' then perform clinic_reception.cancel_refund_apply(x.id, me, null, null);
      elsif pick in ('none', 'credit') then update clinic_reception.cancel_refunds set done_by = me, done_at = now() where id = x.id; end if;
      if hret > 0 then update clinic_reception.cancel_refunds set hold_returned = hret where id = x.id; end if;
      -- nothing left on the visit → it closes; a wrongly entered service leaves it open for the right one
      if (q->>'closes_visit')::boolean and code <> 'wrong_service' then
        update clinic_reception.visits set status = 'completed', closed_at = now(),
               close_note = left('إلغاء واسترداد — ' || label || coalesce(' — ملاحظة سابقة: ' || nullif(close_note, ''), ''), 1000) where id = v.id and status = 'open';
        update clinic_reception.appointments set status = 'no_show' where id = v.appointment_id and status in ('booked', 'arrived');
        if to_regclass('clinic_reception.queue_entries') is not null then
          begin execute 'update clinic_reception.queue_entries set status = ''cancelled'', updated_by = $1, updated_at = now() where appointment_id = $2 and status <> ''done'''
                  using me, v.appointment_id;
          exception when others then null; end;
        end if;
      end if;
    end if;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (p_workspace, me, 'cancel_refund', v.id, jsonb_build_object('cancel_refund', x.id, 'orders', to_jsonb(ids), 'performed', x.performed, 'settle', pick,
            'amount', amt, 'hold_returned', hret, 'reason', label, 'request_id', r));
    select * into x from clinic_reception.cancel_refunds where id = x.id;
    return clinic_reception.cancel_refund_json(x) || jsonb_build_object('hold_returned', hret, 'visit_closed', (select status <> 'open' from clinic_reception.visits where id = v.id));

  elsif p_action in ('finish', 'keep_credit') then
    select * into x from clinic_reception.cancel_refunds where id = nullif(p->>'id', '')::uuid and workspace_id = p_workspace for update;
    if not found then raise exception 'العملية مش موجودة'; end if;
    if p_action = 'keep_credit' then
      if x.status = 'kept_credit' then return clinic_reception.cancel_refund_json(x) || '{"replayed": true}'; end if;
      if x.status <> 'awaiting_machine' then raise exception 'العملية دي مش مستنية رقم'; end if;
      why := nullif(btrim(coalesce(p->>'reason', '')), '');
      if length(coalesce(why, '')) < 3 then raise exception 'اكتب السبب' using hint = 'reason'; end if;
      update clinic_reception.cancel_refunds set status = 'kept_credit', done_by = me, done_at = now(), decide_note = left(why, 300) where id = x.id returning * into x;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (p_workspace, me, 'cancel_refund_kept_credit', x.visit_id, jsonb_build_object('cancel_refund', x.id, 'amount', x.amount, 'reason', why));
      return clinic_reception.cancel_refund_json(x);
    end if;
    ref := btrim(coalesce(p->>'reference', '')); op := case when x.settle = 'pos' then p->>'op' else 'transfer' end;
    if x.status = 'done' and x.reference = ref then return clinic_reception.cancel_refund_json(x) || '{"replayed": true}'; end if;
    if x.status <> 'awaiting_machine' then raise exception 'العملية دي مش مستنية رقم'; end if;
    if op is null or op not in ('void', 'refund', 'transfer') then raise exception 'اختار عملت إيه على الماكينة: إلغاء عملية ولا رد عملية' using hint = 'op'; end if;
    if length(ref) < 4 then raise exception 'اكتب رقم العملية الجديد' using hint = 'reference'; end if;
    perform clinic_reception.cancel_refund_apply(x.id, me, op, ref);
    select * into x from clinic_reception.cancel_refunds where id = x.id;
    return clinic_reception.cancel_refund_json(x);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_reception_cancel_refund(uuid, text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_reception_cancel_refund(uuid, text, jsonb, uuid) to authenticated;

-- ---------------------------------------------------------------- the accounts: «راجعت» after the fact
create function public.clinic_finance_cancel_refund_review(p_id uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); x clinic_reception.cancel_refunds%rowtype;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if not (public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false)) then
    raise exception 'المراجعة للحسابات فقط' using errcode = '42501'; end if;
  select * into x from clinic_reception.cancel_refunds where id = p_id for update;
  if not found or x.performed or x.settle in ('none', 'credit') then raise exception 'العملية غير موجودة'; end if;
  if me in (x.created_by, x.done_by) then raise exception 'لا يراجع الموظف عمليته' using errcode = '42501'; end if;
  if x.status <> 'done' then raise exception 'العملية لم تتم بعد'; end if;
  if x.reviewed_at is null then
    update clinic_reception.cancel_refunds set reviewed_by = me, reviewed_at = now(), review_note = left(nullif(btrim(coalesce(p_note, '')), ''), 300) where id = x.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
    values (x.workspace_id, me, 'cancel_refund_reviewed', x.visit_id, jsonb_build_object('cancel_refund', x.id, 'note', p_note));
  end if;
  return jsonb_build_object('status', 'reviewed', 'id', x.id);
end $$;
revoke all on function public.clinic_finance_cancel_refund_review(uuid, text) from public, anon;
grant execute on function public.clinic_finance_cancel_refund_review(uuid, text) to authenticated;

-- «للمراجعة النهاردة»: the paid refunds nobody reviewed yet (source 'cancel_refund'), and on the one approval of a performed service what
-- happens to the money (refund_settle / refund_amount). Wrapper by rename; read only.
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_cancel_refund;
revoke all on function clinic_finance.review_inbox_before_cancel_refund() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- cancel_refund wrapper
declare r jsonb := clinic_finance.review_inbox_before_cancel_refund(); me uuid := public.my_admin_id(); x jsonb; n int; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if jsonb_typeof(r->'requests') = 'array' and jsonb_array_length(r->'requests') > 0 then
      r := jsonb_set(r, '{requests}', (select jsonb_agg(case when c.id is null then e else e || jsonb_build_object('refund_settle', c.settle, 'refund_amount', c.amount,
               'refund_blocked', case when c.settle = 'cash' and not exists (select 1 from clinic_reception.shifts rs where rs.id = c.shift_id and rs.status = 'open')
                                      then 'وردية الموظف اتقفلت — ارفض الطلب، ويتعمل من جديد' end) end order by o)
             from jsonb_array_elements(r->'requests') with ordinality t(e, o)
             left join clinic_reception.cancel_refunds c on e->>'source' = 'rx_request' and e->>'kind' = 'service_void' and c.request_id::text = e->>'id'));
    end if;
    if public.has_role('financial_manager') or public.has_role('general_manager') or public.has_role('super_admin') or coalesce(clinic_finance.allowed('review'), false) then
      select coalesce(jsonb_agg(jsonb_build_object('source', 'cancel_refund', 'kind', 'cancel_refund', 'id', c.id, 'status', c.status, 'amount', c.amount,
               'settle', c.settle, 'reason_code', c.reason_code, 'reason', c.reason_text, 'over_cap', c.over_cap, 'at', c.done_at, 'visit_id', c.visit_id,
               'shift_id', c.shift_id, 'by', (select a.name from public.admins a where a.id = c.created_by), 'mine', me in (c.created_by, coalesce(c.done_by, c.created_by)),
               'late', (c.done_at at time zone 'Africa/Cairo')::date < today, 'actions', '["reviewed"]'::jsonb, 'note_required', false,
               'rpc', 'clinic_finance_cancel_refund_review', 'action', 'reviewed') order by c.over_cap desc, c.done_at), '[]'::jsonb) into x
        from clinic_reception.cancel_refunds c where c.status = 'done' and c.reviewed_at is null and not c.performed and c.settle not in ('none', 'credit');
      if jsonb_array_length(x) > 0 then
        select count(*) into n from jsonb_array_elements(x) e where not (e->>'mine')::boolean;
        r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
        r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
        r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
      end if;
    end if;
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<

do $t$
declare ws uuid; rs clinic_reception.shifts%rowtype; c_uid uuid; c_id uuid; o_uid uuid; o_id uuid; fm_uid uuid; p_uid uuid; fm_id uuid; prov uuid; svc uuid; price numeric; snap jsonb;
  pts uuid[] := '{}'; aps uuid[] := '{}'; vis uuid[] := '{}'; ords uuid[] := '{}'; share numeric; i int; p uuid; a uuid; v uuid; o1 uuid; cash0 numeric; cash1 numeric; cash2 numeric;
  r1 jsonb; r2 jsonb; r3 jsonb; r4 jsonb; r5 jsonb; ctx jsonb; octx jsonb; ib jsonb; rv jsonb; e1 text; e2 text; e3 text; e4 text; e5 text; e6 text; n0 int; n1 int; tk uuid := gen_random_uuid();
  jl text; req uuid; msg text; x_uid uuid; m_uid uuid; bd jsonb; t0 timestamptz := (((now() at time zone 'Africa/Cairo')::date - 1) + time '03:00') at time zone 'Africa/Cairo'; ref text := 'CRT-' || substr(md5(random()::text), 1, 8); st text;
begin
  select w.id into ws from clinic_reception.workspaces w where w.mode = 'live' order by w.id limit 1;
  select s.* into rs from clinic_reception.shifts s join _fx x on x.rs = s.id;
  if rs.id is null then insert into _r(step, ok, detail) select '00 fixture', false, 'no shift for the throwaway cashier: ' || why from _fx; return; end if;
  select x.c_uid, x.c_id into c_uid, c_id from _fx x;
  select xr_a.user_id, xr_a.id into o_uid, o_id from public.admins xr_a where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null and xr_a.id <> c_id
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.id limit 1;
  select ad.user_id, ad.id into fm_uid, fm_id from public.admins ad where ad.active and ad.user_id is not null and ad.id <> c_id
     and ad.role in ('financial_manager', 'super_admin') order by (ad.role = 'financial_manager') desc, ad.id limit 1;
  select pr.id, sv.id, sv.price, to_jsonb(sv) into prov, svc, price, snap
    from clinic_reception.services sv join clinic_reception.providers pr on pr.workspace_id = sv.workspace_id and pr.department = sv.department and pr.active
   where sv.workspace_id = ws and sv.active and sv.price > 0 order by (sv.price between 100 and 1000) desc, sv.id, pr.id limit 1;
  insert into _r(step, ok, detail) values ('00 fixture', prov is not null and fm_id is not null, 'shift ' || rs.id || ' · other reception ' || coalesce(o_id::text, '-') || ' · approver ' || coalesce(fm_id::text, '-'));
  if prov is null or fm_id is null then return; end if;
  for i in 1..5 loop
    insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by)
    values (ws, ref || '-' || i, 'مريض تجربة ' || i, '0109' || lpad((floor(random() * 10000000))::int::text, 7, '0'), c_id) returning id into p;
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, source, status, created_by)
    values (ws, p, prov, svc, t0 + i * interval '30 minutes', t0 + i * interval '30 minutes' + interval '10 minutes', 'unknown', 'arrived', c_id) returning id into a;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by) values (ws, a, p, 'open', c_id) returning id into v;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, price, snapshot, created_by) values (ws, v, svc, prov, price, snap, c_id) returning id into o1;
    pts := pts || p; aps := aps || a; vis := vis || v; ords := ords || o1;
  end loop;
  share := clinic_reception.order_patient_estimate(ords[1]);
  cash0 := clinic_finance.cash_limit(rs.finance_shift_id);
  select count(*) into n0 from public.task_notifications where kind = 'review' and message like 'تنبيه للمراجعة: رد فلوس%';

  -- ===== the cashier: 4 cash receipts + 1 Visa, then the new screen
  insert into clinic_reception.payment_proofs(workspace_id, admin_id, reference, path) values (ws, c_id, ref || '-4', 'dry-run/' || gen_random_uuid());
  perform pg_temp.sign_in(c_uid);
  insert into _r(step, ok, detail) values ('00 the cashier may collect and book, on a collection drawer', pg_temp.can(ws, 'collect') and pg_temp.can(ws, 'book') and coalesce((select kind from _stray where shift = rs.finance_shift_id), '-') = 'collection',
    'collect=' || pg_temp.can(ws, 'collect') || ' book=' || pg_temp.can(ws, 'book') || ' execute=' || pg_temp.can(ws, 'execute') || ' · drawer ' || coalesce((select kind from _stray where shift = rs.finance_shift_id), '-'));
  execute 'set local role authenticated';
  begin
    for i in 1..5 loop
      perform public.clinic_reception_command(ws, 'collect', jsonb_build_object('patient_id', pts[i], 'method', case when i = 4 then 'pos' else 'cash' end,
                'amount', share::text, 'reference', ref || '-' || i, 'shift_id', rs.id), gen_random_uuid());
    end loop;
  exception when others then e1 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('01 collect as the cashier (real command)', e1 is null, coalesce(e1, '4 cash + 1 Visa of ' || share));
  if e1 is not null then return; end if;
  cash1 := clinic_finance.cash_limit(rs.finance_shift_id);

  execute 'set local role authenticated';
  bd := public.clinic_reception_cancel_refund(ws, 'board', jsonb_build_object('appointment_ids', to_jsonb(aps)), null);
  begin ctx := public.clinic_reception_cancel_refund(ws, 'context', jsonb_build_object('visit_id', vis[1], 'order_ids', jsonb_build_array(ords[1])), null); exception when others then e6 := sqlerrm; end;
  begin r1 := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[1], 'order_ids', jsonb_build_array(ords[1]), 'settle', 'cash', 'reason_code', 'changed_mind', 'expect_amount', ctx#>>'{quote,amount}'), tk);
  exception when others then e1 := sqlerrm; end;
  begin r5 := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[1], 'order_ids', jsonb_build_array(ords[1]), 'settle', 'cash', 'reason_code', 'changed_mind'), tk);
  exception when others then e5 := sqlerrm; end;
  begin r2 := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[2], 'order_ids', jsonb_build_array(ords[2]), 'settle', 'cash', 'reason_code', 'doctor_excused'), gen_random_uuid());
  exception when others then e2 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('02 context: free, full amount, cash allowed', (ctx#>>'{quote,ok}')::boolean and (ctx#>>'{quote,amount}')::numeric = share
    and exists (select 1 from jsonb_array_elements(ctx#>'{quote,options}') t where t->>'settle' = 'cash' and (t->>'ok')::boolean), coalesce(e6, (ctx->'quote')::text));
  insert into _r(step, ok, detail) values ('02 the button shows exactly when submit works', (bd->>'can')::boolean and r1 is not null, 'button=' || (bd->>'can') || ' submit=' || coalesce(e1, 'works'));
  select status into st from clinic_reception.visits where id = vis[1];
  insert into _r(step, ok, detail) values ('03 cancel + cash back, no approval, visit closed', r1->>'status' = 'done' and (r1->>'amount')::numeric = share and st = 'completed'
    and (select status from clinic_reception.orders where id = ords[1]) = 'cancelled', coalesce(e1, r1->>'status') || ' visit=' || coalesce(st, '-'));
  select string_agg(l.account || ' ' || (l.debit - l.credit)::numeric(14,2), ', ' order by l.debit desc) into jl from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
   where j.source = 'refund' and j.dimensions->>'cancel_refund' = r1->>'id';
  insert into _r(step, ok, detail) values ('04 posted Dr 2150 / Cr 1111, credit 0', jl = '2150 ' || share::numeric(14,2) || ', 1111 -' || share::numeric(14,2) and clinic_reception.credit_free(ws, pts[1]) = 0, coalesce(jl, '-'));
  insert into _r(step, ok, detail) values ('05 the same token replays', (r5->>'replayed')::boolean, coalesce(e5, 'replayed'));
  insert into _r(step, ok, detail) values ('06 no refund request waits', not exists (select 1 from clinic_reception.requests q where q.payload->>'cancel_refund' in (r1->>'id', r2->>'id') and q.status = 'pending'), coalesce(e2, r2->>'status'));

  -- the main-treasury user: collects, does not book → no button, and the server refuses too
  e4 := null; m_uid := null;
  for x_uid in select ad.user_id from public.admins ad left join clinic_finance.shifts f on f.cashier_id = ad.id and f.is_main and f.status = 'open'
                where ad.active and ad.user_id is not null and ad.id <> c_id and (f.id is not null or ad.role in ('accountant', 'financial_manager'))
                order by (f.id is not null) desc, ad.id loop
    perform pg_temp.sign_in(x_uid);
    if pg_temp.can(ws, 'collect') and not pg_temp.can(ws, 'book') then m_uid := x_uid; exit; end if;
  end loop;
  if m_uid is null then insert into _r(step, ok, detail) values ('02 main-treasury user (collects, does not book)', true, 'SKIPPED: no such user');
  else
    execute 'set local role authenticated';
    begin bd := public.clinic_reception_cancel_refund(ws, 'board', jsonb_build_object('appointment_ids', to_jsonb(aps)), null); exception when others then bd := '{"can":false}'; end;
    begin perform public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[3], 'order_ids', jsonb_build_array(ords[3]), 'settle', 'credit', 'reason_code', 'changed_mind'), gen_random_uuid());
    exception when others then e4 := sqlerrm; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('02 main-treasury user (collects, does not book): no button, submit refused', not (bd->>'can')::boolean
      and not exists (select 1 from jsonb_array_elements(coalesce(bd->'rows', '[]'::jsonb)) z where (z->>'can')::boolean) and e4 is not null, 'button=' || (bd->>'can') || ' submit=' || coalesce(e4, 'WENT THROUGH'));
    e4 := null;
  end if;

  -- another reception user: the cash is not hers
  if o_uid is not null then
    perform pg_temp.sign_in(o_uid); execute 'set local role authenticated';
    begin octx := public.clinic_reception_cancel_refund(ws, 'context', jsonb_build_object('visit_id', vis[3], 'order_ids', jsonb_build_array(ords[3])), null); exception when others then e3 := sqlerrm; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('07 another reception user cannot take that cash', e3 is not null
      or not exists (select 1 from jsonb_array_elements(octx#>'{quote,options}') t where t->>'settle' = 'cash' and (t->>'ok')::boolean), coalesce(e3, (octx#>'{quote,options}')::text));
  end if;

  -- the third return of the shift: goes through, the manager is told
  e3 := null; perform pg_temp.sign_in(c_uid); execute 'set local role authenticated';
  begin r3 := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[3], 'order_ids', jsonb_build_array(ords[3]), 'settle', 'cash', 'reason_code', 'other', 'reason_text', 'تجربة'), gen_random_uuid());
  exception when others then e3 := sqlerrm; end;
  -- Visa
  begin r4 := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[4], 'order_ids', jsonb_build_array(ords[4]), 'settle', 'pos', 'reason_code', 'changed_mind'), gen_random_uuid());
  exception when others then e4 := sqlerrm; end;
  execute 'reset role';
  select count(*), max(message) into n1, msg from public.task_notifications where kind = 'review' and message like 'تنبيه للمراجعة: رد فلوس%';
  insert into _r(step, ok, detail) values ('08 third return is not blocked + the manager is notified (no patient data)', r3->>'status' = 'done' and (r3->>'over_cap')::boolean and n1 > n0 and msg not like '%مريض تجربة%',
    coalesce(e3, r3->>'status') || ' notifications +' || (n1 - n0));
  insert into _r(step, ok, detail) values ('09 Visa: cancelled, waits for the machine, money reserved', r4->>'status' = 'awaiting_machine' and clinic_reception.credit_free(ws, pts[4]) = 0
    and clinic_reception.credit_free_before_cancel_refund(ws, pts[4]) = share, coalesce(e4, r4->>'status'));
  e4 := null; e5 := null; execute 'set local role authenticated';
  begin perform public.clinic_reception_cancel_refund(ws, 'finish', jsonb_build_object('id', r4->>'id', 'op', 'void', 'reference', ref || '-4'), gen_random_uuid()); exception when others then e5 := sqlerrm; end;
  begin r4 := public.clinic_reception_cancel_refund(ws, 'finish', jsonb_build_object('id', r4->>'id', 'op', 'void', 'reference', ref || '-VOID'), gen_random_uuid()); exception when others then e4 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('10 the old machine number is refused', e5 is not null, coalesce(e5, 'NOT refused'));
  insert into _r(step, ok, detail) values ('11 the new number posts it', r4->>'status' = 'done' and clinic_reception.credit_free_before_cancel_refund(ws, pts[4]) = 0, coalesce(e4, r4->>'status'));
  cash2 := clinic_finance.cash_limit(rs.finance_shift_id);
  insert into _r(step, ok, detail) values ('12 drawer: 4 receipts in, 3 back', cash1 - cash0 = 4 * share and cash1 - cash2 = 3 * share, 'before=' || cash0 || ' collected=' || cash1 || ' now=' || cash2);

  -- ===== performed: ONE approval (only if the real «تنفيذ» accepts the fixture)
  -- performed by someone who may perform (the cashier, else the first user who may); the cashier still does the cancel + refund herself
  p_uid := null;
  for x_uid in select ad.user_id from public.admins ad where ad.active and ad.user_id is not null and ad.id <> c_id and ad.role in ('reception', 'nurse', 'nursing', 'head_nursing', 'super_admin')
                order by (ad.role = 'super_admin'), ad.id loop
    perform pg_temp.sign_in(x_uid); if pg_temp.can(ws, 'execute') then p_uid := x_uid; exit; end if;
  end loop;
  foreach x_uid in array array[c_uid, p_uid] loop
    exit when x_uid is null or exists (select 1 from clinic_reception.invoices x where x.order_id = ords[5]);
    e1 := null; e2 := null; perform pg_temp.sign_in(x_uid); execute 'set local role authenticated';
    begin perform public.clinic_reception_command(ws, 'execute', jsonb_build_object('id', ords[5], 'materials', '[]'::jsonb, 'additional_confirmed', true), gen_random_uuid()); exception when others then e1 := sqlerrm; end;
    execute 'reset role';
    -- on live «تنفيذ» is posted at the end of the visit
    if e1 is null and not exists (select 1 from clinic_reception.invoices x where x.order_id = ords[5]) then
      execute 'set local role authenticated';
      begin perform public.clinic_reception_command(ws, 'visit_close', jsonb_build_object('id', vis[5], 'reason', 'dry-run'), gen_random_uuid()); exception when others then e1 := sqlerrm; end;
      execute 'reset role'; end if;
  end loop;
  perform pg_temp.sign_in(c_uid);
  if e1 is not null or not exists (select 1 from clinic_reception.invoices x where x.order_id = ords[5]) then
    insert into _r(step, ok, detail) values ('13 performed service', true, 'SKIPPED: «تنفيذ» did not post on the fixture — ' || coalesce(e1, 'kept for the visit end'));
  else
    execute 'set local role authenticated';
    begin
      ctx := public.clinic_reception_cancel_refund(ws, 'context', jsonb_build_object('visit_id', vis[5], 'order_ids', jsonb_build_array(ords[5])), null);
      r5 := public.clinic_reception_cancel_refund(ws, 'submit', jsonb_build_object('visit_id', vis[5], 'order_ids', jsonb_build_array(ords[5]), 'reason_code', 'wrong_service',
              'settle', case when (ctx#>>'{quote,amount}')::numeric > 0 then 'cash' else 'none' end), gen_random_uuid());
    exception when others then e2 := sqlerrm; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('13 performed service: waits for ONE approval, drawer untouched', r5->>'status' = 'waiting_approval' and clinic_finance.cash_limit(rs.finance_shift_id) = cash2, coalesce(e2, (ctx->'quote')::text));
    select request_id into req from clinic_reception.cancel_refunds where id = (r5->>'id')::uuid;
    if req is not null then
      e2 := null; perform pg_temp.sign_in(fm_uid); execute 'set local role authenticated';
      begin perform public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', req, 'approve', true, 'note', 'dry-run'), gen_random_uuid()); exception when others then e2 := sqlerrm; end;
      execute 'reset role';
      select status into st from clinic_reception.cancel_refunds where id = (r5->>'id')::uuid;
      insert into _r(step, ok, detail) values ('14 the approval voids it and pays from the cashier''s drawer', st = 'done' and clinic_finance.cash_limit(rs.finance_shift_id) = cash2 - (r5->>'amount')::numeric,
        coalesce(e2, 'status=' || st || ' amount=' || (r5->>'amount')));
    end if;
  end if;

  -- ===== the accounts
  e1 := null; e2 := null; perform pg_temp.sign_in(fm_uid); execute 'set local role authenticated';
  ib := public.clinic_review_inbox();
  begin rv := public.clinic_finance_cancel_refund_review((r1->>'id')::uuid, 'dry-run'); exception when others then e1 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('15 inbox shows them for review', (select count(*) from jsonb_array_elements(coalesce(ib->'requests', '[]'::jsonb)) e where e->>'source' = 'cancel_refund') >= 4, 'visible=' || coalesce(ib->>'visible', '-'));
  insert into _r(step, ok, detail) values ('16 «راجعت»', rv->>'status' = 'reviewed', coalesce(e1, rv::text));
  perform pg_temp.sign_in(c_uid); execute 'set local role authenticated';
  begin perform public.clinic_finance_cancel_refund_review((r2->>'id')::uuid, null); exception when others then e2 := sqlerrm; end;
  execute 'reset role';
  insert into _r(step, ok, detail) values ('17 the cashier cannot review her own', e2 is not null, coalesce(e2, 'NOT refused'));
  -- the guard: a drawer that is not the main treasury refuses it; the main treasury has always been allowed to pay out. Every open drawer, before = after
  for o1 in select shift from _stray loop
    select a.user_id into x_uid from _stray k join public.admins a on a.id = k.cashier where k.shift = o1; perform pg_temp.sign_in(x_uid);
    insert into _r(step, ok, detail) select '18 stray refund on an open drawer: same answer as before the migration', k.msg is not distinct from n.msg
        and (n.msg is not null or k.kind = 'main' or not exists (select 1 from clinic_finance.registers where treasury_kind = 'main')) and not clinic_reception.cancel_refund_drawer_ok(gen_random_uuid(), o1, 1),
        'kind=' || k.kind || case when o1 = rs.finance_shift_id then ' (this cashier)' else '' end || ' · before: ' || coalesce(k.msg, 'let through') || ' · after: ' || coalesce(n.msg, 'let through')
      from _stray k, (select pg_temp.stray(k2.shift, k2.cashier) msg from _stray k2 where k2.shift = o1) n where k.shift = o1;
  end loop;
end $t$;

-- clean the fixture's operations so the rollback body can run, then check every function is back
delete from clinic_reception.cancel_refunds;

-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_reception.cancel_refunds') is null or to_regprocedure('clinic_finance.review_inbox_before_cancel_refund()') is null then
    raise exception 'ملف «إلغاء واسترداد» (20261222110000) مش متطبّق'; end if;
  if exists (select 1 from clinic_reception.cancel_refunds) then raise exception 'فيه عمليات إلغاء واسترداد متسجلة — مينفعش الرجوع'; end if;
end $$;
drop function public.clinic_review_inbox();
alter function clinic_finance.review_inbox_before_cancel_refund() rename to clinic_review_inbox;
alter function clinic_finance.clinic_review_inbox() set schema public;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop function public.clinic_finance_cancel_refund_review(uuid, text);
drop function public.clinic_reception_cancel_refund(uuid, text, jsonb, uuid);
drop function clinic_reception.cancel_refund_access(uuid);
drop trigger trg_cancel_refund_after_review on clinic_reception.requests;
drop trigger trg_arrival_void_alert on clinic_reception.arrival_voids;
do $$ begin
  execute (select def from clinic_reception.cancel_refund_saved where name = 'cash_line_guard');
  execute (select def from clinic_reception.cancel_refund_saved where name = 'arrival_void_state');
end $$;
drop function clinic_reception.credit_free(uuid, uuid);
alter function clinic_reception.credit_free_before_cancel_refund(uuid, uuid) rename to credit_free;
revoke all on function clinic_reception.credit_free(uuid, uuid) from public, anon, authenticated;
drop function clinic_reception.cancel_refund_after_review();
drop function clinic_reception.arrival_void_alert();
drop function clinic_reception.cancel_refund_apply(uuid, uuid, text, text);
drop function clinic_reception.cancel_refund_legs(uuid, uuid, uuid, uuid, text, numeric, boolean);
drop function clinic_reception.cancel_refund_state(uuid, uuid, uuid, uuid[]);
drop function clinic_reception.cancel_refund_receipts(uuid, uuid, uuid, uuid);
drop function clinic_reception.cancel_refund_json(clinic_reception.cancel_refunds);
drop function clinic_reception.shift_returns_alert(uuid, uuid, numeric);
drop function clinic_reception.shift_returns(uuid, uuid, uuid);
drop function clinic_reception.cancel_refund_drawer_ok(uuid, uuid, numeric);
drop table clinic_reception.cancel_refunds;
drop table clinic_reception.cancel_refund_saved;
-- <<< rollback <<<

insert into _r(step, ok, detail) select '19 rollback: ' || name || ' back', h = md5(pg_get_functiondef(name::regprocedure)), h from _md5;
insert into _r(step, ok, detail) values ('20 rollback: table + RPCs gone', to_regclass('clinic_reception.cancel_refunds') is null
  and to_regprocedure('public.clinic_reception_cancel_refund(uuid,text,jsonb,uuid)') is null, '');
select step, ok, detail from _r order by n;
rollback;
