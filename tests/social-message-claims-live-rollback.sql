-- Live dry-run of 20261218280000_social_message_claims.sql (the claim that keeps the instant Messenger path and the poll from answering one message twice).
-- ONE transaction ending in ROLLBACK, run as postgres; nothing is kept; touches NO customer data and sends NOTHING (it only claims made-up ids inside the transaction).
-- Output: ONE table, FAILURES FIRST, ok is the first column, 'actual' cut at 60 chars.
--   C1 first claim true, second false   C2 a claim older than the TTL can be taken again   C3 bad ids refused
--   C4 only service_role may execute (anon / authenticated refused, also when really called)   C5 the table is closed to clients   C6 service_role really can call it
begin;
set local lock_timeout = '5s';
-- >>> BEGIN migration body <<<

do $$ begin
  if to_regclass('public.social_messages') is null then raise exception 'social_messages مش موجود'; end if;
  if to_regclass('public.social_message_claims') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table public.social_message_claims (
  message_id text primary key,
  claimed_at timestamptz not null default now()
);
alter table public.social_message_claims enable row level security;   -- no policies: only the SECURITY DEFINER function below touches it
revoke all on public.social_message_claims from public, anon, authenticated;

create function public.social_claim_message(p_id text, p_ttl_seconds integer default 120) returns boolean
language plpgsql security definer set search_path = pg_catalog, public as $$
declare got text;
begin
  if p_id is null or length(p_id) = 0 or length(p_id) > 200 then return false; end if;
  -- housekeeping: claims of messages older than 3 days are of no use (the message is long answered or expired)
  delete from public.social_message_claims where claimed_at < now() - interval '3 days';
  insert into public.social_message_claims(message_id, claimed_at) values (p_id, now())
  on conflict (message_id) do update set claimed_at = excluded.claimed_at
    where public.social_message_claims.claimed_at < now() - make_interval(secs => greatest(coalesce(p_ttl_seconds, 120), 1))
  returning message_id into got;
  return got is not null;
end $$;
revoke all on function public.social_claim_message(text, integer) from public, anon, authenticated;
grant execute on function public.social_claim_message(text, integer) to service_role;
comment on function public.social_claim_message(text, integer) is 'claim رسالة وارد (2026-12-18): أول واحد يرجع true — الـwebhook أو الـpoll، عشان مفيش رد مرتين';
-- >>> END migration body <<<

create temp table dry(step text, expected text, actual text, ok boolean);
grant all on dry to public;
do $t$
declare a boolean; b boolean; c boolean; err text; id1 text := 'facebook:DRYRUN-' || md5(random()::text); r boolean;
begin
  a := public.social_claim_message(id1); b := public.social_claim_message(id1);
  insert into dry values ('C1 first true, second false', 'true / false', a::text || ' / ' || b::text, a is true and b is false);
  update public.social_message_claims set claimed_at = now() - interval '3 minutes' where message_id = id1;
  c := public.social_claim_message(id1);
  insert into dry values ('C2 expired claim can be taken again', 'true', c::text, c is true and public.social_claim_message(id1) is false);
  insert into dry values ('C3 bad ids refused', 'false false false', public.social_claim_message(null)::text || ' ' || public.social_claim_message('')::text || ' ' || public.social_claim_message(repeat('x', 201))::text,
    public.social_claim_message(null) is false and public.social_claim_message('') is false and public.social_claim_message(repeat('x', 201)) is false);
  insert into dry values ('C4 execute grants', 'service_role yes; anon, authenticated no', 'sr=' || has_function_privilege('service_role', 'public.social_claim_message(text,integer)', 'execute')::text || ' anon=' || has_function_privilege('anon', 'public.social_claim_message(text,integer)', 'execute')::text || ' auth=' || has_function_privilege('authenticated', 'public.social_claim_message(text,integer)', 'execute')::text,
    has_function_privilege('service_role', 'public.social_claim_message(text,integer)', 'execute') and not has_function_privilege('anon', 'public.social_claim_message(text,integer)', 'execute') and not has_function_privilege('authenticated', 'public.social_claim_message(text,integer)', 'execute'));
  set local role authenticated;
  begin perform public.social_claim_message('facebook:DRYRUN-auth'); err := 'accepted'; exception when others then err := sqlerrm; end;
  reset role;
  insert into dry values ('C4b authenticated really refused', 'permission denied', err, err <> 'accepted');
  insert into dry values ('C5 table closed to clients', 'no select/insert for authenticated, anon', 'auth=' || has_table_privilege('authenticated', 'public.social_message_claims', 'select')::text || ' anon=' || has_table_privilege('anon', 'public.social_message_claims', 'insert')::text,
    not has_table_privilege('authenticated', 'public.social_message_claims', 'select') and not has_table_privilege('anon', 'public.social_message_claims', 'insert'));
  set local role service_role;
  begin r := public.social_claim_message('facebook:DRYRUN-sr'); err := null; exception when others then r := null; err := sqlerrm; end;
  reset role;
  insert into dry values ('C6 service_role can call it', 'true', coalesce(err, r::text), err is null and r is true);
end $t$;
select ok, step, left(actual, 60) actual, left(expected, 40) expected from dry order by ok, step;
rollback;
