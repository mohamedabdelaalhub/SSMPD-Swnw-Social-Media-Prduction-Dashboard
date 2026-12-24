-- «في حدود 1000 جنيه في الوردية» (owner 2026-12-24): a cashier spends without anybody's approval as long as the TOTAL of his shift stays
-- within the limit; the spend that goes beyond it is sent for approval first. The receipt photo stays required, except tips and «فلوس لله».
--   Before: 1000 was the limit of ONE spend, and a collection drawer refused anything above its own smaller limits (per spend / per shift).
--   1. clinic_finance.shift_spent_free(shift): what left without an approval in this shift (shift expenses + drawer float). A spend another
--      person approved does not use up the 1000.
--   2. clinic_finance.spend_free_left(shift): how much may still leave without approval = the owner's limit (spend_approval_settings) and the
--      drawer's own «هامش الوردية», whichever is smaller, minus (1). A main treasury / financial manager / accountant: 0, as today.
--   3. Shift expense and float: a spend above that (or above the drawer's / float's per-spend limit) is saved PENDING, never refused for its
--      size. Cash in the drawer / float is still checked. Approving it is no longer refused because of the drawer's smaller limits.
--   4. The collection drawers and the float that had smaller limits get 1000 (old values saved; the accounts screen can still change them).
--   5. A new item «فلوس لله» (account 5216 like tips): no receipt, a written reason.
-- The pharmacy purchase from the drawer keeps its own rule. Nothing removed: same buttons, same settings, same review after the spend.
-- Anchored patches (each anchor exactly once; old bodies in clinic_finance.spend_total_saved_defs).
-- Rollback: supabase/rollbacks/20261224130000_shift_spend_1000_total.rollback.sql · Live dry-run: tests/shift-spend-1000-total-live-rollback.sql
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_finance.shift_expense_before_transport(text,jsonb)') is null or to_regprocedure('clinic_finance.spend_threshold_for(uuid)') is null
     or to_regprocedure('clinic_finance.spend_open_limits(uuid)') is null or to_regprocedure('public.clinic_finance_spend_approval(text,jsonb)') is null
     or to_regprocedure('public.clinic_finance_drawer_float(text,jsonb,uuid)') is null or to_regclass('clinic_finance.float_moves') is null then
    raise exception 'طبّق مصروفات الوردية واعتماد الصرف وعهدة الدرج ومواصلات الزيارة المنزلية الأول'; end if;
  if to_regclass('clinic_finance.spend_total_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

create table clinic_finance.spend_total_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.spend_total_saved_defs enable row level security;
revoke all on clinic_finance.spend_total_saved_defs from public, anon, authenticated;
create table clinic_finance.spend_total_saved_limits(kind text not null, id uuid not null, allowance numeric, max_one numeric, primary key (kind, id));
alter table clinic_finance.spend_total_saved_limits enable row level security;
revoke all on clinic_finance.spend_total_saved_limits from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ the shift's free money
create function clinic_finance.shift_spent_free(p_shift uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce((select sum(q.amount) from clinic_finance.requests q
                    where q.shift_id = p_shift and q.payload->>'source' = 'shift_allowance' and q.status = 'approved' and q.reviewed_by is null), 0)
       + coalesce((select sum(m.amount) from clinic_finance.float_moves m
                    where m.shift_id = p_shift and m.kind = 'spend' and m.status = 'posted'
                      and not exists (select 1 from clinic_finance.requests q where q.created_by = m.created_by and q.token = m.token and q.payload->>'source' = 'float_spend')), 0)
$$;
revoke all on function clinic_finance.shift_spent_free(uuid) from public, anon, authenticated;

create function clinic_finance.spend_free_left(p_shift uuid) returns numeric language sql stable security definer set search_path = pg_catalog, public as $$
  select case when t.v = 0 then 0 else greatest(0, case when clinic_finance.spend_open_limits(p_shift) then t.v
      else least(t.v, (select r.shift_expense_allowance from clinic_finance.shifts s join clinic_finance.registers r on r.id = s.register_id where s.id = p_shift)) end
      - clinic_finance.shift_spent_free(p_shift)) end
    from (select clinic_finance.spend_threshold_for(p_shift) v) t
$$;
revoke all on function clinic_finance.spend_free_left(uuid) from public, anon, authenticated;

-- ------------------------------------------------------------------------------------------------ anchored patches
do $$
declare d text; p text; i int; k int; n int; pairs text[][];
  sigs text[] := array['clinic_finance.shift_expense_before_transport(text,jsonb)', 'public.clinic_finance_drawer_float(text,jsonb,uuid)',
                       'public.clinic_finance_spend_approval(text,jsonb)', 'clinic_finance.shift_expense_items()'];
begin
  for k in 1 .. 4 loop
    pairs := case k when 1 then array[
        array[$a$'approval_threshold', clinic_finance.spend_threshold_for(sh.id), 'pending_total'$a$,
              $b$'approval_threshold', clinic_finance.spend_threshold_for(sh.id), 'free_left', clinic_finance.spend_free_left(sh.id), 'pending_total'$b$],
        array[$a$thr := clinic_finance.spend_threshold_for(sh.id);$a$,
              $b$thr := clinic_finance.spend_free_left(sh.id);   -- 20261224130000: the total of the shift, not one spend
    if not clinic_finance.spend_open_limits(sh.id) then thr := least(thr, sh.m); end if;$b$],
        array[$a$if amt > sh.m and not clinic_finance.spend_open_limits(sh.id) then$a$, $b$if false then   -- 20261224130000: above the limit it waits for approval, not refused
     $b$],
        array[$a$if amt > left_ and not clinic_finance.spend_open_limits(sh.id) then$a$, $b$if false then   -- 20261224130000
     $b$],
        array[$a$اكتب سبب الإكرامية بالتفصيل (لمين وليه)$a$, $b$اكتب السبب بالتفصيل (لمين وليه)$b$],
        array[$a$'left', case when not clinic_finance.spend_open_limits(sh.id) then left_ - amt end$a$, $b$'left', clinic_finance.spend_free_left(sh.id)$b$]]
      when 2 then array[
        array[$a$'approval_threshold', clinic_finance.spend_threshold_for(s.id)$a$, $b$'approval_threshold', clinic_finance.spend_threshold_for(s.id), 'free_left', clinic_finance.spend_free_left(s.id)$b$],
        array[$a$if amt > f.per_spend_max and amt <= clinic_finance.spend_threshold_for(sh) then$a$, $b$if false then   -- 20261224130000
     $b$],
        array[$a$if amt > clinic_finance.spend_threshold_for(sh) then$a$, $b$if amt > least(clinic_finance.spend_free_left(sh), f.per_spend_max) then$b$]]
      when 3 then array[
        array[$a$if q.amount > sh.m then$a$, $b$if false then   -- 20261224130000: a person approves it, the drawer's smaller limit does not refuse
     $b$],
        array[$a$if q.amount > left_ then$a$, $b$if false then   -- 20261224130000
     $b$]]
      else array[array[$a$    {"key":"other"$a$, $b$    {"key":"charity","label":"فلوس لله","account":"5216","no_receipt":true},
    {"key":"other"$b$]] end;
    d := pg_get_functiondef(sigs[k]::regprocedure);
    insert into clinic_finance.spend_total_saved_defs values (sigs[k], d);
    p := d;
    for i in 1 .. array_length(pairs, 1) loop
      n := (length(p) - length(replace(p, pairs[i][1], ''))) / length(pairs[i][1]);
      if n <> 1 then raise exception '% anchor % found % times (expected 1, md5 %)', sigs[k], i, n, md5(d); end if;
      p := replace(p, pairs[i][1], pairs[i][2]);
    end loop;
    execute p;
  end loop;
  if not exists (select 1 from jsonb_array_elements(clinic_finance.shift_expense_items()) e where e->>'key' = 'charity' and (e->>'no_receipt')::boolean) then raise exception 'item patch failed'; end if;
end $$;

-- ------------------------------------------------------------------------------------------------ the limits themselves: 1000
insert into clinic_finance.spend_total_saved_limits select 'register', id, shift_expense_allowance, shift_expense_max from clinic_finance.registers
 where treasury_kind = 'collection' and shift_expense_allowance > 0 and shift_expense_max > 0 and (shift_expense_allowance < 1000 or shift_expense_max < 1000);
update clinic_finance.registers r set shift_expense_allowance = greatest(r.shift_expense_allowance, 1000), shift_expense_max = greatest(r.shift_expense_max, 1000)
  from clinic_finance.spend_total_saved_limits s where s.kind = 'register' and s.id = r.id;
insert into clinic_finance.spend_total_saved_limits select 'float', id, null, per_spend_max from clinic_finance.drawer_floats where per_spend_max < 1000;
update clinic_finance.drawer_floats f set per_spend_max = 1000 from clinic_finance.spend_total_saved_limits s where s.kind = 'float' and s.id = f.id;
alter table clinic_finance.registers alter column shift_expense_allowance set default 1000, alter column shift_expense_max set default 1000;

do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
commit;
