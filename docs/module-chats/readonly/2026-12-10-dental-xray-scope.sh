# READ-ONLY
# Reception chat 2 — «أشعة أسنان» (0000005) for the 4 Sono dentists (owner-approved design, main chat 9): the live facts the migration needs.
# Codes / ids / dates / rates only — NO doctor or patient names. Function source as raw pg_get_functiondef (md5-checked before anchoring).
set -euo pipefail
psql "${DATABASE_URL:?}" -X -v ON_ERROR_STOP=1 -P pager=off -A -F $'\t' <<'SQL'
begin transaction read only;
-- 1. doctor_contracts columns + check constraints + triggers
select '01 col' q, a.attnum, a.attname, format_type(a.atttypid, a.atttypmod) typ, a.attnotnull nn, pg_get_expr(d.adbin, d.adrelid) dflt
  from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
 where a.attrelid = 'clinic_finance.doctor_contracts'::regclass and a.attnum > 0 and not a.attisdropped order by a.attnum;
select '02 check' q, conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'clinic_finance.doctor_contracts'::regclass and contype in ('c', 'u', 'x') order by 2;
select '03 trigger' q, tgname, tgenabled, pg_get_triggerdef(oid) from pg_trigger where tgrelid = 'clinic_finance.doctor_contracts'::regclass and not tgisinternal order by 2;
-- 2. the Sono workspace's active dentists
select '04 dentist' q, p.id, p.doctor_key, p.department, p.active, p.workspace_id
  from clinic_reception.providers p where p.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3' and p.department = 'الاسنان' order by p.doctor_key;
-- 3. their contracts that are active today or later (no names)
select '05 contract' q, c.doctor_key, c.id, c.service_scope, c.status, c.valid_from, c.valid_to, c.rate, c.basis, c.base_scope, c.deduction,
       c.refund_policy, to_jsonb(c) ->> 'fee_kind' fee_kind, to_jsonb(c) ->> 'own_patient_rate' own_rate, c.ended_at is not null ended
  from clinic_finance.doctor_contracts c
 where c.doctor_key in (select p.doctor_key from clinic_reception.providers p where p.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3' and p.department = 'الاسنان')
   and c.status in ('active', 'pending') and c.valid_to >= (now() at time zone 'Africa/Cairo')::date
 order by c.doctor_key, c.service_scope;
-- 4. existing scope rows / restricted rows for them
select '06 scope' q, sc.provider_id, sc.service_code from clinic_reception.provider_service_scopes sc
 where sc.provider_id in (select p.id from clinic_reception.providers p where p.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3' and p.department = 'الاسنان');
select '07 tables' q, c.oid::regclass::text from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'clinic_reception' and c.relname ~ '(restrict|provider_dep|provider_service)' order by 2;
-- 5. the service
select '08 service' q, s.id, s.code, s.department, s.active, to_jsonb(s) - 'name' - 'description' svc
  from clinic_reception.services s where s.workspace_id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3' and s.code = '0000005';
-- 6. owner override + workspace branch
select '09 owner' q, o.admin_id, (select a.role from public.admins a where a.id = o.admin_id), (select a.active from public.admins a where a.id = o.admin_id),
       to_regprocedure('clinic_finance.is_owner_override()') is not null has_fn from clinic_finance.owner_override o;
select '10 workspace' q, w.id, w.mode, w.branch_id from clinic_reception.workspaces w where w.id = 'dc6e99a1-1e41-48f5-98e6-d5cfd4dcd9f3';
-- 7. function bodies (raw)
select '===== ' || p.oid::regprocedure::text || ' md5 ' || md5(pg_get_functiondef(p.oid)) || E'\n' || pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where (n.nspname = 'clinic_reception' and p.proname ~ '^has_provider_service_scope')
    or (n.nspname = 'clinic_finance' and p.proname = 'doctor_contract_for_service')
    or (n.nspname = 'clinic_reception' and p.proname = 'sync_doctor_contract')
 order by 1;
rollback;
SQL
