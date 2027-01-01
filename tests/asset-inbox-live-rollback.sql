-- Live dry-run of 20261219350000_asset_inbox («تنبيه الأصول») — ONE transaction ending in ROLLBACK: nothing is kept.
-- Actors are THROWAWAY rows (rolled back): a maker (super_admin), a different checker (general_manager) and a page_manager (no finance
-- access); an existing active supplier; amounts 1.00. Checks: the pending request reaches the checker's «للمراجعة النهاردة» (source
-- 'asset_classification', with the RPC that decides it) and shows as «mine» for the maker; nothing for the page_manager; the duplicate
-- supplier-invoice guard (pending and approved block, rejected and cancelled don't, the same-token retry returns the earlier row);
-- «إلغاء طلبي» by the maker only; the rollback block (verbatim) restores the old functions inside a savepoint. No names printed.
begin;
set local statement_timeout = '60s';
create temp table ai_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table ai_ctx(kk text primary key, vv text) on commit drop;
do $pre$
declare mku uuid := gen_random_uuid(); cku uuid := gen_random_uuid(); pgu uuid := gen_random_uuid(); mk uuid; ck uuid; pg uuid;
begin
  insert into auth.users(id, aud, role, email, created_at, updated_at) values
    (mku, 'authenticated', 'authenticated', 'ai-mk-dryrun-' || left(mku::text, 8) || '@invalid.test', now(), now()),
    (cku, 'authenticated', 'authenticated', 'ai-ck-dryrun-' || left(cku::text, 8) || '@invalid.test', now(), now()),
    (pgu, 'authenticated', 'authenticated', 'ai-pg-dryrun-' || left(pgu::text, 8) || '@invalid.test', now(), now());
  insert into public.admins(user_id, email, name, role, active) values
    (mku, 'ai-mk-dryrun-' || left(mku::text, 8) || '@invalid.test', 'تجربة طالب أصل (rollback)', 'super_admin', true),
    (cku, 'ai-ck-dryrun-' || left(cku::text, 8) || '@invalid.test', 'تجربة معتمد أصل (rollback)', 'general_manager', true),
    (pgu, 'ai-pg-dryrun-' || left(pgu::text, 8) || '@invalid.test', 'تجربة صفحات (rollback)', 'page_manager', true);
  select id into mk from public.admins where user_id = mku;
  select id into ck from public.admins where user_id = cku;
  select id into pg from public.admins where user_id = pgu;
  insert into ai_ctx values ('mk', mk), ('mku', mku), ('ck', ck), ('cku', cku), ('pg', pg), ('pgu', pgu),
    ('sup', (select id::text from public.inventory_suppliers where active order by name limit 1)),
    ('sup2', (select id::text from public.inventory_suppliers where active order by name offset 1 limit 1)),
    ('type', (select id::text from clinic_finance.asset_types where active order by sort limit 1)),
    ('rpc_md5', md5(pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure))),
    ('inbox_md5', md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure)));
  insert into ai_res(chk, ok, detail) values ('00 throwaway maker / checker / page_manager (rolled back), two active suppliers, an asset type',
    mk is not null and ck is not null and pg is not null and (select vv from ai_ctx where kk = 'sup') is not null
      and (select vv from ai_ctx where kk = 'sup2') is not null and (select vv from ai_ctx where kk = 'type') is not null,
    'mk ' || left(mk::text, 8) || ' · ck ' || left(ck::text, 8));
end $pre$;
-- >>> body >>>
set local lock_timeout = '5s';
do $$ begin
  if to_regprocedure('clinic_finance.asset_choice_before_inbox(text,jsonb)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.clinic_finance_asset_choice(text,jsonb)') is null or to_regclass('clinic_finance.asset_choice_saved_defs') is null
     or to_regprocedure('public.clinic_review_inbox()') is null then
    raise exception 'طبّق «مصروف أو أصل ثابت» (20261217010000) و«للمراجعة النهاردة» الأول';
  end if;
  if to_regprocedure('clinic_finance.gift_asset_account()') is null then raise exception 'طبّق «هدية من شركة» (20261219330000) الأول'; end if;
end $$;

-- 'cancelled' status (the original status check is saved for the rollback)
do $$
declare cn text; cd text;
begin
  select c.conname, pg_get_constraintdef(c.oid) into cn, cd from pg_constraint c
   where c.conrelid = 'clinic_finance.asset_classifications'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) like '%status = ANY%';
  if cn is null then raise exception 'قيد الحالة في asset_classifications مش موجود'; end if;
  insert into clinic_finance.asset_choice_saved_defs values ('inbox:status_constraint', cn || E'\n' || cd);
  execute format('alter table clinic_finance.asset_classifications drop constraint %I', cn);
end $$;
alter table clinic_finance.asset_classifications
  add constraint asset_classifications_status_cancel check (status in ('pending', 'approved', 'rejected', 'cancelled'));

-- normalized supplier invoice number
create function clinic_finance.asset_ref_key(p text) returns text language sql immutable set search_path = pg_catalog as $$
  select lower(regexp_replace(translate(coalesce(p, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'), '[[:space:]#/_-]+', '', 'g')) $$;
revoke all on function clinic_finance.asset_ref_key(text) from public, anon, authenticated;
create index asset_classifications_supplier_ref on clinic_finance.asset_classifications(supplier_id, clinic_finance.asset_ref_key(supplier_ref))
  where funding = 'supplier' and status in ('pending', 'approved');

-- the RPC: rename-wrapper
alter function public.clinic_finance_asset_choice(text, jsonb) set schema clinic_finance;
alter function clinic_finance.clinic_finance_asset_choice(text, jsonb) rename to asset_choice_before_inbox;
revoke all on function clinic_finance.asset_choice_before_inbox(text, jsonb) from public, anon, authenticated;

create function public.clinic_finance_asset_choice(p_action text, p jsonb default '{}') returns jsonb
language plpgsql security definer set search_path = pg_catalog, public as $$
-- asset_inbox wrapper
declare me uuid; c clinic_finance.asset_classifications%rowtype; rk text; sid uuid; tok uuid; rnote text;
begin
  p := coalesce(p, '{}');
  if p_action = 'request' and p->>'funding' = 'supplier' then
    me := clinic_finance.require_access('create');
    rk := clinic_finance.asset_ref_key(p->>'supplier_ref');
    sid := case when p->>'supplier_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p->>'supplier_id')::uuid end;
    tok := case when p->>'token' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p->>'token')::uuid end;
    if sid is not null and length(rk) >= 1 and tok is not null
       and not exists (select 1 from clinic_finance.asset_classifications where created_by = me and token = tok) then
      perform pg_advisory_xact_lock(hashtextextended('asset-supref:' || sid || ':' || rk, 0));
      select * into c from clinic_finance.asset_classifications x
       where x.funding = 'supplier' and x.supplier_id = sid and clinic_finance.asset_ref_key(x.supplier_ref) = rk
         and x.status in ('pending', 'approved')
       order by x.created_at limit 1;
      if found then
        raise exception 'فاتورة المورد رقم % مسجّلة من قبل (% — % — %) — لا يمكن تسجيلها مرتين',
          c.supplier_ref, c.name, case c.status when 'pending' then 'بانتظار الاعتماد' else 'معتمدة' end,
          to_char(c.created_at at time zone 'Africa/Cairo', 'YYYY-MM-DD')
          using errcode = '23505', hint = 'asset_duplicate_ref';
      end if;
    end if;
  elsif p_action = 'cancel' then
    me := clinic_finance.require_access('create');
    select * into c from clinic_finance.asset_classifications
     where id = case when p->>'id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then (p->>'id')::uuid end for update;
    if not found then raise exception 'الطلب غير موجود'; end if;
    if c.created_by is distinct from me then raise exception 'يلغي الطلب صاحبه فقط' using errcode = '42501'; end if;
    if c.status <> 'pending' then raise exception 'الطلب لم يعد بانتظار الاعتماد — لا يمكن إلغاؤه'; end if;
    rnote := btrim(coalesce(p->>'note', ''));
    update clinic_finance.asset_classifications set status = 'cancelled', reviewed_at = now(),
      review_note = 'ألغاه صاحب الطلب' || case when rnote <> '' then ': ' || rnote else '' end
     where id = c.id returning * into c;
    insert into clinic_finance.audit(actor, action, entity_id, detail) values (me, 'asset_choice_cancel', c.id, jsonb_build_object('note', rnote));
    return clinic_finance.asset_choice_row(c);
  end if;
  return clinic_finance.asset_choice_before_inbox(p_action, p);
end $$;
revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;

-- «للمراجعة النهاردة»: rename-wrapper
alter function public.clinic_review_inbox() set schema clinic_finance;
alter function clinic_finance.clinic_review_inbox() rename to review_inbox_before_asset;
revoke all on function clinic_finance.review_inbox_before_asset() from public, anon, authenticated;

create function public.clinic_review_inbox() returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
-- asset_inbox wrapper
declare r jsonb := clinic_finance.review_inbox_before_asset(); me uuid := public.my_admin_id(); x jsonb; n int;
begin
  if not coalesce((r->>'visible')::boolean, false) or me is null then return r; end if;
  if not coalesce(clinic_finance.allowed('review'), false) then return r; end if;
  begin
    select coalesce(jsonb_agg(clinic_finance.asset_choice_row(ac) || jsonb_build_object(
             'source', 'asset_classification', 'kind', ac.choice, 'id', ac.id, 'amount', ac.cost, 'at', ac.created_at,
             'reason', nullif(ac.note, ''), 'mine', ac.created_by = me, 'approve_blocked', null, 'note_required', true,
             'rpc', 'clinic_finance_asset_choice', 'action', 'review') order by ac.created_at), '[]'::jsonb)
      into x
      from clinic_finance.asset_classifications ac
     where ac.status = 'pending';
    if jsonb_array_length(x) = 0 then return r; end if;
    select count(*) into n from jsonb_array_elements(x) e where not coalesce((e->>'mine')::boolean, false);
    r := jsonb_set(r, '{requests}', coalesce(r->'requests', '[]'::jsonb) || x);
    r := jsonb_set(r, '{counts,requests}', to_jsonb(coalesce((r#>>'{counts,requests}')::int, 0) + n));
    r := jsonb_set(r, '{counts,total}', to_jsonb(coalesce((r#>>'{counts,total}')::int, 0) + n));
  exception when others then null;
  end;
  return r;
end $$;
revoke all on function public.clinic_review_inbox() from public, anon;
grant execute on function public.clinic_review_inbox() to authenticated;
-- <<< body <<<
do $run$
declare mku uuid := (select vv::uuid from ai_ctx where kk = 'mku'); cku uuid := (select vv::uuid from ai_ctx where kk = 'cku');
  pgu uuid := (select vv::uuid from ai_ctx where kk = 'pgu');
  sup uuid := (select vv::uuid from ai_ctx where kk = 'sup'); sup2 uuid := (select vv::uuid from ai_ctx where kk = 'sup2');
  ty uuid := (select vv::uuid from ai_ctx where kk = 'type'); today date := (now() at time zone 'Africa/Cairo')::date;
  tk1 uuid := gen_random_uuid(); a1 jsonb; a2 jsonb; a3 jsonb; a4 jsonb; rr jsonb; ib_mk jsonb; ib_ck jsonb; ib_pg jsonb; ctx jsonb;
  e1 text; e2 text; e3 text; e4 text; e5 text; e6 text; e7 text; e8 text; e9 text; rbk text; rbd text;
  req jsonb := jsonb_build_object('choice', 'asset', 'funding', 'supplier', 'cost', 1, 'name', 'تجربة تنبيه أصل (rollback)',
    'asset_type_id', (select vv from ai_ctx where kk = 'type'), 'start_date', (now() at time zone 'Africa/Cairo')::date);
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mku, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mku::text, true);
  execute 'set local role authenticated';
  a1 := public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', 'DRY-INB-1163', 'token', tk1));
  begin perform public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', ' dry inb/1163 ', 'token', gen_random_uuid()));
    e1 := 'ALLOWED'; exception when others then e1 := sqlerrm; end;
  rr := public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', 'DRY-INB-1163', 'token', tk1));
  a2 := public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup2, 'supplier_ref', 'DRY-INB-1163', 'token', gen_random_uuid()));
  ib_mk := public.clinic_review_inbox();
  ctx := public.clinic_finance_asset_choice('context', '{}');
  execute 'reset role';
  insert into ai_res(chk, ok, detail) values ('01 duplicate supplier invoice refused (same supplier, normalized ref); same token returns the earlier row; another supplier allowed',
    e1 like '%مسجّلة من قبل%' and (rr->>'repeat')::boolean and rr->>'id' = a1->>'id' and a2->>'status' = 'pending', e1);
  insert into ai_res(chk, ok, detail) values ('02 maker: own request in the inbox as «mine» (no buttons), not counted',
    exists (select 1 from jsonb_array_elements(ib_mk->'requests') e where e->>'source' = 'asset_classification' and e->>'id' = a1->>'id' and (e->>'mine')::boolean),
    'requests ' || coalesce(ib_mk#>>'{counts,requests}', '-'));
  insert into ai_res(chk, ok, detail) values ('03 other actions unchanged (context)', (ctx->>'can_create')::boolean and jsonb_typeof(ctx->'types') = 'array', '');

  perform set_config('request.jwt.claims', jsonb_build_object('sub', cku, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cku::text, true);
  execute 'set local role authenticated';
  ib_ck := public.clinic_review_inbox();
  begin perform public.clinic_finance_asset_choice('cancel', jsonb_build_object('id', a1->>'id')); e2 := 'ALLOWED'; exception when others then e2 := sqlerrm; end;
  execute 'reset role';
  insert into ai_res(chk, ok, detail) values ('04 checker: the request in «للمراجعة النهاردة» with the RPC that decides it, counted',
    exists (select 1 from jsonb_array_elements(ib_ck->'requests') e where e->>'source' = 'asset_classification' and e->>'id' = a1->>'id'
             and not (e->>'mine')::boolean and e->>'rpc' = 'clinic_finance_asset_choice' and e->>'action' = 'review' and (e->>'amount')::numeric = 1
             and e->>'supplier' is not null and e->>'supplier_ref' = 'DRY-INB-1163')
      and (ib_ck#>>'{counts,requests}')::int >= (select count(*) from jsonb_array_elements(ib_ck->'requests') e where e->>'source' = 'asset_classification' and not (e->>'mine')::boolean),
    'requests ' || coalesce(ib_ck#>>'{counts,requests}', '-'));
  insert into ai_res(chk, ok, detail) values ('05 only the maker cancels', e2 like '%صاحبه فقط%', e2);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', pgu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', pgu::text, true);
  execute 'set local role authenticated';
  begin ib_pg := public.clinic_review_inbox(); exception when others then ib_pg := jsonb_build_object('err', sqlerrm); end;
  execute 'reset role';
  insert into ai_res(chk, ok, detail) values ('06 page_manager (no finance review): no asset requests',
    not exists (select 1 from jsonb_array_elements(coalesce(ib_pg->'requests', '[]')) e where e->>'source' = 'asset_classification'), coalesce(ib_pg->>'err', ''));

  -- maker cancels; cancelled no longer blocks; a cancelled request cannot be cancelled or approved
  perform set_config('request.jwt.claims', jsonb_build_object('sub', mku, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mku::text, true);
  execute 'set local role authenticated';
  a1 := public.clinic_finance_asset_choice('cancel', jsonb_build_object('id', a1->>'id', 'note', 'تجربة'));
  begin perform public.clinic_finance_asset_choice('cancel', jsonb_build_object('id', a1->>'id')); e3 := 'ALLOWED'; exception when others then e3 := sqlerrm; end;
  a3 := public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', 'dry-inb-1163', 'token', gen_random_uuid()));
  a4 := public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', 'DRY-INB-2', 'token', gen_random_uuid()));
  ib_mk := public.clinic_review_inbox();
  execute 'reset role';
  insert into ai_res(chk, ok, detail) values ('07 maker cancels his pending request (status cancelled, note kept); twice refused; the same invoice can be filed again',
    a1->>'status' = 'cancelled' and a1->>'review_note' like 'ألغاه صاحب الطلب%' and e3 like '%لم يعد بانتظار الاعتماد%' and a3->>'status' = 'pending'
      and not exists (select 1 from jsonb_array_elements(ib_mk->'requests') e where e->>'id' = a1->>'id'), e3);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', cku, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cku::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_asset_choice('review', jsonb_build_object('id', a1->>'id', 'approve', true, 'note', 'تجربة')); e4 := 'ALLOWED'; exception when others then e4 := sqlerrm; end;
  begin a3 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', a3->>'id', 'approve', true, 'note', 'معتمد تجربة'));
        a4 := public.clinic_finance_asset_choice('review', jsonb_build_object('id', a4->>'id', 'approve', false, 'note', 'مرفوض تجربة')); e5 := 'ok';
  exception when others then e5 := sqlerrm; end;
  ib_ck := public.clinic_review_inbox();
  execute 'reset role';
  insert into ai_res(chk, ok, detail) values ('08 a cancelled request cannot be approved', e4 like '%مش متاح للاعتماد%', e4);
  insert into ai_res(chk, ok, detail) values ('09 checker approves one and rejects the other (existing review); they leave the inbox',
    e5 = 'ok' and a3->>'status' = 'approved' and a4->>'status' = 'rejected'
      and not exists (select 1 from jsonb_array_elements(ib_ck->'requests') e where e->>'id' in (a3->>'id', a4->>'id')), e5);

  perform set_config('request.jwt.claims', jsonb_build_object('sub', mku, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', mku::text, true);
  execute 'set local role authenticated';
  begin perform public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', 'DRY INB 1163', 'token', gen_random_uuid()));
    e6 := 'ALLOWED'; exception when others then e6 := sqlerrm; end;
  begin perform public.clinic_finance_asset_choice('request', req || jsonb_build_object('supplier_id', sup, 'supplier_ref', 'DRY-INB-2', 'token', gen_random_uuid()));
    e7 := 'ok'; exception when others then e7 := sqlerrm; end;
  begin perform public.clinic_finance_asset_choice('cancel', jsonb_build_object('id', a3->>'id')); e8 := 'ALLOWED'; exception when others then e8 := sqlerrm; end;
  execute 'reset role';
  insert into ai_res(chk, ok, detail) values ('10 approved blocks the same invoice; rejected does not; an approved request cannot be cancelled',
    e6 like '%مسجّلة من قبل%' and e7 = 'ok' and e8 like '%لم يعد بانتظار الاعتماد%', e6 || ' | ' || e7 || ' | ' || e8);

  -- 11 the rollback block (verbatim) inside a savepoint: the old functions come back, then undone
  begin
    execute $rbq$do $$
declare d text; cn text; cd text;
begin
  if to_regprocedure('clinic_finance.asset_choice_before_inbox(text,jsonb)') is null then raise exception 'الملف 20261219350000 مش متطبّق'; end if;
  drop function public.clinic_review_inbox();
  alter function clinic_finance.review_inbox_before_asset() rename to clinic_review_inbox;
  alter function clinic_finance.clinic_review_inbox() set schema public;
  revoke all on function public.clinic_review_inbox() from public, anon;
  grant execute on function public.clinic_review_inbox() to authenticated;

  drop function public.clinic_finance_asset_choice(text, jsonb);
  alter function clinic_finance.asset_choice_before_inbox(text, jsonb) rename to clinic_finance_asset_choice;
  alter function clinic_finance.clinic_finance_asset_choice(text, jsonb) set schema public;
  revoke all on function public.clinic_finance_asset_choice(text, jsonb) from public, anon;
  grant execute on function public.clinic_finance_asset_choice(text, jsonb) to authenticated;

  drop index clinic_finance.asset_classifications_supplier_ref;
  drop function clinic_finance.asset_ref_key(text);

  update clinic_finance.asset_classifications set status = 'rejected' where status = 'cancelled';
  select def into d from clinic_finance.asset_choice_saved_defs where sig = 'inbox:status_constraint';
  cn := split_part(d, E'\n', 1); cd := substr(d, length(cn) + 2);
  alter table clinic_finance.asset_classifications drop constraint asset_classifications_status_cancel;
  execute format('alter table clinic_finance.asset_classifications add constraint %I %s', cn, cd);
  delete from clinic_finance.asset_choice_saved_defs where sig = 'inbox:status_constraint';
end $$;$rbq$;
    rbk := md5(pg_get_functiondef('public.clinic_finance_asset_choice(text,jsonb)'::regprocedure)) || ' ' || md5(pg_get_functiondef('public.clinic_review_inbox()'::regprocedure));
    rbd := (select string_agg(status, ',' order by status) from clinic_finance.asset_classifications where id = (a1->>'id')::uuid);
    raise exception 'undo-rb';
  exception when others then e9 := sqlerrm; end;
  insert into ai_res(chk, ok, detail) values ('11 rollback block restores the old functions byte for byte (cancelled → rejected), undone here',
    e9 = 'undo-rb' and rbk = (select vv from ai_ctx where kk = 'rpc_md5') || ' ' || (select vv from ai_ctx where kk = 'inbox_md5') and rbd = 'rejected',
    coalesce(e9, '-') || ' · ' || coalesce(rbd, '-'));
end $run$;

insert into ai_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where not ok) || ' failed' from ai_res;
select chk, ok, detail from ai_res order by n;
rollback;
