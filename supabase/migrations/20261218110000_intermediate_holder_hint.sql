-- «سلّم كاش لزميل» — which Mariam? (owner bug 2026-12-18, via main 10): two staff named «مريم»; cashiers handed the end-of-shift cash to the
-- reception Mariam because the accountant Mariam (the intermediate treasury «خزنة مريم — الحسابات») had no open shift and was simply not
-- in the list. This adds ONE read-only function any signed-in staff member can call: the active intermediate register's name, its
-- holder's name and whether its shift is open — so the screen can say «… لازم تفتح ورديتها الأول» instead of hiding her.
-- No money, no ids of shifts, no write. Rollback: supabase/rollbacks/20261218110000_intermediate_holder_hint.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.clinic_finance_intermediate_holder()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.intermediate_registers') is null then raise exception 'طبّق الخزينة الوسيطة أولًا'; end if;
end $$;

create function public.clinic_finance_intermediate_holder() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  return (select jsonb_build_object('register', r.name, 'holder', a.name,
                   'open', exists (select 1 from clinic_finance.shifts s where s.register_id = r.id and s.status = 'open' and s.ended_at is null and not s.is_main))
            from clinic_finance.intermediate_registers i join clinic_finance.registers r on r.id = i.register_id
            left join public.admins a on a.id = r.assigned_to
           where i.active order by i.created_at limit 1);
end $$;
revoke all on function public.clinic_finance_intermediate_holder() from public, anon;
grant execute on function public.clinic_finance_intermediate_holder() to authenticated;

commit;
