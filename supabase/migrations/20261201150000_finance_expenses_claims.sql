-- «مصروفات ومطالبات» — accounting tab section (owner-approved mockups 2026-12-01: docs/ui-references/mockups/20261201/ads-claims.html
-- + claims-audit.html on claude/mockups-20261130; place/name/permissions decided by the owner through main chat 7). Help 424.
-- PR1 of 3 (PR2 «إضافة سحبة من رسالة», PR3 linked e-mails feed the SAME raw table).
--
--   * ONE raw table for every source (sheet now; gmail / message later): clinic_finance.ec_source_rows, unique per (source, tab, row_key).
--     row_key never contains the card's last 4 digits (the e-mail chat fills them in later — the row must not be duplicated); a
--     cross-source match_key (date|amount|operation code) stops the same charge being posted twice when it arrives from two sources.
--     Rows are written ONLY by the server sync (service role, public.ec_ingest) — never from the browser.
--   * Classification (clinic_finance.ec_movements): card 4650 (setting) = the centre's card → expense / Cr 0102010304 «الفيزا»;
--     any other card (1403 / 3319 / 6090 / blank) = م. محمد's cards → expense / Cr 3312 «جاري الشريك — م. محمد» (the centre owes him).
--     The sheet cancels each 4650 charge with a «سداد» line whose code ends in -C — that mirror is never posted.
--     Expense account by vendor (ec_vendor_accounts, longest pattern wins): Facebook/Meta ads (whole «سجل الحركات» tab, DCC fees
--     included) → 05050801; Claude / Google / Contabo / ElevenLabs / OpenAI / Supabase → the NEW account under 0505 «مصروفات اشتراكات
--     برامج وخدمات إلكترونية» (first free code); Uber → 05051001 «م . انتقالات» (050510 is a parent, not postable). Unknown vendor = «محتاج تصنيف» and never posts by itself.
--   * Posting starts at 2026-12-06 (owner's clean start; setting). Earlier rows are shown from the file only; م. محمد's 3312 opening
--     balance must go through the accountant's general opening — shown as a note, never posted automatically.
--   * «دفعة سحوبات»: a financial manager / super admin asks (all eligible new rows), ANOTHER of them approves → one entry per row
--     (source 'ec_card_charge', source_id = the raw row). Rows changed in the file after posting are flagged, never re-posted.
--   * «سدّد لمحمد» = a «صرف للشريك» request in the existing partner account (clinic_finance.partner_moves, 3312), approved by another
--     person through the existing public.clinic_finance_partner('review'). After it posts, the sheet line is queued (outbox).
--   * Platform claims: «سدّد المستحق» = the green (first-visit) commission only. Approved by another person, it runs the EXISTING
--     platform path: a period audit (ours from month_end_lines, theirs = the claim, agreed = green) approved through
--     public.clinic_finance_month_end('audit_review'), then the settlement through ('settle_review') — Dr 2112 / Cr cash/bank.
--     The rest of the claim stays «محل اعتراض». The claim's sheet row is updated from the outbox after the posting.
--   * Claim audit: each claim line vs reception (live workspace) by name + doctor + day: first / repeat / absent / review, plus the
--     platform's visits missing from the claim. Rule (owner): commission only on the patient's FIRST visit to the centre, any route.
--   * Access: financial_manager or super_admin only (the owner is super_admin). Everything else is refused (42501).
-- Requires: partner accounts (20261126120000), platform audit (20261126180000). The hourly cron + vault secret are a SEPARATE
-- migration (20261201150100) applied only after the owner approves the secret.
-- Rollback: supabase/rollbacks/20261201150000_finance_expenses_claims.rollback.sql
begin;

do $$ begin
  if to_regclass('clinic_finance.partner_moves') is null or to_regprocedure('public.clinic_finance_partner(text,jsonb)') is null
    then raise exception 'طبّق حساب الشريك (20261126120000) أولًا'; end if;
  if to_regclass('clinic_finance.platform_audits') is null or to_regprocedure('public.clinic_finance_month_end(text,jsonb)') is null
    then raise exception 'طبّق مراجعة المنصات (20261126180000) أولًا'; end if;
  if to_regprocedure('clinic_finance.next_chart_code(text)') is null then raise exception 'ترقيم شجرة الحسابات غير موجود'; end if;
  if (select count(*) from clinic_finance.accounts where code in ('0505', '05050801', '05051001', '0102010304', '3312', '2112', '5233', '1111', '1112')) <> 9
    then raise exception 'حسابات ناقصة: 0505 / 05050801 / 05051001 / 0102010304 / 3312 / 2112 / 5233 / 1111 / 1112'; end if;
  if not exists (select 1 from clinic_finance.partners where account = '3312') then raise exception 'شريك 3312 غير موجود'; end if;
  if to_regclass('clinic_finance.ec_source_rows') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

-- ---------- accounts: «الفيزا» back to active (it was archived as an empty leaf on 2026-11-25), the new subscriptions account ----------
create table clinic_finance.ec_saved_state(name text primary key, detail jsonb not null);
alter table clinic_finance.ec_saved_state enable row level security;
revoke all on clinic_finance.ec_saved_state from public, anon, authenticated;
insert into clinic_finance.ec_saved_state
  select 'visa_config', to_jsonb(c) from clinic_finance.account_config c where c.code = '0102010304';
insert into clinic_finance.ec_saved_state
  select 'visa_breakdown', to_jsonb(b) from clinic_finance.breakdown_archived b where b.code = '0102010304'
  on conflict do nothing;
update clinic_finance.account_config set archived = false, active = true, revision = revision + 1 where code = '0102010304' and (archived or not active);
delete from clinic_finance.breakdown_archived where code = '0102010304';

do $$ declare v text; begin
  v := clinic_finance.next_chart_code('0505');
  insert into clinic_finance.accounts(code, name, kind) values (v, 'مصروفات اشتراكات برامج وخدمات إلكترونية', 'expense');
  insert into clinic_finance.account_config(code, parent_code, is_system, is_postable) values (v, '0505', false, true);
  insert into clinic_finance.ec_saved_state values ('subs_account', jsonb_build_object('code', v));
end $$;

-- ---------- settings ----------
create table clinic_finance.ec_settings (
  id boolean primary key default true check (id),
  posting_from date not null default date '2026-12-06',
  center_card_last4 text not null default '4650' check (center_card_last4 ~ '^[0-9]{4}$'),
  center_card_account text not null references clinic_finance.accounts(code) default '0102010304',
  partner_account text not null references clinic_finance.accounts(code) default '3312',
  sheet_id text not null default '1iWLoprZNt-F2GTEhpTs6JiOYV5mq7YfIbN7ugAfx_ik',
  last_sync_at timestamptz, last_sync_ok boolean, last_sync_error text, last_sync_counts jsonb not null default '{}'::jsonb,
  sheet_write_ok_at timestamptz, file_closing numeric(14,2), file_closing_month text,
  updated_by uuid references public.admins(id), updated_at timestamptz not null default now());
insert into clinic_finance.ec_settings(id) values (true);

create table clinic_finance.ec_vendor_accounts (
  pattern text primary key check (pattern = lower(btrim(pattern)) and length(pattern) between 2 and 60),
  account text not null references clinic_finance.accounts(code),
  created_by uuid references public.admins(id), created_at timestamptz not null default now());
insert into clinic_finance.ec_vendor_accounts(pattern, account)
  select x.p, case x.k when 'ads' then '05050801' when 'move' then '05051001' else (select detail->>'code' from clinic_finance.ec_saved_state where name = 'subs_account') end
  from (values ('facebook', 'ads'), ('facebk', 'ads'), ('meta', 'ads'), ('فيسبوك', 'ads'), ('google ads', 'ads'),
               ('claude', 'subs'), ('anthropic', 'subs'), ('google', 'subs'), ('جوجل', 'subs'), ('contabo', 'subs'),
               ('elevenlabs', 'subs'), ('openai', 'subs'), ('chatgpt', 'subs'), ('supabase', 'subs'),
               ('uber', 'move'), ('اوبر', 'move')) x(p, k);

-- ---------- raw rows (every source) ----------
create table clinic_finance.ec_source_rows (
  id uuid primary key default gen_random_uuid(),
  source text not null check (source in ('sheet', 'gmail', 'message')),
  tab text not null check (tab in ('tx', 'oe', 'claims', 'claim_lines')),
  row_key text not null check (length(row_key) between 3 and 300),
  match_key text,
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  payload_hash text not null,
  first_seen_at timestamptz not null default now(), last_seen_at timestamptz not null default now(), missing_since timestamptz,
  unique (source, tab, row_key));
create index ec_source_rows_tab_idx on clinic_finance.ec_source_rows(tab) where missing_since is null;
create index ec_source_rows_match_idx on clinic_finance.ec_source_rows(match_key) where match_key is not null;

-- ---------- posting batches ----------
create table clinic_finance.ec_post_batches (
  id uuid primary key default gen_random_uuid(),
  row_ids uuid[] not null check (cardinality(row_ids) between 1 and 2000),
  total numeric(14,2) not null check (total > 0), center_total numeric(14,2) not null default 0, partner_total numeric(14,2) not null default 0,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), token uuid not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  unique (created_by, token));
create table clinic_finance.ec_row_posts (
  row_id uuid primary key references clinic_finance.ec_source_rows(id),
  batch_id uuid not null references clinic_finance.ec_post_batches(id), entry_id uuid not null,
  debit_account text not null, credit_account text not null, amount numeric(14,2) not null, posted_hash text not null,
  posted_at timestamptz not null default now());

-- ---------- payments to م. محمد (existing partner path) and platform claim payments ----------
create table clinic_finance.ec_partner_payments (
  move_id uuid primary key references clinic_finance.partner_moves(id),
  created_at timestamptz not null default now());

create table clinic_finance.ec_claim_links (
  line_id uuid primary key references clinic_finance.ec_source_rows(id),
  appointment_id uuid references clinic_reception.appointments(id),
  first_ok boolean not null default false,
  confirmed_by uuid not null references public.admins(id), confirmed_at timestamptz not null default now());

create table clinic_finance.ec_claim_payments (
  id uuid primary key default gen_random_uuid(),
  claim_row_id uuid not null references clinic_finance.ec_source_rows(id),
  party text not null check (party in ('vezeeta', 'clinidu', 'akshef', 'kafaret')), month date not null check (month = date_trunc('month', month)::date),
  claim_no text not null, claim_amount numeric(14,2) not null check (claim_amount >= 0),
  amount numeric(14,2) not null check (amount > 0 and amount <= 10000000),
  summary jsonb not null default '{}'::jsonb,
  method text not null check (method in ('cash', 'bank')), reference text not null check (length(btrim(reference)) between 2 and 120), note text,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(), token uuid not null,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  reviewed_by uuid references public.admins(id), reviewed_at timestamptz, review_note text,
  audit_id uuid references clinic_finance.platform_audits(id), settlement_id uuid references clinic_finance.month_end_settlements(id),
  unique (created_by, token));

-- ---------- sheet write-back queue (server only) ----------
create table clinic_finance.ec_sheet_outbox (
  id uuid primary key default gen_random_uuid(),
  op text not null check (op in ('payment_row', 'claim_paid')),
  ref_id uuid not null, payload jsonb not null,
  status text not null default 'pending' check (status in ('pending', 'done')),
  attempts int not null default 0, last_error text, leased_until timestamptz,
  created_at timestamptz not null default now(), done_at timestamptz,
  unique (op, ref_id));

do $$ declare t text; begin
  foreach t in array array['ec_settings', 'ec_vendor_accounts', 'ec_source_rows', 'ec_post_batches', 'ec_row_posts', 'ec_partner_payments',
                           'ec_claim_links', 'ec_claim_payments', 'ec_sheet_outbox'] loop
    execute format('alter table clinic_finance.%I enable row level security', t);
    execute format('revoke all on clinic_finance.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ---------- helpers ----------
create function clinic_finance.ec_norm(t text) returns text language sql immutable as $$
  select btrim(regexp_replace(regexp_replace(regexp_replace(
    translate(lower(coalesce(t, '')), '٠١٢٣٤٥٦٧٨٩أإآٱةىؤئـ', '0123456789ااااهيوي'),
    '[ً-ٰٟ]', '', 'g'), '[^0-9a-zء-ي ]+', ' ', 'g'), '\s+', ' ', 'g'))
$$;
-- person names: «عبد الله» = «عبدالله», «أبو بكر» = «ابوبكر»
create function clinic_finance.ec_pname(t text) returns text language sql immutable as $$
  select regexp_replace(regexp_replace(clinic_finance.ec_norm(t), '(^| )(عبد|ابو) ', '\1\2', 'g'), '(^| )(عبد|ابو) ', '\1\2', 'g')
$$;
-- doctor names: titles off
create function clinic_finance.ec_dname(t text) returns text language sql immutable as $$
  select btrim(regexp_replace(clinic_finance.ec_pname(t) || ' ', '^((د|دكتور|دكتوره|dr|prof|ا|استاذ|استاذه) )+', ''))
$$;
create function clinic_finance.ec_name_score(a text, b text) returns int language plpgsql immutable as $$
declare na text := clinic_finance.ec_pname(a); nb text := clinic_finance.ec_pname(b); ta text[]; tb text[]; common int;
begin
  if na = '' or nb = '' then return 0; end if;
  if na = nb then return 3; end if;
  ta := string_to_array(na, ' '); tb := string_to_array(nb, ' ');
  if cardinality(ta) >= 2 and cardinality(tb) >= 2 and ta[1] = tb[1] and ta[2] = tb[2] then return 2; end if;
  if nb like na || ' %' or na like nb || ' %' then return 2; end if;
  select count(*) into common from (select unnest(ta) intersect select unnest(tb)) z;
  if ta[1] = tb[1] or common >= 2 then return 1; end if;
  return 0;
end $$;
create function clinic_finance.ec_doc_match(claim_doc text, provider text) returns boolean language plpgsql immutable as $$
declare a text := clinic_finance.ec_dname(claim_doc); b text := clinic_finance.ec_dname(provider); ta text[]; tb text[];
begin
  if a = '' or b = '' then return false; end if;
  if a = b or b like a || ' %' or a like b || ' %' then return true; end if;
  ta := string_to_array(a, ' '); tb := string_to_array(b, ' ');
  return cardinality(ta) >= 2 and cardinality(tb) >= 2 and ta[1] = tb[1] and ta[2] = tb[2];
end $$;
create function clinic_finance.ec_party(t text) returns text language sql immutable as $$
  select case when n ~ '(clinido|clinidu|كلينيدو|كلينكدو)' then 'clinidu' when n ~ '(vezeeta|فيزيتا)' then 'vezeeta'
              when n ~ '(akshef|اكشف)' then 'akshef' when n ~ '(kafaret|كفاره)' then 'kafaret' end
  from (select clinic_finance.ec_norm(t) n) z
$$;
create function clinic_finance.ec_num(t text) returns numeric language plpgsql immutable as $$
begin return round(replace(replace(coalesce(t, ''), ',', ''), ' ', '')::numeric, 2); exception when others then return null; end $$;
create function clinic_finance.ec_day(t text) returns date language plpgsql immutable as $$
begin if t ~ '^\d{4}-\d{2}-\d{2}$' then return t::date; end if; return null; exception when others then return null; end $$;
create function clinic_finance.ec_vendor_account(p_vendor text, p_tab text) returns text language sql stable security definer set search_path = pg_catalog, public as $$
  select case when p_tab = 'tx' then (select account from clinic_finance.ec_vendor_accounts where pattern = 'facebook')
    else (select v.account from clinic_finance.ec_vendor_accounts v where position(clinic_finance.ec_norm(v.pattern) in clinic_finance.ec_norm(p_vendor)) > 0
          order by length(v.pattern) desc, v.pattern limit 1) end
$$;
-- an expense account one can post to: kind 'expense' or anywhere under the expenses tree (05…), active, not archived, postable
-- (accounts without an account_config row count as active / postable, like the ledger itself)
create function clinic_finance.ec_expense_ok(p_code text) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.accounts a left join clinic_finance.account_config c on c.code = a.code
                 where a.code = p_code and (a.kind = 'expense' or a.code like '05%')
                   and coalesce(c.active, true) and not coalesce(c.archived, false) and coalesce(c.is_postable, true))
$$;
create function clinic_finance.ec_can() returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select public.my_admin_id() is not null and (public.has_role('financial_manager') or public.has_role('super_admin'))
$$;
do $$ declare f text; begin
  foreach f in array array['ec_norm(text)', 'ec_pname(text)', 'ec_dname(text)', 'ec_name_score(text,text)', 'ec_doc_match(text,text)', 'ec_party(text)',
                           'ec_num(text)', 'ec_day(text)', 'ec_vendor_account(text,text)', 'ec_can()', 'ec_expense_ok(text)'] loop
    execute 'revoke all on function clinic_finance.' || f || ' from public, anon, authenticated';
  end loop;
end $$;

do $$ declare c text; begin
  foreach c in array array['05050801', '05051001', (select detail->>'code' from clinic_finance.ec_saved_state where name = 'subs_account')] loop
    if not clinic_finance.ec_expense_ok(c) then raise exception 'حساب المصروف % مش متاح للقيد (نوعه / مؤرشف / مش postable)', c; end if;
  end loop;
end $$;

-- classified movements (sheet tabs «سجل الحركات» = tx, «اشتراكات ومصروفات أخرى» = oe; later gmail / message with the same payload)
create function clinic_finance.ec_movements() returns table(id uuid, source text, tab text, day date, month text, time_text text, kind text, amount numeric,
  vendor text, description text, op_code text, card_last4 text, verification text, notes text, source_label text, source_file text, sheet_row int,
  match_key text, class text, debit_account text, credit_account text, posted boolean, changed boolean, pending_batch boolean, duplicate_of uuid)
language sql stable security definer set search_path = pg_catalog, public as $$
  with st as (select * from clinic_finance.ec_settings where id),
  r as (
    select s.*, clinic_finance.ec_day(s.payload->>'date') d, coalesce(nullif(s.payload->>'month', ''), left(s.payload->>'date', 7)) m,
           s.payload->>'kind' k, clinic_finance.ec_num(s.payload->>'amount') amt, coalesce(s.payload->>'vendor', '') ven,
           coalesce(s.payload->>'op_code', '') code, coalesce(s.payload->>'card_last4', '') card
    from clinic_finance.ec_source_rows s where s.tab in ('tx', 'oe') and s.missing_since is null),
  c as (
    select r.*, case
        when r.k = 'payment' and r.card = st.center_card_last4 and r.code ~* '-c$' then 'center_offset'
        when r.k = 'payment' and r.code ~* '^ssmpd-' then 'dashboard_payment'
        when r.k = 'payment' then 'payment'
        when r.card = st.center_card_last4 then 'center_card'
        else 'partner_card' end cls, st.center_card_account cacc, st.partner_account pacc
    from r cross join st)
  select c.id, c.source, c.tab, c.d, c.m, c.payload->>'time', c.k, c.amt, c.ven, c.payload->>'description', c.code, c.card,
         c.payload->>'verification', c.payload->>'notes', c.payload->>'source_label', c.payload->>'source_file', nullif(c.payload->>'sheet_row', '')::int,
         c.match_key, c.cls,
         case when c.cls in ('center_card', 'partner_card') then clinic_finance.ec_vendor_account(c.ven, c.tab) end,
         case c.cls when 'center_card' then c.cacc when 'partner_card' then c.pacc end,
         p.row_id is not null, p.row_id is not null and p.posted_hash <> c.payload_hash,
         exists (select 1 from clinic_finance.ec_post_batches b where b.status = 'pending' and c.id = any(b.row_ids)),
         (select o.id from clinic_finance.ec_source_rows o where c.match_key is not null and o.match_key = c.match_key and o.source <> c.source
            and o.missing_since is null and (o.first_seen_at, o.id) < (c.first_seen_at, c.id) order by o.first_seen_at, o.id limit 1)
  from c left join clinic_finance.ec_row_posts p on p.row_id = c.id
$$;
revoke all on function clinic_finance.ec_movements() from public, anon, authenticated;


-- what the centre owes م. محمد: the sheet's own sum (charges − payments, every sheet row) + charges that came ONLY from another source
-- (a message / e-mail with no sheet row of the same match key yet)
create function clinic_finance.ec_partner_file_balance() returns table(file numeric, extra numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(case when m.kind = 'charge' then m.amount else -m.amount end) filter (where m.source = 'sheet'), 0),
         coalesce(sum(case when m.kind = 'charge' then m.amount else -m.amount end) filter (where m.source <> 'sheet' and m.duplicate_of is null
           and not exists (select 1 from clinic_finance.ec_source_rows s where s.source = 'sheet' and s.missing_since is null and m.match_key is not null and s.match_key = m.match_key)), 0)
  from clinic_finance.ec_movements() m
$$;
revoke all on function clinic_finance.ec_partner_file_balance() from public, anon, authenticated;

-- ---------- server ingest (service role only; called by the ec-sync edge function) ----------
-- p: {source, tabs: ['tx','oe','claims','claim_lines'] (the tabs read completely this run), rows: [{tab,row_key,match_key,payload}], ok, error}
create function public.ec_ingest(p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare src text := p->>'source'; x jsonb; ins int := 0; upd int := 0; gone int := 0; tabs text[]; seen uuid[] := '{}'; rid uuid; h text; old text;
begin
  if coalesce(auth.role(), '') <> 'service_role' and session_user <> 'postgres' then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  if src is null or src not in ('sheet', 'gmail', 'message') then raise exception 'مصدر غير معروف'; end if;
  if coalesce((p->>'ok')::boolean, true) = false then
    update clinic_finance.ec_settings set last_sync_at = now(), last_sync_ok = false, last_sync_error = left(coalesce(p->>'error', 'تعذر القراءة'), 500) where id;
    return jsonb_build_object('ok', false);
  end if;
  select coalesce(array_agg(t), '{}') into tabs from jsonb_array_elements_text(coalesce(p->'tabs', '[]'::jsonb)) t where t in ('tx', 'oe', 'claims', 'claim_lines');
  for x in select * from jsonb_array_elements(coalesce(p->'rows', '[]'::jsonb)) loop
    if coalesce(x->>'tab', '') not in ('tx', 'oe', 'claims', 'claim_lines') or length(coalesce(x->>'row_key', '')) < 3 or jsonb_typeof(x->'payload') <> 'object' then continue; end if;
    h := md5((x->'payload')::text);
    select id, payload_hash into rid, old from clinic_finance.ec_source_rows where source = src and tab = x->>'tab' and row_key = x->>'row_key';
    if rid is null then
      insert into clinic_finance.ec_source_rows(source, tab, row_key, match_key, payload, payload_hash)
        values (src, x->>'tab', x->>'row_key', nullif(x->>'match_key', ''), x->'payload', h) returning id into rid;
      ins := ins + 1;
    else
      update clinic_finance.ec_source_rows set payload = x->'payload', payload_hash = h, match_key = nullif(x->>'match_key', ''), last_seen_at = now(), missing_since = null
        where id = rid;
      if old <> h then upd := upd + 1; end if;
    end if;
    seen := seen || rid; rid := null;
  end loop;
  update clinic_finance.ec_source_rows set missing_since = now()
    where source = src and tab = any(tabs) and missing_since is null and not (id = any(seen));
  get diagnostics gone = row_count;
  update clinic_finance.ec_settings set last_sync_at = now(), last_sync_ok = true, last_sync_error = null,
    last_sync_counts = jsonb_build_object('new', ins, 'changed', upd, 'missing', gone, 'rows', cardinality(seen)),
    file_closing = coalesce(clinic_finance.ec_num(p->>'closing'), file_closing), file_closing_month = coalesce(nullif(p->>'closing_month', ''), file_closing_month) where id;
  return jsonb_build_object('ok', true, 'new', ins, 'changed', upd, 'missing', gone);
end $$;
revoke all on function public.ec_ingest(jsonb) from public, anon, authenticated;
grant execute on function public.ec_ingest(jsonb) to service_role;

create function public.ec_outbox_lease(p_limit int default 20) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare r jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role' and session_user <> 'postgres' then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  with c as (select id from clinic_finance.ec_sheet_outbox where status = 'pending' and (leased_until is null or leased_until < now())
             order by created_at limit least(greatest(coalesce(p_limit, 20), 1), 50) for update skip locked),
  u as (update clinic_finance.ec_sheet_outbox o set leased_until = now() + interval '5 minutes', attempts = o.attempts + 1 from c where o.id = c.id returning o.*)
  select coalesce(jsonb_agg(jsonb_build_object('id', u.id, 'op', u.op, 'payload', u.payload) order by u.created_at), '[]'::jsonb) into r from u;
  return r;
end $$;
create function public.ec_outbox_ack(p_id uuid, p_ok boolean, p_error text default null) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and session_user <> 'postgres' then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  if p_ok then
    update clinic_finance.ec_sheet_outbox set status = 'done', done_at = now(), leased_until = null, last_error = null where id = p_id;
    update clinic_finance.ec_settings set sheet_write_ok_at = now() where id;
  else
    update clinic_finance.ec_sheet_outbox set leased_until = null, last_error = left(coalesce(p_error, 'تعذر الكتابة'), 500) where id = p_id;
  end if;
end $$;
revoke all on function public.ec_outbox_lease(int), public.ec_outbox_ack(uuid, boolean, text) from public, anon, authenticated;
grant execute on function public.ec_outbox_lease(int), public.ec_outbox_ack(uuid, boolean, text) to service_role;

-- a «صرف للشريك» that came from this screen: once approved (posted), queue the «سداد» line for the sheet
create function clinic_finance.ec_partner_move_posted() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if new.status = 'approved' and old.status = 'pending' and exists (select 1 from clinic_finance.ec_partner_payments where move_id = new.id) then
    insert into clinic_finance.ec_sheet_outbox(op, ref_id, payload) values ('payment_row', new.id, jsonb_build_object(
      'code', 'SSMPD-' || upper(left(replace(new.id::text, '-', ''), 10)),
      'date', to_char(new.reviewed_at at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'time', to_char(new.reviewed_at at time zone 'Africa/Cairo', 'HH24:MI'),
      'month', to_char(new.reviewed_at at time zone 'Africa/Cairo', 'YYYY-MM'), 'amount', new.amount,
      'description', 'سداد لمحمد من الداشبورد',
      'notes', (case new.method when 'cash' then 'كاش من الخزينة الرئيسية' else 'تحويل بنكي' end) || coalesce(' — ' || new.reference, '') || ' — ' || new.reason))
    on conflict (op, ref_id) do nothing;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.ec_partner_move_posted() from public, anon, authenticated;
create trigger ec_partner_move_posted after update of status on clinic_finance.partner_moves for each row execute function clinic_finance.ec_partner_move_posted();

-- the case lines of one claim: from the sheet when the sheet has any, otherwise from the other source (e-mail) — never both
create function clinic_finance.ec_claim_line_rows(p_party text, p_claim_no text) returns setof clinic_finance.ec_source_rows
language sql stable security definer set search_path = pg_catalog, public as $$
  select l.* from clinic_finance.ec_source_rows l
   where l.tab = 'claim_lines' and l.missing_since is null and clinic_finance.ec_party(l.payload->>'platform') = p_party and l.payload->>'claim_no' = p_claim_no
     and (l.source = 'sheet' or not exists (select 1 from clinic_finance.ec_source_rows o where o.tab = 'claim_lines' and o.source = 'sheet' and o.missing_since is null
          and clinic_finance.ec_party(o.payload->>'platform') = p_party and o.payload->>'claim_no' = p_claim_no))
$$;
revoke all on function clinic_finance.ec_claim_line_rows(text, text) from public, anon, authenticated;

-- ---------- claims ----------
create function clinic_finance.ec_claims() returns table(id uuid, party text, platform text, month date, claim_no text, claim_date date, due_date date,
  amount numeric, file_paid numeric, file_remaining numeric, file_status text, details text, source_label text, lines int, our_paid numeric, our_pending numeric)
language sql stable security definer set search_path = pg_catalog, public as $$
  select s.id, clinic_finance.ec_party(s.payload->>'platform'), s.payload->>'platform',
         (case when s.payload->>'month' ~ '^\d{4}-\d{2}$' then (s.payload->>'month' || '-01')::date end),
         s.payload->>'claim_no', clinic_finance.ec_day(s.payload->>'claim_date'), clinic_finance.ec_day(s.payload->>'due_date'),
         coalesce(clinic_finance.ec_num(s.payload->>'amount'), 0), coalesce(clinic_finance.ec_num(s.payload->>'paid_amount'), 0),
         clinic_finance.ec_num(s.payload->>'remaining'), s.payload->>'status', s.payload->>'details', s.payload->>'source',
         (select count(*)::int from clinic_finance.ec_claim_line_rows(clinic_finance.ec_party(s.payload->>'platform'), s.payload->>'claim_no')),
         coalesce((select sum(z.amount) from clinic_finance.ec_claim_payments z where z.claim_row_id = s.id and z.status = 'approved'), 0),
         coalesce((select sum(z.amount) from clinic_finance.ec_claim_payments z where z.claim_row_id = s.id and z.status = 'pending'), 0)
  from clinic_finance.ec_source_rows s where s.tab = 'claims' and s.missing_since is null
    and (s.source = 'sheet' or not exists (select 1 from clinic_finance.ec_source_rows o where o.tab = 'claims' and o.source = 'sheet' and o.missing_since is null
          and clinic_finance.ec_party(o.payload->>'platform') = clinic_finance.ec_party(s.payload->>'platform') and o.payload->>'claim_no' = s.payload->>'claim_no'))
$$;
revoke all on function clinic_finance.ec_claims() from public, anon, authenticated;

-- case by case (names stay on the server and go only to the allowed roles)
create function clinic_finance.ec_claim_audit(p_claim uuid) returns jsonb language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare cl record; ln record; best record; near record; lk clinic_finance.ec_claim_links%rowtype; out jsonb := '[]'::jsonb; extra jsonb;
  d date; verdict text; note text; due numeric; prior record; matched uuid[] := '{}'; arch date; mfrom date; mto date;
  n_first int := 0; n_rep int := 0; n_abs int := 0; n_rev int := 0; green numeric := 0; claimed numeric := 0; comm numeric; ok_line boolean;
begin
  select * into cl from clinic_finance.ec_claims() c where c.id = p_claim;
  if not found then raise exception 'المطالبة مش موجودة'; end if;
  if cl.party is null then raise exception 'المنصة مش معروفة: %', cl.platform; end if;
  for ln in select l.id, l.payload p from clinic_finance.ec_claim_line_rows(cl.party, cl.claim_no) l
              order by coalesce(nullif(l.payload->>'line_no', '')::int, 0), l.payload->>'visit_date', l.id loop
    d := clinic_finance.ec_day(ln.p->>'visit_date'); comm := coalesce(clinic_finance.ec_num(ln.p->>'commission'), 0);
    ok_line := clinic_finance.ec_norm(ln.p->>'visit_status') !~ '(لم|failed|cancel|ملغي)';
    claimed := claimed + case when ok_line then comm else 0 end;
    verdict := null; note := null; arch := null;
    select null::uuid appt, null::text ast, null::text asrc, null::timestamptz starts_at, null::text pname, null::uuid cpid, null::uuid pub,
           null::text dname, null::uuid vid, null::bigint visit_no, 0 ns, false dm into best;
    near := best;
    select null::timestamptz starts_at, null::text source into prior;
    select * into lk from clinic_finance.ec_claim_links where line_id = ln.id;
    if found and lk.appointment_id is null then verdict := 'absent'; note := 'اتأكد يدويًا: مفيش زيارة';
    elsif found then
      select a.id appt, a.status ast, a.source asrc, a.starts_at, cp.name pname, cp.id cpid, cp.patient_id pub, pr.name dname, v.id vid, v.visit_no, 3 ns, true dm
        into best from clinic_reception.appointments a join clinic_reception.patients cp on cp.id = a.patient_id
        join clinic_reception.providers pr on pr.id = a.provider_id left join clinic_reception.visits v on v.appointment_id = a.id where a.id = lk.appointment_id;
    elsif d is not null then
      select a.id appt, a.status ast, a.source asrc, a.starts_at, cp.name pname, cp.id cpid, cp.patient_id pub, pr.name dname, v.id vid, v.visit_no,
             clinic_finance.ec_name_score(ln.p->>'patient', cp.name) ns, clinic_finance.ec_doc_match(ln.p->>'doctor', pr.name) dm
        into best
        from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
        join clinic_reception.patients cp on cp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id
        left join clinic_reception.visits v on v.appointment_id = a.id
        where (a.starts_at at time zone 'Africa/Cairo')::date = d and clinic_finance.ec_name_score(ln.p->>'patient', cp.name) >= 1
        order by 11 desc, 12 desc, (v.id is not null) desc, (a.source = cl.party) desc limit 1;
      if best.appt is null then
        select a.id appt, a.status ast, a.source asrc, a.starts_at, cp.name pname, cp.id cpid, cp.patient_id pub, pr.name dname, v.id vid, v.visit_no,
               clinic_finance.ec_name_score(ln.p->>'patient', cp.name) ns, clinic_finance.ec_doc_match(ln.p->>'doctor', pr.name) dm
          into near
          from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
          join clinic_reception.patients cp on cp.id = a.patient_id join clinic_reception.providers pr on pr.id = a.provider_id
          left join clinic_reception.visits v on v.appointment_id = a.id
          where (a.starts_at at time zone 'Africa/Cairo')::date between d - 3 and d + 3 and clinic_finance.ec_name_score(ln.p->>'patient', cp.name) >= 2
          order by abs((a.starts_at at time zone 'Africa/Cairo')::date - d), 11 desc limit 1;
      end if;
    end if;
    if verdict is null then
      if best.appt is not null and (lk.line_id is not null or (best.ns >= 2 and best.dm)) then
        if best.vid is null or best.ast in ('cancelled', 'no_show') then
          verdict := 'absent'; note := case best.ast when 'cancelled' then 'الحجز اتلغى' when 'no_show' then 'ما حضرش' else 'مفيش زيارة' end;
        else
          select a2.starts_at, a2.source into prior from clinic_reception.visits v2
            join clinic_reception.appointments a2 on a2.id = v2.appointment_id join clinic_reception.workspaces w2 on w2.id = a2.workspace_id and w2.mode = 'live'
            where v2.id <> best.vid and a2.starts_at < best.starts_at and a2.status not in ('cancelled', 'no_show')
              and (v2.patient_id = best.cpid or (best.pub is not null and v2.patient_id in (select x.id from clinic_reception.patients x where x.patient_id = best.pub)))
            order by a2.starts_at limit 1;
          if prior.starts_at is not null then verdict := 'repeat';
            note := 'أول زيارة ' || to_char(prior.starts_at at time zone 'Africa/Cairo', 'YYYY-MM-DD') || case when prior.source = cl.party then ' من نفس المنصة' when prior.source in ('vezeeta', 'clinidu', 'akshef', 'kafaret') then ' من منصة تانية' else ' من طريق تاني' end;
          else
            if best.pub is not null then select (created_at at time zone 'Africa/Cairo')::date into arch from public.patients where id = best.pub; end if;
            if arch is not null and arch < (best.starts_at at time zone 'Africa/Cairo')::date and not coalesce(lk.first_ok, false) then
              verdict := 'review'; note := 'ليه ملف في أرشيف المرضى من ' || to_char(arch, 'YYYY-MM-DD') || ' — أكّد إنها أول زيارة';
            else verdict := 'first'; end if;
          end if;
        end if;
      elsif best.appt is not null then verdict := 'review'; note := case when not best.dm then 'الدكتور مختلف' else 'الاسم مختلف شوية' end;
      elsif near.appt is not null then verdict := 'review'; best := near; note := 'في يوم تاني';
      else verdict := 'absent'; note := 'مفيش حجز بالاسم ده في اليوم ده'; end if;
    end if;
    if best.appt is not null then matched := matched || best.appt; end if;
    due := case when verdict = 'first' and ok_line then comm else 0 end;
    green := green + due;
    if verdict = 'first' then n_first := n_first + 1; elsif verdict = 'repeat' then n_rep := n_rep + 1; elsif verdict = 'absent' then n_abs := n_abs + 1; else n_rev := n_rev + 1; end if;
    out := out || jsonb_build_object('line_id', ln.id, 'line_no', ln.p->>'line_no', 'patient', ln.p->>'patient', 'doctor', ln.p->>'doctor', 'visit_date', d,
      'service', ln.p->>'service', 'price', clinic_finance.ec_num(ln.p->>'price'), 'line_ok', ok_line, 'percent', clinic_finance.ec_num(ln.p->>'percent'),
      'commission', comm, 'verdict', verdict, 'note', note, 'due', due, 'confirmed', lk.line_id is not null,
      'appointment', case when best.appt is not null then jsonb_build_object('id', best.appt, 'at', best.starts_at, 'patient', best.pname, 'doctor', best.dname,
        'status', best.ast, 'source', best.asrc, 'visit_no', best.visit_no) end,
      'first_at', case when verdict = 'repeat' then prior.starts_at end);
    lk := null;
  end loop;
  -- the platform's own visits in the claim month that are not in the claim
  mfrom := cl.month; mto := (cl.month + interval '1 month' - interval '1 day')::date;
  select coalesce(jsonb_agg(jsonb_build_object('appointment', a.id, 'at', a.starts_at, 'patient', cp.name, 'doctor', pr.name, 'service', s.name, 'visit_no', v.visit_no,
      'first', not exists (select 1 from clinic_reception.visits v2 join clinic_reception.appointments a2 on a2.id = v2.appointment_id
                           where v2.id <> v.id and a2.starts_at < a.starts_at and a2.status not in ('cancelled', 'no_show')
                             and (v2.patient_id = cp.id or (cp.patient_id is not null and v2.patient_id in (select x.id from clinic_reception.patients x where x.patient_id = cp.patient_id)))))
      order by a.starts_at), '[]'::jsonb) into extra
    from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
    join clinic_reception.visits v on v.appointment_id = a.id join clinic_reception.patients cp on cp.id = a.patient_id
    join clinic_reception.providers pr on pr.id = a.provider_id join clinic_reception.services s on s.id = a.service_id
    where cl.month is not null and a.source = cl.party and (a.starts_at at time zone 'Africa/Cairo')::date between mfrom and mto
      and a.status not in ('cancelled', 'no_show') and coalesce(a.discount_kind, '') <> 'vezeeta'
      and coalesce(clinic_reception.consult_kind(s.name), '') in ('K', 'S') and not (a.id = any(matched));
  return jsonb_build_object('claim', jsonb_build_object('id', cl.id, 'party', cl.party, 'platform', cl.platform, 'month', cl.month, 'claim_no', cl.claim_no,
      'amount', cl.amount, 'due_date', cl.due_date, 'our_paid', cl.our_paid, 'our_pending', cl.our_pending),
    'lines', out, 'not_in_claim', extra,
    'summary', jsonb_build_object('cases', jsonb_array_length(out), 'first', n_first, 'repeat', n_rep, 'absent', n_abs, 'review', n_rev,
      'not_in_claim', jsonb_array_length(extra), 'claimed', claimed, 'green', green, 'disputed', greatest(cl.amount - green, 0),
      'payable_now', greatest(green - cl.our_paid - cl.our_pending, 0)));
end $$;
revoke all on function clinic_finance.ec_claim_audit(uuid) from public, anon, authenticated;

-- ---------- the screen's API ----------
create function public.clinic_finance_expenses_claims(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); st clinic_finance.ec_settings%rowtype; b clinic_finance.ec_post_batches%rowtype; mv clinic_finance.partner_moves%rowtype;
  cp clinic_finance.ec_claim_payments%rowtype; tok uuid; amt numeric; ids uuid[]; tot numeric; ctot numeric; ptot numeric; r record; e uuid; bal numeric;
  pend numeric; unwritten numeric; fbal numeric; xbal numeric; aud jsonb; cl record; ours_ numeric; n int; au clinic_finance.platform_audits%rowtype; zs clinic_finance.month_end_settlements%rowtype;
  sh uuid; pid uuid; ok boolean; pname text; res jsonb;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_finance.ec_can() then raise exception 'مصروفات ومطالبات للمالك والمدير المالي والسوبر أدمن بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);
  select * into st from clinic_finance.ec_settings where id;
  select s.id into sh from clinic_finance.shifts s join clinic_finance.registers rg on rg.id = s.register_id
   where rg.treasury_kind = 'main' and s.status = 'open' and s.ended_at is null order by s.opened_at desc limit 1;

  if p_action = 'overview' then
    -- the file's balance = what the centre owes م. محمد (charges − payments, the 4650 charges cancel with their -C mirror)
    select z.file + z.extra, z.file, z.extra into bal, fbal, xbal from clinic_finance.ec_partner_file_balance() z;
    select coalesce(sum(m.amount), 0) into unwritten from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id
      where m.status = 'approved' and not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done');
    select coalesce(sum(m.amount), 0) into pend from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id where m.status = 'pending';
    return jsonb_build_object(
      'me', me, 'can_request', true, 'can_review', true, 'main_shift', sh is not null,
      'settings', jsonb_build_object('posting_from', st.posting_from, 'center_card', st.center_card_last4, 'center_account', st.center_card_account,
        'center_account_name', (select name from clinic_finance.accounts where code = st.center_card_account),
        'partner_account', st.partner_account, 'last_sync_at', st.last_sync_at, 'last_sync_ok', st.last_sync_ok, 'last_sync_error', st.last_sync_error,
        'last_sync_counts', st.last_sync_counts, 'sheet_write_ok_at', st.sheet_write_ok_at, 'can_edit', public.has_role('super_admin'),
        'file_closing', st.file_closing, 'file_closing_month', st.file_closing_month),
      'partner', jsonb_build_object('file_balance', fbal, 'extra', xbal, 'unwritten', unwritten, 'balance', bal - unwritten, 'pending', pend,
        'ledger_balance', clinic_finance.partner_balance(st.partner_account),
        'opening_before', (select coalesce(sum(case when kind = 'charge' then amount else -amount end), 0) from clinic_finance.ec_movements()
                           where duplicate_of is null and coalesce(day, (month || '-01')::date) < st.posting_from),
        'last_payment', (select jsonb_build_object('day', day, 'amount', amount) from clinic_finance.ec_movements()
                         where class in ('payment', 'dashboard_payment') and duplicate_of is null order by day desc nulls last limit 1)),
      'center', (select jsonb_build_object('month', coalesce(sum(amount) filter (where month = to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM')), 0),
                   'all', coalesce(sum(amount), 0), 'first_day', min(day)) from clinic_finance.ec_movements() where class = 'center_card' and duplicate_of is null),
      'statement', (select coalesce(jsonb_agg(jsonb_build_object('month', y.month, 'fb', y.fb, 'other', y.other, 'paid', y.paid, 'balance', y.run)
                      order by y.month), '[]'::jsonb) from (select z.*, sum(z.fb + z.other - z.paid) over (order by z.month) run from (
                     select month, coalesce(sum(amount) filter (where class = 'partner_card' and tab = 'tx'), 0) fb,
                            coalesce(sum(amount) filter (where class = 'partner_card' and tab = 'oe'), 0) other,
                            coalesce(sum(amount) filter (where class in ('payment', 'dashboard_payment')), 0) paid
                     from clinic_finance.ec_movements() where duplicate_of is null and class <> 'center_offset' and class <> 'center_card' group by month) z) y),
      'movements', (select coalesce(jsonb_agg(to_jsonb(m) - 'match_key' order by m.day desc nulls last, m.time_text desc nulls last), '[]'::jsonb) from (
                      select * from clinic_finance.ec_movements() where class <> 'center_offset' order by day desc nulls last limit 1500) m),
      'post', jsonb_build_object(
        'eligible', (select count(*) from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and not m.posted and not m.pending_batch
                       and m.duplicate_of is null and m.day >= st.posting_from and m.debit_account is not null and m.amount > 0),
        'eligible_total', (select coalesce(sum(m.amount), 0) from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and not m.posted and not m.pending_batch
                       and m.duplicate_of is null and m.day >= st.posting_from and m.debit_account is not null and m.amount > 0),
        'unclassified', (select count(*) from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and m.debit_account is null and not m.posted),
        'changed', (select count(*) from clinic_finance.ec_movements() m where m.changed),
        'posted_missing', (select count(*) from clinic_finance.ec_row_posts rp join clinic_finance.ec_source_rows s on s.id = rp.row_id where s.missing_since is not null),
        'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'total', x.total, 'rows', cardinality(x.row_ids), 'center_total', x.center_total,
                      'partner_total', x.partner_total, 'at', x.created_at, 'by', (select name from public.admins where id = x.created_by), 'mine', x.created_by = me)
                      order by x.created_at), '[]'::jsonb) from clinic_finance.ec_post_batches x where x.status = 'pending')),
      'partner_moves', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'amount', m.amount, 'method', m.method, 'reference', m.reference, 'reason', m.reason,
                          'status', m.status, 'at', m.created_at, 'by', (select name from public.admins where id = m.created_by), 'mine', m.created_by = me,
                          'written', exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done'))
                          order by m.created_at desc), '[]'::jsonb)
                        from (select m.* from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id order by m.created_at desc limit 50) m),
      'claims', (select coalesce(jsonb_agg(to_jsonb(c) order by c.due_date nulls last, c.claim_no), '[]'::jsonb) from clinic_finance.ec_claims() c),
      'claim_payments', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'claim_id', z.claim_row_id, 'party', z.party, 'claim_no', z.claim_no, 'amount', z.amount,
                          'method', z.method, 'reference', z.reference, 'status', z.status, 'at', z.created_at, 'by', (select name from public.admins where id = z.created_by),
                          'mine', z.created_by = me, 'summary', z.summary,
                          'written', exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'claim_paid' and o.ref_id = z.id and o.status = 'done'))
                          order by z.created_at desc), '[]'::jsonb) from (select * from clinic_finance.ec_claim_payments order by created_at desc limit 50) z),
      'accounts', (select coalesce(jsonb_agg(jsonb_build_object('code', a.code, 'name', a.name) order by a.code), '[]'::jsonb)
                   from clinic_finance.accounts a where clinic_finance.ec_expense_ok(a.code)),
      'vendor_accounts', (select coalesce(jsonb_agg(jsonb_build_object('pattern', v.pattern, 'account', v.account, 'name', a.name) order by v.pattern), '[]'::jsonb)
                          from clinic_finance.ec_vendor_accounts v join clinic_finance.accounts a on a.code = v.account),
      'outbox_pending', (select count(*) from clinic_finance.ec_sheet_outbox where status = 'pending'));

  elsif p_action = 'classify' then
    -- «محتاج تصنيف»: choose the expense account for a vendor; kept for the next rows of the same vendor
    if length(clinic_finance.ec_norm(p->>'vendor')) < 2 then raise exception 'اكتب اسم الجهة'; end if;
    if not clinic_finance.ec_expense_ok(p->>'account') then raise exception 'اختار حساب مصروف (%)', coalesce(p->>'account', ''); end if;
    insert into clinic_finance.ec_vendor_accounts(pattern, account, created_by) values (left(clinic_finance.ec_norm(p->>'vendor'), 60), p->>'account', me)
      on conflict (pattern) do update set account = excluded.account, created_by = me, created_at = now();
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_classify', me, jsonb_build_object('vendor', p->>'vendor', 'account', p->>'account'));
    return jsonb_build_object('ok', true);

  elsif p_action = 'post_request' then
    perform clinic_finance.lock_day();
    begin tok := (p->>'token')::uuid; exception when others then tok := null; end;
    if tok is null then raise exception 'حاول تاني'; end if;
    select * into b from clinic_finance.ec_post_batches where created_by = me and token = tok;
    if found then return to_jsonb(b); end if;
    perform 1 from clinic_finance.ec_settings where id for update;
    select array_agg(m.id order by m.day, m.id), sum(m.amount), coalesce(sum(m.amount) filter (where m.class = 'center_card'), 0), coalesce(sum(m.amount) filter (where m.class = 'partner_card'), 0)
      into ids, tot, ctot, ptot
      from clinic_finance.ec_movements() m where m.class in ('center_card', 'partner_card') and not m.posted and not m.pending_batch
       and m.duplicate_of is null and m.day >= st.posting_from and m.debit_account is not null and m.amount > 0;
    if ids is null then raise exception 'مفيش سحوبات جديدة تترحّل'; end if;
    insert into clinic_finance.ec_post_batches(row_ids, total, center_total, partner_total, created_by, token) values (ids, tot, ctot, ptot, me, tok) returning * into b;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_post_request', b.id, jsonb_build_object('rows', cardinality(ids), 'total', tot));
    return to_jsonb(b);

  elsif p_action = 'post_review' then
    perform clinic_finance.lock_day();
    select * into b from clinic_finance.ec_post_batches where id = nullif(p->>'id', '')::uuid for update;
    if not found or b.status <> 'pending' then raise exception 'الدفعة اتراجعت قبل كده'; end if;
    if b.created_by = me then raise exception 'مينفعش تعتمد دفعة انت عاملها' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.ec_post_batches set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = b.id returning * into b;
    else
      n := 0;
      for r in select m.*, s.payload_hash from clinic_finance.ec_movements() m join clinic_finance.ec_source_rows s on s.id = m.id where m.id = any(b.row_ids) order by m.day, m.id loop
        if r.posted then raise exception 'سطر في الدفعة اترحّل قبل كده — ارفضها واعمل دفعة جديدة'; end if;
        if r.debit_account is null or r.credit_account is null or r.class not in ('center_card', 'partner_card') or r.duplicate_of is not null
          then raise exception 'سطر % اتغيّر في الفايل — ارفض الدفعة واعمل واحدة جديدة', coalesce(r.day::text, r.month); end if;
        e := clinic_finance.post('ec_card_charge', r.id,
          (case when r.class = 'center_card' then 'سحبة بطاقة المركز ' else 'سحبة بطاقة م. محمد ' end) || coalesce(nullif(r.card_last4, ''), '') || ' — ' ||
          coalesce(nullif(r.vendor, ''), 'Facebook') || ' — ' || coalesce(r.day::text, r.month) || coalesce(' — ' || nullif(r.op_code, ''), ''),
          null, r.debit_account, r.credit_account, r.amount);
        insert into clinic_finance.ec_row_posts(row_id, batch_id, entry_id, debit_account, credit_account, amount, posted_hash)
          values (r.id, b.id, e, r.debit_account, r.credit_account, r.amount, r.payload_hash);
        n := n + 1;
      end loop;
      if n <> cardinality(b.row_ids) then raise exception 'سطور من الدفعة اختفت من الفايل — ارفضها واعمل دفعة جديدة'; end if;
      update clinic_finance.ec_post_batches set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), '') where id = b.id returning * into b;
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_post_review', b.id, jsonb_build_object('ok', ok, 'rows', cardinality(b.row_ids)));
    return to_jsonb(b);

  elsif p_action = 'pay_partner' then
    -- «سدّد لمحمد»: a «صرف للشريك» request in the existing partner account; approved by another person (pay_partner_review)
    perform clinic_finance.lock_day();
    begin amt := (p->>'amount')::numeric; tok := (p->>'token')::uuid; exception when others then raise exception 'راجع المبلغ'; end;
    if amt is null or amt <= 0 or amt <> round(amt, 2) or tok is null then raise exception 'المبلغ غير صالح'; end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank') then raise exception 'اختار كاش أو تحويل بنكي'; end if;
    if p->>'method' = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    if length(btrim(coalesce(p->>'reference', ''))) < 2 and p->>'method' = 'bank' then raise exception 'اكتب رقم التحويل'; end if;
    select * into mv from clinic_finance.partner_moves where created_by = me and token = tok;
    if found then return to_jsonb(mv); end if;
    select id into pid from clinic_finance.partners where account = st.partner_account and active;
    if pid is null then raise exception 'حساب الشريك مش متاح'; end if;
    perform 1 from clinic_finance.partners where id = pid for update;
    select z.file + z.extra, z.file, z.extra into bal, fbal, xbal from clinic_finance.ec_partner_file_balance() z;
    select coalesce(sum(m.amount), 0) into unwritten from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id
      where m.status = 'pending' or (m.status = 'approved' and not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = 'payment_row' and o.ref_id = m.id and o.status = 'done'));
    if amt > bal - unwritten then raise exception 'المبلغ أكبر من رصيد محمد (%)', round(bal - unwritten, 2); end if;
    insert into clinic_finance.partner_moves(partner_id, kind, amount, method, shift_id, reason, reference, created_by, token)
      values (pid, 'withdrawal', amt, p->>'method', case when p->>'method' = 'cash' then sh end,
              left('سداد لمحمد — بطاقات الإعلانات والاشتراكات' || coalesce(' — ' || nullif(btrim(p->>'note'), ''), ''), 300),
              nullif(btrim(coalesce(p->>'reference', '')), ''), me, tok) returning * into mv;
    insert into clinic_finance.ec_partner_payments(move_id) values (mv.id);
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'partner_move_request', mv.id, jsonb_build_object('partner', st.partner_account, 'kind', 'withdrawal', 'amount', amt, 'from', 'expenses_claims'));
    return to_jsonb(mv);

  elsif p_action = 'pay_partner_review' then
    if not exists (select 1 from clinic_finance.ec_partner_payments where move_id = nullif(p->>'id', '')::uuid) then raise exception 'الطلب مش من الشاشة دي'; end if;
    return public.clinic_finance_partner('review', jsonb_build_object('id', p->>'id', 'ok', coalesce((p->>'ok')::boolean, false), 'note', p->>'note'));

  elsif p_action = 'claim_audit' then
    return clinic_finance.ec_claim_audit(nullif(p->>'id', '')::uuid);

  elsif p_action = 'claim_confirm' then
    -- «محتاج مراجعة»: confirm the nearest booking (or «مش هو») with one press
    if not exists (select 1 from clinic_finance.ec_source_rows where id = nullif(p->>'line_id', '')::uuid and tab = 'claim_lines') then raise exception 'السطر مش موجود'; end if;
    if nullif(p->>'appointment_id', '') is not null and not exists (select 1 from clinic_reception.appointments a join clinic_reception.workspaces w on w.id = a.workspace_id and w.mode = 'live'
                                                                    where a.id = (p->>'appointment_id')::uuid) then raise exception 'الحجز مش موجود'; end if;
    insert into clinic_finance.ec_claim_links(line_id, appointment_id, first_ok, confirmed_by)
      values ((p->>'line_id')::uuid, nullif(p->>'appointment_id', '')::uuid, coalesce((p->>'first_ok')::boolean, false), me)
      on conflict (line_id) do update set appointment_id = excluded.appointment_id, first_ok = excluded.first_ok, confirmed_by = me, confirmed_at = now();
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_confirm', (p->>'line_id')::uuid,
      jsonb_build_object('appointment', p->>'appointment_id', 'first_ok', coalesce((p->>'first_ok')::boolean, false)));
    return jsonb_build_object('ok', true);

  elsif p_action = 'claim_unconfirm' then
    delete from clinic_finance.ec_claim_links where line_id = nullif(p->>'line_id', '')::uuid;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_unconfirm', nullif(p->>'line_id', '')::uuid, '{}'::jsonb);
    return jsonb_build_object('ok', true);

  elsif p_action = 'claim_pay_request' then
    -- «سدّد المستحق»: the green (first-visit) commission only; the rest stays «محل اعتراض»
    perform clinic_finance.lock_day();
    begin tok := (p->>'token')::uuid; exception when others then tok := null; end;
    if tok is null then raise exception 'حاول تاني'; end if;
    select * into cp from clinic_finance.ec_claim_payments where created_by = me and token = tok;
    if found then return to_jsonb(cp); end if;
    if coalesce(p->>'method', '') not in ('cash', 'bank') then raise exception 'اختار كاش أو تحويل بنكي'; end if;
    if p->>'method' = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
    if length(btrim(coalesce(p->>'reference', ''))) < 2 then raise exception 'اكتب المرجع (رقم التحويل / الإيصال)'; end if;
    select * into cl from clinic_finance.ec_claims() c where c.id = nullif(p->>'id', '')::uuid;
    if not found then raise exception 'المطالبة مش موجودة'; end if;
    if cl.party is null or cl.month is null then raise exception 'المنصة أو شهر المطالبة مش واضح في الفايل'; end if;
    if cl.lines = 0 then raise exception 'مفيش تفاصيل للمطالبة دي في تاب «تفاصيل المطالبات» — لازم الحالات الأول'; end if;
    perform 1 from clinic_finance.month_end_parties where key = cl.party for update;
    aud := clinic_finance.ec_claim_audit(cl.id);
    amt := (aud->'summary'->>'payable_now')::numeric;
    if amt is null or amt <= 0 then raise exception 'مفيش مستحق أخضر يتسدّد في المطالبة دي'; end if;
    insert into clinic_finance.ec_claim_payments(claim_row_id, party, month, claim_no, claim_amount, amount, summary, method, reference, note, created_by, token)
      values (cl.id, cl.party, cl.month, cl.claim_no, cl.amount, amt, aud->'summary', p->>'method', btrim(p->>'reference'), nullif(btrim(coalesce(p->>'note', '')), ''), me, tok)
      returning * into cp;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_pay_request', cp.id, jsonb_build_object('party', cp.party, 'claim', cp.claim_no, 'amount', amt));
    return to_jsonb(cp);

  elsif p_action = 'claim_pay_review' then
    perform clinic_finance.lock_day();
    select * into cp from clinic_finance.ec_claim_payments where id = nullif(p->>'id', '')::uuid for update;
    if not found or cp.status <> 'pending' then raise exception 'الطلب اتراجع قبل كده'; end if;
    if cp.created_by = me then raise exception 'مينفعش تعتمد طلب انت عامله' using errcode = '42501'; end if;
    ok := coalesce((p->>'ok')::boolean, false);
    if not ok then
      if length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
      update clinic_finance.ec_claim_payments set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = btrim(p->>'note') where id = cp.id returning * into cp;
    else
      aud := clinic_finance.ec_claim_audit(cp.claim_row_id);
      if (aud->'summary'->>'green')::numeric - (aud->'claim'->>'our_paid')::numeric < cp.amount then
        raise exception 'المستحق الأخضر اتغيّر من وقت الطلب — ارفض واعمل طلب جديد'; end if;
      -- 1) the period audit (existing path): one month, ours from the records, theirs = the claim, agreed = what we pay now
      select * into au from clinic_finance.platform_audits a where a.party = cp.party and a.status in ('pending', 'approved') and a.from_month <= cp.month and a.to_month >= cp.month
        order by a.created_at desc limit 1;
      if found and au.status = 'pending' then raise exception 'فيه مراجعة منصة مستنية للشهر ده في «حسابات آخر الشهر» — اعتمدها أو ارفضها الأول'; end if;
      if not found then
        select coalesce(sum(l.amount), 0), count(*) into ours_, n from clinic_finance.month_end_lines(cp.party, cp.month, (cp.month + interval '1 month' - interval '1 day')::date) l;
        insert into clinic_finance.platform_audits(party, from_month, to_month, ours, cases, theirs, theirs_ref, agreed_mode, agreed_value, agreed, reason,
            dest_kind, dest_account, created_by, token)
          values (cp.party, cp.month, cp.month, ours_, n, cp.claim_amount, left('مطالبة ' || cp.claim_no, 120), 'amount', cp.amount, cp.amount,
            left('مراجعة حالة بحالة: ' || coalesce(cp.summary->>'first', '0') || ' أول مرة، ' || coalesce(cp.summary->>'repeat', '0') || ' جه قبل كده، ' ||
                 coalesce(cp.summary->>'absent', '0') || ' ما جاش — الباقي محل اعتراض', 400),
            case when cp.amount < ours_ then 'income' end, case when cp.amount < ours_ then '4122' end, cp.created_by, cp.token)
          returning * into au;
        perform public.clinic_finance_month_end('audit_review', jsonb_build_object('id', au.id, 'ok', true, 'note', 'من «مصروفات ومطالبات»'));
      end if;
      -- 2) the settlement (existing path): Dr 2112 / Cr cash or bank
      insert into clinic_finance.month_end_settlements(party, month, amount, method, shift_id, reference, note, created_by, token)
        values (cp.party, cp.month, cp.amount, cp.method, case when cp.method = 'cash' then sh end, cp.reference,
                left('مطالبة ' || cp.claim_no || coalesce(' — ' || cp.note, ''), 300), cp.created_by, cp.token) returning * into zs;
      if cp.method = 'cash' and sh is null then raise exception 'مفيش وردية مفتوحة للخزينة الرئيسية'; end if;
      perform public.clinic_finance_month_end('settle_review', jsonb_build_object('id', zs.id, 'ok', true, 'note', 'من «مصروفات ومطالبات»'));
      update clinic_finance.ec_claim_payments set status = 'approved', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), ''),
        audit_id = au.id, settlement_id = zs.id where id = cp.id returning * into cp;
      select * into cl from clinic_finance.ec_claims() c where c.id = cp.claim_row_id;
      insert into clinic_finance.ec_sheet_outbox(op, ref_id, payload) values ('claim_paid', cp.id, jsonb_build_object(
        'platform', cl.platform, 'claim_no', cl.claim_no, 'paid_date', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'),
        'paid_total', cl.our_paid, 'method', case cp.method when 'cash' then 'كاش' else 'تحويل بنكي' end, 'account', cp.reference,
        'remaining', greatest(cl.amount - cl.our_paid, 0),
        'status', case when cl.our_paid >= cl.amount then 'مسدد' else 'مسدد جزئياً — الباقي محل اعتراض' end,
        'code', 'SSMPD-' || upper(left(replace(cp.id::text, '-', ''), 10))));
    end if;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_claim_pay_review', cp.id, jsonb_build_object('ok', ok, 'audit', cp.audit_id, 'settlement', cp.settlement_id));
    return to_jsonb(cp);

  elsif p_action = 'settings' then
    if not public.has_role('super_admin') then raise exception 'الإعدادات للسوبر أدمن' using errcode = '42501'; end if;
    update clinic_finance.ec_settings set
      posting_from = coalesce(nullif(p->>'posting_from', '')::date, posting_from),
      center_card_last4 = coalesce(nullif(p->>'center_card', ''), center_card_last4),
      updated_by = me, updated_at = now() where id returning * into st;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_settings', me, jsonb_build_object('posting_from', st.posting_from, 'center_card', st.center_card_last4));
    return jsonb_build_object('posting_from', st.posting_from, 'center_card', st.center_card_last4);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_expenses_claims(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_expenses_claims(text, jsonb) to authenticated;

commit;
