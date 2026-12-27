-- 20261220040000 — «للمراجعة النهاردة» (orange button): wider audience. Owner decision 2026-12-20 (typed in the main chat, relayed by Main 10):
-- «أمناء المخازن كمان يوصلهم الأورنج وموظفي شؤون العاملين والمديرين المباشرين، زي اللي بيوافق على إجازة موظف عنده.»
-- Until now only the finance / reception reviewers saw the inbox (the base gate in clinic_reception.review_inbox_before_source_fix). Three more
-- groups now see it — NARROW: only the inventory and HR rows that the existing RPCs already let them decide, nothing else:
--   * store staff — an active storekeeper / manager of an active store (inventory_location_staff) → inv_* rows (each part keeps its own gate:
--     inventory_supply_can_manage / the transfer lanes / inventory_location_can(store, 'manager'));
--   * HR staff — clinic_people.manage() (has_hr_access) → hr_* / staff_commit rows (their own gates, maker ≠ checker);
--   * direct managers — the manager (people.manager_id) of an active employee → hr_mission / hr_overtime rows of THEIR team only
--     (clinic_people.overtime_can_review: never their own, never another team). Leave / permission requests stay HR-only, as hr_command decides.
-- Narrow mode: the base answers {visible, narrow} with empty groups; every wrapper runs as before (each part already has its own gate); the new
-- outer wrapper keeps ONLY the inventory / HR sources, drops every other group (treasury, shifts, handovers, finance and reception rows) and
-- recounts. Money on HR rows (amount, pay-rule values, settlement totals) is removed unless clinic_people.salary_visible(); inventory money
-- already follows can_see_cost / store manager. The existing audience is untouched (same answer byte for byte).
-- How: (1) read-only helper clinic_finance.inbox_narrow_member(); (2) ANCHORED patch of the base: one block inserted right before its own gate
-- «if not (fin_view or fin_review or desk or rx) then» (refused if the anchor is not there exactly once); (3) wrapper by rename
-- (old body → clinic_finance.review_inbox_before_aud6, still called first). Read-only; no data touched.
-- Rollback: supabase/rollbacks/20261220040000_inbox_audience_6.rollback.sql — Live dry-run: tests/inbox-audience-6-live-rollback.sql
begin;
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.review_inbox_before_aud6()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.review_inbox_before_hr5b()') is null then raise exception 'طبّق الدفعة 5b الأول'; end if;
  if to_regprocedure('clinic_reception.review_inbox_before_source_fix()') is null then raise exception 'أساس «للمراجعة النهاردة» غير موجود'; end if;
end $$;
-- >>> body >>>
-- who may see the narrow inbox (never raises)
create function clinic_finance.inbox_narrow_member() returns boolean
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); ok boolean := false;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then return false; end if;
  begin execute 'select clinic_people.manage()' into ok; exception when others then ok := false; end;
  if coalesce(ok, false) then return true; end if;
  begin
    execute 'select exists (select 1 from clinic_people.people p join clinic_people.people m on m.id = p.manager_id
                             where m.admin_id = $1 and m.status <> ''ended'' and p.status <> ''ended'' and p.admin_id is distinct from $1)'
      into ok using me;
  exception when others then ok := false; end;
  if coalesce(ok, false) then return true; end if;
  begin
    execute 'select exists (select 1 from public.inventory_location_staff s join public.inventory_locations l on l.id = s.location_id and l.active
                             where s.admin_id = $1 and s.responsibility in (''storekeeper'', ''manager''))'
      into ok using me;
  exception when others then ok := false; end;
  return coalesce(ok, false);
end $$;
revoke all on function clinic_finance.inbox_narrow_member() from public, anon, authenticated;

-- (2) the base: one block before its own gate
do $patch$
declare d text := pg_get_functiondef('clinic_reception.review_inbox_before_source_fix()'::regprocedure);
  a text := 'if not (fin_view or fin_review or desk or rx) then';
  b text := E'if not (fin_view or fin_review or desk or rx) and clinic_finance.inbox_narrow_member() then -- inbox_audience_6\n'
         || E'    return jsonb_build_object(''visible'', true, ''narrow'', true, ''requests'', ''[]''::jsonb, ''shifts'', ''[]''::jsonb, ''handovers'', ''[]''::jsonb,\n'
         || E'                              ''open_shifts'', ''[]''::jsonb, ''counts'', jsonb_build_object(''requests'', 0, ''total'', 0));\n'
         || E'  end if; -- inbox_audience_6 end\n  ';
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في أساس الصندوق مش موجودة مرة واحدة بالظبط'; end if;
  if position('inbox_audience_6' in d) > 0 then raise exception 'الأساس متعدّل قبل كده'; end if;
  execute replace(d, a, b || a);
end $patch$;

-- (3) the outer wrapper: narrow → inventory / HR rows only
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_aud6;
revoke all on function clinic_finance.review_inbox_before_aud6() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- inbox_audience_6 wrapper
declare r jsonb := clinic_finance.review_inbox_before_aud6(); sal boolean := false; keep jsonb; n int;
  srcs text[] := array['inv_supply', 'inv_request', 'inv_transfer', 'inv_count', 'inv_import',
                       'hr_request', 'hr_mission', 'hr_attendance', 'hr_overtime', 'hr_swap',
                       'hr_pay_adjustment', 'hr_pay_rule', 'hr_leave_return', 'hr_offboarding', 'staff_commit'];
  money text[] := array['amount', 'guaranteed_minimum', 'late_minute', 'overtime_hour', 'absence_day', 'on_him', 'to_him'];
begin
  if not coalesce((r->>'narrow')::boolean, false) then return r; end if;
  begin execute 'select clinic_people.salary_visible()' into sal; exception when others then sal := false; end;
  select coalesce(jsonb_agg(case when coalesce(sal, false) or e->>'source' like 'inv\_%' then e
                                 else (e - money) || jsonb_build_object('amount', null) end), '[]'::jsonb)
    into keep
    from jsonb_array_elements(case when jsonb_typeof(r->'requests') = 'array' then r->'requests' else '[]'::jsonb end) e
   where e->>'source' = any(srcs);
  select count(*) into n from jsonb_array_elements(keep) e where not coalesce((e->>'mine')::boolean, false);
  return jsonb_build_object('visible', true, 'narrow', true, 'can_review', false, 'requests', keep, 'shifts', '[]'::jsonb, 'handovers', '[]'::jsonb,
                            'open_shifts', '[]'::jsonb, 'counts', jsonb_build_object('requests', n, 'total', n));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
commit;
