-- Dr Dalia Saeed (EMP-000036) bookable in «الاسنان» (owner relay 2026-12-16 «ممكن نضيف دكتور داليا سعيد في تخصص الاسنان»).
-- The normal provider path for a doctor serving a second department is clinic_reception.provider_departments (an EXTRA
-- department; the booking picker, the order / execution gates and provider_serves_code all read it). Her HOME department stays
-- «الجلدية والتجميل» — nothing is dropped (she has laser scope rows there, owner rule 2026-11-25 «… وفي الجلدية ليزر فقط»).
-- Applies to the live row c51b2a21-becb-4c11-908a-54e1bd0accec and the training twin 8cf14a30… (doctor_key EMP-000036 in a training
-- workspace). The dental department text is taken from that workspace's own active dental services (norm_ar = 'الاسنان').
-- NOT done here (decisions for the owner, see the check file): the 2026-11-25 «تقويم فقط» restriction / ortho scope rows
-- (supabase/ops/20261126050000_dalia_ortho_scopes.sql), and her dental doctor shares (doctor_agreements / doctor_contracts) — none invented.
-- DRY-RUN by default: ends with ROLLBACK (every check and the after-state still print). To apply, replace the last ROLLBACK with COMMIT.
-- Rollback: docs/ops/2026-12-16-dalia-dental.rollback.sql
begin;
create temp table dalia_dent(provider_id uuid primary key, workspace_id uuid, mode text, dental text, added boolean) on commit drop;
do $$
declare r record; dent text; n int; live_n int := 0; twin_n int := 0;
begin
  for r in select p.id, p.workspace_id, w.mode, coalesce((to_jsonb(w)->>'training')::boolean, false) training, p.department
             from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
            where p.doctor_key = 'EMP-000036' and p.active and (p.id = 'c51b2a21-becb-4c11-908a-54e1bd0accec' or p.id::text like '8cf14a30%')
  loop
    if clinic_reception.norm_ar(r.department) = 'الاسنان' then raise exception 'provider % already has الاسنان as home department', r.id; end if;
    select s.department into dent from clinic_reception.services s
     where s.workspace_id = r.workspace_id and s.active and clinic_reception.norm_ar(s.department) = 'الاسنان'
     group by s.department order by count(*) desc limit 1;
    if dent is null then raise exception 'no active dental services in workspace % — cannot add the department', r.workspace_id; end if;
    insert into clinic_reception.provider_departments(provider_id, department) values (r.id, dent) on conflict do nothing;
    get diagnostics n = row_count;
    insert into dalia_dent values (r.id, r.workspace_id, r.mode, dent, n = 1);
    if r.id = 'c51b2a21-becb-4c11-908a-54e1bd0accec' then live_n := live_n + 1; elsif r.training then twin_n := twin_n + 1; end if;
  end loop;
  if live_n <> 1 then raise exception 'expected the live row c51b2a21 (active, EMP-000036) — found %', live_n; end if;
  if twin_n <> 1 then raise notice 'training twin 8cf14a30 not found / not in a training workspace — only the live row changed'; end if;
  -- verify: dental is now one of her departments, the home department is unchanged, and a basic dental service is served
  for r in select * from dalia_dent loop
    if not exists (select 1 from clinic_reception.provider_departments pd where pd.provider_id = r.provider_id and pd.department = r.dental) then
      raise exception 'verify: % has no % row', r.provider_id, r.dental; end if;
    if clinic_reception.norm_ar((select department from clinic_reception.providers where id = r.provider_id)) = 'الاسنان' then
      raise exception 'verify: home department changed for %', r.provider_id; end if;
  end loop;
end $$;
-- after-state 1: rows added (added = false → it was already there)
select provider_id, mode, dental, added from dalia_dent order by mode;
-- after-state 2: per dental service of the live workspace — does she serve it now (basic / ortho-restricted / open)?
select s.code, s.name, clinic_reception.is_basic_service(s.department, s.name) basic,
       clinic_reception.provider_serves_code('c51b2a21-becb-4c11-908a-54e1bd0accec', s.department, s.code, null) she_serves,
       exists (select 1 from clinic_reception.doctor_agreements a where a.provider_id = 'c51b2a21-becb-4c11-908a-54e1bd0accec' and a.service_code = s.code and a.status = 'active'
                and current_date between a.valid_from and a.valid_to) has_active_agreement
  from clinic_reception.services s join clinic_reception.providers p on p.id = 'c51b2a21-becb-4c11-908a-54e1bd0accec'
 where s.workspace_id = p.workspace_id and s.active and not coalesce(s.placeholder, false) and clinic_reception.norm_ar(s.department) = 'الاسنان'
 order by she_serves desc, has_active_agreement, s.name;
-- after-state 3: is «الاسنان» in her restricted list? (yes → only her scope rows + basics are served there)
select r.department, r.note from clinic_reception.provider_restricted_departments_set r where r.provider_id = 'c51b2a21-becb-4c11-908a-54e1bd0accec';
rollback;
