-- The typing sign (owner 2026-12-29): the person sees three moving dots while support is really working on what he wrote, so he stays.
--   * modreq.typing: one row per question or request, with its end. It ends by itself; nothing is kept as history.
--   * Our side only: modreq.support_typing(kind, number, seconds, state). kind question | request; state typing | review; default 120 seconds, at most 600; called again = renewed; 0 = off now.
--   * Cleared by itself when support's reply arrives, when a request's status changes, and when a question's status is changed by somebody other than its person.
--   * A person reads only the signs of HIS OWN questions and requests: public.support_typing_now(). The seconds left are sent, not a clock time, so a wrong clock on a phone does not matter.
-- Nothing existing is changed. After 20261226130000.  Rollback: supabase/rollbacks/20261229600000_support_typing.rollback.sql · Live dry-run: tests/support-typing-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '3s';

do $$ begin
  if to_regprocedure('modreq.request_reply(bigint,text)') is null then raise exception 'طبّق 20261226130000 الأول'; end if;
  if to_regclass('modreq.typing') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table modreq.typing(
  id bigint generated always as identity primary key,
  question_id uuid unique references modreq.questions(id) on delete cascade,
  request_id uuid unique references modreq.requests(id) on delete cascade,
  state text not null default 'typing' check (state in ('typing', 'review')),
  until timestamptz not null,
  check (num_nonnulls(question_id, request_id) = 1));
alter table modreq.typing enable row level security;
revoke all on modreq.typing from public, anon, authenticated, service_role;

create function modreq.support_typing(p_kind text, p_number bigint, p_seconds int default 120, p_state text default 'typing') returns timestamptz language plpgsql security definer set search_path = pg_catalog, public as $$
declare q uuid; r uuid; s int := coalesce(p_seconds, 120); e timestamptz;
begin
  if p_kind = 'question' then select x.id into q from modreq.questions x where x.number = p_number and not x.search_only;
  elsif p_kind = 'request' then select x.id into r from modreq.requests x where x.number = p_number;
  else raise exception 'النوع question أو request بس'; end if;
  if q is null and r is null then raise exception 'الرقم % مش موجود', p_number; end if;
  if s < 0 or s > 600 then raise exception 'المدة من 0 لـ 600 ثانية'; end if;
  if coalesce(p_state, '') not in ('typing', 'review') then raise exception 'الحالة typing أو review بس'; end if;
  delete from modreq.typing t where t.until <= now() or s = 0 and (t.question_id = q or t.request_id = r);
  if s = 0 then return null; end if;
  e := now() + make_interval(secs => s);
  if q is not null then insert into modreq.typing(question_id, state, until) values (q, p_state, e) on conflict (question_id) do update set state = excluded.state, until = excluded.until;
  else insert into modreq.typing(request_id, state, until) values (r, p_state, e) on conflict (request_id) do update set state = excluded.state, until = excluded.until; end if;
  return e;
end $$;

-- an answer or a status arrived: the sign goes. It never stops the answer itself.
create function modreq.typing_over() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if tg_table_name = 'messages' then delete from modreq.typing t where t.question_id = new.question_id or t.request_id = new.request_id;
  elsif tg_table_name = 'requests' then delete from modreq.typing t where t.request_id = new.id;
  else delete from modreq.typing t where t.question_id = new.id and public.my_admin_id() is distinct from new.admin_id; end if;
  return null;
exception when others then return null;
end $$;
create trigger typing_over after insert on modreq.messages for each row when (new.admin_id is null) execute function modreq.typing_over();
create trigger typing_over after update of status on modreq.requests for each row when (new.status is distinct from old.status) execute function modreq.typing_over();
create trigger typing_over after update of status on modreq.questions for each row when (new.status is distinct from old.status) execute function modreq.typing_over();

create function public.support_typing_now() returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id();
begin
  if me is null then raise exception 'سجل الدخول الأول' using errcode = '42501'; end if;
  return jsonb_build_object('items', coalesce((select jsonb_agg(jsonb_build_object('type', case when t.request_id is null then 'question' else 'request' end, 'id', coalesce(t.request_id, t.question_id), 'state', t.state, 'left', ceil(extract(epoch from t.until - now()))::int) order by t.id)
    from modreq.typing t left join modreq.questions q on q.id = t.question_id left join modreq.requests r on r.id = t.request_id
    where t.until > now() and (q.admin_id = me and not q.search_only or r.created_by = me)), '[]'::jsonb));
end $$;

-- grant-decision: modreq.support_typing
-- grant-decision: modreq.typing_over
-- grant-decision: public.support_typing_now
revoke all on function modreq.support_typing(text, bigint, int, text), modreq.typing_over() from public, anon, authenticated, service_role;
revoke all on function public.support_typing_now() from public, anon, service_role;
grant execute on function public.support_typing_now() to authenticated;

notify pgrst, 'reload schema';
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
commit;
