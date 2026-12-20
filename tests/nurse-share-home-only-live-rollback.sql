-- Live dry-run of 20261220060000_nurse_share_home_only (nurse share only on home visits + reversal of the in-centre lines) — ONE transaction
-- ending in ROLLBACK: nothing kept. Throwaway actors (rolled back): a super_admin (maker), a general_manager (checker), a page_manager (refused).
-- Runs on the REAL nurse-share lines: the checks are self-consistent (whatever the plan finds is what gets reversed), and the details print
-- the plan per nurse key (codes only, no names) so it can be compared with the finding (24 lines / 271.20 in-centre, 7 / 92.00 home).
-- 00 body applied · 01 plan: in-centre lines held, home lines kept · 02 the rule: every planned in-centre order now gives no share (pick =
-- skip), a home order still does · 03 payout guard sees what is held on each in-centre invoice, nothing on home ones · 04 page manager refused
-- · 05 request (maker) queues exactly the plan · 05b the orange button shows it to the checker (= plan), as «mine» to the maker, not to the
-- page manager · 06 the maker cannot approve · 07 the checker approves → reversed = plan, per nurse · 07b the orange-button row is gone ·
-- 08 after: nothing in-centre held, home lines untouched, reversal entries 2120 → 5111 = plan, guard clear, check row 0 · 09 re-run does
-- nothing · 10 the rollback block (verbatim) restores home_unit_nurse_pick and the orange-button inbox exactly.
begin;
set local statement_timeout = '120s';
create temp table ns_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ns_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare u uuid; k text;
begin
  foreach k in array array['mu', 'su', 'pu'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'ns-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'ns-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'mu' then 'super_admin' when 'su' then 'general_manager' else 'page_manager' end, true);
    insert into ns_ctx values (k, u);
  end loop;
  insert into ns_ctx values ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
  insert into ns_ctx values ('pick_md5', md5(pg_get_functiondef('clinic_reception.home_unit_nurse_pick(uuid)'::regprocedure)));
end $pre$;
do $$
declare n int;
begin
  if to_regprocedure('clinic_reception.home_unit_nurse_pick(uuid)') is null or to_regclass('clinic_reception.home_unit_nurse') is null
     or to_regprocedure('clinic_reception.post(uuid,text,uuid,text,text,text,numeric,jsonb)') is null or to_regclass('clinic_finance.desk_payout_rx') is null
     or to_regprocedure('clinic_finance.require_access(text)') is null or to_regprocedure('clinic_finance.doctor_balance(text)') is null then
    raise exception 'المكونات المطلوبة مش موجودة'; end if;
  if to_regclass('clinic_reception.nurse_share_fix') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_review_inbox()') is null or to_regprocedure('clinic_finance.allowed(text)') is null then
    raise exception 'طبّق «للمراجعة النهاردة» الأول'; end if;
end $$;
-- >>> body >>>
create table clinic_reception.nurse_share_saved_defs(sig text primary key, def text not null);
alter table clinic_reception.nurse_share_saved_defs enable row level security;
revoke all on clinic_reception.nurse_share_saved_defs from public, anon, authenticated;

-- a visit is a home visit when it carries a home-visit order (the service is «خدمة منزلية», or it is the home-nursing visit fee)
create function clinic_reception.visit_is_home(p_visit uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select p_visit is not null and exists (
    select 1 from clinic_reception.orders o left join clinic_reception.services s on s.id = o.service_id
     where o.visit_id = p_visit and o.status <> 'cancelled'
       and (coalesce(s.is_home, false) or btrim(coalesce(o.snapshot->>'name', s.name, '')) like 'خدمة تمريض منزلي%رسوم الزيارة%'))
$$;

-- every nurse share (fee / one-time November posting) per order and nurse provider, what she still holds on it, and whether the visit is a home visit
create function clinic_reception.nurse_share_lines() returns table(order_id uuid, workspace_id uuid, provider_id uuid, nurse_key text, invoice_id uuid,
  visit_id uuid, kind text, held numeric, home boolean, live boolean)
language sql stable security definer set search_path = pg_catalog, public as $$
  with l as (
    select j.workspace_id as ws, nullif(j.dimensions->>'order_id', '')::uuid as ord, nullif(j.dimensions->>'provider_id', '')::uuid as prov,
           bool_or(j.source = 'home_nurse_retro') as retro, bool_or(j.source in ('home_unit_nurse_fee', 'home_nurse_retro')) as has_share,
           sum(jl.credit - jl.debit) as held
      from clinic_reception.journal j join clinic_reception.journal_lines jl on jl.entry_id = j.id and jl.account = '2120'
     where j.source in ('home_unit_nurse_fee', 'home_unit_nurse_adjust', 'home_nurse_retro') and nullif(j.dimensions->>'order_id', '') is not null
     group by 1, 2, 3)
  select l.ord, l.ws, l.prov, p.doctor_key, (select i.id from clinic_reception.invoices i where i.order_id = l.ord order by i.created_at limit 1), o.visit_id,
         case when l.retro then 'home_nurse_retro' else 'home_unit_nurse_fee' end, l.held, clinic_reception.visit_is_home(o.visit_id),
         exists (select 1 from clinic_reception.workspaces w where w.id = l.ws and w.mode = 'live')
    from l join clinic_reception.orders o on o.id = l.ord left join clinic_reception.providers p on p.id = l.prov
   where l.has_share
$$;

-- what a nurse still holds on in-centre nursing of one reception invoice (the payout guard)
create function clinic_reception.nurse_share_incentre_held(p_invoice uuid, p_key text) returns numeric language sql stable security definer
set search_path = pg_catalog, public as $$
  select coalesce(sum(jl.credit - jl.debit), 0)
    from clinic_reception.invoices i join clinic_reception.orders o on o.id = i.order_id
    join clinic_reception.journal j on j.workspace_id = o.workspace_id and j.source in ('home_unit_nurse_fee', 'home_unit_nurse_adjust', 'home_nurse_retro')
                                   and j.dimensions->>'order_id' = o.id::text
    join clinic_reception.journal_lines jl on jl.entry_id = j.id and jl.account = '2120'
    join clinic_reception.providers p on p.id = nullif(j.dimensions->>'provider_id', '')::uuid and p.doctor_key = p_key
   where i.id = p_invoice and not clinic_reception.visit_is_home(o.visit_id)
$$;
revoke all on function clinic_reception.visit_is_home(uuid) from public, anon, authenticated;
revoke all on function clinic_reception.nurse_share_lines() from public, anon, authenticated;
revoke all on function clinic_reception.nurse_share_incentre_held(uuid, text) from public, anon, authenticated;

-- (1) the rule, at the source: no home-visit order on the visit → no nurse share
do $$
declare d text; a text := $a$  if ap.performer_mode is distinct from 'nurse_alone' then why := 'skip'; return; end if;$a$;
begin
  d := pg_get_functiondef('clinic_reception.home_unit_nurse_pick(uuid)'::regprocedure);
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'نقطة الربط في home_unit_nurse_pick مش موجودة مرة واحدة — راجع قبل التطبيق'; end if;
  insert into clinic_reception.nurse_share_saved_defs values ('clinic_reception.home_unit_nurse_pick(uuid)', d);
  execute replace(d, a, a || E'\n  -- owner: «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط» — only a visit with a home-visit order\n'
    || $b$  if not clinic_reception.visit_is_home(o.visit_id) then why := 'skip'; return; end if;$b$);
end $$;

-- (2) the reversal, maker-checker
create table clinic_reception.nurse_share_fix(
  order_id uuid not null, provider_id uuid not null, workspace_id uuid not null, nurse_key text not null, invoice_id uuid, kind text not null,
  amount numeric(14,2) not null check (amount > 0), status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  requested_by uuid not null, requested_at timestamptz not null default now(), reviewed_by uuid, reviewed_at timestamptz, review_note text, posted numeric(14,2),
  primary key (order_id, provider_id));
alter table clinic_reception.nurse_share_fix enable row level security;
revoke all on clinic_reception.nurse_share_fix from public, anon, authenticated;

-- (4) the nightly check
create table clinic_finance.nurse_share_checks(day date primary key, lines int not null, amount numeric(14,2) not null, checked_at timestamptz not null default now());
alter table clinic_finance.nurse_share_checks enable row level security;
revoke all on clinic_finance.nurse_share_checks from public, anon, authenticated;
create function clinic_finance.nurse_share_check_run() returns void language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  insert into clinic_finance.nurse_share_checks(day, lines, amount)
  select (now() at time zone 'Africa/Cairo')::date, count(*), coalesce(sum(x.held), 0) from clinic_reception.nurse_share_lines() x where x.live and not x.home and x.held > 0
  on conflict (day) do update set lines = excluded.lines, amount = excluded.amount, checked_at = now();
end $$;
revoke all on function clinic_finance.nurse_share_check_run() from public, anon, authenticated;

create function public.clinic_finance_nurse_share_fix(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare me uuid; r record; n int := 0; tot numeric := 0; held numeric; bad text;
  reason text := 'عكس نسبة تمريض داخل المركز — قرار المالك: «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط»';
begin
  if p_action = 'plan' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object(
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('order_id', x.order_id, 'nurse_key', x.nurse_key, 'kind', x.kind, 'amount', x.held,
                  'status', f.status) order by x.nurse_key, x.order_id), '[]')
                  from clinic_reception.nurse_share_lines() x left join clinic_reception.nurse_share_fix f on f.order_id = x.order_id and f.provider_id = x.provider_id
                 where x.live and not x.home and x.held > 0),
      'per_nurse', (select coalesce(jsonb_agg(jsonb_build_object('nurse_key', k, 'lines', c, 'amount', s) order by k), '[]')
                      from (select x.nurse_key k, count(*) c, sum(x.held) s from clinic_reception.nurse_share_lines() x where x.live and not x.home and x.held > 0 group by 1) t),
      'home_kept', (select jsonb_build_object('lines', count(*), 'amount', coalesce(sum(x.held), 0)) from clinic_reception.nurse_share_lines() x where x.live and x.home and x.held > 0));

  elsif p_action = 'request' then
    me := clinic_finance.require_access('create');
    perform pg_advisory_xact_lock(hashtext('nurse_share_fix'));
    for r in select x.* from clinic_reception.nurse_share_lines() x where x.live and not x.home and x.held > 0 loop
      insert into clinic_reception.nurse_share_fix(order_id, provider_id, workspace_id, nurse_key, invoice_id, kind, amount, requested_by)
      values (r.order_id, r.provider_id, r.workspace_id, coalesce(r.nurse_key, ''), r.invoice_id, r.kind, r.held, me)
      on conflict (order_id, provider_id) do update set amount = excluded.amount, status = 'pending', requested_by = me, requested_at = now(),
        reviewed_by = null, reviewed_at = null, posted = null
        where clinic_reception.nurse_share_fix.status = 'rejected';
      if found then n := n + 1; tot := tot + r.held; end if;
    end loop;
    return jsonb_build_object('queued', n, 'amount', tot,
      'pending', (select count(*) from clinic_reception.nurse_share_fix where status = 'pending'));

  elsif p_action in ('approve', 'reject') then
    me := clinic_finance.require_access('review');
    perform pg_advisory_xact_lock(hashtext('nurse_share_fix'));
    if exists (select 1 from clinic_reception.nurse_share_fix where status = 'pending' and requested_by = me) then
      raise exception 'لازم حد غير اللي طلب العكس هو اللي يعتمده'; end if;
    if p_action = 'reject' then
      update clinic_reception.nurse_share_fix set status = 'rejected', reviewed_by = me, reviewed_at = now(), review_note = nullif(btrim(coalesce(p->>'note', '')), '')
       where status = 'pending';
      get diagnostics n = row_count; return jsonb_build_object('rejected', n);
    end if;
    -- refuse when any line was paid out meanwhile
    select string_agg(distinct f.nurse_key, '، ') into bad from clinic_reception.nurse_share_fix f
     where f.status = 'pending' and exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id
                                             where x.doctor_key = f.nurse_key and x.rx_invoice_id = f.invoice_id and q.status in ('pending', 'approved'));
    if bad is not null then raise exception 'فيه نسب داخل المركز دخلت في طلب صرف (%) — راجع الصرف قبل العكس', bad; end if;
    -- …or the nurse's balance is below what would be reversed (paid through the accounting screen); held is recomputed per line below
    select string_agg(t.k || ' ' || t.s::text, '، ') into bad
      from (select f.nurse_key k, sum(f.amount) s from clinic_reception.nurse_share_fix f where f.status = 'pending' group by 1) t
     where clinic_finance.doctor_balance(t.k) < t.s;
    if bad is not null then raise exception 'رصيد الممرض/ة أقل من المبلغ اللي هيتعكس — غالبًا اتصرف (%)', bad; end if;
    for r in select f.* from clinic_reception.nurse_share_fix f where f.status = 'pending' order by f.nurse_key, f.order_id for update loop
      select coalesce(sum(jl.credit - jl.debit), 0) into held
        from clinic_reception.journal j join clinic_reception.journal_lines jl on jl.entry_id = j.id and jl.account = '2120'
       where j.workspace_id = r.workspace_id and j.source in ('home_unit_nurse_fee', 'home_unit_nurse_adjust', 'home_nurse_retro')
         and j.dimensions->>'order_id' = r.order_id::text and j.dimensions->>'provider_id' = r.provider_id::text;
      if held > 0 then
        perform clinic_reception.post(r.workspace_id, 'home_unit_nurse_adjust', gen_random_uuid(), reason, '2120', '5111', held,
          coalesce((select j.dimensions from clinic_reception.journal j where j.workspace_id = r.workspace_id and j.source = 'service' and j.source_id = r.order_id), '{}'::jsonb)
          || jsonb_build_object('order_id', r.order_id, 'invoice_id', r.invoice_id, 'provider_id', r.provider_id, 'home_unit_nurse', true, 'in_centre_reversal', true));
        n := n + 1; tot := tot + held;
      end if;
      update clinic_reception.home_unit_nurse set rate = 0, updated_at = now() where order_id = r.order_id;
      update clinic_reception.nurse_share_fix set status = 'approved', reviewed_by = me, reviewed_at = now(), posted = greatest(held, 0),
             review_note = nullif(btrim(coalesce(p->>'note', '')), '')
       where order_id = r.order_id and provider_id = r.provider_id;
      insert into clinic_reception.audit(workspace_id, actor_id, action, entity_id, detail)
      values (r.workspace_id, me, 'nurse_share_incentre_reversal', r.order_id, jsonb_build_object('nurse_key', r.nurse_key, 'kind', r.kind, 'reversed', greatest(held, 0),
        'requested_by', r.requested_by, 'reason', reason));
    end loop;
    perform clinic_finance.nurse_share_check_run();
    return jsonb_build_object('reversed', n, 'amount', tot);

  elsif p_action = 'check' then
    me := clinic_finance.require_access('view');
    return jsonb_build_object('checks', (select coalesce(jsonb_agg(to_jsonb(c) order by c.day desc), '[]') from (select * from clinic_finance.nurse_share_checks order by day desc limit 30) c));
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_nurse_share_fix(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_nurse_share_fix(text, jsonb) to authenticated;

-- (3) payout guard
create function clinic_finance.desk_payout_rx_nurse_guard() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if clinic_reception.nurse_share_incentre_held(new.rx_invoice_id, new.doctor_key) > 0 then
    raise exception 'الفاتورة فيها نسبة تمريض على خدمة داخل المركز — مالهاش صرف (قرار المالك: النسب على الخدمات المنزلية فقط)'; end if;
  return new;
end $$;
revoke all on function clinic_finance.desk_payout_rx_nurse_guard() from public, anon, authenticated;
create trigger desk_payout_rx_nurse_guard before insert on clinic_finance.desk_payout_rx for each row execute function clinic_finance.desk_payout_rx_nurse_guard();

-- (5) the orange button «للمراجعة النهاردة»: the queued reversal is ONE row (per-nurse count / amount, the owner's rule as the reason),
--     decided by clinic_finance_nurse_share_fix('approve' | 'reject'); only clinic_finance.allowed('review'); the requester sees it as «mine»
--     (no buttons, not counted); approve_blocked = the RPC would refuse (paid out meanwhile) → only «رفض». Wrapper by rename.
create function clinic_finance.nurse_share_block() returns text
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare bad text;
begin
  begin
    select string_agg(distinct f.nurse_key, '، ') into bad from clinic_reception.nurse_share_fix f
     where f.status = 'pending' and exists (select 1 from clinic_finance.desk_payout_rx x join clinic_finance.doctor_payouts q on q.id = x.payout_id
                                             where x.doctor_key = f.nurse_key and x.rx_invoice_id = f.invoice_id and q.status in ('pending', 'approved'));
    if bad is not null then return 'فيه نسب داخل المركز دخلت في طلب صرف (' || bad || ') — راجع الصرف قبل العكس'; end if;
    select string_agg(t.k, '، ') into bad
      from (select f.nurse_key k, sum(f.amount) s from clinic_reception.nurse_share_fix f where f.status = 'pending' group by 1) t
     where clinic_finance.doctor_balance(t.k) < t.s;
    if bad is not null then return 'رصيد الممرض/ة أقل من المبلغ اللي هيتعكس — غالبًا اتصرف (' || bad || ')'; end if;
  exception when others then return null; end;
  return null;
end $$;
revoke all on function clinic_finance.nurse_share_block() from public, anon, authenticated;

alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_nurse_share;
revoke all on function clinic_finance.review_inbox_before_nurse_share() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- nurse_share_home_only wrapper
declare r jsonb := clinic_finance.review_inbox_before_nurse_share(); me uuid := public.my_admin_id(); rev boolean := false; sup boolean := false; x jsonb; mine boolean;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null or coalesce((r->>'narrow')::boolean, false) then return r; end if;
  begin execute 'select public.is_supervisor()' into sup; exception when others then sup := false; end;
  if coalesce(sup, false) then return r; end if;
  begin execute 'select clinic_finance.allowed(''review'')' into rev; exception when others then rev := false; end;
  if not coalesce(rev, false) then return r; end if;
  begin
    if not exists (select 1 from clinic_reception.nurse_share_fix where status = 'pending') then return r; end if;
    mine := exists (select 1 from clinic_reception.nurse_share_fix where status = 'pending' and requested_by = me);
    select jsonb_build_object('source', 'nurse_share_fix', 'kind', 'in_centre_reversal', 'id', '6e5f0000-0000-4000-8000-00000000f1c5'::uuid,
             'amount', sum(f.amount), 'lines', count(*),
             'nurses', (select coalesce(jsonb_agg(jsonb_build_object('nurse', t.nm, 'nurse_key', t.k, 'lines', t.c, 'amount', t.s) order by t.k), '[]'::jsonb)
                          from (select g.nurse_key k, max(pv.name) nm, count(*) c, sum(g.amount) s
                                  from clinic_reception.nurse_share_fix g left join clinic_reception.providers pv on pv.id = g.provider_id
                                 where g.status = 'pending' group by 1) t),
             'by', (select string_agg(distinct ad.name, '، ') from clinic_reception.nurse_share_fix g join public.admins ad on ad.id = g.requested_by where g.status = 'pending'),
             'at', max(f.requested_at),
             'reason', 'قرار المالك: «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط»',
             'mine', mine, 'approve_blocked', case when mine then null else clinic_finance.nurse_share_block() end,
             'note_required', true, 'rpc', 'clinic_finance_nurse_share_fix', 'action', 'approve')
      into x
      from clinic_reception.nurse_share_fix f where f.status = 'pending';
  exception when others then return r; end;
  r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || jsonb_build_array(x));
  if not mine then
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + 1));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + 1));
  end if;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;

do $$ begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('nurse-share-incentre-check', '20 23 * * *', 'select clinic_finance.nurse_share_check_run()');
  end if;
end $$;
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
create temp table ns_plan as select * from clinic_reception.nurse_share_lines() where live and not home and held > 0;
create temp table ns_home as select * from clinic_reception.nurse_share_lines() where live and home and held > 0;
create function pg_temp.ns_as(k text, q text) returns jsonb language plpgsql as $f$
declare u text := (select vv from ns_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
do $t$
declare v jsonb; v2 jsonb; pn int := (select count(*) from ns_plan); ps numeric := (select coalesce(sum(held), 0) from ns_plan);
  per text := (select string_agg(nurse_key || ' ' || c || '/' || s, ' · ' order by nurse_key) from (select nurse_key, count(*) c, sum(held) s from ns_plan group by 1) t);
  hn int := (select count(*) from ns_home); hs numeric := (select coalesce(sum(held), 0) from ns_home); x numeric; y numeric;
begin
  insert into ns_res(chk, ok, detail) values ('00 body applied (pick checks the home-visit order)',
    pg_get_functiondef('clinic_reception.home_unit_nurse_pick(uuid)'::regprocedure) like '%clinic_reception.visit_is_home(o.visit_id)%', '');
  insert into ns_res(chk, ok, detail) values ('01 plan: in-centre lines held / home lines kept', pn > 0,
    'in-centre ' || pn || ' lines ' || ps || ' [' || coalesce(per, '') || '] · home ' || hn || ' lines ' || hs
    || ' · retro in-centre ' || (select count(*) from ns_plan where kind = 'home_nurse_retro')
    || ' · in-centre with a home address flag ' || (select count(*) from ns_plan p join clinic_reception.visits vv on vv.id = p.visit_id
         join clinic_reception.appointment_extras ax on ax.appointment_id = vv.appointment_id and ax.home));
  insert into ns_res(chk, ok, detail) values ('02 the rule: in-centre orders give no share now, home orders still do',
    not exists (select 1 from ns_plan p where (select why from clinic_reception.home_unit_nurse_pick(p.order_id)) is distinct from 'skip')
    and (hn = 0 or exists (select 1 from ns_home h where (select why from clinic_reception.home_unit_nurse_pick(h.order_id)) is distinct from 'skip')),
    'home not skipped: ' || (select count(*) from ns_home h where (select why from clinic_reception.home_unit_nurse_pick(h.order_id)) is distinct from 'skip') || '/' || hn);
  insert into ns_res(chk, ok, detail) values ('03 payout guard: held on every in-centre invoice, nothing on home invoices',
    not exists (select 1 from ns_plan p where p.invoice_id is null or clinic_reception.nurse_share_incentre_held(p.invoice_id, p.nurse_key) <= 0)
    and not exists (select 1 from ns_home h where h.invoice_id is not null and clinic_reception.nurse_share_incentre_held(h.invoice_id, h.nurse_key) <> 0), '');
  v := pg_temp.ns_as('pu', $q$select public.clinic_finance_nurse_share_fix('plan', '{}')$q$);
  v2 := pg_temp.ns_as('pu', $q$select public.clinic_finance_nurse_share_fix('request', '{}')$q$);
  insert into ns_res(chk, ok, detail) values ('04 page manager refused (plan + request)', v ? 'error' and v2 ? 'error', '');
  v := pg_temp.ns_as('mu', $q$select public.clinic_finance_nurse_share_fix('request', '{}')$q$);
  insert into ns_res(chk, ok, detail) values ('05 request (maker) queues exactly the plan',
    (v->>'queued')::int = pn and (v->>'amount')::numeric = ps, coalesce(v->>'error', v::text));
  v := pg_temp.ns_as('su', $q$select e from jsonb_array_elements(public.clinic_review_inbox()->'requests') e where e->>'source' = 'nurse_share_fix'$q$);
  v2 := pg_temp.ns_as('mu', $q$select e from jsonb_array_elements(public.clinic_review_inbox()->'requests') e where e->>'source' = 'nurse_share_fix'$q$);
  insert into ns_res(chk, ok, detail) values ('05b orange button: the checker sees one row = plan (not mine, approvable), the maker sees it as mine, page manager nothing',
    v is not null and not (v ? 'error') and (v->>'lines')::int = pn and (v->>'amount')::numeric = ps and not (v->>'mine')::boolean and v->>'approve_blocked' is null
    and v->>'reason' like '%النسب علي الخدمات المنزلية فقط%' and jsonb_array_length(v->'nurses') = (select count(distinct nurse_key) from ns_plan)
    and (v2->>'mine')::boolean
    and pg_temp.ns_as('pu', $q$select e from jsonb_array_elements(coalesce(public.clinic_review_inbox()->'requests', '[]')) e where e->>'source' = 'nurse_share_fix'$q$) is null,
    coalesce(v->>'error', '') || ' lines ' || coalesce(v->>'lines', '-') || ' amount ' || coalesce(v->>'amount', '-') || ' nurses ' || coalesce(jsonb_array_length(v->'nurses'), 0));
  v := pg_temp.ns_as('mu', $q$select public.clinic_finance_nurse_share_fix('approve', '{}')$q$);
  insert into ns_res(chk, ok, detail) values ('06 the maker cannot approve', coalesce(v->>'error', '') like '%غير اللي طلب%', coalesce(v->>'error', v::text));
  v := pg_temp.ns_as('su', $q$select public.clinic_finance_nurse_share_fix('approve', '{}')$q$);
  insert into ns_res(chk, ok, detail) values ('07 the checker approves: reversed = plan', (v->>'reversed')::int = pn and (v->>'amount')::numeric = ps,
    coalesce(v->>'error', v::text));
  v2 := pg_temp.ns_as('su', $q$select e from jsonb_array_elements(public.clinic_review_inbox()->'requests') e where e->>'source' = 'nurse_share_fix'$q$);
  insert into ns_res(chk, ok, detail) values ('07b orange button: the row is gone after the approval', v2 is null, coalesce(v2::text, ''));
  select coalesce(sum(jl.debit), 0) into x from clinic_reception.journal j join clinic_reception.journal_lines jl on jl.entry_id = j.id and jl.account = '2120'
   where j.source = 'home_unit_nurse_adjust' and j.dimensions ? 'in_centre_reversal';
  select coalesce(sum(jl.credit), 0) into y from clinic_reception.journal j join clinic_reception.journal_lines jl on jl.entry_id = j.id and jl.account = '5111'
   where j.source = 'home_unit_nurse_adjust' and j.dimensions ? 'in_centre_reversal';
  insert into ns_res(chk, ok, detail) values ('08 after: in-centre held 0, home untouched, entries Dr 2120 / Cr 5111 = plan, guard clear, check row 0',
    not exists (select 1 from clinic_reception.nurse_share_lines() z where z.live and not z.home and z.held > 0)
    and (select coalesce(sum(held), 0) from clinic_reception.nurse_share_lines() z where z.live and z.home and z.held > 0) = hs
    and x = ps and y = ps
    and not exists (select 1 from ns_plan p where clinic_reception.nurse_share_incentre_held(p.invoice_id, p.nurse_key) <> 0)
    and not exists (select 1 from ns_plan p join clinic_reception.home_unit_nurse h on h.order_id = p.order_id where h.rate <> 0)
    and (select lines from clinic_finance.nurse_share_checks where day = (now() at time zone 'Africa/Cairo')::date) = 0,
    'Dr 2120 ' || x || ' / Cr 5111 ' || y);
  v := pg_temp.ns_as('mu', $q$select public.clinic_finance_nurse_share_fix('request', '{}')$q$);
  v2 := pg_temp.ns_as('su', $q$select public.clinic_finance_nurse_share_fix('approve', '{}')$q$);
  insert into ns_res(chk, ok, detail) values ('09 re-run does nothing', (v->>'queued')::int = 0 and (v2->>'reversed')::int = 0,
    coalesce(v->>'error', '') || coalesce(v2->>'error', ''));
end $t$;
-- >>> rollback >>>
do $$ begin
  if to_regprocedure('cron.unschedule(text)') is not null then
    begin perform cron.unschedule('nurse-share-incentre-check'); exception when others then null; end;
  end if;
end $$;
do $$ begin
  execute (select def from clinic_reception.nurse_share_saved_defs where sig = 'clinic_reception.home_unit_nurse_pick(uuid)');
end $$;
drop function public.clinic_review_inbox();
drop function clinic_finance.nurse_share_block();
alter function clinic_finance.review_inbox_before_nurse_share() set schema public;
alter function public.review_inbox_before_nurse_share() rename to clinic_review_inbox;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
drop trigger desk_payout_rx_nurse_guard on clinic_finance.desk_payout_rx;
drop function clinic_finance.desk_payout_rx_nurse_guard();
drop function public.clinic_finance_nurse_share_fix(text, jsonb);
drop function clinic_finance.nurse_share_check_run();
drop table clinic_finance.nurse_share_checks;
drop table clinic_reception.nurse_share_fix;
drop function clinic_reception.nurse_share_incentre_held(uuid, text);
drop function clinic_reception.nurse_share_lines();
drop function clinic_reception.visit_is_home(uuid);
drop table clinic_reception.nurse_share_saved_defs;
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into ns_res(chk, ok, detail) values ('10 rollback block restores home_unit_nurse_pick + the inbox exactly',
  md5(pg_get_functiondef('clinic_reception.home_unit_nurse_pick(uuid)'::regprocedure)) = (select vv from ns_ctx where kk = 'pick_md5')
  and to_regclass('clinic_reception.nurse_share_fix') is null and to_regprocedure('public.clinic_finance_nurse_share_fix(text,jsonb)') is null
  and not exists (select 1 from pg_trigger where tgname = 'desk_payout_rx_nurse_guard')
  and md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from ns_ctx where kk = 'inbox_md5'), '');
select chk, ok, detail from ns_res
union all select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from ns_res
order by 1;
rollback;
