-- Live dry-run for 20261206320000_accountant_read_books.sql — self-contained: the migration body verbatim (without begin/commit),
-- then the checks as a REAL accountant (or a temporary one inside the transaction, docs/LIVE-TESTS.md), then ROLLBACK.
-- Accountant: reads work (snapshot books, statements, entry origin, Masa payments + net, shift expenses list) and every write /
-- approval tried is refused with 42501 (Masa name/classify, shift-expense limits/review); the review-only parts stay out.
-- Financial manager: unchanged (still gets manual batches + audit).
begin;
set local lock_timeout = '5s';
-- ===== migration 20261206320000 body (verbatim, without begin/commit) =====
do $$ begin
  if to_regprocedure('clinic_finance.can_view_books()') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('clinic_finance.snapshot_base(date,date,integer)') is null or to_regprocedure('clinic_finance.advance_snapshot_base(date,date,integer)') is null
     or to_regprocedure('public.clinic_finance_reports(date,date)') is null or to_regprocedure('public.clinic_finance_entry_origin(uuid)') is null
     or to_regprocedure('clinic_finance.statement_origin_base(uuid)') is null
     or to_regprocedure('public.clinic_finance_masa_payments(text,jsonb)') is null or to_regprocedure('public.clinic_finance_masa_net(text,jsonb)') is null then
    raise exception 'دوال الدفاتر المتوقعة مش موجودة'; end if;
end $$;

create function clinic_finance.can_view_books() returns boolean
language sql stable security definer set search_path = pg_catalog, public as $$
  select clinic_finance.allowed('review') or (public.has_role('accountant') and clinic_finance.allowed('view'));
$$;
revoke all on function clinic_finance.can_view_books() from public, anon, authenticated;

create function clinic_finance.require_books() returns uuid
language plpgsql stable security definer set search_path = pg_catalog, public as $$
begin
  if not clinic_finance.can_view_books() then raise exception 'عرض الدفاتر للمحاسب والمدير المالي بس' using errcode = '42501'; end if;
  return public.my_admin_id();
end $$;
revoke all on function clinic_finance.require_books() from public, anon, authenticated;

create table clinic_finance.books_saved_defs(name text primary key, def text not null);
revoke all on clinic_finance.books_saved_defs from public, anon, authenticated;

do $$
declare
  def text;
  -- [function, anchor, replacement]
  p text[][] := array[
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'can_review',reviewer,$a$, $a$'can_review',reviewer,'can_view_books',clinic_finance.can_view_books(),$a$],
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'accounts',case when reviewer then$a$, $a$'accounts',case when clinic_finance.can_view_books() then$a$],
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'trial',case when reviewer then$a$, $a$'trial',case when clinic_finance.can_view_books() then$a$],
    ['clinic_finance.snapshot_base(date,date,integer)', $a$'entries',case when reviewer then$a$, $a$'entries',case when clinic_finance.can_view_books() then$a$],
    ['public.clinic_finance_reports(date,date)', $a$clinic_finance.require_access('review')$a$, $a$clinic_finance.require_books()$a$],
    ['public.clinic_finance_entry_origin(uuid)', $a$perform clinic_finance.require_access('review');$a$, $a$perform clinic_finance.require_books();$a$],
    ['clinic_finance.statement_origin_base(uuid)', $a$perform clinic_finance.require_access('review');$a$, $a$perform clinic_finance.require_books();$a$],
    ['public.clinic_finance_masa_net(text,jsonb)', $a$clinic_finance.allowed('update')$a$, $a$clinic_finance.allowed('review')$a$]];
  f text; prev text := '';
begin
  for i in 1 .. array_length(p, 1) loop
    f := p[i][1];
    if f <> prev then
      if prev <> '' then execute def; end if;
      def := pg_get_functiondef(f::regprocedure);
      insert into clinic_finance.books_saved_defs values (f, def);
      prev := f;
    end if;
    if (length(def) - length(replace(def, p[i][2], ''))) / length(p[i][2]) <> 1 then
      raise exception 'نقطة الربط % في % مش موجودة مرة واحدة (md5 %)', p[i][2], f, md5(def); end if;
    def := replace(def, p[i][2], p[i][3]);
  end loop;
  execute def;

  -- masa payments: the two writes and the 'admins' picker (both anchors are the same text — exactly 2 expected)
  f := 'public.clinic_finance_masa_payments(text,jsonb)';
  def := pg_get_functiondef(f::regprocedure);
  insert into clinic_finance.books_saved_defs values (f, def);
  if (length(def) - length(replace(def, $a$clinic_finance.allowed('update')$a$, ''))) / length($a$clinic_finance.allowed('update')$a$) <> 2 then
    raise exception 'نقاط الربط في % مش مرتين (md5 %)', f, md5(def); end if;
  execute replace(def, $a$clinic_finance.allowed('update')$a$, $a$clinic_finance.allowed('review')$a$);

  -- advance snapshot: small body, saved and redefined (manual batches stay reviewer, reports for book viewers)
  f := 'clinic_finance.advance_snapshot_base(date,date,integer)';
  def := pg_get_functiondef(f::regprocedure);
  if position($a$if clinic_finance.allowed('review') then v:=v||jsonb_build_object('manual_batches'$a$ in def) = 0
     or position($a$'financial_reports',public.clinic_finance_reports(p_from,p_to))$a$ in def) = 0 then
    raise exception 'advance_snapshot_base اتغيّرت (md5 %)', md5(def); end if;
  insert into clinic_finance.books_saved_defs values (f, def);
end $$;

create or replace function clinic_finance.advance_snapshot_base(p_from date, p_to date, p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path to 'pg_catalog', 'public' as $function$
declare v jsonb := clinic_finance.manual_snapshot_base(p_from, p_to, p_offset);
begin
  if clinic_finance.allowed('review') then
    v := v || jsonb_build_object('manual_batches', (select coalesce(jsonb_agg(x), '[]') from (select * from clinic_finance.manual_batches order by created_at desc limit 200 offset p_offset) x));
  end if;
  if clinic_finance.can_view_books() then
    v := v || jsonb_build_object('finance_accounts', (select jsonb_agg(a order by code) from clinic_finance.accounts a),
                                 'financial_reports', public.clinic_finance_reports(p_from, p_to));
  end if;
  return v;
end $function$;
-- ===== end of migration body =====
create temp table ab_result(step text, ok boolean, detail text) on commit drop;
do $$
declare acc uuid; acc_id uuid; fm uuid; how text := 'real accountant'; s jsonb; x jsonb; ent uuid; f date := (now() at time zone 'Africa/Cairo')::date - 30;
  t date := (now() at time zone 'Africa/Cairo')::date;
begin
  -- accountant: a real one that has the accounting view grant and no privileged extra role (docs/LIVE-TESTS.md), else a temporary one
  select xr_a.id into acc_id
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'accountant' and xr_a.user_id is not null
     and exists (select 1 from public.admin_module_permissions mp where mp.admin_id = xr_a.id and mp.module_key = 'accounting' and mp.can_view)
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if acc_id is null then
    -- none on live: a throw-away auth user + a NEW accountant admin with the accounting grant (view/create/update), inside this
    -- rolled-back transaction (same pattern as tests/masa-archive-money-scope-live-rollback.sql)
    acc := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (acc, 'authenticated', 'authenticated', 'books-acc-dryrun-' || left(acc::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (acc, 'books-acc-dryrun-' || left(acc::text, 8) || '@invalid.test', 'تجربة محاسب (rollback)', 'accountant', true)
      returning id into acc_id;
    insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete)
      values (acc_id, 'accounting', true, true, true, false)
      on conflict (admin_id, module_key) do update set can_view = true, can_create = true, can_update = true;
    how := 'temporary accountant inserted inside this transaction (rolled back), grant view/create/update';
  end if;
  select user_id into acc from public.admins where id = acc_id;
  select id into ent from clinic_finance.entries order by created_at desc limit 1;

  perform set_config('request.jwt.claims', jsonb_build_object('sub', acc, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', acc::text, true);

  -- READS (must work)
  begin
    execute 'set local role authenticated';
    s := public.clinic_finance_snapshot(f, t, 0);
    execute 'reset role';
    insert into ab_result values ('01 accountant snapshot: books in, review-only out',
      coalesce((s->>'can_view_books')::boolean, false) and not coalesce((s->>'can_review')::boolean, true)
        and jsonb_typeof(s->'trial') = 'array' and jsonb_array_length(s->'trial') > 0 and jsonb_typeof(s->'entries') = 'array'
        and jsonb_typeof(s->'financial_reports') = 'object' and s->'audit' = '[]'::jsonb and not (s ? 'manual_batches'),
      how || '; trial ' || coalesce(jsonb_array_length(s->'trial'), -1) || ', entries ' || coalesce(jsonb_array_length(s->'entries'), -1)
        || ', audit ' || coalesce((s->'audit')::text, 'null') || ', manual_batches ' || (s ? 'manual_batches')::text);
  exception when others then insert into ab_result values ('01 accountant snapshot: books in, review-only out', false, how || ' — ' || sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_reports(f, t);
    execute 'reset role';
    insert into ab_result values ('02 accountant financial statements', jsonb_typeof(x->'profit_loss') = 'array', left(x::text, 120));
  exception when others then insert into ab_result values ('02 accountant financial statements', false, sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_entry_origin(ent);
    execute 'reset role';
    insert into ab_result values ('03 accountant entry origin', x is not null, left(coalesce(x::text, 'null'), 120));
  exception when others then insert into ab_result values ('03 accountant entry origin', false, sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_masa_payments('list', jsonb_build_object('from', t - 7, 'to', t));
    execute 'reset role';
    insert into ab_result values ('04 accountant Masa payments list, no name picker', (x->'admins') is null or x->'admins' = 'null'::jsonb, 'admins ' || coalesce((x->'admins')::text, 'null'));
  exception when others then insert into ab_result values ('04 accountant Masa payments list, no name picker', false, sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_masa_net('report', jsonb_build_object('from', f, 'to', t));
    execute 'reset role';
    insert into ab_result values ('05 accountant Masa net report', x is not null, left(coalesce(x::text, 'null'), 100));
  exception when others then insert into ab_result values ('05 accountant Masa net report', false, sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_shift_expense('list', jsonb_build_object('from', f, 'to', t));
    execute 'reset role';
    insert into ab_result values ('06 accountant shift expenses list, no review', not coalesce((x->>'can_review')::boolean, true), 'can_review ' || coalesce(x->>'can_review', 'null'));
  exception when others then insert into ab_result values ('06 accountant shift expenses list, no review', false, sqlerrm); end;

  -- WRITES / APPROVALS (must be refused with 42501)
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_masa_payments('name_safe', jsonb_build_object('safe_id', 999999, 'label', 'تجربة'));
    execute 'reset role';
    insert into ab_result values ('07 accountant Masa name_safe refused', false, 'NOT refused');
  exception when insufficient_privilege then insert into ab_result values ('07 accountant Masa name_safe refused', true, sqlerrm);
            when others then insert into ab_result values ('07 accountant Masa name_safe refused', false, 'other error: ' || sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_masa_net('classify', jsonb_build_object('account_name', 'تجربة', 'kind', 'ignore'));
    execute 'reset role';
    insert into ab_result values ('08 accountant Masa classify refused', false, 'NOT refused');
  exception when insufficient_privilege then insert into ab_result values ('08 accountant Masa classify refused', true, sqlerrm);
            when others then insert into ab_result values ('08 accountant Masa classify refused', false, 'other error: ' || sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_shift_expense('set_limits', jsonb_build_object('register_id', gen_random_uuid(), 'allowance', 1, 'max', 1));
    execute 'reset role';
    insert into ab_result values ('09 accountant shift-expense limits refused', false, 'NOT refused');
  exception when insufficient_privilege then insert into ab_result values ('09 accountant shift-expense limits refused', true, sqlerrm);
            when others then insert into ab_result values ('09 accountant shift-expense limits refused', false, 'other error: ' || sqlerrm); end;
  begin
    execute 'set local role authenticated';
    x := public.clinic_finance_shift_expense('review', jsonb_build_object('id', gen_random_uuid(), 'decision', 'approve'));
    execute 'reset role';
    insert into ab_result values ('10 accountant shift-expense review refused', false, 'NOT refused');
  exception when insufficient_privilege then insert into ab_result values ('10 accountant shift-expense review refused', true, sqlerrm);
            when others then insert into ab_result values ('10 accountant shift-expense review refused', false, 'other error: ' || sqlerrm); end;

  -- FINANCIAL MANAGER unchanged: still sees the review-only parts (admin role is not a plain role → no extra-role exclusion needed)
  select xr_a.user_id into fm from public.admins xr_a
   where xr_a.active and xr_a.role = 'financial_manager' and xr_a.user_id is not null order by xr_a.created_at, xr_a.id limit 1;
  if fm is null then insert into ab_result values ('11 financial manager unchanged', true, 'SKIP: no active financial_manager');
  else
    perform set_config('request.jwt.claims', jsonb_build_object('sub', fm, 'role', 'authenticated')::text, true);
    perform set_config('request.jwt.claim.sub', fm::text, true);
    begin
      execute 'set local role authenticated';
      s := public.clinic_finance_snapshot(f, t, 0);
      execute 'reset role';
      insert into ab_result values ('11 financial manager unchanged', coalesce((s->>'can_review')::boolean, false) and (s ? 'manual_batches')
        and jsonb_typeof(s->'audit') = 'array' and jsonb_typeof(s->'financial_reports') = 'object',
        'can_review ' || coalesce(s->>'can_review', 'null') || ', manual_batches ' || (s ? 'manual_batches')::text);
    exception when others then insert into ab_result values ('11 financial manager unchanged', false, sqlerrm); end;
  end if;
end $$;
select step, case when ok then 'PASS' else 'FAIL' end result, detail from ab_result order by step;
do $$ begin if exists (select 1 from ab_result where not ok) then raise exception 'accountant read-books live check failed'; end if; end $$;
rollback;
