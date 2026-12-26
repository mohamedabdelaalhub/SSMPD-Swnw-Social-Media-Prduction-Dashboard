-- «كل دفعة لفاتورتها» — item 2 of the readiness report (approved by the owner 2026-12-24 as a draft; no apply, no release).
-- Before: a patient's money was one pot. A payment for visit A paid visit B when B was performed first; cancelling an unpaid visit offered
-- the money paid for another one; a fully paid invoice took a second payment; a free follow-up moved to another service stayed free.
-- Now:
--   1. every new payment names its visit (clinic_reception.payment_visits) and every use of credit names its payment (credit_uses).
--   2. a visit's credit = the patient's credit minus what was paid for his other visits and they still need (credit_for_visit).
--   3. «إلغاء واسترداد» and a receipt's refund give back only money of that visit / that receipt.
--   4. collecting on a paid invoice, or for a paid visit, is refused — the workspace row and the invoice are locked first, so two sessions too.
--   5. a free follow-up is free for its own service only.
-- Payments taken before this file: nothing about them changes and nothing is written for them (docs/PAYMENT-OWN-INVOICE.md has the proposal).
-- Rollback: supabase/rollbacks/20261224340000_payment_own_invoice.rollback.sql
begin;
set local lock_timeout = '5s';
-- >>> body (copied verbatim into tests/payment-own-invoice-live-rollback.sql) >>>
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
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
