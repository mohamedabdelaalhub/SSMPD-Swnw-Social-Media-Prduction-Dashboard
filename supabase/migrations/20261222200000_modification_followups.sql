-- «طلب تعديل»: follow-up «مشكلتك اتحلت؟» (owner approved building it 2026-12-22).
--   * Due at read time (no cron): status = done, status_at 10+ minutes old and set AFTER this migration was applied.
--   * Only the request's own creator answers. «اتحلت» is stored with its time; «لسه فيه مشكلة» (3–500 letters) reopens the SAME number
--     (in_progress). status_note (the admin's reply) is never touched, and each answer keeps a copy of it. A later «done» asks again.
--   * One answer per round (request_id + status_at): double taps cannot create two.
--   * Silence is never «solved».
-- Reopen alert: the server's watcher polls (read-only), separately from this file:
--   select f.id, r.number from modreq.followups f join modreq.requests r on r.id = f.request_id where f.answer = 'still' order by f.id desc limit 1;
-- No e-mail on a reopen. No existing table or function changes: ops SQL that updates modreq.requests / inserts modreq.status_log works as before.
-- Rollback: supabase/rollbacks/20261222200000_modification_followups.rollback.sql
begin;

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

notify pgrst, 'reload schema';
commit;
