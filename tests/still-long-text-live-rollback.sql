-- LIVE dry-run of 20261229810000_still_long_text: ONE transaction ending in ROLLBACK. THROWAWAY person (@invalid.test) and invented requests; no real request is read or printed. Expect 8 rows, all ok.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '40s';
create temp table st_out(n int, chk text, ok boolean, detail text) on commit drop;
create temp table st_ctx(id uuid, u uuid) on commit drop;
create function pg_temp.sigs() returns table(sig text, d text, a text) language sql as $f$ select p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid)), coalesce(p.proacl::text, '') from pg_proc p join pg_namespace s on s.oid = p.pronamespace where p.prokind = 'f' and (s.nspname = 'modreq' or p.proname like 'modification\_%' or p.proname like 'claude\_%') $f$;
create temp table st_defs on commit drop as select * from pg_temp.sigs();
create temp table st_was on commit drop as select md5(coalesce(string_agg(f::text, '|' order by f.id), '')) h from modreq.followups f;
create function pg_temp.say(n int, what text, good boolean, more text default null) returns void language sql as $f$ insert into st_out values (n, what, coalesce(good, false), left(more, 300)) $f$;
do $pre$ declare u uuid := gen_random_uuid(); i uuid; begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'st-' || left(u::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'st-' || left(u::text, 8) || '@invalid.test', 'تجربة', 'reception', true) returning id into i;
  insert into st_ctx values (i, u);
end $pre$;
-- a request of this person, answered «done» 20 minutes ago, then «still» with a text of p_len letters
create function pg_temp.try(p_len int) returns text language plpgsql as $f$ declare j jsonb; rid uuid; rd timestamptz; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', (select u from st_ctx), 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', (select u from st_ctx)::text, true);
  begin
    j := public.modification_request_submit(jsonb_build_object('body', 'طلب تجربة ' || gen_random_uuid(), 'screen', 'x', 'screen_label', 'x')); rid := (j ->> 'id')::uuid;
    update modreq.followup_start set at = least(at, now() - interval '1 day');
    update modreq.requests set status = 'done', status_note = 'تم', status_at = now() - interval '20 minutes' where id = rid returning status_at into rd;
    perform public.modification_request_followup_answer(rid, 'still', repeat('س', p_len), rd);
    return 'ok:' || (select length(body) from modreq.followups where request_id = rid);
  exception when others then return 'no: ' || sqlerrm; end;
end $f$;
select pg_temp.say(1, 'before: 500 letters pass, 501 are refused', a = 'ok:500' and b like 'no:%500%', a || ' / ' || b) from (select pg_temp.try(500) a, pg_temp.try(501) b) x;
-- >>> body >>>
set local lock_timeout = '3s';
do $p$ declare f regprocedure := 'public.modification_request_followup_answer(uuid,text,text,timestamptz)'; d text := pg_get_functiondef('public.modification_request_followup_answer(uuid,text,text,timestamptz)'::regprocedure);
  a text := 'if length(txt) > 500 then raise exception ''الكلام طويل (500 حرف بالكتير)''; end if;'; b text := 'if length(txt) > 20000 then raise exception ''النص طويل. الحد الأقصى 20,000 حرف''; end if;';
begin
  if position(b in d) > 0 then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'الدالة % مش زي المتوقع', f; end if;
  if not exists (select 1 from pg_constraint where conrelid = 'modreq.followups'::regclass and conname = 'followups_body_check' and pg_get_constraintdef(oid) like '%500%') then raise exception 'حد النص مش زي المتوقع'; end if;
  execute replace(d, a, b);
end $p$;
alter table modreq.followups drop constraint followups_body_check;
alter table modreq.followups add constraint followups_body_check check (length(body) <= 20000);
notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.say(2, 'after: 501 and 3,000 letters pass whole', a = 'ok:501' and b = 'ok:3000', a || ' / ' || b) from (select pg_temp.try(501) a, pg_temp.try(3000) b) x;
select pg_temp.say(3, 'the technical bound: 20,000 pass, 20,001 are refused', a = 'ok:20000' and b like 'no:%20,000%', a || ' / ' || b) from (select pg_temp.try(20000) a, pg_temp.try(20001) b) x;
select pg_temp.say(4, 'two letters are still refused', a like 'no:%3%', a) from (select pg_temp.try(2) a) x;
select pg_temp.say(5, 'only this one function changed, and no right', (select coalesce(string_agg(x.sig, ','), '') from st_defs x full join pg_temp.sigs() y using (sig) where (x.d, x.a) is distinct from (y.d, y.a)) like 'modification_request_followup_answer(%' and (select count(*) from st_defs x full join pg_temp.sigs() y using (sig) where (x.d, x.a) is distinct from (y.d, y.a)) = 1);
select pg_temp.say(6, 'saved texts are the same', (select h from st_was) = (select md5(coalesce(string_agg(f::text, '|' order by f.id), '')) from modreq.followups f where f.actor <> (select id from st_ctx)));
-- >>> rollback >>>
set local lock_timeout = '3s';
do $p$ declare d text := pg_get_functiondef('public.modification_request_followup_answer(uuid,text,text,timestamptz)'::regprocedure);
  b text := 'if length(txt) > 500 then raise exception ''الكلام طويل (500 حرف بالكتير)''; end if;'; a text := 'if length(txt) > 20000 then raise exception ''النص طويل. الحد الأقصى 20,000 حرف''; end if;';
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'الملف مش مطبق'; end if;
  execute replace(d, a, b);
  if not exists (select 1 from modreq.followups where length(body) > 500) then
    alter table modreq.followups drop constraint followups_body_check;
    alter table modreq.followups add constraint followups_body_check check (length(body) <= 500);
  end if;
end $p$;
notify pgrst, 'reload schema';
-- <<< rollback <<<
select pg_temp.say(7, 'after the way back: 500 pass, 501 are refused', a = 'ok:500' and b like 'no:%500%', a || ' / ' || b) from (select pg_temp.try(500) a, pg_temp.try(501) b) x;
select pg_temp.say(8, 'and every function is as it was', not exists (select 1 from st_defs x full join pg_temp.sigs() y using (sig) where (x.d, x.a) is distinct from (y.d, y.a)));
select n, chk, ok, detail from st_out order by n;
rollback;
