-- Live dry-run for 20261206700000_accounting_corrections.sql («تعديلات الحسابات») — self-contained: the migration body verbatim
-- (without begin/commit), then the whole cycle with REAL roles (a reception user, Mariam = accountant, the financial manager, the general
-- manager, the owner; customer service if one is active) on two real live visits, then ROLLBACK. Inside the transaction only: visit B's
-- visit / invoice dates are moved 40 days back (for the 30-day rule) and visit A's doctor is marked «paid» what he is owed (in-txn line, source
-- 'test_doctor_paid', for the deduction from his next payout).
-- Nothing stays: reports, requests, postings, source change and the fixture edits are all rolled back.
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206700000 body (verbatim, without begin/commit) =====
-- «تعديلات الحسابات» (owner 2026-12-06 via main chat 7: approved the mockup docs/ui-references/mockups/accounting-corrections.html and
-- answered «١أ ٢ب ٣ 30 يوم وخصم من الجاي»):
--   * the reception REPORTS a mistake on a visit («في غلطة»: service / medicine / price / source / other + a description); it edits nothing.
--   * the accountant (or the financial manager) opens the report and files the correction through the EXISTING paths
--     (service_void · credit_note · receipt_amount_fix · method_fix · «تصحيح المصدر»), with a mandatory reason, the money impact
--     (before / after) and — when the patient ends up with extra money — her choice: credit for the patient or refund.
--   * the approval stays exactly where it is (maker ≠ checker; financial manager, or GM / super admin when he made it).
--   * owner 1(أ): «تصحيح طريقة الدفع» / «تصحيح مبلغ إيصال» / «تصحيح المصدر» are no longer filed by a RECEPTION-only user (the screens
--     hide them; this file refuses them on the server). The functions stay; the accounts use them. Customer service is not touched.
--   * owner 3: a correction on a visit older than 30 days is approved by the owner only (clinic_finance.is_owner_override()).
--     If the doctor was already paid, the part of a reversed fee that is no longer owed becomes a debt on the doctor (Dr 1194 / Cr 2120),
--     netted off his next fee by the existing offset in clinic_reception.post (the 20261126200000 / 20261017051044 pattern).
-- New: clinic_reception.error_reports (+ status follows the decision), public.clinic_finance_corrections(action, payload, token).
-- Wraps (previous kept, nothing removed): clinic_reception.review_operation → review_operation_before_age_gate,
--   public.clinic_reception_source_fix → clinic_reception.source_fix_before_age_gate.
-- Rollback: supabase/rollbacks/20261206700000_accounting_corrections.rollback.sql — Live dry-run: tests/accounting-corrections-live-rollback.sql

do $$ begin
  if to_regprocedure('clinic_reception.review_operation(uuid,jsonb,uuid)') is null or to_regprocedure('public.clinic_reception_source_fix(uuid,text,jsonb)') is null
     or to_regprocedure('clinic_reception.source_fix_before_refee(uuid,text,jsonb)') is null or to_regprocedure('clinic_reception.event_post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null
     or to_regprocedure('clinic_reception.doctor_reduction(uuid,numeric,numeric)') is null or to_regprocedure('clinic_finance.is_owner_override()') is null
     or to_regprocedure('clinic_reception.due(uuid)') is null or to_regprocedure('clinic_reception.source_fix_allowed(text)') is null then
    raise exception 'مكونات التصحيحات الحالية مش موجودة'; end if;
  if to_regclass('clinic_reception.error_reports') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'clinic_reception.review_operation(uuid,jsonb,uuid)'::regprocedure) <> 'e0129c04ebf9e2d37dc1bc753b3038df' then
    raise exception 'clinic_reception.review_operation اتغيرت على السيرفر — راجع قبل التطبيق'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------------------ the reports
create table clinic_reception.error_reports (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references clinic_reception.workspaces(id),
  appointment_id uuid not null references clinic_reception.appointments(id),
  visit_id uuid,
  kind text not null check (kind in ('service', 'medicine', 'price', 'source', 'other')),
  description text not null check (length(btrim(description)) >= 5),
  reported_by uuid not null references public.admins(id),
  reported_at timestamptz not null default now(),
  status text not null default 'open' check (status in ('open', 'sent', 'done', 'refund_due', 'no_fix')),
  correction_kind text check (correction_kind in ('service_void', 'credit_note', 'receipt_amount_fix', 'method_fix', 'source_fix')),
  correction_id uuid,
  settle text check (settle in ('credit', 'refund')),
  reason text,
  impact jsonb,
  needs_owner boolean not null default false,
  handled_by uuid references public.admins(id), handled_at timestamptz,
  decided_by uuid references public.admins(id), decided_at timestamptz, decision_note text,
  closed_by uuid references public.admins(id), closed_at timestamptz, closed_note text,
  history jsonb not null default '[]'::jsonb);
create index error_reports_status on clinic_reception.error_reports(workspace_id, status, reported_at desc);
create index error_reports_correction on clinic_reception.error_reports(correction_id);
alter table clinic_reception.error_reports enable row level security;
revoke all on clinic_reception.error_reports from public, anon, authenticated;

alter table clinic_reception.source_fixes add column needs_owner boolean not null default false, add column age_days int;

-- who files corrections now: the accounts (accountant / financial manager) and the management
create function clinic_reception.correction_staff() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('accountant') or public.has_role('financial_manager')
         or public.has_role('general_manager') or public.has_role('super_admin'))
$$;
-- a reception user without any finance / management role
create function clinic_reception.reception_only() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.has_role('reception') and not clinic_reception.correction_staff()
$$;
-- business days since the subject (receipt / service / visit)
create function clinic_reception.correction_age_days(p_kind text, p_subject uuid) returns int language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_reception.cairo_day(now()) - clinic_reception.cairo_day(x.at)
    from (select case when p_kind in ('method_fix', 'receipt_amount_fix') then (select p.created_at from clinic_reception.payments p where p.id = p_subject)
                      when p_kind in ('service_void', 'credit_note') then (select coalesce(v.opened_at, i.created_at) from clinic_reception.invoices i
                                                                             left join clinic_reception.visits v on v.id = i.visit_id where i.id = p_subject)
                      when p_kind = 'source_fix' then (select a.starts_at from clinic_reception.appointments a where a.id = p_subject) end at) x
   where x.at is not null
$$;
revoke all on function clinic_reception.correction_staff() from public, anon, authenticated;
revoke all on function clinic_reception.reception_only() from public, anon, authenticated;
revoke all on function clinic_reception.correction_age_days(text, uuid) from public, anon, authenticated;

-- requests: reception-only users no longer file «طريقة الدفع» / «مبلغ الإيصال»; older than 30 days → owner approval
-- the role is checked FIRST (trigger name sorts before every other insert check), so a reception-only login always gets this clear
-- message whatever the data; the 30-day flag is set LAST (after the existing checks rebuilt the payload)
create function clinic_reception.correction_role_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'pending' and clinic_reception.reception_only() then
    raise exception 'التصحيح ده بقى من الحسابات — دوس «في غلطة» وابعت البلاغ' using errcode = '42501', hint = 'correction_by_accounts';
  end if;
  return new;
end $$;
revoke all on function clinic_reception.correction_role_gate() from public, anon, authenticated;
create trigger trg_00_correction_role_gate before insert on clinic_reception.requests for each row
  when (new.kind in ('method_fix', 'receipt_amount_fix')) execute function clinic_reception.correction_role_gate();

create function clinic_reception.correction_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare age int;
begin
  age := clinic_reception.correction_age_days(new.kind, new.subject_id);
  if new.status = 'pending' and age > 30 then
    new.payload := coalesce(new.payload, '{}'::jsonb) || jsonb_build_object('needs_owner', true, 'age_days', age);
  end if;
  return new;
end $$;
revoke all on function clinic_reception.correction_gate() from public, anon, authenticated;
create trigger trg_zz_correction_gate before insert on clinic_reception.requests for each row
  when (new.kind in ('method_fix', 'receipt_amount_fix', 'service_void', 'credit_note')) execute function clinic_reception.correction_gate();

create function clinic_reception.source_fix_gate() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if clinic_reception.reception_only() then
    raise exception 'تصحيح المصدر بقى من الحسابات — دوس «في غلطة» وابعت البلاغ' using errcode = '42501', hint = 'correction_by_accounts';
  end if;
  new.age_days := clinic_reception.correction_age_days('source_fix', new.appointment_id);
  new.needs_owner := coalesce(new.age_days, 0) > 30;
  return new;
end $$;
revoke all on function clinic_reception.source_fix_gate() from public, anon, authenticated;
create trigger trg_zz_source_fix_gate before insert on clinic_reception.source_fixes for each row execute function clinic_reception.source_fix_gate();

-- ------------------------------------------------------------------------------------------------------------ doctor already paid
-- After an approved correction: what this request reversed on a provider's 2120 beyond what is still owed to him becomes a debt
-- (Dr 1194 / Cr 2120); clinic_reception.post nets 1194 off his next doctor_fee. Credit notes already do this inside post().
create function clinic_reception.correction_doctor_receivable(p_workspace uuid, p_request uuid, p_me uuid) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare x record; bal numeric; amt numeric; total numeric := 0;
begin
  for x in select j.dimensions->>'provider_id' prov, sum(l.debit) rev, (array_agg(j.dimensions order by j.created_at))[1] dims
             from clinic_reception.journal j join clinic_reception.journal_lines l on l.entry_id = j.id
            where j.workspace_id = p_workspace and j.source_id = p_request and l.account = '2120' and l.debit > 0
              and coalesce(j.dimensions->>'provider_id', '') <> '' and j.source not like 'doctor_receivable%'
            group by 1 loop
    bal := clinic_reception.balance(p_workspace, '2120', 'provider_id', x.prov);     -- debit − credit: > 0 = paid more than owed
    amt := least(greatest(bal, 0), x.rev);
    if amt > 0 then
      perform clinic_reception.event_post(p_workspace, 'doctor_receivable_correction', p_request,
        'مبلغ مستحق من الطبيب: تصحيح بعد ما الأتعاب اتصرفت — يتخصم من صرفه الجاي', '1194', '2120', amt, x.dims || jsonb_build_object('request_id', p_request));
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (p_workspace, p_me, 'correction_doctor_receivable', p_request, jsonb_build_object('provider_id', x.prov, 'amount', amt));
      total := total + amt;
    end if;
  end loop;
  return total;
end $$;
revoke all on function clinic_reception.correction_doctor_receivable(uuid, uuid, uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------ approval gates (wraps)
alter function clinic_reception.review_operation(uuid, jsonb, uuid) rename to review_operation_before_age_gate;
revoke all on function clinic_reception.review_operation_before_age_gate(uuid, jsonb, uuid) from public, anon, authenticated;
create function clinic_reception.review_operation(p_workspace uuid, p_payload jsonb, p_me uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r clinic_reception.requests%rowtype; had boolean; res jsonb; st text;
begin
  select * into r from clinic_reception.requests where id = nullif(p_payload->>'id', '')::uuid and workspace_id = p_workspace;
  had := found;
  if had and r.status = 'pending' and lower(coalesce(p_payload->>'approve', '')) = 'true'
     and coalesce((r.payload->>'needs_owner')::boolean, false) and not clinic_finance.is_owner_override() then
    raise exception 'التعديل ده على زيارة أقدم من 30 يوم — الاعتماد للمالك بس' using errcode = '42501', hint = 'owner_only_30_days';
  end if;
  res := clinic_reception.review_operation_before_age_gate(p_workspace, p_payload, p_me);
  if had and r.kind in ('service_void', 'credit_note', 'receipt_amount_fix') then
    select status into st from clinic_reception.requests where id = r.id;
    if st = 'approved' then perform clinic_reception.correction_doctor_receivable(p_workspace, r.id, p_me); end if;
  end if;
  return res;
end $$;
revoke all on function clinic_reception.review_operation(uuid, jsonb, uuid) from public, anon, authenticated;

alter function public.clinic_reception_source_fix(uuid, text, jsonb) rename to source_fix_before_age_gate;
alter function public.source_fix_before_age_gate(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.source_fix_before_age_gate(uuid, text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_source_fix(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if p_action = 'approve' and exists (select 1 from clinic_reception.source_fixes x where x.id = nullif(coalesce(p_payload, '{}'::jsonb)->>'id', '')::uuid
                                         and x.status = 'pending' and x.needs_owner) and not clinic_finance.is_owner_override() then
    raise exception 'التعديل ده على زيارة أقدم من 30 يوم — الاعتماد للمالك بس' using errcode = '42501', hint = 'owner_only_30_days';
  end if;
  return clinic_reception.source_fix_before_age_gate(p_workspace, p_action, p_payload);
end $$;
revoke all on function public.clinic_reception_source_fix(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_source_fix(uuid, text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------------------ the report follows the decision
create function clinic_reception.error_report_sync() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare j jsonb := to_jsonb(new); who uuid; note text; ok boolean;
begin
  if new.status is not distinct from old.status or new.status not in ('approved', 'rejected', 'cancelled') then return new; end if;
  ok := new.status = 'approved';
  who := coalesce(nullif(j->>'reviewed_by', ''), nullif(j->>'decided_by', ''))::uuid;
  note := coalesce(j->>'review_note', j->>'decision_note');
  update clinic_reception.error_reports e
     set status = case when not ok then 'open'
                       when e.settle = 'refund' and coalesce((e.impact->>'credit')::numeric, 0) > 0 then 'refund_due' else 'done' end,
         decided_by = case when new.status = 'cancelled' then e.decided_by else who end,
         decided_at = case when new.status = 'cancelled' then e.decided_at else now() end,
         decision_note = case when new.status = 'cancelled' then e.decision_note else note end,
         correction_id = case when ok then e.correction_id end,
         history = e.history || jsonb_build_array(jsonb_build_object('at', now(), 'by', who, 'step', new.status, 'kind', e.correction_kind, 'id', new.id, 'note', note))
   where e.correction_id = new.id and e.status = 'sent';
  return new;
end $$;
revoke all on function clinic_reception.error_report_sync() from public, anon, authenticated;
create trigger trg_error_report_sync after update of status on clinic_reception.requests for each row execute function clinic_reception.error_report_sync();
create trigger trg_error_report_sync after update of status on clinic_reception.source_fixes for each row execute function clinic_reception.error_report_sync();

-- ------------------------------------------------------------------------------------------------------------ the money impact (before / after)
create function clinic_reception.correction_impact(p_workspace uuid, p_kind text, p_subject uuid, p jsonb) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare i clinic_reception.invoices%rowtype; o clinic_reception.orders%rowtype; pay clinic_reception.payments%rowtype; ap clinic_reception.appointments%rowtype;
  credited numeric; v numeric; due numeric; unpaid numeric; credit numeric := 0; drawer numeric := 0; fee numeric := 0; owed numeric := 0; later numeric := 0;
  inv_before numeric; inv_after numeric; amt numeric; m text; lines jsonb := '[]'::jsonb; doc text;
begin
  p := coalesce(p, '{}'::jsonb);
  if p_kind in ('service_void', 'credit_note') then
    select * into i from clinic_reception.invoices where id = p_subject and workspace_id = p_workspace and kind = 'service';
    if not found then raise exception 'اختار الخدمة من الزيارة'; end if;
    select * into o from clinic_reception.orders where id = i.order_id;
    credited := coalesce((select sum(q.amount) from clinic_reception.requests q where q.workspace_id = p_workspace and q.kind in ('credit_note', 'service_void')
                                                                                 and q.subject_id = i.id and q.status = 'approved'), 0);
    inv_before := i.amount - coalesce(i.payer_amount, 0) - credited;
    if p_kind = 'service_void' then
      v := inv_before;
      fee := case when i.amount > 0 then round(coalesce(o.doctor_fee, 0) * v / i.amount, 2) else 0 end;
    else
      v := clinic_reception.number(coalesce(p->>'amount', '0'), 2, true);
      if v <= 0 or v > inv_before then raise exception 'التخفيض لازم يكون أكبر من صفر ومش أكبر من % ج', inv_before; end if;
      fee := clinic_reception.doctor_reduction(i.id, coalesce(o.doctor_fee, 0), v);
    end if;
    inv_after := inv_before - v;
    due := greatest(clinic_reception.due(i.id), 0); unpaid := least(due, v); credit := v - unpaid;
    if o.provider_id is not null then
      owed := greatest(-clinic_reception.balance(p_workspace, '2120', 'provider_id', o.provider_id::text), 0);
      doc := (select pr.name from clinic_reception.providers pr where pr.id = o.provider_id);
    end if;
    later := greatest(fee - owed, 0);
    lines := jsonb_build_array(
      jsonb_build_object('key', 'invoice', 'label', 'فاتورة المريض', 'before', inv_before, 'after', inv_after),
      jsonb_build_object('key', 'credit', 'label', 'رصيد المريض', 'change', credit),
      jsonb_build_object('key', 'drawer', 'label', 'الخزنة', 'change', 0),
      jsonb_build_object('key', 'fee', 'label', 'أتعاب ' || coalesce(doc, 'الدكتور'), 'before', coalesce(o.doctor_fee, 0), 'after', coalesce(o.doctor_fee, 0) - fee),
      jsonb_build_object('key', 'paid', 'label', 'صرف الدكتور', 'later', later));
    return jsonb_build_object('kind', p_kind, 'invoice_before', inv_before, 'invoice_after', inv_after, 'credit', credit, 'unpaid', unpaid, 'drawer', 0,
                              'fee_before', coalesce(o.doctor_fee, 0), 'fee_after', coalesce(o.doctor_fee, 0) - fee, 'fee_later', later, 'doctor', doc, 'lines', lines);
  elsif p_kind in ('receipt_amount_fix', 'method_fix') then
    select * into pay from clinic_reception.payments where id = p_subject and workspace_id = p_workspace;
    if not found then raise exception 'اختار الإيصال'; end if;
    if p_kind = 'receipt_amount_fix' then
      amt := clinic_reception.number(coalesce(p->>'amount_to', '0'), 2, true);
      if amt <= 0 or amt = pay.amount then raise exception 'اكتب المبلغ اللي المريض دفعه فعلًا (مختلف عن الإيصال)'; end if;
      drawer := case when pay.method = 'cash' then amt - pay.amount else 0 end;
      credit := greatest(amt - pay.amount, 0); unpaid := greatest(pay.amount - amt, 0);
      lines := jsonb_build_array(
        jsonb_build_object('key', 'receipt', 'label', 'الإيصال', 'before', pay.amount, 'after', amt),
        jsonb_build_object('key', 'credit', 'label', 'رصيد المريض', 'change', credit),
        jsonb_build_object('key', 'due', 'label', 'باقي على الزيارة', 'change', unpaid),
        jsonb_build_object('key', 'drawer', 'label', 'الخزنة', 'change', drawer));
      return jsonb_build_object('kind', p_kind, 'receipt_before', pay.amount, 'receipt_after', amt, 'credit', credit, 'unpaid', unpaid, 'drawer', drawer, 'fee_later', 0, 'lines', lines);
    end if;
    m := p->>'method';
    if m is null or clinic_reception.method_account(m) is null or m = pay.method then raise exception 'اختار طريقة الدفع الصحيحة (مختلفة عن المسجلة)'; end if;
    drawer := case when m = 'cash' then pay.amount when pay.method = 'cash' then -pay.amount else 0 end;
    lines := jsonb_build_array(
      jsonb_build_object('key', 'method', 'label', 'طريقة الدفع', 'before', pay.method, 'after', m),
      jsonb_build_object('key', 'drawer', 'label', 'الخزنة (كاش)', 'change', drawer),
      jsonb_build_object('key', 'invoice', 'label', 'فاتورة المريض', 'change', 0));
    return jsonb_build_object('kind', p_kind, 'method_from', pay.method, 'method_to', m, 'amount', pay.amount, 'credit', 0, 'drawer', drawer, 'fee_later', 0, 'lines', lines);
  elsif p_kind = 'source_fix' then
    select * into ap from clinic_reception.appointments where id = p_subject and workspace_id = p_workspace;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    if not clinic_reception.source_fix_allowed(btrim(coalesce(p->>'source', ''))) then raise exception 'اختار المصدر الصح من القايمة'; end if;
    lines := jsonb_build_array(
      jsonb_build_object('key', 'source', 'label', 'مصدر الحجز', 'before', clinic_reception.source_fix_label(coalesce(ap.source, 'unknown')),
                         'after', clinic_reception.source_fix_label(p->>'source')),
      jsonb_build_object('key', 'invoice', 'label', 'فاتورة المريض', 'change', 0),
      jsonb_build_object('key', 'drawer', 'label', 'الخزنة', 'change', 0),
      jsonb_build_object('key', 'fee', 'label', 'أتعاب الدكتور', 'note', 'بتتحسب تاني على المصدر الجديد بعد الاعتماد، ولو اتصرفت الفرق يتخصم من صرفه الجاي'));
    return jsonb_build_object('kind', p_kind, 'source_from', coalesce(ap.source, 'unknown'), 'source_to', p->>'source', 'credit', 0, 'drawer', 0, 'lines', lines);
  end if;
  raise exception 'نوع تصحيح مش معروف';
end $$;
revoke all on function clinic_reception.correction_impact(uuid, text, uuid, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------ one row for the screens
create function clinic_reception.error_report_row(e clinic_reception.error_reports) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', e.id, 'kind', e.kind, 'description', e.description, 'status', e.status, 'reported_at', e.reported_at,
    'reported_by', (select name from public.admins where id = e.reported_by), 'mine', e.reported_by = public.my_admin_id(),
    'appointment_id', e.appointment_id, 'visit_id', v.id, 'visit_no', v.visit_no, 'starts_at', a.starts_at,
    'patient', pt.name, 'file_no', pt.file_no, 'phone', pt.phone, 'doctor', pr.name, 'service', s.name,
    'source', coalesce(a.source, 'unknown'), 'source_label', clinic_reception.source_fix_label(coalesce(a.source, 'unknown')),
    'amount', (select coalesce(sum(i.amount), 0) from clinic_reception.invoices i where i.visit_id = v.id and i.kind = 'service'),
    'age_days', clinic_reception.cairo_day(now()) - clinic_reception.cairo_day(a.starts_at),
    'correction_kind', e.correction_kind, 'correction_id', e.correction_id, 'settle', e.settle, 'reason', e.reason, 'impact', e.impact, 'needs_owner', e.needs_owner,
    'handled_by', (select name from public.admins where id = e.handled_by), 'handled_by_me', e.handled_by = public.my_admin_id(), 'handled_at', e.handled_at,
    'decided_by', (select name from public.admins where id = e.decided_by), 'decided_at', e.decided_at, 'decision_note', e.decision_note,
    'closed_by', (select name from public.admins where id = e.closed_by), 'closed_at', e.closed_at, 'closed_note', e.closed_note, 'history', e.history)
    from clinic_reception.appointments a
    left join clinic_reception.visits v on v.appointment_id = a.id
    left join clinic_reception.patients pt on pt.id = a.patient_id
    left join clinic_reception.providers pr on pr.id = a.provider_id
    left join clinic_reception.services s on s.id = a.service_id
   where a.id = e.appointment_id
$$;
revoke all on function clinic_reception.error_report_row(clinic_reception.error_reports) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------------------ the public RPC
create function public.clinic_finance_corrections(p_action text, p_payload jsonb default '{}', p_token uuid default null)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare p jsonb := coalesce(p_payload, '{}'::jsonb); ws uuid; me uuid; e clinic_reception.error_reports%rowtype; ap clinic_reception.appointments%rowtype;
  v_visit uuid; k text; why text; note text; imp jsonb; subj uuid; v_settle text; req jsonb; rid uuid; src text; q text; grp text;
  can_review boolean; v_rows jsonb; cnt jsonb; v_age int;
begin
  ws := nullif(p->>'workspace_id', '')::uuid;
  if ws is null then
    select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
    if ws is null then raise exception 'مساحة الاستقبال الحية مش موجودة'; end if;
  end if;

  if p_action = 'report' then                                                   -- the reception: «في غلطة»
    me := clinic_reception.access(ws, 'view');
    k := p->>'kind'; why := btrim(coalesce(p->>'description', ''));
    if k is null or k not in ('service', 'medicine', 'price', 'source', 'other') then raise exception 'اختار نوع الغلطة'; end if;
    if length(why) < 5 then raise exception 'اكتب اللي حصل (5 حروف على الأقل)'; end if;
    select * into ap from clinic_reception.appointments where id = nullif(p->>'appointment_id', '')::uuid and workspace_id = ws;
    if not found then raise exception 'الزيارة مش موجودة'; end if;
    if ap.status in ('cancelled', 'no_show') then raise exception 'الحجز ده ملغي'; end if;
    select id into v_visit from clinic_reception.visits where appointment_id = ap.id;
    if v_visit is null then raise exception 'الحجز ده لسه ما بقاش زيارة — عدّله من «تعديل الحجز»'; end if;
    if exists (select 1 from clinic_reception.error_reports x where x.appointment_id = ap.id and x.kind = k and x.status in ('open', 'sent')) then
      raise exception 'فيه بلاغ مفتوح بنفس النوع على الزيارة دي — الحسابات شغالة عليه'; end if;
    insert into clinic_reception.error_reports(workspace_id, appointment_id, visit_id, kind, description, reported_by, history)
      values (ws, ap.id, v_visit, k, left(why, 500), me, jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'reported')))
      returning * into e;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'error_report', ap.id, jsonb_build_object('report', e.id, 'kind', k, 'description', why));
    return jsonb_build_object('id', e.id, 'status', e.status);

  elsif p_action = 'mine' then                                                  -- the reporter sees what happened to her reports
    me := clinic_reception.access(ws, 'view');
    return jsonb_build_object('rows', coalesce((select jsonb_agg(clinic_reception.error_report_row(x) order by x.reported_at desc)
      from (select * from clinic_reception.error_reports y where y.workspace_id = ws and y.reported_by = me
              and (nullif(p->>'appointment_id', '') is null or y.appointment_id = (p->>'appointment_id')::uuid)
            order by y.reported_at desc limit 50) x), '[]'::jsonb));
  end if;

  -- everything below: the accounts / management only
  me := public.my_admin_id();
  if me is null or not clinic_reception.correction_staff() or not (clinic_finance.allowed('view') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'الشاشة دي للحسابات بس' using errcode = '42501';
  end if;
  can_review := clinic_finance.allowed('review');

  if p_action = 'list' then
    grp := coalesce(nullif(p->>'group', ''), 'new');
    q := nullif(btrim(coalesce(p->>'q', '')), '');
    with base as (
      select x.*, a.starts_at, pt.name pname, pt.file_no, pt.phone, pr.name dname, v.visit_no
        from clinic_reception.error_reports x
        join clinic_reception.appointments a on a.id = x.appointment_id
        left join clinic_reception.visits v on v.appointment_id = a.id
        left join clinic_reception.patients pt on pt.id = a.patient_id
        left join clinic_reception.providers pr on pr.id = a.provider_id
       where x.workspace_id = ws
         and (q is null or pt.name ilike '%' || q || '%' or pt.file_no ilike '%' || q || '%' or pt.phone ilike '%' || q || '%'
              or pr.name ilike '%' || q || '%' or v.visit_no::text = q or x.description ilike '%' || q || '%'))
    select jsonb_build_object('new', count(*) filter (where status = 'open'), 'pending', count(*) filter (where status = 'sent'),
                              'refund', count(*) filter (where status = 'refund_due'), 'done', count(*) filter (where status in ('done', 'no_fix'))),
           coalesce((select jsonb_agg(clinic_reception.error_report_row(y) || jsonb_build_object(
                       'can_prepare', y.status = 'open' and (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')),
                       'can_decide', y.status = 'sent' and can_review and y.handled_by is distinct from me and (not y.needs_owner or clinic_finance.is_owner_override()),
                       'can_close', y.status in ('open', 'refund_due'))
                       order by y.reported_at desc)
                       from (select r2.* from clinic_reception.error_reports r2 join base b on b.id = r2.id
                              where (grp = 'new' and r2.status = 'open') or (grp = 'pending' and r2.status = 'sent')
                                 or (grp = 'refund' and r2.status = 'refund_due') or (grp = 'done' and r2.status in ('done', 'no_fix')) or grp = 'all'
                              order by r2.reported_at desc limit 200) y), '[]'::jsonb)
      into cnt, v_rows from base;
    return jsonb_build_object('group', grp, 'counts', cnt, 'rows', v_rows, 'can_review', can_review, 'is_owner', clinic_finance.is_owner_override());

  elsif p_action = 'context' then                                               -- one report: the visit's services, receipts, source
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid and workspace_id = ws;
    if not found then raise exception 'البلاغ مش موجود'; end if;
    select * into ap from clinic_reception.appointments where id = e.appointment_id;
    return clinic_reception.error_report_row(e) || jsonb_build_object(
      'credit', greatest(-clinic_reception.balance(ws, '2150', 'patient_id', ap.patient_id::text), 0),
      'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'description', i.description, 'amount', i.amount, 'payer_amount', i.payer_amount,
          'credited', i.credit_amount, 'due', clinic_reception.due(i.id), 'paid', coalesce((select sum(al.amount) from clinic_reception.allocations al where al.invoice_id = i.id), 0),
          'doctor_fee', o.doctor_fee, 'doctor', (select pr.name from clinic_reception.providers pr where pr.id = o.provider_id), 'executed', o.status = 'completed',
          'pending', exists (select 1 from clinic_reception.requests q2 where q2.workspace_id = ws and q2.subject_id = i.id and q2.kind in ('credit_note', 'service_void') and q2.status = 'pending'))
          order by i.created_at, i.id)
        from clinic_reception.invoices i left join clinic_reception.orders o on o.id = i.order_id
        where i.workspace_id = ws and i.visit_id = e.visit_id and i.kind = 'service'), '[]'::jsonb),
      'receipts', coalesce((select jsonb_agg(jsonb_build_object('id', pp.id, 'receipt_no', pp.receipt_no, 'method', pp.method, 'amount', pp.amount, 'created_at', pp.created_at,
          'package', pp.package_id is not null,
          'pending', exists (select 1 from clinic_reception.requests q3 where q3.workspace_id = ws and q3.subject_id = pp.id and q3.kind in ('receipt_amount_fix', 'method_fix', 'refund') and q3.status = 'pending'))
          order by pp.created_at, pp.id)
        from clinic_reception.payments pp
        where pp.workspace_id = ws and pp.patient_id = ap.patient_id
          and exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id where al.payment_id = pp.id and i.visit_id = e.visit_id)), '[]'::jsonb),
      'source_pending', exists (select 1 from clinic_reception.source_fixes sx where sx.appointment_id = ap.id and sx.status = 'pending'));

  elsif p_action = 'impact' then
    return clinic_reception.correction_impact(ws, p->>'correction', nullif(p->>'subject_id', '')::uuid, p);

  elsif p_action = 'prepare' then                                               -- the accountant files the correction (nothing posts yet)
    if not (clinic_finance.allowed('create') or public.has_role('general_manager') or public.has_role('super_admin')) then
      raise exception 'مش مسموح لك تعمل تعديل — محتاج صلاحية إضافة في الحسابات' using errcode = '42501'; end if;
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid and workspace_id = ws for update;
    if not found then raise exception 'البلاغ مش موجود'; end if;
    if e.status <> 'open' then raise exception 'البلاغ ده اتبعت أو اتقفل قبل كده'; end if;
    k := p->>'correction'; why := btrim(coalesce(p->>'reason', ''));
    if k is null or k not in ('service_void', 'credit_note', 'receipt_amount_fix', 'method_fix', 'source_fix') then raise exception 'اختار نوع التعديل'; end if;
    if length(why) < 5 then raise exception 'اكتب سبب التعديل (5 حروف على الأقل)'; end if;
    subj := case when k = 'source_fix' then e.appointment_id else nullif(p->>'subject_id', '')::uuid end;
    if k in ('service_void', 'credit_note') and not exists (select 1 from clinic_reception.invoices i where i.id = subj and i.visit_id = e.visit_id) then
      raise exception 'الخدمة دي مش من الزيارة اللي عليها البلاغ'; end if;
    if k in ('receipt_amount_fix', 'method_fix') and not exists (select 1 from clinic_reception.allocations al join clinic_reception.invoices i on i.id = al.invoice_id
                                                                  where al.payment_id = subj and i.visit_id = e.visit_id) then
      raise exception 'الإيصال ده مش من الزيارة اللي عليها البلاغ'; end if;
    imp := clinic_reception.correction_impact(ws, k, subj, p);
    v_settle := nullif(p->>'settle', '');
    if coalesce((imp->>'credit')::numeric, 0) > 0 then
      if v_settle is null or v_settle not in ('credit', 'refund') then raise exception 'اختار: الفلوس الزيادة تبقى رصيد للمريض ولا تترجع له'; end if;
    else v_settle := null; end if;
    v_age := clinic_reception.correction_age_days(k, subj);
    if k = 'source_fix' then
      src := btrim(coalesce(p->>'source', ''));
      select * into ap from clinic_reception.appointments where id = e.appointment_id for update;
      if ap.source = src then raise exception 'المصدر ده هو نفس المصدر الحالي'; end if;
      if exists (select 1 from clinic_reception.source_fixes where appointment_id = ap.id and status = 'pending') then
        raise exception 'فيه طلب تصحيح مستني الاعتماد على نفس الزيارة'; end if;
      insert into clinic_reception.source_fixes(workspace_id, appointment_id, visit_id, old_source, new_source, reason, suggestion, requested_by)
        values (ws, ap.id, e.visit_id, coalesce(ap.source, 'unknown'), src, left(why, 300), clinic_reception.source_fix_suggest(ap.id), me) returning id into rid;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
        values (ws, me, 'source_fix_requested', ap.id, jsonb_build_object('request', rid, 'from', coalesce(ap.source, 'unknown'), 'to', src, 'reason', why, 'report', e.id));
    else
      req := jsonb_build_object('kind', k, 'subject_id', subj, 'amount', case when k = 'credit_note' then p->>'amount' else '0' end,
                                'reason', 'بلاغ من الاستقبال: ' || left(why, 280), 'evidence', 'بلاغ ' || left(e.id::text, 8),
                                'report_id', e.id, 'settle', v_settle, 'impact', imp);
      if k = 'credit_note' then req := req || jsonb_build_object('scope', 'service'); end if;
      if k = 'receipt_amount_fix' then req := req || jsonb_build_object('amount_to', p->>'amount_to', 'remaining', 'due'); end if;
      if k = 'method_fix' then req := req || jsonb_build_object('method', p->>'method', 'reference', nullif(btrim(coalesce(p->>'reference', '')), '')); end if;
      perform public.clinic_reception_command(ws, 'request', req, coalesce(p_token, gen_random_uuid()));
      select id into rid from clinic_reception.requests where workspace_id = ws and kind = k and subject_id = subj and status = 'pending'
         and payload->>'report_id' = e.id::text order by created_at desc limit 1;
      if rid is null then raise exception 'التعديل ما اتبعتش — جرّب تاني'; end if;
    end if;
    update clinic_reception.error_reports
       set status = 'sent', correction_kind = k, correction_id = rid, settle = v_settle, reason = left(why, 500), impact = imp,
           needs_owner = coalesce(v_age, 0) > 30, handled_by = me, handled_at = now(),
           history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', 'prepared', 'kind', k, 'id', rid, 'note', why))
     where id = e.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'correction_prepared', e.appointment_id, jsonb_build_object('report', e.id, 'kind', k, 'request', rid, 'impact', imp, 'settle', v_settle, 'age_days', v_age));
    return jsonb_build_object('id', e.id, 'status', 'sent', 'correction_id', rid, 'needs_owner', coalesce(v_age, 0) > 30, 'impact', imp);

  elsif p_action = 'decide' then                                                -- through the existing approvals (their own gates)
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid and workspace_id = ws;
    if not found or e.status <> 'sent' or e.correction_id is null then raise exception 'البلاغ ده مش مستني اعتماد'; end if;
    note := btrim(coalesce(p->>'note', ''));
    if e.correction_kind = 'source_fix' then
      return public.clinic_reception_source_fix(ws, case when lower(coalesce(p->>'approve', '')) = 'true' then 'approve' else 'reject' end,
                                                jsonb_build_object('id', e.correction_id, 'note', note));
    end if;
    return public.clinic_reception_command(ws, 'request_review', jsonb_build_object('id', e.correction_id, 'approve', lower(coalesce(p->>'approve', '')) = 'true', 'note', note),
                                           coalesce(p_token, gen_random_uuid()));

  elsif p_action = 'close' then                                                 -- «مفيش غلطة» or «اترجعت الفلوس»
    select * into e from clinic_reception.error_reports where id = nullif(p->>'id', '')::uuid and workspace_id = ws for update;
    if not found or e.status not in ('open', 'refund_due') then raise exception 'البلاغ ده مش مفتوح'; end if;
    note := btrim(coalesce(p->>'note', ''));
    if length(note) < 3 then raise exception 'اكتب ملاحظة (3 حروف على الأقل)'; end if;
    update clinic_reception.error_reports
       set status = case when e.status = 'open' then 'no_fix' else 'done' end, closed_by = me, closed_at = now(), closed_note = left(note, 500),
           history = history || jsonb_build_array(jsonb_build_object('at', now(), 'by', me, 'step', case when e.status = 'open' then 'no_fix' else 'refunded' end, 'note', note))
     where id = e.id;
    insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (ws, me, 'error_report_closed', e.appointment_id, jsonb_build_object('report', e.id, 'from', e.status, 'note', note));
    return jsonb_build_object('id', e.id, 'status', case when e.status = 'open' then 'no_fix' else 'done' end);

  elsif p_action = 'log' then                                                   -- the full log (who reported / edited / approved)
    return jsonb_build_object('rows', coalesce((select jsonb_agg(clinic_reception.error_report_row(x) order by x.reported_at desc)
      from (select * from clinic_reception.error_reports y where y.workspace_id = ws order by y.reported_at desc limit 300) x), '[]'::jsonb));
  end if;
  raise exception 'إجراء مش معروف';
end $$;
revoke all on function public.clinic_finance_corrections(text, jsonb, uuid) from public, anon;
grant execute on function public.clinic_finance_corrections(text, jsonb, uuid) to authenticated;
-- ===== checks (real roles; everything below is rolled back) =====
create temp table ac_result(step text, ok boolean, detail text) on commit drop;
do $$
declare ws uuid; rec uuid; rec_u uuid; cs uuid; cs_u uuid; mar uuid := '55b4f324-bb44-4890-9a4c-e5b4fcb1f750'; mar_u uuid; fm uuid; fm_u uuid; gm uuid; gm_u uuid;
  own uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; own_u uuid;
  apA uuid; visA uuid; invA uuid; ordA uuid; payA uuid; provA uuid; feeA numeric;
  apB uuid; visB uuid; invB uuid; apC uuid;
  r1 uuid; r2 uuid; r3 uuid; r4 uuid; x jsonb; y jsonb; rid uuid; owed numeric; d1194 numeric; n int; src text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  select user_id into mar_u from public.admins where id = mar and active;
  select user_id into own_u from public.admins where id = own and active;
  select id, user_id into fm, fm_u from public.admins where active and role = 'financial_manager' and user_id is not null order by created_at limit 1;
  select id, user_id into gm, gm_u from public.admins where active and role = 'general_manager' and user_id is not null order by created_at limit 1;
  -- a reception-ONLY login (no finance / management role, also via extra roles): checked with the real has_role under its own claims
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role (and reception_only() under its own claims)
  for rec, rec_u in select xr_a.id, xr_a.user_id from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                    where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
    exit when clinic_reception.reception_only();
    rec := null; rec_u := null;
  end loop;
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'customer_service', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into cs, cs_u
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'customer_service' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                    where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if ws is null or mar_u is null or own_u is null or fm_u is null or gm_u is null or rec_u is null then raise exception 'live workspace / Mariam / owner / FM / GM / reception account missing'; end if;
  insert into ac_result values ('00 owner override exists (owner approves > 30 days)', exists (select 1 from clinic_finance.owner_override o where o.admin_id = own), 'owner_override');

  -- visit A: recent, executed, doctor fee posted, paid by a non-package receipt, nothing pending
  select a.id, v.id, i.id, o.id, o.provider_id, o.doctor_fee into apA, visA, invA, ordA, provA, feeA
    from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
    join clinic_reception.invoices i on i.visit_id = v.id and i.kind = 'service' join clinic_reception.orders o on o.id = i.order_id
   where a.workspace_id = ws and a.status = 'completed' and a.starts_at > now() - interval '25 days' and o.status = 'completed' and o.doctor_fee > 0 and o.provider_id is not null
     and coalesce(i.payer_amount, 0) = 0 and i.amount > 0 and clinic_reception.due(i.id) = 0
     and (select count(*) from clinic_reception.invoices i2 where i2.visit_id = v.id and i2.kind = 'service') = 1
     and exists (select 1 from clinic_reception.journal j where j.workspace_id = ws and j.source = 'doctor_fee' and j.source_id = o.id)
     and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.status in ('pending', 'approved'))
     and not exists (select 1 from clinic_reception.source_fixes sx where sx.appointment_id = a.id and sx.status = 'pending')
     and exists (select 1 from clinic_reception.allocations al join clinic_reception.payments pp on pp.id = al.payment_id where al.invoice_id = i.id and pp.package_id is null)

     and not exists (select 1 from clinic_reception.requests q2 join clinic_reception.allocations al2 on al2.payment_id = q2.subject_id join clinic_reception.invoices i2 on i2.id = al2.invoice_id
                       where i2.visit_id = v.id and q2.status = 'pending')
     and not exists (select 1 from clinic_reception.requests q3 join clinic_reception.invoices i3 on i3.id = q3.subject_id where i3.visit_id = v.id and q3.status = 'pending')
     and not exists (select 1 from clinic_reception.source_fixes sx2 where sx2.appointment_id = a.id and sx2.status = 'pending')
     and not exists (select 1 from clinic_reception.requests q4 where q4.status = 'pending' and (q4.payload->>'visit_id' = v.id::text or q4.payload->>'appointment_id' = a.id::text))
   order by a.starts_at desc limit 1;
  select al.payment_id into payA from clinic_reception.allocations al join clinic_reception.payments pp on pp.id = al.payment_id where al.invoice_id = invA and pp.package_id is null limit 1;
  -- visit B: another executed visit (made 40 days old inside this transaction)
  select a.id, v.id, i.id into apB, visB, invB
    from clinic_reception.appointments a join clinic_reception.visits v on v.appointment_id = a.id
    join clinic_reception.invoices i on i.visit_id = v.id and i.kind = 'service' join clinic_reception.orders o on o.id = i.order_id
   where a.workspace_id = ws and a.status = 'completed' and a.id <> apA and o.status = 'completed' and coalesce(i.payer_amount, 0) = 0 and i.amount >= 50
     and not exists (select 1 from clinic_reception.claims c where c.invoice_id = i.id)
     and not exists (select 1 from clinic_reception.requests q where q.subject_id = i.id and q.status in ('pending', 'approved'))
     and not exists (select 1 from clinic_reception.requests q2 join clinic_reception.allocations al2 on al2.payment_id = q2.subject_id join clinic_reception.invoices i2 on i2.id = al2.invoice_id
                       where i2.visit_id = v.id and q2.status = 'pending')
     and not exists (select 1 from clinic_reception.requests q3 join clinic_reception.invoices i3 on i3.id = q3.subject_id where i3.visit_id = v.id and q3.status = 'pending')
     and not exists (select 1 from clinic_reception.source_fixes sx2 where sx2.appointment_id = a.id and sx2.status = 'pending')
     and not exists (select 1 from clinic_reception.requests q4 where q4.status = 'pending' and (q4.payload->>'visit_id' = v.id::text or q4.payload->>'appointment_id' = a.id::text))
   order by a.starts_at desc limit 1;
  if invA is null or invB is null then raise exception 'no suitable live visits for the check'; end if;
  insert into ac_result values ('00 fixtures', true, 'A ' || apA || ' fee ' || feeA || ' / B ' || apB);
  -- (the appointment itself is not moved: clinic_reception.appointments_respect_gap; the 30-day rule of a service correction reads the visit / invoice)
  update clinic_reception.visits set opened_at = opened_at - interval '40 days' where id = visB;
  update clinic_reception.invoices set created_at = created_at - interval '40 days' where id = invB;

  -- 01 reception reports; duplicate refused
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin
    r1 := (public.clinic_finance_corrections('report', jsonb_build_object('appointment_id', apA, 'kind', 'service', 'description', 'الخدمة اتسجلت غلط (تجربة)'), null)->>'id')::uuid;
    begin
      perform public.clinic_finance_corrections('report', jsonb_build_object('appointment_id', apA, 'kind', 'service', 'description', 'نفس البلاغ تاني'), null);
      insert into ac_result values ('01 reception reports, duplicate refused', false, 'duplicate NOT refused');
    exception when others then insert into ac_result values ('01 reception reports, duplicate refused', r1 is not null and sqlerrm like '%بلاغ مفتوح%', sqlerrm); end;
  exception when others then insert into ac_result values ('01 reception reports, duplicate refused', false, sqlerrm); end;
  -- 02 reception can no longer file «طريقة الدفع» / «مبلغ الإيصال» / «المصدر»
  begin
    perform public.clinic_reception_command(ws, 'request', jsonb_build_object('kind', 'method_fix', 'subject_id', payA, 'amount', '0', 'method', 'pos', 'reference', '123', 'reason', 'تجربة', 'evidence', 'تجربة'), gen_random_uuid());
    insert into ac_result values ('02 reception method_fix refused', false, 'NOT refused');
  exception when others then insert into ac_result values ('02 reception method_fix refused', sqlerrm like '%بقى من الحسابات%', sqlerrm); end;
  begin
    perform public.clinic_reception_command(ws, 'request', jsonb_build_object('kind', 'receipt_amount_fix', 'subject_id', payA, 'amount', '0', 'amount_to', '1', 'remaining', 'due', 'reason', 'تجربة', 'evidence', 'تجربة'), gen_random_uuid());
    insert into ac_result values ('03 reception receipt_amount_fix refused', false, 'NOT refused');
  exception when others then insert into ac_result values ('03 reception receipt_amount_fix refused', sqlerrm like '%بقى من الحسابات%', sqlerrm); end;
  select case when coalesce(source, 'unknown') = 'phone' then 'walk_in' else 'phone' end into src from clinic_reception.appointments where id = apA;
  begin
    perform public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', apA, 'source', src, 'reason', 'تجربة'));
    insert into ac_result values ('04 reception source_fix refused', false, 'NOT refused');
    delete from clinic_reception.audit where entity_id = apA and action = 'source_fix_requested';
    delete from clinic_reception.source_fixes where appointment_id = apA and status = 'pending';
  exception when others then insert into ac_result values ('04 reception source_fix refused', sqlerrm like '%بقى من الحسابات%', sqlerrm); end;
  begin
    perform public.clinic_finance_corrections('list', '{}'::jsonb, null);
    insert into ac_result values ('05 reception cannot open the accounts list; sees her own report', false, 'list NOT refused');
  exception when others then
    x := public.clinic_finance_corrections('mine', '{}'::jsonb, null);
    insert into ac_result values ('05 reception cannot open the accounts list; sees her own report', sqlerrm like '%للحسابات بس%' and x->'rows'->0->>'id' = r1::text, sqlerrm);
  end;
  -- 06 customer service keeps «تصحيح المصدر» (not in the owner's order)
  if cs_u is not null then
    perform set_config('request.jwt.claims', jsonb_build_object('sub', cs_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', cs_u::text, true);
    begin
      x := public.clinic_reception_source_fix(ws, 'request', jsonb_build_object('appointment_id', apB, 'source', 'phone', 'reason', 'تجربة خدمة العملاء'));
      insert into ac_result values ('06 customer service source_fix still allowed, age recorded', (select age_days is not null and needs_owner = (age_days > 30) from clinic_reception.source_fixes where id = (x->>'id')::uuid), x::text);
      delete from clinic_reception.audit where entity_id = apB and action = 'source_fix_requested';
      delete from clinic_reception.source_fixes where id = (x->>'id')::uuid;
    exception when others then insert into ac_result values ('06 customer service source_fix still allowed, age recorded', sqlerrm like '%نفس المصدر%', sqlerrm); end;
  else insert into ac_result values ('06 customer service source_fix still allowed', true, 'no active customer service account — skipped'); end if;

  -- 07 Mariam: list / context / impact / prepare (settle required when the patient gets money back)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_finance_corrections('list', '{}'::jsonb, null);
    y := public.clinic_finance_corrections('context', jsonb_build_object('id', r1), null);
    insert into ac_result values ('07 Mariam sees the report and the visit',
      exists (select 1 from jsonb_array_elements(x->'rows') e where e->>'id' = r1::text and (e->>'can_prepare')::boolean and not (e->>'can_decide')::boolean)
      and jsonb_array_length(y->'invoices') = 1 and jsonb_array_length(y->'receipts') >= 1, (x->'counts')::text);
  exception when others then insert into ac_result values ('07 Mariam sees the report and the visit', false, sqlerrm); end;
  -- doctor already paid: what is owed to him on 2120 is paid out inside the transaction
  -- (not the source 'doctor_payout': that one is capped by the unified doctor balance; this in-txn line only marks what he is owed as paid)
  owed := -clinic_reception.balance(ws, '2120', 'provider_id', provA::text);
  begin
    if owed > 0 then perform clinic_reception.event_post(ws, 'test_doctor_paid', gen_random_uuid(), 'تجربة: الأتعاب اتصرفت (rollback)', '2120', '1112', owed, jsonb_build_object('provider_id', provA)); end if;
  exception when others then insert into ac_result values ('07b doctor marked paid (setup)', true, 'could not mark paid, deduction may not be exercised: ' || sqlerrm); end;
  owed := greatest(-clinic_reception.balance(ws, '2120', 'provider_id', provA::text), 0);
  d1194 := clinic_reception.balance(ws, '1194', 'provider_id', provA::text);
  begin
    x := public.clinic_finance_corrections('impact', jsonb_build_object('correction', 'service_void', 'subject_id', invA), null);
    insert into ac_result values ('08 impact: invoice → 0, paid part → credit, fee later', (x->>'invoice_after')::numeric = 0 and (x->>'credit')::numeric > 0
      and (x->>'fee_later')::numeric = (x->>'fee_before')::numeric - (x->>'fee_after')::numeric and (x->>'fee_later')::numeric > 0, (x - 'lines')::text);
  exception when others then insert into ac_result values ('08 impact', false, sqlerrm); end;
  begin
    perform public.clinic_finance_corrections('prepare', jsonb_build_object('id', r1, 'correction', 'service_void', 'subject_id', invA, 'reason', 'الخدمة اتسجلت غلط'), null);
    insert into ac_result values ('09 settle (credit / refund) required', false, 'NOT refused');
  exception when others then insert into ac_result values ('09 settle (credit / refund) required', sqlerrm like '%رصيد للمريض ولا تترجع%', sqlerrm); end;
  begin
    x := public.clinic_finance_corrections('prepare', jsonb_build_object('id', r1, 'correction', 'service_void', 'subject_id', invA, 'reason', 'الخدمة اتسجلت غلط', 'settle', 'refund'), null);
    rid := (x->>'correction_id')::uuid;
    insert into ac_result values ('10 Mariam files service_void → pending, nothing posted',
      x->>'status' = 'sent' and (select status = 'pending' and created_by = mar and payload->>'report_id' = r1::text from clinic_reception.requests where id = rid)
      and not exists (select 1 from clinic_reception.journal j where j.source_id = rid), x::text);
  exception when others then insert into ac_result values ('10 Mariam files service_void', false, sqlerrm); end;
  begin
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r1, 'approve', true, 'note', 'تجربة'), null);
    insert into ac_result values ('11 Mariam cannot approve', false, 'NOT refused');
  exception when others then insert into ac_result values ('11 Mariam cannot approve', true, sqlerrm); end;

  -- 12 Mahmoud approves with the impact; doctor already paid → the reversal becomes a debt off his next fee
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    x := public.clinic_finance_corrections('list', '{"group":"pending"}'::jsonb, null);
    insert into ac_result values ('12 Mahmoud sees it with can_decide', exists (select 1 from jsonb_array_elements(x->'rows') e where e->>'id' = r1::text and (e->>'can_decide')::boolean and e->'impact' is not null), (x->'counts')::text);
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r1, 'approve', true, 'note', 'تجربة اعتماد'), null);
    insert into ac_result values ('13 approved: request approved, report «refund_due», what was already paid → doctor debt on 1194',
      (select status from clinic_reception.requests where id = rid) = 'approved' and (select status from clinic_reception.error_reports where id = r1) = 'refund_due'
      and abs((clinic_reception.balance(ws, '1194', 'provider_id', provA::text) - d1194) - greatest((select (impact->>'fee_before')::numeric - (impact->>'fee_after')::numeric from clinic_reception.error_reports where id = r1) - owed, 0)) <= 0.01
      and clinic_reception.balance(ws, '2120', 'provider_id', provA::text) <= 0.005,
      '1194 +' || (clinic_reception.balance(ws, '1194', 'provider_id', provA::text) - d1194) || ' / 2120 ' || clinic_reception.balance(ws, '2120', 'provider_id', provA::text));
  exception when others then insert into ac_result values ('13 Mahmoud approves', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_finance_corrections('close', jsonb_build_object('id', r1, 'note', 'اترجعوا للمريض (تجربة)'), null);
    insert into ac_result values ('14 refund done → report closed', x->>'status' = 'done', x::text);
  exception when others then insert into ac_result values ('14 refund done → report closed', false, sqlerrm); end;

  -- 15 older than 30 days: Mahmoud cannot approve, the owner can
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin r2 := (public.clinic_finance_corrections('report', jsonb_build_object('appointment_id', apB, 'kind', 'price', 'description', 'السعر غلط (تجربة)'), null)->>'id')::uuid;
  exception when others then insert into ac_result values ('15a reception reports visit B', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_finance_corrections('prepare', jsonb_build_object('id', r2, 'correction', 'credit_note', 'subject_id', invB, 'amount', '10', 'reason', 'السعر الصح أقل 10', 'settle', 'credit'), null);
    insert into ac_result values ('15 > 30 days flagged for the owner', (x->>'needs_owner')::boolean and (select (payload->>'needs_owner')::boolean from clinic_reception.requests where id = (x->>'correction_id')::uuid), x::text);
  exception when others then insert into ac_result values ('15 > 30 days flagged for the owner', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin x := public.clinic_finance_corrections('list', '{"group":"pending"}'::jsonb, null);
  exception when others then insert into ac_result values ('16a Mahmoud list', false, sqlerrm); x := '{"rows":[]}'; end;
  begin
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r2, 'approve', true, 'note', 'تجربة'), null);
    insert into ac_result values ('16 Mahmoud refused on > 30 days (and no button)', false, 'NOT refused');
  exception when others then insert into ac_result values ('16 Mahmoud refused on > 30 days (and no button)', sqlerrm like '%للمالك بس%'
    and exists (select 1 from jsonb_array_elements(x->'rows') e where e->>'id' = r2::text and not (e->>'can_decide')::boolean), sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', own_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', own_u::text, true);
  begin
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r2, 'approve', true, 'note', 'تجربة المالك'), null);
    insert into ac_result values ('17 the owner approves > 30 days', (select status from clinic_reception.error_reports where id = r2) = 'done', 'ok');
  exception when others then insert into ac_result values ('17 the owner approves > 30 days', false, sqlerrm); end;

  -- 18 Mahmoud files a correction himself → he cannot approve it, the general manager can (source fix through the accounts)
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin r3 := (public.clinic_finance_corrections('report', jsonb_build_object('appointment_id', apA, 'kind', 'source', 'description', 'المصدر غلط (تجربة)'), null)->>'id')::uuid;
  exception when others then insert into ac_result values ('18a reception reports the source', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    x := public.clinic_finance_corrections('prepare', jsonb_build_object('id', r3, 'correction', 'source_fix', 'source', src, 'reason', 'المصدر الصح (تجربة)'), null);
    y := public.clinic_finance_corrections('list', '{"group":"pending"}'::jsonb, null);
  exception when others then insert into ac_result values ('18b Mahmoud files the source fix', false, sqlerrm); x := '{}'; y := '{"rows":[]}'; end;
  begin
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r3, 'approve', true, 'note', 'تجربة'), null);
    insert into ac_result values ('18 Mahmoud cannot approve his own correction', false, 'NOT refused');
  exception when others then insert into ac_result values ('18 Mahmoud cannot approve his own correction', x->>'status' = 'sent'
    and exists (select 1 from jsonb_array_elements(y->'rows') e where e->>'id' = r3::text and not (e->>'can_decide')::boolean), sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', gm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', gm_u::text, true);
  begin
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r3, 'approve', true, 'note', 'تجربة المدير العام'), null);
    insert into ac_result values ('19 the general manager approves; source changed', (select status from clinic_reception.error_reports where id = r3) = 'done'
      and (select source from clinic_reception.appointments where id = apA) = src, 'ok');
  exception when others then insert into ac_result values ('19 the general manager approves; source changed', false, sqlerrm); end;

  -- 20 rejected → back to Mariam; «مفيش غلطة» closes it; the log
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', rec_u::text, true);
  begin r4 := (public.clinic_finance_corrections('report', jsonb_build_object('appointment_id', apB, 'kind', 'other', 'description', 'غلطة تانية (تجربة)'), null)->>'id')::uuid;
  exception when others then insert into ac_result values ('20a reception reports another', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_finance_corrections('prepare', jsonb_build_object('id', r4, 'correction', 'credit_note', 'subject_id', invB, 'amount', '5', 'reason', 'تجربة رفض', 'settle', 'credit'), null);
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
    perform public.clinic_finance_corrections('decide', jsonb_build_object('id', r4, 'approve', false, 'note', 'مش واضح'), null);
    insert into ac_result values ('20 rejected → back to «جديدة» for Mariam', (select status = 'open' and correction_id is null from clinic_reception.error_reports where id = r4)
      and (select status from clinic_reception.requests where id = (x->>'correction_id')::uuid) = 'rejected', 'ok');
  exception when others then insert into ac_result values ('20 rejected → back to «جديدة» for Mariam', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mar_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', mar_u::text, true);
  begin
    x := public.clinic_finance_corrections('close', jsonb_build_object('id', r4, 'note', 'مفيش غلطة (تجربة)'), null);
    y := public.clinic_finance_corrections('log', '{}'::jsonb, null);
    select count(*) into n from clinic_reception.audit where action in ('error_report', 'correction_prepared', 'error_report_closed') and entity_id in (apA, apB);
    insert into ac_result values ('21 «مفيش غلطة» + the log', x->>'status' = 'no_fix' and jsonb_array_length(y->'rows') >= 4 and n >= 8, 'audit ' || n);
  exception when others then insert into ac_result values ('21 «مفيش غلطة» + the log', false, sqlerrm); end;
  insert into ac_result values ('22 nothing removed: saved functions kept', to_regprocedure('clinic_reception.review_operation_before_age_gate(uuid,jsonb,uuid)') is not null
    and to_regprocedure('clinic_reception.source_fix_before_age_gate(uuid,text,jsonb)') is not null and to_regprocedure('clinic_reception.source_fix_before_refee(uuid,text,jsonb)') is not null, 'ok');
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from ac_result order by step;
do $$ begin if exists (select 1 from ac_result where not ok) then raise exception 'accounting corrections live check failed'; end if; end $$;
rollback;
