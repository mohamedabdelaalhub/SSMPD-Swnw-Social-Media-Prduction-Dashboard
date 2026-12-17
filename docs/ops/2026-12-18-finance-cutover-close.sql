-- OPS «الإقفال التجريبي» — cut-over close of the trial finance period (owner 2026-12-18 via main chat 10: «موافق على الإقفال التجريبي
-- باقتراحاتك»). NO DELETE anywhere: balances go to 0 by entries, pending items are closed by status, history stays. Finance 5.
-- PRE-STEP (server, before this file): pg_dump of the three schemas — see docs/ops/2026-12-18-finance-cutover-README.md.
-- Order on live: 20261218010000 + 20261218020000 (#1553) first, then this file (dry-run = as shipped, ends ROLLBACK; real run = COMMIT).
-- Decisions (owner): every drawer / the intermediate / the main treasury → 0; one dated «قيد إقفال تجريبي» moves every remaining account
-- balance to 3199 EXCEPT: 2111 El-Sawy opening (−26,507) and 2112 platform offset (−3,855) kept as real; 2151 kept = the unused funded part
-- of the live packages (they stay usable); 2120 doctor dues kept when keep_doctor_dues = true (switch below). Stock value 1131 → 0
-- (quantities untouched). Document numbers are NOT reset. Never touched: masa_*, lead_invoices, chart, registers, prices, contracts,
-- suppliers list, staff, patients, visits/invoices history, settings, saved defs, audit.
-- Everything changed is saved in clinic_finance.ops_cutover_20261218 (row before-images + every entry id) → reversal script:
-- docs/ops/2026-12-18-finance-cutover-reverse.sql.
begin;
set local lock_timeout = '10s';

-- ============ SWITCH (owner) ============
create temp table t_cfg on commit drop as select
  true  as keep_doctor_dues,                                   -- 2120: true = doctors still paid from the dashboard
  date '2026-12-18' as cutoff,
  'قيد إقفال تجريبي — تصفير بأمر المالك 2026-12-18'::text as why,
  coalesce((select id from public.admins where id = 'bd5a528f-af8d-4ada-afe9-ce64e68b1d92'),
           (select id from public.admins where role = 'super_admin' and active order by id limit 1)) as actor;

create table if not exists clinic_finance.ops_cutover_20261218 (
  id bigserial primary key, step text not null, tbl text, row_id text, before jsonb, entry_id uuid, note text, saved_at timestamptz not null default now());
revoke all on clinic_finance.ops_cutover_20261218 from public, anon, authenticated;
do $$ begin if exists (select 1 from clinic_finance.ops_cutover_20261218) then raise exception 'الإقفال اتعمل قبل كده (ops_cutover_20261218 فيه صفوف) — مفيش تشغيل تاني'; end if; end $$;

-- ============ BEFORE ============
create temp table t_before_accounts on commit drop as
  select l.account, round(sum(l.debit - l.credit), 2) balance from clinic_finance.lines l group by 1 having round(sum(l.debit - l.credit), 2) <> 0;
select 'BEFORE registers' t, r.name, r.treasury_kind, clinic_finance.treasury_balance(r.id) book,
       (select count(*) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') not_reviewed
  from clinic_finance.registers r order by r.treasury_kind, r.name;
select 'BEFORE trial' t, count(*) accounts_nonzero, sum(balance) trial_diff from t_before_accounts;

-- ============ 1. pending items in every inbox → closed with the owner's reason (status only, no delete) ============
-- Tables of clinic_finance / clinic_reception / clinic_people that have a status CHECK containing 'pending' and a closing value
-- ('cancelled' preferred, else 'rejected'). Contract / agreement / template / consent / cutover tables are master data → skipped.
create temp table t_inbox(tbl text, closed_to text, n bigint) on commit drop;
do $$
declare t record; target text; n bigint; why text := (select why from t_cfg);
begin
  for t in
    select ns.nspname s, pc.relname r, pg_get_constraintdef(co.oid) d
      from pg_constraint co join pg_class pc on pc.oid = co.conrelid join pg_namespace ns on ns.oid = pc.relnamespace
     where co.contype = 'c' and ns.nspname in ('clinic_finance', 'clinic_reception', 'clinic_people')
       and pg_get_constraintdef(co.oid) ~ '\mstatus\M' and pg_get_constraintdef(co.oid) like '%''pending''%'
       and pc.relname !~ '(agreement|contract|template|consent|cutover|saved_defs|_bak|ops_)'
       and pc.relname not in ('shifts', 'cash_cases')
     order by 1, 2 loop
    target := case when t.d like '%''cancelled''%' then 'cancelled' when t.d like '%''rejected''%' then 'rejected' end;
    if target is null then continue; end if;
    if not exists (select 1 from information_schema.columns where table_schema = t.s and table_name = t.r and column_name = 'id') then
      insert into t_inbox values (t.s || '.' || t.r, 'SKIPPED: no id column', null); continue; end if;
    execute format('insert into clinic_finance.ops_cutover_20261218(step, tbl, row_id, before) select %L, %L, x.id::text, to_jsonb(x) from %I.%I x where x.status = %L',
                   'inbox', t.s || '.' || t.r, t.s, t.r, 'pending');
    execute format('update %I.%I set status = %L where status = %L', t.s, t.r, target, 'pending');
    get diagnostics n = row_count;
    if n > 0 then insert into t_inbox values (t.s || '.' || t.r, target, n); end if;
  end loop;
end $$;
select 'INBOX closed' t, * from t_inbox order by tbl;

-- ============ 2. every register book → 0 (one entry per register, on its latest shift) ============
do $$
declare x record; e uuid; b numeric; why text := (select why from t_cfg); actor uuid := (select actor from t_cfg);
begin
  for x in select r.id, r.name, r.treasury_kind,
                  (select s.id from clinic_finance.shifts s where s.register_id = r.id order by s.opened_at desc limit 1) last_shift
             from clinic_finance.registers r loop
    b := round(clinic_finance.treasury_balance(x.id), 2);
    if b = 0 then continue; end if;
    if x.last_shift is null then raise exception 'خزنة % عليها رصيد % من غير ولا وردية', x.name, b; end if;
    -- a positive book is taken OUT (source treasury_transfer_out: allowed on an ended shift and as a drawer credit by the guards);
    -- a negative book is filled (source treasury_binding: allowed on an ended shift). The other leg goes to 3199.
    insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
    values (case when b > 0 then 'treasury_transfer_out' else 'treasury_binding' end, x.id, why || ' — ' || x.name, x.last_shift, actor) returning id into e;
    if b > 0 then insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '3199', b, 0), (e, '1111', 0, b);
    else          insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '1111', -b, 0), (e, '3199', 0, -b); end if;
    insert into clinic_finance.ops_cutover_20261218(step, tbl, row_id, entry_id, note) values ('register', 'clinic_finance.registers', x.id::text, e, x.name || ' ' || b);
  end loop;
end $$;

-- ============ 3. every shift closed (finance + reception mirror); open cash cases decided ============
insert into clinic_finance.ops_cutover_20261218(step, tbl, row_id, before)
  select 'shift', 'clinic_finance.shifts', s.id::text, to_jsonb(s) from clinic_finance.shifts s where s.status <> 'reviewed';
update clinic_finance.shifts s set status = 'reviewed', ended_at = coalesce(s.ended_at, now()), closed_at = coalesce(s.closed_at, now()),
       reviewed_by = coalesce(s.reviewed_by, (select actor from t_cfg)), reviewed_at = coalesce(s.reviewed_at, now()),
       review_note = coalesce(nullif(s.review_note, ''), (select why from t_cfg))
 where s.status <> 'reviewed';
insert into clinic_finance.ops_cutover_20261218(step, tbl, row_id, before)
  select 'shift', 'clinic_reception.shifts', s.id::text, to_jsonb(s) from clinic_reception.shifts s where s.status <> 'reviewed';
update clinic_reception.shifts s set status = 'reviewed', closed_at = coalesce(s.closed_at, now()),
       reviewed_by = coalesce(s.reviewed_by, (select actor from t_cfg)), review_note = coalesce(nullif(s.review_note, ''), (select why from t_cfg))
 where s.status <> 'reviewed';
insert into clinic_finance.ops_cutover_20261218(step, tbl, row_id, before)
  select 'cash_case', 'clinic_finance.cash_cases', c.id::text, to_jsonb(c) from clinic_finance.cash_cases c where c.status <> 'decided' or c.settle_status = 'pending';
update clinic_finance.cash_cases c set status = 'decided', decision = coalesce(c.decision, 'correct_records'),
       decision_note = coalesce(c.decision_note, (select why from t_cfg) || ' — اتقفل من غير قيد'),
       settle_status = case when c.settle_status = 'pending' then 'rejected' else c.settle_status end,
       updated_by = (select actor from t_cfg), updated_at = now()
 where c.status <> 'decided' or c.settle_status = 'pending';

-- ============ 4. the ledger close: every remaining balance → 3199, except the kept ones ============
create temp table t_keep(account text primary key, keep numeric not null, why text) on commit drop;
insert into t_keep values ('2111', -26507, 'رصيد افتتاحي الصاوي — حقيقي'), ('2112', -3855, 'مقاصة المنصات — حقيقي');
insert into t_keep  -- packages stay usable: the cash received and not yet used, per live package
  select '2151', -round(coalesce(sum(greatest(p.funded - p.recognized, 0)), 0), 2), 'باكدجات شغالة — المدفوع ولسه ما اتستخدمش'
    from clinic_reception.packages p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' where p.status = 'active';
insert into t_keep select '2120', round(coalesce(sum(l.debit - l.credit), 0), 2), 'مستحقات الدكاترة — مكمّلة'
  from clinic_finance.lines l where l.account = '2120' and (select keep_doctor_dues from t_cfg);
create temp table t_close on commit drop as
  select l.account, round(sum(l.debit - l.credit), 2) balance, coalesce(k.keep, 0) keep, round(sum(l.debit - l.credit), 2) - coalesce(k.keep, 0) move
    from clinic_finance.lines l left join t_keep k on k.account = l.account
   where l.account <> '3199' group by l.account, k.keep having round(sum(l.debit - l.credit), 2) - coalesce(k.keep, 0) <> 0;
select 'CLOSE plan' t, account, balance, keep, move from t_close order by account;
select 'NOT postable (would block)' t, c.account, c.move from t_close c join clinic_finance.account_config a on a.code = c.account
 where not a.is_postable or not a.active or a.archived;
do $$
declare e uuid; why text := (select why from t_cfg); actor uuid := (select actor from t_cfg); tot numeric;
begin
  if not exists (select 1 from t_close) then return; end if;
  insert into clinic_finance.entries(source, source_id, description, shift_id, created_by)
  values ('manual_reversal', gen_random_uuid(), why, null, actor) returning id into e;
  insert into clinic_finance.lines(entry_id, account, debit, credit)
    select e, account, case when move < 0 then -move else 0 end, case when move > 0 then move else 0 end from t_close;
  select coalesce(sum(move), 0) into tot from t_close;
  if tot > 0 then insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '3199', tot, 0);
  elsif tot < 0 then insert into clinic_finance.lines(entry_id, account, debit, credit) values (e, '3199', 0, -tot); end if;
  insert into clinic_finance.ops_cutover_20261218(step, tbl, row_id, entry_id, note) values ('ledger_close', 'clinic_finance.entries', e::text, e, why);
end $$;

-- ============ AFTER ============
select 'AFTER registers' t, r.name, r.treasury_kind, clinic_finance.treasury_balance(r.id) book,
       (select count(*) from clinic_finance.shifts s where s.register_id = r.id and s.status <> 'reviewed') not_reviewed
  from clinic_finance.registers r order by r.treasury_kind, r.name;
select 'AFTER trial' t, round(sum(l.debit) - sum(l.credit), 2) trial_diff from clinic_finance.lines l;
select 'AFTER non-zero accounts' t, l.account, round(sum(l.debit - l.credit), 2) balance, k.why kept_because
  from clinic_finance.lines l left join t_keep k on k.account = l.account group by l.account, k.why
 having round(sum(l.debit - l.credit), 2) <> 0 order by 2;
select 'AFTER open shifts' t, (select count(*) from clinic_finance.shifts where status <> 'reviewed') finance, (select count(*) from clinic_reception.shifts where status <> 'reviewed') reception;
select 'AFTER pending' t, tbl, n_still_pending from (
  select ns.nspname || '.' || pc.relname tbl, (xpath('/row/c/text()', query_to_xml(format('select count(*) c from %I.%I where status = %L', ns.nspname, pc.relname, 'pending'), false, true, '')))[1]::text::bigint n_still_pending
    from pg_constraint co join pg_class pc on pc.oid = co.conrelid join pg_namespace ns on ns.oid = pc.relnamespace
   where co.contype = 'c' and ns.nspname in ('clinic_finance', 'clinic_reception', 'clinic_people')
     and pg_get_constraintdef(co.oid) ~ '\mstatus\M' and pg_get_constraintdef(co.oid) like '%''pending''%') x where n_still_pending > 0 order by 2;
select 'AFTER packages usable' t, count(*) active_live_packages, sum(p.funded - p.recognized) unused_funded
  from clinic_reception.packages p join clinic_reception.workspaces w on w.id = p.workspace_id and w.mode = 'live' where p.status = 'active';
select 'SAVED for undo' t, step, count(*) from clinic_finance.ops_cutover_20261218 group by 2 order by 2;

rollback;   -- DRY-RUN. Real run: COMMIT — only with the owner's words, after the pg_dump.
