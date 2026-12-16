-- DRY-RUN: one transaction ending in ROLLBACK — changes nothing. Shows both physio doctors, the link and the next 7 days.
begin;
set local lock_timeout = '5s';
-- Owner 2026-12-16 (typed in main chat 9): «اربط أحمد صابر بدكتور العلاج الطبيعي». Ahmed Saber = clinic_people.people
-- ac1dd517-3392-4e0d-b0c7-b998bf1a996f (assistant to the physiotherapy doctor). Exactly what HR does in his file → «مواعيد العمل» →
-- «نوع الوردية» → «حسب تواجد الطبيب»: public.hr_day_shift('flex_save', …) called AS THE OWNER (signed in inside the transaction),
-- providers = BOTH physio doctors (owner «الاتنين، د. سما ود. يحيى»: د.سما نبيل عارف 21b1d972…, د.يحي زكريا 889bb942…), before 30 min / after 30 min, from today.
-- The weekly rows (person_shifts) are left as they are, as the UI does: on a day with a doctor shift that shift wins; a day without
-- the doctor = no shift, not absent (fixed salary, owner 2026-11-27). Refuses unless both are active live providers.
create temp table ah_out(n serial, part text, detail text) on commit drop;
do $a$
declare pid uuid := 'ac1dd517-3392-4e0d-b0c7-b998bf1a996f'; owner_uid uuid; provs uuid[]; n int; res jsonb;
begin
  if not exists (select 1 from clinic_people.people where id = pid and status <> 'ended' and kind <> 'doctor') then raise exception 'Ahmed Saber file not found / ended'; end if;
  -- owner 2026-12-16: «الاتنين، د. سما ود. يحيى» — both physio doctors, pinned by id
  provs := array['21b1d972-f9ba-4153-9d8c-026323edf25b', '889bb942-5625-43a5-ac10-566a55b06c76']::uuid[];
  select count(*) into n from clinic_reception.providers pv join clinic_reception.workspaces w on w.id = pv.workspace_id and w.mode = 'live'
   where pv.active and pv.id = any(provs);
  insert into ah_out(part, detail) select 'PROVIDER', pv.name || ' — ' || coalesce(pv.department, '') || ' — ' || pv.id from clinic_reception.providers pv where pv.id = any(provs) order by pv.name;
  if n <> 2 then raise exception 'both physio doctors must be active providers of the live reception workspace, found %', n; end if;
  insert into ah_out(part, detail) select 'BEFORE_LINKS', count(*)::text from clinic_people.flex_links where person_id = pid;
  select a.user_id into owner_uid from public.admins a where a.id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92' and a.active;
  if owner_uid is null then raise exception 'owner login not found'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', owner_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', owner_uid::text, true);
  res := public.hr_day_shift('flex_save', jsonb_build_object('person_id', pid, 'provider_ids', to_jsonb(provs), 'before_min', 30, 'after_min', 30));
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into ah_out(part, detail) values ('FLEX_SAVE', res::text);
  insert into ah_out(part, detail) select 'LINK', row(l.provider_ids, l.before_min, l.after_min, l.split_gap_min, l.grace_minutes, l.valid_from, l.valid_to)::text
    from clinic_people.flex_links l where l.person_id = pid order by l.valid_from;
  insert into ah_out(part, detail)
  select 'NEXT_7_DAYS', d.day || ' ' || coalesce(string_agg(to_char(s.start_at at time zone 'Africa/Cairo', 'HH24:MI') || '-' || to_char(s.end_at at time zone 'Africa/Cairo', 'HH24:MI') || case when s.active then '' else ' (ملغي)' end, ', ' order by s.period), 'مفيش دكتور = مفيش وردية')
    from generate_series((now() at time zone 'Africa/Cairo')::date, (now() at time zone 'Africa/Cairo')::date + 6, interval '1 day') d(day)
    left join clinic_people.day_shifts s on s.person_id = pid and s.day = d.day::date and s.source = 'doctor'
   group by d.day order by d.day;
end $a$;
select n, part, detail from ah_out order by n;
rollback;
