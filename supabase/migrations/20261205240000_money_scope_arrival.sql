-- «فصل الأرقام المالية» — «التحصيل عند الوصول» without amounts for money-free roles (owner 2026-12-04).
-- Owner, on the customer-service question: proposal «يشوف المبلغ في الباقي يتأجل بس، ويتخفى في التحصيل عند الوصول» → «موافق».
--   * public.clinic_reception_owed («الباقي يتأجل»): UNCHANGED — customer service follows those patients and sees the amount.
--   * public.clinic_reception_arrival («التحصيل عند الوصول», 20261205100000): for public.money_scope() = 'none' (customer service,
--     nursing, sono doctor, doctor assistant … — no finance / reception role) the 'due' and 'board' answers carry no amount:
--       due  : to_collect / paid / credit dropped, lines[].gross / lines[].patient dropped; adds has_due (to_collect > 0).
--       board: rows[].to_collect dropped (state 'paid' / 'pay_later' / 'waiting' is kept — it is not an amount).
--     Both add money_hidden: true. 'pay_later' and every 'all' / 'reception' caller get exactly what they got before.
--   The screens already never open these windows for those roles (arrival-collect.js canCollect()); this closes the server answer.
-- Rename-wrap: the live body is kept as clinic_reception.arrival_before_money_scope — FUTURE EDITS OF «التحصيل عند الوصول» GO THERE
-- (a create or replace of public.clinic_reception_arrival would drop the hiding).
-- Needs PR1 (public.money_scope(), live) and 20261205100000 (live). Independent of the other money-separation PRs.
-- Rollback: supabase/rollbacks/20261205240000_money_scope_arrival.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام PR1 (money_scope) الأول'; end if;
  if to_regprocedure('public.clinic_reception_arrival(uuid,text,jsonb)') is null then raise exception 'طبّق 20261205100000 (التحصيل عند الوصول) الأول'; end if;
  if to_regprocedure('clinic_reception.arrival_before_money_scope(uuid,text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter function public.clinic_reception_arrival(uuid, text, jsonb) rename to arrival_before_money_scope;
alter function public.arrival_before_money_scope(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.arrival_before_money_scope(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_arrival(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  r := clinic_reception.arrival_before_money_scope(p_workspace, p_action, p_payload);   -- access check first, unchanged
  if p_action not in ('due', 'board') or jsonb_typeof(r) is distinct from 'object' or public.money_scope() <> 'none' then return r; end if;
  if p_action = 'board' then
    return r || jsonb_build_object('money_hidden', true, 'rows', coalesce((
      select jsonb_agg((x - 'to_collect') || jsonb_build_object('money_hidden', true) order by o)
        from jsonb_array_elements(coalesce(r->'rows', '[]'::jsonb)) with ordinality t(x, o)), '[]'::jsonb));
  end if;
  return (r - 'to_collect' - 'paid' - 'credit')
         || jsonb_build_object('has_due', coalesce((r->>'to_collect')::numeric, 0) > 0, 'money_hidden', true)
         || case when jsonb_typeof(r->'lines') = 'array' then jsonb_build_object('lines', coalesce((
              select jsonb_agg(l - 'gross' - 'patient' order by o) from jsonb_array_elements(r->'lines') with ordinality t(l, o)), '[]'::jsonb))
            else '{}'::jsonb end;
end $$;
revoke all on function public.clinic_reception_arrival(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_arrival(uuid, text, jsonb) to authenticated;
commit;
