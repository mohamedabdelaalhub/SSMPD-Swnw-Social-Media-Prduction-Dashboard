-- Live dry-run of 20261218120000_shift_reminder_handed — ONE transaction ending in ROLLBACK (nothing kept, no shift touched).
-- Checks: one place patched + body saved; the function still answers for a plain RECEPTION account (docs/LIVE-TESTS.md snippet) without
-- an error; how many open reception shifts sit on an already-ended finance shift (the Mazen case) — they now get 'handed' / 'hidden'
-- instead of «اقفل ورديتك». Output: one table + «999 all checks».
begin;
set local statement_timeout = '60s';
create temp table sr_res(n serial, chk text, ok boolean, detail text) on commit drop;
create temp table sr_ctx(k text primary key, v text) on commit drop;
do $pre$
declare cu uuid;
begin
  select xr_a.user_id into cu from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e where xr_e.admin_id = xr_a.id
                      and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at limit 1;
  insert into sr_ctx values ('cu', cu), ('def_md5', md5(pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure))),
    ('stuck', (select count(*) from clinic_reception.shifts sh join clinic_finance.shifts fs on fs.id = sh.finance_shift_id
                where sh.status = 'open' and (fs.ended_at is not null or fs.status <> 'open'))::text);
  insert into sr_res(chk, ok, detail) values ('00 fixture (plain reception account)', cu is not null, left(coalesce(cu::text, 'none'), 8));
end $pre$;

-- >>> body >>>

do $$ declare d text := pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure);
  a text := $a$select sh.opened_at into s from clinic_reception.shifts sh where sh.cashier_id = me and sh.status = 'open' order by sh.opened_at desc limit 1;
  if found then$a$;
begin
  if to_regclass('clinic_reception.shift_reminder_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 'سطر الوردية في clinic_reception_shift_reminder اتغيّر (md5 %)', md5(d); end if;
end $$;

create table clinic_reception.shift_reminder_saved_defs(name text primary key, def text not null);
alter table clinic_reception.shift_reminder_saved_defs enable row level security;
revoke all on clinic_reception.shift_reminder_saved_defs from public, anon, authenticated;
insert into clinic_reception.shift_reminder_saved_defs values ('clinic_reception_shift_reminder', pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure));

do $$ declare d text := pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure);
  a text := $a$select sh.opened_at into s from clinic_reception.shifts sh where sh.cashier_id = me and sh.status = 'open' order by sh.opened_at desc limit 1;
  if found then$a$;
  b text := $b$select sh.opened_at, sh.finance_shift_id into s from clinic_reception.shifts sh where sh.cashier_id = me and sh.status = 'open' order by sh.opened_at desc limit 1;
  if found and s.finance_shift_id is not null and exists (select 1 from clinic_finance.shifts fs where fs.id = s.finance_shift_id and (fs.ended_at is not null or fs.status <> 'open')) then
    -- handed over (owner rule «اللي سلّم ما يتسألش تاني»): only «مستنية استلام …» while the receiver hasn't confirmed, then nothing
    return coalesce(
      (select jsonb_build_object('show', false, 'state', 'handed', 'receiver', coalesce(a2.name, 'زميلك'), 'amount', h.amount, 'at', h.created_at)
         from clinic_finance.peer_handovers h join clinic_finance.shifts t on t.id = h.to_shift left join public.admins a2 on a2.id = t.cashier_id
        where h.from_shift = s.finance_shift_id and h.status = 'pending' order by h.created_at desc limit 1),
      (select jsonb_build_object('show', false, 'state', 'handed', 'receiver', 'الخزينة الرئيسية', 'amount', tt.amount, 'at', tt.created_at)
         from clinic_finance.treasury_transfers tt where tt.from_shift = s.finance_shift_id and tt.status = 'pending' order by tt.created_at desc limit 1),
      jsonb_build_object('show', false, 'state', 'hidden', 'why', 'handed'));
  end if;
  if found then$b$;
begin
  execute replace(d, a, b);
end $$;

-- <<< body <<<

do $chk$
declare cu uuid := (select v from sr_ctx where k = 'cu'); d text := pg_get_functiondef('public.clinic_reception_shift_reminder()'::regprocedure); r jsonb; e text;
begin
  insert into sr_res(chk, ok, detail) values ('01 one place patched, previous body saved',
    (length(d) - length(replace(d, '''handed''', ''))) / length('''handed''') = 3
    and (select md5(def) from clinic_reception.shift_reminder_saved_defs where name = 'clinic_reception_shift_reminder') = (select v from sr_ctx where k = 'def_md5'), md5(d));
  perform set_config('request.jwt.claims', jsonb_build_object('sub', cu, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', cu::text, true);
  perform set_config('role', 'authenticated', true);
  begin r := public.clinic_reception_shift_reminder(); exception when others then e := left(sqlerrm, 140); end;
  perform set_config('role', 'postgres', true);
  insert into sr_res(chk, ok, detail) values ('02 a plain reception account still gets an answer', e is null and r ? 'state', coalesce(e, r->>'state'));
  insert into sr_res(chk, ok, detail) values ('03 (info) open reception shifts on an ended finance shift — now handed / hidden', true, (select v from sr_ctx where k = 'stuck'));
end $chk$;

insert into sr_res(chk, ok, detail) select '999 all checks', bool_and(ok), count(*) filter (where ok) || '/' || count(*) from sr_res;
select n, ok, chk, detail from sr_res order by n;
rollback;
