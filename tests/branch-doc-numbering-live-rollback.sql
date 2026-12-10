-- Live dry-run for 20261210100000_branch_doc_numbering.sql (Zamzam step 1 / PR 1 — document numbers by branch). ONE transaction ending
-- in ROLLBACK, run as postgres BEFORE the migration is live: no counter, receipt or invoice number survives. The migration body is copied
-- verbatim between the markers (tests/branch-doc-numbering-sql.cjs checks it).
-- Real accounts: a plain reception account (docs/LIVE-TESTS.md snippet) reprints the newest live visit invoice that already has a number
-- (read path — no counter consumed), before and after the body. Prints no patient data.
-- Expected (final SELECT, every ok = true, then all_ok = true):
--   1 both functions now call public.branch_doc_no (once each) and no longer call next_doc_no;
--   2 Sono (default branch) next receipt = «RC-<year>-<last+1>» on the SAME counter (clinic_reception.doc_counters), byte-identical format;
--   3 Sono next visit invoice = «INV-<year>-<last+1>» on the same counter;
--   4 Zamzam's first numbers = «ZM-RC-<year>-<n>» / «ZM-INV-<year>-<n>» from public.branch_doc_counters, Sono's counter not moved by them;
--   5 a reprint by the reception account returns the same stored invoice number before and after.
begin;
create temp table bdn_res(n serial, step text, ok boolean, detail text) on commit drop;
create temp table bdn_before as
  select (select last from clinic_reception.doc_counters where kind = 'RC' and year = extract(year from (now() at time zone 'Africa/Cairo'))::int) rc,
         (select last from clinic_reception.doc_counters where kind = 'INV' and year = extract(year from (now() at time zone 'Africa/Cairo'))::int) inv,
         (select last from public.branch_doc_counters where branch_id = 'b0000000-0000-4000-8000-000000000002' and kind = 'RC' and year = extract(year from (now() at time zone 'Africa/Cairo'))::int) zrc,
         (select last from public.branch_doc_counters where branch_id = 'b0000000-0000-4000-8000-000000000002' and kind = 'INV' and year = extract(year from (now() at time zone 'Africa/Cairo'))::int) zinv;
create temp table bdn_print(phase text, invoice_no text, detail text) on commit drop;
do $p$
declare rec_admin uuid; rec_uid uuid; ws uuid; vis uuid; out jsonb;
begin
  -- plain-admin pick (docs/LIVE-TESTS.md): active, role = 'reception', signed in, no privileged extra role
  select xr_a.id, xr_a.user_id into rec_admin, rec_uid
    from public.admins xr_a
   where xr_a.active and xr_a.role = 'reception' and xr_a.user_id is not null
     and not exists (select 1 from public.admin_extra_roles xr_e
                      where xr_e.admin_id = xr_a.id
                        and xr_e.role in ('super_admin','general_manager','financial_manager','head_nursing','accountant','owner'))
   order by xr_a.created_at, xr_a.id
   limit 1;
  if rec_admin is null then raise exception 'no plain reception account to test with'; end if;
  select w.id, v.id into ws, vis from clinic_reception.visits v join clinic_reception.workspaces w on w.id = v.workspace_id and w.mode = 'live'
   where v.invoice_no is not null order by v.opened_at desc limit 1;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', rec_uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', rec_uid::text, true);
  begin
    out := public.clinic_reception_invoice_print(ws, vis);
    insert into bdn_print values ('before', out->>'invoice_no', 'ok');
  exception when others then insert into bdn_print values ('before', null, sqlstate || ' ' || sqlerrm); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('bdn.ws', coalesce(ws::text, ''), true); perform set_config('bdn.vis', coalesce(vis::text, ''), true);
  perform set_config('bdn.uid', rec_uid::text, true);
end $p$;
-- >>> body >>>
set local lock_timeout = '5s';

do $$ begin
  if to_regclass('clinic_reception.branch_numbering_saved_defs') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
  if to_regprocedure('public.branch_doc_no(uuid,text)') is null or to_regprocedure('clinic_reception.payment_numbering()') is null
     or to_regprocedure('clinic_reception.invoice_print_before_referrer(uuid,uuid)') is null or to_regprocedure('clinic_reception.next_doc_no(text)') is null
  then raise exception 'مكونات الترقيم أو الفروع مش موجودة'; end if;
end $$;

create table clinic_reception.branch_numbering_saved_defs (name text primary key, def text not null, saved_at timestamptz not null default now());
alter table clinic_reception.branch_numbering_saved_defs enable row level security;
revoke all on clinic_reception.branch_numbering_saved_defs from public, anon, authenticated;
insert into clinic_reception.branch_numbering_saved_defs(name, def) values
  ('payment_numbering', pg_get_functiondef('clinic_reception.payment_numbering()'::regprocedure)),
  ('invoice_print_before_referrer', pg_get_functiondef('clinic_reception.invoice_print_before_referrer(uuid,uuid)'::regprocedure));

do $$
declare d text; n int;
  a1 text := $a$new.receipt_no := clinic_reception.next_doc_no(case when live then 'RC' else 'T-RC' end);$a$;
  b1 text := $b$new.receipt_no := public.branch_doc_no((select w.branch_id from clinic_reception.workspaces w where w.id = new.workspace_id), case when live then 'RC' else 'T-RC' end);$b$;
  a2 text := $a$invoice_no = clinic_reception.next_doc_no(case when live then 'INV' else 'T-INV' end)$a$;
  b2 text := $b$invoice_no = public.branch_doc_no((select w.branch_id from clinic_reception.workspaces w where w.id = p_workspace), case when live then 'INV' else 'T-INV' end)$b$;
begin
  d := pg_get_functiondef('clinic_reception.payment_numbering()'::regprocedure);
  n := (length(d) - length(replace(d, a1, ''))) / length(a1);
  if n <> 1 then raise exception 'نقطة التعديل في payment_numbering اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a1, b1);
  d := pg_get_functiondef('clinic_reception.invoice_print_before_referrer(uuid,uuid)'::regprocedure);
  n := (length(d) - length(replace(d, a2, ''))) / length(a2);
  if n <> 1 then raise exception 'نقطة التعديل في invoice_print_before_referrer اتغيرت (لقيتها % مرة) — راجع', n; end if;
  execute replace(d, a2, b2);
end $$;
notify pgrst, 'reload schema';
-- <<< body <<<
do $t$
declare y int := extract(year from (now() at time zone 'Africa/Cairo'))::int; b bdn_before%rowtype; d1 text; d2 text; v text; z text; out jsonb;
  sono constant uuid := '00000000-0000-4000-8000-000000000002'; zm constant uuid := 'b0000000-0000-4000-8000-000000000002';
begin
  select * into b from bdn_before;
  d1 := pg_get_functiondef('clinic_reception.payment_numbering()'::regprocedure);
  d2 := pg_get_functiondef('clinic_reception.invoice_print_before_referrer(uuid,uuid)'::regprocedure);
  insert into bdn_res(step, ok, detail) values ('functions call branch_doc_no, not next_doc_no',
    position('public.branch_doc_no(' in d1) > 0 and position('next_doc_no' in d1) = 0 and position('public.branch_doc_no(' in d2) > 0 and position('next_doc_no' in d2) = 0, 'checked both bodies');
  v := public.branch_doc_no((select w.branch_id from clinic_reception.workspaces w where w.mode = 'live' order by w.created_at limit 1), 'RC');
  insert into bdn_res(step, ok, detail) values ('Sono receipt: same counter, same format', v = 'RC-' || y || '-' || lpad((coalesce(b.rc, 0) + 1)::text, 6, '0'), v);
  v := public.branch_doc_no(sono, 'INV');
  insert into bdn_res(step, ok, detail) values ('Sono invoice: same counter, same format', v = 'INV-' || y || '-' || lpad((coalesce(b.inv, 0) + 1)::text, 6, '0'), v);
  z := public.branch_doc_no(zm, 'RC');
  v := public.branch_doc_no(zm, 'INV');
  insert into bdn_res(step, ok, detail) values ('Zamzam: ZM-RC / ZM-INV on its own counter',
    z = 'ZM-RC-' || y || '-' || lpad((coalesce(b.zrc, 0) + 1)::text, 6, '0') and v = 'ZM-INV-' || y || '-' || lpad((coalesce(b.zinv, 0) + 1)::text, 6, '0')
    and (select last from clinic_reception.doc_counters where kind = 'RC' and year = y) = coalesce(b.rc, 0) + 1, z || ' / ' || v);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', current_setting('bdn.uid'), 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', current_setting('bdn.uid'), true);
  begin
    out := public.clinic_reception_invoice_print(nullif(current_setting('bdn.ws'), '')::uuid, nullif(current_setting('bdn.vis'), '')::uuid);
    insert into bdn_print values ('after', out->>'invoice_no', 'ok');
  exception when others then insert into bdn_print values ('after', null, sqlstate || ' ' || sqlerrm); end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true);
  insert into bdn_res(step, ok, detail)
    select 'reception reprint keeps the stored invoice number', count(*) = 2 and count(distinct invoice_no) = 1 and bool_and(invoice_no is not null),
           string_agg(phase || ': ' || coalesce(invoice_no, detail), ' | ' order by phase desc) from bdn_print;
end $t$;
select n, step, ok, left(detail, 300) detail from bdn_res order by n;
select bool_and(ok) as all_ok, count(*) as checks from bdn_res;
rollback;
