-- READ-ONLY statement behind «الحساب والفواتير» tiles (owner «اديني كشف», 2026-12-18, via main 10):
--   «إجمالي على المرضى» = Σ over patients with due > 0 of due, «أرصدة للمرضى عندنا» = Σ over patients with credit > 0 of credit —
--   exactly what reception-look.js balTiles() adds up from clinic_reception_snapshot().patients, where (base snapshot):
--     due    =  clinic_reception.balance(ws, '1122', 'patient_id', id)  = Σ(debit − credit) of account 1122 tagged with that patient
--     credit = −clinic_reception.balance(ws, '2150', 'patient_id', id)  = Σ(credit − debit) of account 2150 tagged with that patient
--   on the workspace the screen shows (the LIVE one). Practice / trial workspaces are listed too, flagged, never in the check.
-- NO patient names, NO phones: only the reception file number (file_no) and the archive code (P-YYYY-…) when linked.
-- Output (copy each result as CSV): A per patient · B per open invoice · C per credit (FIFO: oldest credit used first) · CHECK.
-- Pure SELECTs (no temp objects) so it runs inside a read-only transaction.
begin;
set transaction read only;
set local statement_timeout = '120s';

-- A) per patient
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live' else 'practice/trial' end as kind
    from clinic_reception.workspaces w),
flags as (select f.record_type, f.record_key from clinic_finance.test_flags f where f.unflagged_at is null and f.deleted_at is null),
pt as (
  select j.workspace_id, (j.dimensions->>'patient_id')::uuid as patient_id,
         round(sum(case when l.account = '1122' then l.debit - l.credit else 0 end), 2) as due,
         round(sum(case when l.account = '2150' then l.credit - l.debit else 0 end), 2) as credit
    from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where l.account in ('1122', '2150') and j.dimensions ? 'patient_id' and (j.dimensions->>'patient_id') ~ '^[0-9a-f-]{36}$'
   group by 1, 2),
px as (
  select b.workspace_id, b.patient_id, ws.kind as workspace, x.file_no,
         (select ap.patient_code from public.patients ap where ap.id = (to_jsonb(x)->>'patient_id')::uuid) as archive_code,
         greatest(b.due, 0) as due, greatest(b.credit, 0) as credit,
         exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = b.patient_id::text) as test_patient
    from pt b join ws on ws.id = b.workspace_id left join clinic_reception.patients x on x.id = b.patient_id
   where b.due > 0 or b.credit > 0)
select 'A' as part, workspace, file_no, archive_code, due, credit,
       case when workspace <> 'live' then 'PRACTICE/TRIAL WORKSPACE' when test_patient then 'TEST PATIENT' else '' end as flag
  from px order by workspace, due desc, credit desc, file_no;

-- B) per open invoice (remaining = account 1122 tagged with the invoice)
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live' else 'practice/trial' end as kind
    from clinic_reception.workspaces w),
flags as (select f.record_type, f.record_key from clinic_finance.test_flags f where f.unflagged_at is null and f.deleted_at is null),
pt as (
  select j.workspace_id, (j.dimensions->>'patient_id')::uuid as patient_id,
         round(sum(case when l.account = '1122' then l.debit - l.credit else 0 end), 2) as due,
         round(sum(case when l.account = '2150' then l.credit - l.debit else 0 end), 2) as credit
    from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where l.account in ('1122', '2150') and j.dimensions ? 'patient_id' and (j.dimensions->>'patient_id') ~ '^[0-9a-f-]{36}$'
   group by 1, 2),
px as (
  select b.workspace_id, b.patient_id, ws.kind as workspace, x.file_no,
         (select ap.patient_code from public.patients ap where ap.id = (to_jsonb(x)->>'patient_id')::uuid) as archive_code,
         greatest(b.due, 0) as due, greatest(b.credit, 0) as credit,
         exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = b.patient_id::text) as test_patient
    from pt b join ws on ws.id = b.workspace_id left join clinic_reception.patients x on x.id = b.patient_id
   where b.due > 0 or b.credit > 0)
select 'B' as part, ws.kind as workspace, x.file_no, i.invoice_no,
       (select (v.opened_at at time zone 'Africa/Cairo')::date from clinic_reception.visits v where v.id = i.visit_id) as visit_date,
       coalesce((select o.snapshot->>'name' from clinic_reception.orders o where o.id = i.order_id), i.kind) as service,
       i.amount as invoice_amount,
       coalesce((select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = i.id), 0) as paid,
       r.remaining,
       (select ad.name from clinic_reception.journal j2 join public.admins ad on ad.id = j2.actor_id
         where j2.workspace_id = i.workspace_id and j2.dimensions->>'invoice_id' = i.id::text order by j2.created_at limit 1) as created_by_staff,
       case when ws.kind <> 'live' then 'PRACTICE/TRIAL WORKSPACE'
            when exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = i.patient_id::text) then 'TEST PATIENT'
            when exists (select 1 from flags f where f.record_type = 'invoice' and f.record_key in (i.id::text, coalesce(i.finance_invoice_id::text, '-'))) then 'TEST INVOICE'
            else '' end as flag
  from clinic_reception.invoices i
  join ws on ws.id = i.workspace_id
  left join clinic_reception.patients x on x.id = i.patient_id
  join lateral (select round(sum(l.debit - l.credit), 2) as remaining from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
                 where j.workspace_id = i.workspace_id and l.account = '1122' and j.dimensions->>'invoice_id' = i.id::text) r on true
 where r.remaining > 0
 order by ws.kind, x.file_no, i.invoice_no;

-- C) per credit: every posting that ADDED to the patient's credit (2150), oldest first; later uses eat the oldest first (FIFO)
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live' else 'practice/trial' end as kind
    from clinic_reception.workspaces w),
flags as (select f.record_type, f.record_key from clinic_finance.test_flags f where f.unflagged_at is null and f.deleted_at is null),
pt as (
  select j.workspace_id, (j.dimensions->>'patient_id')::uuid as patient_id,
         round(sum(case when l.account = '1122' then l.debit - l.credit else 0 end), 2) as due,
         round(sum(case when l.account = '2150' then l.credit - l.debit else 0 end), 2) as credit
    from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where l.account in ('1122', '2150') and j.dimensions ? 'patient_id' and (j.dimensions->>'patient_id') ~ '^[0-9a-f-]{36}$'
   group by 1, 2),
px as (
  select b.workspace_id, b.patient_id, ws.kind as workspace, x.file_no,
         (select ap.patient_code from public.patients ap where ap.id = (to_jsonb(x)->>'patient_id')::uuid) as archive_code,
         greatest(b.due, 0) as due, greatest(b.credit, 0) as credit,
         exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = b.patient_id::text) as test_patient
    from pt b join ws on ws.id = b.workspace_id left join clinic_reception.patients x on x.id = b.patient_id
   where b.due > 0 or b.credit > 0),
cr as (
  select j.workspace_id, (j.dimensions->>'patient_id')::uuid as patient_id, j.id as entry_id, j.source, j.source_id, j.created_at, j.actor_id,
         sum(l.credit) as added, sum(l.debit) as used_here
    from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where l.account = '2150' and j.dimensions ? 'patient_id' and (j.dimensions->>'patient_id') ~ '^[0-9a-f-]{36}$'
   group by j.workspace_id, j.dimensions->>'patient_id', j.id, j.source, j.source_id, j.created_at, j.actor_id),
c as (
  select b.*, sum(b.added) over (partition by b.workspace_id, b.patient_id order by b.created_at, b.entry_id) as cum_added,
         sum(b.used_here) over (partition by b.workspace_id, b.patient_id) as total_used
    from cr b)
select 'C' as part, ws.kind as workspace, x.file_no,
       case when c.source ilike '%advance%' or c.source ilike '%booking%' then 'advance (مقدم حجز)'
            when c.source ilike '%package%' then 'package (باكج)'
            when c.source ilike '%refund%' then 'refund pending (استرداد)'
            when c.source ilike '%payment%' or c.source ilike '%collect%' then 'overpayment / prepay (دفع زيادة / مقدّم)'
            else c.source end as source_kind, c.source as source_raw,
       (c.created_at at time zone 'Africa/Cairo')::date as date, c.added as original_amount,
       round(c.added - greatest(0, least(c.added, c.cum_added - c.total_used)), 2) as used,
       round(greatest(0, least(c.added, c.cum_added - c.total_used)), 2) as remaining,
       (select p.receipt_no from clinic_reception.payments p where p.id = c.source_id) as receipt_no,
       (select ad.name from public.admins ad where ad.id = c.actor_id) as received_by_staff,
       case when ws.kind <> 'live' then 'PRACTICE/TRIAL WORKSPACE'
            when exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = c.patient_id::text) then 'TEST PATIENT'
            when exists (select 1 from flags f where f.record_type in ('patient_credit', 'advance') and f.record_key = c.source_id::text) then 'TEST CREDIT'
            else '' end as flag
  from c
  join ws on ws.id = c.workspace_id
  join px on px.workspace_id = c.workspace_id and px.patient_id = c.patient_id and px.credit > 0
  left join clinic_reception.patients x on x.id = c.patient_id
 where c.added > 0 and greatest(0, least(c.added, c.cum_added - c.total_used)) > 0
 order by ws.kind, x.file_no, c.created_at;

-- CHECK: the two tiles (live workspace only) vs the screen; how much of each total sits on test-flagged patients
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live' else 'practice/trial' end as kind
    from clinic_reception.workspaces w),
flags as (select f.record_type, f.record_key from clinic_finance.test_flags f where f.unflagged_at is null and f.deleted_at is null),
pt as (
  select j.workspace_id, (j.dimensions->>'patient_id')::uuid as patient_id,
         round(sum(case when l.account = '1122' then l.debit - l.credit else 0 end), 2) as due,
         round(sum(case when l.account = '2150' then l.credit - l.debit else 0 end), 2) as credit
    from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where l.account in ('1122', '2150') and j.dimensions ? 'patient_id' and (j.dimensions->>'patient_id') ~ '^[0-9a-f-]{36}$'
   group by 1, 2),
px as (
  select b.workspace_id, b.patient_id, ws.kind as workspace, x.file_no,
         (select ap.patient_code from public.patients ap where ap.id = (to_jsonb(x)->>'patient_id')::uuid) as archive_code,
         greatest(b.due, 0) as due, greatest(b.credit, 0) as credit,
         exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = b.patient_id::text) as test_patient
    from pt b join ws on ws.id = b.workspace_id left join clinic_reception.patients x on x.id = b.patient_id
   where b.due > 0 or b.credit > 0)
select 'CHECK' as part,
       sum(due) as total_due, count(*) filter (where due > 0) as patients_due,
       sum(credit) as total_credit, count(*) filter (where credit > 0) as patients_credit,
       sum(due) = 8973.21 and count(*) filter (where due > 0) = 15 as due_matches_screen_8973_21_x15,
       sum(credit) = 7993.67 and count(*) filter (where credit > 0) = 20 as credit_matches_screen_7993_67_x20,
       coalesce(sum(due) filter (where test_patient), 0) as due_on_test_patients,
       coalesce(sum(credit) filter (where test_patient), 0) as credit_on_test_patients
  from px where workspace = 'live';

-- CHECK-other: practice / trial workspaces (never part of the tiles above)
with ws as (
  select w.id, case when w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) then 'live' else 'practice/trial' end as kind
    from clinic_reception.workspaces w),
flags as (select f.record_type, f.record_key from clinic_finance.test_flags f where f.unflagged_at is null and f.deleted_at is null),
pt as (
  select j.workspace_id, (j.dimensions->>'patient_id')::uuid as patient_id,
         round(sum(case when l.account = '1122' then l.debit - l.credit else 0 end), 2) as due,
         round(sum(case when l.account = '2150' then l.credit - l.debit else 0 end), 2) as credit
    from clinic_reception.journal_lines l join clinic_reception.journal j on j.id = l.entry_id
   where l.account in ('1122', '2150') and j.dimensions ? 'patient_id' and (j.dimensions->>'patient_id') ~ '^[0-9a-f-]{36}$'
   group by 1, 2),
px as (
  select b.workspace_id, b.patient_id, ws.kind as workspace, x.file_no,
         (select ap.patient_code from public.patients ap where ap.id = (to_jsonb(x)->>'patient_id')::uuid) as archive_code,
         greatest(b.due, 0) as due, greatest(b.credit, 0) as credit,
         exists (select 1 from flags f where f.record_type = 'patient' and f.record_key = b.patient_id::text) as test_patient
    from pt b join ws on ws.id = b.workspace_id left join clinic_reception.patients x on x.id = b.patient_id
   where b.due > 0 or b.credit > 0)
select 'CHECK-other' as part, workspace, sum(due) as due, sum(credit) as credit, count(*) as patients
  from px where workspace <> 'live' group by workspace;

rollback;
