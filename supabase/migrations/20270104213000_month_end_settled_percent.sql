-- «حسابات آخر الشهر»: a month that was settled keeps the percent it was settled at.
-- Before: month_end_lines() read the one current percent, so a changed percent (platform or centre) also changed the months that were already settled or audited.
-- Now a new percent applies as today to every month that is not settled yet, the past ones included, and never to a settled one, one waiting for a settlement, or an audited one.
-- clinic_finance.month_end_rates is a log: every change is a new row and nothing in it is ever deleted or rewritten; the last row that covers a month is its percent.
-- The percent of today is the starting point for all the months, so no figure moves on the day this is applied. No entry is touched.
-- Left out, waiting for the financial manager's word: choosing the first month of a new percent on the screen.
-- Rollback: supabase/rollbacks/20270104213000_month_end_settled_percent.rollback.sql — live test: tests/check-fix-month-end-rate-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
create table if not exists clinic_finance.month_end_rates (   -- kept by the way back: the history of the percents is never lost
  id bigint generated always as identity primary key,
  party text not null references clinic_finance.month_end_parties(key),
  from_month date not null check (from_month = date_trunc('month', from_month::timestamp)::date),
  percent numeric(6,3) check (percent is null or percent between 0 and 100),
  set_by uuid references public.admins(id),
  set_at timestamptz not null default now());
create index if not exists month_end_rates_party on clinic_finance.month_end_rates(party, id desc);
alter table clinic_finance.month_end_rates enable row level security;
revoke all on clinic_finance.month_end_rates from public, anon, authenticated;
-- the percent of the month of a day: the last one that covers it
create function clinic_finance.month_end_rate(p_party text, p_day date) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select r.percent from clinic_finance.month_end_rates r where r.party = p_party and r.from_month <= p_day order by r.id desc limit 1 $$;
-- the last month whose percent is fixed: a platform by its audits, the centre by its settlements (waiting ones too); none = null
create function clinic_finance.month_end_locked_to(p_party text) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_party in ('vezeeta', 'clinidu', 'akshef', 'kafaret')
    then (select max(a.to_month) from clinic_finance.platform_audits a where a.party = p_party and a.status in ('pending', 'approved'))
    else (select max(s.month) from clinic_finance.month_end_settlements s where s.party = p_party and s.status in ('pending', 'approved')) end $$;
-- the first month a new percent applies to: the one after the last settled month; nothing settled = null = every month
create function clinic_finance.month_end_rate_from(p_party text) returns date
language sql stable security definer set search_path = pg_catalog, public as $$
  select (clinic_finance.month_end_locked_to(p_party) + interval '1 month')::date $$;
revoke all on function clinic_finance.month_end_rate(text, date) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_locked_to(text) from public, anon, authenticated;
revoke all on function clinic_finance.month_end_rate_from(text) from public, anon, authenticated;
-- the starting point: today's percent for every month; applied again after a way back, a percent changed in between covers the months that are not settled
insert into clinic_finance.month_end_rates(party, from_month, percent, set_by)
  select p.key, case when h.party is null then date '2000-01-01' else coalesce(clinic_finance.month_end_rate_from(p.key), date '2000-01-01') end, p.percent, p.updated_by
    from clinic_finance.month_end_parties p left join lateral (select r.party, r.percent from clinic_finance.month_end_rates r where r.party = p.key order by r.id desc limit 1) h on true
   where p.key not in ('lab', 'dental_lab') and (h.party is null or h.percent is distinct from p.percent);
do $p$ declare x record; d text; begin
  for x in select * from (values
    ('clinic_finance.month_end_lines(text,date,date)', array['334eb1f4b5fd7f65e797cdc5be74abff'], array['dff1340c5f9a69a3f387a6e746d13ad8']),
    ('clinic_finance.clinic_finance_month_end_before_audit(text,jsonb)', array['9ecad73349687ee168145e3f0f702933', '3690e1d1a2c4a33d9cf2fb14972d924e'], array['c2ff2ec1766d4118a866c304a089141d', '064b4db91a2224bf12ef49a97d1b45ff']),
    ('public.clinic_finance_month_end(text,jsonb)', array['6b61aa98697461378715a7900974ff43'], array['ac6b57fa30438851157c67bb25e76c52']),
    ('clinic_reception.platform_cut(uuid,numeric)', array['9f35014f2a3c1754056c542c1ce68af8'], array['8e11c901b74af3a147c745567805bdd7'])) t(f, was, now_) loop
    if to_regprocedure(x.f) is null then raise exception 'الدالة % غير موجودة — لم يُطبَّق أي شيء', x.f; end if;
    d := md5(pg_get_functiondef(x.f::regprocedure));
    if d = any(x.now_) then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
    if d <> all(x.was) then raise exception 'نص الدالة % على السيرفر مختلف عن المتوقع (%) — لم يُطبَّق أي شيء', x.f, d; end if;
  end loop;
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
     $q$    m := coalesce(clinic_finance.month_end_rate_from(pt.key), date '2000-01-01');
    insert into clinic_finance.month_end_rates(party, from_month, percent, set_by) values (pt.key, m, amt, me);
    update clinic_finance.month_end_parties set percent = amt, updated_by = me, updated_at = now() where key = pt.key;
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
    if (length(d) - length(replace(d, x.was, ''))) / length(x.was) <> 1 then raise exception 'سطر التعديل في الدالة % غير موجود مرة واحدة — لم يُطبَّق أي شيء', x.f; end if;
    execute replace(d, x.was, x.now_);
  end loop;
end $p$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
