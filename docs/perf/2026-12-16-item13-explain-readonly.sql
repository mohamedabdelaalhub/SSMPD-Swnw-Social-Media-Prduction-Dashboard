-- Speed checklist item 13 (owner 2026-12-16): READ-ONLY measurements before proposing any index.
-- Run by the main chat through scripts/claude-db.sh (one request, statements below in order). Nothing here writes:
-- plain SELECTs, catalog reads and EXPLAIN (ANALYZE) of SELECTs only. No patient data is returned (counts, sizes, plans only;
-- the search terms are fixed dummy strings).
-- 01 row counts
select (select count(*) from public.leads) as leads, (select count(*) from public.patients) as patients, (select count(*) from public.lead_attempts) as lead_attempts;
-- 02 table + index sizes
select relname, pg_size_pretty(pg_total_relation_size(oid)) total, pg_size_pretty(pg_relation_size(oid)) heap from pg_class where relname in ('leads','patients','lead_attempts') and relkind='r';
-- 03 existing indexes
select tablename, indexname, indexdef from pg_indexes where schemaname='public' and tablename in ('leads','patients') order by 1,2;
-- 04 how the tables are read today (sequential vs index scans since the last stats reset)
select relname, seq_scan, seq_tup_read, idx_scan, n_live_tup from pg_stat_user_tables where relname in ('leads','patients','lead_attempts');
-- 05 trigram extension available / installed?
select name, installed_version, default_version from pg_available_extensions where name='pg_trgm';
-- 06 leads archive / CS search (leads-list + listLeadArchive): name / phone contains
explain (analyze, buffers) select id from public.leads where customer_name ilike '%zzqx%' or phone_raw ilike '%01099%' or phone_normalized ilike '%01099%' order by created_at desc limit 20;
-- 07 leads by date range (archive date filter, registration counts)
explain (analyze, buffers) select id, received_by, created_at from public.leads where created_at >= now() - interval '30 days' and created_at < now() order by id limit 500;
-- 08 leads by status, newest first (CS screen «جديد»)
explain (analyze, buffers) select id from public.leads where current_status = 'new' order by created_at desc limit 50;
-- 09 leads open-only, newest first (CS screen default)
explain (analyze, buffers) select id from public.leads where current_status not in ('service_done','rejected','no_response','invalid_number') order by created_at desc, id desc limit 50;
-- 10 leads exact phone (duplicate check / matching)
explain (analyze, buffers) select id from public.leads where phone_normalized = '201099999999' limit 5;
-- 11 patients browse search (patient-files-list): name / phone / code / email contains
explain (analyze, buffers) select id from public.patients where full_name ilike '%zzqx%' or phone ilike '%01099%' or phone_normalized ilike '%01099%' or email ilike '%zzqx%' or patient_code ilike '%zzqx%' order by created_at desc limit 10;
-- 12 patients by date (browse date filter), newest first
explain (analyze, buffers) select id from public.patients where created_at >= now() - interval '30 days' order by created_at desc limit 10;
-- 13 patients exact phone (reception patient search / lead matching)
explain (analyze, buffers) select id from public.patients where phone_normalized = '201099999999' limit 5;
