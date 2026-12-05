-- Live rollback dry-run for 20261201170000_finance_expenses_gmail.sql («الإيميلات المربوطة», help 424, rule 9).
-- Run the WHOLE file as postgres on the live server AFTER 20261201150000 (+ 160000) and BEFORE this apply. ONE transaction ending with
-- ROLLBACK: no Google call, no real token (a fake token goes into the vault inside the transaction and is rolled back with it). Fake mails only.
-- Output: TWO tables (step, ok, detail) — A–E, then F. A step that did not run = false.
--   A) reception / accountant refused; the browser cannot call the server-only functions.
--   B) linking: a financial manager cannot start it; the super admin's nonce → token into the vault (never in a table / the screen API);
--      a used nonce is refused.
--   C) a read mail (fake Meta receipt) is kept once (idempotent) and its charge becomes a raw row (source 'gmail').
--   D) the financial manager sees the centre mailbox only and cannot manage; the super admin sees both, edits the senders, pauses.
--   E) «افصل» removes the vault token.
--   F) the rollback body restores everything.
do $g$ begin
  if to_regclass('clinic_finance.ec_source_rows') is null then raise exception 'apply 20261201150000 first'; end if;
  if to_regclass('clinic_finance.ec_gmail_accounts') is not null then raise exception '20261201170000 already applied — this dry-run is for before the apply'; end if;
end $g$;
begin;
create temp table _r(n serial, step text, ok boolean, detail text) on commit drop;
create function pg_temp.ec_pick(p_role text, p_not uuid default null) returns table(id uuid, user_id uuid) language sql stable as $p$
  -- a real active login with this role (primary OR extra). For a refused role: no financial_manager / super_admin anywhere on the account.
  -- The financial manager picked is not also a super admin; the super admin is a different person than p_not.
  select a.id, a.user_id from public.admins a
   where a.active and a.user_id is not null and a.id is distinct from p_not
     and (a.role = p_role or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = p_role))
     and (p_role in ('financial_manager', 'super_admin') or not (a.role in ('financial_manager', 'super_admin')
          or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role in ('financial_manager', 'super_admin'))))
     and (p_role <> 'financial_manager' or not (a.role = 'super_admin' or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'super_admin')))
   order by (a.role = p_role) desc, a.created_at limit 1
$p$;
grant select, insert on _r to authenticated, service_role; grant usage on sequence _r_n_seq to authenticated, service_role;

-- ===== migration body (20261201170000_finance_expenses_gmail.sql, without begin / commit) =====

do $$ begin
  if to_regclass('clinic_finance.ec_source_rows') is null then raise exception 'طبّق 20261201150000 الأول'; end if;
  if to_regclass('clinic_finance.ec_gmail_accounts') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.ec_gmail_accounts (
  id uuid primary key default gen_random_uuid(),
  kind text not null unique check (kind in ('personal', 'center')),
  email text check (email is null or email ~ '^[^@\s]+@[^@\s]+$'),
  senders text[] not null check (cardinality(senders) between 1 and 40),
  status text not null default 'not_linked' check (status in ('not_linked', 'linked', 'paused', 'error')),
  linked_by uuid references public.admins(id), linked_at timestamptz,
  read_after timestamptz,                    -- mails older than this are not read (set at linking: 30 days back)
  last_sync_at timestamptz, last_error text, last_count int not null default 0,
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
insert into clinic_finance.ec_gmail_accounts(kind, senders) values
  ('personal', array['facebookmail.com', 'business.facebook.com', 'meta.com', 'payments-noreply@google.com', 'ads-account-noreply@google.com', 'googleadsbilling']),
  ('center', array['clinido', 'vezeeta', 'akshef', 'kafaret']);

create table clinic_finance.ec_gmail_states (
  nonce uuid primary key default gen_random_uuid(), kind text not null check (kind in ('personal', 'center')),
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), used_at timestamptz);

create table clinic_finance.ec_email_messages (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references clinic_finance.ec_gmail_accounts(id),
  message_id text not null check (length(message_id) between 4 and 200), thread_id text,
  from_addr text not null default '', subject text not null default '', sent_at timestamptz,
  raw_text text not null default '' check (length(raw_text) <= 60000),
  kind text not null check (kind in ('card_charge', 'claim', 'other', 'error')),
  extracted jsonb not null default '{}'::jsonb, source_row_ids uuid[] not null default '{}', error text,
  created_at timestamptz not null default now(),
  unique (account_id, message_id));
create index ec_email_messages_sent_idx on clinic_finance.ec_email_messages(account_id, sent_at desc);

do $$ declare t text; begin
  foreach t in array array['ec_gmail_accounts', 'ec_gmail_states', 'ec_email_messages'] loop
    execute format('alter table clinic_finance.%I enable row level security', t);
    execute format('revoke all on clinic_finance.%I from public, anon, authenticated', t);
  end loop;
end $$;

create function clinic_finance.ec_service() returns boolean language sql stable as $$
  select coalesce(auth.role(), '') = 'service_role' or session_user = 'postgres'
$$;
revoke all on function clinic_finance.ec_service() from public, anon, authenticated;

-- ---------- server only (edge function ec-gmail / ec-sync) ----------
create function public.ec_gmail_begin(p_admin uuid, p_kind text) returns uuid language plpgsql security definer set search_path = pg_catalog, public as $$
declare n uuid;
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  if p_kind not in ('personal', 'center') then raise exception 'نوع الإيميل غير معروف'; end if;
  if not exists (select 1 from public.admins a where a.id = p_admin and a.active and (a.role = 'super_admin'
                 or exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id and x.role = 'super_admin')))
    then raise exception 'ربط الإيميل للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
  delete from clinic_finance.ec_gmail_states where created_at < now() - interval '1 day';
  insert into clinic_finance.ec_gmail_states(kind, created_by) values (p_kind, p_admin) returning nonce into n;
  return n;
end $$;

-- the refresh token goes straight into the vault; the account row only says «linked»
create function public.ec_gmail_finish(p_nonce uuid, p_email text, p_refresh_token text) returns jsonb language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare st clinic_finance.ec_gmail_states%rowtype; acc clinic_finance.ec_gmail_accounts%rowtype; sname text; sid uuid;
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  select * into st from clinic_finance.ec_gmail_states where nonce = p_nonce for update;
  if not found or st.used_at is not null or st.created_at < now() - interval '15 minutes' then raise exception 'رابط الربط انتهى — دوس «اربط» تاني'; end if;
  if coalesce(p_refresh_token, '') = '' then raise exception 'جوجل ما ادّاش صلاحية دايمة — افصل التطبيق من حساب جوجل ودوس «اربط» تاني'; end if;
  update clinic_finance.ec_gmail_states set used_at = now() where nonce = p_nonce;
  select * into acc from clinic_finance.ec_gmail_accounts where kind = st.kind for update;
  sname := 'swnw_ec_gmail_' || replace(acc.id::text, '-', '');
  select id into sid from vault.secrets where name = sname;
  if sid is null then perform vault.create_secret(p_refresh_token, sname, 'مصروفات ومطالبات — Gmail للقراءة بس (' || st.kind || ')');
  else perform vault.update_secret(sid, p_refresh_token); end if;
  update clinic_finance.ec_gmail_accounts set email = lower(btrim(p_email)), status = 'linked', linked_by = st.created_by, linked_at = now(),
    read_after = coalesce(read_after, now() - interval '30 days'), last_error = null, updated_by = st.created_by, updated_at = now() where id = acc.id;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (st.created_by, 'ec_gmail_link', acc.id, jsonb_build_object('kind', st.kind, 'email', lower(btrim(p_email))));
  return jsonb_build_object('kind', st.kind, 'email', lower(btrim(p_email)));
end $$;

-- linked, active accounts with their token — for the sync only
create function public.ec_gmail_due() returns jsonb language plpgsql security definer set search_path = pg_catalog, public, vault as $$
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'email', a.email, 'senders', a.senders, 'read_after', a.read_after,
            'last_sync_at', a.last_sync_at, 'token', s.decrypted_secret)), '[]'::jsonb)
    from clinic_finance.ec_gmail_accounts a join vault.decrypted_secrets s on s.name = 'swnw_ec_gmail_' || replace(a.id::text, '-', '')
    where a.status in ('linked', 'error'));
end $$;

create function public.ec_gmail_known(p_account uuid, p_ids text[]) returns text[] language sql stable security definer set search_path = pg_catalog, public as $$
  select case when clinic_finance.ec_service() then
    coalesce((select array_agg(message_id) from clinic_finance.ec_email_messages where account_id = p_account and message_id = any(p_ids)), '{}') end
$$;

-- one mail: keep it, and its receipts as raw rows (source 'gmail'); idempotent per (account, message-id)
create function public.ec_gmail_store(p_account uuid, p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb; ids uuid[] := '{}'; rid uuid; m uuid;
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  if exists (select 1 from clinic_finance.ec_email_messages where account_id = p_account and message_id = p->>'message_id') then return jsonb_build_object('already', true); end if;
  for r in select * from jsonb_array_elements(coalesce(p->'rows', '[]'::jsonb)) loop
    if coalesce(r->>'tab', '') not in ('tx', 'oe', 'claims', 'claim_lines') or length(coalesce(r->>'row_key', '')) < 3 or jsonb_typeof(r->'payload') <> 'object' then continue; end if;
    insert into clinic_finance.ec_source_rows(source, tab, row_key, match_key, payload, payload_hash)
      values ('gmail', r->>'tab', r->>'row_key', nullif(r->>'match_key', ''), r->'payload', md5((r->'payload')::text))
      on conflict (source, tab, row_key) do nothing returning id into rid;
    if rid is not null then ids := ids || rid; end if; rid := null;
  end loop;
  insert into clinic_finance.ec_email_messages(account_id, message_id, thread_id, from_addr, subject, sent_at, raw_text, kind, extracted, source_row_ids, error)
    values (p_account, p->>'message_id', p->>'thread_id', left(coalesce(p->>'from', ''), 300), left(coalesce(p->>'subject', ''), 500), nullif(p->>'sent_at', '')::timestamptz,
            left(coalesce(p->>'raw_text', ''), 60000), coalesce(nullif(p->>'kind', ''), 'other'), coalesce(p->'extracted', '{}'::jsonb), ids, nullif(p->>'error', ''))
    returning id into m;
  return jsonb_build_object('id', m, 'rows', cardinality(ids));
end $$;

create function public.ec_gmail_synced(p_account uuid, p_ok boolean, p_count int, p_error text default null) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if not clinic_finance.ec_service() then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  update clinic_finance.ec_gmail_accounts set last_sync_at = case when p_ok then now() else last_sync_at end, last_count = coalesce(p_count, 0),
    status = case when status = 'paused' then status when p_ok then 'linked' else 'error' end, last_error = case when p_ok then null else left(p_error, 500) end
   where id = p_account;
end $$;
revoke all on function public.ec_gmail_begin(uuid, text), public.ec_gmail_finish(uuid, text, text), public.ec_gmail_due(), public.ec_gmail_known(uuid, text[]),
  public.ec_gmail_store(uuid, jsonb), public.ec_gmail_synced(uuid, boolean, int, text) from public, anon, authenticated;
grant execute on function public.ec_gmail_begin(uuid, text), public.ec_gmail_finish(uuid, text, text), public.ec_gmail_due(), public.ec_gmail_known(uuid, text[]),
  public.ec_gmail_store(uuid, jsonb), public.ec_gmail_synced(uuid, boolean, int, text) to service_role;

-- ---------- the screen's API ----------
create function public.clinic_finance_expenses_gmail(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public, vault as $$
declare me uuid := public.my_admin_id(); sa boolean := public.has_role('super_admin'); acc clinic_finance.ec_gmail_accounts%rowtype; arr text[]; sid uuid;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_finance.ec_can() then raise exception 'مصروفات ومطالبات للمالك والمدير المالي والسوبر أدمن بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  if p_action = 'list' then
    return jsonb_build_object('can_manage', sa,
      'accounts', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'kind', a.kind, 'email', a.email, 'senders', a.senders, 'status', a.status, 'linked_at', a.linked_at,
          'last_sync_at', a.last_sync_at, 'last_error', a.last_error, 'last_count', a.last_count,
          'count', (select count(*) from clinic_finance.ec_email_messages m where m.account_id = a.id)) order by a.kind = 'center' desc), '[]'::jsonb)
        from clinic_finance.ec_gmail_accounts a where sa or a.kind = 'center'),
      'messages', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'account', a.kind, 'from', m.from_addr, 'subject', m.subject, 'sent_at', m.sent_at,
          'message_id', m.message_id, 'rows', cardinality(m.source_row_ids), 'error', m.error,
          'link', 'https://mail.google.com/mail/u/' || coalesce(a.email, '0') || '/#all/' || coalesce(m.thread_id, m.message_id)) order by m.sent_at desc nulls last), '[]'::jsonb)
        from (select * from clinic_finance.ec_email_messages order by sent_at desc nulls last limit 300) m join clinic_finance.ec_gmail_accounts a on a.id = m.account_id
        where sa or a.kind = 'center'));
  elsif p_action = 'message' then
    select a.* into acc from clinic_finance.ec_email_messages m join clinic_finance.ec_gmail_accounts a on a.id = m.account_id where m.id = nullif(p->>'id', '')::uuid;
    if not found or not (sa or acc.kind = 'center') then raise exception 'الإيميل مش متاح' using errcode = '42501'; end if;
    return (select jsonb_build_object('id', m.id, 'from', m.from_addr, 'subject', m.subject, 'sent_at', m.sent_at, 'message_id', m.message_id, 'raw_text', m.raw_text,
      'extracted', m.extracted, 'kind', m.kind, 'error', m.error) from clinic_finance.ec_email_messages m where m.id = (p->>'id')::uuid);
  end if;
  -- everything below changes the linked mailboxes: the owner (super admin) only
  if not sa then raise exception 'إدارة الإيميلات المربوطة للمالك (السوبر أدمن) بس' using errcode = '42501'; end if;
  select * into acc from clinic_finance.ec_gmail_accounts where kind = p->>'kind' for update;
  if not found then raise exception 'اختار الإيميل'; end if;
  if p_action = 'senders' then
    select array_agg(distinct lower(btrim(x))) into arr from jsonb_array_elements_text(coalesce(p->'senders', '[]'::jsonb)) x where length(btrim(x)) >= 3;
    if arr is null or cardinality(arr) = 0 then raise exception 'اكتب جهة واحدة على الأقل'; end if;
    if cardinality(arr) > 40 then raise exception 'الجهات كتير — 40 بالكتير'; end if;
    update clinic_finance.ec_gmail_accounts set senders = arr, updated_by = me, updated_at = now() where id = acc.id;
  elsif p_action = 'pause' then
    update clinic_finance.ec_gmail_accounts set status = case when coalesce((p->>'on')::boolean, true) then 'paused' else 'linked' end, updated_by = me, updated_at = now()
      where id = acc.id and status <> 'not_linked';
  elsif p_action = 'unlink' then
    select id into sid from vault.secrets where name = 'swnw_ec_gmail_' || replace(acc.id::text, '-', '');
    if sid is not null then delete from vault.secrets where id = sid; end if;
    update clinic_finance.ec_gmail_accounts set status = 'not_linked', email = null, linked_by = null, linked_at = null, last_error = null, updated_by = me, updated_at = now() where id = acc.id;
  else raise exception 'إجراء غير معروف'; end if;
  insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_gmail_' || p_action, acc.id, jsonb_build_object('kind', acc.kind));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.clinic_finance_expenses_gmail(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_expenses_gmail(text, jsonb) to authenticated;


savepoint before_steps;
do $t$
declare fm uuid; fmu uuid; sa uuid; sau uuid; rcu uuid; acu uuid; e text; r text; ok boolean; n uuid; x jsonb; pa uuid; ca uuid;
  ok2 boolean;
begin
  select p.id, p.user_id into fm, fmu from pg_temp.ec_pick('financial_manager') p;
  select p.id, p.user_id into sa, sau from pg_temp.ec_pick('super_admin', fm) p;
  select p.user_id into rcu from pg_temp.ec_pick('reception') p;
  select p.user_id into acu from pg_temp.ec_pick('accountant') p;
  -- no accountant login without a finance role on the server: borrow an active non-finance, non-reception account and make it an
  -- accountant inside this transaction only (rolled back with everything else), like tests/money-scope-contracts-flags-live-rollback.sql
  if acu is null then
    select a.user_id, a.role into acu, r from public.admins a
     where a.active and a.user_id is not null
       and a.role not in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception')
       and not exists (select 1 from public.admin_extra_roles x where x.admin_id = a.id
                        and x.role in ('super_admin', 'general_manager', 'financial_manager', 'accountant', 'reception'))
     order by a.created_at limit 1;
    if acu is null then raise exception 'no active account to borrow as an accountant fixture'; end if;
    -- guard_admin_changes() lets only a super admin change a role: act as the first active primary super admin for this one update
    perform set_config('request.jwt.claim.sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1)::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', (select a.user_id from public.admins a where a.active and a.role = 'super_admin' and a.user_id is not null order by a.created_at limit 1), 'role', 'authenticated')::text, true);
    update public.admins set role = 'accountant' where user_id = acu;
    perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claims', '', true);
    insert into _r(step, ok, detail) values ('fixture accountant', true, r || ' -> accountant (in this transaction only; no real accountant without a finance role)');
  end if;
  if fmu is null or sau is null then raise exception 'missing a real financial manager / super admin with a login'; end if;
  select id into pa from clinic_finance.ec_gmail_accounts where kind = 'personal'; select id into ca from clinic_finance.ec_gmail_accounts where kind = 'center';
  foreach r in array array['reception', 'accountant'] loop
    e := case r when 'reception' then rcu::text else acu::text end;
    if e is null then insert into _r(step, ok, detail) values ('A ' || r, false, 'no active ' || r || ' login without a finance role'); continue; end if;
    perform set_config('request.jwt.claim.sub', e, true); perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true); execute 'set local role authenticated';
    ok := false; begin perform public.clinic_finance_expenses_gmail('list'); exception when insufficient_privilege then ok := true; end;
    ok2 := false; begin perform public.ec_gmail_due(); exception when others then ok2 := sqlerrm like '%permission denied%' or sqlstate = '42501'; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('A ' || r || ' refused', ok and ok2, 'screen API 42501, server functions not callable');
  end loop;

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true); perform set_config('request.jwt.claim.role', 'service_role', true);
  execute 'set local role service_role';
  ok := false; begin perform public.ec_gmail_begin(fm, 'center'); exception when insufficient_privilege then ok := true; end;
  n := public.ec_gmail_begin(sa, 'personal');
  x := public.ec_gmail_finish(n, 'dryrun.owner@example.com', 'DRYRUN-FAKE-REFRESH-TOKEN');
  ok2 := false; begin perform public.ec_gmail_finish(n, 'x@example.com', 'X'); exception when others then ok2 := sqlerrm like '%انتهى%'; end;
  x := public.ec_gmail_due();
  execute 'reset role';
  insert into _r(step, ok, detail) values ('B link', ok and ok2 and (select status = 'linked' from clinic_finance.ec_gmail_accounts where id = pa)
    and x->0->>'token' = 'DRYRUN-FAKE-REFRESH-TOKEN', 'FM refused, SA linked, token only in the vault, nonce single-use');
  execute 'set local role service_role';

  x := public.ec_gmail_store(pa, jsonb_build_object('message_id', 'dryrun0000000001', 'from', 'Meta <advertise-noreply@facebookmail.com>', 'subject', 'DRYRUN receipt',
    'raw_text', 'fake receipt text', 'kind', 'card_charge', 'rows', jsonb_build_array(jsonb_build_object('tab', 'tx', 'row_key', 'gmail|dryrun0000000001|1',
      'match_key', '2030-01-20|111.11|DRYRUNG1', 'payload', jsonb_build_object('date', '2030-01-20', 'month', '2030-01', 'kind', 'charge', 'amount', 111.11, 'vendor', 'Meta Platforms', 'op_code', 'DRYRUNG1')))));
  ok := (x->>'rows')::int = 1;
  x := public.ec_gmail_store(pa, '{"message_id":"dryrun0000000001"}'::jsonb);
  execute 'reset role';
  insert into _r(step, ok, detail) values ('C store mail', ok and x->>'already' = 'true'
    and exists (select 1 from clinic_finance.ec_source_rows where source = 'gmail' and row_key = 'gmail|dryrun0000000001|1'), 'mail kept once, charge → raw row (gmail)');

  perform set_config('request.jwt.claims', json_build_object('sub', fmu, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', fmu::text, true); execute 'set local role authenticated';
  x := public.clinic_finance_expenses_gmail('list');
  ok := jsonb_array_length(x->'accounts') = 1 and x->'accounts'->0->>'kind' = 'center' and jsonb_array_length(x->'messages') = 0 and not (x::text like '%DRYRUN-FAKE%');
  ok2 := false; begin perform public.clinic_finance_expenses_gmail('pause', '{"kind":"center"}'); exception when insufficient_privilege then ok2 := true; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', sau, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sau::text, true); execute 'set local role authenticated';
  x := public.clinic_finance_expenses_gmail('list');
  perform public.clinic_finance_expenses_gmail('senders', '{"kind":"center","senders":["clinido.com","vezeeta.com"]}');
  perform public.clinic_finance_expenses_gmail('pause', '{"kind":"personal","on":true}');
  insert into _r(step, ok, detail) values ('D who sees what', ok and ok2 and jsonb_array_length(x->'accounts') = 2 and jsonb_array_length(x->'messages') = 1 and not (x::text like '%DRYRUN-FAKE%'),
    'FM: centre only, cannot manage; SA: both + the mail; the token never in the answer');
  perform public.clinic_finance_expenses_gmail('unlink', '{"kind":"personal"}');
  execute 'reset role';
  insert into _r(step, ok, detail) values ('E unlink', not exists (select 1 from vault.secrets where name = 'swnw_ec_gmail_' || replace(pa::text, '-', ''))
    and (select senders = array['clinido.com', 'vezeeta.com'] from clinic_finance.ec_gmail_accounts where id = ca)
    and (select status = 'not_linked' from clinic_finance.ec_gmail_accounts where id = pa), 'vault token removed, senders saved');
end $t$;
select step, ok, detail from _r order by n;   -- table 1

-- F) undo the steps, then the rollback body (without begin / commit)
rollback to savepoint before_steps;
do $$ begin
  if to_regclass('clinic_finance.ec_gmail_accounts') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.ec_email_messages) then raise exception 'فيه إيميلات اتقرت واتحفظت — الرجوع محتاج قرار المالك'; end if;
end $$;
delete from vault.secrets where name in (select 'swnw_ec_gmail_' || replace(id::text, '-', '') from clinic_finance.ec_gmail_accounts);
drop function public.clinic_finance_expenses_gmail(text, jsonb);
drop function public.ec_gmail_synced(uuid, boolean, int, text), public.ec_gmail_store(uuid, jsonb), public.ec_gmail_known(uuid, text[]), public.ec_gmail_due(),
  public.ec_gmail_finish(uuid, text, text), public.ec_gmail_begin(uuid, text);
drop table clinic_finance.ec_email_messages, clinic_finance.ec_gmail_states, clinic_finance.ec_gmail_accounts;
drop function clinic_finance.ec_service();

select 'F rollback body' step, to_regclass('clinic_finance.ec_gmail_accounts') is null and to_regprocedure('public.ec_gmail_due()') is null
  and not exists (select 1 from vault.secrets where name like 'swnw_ec_gmail_%') ok, 'tables, functions and vault tokens gone' detail;   -- table 2
rollback;
