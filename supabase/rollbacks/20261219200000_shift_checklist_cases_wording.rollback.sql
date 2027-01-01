-- Rollback of 20261219200000_shift_checklist_cases_wording — puts shift_checklist_eval back as 20261218910000 left it ('cases'
-- answered by shift_checklist_eval_p1 with the old sub-line). The task title is NOT renamed back: «تسجيل وصول المرضى» was set on
-- live by hand on the owner's word before this file; to undo it as well, a manager renames it in «تعديل القوائم».
begin;
create or replace function public.shift_checklist_eval(p_source text, p_day date, p_admin uuid) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare c jsonb; n int; s int;
begin
  if p_source <> 'promo' then return public.shift_checklist_eval_p1(p_source, p_day, p_admin); end if;
  c := public.promo_counts(p_day); n := (c->>'n')::int; s := (c->>'sent')::int;
  return jsonb_build_object('done', n = 0 or s >= n,
    'sub', case when n = 0 then 'لا توجد أرقام في قائمة اليوم'
                when not (c->>'ready')::boolean and s < n then 'نص الرسالة لم يكتمل بعد'
                else s || ' من ' || n || ' رسالة اليوم' end);
end $$;
revoke all on function public.shift_checklist_eval(text, date, uuid) from public, anon, authenticated;
commit;
