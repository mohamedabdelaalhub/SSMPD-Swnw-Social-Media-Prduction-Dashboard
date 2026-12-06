-- Live dry-run (rolled back) of 20261206450000_booking_sms_sources.sql: the migration body verbatim, then:
--   1. service role: the 5-argument ingest with akshef / clinidu / no source → stored with that source; a bad source refused;
--   2. a PLAIN reception account lists them with 'source' (rule 9: the card's «راجع»).
-- Made-up text only. Nothing stays: ROLLBACK at the end.
begin;
do $$ begin
  if to_regclass('public.vezeeta_sms') is null then raise exception 'طبّق 20261206100000 الأول'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'vezeeta_sms' and column_name = 'source') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table public.vezeeta_sms add column source text not null default 'vezeeta' check (source in ('vezeeta', 'akshef', 'clinidu'));

create function public.vezeeta_sms_ingest(p_key text, p_sender text, p_body text, p_sent_at timestamptz, p_source text)
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; src text := coalesce(nullif(btrim(lower(coalesce(p_source, ''))), ''), 'vezeeta');
begin
  if src not in ('vezeeta', 'akshef', 'clinidu') then return jsonb_build_object('ok', false, 'error', 'invalid_source'); end if;
  r := public.vezeeta_sms_ingest(p_key, p_sender, p_body, p_sent_at);
  if (r->>'ok')::boolean and (r->>'created')::boolean then
    update public.vezeeta_sms set source = src where id = (r->>'id')::uuid;
  end if;
  return r || jsonb_build_object('source', src);
end $$;
revoke all on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) from public, anon, authenticated;
grant execute on function public.vezeeta_sms_ingest(text, text, text, timestamptz, text) to service_role;

create or replace function public.vezeeta_sms_list(p_workspace uuid, p_status text default null, p_limit integer default 200)
returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := clinic_reception.access(p_workspace, 'view');
begin
  if not (public.has_role('reception') or public.has_role('customer_service') or public.has_role('general_manager') or public.has_role('super_admin')) then
    raise exception 'ليس لديك صلاحية رسايل الحجز' using errcode = '42501'; end if;
  if p_status is not null and p_status not in ('new', 'done', 'ignored') then raise exception 'حالة غير صحيحة'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.received_at desc) from (
    select v.id, v.source, v.sender, v.body, v.sent_at, v.received_at, v.kind, v.parsed, v.status, v.note, v.reviewed_at,
           (select a.name from public.admins a where a.id = v.reviewed_by) as reviewed_by_name
      from public.vezeeta_sms v
     where p_status is null or v.status = p_status
     order by v.received_at desc limit least(greatest(coalesce(p_limit, 200), 1), 500)) x), '[]'::jsonb);
end $$;
revoke all on function public.vezeeta_sms_list(uuid, text, integer) from public, anon;
grant execute on function public.vezeeta_sms_list(uuid, text, integer) to authenticated;

create temp table bsv(step text, ok boolean, detail text) on commit drop;
grant all on bsv to authenticated, service_role;
do $$
declare rec_admin uuid; rec_uid uuid; ws uuid; a jsonb; c jsonb; v jsonb; bad jsonb; l jsonb;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select id into ws from clinic_reception.workspaces where mode = 'live' limit 1;
  execute 'set local role service_role';
  a := public.vezeeta_sms_ingest(repeat('a', 64), 'Akshef', 'رسالة تجريبية — اكشف', now(), 'akshef');
  c := public.vezeeta_sms_ingest(repeat('b', 64), 'Clinido', 'رسالة تجريبية — كلينيدو', now(), 'clinidu');
  v := public.vezeeta_sms_ingest(repeat('c', 64), 'Vezeeta', 'رسالة تجريبية — فيزيتا', now(), null);
  bad := public.vezeeta_sms_ingest(repeat('d', 64), 'X', 'x', now(), 'facebook');
  execute 'reset role';
  insert into bsv values ('1 sources stored', a->>'source' = 'akshef' and c->>'source' = 'clinidu' and v->>'source' = 'vezeeta' and bad->>'error' = 'invalid_source'
    and (select count(*) from public.vezeeta_sms where msg_key in (repeat('a', 64), repeat('b', 64), repeat('c', 64))) = 3, a::text || ' / ' || c::text || ' / ' || v::text || ' / ' || bad::text);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  execute 'set local role authenticated';
  l := public.vezeeta_sms_list(ws, 'new', 50);
  execute 'reset role';
  insert into bsv values ('2 reception lists with source', exists (select 1 from jsonb_array_elements(l) e where e->>'id' = a->>'id' and e->>'source' = 'akshef')
    and exists (select 1 from jsonb_array_elements(l) e where e->>'id' = c->>'id' and e->>'source' = 'clinidu'), 'listed ' || jsonb_array_length(l));
end $$;
select step, ok, detail from bsv order by step;
do $$ begin if exists (select 1 from bsv where not ok) then raise exception 'booking_sms_sources live check failed'; end if; end $$;
rollback;
