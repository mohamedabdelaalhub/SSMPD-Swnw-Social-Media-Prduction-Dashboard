-- APPLY (one transaction, COMMIT). Owner 2026-12-15 weekly sheets; answers typed in main chat 9: «تبدأ اليوم، ومحمود عبدالباري، وسمر
-- الأربعاء ٤ العصر، وطبّق» + «10 ص لحد 12 بالليل (14 ساعة متواصلة)» + «المواعيد القديمة بتتقفل عند البدء» → from 2026-12-15, sheet-1
-- محمود = محمود عبدالباري (EMP-000008), سمر Wednesday 16:00-00:00, 10ص-12ص = 10:00-00:00. Refuses a start date in the past. Backup + rollback:
-- the clinic_people.audit row 'shift_schedule_bulk' / hr-weekly-schedules-2026-12-15.rollback.sql.
begin;
set local lock_timeout = '5s';
create temp table ws_cfg(dry boolean, from_d date, mahmoud1 text[], samar_wed time, pending text[]) on commit drop;
insert into ws_cfg values (false, '2026-12-15', array['محمود','عبدالباري'], '16:00', array[]::text[]);
-- Owner 2026-12-15 (typed in main chat 9): «دي مواعيد عمل الموظفين الجديدة عايزك تعدلها وتضيفها علي الداشبورد» — 3 weekly sheets.
-- Same rules as the HR button «حفظ الجدول» (hr_shifts_command 'schedule_save'), for each listed person, from ws_cfg.from_d (owner: «تبدأ اليوم» = 2026-12-15):
--   * the schedule valid on FROM-1 is CLOSED at FROM-1 (kept as history, not deleted);
--   * a schedule that would only start on/after FROM is replaced (kept in the audit backup);
--   * 7 new rows (Sun..Sat) from FROM, empty template = day off;
--   * shift templates are reused by exact start/end time (active), otherwise created («10ص - 12ص» style names).
-- Every person is resolved by name tokens among active, non-doctor HR files; anything not resolved to exactly ONE file stops the
-- whole change. One clinic_people.audit row per run holds the full backup (closed rows with their old valid_to, replaced rows,
-- inserted row ids, created templates) — supabase/activation/hr-weekly-schedules-2026-12-15.rollback.sql reverses it exactly.
create temp table ws_err(msg text) on commit drop;
create temp table ws_sheet(label text, tokens text[], dow smallint, st time, en time) on commit drop;   -- st null = day off
-- dow: 0 Sun, 1 Mon, 2 Tue, 3 Wed, 4 Thu, 5 Fri, 6 Sat
insert into ws_sheet values
-- SHEET 1
('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 6,'10:00','00:00'),('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 0,'10:00','00:00'),('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 1,'10:00','00:00'),
('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 2,null,null),('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 3,null,null),('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 4,null,null),('محمود (جدول 1)', (select mahmoud1 from ws_cfg), 5,'10:00','00:00'),
('وضاحة', array['وضاح'], 6,'10:00','18:00'),('وضاحة', array['وضاح'], 0,null,null),('وضاحة', array['وضاح'], 1,'10:00','18:00'),('وضاحة', array['وضاح'], 2,'10:00','16:00'),
('وضاحة', array['وضاح'], 3,'10:00','00:00'),('وضاحة', array['وضاح'], 4,'10:00','16:00'),('وضاحة', array['وضاح'], 5,'10:00','18:00'),
('شهد', array['شهد'], 6,'16:00','00:00'),('شهد', array['شهد'], 0,'10:00','00:00'),('شهد', array['شهد'], 1,'16:00','00:00'),('شهد', array['شهد'], 2,'16:00','00:00'),
('شهد', array['شهد'], 3,null,null),('شهد', array['شهد'], 4,'16:00','00:00'),('شهد', array['شهد'], 5,'16:00','00:00'),
('أحمد علاء', array['احمد','علاء'], 6,null,null),('أحمد علاء', array['احمد','علاء'], 0,null,null),('أحمد علاء', array['احمد','علاء'], 1,'18:00','00:00'),
('أحمد علاء', array['احمد','علاء'], 2,'10:00','00:00'),('أحمد علاء', array['احمد','علاء'], 3,'10:00','00:00'),('أحمد علاء', array['احمد','علاء'], 4,'10:00','00:00'),('أحمد علاء', array['احمد','علاء'], 5,null,null),
-- SHEET 2
('محمود عبد العال', array['محمود','عبد','العال'], 6,'16:00','00:00'),('محمود عبد العال', array['محمود','عبد','العال'], 0,null,null),('محمود عبد العال', array['محمود','عبد','العال'], 1,'16:00','00:00'),
('محمود عبد العال', array['محمود','عبد','العال'], 2,null,null),('محمود عبد العال', array['محمود','عبد','العال'], 3,'16:00','00:00'),('محمود عبد العال', array['محمود','عبد','العال'], 4,null,null),('محمود عبد العال', array['محمود','عبد','العال'], 5,null,null),
('مريم هشام', array['مريم','هشام'], 6,'16:00','00:00'),('مريم هشام', array['مريم','هشام'], 0,'16:00','00:00'),('مريم هشام', array['مريم','هشام'], 1,'16:00','00:00'),
('مريم هشام', array['مريم','هشام'], 2,null,null),('مريم هشام', array['مريم','هشام'], 3,'16:00','00:00'),('مريم هشام', array['مريم','هشام'], 4,'16:00','00:00'),('مريم هشام', array['مريم','هشام'], 5,null,null),
('شروق شلتوت', array['شروق','شلتوت'], 6,'15:00','22:00'),('شروق شلتوت', array['شروق','شلتوت'], 0,'15:00','22:00'),('شروق شلتوت', array['شروق','شلتوت'], 1,null,null),
('شروق شلتوت', array['شروق','شلتوت'], 2,'15:00','22:00'),('شروق شلتوت', array['شروق','شلتوت'], 3,'15:00','22:00'),('شروق شلتوت', array['شروق','شلتوت'], 4,null,null),('شروق شلتوت', array['شروق','شلتوت'], 5,'15:00','22:00'),
-- SHEET 3 (سمر Wednesday written «4ص-12ص» → start = ws_cfg.samar_wed)
('سمر', array['سمر'], 6,null,null),('سمر', array['سمر'], 0,'16:00','00:00'),('سمر', array['سمر'], 1,'16:00','00:00'),('سمر', array['سمر'], 2,'10:00','18:00'),
('سمر', array['سمر'], 3,(select samar_wed from ws_cfg),'00:00'),('سمر', array['سمر'], 4,'16:00','00:00'),('سمر', array['سمر'], 5,'10:00','18:00'),
('مازن', array['مازن'], 6,'10:00','18:00'),('مازن', array['مازن'], 0,null,null),('مازن', array['مازن'], 1,'16:00','00:00'),('مازن', array['مازن'], 2,'16:00','00:00'),
('مازن', array['مازن'], 3,'10:00','18:00'),('مازن', array['مازن'], 4,'10:00','18:00'),('مازن', array['مازن'], 5,'16:00','00:00'),
('زينة', array['زينه'], 6,'16:00','00:00'),('زينة', array['زينه'], 0,'16:00','00:00'),('زينة', array['زينه'], 1,null,null),('زينة', array['زينه'], 2,'16:00','00:00'),
('زينة', array['زينه'], 3,'16:00','00:00'),('زينة', array['زينه'], 4,'16:00','00:00'),('زينة', array['زينه'], 5,'16:00','00:00'),
('منار', array['منار'], 6,'10:00','18:00'),('منار', array['منار'], 0,'10:00','18:00'),('منار', array['منار'], 1,'10:00','18:00'),('منار', array['منار'], 2,'10:00','18:00'),
('منار', array['منار'], 3,'10:00','18:00'),('منار', array['منار'], 4,'10:00','18:00'),('منار', array['منار'], 5,null,null);

create function pg_temp.ws_norm(t text) returns text language sql immutable as $f$
  select regexp_replace(translate(coalesce(t, ''), 'أإآةىٱ', 'اااهيا'), '[ً-ْـ]', '', 'g') $f$;
-- who each label is (active, not ended, not doctor; every token inside the normalized full name)
create temp table ws_who on commit drop as
  select l.label, count(p.id) as matches, (array_agg(p.id order by p.code))[1] as person_id,
         string_agg(p.code || ' ' || p.full_name || ' (' || coalesce(nullif(p.department, ''), '—') || ')', ' | ' order by p.code) as candidates
    from (select distinct label, tokens from ws_sheet) l
    left join clinic_people.people p on p.status <> 'ended' and p.kind <> 'doctor'
      and (select bool_and(pg_temp.ws_norm(p.full_name) like '%' || pg_temp.ws_norm(tk) || '%') from unnest(l.tokens) tk)
   group by l.label;
select 'WHO' as part, label, matches, candidates from ws_who order by label;
select 'STAFF' as part, p.code, p.full_name, p.department, p.job_title from clinic_people.people p where p.status <> 'ended' and p.kind <> 'doctor' order by p.full_name;
-- flex-linked people: a doctor-based shift wins over the weekly one on doctor days (report only)
select 'FLEX' as part, w.label, f.* from ws_who w join clinic_people.flex_links f on f.person_id = w.person_id
 where w.matches = 1 and (f.valid_to is null or f.valid_to >= (select from_d from ws_cfg));
-- what is valid today / from FROM, before the change
select 'BEFORE' as part, w.label, s.dow, t.name as template, t.start_time, t.end_time, s.valid_from, s.valid_to
  from ws_who w join clinic_people.person_shifts s on s.person_id = w.person_id left join clinic_people.shift_templates t on t.id = s.template_id
 where w.matches = 1 and (s.valid_to is null or s.valid_to >= (now() at time zone 'Africa/Cairo')::date) order by w.label, s.valid_from, s.dow;

do $w$
declare me uuid := 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'; from_d date := (select from_d from ws_cfg); bad text; r record; tid uuid; dry boolean := (select dry from ws_cfg);
  made_t jsonb := '[]'; closed jsonb := '[]'; replaced jsonb := '[]'; ins jsonb := '[]'; nid bigint;
begin
 begin
  if not dry and (select bool_or(true) from ws_cfg c, unnest(c.pending) v where v like 'ASK_OWNER%') then
    raise exception 'owner answers still missing: %', (select pending from ws_cfg); end if;
  if from_d < (now() at time zone 'Africa/Cairo')::date then raise exception 'FROM % is in the past', from_d; end if;
  select string_agg(label || ' → ' || matches || ' files' || coalesce(': ' || candidates, ''), E'\n') into bad from ws_who where matches <> 1;
  if bad is not null then raise exception E'names not resolved to exactly one HR file — owner must say who:\n%', bad; end if;
  if (select count(distinct person_id) from ws_who) <> (select count(*) from ws_who) then raise exception 'two labels resolved to the same person'; end if;
  if (select count(*) from ws_sheet) <> 7 * (select count(*) from ws_who) then raise exception 'every person needs exactly 7 days'; end if;
  perform 1 from clinic_people.person_shifts where person_id in (select person_id from ws_who) for update;
  -- templates by exact time
  for r in select distinct st, en from ws_sheet where st is not null loop
    select id into tid from clinic_people.shift_templates where start_time = r.st and end_time = r.en and active order by created_at limit 1;
    if tid is null then
      insert into clinic_people.shift_templates(name, start_time, end_time, created_by)
      values ('جدول ' || to_char(r.st, 'HH24:MI') || '-' || to_char(r.en, 'HH24:MI'), r.st, r.en, me) returning id into tid;
      made_t := made_t || jsonb_build_array(tid);
    end if;
  end loop;
  for r in select * from ws_who loop
    select coalesce(jsonb_agg(jsonb_build_object('id', id, 'valid_to', valid_to)), '[]') into bad from clinic_people.person_shifts
     where person_id = r.person_id and valid_from < from_d and (valid_to is null or valid_to >= from_d);
    closed := closed || bad::jsonb;
    update clinic_people.person_shifts set valid_to = from_d - 1 where person_id = r.person_id and valid_from < from_d and (valid_to is null or valid_to >= from_d);
    select coalesce(jsonb_agg(to_jsonb(s)), '[]') into bad from clinic_people.person_shifts s where person_id = r.person_id and valid_from >= from_d;
    replaced := replaced || bad::jsonb;
    delete from clinic_people.person_shifts where person_id = r.person_id and valid_from >= from_d;
    insert into clinic_people.person_shifts(person_id, dow, template_id, valid_from, created_by)
    select r.person_id, x.dow, (select id from clinic_people.shift_templates t where t.start_time = x.st and t.end_time = x.en and t.active order by t.created_at limit 1), from_d, me
      from ws_sheet x where x.label = r.label;
    ins := ins || coalesce((select jsonb_agg(id) from clinic_people.person_shifts where person_id = r.person_id and valid_from = from_d), '[]');
  end loop;
  insert into clinic_people.audit(actor_id, action, record_id, before_data, after_data)
  values (me, 'shift_schedule_bulk', me, jsonb_build_object('closed', closed, 'replaced', replaced),
          jsonb_build_object('source', 'owner 2026-12-15 weekly sheets', 'from', from_d, 'inserted', ins, 'templates_created', made_t,
            'people', (select jsonb_agg(jsonb_build_object('label', label, 'person_id', person_id)) from ws_who)));
 exception when others then
  if dry then insert into ws_err values (sqlerrm); else raise; end if;
 end;
end $w$;
select 'ERROR' as part, msg from ws_err;
select 'AFTER' as part, w.label, s.dow, t.name as template, t.start_time, t.end_time, s.valid_from
  from ws_who w join clinic_people.person_shifts s on s.person_id = w.person_id and s.valid_from = (select from_d from ws_cfg)
  left join clinic_people.shift_templates t on t.id = s.template_id order by w.label, s.dow;

commit;
