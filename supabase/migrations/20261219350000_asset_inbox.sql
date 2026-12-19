-- 20261219350000_asset_inbox — «تنبيه الأصول» (owner 2026-12-19 «ابني تنبيه الأصول»; standing rule «الاورنج انا عايز اي طلب يتعمل يوصل للي
-- المفروض يعتمده في الزرار الاورنج»).
--   1. A pending «مصروف أو أصل ثابت» request (clinic_finance.asset_classifications, 20261217010000 / gift 20261219330000) now shows in
--      «للمراجعة النهاردة» (public.clinic_review_inbox → «requests», source 'asset_classification') for whoever may review it: the SAME rule
--      as the RPC that decides it (clinic_finance.allowed('review')). Decided by the EXISTING
--      clinic_finance_asset_choice('review', {id, approve, note}) — no new approval path. mine = the maker (no buttons for him).
--   2. Duplicate guard on 'request': a supplier-funded request is refused while another request for the SAME supplier and the SAME supplier
--      invoice number (normalized: case, spaces, «#», «-», «/», «_», Arabic digits) is pending or approved. A rejected or cancelled one
--      does not block. The same-token retry still returns the earlier row (idempotent, unchanged).
--   3. 'cancel': the maker cancels his OWN pending request («إلغاء طلبي») → status 'cancelled' (new value; nothing is deleted, nothing was
--      posted for a pending request). Frees the store line / intermediate cash reservation exactly like a rejection.
-- Rename-wrappers, nothing removed: public.clinic_finance_asset_choice → clinic_finance.asset_choice_before_inbox (called for every
-- other action and after the guard); public.clinic_review_inbox → clinic_finance.review_inbox_before_asset (called first).
-- Must come after 20261219330000_asset_gift (its anchored patch reads the public body).
-- Rollback: supabase/rollbacks/20261219350000_asset_inbox.rollback.sql. Live dry-run: tests/asset-inbox-live-rollback.sql
begin;
-- >>> body (copied verbatim into tests/asset-inbox-live-rollback.sql) >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.asset_choice_before_inbox(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_asset_choice(text,jsonb)') is null or to_regclass('clinic_finance.asset_choice_saved_defs') is null
     or to_regprocedure('public.clinic_review_inbox()') is null then
    raise exception 'طبّق «مصروف أو أصل ثابت» (20261217010000) و«للمراجعة النهاردة» الأول';
  end if;
  if to_regprocedure('clinic_finance.gift_asset_account()') is null then raise exception 'طبّق «هدية من شركة» (20261219330000) الأول'; end if;
end $$;

-- 'cancelled' status (the original status check is saved for the rollback)
do $$
declare cn text; cd text;
begin
  select c.conname, pg_get_constraintdef(c.oid) into cn, cd from pg_constraint c
   where c.conrelid = 'clinic_finance.asset_classifications'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%status = ANY%';
  if cn is null then raise exception 'قيد الحالة في asset_classifications مش موجود'; end if;
  insert into clinic_finance.asset_choice_saved_defs values ('inbox:status_constraint', cn || E'\n' || cd);
  execute format('alter table clinic_finance.asset_classifications drop constraint %I', cn);
end $$;
alter table clinic_finance.asset_classifications
  add constraint asset_classifications_status_cancel check (status in ('pending', 'approved', 'rejected', 'cancelled'));

-- normalized supplier invoice number
create function clinic_finance.asset_ref_key(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select lower(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[[:space:]#/_-]+', '', 'g')) $$;
revoke all on function clinic_finance.asset_ref_key(text) from public, anon, authenticated;
create index asset_classifications_supplier_ref on clinic_finance.asset_classifications(supplier_id, clinic_finance.asset_ref_key(supplier_ref))
  where funding = 'supplier' and status in ('pending', 'approved');

-- the RPC: rename-wrapper
alter function public.clinic_finance_asset_choice(text, jsonb) set schema clinic_finance;
alter function clinic_finance.clinic_finance_asset_choice(text, jsonb) rename to asset_choice_before_inbox;
revoke all on function clinic_finance.asset_choice_before_inbox(text, jsonb) from public, anon, authenticated;

create function public.clinic_finance_asset_choice(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- asset_inbox wrapper
declare me uuid; c clinic_finance.asset_classifications%rowtype; rk text; sid uuid; tok uuid; rnote text;
begin
  p := coalesce(p, '{}');
  if p_action = 'request' and p->>'funding' = 'supplier' then
    me := clinic_finance.require_access('create');
    rk := clinic_finance.asset_ref_key(p->>'supplier_ref');
    sid := case when p->>'supplier_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p->>'supplier_id')::uuid end;
    tok := case when p->>'token' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p->>'token')::uuid end;
    if sid is not null and length(rk) >= 1 and tok is not null
       and not exists (select 1 from clinic_finance.asset_classifications where created_by = me and token = tok) then
      perform pg_advisory_xact_lock(hashtextextended('asset-supref:' || sid || ':' || rk, 0));
      select * into c from clinic_finance.asset_classifications x
       where x.funding = 'supplier' and x.supplier_id = sid and clinic_finance.asset_ref_key(x.supplier_ref) = rk
         and x.status in ('pending', 'approved')
       order by x.created_at limit 1;
      if found then
        raise exception 'فاتورة المورد رقم % مسجّلة من قبل (% — % — %) — لا يمكن تسجيلها مرتين',
          c.supplier_ref, c.name, case c.status when 'pending' then 'بانتظار الاعتماد' else 'معتمدة' end,
          to_char(c.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD')
          using errcode = '23505', hint = 'asset_duplicate_ref';
      end if;
    end if;
  elsif p_action = 'cancel' then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.asset_classifications
     where id = case when p->>'id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p->>'id')::uuid end for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if c.created_by is distinct from me then raise exception 'يلغي الطلب صاحبه فقط' using errcode = '42501'; end if;
    if c.status <> 'pending' then raise exception 'الطلب لم يعد بانتظار الاعتماد — لا يمكن إلغاؤه'; end if;
    rnote := btrim(coalesce(p->>'note', ''));
    update clinic_finance.asset_classifications set status = 'cancelled', reviewed_at = now(),
      review_note = 'ألغاه صاحب الطلب' || case when rnote <> '' then ': ' || rnote else '' end
     where id = c.id returning * into c;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'asset_choice_cancel', c.id, jsonb_build_object('note', rnote));
    return clinic_finance.asset_choice_row(c);
  end if;
  return clinic_finance.asset_choice_before_inbox(p_action, p);
end $$;
revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;

-- «للمراجعة النهاردة»: rename-wrapper
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_asset;
revoke all on function clinic_finance.review_inbox_before_asset() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- asset_inbox wrapper
declare r jsonb := clinic_finance.review_inbox_before_asset(); me uuid := public.my_admin_id(); x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  if not coalesce(clinic_finance.allowed('review'), false) then return r; end if;
  begin
    select coalesce(jsonb_agg(clinic_finance.asset_choice_row(ac) || jsonb_build_object(
             'source', 'asset_classification', 'kind', ac.choice, 'id', ac.id, 'amount', ac.cost, 'at', ac.created_at,
             'reason', nullif(ac.note, ''), 'mine', ac.created_by = me, 'approve_blocked', null, 'note_required', true,
             'rpc', 'clinic_finance_asset_choice', 'action', 'review') order by ac.created_at), '[]'::jsonb)
      into x
      from clinic_finance.asset_classifications ac
     where ac.status = 'pending';
    if jsonb_array_length(x) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(x) e where not coalesce((e->>'mine')::boolean, false);
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
commit;
