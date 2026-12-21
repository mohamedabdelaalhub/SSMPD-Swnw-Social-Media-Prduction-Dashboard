-- Rollback of 20261222090000_no_shift_payment_one_shift.sql — exact: each of the two one-line patches is reversed (the new line must be
-- found exactly once) and the body must come back to the md5 the migration checked; then the helper is dropped.
begin;
set local lock_timeout = '5s';
do $rb$
declare p record; fn regprocedure; src text; def text;
begin
  for p in select * from (values
      ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '51fd3390384aaf25cc4c8299004ad0cf',
       'join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at),',
       'join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at and f.id = clinic_finance.no_shift_payment_shift(rp.created_by, rp.created_at)),'),
      ('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)', 'e2cda9ef6fd3a3409ddd2bd3036ceac1',
       'join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at),',
       'join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at and f.id = clinic_finance.no_shift_payment_shift(rp.created_by, rp.created_at)),')
    ) as t(sig, want, old_line, new_line)
  loop
    fn := to_regprocedure(p.sig);
    if fn is null then raise exception 'الدالة % مش موجودة', p.sig; end if;
    select prosrc into src from pg_proc where oid = fn;
    if (length(src) - length(replace(src, p.new_line, ''))) / length(p.new_line) <> 1 then raise exception 'التعديل مش موجود مرة واحدة في %', p.sig; end if;
    def := pg_get_functiondef(fn);
    execute replace(def, p.new_line, p.old_line);
    if (select md5(prosrc) from pg_proc where oid = fn) <> p.want then raise exception 'رجوع % ما رجعش للنص الأصلي', p.sig; end if;
  end loop;
end $rb$;
drop function clinic_finance.no_shift_payment_shift(uuid, timestamptz);
notify pgrst, 'reload schema';
commit;
