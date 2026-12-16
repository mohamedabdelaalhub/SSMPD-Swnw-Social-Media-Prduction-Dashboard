-- Training twin of Dr Dalia Saeed (EMP-000036, row 8cf14a30… in a TRAINING workspace) — mirror the live row c51b2a21: the extra
-- department «الاسنان» (as written in the twin's own services), the restriction list and her scope codes. Training only: the
-- script refuses unless the target row's workspace is a training space. Live is NOT touched (live already has all of this —
-- main 9 check 2026-12-16). DRY-RUN by default (ends with ROLLBACK); replace it with COMMIT to apply.
-- Rollback: delete the rows it prints as added (provider_departments / provider_restricted_departments_set / provider_service_scopes
-- of the twin) — training data only, nothing else references them.
begin;
create temp table twin_added(what text, value text) on commit drop;
do $$
declare live uuid := 'c51b2a21-becb-4c11-908a-54e1bd0accec'; tw uuid; tws uuid; dent text; n int;
begin
  select p.id, p.workspace_id into tw, tws from clinic_reception.providers p join clinic_reception.workspaces w on w.id = p.workspace_id
   where p.id::text like '8cf14a30%' and p.doctor_key = 'EMP-000036' and coalesce((to_jsonb(w)->>'training')::boolean, false);
  if tw is null then raise exception 'training twin 8cf14a30 (EMP-000036 in a training workspace) not found — nothing done'; end if;
  select s.department into dent from clinic_reception.services s where s.workspace_id = tws and s.active and clinic_reception.norm_ar(s.department) = 'الاسنان'
   group by s.department order by count(*) desc limit 1;
  if dent is null then raise exception 'no dental services in the training workspace'; end if;
  insert into clinic_reception.provider_departments(provider_id, department) values (tw, dent) on conflict do nothing;
  get diagnostics n = row_count; if n = 1 then insert into twin_added values ('provider_departments', dent); end if;
  insert into clinic_reception.provider_restricted_departments_set(provider_id, department, note)
  select tw, case when clinic_reception.norm_ar(r.department) = 'الاسنان' then dent else r.department end, coalesce(r.note, '') || ' (نسخة التجربة)'
    from clinic_reception.provider_restricted_departments_set r where r.provider_id = live
  on conflict do nothing;
  get diagnostics n = row_count; insert into twin_added values ('restricted rows', n::text);
  insert into clinic_reception.provider_service_scopes(provider_id, service_code)
  select tw, sc.service_code from clinic_reception.provider_service_scopes sc
   where sc.provider_id = live and exists (select 1 from clinic_reception.services s where s.workspace_id = tws and s.code = sc.service_code)
  on conflict do nothing;
  get diagnostics n = row_count; insert into twin_added values ('scope rows', n::text);
  -- verify: the twin now serves exactly what live serves in الاسنان
  select count(*) into n from clinic_reception.services s
   where s.workspace_id = tws and s.active and not coalesce(s.placeholder, false) and s.department = dent
     and clinic_reception.provider_serves_code(tw, s.department, s.code, null)
         <> coalesce((select clinic_reception.provider_serves_code(live, s2.department, s2.code, null) from clinic_reception.services s2
                       join clinic_reception.providers lp on lp.id = live where s2.workspace_id = lp.workspace_id and s2.code = s.code and s2.active limit 1), false);
  if n > 0 then raise notice 'twin differs from live on % dental code(s) — review the after-state', n; end if;
end $$;
select * from twin_added;
select s.code, s.name, clinic_reception.provider_serves_code(p.id, s.department, s.code, null) twin_serves
  from clinic_reception.providers p join clinic_reception.services s on s.workspace_id = p.workspace_id and s.active and clinic_reception.norm_ar(s.department) = 'الاسنان'
 where p.id::text like '8cf14a30%' and p.doctor_key = 'EMP-000036' order by twin_serves desc, s.name limit 20;
rollback;
