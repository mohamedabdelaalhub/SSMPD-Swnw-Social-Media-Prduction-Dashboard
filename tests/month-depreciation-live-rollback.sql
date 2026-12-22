-- Live dry-run of 20261222180000_month_depreciation («إهلاك الشهر») — ONE transaction ending in ROLLBACK: nothing is kept.
-- Actors are THROWAWAY rows (rolled back): a maker and a checker (super_admin, @invalid.test) and a page_manager; 340 throwaway assets
-- of 100.00 + i in the maker's write branch. Real assets of the branch are included in the month as the rule says and rolled back too;
-- only counts are printed, no names and no amounts. Checks: preview / send / inbox / maker ≠ checker / reject + resend / a changed
-- asset refuses everything / approval posts one balanced entry per asset on the asset's branch / no repeat / timing against the
-- 8 s limit / list of 200 without batch rows / period guard / the rollback block (verbatim) inside a savepoint.
begin;
set local statement_timeout = '60s';
create temp table md_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table md_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare mku uuid := gen_random_uuid(); cku uuid := gen_random_uuid(); pgu uuid := gen_random_uuid();
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) select u, 'authenticated', 'authenticated', 'md-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now() from unnest(array[mku, cku, pgu]) u;
  insert into public.admins(user_id, email, name, role, active) values
    (mku, 'md-dryrun-' || left(mku::text, 8) || '@invalid.test', 'تجربة طالب إهلاك (rollback)', 'super_admin', true),
    (cku, 'md-dryrun-' || left(cku::text, 8) || '@invalid.test', 'تجربة معتمد إهلاك (rollback)', 'super_admin', true),
    (pgu, 'md-dryrun-' || left(pgu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true);
  insert into md_ctx values ('mku', mku), ('cku', cku), ('pgu', pgu), ('mk', (select id from public.admins where user_id = mku)), ('ck', (select id from public.admins where user_id = cku)),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure))),
    ('list_md5', md5(pg_get_functiondef('clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure))),
    ('month', to_char(date_trunc('month', now()), 'YYYY-MM-DD')), ('sess', gen_random_uuid());
  insert into md_res(chk, ok, detail) values ('00 throwaway maker / checker / page_manager (rolled back)', (select count(*) from md_ctx where vv is not null) = 9, '');
end $pre$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regclass('clinic_finance.depreciation_batches') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.finance_depreciation_month') is null or to_regprocedure('public.clinic_review_inbox()') is null
     or to_regprocedure('clinic_finance.manual_snapshot_base(date,date,integer)') is null
     or to_regprocedure('public.write_branch_id()') is null or to_regprocedure('public.can_see_branch(uuid)') is null
     or not exists (select 1 from information_schema.columns where table_schema = 'clinic_finance' and table_name = 'business_requests' and column_name = 'branch_id')
     or (select count(*) from clinic_finance.accounts where code in ('5221', '1291')) <> 2 then
    raise exception 'مكونات الأصول أو الفروع أو «للمراجعة النهاردة» ناقصة'; end if;
end $$;

create table clinic_finance.depreciation_batches(
  id uuid primary key default gen_random_uuid(),
  month date not null check (month = date_trunc('month', month)::date),
  branch_id uuid not null references public.inventory_branches(id),
  total numeric(14,2) not null check (total > 0),
  asset_count int not null check (asset_count > 0),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  created_by uuid not null references public.admins(id),
  token uuid not null,
  created_at timestamptz not null default now(),
  reviewed_by uuid references public.admins(id),
  reviewed_at timestamptz,
  review_note text,
  unique (created_by, token),
  check (status = 'pending' or (reviewed_by is not null and reviewed_by <> created_by)));
create unique index depreciation_batches_one_pending on clinic_finance.depreciation_batches(branch_id, month) where status = 'pending';
create table clinic_finance.depreciation_batch_lines(
  batch_id uuid not null references clinic_finance.depreciation_batches(id),
  asset_id uuid not null references clinic_finance.business_requests(id),
  subject text not null,
  asset_type text not null,
  amount numeric(14,2) not null check (amount > 0),
  primary key (batch_id, asset_id));
create table clinic_finance.month_depreciation_saved_defs(sig text primary key, def text not null);
alter table clinic_finance.depreciation_batches enable row level security;
alter table clinic_finance.depreciation_batch_lines enable row level security;
alter table clinic_finance.month_depreciation_saved_defs enable row level security;
revoke all on clinic_finance.depreciation_batches, clinic_finance.depreciation_batch_lines, clinic_finance.month_depreciation_saved_defs from public, anon, authenticated;

-- every approved asset of a branch and where it stands for one month (the single path's rule, for all assets at once)
create function clinic_finance.depreciation_month(p_month date, p_branch uuid)
returns table(asset_id uuid, subject text, asset_type text, amount numeric, due_month date, last_month date, state text)
language sql stable security definer set search_path = pg_catalog, public as $$
  with done as (
    select b.payload->>'asset_id' aid, count(*)::int n, sum(b.amount) s, bool_or((b.payload->>'month')::date = p_month) this_month
      from clinic_finance.business_requests b where b.kind = 'depreciation' and b.status = 'approved' group by 1),
  waiting as (
    select distinct b.payload->>'asset_id' aid from clinic_finance.business_requests b
     where b.kind = 'depreciation' and b.status = 'pending' and (b.payload->>'month')::date = p_month),
  a as (
    select c.id, c.subject, coalesce(nullif(btrim(c.payload->>'asset_type'), ''), 'من غير نوع') typ,
           c.amount - (c.payload->>'residual')::numeric base, (c.payload->>'months')::int life,
           coalesce(d.n, 0) + coalesce((c.payload->>'opening_elapsed')::int, 0) n,
           coalesce(d.s, 0) + coalesce((c.payload->>'opening_accumulated')::numeric, 0) used,
           date_trunc('month', (c.payload->>'start')::date)::date first_month,
           coalesce(d.this_month, false) this_month, w.aid is not null waits
      from clinic_finance.business_requests c
      left join done d on d.aid = c.id::text left join waiting w on w.aid = c.id::text
     where c.kind = 'asset' and c.status = 'approved' and c.branch_id = p_branch),
  x as (
    select a.*, (a.first_month + make_interval(months => a.n))::date due,
           least(case when a.n = a.life - 1 then a.base - a.used else round(a.base / a.life, 2) end, a.base - a.used) amt from a)
  select x.id, x.subject, x.typ, x.amt, x.due, (x.first_month + make_interval(months => x.n - 1))::date,
         case when x.this_month then 'posted'
              when x.n >= x.life or x.base - x.used <= 0 then 'finished'
              when x.amt <= 0 then 'zero'
              when x.due > p_month then 'later'
              when x.due < p_month then 'late'
              when x.waits then 'single'
              else 'due' end
    from x $$;

-- why a pending batch can no longer be approved (null = it can)
create function clinic_finance.depreciation_batch_problem(p_batch uuid) returns text
language sql stable security definer set search_path = pg_catalog, public as $$
  select case m.state
           when 'posted' then 'إهلاك «' || l.subject || '» للشهر ده نزل لوحده بعد الإرسال'
           when 'single' then 'إهلاك «' || l.subject || '» للشهر ده متبعت لوحده ومستني الاعتماد'
           else 'بيانات «' || l.subject || '» اتغيّرت بعد الإرسال' end
    from clinic_finance.depreciation_batches b
    join clinic_finance.depreciation_batch_lines l on l.batch_id = b.id
    left join clinic_finance.depreciation_month(b.month, b.branch_id) m on m.asset_id = l.asset_id
   where b.id = p_batch and (m.state is distinct from 'due' or m.amount is distinct from l.amount)
   order by l.subject limit 1 $$;

create function clinic_finance.depreciation_batch_row(b clinic_finance.depreciation_batches, p_me uuid) returns jsonb
language sql stable security definer set search_path = pg_catalog, public as $$
  select jsonb_build_object('id', b.id, 'month', b.month, 'total', b.total, 'count', b.asset_count, 'status', b.status,
    'by', (select a.name from public.admins a where a.id = b.created_by), 'at', b.created_at, 'mine', b.created_by = p_me,
    'reviewed_by', (select a.name from public.admins a where a.id = b.reviewed_by), 'reviewed_at', b.reviewed_at, 'note', b.review_note) $$;
revoke all on function clinic_finance.depreciation_month(date, uuid) from public, anon, authenticated;
revoke all on function clinic_finance.depreciation_batch_problem(uuid) from public, anon, authenticated;
revoke all on function clinic_finance.depreciation_batch_row(clinic_finance.depreciation_batches, uuid) from public, anon, authenticated;

create function public.clinic_finance_month_depreciation(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
declare
  me uuid; b clinic_finance.depreciation_batches%rowtype; mon date; br uuid; tok uuid; ok boolean; why text; r record; rid uuid;
  this_month date := date_trunc('month', now())::date; t numeric; n int; v jsonb; sup boolean := false;
begin
  p := coalesce(p, '{}');
  if p_action in ('preview', 'send') then
    me := clinic_finance.require_access('create');
    if coalesce(p->>'month', to_char(this_month, 'YYYY-MM')) !~ '^\d{4}-(0[1-9]|1[0-2])(-01)?$' then raise exception 'اختار الشهر'; end if;
    mon := (left(coalesce(p->>'month', to_char(this_month, 'YYYY-MM')), 7) || '-01')::date;
    if mon > this_month then raise exception 'الشهر ده لسه ماجاش'; end if;
    br := public.write_branch_id();
    if not public.can_see_branch(br) then raise exception 'الفرع ده مش من فروعك' using errcode = '42501'; end if;
  end if;

  if p_action = 'preview' then
    if to_regprocedure('public.is_supervisor()') is not null then execute 'select public.is_supervisor()' into sup; end if;
    with m as materialized (select * from clinic_finance.depreciation_month(mon, br))
    select jsonb_build_object('month', mon, 'current', this_month, 'can_send', not coalesce(sup, false),
      'branch', case when br is distinct from public.default_branch_id() then (select x.name from public.inventory_branches x where x.id = br) end,
      'total', coalesce(sum(m.amount) filter (where m.state = 'due'), 0), 'count', count(*) filter (where m.state = 'due'),
      'posted', jsonb_build_object('count', count(*) filter (where m.state = 'posted'),
         'total', coalesce((select sum(q.amount) from clinic_finance.business_requests q where q.kind = 'depreciation' and q.status = 'approved'
                             and q.branch_id = br and (q.payload->>'month')::date = mon), 0)),
      'assets', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'type', m.asset_type, 'amount', m.amount) order by m.amount desc, m.subject) filter (where m.state = 'due'), '[]'),
      'late', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'month', m.due_month) order by m.due_month, m.subject) filter (where m.state = 'late'), '[]'),
      'skipped', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'why', m.state, 'month', m.due_month) order by m.state, m.due_month, m.subject) filter (where m.state in ('later', 'single', 'zero')), '[]'),
      'finished', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'month', m.last_month) order by m.last_month desc, m.subject) filter (where m.state = 'finished'), '[]'),
      'batches', coalesce((select jsonb_agg(clinic_finance.depreciation_batch_row(q, me) order by q.created_at desc) from clinic_finance.depreciation_batches q
                            where q.branch_id = br and q.month = mon), '[]'))
      into v from m;
    return v;

  elsif p_action = 'send' then
    perform clinic_finance.lock_day();
    tok := clinic_finance.try_uuid(p->>'token');
    if tok is null then raise exception 'رقم العملية ناقص'; end if;
    select * into b from clinic_finance.depreciation_batches where created_by = me and token = tok;
    if found then
      if b.month <> mon or b.branch_id <> br then raise exception 'مفتاح الطلب مستخدم لبيانات أخرى'; end if;
      return clinic_finance.depreciation_batch_row(b, me);
    end if;
    if exists (select 1 from clinic_finance.depreciation_batches where branch_id = br and month = mon and status = 'pending') then
      raise exception 'إهلاك الشهر ده متبعت قبل كده ومستني الاعتماد'; end if;
    select coalesce(sum(m.amount), 0), count(*) into t, n from clinic_finance.depreciation_month(mon, br) m where m.state = 'due';
    if n = 0 then raise exception 'مفيش أصول عليها إهلاك في الشهر ده'; end if;
    if (p->>'total')::numeric is distinct from t or (p->>'count')::int is distinct from n then
      raise exception 'الأرقام اتغيّرت من وقت ما فتحت الشاشة. افتح الشهر من جديد وراجعه' using hint = 'stale'; end if;
    insert into clinic_finance.depreciation_batches(month, branch_id, total, asset_count, created_by, token) values (mon, br, t, n, me, tok) returning * into b;
    insert into clinic_finance.depreciation_batch_lines(batch_id, asset_id, subject, asset_type, amount)
      select b.id, m.asset_id, m.subject, m.asset_type, m.amount from clinic_finance.depreciation_month(mon, br) m where m.state = 'due';
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'month_depreciation_send', b.id, jsonb_build_object('month', mon, 'total', t, 'count', n));
    return clinic_finance.depreciation_batch_row(b, me);

  elsif p_action = 'batch' then
    me := clinic_finance.require_access('create');
    select * into b from clinic_finance.depreciation_batches where id = clinic_finance.try_uuid(p->>'id');
    if not found then raise exception 'الطلب غير موجود'; end if;
    if not public.can_see_branch(b.branch_id) then raise exception 'الطلب ده تابع لفرع مش من فروعك' using errcode = '42501'; end if;
    if to_regprocedure('public.is_supervisor()') is not null then execute 'select public.is_supervisor()' into sup; end if;
    with m as materialized (select * from clinic_finance.depreciation_month(b.month, b.branch_id) where b.status = 'pending')
    select clinic_finance.depreciation_batch_row(b, me) || jsonb_build_object(
      'can_decide', b.status = 'pending' and b.created_by <> me and clinic_finance.allowed('review') and not coalesce(sup, false),
      'blocked', case when b.status = 'pending' then clinic_finance.depreciation_batch_problem(b.id) end,
      'branch', case when b.branch_id is distinct from public.default_branch_id() then (select x.name from public.inventory_branches x where x.id = b.branch_id) end,
      'assets', (select jsonb_agg(jsonb_build_object('name', l.subject, 'type', l.asset_type, 'amount', l.amount) order by l.amount desc, l.subject)
                   from clinic_finance.depreciation_batch_lines l where l.batch_id = b.id),
      'late', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'month', m.due_month) order by m.due_month, m.subject) filter (where m.state = 'late'), '[]'),
      'skipped', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'why', m.state, 'month', m.due_month) order by m.state, m.due_month, m.subject) filter (where m.state in ('later', 'single', 'zero')), '[]'),
      'finished', coalesce(jsonb_agg(jsonb_build_object('name', m.subject, 'month', m.last_month) order by m.last_month desc, m.subject) filter (where m.state = 'finished'), '[]'))
      into v from m;
    return v;

  elsif p_action = 'review' then
    perform clinic_finance.require_access('create');
    me := clinic_finance.require_access('review');
    if jsonb_typeof(p->'approve') is distinct from 'boolean' then raise exception 'اختار اعتماد أو رفض'; end if;
    ok := (p->>'approve')::boolean;
    perform clinic_finance.lock_day();
    select * into b from clinic_finance.depreciation_batches where id = clinic_finance.try_uuid(p->>'id') for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if b.status <> 'pending' then raise exception 'الطلب ده اتقرر فيه قبل كده'; end if;
    if b.created_by = me then raise exception 'طلبك لازم حد تاني يعتمده' using errcode = '42501'; end if;
    if not public.can_see_branch(b.branch_id) then raise exception 'الطلب ده تابع لفرع مش من فروعك' using errcode = '42501'; end if;
    if not ok and length(btrim(coalesce(p->>'note', ''))) < 3 then raise exception 'اكتب سبب الرفض'; end if;
    if ok then
      why := clinic_finance.depreciation_batch_problem(b.id);
      if why is not null then raise exception '%. مفيش أي أصل نزل من الطلب ده', why using hint = 'changed'; end if;
      perform set_config('clinic_finance.entry_branch', b.branch_id::text, true);
      for r in select l.asset_id, l.subject, l.amount from clinic_finance.depreciation_batch_lines l where l.batch_id = b.id order by l.subject, l.asset_id loop
        insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status, reviewed_by, review_note)
          values ('depreciation', r.subject, 'DEP-' || to_char(b.month, 'YYYYMM') || '-' || upper(replace(r.asset_id::text, '-', '')), r.amount,
                  jsonb_build_object('kind', 'depreciation', 'asset_id', r.asset_id, 'month', b.month, 'note', 'إهلاك الشهر', 'batch_id', b.id),
                  b.created_by, gen_random_uuid(), 'approved', me, coalesce(nullif(btrim(p->>'note'), ''), 'اعتماد إهلاك الشهر'))
          returning id into rid;
        perform clinic_finance.post('depreciation', rid, 'إهلاك ' || r.subject || ' ' || b.month, null, '5221', '1291', r.amount);
      end loop;
      perform set_config('clinic_finance.entry_branch', '', true);
    end if;
    update clinic_finance.depreciation_batches set status = case when ok then 'approved' else 'rejected' end, reviewed_by = me, reviewed_at = now(),
      review_note = nullif(btrim(p->>'note'), '') where id = b.id returning * into b;
    insert into clinic_finance.audit(actor, action, entity_id, detail)
      values (me, 'month_depreciation_review', b.id, jsonb_build_object('approve', ok, 'month', b.month, 'total', b.total, 'count', b.asset_count, 'note', b.review_note));
    return clinic_finance.depreciation_batch_row(b, me);
  end if;
  raise exception 'إجراء غير معروف';
end $$;
revoke all on function public.clinic_finance_month_depreciation(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_month_depreciation(text, jsonb) to authenticated;

-- a pending batch blocks closing the period, exactly as a pending single request does
create function clinic_finance.depreciation_batch_blocks_close() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
begin
  if exists (select 1 from clinic_finance.depreciation_batches where status = 'pending' and (created_at at time zone 'Africa/Cairo')::date <= new.closed_through) then
    raise exception 'فيه إهلاك شهر مستني الاعتماد. اعتمده أو ارفضه قبل الإقفال'; end if;
  return new;
end $$;
revoke all on function clinic_finance.depreciation_batch_blocks_close() from public, anon, authenticated;
create trigger depreciation_batch_blocks_close before insert on clinic_finance.periods for each row execute function clinic_finance.depreciation_batch_blocks_close();

-- «latest 200 requests» without the batch rows
do $$
declare f regprocedure := 'clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure; d text := pg_get_functiondef(f);
  a constant text := 'select * from clinic_finance.business_requests where clinic_finance.allowed(''review'') or created_by=me order by created_at desc limit 200 offset p_offset';
  z constant text := 'select * from clinic_finance.business_requests where (clinic_finance.allowed(''review'') or created_by=me) and not (kind=''depreciation'' and payload ? ''batch_id'') order by created_at desc limit 200 offset p_offset';
begin
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 'نقطة الربط في قايمة الطلبات مش موجودة مرة واحدة (md5 %)', md5(d); end if;
  insert into clinic_finance.month_depreciation_saved_defs values (f::text, d);
  execute replace(d, a, z);
end $$;

-- «للمراجعة النهاردة»: one row per batch
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_month_depreciation;
revoke all on function clinic_finance.review_inbox_before_month_depreciation() from public, anon, authenticated;
create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- month_depreciation wrapper
declare r jsonb := clinic_finance.review_inbox_before_month_depreciation(); me uuid := public.my_admin_id(); x jsonb; n int; sup boolean := false;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  begin
    if to_regprocedure('public.is_supervisor()') is not null then execute 'select public.is_supervisor()' into sup; end if;
    if coalesce(sup, false) or not (coalesce(clinic_finance.allowed('review'), false) and coalesce(clinic_finance.allowed('create'), false)) then return r; end if;
    select coalesce(jsonb_agg(clinic_finance.depreciation_batch_row(b, me) || jsonb_build_object('source', 'month_depreciation', 'kind', 'month_depreciation',
             'amount', b.total, 'approve_blocked', clinic_finance.depreciation_batch_problem(b.id), 'note_required', false,
             'rpc', 'clinic_finance_month_depreciation', 'action', 'review') order by b.created_at), '[]'::jsonb)
      into x from clinic_finance.depreciation_batches b where b.status = 'pending' and public.can_see_branch(b.branch_id);
    if jsonb_array_length(x) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(x) e where not (e->>'mine')::boolean;
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- system-supervisor write wall (20261218610000): the new tables get the `_ro_wall` trigger when the wall is present (no-op otherwise)
do $$ begin if to_regprocedure('public.ro_wall_attach()') is not null then perform public.ro_wall_attach(); end if; end $$;
-- <<< body <<<
create function pg_temp.md_as(p_key text) returns void language plpgsql as $f$
declare u text := (select vv from md_ctx where kk = p_key);
begin perform set_config('request.jwt.claim.sub', u, true); perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true); end $f$;
create function pg_temp.md_err(p_key text, p_action text, p jsonb) returns text language plpgsql as $f$
begin perform pg_temp.md_as(p_key); perform public.clinic_finance_month_depreciation(p_action, p); return null; exception when others then return sqlerrm; end $f$;
do $chk$
declare m date := (select vv::date from md_ctx where kk = 'month'); mk uuid := (select vv::uuid from md_ctx where kk = 'mk'); br uuid; v jsonb; b jsonb; b2 jsonb; ib jsonb; e0 int; e1 int; t0 timestamptz; ms numeric; er text; one_id uuid; i int;
begin
  perform pg_temp.md_as('mku'); br := public.write_branch_id();
  for i in 1..340 loop
    insert into clinic_finance.business_requests(kind, subject, reference, amount, payload, created_by, token, status, reviewed_by, review_note, branch_id)
      values ('asset', 'أصل تجربة ' || i || ' (rollback)', 'MD-DRY-' || i, 100 + i, jsonb_build_object('kind', 'asset', 'months', 60, 'residual', 0, 'start', m, 'method', 'dry-run', 'asset_type', 'تجربة ' || i % 7),
              mk, gen_random_uuid(), 'approved', (select vv::uuid from md_ctx where kk = 'ck'), 'dry-run', br) returning id into one_id;
  end loop;
  select count(*) into e0 from clinic_finance.entries where source = 'depreciation';
  t0 := clock_timestamp(); v := public.clinic_finance_month_depreciation('preview', jsonb_build_object('month', m)); ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  insert into md_res(chk, ok, detail) values ('01 preview has the 340 assets', (v->>'count')::int >= 340 and (v->>'can_send')::boolean, (v->>'count') || ' due, ' || jsonb_array_length(v->'late') || ' late, ' || jsonb_array_length(v->'skipped') || ' not this month, ' || jsonb_array_length(v->'finished') || ' finished · ' || ms || ' ms');
  er := pg_temp.md_err('pgu', 'preview', '{}'); insert into md_res(chk, ok, detail) values ('02 page_manager refused', er is not null, er);
  er := pg_temp.md_err('mku', 'preview', jsonb_build_object('month', (m + interval '1 month')::date)); insert into md_res(chk, ok, detail) values ('03 a future month refused', er like '%لسه ماجاش%', er);
  er := pg_temp.md_err('mku', 'send', jsonb_build_object('month', m, 'token', gen_random_uuid(), 'total', (v->>'total')::numeric + 1, 'count', v->'count')); insert into md_res(chk, ok, detail) values ('04 numbers that differ from the screen refused', er like '%الأرقام اتغيّرت%', er);
  perform pg_temp.md_as('mku'); t0 := clock_timestamp();
  b := public.clinic_finance_month_depreciation('send', jsonb_build_object('month', m, 'token', gen_random_uuid(), 'total', v->'total', 'count', v->'count')); ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  insert into md_res(chk, ok, detail) values ('05 sent as one batch, nothing posted', b->>'status' = 'pending' and (select count(*) from clinic_finance.entries where source = 'depreciation') = e0, ms || ' ms');
  ib := public.clinic_review_inbox(); insert into md_res(chk, ok, detail) values ('06 the maker sees it as mine', exists (select 1 from jsonb_array_elements(ib->'requests') x where x->>'source' = 'month_depreciation' and x->>'id' = b->>'id' and (x->>'mine')::boolean), '');
  er := pg_temp.md_err('mku', 'review', jsonb_build_object('id', b->'id', 'approve', true)); insert into md_res(chk, ok, detail) values ('07 maker = approver refused', er like '%حد تاني%', er);
  er := pg_temp.md_err('cku', 'send', jsonb_build_object('month', m, 'token', gen_random_uuid(), 'total', v->'total', 'count', v->'count')); insert into md_res(chk, ok, detail) values ('08 a second pending batch refused', er like '%متبعت قبل كده%', er);
  er := pg_temp.md_err('cku', 'review', jsonb_build_object('id', b->'id', 'approve', false)); insert into md_res(chk, ok, detail) values ('09 reject without a reason refused', er like '%سبب الرفض%', er);
  perform pg_temp.md_as('cku'); ib := public.clinic_review_inbox();
  insert into md_res(chk, ok, detail) values ('10 one row for the checker', (select count(*) = 1 and bool_and(not (x->>'mine')::boolean and x->>'approve_blocked' is null) from jsonb_array_elements(ib->'requests') x where x->>'source' = 'month_depreciation'), 'requests ' || (ib#>>'{counts,requests}'));
  begin
    insert into clinic_finance.periods(closed_through, created_by) values ((now() at time zone 'Africa/Cairo')::date, mk); er := null; raise exception 'not blocked';
  exception when others then er := sqlerrm; end;
  insert into md_res(chk, ok, detail) values ('11 closing the period waits for the batch', er like '%إهلاك شهر مستني%', er);
  update clinic_finance.business_requests set amount = amount + 1000 where id = one_id;
  er := pg_temp.md_err('cku', 'review', jsonb_build_object('id', b->'id', 'approve', true));
  insert into md_res(chk, ok, detail) values ('12 a changed asset refuses the whole batch', er like '%مفيش أي أصل نزل%' and (select count(*) from clinic_finance.entries where source = 'depreciation') = e0, 'nothing posted');
  perform pg_temp.md_as('cku'); perform public.clinic_finance_month_depreciation('review', jsonb_build_object('id', b->'id', 'approve', false, 'note', 'تجربة رفض'));
  perform pg_temp.md_as('mku'); v := public.clinic_finance_month_depreciation('preview', jsonb_build_object('month', m));
  b2 := public.clinic_finance_month_depreciation('send', jsonb_build_object('month', m, 'token', gen_random_uuid(), 'total', v->'total', 'count', v->'count'));
  insert into md_res(chk, ok, detail) values ('13 rejected, then sent again', b2->>'status' = 'pending', '');
  perform pg_temp.md_as('cku'); t0 := clock_timestamp(); b2 := public.clinic_finance_month_depreciation('review', jsonb_build_object('id', b2->'id', 'approve', true)); ms := round(extract(epoch from clock_timestamp() - t0) * 1000);
  set constraints all immediate;
  select count(*) into e1 from clinic_finance.entries where source = 'depreciation';
  insert into md_res(chk, ok, detail) values ('14 approved: one entry per asset, inside 8 s', b2->>'status' = 'approved' and e1 - e0 = (b2->>'count')::int and ms < 6000, (e1 - e0) || ' entries · ' || ms || ' ms');
  insert into md_res(chk, ok, detail) select '15 each entry: Dr 5221 = Cr 1291 = the request, on the asset branch', count(*) = (b2->>'count')::int and bool_and(x.dr = x.amount and x.cr = x.amount and x.n = 2 and x.branch_id = br and x.rb = br) and sum(x.amount) = (b2->>'total')::numeric, count(*) || ' rows'
    from (select r.amount, r.branch_id rb, e.branch_id, sum(l.debit) filter (where l.account = '5221') dr, sum(l.credit) filter (where l.account = '1291') cr, count(*) n
            from clinic_finance.business_requests r join clinic_finance.entries e on e.source = 'depreciation' and e.source_id = r.id join clinic_finance.lines l on l.entry_id = e.id
           where r.payload->>'batch_id' = b2->>'id' group by r.id, r.amount, r.branch_id, e.id, e.branch_id) x;
  v := public.clinic_finance_month_depreciation('preview', jsonb_build_object('month', m));
  insert into md_res(chk, ok, detail) values ('16 the month has nothing left', (v->>'count')::int = 0 and (v#>>'{posted,count}')::int >= 340, '');
  er := null; begin perform public.clinic_finance_business_command('request', jsonb_build_object('kind', 'depreciation', 'subject', 'أصل', 'asset_id', one_id, 'month', m, 'reference', 'MD-DRY-S', 'note', 'تجربة تكرار'), gen_random_uuid()); exception when others then er := sqlerrm; end;
  insert into md_res(chk, ok, detail) values ('17 the single path refuses the same month', er is not null, er);
  v := clinic_finance.manual_snapshot_base(m, m, 0);
  insert into md_res(chk, ok, detail) values ('18 the list of 200 has no batch rows', jsonb_array_length(v->'business_requests') > 0 and not exists (select 1 from jsonb_array_elements(v->'business_requests') x where x->'payload' ? 'batch_id'), jsonb_array_length(v->'business_requests') || ' rows');
  insert into md_res(chk, ok, detail) select '19 the new tables: RLS on, no grants, write wall', bool_and(c.relrowsecurity and not has_table_privilege('authenticated', c.oid, 'select') and (to_regprocedure('public.ro_wall_attach()') is null or exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = '_ro_wall'))) and count(*) = 3, ''
    from pg_class c where c.oid in ('clinic_finance.depreciation_batches'::regclass, 'clinic_finance.depreciation_batch_lines'::regclass, 'clinic_finance.month_depreciation_saved_defs'::regclass);
  begin execute $rbq$do $$
declare s record;
begin
  if to_regclass('clinic_finance.depreciation_batches') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.depreciation_batches where status in ('pending', 'approved')) then
    raise exception 'فيه إهلاك شهر متبعت أو معتمد — الرجوع ممنوع'; end if;
  if position('month_depreciation wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if position('payload ? ''batch_id''' in pg_get_functiondef('clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure)) = 0 then
    raise exception 'قايمة الطلبات اتغيرت بعد الملف ده — راجع'; end if;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_month_depreciation() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  select * into strict s from clinic_finance.month_depreciation_saved_defs;
  execute s.def;
  drop trigger depreciation_batch_blocks_close on clinic_finance.periods;
  drop function clinic_finance.depreciation_batch_blocks_close();
  drop function public.clinic_finance_month_depreciation(text, jsonb);
  drop function clinic_finance.depreciation_batch_problem(uuid);
  drop function clinic_finance.depreciation_batch_row(clinic_finance.depreciation_batches, uuid);
  drop function clinic_finance.depreciation_month(date, uuid);
  drop table clinic_finance.depreciation_batch_lines;
  drop table clinic_finance.depreciation_batches;
  drop table clinic_finance.month_depreciation_saved_defs;
end $$;$rbq$; er := null; exception when others then er := sqlerrm; end;
  insert into md_res(chk, ok, detail) values ('20 rollback refused after an approved batch', er like '%الرجوع ممنوع%', er);
  update clinic_finance.depreciation_batches set status = 'rejected' where status in ('approved', 'pending');
  execute $rbq$do $$
declare s record;
begin
  if to_regclass('clinic_finance.depreciation_batches') is null then raise exception 'الملف مش متطبق'; end if;
  if exists (select 1 from clinic_finance.depreciation_batches where status in ('pending', 'approved')) then
    raise exception 'فيه إهلاك شهر متبعت أو معتمد — الرجوع ممنوع'; end if;
  if position('month_depreciation wrapper' in pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = 0 then
    raise exception 'فيه ملف أحدث فوق «للمراجعة النهاردة» — ارجع عنه الأول'; end if;
  if position('payload ? ''batch_id''' in pg_get_functiondef('clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure)) = 0 then
    raise exception 'قايمة الطلبات اتغيرت بعد الملف ده — راجع'; end if;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_month_depreciation() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;
  select * into strict s from clinic_finance.month_depreciation_saved_defs;
  execute s.def;
  drop trigger depreciation_batch_blocks_close on clinic_finance.periods;
  drop function clinic_finance.depreciation_batch_blocks_close();
  drop function public.clinic_finance_month_depreciation(text, jsonb);
  drop function clinic_finance.depreciation_batch_problem(uuid);
  drop function clinic_finance.depreciation_batch_row(clinic_finance.depreciation_batches, uuid);
  drop function clinic_finance.depreciation_month(date, uuid);
  drop table clinic_finance.depreciation_batch_lines;
  drop table clinic_finance.depreciation_batches;
  drop table clinic_finance.month_depreciation_saved_defs;
end $$;$rbq$;
  insert into md_res(chk, ok, detail) values ('21 rollback restores both functions byte for byte', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)) = (select vv from md_ctx where kk = 'inbox_md5')
    and md5(pg_get_functiondef('clinic_finance.manual_snapshot_base(date,date,integer)'::regprocedure)) = (select vv from md_ctx where kk = 'list_md5') and to_regclass('clinic_finance.depreciation_batches') is null, '');
end $chk$;
insert into md_res(chk, ok, detail) select '999 all checks', bool_and(coalesce(ok, false)), count(*) || ' checks' from md_res;
select n, chk, ok, detail from md_res order by n;
rollback;
