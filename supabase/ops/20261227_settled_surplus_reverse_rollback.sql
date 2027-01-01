-- Undo of 20261227_settled_surplus_reverse_apply.sql: the settlement counts again. Nothing is deleted: the income is posted once more and the case gets its old
-- row back from the audit. Refused once anybody decided anything new on the case. On the owner's word only.
begin;
set local lock_timeout = '5s';
select set_config('ssmpd.rev_case', '', true), set_config('ssmpd.owner_confirmed', 'no', true);
-- >>> undo >>>
do $und$
declare v_case uuid := nullif(current_setting('ssmpd.rev_case', true), '')::uuid; c clinic_finance.cash_cases%rowtype; a clinic_finance.audit%rowtype; old_ clinic_finance.cash_cases%rowtype; new_id uuid;
begin
  if coalesce(current_setting('ssmpd.owner_confirmed', true), '') <> 'yes' then raise exception 'محتاج كلمة المالك — ssmpd.owner_confirmed'; end if;
  perform clinic_finance.lock_day();
  select * into c from clinic_finance.cash_cases where id = v_case for update;
  select * into a from clinic_finance.audit where entity_id = v_case and action = 'cash_case_settle_reversed' order by created_at desc, id desc limit 1;
  if c.id is null or a.id is null then raise exception 'مفيش عكس متسجل على الملف ده'; end if;
  if c.settle_status is distinct from 'rejected' or c.status <> 'decided' or c.settle_reviewed_by is distinct from a.actor or c.settle_review_note is distinct from a.detail->>'note'
     or exists (select 1 from clinic_finance.platform_repairs x where x.case_id = c.id and x.status in ('pending', 'approved')) then
    raise exception 'حصل قرار جديد على الملف بعد العكس — مش هينفع يترجع أوتوماتيك'; end if;
  old_ := jsonb_populate_record(null::clinic_finance.cash_cases, a.detail->'before');
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by) values ('cash_case_settlement', gen_random_uuid(), 'رجوع تسوية زيادة خزينة بعد عكسها', c.shift_id, a.actor) returning id into new_id;
  insert into clinic_finance.lines(entry_id, account, debit, credit) select new_id, l.account, l.credit, l.debit from clinic_finance.lines l where l.entry_id = (a.detail->>'reversed_by')::uuid order by l.debit;
  update clinic_finance.cash_cases set settle_status = old_.settle_status, settle_entry_id = old_.settle_entry_id, settle_reviewed_by = old_.settle_reviewed_by,
    settle_reviewed_at = old_.settle_reviewed_at, decision = old_.decision, decision_note = old_.decision_note, settle_review_note = old_.settle_review_note, updated_by = a.actor, updated_at = now() where id = c.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (a.actor, 'cash_case_settle_reversal_undone', c.id, jsonb_build_object('entry', a.detail->'entry', 'posted_again_by', new_id));
end $und$;
-- <<< undo <<<
commit;
