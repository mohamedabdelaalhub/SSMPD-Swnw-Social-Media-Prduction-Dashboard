-- An entity's price for a service: the contract's own list first, then the contract's group rules (Main 10, 2026-12-24).
-- FAULT 1. A contract can have its own short list (exceptions, fallback 'block') AND group rules (e.g. every consultation at one fixed price).
-- clinic_prices.resolve_contract_rules does that right, but reception's clinic_reception.payer_price took the list's «not on the list» as the final answer
-- and never reached the rules: the consultation had no price, and the coupon fell back to the centre price. Now, only when the contract has rules:
--   1. payer_price: an item on the own list still wins, and a list with fallback base / discount still answers; when the list blocks the service the rules are
--      asked, and if they have no price either the answer is the list's, as before. A rule price also carries the contract's own dates (they were null, and the
--      arrival writes them in entity_contracts, where they are required: the booking was accepted and the arrival failed).
--   2. clinic_reception_entity_services: a contract with rules and no list answers its services instead of «مفيش قايمة أسعار».
--   3. website_payer_quote: a contract with rules is no longer quoted by its general percent; the form says «يُحدَّد عند الحضور», as for a contract with a list.
-- A contract without rules: the same answers as today, everywhere.
-- FAULT 2. With «بجواب موافقة» reception types the letter's total and nothing showed the contract's own price.
--   4. clinic_reception_entity_options answers two more keys: contract_price per contracted entity (any service; null for who may not see amounts) and letter_check.
--      The form shows one line, only when the typed total differs. Older open tabs ignore both keys.
--   5. THE SWITCH, one place: clinic_reception.letter_total_check() answers 'block' (owner 2026-12-24): the form and the server refuse a total that differs from the
--      contract price and say what to do: photograph the letter and tell the manager. 'warn' = the line only, 'off' = nothing. No contract price = no comparison.
--      Only SAVING a letter asks it. A letter saved before keeps working at arrival, execution and collection; when somebody edits it the total must be right.
--   6. payer_quote writes letter_contract_price and letter_diff_amount in the line's quote snapshot when the letter is tied to the visit's line. No new column.
-- A SERVICE THE CONTRACT EXCLUDES (price_list_terms: {service_id, excluded: true}), owner 2026-12-24: one entity did not contract one service.
--   7. payer_price answers blocked + excluded for it, also when the contract's list has a price or a fallback (clinic_prices.resolve already refused it), and every
--      way on the contract refuses with «الخدمة دي مش متعاقد عليها مع الجهة»: the coverage-% way, approval waiting and its registering, order_payer after the arrival, the letter
--      and the coupon (the letter way never looked at the contract). clinic_reception_entity_options answers contract_excluded, so the form says it before saving.
--      A service that only has no price is not refused by the letter way, as before.
-- No row is touched by applying it. The functions are patched in place on their LIVE text (each anchor exactly once, else nothing is applied); the old texts are
-- kept in clinic_reception.contract_rules_saved_defs. A function behind the read-only wall is patched in ro_inner, its public wrapper is not touched.
-- Works before or after 20261224100000 (another part of payer_quote).
-- Rollback: supabase/rollbacks/20261224180000_contract_rules_after_list.rollback.sql — live dry-run: tests/contract-rules-after-list-live-rollback.sql
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
do $$ begin
  if to_regclass('clinic_reception.contract_rules_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_reception.payer_price_before_rules(uuid,uuid,date)') is null or to_regprocedure('clinic_reception.payer_price(uuid,uuid,date)') is null
     or to_regprocedure('clinic_prices.resolve_contract_rules(uuid,numeric,date,uuid)') is null or to_regclass('clinic_prices.contract_price_rules') is null
     then raise exception 'قواعد تسعير العقود ناقصة'; end if;
  if to_regclass('clinic_reception.entity_options_saved_defs') is null then raise exception 'طبّق 20261224040000 الأول'; end if;
  if to_regprocedure('public.money_scope()') is null or to_regprocedure('clinic_reception.entity_payer_check(jsonb,uuid,date,uuid)') is null
     or to_regprocedure('clinic_reception.payer_contract_check_before_approval_cases(jsonb,uuid,date)') is null
     or to_regprocedure('clinic_reception.payer_quote(uuid,uuid)') is null or to_regprocedure('public.website_payer_quote(uuid,numeric,date)') is null then raise exception 'دوال الجهات ناقصة'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.contract_rules_saved_defs(name text primary key, def text not null, new_md5 text);
alter table clinic_reception.contract_rules_saved_defs enable row level security;
revoke all on clinic_reception.contract_rules_saved_defs from public, anon, authenticated;

-- THE SWITCH: a letter whose total differs from the contract price → 'block' (refused, owner 2026-12-24) | 'warn' (one line, saving goes on) | 'off'
create function clinic_reception.letter_total_check() returns text
language sql stable set search_path = pg_catalog as $$ select 'block'::text $$;
revoke all on function clinic_reception.letter_total_check() from public, anon, authenticated;

-- the contract's own price of a service, only to compare with a letter: null when there is none; it never raises, so it never stops a list, a booking or an arrival
create function clinic_reception.contract_price_of(p_contract uuid, p_service uuid, p_day date) returns numeric
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  return nullif((clinic_reception.payer_price(p_contract, p_service, p_day)->>'price')::numeric, 0);
exception when others then return null;
end $$;
revoke all on function clinic_reception.contract_price_of(uuid, uuid, date) from public, anon, authenticated;

-- the contract itself says this service is not contracted (price_list_terms, excluded = true)
create function clinic_reception.contract_excludes(p_contract uuid, p_service uuid) returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from public.contracting_entity_contracts c cross join lateral jsonb_array_elements(c.price_list_terms) t join clinic_reception.services s on s.id = p_service
                  where c.id = p_contract and t->>'service_id' = to_jsonb(s)->>'pricing_service_id' and t->>'excluded' = 'true')
$$;
revoke all on function clinic_reception.contract_excludes(uuid, uuid) from public, anon, authenticated;

do $do$
declare i int; n int; d text; fn text; last_fn text;
  no_price constant text := $a$if (pr->>'blocked')::boolean then raise exception 'الخدمة دي مش في قايمة أسعار الجهة'; end if;$a$;
  say_why constant text := $b$if (pr->>'blocked')::boolean then raise exception '%', case when pr->>'excluded' = 'true' then 'الخدمة دي مش متعاقد عليها مع الجهة' else 'الخدمة دي مش في قايمة أسعار الجهة' end; end if;$b$;
  p constant text[] := array[
    -- 7. a service the contract excludes: before any price
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$  pr := clinic_reception.payer_price_before_rules(p_contract, p_service, p_day);$a$,
    $b$  if clinic_reception.contract_excludes(p_contract, p_service) then
    return jsonb_build_object('price', null, 'blocked', true, 'excluded', true, 'list_id', null, 'list_name', 'عقد الجهة', 'reason', 'الخدمة دي مش متعاقد عليها مع الجهة');
  end if;
  pr := clinic_reception.payer_price_before_rules(p_contract, p_service, p_day);$b$,
    -- 1. the own list, then the rules
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$  if pr is not null then return pr; end if;                     -- a contract with its own active list: unchanged$a$,
    $b$  if pr is not null and (not coalesce((pr->>'blocked')::boolean, false)      -- its own active list prices the service
     or not exists (select 1 from clinic_prices.contract_price_rules where contract_id = p_contract)) then return pr; end if;   -- or there are no rules to ask$b$,
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد', 'reason', sqlerrm);$a$,
    $b$    if pr is not null then return pr; end if;                   -- the rules have no price for it either: the list's own answer
    return jsonb_build_object('price', null, 'blocked', true, 'source', 'contract_rule', 'list_id', null, 'list_name', 'قواعد تسعير العقد', 'reason', sqlerrm);$b$,
    'clinic_reception.payer_price(uuid,uuid,date)',
    $a$    'valid_from', null, 'valid_to', null);$a$,
    $b$    'valid_from', (select c.start_date from public.contracting_entity_contracts c where c.id = p_contract),
    'valid_to', (select coalesce(c.end_date, date '9999-12-31') from public.contracting_entity_contracts c where c.id = p_contract));$b$,
    -- 2. the services of a contract that has rules and no list
    'clinic_reception_entity_services(uuid,uuid,date)',
    $a$  if lid is null then raise exception$a$,
    $b$  if lid is null and not exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = p_contract) then raise exception$b$,
    -- 3. the website
    'public.website_payer_quote(uuid,numeric,date)',
    $a$  return round(p_base * (1 - v_pct / 100));$a$,
    $b$  if exists (select 1 from clinic_prices.contract_price_rules r where r.contract_id = v_contract) then return null; end if;   -- its rules set the price, not the general percent
  return round(p_base * (1 - v_pct / 100));$b$,
    -- 4. the form: the contract price next to coupon_total, asked once per contract (a consultation: the very same answer coupon_total uses)
    'clinic_reception_entity_options(uuid,uuid,date)',
    $a$'coupon_total', case when cons and k.id is not null then coalesce((clinic_reception.payer_price(k.id, p_service, d)->>'price')::numeric, base) end) x$a$,
    $b$'coupon_total', case when cons and k.id is not null then coalesce(kp.price, base) end,
             'contract_price', case when (select public.money_scope()) <> 'none' then nullif(kp.price, 0) end,
             'contract_excluded', k.id is not null and p_service is not null and clinic_reception.contract_excludes(k.id, p_service)) x$b$,
    'clinic_reception_entity_options(uuid,uuid,date)',
    $a$ limit 1) k on true$a$,
    $b$ limit 1) k on true
      left join lateral (select case when cons then (clinic_reception.payer_price(k.id, p_service, d)->>'price')::numeric
                                     else clinic_reception.contract_price_of(k.id, p_service, d) end price
                          where k.id is not null and p_service is not null offset 0) kp on true$b$,
    'clinic_reception_entity_options(uuid,uuid,date)',
    $a$'consultation', cons, 'entities', rows)$a$,
    $b$'consultation', cons, 'letter_check', clinic_reception.letter_total_check(), 'entities', rows)$b$,
    -- 5. saving a letter (or a coupon) on an excluded service, or a total that differs while the switch says 'block'
    'clinic_reception.entity_payer_check(jsonb,uuid,date,uuid)',
    $a$  clm := clinic_reception.entity_money(p->>'payer_claim');$a$,
    $b$  if clinic_reception.contract_excludes(cid, p_service) then raise exception 'الخدمة دي مش متعاقد عليها مع الجهة'; end if;
  clm := clinic_reception.entity_money(p->>'payer_claim');$b$,
    'clinic_reception.entity_payer_check(jsonb,uuid,date,uuid)',
    $a$    if clm > tot then raise exception 'ما يتحمله المشروع أكبر من إجمالي الجواب'; end if;$a$,
    $b$    if clm > tot then raise exception 'ما يتحمله المشروع أكبر من إجمالي الجواب'; end if;
    if clinic_reception.letter_total_check() = 'block' and tot <> clinic_reception.contract_price_of(cid, p_service, p_day) then
      raise exception '%', case when public.money_scope() = 'none' then 'إجمالي الجواب مختلف عن سعر العقد'
          else 'سعر العقد ' || trim_scale(clinic_reception.contract_price_of(cid, p_service, p_day)) || ' ج.م وإجمالي الجواب ' || trim_scale(tot) || ' ج.م' end
        || ' — لو ده المكتوب في الجواب، صوّره وبلّغ مديرك'; end if;$b$,
    -- 6. the quote of the line remembers the contract price and the difference
    'clinic_reception.payer_quote(uuid,uuid)',
    $a$'letter_total', l.total, 'letter_claim', l.claim)$a$,
    $b$'letter_total', l.total, 'letter_claim', l.claim)
              || coalesce((select jsonb_build_object('letter_contract_price', x.price, 'letter_diff_amount', l.total - x.price)
                             from (select clinic_reception.contract_price_of(l.contract_id, o.service_id, d) price where l.mode = 'letter' offset 0) x where x.price is not null), '{}'::jsonb)$b$,
    -- 7. the other ways on the contract say why
    'clinic_reception.payer_contract_check(jsonb,uuid,date)', no_price, say_why,
    'clinic_reception.payer_contract_check_before_approval_cases(jsonb,uuid,date)', no_price, say_why,
    'clinic_reception.payer_contract_check_before_consult(jsonb,uuid,date)', no_price, say_why,
    'clinic_reception.approval_record(uuid,jsonb,uuid)',
    $a$  if pr is null or coalesce((pr->>'blocked')::boolean, true) or pr->>'price' is null then raise exception 'الخدمة دي مش في قايمة الجهة — راجع الحسابات'; end if;$a$,
    $b$  if pr->>'excluded' = 'true' then raise exception 'الخدمة دي مش متعاقد عليها مع الجهة — الغي الحالة وحاسب المريض كاش'; end if;
  if pr is null or coalesce((pr->>'blocked')::boolean, true) or pr->>'price' is null then raise exception 'الخدمة دي مش في قايمة الجهة — راجع الحسابات'; end if;$b$,
    'clinic_reception.payer_quote_before_entity_names(uuid,uuid)',
    $a$  if pr is null or (pr->>'blocked')::boolean then raise exception 'قايمة$a$,
    $b$  if pr->>'excluded' = 'true' then raise exception 'الخدمة دي مش متعاقد عليها مع الجهة — غيّر طريقة الدفع الأول'; end if;
  if pr is null or (pr->>'blocked')::boolean then raise exception 'قايمة$b$];
begin
  -- the points of one function come together; it is written once, after its last point
  for i in 1 .. array_length(p, 1) / 3 loop
    if p[3 * i - 2] is distinct from last_fn then
      last_fn := p[3 * i - 2];
      -- a screen function without its schema: the body behind the read-only wall when it is behind it, else the public one
      fn := case when last_fn like '%.%(%' then last_fn when to_regprocedure('ro_inner.' || last_fn) is not null then 'ro_inner.' || last_fn else 'public.' || last_fn end;
      if to_regprocedure(fn) is null then raise exception 'الدالة % مش موجودة', fn; end if;
      d := pg_get_functiondef(fn::regprocedure);
      insert into clinic_reception.contract_rules_saved_defs(name, def) values (fn, d);
    end if;
    n := (length(d) - length(replace(d, p[3 * i - 1], ''))) / length(p[3 * i - 1]);
    if n <> 1 then raise exception 'نقطة التعديل % في % لقيتها % مرة', i, fn, n; end if;
    d := replace(d, p[3 * i - 1], p[3 * i]);
    if p[3 * i + 1] is distinct from last_fn then execute d; end if;
  end loop;
  update clinic_reception.contract_rules_saved_defs s set new_md5 = (select md5(prosrc) from pg_proc where oid = s.name::regprocedure);
end $do$;
-- <<< body <<<
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
commit;
