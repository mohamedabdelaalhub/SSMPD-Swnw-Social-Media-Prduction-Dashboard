-- «مهام الشيفت» — wording fix for the 'cases' task (owner approved 2026-12-19 via main 10: the reception read «تسجيل الحالات» as
-- «I registered bookings»; the rule counts visits opened = «وصل»). Live already renamed the task by hand on the owner's word; this
-- file makes a fresh install match and changes the sub-line only — the rule itself (visits opened by the employee in a live,
-- non-training workspace on the work day) is unchanged:
--   title «تسجيل الحالات» → «تسجيل وصول المرضى» (both lists; a title a manager already changed is left alone)
--   0 → «لم يُسجَّل وصول أي مريض بعد — تُعلَّم تلقائيًا عند أول «وصل»» · n → «n مريض سُجِّل وصوله»
-- shift_checklist_eval (the wrapper from 20261218910000) now answers 'cases' itself; every other source is as before.
-- No new table. Rollback: supabase/rollbacks/20261219200000_shift_checklist_cases_wording.rollback.sql
-- Live dry-run: tests/shift-checklist-wording-live-rollback.sql
begin;
do $g$ begin
  if to_regprocedure('public.shift_checklist_eval_p1(text,date,uuid)') is null or to_regprocedure('public.promo_counts(date)') is null then
    raise exception 'طبّق 20261218900000 و20261218910000 أولًا'; end if;
end $g$;

update public.shift_checklist_tasks set title = 'تسجيل وصول المرضى', updated_at = now()
 where source = 'cases' and title = 'تسجيل الحالات';

create or replace function public.shift_checklist_eval(p_source text, p_day date, p_admin uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c jsonb; n int; s int;
begin
  if p_source = 'cases' then
    select count(*) into n from clinic_reception.visits v
      join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live' and not coalesce(w.training, false)
     where v.opened_by = p_admin and clinic_reception.business_day(v.opened_at) = p_day;
    return jsonb_build_object('done', n > 0,
      'sub', case when n > 0 then n || ' مريض سُجِّل وصوله' else 'لم يُسجَّل وصول أي مريض بعد — تُعلَّم تلقائيًا عند أول «وصل»' end);
  end if;
  if p_source <> 'promo' then return public.shift_checklist_eval_p1(p_source, p_day, p_admin); end if;
  c := public.promo_counts(p_day); n := (c->>'n')::int; s := (c->>'sent')::int;
  return jsonb_build_object('done', n = 0 or s >= n,
    'sub', case when n = 0 then 'لا توجد أرقام في قائمة اليوم'
                when not (c->>'ready')::boolean and s < n then 'نص الرسالة لم يكتمل بعد'
                else s || ' من ' || n || ' رسالة اليوم' end);
end $$;

revoke all on function public.shift_checklist_eval(text, date, uuid) from public, anon, authenticated;
commit;
