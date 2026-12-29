-- Rollback of 20261229900000_contracting_bonus: the five public functions and the schema «contracting_bonus» go; nothing else was changed, and no money was ever written.
-- Refused once a month was closed and still waits: its figures are a record.
begin;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regnamespace('contracting_bonus') is null then raise exception 'الملف غير مطبق'; end if;
  if exists (select 1 from contracting_bonus.closes where status = 'waiting') then raise exception 'توجد شهور مُغلقة تنتظر الاعتماد. لا يمكن الرجوع تلقائيًا'; end if;
  if to_regclass('public.branch_rules') is not null then delete from public.branch_rules where table_name like 'contracting\_bonus.%'; end if;
end $$;
drop function public.contracting_bonus_state(), public.contracting_bonus_my(uuid, date), public.contracting_bonus_board(uuid, date), public.contracting_bonus_setup(uuid), public.contracting_bonus_act(uuid, text, jsonb);
drop schema contracting_bonus cascade;
notify pgrst, 'reload schema';
-- <<< rollback <<<
commit;
