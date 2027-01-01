-- Live dry-run of 20261218170000_shift_handovers_list — ONE transaction ending in ROLLBACK (nothing kept, nothing written).
-- As a plain RECEPTION account (docs/LIVE-TESTS.md snippet): «my shifts» answers without an error; for the latest ended finance shift of
-- ANOTHER cashier it returns only {shift_id, ended, mine, pending_count} (no amounts); as a finance account the same shift comes with its
-- items and total line; the cashier's own shift never carries the expected amount / difference (blind count); anon has no execute. Output: one table + «999 all checks».
begin;
set local statement_timeout = '60s';
create temp table sh_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table sh_ctx(k text primary key, v text) on commit drop;
do $pre$
declare cu uuid; fu uuid; other uuid;
begin
  select xr_a.user_id into cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  select a.user_id into fu from public.admins a where a.active and a.user_id is not null and a.role in ('financial_manager','accountant') order by a.created_at limit 1;
  select fs.id into other from clinic_finance.shifts fs where not fs.is_main and fs.cashier_id <> (select id from public.admins where user_id = cu limit 1)
     and exists (select 1 from clinic_finance.peer_handovers h where h.from_shift = fs.id) order by fs.opened_at desc limit 1;
  insert into sh_ctx values ('cu', cu), ('fu', fu), ('other', other);
  insert into sh_res(chk, ok, detail) values ('00 fixture (plain reception + finance accounts; a colleague shift with handovers)', cu is not null and fu is not null and other is not null, left(coalesce(other::text, 'none'), 8));
end $pre$;

-- >>> body >>>
do $$ begin
  if to_regprocedure('public.clinic_reception_shift_handovers(uuid[])') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regclass('clinic_finance.peer_handovers') is null or to_regclass('clinic_finance.treasury_transfers') is null then raise exception 'جداول التسليم مش موجودة'; end if;
end $$;

create function public.clinic_reception_shift_handovers(p_shifts uuid[]) returns jsonb
language plpgsql stable security definer set search_path = pg_catalog, public as $$
declare me uuid := public.my_admin_id(); boss boolean; out jsonb := '[]'::jsonb; s record; items jsonb;
begin
  if me is null or not exists (select 1 from public.admins where id = me and active) then raise exception 'سجل الدخول تاني' using errcode = '42501'; end if;
  boss := public.has_role('super_admin') or public.has_role('general_manager') or public.has_role('financial_manager') or public.has_role('accountant');
  for s in select fs.id, fs.cashier_id, (fs.ended_at is not null or fs.status <> 'open') as ended, fs.status = 'reviewed' as reviewed
             from clinic_finance.shifts fs
            where (p_shifts is null and fs.cashier_id = me and fs.status <> 'reviewed' and not fs.is_main)
               or fs.id = any ((coalesce(p_shifts, '{}'::uuid[]))[1:60])
            order by fs.opened_at desc limit 60 loop
    select coalesce(jsonb_agg(x order by x->>'at'), '[]'::jsonb) into items from (
      select jsonb_build_object('kind', 'peer', 'id', h.id, 'amount', h.amount, 'at', h.created_at, 'status', h.status, 'end_of_shift', h.end_of_shift,
               'to', coalesce((select a.name from public.admins a where a.id = t.cashier_id), 'زميل'),
               'difference', nullif(to_jsonb(h)->>'difference', '')::numeric, 'expected', nullif(to_jsonb(h)->>'expected_amount', '')::numeric) x
        from clinic_finance.peer_handovers h join clinic_finance.shifts t on t.id = h.to_shift where h.from_shift = s.id
      union all
      select jsonb_build_object('kind', 'main', 'id', tt.id, 'amount', tt.amount, 'at', tt.created_at, 'status', tt.status, 'end_of_shift', false,
               'to', coalesce((select r.name from clinic_finance.registers r where r.id = tt.to_register), 'الخزينة الرئيسية'),
               'difference', nullif(to_jsonb(tt)->>'difference', '')::numeric, 'expected', nullif(to_jsonb(tt)->>'expected_amount', '')::numeric)
        from clinic_finance.treasury_transfers tt where tt.from_shift = s.id) q;
    -- blind count (owner 2026-12-18 «سيب العدّ الأعمى زي ما هو»): the cashier sees what was handed, never the expected amount or the
    -- difference while the shift is not reviewed — only finance / management do
    if not boss and s.cashier_id = me and not s.reviewed then
      select coalesce(jsonb_agg(i - 'difference' - 'expected'), '[]'::jsonb) into items from jsonb_array_elements(items) i;
    end if;
    out := out || jsonb_build_array(case when boss or s.cashier_id = me then jsonb_build_object(
        'shift_id', s.id, 'ended', s.ended, 'mine', s.cashier_id = me, 'items', items,
        'total', coalesce((select sum((i->>'amount')::numeric) from jsonb_array_elements(items) i where i->>'status' in ('pending', 'accepted', 'approved')), 0),
        'net_difference', case when boss or s.reviewed then coalesce((select sum((i->>'difference')::numeric) from jsonb_array_elements(items) i where i->>'status' in ('accepted', 'approved') and i->>'difference' is not null), 0) end,
        'pending', coalesce((select sum((i->>'amount')::numeric) from jsonb_array_elements(items) i where i->>'status' = 'pending'), 0),
        'pending_count', (select count(*) from jsonb_array_elements(items) i where i->>'status' = 'pending'))
      else jsonb_build_object('shift_id', s.id, 'ended', s.ended, 'mine', false,
        'pending_count', (select count(*) from jsonb_array_elements(items) i where i->>'status' = 'pending')) end);
  end loop;
  return out;
end $$;
revoke all on function public.clinic_reception_shift_handovers(uuid[]) from public, anon;
grant execute on function public.clinic_reception_shift_handovers(uuid[]) to authenticated;

-- <<< body <<<

create function pg_temp.sh_as(u uuid, a uuid[]) returns jsonb language plpgsql as $f$
declare r jsonb; begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform set_config('role', 'authenticated', true);
  r := public.clinic_reception_shift_handovers(a);
  perform set_config('role', 'postgres', true); return r;
exception when others then perform set_config('role', 'postgres', true); return jsonb_build_object('error', left(sqlerrm, 140)); end $f$;
do $chk$
declare cu uuid := (select v from sh_ctx where k = 'cu'); fu uuid := (select v from sh_ctx where k = 'fu'); other uuid := (select v from sh_ctx where k = 'other'); r jsonb;
begin
  r := pg_temp.sh_as(cu, null);
  insert into sh_res(chk, ok, detail) values ('01 plain reception: «my shifts» answers', jsonb_typeof(r) = 'array', left(r::text, 120));
  r := pg_temp.sh_as(cu, array[other]);
  insert into sh_res(chk, ok, detail) values ('02 a colleague''s shift → ended + count only, no amounts',
    jsonb_typeof(r) = 'array' and jsonb_array_length(r) = 1 and not (r->0 ? 'items') and not (r->0 ? 'total') and r->0 ? 'ended', left(r::text, 120));
  r := pg_temp.sh_as(fu, array[other]);
  insert into sh_res(chk, ok, detail) values ('03 finance account → items + total line',
    jsonb_typeof(r) = 'array' and r->0 ? 'items' and r->0 ? 'total' and r->0 ? 'net_difference' and jsonb_array_length(r->0->'items') > 0, left(r::text, 120));
  r := pg_temp.sh_as(cu, null);
  insert into sh_res(chk, ok, detail) values ('04 blind count: the cashier''s own shift has no expected / difference / net difference',
    not exists (select 1 from jsonb_array_elements(r) e where (e->>'net_difference') is not null
                or exists (select 1 from jsonb_array_elements(coalesce(e->'items', '[]'::jsonb)) i where i ? 'difference' or i ? 'expected')), left(r::text, 120));
  insert into sh_res(chk, ok, detail) values ('05 anon has no execute', not has_function_privilege('anon', 'public.clinic_reception_shift_handovers(uuid[])', 'execute'), '');
end $chk$;

insert into sh_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from sh_res;
select n, ok, chk, detail from sh_res order by n;
rollback;
