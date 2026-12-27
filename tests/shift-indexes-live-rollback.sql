-- Live dry-run of 20261224030000_shift_and_allocation_indexes: everything ROLLS BACK. As postgres. Prints counts and milliseconds only.
-- From the moment the indexes are built until the rollback, saving a payment or an entry waits (about a second or two): run it after closing.
-- Rows 1-5 must be ok = true. Row 3 is what the reception's read runs on every opening.
begin;
set local lock_timeout = '3s';
set local statement_timeout = '30s';
create temp table _r(n int generated always as identity, step text, ok boolean, detail text) on commit drop;
create temp table _t(k text primary key, ms numeric) on commit drop;
create temp table _i on commit drop as select schemaname, tablename, indexname, indexdef from pg_indexes where (schemaname, tablename) in (('clinic_finance', 'entries'), ('clinic_reception', 'allocations'));
create temp table _cash(id uuid primary key, before_ numeric, after_ numeric) on commit drop;
create temp table _paid(invoice_id uuid primary key, before_ numeric, after_ numeric) on commit drop;
create function pg_temp.differ() returns boolean language sql as $f$ select coalesce(bool_or(clinic_reception.native_links_differ(w.id)), false) from clinic_reception.workspaces w where w.mode = 'live' $f$;
do $$ declare t timestamptz := clock_timestamp(); b boolean; begin
  insert into _cash(id, before_) select s.id, clinic_finance.shift_cash(s.id) from clinic_finance.shifts s;
  insert into _t values ('cash before', extract(epoch from clock_timestamp() - t) * 1000); t := clock_timestamp();
  insert into _paid(invoice_id, before_) select a.invoice_id, sum(a.amount) from clinic_reception.allocations a group by 1;
  b := pg_temp.differ(); insert into _t values ('differ before', extract(epoch from clock_timestamp() - t) * 1000);
end $$;

-- >>> body >>>
do $$ begin
  if to_regclass('clinic_finance.fin_entries_shift') is not null or to_regclass('clinic_reception.allocations_invoice') is not null then raise exception 'تم تطبيق هذا الملف من قبل'; end if;
end $$;
create index fin_entries_shift on clinic_finance.entries(shift_id) where shift_id is not null;
create index allocations_invoice on clinic_reception.allocations(invoice_id);
-- <<< body <<<

do $$ declare t timestamptz := clock_timestamp(); b boolean; begin
  insert into _t values ('built', 0);
  update _cash c set after_ = clinic_finance.shift_cash(c.id);
  insert into _t values ('cash after', extract(epoch from clock_timestamp() - t) * 1000); t := clock_timestamp();
  b := pg_temp.differ(); insert into _t values ('differ after', extract(epoch from clock_timestamp() - t) * 1000);
  update _paid p set after_ = (select sum(a.amount) from clinic_reception.allocations a where a.invoice_id = p.invoice_id);
end $$;
insert into _r(step, ok, detail) select '1 the cash of every shift is the same before and after', count(*) filter (where before_ is distinct from after_) = 0 and count(*) > 0, count(*) || ' shifts, ' || count(*) filter (where before_ is distinct from after_) || ' differ' from _cash;
insert into _r(step, ok, detail) select '2 what is paid on every invoice is the same', count(*) filter (where before_ is distinct from after_) = 0, count(*) || ' invoices' from _paid;
insert into _r(step, ok, detail) select '3 the read is not slower (ms)', max(ms) filter (where k = 'cash after') <= max(ms) filter (where k = 'cash before') + 50, string_agg(k || ' ' || round(ms, 1), ' | ' order by k) filter (where k <> 'built') from _t;
insert into _r(step, ok, detail) select '4 exactly two new indexes, both valid', count(*) = 2 and bool_and(i.indisvalid), string_agg(c.relname || ' ' || pg_size_pretty(pg_relation_size(c.oid)), ', ' order by c.relname)
  from pg_index i join pg_class c on c.oid = i.indexrelid join pg_class r on r.oid = i.indrelid join pg_namespace n on n.oid = r.relnamespace
 where (n.nspname, r.relname) in (('clinic_finance', 'entries'), ('clinic_reception', 'allocations')) and not exists (select 1 from _i where _i.indexname = c.relname and _i.schemaname = n.nspname);

-- >>> rollback >>>
drop index clinic_finance.fin_entries_shift;
drop index clinic_reception.allocations_invoice;
-- <<< rollback <<<

insert into _r(step, ok, detail) select '5 the rollback leaves the indexes as they were', not exists (
  (select schemaname, tablename, indexname, indexdef from _i except select schemaname, tablename, indexname, indexdef from pg_indexes)
  union all (select schemaname, tablename, indexname, indexdef from pg_indexes where (schemaname, tablename) in (('clinic_finance', 'entries'), ('clinic_reception', 'allocations')) except select schemaname, tablename, indexname, indexdef from _i)), '';
select step, ok, detail from _r order by n;
rollback;
