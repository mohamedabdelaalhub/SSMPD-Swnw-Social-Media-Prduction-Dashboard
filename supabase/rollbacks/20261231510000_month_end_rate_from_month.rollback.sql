-- Rollback of 20261231510000_month_end_rate_from_month: the percent of today goes back to being the one percent for every month. The month of each past change stays in clinic_finance.audit («month_end_rate»).
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.platform_cut(uuid,numeric)', $q$and clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) is not null$q$,
     $q$and q.percent is not null$q$),
    ('clinic_reception.platform_cut(uuid,numeric)', $q$* clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$,
     $q$* q.percent / 100, 2)$q$),
    ('public.clinic_finance_month_end(text,jsonb)', $q$'name', pt.name, 'percent', clinic_finance.month_end_rate(pt.key, t), 'from', f$q$,
     $q$'name', pt.name, 'percent', pt.percent, 'from', f$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt, 'from_month', m));
    return jsonb_build_object('party', pt.key, 'percent', amt, 'from_month', m);$q$,
     $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt));
    return jsonb_build_object('party', pt.key, 'percent', amt);$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    begin m := date_trunc('month', coalesce(nullif(p->>'from_month', '')::date, clinic_finance.month_end_rate_from(pt.key)))::date; exception when others then raise exception 'الشهر غير صالح'; end;
    if m > (date_trunc('month', now() at time zone 'Africa/Cairo') + interval '12 months')::date then raise exception 'الشهر بعيد أوي'; end if;
    if m <= clinic_finance.month_end_locked_to(pt.key) then raise exception 'شهر % اتسدد أو اتراجع بنسبته — اختار شهر بعده', to_char(clinic_finance.month_end_locked_to(pt.key), 'YYYY-MM'); end if;
    delete from clinic_finance.month_end_rates where party = pt.key and from_month >= m;
    insert into clinic_finance.month_end_rates(party, from_month, percent, set_by) values (pt.key, m, amt, me);
    update clinic_finance.month_end_parties set percent = clinic_finance.month_end_rate(pt.key, (now() at time zone 'Africa/Cairo')::date), updated_by = me, updated_at = now() where key = pt.key;
$q$,
     $q$    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$'tahera_percent', clinic_finance.month_end_rate('tahera', (now() at time zone 'Africa/Cairo')::date)$q$,
     $q$'tahera_percent', (select percent from clinic_finance.month_end_parties where key = 'tahera')$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$select q.key, q.name, q.direction, clinic_finance.month_end_rate(q.key, m) percent, clinic_finance.month_end_rate_from(q.key) rate_from, q.sort,$q$,
     $q$select q.key, q.name, q.direction, q.percent, q.sort,$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$round(i.amount * coalesce(clinic_finance.month_end_rate('tahera', i.day), 0) / 100, 2)$q$,
     $q$round(i.amount * coalesce(pct, 0) / 100, 2)$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$and clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) is not null
        and coalesce(a.discount_kind, '') <> 'vezeeta' $q$,
     $q$and coalesce(a.discount_kind, '') <> 'vezeeta' $q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$o.price * o.quantity * (1 - o.discount / 100))) * clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$,
     $q$o.price * o.quantity * (1 - o.discount / 100))) * pct / 100, 2)$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$    -- a month with no percent has no lines
$q$,
     $q$    if pct is null then return; end if;
$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$-- the percent is the one of each line's own month (month_end_rate)
begin$q$,
     $q$declare pct numeric;
begin
  select percent into pct from clinic_finance.month_end_parties where key = p_party;$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الملف مش مطبق أو الدالة % اتغيّرت بعده', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.month_end_rate_from(text), clinic_finance.month_end_locked_to(text), clinic_finance.month_end_rate(text, date);
drop table clinic_finance.month_end_rates;
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
