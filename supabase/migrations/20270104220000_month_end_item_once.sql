-- «حسابات آخر الشهر»: two refusals, both OFF until the financial manager answers. With both off the month-end accounts work exactly as today.
-- 1. clinic_finance.month_end_item_once_on(): the same party, the same number and the same amount is refused with who recorded it and when. The number is a visit or case number, so a second
--    real piece of the same price is still possible: the window then asks «دي حالة تانية فعلًا؟» and sends again = true. Today one lab paper can be recorded, and paid, more than once.
-- 2. clinic_finance.month_end_paid_line_kept_on(): a cancel is refused when the month would be left with more paid (or waiting) than due. Today the month is left on a minus that nobody is told about.
-- Lines already recorded are not touched.
-- Rollback: supabase/rollbacks/20270104220000_month_end_item_once.rollback.sql — live test: tests/check-fix-month-end-item-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
-- false = as today: the same number with the same amount may be recorded again
create function clinic_finance.month_end_item_once_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.month_end_item_once_on() from public, anon, authenticated;
-- false = as today: a line of a month that was paid may be cancelled
create function clinic_finance.month_end_paid_line_kept_on() returns boolean language sql stable set search_path = pg_catalog as $$ select false $$;
revoke all on function clinic_finance.month_end_paid_line_kept_on() from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['9ecad73349687ee168145e3f0f702933', 'c2ff2ec1766d4118a866c304a089141d'], array['3690e1d1a2c4a33d9cf2fb14972d924e', '064b4db91a2224bf12ef49a97d1b45ff'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
  for x in select * from (values
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    insert into clinic_finance.month_end_items(party, day, ref,$q$,
     $q$    if clinic_finance.month_end_item_once_on() and not coalesce((p->>'again')::boolean, false) then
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
    if clinic_finance.month_end_paid_line_kept_on() and left_ > 0 and left_ > (select coalesce(sum(l.amount), 0) from clinic_finance.month_end_lines(it.party, m, (m + interval '1 month' - interval '1 day')::date) l) then
      raise exception 'السطر ده داخل في مبلغ اتسدد أو مستني اعتماد (% جنيه في شهر %) — مينفعش يتلغي بعد السداد. لو السداد لسه مستني، ارفضه الأول', trim_scale(left_), to_char(m, 'YYYY-MM'); end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_end_item_void'$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
