-- LIVE dry-run of 20270103304000_owe_overview (ends in ROLLBACK, nothing is kept). Needs 20261224400000 applied. Run the WHOLE file as postgres, before the apply.
-- Real figures are only read and compared; one throwaway reviewer, one throwaway receptionist. Prints t/f rows; no names and no real figures. Expected: every row t.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '180s';
create temp table owe_res(chk text, ok boolean, detail text) on commit drop;
create temp table owe_ctx(k text primary key, v uuid) on commit drop;
create temp table owe_keep(k text primary key, v text) on commit drop;
create function pg_temp.as_(p_who text, p_sql text, a1 jsonb default null) returns jsonb language plpgsql as $f$
declare u text := (select a.user_id::text from public.admins a join owe_ctx c on c.v = a.id where c.k = p_who); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true);
  begin execute p_sql into v using a1; exception when others then v := jsonb_build_object('error', sqlerrm); end;
  perform set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
create function pg_temp.defs_() returns text language sql as $f$
  select md5(string_agg(p.oid::regprocedure::text || md5(p.prosrc) || coalesce((select string_agg(x::text, ' ' order by x::text) from unnest(p.proacl) x), ''), '' order by p.oid::regprocedure::text))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'clinic_finance') and p.prokind = 'f' $f$;
create function pg_temp.money_() returns text language sql as $f$
  select md5(concat_ws('|', (select count(*) || ':' || coalesce(sum(amount), 0) from clinic_finance.supplier_events), (select count(*) || ':' || coalesce(sum(amount), 0) from clinic_finance.supplier_actions), (select count(*) || ':' || coalesce(sum(amount), 0) from clinic_finance.insurance_claims),
    (select count(*) || ':' || coalesce(sum(amount), 0) from clinic_finance.insurance_actions), (select count(*) || ':' || coalesce(sum(amount), 0) from clinic_finance.insurance_claim_receipts), (select count(*) from clinic_finance.entity_claim_batches), (select count(*) from clinic_finance.claim_followups),
    (select count(*) || ':' || coalesce(sum(paid), 0) from clinic_reception.claims), (select count(*) from clinic_finance.entries), (select coalesce(sum(debit), 0) || ':' || coalesce(sum(credit), 0) from clinic_finance.lines), (select count(*) from clinic_finance.audit))) $f$;
do $$ declare r text[]; u uuid; a uuid; tag text := left(gen_random_uuid()::text, 8);
begin
  foreach r slice 1 in array array[['fin', 'super_admin'], ['desk', 'reception']] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'owe-dryrun-' || r[1] || tag || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'owe-dryrun-' || r[1] || tag || '@invalid.test', 'تجربة مستحقات ' || translate(left(u::text, 8), '0123456789abcdef', 'ابتثجحخدذرزسشصضط'), r[2], true) returning id into a;
    insert into owe_ctx values (r[1], a);
  end loop;
  -- the screen shows one branch: the claims screen is read for the same one
  insert into public.admin_active_branch(admin_id, branch_id) select v, public.default_branch_id() from owe_ctx where k = 'fin' on conflict (admin_id) do update set branch_id = excluded.branch_id;
end $$;
insert into owe_keep values ('defs', pg_temp.defs_());
-- migration body, verbatim: supabase/migrations/20270103304000_owe_overview.sql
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
insert into owe_keep values ('money', pg_temp.money_());
do $$ declare o jsonb; w jsonb; e record; p jsonb; t0 timestamptz := clock_timestamp(); ms numeric; bal numeric; scr numeric := 0; own numeric; raw_ numeric; gone numeric; d date; d0 date; bad int := 0; bad_age int := 0; bad_page int := 0; n int := 0; desk numeric;
begin
  o := pg_temp.as_('fin', 'select public.clinic_finance_owe(''overview'')'); ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  insert into owe_res values ('01 the overview opens', o ? 'claims', coalesce(o->>'error', ms || ' ms'));
  select coalesce(sum(clinic_finance.supplier_balance(x.id)), 0) into bal from public.inventory_suppliers x;
  insert into owe_res values ('02 suppliers: owed − owed to us = the sum of supplier_balance', (o->>'owed')::numeric - (o->>'owed_to_us')::numeric = bal, '');
  insert into owe_res select '03 suppliers: ages − unlinked + other = the total', coalesce(sum((x->>'a30')::numeric + (x->>'a45')::numeric + (x->>'a99')::numeric - (x->>'free')::numeric + (x->>'other')::numeric), 0) = (o->>'owed')::numeric, ''
    from jsonb_array_elements(o->'suppliers') x where (x->>'balance')::numeric >= 0;
  -- the claims screen, a year at a time from its first invoice: its total is the overview's, for the claims it can list (an old claim with no service statement is not on it)
  select least(min(x.service_date), current_date), greatest(max(x.service_date), current_date) into d0, d from clinic_finance.entity_service_invoices x; d0 := coalesce(d0, current_date); d := coalesce(d, current_date);
  if exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'insurance_claims' and column_name = 'desk_claim_id') then
    execute 'select least($1, min((i.created_at at time zone ''Africa/Cairo'')::date)) from clinic_finance.insurance_claims k join clinic_reception.claims c on c.id = k.desk_claim_id join clinic_reception.invoices i on i.id = c.invoice_id' into d0 using d0; end if;
  while d0 <= d loop
    w := pg_temp.as_('fin', 'select public.entity_claims_workspace(null, ($1->>0)::date, ($1->>1)::date, '''')', jsonb_build_array(d0, least(d0 + 365, d))); scr := scr + coalesce((w->'totals'->>'remaining')::numeric, 0); d0 := d0 + 366;
  end loop;
  select coalesce(sum(c.due), 0) into own from (select greatest(clinic_finance.claim_due(k.id), 0) due from clinic_finance.insurance_claims k left join clinic_finance.invoices i on i.id = k.invoice_id
    where coalesce(i.branch_id, public.default_branch_id()) = public.default_branch_id() and k.status <> 'cancelled' and not coalesce(i.voided, false) and to_jsonb(k)->>'desk_claim_id' is null and not exists (select 1 from clinic_finance.entity_service_invoices x where x.invoice_id = k.invoice_id)) c;
  insert into owe_res values ('04 claims: the total = the claims screen + the old claims it cannot list', (o->>'claims')::numeric = scr + own, '');
  -- the insurance section sums every claim, cancelled ones too: that part is told apart
  select coalesce(sum(greatest(clinic_finance.claim_due(k.id), 0)), 0) into raw_ from clinic_finance.insurance_claims k left join clinic_finance.invoices i on i.id = k.invoice_id left join clinic_reception.claims c on c.id = nullif(to_jsonb(k)->>'desk_claim_id', '')::uuid left join clinic_reception.workspaces z on z.id = c.workspace_id
   where coalesce(i.branch_id, z.branch_id, public.default_branch_id()) = public.default_branch_id();
  insert into owe_res values ('05 claims: the total + what is on cancelled or voided ones = every open claim of the insurance section', (o->>'claims')::numeric + (o->>'gone')::numeric = raw_, '');
  for e in select x->>'key' k, (x->>'total')::numeric t, x j from jsonb_array_elements(o->'entities') x loop
    n := n + 1; if (e.j->>'a30')::numeric + (e.j->>'a45')::numeric + (e.j->>'a99')::numeric + (e.j->>'wait')::numeric <> e.t or (e.j->>'w30')::numeric + (e.j->>'w45')::numeric + (e.j->>'w99')::numeric <> (e.j->>'wait')::numeric then bad_age := bad_age + 1; end if;
    p := pg_temp.as_('fin', 'select public.clinic_finance_owe(''entity'', $1)', jsonb_build_object('key', e.k));
    if (p->>'total')::numeric is distinct from e.t or (select coalesce(sum((b->>'left')::numeric), 0) from jsonb_array_elements(p->'batches') b) + (p->'loose'->>'amount')::numeric is distinct from e.t then bad_page := bad_page + 1; end if;
  end loop;
  insert into owe_res values ('06 every entity: submitted by age + not submitted = its total', bad_age = 0, bad_age || ' of ' || n || ' differ'), ('07 every entity page: claims + invoices without one = its total', bad_page = 0, bad_page || ' of ' || n || ' differ');
  select coalesce(sum(c.amount - c.paid - c.contractual), 0) into desk from clinic_reception.claims c join clinic_reception.workspaces z on z.id = c.workspace_id where z.mode = 'live' and coalesce(z.branch_id, public.default_branch_id()) = public.default_branch_id() and not coalesce((c.snapshot->>'voided')::boolean, false)
     and not exists (select 1 from clinic_finance.insurance_claims k where to_jsonb(k)->>'desk_claim_id' = c.id::text);
  insert into owe_res select '08 desk claims outside the total = the open live claims of the reception that are not on the claims screen', coalesce(sum((x->>'amount')::numeric), 0) = desk, count(*) || ' entities' from jsonb_array_elements(o->'desk') x;
  insert into owe_res select '09 platforms outside the total = platform_balances', (select coalesce(sum((x->>'balance')::numeric), 0) from jsonb_array_elements(o->'platforms') x) = coalesce(sum(b.balance), 0), '' from clinic_finance.platform_balances() b;
  insert into owe_res values ('10 reading wrote nothing', pg_temp.money_() = (select v from owe_keep where k = 'money'), '');
  insert into owe_res values ('11 refused without the finance view', pg_temp.as_('desk', 'select public.clinic_finance_owe(''overview'')')->>'error' like '%صلاحية%' and pg_temp.as_('desk', 'select public.clinic_finance_owe(''entity'', $1)', '{"key": "x"}')->>'error' like '%صلاحية%', '');
end $$;
-- >>> rollback >>>
set local lock_timeout = '3s';
do $$ begin if to_regprocedure('public.clinic_finance_owe(text,jsonb)') is null then raise exception 'هذا الملف غير مطبّق'; end if; end $$;
drop function public.clinic_finance_owe(text, jsonb);
drop function clinic_finance.owe_entity(text);
drop function clinic_finance.owe_overview();
drop function clinic_finance.owe_desk_rows(uuid[]);
drop function clinic_finance.owe_claim_rows(uuid[]);
drop function clinic_finance.owe_branches();
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into owe_res values ('12 the rollback leaves every function as it was', pg_temp.defs_() = (select v from owe_keep where k = 'defs'), '');
select chk, ok, detail from owe_res order by chk;
rollback;
