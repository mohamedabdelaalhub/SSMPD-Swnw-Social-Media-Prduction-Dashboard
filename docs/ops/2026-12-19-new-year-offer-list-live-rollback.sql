-- DRY-RUN (rolled back, writes nothing) of docs/ops/2026-12-19-new-year-offer-list.sql — same body as that file up to its COMMIT,
-- then the dry-run-only block below and ROLLBACK. Generated: keep both files in step.
-- OPS (data op — run only on the owner's word in the main chat) — «عرض خصومات رأس السنة» as a DRAFT offer price list, 2026-12-19.
-- No patient data. Creates ONE list and its items; nothing is approved here (maker ≠ checker): the normal price-list reviewer
-- approves it later IN THE SCREEN («قوائم الأسعار» → العرض → «إرسال للاعتماد» → «مراجعة واعتماد»).
--
-- WHAT
--   name «عرض خصومات رأس السنة», list_kind 'offer', mode 'fixed', fallback 'base', no contract (= Sono / دار النقاهة center scope),
--   valid_from 2026-12-19, valid_to 2027-01-15, status 'draft', issue/application year 2026.
--   Items = every service priced in the ACTIVE center list (list_kind 'center', no contract, status 'active', covering 2026-12-19 —
--   live: «قائمة أسعار سونو / دار النقاهة» v4, id eac3d9d1…, 1360 items) whose DEPARTMENT (public.pricing_services.category, the
--   catalogue department the contract-group mapping 20261129020000 also uses) is in:
--     25 % off (price × 0.75): normalized category contains «اسنان» (or 'dental') — الأسنان and any dental department spelled with
--                              it (e.g. «تقويم الأسنان»); P2 prints every matched spelling (owner confirmed 2026-12-19: 25% الاسنان).
--     50 % off (price × 0.50): الأطفال، الأشعة، التحاليل، باقي التحاليل، التغذية والتخسيس، العلاج الطبيعي، المخ والأعصاب،
--                              النسا/النساء والتوليد، خدمات الكشف، العظام، المسالك، انف واذن وسمعيات، النفسية والتخاطب.
--     OUT (owner decision):    الطوارئ، الجراحة، الكيماوي، التمريض المنزلي، التقارير الطبية، الجلدية والتجميل، جلديه وتجميل،
--                              نحت وتنسيق القوام (derm / cosmetic go through their own screen feature).
--     any other department:    not in the offer — printed as «وغيرها» so the owner sees them.
--   SPECIALTY RULE (owner + Dr. Dina 2026-12-19): inside «خدمات الكشف» and inside EVERY IN department, a service that belongs to
--     emergency / surgery / chemo / home nursing / medical reports is OUT; everything else stays IN. The catalogue has NO specialty or
--     doctor column on public.pricing_services (columns: category, booking_department, booking_code, name, …; the doctor link lives in
--     clinic_finance.doctor_contracts per reception service code and carries no specialty), so the rule keys on, in this order:
--       (a) LINK  = the service's own booking department (public.pricing_services.booking_department, the reception department it is
--                   booked under), normalized, is one of الطوارئ / الجراحه / الكيماوي / التمريض المنزلي / التقارير الطبيه or contains
--                   one of the words below;
--       (b) NAME  = the normalized service name contains one of: طوارئ · طواري · جراح · كيماوي · تمريض · منزلي · تقرير طبي · تقارير طبيه.
--     Either one → OUT ('skip_specialty_out', reason printed). P8 prints the whole «خدمات الكشف» list with IN/OUT + reason; P9 prints
--     every other service the rule took out, and flags the NAME hits that the LINK missed (name_only) so nothing is silently guessed.
--   SECOND SOURCE (owner + Dr. Dina 2026-12-19 «50% على الكشوفات كمان»): active services of the IN departments that have NO v4 line
--     (live: all of «خدمات الكشف», «الأطفال», «التغذية والتخسيس» and a few others) are priced today by the pricing model, not by v4:
--     clinic_reception.sync_catalog (20261028215551) stores price = clinic_prices.resolve(service, (base_price + supplies) ×
--     (1 + profit_margin_percent/100), today) on the ACTIVE row of clinic_reception.services (pricing_service_id) in the Sono live
--     workspace (mode 'live', not training, branch = the main branch 00000000-…0002 or none; exactly one such workspace, else STOP).
--     Their «today price» = that reception row's price, accepted ONLY when: exactly one active row; its pricing_evidence is not an
--     offer (source <> 'offer') and carries no contract; AND it equals the model price recomputed here (base_price + Σ quantity ×
--     package_price / units_per_package over ACTIVE supplies, × (1 + margin/100), rounded 2). Otherwise SKIPPED with the reason
--     (no_reception_row / many_reception_rows / offer_or_contract_evidence / price_mismatch) — no guessing. Same normalization, same
--     specialty rule, same 25 / 50 split and the same rounding / ≥ 5 / cheaper rules. Column fixed_price in ny_rows = today's price
--     (the v4 item price, or the reception price for source 'model'). P10 lists every model line with its decision.
--   Owner 2026-12-19 «والخلع الجراحي يدخل في العرض»: the NAME rule does not apply to dental_25, so the two «خلع جراحي» lines are IN (25%).
--   Department strings are compared after folding أ/إ/آ/ٱ→ا، ة→ه، ى→ي, removing tashkeel + tatweel, trimming and collapsing spaces.
--   Packages are not touched (an offer list holds services only).
--   Price rule: offer = round(v4_price × factor / 5) × 5  (Postgres round(numeric): half away from zero → nearest 5 EGP).
--   SKIPPED (listed, not inserted): rounds to 0 (would be < 5) · not cheaper than v4 after rounding · the v4 line is not a plain
--   fixed price (no fixed_price, or an item / list discount) · service inactive · the service is already on ANOTHER ACTIVE offer whose
--   dates overlap 2026-12-19..2027-01-15 (e.g. «عرض نبضات كانديلا 2026-12») — offer_list_guard would refuse the approval.
--
-- HOW (same RPC the screen uses): public.price_lists_command('save', {list_kind:'offer', items:[…]}) — exactly what «إنشاء قائمة» →
--   «عرض لفترة محدودة» sends (contract-price-workspace.js). The chain is the live one: public.price_lists_command (20261123080000) →
--   clinic_prices.price_lists_command_before_approver (20261028233420) → list_command_previous → command_v1: insert list + items,
--   issue/application year, list_kind, clinic_prices.audit 'save' row with the whole payload. It runs as the OWNER's own super_admin
--   account «محمد عبدالعال» (request.jwt.claims sub = his login; exactly one active super_admin with that name, otherwise STOP),
--   so created_by / audit.actor_id = the owner and the list is editable by him and by any super admin from the screen.
-- GUARDS: exactly one active no-contract center list on 2026-12-19, and it is v4 «قائمة أسعار سونو / دار النقاهة» id eac3d9d1…;
--   no non-deleted list already called «عرض خصومات رأس السنة» (a second run stops); at least one item; post-checks below.
-- Dry-run: docs/ops/2026-12-19-new-year-offer-list-live-rollback.sql (same body, then a simulated approval, CHECK, ROLLBACK).
-- UNDO: at the bottom (the screen's «حذف القائمة» = soft delete, deleted_at; items and audit are kept).

begin;
set local lock_timeout = '5s';
set local statement_timeout = '120s';

-- ===================== 0. ACTOR = the owner's own super_admin account =====================
do $$
declare n int; a uuid; u uuid;
begin
  select count(*) into n from public.admins
   where active and role = 'super_admin' and regexp_replace(coalesce(name, ''), '\s+', '', 'g') = 'محمدعبدالعال';
  if n <> 1 then raise exception 'owner super_admin «محمد عبدالعال»: expected exactly 1 active account, found %', n; end if;
  select id, user_id into a, u from public.admins
   where active and role = 'super_admin' and regexp_replace(coalesce(name, ''), '\s+', '', 'g') = 'محمدعبدالعال';
  if u is null then raise exception 'owner account % has no login (user_id)', a; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  if public.my_admin_id() is distinct from a or not public.is_super() or not clinic_prices.manage() then
    raise exception 'acting as the owner failed (my_admin_id %, expected %)', public.my_admin_id(), a; end if;
end $$;

create or replace function pg_temp.ny_norm(t text) returns text language sql immutable as $f$
  select btrim(regexp_replace(translate(regexp_replace(coalesce(t, ''), '[\u064B-\u0652\u0670\u0640]', '', 'g'), 'أإآٱةى', 'ااااهي'), '\s+', ' ', 'g'))
$f$;

-- ===================== 1. SOURCE = the active center list (v4) =====================
create temp table ny_src on commit drop as
  select l.* from clinic_prices.lists l
   where l.list_kind = 'center' and l.contract_id is null and l.status = 'active' and l.deleted_at is null
     and date '2026-12-19' between l.valid_from and l.valid_to;
create temp table ny_v4_before on commit drop as
  select src.id, md5(to_jsonb(l)::text) as row_md5,
         (select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.service_id), '')) from clinic_prices.items i where i.list_id = src.id) as items_md5
    from ny_src src join clinic_prices.lists l on l.id = src.id;
do $$
declare s record;
begin
  if (select count(*) from ny_src) <> 1 then raise exception 'expected exactly 1 active center list on 2026-12-19, found %', (select count(*) from ny_src); end if;
  select * into s from ny_src;
  if s.name <> 'قائمة أسعار سونو / دار النقاهة' or s.version <> 4 or s.id::text not like 'eac3d9d1%' then
    raise exception 'active center list is % v% (%), expected «قائمة أسعار سونو / دار النقاهة» v4 eac3d9d1…', s.name, s.version, s.id; end if;
  if exists (select 1 from clinic_prices.lists where name = 'عرض خصومات رأس السنة' and deleted_at is null) then
    raise exception 'a list «عرض خصومات رأس السنة» already exists (not deleted) — this file already ran; nothing done'; end if;
end $$;

-- the Sono live reception workspace (source of today's price for services that have no v4 line)
create temp table ny_ws on commit drop as
  select w.id, w.name, (to_jsonb(w)->>'branch_id') as branch_id from clinic_reception.workspaces w
   where w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false)
     and coalesce(to_jsonb(w)->>'branch_id', '00000000-0000-4000-8000-000000000002') = '00000000-0000-4000-8000-000000000002';
do $$ begin
  if (select count(*) from ny_ws) <> 1 then
    raise exception 'expected exactly 1 Sono live reception workspace (main branch), found %; live workspaces: %', (select count(*) from ny_ws),
      (select string_agg(w.name || ' [' || left(w.id::text, 8) || ', branch ' || coalesce(to_jsonb(w)->>'branch_id', 'none') || ']', ' · ')
         from clinic_reception.workspaces w where w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false)); end if;
end $$;

-- ===================== 2. CANDIDATES (every v4 line + every non-v4 active service; group and decision) =====================
create temp table ny_rows on commit drop as
with base as (
  select 'v4'::text as source, i.service_id, i.fixed_price, i.discount_percent, i.discount_amount,
         src.discount_percent as list_pct, src.discount_amount as list_amt,
         null::numeric as model_price, null::bigint as reception_rows, null::jsonb as evidence
    from ny_src src join clinic_prices.items i on i.list_id = src.id
  union all
  select 'model', s.id, r.price, 0, 0, 0, 0,
         case when exists (select 1 from jsonb_array_elements(coalesce(s.supplies_used, '[]')) l
                            where not exists (select 1 from public.pricing_supplies ss where ss.id = (l->>'supply_id')::uuid and ss.active and ss.units_per_package > 0))
              then null
              else round((s.base_price + coalesce((select sum(round((l->>'quantity')::numeric, 3) * ss.package_price / ss.units_per_package)
                                                     from jsonb_array_elements(coalesce(s.supplies_used, '[]')) l
                                                     join public.pricing_supplies ss on ss.id = (l->>'supply_id')::uuid), 0))
                         * (1 + s.profit_margin_percent / 100), 2) end,
         r.n, r.evidence
    from public.pricing_services s
    left join lateral (select count(*) as n, max(rs.price) as price, (array_agg(rs.pricing_evidence))[1] as evidence
                         from clinic_reception.services rs join ny_ws w on w.id = rs.workspace_id
                        where rs.pricing_service_id = s.id and rs.active) r on true
   where s.active and not exists (select 1 from ny_src src join clinic_prices.items i on i.list_id = src.id where i.service_id = s.id)),
it as (
  select b.*, s.name as service, s.booking_code, s.category, pg_temp.ny_norm(s.category) as nd, s.active,
         s.booking_department, pg_temp.ny_norm(s.booking_department) as bd, pg_temp.ny_norm(s.name) as nn
    from base b join public.pricing_services s on s.id = b.service_id),
g as (
  select it.*,
         case when nd ~* '(اسنان|dental)' then 'dental_25'
              when nd = any (array['الاطفال','الاشعه','التحاليل','باقي التحاليل','التغذيه والتخسيس','العلاج الطبيعي','المخ والاعصاب',
                                   'النسا والتوليد','النساء والتوليد','خدمات الكشف','العظام','المسالك','انف واذن وسمعيات','النفسيه والتخاطب']) then 'half_50'
              when nd = any (array['الطوارئ','الجراحه','الكيماوي','التمريض المنزلي','التقارير الطبيه','الجلديه والتجميل','جلديه وتجميل',
                                   'نحت وتنسيق القوام']) then 'out_by_decision'
              else 'other' end as grp
    from it),
spec as (  -- SPECIALTY RULE — auditable: (a) LINK = booking_department, (b) NAME = name words (not for dental_25 — owner 2026-12-19). Edit ONLY these two lists.
  select g.*,
         case when g.bd = any (array['الطوارئ','الجراحه','الكيماوي','التمريض المنزلي','التقارير الطبيه'])
                or g.bd ~ '(طوارئ|طواري|جراح|كيماوي|تمريض|منزلي|تقرير طبي|تقارير طبيه)'
              then 'link: booking_department «' || g.booking_department || '»' end as spec_link,
         case when g.grp <> 'dental_25'  -- owner 2026-12-19 «والخلع الجراحي يدخل في العرض»: NAME rule never applies to الاسنان
               and g.nn ~ '(طوارئ|طواري|جراح|كيماوي|تمريض|منزلي|تقرير طبي|تقارير طبيه)'
              then 'name: «' || substring(g.nn from '(طوارئ|طواري|جراح|كيماوي|تمريض|منزلي|تقرير طبي|تقارير طبيه)') || '»' end as spec_name
    from g),
o as (  -- another ACTIVE offer that prices the service on overlapping dates
  select oi.service_id, string_agg(ol.name || ' (' || ol.valid_from || '..' || ol.valid_to || ')', ' · ' order by ol.valid_from) as other_offer
    from clinic_prices.lists ol join clinic_prices.items oi on oi.list_id = ol.id
   where ol.list_kind = 'offer' and ol.status = 'active' and ol.deleted_at is null
     and daterange(ol.valid_from, ol.valid_to, '[]') && daterange(date '2026-12-19', date '2027-01-15', '[]')
   group by oi.service_id)
select g.*, o.other_offer,
       case g.grp when 'dental_25' then 0.75 when 'half_50' then 0.50 end as factor,
       case when g.grp in ('dental_25','half_50') and g.fixed_price is not null
            then round(g.fixed_price * (case g.grp when 'dental_25' then 0.75 else 0.50 end) / 5) * 5 end as offer_price
  from spec g left join o on o.service_id = g.service_id
 where g.source = 'v4' or g.grp in ('dental_25','half_50');
alter table ny_rows add column decision text;
update ny_rows set decision = case
  when grp not in ('dental_25','half_50') then 'not_in_offer'
  when booking_code in ('0001369','0001370') then 'skip_owner_excluded'  -- owner 2026-12-19 «شيل رسوم التسجيل والتطعيم»: رسوم تسجيل المريض، رسوم التطعيم
  when spec_link is not null or spec_name is not null then 'skip_specialty_out'
  when active is not true then 'skip_inactive'
  when source = 'model' and reception_rows = 0 then 'skip_no_reception_row'
  when source = 'model' and reception_rows > 1 then 'skip_many_reception_rows'
  when source = 'model' and (coalesce(evidence->>'source', '') = 'offer' or nullif(evidence->>'contract_id', '') is not null) then 'skip_offer_or_contract_evidence'
  when source = 'model' and (model_price is null or fixed_price is distinct from model_price) then 'skip_price_mismatch'
  when fixed_price is null or discount_percent <> 0 or discount_amount <> 0 or list_pct <> 0 or list_amt <> 0 then 'skip_not_plain_fixed'
  when other_offer is not null then 'skip_other_active_offer'
  when offer_price <= 0 then 'skip_rounds_to_zero'
  when offer_price >= fixed_price then 'skip_no_discount_after_rounding'
  else 'include' end;

-- ===================== 3. PREVIEW =====================
-- P0 live reception workspaces (the Sono one is the source of today's price for non-v4 services)
select 'P0 live workspaces' as part, left(w.id::text, 8) as id8, w.name, to_jsonb(w)->>'branch_id' as branch_id,
       exists (select 1 from ny_ws x where x.id = w.id) as used_as_sono
  from clinic_reception.workspaces w where w.mode = 'live' and not coalesce((to_jsonb(w)->>'training')::boolean, false) order by w.name;
-- P1 source list
select 'P1 source' as part, left(id::text, 8) as id8, name, version, mode, fallback, valid_from, valid_to,
       (select count(*) from clinic_prices.items where list_id = ny_src.id) as items
  from ny_src;
-- P2 department → group → counts and sums (included rows only in the sums)
select 'P2 by department' as part, coalesce(category, '(none)') as department, grp, count(*) filter (where source = 'v4') as v4_services,
       count(*) filter (where source = 'model') as model_services,
       count(*) filter (where decision = 'include') as included,
       sum(fixed_price) filter (where decision = 'include') as sum_before,
       sum(offer_price) filter (where decision = 'include') as sum_after,
       string_agg(distinct decision, ', ') filter (where decision not in ('include','not_in_offer')) as skipped_reasons
  from ny_rows group by category, grp
 order by case grp when 'dental_25' then 1 when 'half_50' then 2 when 'out_by_decision' then 3 else 4 end, department;
-- P3 «وغيرها»: departments on v4 that are in NO group (not in the offer, not in the owner's OUT list)
select 'P3 other departments (not in offer)' as part, coalesce(category, '(none)') as department, count(*) as v4_services, min(service) as example
  from ny_rows where grp = 'other' and source = 'v4' group by category order by count(*) desc;
-- P4 services left out because another ACTIVE offer covers overlapping dates
select 'P4 on another active offer' as part, coalesce(category, '(none)') as department, service, booking_code, fixed_price, offer_price, other_offer
  from ny_rows where decision = 'skip_other_active_offer' order by category, service;
-- P5 other skipped lines of the two groups
select 'P5 skipped' as part, source, decision, coalesce(category, '(none)') as department, service, booking_code, fixed_price, offer_price
  from ny_rows where decision like 'skip%' and decision not in ('skip_other_active_offer','skip_specialty_out') order by decision, category, service;
-- P6 totals per group
select 'P6 totals' as part, grp, count(*) filter (where decision = 'include') as included,
       count(*) filter (where decision like 'skip%') as skipped,
       sum(fixed_price) filter (where decision = 'include') as sum_before, sum(offer_price) filter (where decision = 'include') as sum_after
  from ny_rows where grp in ('dental_25','half_50') group by grp order by grp;
-- P8 «خدمات الكشف»: every line (v4 + model) with source, today's price, IN/OUT and the reason (specialty rule shown per line)
select 'P8 خدمات الكشف' as part, booking_code as code, service, booking_department, source, fixed_price as today_price,
       case when decision = 'include' then 'IN' else 'OUT' end as in_out, decision,
       concat_ws(' + ', spec_link, spec_name) as specialty_reason, case when decision = 'include' then offer_price end as offer_price
  from ny_rows where nd = 'خدمات الكشف' order by in_out, service;
-- P9 every OTHER-department line the specialty rule took out (name_only = the NAME words hit but the LINK did not)
select 'P9 specialty OUT (other departments)' as part, coalesce(category, '(none)') as department, source, booking_code as code, service, booking_department,
       concat_ws(' + ', spec_link, spec_name) as specialty_reason, spec_link is null as name_only, fixed_price
  from ny_rows where decision = 'skip_specialty_out' and nd <> 'خدمات الكشف' order by category, service;
-- P10 every non-v4 line (source 'model') of the IN departments, included or skipped, with today's reception price, the recomputed
--     model price, the evidence source and the reason
select 'P10 non-v4 (model) lines' as part, coalesce(category, '(none)') as department, booking_code as code, service, booking_department,
       reception_rows, fixed_price as reception_price, model_price, evidence->>'source' as evidence_source,
       case when decision = 'include' then offer_price end as offer_price, decision, concat_ws(' + ', spec_link, spec_name) as specialty_reason
  from ny_rows where source = 'model' order by category, decision, service;
-- P11 totals per source
select 'P11 totals by source' as part, source, grp, count(*) filter (where decision = 'include') as included, count(*) filter (where decision like 'skip%') as skipped,
       sum(fixed_price) filter (where decision = 'include') as sum_before, sum(offer_price) filter (where decision = 'include') as sum_after
  from ny_rows where grp in ('dental_25','half_50') group by source, grp order by source, grp;

-- ===================== 4. APPLY — the screen's own RPC =====================
do $$
declare lid uuid; n int; ver int; items jsonb;
begin
  select count(*), jsonb_agg(jsonb_build_object('service_id', service_id, 'fixed_price', offer_price,
           'notes', 'رأس السنة ' || case grp when 'dental_25' then '25%' else '50%' end || ' — قبل ' || fixed_price || case when source = 'model' then ' (سعر النموذج)' else '' end) order by service)
    into n, items from ny_rows where decision = 'include';
  if n = 0 then raise exception 'no service qualifies — nothing created'; end if;
  select coalesce(max(version), 0) + 1 into ver from clinic_prices.lists where name = 'عرض خصومات رأس السنة';  -- deleted copies keep (name, version)
  lid := public.price_lists_command('save', jsonb_build_object(
    'id', null, 'name', 'عرض خصومات رأس السنة', 'version', ver, 'list_kind', 'offer', 'mode', 'fixed', 'fallback', 'base',
    'discount_percent', 0, 'discount_amount', 0, 'allow_extra_discount', false,
    'valid_from', '2026-12-19', 'valid_to', '2027-01-15', 'issue_year', 2026, 'application_year', 2026,
    'notes', 'عرض رأس السنة 2026-12-19 → 2027-01-15: الأسنان 25%، الأطفال/الأشعة/التحاليل/باقي التحاليل/التغذية والتخسيس/العلاج الطبيعي/المخ والأعصاب/النسا والتوليد/خدمات الكشف/العظام/المسالك/انف واذن وسمعيات/النفسية والتخاطب 50% من سعر اليوم (قائمة سونو v4 أو نموذج التسعير)، مقرب لأقرب 5 جنيه، بدون الطوارئ والجراحة والكيماوي والتمريض المنزلي والتقارير الطبية — مسودة من ملف العمليات، تُعتمد من الشاشة',
    'items', items));
  if not exists (select 1 from clinic_prices.lists where id = lid and status = 'draft' and list_kind = 'offer' and contract_id is null and mode = 'fixed'
                   and valid_from = '2026-12-19' and valid_to = '2027-01-15' and deleted_at is null) then raise exception 'post-check: list row wrong'; end if;
  if (select count(*) from clinic_prices.items where list_id = lid) <> n then raise exception 'post-check: item count differs'; end if;
  raise notice 'created DRAFT offer list % (version %) with % items', lid, ver, n;
end $$;

-- ===================== 5. RESULT =====================
select 'R1 created' as part, left(l.id::text, 8) as id8, l.id, l.name, l.version, l.list_kind, l.status, l.mode, l.valid_from, l.valid_to,
       (select name from public.admins where id = l.created_by) as created_by,
       (select count(*) from clinic_prices.items where list_id = l.id) as items,
       (select sum(fixed_price) from clinic_prices.items where list_id = l.id) as sum_offer
  from clinic_prices.lists l where l.name = 'عرض خصومات رأس السنة' and l.deleted_at is null;
-- ===================== DRY-RUN ONLY: simulated approval through the real RPCs, then CHECK, then ROLLBACK =====================
-- submit + review exactly as the screen does (the owner is super_admin, so can_approve_contracts() allows it here; on live the
-- normal reviewer does it in the screen). This proves offer_list_guard accepts it (no overlap with another active offer) and that
-- clinic_prices.resolve() returns the offer price for every included service on 2026-12-20.
do $$
declare lid uuid;
begin
  select id into strict lid from clinic_prices.lists where name = 'عرض خصومات رأس السنة' and deleted_at is null;
  perform public.price_lists_command('submit', jsonb_build_object('id', lid));
  perform public.price_lists_command('review', jsonb_build_object('id', lid, 'decision', 'active', 'review_note', 'تجربة اعتماد داخل التجربة المسترجعة'));
end $$;
select 'CHECK' as part,
       l.status = 'active' as approved_in_simulation,
       l.list_kind = 'offer' and l.contract_id is null and l.mode = 'fixed' and l.valid_from = '2026-12-19' and l.valid_to = '2027-01-15' as list_ok,
       (select count(*) from clinic_prices.items where list_id = l.id) as items,
       (select count(*) from ny_rows where decision = 'include') as expected_items,
       (select count(*) from clinic_prices.items i join ny_rows r on r.service_id = i.service_id
         where i.list_id = l.id and (r.decision <> 'include' or i.fixed_price <> round(r.fixed_price * r.factor / 5) * 5)) as price_rule_mismatches,
       (select count(*) from clinic_prices.items i join ny_rows r on r.service_id = i.service_id
         where i.list_id = l.id and (i.fixed_price < 5 or i.fixed_price >= r.fixed_price)) as below5_or_not_cheaper,
       (select count(*) from clinic_prices.items i join clinic_prices.items oi on oi.service_id = i.service_id
          join clinic_prices.lists ol on ol.id = oi.list_id
         where i.list_id = l.id and ol.id <> l.id and ol.list_kind = 'offer' and ol.status = 'active' and ol.deleted_at is null
           and daterange(ol.valid_from, ol.valid_to, '[]') && daterange(l.valid_from, l.valid_to, '[]')) as overlap_other_active_offers,
       (select count(*) from clinic_prices.items i
         where i.list_id = l.id and (clinic_prices.resolve(i.service_id, i.fixed_price * 2, date '2026-12-20', null)->>'source' <> 'offer'
                                     or (clinic_prices.resolve(i.service_id, i.fixed_price * 2, date '2026-12-20', null)->>'list_id')::uuid <> l.id
                                     or (clinic_prices.resolve(i.service_id, i.fixed_price * 2, date '2026-12-20', null)->>'price')::numeric <> i.fixed_price)) as resolve_not_offer_on_12_20,
       (select count(*) from clinic_prices.items i
         where i.list_id = l.id and clinic_prices.resolve(i.service_id, i.fixed_price, date '2027-01-16', null)->>'source' = 'offer'
           and (clinic_prices.resolve(i.service_id, i.fixed_price, date '2027-01-16', null)->>'list_id')::uuid = l.id) as still_offer_on_01_16,
       (select count(*) from clinic_prices.items i join ny_rows r on r.service_id = i.service_id where i.list_id = l.id and r.source = 'model') as model_items,
       (select count(*) from clinic_prices.items i join ny_rows r on r.service_id = i.service_id
         where i.list_id = l.id and r.source = 'model'
           and (clinic_prices.resolve(i.service_id, r.fixed_price, date '2027-01-16', null)->>'source' = 'offer'
                or (clinic_prices.resolve(i.service_id, r.fixed_price, date '2027-01-16', null)->>'price')::numeric <> r.fixed_price)) as model_not_today_price_on_01_16,
       (select b.row_md5 = md5(to_jsonb(v)::text) and b.items_md5 = (select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.service_id), ''))
                                                                     from clinic_prices.items i where i.list_id = b.id)
          from ny_v4_before b join clinic_prices.lists v on v.id = b.id) as v4_unchanged
  from clinic_prices.lists l where l.name = 'عرض خصومات رأس السنة' and l.deleted_at is null;
-- expected: approved_in_simulation true, list_ok true, items = expected_items, model_items = included model lines (P11),
--           every other count 0, v4_unchanged true
rollback;
