-- «حسابات آخر الشهر»: the same dental-lab invoice (or centre referral) is recorded once, and a line that was already paid cannot be cancelled.
-- Before: the server stopped only a second press of the same window, so three people could record one paper three times and it was all paid; and cancelling a paid
-- line left the month on a minus that nobody was told about.
-- Now: the same party, the same number and the same amount is refused with who recorded it and when. The number is a visit or case number, so a second real piece of
-- the same price is still possible: the window asks, and sends again = true. A cancel is refused when the month would be left with more paid (or waiting) than due.
-- Lines already recorded are not touched.
-- Rollback: supabase/rollbacks/20261231520000_month_end_item_once.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    insert into clinic_finance.month_end_items(party, day, ref,$q$,
     $q$    if not coalesce((p->>'again')::boolean, false) then
      select * into it from clinic_finance.month_end_items i where i.party = p->>'party' and i.voided_at is null and i.amount = amt
        and lower(btrim(i.ref)) = lower(btrim(coalesce(p->>'ref', ''))) order by i.created_at limit 1;
      if found then raise exception 'متسجلة قبل كده: رقم % بنفس المبلغ — سجّلها % يوم %', it.ref, coalesce((select name from public.admins where id = it.created_by), '—'),
        to_char(it.created_at at time zone 'Africa/Cairo', 'DD/MM/YYYY') using hint = 'same_item'; end if;
    end if;
    insert into clinic_finance.month_end_items(party, day, ref,$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$returning * into it;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$,
     $q$returning * into it;
    m := date_trunc('month', it.day)::date;
    select coalesce(sum(z.amount), 0) into left_ from clinic_finance.month_end_settlements z where z.party = it.party and z.month = m and z.status in ('pending', 'approved');
    if left_ > 0 and left_ > (select coalesce(sum(l.amount), 0) from clinic_finance.month_end_lines(it.party, m, (m + interval '1 month' - interval '1 day')::date) l) then
      raise exception 'السطر ده داخل في مبلغ اتسدد أو مستني اعتماد (% جنيه في شهر %) — مينفعش يتلغي بعد السداد. لو السداد لسه مستني، ارفضه الأول', trim_scale(left_), to_char(m, 'YYYY-MM'); end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
