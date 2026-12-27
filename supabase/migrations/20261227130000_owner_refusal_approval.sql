-- What the owner refused is approved by the owner only (his plan of 27/12/2026, relayed by the main chat). Cash-case settlements only.
-- Fault: after he refused the settlement of a cash difference, the same settlement could be asked for again and approved by any other reviewer.
-- Now, once he refused a settlement of a case (read from the audit, so older refusals count, and reopening the case does not clear it):
--   * only his own ACCOUNT approves a settlement of that case. Every reviewer may still refuse it, and anybody who could ask may ask again;
--   * he cannot file the request himself, because the one who asks never approves: somebody else asks, he approves;
--   * the inbox and «فروق الخزينة» say so instead of showing a button that would be refused.
-- Not changed: cases he never refused, «طلب تصحيح السجلات», the platform repair, all other approvals. No data is touched and nothing is posted.
-- Rollback: supabase/rollbacks/20261227130000_owner_refusal_approval.rollback.sql — live dry-run: tests/owner-refusal-approval-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.case_owner_refusal(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.owner_override') is null or to_regclass('clinic_finance.platform_repairs') is null then raise exception 'طبّق حساب المالك (20261205270000) ورجوع فلوس المنصات (20261224460000) الأول'; end if;
end $$;

-- the owner by ACCOUNT (the one row the owner's contract approvals already use), never by role: other people are super_admin too
create function clinic_finance.is_owner_account(p_admin uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.owner_override o join public.admins a on a.id = o.admin_id where o.admin_id = p_admin and a.active and a.role = 'super_admin')
$$;
revoke all on function clinic_finance.is_owner_account(uuid) from public, anon, authenticated;

-- his last refusal of a settlement of this case, from the audit: it counts whatever happened since (asked again, reopened, another method)
create function clinic_finance.case_owner_refusal(p_case uuid) returns table(at timestamptz, note text) language sql stable security definer set search_path = pg_catalog, public as $$
  select u.created_at, u.detail->>'note' from clinic_finance.audit u join clinic_finance.owner_override o on o.admin_id = u.actor
   where u.entity_id = p_case and u.action = 'cash_case_settle_review' and u.detail->>'settle_status' = 'rejected' order by u.created_at desc limit 1
$$;
revoke all on function clinic_finance.case_owner_refusal(uuid) from public, anon, authenticated;

create function clinic_finance.case_owner_refusal_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare q record; owner_ boolean := clinic_finance.is_owner_account(coalesce(public.my_admin_id(), new.updated_by));
begin
  select * into q from clinic_finance.case_owner_refusal(new.id);
  if not found then return new; end if;
  if new.settle_status = 'approved' and not owner_ then
    raise exception 'المالك رفض تسوية الفرق ده يوم % — الموافقة عليها بقت ليه هو بس. تقدر ترفضها، أو تسيبها له', to_char(q.at at time zone 'Africa/Cairo', 'YYYY-MM-DD') using errcode = '42501', hint = 'owner_only'; end if;
  if new.settle_status = 'pending' and owner_ then
    raise exception 'إنت رفضت تسوية الفرق ده قبل كده — خلّي حد تاني يطلبها، وإنت اللي تعتمدها' using hint = 'owner_asks'; end if;
  return new;
end $$;
revoke all on function clinic_finance.case_owner_refusal_guard() from public, anon, authenticated;
create trigger owner_refusal_guard before update of settle_status on clinic_finance.cash_cases for each row
  when (new.settle_status in ('pending', 'approved') and new.settle_status is distinct from old.settle_status) execute function clinic_finance.case_owner_refusal_guard();

-- the accounts' list says it too, so no button is shown that would be refused
do $$ declare f constant regprocedure := 'public.clinic_finance_case_settle(text,jsonb,uuid)'; d text := pg_get_functiondef(f); a constant text := $a$'settle_by_name', (select$a$; n int;
begin
  n := (length(d) - length(replace(d, a, ''))) / length(a);
  if n <> 1 then raise exception 'نقطة الربط في clinic_finance_case_settle موجودة % مرة — النسخة الحية اتغيّرت (md5 %)', n, md5(d); end if;
  execute replace(d, a, $b$'owner_refused', (select jsonb_build_object('at', w.at, 'note', w.note, 'me', clinic_finance.is_owner_account(me)) from clinic_finance.case_owner_refusal(x.id) w), $b$ || a);
end $$;

-- «للمراجعة اليوم»: the rows of such a case say who may approve
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_owner_refusal;
revoke all on function clinic_finance.review_inbox_before_owner_refusal() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare r jsonb := clinic_finance.review_inbox_before_owner_refusal(); z jsonb; own boolean := clinic_finance.is_owner_account(public.my_admin_id());
begin
  if jsonb_typeof(r->'requests') is distinct from 'array' then return r; end if;
  select jsonb_agg(case when w.at is null then e else e || jsonb_build_object('owner_refused', jsonb_build_object('at', w.at, 'note', w.note, 'me', own))
             || case when e->>'source' = 'cash_case_settle' and not own then jsonb_build_object('approve_blocked', 'المالك رفضها قبل كده — الموافقة ليه هو بس') else '{}'::jsonb end end order by o)
    into z from jsonb_array_elements(r->'requests') with ordinality t(e, o)
    left join lateral (select q.* from clinic_finance.case_owner_refusal(case when e->>'source' in ('cash_case', 'cash_case_settle') then (e->>'id')::uuid end) q) w on true;
  return jsonb_set(r, '{requests}', coalesce(z, '[]'::jsonb));
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
