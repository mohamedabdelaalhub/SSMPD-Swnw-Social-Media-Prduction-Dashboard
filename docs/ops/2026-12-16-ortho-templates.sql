-- Ortho plan templates (owner 2026-12-16 «عندنا انواع التقويم في لايحة الاسعار»). Live check 2026-12-16 13:32Z: 0 orthodontic templates.
-- For every ACTIVE ortho service of the live workspace (price-list codes 0000131-0000134 (0000080 مقاس and 0000138 إصلاح are single services, not plans)) that has no ortho template yet,
-- creates ONE manual template flagged orthodontic: one line (visit 1, qty 1, the service), price = the service's current price,
-- default 12 visits / 730 days (both editable at sale). Manual templates (pricing_package_id null) are not touched by sync_catalog.
-- Needs PR #1511 for the deposit / lab cost; the plain ortho sale (25% deposit) already works without it.
-- DRY-RUN BY DEFAULT: ends in ROLLBACK and prints what it would create. Change the last line to COMMIT only with the owner's typed word.
-- Undo: update clinic_reception.package_templates set active=false where code like 'ORTHO-%' and pricing_package_id is null;
begin;
create temp table ot_res(n serial, what text, detail text) on commit drop;
do $$
declare ws uuid; s record; tp uuid; made int := 0; err text;
begin
  select id into ws from clinic_reception.workspaces where mode = 'live' and branch_id = public.default_branch_id() limit 1;
  if ws is null then raise exception 'مفيش مساحة استقبال live'; end if;
  for s in select * from clinic_reception.services x
            where x.workspace_id = ws and x.active and x.price > 0
              and x.code in ('0000131','0000132','0000133','0000134')
            order by x.code loop
    if exists (select 1 from clinic_reception.package_templates t join clinic_reception.template_lines l on l.template_id = t.id
                where t.workspace_id = ws and t.active and to_jsonb(t)->>'orthodontic' = 'true' and l.service_id = s.id) then
      insert into ot_res(what, detail) values ('skip (already has an ortho template)', s.code || ' ' || s.name);
      continue;
    end if;
    begin
      insert into clinic_reception.package_templates(workspace_id, code, name, version, price, visits, validity_days, terms)
        values (ws, 'ORTHO-' || s.code, 'خطة تقويم — ' || s.name,
                coalesce((select max(version) from clinic_reception.package_templates where workspace_id = ws and code = 'ORTHO-' || s.code), 0) + 1,
                s.price, 12, 730, 'خطة تقويم بالأقساط — السعر وعدد الزيارات والمقدم وتكلفة المعمل بتتحدد وقت البيع')
        returning id into tp;
      update clinic_reception.package_templates set orthodontic = true where id = tp;
      insert into clinic_reception.template_lines(template_id, visit_no, service_id, quantity, standalone_price, service_snapshot)
        values (tp, 1, s.id, 1, s.price, to_jsonb(s));
      made := made + 1;
      insert into ot_res(what, detail) values ('create', 'ORTHO-' || s.code || ' · ' || s.name || ' · ' || s.price || ' · 12 visits / 730 days');
    exception when others then
      err := left(sqlstate || ' ' || sqlerrm, 140);
      insert into ot_res(what, detail) values ('FAILED', s.code || ' ' || err);
    end;
  end loop;
  insert into ot_res(what, detail) values ('total created', made::text);
end $$;
select n, what, detail from ot_res order by n;
rollback;
