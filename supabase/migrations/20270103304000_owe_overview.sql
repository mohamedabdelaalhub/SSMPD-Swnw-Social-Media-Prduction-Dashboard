-- «اللي علينا واللي لينا» (owner 2026-12-24 «موافق، ابني صفحة المورد و«اللي علينا واللي لينا»»; drawing approved the same day).
-- Read only: public.clinic_finance_owe(action, payload): overview (suppliers by age beside entity claims by age) and entity (one page per entity).
--   * Suppliers: the rows of the suppliers list (20261224400000), so the total is the sum of clinic_finance.supplier_balance.
--   * Claims: every claim of clinic_finance.insurance_claims with something left (clinic_finance.claim_due), not cancelled and not on a voided invoice: the figures of «فواتير ومطالبات الجهات».
--     Who sees what is the same as there: a reviewer sees all, others the claims they entered, and only the branches they see.
--   * Age counts from the day the claim was submitted. A claim not submitted yet is apart, with its own age from the day of the service.
--   * An old claim whose insurer is only written text stays under that text, marked; no match is guessed.
--   * Outside the totals, each on its own line: booking platforms, suppliers who owe us, claims still at the desk (reception, live spaces) that the claims screen does not hold yet, and
--     what is left on cancelled or voided claims while the insurance screen still counts it.
--   * One branch on the screen (owner: Swnw and Zamzam never on one screen): the branch picked at the top; nothing picked = the main branch, and the screen names the other branches that have
--     something open, without adding them.
-- Works with or without 20261224240000 (desk claims enter the entity's dues): a desk claim is counted once, on the side it is on.
-- Rollback: supabase/rollbacks/20270103304000_owe_overview.rollback.sql — live dry-run: tests/owe-overview-live-rollback.sql
begin;
set local lock_timeout = '3s';
do $$ declare t text; begin
  if to_regprocedure('public.clinic_finance_owe(text,jsonb)') is not null then raise exception 'سبق تطبيق هذا الملف'; end if;
  foreach t in array array['clinic_finance.supplier_list_rows()', 'clinic_finance.supplier_page_writer()', 'clinic_finance.claim_due(uuid)', 'clinic_finance.platform_balances()', 'clinic_finance.visible_branches()', 'public.default_branch_id()',
      'clinic_finance.in_branches(uuid,uuid[])', 'clinic_finance.sees_default_branch()', 'clinic_finance.allowed(text)', 'clinic_finance.require_access(text)', 'public.entity_claims_workspace(uuid,date,date,text)'] loop
    if to_regprocedure(t) is null then raise exception 'ناقص % (طبّق 20261224400000 أولًا)', t; end if;
  end loop;
end $$;
-- >>> body >>>
-- the branches one reading of this screen covers: the picked one; with nothing picked the main branch when the person sees it, else the person's own
create function clinic_finance.owe_branches() returns uuid[] language sql stable security definer set search_path = pg_catalog, public as $$
  select case when v.a is null or public.default_branch_id() = any(v.a) and cardinality(v.a) > 1 then array[public.default_branch_id()] else v.a end from (select clinic_finance.visible_branches() a) v $$;
revoke all on function clinic_finance.owe_branches() from public, anon, authenticated;

-- every claim this person may see, open or settled. key = the entity, or the written name when there is none
create function clinic_finance.owe_claim_rows(p_in uuid[] default clinic_finance.owe_branches()) returns table(id uuid, key text, entity_id uuid, name text, reference text, amount numeric, due numeric, collected numeric, cut numeric, day date, dead boolean,
  batch_id uuid, batch_ref text, batch_status text, claimed numeric, period_from date, period_to date, submitted date, due_date date)
language sql stable security definer set search_path = pg_catalog, public as $$
  with me as (select public.my_admin_id() id, coalesce(clinic_finance.allowed('review'), false) rev, p_in vis),
  c as (
    select k.*, i.voided, i.branch_id, dw.branch_id desk_branch, dk.id desk_id, coalesce(x.entity_id, ct.entity_id, de.contracting_entity_id) eid, de.name desk_name,
           coalesce(x.service_date, ((case when dk.id is null then i.created_at else di.created_at end) at time zone 'Africa/Cairo')::date, (k.created_at at time zone 'Africa/Cairo')::date) sday
      from clinic_finance.insurance_claims k
      left join clinic_finance.invoices i on i.id = k.invoice_id
      left join clinic_finance.entity_service_invoices x on x.invoice_id = k.invoice_id
      left join public.contracting_entity_contracts ct on ct.id = k.contract_id
      left join clinic_reception.claims dk on dk.id = nullif(to_jsonb(k)->>'desk_claim_id', '')::uuid
      left join clinic_reception.invoices di on di.id = dk.invoice_id left join clinic_reception.entities de on de.id = dk.entity_id left join clinic_reception.workspaces dw on dw.id = dk.workspace_id)
  select c.id, coalesce(e.id::text, 'name:' || btrim(coalesce(c.desk_name, c.insurer))), e.id, coalesce(e.name, btrim(coalesce(c.desk_name, c.insurer))), c.reference, c.amount, clinic_finance.claim_due(c.id),
         coalesce((select sum(r.amount) from clinic_finance.insurance_claim_receipts r where r.claim_id = c.id), 0) + coalesce((select sum(a.amount) from clinic_finance.insurance_actions a where a.claim_id = c.id and a.status = 'approved' and a.kind = 'payment'), 0),
         coalesce((select sum(a.amount) from clinic_finance.insurance_actions a where a.claim_id = c.id and a.status = 'approved' and a.kind = 'contractual'), 0),
         c.sday, c.status = 'cancelled' or coalesce(c.voided, false), b.id, b.reference, b.status, b.claimed, b.period_from, b.period_to, (b.submitted_at at time zone 'Africa/Cairo')::date,
         coalesce(b.due_date, f.due_date)
    from c cross join me left join public.contracting_entities e on e.id = c.eid
    left join lateral (select t.id, t.reference, t.status, t.period_from, t.period_to, t.submitted_at, t.due_date, (l.snapshot->>'claimed_amount')::numeric claimed
                         from clinic_finance.entity_claim_batch_lines l join clinic_finance.entity_claim_batches t on t.id = l.batch_id where l.claim_id = c.id and not l.released and t.status <> 'cancelled' limit 1) b on true
    left join lateral (select u.due_date from clinic_finance.claim_followups u where u.claim_id = c.id order by u.created_at desc, u.id desc limit 1) f on true
   where (me.rev or c.created_by = me.id) and clinic_finance.in_branches(coalesce(c.branch_id, c.desk_branch), me.vis)
$$;
revoke all on function clinic_finance.owe_claim_rows(uuid[]) from public, anon, authenticated;

-- entity shares still at the desk: the reception's own claims (live spaces) that have no row in the claims screen
create function clinic_finance.owe_desk_rows(p_in uuid[] default clinic_finance.owe_branches()) returns table(id uuid, key text, name text, due numeric, day date)
language sql stable security definer set search_path = pg_catalog, public as $$
  select c.id, coalesce(x.id::text, 'name:' || btrim(e.name)), coalesce(x.name, btrim(e.name)), c.amount - c.paid - c.contractual, (i.created_at at time zone 'Africa/Cairo')::date
    from clinic_reception.claims c join clinic_reception.workspaces w on w.id = c.workspace_id and w.mode = 'live' join clinic_reception.entities e on e.id = c.entity_id
    join clinic_reception.invoices i on i.id = c.invoice_id left join public.contracting_entities x on x.id = e.contracting_entity_id
   where c.amount - c.paid - c.contractual > 0 and not coalesce((c.snapshot->>'voided')::boolean, false) and clinic_finance.in_branches(w.branch_id, p_in)
     and not exists (select 1 from clinic_finance.insurance_claims k where to_jsonb(k)->>'desk_claim_id' = c.id::text)
$$;
revoke all on function clinic_finance.owe_desk_rows(uuid[]) from public, anon, authenticated;

create function clinic_finance.owe_overview() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare today date := (now() at time zone 'Africa/Cairo')::date; sees boolean := clinic_finance.sees_default_branch(); s jsonb := '[]'; ent jsonb; tot numeric; gone numeric; desk jsonb; plat jsonb := '[]'; vis uuid[] := clinic_finance.visible_branches(); mine uuid[] := clinic_finance.owe_branches(); away jsonb;
begin
  if sees then
    s := clinic_finance.supplier_list_rows();
    select coalesce(jsonb_agg(jsonb_build_object('name', b.name, 'balance', b.balance) order by b.name), '[]'::jsonb) into plat from clinic_finance.platform_balances() b where b.balance <> 0;
  end if;
  with r as materialized (select x.*, x.submitted is not null sent from clinic_finance.owe_claim_rows() x where x.due > 0),
  g as (
    select r.key, max(r.name) nm, bool_or(r.entity_id is not null) linked, sum(r.due) total, count(*) n,
           coalesce(sum(r.due) filter (where r.sent and today - r.submitted <= 30), 0) a30, coalesce(sum(r.due) filter (where r.sent and today - r.submitted between 31 and 45), 0) a45,
           coalesce(sum(r.due) filter (where r.sent and today - r.submitted > 45), 0) a99, max(today - r.submitted) filter (where r.sent) oldest,
           coalesce(sum(r.due) filter (where not r.sent), 0) wait, coalesce(sum(r.due) filter (where not r.sent and today - r.day <= 30), 0) w30,
           coalesce(sum(r.due) filter (where not r.sent and today - r.day between 31 and 45), 0) w45, coalesce(sum(r.due) filter (where not r.sent and today - r.day > 45), 0) w99, max(today - r.day) filter (where not r.sent) wait_oldest,
           coalesce(sum(r.due) filter (where r.sent and r.batch_status = 'submitted' and r.due_date < today), 0) late, coalesce(max(today - r.due_date) filter (where r.sent and r.batch_status = 'submitted' and r.due_date < today), 0) late_days,
           coalesce(sum(r.due) filter (where r.batch_status = 'returned'), 0) returned, coalesce(sum(r.due) filter (where r.batch_status = 'approved'), 0) approved, coalesce(sum(r.due) filter (where r.batch_status = 'review'), 0) review,
           coalesce(sum(r.due) filter (where r.batch_status = 'draft'), 0) draft, coalesce(sum(r.due) filter (where r.batch_id is null), 0) loose, min(r.due_date) filter (where r.batch_status = 'submitted' and r.due_date >= today) next_due
      from r where not r.dead group by r.key)
  select coalesce((select jsonb_agg(to_jsonb(g) - 'nm' || jsonb_build_object('name', g.nm) order by g.total desc, g.nm) from g), '[]'::jsonb), coalesce((select sum(g.total) from g), 0), coalesce((select sum(r.due) from r where r.dead), 0)
    into ent, tot, gone;
  select coalesce(jsonb_agg(jsonb_build_object('key', d.key, 'name', d.name, 'amount', d.amount, 'count', d.n, 'oldest', d.oldest) order by d.amount desc, d.name), '[]'::jsonb) into desk
    from (select z.key, max(z.name) as name, sum(z.due) amount, count(*) n, max(today - z.day) oldest from clinic_finance.owe_desk_rows() z group by z.key) d;
  select coalesce(jsonb_agg(b.name order by b.name), '[]'::jsonb) into away from public.inventory_branches b
   where clinic_finance.in_branches(b.id, vis) and not clinic_finance.in_branches(b.id, mine)
     and (exists (select 1 from clinic_finance.owe_claim_rows(array[b.id]) x where x.due > 0 and not x.dead) or exists (select 1 from clinic_finance.owe_desk_rows(array[b.id])));
  return jsonb_build_object('today', today, 'elsewhere', away, 'suppliers_seen', sees, 'suppliers', s, 'owed', (select coalesce(sum((x->>'balance')::numeric), 0) from jsonb_array_elements(s) x where (x->>'balance')::numeric > 0),
    'owed_to_us', (select coalesce(-sum((x->>'balance')::numeric), 0) from jsonb_array_elements(s) x where (x->>'balance')::numeric < 0), 'platforms', plat,
    'entities', ent, 'claims', tot, 'gone', gone, 'desk', desk, 'own_only', not coalesce(clinic_finance.allowed('review'), false));
end $$;
revoke all on function clinic_finance.owe_overview() from public, anon, authenticated;

create function clinic_finance.owe_entity(p_key text) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare today date := (now() at time zone 'Africa/Cairo')::date; res jsonb; nm text; eid uuid; ids uuid[];
begin
  select array_agg(x.id) into ids from clinic_finance.owe_claim_rows() x where x.key = p_key and not x.dead;
  select max(z.name) into nm from (select x.name from clinic_finance.owe_claim_rows() x where x.key = p_key union all select d.name from clinic_finance.owe_desk_rows() d where d.key = p_key) z;
  eid := (select e.id from public.contracting_entities e where e.id::text = p_key);
  nm := coalesce(nm, (select e.name from public.contracting_entities e where e.id = eid)); if nm is null then raise exception 'الجهة غير موجودة'; end if;
  with r as materialized (select x.* from clinic_finance.owe_claim_rows() x where x.key = p_key and not x.dead)
  select jsonb_build_object('total', coalesce((select sum(r.due) from r where r.due > 0), 0),
    'late', coalesce((select sum(r.due) from r where r.due > 0 and r.batch_status = 'submitted' and r.due_date < today), 0),
    'batches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.batch_id, 'reference', b.batch_ref, 'status', b.batch_status, 'from', b.period_from, 'to', b.period_to, 'submitted', b.submitted, 'due_date', b.due_date,
          'age', today - coalesce(b.submitted, b.first_day), 'late', case when b.batch_status = 'submitted' and b.left_ > 0 then greatest(today - b.due_date, 0) else 0 end, 'claimed', b.claimed, 'left', b.left_,
          'collected', b.collected, 'cut', b.cut, 'count', b.n) order by b.left_ = 0, coalesce(b.submitted, b.first_day), b.batch_ref), '[]'::jsonb)
        from (select r.batch_id, max(r.batch_ref) batch_ref, max(r.batch_status) batch_status, max(r.period_from) period_from, max(r.period_to) period_to, max(r.submitted) submitted, max(r.due_date) due_date, min(r.day) first_day,
                     sum(r.claimed) claimed, sum(greatest(r.due, 0)) left_, sum(r.collected) collected, sum(r.cut) cut, count(*) n from r where r.batch_id is not null group by r.batch_id) b),
    'loose', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(r.due), 0), 'from', min(r.day), 'rows', coalesce((select jsonb_agg(q.j) from (select jsonb_build_object('id', l.id, 'reference', l.reference, 'day', l.day,
          'age', today - l.day, 'amount', l.amount, 'left', l.due, 'collected', l.collected, 'cut', l.cut, 'due_date', l.due_date) j from r l where l.batch_id is null and l.due > 0 order by l.day, l.reference limit 200) q), '[]'::jsonb))
        from r where r.batch_id is null and r.due > 0),
    -- what a follow-up can be written on: the oldest open invoice of each claim, and each invoice without a claim
    'targets', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'label', coalesce(t.batch_ref, t.reference), 'left', t.left_, 'due_date', coalesce(t.due_date, today), 'batch', coalesce(f.batch, t.batch_ref, to_char(t.day, 'YYYY-MM')), 'note', coalesce(f.note, ''), 'next_date', f.next_date) order by t.day, t.reference), '[]'::jsonb)
        from (select distinct on (coalesce(r.batch_id, r.id)) r.id, r.reference, r.batch_ref, r.day, r.due_date, sum(r.due) over (partition by coalesce(r.batch_id, r.id)) left_ from r where r.due > 0 order by coalesce(r.batch_id, r.id), r.day, r.reference) t
        left join lateral (select u.batch, u.note, u.next_date from clinic_finance.claim_followups u where u.claim_id = t.id order by u.created_at desc, u.id desc limit 1) f on true)) into res;
  return res || jsonb_build_object('today', today, 'key', p_key, 'name', nm, 'entity_id', eid, 'linked', eid is not null, 'can_create', clinic_finance.supplier_page_writer(), 'own_only', not coalesce(clinic_finance.allowed('review'), false),
    'money', (select coalesce(jsonb_agg(jsonb_build_object('at', q.at, 'method', q.method, 'reference', q.reference, 'amount', q.amount, 'for', q.refs) order by q.at desc), '[]'::jsonb) from (
        select max(z.at) at, z.method, z.reference, sum(z.amount) amount, string_agg(distinct coalesce(b.reference, k.reference), '، ') refs from (
          select r.claim_id, r.created_at at, r.method, r.reference, r.amount from clinic_finance.insurance_claim_receipts r where r.claim_id = any(ids)
          union all select a.claim_id, coalesce(a.reviewed_at, a.created_at), 'bank', a.reference, a.amount from clinic_finance.insurance_actions a where a.claim_id = any(ids) and a.kind = 'payment' and a.status = 'approved') z
          join clinic_finance.insurance_claims k on k.id = z.claim_id left join clinic_finance.entity_claim_batch_lines l on l.claim_id = z.claim_id and not l.released left join clinic_finance.entity_claim_batches b on b.id = l.batch_id
         group by z.method, z.reference, (z.at at time zone 'Africa/Cairo')::date order by 1 desc limit 60) q),
    'cuts', (select coalesce(jsonb_agg(jsonb_build_object('at', q.at, 'amount', q.amount, 'reason', q.reason, 'waiting', q.waiting) order by q.at desc), '[]'::jsonb) from (
        select max(coalesce(a.reviewed_at, a.created_at)) at, sum(a.amount) amount, a.reason, a.status = 'pending' waiting from clinic_finance.insurance_actions a
         where a.claim_id = any(ids) and a.kind = 'contractual' and a.status in ('approved', 'pending') group by a.reason, a.status, (coalesce(a.reviewed_at, a.created_at) at time zone 'Africa/Cairo')::date order by 1 desc limit 60) q),
    'followup', (select jsonb_build_object('at', u.created_at, 'note', u.note, 'next_date', u.next_date) from clinic_finance.claim_followups u where u.claim_id = any(ids) order by u.created_at desc, u.id desc limit 1),
    'desk', (select jsonb_build_object('count', count(*), 'amount', coalesce(sum(d.due), 0), 'oldest', max(today - d.day)) from clinic_finance.owe_desk_rows() d where d.key = p_key));
end $$;
revoke all on function clinic_finance.owe_entity(text) from public, anon, authenticated;

create function public.clinic_finance_owe(p_action text, p jsonb default '{}') returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  perform clinic_finance.require_access('view');
  if p_action = 'overview' then return clinic_finance.owe_overview(); end if;
  if p_action = 'entity' then return clinic_finance.owe_entity(coalesce(p->>'key', '')); end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_owe(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_owe(text, jsonb) to authenticated;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
notify pgrst, 'reload schema';
commit;
