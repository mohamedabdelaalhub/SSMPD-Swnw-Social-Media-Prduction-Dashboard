-- «أرشيف ماسا» follows «فصل الأرقام المالية» (owner 2026-12-01; reports audit fix 4, owner 2026-12-06 «موافق، ابدأ بالخمسة
-- الأولى بالترتيب»). راجعت قرارات المالك.
--
-- Found in the audit: masa_archive_lookup('open') returned Masa invoice net / discount / paid / remaining and receipt amounts to
-- every allowed role, including customer service (money_scope() = 'none'), and the screen showed them.
-- Now, when money_scope() = 'none' (any role other than owner / GM / FM / accountant / reception):
--   * invoices keep number, date, doctor, paid/deleted flags and a new has_remaining flag — net, discount, paid, remaining removed;
--   * receipts keep number, date, methods, deleted — amount removed;
--   * the result carries money_hidden = true (the screen hides the money columns and shows «عليه متبقي» / «مفيش متبقي»).
-- 'all' and 'reception' are unchanged (reception handles collection and receipts). Search results carry no money: unchanged.
-- Rule 11: the previous body is kept as public.masa_archive_lookup_before_money_scope (revoked from clients); it still checks the
-- role and writes the lookup log, so access and audit are unchanged.
-- Rollback: supabase/rollbacks/20261206110000_masa_archive_money_scope.rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('public.masa_archive_lookup(jsonb)') is null then raise exception 'طبّق أرشيف ماسا (20261120350000) الأول'; end if;
  if to_regprocedure('public.masa_archive_lookup_before_money_scope(jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.money_scope()') is null then raise exception 'طبّق فصل الأرقام المالية (money_scope) الأول'; end if;
end $$;

alter function public.masa_archive_lookup(jsonb) rename to masa_archive_lookup_before_money_scope;
revoke all on function public.masa_archive_lookup_before_money_scope(jsonb) from public, anon, authenticated;

create function public.masa_archive_lookup(p jsonb) returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare res jsonb;
begin
  res := public.masa_archive_lookup_before_money_scope(p);
  if coalesce(p->>'action', '') <> 'open' or coalesce((res->>'ok')::boolean, false) is not true or public.money_scope() <> 'none' then
    return res;
  end if;
  return res
    || jsonb_build_object('money_hidden', true)
    || jsonb_build_object('invoices', coalesce((select jsonb_agg((i - 'net' - 'discount' - 'paid' - 'remaining')
                                                  || jsonb_build_object('has_remaining', coalesce((i->>'remaining')::numeric, 0) > 0) order by o)
                                                from jsonb_array_elements(coalesce(res->'invoices', '[]'::jsonb)) with ordinality t(i, o)), '[]'::jsonb))
    || jsonb_build_object('receipts', coalesce((select jsonb_agg((r - 'amount') order by o)
                                                from jsonb_array_elements(coalesce(res->'receipts', '[]'::jsonb)) with ordinality t(r, o)), '[]'::jsonb));
end $$;
revoke all on function public.masa_archive_lookup(jsonb) from public, anon;
grant execute on function public.masa_archive_lookup(jsonb) to authenticated;

commit;
