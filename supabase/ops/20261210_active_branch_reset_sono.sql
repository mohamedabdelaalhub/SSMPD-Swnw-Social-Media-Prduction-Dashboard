-- Ops 2026-12-10 — two owner (super_admin) accounts have «زمزم» picked in the top-bar branch picker (live read 2026-12-10 through the
-- mailbox: public.admin_active_branch has exactly 2 rows, both on Zamzam b0000000-0000-4000-8000-000000000002). With «حساب كل فرع لوحده»
-- (migration 20261210140000) a bank / InstaPay doctor payout with no shift is booked to the person's picked branch, so these two would be
-- refused paying a Sono doctor by bank until they pick Sono again. Main chat asked to put them back on Sono (the default branch,
-- 00000000-0000-4000-8000-000000000002). They can pick any branch again from the top bar afterwards.
-- APPLY. Dry-run first: supabase/ops/20261210_active_branch_reset_sono_dry_run.sql (the same body, then ROLLBACK).
-- Data only: 2 rows of public.admin_active_branch (by admin id, no names) + 2 clinic_finance.audit rows. Idempotent: a row already on
-- Sono, or changed since the read, is left alone and reported; a re-run changes nothing.
begin;
set local lock_timeout = '5s';
create temp table abr_res(n serial, step text, ok boolean, detail text) on commit drop;
do $abr$
declare
  sono constant uuid := '00000000-0000-4000-8000-000000000002';
  zm   constant uuid := 'b0000000-0000-4000-8000-000000000002';
  who  constant uuid[] := array['fefb0277-bc1b-4cfe-a4a2-91a4d9d5689c', 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92']::uuid[];
  a uuid; old uuid;
begin
  if public.default_branch_id() is distinct from sono then raise exception 'الفرع الافتراضي مش حدائق الأهرام — راجع'; end if;
  foreach a in array who loop
    select ab.branch_id into old from public.admin_active_branch ab where ab.admin_id = a for update;
    if not found then insert into abr_res(step, ok, detail) values ('admin ' || a, true, 'no picked branch (already «all / default») — nothing to do'); continue; end if;
    if old is distinct from zm then insert into abr_res(step, ok, detail) values ('admin ' || a, true, 'picked branch is ' || coalesce(old::text, 'all') || ', not Zamzam — left alone'); continue; end if;
    update public.admin_active_branch set branch_id = sono, updated_at = now() where admin_id = a;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
      values (a, 'active_branch_reset_sono', a, jsonb_build_object('from', zm, 'to', sono, 'reason', 'حساب كل فرع لوحده — صرف الطبيب البنكي على الفرع المختار؛ رجوع لسونو بطلب الشات الرئيسي 2026-12-10'));
    insert into abr_res(step, ok, detail) values ('admin ' || a, (select ab.branch_id from public.admin_active_branch ab where ab.admin_id = a) = sono, 'Zamzam → Sono');
  end loop;
  insert into abr_res(step, ok, detail) values ('no listed admin is left on Zamzam',
    not exists (select 1 from public.admin_active_branch ab where ab.admin_id = any(who) and ab.branch_id = zm), (select count(*) from public.admin_active_branch)::text || ' rows');
end $abr$;
select n, step, ok, detail from abr_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from abr_res;
commit;
