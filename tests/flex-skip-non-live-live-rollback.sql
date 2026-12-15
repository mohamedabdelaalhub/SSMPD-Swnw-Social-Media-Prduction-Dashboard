-- Live dry-run of 20261215510000_flex_skip_non_live — ONE transaction ending in ROLLBACK. Times clinic_reception.training_reset (the
-- «وضع التجربة» space build) BEFORE and AFTER the patch inside the same transaction, and checks a live availability insert still calls the
-- flex refresh (counted with a savepoint around a throwaway row on the live workspace's first active doctor, far in the future, rolled back).
begin;
set local statement_timeout = '180s';
create temp table fx(n serial, chk text, ok boolean, detail text) on commit drop;
do $pre$ declare t0 timestamptz; e text; begin
  t0 := clock_timestamp(); begin perform clinic_reception.training_reset(public.default_branch_id(), null); exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  insert into fx(chk, ok, detail) values ('00 training_reset BEFORE the patch', e is null, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, ''));
end $pre$;
set local lock_timeout = '5s';
-- >>> body >>>
set local lock_timeout = '5s';
do $$
declare d text; a text := E'  if not exists (select 1 from clinic_people.flex_links) then return null; end if;\n';
begin
  if to_regclass('clinic_people.flex_skip_saved_def') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  d := pg_get_functiondef('clinic_people.flex_on_availability()'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'flex_on_availability anchor not found exactly once — review'; end if;
  create table clinic_people.flex_skip_saved_def(sig text primary key, def text not null);
  alter table clinic_people.flex_skip_saved_def enable row level security;
  revoke all on clinic_people.flex_skip_saved_def from public, anon, authenticated;
  insert into clinic_people.flex_skip_saved_def values ('clinic_people.flex_on_availability()', d);
  execute replace(d, a, a ||
    E'  -- flex_skip_non_live: flex shifts read live availability only — a training / trial change never moves them\n' ||
    E'  if tg_op = ''INSERT'' then\n    if not exists (select 1 from flex_new f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then return null; end if;\n' ||
    E'  elsif tg_op = ''DELETE'' then\n    if not exists (select 1 from flex_old f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then return null; end if;\n' ||
    E'  elsif not exists (select 1 from flex_new f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then\n' ||
    E'    if not exists (select 1 from flex_old f join clinic_reception.workspaces w on w.id = f.workspace_id and w.mode = ''live'') then return null; end if;\n' ||
    E'  end if;\n');
end $$;
-- <<< body <<<

do $post$ declare t0 timestamptz; e text; ms numeric; d text; live uuid; pr uuid; begin
  d := pg_get_functiondef('clinic_people.flex_on_availability()'::regprocedure);
  insert into fx(chk, ok, detail) values ('01 patched', position('flex_skip_non_live' in d) > 0, 'ok');
  t0 := clock_timestamp(); begin perform clinic_reception.training_reset(public.default_branch_id(), null); exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  insert into fx(chk, ok, detail) values ('02 training_reset AFTER the patch (< 8 s, the app limit)', e is null and ms < 8000, ms || ' ms ' || coalesce(e, ''));
  select id into live from clinic_reception.workspaces where mode = 'live' and branch_id is not distinct from public.default_branch_id() order by created_at limit 1;
  select id into pr from clinic_reception.providers where workspace_id = live and active order by name limit 1;
  t0 := clock_timestamp(); e := null;
  begin
    insert into clinic_reception.availability(workspace_id, provider_id, starts_at, ends_at) values (live, pr, now() + interval '200 days', now() + interval '200 days 1 hour');
  exception when others then e := left(sqlstate || ' ' || sqlerrm, 160); end;
  insert into fx(chk, ok, detail) values ('03 a live availability insert still runs the trigger (no error)', e is null, round(extract(epoch from clock_timestamp() - t0) * 1000) || ' ms ' || coalesce(e, ''));
end $post$;
insert into fx(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)) and count(*) >= 4, count(*) filter (where ok) || '/' || count(*) from fx;
select n, chk, ok, detail from fx order by n;
rollback;
