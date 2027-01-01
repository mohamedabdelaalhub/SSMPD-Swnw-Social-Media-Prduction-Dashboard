-- DATA, not a migration: which kind each contracting entity is, the merged duplicates, the direct-discount percents and AMIS's two rates.
-- Source: the plan in docs/ui-references/mockups/2026-12-21-contracting-kinds (owner 2026-12-21 «موافق على التصورين، ابدأ البناء»).
-- Needs migration 20261222100000_entity_kinds. DRY RUN AS WRITTEN: the last line is ROLLBACK. It becomes COMMIT only after the owner
-- has seen the dry-run table and given his word in the main chat.
-- Nothing is deleted: a duplicate stays as a hidden closed record (merged_into) and its links move to the kept one; the cash-back
-- percents stay on the contracts; no contract status, price list, claim, invoice, booking or patient is changed.
-- NOT done here, on purpose — a contract is activated from the contracts screen with its price list and its approval:
--   لميتلس كير (agreed 2026-12-21), نقابة الصحفيين (the deferred contract), نقابة المهندسين (turns deferred), نقابة التجاريين (AMIS — its
--   50 / 30 cash discount works from day one; approval letters open only with an active contract). They are listed in the report.
-- Output: one table (step / entity / result), «999 all checks» last. No patient data. Reads no scheduler table.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '20s';
create temp table ek_out(n serial, step text, entity text, result text) on commit drop;
create temp table ek_plan(name text primary key, kind text not null, type text, percent numeric, term text) on commit drop;
-- term: 'contract' = the percent of the entity's own current contract (active contract → active, still negotiating → pending);
--       'active' / 'pending' = the percent written here with that status; null = no percent
insert into ek_plan(name, kind, type, percent, term) values
  ('شركة ميد نت', 'contracted', null, null, null), ('صحة وان', 'contracted', null, null, null), ('مصر لتامينات الحياة', 'contracted', null, null, null),
  ('مصر هيلث كير', 'contracted', null, null, null), ('ميد شور', 'contracted', null, null, null), ('عناية Enaya', 'contracted', null, null, null),
  ('لميتلس كير', 'contracted', null, null, null), ('ميد رايت MedRight', 'contracted', null, null, null), ('ميد مارك MedMark TPA', 'contracted', null, null, null),
  ('ميدي كونسلت', 'contracted', null, null, null), ('مشروع علاج نقابة الأطباء', 'contracted', 'union', null, null),
  ('نقابة الصحفيين', 'contracted', 'union', null, null), ('نقابة المهندسين', 'contracted', 'union', null, null),
  ('نقابة التجاريين (AMIS)', 'contracted', 'union', null, null),                                     -- its two rates are written below
  ('selektiv', 'discount_card', null, 20, 'active'), ('ميد كارد', 'discount_card', null, 25, 'active'),   -- owner 2026-12-21: «شغّل خصم سيلكتيف وميد كارد من أول يوم»
  ('المركز العربي', 'cashback_partner', 'center', null, 'contract'), ('جهة تجربة', 'closed', null, null, null),
  ('2learn academy', 'direct_discount', 'school', null, 'contract'), ('بايونيرز', 'direct_discount', 'school', null, 'contract'),
  ('دار الارقم', 'direct_discount', 'school', null, 'contract'), ('دار الارقم فرع ٢', 'direct_discount', 'school', null, 'contract'),
  ('Funny bunny', 'direct_discount', 'nursery', null, 'contract'), ('Green beans', 'direct_discount', 'nursery', null, 'contract'),
  ('Koky loly', 'direct_discount', 'nursery', null, 'contract'), ('Little hands', 'direct_discount', 'nursery', null, 'contract'),
  ('Map', 'direct_discount', 'nursery', null, 'contract'), ('Miss mamy', 'direct_discount', 'nursery', null, 'contract'),
  ('Miss mamy 3', 'direct_discount', 'nursery', null, 'contract'), ('Miss mamy سونو', 'direct_discount', 'nursery', null, 'contract'),
  ('Rose wood', 'direct_discount', 'nursery', null, 'contract'), ('Tot''s and dot''s', 'direct_discount', 'nursery', null, 'contract'),
  ('Tot''s and dot''s فرع ٢', 'direct_discount', 'nursery', null, 'contract'), ('بيبي', 'direct_discount', 'nursery', null, 'contract'),
  ('بيبي أينشتاين', 'direct_discount', 'nursery', null, 'contract'), ('جولدن بلس', 'direct_discount', 'nursery', null, 'contract'),
  ('جولدن كيدز', 'direct_discount', 'nursery', null, 'contract'), ('دارك', 'direct_discount', 'nursery', null, 'contract'),
  ('سباتس', 'direct_discount', 'nursery', null, 'contract'), ('سوبر كيدز', 'direct_discount', 'nursery', null, 'contract'),
  ('ليتيل بيرد', 'direct_discount', 'nursery', null, 'contract');
create temp table ek_merge(keep text, dup text) on commit drop;
insert into ek_merge values ('Green beans', 'جرين بيز'), ('بيبي أينشتاين', 'بيبي اينشتاين');
create temp table ek_new(name text, type text, percent numeric, status text) on commit drop;
insert into ek_new values ('نقابة الزراعيين', 'union', 30, 'active'), ('نقابة المحامين', 'union', 30, 'active'), ('نقابة الموسيقيين', 'union', 30, 'active'),
  ('نقابة المعلمين', 'union', 30, 'active'), ('نقابة الإعلاميين', 'union', 30, 'active'), ('النادي الأهلي', 'club', 30, 'active'),
  ('نادي حدائق الأهرام', 'club', 30, 'active'), ('نادي وادي دجلة', 'club', 30, 'active'), ('شامل فيزيتا', 'center', 40, 'pending');
create temp table ek_before on commit drop as
  select (select count(*) from public.contracting_entities) entities, (select count(*) from public.contracting_entity_contracts) contracts,
         (select md5(coalesce(string_agg(id::text || status || discount_percent || cashback_percent, '|' order by id), '')) from public.contracting_entity_contracts) contracts_md5,
         (select count(*) from public.contract_patient_links) links, (select count(*) from clinic_reception.appointments where payer_mode is not null) marked;

-- a name as written, else the only record with the same letters (أ/إ/آ, ى, ة and spaces apart). Two hits = not guessed
create or replace function pg_temp.ek_key(p text) returns text language sql immutable as $f$
  select lower(regexp_replace(translate(btrim(p), 'أإآىة', 'ااايه'), '\s+', ' ', 'g')) $f$;
create or replace function pg_temp.ek_find(p text) returns uuid language plpgsql as $f$
declare a uuid[]; begin
  select array_agg(id) into a from public.contracting_entities where lower(btrim(name)) = lower(btrim(p));
  if a is null then select array_agg(id) into a from public.contracting_entities where pg_temp.ek_key(name) = pg_temp.ek_key(p); end if;
  return case when cardinality(a) = 1 then a[1] end; end $f$;

do $data$
declare p record; m record; nw record; fk record; c record; e uuid; d uuid; t date := (now() at time zone 'Africa/Cairo')::date; missing text; moved int; kept int; rid text; st text;
  why constant text := 'خطة أنواع الجهات — المالك 2026-12-21';
begin
  if to_regclass('clinic_reception.entity_discount_terms') is null then raise exception 'شغّل 20261222100000_entity_kinds الأول'; end if;
  if exists (select 1 from public.contracting_entities where entity_kind is not null) then raise exception 'فيه جهات ليها نوع بالفعل — السكريبت ده بيتشغل مرة واحدة'; end if;
  select string_agg(x, '، ') into missing from (select name x from ek_plan where pg_temp.ek_find(name) is null
    union all select dup from ek_merge where pg_temp.ek_find(dup) is null) q;
  if missing is not null then raise exception 'أسماء مش موجودة أو متكررة: %', missing; end if;
  select string_agg(name, '، ') into missing from ek_new where exists (select 1 from public.contracting_entities x where pg_temp.ek_key(x.name) = pg_temp.ek_key(ek_new.name));
  if missing is not null then raise exception 'جهات جديدة موجودة بالفعل: %', missing; end if;

  -- 1) duplicates: everything that points at the second record moves to the kept one, then it is hidden
  for m in select * from ek_merge loop
    e := pg_temp.ek_find(m.keep); d := pg_temp.ek_find(m.dup);
    if e = d then raise exception 'السجلّين طلعوا نفس الصف: %', m.keep; end if;
    for fk in select k.conrelid::regclass tab, a.attname col from pg_constraint k join pg_attribute a on a.attrelid = k.conrelid and a.attnum = k.conkey[1]
               where k.contype = 'f' and k.confrelid = 'public.contracting_entities'::regclass and cardinality(k.conkey) = 1 and k.conrelid <> 'public.contracting_entities'::regclass order by 1, 2 loop
      moved := 0; kept := 0;
      for rid in execute format('select ctid::text from %s where %I = $1', fk.tab, fk.col) using d loop
        begin
          execute format('update %s set %I = $1 where ctid = $2::tid', fk.tab, fk.col) using e, rid; moved := moved + 1;
        exception when others then kept := kept + 1;   -- e.g. a second primary contact: it stays readable on the hidden record
        end;
      end loop;
      if moved + kept > 0 then insert into ek_out(step, entity, result) values ('دمج', m.dup || ' ← ' || m.keep, fk.tab || '.' || fk.col || ': اتنقل ' || moved || case when kept > 0 then ' · فضل على السجل المخفي ' || kept else '' end); end if;
    end loop;
    update public.contracting_entities set entity_kind = 'closed', kind_before_close = 'direct_discount', merged_into = e where id = d;
    update public.contracting_entities set entity_aliases = array(select distinct x from unnest(entity_aliases || m.dup) x) where id = e;
    insert into public.contracting_entity_activities(entity_id, activity_type, summary) values (e, 'status_change', 'اتدمج فيها السجل «' || m.dup || '» — ' || why), (d, 'status_change', 'اتدمج في «' || m.keep || '» واتخفى — ' || why);
  end loop;

  -- 2) the kind of every existing entity, and the percent from its own contract
  for p in select * from ek_plan loop
    e := pg_temp.ek_find(p.name);
    update public.contracting_entities set entity_kind = p.kind, entity_type = coalesce(p.type, entity_type), kind_before_close = case when p.kind = 'closed' then 'direct_discount' end where id = e;
    st := null; c := null;
    if p.term = 'contract' then
      select k.discount_percent pct, k.status, k.start_date, k.end_date into c from public.contracting_entity_contracts k
       where k.entity_id = e and k.status in ('active', 'negotiating') order by (k.status = 'active') desc, k.start_date desc, k.id limit 1;
      if c.pct > 0 and c.pct <= 50 then
        st := case when c.status = 'active' then 'active' else 'pending' end;
        insert into clinic_reception.entity_discount_terms(entity_id, percent, valid_from, valid_to, status, source, notes, decided_at, decision_note)
        values (e, c.pct, coalesce(c.start_date, t), c.end_date, st, 'plan-2026-12-21', 'من العقد الحالي', case when st = 'active' then now() end, case when st = 'active' then why end);
      end if;
    elsif p.term in ('active', 'pending') then
      st := p.term;
      insert into clinic_reception.entity_discount_terms(entity_id, percent, valid_from, status, source, notes, decided_at, decision_note)
      values (e, p.percent, t, st, 'plan-2026-12-21', why, case when st = 'active' then now() end, case when st = 'active' then why end);
      c := null;
    end if;
    insert into public.contracting_entity_activities(entity_id, activity_type, summary) values (e, 'status_change', 'النوع بقى «' ||
      case p.kind when 'contracted' then 'جهة تعاقد' when 'direct_discount' then 'خصم مباشر' when 'discount_card' then 'كارت خصم' when 'cashback_partner' then 'شريك بكاش باك' else 'مقفولة' end || '» — ' || why);
    insert into ek_out(step, entity, result) select 'نوع', p.name, p.kind || coalesce(' · ' || p.type, '')
      || case when p.term is null then '' when st is null then ' · من غير نسبة (العقد 0٪)' else ' · ' || (select trim(to_char(x.percent, 'FM990.##')) || '٪ · ' || case x.status when 'active' then 'شغال' else 'مستني اعتماد' end || ' · ' || x.valid_from || ' – ' || coalesce(x.valid_to::text, '…')
            || case when x.valid_to < t then ' · تاريخه عدّى' else '' end from clinic_reception.entity_discount_terms x where x.entity_id = e and x.status in ('active', 'pending')) end;
  end loop;

  -- 3) نقابة التجاريين (AMIS): opens on «كاش بخصم الجهة»; consultation 50 %, everything else 30 % (owner's last word 2026-12-21)
  e := pg_temp.ek_find('نقابة التجاريين (AMIS)');
  update public.contracting_entities set reception_default_mode = 'entity_cash' where id = e;
  insert into clinic_reception.entity_discount_terms(entity_id, scope, percent, valid_from, status, source, notes, decided_at, decision_note)
  values (e, 'consultation', 50, t, 'active', 'plan-2026-12-21', 'الكشف', now(), why), (e, 'other', 30, t, 'active', 'plan-2026-12-21', 'باقي الخدمات', now(), why);
  insert into ek_out(step, entity, result) values ('نسبة', 'نقابة التجاريين (AMIS)', 'الكشف 50٪ · باقي الخدمات 30٪ · الأساسي كاش بخصم الجهة');

  -- 4) the new entities from د. دينا's file, for 2027
  for nw in select * from ek_new loop
    insert into public.contracting_entities(name, entity_type, category, entity_kind) values (nw.name, nw.type, 'cash', 'direct_discount') returning id into e;
    insert into clinic_reception.entity_discount_terms(entity_id, percent, valid_from, valid_to, status, source, notes, decided_at, decision_note)
    values (e, nw.percent, '2027-01-01', '2027-12-31', nw.status, 'plan-2026-12-21', 'من ملف د. دينا (قايمة سونو 2026)', case when nw.status = 'active' then now() end, case when nw.status = 'active' then why end);
    insert into public.contracting_entity_activities(entity_id, activity_type, summary) values (e, 'status_change', 'اتضافت خصم مباشر — ' || why);
    insert into ek_out(step, entity, result) values ('جديدة', nw.name, nw.type || ' · ' || nw.percent || '٪ · 2027-01-01 – 2027-12-31 · ' || case nw.status when 'active' then 'شغال' else 'مستني اعتماد' end);
  end loop;
end $data$;

insert into ek_out(step, entity, result)
  select 'مش في الخطة', name, 'من غير نوع — مش هتظهر للاستقبال' from public.contracting_entities where entity_kind is null order by name;
insert into ek_out(step, entity, result)
  select 'عقد مش شغال', e.name, 'الموافقة / الكوبون مقفولين لحد ما العقد يتفعّل من شاشة العقود · ' || coalesce((select string_agg(c.status, '، ' order by c.status) from public.contracting_entity_contracts c where c.entity_id = e.id), 'مفيش عقد')
    from public.contracting_entities e where e.entity_kind = 'contracted'
     and not exists (select 1 from public.contracting_entity_contracts c where c.entity_id = e.id and c.status = 'active') order by e.name;
insert into ek_out(step, entity, result)
  select case when bool_and(ok) then '999 all checks' else '999 FAILED' end, null, string_agg(chk || '=' || coalesce(ok::text, 'null'), ' · ') from (
    select 'no entity deleted, 9 added' chk, (select count(*) from public.contracting_entities) = b.entities + 9 ok from ek_before b
    union all select 'contracts untouched', (select count(*) = b.contracts and md5(coalesce(string_agg(id::text || status || discount_percent || cashback_percent, '|' order by id), '')) = b.contracts_md5 from public.contracting_entity_contracts) from ek_before b
    union all select 'patient links kept', (select count(*) from public.contract_patient_links) = b.links from ek_before b
    union all select 'no booking marked', (select count(*) from clinic_reception.appointments where payer_mode is not null) = b.marked from ek_before b
    union all select '2 merged and hidden', (select count(*) = 2 from public.contracting_entities where merged_into is not null and entity_kind = 'closed')
    union all select 'nothing left on a merged contract', not exists (select 1 from public.contracting_entity_contracts c join public.contracting_entities e on e.id = c.entity_id where e.merged_into is not null)
    union all select 'counts by kind', (select jsonb_object_agg(entity_kind, n) = '{"contracted":14,"direct_discount":32,"discount_card":2,"cashback_partner":1,"closed":3}'::jsonb
                                          from (select entity_kind, count(*) n from public.contracting_entities where entity_kind is not null group by 1) k)) q;
select n, step, entity, result from ek_out order by n;
rollback;   -- the owner's word → commit
