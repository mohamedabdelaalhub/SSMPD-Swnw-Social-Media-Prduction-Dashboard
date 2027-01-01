-- «حسابات آخر الشهر»: a percent (platform or centre) holds from a month on, and a settled month keeps its own.
-- Before: month_end_lines() read the one current percent, so changing it changed the months before it too, settled ones included.
-- Now every percent has a first month (clinic_finance.month_end_rates). «تعديل النسبة» sends the month; a month that is settled, waiting for a settlement or
-- audited cannot be changed. Without a month (an old open page): the current month, or the first month after the last settled one.
-- The percent of today is the starting point for all the months before, so no figure moves on the day this is applied. No entry is touched.
-- Rollback: supabase/rollbacks/20261231510000_month_end_rate_from_month.rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regclass('clinic_finance.month_end_rates') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create table clinic_finance.month_end_rates (
  party text not null references clinic_finance.month_end_parties(key),
  from_month date not null check (from_month = date_trunc('month', from_month::timestamp)::date),
  percent numeric(6,3) check (percent is null or percent between 0 and 100),
  set_by uuid references public.admins(id),
  set_at timestamptz not null default now(),
  primary key (party, from_month));
alter table clinic_finance.month_end_rates enable row level security;
revoke all on clinic_finance.month_end_rates from public, anon, authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
insert into clinic_finance.month_end_rates(party, from_month, percent, set_by)
  select key, date '2000-01-01', percent, updated_by from clinic_finance.month_end_parties where key not in ('lab', 'dental_lab');
-- the percent in force on a day
create function clinic_finance.month_end_rate(p_party text, p_day date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.percent from clinic_finance.month_end_rates r where r.party = p_party and r.from_month <= p_day order by r.from_month desc limit 1 $$;
-- the last month whose percent is fixed: a platform by its audits, the centre by its settlements (waiting ones too); none = null
create function clinic_finance.month_end_locked_to(p_party text) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_party in ('vezeeta', 'clinidu', 'akshef', 'kafaret')
    then (select max(a.to_month) from clinic_finance.platform_audits a where a.party = p_party and a.status in ('pending', 'approved'))
    else (select max(s.month) from clinic_finance.month_end_settlements s where s.party = p_party and s.status in ('pending', 'approved')) end $$;
-- the first month a new percent may start from when nobody says which
create function clinic_finance.month_end_rate_from(p_party text) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(date_trunc('month', now() at time zone 'Africa/Cairo')::date, (clinic_finance.month_end_locked_to(p_party) + interval '1 month')::date) $$;
revoke all on function clinic_finance.month_end_rate(text, date) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_locked_to(text) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_rate_from(text) from public, anon, authenticated;
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.month_end_lines(text,date,date)', $q$declare pct numeric;
begin
  select percent into pct from clinic_finance.month_end_parties where key = p_party;$q$,
     $q$-- the percent is the one of each line's own month (month_end_rate)
begin$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$    if pct is null then return; end if;
$q$,
     $q$    -- a month with no percent has no lines
$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$o.price * o.quantity * (1 - o.discount / 100))) * pct / 100, 2)$q$,
     $q$o.price * o.quantity * (1 - o.discount / 100))) * clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$and coalesce(a.discount_kind, '') <> 'vezeeta' $q$,
     $q$and clinic_finance.month_end_rate(p_party, (a.starts_at at time zone 'Africa/Cairo')::date) is not null
        and coalesce(a.discount_kind, '') <> 'vezeeta' $q$),
    ('clinic_finance.month_end_lines(text,date,date)', $q$round(i.amount * coalesce(pct, 0) / 100, 2)$q$,
     $q$round(i.amount * coalesce(clinic_finance.month_end_rate('tahera', i.day), 0) / 100, 2)$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$select q.key, q.name, q.direction, q.percent, q.sort,$q$,
     $q$select q.key, q.name, q.direction, clinic_finance.month_end_rate(q.key, m) percent, clinic_finance.month_end_rate_from(q.key) rate_from, q.sort,$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$'tahera_percent', (select percent from clinic_finance.month_end_parties where key = 'tahera')$q$,
     $q$'tahera_percent', clinic_finance.month_end_rate('tahera', (now() at time zone 'Africa/Cairo')::date)$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
$q$,
     $q$    begin m := date_trunc('month', coalesce(nullif(p->>'from_month', '')::date, clinic_finance.month_end_rate_from(pt.key)))::date; exception when others then raise exception 'الشهر غير صالح'; end;
    if m > (date_trunc('month', now() at time zone 'Africa/Cairo') + interval '12 months')::date then raise exception 'الشهر بعيد أوي'; end if;
    if m <= clinic_finance.month_end_locked_to(pt.key) then raise exception 'شهر % اتسدد أو اتراجع بنسبته — اختار شهر بعده', to_char(clinic_finance.month_end_locked_to(pt.key), 'YYYY-MM'); end if;
    delete from clinic_finance.month_end_rates where party = pt.key and from_month >= m;
    insert into clinic_finance.month_end_rates(party, from_month, percent, set_by) values (pt.key, m, amt, me);
    update clinic_finance.month_end_parties set percent = clinic_finance.month_end_rate(pt.key, (now() at time zone 'Africa/Cairo')::date), updated_by = me, updated_at = now() where key = pt.key;
$q$),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt));
    return jsonb_build_object('party', pt.key, 'percent', amt);$q$,
     $q$jsonb_build_object('party', pt.key, 'from', pt.percent, 'to', amt, 'from_month', m));
    return jsonb_build_object('party', pt.key, 'percent', amt, 'from_month', m);$q$),
    ('public.clinic_finance_month_end(text,jsonb)', $q$'name', pt.name, 'percent', pt.percent, 'from', f$q$,
     $q$'name', pt.name, 'percent', clinic_finance.month_end_rate(pt.key, t), 'from', f$q$),
    ('clinic_reception.platform_cut(uuid,numeric)', $q$* q.percent / 100, 2)$q$,
     $q$* clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) / 100, 2)$q$),
    ('clinic_reception.platform_cut(uuid,numeric)', $q$and q.percent is not null$q$,
     $q$and clinic_finance.month_end_rate(q.key, (a.starts_at at time zone 'Africa/Cairo')::date) is not null$q$)) t(f, was, now_) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'الدالة % مش زي المتوقع — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
