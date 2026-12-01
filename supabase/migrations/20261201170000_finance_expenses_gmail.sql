-- «مصروفات ومطالبات» PR3 — «الإيميلات المربوطة» (owner via main chat 7, 2026-12-01: «اربط إيميلي وإيميل المركز للقراءة بس»). Help 424.
--   * Two Gmail accounts, READ ONLY (scope gmail.readonly — no reply, no delete, no send, no label change):
--       personal  = م. محمد's own mail — ONLY Meta and Google Ads / Payments receipts are read (his card charges);
--       center    = the centre's mail — ONLY the booking platforms (CliniDo, فيزيتا, اكشف …) are read (their claims and case lines).
--     Each account has its own sender filter (owner can edit; super admin only). Nothing else in either mailbox is ever fetched.
--   * Linking: the owner (super admin) presses «اربط» and signs in to Google himself in the browser. The refresh token is stored ONLY in
--     the server vault (secret 'swnw_ec_gmail_<account id>'); no table, screen or log ever shows it. «افصل» deletes it.
--   * Every e-mail read is kept for reference: the message-id, sender, subject, date, the plain text of the mail (no attachments; capped
--     at 60,000 characters), what was extracted, and a link to it in Gmail. Receipts become raw rows (source 'gmail') in
--     clinic_finance.ec_source_rows — the same table as the sheet and the messages, with the same match keys, so a charge or a claim that
--     also comes from the sheet is never counted twice (the sheet wins for claims; the first seen wins for charges).
--   * Who sees what: the super admin (owner) sees both accounts and their mails; the financial manager sees the CENTRE account only
--     (the personal mailbox is Mohamed's). Linking, the sender filters, pause and «افصل» are super admin only.
-- Requires 20261201150000 (+ 20261201160000 for the order of the files only). New server secrets at apply time (owner approval in main
-- chat): GOOGLE_OAUTH_CLIENT_ID, GOOGLE_OAUTH_CLIENT_SECRET (a Google Cloud OAuth client of the centre — steps in docs/EXPENSES-CLAIMS.md).
-- Rollback: supabase/rollbacks/20261201170000_finance_expenses_gmail.rollback.sql
begin;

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

commit;
