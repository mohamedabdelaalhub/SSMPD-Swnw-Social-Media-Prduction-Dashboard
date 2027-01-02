-- «تسجيل هالك» and «تسجيل الصرف»: one press, one movement.
-- Before: the two windows stayed open while saving and the server had no request key, so a double press took the stock out twice.
-- Now the windows lock their button and send a key; the same key from the same person gives the first answer again and moves nothing.
-- The two old functions are unchanged, so a page that was open before the release keeps working.
-- Rollback: supabase/rollbacks/20270104217000_stock_out_once.rollback.sql — live test: tests/check-fix-stock-out-once-live-rollback.sql
begin;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin if to_regprocedure('public.inventory_stock_out_once(text,jsonb,uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if; end $$;
create function public.inventory_stock_out_once(p_action text, p_payload jsonb, p_token uuid) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); op clinic_finance.journal_operations%rowtype; v jsonb;
begin
  if me is null then raise exception 'سجّل الدخول' using errcode = '42501'; end if;
  if p_token is null or jsonb_typeof(p_payload) is distinct from 'object' or p_action is null or p_action not in ('consume', 'fulfill') then raise exception 'طلب غير صالح'; end if;
  perform pg_advisory_xact_lock(hashtextextended(me::text || p_token::text, 0));
  select * into op from clinic_finance.journal_operations where actor = me and token = p_token;
  if found then
    if op.action <> 'stock_out_' || p_action or op.payload <> p_payload then raise exception 'مفتاح مكرر لبيانات مختلفة'; end if;
    return op.result || jsonb_build_object('repeat', true);
  end if;
  if p_action = 'consume' then   -- every check stays where it was: inside the two functions
    v := jsonb_build_object('id', public.inventory_consume_at((p_payload->>'location')::uuid, (p_payload->>'item')::uuid, (p_payload->>'quantity')::numeric, p_payload->>'kind',
           coalesce(p_payload->>'note', ''), '', '', nullif(p_payload->>'lot', '')::uuid));
  else
    perform public.inventory_fulfill_issue((p_payload->>'id')::uuid, p_payload->'lines', coalesce(p_payload->>'note', ''));
    v := jsonb_build_object('id', p_payload->>'id');
  end if;
  insert into clinic_finance.journal_operations(actor, token, action, payload, result, created_at) values (me, p_token, 'stock_out_' || p_action, p_payload, v, now());
  return v;
end $$;
revoke all on function public.inventory_stock_out_once(text, jsonb, uuid) from public, anon;
grant execute on function public.inventory_stock_out_once(text, jsonb, uuid) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
