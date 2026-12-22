-- Live dry-run of 20261222130000_desk_offer_listed_codes — ONE transaction ending in ROLLBACK: nothing is kept.
-- Reads every active service of the live workspaces against every campaign, before and after the body, with no doctor and with each doctor
-- that an offer lists. Prints only service codes / names / departments and counts: no patient, no staff name.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table lc_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table lc_before on commit drop as
  select c.code campaign, c.discount_kind kind, s.id service_id, p.id provider_id, clinic_reception.desk_offer_service_out(c.code, s.id, p.id) out_
    from clinic_reception.desk_discount_campaigns c
    join clinic_reception.services s on s.active
    join clinic_reception.workspaces w on w.id = s.workspace_id and w.mode = 'live'
   cross join lateral (select null::uuid id union all select unnest(c.scope_providers)) p;
create temp table lc_grants on commit drop as select coalesce(proacl::text, '') acl, prosecdef, provolatile, proconfig::text cfg from pg_proc
  where oid = 'clinic_reception.desk_offer_service_out(text,uuid,uuid)'::regprocedure;
-- >>> body >>>
set local lock_timeout = '3s';
set local statement_timeout = '20s';

do $do$
declare fn constant regprocedure := to_regprocedure('clinic_reception.desk_offer_service_out(text,uuid,uuid)');
  d text; m text; a constant text := $a$  foreach pat in array c.excluded_specialty_patterns loop
$a$;
  ins constant text := $b$  if coalesce(s->>'code', '') = any(c.scope_service_codes) then return null; end if;  -- listed by code: the name patterns do not drop it
$b$;
begin
  if fn is null then raise exception 'العروض (20261220130000) لازم تتطبق الأول'; end if;
  if to_regclass('clinic_reception.offer_listed_codes_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> 'dcdc1f5e8397ed54b9360bea36262371' then raise exception 'desk_offer_service_out اتغيّرت عن النسخة المتوقعة (md5 %) — راجع الفرق قبل التطبيق', m; end if;
  d := pg_get_functiondef(fn);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في desk_offer_service_out مش موجودة مرة واحدة'; end if;
  create table clinic_reception.offer_listed_codes_saved(name text primary key, def text not null);
  alter table clinic_reception.offer_listed_codes_saved enable row level security;
  revoke all on clinic_reception.offer_listed_codes_saved from public, anon, authenticated;
  insert into clinic_reception.offer_listed_codes_saved values ('clinic_reception.desk_offer_service_out(text,uuid,uuid)', d);
  execute replace(d, a, ins || a);
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> '24f500d6c959dc8e8774906bf5a73cd8' then raise exception 'النسخة الجديدة مش زي المتوقع (md5 %)', m; end if;
end $do$;
-- <<< body <<<
create temp table lc_diff on commit drop as
  select b.campaign, b.service_id, b.provider_id, s.code, s.name, s.department, b.out_ before_, clinic_reception.desk_offer_service_out(b.campaign, b.service_id, b.provider_id) after_
    from lc_before b join clinic_reception.services s on s.id = b.service_id;
insert into lc_res(chk, ok, detail)
  select '01 new_year_2027_list: exactly the three listed services change, refused → in',
    coalesce(array_agg(distinct code order by code), '{}') = array['0000104', '0000110', '0000575'] and bool_and(before_ like 'excluded:\%%' and after_ is null),
    coalesce(string_agg(distinct code || ' ' || before_, ' · '), 'none')
    from lc_diff where campaign = 'new_year_2027_list' and before_ is distinct from after_;
insert into lc_res(chk, ok, detail)
  select '02 no other campaign changes any answer', count(*) filter (where before_ is distinct from after_) = 0,
    count(distinct campaign) || ' other campaigns, ' || count(*) || ' answers compared, changed ' || count(*) filter (where before_ is distinct from after_)
    from lc_diff where campaign <> 'new_year_2027_list';
insert into lc_res(chk, ok, detail)
  select '03 services in by department / doctor only are still filtered by the patterns',
    count(*) filter (where before_ like 'excluded:\%%' and after_ is distinct from before_) = 0 and count(*) filter (where after_ like 'excluded:\%%') > 0,
    count(*) filter (where after_ like 'excluded:\%%') || ' still refused by a pattern'
    from lc_diff d join clinic_reception.desk_discount_campaigns c on c.code = d.campaign where not (d.code = any(c.scope_service_codes));
insert into lc_res(chk, ok, detail)
  select '04 excluded codes and home services still refused', count(*) filter (where after_ is null) = 0, count(*) || ' answers'
    from lc_diff d join clinic_reception.desk_discount_campaigns c on c.code = d.campaign and c.discount_kind = 'offer' join clinic_reception.services s on s.id = d.service_id
   where d.code = any(c.excluded_service_codes) or coalesce((to_jsonb(s)->>'is_home')::boolean, false);
insert into lc_res(chk, ok, detail)
  select '05 the two extractions get 25 %, the lab test 50 %', count(*) = 3 and bool_and(pct = case when code = '0000575' then 50 else 25 end), string_agg(code || '=' || pct, ' · ' order by code)
    from (select distinct d.code, clinic_reception.desk_offer_percent(d.campaign, d.service_id) pct from lc_diff d
           where d.campaign = 'new_year_2027_list' and d.code in ('0000104', '0000110', '0000575')) q;
insert into lc_res(chk, ok, detail)
  select '06 grants, security definer, volatility and search_path unchanged',
    (g.acl, g.prosecdef, g.provolatile, g.cfg) is not distinct from (coalesce(p.proacl::text, ''), p.prosecdef, p.provolatile, p.proconfig::text), p.proacl::text
    from lc_grants g, pg_proc p where p.oid = 'clinic_reception.desk_offer_service_out(text,uuid,uuid)'::regprocedure;
-- for the accounts: how many of the two extractions were performed at Sono since the offer started, and without this offer (counts only)
insert into lc_res(chk, ok, detail)
  select '07 COUNT ONLY — extractions performed at Sono since 2026-12-19', true,
    'visits ' || count(distinct o.visit_id) || ' · lines ' || count(*) || ' · visits without this offer ' ||
    count(distinct o.visit_id) filter (where o.discount_campaign is distinct from 'new_year_2027_list') || ' (of them with another discount ' ||
    count(distinct o.visit_id) filter (where o.discount_campaign is distinct from 'new_year_2027_list' and o.discount > 0) || ')'
    from clinic_reception.orders o join clinic_reception.services s on s.id = o.service_id join clinic_reception.visits v on v.id = o.visit_id
    join clinic_reception.workspaces w on w.id = o.workspace_id and w.mode = 'live'
   where s.code in ('0000104', '0000110') and o.status = 'completed' and (v.opened_at at time zone 'Africa/Cairo')::date >= '2026-12-19'
     and clinic_reception.desk_campaign_branch_ok(o.workspace_id, (select branch_id from clinic_reception.desk_discount_campaigns where code = 'new_year_2027_list'));
insert into lc_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' checks' from lc_res;
select n, chk, ok, detail from lc_res order by n;
rollback;
