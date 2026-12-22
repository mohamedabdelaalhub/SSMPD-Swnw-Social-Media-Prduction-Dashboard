-- Live dry-run of 20261222200000_modification_followups — ONE transaction ending in ROLLBACK (nothing kept, nothing e-mailed).
-- A THROWAWAY employee (docs/LIVE-TESTS.md). Run the WHOLE file as postgres. Output: one table + «999 all checks».
do $$ begin
  if to_regprocedure('public.modification_request_followup_answer(uuid,text,text,timestamptz)') is not null then raise exception '20261222200000 already applied'; end if;
end $$;

begin;
set local statement_timeout = '60s';
create temp table mr_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table mr_ctx(k text primary key, v text) on commit drop;
create function pg_temp.mr_as(u uuid, r text) returns void language plpgsql as $f$ begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', r)::text, true);
  perform set_config('request.jwt.claim.sub', coalesce(u::text, ''), true);
  perform set_config('request.jwt.claim.role', r, true); end $f$;
-- call a function as that person (role authenticated / service_role), return the jsonb or 'ERR …'
create function pg_temp.mr_call(u uuid, r text, q text) returns text language plpgsql as $f$
declare x text; begin
  perform pg_temp.mr_as(u, r);
  perform set_config('role', r, true);
  execute q into x;
  perform set_config('role', 'postgres', true);
  return x;
exception when others then perform set_config('role', 'postgres', true); return 'ERR ' || left(sqlerrm, 180); end $f$;

-- >>> MIGRATION BODY >>>

do $$ begin
  if to_regclass('modreq.requests') is null then raise exception 'طبّق 20261215400000 الأول'; end if;
  if to_regprocedure('public.modification_request_followup_answer(uuid,text,text,timestamptz)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table if not exists modreq.followup_start(one boolean primary key default true check (one), at timestamptz not null default now());
insert into modreq.followup_start(one) values (true) on conflict do nothing;
create table if not exists modreq.followups(
  id bigint generated always as identity primary key,
  request_id uuid not null references modreq.requests(id) on delete cascade,
  round_at timestamptz not null,
  answer text not null check (answer in ('solved', 'still')),
  body text not null default '' check (length(body) <= 500),
  reply text not null default '',
  actor uuid not null references public.admins(id),
  at timestamptz not null default now(),
  unique (request_id, round_at));
alter table modreq.followup_start enable row level security;
alter table modreq.followups enable row level security;
revoke all on modreq.followup_start, modreq.followups from public, anon, authenticated;

-- state: ask / wait (done, not answered) · solved · still (reopened, not done again) · '' (not followed up)
create function modreq.followup_json(r modreq.requests) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', r.id, 'number', r.number, 'round', r.status_at,
    'state', case
      when r.status = 'done' and f.round_at = r.status_at and f.answer = 'solved' then 'solved'
      when r.status in ('new', 'in_progress') and f.answer = 'still' then 'still'
      when r.status = 'done' and r.status_at >= s.at then case when r.status_at <= now() - interval '10 minutes' then 'ask' else 'wait' end
      else '' end,
    'answered_at', f.at,
    'rounds', coalesce((select jsonb_agg(jsonb_build_object('answer', x.answer, 'text', x.body, 'reply', x.reply, 'at', x.at) order by x.at, x.id)
      from modreq.followups x where x.request_id = r.id), '[]'::jsonb))
  from modreq.followup_start s
  left join lateral (select * from modreq.followups where request_id = r.id order by at desc, id desc limit 1) f on true
$$;
revoke all on function modreq.followup_json(modreq.requests) from public, anon, authenticated;

-- p_all: the managers' list (same 500 newest as modification_request_list); otherwise the caller's own 50 newest
create function public.modification_request_followups(p_all boolean default false) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); everyone boolean := coalesce(p_all, false); items jsonb; allowed boolean := modreq.mgr();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  -- the read-only system supervisor reads all requests like modification_request_list (20261218610000)
  if to_regprocedure('modreq.can_read_all()') is not null then execute 'select modreq.can_read_all()' into allowed; end if;
  if everyone and not allowed then raise exception 'كل الطلبات للمالك والإدارة بس' using errcode = '42501'; end if;
  select coalesce(jsonb_agg(modreq.followup_json(r)), '[]'::jsonb) into items
    from (select * from modreq.requests where everyone or created_by = me order by created_at desc limit case when everyone then 500 else 50 end) r;
  return jsonb_build_object('items', items, 'counts', (select jsonb_build_object(
    'solved', count(*) filter (where i ->> 'state' = 'solved'),
    'still', count(*) filter (where i ->> 'state' = 'still'),
    'unconfirmed', count(*) filter (where i ->> 'state' in ('ask', 'wait')),
    'due', count(*) filter (where i ->> 'state' = 'ask')) from jsonb_array_elements(items) i));
end $$;

create function public.modification_request_followup_answer(p_id uuid, p_answer text, p_text text, p_round timestamptz) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); r modreq.requests%rowtype; txt text := btrim(coalesce(p_text, ''));
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  if p_answer is null or p_answer not in ('solved', 'still') then raise exception 'إجابة غير معروفة'; end if;
  select * into r from modreq.requests where id = p_id for update;
  if not found or r.created_by <> me then raise exception 'الإجابة لصاحب الطلب بس' using errcode = '42501'; end if;
  if exists (select 1 from modreq.followups where request_id = p_id and round_at = p_round) then
    return modreq.followup_json(r) || jsonb_build_object('already', true);
  end if;
  if r.status <> 'done' or r.status_at is distinct from p_round then raise exception 'حالة الطلب اتغيّرت — افتح «طلباتي» تاني'; end if;
  if r.status_at > now() - interval '10 minutes' or r.status_at < (select at from modreq.followup_start) then raise exception 'السؤال ده لسه مش مطلوب'; end if;
  if p_answer = 'still' then
    if length(txt) < 3 then raise exception 'اكتب إيه اللي لسه بيحصل (3 حروف على الأقل)'; end if;
    if length(txt) > 500 then raise exception 'الكلام طويل (500 حرف بالكتير)'; end if;
  else txt := ''; end if;
  insert into modreq.followups(request_id, round_at, answer, body, reply, actor) values (p_id, p_round, p_answer, txt, r.status_note, me);
  insert into modreq.status_log(request_id, from_status, to_status, note, actor)
    values (p_id, 'done', case when p_answer = 'still' then 'in_progress' else 'done' end,
      case when p_answer = 'still' then 'الموظف: لسه فيه مشكلة — ' || txt else 'الموظف: اتحلت' end, me);
  if p_answer = 'still' then
    update modreq.requests set status = 'in_progress', status_by = me, status_at = now(), updated_at = now()
     where id = p_id returning * into r;
  end if;
  return modreq.followup_json(r);
end $$;

revoke all on function public.modification_request_followups(boolean) from public, anon;
grant execute on function public.modification_request_followups(boolean) to authenticated;
revoke all on function public.modification_request_followup_answer(uuid, text, text, timestamptz) from public, anon;
grant execute on function public.modification_request_followup_answer(uuid, text, text, timestamptz) to authenticated;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;


-- <<< END MIGRATION BODY <<<

do $$
declare u uuid := gen_random_uuid(); me uuid; a jsonb; rid uuid; rnd timestamptz; x text;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'mrf-' || u || '@example.invalid', now(), now());
  insert into public.admins(user_id, email, name, role, active) values (u, 'mrf-' || u || '@example.invalid', 'dry run', 'reception', true) returning id into me;
  update modreq.followup_start set at = now() - interval '1 hour';
  x := pg_temp.mr_call(u, 'authenticated', format('select public.modification_request_submit(%L::jsonb)::text', '{"body":"dry run text only, nothing kept","screen":"home"}'));
  insert into mr_res(chk, ok, detail) values ('submit', x not like 'ERR%', left(x, 80));
  rid := (x::jsonb ->> 'id')::uuid;
  update modreq.requests set status = 'done', status_note = 'dry', status_at = now() - interval '9 minutes' where id = rid;
  x := pg_temp.mr_call(u, 'authenticated', 'select public.modification_request_followups(false)::text');
  insert into mr_res(chk, ok, detail) values ('before 10 min: wait', x::jsonb -> 'items' -> 0 ->> 'state' = 'wait', left(x, 200));
  update modreq.requests set status_at = now() - interval '11 minutes' where id = rid returning status_at into rnd;
  x := pg_temp.mr_call(u, 'authenticated', 'select public.modification_request_followups(false)::text');
  insert into mr_res(chk, ok, detail) values ('after 10 min: ask', x::jsonb -> 'items' -> 0 ->> 'state' = 'ask', left(x, 200));
  x := pg_temp.mr_call(u, 'authenticated', 'select public.modification_request_followups(true)::text');
  insert into mr_res(chk, ok, detail) values ('employee: no «all»', x like 'ERR%', x);
  x := pg_temp.mr_call(u, 'authenticated', format('select public.modification_request_followup_answer(%L,%L,%L,%L)::text', rid, 'still', 'dry run', rnd));
  insert into mr_res(chk, ok, detail) values ('reopen', x::jsonb ->> 'state' = 'still', left(x, 200));
  x := pg_temp.mr_call(u, 'authenticated', format('select public.modification_request_followup_answer(%L,%L,%L,%L)::text', rid, 'still', 'dry run', rnd));
  insert into mr_res(chk, ok, detail) values ('double tap', x::jsonb ->> 'already' = 'true', left(x, 200));
  insert into mr_res(chk, ok, detail) select 'reopened, reply kept, one answer', status = 'in_progress' and status_note = 'dry'
      and (select count(*) from modreq.followups where request_id = rid) = 1, status from modreq.requests where id = rid;
  update modreq.requests set status = 'done', status_note = 'dry 2', status_at = now() - interval '10 minutes' where id = rid returning status_at into rnd;
  x := pg_temp.mr_call(u, 'authenticated', format('select public.modification_request_followup_answer(%L,%L,%L,%L)::text', rid, 'solved', '', rnd));
  insert into mr_res(chk, ok, detail) values ('second round solved', x::jsonb ->> 'state' = 'solved', left(x, 200));
end $$;

insert into mr_res(chk, ok, detail) select '999 all checks', bool_and(ok) and count(*) >= 8, count(*) || ' rows' from mr_res;
select * from mr_res order by n;
rollback;
