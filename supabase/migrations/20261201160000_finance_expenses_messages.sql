-- «مصروفات ومطالبات» PR2 — «إضافة سحبة من رسالة» (owner via main chat 7, 2026-12-01; help 424 updated).
-- Paste a bank SMS or upload a screenshot → the ec-message edge function reads it with Claude (vision for the picture) → the owner /
-- financial manager reviews and edits every field → «سجّل» → ONE raw row in clinic_finance.ec_source_rows (source 'message'), so the
-- same charge arriving later from the sheet or an e-mail is recognised by its match key and never posted twice.
--   * Owner («عايز كل تفاصيل العمليات … دا هيبقي مصدر التوثيق الوحيد بعد مسح الأرشيف»): every field found in the message is kept
--     FOREVER in clinic_finance.ec_message_captures — date, time, amount, currency, original amount + exchange rate, the full vendor text,
--     last 4, card type, operation code, available balance / remaining limit, bank / sender, the FULL raw text (or the full OCR text of a
--     picture), who saved it and when, the SHA-256 of the original file and when the original was deleted.
--   * The original (text file or picture) sits in the PRIVATE storage bucket 'ec-message-originals' — no policy at all, so only the server
--     (service role) reads, writes or deletes it; «عرض الأصل» gets a 2-minute signed link from the edge function (FM / super admin).
--     Retention: ec_settings.message_retention_days (owner: 6 months = 180, editable by the super admin). public.ec_message_due_cleanup()
--     lists originals past the retention whose capture row is complete; the edge function deletes the object and calls
--     public.ec_message_mark_deleted(). The extracted data and the raw text are never deleted.
--   * Drafts (extracted but never saved) are deleted with their original after 2 days.
--   * Access: financial_manager or super_admin (clinic_finance.ec_can()). Saving refuses a probable duplicate (same match key, or same
--     day + amount + card in any source) unless «سجّلها برضه» is confirmed.
-- Requires 20261201150000. Rollback: supabase/rollbacks/20261201160000_finance_expenses_messages.rollback.sql
begin;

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

commit;
