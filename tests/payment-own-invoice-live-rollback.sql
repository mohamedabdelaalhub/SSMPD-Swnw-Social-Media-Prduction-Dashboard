-- LIVE dry-run of 20261224340000_payment_own_invoice — everything ROLLS BACK. As postgres. No names, invented amounts.
-- A throwaway cashier with a throwaway drawer, a throwaway doctor and patients (@invalid.test); every press through the RPC the screen calls.
-- ONLY AFTER CLOSING: it writes in reception and holds the finance day lock until its rollback (the last row prints the seconds).
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create function pg_temp.fh(o oid) returns text language sql as $f$   -- the body and who may run it
  select md5(pg_get_functiondef(p.oid)) || coalesce((select string_agg(a.grantee::text || a.privilege_type, ',' order by a.grantee::text, a.privilege_type) from aclexplode(p.proacl) a), '') from pg_proc p where p.oid = o $f$;
create temp table _before on commit drop as select p.oid, pg_temp.fh(p.oid) h, p.oid::regprocedure::text sig
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname in ('clinic_finance', 'clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname !~ '^ro_';
create temp table _money on commit drop as select (select count(*) from clinic_reception.payments) pays, (select count(*) from clinic_reception.allocations) allocs, (select count(*) from clinic_reception.journal) posts;
create function pg_temp.rpc(p_who uuid, p_sql text, p_action text, p jsonb, p_token uuid, p_ws uuid default null) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u, true);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into v using p_action, p, p_token, p_ws;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true); perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;

-- >>> body >>>
do $$
declare f text;
begin
  if to_regclass('clinic_reception.payment_visits') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  foreach f in array array['clinic_reception.credit_free(uuid,uuid)', 'clinic_reception.due(uuid)', 'clinic_reception.visit_to_collect(uuid)',
      'clinic_reception.order_patient_estimate(uuid)', 'clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', 'clinic_reception.auto_credit_apply()'] loop
    if to_regprocedure(f) is null then raise exception 'ناقص: % — طبّق الملفات الأقدم الأول', f; end if;
  end loop;
end $$;

-- the visit a payment was taken for. No row = taken before this file, or while the patient had no open visit (a free advance).
-- visit_id null = the patient had more than one open visit and nothing said which: it is nobody's until a service uses it.
-- No foreign keys on purpose: the test-data cleaner refuses a payment that anything else points to.
create table clinic_reception.payment_visits (
  payment_id uuid primary key,
  workspace_id uuid not null,
  visit_id uuid,
  how text not null check (how in ('invoice', 'screen', 'one_visit', 'same_amount', 'unknown', 'group')),
  created_at timestamptz not null default now(),
  check ((visit_id is null) or how not in ('unknown', 'group')));
create index payment_visits_visit on clinic_reception.payment_visits(visit_id) where visit_id is not null;
alter table clinic_reception.payment_visits enable row level security;
revoke all on clinic_reception.payment_visits from public, anon, authenticated;

-- which payment's money a «credit» allocation used (the allocation row itself keeps its shape: every report reads it as before)
create table clinic_reception.credit_uses (
  allocation_id uuid not null,
  payment_id uuid not null,
  amount numeric(14,2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  primary key (allocation_id, payment_id));
create index credit_uses_payment on clinic_reception.credit_uses(payment_id);
alter table clinic_reception.credit_uses enable row level security;
revoke all on clinic_reception.credit_uses from public, anon, authenticated;

create table clinic_reception.own_invoice_saved_defs (name text primary key, def text not null, new_md5 text);
alter table clinic_reception.own_invoice_saved_defs enable row level security;
revoke all on clinic_reception.own_invoice_saved_defs from public, anon, authenticated;

-- what is left of a payment as the patient's credit
create function clinic_reception.payment_left(p_payment uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(p.credit_amount
      - coalesce((select sum(u.amount) from clinic_reception.credit_uses u where u.payment_id = p.id), 0)
      - coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = p.workspace_id and r.kind = 'refund' and r.subject_id = p.id
                    and r.status in ('pending', 'approved')), 0)
      - coalesce((select sum((g->>'amount')::numeric) from clinic_reception.cancel_refunds x, jsonb_array_elements(x.legs) g
                   where x.patient_id = p.patient_id and x.status in ('waiting_approval', 'awaiting_machine') and (g->>'payment_id')::uuid = p.id), 0), 2))
    from clinic_reception.payments p where p.id = p_payment
$$;

-- what the patient still has to pay on a visit before any credit
create function clinic_reception.visit_need(p_visit uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(clinic_reception.order_patient_estimate(o.id)) from clinic_reception.orders o where o.visit_id = p_visit and o.status = 'ordered'), 0)
       + coalesce((select sum(greatest(clinic_reception.due(i.id), 0)) from clinic_reception.invoices i where i.visit_id = p_visit), 0)
$$;

-- credit that belongs to the patient's OTHER visits: paid for them, and they still need it
create function clinic_reception.credit_kept(p_workspace uuid, p_patient uuid, p_except uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(least(t.money, clinic_reception.visit_need(t.visit_id))), 0)
    from (select v.visit_id, sum(clinic_reception.payment_left(v.payment_id)) money from clinic_reception.payments p
            join clinic_reception.payment_visits v on v.payment_id = p.id
           where p.workspace_id = p_workspace and p.patient_id = p_patient and p.credit_amount > 0 and v.visit_id is not null and v.visit_id is distinct from p_except
           group by v.visit_id) t
   where t.money > 0
$$;

-- the credit THIS visit may use
create function clinic_reception.credit_for_visit(p_workspace uuid, p_patient uuid, p_visit uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(clinic_reception.credit_free(p_workspace, p_patient) - clinic_reception.credit_kept(p_workspace, p_patient, p_visit), 2))
$$;

-- how much of a payment is this visit's: its credit when it was taken for the visit, and what it paid of the visit's invoices
create function clinic_reception.payment_on_visit(p_payment uuid, p_visit uuid, p_credit_only boolean default false) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  with x as (select p.id, p.created_at, v.opened_at, t.payment_id is not null known, t.visit_id,
                    coalesce((select sum(a.amount) from clinic_reception.allocations a join clinic_reception.invoices i on i.id = a.invoice_id where a.payment_id = p.id and i.visit_id = v.id), 0)
                  + coalesce((select sum(u.amount) from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id
                                join clinic_reception.invoices i on i.id = a.invoice_id where u.payment_id = p.id and i.visit_id = v.id), 0) paid
               from clinic_reception.payments p join clinic_reception.visits v on v.id = p_visit
               left join clinic_reception.payment_visits t on t.payment_id = p.id where p.id = p_payment)
  select case when x.visit_id = p_visit or (not x.known and (x.created_at >= x.opened_at or x.paid > 0)) then clinic_reception.payment_left(x.id) else 0 end
       + case when p_credit_only then 0 else x.paid end from x
$$;

-- money that came back to the patient's credit from an invoice (cancelled or reduced after it was paid)
create function clinic_reception.invoice_returned(p_invoice uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(l.credit), 0) from clinic_reception.invoices i
    join clinic_reception.journal j on j.workspace_id = i.workspace_id and j.dimensions->>'patient_id' = i.patient_id::text and j.dimensions->>'invoice_id' = i.id::text
    join clinic_reception.journal_lines l on l.entry_id = j.id and l.account = '2150' and l.credit > 0
   where i.id = p_invoice
$$;

-- the most a cancelled service of this visit may give back: the visit's own money that is still credit
create function clinic_reception.visit_money(p_visit uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(clinic_reception.payment_on_visit(p.id, v.id, true)) from clinic_reception.payments p
                    where p.workspace_id = v.workspace_id and p.patient_id = v.patient_id and p.package_id is null), 0)
       + coalesce((select sum(clinic_reception.invoice_returned(i.id)) from clinic_reception.invoices i where i.visit_id = v.id), 0)
    from clinic_reception.visits v where v.id = p_visit
$$;

-- the most a receipt may give back: its own unused money, and what came back from the invoices it paid. null = taken before this file (the old limits only)
create function clinic_reception.payment_refundable(p_payment uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, p.credit_amount - coalesce((select sum(u.amount) from clinic_reception.credit_uses u where u.payment_id = p.id), 0)
      + coalesce((select sum(least(z.paid, clinic_reception.invoice_returned(z.invoice_id))) from (
            select y.invoice_id, sum(y.amount) paid from (
              select a.invoice_id, a.amount from clinic_reception.allocations a where a.payment_id = p.id
              union all select a.invoice_id, u.amount from clinic_reception.credit_uses u join clinic_reception.allocations a on a.id = u.allocation_id where u.payment_id = p.id) y
             group by y.invoice_id) z), 0)
      - coalesce((select sum(r.amount) from clinic_reception.requests r where r.workspace_id = p.workspace_id and r.kind = 'refund' and r.subject_id = p.id and r.status = 'approved'), 0))
    from clinic_reception.payments p join clinic_reception.payment_visits t on t.payment_id = p.id where p.id = p_payment
$$;

-- names the visit of a new payment, before its money is posted
create function clinic_reception.payment_tie(p_payment uuid, p_invoice uuid, p_visit text) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
declare pay clinic_reception.payments%rowtype; vis uuid; how_ text; open_ uuid[]; same uuid[];
begin
  select * into pay from clinic_reception.payments where id = p_payment;
  if pay.package_id is not null then return; end if;
  if p_invoice is not null then
    select visit_id into vis from clinic_reception.invoices where id = p_invoice; how_ := 'invoice';
  else
    begin select v.id into vis from clinic_reception.visits v where v.id = nullif(p_visit, '')::uuid and v.workspace_id = pay.workspace_id and v.patient_id = pay.patient_id;
    exception when invalid_text_representation then vis := null; end;
    if vis is not null then
      how_ := 'screen';
      if clinic_reception.visit_to_collect(vis) <= 0 then
        raise exception 'الزيارة دي مدفوعة بالكامل — ما اتسجلش أي مبلغ. حدّث الشاشة، والإيصال القديم هتلاقيه في ملف المريض' using hint = 'visit_paid'; end if;
    else
      select array_agg(z.id), array_agg(z.id) filter (where z.owed = pay.amount) into open_, same
        from (select v.id, clinic_reception.visit_to_collect(v.id) owed from clinic_reception.visits v
               where v.workspace_id = pay.workspace_id and v.patient_id = pay.patient_id and v.status = 'open') z where z.owed > 0;
      if open_ is null then return; end if;
      if cardinality(open_) = 1 then vis := open_[1]; how_ := 'one_visit';
      elsif cardinality(same) = 1 then vis := same[1]; how_ := 'same_amount';
      else how_ := 'unknown'; end if;
    end if;
  end if;
  insert into clinic_reception.payment_visits(payment_id, workspace_id, visit_id, how) values (pay.id, pay.workspace_id, vis, how_);
end $$;

-- a «credit» allocation says whose money it was: the visit's own first, then free money, then the rest, oldest first
create function clinic_reception.credit_use_record() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare c record; rest numeric; part numeric;
begin
  if tg_op = 'DELETE' then delete from clinic_reception.credit_uses where allocation_id = old.id; return null; end if;
  rest := new.amount;
  for c in select p.id, clinic_reception.payment_left(p.id) left_ from clinic_reception.invoices i
             join clinic_reception.payments p on p.workspace_id = i.workspace_id and p.patient_id = i.patient_id and p.credit_amount > 0
             left join clinic_reception.payment_visits t on t.payment_id = p.id
            where i.id = new.invoice_id
            order by case when t.visit_id = i.visit_id then 0 when t.visit_id is null then 1 else 2 end, p.created_at, p.id loop
    exit when rest <= 0;
    part := least(rest, c.left_); continue when part is null or part <= 0;
    insert into clinic_reception.credit_uses(allocation_id, payment_id, amount) values (new.id, c.id, part);
    rest := rest - part;
  end loop;
  return null;   -- what is left came from a cancelled invoice or another credit: no payment to name
end $$;
create trigger allocations_credit_use after insert on clinic_reception.allocations for each row when (new.source = 'credit') execute function clinic_reception.credit_use_record();
create trigger allocations_credit_unuse after delete on clinic_reception.allocations for each row when (old.source = 'credit') execute function clinic_reception.credit_use_record();

-- a free follow-up session is free for ITS service only: another service on the same booking has its own price
create function clinic_reception.continuation_same_service(p_order uuid, p_service uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_reception.orders o join clinic_reception.services s on s.id = p_service
                   left join clinic_reception.services os on os.id = o.service_id
                  where o.id = p_order and (o.service_id = s.id or coalesce(o.snapshot->>'code', os.code) = s.code))
$$;
create function clinic_reception.continuation_follow_service() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.continuation_of is not null and new.continuation_of is not distinct from old.continuation_of
     and not clinic_reception.continuation_same_service(new.continuation_of, new.service_id) then new.continuation_of := null; end if;
  return new;
end $$;
create trigger continuation_follow_service before update of service_id on clinic_reception.appointments for each row
  when (new.service_id is distinct from old.service_id and old.continuation_of is not null) execute function clinic_reception.continuation_follow_service();

revoke all on function clinic_reception.payment_left(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.visit_need(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.credit_kept(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.credit_for_visit(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.payment_on_visit(uuid, uuid, boolean) from public, anon, authenticated;
revoke all on function clinic_reception.invoice_returned(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.visit_money(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.payment_refundable(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.payment_tie(uuid, uuid, text) from public, anon, authenticated;
revoke all on function clinic_reception.credit_use_record() from public, anon, authenticated;
revoke all on function clinic_reception.continuation_same_service(uuid, uuid) from public, anon, authenticated;
revoke all on function clinic_reception.continuation_follow_service() from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches (function, old text, new text)
do $patch$
declare x text[]; f regprocedure; d text; n int; cur text := ''; acc text; k text;
  todo constant text[] := array[
    array['clinic_reception.auto_credit_apply()', $a$clinic_reception.credit_free(i.workspace_id, i.patient_id)$a$, $b$clinic_reception.credit_for_visit(i.workspace_id, i.patient_id, i.visit_id)$b$],
    array['clinic_reception.visit_to_collect_before_held(uuid)', $a$clinic_reception.credit_free(v.workspace_id, v.patient_id)$a$, $b$clinic_reception.credit_for_visit(v.workspace_id, v.patient_id, v.id)$b$],
    array['arrival', $a$clinic_reception.credit_free(p_workspace, vis.patient_id)$a$, $b$clinic_reception.credit_for_visit(p_workspace, vis.patient_id, vis.id)$b$],
    array['clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', $a$free := clinic_reception.credit_free(p_workspace, v.patient_id);$a$, $b$free := clinic_reception.credit_for_visit(p_workspace, v.patient_id, v.id);$b$],
    array['clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', $a$least(sel, greatest(free - rest - owed, 0))$a$, $b$least(sel, greatest(free - rest - owed, 0), clinic_reception.visit_money(v.id))$b$],
    array['clinic_reception.cancel_refund_state(uuid,uuid,uuid,uuid[])', $a$least(sel_due, greatest(free - rest - greatest(owed - sel_due, 0), 0))$a$, $b$least(sel_due, greatest(free - rest - greatest(owed - sel_due, 0), 0), clinic_reception.visit_money(v.id))$b$],
    array['clinic_reception.cancel_refund_receipts(uuid,uuid,uuid,uuid)', $a$select q.id, q.method, q.l, $a$, $b$select q.id, q.method, least(q.l, clinic_reception.payment_on_visit(q.id, p_visit)), $b$],
    array['clinic_reception.cancel_refund_receipts(uuid,uuid,uuid,uuid)', $a$where q.l > 0$a$, $b$where least(q.l, clinic_reception.payment_on_visit(q.id, p_visit)) > 0$b$],
    array['clinic_reception.cancel_refund_receipts(uuid,uuid,uuid,uuid)', $a$and (p.created_at >= v.opened_at or exists ($a$, $b$and (p.created_at >= v.opened_at or clinic_reception.payment_on_visit(p.id, v.id) > 0 or exists ($b$],
    array['clinic_reception.cancel_refund_apply(uuid,uuid,text,text)', $a$clinic_reception.credit_free(x.workspace_id, x.patient_id)$a$, $b$clinic_reception.credit_for_visit(x.workspace_id, x.patient_id, x.visit_id)$b$],
    array['clinic_reception.financial_review_operation(uuid,jsonb,uuid)', $a$method:=p.method;account:=case method when 'cash' then '1111' when 'pos' then '1114' when 'wallet' then '1115' else '1112' end;sid:=$a$,
      $b$if v_amount>clinic_reception.payment_refundable(p.id) or v_amount> -clinic_reception.balance(p_workspace,'2150','patient_id',patient::text)-clinic_reception.credit_kept(p_workspace,patient,(select t.visit_id from clinic_reception.payment_visits t where t.payment_id=p.id)) then raise exception 'فلوس الإيصال ده مستخدمة في فاتورة لسه قايمة، أو رصيد المريض مدفوع لزيارة تانية — ألغِ خدمة الفاتورة دي الأول' using hint='not_its_money';end if;
  method:=p.method;account:=case method when 'cash' then '1111' when 'pos' then '1114' when 'wallet' then '1115' else '1112' end;sid:=$b$],
    array['clinic_reception.payment_operation(uuid,text,jsonb,uuid)', $a$if i.package_id is not null and pkg.id is null then select * into pkg$a$,
      $b$if i.package_id is null and pkg.id is null and clinic_reception.due(i.id)<=0 then raise exception 'الفاتورة دي مدفوعة بالكامل — ما اتسجلش أي مبلغ. حدّث الشاشة، والإيصال القديم هتلاقيه في ملف المريض' using hint='invoice_paid';end if;
   if i.package_id is not null and pkg.id is null then select * into pkg$b$],
    array['clinic_reception.payment_operation(uuid,text,jsonb,uuid)', $a$trim(p_payload->>'reference'),p_me) returning id into v;$a$, $b$trim(p_payload->>'reference'),p_me) returning id into v;perform clinic_reception.payment_tie(v,i.id,p_payload->>'visit_id');$b$],
    array['clinic_reception.payment_operation(uuid,text,jsonb,uuid)', $a$if amount>credit or amount>clinic_reception.due(i.id) then$a$,
      $b$if amount<=credit and amount>credit-clinic_reception.credit_kept(p_workspace,i.patient_id,i.visit_id) then raise exception 'المتاح من رصيد المريض للزيارة دي % ج.م بس — الباقي مدفوع لزيارة تانية لسه مفتوحة',to_char(greatest(credit-clinic_reception.credit_kept(p_workspace,i.patient_id,i.visit_id),0),'FM999999990.00') using hint='credit_kept';end if;
  if amount>credit or amount>clinic_reception.due(i.id) then$b$],
    array['clinic_reception.collect_multi(uuid,jsonb,uuid)', $a$update clinic_reception.payments set credit_amount = leftover where id = v;$a$,
      $b$update clinic_reception.payments set credit_amount = leftover where id = v;
    insert into clinic_reception.payment_visits(payment_id, workspace_id, visit_id, how) values (v, p_workspace, null, 'group');$b$],
    array['clinic_reception.booking_order_terms()', $a$  if a.continuation_of is not null then$a$, $b$  if a.continuation_of is not null and clinic_reception.continuation_same_service(a.continuation_of, new.service_id) then$b$]];
begin
  -- «التحصيل عند الوصول» was wrapped several times: the layer that reads the credit is found by its text, and there must be exactly one
  select count(*), min(p.oid::regprocedure::text) into n, k from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname in ('clinic_reception', 'public', 'ro_inner') and p.prokind = 'f' and p.proname ~ '^(clinic_reception_)?arrival' and position('clinic_reception.credit_free(p_workspace, vis.patient_id)' in p.prosrc) > 0;
  if n <> 1 then raise exception 'شاشة التحصيل عند الوصول: نقطة الربط موجودة في % دالة بدل واحدة', n; end if;
  foreach x slice 1 in array todo || array[array['', '', '']] loop
    if x[1] = 'arrival' then x[1] := k; end if;
    if x[1] <> cur then
      if cur <> '' then
        execute acc;
        update clinic_reception.own_invoice_saved_defs set new_md5 = md5(pg_get_functiondef(cur::regprocedure)) where name = cur;
      end if;
      cur := x[1]; exit when cur = '';
      acc := pg_get_functiondef(cur::regprocedure);
      insert into clinic_reception.own_invoice_saved_defs(name, def) values (cur, acc);
    end if;
    n := (length(acc) - length(replace(acc, x[2], ''))) / length(x[2]);
    if n <> 1 then raise exception 'نقطة الربط في % موجودة % مرة: %', x[1], n, left(x[2], 80); end if;
    acc := replace(acc, x[2], x[3]);
  end loop;
end $patch$;
-- <<< body <<<

insert into _r(step, ok, detail) select '1 exactly ten functions changed, and no payment, allocation or journal row was written',
    (select count(*) from _before b join pg_proc p on p.oid = b.oid where pg_temp.fh(p.oid) <> b.h) = 10
    and (select m.pays = (select count(*) from clinic_reception.payments) and m.allocs = (select count(*) from clinic_reception.allocations) and m.posts = (select count(*) from clinic_reception.journal) from _money m)
    and not exists (select 1 from clinic_reception.payment_visits),
    (select string_agg(b.sig, ', ') from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h);
-- old payments: every open visit still asks for exactly what it asked before (the saved body answers the old question)
do $$
declare d text; n int; m int; begin
  select def into d from clinic_reception.own_invoice_saved_defs where name = 'clinic_reception.visit_to_collect_before_held(uuid)';
  execute replace(d, 'FUNCTION clinic_reception.visit_to_collect_before_held', 'FUNCTION pg_temp.was_to_collect');
  execute 'select count(*), count(*) filter (where pg_temp.was_to_collect(v.id) is distinct from clinic_reception.visit_to_collect_before_held(v.id)) from (select id from clinic_reception.visits where status = ''open'' order by opened_at desc limit 300) v' into n, m;
  insert into _r(step, ok, detail) values ('2 visits open now: the amount to collect is the same before and after (300 at most)', m = 0, n || ' open, ' || m || ' differ');
end $$;

do $$
declare res jsonb := '[]'; at text := 'staff'; home text := current_user; ws uuid; br uuid; main uuid; cash_ uuid; reg uuid := gen_random_uuid(); u uuid := gen_random_uuid(); acct text; s1 uuid; r1 uuid;
  svc record; svc2 record; prov uuid; pt uuid; pt2 uuid; va uuid; vb uuid; vc uuid; vd uuid; oa uuid; ob uuid; oc uuid; od uuid; ia uuid; ib uuid; ic uuid; na numeric; nb numeric; nc numeric; v jsonb; w jsonb; x jsonb; c numeric; n int; pr numeric; pr2 numeric; i int;
  shift_ constant text := 'select to_jsonb(public.clinic_booking_shift($1, $2, $3)) where $4 is null';
  desk constant text := 'select to_jsonb(public.clinic_reception_command($4, $1, $2, $3))';
  arr constant text := 'select public.clinic_reception_arrival($4, $1, $2) where $3 is null';
  crf constant text := 'select public.clinic_reception_cancel_refund($4, $1, $2, $3)';
begin
begin
  select id, clinic_finance.ws_branch(id) into ws, br from clinic_reception.workspaces where mode = 'live' order by created_at limit 1;
  select id into main from clinic_finance.registers where treasury_kind = 'main' and branch_id = br order by created_at limit 1;
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'own-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'own-' || left(u::text, 8) || '@invalid.test', 'تجربة تحصيل (rollback)', 'reception', true) returning id into cash_;
  insert into public.admin_branches(admin_id, branch_id) values (cash_, br) on conflict do nothing;
  insert into clinic_reception.members(workspace_id, admin_id, capabilities) values (ws, cash_, array['view', 'book', 'execute', 'collect']) on conflict do nothing;
  at := 'drawer';
  loop acct := '9' || lpad((floor(random() * 1000000000))::bigint::text, 9, '0'); exit when not exists (select 1 from clinic_finance.accounts z where z.code = acct); end loop;
  insert into clinic_finance.accounts(code, name, kind) values (acct, 'OWN dry-run (rollback)', 'asset');
  insert into clinic_finance.account_config(code, is_system, is_postable) values (acct, false, true);
  insert into clinic_finance.registers(id, name, petty_limit, created_by, treasury_kind, account_code, assigned_to, parent_register_id, branch_id)
    values (reg, 'OWN dry-run (rollback) ' || reg, 0, cash_, 'collection', acct, cash_, main, br);
  v := pg_temp.rpc(cash_, shift_, 'open', jsonb_build_object('register_id', reg), gen_random_uuid()); if v ? 'error' then raise exception 'open: %', v->>'error'; end if;
  perform clinic_reception.sync_native_links(ws);
  select id into s1 from clinic_finance.shifts where register_id = reg; select id into r1 from clinic_reception.shifts where finance_shift_id = s1;
  at := 'visits';
  select s.* into svc from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0 and not coalesce(s.placeholder, false) order by s.price desc, s.id limit 1;
  select s.* into svc2 from clinic_reception.services s where s.workspace_id = ws and s.active and s.price > 0 and not coalesce(s.placeholder, false) and s.code <> svc.code order by s.price desc, s.id limit 1;
  insert into clinic_reception.providers(workspace_id, name, department, branch) values (ws, 'تجربة (rollback)', 'تجربة', 'تجربة') returning id into prov;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-OWN-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', cash_) returning id into pt;
  insert into clinic_reception.patients(workspace_id, file_no, name, phone, created_by) values (ws, 'ZZ-OWN-' || left(gen_random_uuid()::text, 8), 'مريض تجربة — يتلغي', '', cash_) returning id into pt2;
  create temp table _v(k text primary key, visit uuid, ord uuid) on commit drop;
  for i in 1..4 loop
    insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by)
      values (ws, case when i = 4 then pt2 else pt end, prov, svc.id, now() - interval '30 days' + i * interval '40 minutes', now() - interval '30 days' + i * interval '40 minutes' + interval '10 minutes', 'arrived', cash_) returning id into vc;
    insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, vc, case when i = 4 then pt2 else pt end, 'open', cash_, now()) returning id into va;
    insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by) values (ws, va, svc.id, prov, 1, (array[600, 1000, 400, 500])[i], to_jsonb(svc), cash_) returning id into oa;
    insert into _v values ((array['a', 'b', 'c', 'd'])[i], va, oa);
  end loop;
  select visit, ord into va, oa from _v where k = 'a'; select visit, ord into vb, ob from _v where k = 'b'; select visit, ord into vc, oc from _v where k = 'c'; select visit, ord into vd, od from _v where k = 'd';
  na := clinic_reception.visit_need(va); nb := clinic_reception.visit_need(vb); nc := clinic_reception.visit_need(vc);
  if least(na, nb, nc) <= 0 then raise exception 'the throwaway services cost nothing (% / % / %)', na, nb, nc; end if;

  at := '3 pay for A';
  v := pg_temp.rpc(cash_, desk, 'collect', jsonb_build_object('patient_id', pt, 'visit_id', va, 'method', 'cash', 'amount', na::text, 'reference', 'OWN-1', 'shift_id', r1), gen_random_uuid(), ws);
  w := pg_temp.rpc(cash_, arr, 'due', jsonb_build_object('visit_id', va), null, ws); x := pg_temp.rpc(cash_, arr, 'due', jsonb_build_object('visit_id', vb), null, ws);
  res := res || jsonb_build_array(jsonb_build_array('3 paid for visit A: A asks for 0, B still asks for all of its amount', not v ? 'error' and (w->>'to_collect')::numeric = 0 and (x->>'to_collect')::numeric = nb and (x->>'credit')::numeric = 0,
    concat_ws(' / ', v->>'error', w->>'error', w->>'to_collect', x->>'to_collect', nb)));
  at := '4 pay A again';
  v := pg_temp.rpc(cash_, desk, 'collect', jsonb_build_object('patient_id', pt, 'visit_id', va, 'method', 'cash', 'amount', (na + 1)::text, 'reference', 'OWN-2', 'shift_id', r1), gen_random_uuid(), ws);
  c := clinic_finance.shift_cash(s1);
  res := res || jsonb_build_array(jsonb_build_array('4 a second payment for the paid visit is refused; the drawer has one payment', v->>'hint' = 'visit_paid' and c = na, concat_ws(' / ', v->>'error', c, na)));
  at := '5 cancel B';
  v := pg_temp.rpc(cash_, crf, 'context', jsonb_build_object('visit_id', vb, 'order_ids', jsonb_build_array(ob)), null, ws);
  w := pg_temp.rpc(cash_, crf, 'context', jsonb_build_object('visit_id', va, 'order_ids', jsonb_build_array(oa)), null, ws);
  res := res || jsonb_build_array(jsonb_build_array('5 cancelling the unpaid B offers 0; cancelling A offers its own money in cash', (v#>>'{quote,amount}')::numeric = 0 and (w#>>'{quote,amount}')::numeric = na
    and exists (select 1 from jsonb_array_elements(w#>'{quote,options}') z where z->>'settle' = 'cash' and (z->>'ok')::boolean), concat_ws(' / ', v->>'error', w->>'error', v#>>'{quote,amount}', w#>>'{quote,amount}', w#>>'{quote,why}')));
  at := '6 B is performed first';
  update clinic_reception.orders set status = 'completed', completed_at = now() where id in (ob, oa);
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws, pt, vb, ob, 'service', nb, 'تجربة — يتلغي') returning id into ib;
  insert into clinic_reception.invoices(workspace_id, patient_id, visit_id, order_id, kind, amount, description) values (ws, pt, va, oa, 'service', na, 'تجربة — يتلغي') returning id into ia;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', u::text, true);
  set constraints clinic_reception.invoices_auto_credit immediate; set constraints clinic_reception.invoices_auto_credit deferred;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  res := res || jsonb_build_array(jsonb_build_array('6 B performed first, then A: A''s money paid A''s invoice, B is still owed, and the use names the payment', clinic_reception.due(ia) = 0 and clinic_reception.due(ib) >= nb - 1
    and exists (select 1 from clinic_reception.credit_uses z join clinic_reception.allocations y on y.id = z.allocation_id where y.invoice_id = ia and z.amount = na), concat_ws(' / ', clinic_reception.due(ia), clinic_reception.due(ib), nb)));
  at := '7 paid invoice';
  v := pg_temp.rpc(cash_, desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', ia, 'method', 'cash', 'amount', (na + 2)::text, 'reference', 'OWN-3', 'shift_id', r1), gen_random_uuid(), ws);
  w := pg_temp.rpc(cash_, desk, 'collect', jsonb_build_object('patient_id', pt, 'invoice_id', ib, 'method', 'cash', 'amount', clinic_reception.due(ib)::text, 'reference', 'OWN-4', 'shift_id', r1), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('7 collecting on the paid invoice is refused; the unpaid one collects as always', v->>'hint' = 'invoice_paid' and not w ? 'error' and clinic_reception.due(ib) = 0, concat_ws(' / ', v->>'error', w->>'error', clinic_reception.due(ib))));
  at := '8 the amount names the visit';
  v := pg_temp.rpc(cash_, desk, 'collect', jsonb_build_object('patient_id', pt2, 'method', 'cash', 'amount', clinic_reception.visit_need(vd)::text, 'reference', 'OWN-5', 'shift_id', r1), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('8 a payment without a visit goes to the patient''s one open visit', (select t.visit_id = vd and t.how = 'one_visit' from clinic_reception.payment_visits t where t.payment_id = (v->>'id')::uuid), v->>'error'));
  at := '9 cancel and give back';
  v := pg_temp.rpc(cash_, crf, 'submit', jsonb_build_object('visit_id', vd, 'order_ids', jsonb_build_array(od), 'settle', 'cash', 'reason_code', 'changed_mind'), gen_random_uuid(), ws);
  res := res || jsonb_build_array(jsonb_build_array('9 cancel & refund of that visit gives its money back in cash', v->>'status' = 'done' and clinic_reception.credit_free(ws, pt2) = 0, concat_ws(' / ', v->>'error', v->>'status', clinic_reception.credit_free(ws, pt2))));
  at := '10 follow-up';
  if svc2.id is null then res := res || jsonb_build_array(jsonb_build_array('10 follow-up: SKIPPED, the workspace has one priced service only', true, null));
  else
    for i in 1..2 loop
      insert into clinic_reception.appointments(workspace_id, patient_id, provider_id, service_id, starts_at, ends_at, status, created_by, continuation_of)
        values (ws, pt, prov, svc.id, now() - interval '60 days' + i * interval '40 minutes', now() - interval '60 days' + i * interval '40 minutes' + interval '10 minutes', 'arrived', cash_, oa) returning id into od;
      if i = 2 then update clinic_reception.appointments set service_id = svc2.id where id = od; end if;
      insert into clinic_reception.visits(workspace_id, appointment_id, patient_id, status, opened_by, opened_at) values (ws, od, pt, 'open', cash_, now()) returning id into vd;
      insert into clinic_reception.orders(workspace_id, visit_id, service_id, provider_id, quantity, price, snapshot, created_by)
        values (ws, vd, case when i = 1 then svc.id else svc2.id end, prov, 1, case when i = 1 then svc.price else svc2.price end, case when i = 1 then to_jsonb(svc) else to_jsonb(svc2) end, cash_) returning price into pr;
      if i = 1 then pr2 := pr; end if;
    end loop;
    res := res || jsonb_build_array(jsonb_build_array('10 a free follow-up stays free for its service, and has the price of another service it is moved to', pr2 = 0 and pr = svc2.price, concat_ws(' / ', pr2, pr, svc2.price)));
  end if;
  select count(*) into n from (select e.id from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = cash_ group by 1 having sum(l.debit) <> sum(l.credit)) z;
  res := res || jsonb_build_array(jsonb_build_array('11 every entry balances', n = 0, 'took ' || round(extract(epoch from clock_timestamp() - now())::numeric, 1) || ' s'));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;

-- >>> rollback >>>
do $$
declare s record;
begin
  if to_regclass('clinic_reception.own_invoice_saved_defs') is null then raise exception 'الملف مش متطبق'; end if;
  if (select count(*) from clinic_reception.own_invoice_saved_defs where new_md5 is not null) <> 10 then raise exception 'النسخ المحفوظة ناقصة'; end if;
  for s in select * from clinic_reception.own_invoice_saved_defs loop
    if md5(pg_get_functiondef(s.name::regprocedure)) <> s.new_md5 then raise exception '% اتغيّرت بعد الملف ده — ارجع عن الأحدث الأول', s.name; end if;
    execute s.def;
  end loop;
  drop trigger continuation_follow_service on clinic_reception.appointments;
  drop trigger allocations_credit_use on clinic_reception.allocations;
  drop trigger allocations_credit_unuse on clinic_reception.allocations;
  drop function clinic_reception.continuation_follow_service();
  drop function clinic_reception.continuation_same_service(uuid, uuid);
  drop function clinic_reception.credit_use_record();
  drop function clinic_reception.payment_tie(uuid, uuid, text);
  drop function clinic_reception.payment_refundable(uuid);
  drop function clinic_reception.visit_money(uuid);
  drop function clinic_reception.invoice_returned(uuid);
  drop function clinic_reception.payment_on_visit(uuid, uuid, boolean);
  drop function clinic_reception.credit_for_visit(uuid, uuid, uuid);
  drop function clinic_reception.credit_kept(uuid, uuid, uuid);
  drop function clinic_reception.visit_need(uuid);
  drop function clinic_reception.payment_left(uuid);
  drop table clinic_reception.credit_uses;
  drop table clinic_reception.payment_visits;
  drop table clinic_reception.own_invoice_saved_defs;
end $$;
-- <<< rollback <<<
insert into _r(step, ok, detail) select '12 the rollback file puts every function back',
  not exists (select 1 from _before b left join pg_proc p on p.oid = b.oid where p.oid is null or pg_temp.fh(p.oid) <> b.h), null;
select step, ok, detail from _r order by n;
rollback;
