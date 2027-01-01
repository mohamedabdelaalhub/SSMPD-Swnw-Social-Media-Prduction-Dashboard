-- R4 of the 2026-12-18 finance audit (docs/audits/2026-12-18-finance-audit.md #5, A-reception.md R4): «كاش قبل الخدمة» that a colleague
-- (or the closer without an open shift) still holds was ignored by every «what is owed» figure, so «تحصيل الفرق» after «إنهاء الزيارة»,
-- «الباقي يتأجل» and «حصّل» at arrival asked the patient AGAIN for cash that is already in a staff member's hand (double collection).
--   * clinic_reception.visit_held(visit) = Σ PENDING pre-service holds of that visit — the same visit / appointment / patient match the
--     convert uses (20261214180000 pre_service_holds_convert), whoever holds them.
--   * clinic_reception.visit_to_collect (arrival «حصّل», employee debt at arrival) = the old figure − visit_held, floored 0.
--   * public.clinic_reception_owed:
--       visit_due — due = invoices due − held (floored 0); adds held, invoices_due and held_by [{holder_id, holder_name, amount}].
--                   So after the closer's own holds are converted, «تحصيل الفرق» opens only for what nobody holds.
--       defer     — refused when the held cash covers the rest (hint 'held_covers'); otherwise the follow-up amount = owed − held.
--       list      — remaining = owed − held (rows the held cash covers leave the open lists); held is added per row; counts follow.
--   * clinic_reception.visit_owed is UNCHANGED on purpose: the convert itself uses it to post the receipt (it must see the full invoice due).
-- Wrappers by rename (bodies untouched): public.clinic_reception_owed → clinic_reception.owed_before_held,
--   clinic_reception.visit_to_collect → clinic_reception.visit_to_collect_before_held. Nothing removed.
-- Rollback: supabase/rollbacks/20261218230000_held_in_owed.rollback.sql — live dry-run: tests/held-in-owed-live-rollback.sql
-- grant-decision: clinic_reception.visit_held_by (revoked in the multi-function «revoke all on function …» list below)
begin;
set local lock_timeout = '5s';

do $$ begin
  if to_regprocedure('clinic_reception.visit_held(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_reception.pre_service_holds') is null or to_regprocedure('clinic_reception.visit_owed(uuid)') is null
     or to_regprocedure('clinic_reception.visit_to_collect(uuid)') is null or to_regprocedure('public.clinic_reception_owed(uuid,text,jsonb)') is null
     or to_regprocedure('clinic_reception.follow_up_can_change(uuid)') is null then
    raise exception 'المكونات المطلوبة مش موجودة (فلوس قبل الخدمة 20261214180000 / الباقي على المريض 20261204090000 / التحصيل عند الوصول 20261205100000)'; end if;
end $$;

-- pending pre-service cash of a visit, whoever holds it (same match as pre_service_holds_convert)
create function clinic_reception.visit_held(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(sum(y.amount), 0) from clinic_reception.visits v
    join clinic_reception.pre_service_holds y on y.workspace_id = v.workspace_id and y.status = 'pending'
     and (y.visit_id = v.id or (y.visit_id is null and y.appointment_id = v.appointment_id)
          or (y.visit_id is null and y.appointment_id is null and y.patient_id = v.patient_id))
   where v.id = p_visit
$$;
create function clinic_reception.visit_held_by(p_visit uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select coalesce(jsonb_agg(jsonb_build_object('holder_id', x.holder_id, 'amount', x.s,
           'holder_name', (select coalesce(nullif(a.name, ''), a.email) from public.admins a where a.id = x.holder_id)) order by x.s desc), '[]'::jsonb)
    from (select y.holder_id, sum(y.amount) s from clinic_reception.visits v
            join clinic_reception.pre_service_holds y on y.workspace_id = v.workspace_id and y.status = 'pending'
             and (y.visit_id = v.id or (y.visit_id is null and y.appointment_id = v.appointment_id)
                  or (y.visit_id is null and y.appointment_id is null and y.patient_id = v.patient_id))
           where v.id = p_visit group by y.holder_id) x
$$;
revoke all on function clinic_reception.visit_held(uuid), clinic_reception.visit_held_by(uuid) from public, anon, authenticated;

-- arrival «حصّل» / employee debt at arrival: what nobody holds yet
alter function clinic_reception.visit_to_collect(uuid) rename to visit_to_collect_before_held;
create function clinic_reception.visit_to_collect(p_visit uuid) returns numeric
language sql stable security definer set search_path = pg_catalog, public as $$
  select greatest(0, round(clinic_reception.visit_to_collect_before_held(p_visit) - clinic_reception.visit_held(p_visit), 2))
$$;
revoke all on function clinic_reception.visit_to_collect(uuid) from public, anon, authenticated;

alter function public.clinic_reception_owed(uuid, text, jsonb) rename to owed_before_held;
alter function public.owed_before_held(uuid, text, jsonb) set schema clinic_reception;
revoke all on function clinic_reception.owed_before_held(uuid, text, jsonb) from public, anon, authenticated;

create function public.clinic_reception_owed(p_workspace uuid, p_action text, p_payload jsonb default '{}')
returns jsonb language plpgsql security definer set search_path = pg_catalog, public as $$
declare v jsonb; vis clinic_reception.visits%rowtype; held numeric := 0; owed numeric; v_rows jsonb; today date := (now() at time zone 'Africa/Cairo')::date;
  sc text;
begin
  p_payload := coalesce(p_payload, '{}'::jsonb);
  if p_action = 'defer' then
    perform clinic_reception.follow_up_can_change(p_workspace);
    if nullif(p_payload->>'visit_id', '') is not null then
      select * into vis from clinic_reception.visits where id = (p_payload->>'visit_id')::uuid and workspace_id = p_workspace;
    else
      select * into vis from clinic_reception.visits where appointment_id = nullif(p_payload->>'appointment_id', '')::uuid and workspace_id = p_workspace;
    end if;
    if vis.id is not null then
      held := clinic_reception.visit_held(vis.id); owed := clinic_reception.visit_owed(vis.id);
      if held > 0 and owed > 0 and owed - held <= 0 then
        raise exception 'الباقي على الزيارة دي كاش قبل الخدمة مع موظف — بيتحوّل لإيصال، مفيش حاجة تتأجل' using hint = 'held_covers'; end if;
    end if;
  end if;

  v := clinic_reception.owed_before_held(p_workspace, p_action, p_payload);

  if p_action = 'visit_due' and nullif(v->>'visit_id', '') is not null then
    held := clinic_reception.visit_held((v->>'visit_id')::uuid);
    return v || jsonb_build_object('invoices_due', v->'due', 'held', held,
      'due', greatest(round(coalesce((v->>'due')::numeric, 0) - held, 2), 0),
      'held_by', clinic_reception.visit_held_by((v->>'visit_id')::uuid));
  elsif p_action = 'defer' and held > 0 then
    update clinic_reception.owed_follow_ups set amount = round(owed - held, 2) where id = (v->>'id')::uuid;
    return v || jsonb_build_object('amount', round(owed - held, 2), 'held', held);
  elsif p_action = 'list' and jsonb_typeof(v->'rows') = 'array' then
    sc := coalesce(nullif(p_payload->>'scope', ''), 'open');
    select coalesce(jsonb_agg(r || jsonb_build_object('held', h, 'remaining', greatest(round((r->>'remaining')::numeric - h, 2), 0)) order by o), '[]'::jsonb)
      into v_rows
      from (select r, o, clinic_reception.visit_held((r->>'visit_id')::uuid) h from jsonb_array_elements(v->'rows') with ordinality t(r, o)) x
     where sc = 'paid' or (r->>'remaining')::numeric - h > 0;
    return v || jsonb_build_object('rows', v_rows,
      'counts', (with y as (select o.follower_id, o.due_on,
                     clinic_reception.visit_owed(o.visit_id) - clinic_reception.visit_held(o.visit_id) remaining
                   from clinic_reception.owed_follow_ups o where o.workspace_id = p_workspace and o.status = 'open')
        select jsonb_build_object('open', count(*) filter (where remaining > 0), 'today', count(*) filter (where remaining > 0 and due_on = today),
                 'late', count(*) filter (where remaining > 0 and due_on < today),
                 'mine', count(*) filter (where remaining > 0 and follower_id = (v->>'me')::uuid),
                 'total', coalesce(sum(remaining) filter (where remaining > 0), 0)) from y));
  end if;
  return v;
end $$;
revoke all on function public.clinic_reception_owed(uuid, text, jsonb) from public, anon;
grant execute on function public.clinic_reception_owed(uuid, text, jsonb) to authenticated;
commit;
