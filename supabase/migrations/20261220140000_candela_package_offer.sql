-- «وايت فرايداي — كانديلا» as a desk OFFER on package prices (owner 2026-12-20 «عرض كانديلا يبقى سعره الاساسي في قائمة الاسعار، وسعر
-- الوايت فرايداي يرجع خصم زي ما اتفقنا كاوبشن ينفع اختياره»; option 1 «سعر باقة» chosen; period «من النهارده 2026-12-20 لحد 2027-01-15»;
-- the 3 areas whose White Friday price is ABOVE today's list price are left out — «an offer never raises a price»).
--   * a new offer kind 'package_price' on clinic_reception.desk_discount_campaigns, its lines in clinic_reception.desk_offer_packages
--     {pricing package → offer price}. The package's list price is NOT touched: the template keeps it (1200 for «البطن»).
--   * at «تعاقد باكج» reception picks the offer as a single choice (default: none) → payload {offer: code} → the package is sold at the
--     offer price: contract_price, the entitlement allocations and the installments total all follow it (one anchored line in
--     clinic_reception.service_operation, before the packages insert, next to the «visit_terms» patch — same mechanism). Each sale is
--     recorded in clinic_reception.desk_offer_package_sales (+ the reception audit). Refused with orthodontic / variable-visit terms, on a
--     custom package, outside the period / branch, on a package the offer does not list, or when the offer price is not BELOW today's
--     template price.
--   * the «العروض» screen lists it (public.clinic_reception_offers_list rename-wrapper) and managers can stop it (offers_manage wrapper).
--   * public.clinic_reception_package_offers_for(workspace, template, patient) → the picker.
-- DATA: offer «candela_white_friday_2026» 2026-12-20 → 2027-01-15 (VISIT/SALE day, Cairo), Sono branch, the 12 Candela «3 جلسات» areas at
--   their White Friday price (old live price kept in 20261216210000 `areas`); every package is found exactly once with today's fixed price
--   checked — otherwise nothing is applied. Left out (WF above list): البطن والضهر 2150>2100, الرجلين بالكامل 2250>2100, الوجه والرقبة 620>600.
--   The White Friday service list 526fe0c7 is not touched.
-- Needs 20261220130000_desk_offers. Rollback: supabase/rollbacks/20261220140000_candela_package_offer.rollback.sql
-- Live dry-run (rolled back): tests/candela-package-offer-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$
declare d text;
begin
  if to_regclass('clinic_reception.offer_saved_defs') is null or to_regprocedure('public.clinic_reception_offers_list(uuid)') is null
     or to_regprocedure('public.clinic_reception_offers_manage(text,jsonb)') is null then
    raise exception 'العروض (20261220130000) لازم تتطبق الأول'; end if;
  if to_regclass('clinic_reception.package_offer_saved') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  if (length(d) - length(replace(d, '  insert into clinic_reception.packages(workspace_id,patient_id,template_id,name,contract_price,visits,expires_on,terms,created_by)', '')))
       / length('  insert into clinic_reception.packages(workspace_id,patient_id,template_id,name,contract_price,visits,expires_on,terms,created_by)') <> 1 then
    raise exception 'مكان بيع الباكج في service_operation اتغير'; end if;
  if position($a$p_payload ? 'offer'$a$ in d) > 0 then raise exception 'service_operation فيها عرض بالفعل'; end if;
end $$;

-- the exact bodies / grants this file replaces (the rollback restores them)
create table clinic_reception.package_offer_saved(name text primary key, def text not null, acl text);
alter table clinic_reception.package_offer_saved enable row level security;
revoke all on clinic_reception.package_offer_saved from public, anon, authenticated;
insert into clinic_reception.package_offer_saved values
  ('service_operation', pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure), null),
  ('offers_list', '', (select proacl::text from pg_proc where oid = 'public.clinic_reception_offers_list(uuid)'::regprocedure)),
  ('offers_manage', '', (select proacl::text from pg_proc where oid = 'public.clinic_reception_offers_manage(text,jsonb)'::regprocedure));

-- ------------------------------------------------------------------------------------------------ the offer kind + its lines
alter table clinic_reception.desk_discount_campaigns drop constraint desk_discount_campaigns_discount_kind_check;
alter table clinic_reception.desk_discount_campaigns add constraint desk_discount_campaigns_discount_kind_check
  check (discount_kind in ('new_year', 'offer', 'package_price'));
alter table clinic_reception.desk_discount_campaigns add constraint desk_package_offer_complete check (discount_kind <> 'package_price' or (
  offer_percent is null and segment = 'all' and length(btrim(label_ar)) between 3 and 80 and length(description) <= 500));

create table clinic_reception.desk_offer_packages (
  campaign_code text not null references clinic_reception.desk_discount_campaigns(code),
  pricing_package_id uuid not null references public.pricing_packages(id),
  offer_price numeric(14,2) not null check (offer_price > 0),
  list_price numeric(14,2) not null check (list_price > offer_price),   -- the list price checked when the offer was made («بدل»)
  primary key (campaign_code, pricing_package_id));
alter table clinic_reception.desk_offer_packages enable row level security;
revoke all on clinic_reception.desk_offer_packages from public, anon, authenticated;

create table clinic_reception.desk_offer_package_sales (
  package_id uuid primary key references clinic_reception.packages(id),
  campaign_code text not null references clinic_reception.desk_discount_campaigns(code),
  list_price numeric(14,2) not null,
  offer_price numeric(14,2) not null,
  created_at timestamptz not null default now());
alter table clinic_reception.desk_offer_package_sales enable row level security;
revoke all on clinic_reception.desk_offer_package_sales from public, anon, authenticated;

-- one package offer for a template: {ok, code, label, price, offer_price, reason}
create function clinic_reception.desk_package_offer_check(p_code text, p_template uuid, p_workspace uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; t clinic_reception.package_templates%rowtype; op numeric;
begin
  select * into c from clinic_reception.desk_discount_campaigns where code = p_code and discount_kind = 'package_price';
  if not found then return jsonb_build_object('ok', false, 'reason', 'no_offer'); end if;
  if c.ended_at is not null then return jsonb_build_object('ok', false, 'reason', 'ended', 'code', c.code); end if;
  if p_day is null or p_day < c.valid_from or p_day > c.valid_to then return jsonb_build_object('ok', false, 'reason', 'date', 'code', c.code); end if;
  if not clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id) then return jsonb_build_object('ok', false, 'reason', 'branch', 'code', c.code); end if;
  select * into t from clinic_reception.package_templates where id = p_template and workspace_id = p_workspace and active;
  if not found then return jsonb_build_object('ok', false, 'reason', 'package', 'code', c.code); end if;
  if to_jsonb(t)->>'custom_patient_id' is not null or coalesce((to_jsonb(t)->>'variable_visits')::boolean, false) then
    return jsonb_build_object('ok', false, 'reason', 'package', 'code', c.code); end if;
  select l.offer_price into op from clinic_reception.desk_offer_packages l
   where l.campaign_code = c.code and l.pricing_package_id = (to_jsonb(t)->>'pricing_package_id')::uuid;
  if op is null then return jsonb_build_object('ok', false, 'reason', 'package', 'code', c.code); end if;
  if op >= t.price then return jsonb_build_object('ok', false, 'reason', 'not_lower', 'code', c.code); end if;
  return jsonb_build_object('ok', true, 'code', c.code, 'label', c.label_ar, 'description', c.description, 'price', t.price, 'offer_price', op,
    'valid_from', c.valid_from, 'valid_to', c.valid_to);
end $$;
revoke all on function clinic_reception.desk_package_offer_check(text, uuid, uuid, date) from public, anon, authenticated;

-- the sale price with the offer (called from service_operation, before the packages insert); remembered for the after-insert record
create function clinic_reception.desk_package_offer_price(p_workspace uuid, p_template uuid, p_payload jsonb) returns numeric
language plpgsql security definer set search_path = pg_catalog, public as $$
declare chk jsonb;
begin
  if p_payload ? 'orthodontic_terms' or p_payload ? 'visit_terms' then
    raise exception 'عرض الباكج على سعره الثابت بس — من غير جدول تقويم ولا زيارات متغيرة'; end if;
  chk := clinic_reception.desk_package_offer_check(p_payload->>'offer', p_template, p_workspace, (now() at time zone 'Africa/Cairo')::date);
  if not coalesce((chk->>'ok')::boolean, false) then
    raise exception '%', case chk->>'reason'
      when 'no_offer' then 'العرض ده مش موجود' when 'ended' then 'العرض ده اتقفل' when 'date' then 'العرض ده مش شغال النهارده'
      when 'branch' then 'العرض ده مش للفرع ده' when 'package' then 'العرض ده مش على الباكج ده'
      when 'not_lower' then 'سعر الباكج النهارده مش أعلى من سعر العرض — بيعه بسعره' else 'العرض مش متاح' end; end if;
  perform set_config('clinic_reception.package_offer',
    jsonb_build_object('code', chk->>'code', 'template', p_template, 'list', (chk->>'price')::numeric, 'price', (chk->>'offer_price')::numeric)::text, true);
  return (chk->>'offer_price')::numeric;
end $$;
revoke all on function clinic_reception.desk_package_offer_price(uuid, uuid, jsonb) from public, anon, authenticated;

create function clinic_reception.desk_package_offer_after_sale() returns trigger
language plpgsql security definer set search_path = pg_catalog, public as $$
declare v text := current_setting('clinic_reception.package_offer', true); j jsonb;
begin
  if coalesce(v, '') = '' then return null; end if;
  j := v::jsonb;
  if j->>'template' is distinct from new.template_id::text then return null; end if;
  perform set_config('clinic_reception.package_offer', '', true);
  if new.contract_price <> (j->>'price')::numeric then raise exception 'سعر الباكج مش زي سعر العرض'; end if;
  insert into clinic_reception.desk_offer_package_sales(package_id, campaign_code, list_price, offer_price)
    values (new.id, j->>'code', (j->>'list')::numeric, (j->>'price')::numeric);
  perform clinic_reception.desk_offer_audit(new.workspace_id, new.created_by, new.id,
    jsonb_build_object('kind', 'package_price', 'code', j->>'code', 'list_price', j->'list', 'offer_price', j->'price'));
  return null;
end $$;
revoke all on function clinic_reception.desk_package_offer_after_sale() from public, anon, authenticated;
create trigger trg_desk_package_offer_after_sale after insert on clinic_reception.packages
  for each row execute function clinic_reception.desk_package_offer_after_sale();

-- service_operation: one anchored block right before the packages insert (after every earlier patch, so it sets the final price)
do $migration$
declare
  original text := pg_get_functiondef('clinic_reception.service_operation(uuid,text,jsonb,uuid)'::regprocedure);
  marker constant text := '  insert into clinic_reception.packages(workspace_id,patient_id,template_id,name,contract_price,visits,expires_on,terms,created_by)';
  revised text;
begin
  revised := replace(original, marker, $patch$
  -- desk package offer (20261220140000): the price the patient pays = the offer price
  if nullif(btrim(coalesce(p_payload->>'offer', '')), '') is not null then
   tp.price := clinic_reception.desk_package_offer_price(p_workspace, tp.id, p_payload);
  end if;
$patch$ || marker);
  if position($a$p_payload ? 'offer'$a$ in revised) > 0 or position('clinic_reception.desk_package_offer_price(p_workspace, tp.id, p_payload)' in revised) = 0 then
    raise exception 'Package offer patch did not apply'; end if;
  execute revised;
end $migration$;

-- ------------------------------------------------------------------------------------------------ screens
create function clinic_reception.desk_package_offer_json(c clinic_reception.desk_discount_campaigns, p_day date) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('code', c.code, 'kind', 'package_price', 'label', c.label_ar, 'description', c.description, 'percent', null,
    'valid_from', c.valid_from, 'valid_to', c.valid_to,
    'status', case when c.ended_at is not null or p_day > c.valid_to then 'ended' when p_day < c.valid_from then 'upcoming' else 'active' end,
    'ended_at', c.ended_at, 'departments', '[]'::jsonb, 'services', '[]'::jsonb, 'service_count', 0, 'providers', '[]'::jsonb,
    'excluded', '[]'::jsonb, 'excluded_count', 0, 'segment', 'all', 'segment_min_visits', null, 'segment_department', null,
    'may_replace_offer', false, 'source', c.source,
    'packages', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'list_price', l.list_price, 'offer_price', l.offer_price) order by p.name)
                            from clinic_reception.desk_offer_packages l join public.pricing_packages p on p.id = l.pricing_package_id
                           where l.campaign_code = c.code), '[]'::jsonb),
    'package_count', (select count(*) from clinic_reception.desk_offer_packages l where l.campaign_code = c.code),
    'created_by', (select a.name from public.admins a where a.id = c.created_by),
    'uses', (select count(*) from clinic_reception.desk_offer_package_sales s where s.campaign_code = c.code))
$$;
revoke all on function clinic_reception.desk_package_offer_json(clinic_reception.desk_discount_campaigns, date) from public, anon, authenticated;

-- the package offers a template can take today (the «تعاقد باكج» picker)
create function public.clinic_reception_package_offers_for(p_workspace uuid, p_template uuid, p_patient uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare d date := (now() at time zone 'Africa/Cairo')::date; t clinic_reception.package_templates%rowtype; r jsonb := '[]'::jsonb; c record; chk jsonb;
begin
  perform clinic_reception.access(p_workspace, 'view');
  select * into t from clinic_reception.package_templates where id = p_template and workspace_id = p_workspace;
  if not found then raise exception 'الباكج مش موجود'; end if;
  for c in select * from clinic_reception.desk_discount_campaigns x where x.discount_kind = 'package_price' and x.ended_at is null
              and d between x.valid_from and x.valid_to order by x.valid_from, x.code loop
    chk := clinic_reception.desk_package_offer_check(c.code, t.id, p_workspace, d);
    if coalesce((chk->>'ok')::boolean, false) then
      r := r || jsonb_build_object('code', c.code, 'label', c.label_ar, 'description', c.description, 'valid_from', c.valid_from, 'valid_to', c.valid_to,
        'price', (chk->>'price')::numeric, 'offer_price', (chk->>'offer_price')::numeric,
        'saving', (chk->>'price')::numeric - (chk->>'offer_price')::numeric);
    end if;
  end loop;
  return jsonb_build_object('day', d, 'price', t.price, 'offers', r);
end $$;
revoke all on function public.clinic_reception_package_offers_for(uuid, uuid, uuid) from public, anon;
grant execute on function public.clinic_reception_package_offers_for(uuid, uuid, uuid) to authenticated;

-- «العروض»: the % offers (as before) + the package offers
alter function public.clinic_reception_offers_list(uuid) set schema clinic_reception;
alter function clinic_reception.clinic_reception_offers_list(uuid) rename to offers_list_before_packages;
revoke all on function clinic_reception.offers_list_before_packages(uuid) from public, anon, authenticated;
create function public.clinic_reception_offers_list(p_workspace uuid default null) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_reception.offers_list_before_packages(p_workspace); d date := (r->>'today')::date;
begin
  return jsonb_set(r, '{offers}', coalesce((
    select jsonb_agg(x.o order by (x.o->>'status' = 'ended'), (x.o->>'valid_from') desc, x.o->>'code')
      from (select jsonb_array_elements(r->'offers') o
            union all
            select clinic_reception.desk_package_offer_json(c, d) from clinic_reception.desk_discount_campaigns c
             where c.discount_kind = 'package_price' and (p_workspace is null or clinic_reception.desk_campaign_branch_ok(p_workspace, c.branch_id))) x),
    '[]'::jsonb));
end $$;
revoke all on function public.clinic_reception_offers_list(uuid) from public, anon;
grant execute on function public.clinic_reception_offers_list(uuid) to authenticated;

-- «إيقاف العرض» works on a package offer too (adding one stays a migration step: the % form is unchanged)
alter function public.clinic_reception_offers_manage(text, jsonb) set schema clinic_reception;
alter function clinic_reception.clinic_reception_offers_manage(text, jsonb) rename to offers_manage_before_packages;
revoke all on function clinic_reception.offers_manage_before_packages(text, jsonb) from public, anon, authenticated;
create function public.clinic_reception_offers_manage(p_action text, p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_reception.desk_discount_campaigns%rowtype; d date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_action = 'end' and exists (select 1 from clinic_reception.desk_discount_campaigns x where x.code = p->>'code' and x.discount_kind = 'package_price') then
    if not clinic_reception.desk_offer_manager() then
      raise exception 'إضافة وإيقاف العروض للسوبر أدمن والمدير العام والمدير المالي بس' using errcode = '42501'; end if;
    select * into c from clinic_reception.desk_discount_campaigns x where x.code = p->>'code' for update;
    if c.ended_at is not null or c.valid_to < d then raise exception 'العرض ده منتهي بالفعل'; end if;
    update clinic_reception.desk_discount_campaigns x set ended_at = now(), ended_by = public.my_admin_id() where x.code = c.code;
    return clinic_reception.desk_package_offer_json((select x from clinic_reception.desk_discount_campaigns x where x.code = c.code), d);
  end if;
  return clinic_reception.offers_manage_before_packages(p_action, p);
end $$;
revoke all on function public.clinic_reception_offers_manage(text, jsonb) from public, anon;
grant execute on function public.clinic_reception_offers_manage(text, jsonb) to authenticated;

-- ------------------------------------------------------------------------------------------------ data: Candela White Friday
do $seed$
declare
  v_code constant text := 'candela_white_friday_2026';
  v_from constant date := '2026-12-20';     -- owner 2026-12-20: from today
  v_to constant date := '2027-01-15';       -- … to 2027-01-15 inclusive
  -- [area, White Friday price, today's list price checked live 2026-12-20]
  areas constant jsonb := '[["البطن",1180,1200],["البكيني",480,500],["البكيني ولاين البكيني وتحت الإبط",750,900],["الجسم كامل بالبطن والضهر",6350,6500],
                            ["الجسم كامل بدون البطن والضهر",4850,5000],["المؤخرة",1080,1100],["الموستاج",120,150],["الوجه",380,385],
                            ["اليدين بالكامل",1270,1300],["تحت الإبط",380,385],["نصف الرجلين",1270,1300],["نصف اليدين",980,1000]]';
  x jsonb; n int; pid uuid; br uuid;
begin
  select branch_id into br from clinic_reception.desk_discount_campaigns where code = 'new_year_2027';   -- the Sono branch (as every offer)
  if br is null then raise exception 'مفيش فرع للعروض'; end if;
  insert into clinic_reception.desk_discount_campaigns(code, discount_kind, label_ar, workspace, branch_id, valid_from, valid_to, max_percent, presets,
      department_names, excluded_specialty_patterns, may_replace_offer, description, source)
    values (v_code, 'package_price', 'وايت فرايداي — كانديلا 3 جلسات', 'sono', br, v_from, v_to, 100, '{}', '{}', '{}', false,
      'سعر الوايت فرايداي على باكجات ليزر كانديلا 3 جلسات (12 منطقة) — سعر الباكج الأساسي في قايمة الأسعار زي ما هو، والعرض اختيار وقت التعاقد.',
      'white_friday');
  for x in select * from jsonb_array_elements(areas) loop
    select count(*), min(p.id::text)::uuid into n, pid from public.pricing_packages p
     where p.active and p.name ~ 'كانديلا' and p.name ~ '3 جلسات'
       and btrim(regexp_replace(p.name, '^.*3 جلسات\s*[—-]\s*', '')) = x->>0 and p.booking_fixed_price = (x->>2)::numeric;
    if n <> 1 then raise exception 'باكج المنطقة «%» بسعر % لقيته % مرة', x->>0, x->>2, n; end if;
    insert into clinic_reception.desk_offer_packages(campaign_code, pricing_package_id, offer_price, list_price)
      values (v_code, pid, (x->>1)::numeric, (x->>2)::numeric);
  end loop;
  if (select count(*) from clinic_reception.desk_offer_packages where campaign_code = v_code) <> 12 then raise exception 'عدد مناطق العرض مش 12'; end if;
end $seed$;

-- system-supervisor write wall (#1605): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
