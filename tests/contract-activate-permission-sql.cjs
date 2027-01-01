// ci:fast
// 20261223080000 «تفعيل العقود» for one person (PGlite, real price-list chain + the LIVE activation body): the live dry-run file itself must be all
// true; second run refused; a changed body refused with nothing kept; exact rollback.
const fs=require('fs'),assert=require('node:assert/strict'),boot=require('./helpers/reception-bridge.cjs');
const mig=s=>fs.readFileSync('supabase/migrations/'+fs.readdirSync('supabase/migrations').find(n=>n.endsWith('_'+s+'.sql')),'utf8');
const MIG=mig('contract_activate_permission'),RB=fs.readFileSync('supabase/rollbacks/20261223080000_contract_activate_permission.rollback.sql','utf8'),LIVE=fs.readFileSync('tests/contract-activate-permission-live-rollback.sql','utf8');
const body=s=>s.slice(s.indexOf('-- >>> body >>>'),s.indexOf('-- <<< body <<<'));assert.equal(body(LIVE),body(MIG),'live dry-run carries the exact body');assert.match(LIVE.trim(),/rollback;$/);
const DEFS=JSON.parse(fs.readFileSync('tests/helpers/contracts-rpcs-branch-live-defs.json','utf8'));
(async()=>{const {db,as,call,owner,id}=await boot(['reception_canonical_catalog','reception_catalog_readiness','reception_catalog_lock_order']);try{
await db.exec("alter table admins add column if not exists email text;alter table contracting_entities add column category text default 'cash';alter table pricing_services add column created_by uuid;create or replace function public.is_super() returns boolean language sql stable as $$select has_role('super_admin')$$;");
for(const s of ['human_resources_workspace','price_lists_workspace','price_lists_booking_integration','contract_price_imports_and_service_identity','center_master_review_and_staff_onboarding','center_master_short_laboratory_names','service_mapping_review'])await db.exec(mig(s));
await as(1);await call('price_lists_command',['save',{name:'مصدر تهيئة',version:1,mode:'fixed',fallback:'block',valid_from:'2020-01-01',valid_to:'2020-12-31',items:[]}]);await owner('select 1');
for(const s of ['shared_price_references_and_list_permissions','price_section_edit_and_delete','price_clone_preflight_permissions'])await db.exec(mig(s));
await db.exec("alter table contracting_entity_contracts add column if not exists agreement_date date,add column if not exists signed_by_name text,add column if not exists signed_document_url text;create table if not exists contracting_entity_activities(id uuid primary key default gen_random_uuid(),entity_id uuid not null,contract_id uuid,activity_type text not null default 'note' check(activity_type in ('call','meeting','whatsapp','email','note','status_change')),summary text not null,next_follow_up_date date,created_by uuid,created_at timestamptz not null default now());grant all on contracting_entity_contracts,contracting_entity_activities to authenticated;");
await db.exec(mig('contract_activation_optional_docs'));
await db.exec('reset role');await db.exec("alter table admins add column if not exists user_id uuid;alter table admins alter column id set default gen_random_uuid();create or replace function public.contracting_entity_in_scope(p uuid) returns boolean language sql stable as $$select true$$;");
await db.exec(`create schema if not exists auth;create table if not exists auth.users(id uuid primary key,email text);grant select,update on public.admins to authenticated;grant select,update on public.contracting_entity_contracts to authenticated;
 create or replace function public.my_admin_id() returns uuid language sql stable security definer as $$select coalesce((select a.id from public.admins a where a.user_id=(nullif(current_setting('request.jwt.claims',true),'')::jsonb->>'sub')::uuid),nullif(current_setting('test.admin',true),'')::uuid)$$;`);
await db.exec(DEFS['public.contracting_contract_activate(uuid)']+';'+(mig('admins_guard_permission_flags')));
const F=['public.contracting_contract_activate(uuid)','public.guard_contract_activation_role()'],def=async f=>(await db.query("select pg_get_functiondef('"+f+"'::regprocedure) d")).rows[0].d;
const before=[await def(F[0]),await def(F[1])];
const run=await db.exec(LIVE),rows=run.filter(r=>r.fields&&r.fields.some(f=>f.name==='label')).at(-1).rows;
for(const r of rows)console.log(r.ok,r.label,'|',r.detail||'');
assert.equal(rows.length,13);assert(rows.every(r=>r.ok===true),'every live check true');
assert.deepEqual([await def(F[0]),await def(F[1])],before,'the dry-run leaves nothing');
await db.exec(MIG);await assert.rejects(db.exec(MIG),/تم تطبيق هذا الملف من قبل/);await db.exec('rollback');
await db.exec(RB);assert.deepEqual([await def(F[0]),await def(F[1])],before,'exact rollback');
assert.equal((await db.query("select count(*)::int n from information_schema.columns where table_name='admins' and column_name='can_activate_contracts'")).rows[0].n,0);
await db.exec(before[1].replace('can_approve_contracts() then','can_approve_contracts()  then'));await assert.rejects(db.exec(MIG),/نقطة الربط/);await db.exec('rollback');
assert.equal((await db.query("select to_regprocedure('public.can_activate_contracts()') is null x")).rows[0].x,true);
console.log('PASS contract activation permission');
}finally{await db.close();}})().catch(e=>{console.error(e.message,e.where||'');process.exitCode=1;});
