-- «التارجت بتاعي»: the AMOUNT target is shown as a percentage only for nursing and customer service (owner 2026-12-01, via main chat 7:
-- «التارجت يبقى بالنسبة بس»). Enforced on the server: public.staff_targets_my no longer RETURNS the money figures of these two
-- departments — the money metric keeps only label / unit / state / achievement (%) and gets percent_only = true and expected_pct
-- (where the person should be today, in % of the target). Removed keys for them: actual, target, expected, gap.
-- Reception keeps the amounts (collection is its job). The incentive tiers (their amounts) stay visible to their owner.
-- The board (owner / general manager / super admin / HR) is unchanged.
-- Technique: one anchored in-place patch of the live staff_targets_my body; the old body is saved for the rollback.
-- Rollback: supabase/rollbacks/20261201210000_staff_targets_amount_percent.rollback.sql
begin;
do $$ begin
  if to_regprocedure('public.staff_targets_my(text,date)') is null then raise exception 'طبّق التارجت والالتزام (20261201200000) أولًا'; end if;
  if exists (select 1 from public.staff_targets_saved_defs where sig = 'amount_percent:public.staff_targets_my(text,date)') then
    raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;

insert into public.staff_targets_saved_defs(sig, def)
values ('amount_percent:public.staff_targets_my(text,date)', pg_get_functiondef('public.staff_targets_my(text,date)'::regprocedure));

do $$ declare def text := pg_get_functiondef('public.staff_targets_my(text,date)'::regprocedure);
  a text := $a$  return jsonb_build_object('period', coalesce(p_period, 'month'), 'from', f, 'to', t, 'month', m0, 'dept', v_dept,$a$;
  b text := $b$  -- nursing / customer service: the amount target as a percentage only — the money figures never leave the server
  if v_dept in ('nursing', 'customer_service') then
    select coalesce(jsonb_agg(case when x.m->>'unit' = 'money' then
             (x.m - 'actual' - 'target' - 'expected' - 'gap') || jsonb_build_object('percent_only', true,
               'expected_pct', case when (x.m->>'target')::numeric > 0 and x.m->>'expected' is not null
                                    then round(100 * (x.m->>'expected')::numeric / (x.m->>'target')::numeric) end)
           else x.m end order by x.i), '[]'::jsonb)
      into out_metrics from jsonb_array_elements(out_metrics) with ordinality x(m, i);
  end if;
  return jsonb_build_object('period', coalesce(p_period, 'month'), 'from', f, 'to', t, 'month', m0, 'dept', v_dept,$b$;
begin
  if (length(def) - length(replace(def, a, ''))) <> length(a) then raise exception 'staff_targets_my اتغيرت على السيرفر — المقطع مش موجود مرة واحدة'; end if;
  execute replace(def, a, b);
end $$;
commit;
