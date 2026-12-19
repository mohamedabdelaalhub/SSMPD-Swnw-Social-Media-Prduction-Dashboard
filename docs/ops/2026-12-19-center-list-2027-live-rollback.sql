-- DRY-RUN (rolled back, writes nothing) of docs/ops/2026-12-19-center-list-2027.sql — same body as that file up to its COMMIT,
-- then the dry-run-only block below and ROLLBACK. Generated: keep both files in step.
-- OPS (data op — run only on the owner's word in the main chat) — 2027 center price list as a DRAFT copy of v4, 2026-12-19.
-- No patient data. Nothing is approved here (maker ≠ checker): the normal price-list reviewer approves it later IN THE SCREEN.
--
-- WHAT: a new version of the active center list «قائمة أسعار سونو / دار النقاهة» (v4, id eac3d9d1…, valid to 2026-12-31, live 1360
--   items): same name, version = v4 + 1 (5; if a deleted copy already holds 5 the next free number is used and printed), status 'draft',
--   list_kind 'center', no contract, valid_from 2027-01-01, valid_to 2027-12-31, issue/application year 2027, the same mode / fallback /
--   discount_percent / discount_amount / allow_extra_discount / notes, every item copied with the identical price and its section,
--   external code / name / unit / source_ref / notes. Draft import batches are NOT copied (copy_batches false — a v4 draft batch would
--   only block «إرسال للاعتماد»; the preview prints how many v4 has).
-- HOW (same RPC the screen uses): public.price_lists_command('clone', …) — exactly what «إصدار جديد» → «تأكيد إنشاء الإصدار» sends
--   (contract-price-workspace.js clonePreflight: id, source_revision, clone_confirmed, name, version, years, mode, fallback, discounts,
--   valid_from / valid_to, notes, copy_items / copy_batches / copy_sections). Chain: public.price_lists_command (20261123080000) →
--   clinic_prices.price_lists_command_before_approver (20261028233420: settings, dates) → list_command_previous (sections + item
--   metadata) → command_v1 (list row + items, audit 'clone'); audit 'clone_settings' records source list / revision. It runs as the
--   OWNER's own super_admin account «محمد عبدالعال» (exactly one active, else STOP); can_clone() is true for a super admin.
-- AFTER APPROVAL: v4 ends 2026-12-31 and the copy starts 2027-01-01, so the center-overlap rule (decide_list: no two ACTIVE center
--   lists on overlapping dates) does not fire and v4 does NOT need to be ended: from 2027-01-01 clinic_prices.resolve() picks the copy
--   by date by itself. The approval path is the normal one: «إرسال للاعتماد» (submit → pending) then «مراجعة واعتماد» (review → active)
--   by a super_admin / financial_manager — the dry-run does both inside its rolled-back transaction.
-- LATER PRICE SHEET (owner 2026-12-19: «هيبعت تعديلات الأسعار بعدين»): the copy stays a DRAFT until the sheet is applied, then it is
--   submitted. Preferred = the screen on this draft: «رفع دفعة» (price_import_command 'batch', operation «تحديث الموجود وإضافة الجديد»
--   = 'update'), rows matched to services by approved alias (scope 'center'), else booking_code / canonical_code / exact name (each
--   suggested row needs «تأكيد»), then «ضم» (apply_batch: upsert fixed_price per service_id; the matched line takes the batch's section
--   and the sheet's code / name / unit). price_import_command accepts only status 'draft' lists the caller can_edit (the owner = creator,
--   any super admin) and needs at least one section (copied from v4). «تعديل الأسعار بنسبة» ('annual') covers a flat % change.
--   Fallback for a long CSV keyed by booking code: docs/ops/2026-12-19-center-list-2027-price-sheet-TEMPLATE.sql (empty VALUES).
-- ZAMZAM: clinic_prices.lists has NO branch / workspace column, and resolve() (cash) reads the one active no-contract center list for
--   the date — so a separate Zamzam CENTER list cannot be active next to Sono's (decide_list refuses an overlapping active center
--   list). The preview (C1) prints every non-deleted center / offer list and any list whose name says زمزم / Zamzam, and C2 the
--   lists' columns that look like branch scoping (expected none), so the owner sees if one exists and when it ends.
-- GUARDS: exactly one active no-contract center list on 2026-12-19 and it is v4 eac3d9d1…; no non-deleted list with the same name and a
--   version above v4 (a second run stops); post-checks: draft, dates, item count = v4 item count, identical prices both ways, v4 unchanged.
-- Dry-run: docs/ops/2026-12-19-center-list-2027-live-rollback.sql (same body, then simulated submit + review + resolve, CHECK, ROLLBACK).
-- UNDO: at the bottom (the screen's «حذف القائمة» = soft delete).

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

-- ===================== 1. SOURCE = the active center list (v4) + snapshot =====================
create temp table c27_src on commit drop as
  select l.* from clinic_prices.lists l
   where l.list_kind = 'center' and l.contract_id is null and l.status = 'active' and l.deleted_at is null
     and date '2026-12-19' between l.valid_from and l.valid_to;
create temp table c27_v4_before on commit drop as
  select src.id, md5(to_jsonb(l)::text) as row_md5,
         (select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.service_id), '')) from clinic_prices.items i where i.list_id = src.id) as items_md5,
         (select count(*) from clinic_prices.items i where i.list_id = src.id) as items
    from c27_src src join clinic_prices.lists l on l.id = src.id;
do $$
declare s record;
begin
  if (select count(*) from c27_src) <> 1 then raise exception 'expected exactly 1 active center list on 2026-12-19, found %', (select count(*) from c27_src); end if;
  select * into s from c27_src;
  if s.name <> 'قائمة أسعار سونو / دار النقاهة' or s.version <> 4 or s.id::text not like 'eac3d9d1%' then
    raise exception 'active center list is % v% (%), expected «قائمة أسعار سونو / دار النقاهة» v4 eac3d9d1…', s.name, s.version, s.id; end if;
  if exists (select 1 from clinic_prices.lists where name = s.name and version > s.version and deleted_at is null) then
    raise exception 'a newer version of «%» already exists (not deleted) — this file already ran or a copy was made in the screen; nothing done', s.name; end if;
end $$;

-- ===================== 2. PREVIEW =====================
-- C1 every non-deleted center / offer list, and any list named زمزم / Zamzam (Zamzam check)
select 'C1 lists' as part, left(l.id::text, 8) as id8, l.name, l.version, l.list_kind, l.status, l.valid_from, l.valid_to,
       l.contract_id is not null as has_contract, (select count(*) from clinic_prices.items i where i.list_id = l.id) as items,
       l.name ~* '(زمزم|زم زم|zamzam|zam zam)' as named_zamzam,
       l.status = 'active' and l.valid_to = date '2026-12-31' as active_ends_2026_12_31
  from clinic_prices.lists l
 where l.deleted_at is null and (l.list_kind in ('center','offer') or l.name ~* '(زمزم|زم زم|zamzam|zam zam)')
 order by l.list_kind, l.status, l.valid_from, l.name;
-- C2 does clinic_prices.lists carry any branch / workspace scope? (expected: no rows)
select 'C2 scope columns on lists' as part, column_name, data_type
  from information_schema.columns
 where table_schema = 'clinic_prices' and table_name = 'lists' and column_name ~* '(branch|workspace|entity|zamzam|site|clinic)';
-- C3 source summary
select 'C3 source' as part, left(s.id::text, 8) as id8, s.name, s.version, s.revision, s.mode, s.fallback, s.discount_percent, s.discount_amount,
       s.allow_extra_discount, s.valid_from, s.valid_to, b.items,
       (select count(*) from clinic_prices.sections where list_id = s.id) as sections,
       (select count(*) from clinic_prices.batches where list_id = s.id and status = 'draft') as draft_batches_not_copied,
       (select coalesce(max(version), 0) + 1 from clinic_prices.lists where name = s.name) as new_version
  from c27_src s join c27_v4_before b on b.id = s.id;

-- ===================== 3. APPLY — the screen's «إصدار جديد» RPC =====================
do $$
declare s record; lid uuid; ver int; n int;
begin
  select * into s from c27_src;
  select coalesce(max(version), 0) + 1 into ver from clinic_prices.lists where name = s.name;  -- deleted copies keep (name, version)
  if ver <> s.version + 1 then raise notice 'version % is taken by a deleted copy; the new draft gets version %', s.version + 1, ver; end if;
  lid := public.price_lists_command('clone', jsonb_build_object(
    'id', s.id, 'source_revision', s.revision, 'clone_confirmed', true,
    'name', s.name, 'version', ver, 'issue_year', 2027, 'application_year', 2027,
    'mode', s.mode, 'fallback', s.fallback, 'discount_percent', s.discount_percent, 'discount_amount', s.discount_amount,
    'allow_extra_discount', s.allow_extra_discount, 'valid_from', '2027-01-01', 'valid_to', '2027-12-31', 'notes', s.notes,
    'copy_items', true, 'copy_batches', false, 'copy_sections', true));
  if not exists (select 1 from clinic_prices.lists where id = lid and status = 'draft' and list_kind = 'center' and contract_id is null
                   and name = s.name and version = ver and valid_from = '2027-01-01' and valid_to = '2027-12-31' and deleted_at is null
                   and mode = s.mode and fallback = s.fallback and discount_percent = s.discount_percent and discount_amount = s.discount_amount
                   and allow_extra_discount = s.allow_extra_discount) then raise exception 'post-check: new list row wrong'; end if;
  select count(*) into n from clinic_prices.items where list_id = lid;
  if n <> (select items from c27_v4_before) then raise exception 'post-check: % items copied, v4 has %', n, (select items from c27_v4_before); end if;
  if exists ((select service_id, fixed_price, discount_percent, discount_amount from clinic_prices.items where list_id = s.id)
             except (select service_id, fixed_price, discount_percent, discount_amount from clinic_prices.items where list_id = lid))
     or exists ((select service_id, fixed_price, discount_percent, discount_amount from clinic_prices.items where list_id = lid)
             except (select service_id, fixed_price, discount_percent, discount_amount from clinic_prices.items where list_id = s.id)) then
    raise exception 'post-check: prices differ from v4'; end if;
  raise notice 'created DRAFT 2027 center list % (version %) with % items', lid, ver, n;
end $$;

-- ===================== 4. RESULT =====================
select 'R1 created' as part, left(l.id::text, 8) as id8, l.id, l.name, l.version, l.list_kind, l.status, l.valid_from, l.valid_to,
       l.issue_year, l.application_year, (select name from public.admins where id = l.created_by) as created_by,
       (select count(*) from clinic_prices.items where list_id = l.id) as items,
       (select count(*) from clinic_prices.sections where list_id = l.id) as sections
  from clinic_prices.lists l, c27_src s where l.name = s.name and l.valid_from = '2027-01-01' and l.deleted_at is null;
-- ===================== DRY-RUN ONLY: simulated approval through the real RPCs, then CHECK, then ROLLBACK =====================
-- «إرسال للاعتماد» (submit) + «مراجعة واعتماد» (review, single approver super_admin / financial_manager — the owner here) exactly as
-- the screen sends them. v4 stays active: no overlap (v4 ends 2026-12-31, the copy starts 2027-01-01), so nothing has to be ended.
do $$
declare lid uuid;
begin
  select l.id into strict lid from clinic_prices.lists l, c27_src s where l.name = s.name and l.valid_from = '2027-01-01' and l.deleted_at is null;
  perform public.price_lists_command('submit', jsonb_build_object('id', lid));
  perform public.price_lists_command('review', jsonb_build_object('id', lid, 'decision', 'active', 'review_note', 'تجربة اعتماد داخل التجربة المسترجعة'));
end $$;
with n as (select l.* from clinic_prices.lists l, c27_src s where l.name = s.name and l.valid_from = '2027-01-01' and l.deleted_at is null),
offer_cov as (  -- (service, day) pairs that an ACTIVE offer covers inside 2027 — resolve must still answer 'offer' there
  select oi.service_id, greatest(ol.valid_from, date '2027-01-01') as day, ol.id as offer_id
    from clinic_prices.lists ol join clinic_prices.items oi on oi.list_id = ol.id
   where ol.list_kind = 'offer' and ol.status = 'active' and ol.deleted_at is null and oi.fixed_price > 0
     and daterange(ol.valid_from, ol.valid_to, '[]') && daterange(date '2027-01-01', date '2027-12-31', '[]'))
select 'CHECK' as part,
       n.status = 'active' as approved_in_simulation,
       (select items from c27_v4_before) as v4_items,
       (select count(*) from clinic_prices.items where list_id = n.id) as copy_items,
       (select count(*) from ((select i.service_id, i.fixed_price, i.discount_percent, i.discount_amount from clinic_prices.items i, c27_src s where i.list_id = s.id)
                              except (select service_id, fixed_price, discount_percent, discount_amount from clinic_prices.items where list_id = n.id)) x) as v4_minus_copy,
       (select count(*) from ((select service_id, fixed_price, discount_percent, discount_amount from clinic_prices.items where list_id = n.id)
                              except (select i.service_id, i.fixed_price, i.discount_percent, i.discount_amount from clinic_prices.items i, c27_src s where i.list_id = s.id)) x) as copy_minus_v4,
       (select b.row_md5 = md5(to_jsonb(v)::text) and v.status = 'active' and v.valid_to = date '2026-12-31'
               and b.items_md5 = (select md5(coalesce(string_agg(to_jsonb(i)::text, '|' order by i.service_id), '')) from clinic_prices.items i where i.list_id = b.id)
          from c27_v4_before b join clinic_prices.lists v on v.id = b.id) as v4_unchanged,
       (select count(*) from clinic_prices.items i where i.list_id = n.id
           and not exists (select 1 from offer_cov o where o.service_id = i.service_id and o.day = date '2027-01-01')
           and (clinic_prices.resolve(i.service_id, 1, date '2027-01-01', null)->>'list_id')::uuid is distinct from n.id) as not_new_list_on_2027_01_01,
       (select count(*) from clinic_prices.items i, c27_src s where i.list_id = n.id
           and not exists (select 1 from clinic_prices.lists ol join clinic_prices.items oi on oi.list_id = ol.id where oi.service_id = i.service_id
                             and ol.list_kind = 'offer' and ol.status = 'active' and ol.deleted_at is null and date '2026-12-31' between ol.valid_from and ol.valid_to)
           and (clinic_prices.resolve(i.service_id, 1, date '2026-12-31', null)->>'list_id')::uuid is distinct from s.id) as not_v4_on_2026_12_31,
       (select count(*) from offer_cov) as offer_days_checked,
       (select count(*) from offer_cov o where clinic_prices.resolve(o.service_id, 1, o.day, null)->>'source' is distinct from 'offer') as offer_not_offer,
       (select string_agg(distinct left(o.offer_id::text, 8) || '@' || o.day, ', ') from offer_cov o) as offers_checked
  from n;
-- expected: approved_in_simulation true, copy_items = v4_items, v4_minus_copy 0, copy_minus_v4 0, v4_unchanged true,
--           not_new_list_on_2027_01_01 0, not_v4_on_2026_12_31 0, offer_not_offer 0 (offer_days_checked shows how many were tested)
rollback;
