-- A0 before the syndicate reference-list imports (owner + Dr. Dina 2026-11-30, relayed by main 7): the live server has empty
-- draft lists «لائحة نقابة الأطباء 2024 / 2025» (no contract, 0 items, no batch). A name with a year makes the contract-rule
-- matcher (name + year) ambiguous with the imported «لائحة نقابة الأطباء 2024» / «2025». They are RENAMED, not deleted (rule 11):
--   «مسودة فاضية قديمة — نقابة الأطباء (1)», «(2)», … ; the old name is kept in notes and in clinic_prices.audit
--   (action 'rename_empty_draft', details.migration '20261130050000').
-- Only lists that are still empty drafts with no contract are touched; anything else is left alone. Idempotent.
-- Rollback: supabase/rollbacks/20261130050000_syndicate_empty_drafts_rename.rollback.sql
begin;
do $$
declare
  actor uuid := coalesce(public.my_admin_id(), (select id from public.admins where active and role = 'super_admin' order by created_at limit 1));
  l record; n int := 0; k int; nm text;
begin
  if actor is null then raise exception 'no actor for the audit'; end if;
  for l in select * from clinic_prices.lists x
            where x.deleted_at is null and x.contract_id is null and x.status = 'draft'
              and translate(x.name, 'أإآة', 'اااه') like '%نقابه الاطباء%' and x.name ~ '(^|[^0-9])(2024|2025)([^0-9]|$)'
              and not exists (select 1 from clinic_prices.items i where i.list_id = x.id)
              and not exists (select 1 from clinic_prices.batches b where b.list_id = x.id)
            order by x.created_at, x.id loop
    n := n + 1; k := n;
    nm := 'مسودة فاضية قديمة — نقابة الأطباء (' || k || ')';
    while exists (select 1 from clinic_prices.lists where name = nm and version = l.version) loop k := k + 1; nm := 'مسودة فاضية قديمة — نقابة الأطباء (' || k || ')'; end loop;
    update clinic_prices.lists set name = nm, notes = btrim(coalesce(notes, '') || ' / الاسم القديم: ' || l.name || ' (اتغير 2026-11-30 قبل استيراد لوايح النقابة)', ' /')
     where id = l.id;
    insert into clinic_prices.audit(actor_id, action, list_id, details) values (actor, 'rename_empty_draft', l.id,
      jsonb_build_object('migration', '20261130050000', 'old_name', l.name, 'old_notes', l.notes, 'new_name', nm));
    raise notice 'renamed «%» → «%»', l.name, nm;
  end loop;
  raise notice 'syndicate_empty_drafts_rename: % list(s) renamed in this run (% renamed by this migration in total)', n,
    (select count(*) from clinic_prices.audit where action = 'rename_empty_draft' and details->>'migration' = '20261130050000');
end $$;
commit;
