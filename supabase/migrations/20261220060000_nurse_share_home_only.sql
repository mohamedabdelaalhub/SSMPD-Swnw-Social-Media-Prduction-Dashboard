-- Owner rule (verbatim, long-standing): «خدمات التمريض داخل المركز مش عليها نسب، النسب علي الخدمات المنزلية فقط» /
-- «التمريض ملوش فلوس في او نسبه في الخدمات التمريضيه داخل المركز». Owner 2026-12-20: «جهّز تصحيح نسب التمريض».
-- Finding (main chat, read-only on live): clinic_reception.home_unit_nurse_pick (20261205390000) and the one-time November script
-- (scripts/sql/home-nurse-retro-nov-2026-12-05.sql) decided «home» from appointments.performer_mode = 'nurse_alone' only, so in-centre nursing
-- (e.g. «قياس سكر عشوائي داخل المركز») got a nurse share. 31 lines: 24 (271.20) on visits with no home-visit order, 7 (92.00) real home visits.
-- (1) The rule: a nurse share is posted ONLY when the same visit carries a home-visit order — a non-cancelled order whose service is marked
--     «خدمة منزلية» (services.is_home) or is «خدمة تمريض منزلي - رسوم الزيارة». performer_mode alone is never enough (anchored patch of
--     home_unit_nurse_pick, exactly once, old body saved).
-- (2) Reversal of the in-centre lines through maker-checker: public.clinic_finance_nurse_share_fix('plan' | 'request' | 'approve' | 'reject' |
--     'check'). 'request' (finance create) queues every in-centre line still held; 'approve' (finance review, not the requester) posts
--     'home_unit_nurse_adjust' 2120 → 5111 today for exactly what each nurse still holds on that order, with the owner's rule as the reason,
--     and sets the order's home_unit_nurse rate to 0 so nothing re-posts it. Idempotent: a line already reversed holds 0 and posts nothing.
--     Refused when any of those lines is in a pending / approved payout, or the nurse's balance is below what would be reversed (paid out).
--     The 7 home lines are untouched.
-- (3) Payout guard: a doctor / nurse payout that includes a reception invoice whose nurse share is in-centre and still held is refused
--     (trigger on clinic_finance.desk_payout_rx).
-- (4) Nightly check: clinic_finance.nurse_share_checks (one row a day: in-centre nurse-share lines still held, count + sum — should be 0
--     after the reversal), filled by clinic_finance.nurse_share_check_run() every night at 23:20 UTC (01:20 Cairo), when pg_cron is present, and after
--     each approved reversal.
-- (5) The queued reversal shows in the orange button «للمراجعة النهاردة» as one row (per nurse: lines + amount; reason = the owner's rule),
--     «اعتماد» / «رفض» for finance reviewers other than the requester (wrapper by rename of public.clinic_review_inbox, read-only).
-- Rollback: supabase/rollbacks/20261220060000_nurse_share_home_only.rollback.sql (refused once a reversal was approved).
-- Live dry-run: tests/nurse-share-home-only-live-rollback.sql.
begin;
set local lock_timeout = '5s';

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

commit;
