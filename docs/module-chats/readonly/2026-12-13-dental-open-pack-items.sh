# READ-ONLY
# Reception chat 2 — owner approved the dental «open pack» method and asked for a FILE of the dental items that could use it, to mark which fit.
# Lists every item that a DENTAL service's BOM uses OR that moved in a dental consume location in the last 90 days, with: code, name, unit,
# stock now in the dental location(s), how many dental services use it, the quantity per service (min / max), consumed in 90 days, whether a
# fraction was ever recorded, and a suggestion («مرشح») = a fractional BOM quantity OR a pack-like unit. Item names, units and quantities only —
# no patient data. One transaction, ROLLBACK. Output: TSV with a header row (paste back to the reception chat; it builds the Excel file).
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin;
set local statement_timeout = '120s';
create temp table ws on commit drop as select id from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
create temp table dloc on commit drop as select distinct location_id from clinic_reception.consume_locations where workspace_id = (select id from ws) and section = 'dental';
create temp table dsvc on commit drop as select s.* from clinic_reception.services s where s.workspace_id = (select id from ws) and s.active and coalesce(s.department, '') ~ '(اسنان|أسنان|dental)';
create temp table bomq on commit drop as
  select (b->>'item_id')::uuid item_id, count(distinct s.id) services, min((b->>'quantity')::numeric) qmin, max((b->>'quantity')::numeric) qmax,
         bool_or((b->>'quantity')::numeric <> trunc((b->>'quantity')::numeric)) frac_bom
    from dsvc s, jsonb_array_elements(case when jsonb_typeof(s.bom) = 'array' then s.bom else '[]'::jsonb end) b group by 1;
create temp table mv on commit drop as
  select m.item_id, round(sum(abs(m.quantity)) filter (where m.kind in ('included', 'sale', 'waste')), 3) used90,
         bool_or(abs(m.quantity) <> trunc(abs(m.quantity))) frac_move
    from clinic_reception.movements m where m.workspace_id = (select id from ws) and m.created_at > now() - interval '90 days'
     and m.location_id in (select location_id from dloc) group by 1;
select 'الكود' code, 'الصنف' item, 'الوحدة' unit, 'الرصيد في الأسنان' stock, 'عدد خدمات الأسنان' services, 'الكمية للخدمة (أقل)' qmin,
       'الكمية للخدمة (أكتر)' qmax, 'المستهلك 90 يوم' used90, 'اتسجّل كسر قبل كده' fraction, 'اقتراح' suggestion;
select i.code, i.name, i.unit,
       coalesce((select round(sum(clinic_reception.stock_at((select id from ws), i.id, l.location_id)), 3) from dloc l), 0) stock,
       coalesce(b.services, 0), b.qmin, b.qmax, coalesce(m.used90, 0),
       case when coalesce(b.frac_bom, false) or coalesce(m.frac_move, false) then 'أيوه' else 'لأ' end,
       case when coalesce(b.frac_bom, false) or coalesce(m.frac_move, false)
              or i.unit ~ '(عبو|أنبوب|انبوب|زجاج|علب|جرام|جم|مل|سرنج|كارتر|بكر|لفة|رول|كيس|ml|g\b|tube|bottle|pack|box)' then 'مرشح' else '' end
  from clinic_reception.items i left join bomq b on b.item_id = i.id left join mv m on m.item_id = i.id
 where i.workspace_id = (select id from ws) and (b.item_id is not null or m.item_id is not null)
 order by 10 desc, 2;
rollback;
SQL
