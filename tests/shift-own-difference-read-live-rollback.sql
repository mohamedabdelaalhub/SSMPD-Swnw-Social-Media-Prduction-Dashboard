-- Live dry-run for 20261206630000_shift_own_difference_read.sql — self-contained (body verbatim), read-only checks as a real reception
-- cashier and as the financial manager, then ROLLBACK. Manar's shift 66a69fe1 (2026-12-06): own difference 0, the −2,640 is carried from 29/11.
begin;
-- «صلّح عرض العجز القديم» (owner 2026-12-06 via main chat 7). READ-ONLY: one function for the screens that show a collection shift's
-- difference («الخزن والورديات» in reception, «للمراجعة النهاردة»). They kept showing the register's running total («الفرق −2,640») even
-- when the shift itself matched, because an older shortage was never settled. The screens now show «فرق الوردية دي» = the shift's own
-- difference (clinic_finance.shift_own_difference, 20261206300000) and, under it, the carried rest with the date of the open case it belongs to.
-- public.clinic_finance_own_differences(ids): for each id (a reception shift id or a finance shift id) → {own, case_day} where own is null
-- when it does not apply (not a collection drawer / no count yet) and case_day is the day of the latest earlier shift on the same register
-- whose own difference ≠ 0 and whose case is not settled yet. Access: the same as the shifts screens (booking_access('view')). Nothing is written.
-- Rollback: supabase/rollbacks/20261206630000_shift_own_difference_read.rollback.sql
do $$ begin
  if to_regprocedure('clinic_finance.shift_own_difference(uuid)') is null then raise exception 'طبّق 20261206300000 الأول'; end if;
  if to_regprocedure('public.clinic_finance_own_differences(uuid[])') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create function public.clinic_finance_own_differences(p_ids uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare out jsonb := '{}'::jsonb; x uuid; f uuid; s clinic_finance.shifts%rowtype; own numeric; cday date;
begin
  perform clinic_finance.booking_access('view');
  if p_ids is null then return out; end if;
  if cardinality(p_ids) > 300 then raise exception 'ورديات كتير في طلب واحد'; end if;
  foreach x in array p_ids loop
    f := coalesce((select r.finance_shift_id from clinic_reception.shifts r where r.id = x), x);
    select * into s from clinic_finance.shifts where id = f;
    if s.id is null then continue; end if;
    own := clinic_finance.shift_own_difference(f);
    select (p.opened_at at time zone 'Africa/Cairo')::date into cday
      from clinic_finance.cash_cases c join clinic_finance.shifts p on p.id = c.shift_id
     where p.register_id = s.register_id and p.opened_at < s.opened_at and c.settle_status is distinct from 'approved'
       and coalesce(clinic_finance.shift_own_difference(p.id), c.difference) <> 0
     order by p.opened_at desc limit 1;
    out := out || jsonb_build_object(x::text, jsonb_build_object('own', own, 'case_day', cday));
  end loop;
  return out;
end $$;
revoke all on function public.clinic_finance_own_differences(uuid[]) from public, anon;
grant execute on function public.clinic_finance_own_differences(uuid[]) to authenticated;
create temp table od_result(step text, ok boolean, detail text) on commit drop;
do $$
declare man_u uuid; fm_u uuid; x jsonb; sid uuid := '66a69fe1-0eb0-4772-b021-aaa6c29d1e05';
begin
  select a.user_id into man_u from public.admins a join clinic_finance.shifts s on s.cashier_id = a.id where s.id = sid;
  select user_id into fm_u from public.admins where active and role = 'financial_manager' order by created_at limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', man_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', man_u::text, true);
  begin
    x := public.clinic_finance_own_differences(array[sid]);
    insert into od_result values ('01 reception cashier: own 0, carried case day 2026-11-29', (x->sid::text->>'own')::numeric = 0 and x->sid::text->>'case_day' = '2026-11-29', x::text);
  exception when others then insert into od_result values ('01 reception cashier: own 0, carried case day 2026-11-29', false, sqlerrm); end;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', fm_u, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fm_u::text, true);
  begin
    x := public.clinic_finance_own_differences(array(select id from clinic_finance.shifts where status <> 'open' order by opened_at desc limit 50));
    insert into od_result values ('02 FM: 50 recent shifts read', jsonb_typeof(x) = 'object', (select count(*) from jsonb_object_keys(x))::text || ' shifts');
  exception when others then insert into od_result values ('02 FM: 50 recent shifts read', false, sqlerrm); end;
  perform set_config('request.jwt.claims', '{}', true); perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.clinic_finance_own_differences(array[sid]);
    insert into od_result values ('03 anonymous refused', false, 'NOT refused');
  exception when others then insert into od_result values ('03 anonymous refused', true, sqlerrm); end;
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from od_result order by step;
do $$ begin if exists (select 1 from od_result where not ok) then raise exception 'own difference read check failed'; end if; end $$;
rollback;
