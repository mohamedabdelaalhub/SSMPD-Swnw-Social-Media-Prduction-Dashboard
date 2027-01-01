-- Undo 20261222200000. Removes the two new RPCs and helper. Employees' answers are kept: the tables are dropped only while empty.
begin;
drop function if exists public.modification_request_followups(boolean);
drop function if exists public.modification_request_followup_answer(uuid, text, text, timestamptz);
drop function if exists modreq.followup_json(modreq.requests);
do $$ begin
  if to_regclass('modreq.followups') is not null and not exists (select 1 from modreq.followups) then
    drop table modreq.followups; drop table modreq.followup_start;
  end if;
end $$;
notify pgrst, 'reload schema';
commit;
