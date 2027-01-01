-- LIVE DRY-RUN of 20261222090000_no_shift_payment_one_shift.sql — ONE transaction ending in ROLLBACK: nothing kept.
-- As postgres with THROWAWAY actors (su super_admin, ca reception cashier — @invalid.test). Two overlapping throwaway finance shifts
-- (A older, B newer) are opened on an idle real collection drawer under its own cashier (the drawer guard) and handed to «ca»; one
-- no-shift wallet payment (with its throwaway proof row) and, when live allows it, one drawer cash payment on a throwaway reception
-- shift of B. No patient name is printed. Failures sort first.
-- 01 before: the wallet payment twice for the cashier · 02 after: once · 03 shift A alone: had it, now not · 04 shift B alone: output
-- unchanged · 05 drawer payment: once before and after · 06 «حركات اليوم» (if the payment could be tied to an invoice): twice → once ·
-- 07 the rollback block (verbatim) restores both bodies (md5) and drops the helper.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '20s';
create temp table nsp_res(chk text, ok boolean, detail text) on commit drop;
create temp table nsp_ctx(kk text primary key, vv text) on commit drop;
create function pg_temp.nsp(k text) returns text language sql as $f$ select vv from nsp_ctx where kk = k $f$;
create function pg_temp.nsp_as(k text, q text) returns jsonb language plpgsql as $f$
declare u text := (select vv from nsp_ctx where kk = k); v jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', u, true);
  execute 'set local role authenticated';
  begin execute q into v; exception when others then v := jsonb_build_object('error', left(sqlerrm, 200)); end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  return v;
end $f$;
-- how many times a text occurs in a jsonb answer (an error answer counts -1)
create function pg_temp.nsp_n(v jsonb, t text) returns int language sql as $f$
  select case when v ? 'error' then -1 else (length(v::text) - length(replace(v::text, t, ''))) / length(t) end $f$;
do $pre$
declare u uuid; a uuid; k text; src clinic_finance.registers%rowtype; sa uuid; sb uuid; w uuid; pt uuid; ref text := 'NSP-DRY-' || left(gen_random_uuid()::text, 8);
  pid uuid; rr uuid; rs uuid; pd uuid; inv uuid; msg text;
begin
  foreach k in array array['su', 'ca'] loop
    u := gen_random_uuid();
    insert into auth.users(id, aud, role, email, created_at, updated_at)
      values (u, 'authenticated', 'authenticated', 'nsp-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', now(), now());
    insert into public.admins(user_id, email, name, role, active)
      values (u, 'nsp-' || k || '-dryrun-' || left(u::text, 8) || '@invalid.test', 'تجربة (rollback) ' || k,
              case k when 'su' then 'super_admin' else 'reception' end, true) returning id into a;
    insert into nsp_ctx values (k, u), (k || '_a', a);
  end loop;
  select * into src from clinic_finance.registers r where r.treasury_kind = 'collection' and r.assigned_to is not null
     and exists (select 1 from public.admins x where x.id = r.assigned_to and x.active)
     and not exists (select 1 from clinic_finance.shifts x where (x.cashier_id = r.assigned_to or x.register_id = r.id) and x.status = 'open' and x.ended_at is null and not x.is_main)
   order by r.name limit 1;
  if src.id is null then raise exception 'مفيش خزينة تحصيل مسؤولها فاضي للتجربة'; end if;
  -- A (older): opened under the drawer's cashier (the guard), handed to «ca», marked ended so the drawer can hold B too
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (src.id, src.assigned_to, gen_random_uuid(), 0) returning id into sa;
  update clinic_finance.shifts set cashier_id = pg_temp.nsp('ca_a')::uuid, opened_at = now() - interval '3 hours', ended_at = now() where id = sa;
  insert into clinic_finance.shifts(register_id, cashier_id, token, opening_book) values (src.id, src.assigned_to, gen_random_uuid(), 0) returning id into sb;
  update clinic_finance.shifts set cashier_id = pg_temp.nsp('ca_a')::uuid, opened_at = now() - interval '2 hours' where id = sb;
  select id into w from clinic_reception.workspaces where mode = 'live' order by id limit 1;
  if w is null then raise exception 'no live reception workspace'; end if;
  select p.id into pt from clinic_reception.patients p where p.workspace_id = w order by p.id limit 1;
  insert into clinic_reception.payment_proofs(workspace_id, admin_id, reference, path) values (w, pg_temp.nsp('ca_a')::uuid, ref, 'dry-run/' || ref || '.jpg');
  insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by, created_at)
    values (w, pt, 'wallet', null, 50, ref, pg_temp.nsp('ca_a')::uuid, now() - interval '1 hour') returning id into pid;
  insert into nsp_ctx values ('A', sa), ('B', sb), ('w', w), ('pid', pid), ('ref', ref), ('from', (current_date - 1)::text), ('to', current_date::text);
  -- optional: a drawer cash payment on a throwaway reception shift of B
  begin
    select id into rr from clinic_reception.registers where workspace_id = w order by id limit 1;
    insert into clinic_reception.shifts(workspace_id, register_id, cashier_id, finance_shift_id) values (w, rr, pg_temp.nsp('ca_a')::uuid, sb) returning id into rs;
    insert into clinic_reception.payments(workspace_id, patient_id, method, shift_id, amount, reference, created_by)
      values (w, pt, 'cash', rs, 70, ref || '-C', pg_temp.nsp('ca_a')::uuid) returning id into pd;
    insert into nsp_ctx values ('pd', pd);
  exception when others then get stacked diagnostics msg = message_text; insert into nsp_ctx values ('pd_skip', left(msg, 200));
  end;
  -- optional: tie the wallet payment to an invoice so «حركات اليوم» lists it
  begin
    select i.id into inv from clinic_reception.invoices i where i.workspace_id = w and i.visit_id is not null order by i.created_at desc limit 1;
    insert into clinic_reception.allocations(workspace_id, invoice_id, payment_id, source, amount) values (w, inv, pid, 'payment', 50);
    insert into nsp_ctx values ('alloc', 'ok');
  exception when others then get stacked diagnostics msg = message_text; insert into nsp_ctx values ('alloc_skip', left(msg, 200));
  end;
end $pre$;
create temp table nsp_out(kk text primary key, v jsonb) on commit drop;
create function pg_temp.nsp_snap(tag text) returns void language plpgsql as $f$
begin
  insert into nsp_out values
    (tag || '_all', pg_temp.nsp_as('su', format('select public.clinic_finance_shift_movements(p_from => %L::date, p_to => %L::date, p_cashier => %L::uuid)', pg_temp.nsp('from'), pg_temp.nsp('to'), pg_temp.nsp('ca_a')))),
    (tag || '_A', pg_temp.nsp_as('su', format('select public.clinic_finance_shift_movements(p_shift => %L::uuid)', pg_temp.nsp('A')))),
    (tag || '_B', pg_temp.nsp_as('su', format('select public.clinic_finance_shift_movements(p_shift => %L::uuid)', pg_temp.nsp('B')))),
    (tag || '_day', pg_temp.nsp_as('su', format('select public.clinic_finance_day_movements(p_from => %L::date, p_to => %L::date, p_cashier => %L::uuid)', pg_temp.nsp('from'), pg_temp.nsp('to'), pg_temp.nsp('ca_a'))));
end $f$;
select pg_temp.nsp_snap('before');
-- >>> body >>>
set local lock_timeout = '5s';

create function clinic_finance.no_shift_payment_shift(p_cashier uuid, p_at timestamptz) returns uuid
language sql stable security definer set search_path = pg_catalog, public as $$
  select fs.id from clinic_finance.shifts fs
   where fs.cashier_id = p_cashier and p_at between fs.opened_at and coalesce(fs.closed_at, now())
   order by coalesce(fs.is_main, false), fs.opened_at desc, fs.id desc
   limit 1 $$;
revoke all on function clinic_finance.no_shift_payment_shift(uuid, timestamptz) from public, anon, authenticated;

do $mig$
declare p record; fn regprocedure; src text; def text; n int;
begin
  for p in select * from (values
      ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '51fd3390384aaf25cc4c8299004ad0cf',
       'join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at),',
       'join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at and f.id = clinic_finance.no_shift_payment_shift(rp.created_by, rp.created_at)),'),
      ('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)', 'e2cda9ef6fd3a3409ddd2bd3036ceac1',
       'join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at),',
       'join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at and f.id = clinic_finance.no_shift_payment_shift(rp.created_by, rp.created_at)),')
    ) as t(sig, want, old_line, new_line)
  loop
    fn := to_regprocedure(p.sig);
    if fn is null then raise exception 'الدالة % مش موجودة', p.sig; end if;
    select prosrc into src from pg_proc where oid = fn;
    if md5(src) <> p.want then raise exception 'نص % اتغيّر (md5 % بدل %) — مش هنعدّل', p.sig, md5(src), p.want; end if;
    n := (length(src) - length(replace(src, p.old_line, ''))) / length(p.old_line);
    if n <> 1 then raise exception 'السطر المستهدف في % موجود % مرة', p.sig, n; end if;
    def := pg_get_functiondef(fn);
    if (length(def) - length(replace(def, p.old_line, ''))) / length(p.old_line) <> 1 then raise exception 'تعريف % غير متوقع', p.sig; end if;
    execute replace(def, p.old_line, p.new_line);
    if (select md5(prosrc) from pg_proc where oid = fn) <> md5(replace(src, p.old_line, p.new_line)) then
      raise exception 'تعديل % مش زي المتوقع', p.sig; end if;
    raise notice '% patched: % -> %', p.sig, md5(src), (select md5(prosrc) from pg_proc where oid = fn);
  end loop;
end $mig$;

notify pgrst, 'reload schema';
-- <<< body <<<
select pg_temp.nsp_snap('after');
do $chk$
declare pid text := pg_temp.nsp('pid'); ref text := pg_temp.nsp('ref'); pd text := pg_temp.nsp('pd');
  o jsonb; b jsonb; e text;
begin
  select v into b from nsp_out where kk = 'before_all'; select v into o from nsp_out where kk = 'after_all';
  insert into nsp_res values ('01 before: wallet payment twice for the cashier', pg_temp.nsp_n(b, pid) = 2, 'count ' || pg_temp.nsp_n(b, pid) || coalesce(' ' || (b->>'error'), ''));
  insert into nsp_res values ('02 after: once', pg_temp.nsp_n(o, pid) = 1, 'count ' || pg_temp.nsp_n(o, pid) || coalesce(' ' || (o->>'error'), ''));
  insert into nsp_res values ('03 shift A alone: had it, now not',
    pg_temp.nsp_n((select v from nsp_out where kk = 'before_A'), pid) = 1 and pg_temp.nsp_n((select v from nsp_out where kk = 'after_A'), pid) = 0,
    pg_temp.nsp_n((select v from nsp_out where kk = 'before_A'), pid) || ' -> ' || pg_temp.nsp_n((select v from nsp_out where kk = 'after_A'), pid));
  insert into nsp_res values ('04 shift B alone: output unchanged', (select v from nsp_out where kk = 'before_B') = (select v from nsp_out where kk = 'after_B')
    and pg_temp.nsp_n((select v from nsp_out where kk = 'after_B'), pid) = 1, md5((select v::text from nsp_out where kk = 'before_B')) || ' / ' || md5((select v::text from nsp_out where kk = 'after_B')));
  if pd is null then insert into nsp_res values ('05 drawer payment once (skipped)', true, coalesce(pg_temp.nsp('pd_skip'), ''));
  else insert into nsp_res values ('05 drawer payment once before and after', pg_temp.nsp_n(b, pd) = 1 and pg_temp.nsp_n(o, pd) = 1, pg_temp.nsp_n(b, pd) || ' / ' || pg_temp.nsp_n(o, pd)); end if;
  select v into b from nsp_out where kk = 'before_day'; select v into o from nsp_out where kk = 'after_day';
  if pg_temp.nsp('alloc') is null then insert into nsp_res values ('06 day movements (skipped: no invoice link)', b ? 'error' is false and o ? 'error' is false, coalesce(pg_temp.nsp('alloc_skip'), '') || coalesce(' ' || (o->>'error'), ''));
  else insert into nsp_res values ('06 day movements: twice -> once', pg_temp.nsp_n(b, ref || '"') = 2 and pg_temp.nsp_n(o, ref || '"') = 1,
    pg_temp.nsp_n(b, ref || '"') || ' -> ' || pg_temp.nsp_n(o, ref || '"') || coalesce(' ' || (o->>'error'), '')); end if;
exception when others then get stacked diagnostics e = message_text; insert into nsp_res values ('00 checks', false, e);
end $chk$;
-- >>> rollback >>>
set local lock_timeout = '5s';
do $rb$
declare p record; fn regprocedure; src text; def text;
begin
  for p in select * from (values
      ('ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)', '51fd3390384aaf25cc4c8299004ad0cf',
       'join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at),',
       'join fsh f on rp.shift_id is null and rp.created_by=f.cashier_id and rp.created_at between f.opened_at and f.until_at and f.id = clinic_finance.no_shift_payment_shift(rp.created_by, rp.created_at)),'),
      ('clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)', 'e2cda9ef6fd3a3409ddd2bd3036ceac1',
       'join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at),',
       'join fsh f on rp.shift_id is null and rp.created_by = f.cashier_id and rp.created_at between f.opened_at and f.until_at and f.id = clinic_finance.no_shift_payment_shift(rp.created_by, rp.created_at)),')
    ) as t(sig, want, old_line, new_line)
  loop
    fn := to_regprocedure(p.sig);
    if fn is null then raise exception 'الدالة % مش موجودة', p.sig; end if;
    select prosrc into src from pg_proc where oid = fn;
    if (length(src) - length(replace(src, p.new_line, ''))) / length(p.new_line) <> 1 then raise exception 'التعديل مش موجود مرة واحدة في %', p.sig; end if;
    def := pg_get_functiondef(fn);
    execute replace(def, p.new_line, p.old_line);
    if (select md5(prosrc) from pg_proc where oid = fn) <> p.want then raise exception 'رجوع % ما رجعش للنص الأصلي', p.sig; end if;
  end loop;
end $rb$;
drop function clinic_finance.no_shift_payment_shift(uuid, timestamptz);
notify pgrst, 'reload schema';
-- <<< rollback <<<
insert into nsp_res select '07 rollback restores both bodies and drops the helper',
  (select md5(prosrc) from pg_proc where oid = 'ro_inner.clinic_finance_shift_movements(uuid,date,date,uuid,uuid)'::regprocedure) = '51fd3390384aaf25cc4c8299004ad0cf'
  and (select md5(prosrc) from pg_proc where oid = 'clinic_finance.day_movements_before_money_scope(uuid,date,date,uuid)'::regprocedure) = 'e2cda9ef6fd3a3409ddd2bd3036ceac1'
  and to_regprocedure('clinic_finance.no_shift_payment_shift(uuid,timestamptz)') is null, '';
select chk, case when ok then 'PASS' else 'FAIL' end result, detail from nsp_res order by ok, chk;
rollback;
