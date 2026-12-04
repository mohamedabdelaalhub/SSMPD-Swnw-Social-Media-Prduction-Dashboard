-- Live rollback dry-run for 20261201160000_finance_expenses_messages.sql («إضافة سحبة من رسالة», help 424, rule 9).
-- Run the WHOLE file as postgres on the live server AFTER 20261201150000 and BEFORE this apply. ONE transaction ending with ROLLBACK:
-- no model is called, no file is uploaded (the edge function's part is covered by tests/ec-message-edge.cjs). Fake texts only.
-- Output: TWO tables (step, ok, detail) — A–D, then E. A step that did not run = false.
--   A) reception / accountant refused (42501) on the screen API; the browser cannot call the server-only functions.
--   B) a draft stored by the server (service role) → FM «سجّل» → one raw row (source 'message'); a second message with the same day +
--      amount + card comes back as a probable duplicate and is saved only with «سجّلها برضه».
--   C) the retention: FM refused, the super admin sets 30 days.
--   D) past the retention the cleanup lists the saved original; after «deleted» the record and the full text stay.
--   E) the rollback body restores everything.
do $g$ begin
  if to_regclass('clinic_finance.ec_source_rows') is null then raise exception 'apply 20261201150000 first'; end if;
  if to_regclass('clinic_finance.ec_message_captures') is not null then raise exception '20261201160000 already applied — this dry-run is for before the apply'; end if;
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

-- ===== migration body (20261201160000_finance_expenses_messages.sql, without begin / commit) =====

do $$ begin
  if to_regclass('clinic_finance.ec_source_rows') is null then raise exception 'طبّق 20261201150000 الأول'; end if;
  if to_regclass('clinic_finance.ec_message_captures') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

alter table clinic_finance.ec_settings add column message_retention_days int not null default 180 check (message_retention_days between 7 and 3650);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('ec-message-originals', 'ec-message-originals', false, 8388608, array['image/jpeg', 'image/png', 'image/webp', 'text/plain']::text[])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
-- deliberately NO policy on storage.objects for this bucket: only the service role touches it

create table clinic_finance.ec_message_captures (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('text', 'image')),
  status text not null default 'draft' check (status in ('draft', 'saved', 'discarded')),
  raw_text text not null check (length(raw_text) <= 20000),          -- the pasted SMS or the full OCR text of the picture
  extracted jsonb not null default '{}'::jsonb,                      -- what the model read, untouched
  fields jsonb not null default '{}'::jsonb,                         -- what the person saved (after review / edits)
  day date, time_text text, amount numeric(14,2), currency text, original_amount numeric(14,2), exchange_rate numeric(14,6),
  vendor text, card_last4 text check (card_last4 is null or card_last4 ~ '^[0-9]{4}$'), card_type text, op_code text,
  available_balance numeric(14,2), bank_sender text, direction text check (direction is null or direction in ('charge', 'refund')),
  model text, file_path text, file_sha256 text not null, file_mime text, file_size int,
  original_deleted_at timestamptz,
  source_row_id uuid references clinic_finance.ec_source_rows(id),
  duplicate_confirmed boolean not null default false,
  created_by uuid not null references public.admins(id), created_at timestamptz not null default now(),
  saved_by uuid references public.admins(id), saved_at timestamptz);
create index ec_message_captures_sha_idx on clinic_finance.ec_message_captures(file_sha256);
alter table clinic_finance.ec_message_captures enable row level security;
revoke all on clinic_finance.ec_message_captures from public, anon, authenticated;

-- edge function (service role) stores a draft right after extraction; the browser never writes the table
create function public.ec_message_draft(p jsonb) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare c clinic_finance.ec_message_captures%rowtype; prev uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' and session_user <> 'postgres' then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  if not exists (select 1 from public.admins where id = (p->>'admin_id')::uuid and active) then raise exception 'المستخدم مش موجود'; end if;
  select id into prev from clinic_finance.ec_message_captures where file_sha256 = p->>'sha256' and status = 'saved' order by created_at limit 1;
  insert into clinic_finance.ec_message_captures(kind, raw_text, extracted, model, file_path, file_sha256, file_mime, file_size, created_by)
    values (p->>'kind', left(coalesce(p->>'raw_text', ''), 20000), coalesce(p->'extracted', '{}'::jsonb), p->>'model', nullif(p->>'file_path', ''),
            p->>'sha256', p->>'mime', nullif(p->>'size', '')::int, (p->>'admin_id')::uuid) returning * into c;
  return jsonb_build_object('id', c.id, 'same_file_saved_before', prev);
end $$;
revoke all on function public.ec_message_draft(jsonb) from public, anon, authenticated;
grant execute on function public.ec_message_draft(jsonb) to service_role;

-- originals to delete: saved captures past the retention (the full record is checked first), and drafts older than 2 days
create function public.ec_message_due_cleanup(p_limit int default 50) returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare keep int := (select message_retention_days from clinic_finance.ec_settings where id);
begin
  if coalesce(auth.role(), '') <> 'service_role' and session_user <> 'postgres' then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'path', c.file_path, 'status', c.status)), '[]'::jsonb) from (
    select * from clinic_finance.ec_message_captures c
     where c.file_path is not null and c.original_deleted_at is null
       and ((c.status = 'saved' and c.saved_at < now() - make_interval(days => keep)
             and length(c.raw_text) > 0 and c.amount is not null and c.file_sha256 <> '' and c.source_row_id is not null
             and exists (select 1 from clinic_finance.ec_source_rows s where s.id = c.source_row_id))
         or (c.status in ('draft', 'discarded') and c.created_at < now() - interval '2 days'))
     order by c.created_at limit least(greatest(coalesce(p_limit, 50), 1), 200)) c);
end $$;
create function public.ec_message_mark_deleted(p_id uuid) returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and session_user <> 'postgres' then raise exception 'للسيرفر بس' using errcode = '42501'; end if;
  update clinic_finance.ec_message_captures set original_deleted_at = now() where id = p_id and original_deleted_at is null;
  -- a draft nobody saved leaves no row at all once its original is gone
  delete from clinic_finance.ec_message_captures where id = p_id and status in ('draft', 'discarded');
end $$;
-- the path of an original, for «عرض الأصل» (the edge function checks the role first and signs a 2-minute link)
create function public.ec_message_original(p_id uuid) returns jsonb language sql stable security definer set search_path = pg_catalog, public as $$
  select case when coalesce(auth.role(), '') = 'service_role' then
    (select jsonb_build_object('path', file_path, 'deleted_at', original_deleted_at, 'mime', file_mime) from clinic_finance.ec_message_captures where id = p_id) end
$$;
revoke all on function public.ec_message_due_cleanup(int), public.ec_message_mark_deleted(uuid), public.ec_message_original(uuid) from public, anon, authenticated;
grant execute on function public.ec_message_due_cleanup(int), public.ec_message_mark_deleted(uuid), public.ec_message_original(uuid) to service_role;

-- the screen's API for captures (browser, FM / super admin)
create function public.clinic_finance_expenses_messages(p_action text, p jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); c clinic_finance.ec_message_captures%rowtype; f jsonb; d date; amt numeric; card text; code text; ven text;
  rk text; mk text; dup jsonb; rid uuid; n int; dir_ text; tab_ text;
begin
  if me is null then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  if not clinic_finance.ec_can() then raise exception 'مصروفات ومطالبات للمالك والمدير المالي والسوبر أدمن بس' using errcode = '42501'; end if;
  p := coalesce(p, '{}'::jsonb);

  if p_action = 'list' then
    return jsonb_build_object('retention_days', (select message_retention_days from clinic_finance.ec_settings where id), 'can_edit_retention', public.has_role('super_admin'),
      'captures', (select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'kind', x.kind, 'day', x.day, 'time', x.time_text, 'amount', x.amount, 'currency', x.currency,
          'original_amount', x.original_amount, 'exchange_rate', x.exchange_rate, 'vendor', x.vendor, 'card_last4', x.card_last4, 'card_type', x.card_type,
          'op_code', x.op_code, 'available_balance', x.available_balance, 'bank_sender', x.bank_sender, 'direction', x.direction, 'raw_text', x.raw_text,
          'sha256', x.file_sha256, 'original_deleted_at', x.original_deleted_at, 'has_original', x.file_path is not null and x.original_deleted_at is null,
          'saved_at', x.saved_at, 'by', (select name from public.admins where id = x.saved_by), 'duplicate_confirmed', x.duplicate_confirmed)
          order by x.saved_at desc), '[]'::jsonb)
        from (select * from clinic_finance.ec_message_captures where status = 'saved' order by saved_at desc limit 200) x));

  elsif p_action = 'save' then
    perform clinic_finance.lock_day();
    select * into c from clinic_finance.ec_message_captures where id = nullif(p->>'id', '')::uuid for update;
    if not found then raise exception 'الرسالة مش موجودة — اقراها تاني'; end if;
    if c.status = 'saved' then return jsonb_build_object('ok', true, 'id', c.id, 'row_id', c.source_row_id, 'already', true); end if;
    if c.status <> 'draft' then raise exception 'الرسالة اتلغت'; end if;
    f := coalesce(p->'fields', '{}'::jsonb);
    d := clinic_finance.ec_day(f->>'date'); amt := clinic_finance.ec_num(f->>'amount');
    card := nullif(regexp_replace(coalesce(f->>'card_last4', ''), '\D', '', 'g'), ''); code := nullif(btrim(coalesce(f->>'op_code', '')), '');
    ven := btrim(coalesce(f->>'vendor', ''));
    dir_ := coalesce(nullif(f->>'direction', ''), 'charge');
    if d is null then raise exception 'اكتب تاريخ العملية'; end if;
    if amt is null or amt <= 0 then raise exception 'اكتب المبلغ بالجنيه'; end if;
    if length(ven) < 2 then raise exception 'اكتب الجهة'; end if;
    if card is not null and card !~ '^[0-9]{4}$' then raise exception 'آخر 4 أرقام لازم 4 أرقام'; end if;
    if dir_ not in ('charge', 'refund') then raise exception 'نوع العملية غير معروف'; end if;
    tab_ := case when clinic_finance.ec_norm(ven) ~ '(facebook|facebk|meta|فيسبوك)' then 'tx' else 'oe' end;
    mk := case when code is not null and dir_ = 'charge' then d::text || '|' || to_char(amt, 'FM999999990.00') || '|' || upper(code) end;
    -- probable duplicate in ANY source: same match key, or same day + amount (+ card when both have one)
    select coalesce(jsonb_agg(jsonb_build_object('source', s.source, 'day', s.payload->>'date', 'amount', s.payload->>'amount', 'vendor', s.payload->>'vendor',
        'card', s.payload->>'card_last4', 'code', s.payload->>'op_code')), '[]'::jsonb) into dup
      from clinic_finance.ec_source_rows s
     where s.tab in ('tx', 'oe') and s.missing_since is null
       and ((mk is not null and s.match_key = mk)
         or (s.payload->>'date' = d::text and clinic_finance.ec_num(s.payload->>'amount') = amt
             and (card is null or coalesce(s.payload->>'card_last4', '') in ('', card))));
    if jsonb_array_length(dup) > 0 and not coalesce((p->>'confirm_duplicate')::boolean, false) then
      return jsonb_build_object('ok', false, 'duplicate', dup);
    end if;
    rk := 'msg|' || d::text || '|' || to_char(amt, 'FM999999990.00') || '|' || upper(coalesce(code, ven)) || '|' || dir_ || '#' || left(c.id::text, 8);
    insert into clinic_finance.ec_source_rows(source, tab, row_key, match_key, payload, payload_hash)
      values ('message', tab_, rk, mk, jsonb_build_object('date', d, 'month', to_char(d, 'YYYY-MM'), 'time', nullif(f->>'time', ''),
        'kind', case dir_ when 'refund' then 'payment' else 'charge' end, 'amount', amt, 'vendor', ven, 'description', coalesce(nullif(f->>'description', ''), 'من رسالة'),
        'op_code', coalesce(code, ''), 'card_last4', coalesce(card, ''), 'verification', 'مؤكد', 'notes', nullif(f->>'notes', ''),
        'source_label', 'رسالة (' || case c.kind when 'image' then 'صورة' else 'نص' end || ')', 'source_file', c.id::text,
        'currency', coalesce(nullif(f->>'currency', ''), 'EGP'), 'original_amount', clinic_finance.ec_num(f->>'original_amount'),
        'exchange_rate', nullif(f->>'exchange_rate', '')), 'pending') returning id into rid;
    update clinic_finance.ec_source_rows set payload_hash = md5(payload::text) where id = rid;
    update clinic_finance.ec_message_captures set status = 'saved', fields = f, day = d, time_text = nullif(f->>'time', ''), amount = amt,
      currency = coalesce(nullif(f->>'currency', ''), 'EGP'), original_amount = clinic_finance.ec_num(f->>'original_amount'),
      exchange_rate = nullif(f->>'exchange_rate', '')::numeric, vendor = ven, card_last4 = card, card_type = nullif(f->>'card_type', ''), op_code = code,
      available_balance = clinic_finance.ec_num(f->>'available_balance'), bank_sender = nullif(f->>'bank_sender', ''), direction = dir_,
      source_row_id = rid, duplicate_confirmed = jsonb_array_length(dup) > 0, saved_by = me, saved_at = now()
      where id = c.id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_message_save', c.id,
      jsonb_build_object('amount', amt, 'day', d, 'card', card, 'duplicate_confirmed', jsonb_array_length(dup) > 0));
    return jsonb_build_object('ok', true, 'id', c.id, 'row_id', rid);

  elsif p_action = 'discard' then
    update clinic_finance.ec_message_captures set status = 'discarded' where id = nullif(p->>'id', '')::uuid and status = 'draft';
    return jsonb_build_object('ok', true);

  elsif p_action = 'retention' then
    if not public.has_role('super_admin') then raise exception 'مدة الأرشيف للسوبر أدمن' using errcode = '42501'; end if;
    begin n := (p->>'days')::int; exception when others then n := null; end;
    if n is null or n < 7 or n > 3650 then raise exception 'المدة من 7 أيام لـ 10 سنين'; end if;
    update clinic_finance.ec_settings set message_retention_days = n, updated_by = me, updated_at = now() where id;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'ec_message_retention', me, jsonb_build_object('days', n));
    return jsonb_build_object('retention_days', n);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_expenses_messages(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_expenses_messages(text, jsonb) to authenticated;


savepoint before_steps;
do $t$
declare fm uuid; fmu uuid; sa uuid; sau uuid; rcu uuid; acu uuid; e text; r text; ok boolean; d1 uuid; d2 uuid; x jsonb; rid uuid;
begin
  select p.id, p.user_id into fm, fmu from pg_temp.ec_pick('financial_manager') p;
  select p.id, p.user_id into sa, sau from pg_temp.ec_pick('super_admin', fm) p;
  select p.user_id into rcu from pg_temp.ec_pick('reception') p;
  select p.user_id into acu from pg_temp.ec_pick('accountant') p;
  if fmu is null or sau is null then raise exception 'missing a real financial manager / super admin with a login'; end if;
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
  foreach r in array array['reception', 'accountant'] loop
    e := case r when 'reception' then rcu::text else acu::text end;
    if e is null then insert into _r(step, ok, detail) values ('A ' || r, false, 'no active ' || r || ' login without a finance role'); continue; end if;
    perform set_config('request.jwt.claim.sub', e, true); perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.role', 'authenticated', true); execute 'set local role authenticated';
    ok := false; begin perform public.clinic_finance_expenses_messages('list'); exception when insufficient_privilege then ok := true; end;
    begin perform public.ec_message_draft('{}'::jsonb); ok := false; exception when insufficient_privilege then null; when others then ok := ok and sqlerrm like '%permission denied%'; end;
    execute 'reset role';
    insert into _r(step, ok, detail) values ('A ' || r || ' refused', ok, 'screen API 42501, server function not callable');
  end loop;

  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true); perform set_config('request.jwt.claim.role', 'service_role', true);
  execute 'set local role service_role';
  d1 := (public.ec_message_draft(jsonb_build_object('admin_id', fm, 'kind', 'text', 'raw_text', 'رسالة تجربة: خصم 321.45 جم بطاقة 9991 كود DRYMSG01', 'sha256', 'dry1', 'mime', 'text/plain', 'size', '50', 'file_path', 'dry/1.txt'))->>'id')::uuid;
  d2 := (public.ec_message_draft(jsonb_build_object('admin_id', fm, 'kind', 'text', 'raw_text', 'رسالة تجربة تانية بنفس اليوم والمبلغ', 'sha256', 'dry2', 'mime', 'text/plain', 'size', '40', 'file_path', 'dry/2.txt'))->>'id')::uuid;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', fmu, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', fmu::text, true); execute 'set local role authenticated';
  x := public.clinic_finance_expenses_messages('save', jsonb_build_object('id', d1, 'fields', jsonb_build_object('date', '2030-01-15', 'time', '10:00', 'amount', '321.45',
    'vendor', 'DRYRUN VENDOR', 'card_last4', '9991', 'op_code', 'DRYMSG01', 'card_type', 'ائتمان', 'bank_sender', 'بنك تجربة', 'available_balance', '1000')));
  rid := (x->>'row_id')::uuid;
  x := public.clinic_finance_expenses_messages('save', jsonb_build_object('id', d2, 'fields', jsonb_build_object('date', '2030-01-15', 'amount', '321.45', 'vendor', 'DRYRUN OTHER', 'card_last4', '9991')));
  ok := x->>'ok' = 'false' and jsonb_array_length(x->'duplicate') = 1;
  x := public.clinic_finance_expenses_messages('save', jsonb_build_object('id', d2, 'confirm_duplicate', true, 'fields', jsonb_build_object('date', '2030-01-15', 'amount', '321.45', 'vendor', 'DRYRUN OTHER', 'card_last4', '9991')));
  execute 'reset role';
  insert into _r(step, ok, detail) values ('B save + duplicate guard', rid is not null and ok and x->>'ok' = 'true'
    and exists (select 1 from clinic_finance.ec_source_rows where id = rid and source = 'message' and match_key = '2030-01-15|321.45|DRYMSG01' and payload->>'card_last4' = '9991')
    and (select count(*) from clinic_finance.ec_message_captures where status = 'saved' and raw_text like 'رسالة تجربة%' and bank_sender is not null or id = d2) = 2,
    'raw row from the message; the second needed «سجّلها برضه»');

  perform set_config('request.jwt.claims', json_build_object('sub', fmu, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', fmu::text, true); execute 'set local role authenticated';
  ok := false; begin perform public.clinic_finance_expenses_messages('retention', '{"days":30}'); exception when insufficient_privilege then ok := true; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', sau, 'role', 'authenticated')::text, true); perform set_config('request.jwt.claim.sub', sau::text, true); execute 'set local role authenticated';
  x := public.clinic_finance_expenses_messages('retention', '{"days":30}');
  execute 'reset role';
  insert into _r(step, ok, detail) values ('C retention', ok and (x->>'retention_days')::int = 30, 'FM refused, super admin set 30 days');

  update clinic_finance.ec_message_captures set saved_at = now() - interval '31 days' where id in (d1, d2);
  perform set_config('request.jwt.claims', json_build_object('role', 'service_role')::text, true); perform set_config('request.jwt.claim.role', 'service_role', true);
  execute 'set local role service_role';
  x := public.ec_message_due_cleanup(10);
  perform public.ec_message_mark_deleted(d1);
  execute 'reset role';
  insert into _r(step, ok, detail) values ('D retention cleanup', jsonb_array_length(x) >= 2
    and exists (select 1 from clinic_finance.ec_message_captures where id = d1 and original_deleted_at is not null and length(raw_text) > 0 and amount = 321.45),
    'listed ' || jsonb_array_length(x) || '; the record and the full text stay after the original is gone');
end $t$;
select step, ok, detail from _r order by n;   -- table 1

-- E) undo the steps, then the rollback body (without begin / commit)
rollback to savepoint before_steps;
do $$ begin
  if to_regclass('clinic_finance.ec_message_captures') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.ec_message_captures where status = 'saved') then raise exception 'فيه رسايل اتسجلت — دي توثيق المالك، الرجوع محتاج قراره'; end if;
  if exists (select 1 from storage.objects where bucket_id = 'ec-message-originals') then raise exception 'فيه ملفات في أرشيف الرسايل — امسحها من السيرفر الأول'; end if;
end $$;
drop function public.clinic_finance_expenses_messages(text, jsonb);
drop function public.ec_message_original(uuid), public.ec_message_mark_deleted(uuid), public.ec_message_due_cleanup(int), public.ec_message_draft(jsonb);
drop table clinic_finance.ec_message_captures;
-- the bucket is NOT deleted in SQL: this server refuses direct deletes on storage tables (storage.protect_delete).
-- It stays empty (the guard above refuses while it holds files); remove it with the Storage API if wanted.
alter table clinic_finance.ec_settings drop column message_retention_days;

select 'E rollback body' step, to_regclass('clinic_finance.ec_message_captures') is null
  and not exists (select 1 from storage.objects where bucket_id = 'ec-message-originals')
  and not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'ec_settings' and column_name = 'message_retention_days') ok,
  'table, functions and setting gone; bucket left empty (Storage API removes it)' detail;   -- table 2
rollback;
