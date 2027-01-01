-- LIVE dry-run of 20261228100000_card_payment_once.sql. Everything ROLLS BACK: no payment is made and the file is not touched. As postgres. Invented people and amounts.
-- All figures are compared with the balance found at the start, so no real figure is shown. It holds the finance day lock until its rollback: ONLY AFTER CLOSING.
begin;
set local lock_timeout = '5s';
set local statement_timeout = '60s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _b(k text primary key, b text not null) on commit drop;
insert into _b values ('before', (select string_agg(md5(pg_get_functiondef(p.oid)), ',' order by p.oid) from pg_proc p where p.prosrc like '%ec_partner_payments%'));
insert into _b values ('body', $ops$
-- >>> body >>>
do $$ begin
  if to_regprocedure('clinic_finance.ec_payment_in_file(uuid)') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.ec_partner_payments') is null or to_regprocedure('clinic_finance.ec_partner_file_balance()') is null then raise exception 'طبّق «مصروفات ومطالبات» الأول'; end if;
end $$;

-- the payment's own line, as read from the file (the code is the one ec_partner_move_posted queues)
create function clinic_finance.ec_payment_in_file(p_move uuid) returns boolean language sql stable security definer set search_path = pg_catalog, public as $$
  select exists (select 1 from clinic_finance.ec_source_rows s
    where s.source = 'sheet' and s.tab in ('tx', 'oe') and s.missing_since is null and s.payload->>'kind' = 'payment'
      and upper(btrim(s.payload->>'op_code')) = 'SSMPD-' || upper(left(replace(p_move::text, '-', ''), 10)))
$$;
revoke all on function clinic_finance.ec_payment_in_file(uuid) from public, anon, authenticated;

create function clinic_finance.ec_partner_move_check() returns trigger language plpgsql security definer set search_path = pg_catalog, public as $$
declare left_ numeric;
begin
  if new.status = 'approved' and old.status = 'pending' and exists (select 1 from clinic_finance.ec_partner_payments where move_id = new.id) then
    select z.file + z.extra - coalesce((select sum(m.amount) from clinic_finance.partner_moves m join clinic_finance.ec_partner_payments x on x.move_id = m.id
        where m.id <> new.id and m.status = 'approved' and not clinic_finance.ec_payment_in_file(m.id)), 0)
      into left_ from clinic_finance.ec_partner_file_balance() z;
    if new.amount > left_ then
      raise exception 'المبلغ بقى أكبر من رصيد الشريك في فايل الكروت (%). ارفض الطلب، ولو لسه فيه مستحق اعمل طلب جديد', round(left_, 2) using hint = 'balance_changed'; end if;
  end if;
  return new;
end $$;
revoke all on function clinic_finance.ec_partner_move_check() from public, anon, authenticated;
create trigger aa_ec_partner_move_check before update of status on clinic_finance.partner_moves for each row execute function clinic_finance.ec_partner_move_check();

do $$
declare f regprocedure; b text; n int; a constant text := 'not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = ''payment_row'' and o.ref_id = m.id and o.status = ''done'')'; z constant text := 'not clinic_finance.ec_payment_in_file(m.id)';
begin
  select count(*), min(p.oid::regprocedure::text) into n, b from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'ro_inner') and p.prosrc like '%ec_partner_payments%' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع (%)', n; end if;
  f := b::regprocedure; b := pg_get_functiondef(f);
  if (length(b) - length(replace(b, a, ''))) / length(a) <> 2 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع'; end if;
  execute replace(b, a, z);
end $$;
-- <<< body <<<
$ops$), ('undo', $ops$
-- >>> rollback >>>
do $$ begin
  if to_regprocedure('clinic_finance.ec_payment_in_file(uuid)') is null then raise exception 'الملف ده مش متطبق'; end if;
end $$;
do $$
declare f regprocedure; b text; n int; a constant text := 'not clinic_finance.ec_payment_in_file(m.id)'; z constant text := 'not exists (select 1 from clinic_finance.ec_sheet_outbox o where o.op = ''payment_row'' and o.ref_id = m.id and o.status = ''done'')';
begin
  select count(*), min(p.oid::regprocedure::text) into n, b from pg_proc p join pg_namespace s on s.oid = p.pronamespace
   where s.nspname in ('public', 'ro_inner') and p.prosrc like '%ec_partner_payments%' and position(a in p.prosrc) > 0;
  if n <> 1 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع (%)', n; end if;
  f := b::regprocedure; b := pg_get_functiondef(f);
  if (length(b) - length(replace(b, a, ''))) / length(a) <> 2 then raise exception 'شاشة «مصروفات ومطالبات» على السيرفر مختلفة عن المتوقع'; end if;
  execute replace(b, a, z);
end $$;
drop trigger aa_ec_partner_move_check on clinic_finance.partner_moves;
drop function clinic_finance.ec_partner_move_check();
drop function clinic_finance.ec_payment_in_file(uuid);
-- <<< rollback <<<
$ops$);
create temp table _acl on commit drop as select p.oid, array(select x::text from unnest(p.proacl) x order by 1) a from pg_proc p where p.prosrc like '%ec_partner_payments%';
create function pg_temp.rpc(p_who uuid, p_fn text, p_action text, p jsonb) returns jsonb language plpgsql as $f$
declare u text; v jsonb; m text; h text; home text := current_user; begin
  select user_id::text into u from public.admins where id = p_who;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true), set_config('request.jwt.claim.sub', u, true), set_config('role', 'authenticated', true);
  begin
    if p_fn = 'partner' then v := public.clinic_finance_partner(p_action, p); else v := public.clinic_finance_expenses_claims(p_action, p); end if;
  exception when others then get stacked diagnostics m = message_text, h = pg_exception_hint; v := jsonb_build_object('error', left(m, 300), 'hint', h); end;
  perform set_config('role', home, true), set_config('request.jwt.claims', '', true), set_config('request.jwt.claim.sub', '', true);
  return coalesce(v, '{}'::jsonb);
end $f$;
create function pg_temp.row_(p_kind text, p_amount numeric, p_code text) returns uuid language sql as $f$
  insert into clinic_finance.ec_source_rows(source, tab, row_key, payload, payload_hash)
  values ('sheet', 'tx', 'cpo-' || gen_random_uuid(), jsonb_build_object('date', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM-DD'), 'month', to_char(now() at time zone 'Africa/Cairo', 'YYYY-MM'),
    'kind', p_kind, 'amount', p_amount, 'vendor', 'Facebook', 'op_code', p_code, 'card_last4', '0001'), 'cpo') returning id $f$;

do $$
declare res jsonb := '[]'; at text := 'people'; home text := current_user; who uuid[] := '{}'; u uuid; g uuid; i int; base numeric; v jsonb; w jsonb; a uuid; c uuid; r1 uuid; e0 int; mv uuid; sp boolean;
  ec constant text := 'ec'; code text;
begin
begin
  for i in 1..2 loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at) values (u, 'authenticated', 'authenticated', 'cpo-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active) values (u, 'cpo-' || left(u::text, 8) || '@invalid.test', 'تجربة سداد ' || i || ' (rollback)', 'financial_manager', true) returning id into g;
    who := who || g;
    insert into public.admin_module_permissions(admin_id, module_key, can_view, can_create, can_update, can_delete) values (g, 'accounting', true, true, true, false) on conflict do nothing;
    insert into public.admin_branches(admin_id, branch_id) values (g, public.default_branch_id()) on conflict do nothing;
    insert into public.admin_active_branch(admin_id, branch_id) values (g, public.default_branch_id()) on conflict (admin_id) do update set branch_id = excluded.branch_id;
  end loop;

  at := 'the hole before the fix';
  v := pg_temp.rpc(who[1], ec, 'overview', '{}'); if v ? 'error' then raise exception 'load: %', v->>'error'; end if;
  base := (v->'partner'->>'balance')::numeric; r1 := pg_temp.row_('charge', 1000 + greatest(0, -base), 'CPO1');
  base := (pg_temp.rpc(who[1], ec, 'overview', '{}')->'partner'->>'balance')::numeric - 1000;   -- the balance without the invented 1000
  begin
    v := pg_temp.rpc(who[1], ec, 'pay_partner', jsonb_build_object('amount', 1000 + base, 'method', 'bank', 'reference', 'CPO-0', 'token', gen_random_uuid())); a := nullif(v->>'id', '')::uuid;
    w := pg_temp.rpc(who[2], 'partner', 'review', jsonb_build_object('id', a, 'ok', true));
    update clinic_finance.ec_sheet_outbox set status = 'done', done_at = now() where op = 'payment_row' and ref_id = a;
    v := pg_temp.rpc(who[1], ec, 'pay_partner', jsonb_build_object('amount', 1000 + base, 'method', 'bank', 'reference', 'CPO-0', 'token', gen_random_uuid()));
    res := res || jsonb_build_array(jsonb_build_array('1 BEFORE the fix: paid, written, not read back - the same amount is accepted a second time (the fault)', v->>'status' = 'pending' and w->>'status' = 'approved', coalesce(v->>'error', w->>'error', 'accepted twice')));
    raise exception using errcode = 'P0999';
  exception when sqlstate 'P0999' then null; end;
  select b into code from _b where k = 'body'; execute code;

  at := 'pay once';
  v := pg_temp.rpc(who[1], ec, 'pay_partner', jsonb_build_object('amount', 1000 + base, 'method', 'bank', 'reference', 'CPO-1', 'token', gen_random_uuid())); a := nullif(v->>'id', '')::uuid;
  w := pg_temp.rpc(who[2], 'partner', 'review', jsonb_build_object('id', a, 'ok', true));
  v := pg_temp.rpc(who[1], ec, 'overview', '{}');
  res := res || jsonb_build_array(jsonb_build_array('2 asked by one, approved by another: paid, nothing left', w->>'status' = 'approved' and (v->'partner'->>'balance')::numeric = 0, coalesce(w->>'error', w->>'status')));

  at := 'written, not read back';
  update clinic_finance.ec_sheet_outbox set status = 'done', done_at = now() where op = 'payment_row' and ref_id = a;
  v := pg_temp.rpc(who[1], ec, 'overview', '{}');
  w := pg_temp.rpc(who[1], ec, 'pay_partner', jsonb_build_object('amount', 1, 'method', 'bank', 'reference', 'CPO-2', 'token', gen_random_uuid()));
  res := res || jsonb_build_array(jsonb_build_array('3 the line is written but not read back: still nothing owed, and another payment is refused', (v->'partner'->>'balance')::numeric = 0 and w->>'error' like 'المبلغ أكبر من رصيد%', coalesce(w->>'error', 'ACCEPTED')));

  at := 'read back';
  code := 'SSMPD-' || upper(left(replace(a::text, '-', ''), 10));
  res := res || jsonb_build_array(jsonb_build_array('4 the code looked for is the code queued for the file', (select payload->>'code' = code from clinic_finance.ec_sheet_outbox where op = 'payment_row' and ref_id = a), ''));
  c := pg_temp.row_('payment', 1000 + base, code);
  v := pg_temp.rpc(who[1], ec, 'overview', '{}');
  res := res || jsonb_build_array(jsonb_build_array('5 read back: counted once, still nothing owed', (v->'partner'->>'balance')::numeric = 0, ''));

  at := 'approval';
  r1 := pg_temp.row_('charge', 600, 'CPO2');
  v := pg_temp.rpc(who[1], ec, 'pay_partner', jsonb_build_object('amount', 600, 'method', 'bank', 'reference', 'CPO-3', 'token', gen_random_uuid())); a := nullif(v->>'id', '')::uuid;
  if a is null then raise exception 'second request: %', v->>'error'; end if;
  update clinic_finance.ec_source_rows set missing_since = now() where id = r1;
  select count(*) into e0 from clinic_finance.entries;
  v := pg_temp.rpc(who[2], 'partner', 'review', jsonb_build_object('id', a, 'ok', true)); w := pg_temp.rpc(who[2], ec, 'pay_partner_review', jsonb_build_object('id', a, 'ok', true));
  res := res || jsonb_build_array(jsonb_build_array('6 the purchase left the file after the request: approval refused from both screens, nothing posted, the request still waits',
    v->>'hint' = 'balance_changed' and w->>'hint' = 'balance_changed' and e0 = (select count(*) from clinic_finance.entries) and (select status from clinic_finance.partner_moves where id = a) = 'pending', v->>'hint'));
  update clinic_finance.ec_source_rows set missing_since = null where id = r1;
  begin
    v := pg_temp.rpc(who[2], ec, 'pay_partner_review', jsonb_build_object('id', a, 'ok', true));
    res := res || jsonb_build_array(jsonb_build_array('7 the purchase is back: the same request is approved', v->>'status' = 'approved', coalesce(v->>'error', '')));
    raise exception using errcode = 'P0999';
  exception when sqlstate 'P0999' then null; end;
  update clinic_finance.ec_source_rows set missing_since = now() where id = r1;
  v := pg_temp.rpc(who[2], ec, 'pay_partner_review', jsonb_build_object('id', a, 'ok', false, 'note', 'تجربة رفض'));
  res := res || jsonb_build_array(jsonb_build_array('8 refusing is always possible', v->>'status' = 'rejected', coalesce(v->>'error', '')));

  at := 'the partner screen';
  insert into clinic_finance.partner_moves(partner_id, kind, amount, method, reason, created_by, token) select id, 'withdrawal', 50, 'bank', 'تجربة مش كروت', who[1], gen_random_uuid() from clinic_finance.partners where account = '3312' returning id into mv;
  v := pg_temp.rpc(who[2], 'partner', 'review', jsonb_build_object('id', mv, 'ok', true));
  res := res || jsonb_build_array(jsonb_build_array('9 a payment of «حساب الشريك» that is not for the cards: as before', v->>'status' = 'approved', coalesce(v->>'error', '')));
  res := res || jsonb_build_array(jsonb_build_array('10 every invented entry balances', not exists (select 1 from clinic_finance.entries e join clinic_finance.lines l on l.entry_id = e.id where e.created_by = any(who) group by e.id having sum(l.debit) <> sum(l.credit)), ''));

  at := 'rollback';
  select b into code from _b where k = 'undo'; execute code;
  res := res || jsonb_build_array(jsonb_build_array('11 the rollback restores every function and right exactly',
    (select b from _b where k = 'before') = (select string_agg(md5(pg_get_functiondef(p.oid)), ',' order by p.oid) from pg_proc p where p.prosrc like '%ec_partner_payments%')
    and not exists (select 1 from _acl q left join pg_proc p on p.oid = q.oid where p.oid is null or q.a is distinct from array(select x::text from unnest(p.proacl) x order by 1))
    and to_regprocedure('clinic_finance.ec_partner_move_check()') is null, ''));
exception when others then
  perform set_config('role', home, true);
  res := res || jsonb_build_array(jsonb_build_array('XX stopped at: ' || at, false, sqlstate || ' ' || sqlerrm));
end;
  insert into _r(step, ok, detail) select z.x->>0, coalesce((z.x->>1)::boolean, false), z.x->>2 from jsonb_array_elements(res) with ordinality z(x, o) order by o;
end $$;
select n, ok, step, detail from _r union all select 99, bool_and(ok is true) and count(*) = 11, 'ALL', count(*)::text from _r order by n;
rollback;
