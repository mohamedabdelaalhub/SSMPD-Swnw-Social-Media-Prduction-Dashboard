-- Speed: clinic_prices.resolve skips the pulse and rounding look-ups when the price is already on its rounding step (live profile 2026-12-23:
-- is_pulse 1,403 calls and round_unit 1,401 calls in one catalogue sync ≈ 0.77 s of 2.06 s). Every price stays the same: such a price comes
-- back unchanged from round_unit in both directions, pulse or not. Any other price goes through exactly the same code as before.
-- Rollback: supabase/rollbacks/20261223250000_price_resolve_shortcut.rollback.sql — live dry-run: tests/price-resolve-shortcut-live-rollback.sql (compares every service)
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
-- >>> body >>>
do $do$
declare fn constant regprocedure := 'clinic_prices.resolve(uuid,numeric,date,uuid)'::regprocedure; d text := pg_get_functiondef(fn); m text;
  a constant text := $a$  if p_contract is null and jsonb_typeof(r->'price') = 'number' and not clinic_prices.is_pulse(p_service) then   -- a laser pulse keeps its exact price, whatever it is
$a$;
  ins constant text := $b$  if p_contract is null and jsonb_typeof(r->'price') = 'number' then
    pr := (r->>'price')::numeric;   -- already on its step (whole piaster under 1, quarter under 50, whole pound from 50): round_unit would give it back in both directions
    if pr = round(pr, 2) and (pr < 1 or pr = trunc(pr) or (pr < 50 and pr * 4 = trunc(pr * 4))) then return r; end if;
  end if;
$b$;
begin
  select md5(prosrc) into m from pg_proc where oid = fn;
  if m <> '926014686d3e54f8a806132fd8074c11' then raise exception 'clinic_prices.resolve اتغيّرت عن النسخة المتوقعة (md5 %)', m; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة التعديل في clinic_prices.resolve مش موجودة مرة واحدة'; end if;
  create table clinic_prices.resolve_shortcut_saved(name text primary key, def text not null);
  alter table clinic_prices.resolve_shortcut_saved enable row level security;
  revoke all on clinic_prices.resolve_shortcut_saved from public, anon, authenticated;
  insert into clinic_prices.resolve_shortcut_saved values (fn::text, d);
  execute replace(d, a, ins || a);
end $do$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
