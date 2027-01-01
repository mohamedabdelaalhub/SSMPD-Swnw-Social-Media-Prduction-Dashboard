-- A no-shift payment belongs to ONE shift (staff report via the owner 2026-12-22: «جيت اعمل PDF حاسبلي حالة واخدة حقنة مرتين وانا
-- عاملالها تحصيل مرة واحدة فقط»).
-- A reception payment recorded without a drawer shift (wallet / instapay / bank: payments.shift_id IS NULL) was joined to EVERY finance
-- shift of its cashier whose time covers it. A cashier with two overlapping shifts saw one receipt twice in «الوارد والمنصرف» /
-- «حركات اليوم» and in the totals. The payment, the journal and the service were single and correct: reports only.
-- Rule (one helper, clinic_finance.no_shift_payment_shift): among ALL that cashier's shifts covering the payment time
-- (opened_at <= at <= coalesce(closed_at, now()), the same window the reports use) a non-main shift wins over a main-treasury one,
-- then the latest opened_at, then the highest id. The two report joins keep their old condition and add «f.id = that shift», so a
-- report filtered to the older shift no longer shows the payment, and the shifts add up to the total.
-- Patched (exact one-line anchors, refused unless the live md5(prosrc) is the reviewed one; CREATE OR REPLACE from
-- pg_get_functiondef keeps owner, volatility, security, search_path and grants):
--   A) ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)   md5 51fd3390384aaf25cc4c8299004ad0cf
--   B) clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid) md5 e2cda9ef6fd3a3409ddd2bd3036ceac1
-- Not touched: the public.* walls, ro_inner.clinic_finance_my_collections() (one shift already), B's own 'shift' lookup, shift_cash /
-- handover / shift review (they use entries tagged with the shift, not this join).
-- The old bodies are the exact reverse of the one-line replace; the rollback restores them and checks the md5 above.
-- Rollback: supabase/rollbacks/20261222090000_no_shift_payment_one_shift.rollback.sql — live dry-run: tests/no-shift-payment-one-shift-live-rollback.sql
begin;
set local lock_timeout = '5s';

create function clinic_finance.no_shift_payment_shift(p_cashier uuid, p_at timestamptz) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select fs.id from clinic_finance.shifts fs
   where fs.cashier_id = p_cashier and p_at between fs.opened_at and coalesce(fs.closed_at, now())
   order by coalesce(fs.is_main, false), fs.opened_at desc, fs.id desc
   limit 1 $$;
revoke all on function clinic_finance.no_shift_payment_shift(uuid, timestamptz) from public, anon, authenticated;

do $mig$
declare p record; fn regprocedure; src text; def text; n int;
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
    if md5(src) <> p.want then raise exception 'نص % اتغيّر (md5 % بدل %) — مش هنعدّل', p.sig, md5(src), p.want; end if;
    n := (length(src) - length(replace(src, p.old_line, ''))) / length(p.old_line);
    if n <> 1 then raise exception 'السطر المستهدف في % موجود % مرة', p.sig, n; end if;
    def := pg_get_functiondef(fn);
    if (length(def) - length(replace(def, p.old_line, ''))) / length(p.old_line) <> 1 then raise exception 'تعريف % غير متوقع', p.sig; end if;
    execute replace(def, p.old_line, p.new_line);
    if (select md5(prosrc) from pg_proc where oid = fn) <> md5(replace(src, p.old_line, p.new_line)) then
      raise exception 'تعديل % مش زي المتوقع', p.sig; end if;
    raise notice '% patched: % -> %', p.sig, md5(src), (select md5(prosrc) from pg_proc where oid = fn);
  end loop;
end $mig$;

notify pgrst, 'reload schema';
commit;
