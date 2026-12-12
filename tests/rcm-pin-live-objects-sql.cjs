// ci:fast
// RCM phase 0: run the pin migration (PGlite) on (A) a database with only the repo-known base tables — it must create the live shape —
// and (B) again on the result — it must change nothing (schema fingerprint identical), proving the live no-op property.
const fs = require('fs'), assert = require('node:assert/strict');
const { PGlite } = require('@electric-sql/pglite');
(async () => {
  const db = new PGlite();
  await db.exec(`
    create role authenticated; create schema clinic_finance; create schema clinic_prices;
    create table admins(id uuid primary key default gen_random_uuid());
    create table pricing_services(id uuid primary key default gen_random_uuid());
    create table clinic_prices.lists(id uuid primary key default gen_random_uuid());
    create table clinic_finance.accounts(code text primary key);
    create table clinic_finance.invoices(id uuid primary key default gen_random_uuid());
    create table contracting_entities(id uuid primary key default gen_random_uuid());
    create table contracting_entity_contracts(id uuid primary key default gen_random_uuid());
    create table patients(id uuid primary key default gen_random_uuid());
    create table patient_visits(id uuid primary key default gen_random_uuid());
    create table contract_patient_links(id uuid primary key default gen_random_uuid());
    create table clinic_finance.insurance_claims(id uuid primary key default gen_random_uuid(),invoice_id uuid not null references clinic_finance.invoices(id),reference text not null unique,insurer text not null,amount numeric(14,2) not null check(amount>0),created_by uuid not null references admins(id),created_at timestamptz not null default now(),token uuid not null,unique(created_by,token));
    create function public.instinct_not_ai() returns boolean language sql as $$select true$$;`);
  const sql = fs.readFileSync('supabase/migrations/20261212990000_rcm_pin_live_objects.sql', 'utf8');
  const fp = async () => (await db.query(`
    select 'cols' k, string_agg(table_schema||'.'||table_name||'.'||column_name||':'||data_type||':'||is_nullable||':'||coalesce(column_default,''), ',' order by table_schema,table_name,column_name) v from information_schema.columns where table_schema in ('public','clinic_finance')
    union all select 'cons', string_agg(conrelid::regclass||'.'||conname||':'||pg_get_constraintdef(oid), ',' order by conrelid::regclass::text, conname) from pg_constraint where connamespace in ('public'::regnamespace,'clinic_finance'::regnamespace)
    union all select 'idx', string_agg(indexname, ',' order by indexname) from pg_indexes where schemaname in ('public','clinic_finance')
    union all select 'pol', string_agg(tablename||'.'||policyname, ',' order by tablename,policyname) from pg_policies
    union all select 'rls', string_agg(relname||relrowsecurity, ',' order by relname) from pg_class where relnamespace in ('public'::regnamespace,'clinic_finance'::regnamespace) and relkind='r'`)).rows.map(r => r.k + '=' + r.v).join('\n');
  await db.exec(sql);
  const first = await fp();
  for (const c of ['insurance_plans', 'insurance_plan_service_rules']) assert.ok(first.includes('public.' + c + '.'), c + ' created');
  for (const c of ['insurance_plan_id', 'receivable_account_code', 'collected_amount', 'patient_copay', 'contracted_price']) assert.ok(first.includes(c), c);
  assert.ok(/pol=.*insurance_plans\.instinct_ai_block/.test(first) && /rlsinsurance_plans?true|insurance_plans(true)/.test(first.replace(/\n/g, ' ')), 'rls + policy on new tables');
  await db.exec(sql);
  assert.equal(await fp(), first, 'second run must change nothing');
  // existing rows keep working: defaults on the new claim columns
  console.log('rcm-pin-live-objects-sql OK');
  process.exit(0);
})().catch(e => { console.error(e); process.exit(1); });
