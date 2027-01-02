-- Exact way back of 20270104213000_month_end_settled_percent.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_reception.platform_cut(uuid,numeric)', array['8e11c901b74af3a147c745567805bdd7'], array['9f35014f2a3c1754056c542c1ce68af8']),
    ('public.clinic_finance_month_end(text,jsonb)', array['ac6b57fa30438851157c67bb25e76c52'], array['6b61aa98697461378715a7900974ff43']),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['c2ff2ec1766d4118a866c304a089141d', '064b4db91a2224bf12ef49a97d1b45ff'], array['9ecad73349687ee168145e3f0f702933', '3690e1d1a2c4a33d9cf2fb14972d924e']),
    ('clinic_finance.month_end_lines(text,date,date)', array['dff1340c5f9a69a3f387a6e746d13ad8'], array['334eb1f4b5fd7f65e797cdc5be74abff'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'الملف مش مطبق'; end if;
    if d <> all(x.was) then raise exception 'الدالة % اتغيّرت بعد هذا الملف (%) — لم يُرجَع أي شيء', x.f, d; end if;
  end loop;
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
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    m := coalesce(clinic_finance.month_end_rate_from(pt.key), date '2000-01-01');
    insert into clinic_finance.month_end_rates(party, from_month, percent, set_by) values (pt.key, m, amt, me);
    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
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
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
drop function clinic_finance.month_end_rate_from(text);
drop function clinic_finance.month_end_locked_to(text);
drop function clinic_finance.month_end_rate(text, date);
-- clinic_finance.month_end_rates stays, closed to everybody: it is the record of who set which percent and when
-- <<< rollback <<<
notify pgrst, 'reload schema';
commit;
