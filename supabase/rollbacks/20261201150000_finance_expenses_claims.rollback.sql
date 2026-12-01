-- Rollback of 20261201150000_finance_expenses_claims.sql («مصروفات ومطالبات», help 424).
-- Apply the cron rollback (20261201150100) FIRST if that file was applied.
-- Refuses when money already moved through the screen (posted card charges, approved claim payments, partner payments from the screen)
-- — those entries live in the ledger and need an owner decision, they are never deleted here.
begin;

do $$ begin
  if to_regclass('clinic_finance.ec_source_rows') is null then raise exception 'الملف مش متطبق'; end if;
  if to_regprocedure('public.ec_sync_token_valid(text)') is not null then raise exception 'ارجع 20261201150100 (الـcron) الأول'; end if;
  if exists (select 1 from clinic_finance.ec_row_posts) or exists (select 1 from clinic_finance.ec_claim_payments where status = 'approved')
     or exists (select 1 from clinic_finance.ec_partner_payments x join clinic_finance.partner_moves m on m.id = x.move_id where m.status = 'approved')
    then raise exception 'فيه قيود اترحّلت من الشاشة — الرجوع محتاج قرار المالك'; end if;
  if exists (select 1 from clinic_finance.lines where account = (select detail->>'code' from clinic_finance.ec_saved_state where name = 'subs_account'))
    then raise exception 'حساب الاشتراكات الجديد عليه قيود — الرجوع محتاج قرار'; end if;
end $$;

drop function public.clinic_finance_expenses_claims(text, jsonb);
drop function clinic_finance.ec_claim_audit(uuid);
drop function clinic_finance.ec_claims();
drop function clinic_finance.ec_claim_line_rows(text, text);
drop trigger ec_partner_move_posted on clinic_finance.partner_moves;
drop function clinic_finance.ec_partner_move_posted();
drop function public.ec_outbox_lease(int), public.ec_outbox_ack(uuid, boolean, text), public.ec_ingest(jsonb);
drop function clinic_finance.ec_partner_file_balance();
drop function clinic_finance.ec_movements();
drop function clinic_finance.ec_expense_ok(text), clinic_finance.ec_can(), clinic_finance.ec_vendor_account(text, text), clinic_finance.ec_day(text), clinic_finance.ec_num(text),
  clinic_finance.ec_party(text), clinic_finance.ec_doc_match(text, text), clinic_finance.ec_name_score(text, text), clinic_finance.ec_dname(text),
  clinic_finance.ec_pname(text), clinic_finance.ec_norm(text);
-- pending partner requests made from the screen stay in «حساب الشريك» as ordinary requests (nothing posted yet)
drop table clinic_finance.ec_sheet_outbox, clinic_finance.ec_claim_payments, clinic_finance.ec_claim_links, clinic_finance.ec_partner_payments,
  clinic_finance.ec_row_posts, clinic_finance.ec_post_batches, clinic_finance.ec_source_rows, clinic_finance.ec_vendor_accounts, clinic_finance.ec_settings;

-- the subscriptions account goes; «الفيزا» back exactly as it was
do $$ declare v text := (select detail->>'code' from clinic_finance.ec_saved_state where name = 'subs_account'); c jsonb; b jsonb; begin
  delete from clinic_finance.account_config where code = v;
  delete from clinic_finance.accounts where code = v;
  select detail into c from clinic_finance.ec_saved_state where name = 'visa_config';
  if c is not null then
    update clinic_finance.account_config set archived = (c->>'archived')::boolean, active = (c->>'active')::boolean, revision = revision + 1 where code = '0102010304';
  end if;
  select detail into b from clinic_finance.ec_saved_state where name = 'visa_breakdown';
  if b is not null then
    insert into clinic_finance.breakdown_archived(code, name, parent_code, archived_at)
      values (b->>'code', b->>'name', b->>'parent_code', (b->>'archived_at')::timestamptz) on conflict (code) do nothing;
  end if;
end $$;
drop table clinic_finance.ec_saved_state;

commit;
